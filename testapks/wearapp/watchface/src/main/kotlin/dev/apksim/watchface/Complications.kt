package dev.apksim.watchface

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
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
import java.time.Instant

/** A count that its tap raises, which asks for an update. The title has what the watch told the service, in order: a(ctivated), d(eactivated). */
class CountComplication : ComplicationDataSourceService() {
  override fun onComplicationActivated(complicationInstanceId: Int, type: ComplicationType) { events += "a" }
  override fun onComplicationDeactivated(complicationInstanceId: Int) { events += "d" }

  override fun onComplicationRequest(request: ComplicationRequest, listener: ComplicationRequestListener) {
    val title = plain(events)
    val described = plain("The \"count\"\nof taps")
    listener.onComplicationData(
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

class CountReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    CountComplication.count++
    // Both sources, and at most one of them is on the watch face.
    for (source in listOf(CountComplication::class.java, ClockComplication::class.java)) {
      ComplicationDataSourceUpdateRequester.create(context, ComponentName(context, source)).requestUpdateAll()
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

/** Has no data at first, then says nothing has changed, and after that does not answer. */
class BrokenComplication : ComplicationDataSourceService() {
  override fun onComplicationRequest(request: ComplicationRequest, listener: ComplicationRequestListener) {
    when (requests++) {
      0 -> listener.onComplicationData(NoDataComplicationData())
      1 -> listener.onComplicationData(null)
    }
  }

  override fun getPreviewData(type: ComplicationType): ComplicationData? = null

  private companion object {
    var requests = 0
  }
}

private fun countTap(context: Context) =
  PendingIntent.getBroadcast(context, 0, Intent(context, CountReceiver::class.java), PendingIntent.FLAG_IMMUTABLE)

private fun plain(s: String) = PlainComplicationText.Builder(s).build()
