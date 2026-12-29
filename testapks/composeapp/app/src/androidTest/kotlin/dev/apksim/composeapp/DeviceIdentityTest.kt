package dev.apksim.composeapp

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.pm.PackageManager
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

private fun onApksim() = Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/")

/**
 * The device's serial, system features and Build fields, set before Application.onCreate (apksim's --serial,
 * --feature, --build, --prop). Without them the serial is a device-like default; with them (CI runs this class with
 * `-e serial S -e feature F -e model M` and the same launch options) the app sees exactly what was given. apksim
 * only: a device or emulator refuses Build.getSerial() to an app without privileged access.
 * ART keeps the same access check unless a simulated serial is supplied explicitly.
 */
@RunWith(AndroidJUnit4::class)
@SuppressLint("HardwareIds", "MissingPermission")
class DeviceIdentityTest {
  private val args = InstrumentationRegistry.getArguments()

  @Before
  fun onApksimOnly() {
    assumeTrue("apksim's device identity", onApksim())
  }

  @Test
  fun theSerialLooksLikeADevicesAndIsThereBeforeTheApplicationStarts() {
    val expected = args.getString("serial")
    assumeTrue("ART keeps Android's serial access check without --serial", expected != null || Build.FINGERPRINT == "robolectric")
    val serial = Build.getSerial()
    assertEquals(serial, Build.SERIAL)
    assertEquals("Build.getSerial() in Application.onCreate", serial, ComposeApp.serialAtCreate)
    if (expected != null) {
      assertEquals(expected, serial)
    } else {
      assertTrue("16 letters and digits: $serial", serial.matches(Regex("[A-Z][0-9][A-Z0-9]{14}")))
    }
  }

  @Test
  fun aFeatureGivenAtLaunchIsThereBeforeTheApplicationStarts() {
    val feature = args.getString("feature")
    assumeTrue("run with -e feature NAME and --feature NAME", feature != null)
    val pm = InstrumentationRegistry.getInstrumentation().targetContext.packageManager
    assertTrue(feature, pm.hasSystemFeature(feature!!))
    if (feature == PackageManager.FEATURE_CAMERA_ANY) assertEquals(true, ComposeApp.cameraAnyAtCreate)
  }

  @Test
  fun aDefaultFeatureTakenAwayAtLaunchIsGone() {
    val feature = args.getString("absentFeature")
    assumeTrue("run with -e absentFeature NAME and --feature NAME=false", feature != null)
    val pm = InstrumentationRegistry.getInstrumentation().targetContext.packageManager
    assertFalse(feature, pm.hasSystemFeature(feature!!))
    assertFalse(feature, pm.systemAvailableFeatures.any { it.name == feature })
  }

  @Test
  fun bluetoothOffAtLaunchIsOffBeforeTheApplicationStarts() {
    assumeTrue("run with -e bluetooth off and --bluetooth off", args.getString("bluetooth") == "off")
    val adapter = InstrumentationRegistry.getInstrumentation().targetContext.getSystemService(BluetoothManager::class.java).adapter
    assertFalse(adapter.isEnabled)
    assertEquals(BluetoothAdapter.STATE_OFF, adapter.state)
    assertEquals(false, ComposeApp.bluetoothOnAtCreate)
  }

  @Test
  fun aBuildFieldGivenAtLaunchIsThereBeforeTheApplicationStarts() {
    val model = args.getString("model")
    assumeTrue("run with -e model M and --build MODEL=M", model != null)
    assertEquals(model, Build.MODEL)
    assertEquals(model, ComposeApp.modelAtCreate)
  }

  /**
   * `--prop debug.apksim.launch=P`, after one that said something else; `--prop ro.apksim.long=` of 200 x's (only a ro.
   * property may be so long, and only the callback gives native code all of it); a Build field from its property, but for
   * MODEL, which --build names too; and one a later option took back.
   */
  @Test
  fun aSystemPropertyGivenAtLaunchIsThereBeforeTheApplicationStarts() {
    val prop = args.getString("prop")
    assumeTrue("run with -e prop P and the --prop options above", prop != null)
    assertEquals(prop, ComposeApp.propAtInit)
    assertEquals(prop, ComposeApp.propAtCreate)
    assertEquals(prop, systemProperty("debug.apksim.launch"))
    assertArrayEquals(arrayOf(prop!!, "${prop.toByteArray().size}", "debug.apksim.launch=$prop"), PropertyFixture.read("debug.apksim.launch"))
    val long = "x".repeat(200)
    assertEquals(long, systemProperty("ro.apksim.long"))
    val refused = "Must use __system_property_read_callback() to read"
    assertArrayEquals(arrayOf(refused, "${refused.length}", "ro.apksim.long=$long"), PropertyFixture.read("ro.apksim.long"))
    assertEquals("PropBrand", Build.BRAND)
    assertEquals("PropModel", systemProperty("ro.product.model"))
    assertEquals(args.getString("model"), Build.MODEL)
    assertEquals("", systemProperty("debug.apksim.cleared"))
    assertNull(PropertyFixture.read("debug.apksim.cleared"))
  }
}

/** Separate from the default identity suite, which also runs without these overrides. */
@RunWith(AndroidJUnit4::class)
class BuildOverridesTest {
  @Test
  fun buildTimeAndSecurityPatchHaveTheirDeclaredTypes() {
    assumeTrue("apksim's Build overrides", onApksim())
    val args = InstrumentationRegistry.getArguments()
    val time = args.getString("buildTime")
    val patch = args.getString("securityPatch")
    assumeTrue("set TIME and VERSION.SECURITY_PATCH at launch", time != null && patch != null)
    assertEquals(time!!.toLong(), Build.TIME)
    assertEquals(patch, Build.VERSION.SECURITY_PATCH)
  }
}
