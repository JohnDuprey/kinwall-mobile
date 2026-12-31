package family.kinwall.nativemodule

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONArray
import org.json.JSONObject

internal object PushStore {
  private const val alias = "family.kinwall.sealed"
  private fun file(c: Context) = AtomicFile(File(c.noBackupFilesDir, alias))
  private fun prefs(c: Context) = c.getSharedPreferences(alias, Context.MODE_PRIVATE)
  private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
  private fun key() = requireNotNull(store().getKey(alias, null) as? SecretKey)
  private fun now() = System.currentTimeMillis() / 1000

  private fun load(c: Context): JSONObject {
    val bytes = file(c).readFully()
    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
    cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
    return JSONObject(String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8))
  }

  private fun save(c: Context, ring: JSONObject) {
    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
    cipher.init(Cipher.ENCRYPT_MODE, key())
    val bytes = cipher.iv + cipher.doFinal(ring.toString().toByteArray())
    val target = file(c)
    val stream = target.startWrite()
    try {
      stream.write(bytes)
      target.finishWrite(stream)
    } catch (error: Exception) {
      target.failWrite(stream)
      throw error
    }
  }

  @Synchronized fun clear(c: Context) {
    file(c).delete()
    prefs(c).edit().clear().commit()
    runCatching { store().deleteEntry(alias) }
  }

  @Synchronized fun announcement(c: Context): Map<String, Any>? {
    return try {
      val now = now()
      val old = if (prefs(c).getBoolean("registered", false)) load(c) else {
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
          .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        generator.generateKey()
        JSONObject()
      }
      val ring = SealedPush.rotate(old, now)
      save(c, ring)
      val current = ring.getJSONObject("current")
      check(open(c, SealedPush.challenge(current, now)).getString("title") == "Test")
      check(prefs(c).edit().putBoolean("registered", true).commit())
      mapOf("v" to 1, "k" to current.getString("k"), "auth" to current.getString("auth"), "p256dh" to current.getString("p256dh"))
    } catch (_: Exception) {
      clear(c)
      null
    }
  }

  @Synchronized fun open(c: Context, box: JSONObject): JSONObject {
    val now = now()
    val key = SealedPush.select(load(c), box, now)
    return SealedPush.message(key, box, now).also { require(it.getString("type") == "alert") }
  }

  @Synchronized fun repeated(c: Context, id: String): Boolean {
    val preferences = prefs(c)
    val ids = JSONArray(preferences.getString("seen", "[]") ?: "[]")
    if ((0 until ids.length()).any { ids.getString(it) == id }) return true
    if (ids.length() >= 256) ids.remove(0)
    preferences.edit().putString("seen", ids.put(id).toString()).apply()
    return false
  }
}
