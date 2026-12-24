package dev.apksim.composeapp

import android.app.Activity
import android.os.Bundle
import android.view.MotionEvent
import android.widget.TextView

/**
 * apksim://touches: a full-screen pad whose text is what it received, one entry an event: the action, the index of the
 * finger it is about, and each finger as id/tool type. MOVEs that repeat are one entry. (scripts/adb-check.py, PinchTest)
 */
class TouchesActivity : Activity() {
  val received = mutableListOf<String>()

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val pad = TextView(this).apply { contentDescription = "touch pad" }
    pad.setOnTouchListener { _, e ->
      val fingers = (0 until e.pointerCount).joinToString(" ") { "${e.getPointerId(it)}/${e.getToolType(it)}" }
      val entry = MotionEvent.actionToString(e.actionMasked).removePrefix("ACTION_").substringBefore('(') + " ${e.actionIndex} $fingers"
      if (e.actionMasked != MotionEvent.ACTION_MOVE || received.lastOrNull() != entry) {
        received += entry
        pad.text = "touches: " + received.joinToString("; ")
      }
      true
    }
    setContentView(pad)
  }
}
