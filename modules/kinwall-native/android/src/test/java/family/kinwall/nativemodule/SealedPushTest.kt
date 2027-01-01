package family.kinwall.nativemodule

import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SealedPushTest {
  // Structural equality ignores JSON object key order and preserves array order and value types.
  private fun jsonValue(value: Any?): Any? = when (value) {
    is JSONObject -> value.keys().asSequence().associateWith { jsonValue(value.get(it)) }
    is JSONArray -> (0 until value.length()).map { jsonValue(value.get(it)) }
    JSONObject.NULL -> null
    else -> value
  }

  @Test fun sharedFixtures() {
    val fixtures = listOf(File("../../../test/push-fixtures"), File("test/push-fixtures")).first { it.isDirectory }
    val files = fixtures.listFiles()!!.filter { it.extension == "json" }
    assertTrue(files.size >= 8)
    files.forEach { file ->
      val f = JSONObject(file.readText())
      val key = f.getJSONObject("key")
      if (f.has("c")) {
        assertEquals(f.getString("expected"), String(SealedPush.open(key, f.getString("c")), Charsets.UTF_8))
      } else {
        val box = f.getJSONObject("sealed")
        if (f.getString("outcome") == "open") {
          assertEquals(file.name, jsonValue(f.getJSONObject("expected")), jsonValue(SealedPush.message(key, box, f.getLong("now"))))
        } else assertThrows(Exception::class.java) { SealedPush.message(key, box, f.getLong("now")) }
      }
    }
  }

  @Test fun medicineAndRotation() {
    val key = SealedPush.make(0)
    val sample = SealedPush.challenge(key, 1)
    assertEquals("medicine", SealedPush.channel(SealedPush.message(key, sample, 2)))
    assertThrows(Exception::class.java) { SealedPush.message(SealedPush.make(2), sample, 2) }
    val ring = SealedPush.rotate(JSONObject().put("current", key), 90 * 86400L)
    assertEquals(key, SealedPush.select(ring, sample, 96 * 86400L))
    assertThrows(Exception::class.java) { SealedPush.select(ring, sample, 97 * 86400L) }
    assertEquals("reminders", SealedPush.channel(null))
    assertEquals("new_chores", SealedPush.channel(JSONObject().put("tag", "chore:new:1")))
    assertEquals("chores", SealedPush.channel(JSONObject().put("tag", "chore:1")))
  }
}
