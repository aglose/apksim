package dev.apksim.composeapp.upgrade

import android.Manifest
import android.R as AndroidR
import android.app.Activity
import android.app.ActivityManager
import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationChannelGroup
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.content.res.Configuration
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.hardware.display.DisplayManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.LocaleList
import android.os.PersistableBundle
import android.os.Process
import android.os.SystemClock
import android.os.VibratorManager
import android.view.Display
import android.view.LayoutInflater
import android.view.Surface
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityManager
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import dev.apksim.composeapp.MainActivity
import dev.apksim.composeapp.R
import dev.apksim.composeapp.SecondActivity
import dev.apksim.composeapp.TripSyncJob
import java.util.Locale
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The system services an app asks a Context for: each is the documented class by name and by class, belongs to the
 * context that gave it, and does its part in a screen (SystemServiceRegistry registers them differently in Android 17).
 */
@RunWith(AndroidJUnit4::class)
class SystemServicesUpgradeTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val device = UiDevice.getInstance(instrumentation)
  private val app = instrumentation.targetContext.applicationContext as Application
  private val cleanup = ArrayDeque<() -> Unit>()

  @After
  fun restore() {
    while (cleanup.isNotEmpty()) cleanup.removeLast()()
  }

  private fun <T> onMain(block: () -> T): T {
    var result: Result<T>? = null
    instrumentation.runOnMainSync { result = runCatching(block) }
    return result!!.getOrThrow()
  }

  private fun poll(what: String, timeoutMs: Long = 8_000, condition: () -> Boolean) {
    val end = SystemClock.uptimeMillis() + timeoutMs
    while (!onMain(condition)) {
      assertTrue("timed out waiting for $what", SystemClock.uptimeMillis() < end)
      SystemClock.sleep(20)
    }
  }

  private inline fun <reified T : Any> service(context: Context = app): T = context.getSystemService(T::class.java)

  /** [block] with a resumed SecondActivity that has the window focus. */
  private fun withActivity(block: (ActivityScenario<SecondActivity>, SecondActivity) -> Unit) {
    ActivityScenario.launch(SecondActivity::class.java).use { scenario ->
      lateinit var activity: SecondActivity
      scenario.onActivity { activity = it }
      poll("the window focus") { activity.hasWindowFocus() }
      block(scenario, activity)
    }
  }

  // ---- The registry

  private val services = listOf(
    Context.ACCESSIBILITY_SERVICE to AccessibilityManager::class.java,
    Context.ACCOUNT_SERVICE to android.accounts.AccountManager::class.java,
    Context.ACTIVITY_SERVICE to ActivityManager::class.java,
    Context.ALARM_SERVICE to android.app.AlarmManager::class.java,
    Context.APP_OPS_SERVICE to android.app.AppOpsManager::class.java,
    Context.APPWIDGET_SERVICE to android.appwidget.AppWidgetManager::class.java,
    Context.AUDIO_SERVICE to AudioManager::class.java,
    Context.BATTERY_SERVICE to android.os.BatteryManager::class.java,
    Context.BIOMETRIC_SERVICE to android.hardware.biometrics.BiometricManager::class.java,
    Context.BLUETOOTH_SERVICE to android.bluetooth.BluetoothManager::class.java,
    Context.CAMERA_SERVICE to android.hardware.camera2.CameraManager::class.java,
    Context.CAPTIONING_SERVICE to android.view.accessibility.CaptioningManager::class.java,
    Context.CLIPBOARD_SERVICE to ClipboardManager::class.java,
    Context.COMPANION_DEVICE_SERVICE to android.companion.CompanionDeviceManager::class.java,
    Context.CONNECTIVITY_SERVICE to android.net.ConnectivityManager::class.java,
    Context.CREDENTIAL_SERVICE to android.credentials.CredentialManager::class.java,
    Context.CROSS_PROFILE_APPS_SERVICE to android.content.pm.CrossProfileApps::class.java,
    Context.DEVICE_POLICY_SERVICE to android.app.admin.DevicePolicyManager::class.java,
    Context.DISPLAY_SERVICE to DisplayManager::class.java,
    Context.DOWNLOAD_SERVICE to android.app.DownloadManager::class.java,
    Context.DROPBOX_SERVICE to android.os.DropBoxManager::class.java,
    Context.GRAMMATICAL_INFLECTION_SERVICE to android.app.GrammaticalInflectionManager::class.java,
    Context.INPUT_METHOD_SERVICE to InputMethodManager::class.java,
    Context.INPUT_SERVICE to android.hardware.input.InputManager::class.java,
    Context.JOB_SCHEDULER_SERVICE to JobScheduler::class.java,
    Context.KEYGUARD_SERVICE to android.app.KeyguardManager::class.java,
    Context.LAUNCHER_APPS_SERVICE to android.content.pm.LauncherApps::class.java,
    Context.LAYOUT_INFLATER_SERVICE to LayoutInflater::class.java,
    Context.LOCALE_SERVICE to android.app.LocaleManager::class.java,
    Context.LOCATION_SERVICE to android.location.LocationManager::class.java,
    Context.MEDIA_METRICS_SERVICE to android.media.metrics.MediaMetricsManager::class.java,
    Context.MEDIA_PROJECTION_SERVICE to android.media.projection.MediaProjectionManager::class.java,
    Context.MEDIA_ROUTER_SERVICE to android.media.MediaRouter::class.java,
    Context.MEDIA_SESSION_SERVICE to android.media.session.MediaSessionManager::class.java,
    Context.NOTIFICATION_SERVICE to NotificationManager::class.java,
    Context.NSD_SERVICE to android.net.nsd.NsdManager::class.java,
    Context.POWER_SERVICE to android.os.PowerManager::class.java,
    Context.PRINT_SERVICE to android.print.PrintManager::class.java,
    Context.RESTRICTIONS_SERVICE to android.content.RestrictionsManager::class.java,
    Context.ROLE_SERVICE to android.app.role.RoleManager::class.java,
    Context.SEARCH_SERVICE to android.app.SearchManager::class.java,
    Context.SENSOR_SERVICE to android.hardware.SensorManager::class.java,
    Context.SHORTCUT_SERVICE to ShortcutManager::class.java,
    Context.STATUS_BAR_SERVICE to android.app.StatusBarManager::class.java,
    Context.STORAGE_SERVICE to android.os.storage.StorageManager::class.java,
    Context.STORAGE_STATS_SERVICE to android.app.usage.StorageStatsManager::class.java,
    Context.SYSTEM_HEALTH_SERVICE to android.os.health.SystemHealthManager::class.java,
    Context.TELECOM_SERVICE to android.telecom.TelecomManager::class.java,
    Context.TELEPHONY_SERVICE to android.telephony.TelephonyManager::class.java,
    Context.TELEPHONY_SUBSCRIPTION_SERVICE to android.telephony.SubscriptionManager::class.java,
    Context.TEXT_CLASSIFICATION_SERVICE to android.view.textclassifier.TextClassificationManager::class.java,
    Context.TEXT_SERVICES_MANAGER_SERVICE to android.view.textservice.TextServicesManager::class.java,
    Context.UI_MODE_SERVICE to android.app.UiModeManager::class.java,
    Context.USAGE_STATS_SERVICE to android.app.usage.UsageStatsManager::class.java,
    Context.USB_SERVICE to android.hardware.usb.UsbManager::class.java,
    Context.USER_SERVICE to android.os.UserManager::class.java,
    Context.VIBRATOR_MANAGER_SERVICE to VibratorManager::class.java,
    Context.VIBRATOR_SERVICE to android.os.Vibrator::class.java,
    Context.WALLPAPER_SERVICE to android.app.WallpaperManager::class.java,
    Context.WIFI_SERVICE to android.net.wifi.WifiManager::class.java,
    Context.WINDOW_SERVICE to WindowManager::class.java,
    "autofill" to android.view.autofill.AutofillManager::class.java,
  )

  /** By name, by class and the class's name agree, and an Activity and the Application each give the same object again. */
  @Test
  fun everyServiceIsItsClassByNameAndByClass() {
    withActivity { _, activity ->
      val wrong = onMain {
        services.flatMap { (name, type) ->
          buildList {
            for (context in listOf(activity, app)) {
              val where = "$name of ${context.javaClass.simpleName}"
              val byName = try { context.getSystemService(name) } catch (e: Exception) { add("$where throws $e"); continue }
              if (!type.isInstance(byName)) add("$where is ${byName?.javaClass?.name}, not ${type.name}")
              else if (context.getSystemService(type) !== byName) add("$where is another object by class")
              else if (context.getSystemService(name) !== byName) add("$where is another object the second time")
              if (context.getSystemServiceName(type) != name) add("${type.name} is named ${context.getSystemServiceName(type)}, not $name")
            }
          }
        }
      }
      assertEquals(emptyList<String>(), wrong)
      assertNull(activity.getSystemService("upg_no_such_service"))
      assertNull(activity.getSystemServiceName(String::class.java))
    }
  }

  /**
   * "serial" is the name of the platform's newest SerialManager and of the one it replaces, where there are two, and
   * gives the newest, or null where an app may not have it (always on apksim, where this checks the names only). The
   * classes are not in every SDK, so they are looked up.
   */
  @Test
  fun bothSerialManagersAreNamedSerial() {
    val types = listOf("android.hardware.serial.SerialManager", "android.hardware.SerialManager")
      .mapNotNull { runCatching { Class.forName(it) }.getOrNull() }
    withActivity { _, activity ->
      for (context in listOf(activity, app)) {
        for (type in types) assertEquals("$type", "serial", context.getSystemServiceName(type))
        val serial = context.getSystemService("serial")
        assertTrue("$serial is no ${types.first()}", serial == null || types.first().isInstance(serial))
        for (type in types) assertSame("$type", serial, context.getSystemService(type))
      }
    }
  }

  /** Services with a context of their own: an activity's inflater and window manager are its own, not the app's. */
  @Test
  fun anActivitysInflaterAndWindowManagerAreItsOwn() {
    withActivity { scenario, activity ->
      onMain {
        val inflater = service<LayoutInflater>(activity)
        assertSame(activity, inflater.context)
        assertSame(inflater, activity.layoutInflater)
        assertNotSame(inflater, service<LayoutInflater>())
        assertSame(activity.windowManager, service<WindowManager>(activity))
        assertNotSame(activity.windowManager, service<WindowManager>())
        val themed = android.view.ContextThemeWrapper(activity, AndroidR.style.Theme_Material)
        assertSame(themed, LayoutInflater.from(themed).context)
        fun textColour(i: LayoutInflater) =
          (i.inflate(AndroidR.layout.simple_list_item_1, FrameLayout(i.context), false) as TextView).currentTextColor
        assertTrue("dark text on the light theme", android.graphics.Color.luminance(textColour(inflater)) < 0.2f)
        assertTrue("light text on the dark theme", android.graphics.Color.luminance(textColour(LayoutInflater.from(themed))) > 0.8f)
      }
      scenario.recreate()
      scenario.onActivity {
        assertNotSame(activity, it)
        assertSame("the new instance has an inflater of its own", it, service<LayoutInflater>(it).context)
      }
    }
  }

  /** Contexts made for other languages inflate in that language and direction; the activity keeps its own. */
  @Test
  fun aConfigurationContextsInflaterUsesItsLanguageAndDirection() {
    withActivity { _, activity ->
      val rows = mutableMapOf<String, TextView>()
      val words = mapOf("en-US" to "Cancel", "fr-FR" to "Annuler", "ar-EG" to "إلغاء")
      onMain {
        val column = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL; setPadding(0, 200, 0, 0) }
        for (tag in words.keys) {
          val context = activity.createConfigurationContext(
            Configuration(activity.resources.configuration).apply { setLocale(Locale.forLanguageTag(tag)) })
          val row = LinearLayout(context).apply { layoutDirection = context.resources.configuration.layoutDirection }
          val text = LayoutInflater.from(context).inflate(AndroidR.layout.simple_list_item_1, row, false) as TextView
          text.setText(AndroidR.string.cancel)
          row.addView(View(context), LinearLayout.LayoutParams(80, 80))
          row.addView(text, LinearLayout.LayoutParams(300, 80).apply { marginStart = 32 })
          column.addView(row)
          rows[tag] = text
        }
        activity.setContentView(column)
      }
      for (word in words.values) assertNotNull(word, device.wait(Until.findObject(By.text(word)), 8_000))
      onMain {
        for ((tag, text) in rows) {
          val row = text.parent as View; val lead = (row as LinearLayout).getChildAt(0)
          assertEquals(tag, text.resources.configuration.locales[0].toLanguageTag())
          if (tag == "ar-EG") {
            assertEquals("$tag starts at the right", row.width, lead.right)
            assertEquals("32px before the text", 32, lead.left - text.right)
          } else {
            assertEquals("$tag starts at the left", 0, lead.left)
            assertEquals("32px before the text", 32, text.left - lead.right)
          }
        }
        assertEquals("Cancel", activity.getString(AndroidR.string.cancel))
      }
    }
  }

  // ---- The clipboard

  @Test
  fun aCopiedUriReadsOnlyTheTextTheProviderShares() {
    val item = ClipData.Item(Uri.parse("content://${app.packageName}.shared/excerpt"))
    assertEquals("the test", item.coerceToText(app).toString())
  }

  /** Text copied through one context's ClipboardManager is pasted by an EditText, over its selection; listeners hear it. */
  @Test
  fun copiedTextIsPastedIntoAField() {
    withActivity { _, activity ->
      val clipboard = service<ClipboardManager>(activity)
      cleanup += { onMain { clipboard.clearPrimaryClip() } }
      var changes = 0
      val listener = ClipboardManager.OnPrimaryClipChangedListener { changes++ }
      val field = onMain {
        EditText(activity).also {
          activity.setContentView(it)
          it.requestFocus()
          it.setText("one two three")
          it.setSelection(4, 7)
          clipboard.addPrimaryClipChangedListener(listener)
          clipboard.setPrimaryClip(ClipData.newPlainText("a label", "TWO"))
        }
      }
      poll("the clip listener") { changes > 0 }
      var heard = 0
      onMain {
        val seen = service<ClipboardManager>()
        assertTrue(seen.hasPrimaryClip())
        assertEquals("a label", seen.primaryClipDescription!!.label)
        assertTrue(seen.primaryClipDescription!!.hasMimeType(ClipDescription.MIMETYPE_TEXT_PLAIN))
        assertTrue(field.onTextContextMenuItem(AndroidR.id.paste))
        assertEquals("one TWO three", field.text.toString())
        assertEquals(7, field.selectionEnd)
        heard = changes
        field.setSelection(0, 3)
        assertTrue(field.onTextContextMenuItem(AndroidR.id.cut))
        assertEquals(" TWO three", field.text.toString())
        assertEquals("one", clipboard.primaryClip!!.getItemAt(0).text.toString())
      }
      poll("the listener to hear the cut") { changes > heard }
      onMain { clipboard.removePrimaryClipChangedListener(listener) }
    }
  }

  // ---- Device state

  /** The music volume moves one step at a time inside its range, and focus is granted then given up. */
  @Test
  fun theAudioManagerStepsTheVolumeAndGrantsFocus() {
    val audio = service<AudioManager>()
    val stream = AudioManager.STREAM_MUSIC
    val before = audio.getStreamVolume(stream)
    cleanup += { audio.setStreamVolume(stream, before, 0) }
    val max = audio.getStreamMaxVolume(stream)
    assertTrue("min ${audio.getStreamMinVolume(stream)} max $max", audio.getStreamMinVolume(stream) == 0 && max > 4)
    audio.setStreamVolume(stream, 3, 0)
    poll("volume 3") { audio.getStreamVolume(stream) == 3 }
    audio.adjustStreamVolume(stream, AudioManager.ADJUST_RAISE, 0)
    poll("volume 4") { audio.getStreamVolume(stream) == 4 }
    audio.setStreamVolume(stream, max, 0)
    poll("the maximum") { audio.getStreamVolume(stream) == max }
    audio.adjustStreamVolume(stream, AudioManager.ADJUST_RAISE, 0)
    assertEquals("no louder than the maximum", max, audio.getStreamVolume(stream))
    assertEquals(AudioManager.MODE_NORMAL, audio.mode)
    val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
      .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build())
      .setOnAudioFocusChangeListener {}
      .build()
    withActivity { _, _ ->
      assertEquals(AudioManager.AUDIOFOCUS_REQUEST_GRANTED, audio.requestAudioFocus(request))
      assertEquals(AudioManager.AUDIOFOCUS_REQUEST_GRANTED, audio.abandonAudioFocusRequest(request))
    }
  }

  /** The default display is the activity's own; turned on its side, a listener hears it and its bounds swap. */
  @Test
  fun theDisplayManagerReportsTheDisplayAndItsRotation() {
    cleanup += { device.setOrientationNatural(); device.unfreezeRotation() }
    val displays = service<DisplayManager>()
    val default = displays.getDisplay(Display.DEFAULT_DISPLAY)
    withActivity { scenario, _ ->
      var upright: Rect? = null
      fun bounds(): Rect {
        lateinit var bounds: Rect
        scenario.onActivity { a ->
          assertEquals(a.display.displayId, default.displayId)
          bounds = service<WindowManager>(a).maximumWindowMetrics.bounds
        }
        return bounds
      }
      // A rotation another process asked for may still land here, so ask again until the display stays upright.
      for (attempt in 1..5) {
        device.setOrientationNatural()
        instrumentation.waitForIdleSync()
        upright = bounds()
        if (default.rotation == Surface.ROTATION_0 && upright.height() > upright.width()) break
        SystemClock.sleep(200)
      }
      assertEquals(Surface.ROTATION_0, default.rotation)
      assertEquals(listOf(Display.DEFAULT_DISPLAY), displays.displays.map { it.displayId })
      assertNull(displays.getDisplay(4242))
      var turned = false
      val listener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) {}
        override fun onDisplayRemoved(id: Int) {}
        override fun onDisplayChanged(id: Int) { if (id == Display.DEFAULT_DISPLAY && default.rotation == Surface.ROTATION_90) turned = true }
      }
      onMain { displays.registerDisplayListener(listener, null) }
      cleanup += { displays.unregisterDisplayListener(listener) }
      device.setOrientationLeft()
      poll("the listener") { turned }
      assertEquals(upright!!.height() to upright.width(), bounds().let { it.width() to it.height() })
    }
  }

  /** The app in front: its own process is foreground, and the screen is on and unlocked. */
  @Test
  fun anAppInFrontIsForegroundOnAnUnlockedScreen() {
    withActivity { _, activity ->
      val me = service<ActivityManager>(activity).runningAppProcesses.single { it.pid == Process.myPid() }
      assertEquals(app.packageName, me.processName)
      assertEquals(ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND, me.importance)
      assertTrue(app.packageName in me.pkgList)
      assertTrue(service<android.os.PowerManager>().isInteractive)
      assertFalse(service<android.app.KeyguardManager>().isKeyguardLocked)
    }
  }

  /** The system's languages, first the one the device's properties name, and an app's own (none by default). */
  @Test
  fun theLocaleManagerHasTheSystemsLanguages() {
    val locales = service<android.app.LocaleManager>()
    assertEquals(LocaleList.getEmptyLocaleList(), locales.applicationLocales)
    assertEquals(android.content.res.Resources.getSystem().configuration.locales, locales.systemLocales)
    fun property(name: String) =
      android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand("getprop $name"))
        .use { it.readBytes().decodeToString().trim() }
    // The first is empty until a language is chosen, the second is what the device was made with.
    val language = property("persist.sys.locale").ifEmpty { property("ro.product.locale") }
    assertEquals(language, locales.systemLocales[0].toLanguageTag())
  }

  // ---- Notifications, shortcuts, jobs

  private val notifications = service<NotificationManager>()

  private fun allowNotifications() =
    instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.POST_NOTIFICATIONS)

  private fun channel(id: String, importance: Int, change: NotificationChannel.() -> Unit = {}) {
    notifications.createNotificationChannel(NotificationChannel(id, "Name of $id", importance).apply(change))
    cleanup += { notifications.deleteNotificationChannel(id) }
  }

  /**
   * Channels keep what they were created with: a second create can lower the importance and rename, never raise it. A
   * posted notification is active with its content until cancelled by its tag and id.
   */
  @Test
  fun aPostedNotificationIsActiveInItsChannel() {
    allowNotifications()
    notifications.createNotificationChannelGroup(NotificationChannelGroup("upg_group", "A group"))
    cleanup += { notifications.deleteNotificationChannelGroup("upg_group") }
    channel("upg_news", NotificationManager.IMPORTANCE_LOW) { group = "upg_group"; description = "What is new"; setShowBadge(false) }
    channel("upg_news", NotificationManager.IMPORTANCE_HIGH) { name = "Renamed" }
    val made = notifications.getNotificationChannel("upg_news")
    assertEquals("Renamed", made.name)
    assertEquals(NotificationManager.IMPORTANCE_LOW, made.importance)
    assertEquals("upg_group", made.group)
    assertFalse(made.canShowBadge())
    assertEquals("A group", notifications.getNotificationChannelGroup("upg_group").name)

    val opens = PendingIntent.getActivity(app, 31, Intent(app, SecondActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
    fun notification(title: String) = Notification.Builder(app, "upg_news")
      .setSmallIcon(AndroidR.drawable.ic_dialog_info).setContentTitle(title).setContentText("Text of $title")
      .setCategory(Notification.CATEGORY_REMINDER).setContentIntent(opens).setAutoCancel(true).build()
    fun active() = notifications.activeNotifications.filter { it.notification.channelId == "upg_news" }
      .map { "${it.tag}/${it.id} ${it.notification.extras.getCharSequence(Notification.EXTRA_TITLE)}" }.sorted()
    assertTrue(notifications.areNotificationsEnabled())
    notifications.notify(7, notification("first"))
    notifications.notify("tag", 7, notification("second"))
    poll("both notifications") { active() == listOf("null/7 first", "tag/7 second") }
    notifications.notify(7, notification("first again"))
    poll("the update") { active() == listOf("null/7 first again", "tag/7 second") }
    val sbn = notifications.activeNotifications.single { it.tag == "tag" }
    assertEquals(app.packageName, sbn.packageName)
    assertEquals("Text of second", sbn.notification.extras.getCharSequence(Notification.EXTRA_TEXT).toString())
    assertEquals("the same pending intent comes back", opens, sbn.notification.contentIntent)
    assertEquals(Notification.FLAG_AUTO_CANCEL, sbn.notification.flags and Notification.FLAG_AUTO_CANCEL)
    assertEquals(Notification.CATEGORY_REMINDER, sbn.notification.category)
    assertTrue("may be swiped away", sbn.isClearable)
    notifications.cancel(7)
    poll("the untagged one to go") { active() == listOf("tag/7 second") }
    notifications.cancel("tag", 7)
    poll("the tagged one to go") { active().isEmpty() }
    notifications.deleteNotificationChannel("upg_news")
    assertNull(notifications.getNotificationChannel("upg_news"))
  }

  /** Dynamic shortcuts: added, ranked, updated in place and removed by id. */
  @Test
  fun dynamicShortcutsAreRankedUpdatedAndRemoved() {
    val shortcuts = service<ShortcutManager>()
    cleanup += { shortcuts.removeAllDynamicShortcuts() }
    fun shortcut(id: String, rank: Int, label: String = "Open $id") = ShortcutInfo.Builder(app, id)
      .setShortLabel(label).setLongLabel("$label now").setRank(rank)
      .setActivity(ComponentName(app, MainActivity::class.java))
      .setIcon(Icon.createWithResource(app, R.mipmap.ic_launcher))
      .setIntent(Intent(Intent.ACTION_VIEW, android.net.Uri.parse("apksim://$id"))).build()
    fun shown() = shortcuts.dynamicShortcuts.sortedBy { it.rank }.map { "${it.id}: ${it.shortLabel}" }
    withActivity { _, _ ->
      assertTrue(shortcuts.setDynamicShortcuts(listOf(shortcut("b", 1), shortcut("a", 0))))
      assertEquals(listOf("a: Open a", "b: Open b"), shown())
      assertTrue(shortcuts.addDynamicShortcuts(listOf(shortcut("c", 2))))
      assertTrue(shortcuts.updateShortcuts(listOf(shortcut("b", 1, "Changed"))))
      assertEquals(listOf("a: Open a", "b: Changed", "c: Open c"), shown())
      shortcuts.removeDynamicShortcuts(listOf("a"))
      assertEquals(listOf("b: Changed", "c: Open c"), shown())
      val info = shortcuts.dynamicShortcuts.single { it.id == "b" }
      assertEquals("apksim://b", info.intent!!.dataString)
      assertEquals(ComponentName(app, MainActivity::class.java), info.activity)
      assertTrue(info.isDynamic && info.isEnabled && !info.isPinned)
    }
  }

  /** A job waits with the constraints it was given until it is replaced or cancelled. */
  @Test
  fun jobsWaitWithTheirConstraintsUntilCancelled() {
    val jobs = service<JobScheduler>()
    val service = ComponentName(app, TripSyncJob::class.java)
    cleanup += { jobs.cancel(901) }
    val waiting = JobInfo.Builder(901, service).setRequiresCharging(true).setRequiresDeviceIdle(true)
      .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED).setMinimumLatency(3_600_000)
      .setExtras(PersistableBundle().apply { putString("trip", "Alps") })
    assertEquals(JobScheduler.RESULT_SUCCESS, jobs.schedule(waiting.build()))
    val pending = jobs.getPendingJob(901)!!
    assertEquals(service, pending.service)
    assertTrue(pending.isRequireCharging && pending.isRequireDeviceIdle && !pending.isPeriodic && !pending.isPersisted)
    assertTrue(pending.requiredNetwork!!.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_NOT_METERED))
    assertEquals(3_600_000, pending.minLatencyMillis)
    assertEquals("Alps", pending.extras.getString("trip"))
    assertEquals(JobScheduler.RESULT_SUCCESS, jobs.schedule(waiting.setMinimumLatency(7_200_000).build()))
    assertEquals("replaced, not added", listOf(7_200_000L), jobs.allPendingJobs.filter { it.id == 901 }.map { it.minLatencyMillis })
    jobs.cancel(901)
    assertNull(jobs.getPendingJob(901))
  }
}
