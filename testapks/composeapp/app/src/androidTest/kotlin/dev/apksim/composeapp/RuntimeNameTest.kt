package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/** The property libraries tell Android by, as a device answers it: libGDX loads the APK's libgdx.so only then. */
@RunWith(AndroidJUnit4::class)
class RuntimeNameTest {
  @Test
  fun anAppRunsOnTheAndroidRuntime() {
    assertEquals("Android Runtime", System.getProperty("java.runtime.name"))
    assertEquals("Android Runtime", System.getProperty("java.runtime.name", "none"))
  }

  @Test
  fun otherPropertiesKeepTheirDefaults() {
    assertEquals("none", System.getProperty("apksim.test.unset", "none"))
    assertEquals(null, System.getProperty("apksim.test.unset"))
  }
}
