package dev.apksim.wearapp

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Person
import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.Gravity
import android.widget.TextView

/**
 * Posts notifications to act on (scripts/notification-reply-check.sh): a message that takes a reply, one with other
 * actions on a watch than on a phone, one that is ongoing, and one whose reply opens
 * this activity, in a group of two with a summary. [NotifyReceiver] posts again what it was told.
 */
class NotifyActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val replied = RemoteInput.getResultsFromIntent(intent)?.getCharSequence("text")
    if (replied != null) return setContentView(TextView(this).apply { text = "Opened with: $replied"; gravity = Gravity.CENTER })
    setContentView(TextView(this).apply { text = "Notifications"; gravity = Gravity.CENTER })
    if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
      return requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
    }
    post()
  }

  override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) = post()

  private fun post() {
    manager().createNotificationChannel(NotificationChannel(CHANNEL, "Test", NotificationManager.IMPORTANCE_DEFAULT))
    message(this, "Are you coming?")
    val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
    manager().notify(2, builder(this).setContentTitle("Build finished").setContentText("3 of 4 checks passed")
      .setStyle(Notification.BigTextStyle().bigText("3 of 4 checks passed. The one that failed ran out of memory after two minutes."))
      .setContentIntent(open).setAutoCancel(true)
      .addAction(action("Open on phone", PendingIntent.FLAG_IMMUTABLE).build())
      .extend(Notification.WearableExtender().addAction(action("Run again", PendingIntent.FLAG_IMMUTABLE).build()))
      .build())
    // With an action: a reply's FLAG_RECEIVER_FOREGROUND is FLAG_ACTIVITY_NEW_TASK to an activity, and a start like the
    // task's first one only brings the task to the front.
    val answer = PendingIntent.getActivity(this, 4, Intent(this, NotifyActivity::class.java).setAction("answer"), PendingIntent.FLAG_MUTABLE)
    manager().notify(4, builder(this).setContentTitle("Survey").setContentText("How was it?").setGroup("team")
      .addAction(Notification.Action.Builder(null, "Answer", answer)
        .addRemoteInput(RemoteInput.Builder("text").setChoices(arrayOf("Good", "Bad")).setAllowFreeFormInput(false).build()).build())
      .build())
    group(5, "Lunch at noon?", false)
    group(6, "2 new messages", true)
    // Last, though not by its number: the newest.
    trip = builder(this).setContentTitle("Trip").setOngoing(true)
      .addAction(action("Note", PendingIntent.FLAG_IMMUTABLE).addRemoteInput(RemoteInput.Builder("text").build()).build())
      .addAction(action("Next day", PendingIntent.FLAG_IMMUTABLE).build())
    trip(this, 3)
  }

  private fun group(id: Int, text: String, summary: Boolean) = manager().notify(id, builder(this).setContentTitle("Team")
    .setContentText(text).setGroup("team").setGroupSummary(summary).build())

  private fun action(title: String, flag: Int) = action(this, title, flag)
}

/** The message with the text a reply brought, and how it was given; "done" and other actions are named in it too. */
class NotifyReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    if (intent.action == "Next day") return trip(context, 4)
    val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence("text")
    val how = if (RemoteInput.getResultsSource(intent) == RemoteInput.SOURCE_CHOICE) "chosen" else "typed"
    // One that comes twice is said to.
    val again = if (text != null && "$how: $text" == replied) " twice" else ""
    replied = "$how: $text"
    message(context, if (text != null) "$how: $text$again" else "pressed: ${intent.action}")
  }
}

/** Kept, as an app that shows progress does: its build() gives the same Notification each time. */
private var trip: Notification.Builder? = null

private fun trip(c: Context, day: Int) = trip?.let { c.manager().notify(3, it.setContentText("Day $day of 14").build()) } ?: Unit

private var replied = ""

private const val CHANNEL = "test"

private fun Context.manager() = getSystemService(NotificationManager::class.java)

private fun builder(c: Context) = Notification.Builder(c, CHANNEL).setSmallIcon(android.R.drawable.ic_dialog_info)

private fun action(c: Context, title: String, flag: Int) = Notification.Action.Builder(null, title,
  PendingIntent.getBroadcast(c, 0, Intent(c, NotifyReceiver::class.java).setAction(title), flag))

private fun message(c: Context, text: String) {
  val ana = Person.Builder().setName("Ana").build()
  val reply = action(c, "Reply", PendingIntent.FLAG_MUTABLE)
    .addRemoteInput(RemoteInput.Builder("text").setLabel("Reply to Ana").setChoices(arrayOf("On my way", "Later")).build())
  c.manager().notify(1, builder(c).setContentTitle("Ana").setContentText(text)
    .setStyle(Notification.MessagingStyle(ana).addMessage(text, 1_900_000_000_000, ana))
    .addAction(reply.build()).addAction(action(c, "Mark read", PendingIntent.FLAG_IMMUTABLE).build()).build())
}
