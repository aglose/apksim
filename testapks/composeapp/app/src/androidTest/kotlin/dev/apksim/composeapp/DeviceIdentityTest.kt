package dev.apksim.composeapp

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.pm.PackageManager
import android.os.Build
import android.os.ParcelFileDescriptor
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

  /** A `--prop` of the same name is what the shell says, whatever --build made of the field. */
  @Test
  fun theShellReadsTheBuildFieldsOfTheLaunch() {
    val time = args.getString("buildTime")
    val patch = args.getString("securityPatch")
    assumeTrue("run with -e buildTime MS -e securityPatch P, --build TIME=MS and --build VERSION.SECURITY_PATCH=P", time != null && patch != null)
    fun getprop(name: String) = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("getprop $name")
      .let { ParcelFileDescriptor.AutoCloseInputStream(it).use { s -> s.readBytes().decodeToString() }.trim() }
    assertEquals(patch, getprop("ro.build.version.security_patch"))
    assertEquals(time!!.toLong() / 1000, getprop("ro.build.date.utc").toLong())
    args.getString("display")?.let { assertEquals(it, getprop("ro.build.display.id")) }
    if (args.getString("prop") != null) assertEquals("PropModel", getprop("ro.product.model"))
  }

  /**
   * Native code reads the properties that Android fills Build from (issue 1672: Dart's Platform.operatingSystemVersion is
   * ro.build.display.id, and no value is an error there). With `--build DISPLAY=D` it is D. A field that Android calls
   * "unknown" has no property, and a `--prop` is what the property says whatever --build made of the field.
   */
  @Test
  fun nativeCodeReadsThePropertiesOfTheBuildFields() {
    args.getString("display")?.let { assertEquals(it, Build.DISPLAY) }
    val given = if (args.getString("prop") != null) mapOf("ro.product.model" to "PropModel") else emptyMap()
    val fields = mapOf(
      "ro.build.id" to Build.ID,
      "ro.build.display.id" to Build.DISPLAY,
      "ro.build.type" to Build.TYPE,
      "ro.build.tags" to Build.TAGS,
      "ro.build.fingerprint" to Build.FINGERPRINT,
      "ro.build.version.release" to Build.VERSION.RELEASE,
      "ro.build.version.security_patch" to Build.VERSION.SECURITY_PATCH,
      "ro.product.name" to Build.PRODUCT,
      "ro.product.device" to Build.DEVICE,
      "ro.product.board" to Build.BOARD,
      "ro.product.manufacturer" to Build.MANUFACTURER,
      "ro.product.brand" to Build.BRAND,
      "ro.product.model" to Build.MODEL,
      "ro.hardware" to Build.HARDWARE,
      "ro.product.cpu.abi" to Build.SUPPORTED_ABIS[0],
      "ro.product.cpu.abilist" to Build.SUPPORTED_ABIS.joinToString(","),
      "ro.product.cpu.abilist64" to Build.SUPPORTED_64_BIT_ABIS.joinToString(","),
      "ro.product.cpu.abilist32" to Build.SUPPORTED_32_BIT_ABIS.joinToString(","),
    )
    val wanted = fields.mapValues { (name, field) -> given[name] ?: field.takeIf { it != Build.UNKNOWN && it != "" } }
    assertEquals(wanted, fields.mapValues { (name, _) -> PropertyFixture.read(name)?.get(0) })
    assertTrue(Build.DISPLAY, Build.DISPLAY.isNotEmpty() && Build.DISPLAY != Build.UNKNOWN)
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
