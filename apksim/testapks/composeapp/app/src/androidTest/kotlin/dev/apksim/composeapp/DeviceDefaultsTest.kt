package dev.apksim.composeapp

import android.Manifest
import android.app.ActivityManager
import android.app.AlarmManager
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.database.ContentObserver
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.SystemClock
import android.provider.Settings
import android.system.Os
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.BufferedReader
import java.io.File
import java.io.FileReader
import java.util.Collections
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeNoException
import org.junit.Assume.assumeTrue
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/**
 * What a device has before an app starts, where the device-difference probe cannot look: that the default settings, the
 * sticky broadcasts, the process's own facts, and the notification and exact-alarm answers follow a change, and that a
 * value a test sets itself wins over apksim's (those parts are apksim's alone, and skipped on a device).
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class DeviceDefaultsTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val resolver = context.contentResolver
  private val notifications get() = context.getSystemService(NotificationManager::class.java)
  private val alarms get() = context.getSystemService(AlarmManager::class.java)
  private val onApksim = Build.FINGERPRINT == "robolectric"

  private fun shell(command: String): String {
    val pfd = instrumentation.uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString() }
  }

  private fun waitFor(what: String, done: () -> Boolean) {
    val deadline = System.currentTimeMillis() + 10_000
    while (!done()) {
      assertTrue("timed out waiting for $what", System.currentTimeMillis() < deadline)
      instrumentation.waitForIdleSync()
      Thread.sleep(20)
    }
  }

  /** Robolectric's shadow class or the shadow of [of]: what a suite that also runs on Robolectric sets values with. */
  private fun shadowClass(name: String): Class<*> = try {
    Class.forName("org.robolectric.shadows.$name", true, Settings::class.java.classLoader)
  } catch (e: ClassNotFoundException) {
    assumeNoException("a device has no shadows", e)
    throw e
  }

  private fun shadowOf(of: Any): Any {
    shadowClass("ShadowSettings")
    return Class.forName("org.robolectric.shadow.api.Shadow", true, Settings::class.java.classLoader)
      .getMethod("extract", Any::class.java).invoke(null, of)!!
  }

  @Test
  fun a_aSettingWrittenReplacesTheDefaultAndTellsItsObservers() {
    val before = Settings.System.getInt(resolver, Settings.System.SCREEN_BRIGHTNESS)  // throws if there is none
    val heard = Collections.synchronizedList(mutableListOf<Uri?>())
    val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
      override fun onChange(selfChange: Boolean, uri: Uri?) { heard += uri }
    }
    resolver.registerContentObserver(Settings.System.getUriFor(Settings.System.SCREEN_BRIGHTNESS), false, observer)
    try {
      val wanted = if (before == 57) 58 else 57
      shell("settings put system screen_brightness $wanted")
      waitFor("the observer") { heard.isNotEmpty() }
      assertEquals(wanted, Settings.System.getInt(resolver, Settings.System.SCREEN_BRIGHTNESS))
    } finally {
      resolver.unregisterContentObserver(observer)
      shell("settings put system screen_brightness $before")
    }
  }

  @Test
  fun b_theNextTestStartsWithTheDefaultsAgain() {
    assumeTrue("a device keeps its settings", onApksim)
    assertEquals(102, Settings.System.getInt(resolver, Settings.System.SCREEN_BRIGHTNESS))
  }

  @Test
  fun theRadiosSettingsFollowThem() {
    assumeTrue("apksim's radio commands", onApksim)
    assumeTrue("launched with the default radios", InstrumentationRegistry.getArguments().getString("radios") != "launch")
    fun settings() = listOf(Settings.Global.WIFI_ON, "mobile_data", Settings.Global.AIRPLANE_MODE_ON)
      .map { Settings.Global.getInt(resolver, it) }
    val airplane = Collections.synchronizedList(mutableListOf<Boolean>())
    val receiver = object : BroadcastReceiver() {
      override fun onReceive(c: Context, i: Intent) { airplane += i.getBooleanExtra("state", false) }
    }
    context.registerReceiver(receiver, IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED))
    try {
      assertEquals(listOf(1, 0, 0), settings())
      shell("apksim network wifi off")
      waitFor("Wi-Fi off, which is not airplane mode") { settings() == listOf(0, 0, 0) }
      shell("apksim network cellular on")
      waitFor("mobile data on") { settings() == listOf(0, 1, 0) }
      assertEquals(emptyList<Boolean>(), airplane.toList())
      shell("apksim network offline")
      waitFor("airplane mode") { settings() == listOf(0, 1, 1) && airplane.toList() == listOf(true) }
      shell("apksim network online")
      waitFor("no airplane mode") { settings() == listOf(0, 1, 0) && airplane.toList() == listOf(true, false) }
    } finally {
      context.unregisterReceiver(receiver)
      shell("apksim network online")
      shell("apksim network cellular off")
      shell("apksim network wifi on")
    }
  }

  /** Switching Wi-Fi leaves airplane mode alone: no broadcast, and a value set for it stays. */
  @Test
  fun aRadioChangesItsOwnSettingOnly() {
    assumeTrue("apksim's radio commands, and a device lets no app write these", onApksim)
    assumeTrue("launched with the default radios", InstrumentationRegistry.getArguments().getString("radios") != "launch")
    val airplane = Collections.synchronizedList(mutableListOf<Boolean>())
    val receiver = object : BroadcastReceiver() {
      override fun onReceive(c: Context, i: Intent) { airplane += i.getBooleanExtra("state", false) }
    }
    context.registerReceiver(receiver, IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED))
    try {
      Settings.Global.putInt(resolver, Settings.Global.AIRPLANE_MODE_ON, 1)
      Settings.Global.putInt(resolver, "mobile_data", 1)
      shell("apksim network wifi off")
      waitFor("Wi-Fi off") { Settings.Global.getInt(resolver, Settings.Global.WIFI_ON) == 0 }
      instrumentation.waitForIdleSync()
      assertEquals(1, Settings.Global.getInt(resolver, Settings.Global.AIRPLANE_MODE_ON))
      assertEquals(1, Settings.Global.getInt(resolver, "mobile_data"))
      assertEquals(emptyList<Boolean>(), airplane.toList())
    } finally {
      context.unregisterReceiver(receiver)
      shell("apksim network wifi on")
    }
  }

  /** An SDK reads settings while its base context is attached, before any provider or onCreate. */
  @Test
  fun theSettingsAreThereInAttachBaseContext() {
    assertTrue("${ComposeApp.brightnessAtAttach}", ComposeApp.brightnessAtAttach != null)
  }

  /** A TV is one in Application.onCreate already (this suite with --device tv, too). */
  @Test
  fun theDeviceIsItselfInOnCreate() {
    assertEquals(ComposeApp.describeUi(context), ComposeApp.uiAtCreate)
  }

  /** Crash SDKs tell the app's main process by this file. */
  @Test
  fun procCmdlineNamesTheProcess() {
    for (who in listOf("self", "${Process.myPid()}")) {
      val name = BufferedReader(FileReader("/proc/$who/cmdline")).use { it.readLine() }.trim { it <= ' ' }
      assertEquals(who, context.applicationInfo.processName, name)
      assertEquals(who, name, File("/proc/$who/cmdline").readText().substringBefore('\u0000'))
    }
  }

  @Test
  fun theRingerModeIsStickyAndFollowsAudioManager() {
    val filter = IntentFilter(AudioManager.RINGER_MODE_CHANGED_ACTION)
    fun last() = context.registerReceiver(null, filter)!!.getIntExtra(AudioManager.EXTRA_RINGER_MODE, -1)
    val audio = context.getSystemService(AudioManager::class.java)
    val before = audio.ringerMode
    assertEquals(before, last())
    val heard = Collections.synchronizedList(mutableListOf<Int>())
    val receiver = object : BroadcastReceiver() {
      override fun onReceive(c: Context, i: Intent) { heard += i.getIntExtra(AudioManager.EXTRA_RINGER_MODE, -1) }
    }
    val other = if (before == AudioManager.RINGER_MODE_NORMAL) AudioManager.RINGER_MODE_VIBRATE else AudioManager.RINGER_MODE_NORMAL
    context.registerReceiver(receiver, filter)
    try {
      waitFor("the sticky one") { heard.toList() == listOf(before) }
      audio.ringerMode = other
      waitFor("the change") { heard.toList() == listOf(before, other) }
      assertEquals(other, last())
    } finally {
      context.unregisterReceiver(receiver)
      audio.ringerMode = before
    }
  }

  /** The pid is the one native code sees, names the app's entry among the running processes, and its permissions hold. */
  @Test
  fun theProcessKnowsItself() {
    assertEquals(Os.getpid(), Process.myPid())
    val me = context.getSystemService(ActivityManager::class.java).runningAppProcesses.single { it.pid == Process.myPid() }
    assertEquals(context.applicationInfo.processName, me.processName)
    assertEquals(0, context.checkPermission(Manifest.permission.INTERNET, Process.myPid(), Process.myUid()))
    assertTrue(Process.getStartRequestedUptimeMillis() <= Process.getStartUptimeMillis())
    assertTrue(Process.getStartUptimeMillis() <= SystemClock.uptimeMillis())
    assertTrue(Process.getStartElapsedRealtime() <= SystemClock.elapsedRealtime())
  }

  @Test
  fun cpuTimeGrowsWithWork() {
    val before = Process.getElapsedCpuTime()
    var x = 0L
    val deadline = System.nanoTime() + 5_000_000_000
    while (Process.getElapsedCpuTime() < before + 50 && System.nanoTime() < deadline) for (i in 0 until 1_000_000) x += i xor x.toInt()
    assertTrue("$before to ${Process.getElapsedCpuTime()} ($x)", Process.getElapsedCpuTime() >= before + 50)
  }

  /** Granted while it runs, as the permission dialog does. Not revoked after: a device kills the process for that. */
  @Test
  fun notificationsFollowTheirPermission() {
    // Below target 33 notifications are on without the permission (the target-28 build).
    val asks = context.applicationInfo.targetSdkVersion >= 33
    if (asks && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != 0) {
      assertFalse(notifications.areNotificationsEnabled())
      assertEquals(NotificationManager.IMPORTANCE_NONE, notifications.importance)
    }
    instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.POST_NOTIFICATIONS)
    waitFor("the grant") { notifications.areNotificationsEnabled() }
    assertEquals(NotificationManager.IMPORTANCE_DEFAULT, notifications.importance)
  }

  @Test
  fun whatATestSetsOnNotificationManagerWins() {
    val shadow = shadowOf(notifications)
    fun set(name: String, type: Class<*>, value: Any) = shadow.javaClass.getMethod(name, type).invoke(shadow, value)
    for (on in listOf(true, false)) {
      set("setNotificationsEnabled", Boolean::class.java, on)
      assertEquals(on, notifications.areNotificationsEnabled())
    }
    instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.POST_NOTIFICATIONS)
    assertFalse(notifications.areNotificationsEnabled())
    for (importance in listOf(NotificationManager.IMPORTANCE_HIGH, NotificationManager.IMPORTANCE_NONE)) {
      set("setImportance", Int::class.java, importance)
      assertEquals(importance, notifications.importance)
    }
  }

  @Test
  fun aPolicyAndFilterTheAppSetsAreReadBack() {
    assumeTrue("a device asks for Do Not Disturb access first", onApksim)
    val mine = NotificationManager.Policy(NotificationManager.Policy.PRIORITY_CATEGORY_ALARMS, 0, 0)
    notifications.notificationPolicy = mine
    assertEquals(mine, notifications.notificationPolicy)
    assertEquals(mine, notifications.consolidatedNotificationPolicy)
    notifications.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_PRIORITY)
    assertEquals(1, Settings.Global.getInt(resolver, "zen_mode"))
    notifications.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_ALL)
    assertEquals(0, Settings.Global.getInt(resolver, "zen_mode"))
  }

  /** The app asks for neither exact-alarm permission, so it may not (device, API 33+); a test may say it may. */
  @Test
  fun exactAlarmsNeedAPermissionUnlessATestAllowsThem() {
    assertEquals(context.applicationInfo.targetSdkVersion < 31, alarms.canScheduleExactAlarms())
    shadowClass("ShadowAlarmManager").getMethod("setCanScheduleExactAlarms", Boolean::class.java).invoke(null, true)
    assertTrue(alarms.canScheduleExactAlarms())
  }

  @Test
  fun aStorageFolderATestAddsJoinsTheDevicesOwn() {
    val own = File(Environment.getExternalStorageDirectory(), "Android/obb/${context.packageName}")
    assertEquals(listOf(own), context.obbDirs.toList())
    assertEquals(own, context.obbDir)
    assertFalse(Environment.isExternalStorageManager())
    shadowClass("ShadowEnvironment").getMethod("addExternalDir", String::class.java).invoke(null, "card")
    assertEquals(2, context.obbDirs.size)
    assertEquals(own, context.obbDir)
  }
}
