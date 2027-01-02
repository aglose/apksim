package dev.apksim.composeapp

import android.app.AlarmManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import androidx.test.espresso.Espresso
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * AlarmManager.setTimeZone called directly, as a setup wizard's zone picker calls it (issue 113). Only apksim's
 * shadow takes it here: a device's app holds no SET_TIME_ZONE, so the tests are apksim-only, as WallClockTest's are.
 */
@RunWith(AndroidJUnit4::class)
class AlarmTimeZoneTest {
  private val onApksim = Build.FINGERPRINT == "robolectric"
  private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext
  private val alarms = context.getSystemService(AlarmManager::class.java)

  @Test
  fun setTimeZoneWithAValidIdChangesEveryZoneSourceAndBroadcastsIt() {
    assumeTrue("AlarmManager.setTimeZone is apksim's shadow here", onApksim)
    val original = TimeZone.getDefault().id
    val zone = if (original == "America/Los_Angeles") "Europe/Paris" else "America/Los_Angeles"
    val heard = mutableListOf<String?>()
    val receiver = object : BroadcastReceiver() {
      override fun onReceive(c: Context, intent: Intent) {
        heard += intent.getStringExtra(Intent.EXTRA_TIMEZONE)
      }
    }
    context.registerReceiver(receiver, IntentFilter(Intent.ACTION_TIMEZONE_CHANGED), Context.RECEIVER_EXPORTED)
    try {
      alarms.setTimeZone(zone)
      Espresso.onIdle()
      assertEquals(zone, TimeZone.getDefault().id)
      assertEquals(zone, android.icu.util.TimeZone.getDefault().id)
      assertEquals(zone, System.getProperty("user.timezone"))
      assertEquals(listOf<String?>(zone), heard)
    } finally {
      alarms.setTimeZone(original)
      context.unregisterReceiver(receiver)
    }
  }

  @Test
  fun setTimeZoneRejectsAnUnknownIdAndKeepsTheZone() {
    assumeTrue("AlarmManager.setTimeZone is apksim's shadow here", onApksim)
    val before = TimeZone.getDefault().id
    try {
      alarms.setTimeZone("Not/AZone")
      throw AssertionError("an unknown zone ID was accepted")
    } catch (e: IllegalArgumentException) {
      // as on a device
    }
    assertEquals(before, TimeZone.getDefault().id)
  }

  @Test
  fun setTimeZoneIgnoresNullAndEmptyIds() {
    assumeTrue("AlarmManager.setTimeZone is apksim's shadow here", onApksim)
    val before = TimeZone.getDefault().id
    alarms.setTimeZone(null as String?)
    alarms.setTimeZone("")
    assertEquals(before, TimeZone.getDefault().id)
  }

  @Test
  fun setExactAndAllowWhileIdleWithExecutorSchedulesAndCancelsOnApi37() {
    assumeTrue("5-arg setExactAndAllowWhileIdle(Executor, OnAlarmListener) is public from API 37", Build.VERSION.SDK_INT >= 37)
    val ui = InstrumentationRegistry.getInstrumentation().uiAutomation
    fun dumpsysAlarm(): String =
      android.os.ParcelFileDescriptor.AutoCloseInputStream(ui.executeShellCommand("dumpsys alarm"))
        .use { it.readBytes().decodeToString() }

    val listener = AlarmManager.OnAlarmListener { }
    val exec = java.util.concurrent.Executor { it.run() }
    val triggerAt = android.os.SystemClock.elapsedRealtime() + 60_000L
    try {
      alarms.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, "apksim-exact-idle", exec, listener)
      val out = dumpsysAlarm()
      org.junit.Assert.assertTrue("expected scheduled alarm in dumpsys alarm:\n$out",
        out.contains("apksim-exact-idle") && out.contains("window=0") && out.contains("flags=0x4"))
    } finally {
      alarms.cancel(listener)
    }
    val afterCancel = dumpsysAlarm()
    org.junit.Assert.assertFalse("expected cancelled alarm removed from dumpsys alarm:\n$afterCancel",
      afterCancel.contains("apksim-exact-idle"))

    // Null checks match AOSP Android 17's Objects.requireNonNull guards (invoked via reflection past @NonNull).
    val m = AlarmManager::class.java.getMethod(
      "setExactAndAllowWhileIdle",
      Int::class.javaPrimitiveType,
      Long::class.javaPrimitiveType,
      String::class.java,
      java.util.concurrent.Executor::class.java,
      AlarmManager.OnAlarmListener::class.java,
    )
    for (args in listOf(
      arrayOf<Any?>(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, null, exec, listener),
      arrayOf<Any?>(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, "t", null, listener),
      arrayOf<Any?>(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, "t", exec, null),
    )) {
      try {
        m.invoke(alarms, *args)
        throw AssertionError("expected NullPointerException")
      } catch (e: java.lang.reflect.InvocationTargetException) {
        if (e.targetException !is NullPointerException) throw e.targetException
      }
    }
  }
}
