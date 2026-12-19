package dev.apksim.composeapp

import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.Process
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Platform compat changes follow the app's targetSdk (apksim's CompatTable): the test app targets 36, so a change
 * enabled since 36 is on, one enabled since 37 is off, and a disabled one is off, as `dumpsys platform_compat` lists
 * them on an API 36 device (the ids are from it). Robolectric answered true for all three. Asked through
 * CompatChanges.isChangeEnabled(long), by reflection as it is a system API; the uid and package overloads and the
 * `compat` shell command are apksim's alone (a device wants a permission for them).
 */
@RunWith(AndroidJUnit4::class)
class CompatChangeTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val onApksim = Build.FINGERPRINT == "robolectric"

  private val sinceTarget36 = 377864165L  // DISABLE_OPT_OUT_EDGE_TO_EDGE
  private val sinceTarget37 = 297019750L  // RENDERSCRIPT_SCRIPTC_DEPRECATION_CHANGE_ID
  private val disabled = 189969744L  // DOWNSCALE_65

  /** The ids above are for an app of target 36; a target-28 build (docs/conformance.md) has other answers. */
  @Before
  fun theIdsAreForTarget36() {
    assumeTrue(instrumentation.targetContext.applicationInfo.targetSdkVersion == 36)
  }

  private val compatChanges = Class.forName("android.app.compat.CompatChanges")

  private fun enabled(id: Long): Boolean =
    compatChanges.getMethod("isChangeEnabled", Long::class.javaPrimitiveType).invoke(null, id) as Boolean

  private fun shell(command: String): String {
    val pfd = instrumentation.uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString() }
  }

  @Test
  fun changeEnabledSinceTheAppsTargetIsOn() {
    assertEquals(36, instrumentation.targetContext.applicationInfo.targetSdkVersion)
    assertTrue(enabled(sinceTarget36))
  }

  @Test
  fun changeEnabledSinceALaterTargetIsOff() {
    assertEquals(false, enabled(sinceTarget37))
  }

  @Test
  fun disabledChangeIsOff() {
    assertEquals(false, enabled(disabled))
  }

  @Test
  fun uidAndPackageOverloadsAgree() {
    if (!onApksim) return
    val pkg = instrumentation.targetContext.packageName
    val user = Process.myUserHandle()
    val m = compatChanges.getMethod("isChangeEnabled", Long::class.javaPrimitiveType, String::class.java, android.os.UserHandle::class.java)
    val u = compatChanges.getMethod("isChangeEnabled", Long::class.javaPrimitiveType, Int::class.javaPrimitiveType)
    for ((id, want) in listOf(sinceTarget36 to true, sinceTarget37 to false, disabled to false)) {
      assertEquals("package $id", want, m.invoke(null, id, pkg, user) as Boolean)
      assertEquals("uid $id", want, u.invoke(null, id, Process.myUid()) as Boolean)
    }
    // A package that is not installed has the change's default: on unless disabled, whatever it is enabled since.
    assertEquals(true, m.invoke(null, sinceTarget37, "no.such.package", user) as Boolean)
    assertEquals(false, m.invoke(null, disabled, "no.such.package", user) as Boolean)
  }

  @Test
  fun compatCommandListsWhatWasAsked() {
    if (!onApksim) return
    enabled(sinceTarget37)
    val out = shell("apksim compat")
    assertTrue(out, out.contains("RENDERSCRIPT_SCRIPTC_DEPRECATION_CHANGE_ID (297019750): off"))
    assertTrue(out, shell("apksim compat all").contains("target 36"))
  }

  /** Os.chmod changes the file's mode (it was an unshadowed native: a no-op) and a missing file is ENOENT. */
  @Test
  fun chmodAppliesTheMode() {
    val f = java.io.File.createTempFile("chmod", ".txt")
    try {
      // Owner bits only: here group and other stay what the host gave (a device applies all nine).
      fun owner() = java.nio.file.Files.getPosixFilePermissions(f.toPath()).map { it.name }.filter { it.startsWith("OWNER_") }.toSet()
      android.system.Os.chmod(f.path, 0b100_100_000) // 0440
      assertEquals(setOf("OWNER_READ"), owner())
      android.system.Os.chmod(f.path, 0b111_000_000) // 0700
      assertEquals(setOf("OWNER_READ", "OWNER_WRITE", "OWNER_EXECUTE"), owner())
    } finally {
      f.delete()
    }
    try {
      android.system.Os.chmod(f.path, 0b110_100_100)
      org.junit.Assert.fail("chmod of a missing file did not throw")
    } catch (e: android.system.ErrnoException) {
      assertEquals(android.system.OsConstants.ENOENT, e.errno)
    }
  }

  /** The gap tripwire's command answers in a test run (the baseline natives are not counted, so only its tail is fixed). */
  @Test
  fun gapsCommandAnswers() {
    if (!onApksim) return
    val out = shell("apksim gaps")
    assertTrue(out, out.contains("baseline natives not counted"))
  }

  /**
   * VMRuntime.setHiddenApiExemptions (an Android-aware library, such as Media3's player, calls it at startup) is a
   * harmless default in the sim: it must not show in `gaps`.
   */
  @Test
  fun hiddenApiExemptionsIsNotAGap() {
    if (!onApksim) return
    val vm = Class.forName("dalvik.system.VMRuntime")
    val rt = vm.getMethod("getRuntime").invoke(null)
    vm.getMethod("setHiddenApiExemptions", Array<String>::class.java).invoke(rt, arrayOf("L"))
    val out = shell("apksim gaps")
    assertTrue(out, out.contains("baseline natives not counted"))
    assertTrue(out, !out.contains("setHiddenApiExemptions"))
  }
}
