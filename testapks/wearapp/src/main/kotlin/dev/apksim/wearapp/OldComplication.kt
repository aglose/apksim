package dev.apksim.wearapp

import android.app.PendingIntent
import android.content.Intent
import android.support.wearable.complications.ComplicationData
import android.support.wearable.complications.ComplicationManager
import android.support.wearable.complications.ComplicationProviderService
import android.support.wearable.complications.ComplicationText

/** A complication as com.google.android.support:wearable has them: a title and no text, valid for half an hour. */
class OldComplication : ComplicationProviderService() {
  override fun onComplicationActivated(id: Int, type: Int, manager: ComplicationManager) { active = id }

  override fun onComplicationUpdate(id: Int, type: Int, manager: ComplicationManager) {
    val now = System.currentTimeMillis()
    val left = ComplicationText.TimeDifferenceBuilder().setReferencePeriodStart(now + 90 * 60_000).setReferencePeriodEnd(now + 91 * 60_000)
    val tap = PendingIntent.getActivity(this, 0, Intent(this, ButtonsActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
    manager.updateComplicationData(id, ComplicationData.Builder(type)
      .setValue(3f).setMinValue(1f).setMaxValue(5f)
      .setShortTitle(left.setStyle(ComplicationText.DIFFERENCE_STYLE_SHORT_DUAL_UNIT).setSurroundingText("in ^1").build())
      .setContentDescription(ComplicationText.plainText("Old"))
      .setTapAction(tap).setEndTime(now + 30 * 60_000).build())
  }

  companion object {
    /** The id of the last one activated. */
    var active: Int? = null
  }
}
