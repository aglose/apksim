package dev.apksim.watchface

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.CountDownTimeReference
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.MonochromaticImage
import androidx.wear.watchface.complications.data.NoDataComplicationData
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.RangedValueComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.data.TimeDifferenceComplicationText
import androidx.wear.watchface.complications.data.TimeDifferenceStyle
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceService
import androidx.wear.watchface.complications.datasource.ComplicationDataTimeline
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.TimeInterval
import androidx.wear.watchface.complications.datasource.TimelineEntry
import java.io.File
import java.time.Instant

/**
 * A count that its tap raises, which asks for an update. The title has what the watch told the service, in order: a(ctivated), d(eactivated), and it prints each with the id.
 * While the file that the property watchface.late names is there, it answers only once the file is gone.
 */
class CountComplication : ComplicationDataSourceService() {
  override fun onComplicationActivated(complicationInstanceId: Int, type: ComplicationType) {
    events += "a"
    println("CountComplication: activated $complicationInstanceId")
  }

  override fun onComplicationDeactivated(complicationInstanceId: Int) {
    events += "d"
    println("CountComplication: deactivated $complicationInstanceId")
  }

  override fun onComplicationRequest(request: ComplicationRequest, listener: ComplicationRequestListener) {
    val answer = answer(request)
    val late = System.getProperty("watchface.late")?.let(::File)
    if (late?.exists() != true) {
      listener.onComplicationData(answer)
      return
    }
    println("CountComplication: asked, and is late")
    Thread {
      while (late.exists()) Thread.sleep(50)
      listener.onComplicationData(answer)
    }.start()
  }

  private fun answer(request: ComplicationRequest): ComplicationData {
    val title = plain(events)
    val described = plain("The \"count\"\nof taps")
    return (
      if (request.complicationType == ComplicationType.RANGED_VALUE) {
        RangedValueComplicationData.Builder(count.toFloat(), 0f, 10f, described).setText(plain("$count of 10")).setTitle(title).build()
      } else {
        val icon = MonochromaticImage.Builder(Icon.createWithResource(this, R.drawable.mark)).build()
        ShortTextComplicationData.Builder(plain("$count"), described).setTitle(title).setMonochromaticImage(icon).setTapAction(countTap(this)).build()
      })
  }

  override fun getPreviewData(type: ComplicationType): ComplicationData? = null

  companion object {
    /** The process's, as a service may be made again. */
    var count = 0
    private var events = ""
  }
}

/** Counts, and says so in a notification, which a watch shows with a dot over its face. */
class CountReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    CountComplication.count++
    // For the watch's own complication that counts them. Without the permission, nothing.
    context.getSystemService(NotificationManager::class.java).run {
      createNotificationChannel(NotificationChannel("count", "Count", NotificationManager.IMPORTANCE_DEFAULT))
      notify(1, Notification.Builder(context, "count").setSmallIcon(R.drawable.mark).setContentTitle("Count").build())
    }
    // Both sources, and at most one of them is on the watch face.
    for (source in listOf(CountComplication::class.java, ClockComplication::class.java)) {
      requestUpdate(context, source)
    }
  }
}

/** Answers once, for a meeting in 90 minutes: the watch counts down to it, and says it has begun when it has. */
class ClockComplication : ComplicationDataSourceService() {
  override fun onComplicationRequest(request: ComplicationRequest, listener: ComplicationRequestListener) {
    val now = Instant.now()
    val meeting = now.plusSeconds(90 * 60)
    val left = TimeDifferenceComplicationText.Builder(TimeDifferenceStyle.SHORT_DUAL_UNIT, CountDownTimeReference(meeting))
      .setText("in ^1").build()
    val before = LongTextComplicationData.Builder(left, plain("Meeting")).build()
    val begun = LongTextComplicationData.Builder(plain("now"), plain("Meeting")).setTapAction(countTap(this)).build()
    listener.onComplicationDataTimeline(
      ComplicationDataTimeline(begun, listOf(TimelineEntry(TimeInterval(now.minusSeconds(60), meeting), before))))
  }

  override fun getPreviewData(type: ComplicationType): ComplicationData? = null
}

/** Has no data at first, then says nothing has changed, and after that answers too late. As it is taken away it asks for an update. */
class BrokenComplication : ComplicationDataSourceService() {
  override fun onComplicationDeactivated(complicationInstanceId: Int) = requestUpdate(this, BrokenComplication::class.java)

  override fun onComplicationRequest(request: ComplicationRequest, listener: ComplicationRequestListener) {
    when (requests++) {
      0 -> listener.onComplicationData(NoDataComplicationData())
      1 -> listener.onComplicationData(null)
      else -> Handler(Looper.getMainLooper()).postDelayed({
        listener.onComplicationData(ShortTextComplicationData.Builder(plain("late"), plain("Late")).build())
      }, 25_000)
    }
  }

  override fun getPreviewData(type: ComplicationType): ComplicationData? = null

  private companion object {
    var requests = 0
  }
}

/** A service that says it is a source and has no binder. */
class UnboundComplication : Service() {
  override fun onBind(intent: Intent): IBinder? = null
}

/** Asks for an update as the app starts, when none of its complications is on the watch face. */
class WatchApp : Application() {
  override fun onCreate() {
    super.onCreate()
    requestUpdate(this, CountComplication::class.java)
  }
}

private fun requestUpdate(context: Context, source: Class<*>) =
  ComplicationDataSourceUpdateRequester.create(context, ComponentName(context, source)).requestUpdateAll()

private fun countTap(context: Context) =
  PendingIntent.getBroadcast(context, 0, Intent(context, CountReceiver::class.java), PendingIntent.FLAG_IMMUTABLE)

private fun plain(s: String) = PlainComplicationText.Builder(s).build()
