package dev.apksim.composeapp

import android.graphics.PixelFormat
import android.media.ImageReader
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A closed ImageReader gives its pixels back. apksim draws the screen into one and closes it when the screen has been still
 * for a while, so on Linux, where its Surface was never released, each still spell cost a screen's worth of memory.
 */
@RunWith(AndroidJUnit4::class)
class ImageReaderMemoryTest {
  /** MB of this process. */
  private fun resident(): Long = File("/proc/self/status").readLines().first { it.startsWith("VmRSS:") }.filter { it.isDigit() }.toLong() / 1024

  private fun readers(count: Int) = repeat(count) { ImageReader.newInstance(1000, 1000, PixelFormat.RGBA_8888, 2).close() }

  @Test fun closedReadersGiveTheirPixelsBack() {
    readers(5)
    val before = resident()
    readers(60)
    val more = resident() - before
    assertTrue("60 readers of 4 MB, $more MB more resident", more < 80)
  }
}
