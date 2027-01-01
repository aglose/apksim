package dev.apksim.composeapp

import android.os.ParcelFileDescriptor
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * What native code logs with liblog (codefixture.c) is in logcat beside Java's lines, with its tag, priority, process
 * and time: Flutter's tool finds a debug app's Dart VM service and its print() lines there. Passes on a device.
 */
@RunWith(AndroidJUnit4::class)
class NativeLogTest {
  private fun logcat(options: String): List<String> {
    val fd = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("logcat -d $options")
    return ParcelFileDescriptor.AutoCloseInputStream(fd).bufferedReader().readLines().filter { !it.startsWith("-----") }
  }

  /** Lines with [tag], once the last of them is there (a device's logd takes them in its own time). */
  private fun lines(tag: String, format: String, last: String): List<String> {
    repeat(50) {
      val now = logcat("-v $format -s $tag")
      if (now.any { it.endsWith(last) }) return now
      Thread.sleep(100)
    }
    return logcat("-v $format -s $tag")
  }

  @Test fun nativeLinesStandInLogcatInTheOrderTheyWereWritten() {
    val tag = "NativeLogA"
    logcat("-s $tag")  // apksim keeps Java's lines from the first look on, native ones from the first library on
    Log.i(tag, "java before")
    assertEquals("ok", CodeFixture.check("logLines", tag))
    Log.i(tag, "java after")
    assertEquals(
      listOf("I/$tag: java before", "I/$tag: printed 7 seven", "D/$tag: written: not a %d format", "E/$tag: to a buffer",
        "V/$tag: first", "V/$tag: second", "W/$tag: from a thread the VM does not know", "I/$tag: java after"),
      lines(tag, "tag", "java after"),
    )
  }

  @Test fun nativeLinesHaveTheThreadJavasHave() {
    val tag = "NativeLogC"
    logcat("-s $tag")
    InstrumentationRegistry.getInstrumentation().runOnMainSync {
      CodeFixture.check("logLines", tag)
      Log.i(tag, "java on the main thread")
    }
    var main = ""
    InstrumentationRegistry.getInstrumentation().runOnMainSync { main = android.os.Process.myTid().toString() }
    assertEquals(android.os.Process.myPid().toString(), main)
    val threads = lines(tag, "threadtime", "java on the main thread").associate {
      it.substringAfter("$tag: ") to it.trim().split(Regex("\\s+"))[3]
    }
    assertEquals(main, threads["java on the main thread"])
    assertEquals(main, threads["printed 7 seven"])
    assertTrue("$threads", threads.getValue("from a thread the VM does not know") != main)
  }

  // flutter_tools reads `logcat -v time` with this expression (AdbLogReader), and starts at a time with -T.
  @Test fun nativeLinesHaveTheTimeAndTheProcess() {
    val tag = "NativeLogB"
    val before = System.currentTimeMillis()
    assertEquals("ok", CodeFixture.check("logLines", tag))
    val line = lines(tag, "time", "does not know").first { it.endsWith("printed 7 seven") }
    val match = Regex("""^(\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}) ([VDIWEF])/(\S+)\s*\(\s*(\d+)\): (.*)$""").matchEntire(line)
    assertTrue(line, match != null)
    val (time, level, name, pid, text) = match!!.destructured
    assertEquals(listOf("I", tag, "printed 7 seven"), listOf(level, name, text))
    assertEquals(android.os.Process.myPid().toString(), pid)
    val year = SimpleDateFormat("yyyy", Locale.ROOT).format(Date(before))
    val at = SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS", Locale.ROOT).parse("$year-$time")!!.time
    assertTrue("$line, written after ${Date(before)}", abs(at - before) < 5000)
  }
}
