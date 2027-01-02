package dev.apksim.composeapp

import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/**
 * apksim://exit?kind=KIND: the app ends its own process, or its last activity, 300 ms after the screen opens, each way
 * an app's code can (issue 116: a process ended with status 0 and nothing in the log). apksim says why in one
 * `[apksim] exit N: ...` line:
 * - `finish`: finish() on the only activity: exit 0, the activity and the call named.
 * - `affinity`: finishAffinity(), as an app does to clear its task after a sign-in.
 * - `handoff`: finish(), then 200 ms later starts another ExitActivity (kind `exit`) from a posted message: a device's
 *   process lingers after its last activity, so the start lands, and that one ends the process with status 3.
 * - `exit`: System.exit(3): exit 3.
 * - `halt`: Runtime.getRuntime().halt(4): exit 4.
 * - `kill`: Process.killProcess(Process.myPid()), as restart-after-login libraries do: the process dies (137).
 * - `restart`: starts the launcher activity with Intent.makeRestartActivityTask, then Runtime.exit(0), as ProcessPhoenix
 *   and other restart helpers do (issue 658): apksim adds `[apksim] restart: ...` before the exit line.
 * - `restart-kill`: the same start, then Process.killProcess(myPid()).
 * - `gson`: Gson serializes a TimeZone and a ZoneId (private fields of `sun.util.calendar` and `java.time` classes), which
 *   needs both packages open to the app: exit 5, or exit 10 with JsonIOException when the launcher does not open them.
 * - `magnifier`: exercise text selection's popup on an attached view, then exit 3 after queued callbacks.
 * - `phoenix`: restart through ProcessPhoenix's helper activity, which kills the old process first.
 * - `restart-once`: as `restart`, after writing a marker file; the process apksim launches again finds it in
 *   MainActivity ([backFromRestart]), says so and exits 7: a check with no control channel (ci-smoke.sh) sees the
 *   app come back in a new process with the data it wrote.
 * - `alarm`: AlarmManager.set(RTC, now + 100 ms, PendingIntent.getActivity(launch intent)), then Runtime.exit(0): the
 *   common restart that sets an alarm instead of starting the activity. `alarm-once` is `restart-once`'s check for it.
 * - `alarm-tap`: the same exit synchronously from a touch, while the test is waiting for the tap to return.
 * - `alarm-old`: the same alarm set for ten minutes ago, then System.exit(8): an alarm that went off long before the
 *   exit is no restart, so the exit stands (exit 8, no restart line).
 */
class ExitActivity : androidx.activity.ComponentActivity() {
  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    STARTS++
    // `--activity .ExitActivity --jvm -Ddev.apksim.testapp.exit_kind=KIND` for a launch of its own (ci-smoke.sh).
    val kind = intent.data?.getQueryParameter("kind") ?: System.getProperty("dev.apksim.testapp.exit_kind") ?: "finish"
    if (kind == "alarm-tap") {
      setContentView(android.widget.Button(this).apply {
        text = "Restart by alarm"
        setOnClickListener { alarmExit(kind) }
      })
      return
    }
    val handler = Handler(Looper.getMainLooper())
    val app = applicationContext
    handler.postDelayed({
      Log.i(TAG, "exit: $kind")
      when (kind) {
        "finish" -> finish()
        "affinity" -> finishAffinity()
        "handoff" -> {
          finish()
          handler.postDelayed({
            app.startActivity(
              Intent(Intent.ACTION_VIEW, android.net.Uri.parse("apksim://exit?kind=exit"), app, ExitActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
          }, 200)
        }
        "magnifier" -> {
          check(android.os.Build.VERSION.SDK_INT >= 29)
          val lens = android.widget.Magnifier.Builder(window.decorView).build()
          lens.show(40f, 40f)
          handler.post {
            lens.update()
            lens.dismiss()
            lens.show(40f, 40f, 50f, 50f)
            lens.dismiss()
            System.exit(3)
          }
        }
        "phoenix" -> {
          java.io.File(filesDir, MARKER).writeText("pid " + android.os.Process.myPid() + " starts " + STARTS)
          com.jakewharton.processphoenix.ProcessPhoenix.triggerRebirth(app)
          // Delay dispatch beyond the ordinary one-second start/exit window, as on a busy launch.
          Thread.sleep(1200)
        }
        "gson" -> {
          // Gson on JDK classes reads their private fields: on a JVM that needs the package open to the app.
          Log.i(TAG, "gson: " + com.google.gson.Gson().toJson(listOf(java.util.TimeZone.getDefault(), java.time.ZoneId.of("UTC"))))
          System.exit(5)
        }
        "alarm", "alarm-once", "alarm-old" -> alarmExit(kind)
        "exit" -> System.exit(3)
        "halt" -> Runtime.getRuntime().halt(4)
        "kill" -> android.os.Process.killProcess(android.os.Process.myPid())
        "restart", "restart-kill", "restart-once" -> {
          if (kind == "restart-once") java.io.File(filesDir, MARKER).writeText("pid " + android.os.Process.myPid() + " starts " + STARTS)
          val launch = packageManager.getLaunchIntentForPackage(packageName) ?: Intent(this, MainActivity::class.java)
          startActivity(Intent.makeRestartActivityTask(launch.component))
          if (kind != "restart-kill") Runtime.getRuntime().exit(0)
          else android.os.Process.killProcess(android.os.Process.myPid())
        }
        else -> Log.e(TAG, "exit: unknown kind $kind")
      }
    }, 300)
    setContent {
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.fillMaxSize().padding(24.dp)) {
            Text("Exit", style = MaterialTheme.typography.titleLarge)
            Text("exit: $kind armed", Modifier.padding(top = 12.dp))
          }
        }
      }
    }
  }

  private fun alarmExit(kind: String) {
    // The common restart: an alarm for the launch intent a moment from now, then the process ends. alarm-once is
    // restart-once's check: the launch after it finds the file and exits 7.
    if (kind == "alarm-once") java.io.File(filesDir, MARKER).writeText("pid " + android.os.Process.myPid() + " starts " + STARTS)
    val launch = packageManager.getLaunchIntentForPackage(packageName) ?: Intent(this, MainActivity::class.java)
    val pending = android.app.PendingIntent.getActivity(this, 0, launch, android.app.PendingIntent.FLAG_IMMUTABLE)
    val at = System.currentTimeMillis() + if (kind == "alarm-old") -600_000 else 100
    getSystemService(android.app.AlarmManager::class.java).set(android.app.AlarmManager.RTC, at, pending)
    if (kind == "alarm-old") System.exit(8) else Runtime.getRuntime().exit(0)
  }

  companion object {
    private const val TAG = "ExitActivity"
    private const val MARKER = "restart-once"

    /** Activities this process has created: 1 in a process that has only just started. */
    @JvmStatic var STARTS = 0

    /** From MainActivity.onCreate: the launch after `restart-once` and `alarm-once` says what it found and exits 7. */
    fun backFromRestart(activity: android.app.Activity) {
      STARTS++
      val kind = System.getProperty("dev.apksim.testapp.exit_kind")
      if (kind != "restart-once" && kind != "phoenix" && kind != "alarm-once") return
      val marker = java.io.File(activity.filesDir, MARKER)
      if (!marker.exists()) return
      Log.i(TAG, "restart-once: back in a new process (starts $STARTS), the marker says: " + marker.readText())
      marker.delete()
      System.exit(7)
    }
  }
}
