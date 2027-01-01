package family.kinwall.nativemodule

import java.math.BigInteger
import java.nio.ByteBuffer
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.interfaces.ECPrivateKey
import java.security.interfaces.ECPublicKey
import java.security.spec.*
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import okio.ByteString.Companion.decodeBase64
import okio.ByteString.Companion.toByteString
import org.json.JSONObject

/** Single-record RFC 8291. Android 24 supports ECDH and AES-GCM but not java.util.Base64. */
internal object SealedPush {
  private val curve = ECGenParameterSpec("secp256r1")
  private val params by lazy {
    AlgorithmParameters.getInstance("EC").apply { init(curve) }.getParameterSpec(ECParameterSpec::class.java)
  }
  private fun pair() = KeyPairGenerator.getInstance("EC").apply { initialize(curve) }.generateKeyPair()
  private fun random(n: Int) = ByteArray(n).also { SecureRandom().nextBytes(it) }
  private fun ByteArray.encoded() = toByteString().base64Url().trimEnd('=')
  private fun String.bytes(): ByteArray {
    val data = requireNotNull(decodeBase64()).toByteArray()
    require(data.encoded() == this)
    return data
  }
  private fun BigInteger.fixed() = (ByteArray(32) + toByteArray()).takeLast(32).toByteArray()
  private fun ECPublicKey.point() = byteArrayOf(4) + w.affineX.fixed() + w.affineY.fixed()
  fun make(now: Long): JSONObject {
    val keys = pair()
    return JSONObject().put("k", random(8).encoded()).put("created", now)
      .put("auth", random(16).encoded()).put("p256dh", (keys.public as ECPublicKey).point().encoded())
      .put("privateKey", (keys.private as ECPrivateKey).s.fixed().encoded())
  }

  fun rotate(ring: JSONObject, now: Long): JSONObject {
    val current = ring.optJSONObject("current") ?: return ring.put("current", make(now))
    val age = now - current.getLong("created")
    if (age >= 90 * 86400L) return JSONObject().put("current", make(now)).put("previous", current)
    if (age >= 7 * 86400L) ring.remove("previous")
    return ring
  }

  fun select(ring: JSONObject, box: JSONObject, now: Long): JSONObject {
    val current = ring.getJSONObject("current")
    if (current.getString("k") == box.getString("k")) return current
    require(now - current.getLong("created") < 7 * 86400L)
    return ring.getJSONObject("previous").also { require(it.getString("k") == box.getString("k")) }
  }

  // Each HKDF output fits a single SHA-256 block.
  private fun derive(salt: ByteArray, secret: ByteArray, info: ByteArray): ByteArray {
    fun hmac(key: ByteArray, data: ByteArray) = Mac.getInstance("HmacSHA256").run {
      init(SecretKeySpec(key, "HmacSHA256"))
      doFinal(data)
    }
    return hmac(hmac(salt, secret), info + byteArrayOf(1))
  }

  private fun cipher(key: JSONObject, salt: ByteArray, sender: ByteArray, sending: PrivateKey? = null): Cipher {
    val receiver = key.getString("p256dh").bytes()
    val peer = if (sending == null) sender else receiver
    require(peer.size == 65 && peer[0].toInt() == 4)
    val factory = KeyFactory.getInstance("EC")
    val point = ECPoint(BigInteger(1, peer.copyOfRange(1, 33)), BigInteger(1, peer.copyOfRange(33, 65)))
    val shared = KeyAgreement.getInstance("ECDH").run {
      init(sending ?: factory.generatePrivate(ECPrivateKeySpec(BigInteger(1, key.getString("privateKey").bytes()), params)))
      doPhase(factory.generatePublic(ECPublicKeySpec(point, params)), true)
      generateSecret()
    }
    val ikm = derive(key.getString("auth").bytes(), shared, "WebPush: info\u0000".toByteArray() + receiver + sender)
    fun expand(label: String, n: Int) = derive(salt, ikm, "Content-Encoding: $label\u0000".toByteArray()).copyOf(n)
    return Cipher.getInstance("AES/GCM/NoPadding").apply {
      init(if (sending == null) Cipher.DECRYPT_MODE else Cipher.ENCRYPT_MODE,
        SecretKeySpec(expand("aes128gcm", 16), "AES"), GCMParameterSpec(128, expand("nonce", 12)))
    }
  }

  fun open(key: JSONObject, record: String): ByteArray {
    require(record.length <= 4096)
    val data = record.bytes()
    require(data.size >= 103 && data[20].toInt() == 65 && ByteBuffer.wrap(data, 16, 4).int >= data.size - 86)
    val plain = cipher(key, data.copyOf(16), data.copyOfRange(21, 86)).doFinal(data, 86, data.size - 86)
    val last = plain.indexOfLast { it.toInt() != 0 }
    require(last >= 0 && plain[last].toInt() == 2)
    return plain.copyOf(last)
  }

  fun message(key: JSONObject, box: JSONObject, now: Long): JSONObject {
    require(box.get("v") == 1 && key.getString("k") == box.getString("k"))
    val data = open(key, box.getString("c"))
    require(data.size in listOf(512, 1024, 2048, 2688))
    val message = JSONObject(String(data, Charsets.UTF_8))
    require(message.get("v") == 1 && message.getString("id").isNotEmpty() && message.getLong("exp") > now)
    require(message.getLong("exp") > message.getLong("at") && message.get("server") is String)
    when (message.getString("type")) {
      "alert" -> require(listOf("title", "body", "url").all { message.get(it) is String })
      "liveactivity" -> require(data.size <= 2048 && message.has("aps"))
      "routine-sync" -> Unit
      else -> throw IllegalArgumentException()
    }
    return message
  }

  fun challenge(key: JSONObject, now: Long): JSONObject {
    val sample = JSONObject().put("v", 1).put("type", "alert").put("id", "check").put("server", "")
      .put("title", "Test").put("body", "Test").put("url", "/").put("tag", "med:test").put("at", now).put("exp", now + 3600)
    val sender = pair()
    val point = (sender.public as ECPublicKey).point()
    val salt = random(16)
    val data = cipher(key, salt, point, sender.private).doFinal(sample.toString().padEnd(512).toByteArray() + byteArrayOf(2))
    val record = salt + byteArrayOf(0, 0, 16, 0, 65) + point + data
    return JSONObject().put("v", 1).put("k", key.getString("k")).put("c", record.encoded())
  }

  fun channel(message: JSONObject?): String {
    val tag = message?.optString("tag") ?: ""
    return when {
      tag.startsWith("med:") -> "medicine"
      tag.startsWith("chore:new:") -> "new_chores"
      tag.startsWith("chore:") -> "chores"
      else -> "reminders"
    }
  }
}
