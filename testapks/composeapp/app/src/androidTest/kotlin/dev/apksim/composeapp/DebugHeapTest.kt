package dev.apksim.composeapp

import android.os.Build
import android.os.Debug
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Native-heap size counters on [Debug]: Robolectric's ShadowDebug shadowed only
 * [Debug.getNativeHeapAllocatedSize], leaving [Debug.getNativeHeapSize] and
 * [Debug.getNativeHeapFreeSize] as unshadowed natives returning 0. All three must report coherent,
 * non-negative byte counts without firing the unshadowed-native gap tripwire.
 */
@RunWith(AndroidJUnit4::class)
class DebugHeapTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val onApksim = Build.FINGERPRINT == "robolectric"

  private fun shell(command: String): String {
    val pfd = instrumentation.uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString() }
  }

  @Test
  fun nativeHeapStatsAreConsistent() {
    // Warm up the call sites so linking/binding does not allocate or expand the heap mid-sample.
    Debug.getNativeHeapSize()
    Debug.getNativeHeapAllocatedSize()
    Debug.getNativeHeapFreeSize()

    var size = 0L
    var allocated = 0L
    var free = 0L
    for (attempt in 0 until 5) {
      val before = Debug.getNativeHeapSize()
      allocated = Debug.getNativeHeapAllocatedSize()
      free = Debug.getNativeHeapFreeSize()
      size = Debug.getNativeHeapSize()
      if (size == before && size > 0L && allocated >= 0L && free >= 0L && allocated + free <= size) break
    }

    assertTrue("size ($size) > 0", size > 0L)
    assertTrue("allocated ($allocated) >= 0", allocated >= 0L)
    assertTrue("free ($free) >= 0", free >= 0L)
    assertTrue("allocated ($allocated) <= size ($size)", allocated <= size)
    assertTrue("free ($free) <= size ($size)", free <= size)
    assertTrue("allocated ($allocated) + free ($free) <= size ($size)", allocated + free <= size)
  }

  @Test
  fun nativeHeapMethodsAreNotGaps() {
    if (!onApksim) return
    Debug.getNativeHeapSize()
    Debug.getNativeHeapAllocatedSize()
    Debug.getNativeHeapFreeSize()
    val out = shell("apksim gaps")
    assertTrue(out, out.contains("baseline natives not counted"))
    assertTrue(out, !out.contains("getNativeHeapSize"))
    assertTrue(out, !out.contains("getNativeHeapAllocatedSize"))
    assertTrue(out, !out.contains("getNativeHeapFreeSize"))
  }

  @Test
  fun inheritedShadowDebugMethodsStillWork() {
    assertNotNull(Debug.getRuntimeStats())
  }
}
