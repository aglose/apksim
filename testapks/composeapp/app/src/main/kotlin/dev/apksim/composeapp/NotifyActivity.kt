package dev.apksim.composeapp

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.widget.TextView

/**
 * apksim://notify?kind=urgent|progress|ongoing|plain|cancelled: posts one notification of that kind and finishes, for the system
 * shell's notification shade and heads-up banners (`apksim os`, docs/multi-app.md; scripts/multiapp-check.sh):
 * urgent is on a high-importance channel (a heads-up), progress has a progress bar and two actions, ongoing cannot be
 * dismissed. Each opens apksim://composeapp/trips when tapped, but cancelled's intent is cancelled by then (ci-smoke.sh). The app needs POST_NOTIFICATIONS (target 33 and up).
 */
class NotifyActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val kind = intent?.data?.getQueryParameter("kind") ?: "plain"
    val nm = getSystemService(NotificationManager::class.java)
    nm.createNotificationChannel(NotificationChannel("urgent", "Urgent", NotificationManager.IMPORTANCE_HIGH))
    nm.createNotificationChannel(NotificationChannel("trips", "Trips", NotificationManager.IMPORTANCE_DEFAULT))
    val open = PendingIntent.getActivity(this, 0,
      Intent(Intent.ACTION_VIEW, Uri.parse("apksim://composeapp/trips")).setPackage(packageName), PendingIntent.FLAG_IMMUTABLE)
    val b = Notification.Builder(this, if (kind == "urgent") "urgent" else "trips")
      .setSmallIcon(android.R.drawable.ic_dialog_info).setContentIntent(open).setAutoCancel(true)
    when (kind) {
      "urgent" -> b.setContentTitle("Gate change").setContentText("Your flight now leaves from gate B12")
      "progress" -> b.setContentTitle("Downloading maps").setContentText("Lisbon, 40%").setProgress(100, 40, false)
        .addAction(Notification.Action.Builder(null, "Pause", open).build())
        .addAction(Notification.Action.Builder(null, "Cancel", open).build())
      "ongoing" -> b.setContentTitle("Trip in progress").setContentText("Day 3 of 14").setOngoing(true).setAutoCancel(false)
      "cancelled" -> b.setContentTitle("Trip cancelled").setContentIntent(PendingIntent.getActivity(this, 1,
        Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE).also { it.cancel() })
      else -> b.setContentTitle("Trip reminder").setContentText("Italian vacation starts tomorrow")
    }
    nm.notify(listOf("plain", "urgent", "progress", "ongoing", "cancelled").indexOf(kind) + 10, b.build())
    setContentView(TextView(this).apply { text = "posted: $kind"; gravity = Gravity.CENTER; textSize = 20f })
    finish()
  }
}
