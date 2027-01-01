package dev.apksim.composeapp

import android.app.ActivityManager
import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.RestrictionsManager
import android.content.pm.ConfigurationInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.StatFs
import android.os.storage.StorageManager
import android.view.ViewConfiguration
import android.view.translation.TranslationContext
import android.view.translation.TranslationManager
import android.view.translation.TranslationSpec
import android.view.translation.Translator
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeNoException
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * What the device-difference probe's classes of value do not say about the system state an app reads (StatFs, memory,
 * battery, install source, UI mode, restrictions): the values agree with each other, follow a change, and one a test sets
 * through Robolectric's shadows wins. Those last are skipped on a device, which has no shadows.
 */
@RunWith(AndroidJUnit4::class)
class DeviceStateTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val activities = context.getSystemService(ActivityManager::class.java)
  private val battery = context.getSystemService(BatteryManager::class.java)
  private val uiMode = context.getSystemService(UiModeManager::class.java)

  private fun robolectric(name: String): Class<*> = try {
    Class.forName("org.robolectric.$name", true, Context::class.java.classLoader)
  } catch (e: ClassNotFoundException) {
    assumeNoException("a device has no shadows", e)
    throw e
  }

  /** Calls a public method of [target]'s shadow. */
  private fun shadow(target: Any, method: String, vararg args: Any?) {
    val s = robolectric("shadow.api.Shadow").getMethod("extract", Any::class.java).invoke(null, target)!!
    s.javaClass.methods.first { it.name == method && it.parameterCount == args.size }.invoke(s, *args)
  }

  private fun qualifiers(q: String) {
    robolectric("RuntimeEnvironment").getMethod("setQualifiers", String::class.java).invoke(null, q)
  }

  // StatFs

  @Test
  fun statFsIsTheDiskTheFolderIsOn() {
    val dir = context.filesDir
    val fs = StatFs(dir.path)
    assertEquals(dir.totalSpace / fs.blockSizeLong, fs.blockCountLong)
    assertEquals(fs.blockCountLong * fs.blockSizeLong, fs.totalBytes)
    assertTrue(fs.availableBytes in 1..fs.freeBytes)
    assertTrue(fs.freeBytes < fs.totalBytes)
    // Another process may be writing meanwhile: within 1 GB.
    assertTrue(Math.abs(dir.usableSpace - fs.availableBytes) < 1L shl 30)
  }

  @Test
  fun statFsOfThePathsAppsName() {
    for (p in listOf(Environment.getDataDirectory(), Environment.getExternalStorageDirectory(), context.cacheDir)) {
      assertTrue("$p", StatFs(p.path).totalBytes > 0)
    }
  }

  @Test
  fun storageManagerAllocatesFromTheSameDisk() {
    val storage = context.getSystemService(StorageManager::class.java)
    val id = storage.getUuidForPath(context.filesDir)
    // Less than StatFs has available (the system keeps some), but for the caches it could clear and what is written meanwhile.
    val fs = StatFs(context.filesDir.path)
    assertTrue(storage.getAllocatableBytes(id) in 1..fs.availableBytes + storage.getCacheSizeBytes(id) + (1L shl 30))
  }

  @Test
  fun statFsOfNoSuchPathThrows() {
    assertThrows(IllegalArgumentException::class.java) { StatFs(File(context.filesDir, "no/such/folder").path) }
  }

  @Test
  fun spaceATestRegisteredWins() {
    val stats = robolectric("shadows.ShadowStatFs")
    stats.getMethod("registerStats", File::class.java, Int::class.java, Int::class.java, Int::class.java)
      .invoke(null, context.filesDir, 100, 20, 10)
    val fs = StatFs(context.filesDir.path)
    assertEquals(listOf(100L, 20L, 10L), listOf(fs.blockCountLong, fs.freeBlocksLong, fs.availableBlocksLong))
    // No block left is a value too: an app's "no room" path.
    stats.getMethod("registerStats", File::class.java, Int::class.java, Int::class.java, Int::class.java)
      .invoke(null, context.filesDir, 0, 0, 0)
    fs.restat(context.filesDir.path)
    assertEquals(0L, fs.availableBytes)
    stats.getMethod("unregisterStats", File::class.java).invoke(null, context.filesDir)
    fs.restat(context.filesDir.path)
    assertTrue(fs.availableBytes > 0)
  }

  // ActivityManager

  @Test fun processMemoryKeepsPidOrderAndReturnsSeparateEntries() {
    val pid = android.os.Process.myPid()
    val entries = activities.getProcessMemoryInfo(intArrayOf(pid, Int.MAX_VALUE, pid))
    assertEquals(3, entries.size)
    assertTrue(entries[0].totalPss > 0)
    assertEquals(0, entries[1].totalPss)
    assertEquals(entries[0].totalPss, entries[2].totalPss)
    assertTrue(entries[0] !== entries[2])
    assertTrue(activities.getProcessMemoryInfo(intArrayOf()).isEmpty())
  }

  private fun memory() = ActivityManager.MemoryInfo().also { activities.getMemoryInfo(it) }

  @Test
  fun memoryFiguresAgree() {
    val m = memory()
    assertFalse(m.lowMemory)
    assertTrue("available ${m.availMem} of ${m.totalMem}", m.availMem in m.threshold..m.totalMem)
    if (Build.VERSION.SDK_INT >= 34) assertTrue(m.advertisedMem >= m.totalMem)
  }

  @Test
  fun memoryATestSetWins() {
    shadow(activities, "setMemoryInfo", ActivityManager.MemoryInfo().apply { totalMem = 1000; availMem = 10; threshold = 20; lowMemory = true })
    val m = memory()
    assertEquals(listOf(1000L, 10L, 20L), listOf(m.totalMem, m.availMem, m.threshold))
    assertTrue(m.lowMemory)
  }

  @Test
  fun theConfigurationInfoIsTheDevices() {
    val info = activities.deviceConfigurationInfo
    val config = context.resources.configuration
    assertEquals(config.touchscreen, info.reqTouchScreen)
    assertEquals(config.keyboard, info.reqKeyboardType)
    assertEquals(config.navigation, info.reqNavigation)
    assertTrue("GLES 3 at least: ${info.glEsVersion}", info.reqGlEsVersion >= 0x30000)
  }

  @Test
  fun theConfigurationInfoFollowsTheDevice() {
    qualifiers("+notouch-qwerty-dpad")
    val info = activities.deviceConfigurationInfo
    assertEquals(Configuration.TOUCHSCREEN_NOTOUCH, info.reqTouchScreen)
    assertEquals(ConfigurationInfo.INPUT_FEATURE_FIVE_WAY_NAV or ConfigurationInfo.INPUT_FEATURE_HARD_KEYBOARD, info.reqInputFeatures)
  }

  @Test
  fun aConfigurationInfoATestSetWins() {
    shadow(activities, "setDeviceConfigurationInfo", ConfigurationInfo().apply { reqGlEsVersion = 0x20000 })
    assertEquals("2.0", activities.deviceConfigurationInfo.glEsVersion)
  }

  // Battery

  private fun sticky() = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))!!

  @Test
  fun theBatteryManagerAndTheBroadcastAgree() {
    val b = sticky()
    val percent = 100 * b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) / b.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
    assertEquals(percent, battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
    assertEquals(percent.toLong(), battery.getLongProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
    assertEquals(b.getIntExtra(BatteryManager.EXTRA_STATUS, -1), battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_STATUS))
    val icon = context.resources.getResourceEntryName(b.getIntExtra(BatteryManager.EXTRA_ICON_SMALL, 0))
    assertTrue(icon, icon.startsWith("stat_sys_battery"))
  }

  @Test
  @Suppress("DEPRECATION")
  fun theBatteryManagerFollowsABroadcast() {
    robolectric("RuntimeEnvironment")
    context.sendStickyBroadcast(Intent(sticky()).putExtra(BatteryManager.EXTRA_LEVEL, 12)
      .putExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_CHARGING))
    assertEquals(12, battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
    assertTrue(battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW) > 0)
  }

  @Test
  fun aBatteryPropertyATestSetWins() {
    shadow(battery, "setIntProperty", BatteryManager.BATTERY_PROPERTY_CAPACITY, 37)
    assertEquals(37, battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
    assertEquals(37L, battery.getLongProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
    // "Not supported", as a device without the counter says it.
    shadow(battery, "setLongProperty", BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER, Long.MIN_VALUE)
    assertEquals(Long.MIN_VALUE, battery.getLongProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER))
    shadow(battery, "setIsCharging", true)
    assertEquals(BatteryManager.BATTERY_STATUS_CHARGING, battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_STATUS))
  }

  // Install source

  @Test
  fun theAppWasInstalledByAdb() {
    val source = context.packageManager.getInstallSourceInfo(context.packageName)
    assertEquals("com.android.shell", source.initiatingPackageName)
    assertNull(source.installingPackageName)
    if (Build.VERSION.SDK_INT >= 33) assertEquals(PackageInstaller.PACKAGE_SOURCE_OTHER, source.packageSource)
    @Suppress("DEPRECATION")
    assertNull(context.packageManager.getInstallerPackageName(context.packageName))
    assertThrows(PackageManager.NameNotFoundException::class.java) { context.packageManager.getInstallSourceInfo("dev.apksim.no.such") }
  }

  @Test
  fun anInstallSourceATestSetWins() {
    val pm = context.packageManager
    val self = context.packageName
    robolectric("RuntimeEnvironment")
    pm.setInstallerPackageName(self, "com.example.store")
    assertEquals("com.example.store", pm.getInstallSourceInfo(self).installingPackageName)
    shadow(pm, "setInstallSourceInfo", self, "com.example.one", "com.example.two")
    assertEquals("com.example.two", pm.getInstallSourceInfo(self).installingPackageName)
    assertEquals("com.example.one", pm.getInstallSourceInfo(self).initiatingPackageName)
  }

  // UiModeManager

  @Test
  fun theUiModeFollowsTheDevice() {
    qualifiers("+night")
    assertEquals(UiModeManager.MODE_NIGHT_YES, uiMode.nightMode)
    qualifiers("+notnight")
    assertEquals(UiModeManager.MODE_NIGHT_NO, uiMode.nightMode)
    qualifiers("+television")
    assertEquals(Configuration.UI_MODE_TYPE_TELEVISION, uiMode.currentModeType)
  }

  @Test
  fun aUiModeTheAppOrATestSetWins() {
    qualifiers("+night")
    uiMode.nightMode = UiModeManager.MODE_NIGHT_AUTO
    assertEquals(UiModeManager.MODE_NIGHT_AUTO, uiMode.nightMode)
    uiMode.nightMode = UiModeManager.MODE_NIGHT_NO
    assertEquals(UiModeManager.MODE_NIGHT_NO, uiMode.nightMode)
    shadow(uiMode, "setCurrentModeType", Configuration.UI_MODE_TYPE_DESK)
    assertEquals(Configuration.UI_MODE_TYPE_DESK, uiMode.currentModeType)
  }

  // ViewConfiguration

  @Test
  fun aMenuKeyATestSetWins() {
    val config = ViewConfiguration.get(context)
    val set = robolectric("shadows.ShadowViewConfiguration").getMethod("setHasPermanentMenuKey", Boolean::class.java)
    assertFalse(config.hasPermanentMenuKey())
    set.invoke(null, true)
    try {
      assertTrue(config.hasPermanentMenuKey())
    } finally {
      set.invoke(null, false)
    }
  }

  // Restrictions, translation

  @Test
  fun restrictionsATestSetWin() {
    val manager = context.getSystemService(RestrictionsManager::class.java)
    assertTrue(manager.applicationRestrictions.isEmpty)
    shadow(manager, "setApplicationRestrictions", Bundle().apply { putString("server", "example") })
    assertEquals("example", manager.applicationRestrictions.getString("server"))
    if (Build.VERSION.SDK_INT >= 33) assertEquals(listOf("example"), manager.applicationRestrictionsPerAdmin.map { it.getString("server") })
  }

  /** A device with no translation service: each request is refused at once, where nothing answered for the framework's 60 s. */
  @Test
  fun translationIsRefusedAtOnce() {
    robolectric("RuntimeEnvironment")
    val manager = context.getSystemService(TranslationManager::class.java)
    val start = System.nanoTime()
    assertNull(manager.onDeviceTranslationSettingsActivityIntent)
    assertTrue(manager.getOnDeviceTranslationCapabilities(TranslationSpec.DATA_FORMAT_TEXT, TranslationSpec.DATA_FORMAT_TEXT).isEmpty())
    val spec = { tag: String -> TranslationSpec(android.icu.util.ULocale(tag), TranslationSpec.DATA_FORMAT_TEXT) }
    val answered = CountDownLatch(1)
    var translator: Translator? = null
    manager.createOnDeviceTranslator(TranslationContext.Builder(spec("en"), spec("fr")).build(), { it.run() }) {
      translator = it
      answered.countDown()
    }
    assertTrue("createOnDeviceTranslator answered", answered.await(5, TimeUnit.SECONDS))
    assertNull(translator)
    assertTrue(TimeUnit.NANOSECONDS.toSeconds(System.nanoTime() - start) < 10)
  }

  @Test
  fun anInstallerSessionCallbackMayBeRegistered() {
    assumeTrue("on a device only the launcher may", Build.FINGERPRINT == "robolectric")
    val apps = context.getSystemService(android.content.pm.LauncherApps::class.java)
    val callback = object : PackageInstaller.SessionCallback() {
      override fun onCreated(sessionId: Int) {}
      override fun onBadgingChanged(sessionId: Int) {}
      override fun onActiveChanged(sessionId: Int, active: Boolean) {}
      override fun onProgressChanged(sessionId: Int, progress: Float) {}
      override fun onFinished(sessionId: Int, success: Boolean) {}
    }
    apps.registerPackageInstallerSessionCallback({ it.run() }, callback)
    apps.unregisterPackageInstallerSessionCallback(callback)
  }
}
