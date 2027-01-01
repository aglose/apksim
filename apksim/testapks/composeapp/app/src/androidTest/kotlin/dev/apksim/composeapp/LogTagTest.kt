package dev.apksim.composeapp

import android.os.ParcelFileDescriptor
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.AfterClass
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.BeforeClass
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/**
 * `setprop log.tag.TAG LEVEL` changes what `Log.isLoggable(TAG, level)` answers, as on a device (issue 554): some apps and
 * SDKs log below INFO only when it says so. Also checks `setprop` reaches `android.os.SystemProperties` and survives
 * resets between tests.
 */
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
@RunWith(AndroidJUnit4::class)
class LogTagTest {
  private val tag = "ApksimLogTag"
  private val prop = "debug.apksim.test"
  private val numProp = "debug.apksim.num"

  companion object {
    private const val BEFORE_CLASS_PROP = "debug.apksim.beforeclass"

    private fun runShell(cmd: String) {
      val pfd: ParcelFileDescriptor = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(cmd)
      ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes() }
    }

    @JvmStatic
    @BeforeClass
    fun seedProperty() {
      runShell("setprop $BEFORE_CLASS_PROP kept")
    }

    @JvmStatic
    @AfterClass
    fun clearSeededProperty() {
      runShell("setprop $BEFORE_CLASS_PROP ''")
    }
  }

  private fun shell(cmd: String) = runShell(cmd)

  @After
  fun reset() {
    shell("setprop log.tag.$tag ''")
    shell("setprop persist.log.tag ''")
    shell("setprop $prop ''")
    shell("setprop $numProp ''")
  }

  @Test
  fun setpropReachesSystemPropertiesAndSurvivesReset() {
    val sp = Class.forName("android.os.SystemProperties")
    val get = sp.getMethod("get", String::class.java, String::class.java)
    val getInt = sp.getMethod("getInt", String::class.java, Int::class.javaPrimitiveType)
    val getLong = sp.getMethod("getLong", String::class.java, Long::class.javaPrimitiveType)

    assertEquals("kept", get.invoke(null, BEFORE_CLASS_PROP, ""))
    shell("setprop $prop hello")
    assertEquals("hello", get.invoke(null, prop, "fallback"))
    shell("setprop $numProp abc")
    assertEquals(42, getInt.invoke(null, numProp, 42))
    assertEquals(99L, getLong.invoke(null, numProp, 99L))
    shell("setprop $numProp 7")
    assertEquals(7, getInt.invoke(null, numProp, 42))
    assertEquals(7L, getLong.invoke(null, numProp, 99L))
    shell("setprop $prop ''")
    assertEquals("fallback", get.invoke(null, prop, "fallback"))
  }

  @Test
  fun setpropReachesNativeCode() {
    assertEquals("kept", PropertyFixture.read(BEFORE_CLASS_PROP)?.get(0))
    shell("setprop $prop 'a b'")
    assertArrayEquals(arrayOf("a b", "3", "$prop=a b"), PropertyFixture.read(prop))
    shell("setprop $prop longer-than-before")
    assertArrayEquals(arrayOf("longer-than-before", "18", "$prop=longer-than-before"), PropertyFixture.read(prop))
    shell("setprop $prop ''")
    assertArrayEquals(arrayOf("", "0", "$prop="), PropertyFixture.read(prop))  // there, and empty
  }

  @Test
  fun aTagLevelChangesIsLoggable() {
    shell("setprop log.tag.$tag I")
    assertFalse(Log.isLoggable(tag, Log.DEBUG))
    assertTrue(Log.isLoggable(tag, Log.INFO))
    shell("setprop log.tag.$tag D")
    assertTrue(Log.isLoggable(tag, Log.DEBUG))
    assertFalse(Log.isLoggable(tag, Log.VERBOSE))
    shell("setprop log.tag.$tag VERBOSE")
    assertTrue(Log.isLoggable(tag, Log.VERBOSE))
    shell("setprop log.tag.$tag E")
    assertFalse(Log.isLoggable(tag, Log.WARN))
    assertTrue(Log.isLoggable(tag, Log.ERROR))
    shell("setprop log.tag.$tag S")
    assertFalse(Log.isLoggable(tag, Log.ASSERT))
  }

  @Test
  fun persistLogTagIsEveryTagsDefaultAndAnUnknownValueIsPassedOver() {
    shell("setprop persist.log.tag V")
    assertTrue(Log.isLoggable(tag, Log.VERBOSE))
    shell("setprop log.tag.$tag W")
    assertFalse(Log.isLoggable(tag, Log.INFO))  // the tag's own wins
    shell("setprop log.tag.$tag x")
    assertTrue(Log.isLoggable(tag, Log.VERBOSE))  // not a level: the next property decides, as liblog does
    shell("setprop persist.log.tag ''")
    shell("setprop log.tag.$tag ''")
    assertFalse(Log.isLoggable(tag, Log.DEBUG))
    assertTrue(Log.isLoggable(tag, Log.INFO))
  }

  @Test
  fun aLineBelowTheLevelIsStillWritten() {
    // A device's logd keeps every line: log.tag changes only what isLoggable answers.
    shell("logcat -c")  // the shell's log is kept from a test's first logcat on
    shell("setprop log.tag.$tag E")
    Log.d(tag, "apksim log tag line")
    val out = run {
      val pfd = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("logcat -d -s $tag:V")
      ParcelFileDescriptor.AutoCloseInputStream(pfd).use { String(it.readBytes()) }
    }
    assertTrue(out, out.contains("apksim log tag line"))
  }
}
