package dev.apksim.composeapp

import android.app.Activity
import android.app.AlarmManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.ServiceConnection
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.NetworkRequest
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.view.ContextThemeWrapper
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The system server lets one app have only so much registered: what a device refuses, and how. The app has a few
 * registrations of its own on a device (AndroidX, the framework), hence the ranges.
 */
@RunWith(AndroidJUnit4::class)
class SystemLimitsTest {
  private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext
  private val cm = context.getSystemService(ConnectivityManager::class.java)

  private fun refusal(call: () -> Unit): RuntimeException? = try {
    call()
    null
  } catch (e: RuntimeException) {
    e
  }

  /** ConnectivityService: the 100th outstanding request of an app is refused, whatever kinds the others are. */
  @Test
  fun networkCallbacksRunOutAt100() {
    val request = NetworkRequest.Builder().build()
    val main = Handler(Looper.getMainLooper())
    val held = ArrayList<NetworkCallback>()
    try {
      var refused: RuntimeException? = null
      while (refused == null && held.size < 150) {
        val cb = NetworkCallback()
        refused = refusal {
          when (held.size % 3) {
            0 -> cm.registerDefaultNetworkCallback(cb)
            1 -> cm.registerNetworkCallback(request, cb)
            else -> cm.registerBestMatchingNetworkCallback(request, cb, main)
          }
        }
        if (refused == null) held += cb
      }
      assertEquals("TooManyRequestsException", refused?.javaClass?.simpleName)
      assertTrue("refused after ${held.size}", held.size in 80..99)

      // Unregistering one makes room for one (the service does it on its own thread, shortly after).
      cm.unregisterNetworkCallback(held.removeAt(0))
      val next = NetworkCallback()
      val deadline = SystemClock.uptimeMillis() + 5_000
      while (refusal { cm.registerDefaultNetworkCallback(next) } != null) {
        assertTrue("still refused", SystemClock.uptimeMillis() < deadline)
        SystemClock.sleep(20)
      }
      held += next
      assertEquals("TooManyRequestsException", refusal { cm.registerDefaultNetworkCallback(NetworkCallback()) }?.javaClass?.simpleName)
    } finally {
      held.forEach(cm::unregisterNetworkCallback)
    }
  }

  private fun intent(i: Int) =
    PendingIntent.getBroadcast(context, i, Intent("dev.apksim.limits").setPackage(context.packageName), PendingIntent.FLAG_IMMUTABLE)

  /** AlarmManagerService: 500 alarms, PendingIntents and listeners together. */
  @Test
  fun alarmsRunOutAt500() {
    val alarms = context.getSystemService(AlarmManager::class.java)
    val at = SystemClock.elapsedRealtime() + 24 * 3600_000L
    val listeners = ArrayList<AlarmManager.OnAlarmListener>()
    var set = 0
    try {
      var refused: RuntimeException? = null
      while (refused == null && set < 600) {
        refused = refusal {
          if (set % 2 == 0) {
            alarms.setWindow(AlarmManager.ELAPSED_REALTIME, at, 3600_000L, intent(set))
          } else {
            val listener = AlarmManager.OnAlarmListener { }
            alarms.setWindow(AlarmManager.ELAPSED_REALTIME, at, 3600_000L, "limits", listener, null)
            listeners += listener
          }
        }
        if (refused == null) set++
      }
      assertTrue("$refused", refused is IllegalStateException && refused.message!!.startsWith("Maximum limit of concurrent alarms 500 reached"))
      assertTrue("refused after $set", set in 450..500)
      alarms.cancel(intent(0))
      alarms.set(AlarmManager.ELAPSED_REALTIME, at, intent(0))
    } finally {
      for (i in 0 until 600 step 2) alarms.cancel(intent(i))
      listeners.forEach(alarms::cancel)
    }
  }

  /** JobSchedulerService: no more than 150 jobs already there when one is scheduled, so 151. */
  @Test
  fun jobsRunOutAt151() {
    val jobs = context.getSystemService(JobScheduler::class.java)
    val before = jobs.allPendingJobs.size
    fun job(i: Int) = JobInfo.Builder(40_000 + i, ComponentName(context, TripSyncJob::class.java)).setMinimumLatency(24 * 3600_000L).build()
    var scheduled = 0
    try {
      var refused: RuntimeException? = null
      while (refused == null && scheduled < 200) {
        refused = refusal { assertEquals(JobScheduler.RESULT_SUCCESS, jobs.schedule(job(scheduled))) }
        if (refused == null) scheduled++
      }
      assertTrue("$refused", refused is IllegalStateException && refused.message!!.startsWith("Apps may not schedule more than 150 distinct jobs"))
      assertEquals(151, before + scheduled)
      assertTrue("a replacement is refused too", refusal { jobs.schedule(job(0)) } is IllegalStateException)
      jobs.cancel(40_000)
      assertEquals(JobScheduler.RESULT_SUCCESS, jobs.schedule(job(0)))
    } finally {
      for (i in 0 until 200) jobs.cancel(40_000 + i)
    }
  }

  /** The activity manager: 1000 receivers a process; a second filter of a registered one is not another. */
  @Test
  fun receiversRunOutAt1000() {
    class Nothing : BroadcastReceiver() {
      override fun onReceive(context: Context, intent: Intent) = fail("nobody sends this")
    }
    fun register(r: BroadcastReceiver, action: String) =
      context.registerReceiver(r, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
    val held = ArrayList<BroadcastReceiver>()
    try {
      var refused: RuntimeException? = null
      while (refused == null && held.size < 1100) {
        val r = Nothing()
        refused = refusal { register(r, "dev.apksim.limits.A") }
        if (refused == null) held += r
      }
      assertTrue("$refused", refused is IllegalStateException && refused.message!!.startsWith("Too many receivers, total of 1000, registered for pid: "))
      assertTrue("refused after ${held.size}", held.size in 900..1000)
      register(held[0], "dev.apksim.limits.B")
      context.unregisterReceiver(held.removeAt(0))
      Nothing().let {
        register(it, "dev.apksim.limits.A")
        held += it
      }
    } finally {
      held.forEach(context::unregisterReceiver)
    }
  }

  private class Ignoring : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Unit
  }

  private fun fill(context: Context) =
    repeat(400) { context.registerReceiver(Ignoring(), IntentFilter("dev.apksim.limits.C"), Context.RECEIVER_NOT_EXPORTED) }

  /** LoadedApk.removeContextRegistrations: what was registered through an activity goes with it, whatever it captures. */
  @Test
  fun anActivitysReceiversGoWithIt() = repeat(4) {
    ActivityScenario.launch(InstallStateActivity::class.java).use { it.onActivity(::fill) }
  }

  /** The same through a wrapper of the activity (a dialog's or a themed view's context). */
  @Test
  fun soDoThoseRegisteredThroughAWrapper() = repeat(4) {
    ActivityScenario.launch(InstallStateActivity::class.java).use { s -> s.onActivity { fill(ContextThemeWrapper(it, 0)) } }
  }

  /** And a service's. */
  @Test
  fun aServicesReceiversGoWithIt() = repeat(4) {
    val before = ReceivingService.destroyed
    var connected = false
    val connection = object : ServiceConnection {
      override fun onServiceConnected(name: ComponentName, service: IBinder) {
        connected = true
      }
      override fun onServiceDisconnected(name: ComponentName) = Unit
    }
    assertTrue(context.bindService(Intent(context, ReceivingService::class.java), connection, Context.BIND_AUTO_CREATE))
    waitFor("connected") { connected }
    context.unbindService(connection)
    waitFor("destroyed") { ReceivingService.destroyed > before }
  }

  private fun waitFor(what: String, condition: () -> Boolean) {
    val deadline = System.nanoTime() + 10_000_000_000L
    while (!condition()) {
      assertTrue("not $what", System.nanoTime() < deadline)
      Thread.sleep(10)
    }
  }

  /** Those registered through the Application stay when an activity goes, whatever they capture. */
  @Test
  fun theApplicationsReceiversStay() {
    class Keeping(val activity: Activity) : BroadcastReceiver() {
      override fun onReceive(context: Context, intent: Intent) = activity.finish()
    }
    val held = ArrayList<BroadcastReceiver>()
    var refused: RuntimeException? = null
    try {
      repeat(3) {
        ActivityScenario.launch(InstallStateActivity::class.java).use { s ->
          s.onActivity { a ->
            repeat(400) {
              val r = Keeping(a)
              if (refused == null) {
                refused = refusal { context.applicationContext.registerReceiver(r, IntentFilter("dev.apksim.limits.K"), Context.RECEIVER_NOT_EXPORTED) }
                if (refused == null) held += r
              }
            }
          }
        }
      }
      assertTrue("$refused after ${held.size}", refused is IllegalStateException && held.size in 900..1000)
    } finally {
      held.forEach(context.applicationContext::unregisterReceiver)
    }
  }

  /** unregisterNetworkCallback(PendingIntent) is releaseNetworkRequest(PendingIntent): either releases the request. */
  @Test
  fun eitherCallReleasesAPendingIntentsRequest() {
    val request = NetworkRequest.Builder().build()
    repeat(150) {
      val operation = PendingIntent.getBroadcast(context, 10_000 + it,
        Intent("dev.apksim.limits.N").setPackage(context.packageName), PendingIntent.FLAG_MUTABLE)
      cm.registerNetworkCallback(request, operation)
      if (it % 4 == 0) cm.unregisterNetworkCallback(operation) else cm.releaseNetworkRequest(operation)
    }
  }
}
