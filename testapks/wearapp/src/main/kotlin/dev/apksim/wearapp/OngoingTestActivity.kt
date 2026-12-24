package dev.apksim.wearapp

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.view.Gravity
import android.widget.TextView
import androidx.core.app.NotificationCompat
import androidx.wear.ongoing.OngoingActivity
import androidx.wear.ongoing.Status

/**
 * A run that goes on (scripts/wear-home-check.sh, WEAR_ONGOING=1): an ongoing activity whose status is a text and a
 * stopwatch, and a kettle, whose timer is stopped. The notification of the run has actions that pause it and end it. Its touch intent is
 * this activity's, which then says so.
 */
class OngoingTestActivity : Activity() {
  private lateinit var text: TextView

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    text = TextView(this).apply { text = "Running"; gravity = Gravity.CENTER }
    setContentView(text)
    if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
      return requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
    }
    post()
  }

  override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) = post()

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    text.text = "Touched: ${intent.action}"
  }

  private fun post() {
    getSystemService(NotificationManager::class.java)
      .createNotificationChannel(NotificationChannel("ongoing", "Ongoing", NotificationManager.IMPORTANCE_LOW))
    val now = SystemClock.elapsedRealtime()
    val paused = Status.TimerPart(now + 90_000, now)
    ongoing(this, KETTLE, "Kettle", Status.Builder().addPart("left", paused).build())
    // Later than the kettle, so it is the newer one.
    text.postDelayed({ run(now) }, 100)
  }

  private fun run(now: Long) {
    ongoing(this, RUN, "Morning run", Status.Builder().addTemplate("Lap #lap# ##1 #time#")
      .addPart("lap", Status.TextPart("A")).addPart("time", Status.StopwatchPart(now - 65_000)).build())
  }
}

class OngoingReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    if (intent.action == "End") return context.getSystemService(NotificationManager::class.java).cancel(RUN)
    ongoing(context, RUN, "Morning run", Status.forPart(Status.TextPart("Paused")))
  }
}

private const val KETTLE = 1
private const val RUN = 2

private fun ongoing(c: Context, id: Int, title: String, status: Status) {
  fun action(name: String) = NotificationCompat.Action(null, name,
    PendingIntent.getBroadcast(c, 0, Intent(c, OngoingReceiver::class.java).setAction(name), PendingIntent.FLAG_IMMUTABLE))
  val builder = NotificationCompat.Builder(c, "ongoing").setSmallIcon(android.R.drawable.ic_dialog_info)
    .setContentTitle("$title goes on").setContentText("as a notification").setOngoing(true)
  if (id == RUN) builder.addAction(action("Pause")).addAction(action("End"))
  OngoingActivity.Builder(c, id, builder).setStaticIcon(android.R.drawable.ic_media_play).setTitle(title).setStatus(status)
    .setTouchIntent(PendingIntent.getActivity(c, id, Intent(c, OngoingTestActivity::class.java).setAction(title), PendingIntent.FLAG_IMMUTABLE))
    .build().apply(c)
  c.getSystemService(NotificationManager::class.java).notify(id, builder.build())
}
