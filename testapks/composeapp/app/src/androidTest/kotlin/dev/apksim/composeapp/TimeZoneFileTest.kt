package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.time.ZoneId
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The time zones of a device in one file, where native code with time zone code of its own looks for them (Swift's
 * Foundation, which traps without it, Go's time, Rust's chrono): read here as bionic's libc/tzcode/bionic.cpp does.
 */
@RunWith(AndroidJUnit4::class)
class TimeZoneFileTest {
  private val module = "/apex/com.android.tzdata/etc/tz/tzdata"
  private val system = "/system/usr/share/zoneinfo/tzdata"

  @Test fun theModulesFileHasTheZones() = check(module)

  @Test fun theSystemsFileHasTheZones() = check(system)

  // As a device's read-only partitions. Not in the Linux image, as with CaFolderTest's folders.
  @Test fun neitherFileCanBeChanged() {
    val apksim = System.getProperties().stringPropertyNames().any { it.startsWith("apksim.") }
    assumeTrue(!apksim || System.getProperty("os.name").orEmpty().startsWith("Mac"))
    for (path in listOf(module, system)) {
      val before = File(path).readBytes()
      assertThrows(path, IOException::class.java) { FileOutputStream(path, true).close() }
      assertTrue("$path was deleted", !File(path).delete())
      assertArrayEquals(path, before, File(path).readBytes())
    }
  }

  private fun check(path: String) {
    val file = File(path)
    assertTrue("$path is not there", file.isFile)
    val bytes = file.readBytes()
    assertEquals(path, bytes.size.toLong(), file.length())
    assertTrue("the path it has: ${file.canonicalPath}", file.canonicalPath.endsWith("/tzdata"))
    val header = String(bytes, 0, 12, Charsets.ISO_8859_1)
    assertTrue(header, Regex("tzdata[0-9]{4}[a-z]\u0000").matches(header))
    val all = ByteBuffer.wrap(bytes)
    val index = all.getInt(12)
    val data = all.getInt(16)
    assertTrue("index at $index, data at $data of ${bytes.size}", index >= 24 && data in index until bytes.size)
    assertEquals("the index is of whole entries", 0, (data - index) % 52)
    val zones = (index until data step 52).associate { at ->
      val name = String(bytes, at, 40, Charsets.ISO_8859_1).substringBefore('\u0000')
      val start = data + all.getInt(at + 40)
      val length = all.getInt(at + 44)
      assertTrue("$name is at $start, $length long, of ${bytes.size}", length > 44 && start >= data && start + length <= bytes.size)
      assertEquals(name, "TZif", String(bytes, start, 4, Charsets.ISO_8859_1))
      name to bytes.copyOfRange(start, start + length)
    }
    assertEquals("a zone is there twice", (data - index) / 52, zones.size)
    assertEquals("the zones are in the order of their names", zones.keys.sorted(), zones.keys.toList())
    for (id in listOf("UTC", "Etc/UTC", "GMT", "Europe/Paris", "America/New_York", "Asia/Kolkata", "America/Argentina/Buenos_Aires",
      "US/Pacific", "Asia/Calcutta" /* older names, a package of their own in the Linux image */)) {
      val zone = zones[id] ?: throw AssertionError("$id is not among ${zones.size} zones")
      val standard = ZoneId.of(id).rules.getStandardOffset(java.time.Instant.now()).totalSeconds
      assertTrue("$id has $standard seconds from UTC", standard in offsets(zone))
    }
  }

  /** The offsets from UTC, in seconds, in the last part of a TZif file (RFC 8536): its 64-bit one, when it has one. */
  private fun offsets(zone: ByteArray): List<Int> {
    val b = ByteBuffer.wrap(zone)
    fun size(at: Int, time: Int) = 44 + b.getInt(at + 32) * (time + 1) + b.getInt(at + 36) * 6 + b.getInt(at + 40) +
      b.getInt(at + 28) * (time + 4) + b.getInt(at + 24) + b.getInt(at + 20)
    val wide = zone[4] >= '2'.code.toByte()
    val at = if (wide) size(0, 4) else 0
    val types = at + 44 + b.getInt(at + 32) * (if (wide) 9 else 5)
    return List(b.getInt(at + 36)) { b.getInt(types + it * 6) }
  }
}
