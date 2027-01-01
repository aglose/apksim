package dev.apksim.wearapp

import android.content.ComponentName
import android.os.Bundle
import android.support.wearable.complications.ProviderUpdateRequester
import android.support.wearable.input.RotaryEncoder
import android.view.KeyEvent
import android.view.MotionEvent
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.sp
import androidx.wear.input.WearableButtons

/**
 * The watch's hardware buttons as the Wear Input library describes them, the last one pressed, and the crown's last turn
 * as com.google.android.support:wearable's RotaryEncoder reads it. Each one asks for an update of OldComplication.
 */
class ButtonsActivity : ComponentActivity() {
  private var pressed by mutableStateOf("none")
  private var turned by mutableStateOf("none")

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val update = ProviderUpdateRequester(this, ComponentName(this, OldComplication::class.java))
    // Twice at once, which is one update.
    repeat(2) { OldComplication.active?.let { update.requestUpdate(it) } ?: update.requestUpdateAll() }
    val lines = listOf("rotation ${display.rotation * 90}", "count ${WearableButtons.getButtonCount(this)}") +
      listOf(KeyEvent.KEYCODE_STEM_PRIMARY, KeyEvent.KEYCODE_STEM_1, KeyEvent.KEYCODE_STEM_2).map(::describe) +
      "older label ${android.support.wearable.input.WearableButtons.getButtonLabel(this, KeyEvent.KEYCODE_STEM_1)}"
    setContent {
      Column(Modifier.fillMaxSize().background(Color.Black), Arrangement.Center, Alignment.CenterHorizontally) {
        (lines + "pressed $pressed" + "turned $turned").forEach { BasicText(it, style = TextStyle(color = Color.White, fontSize = 12.sp)) }
      }
    }
  }

  private fun describe(keyCode: Int): String {
    val name = name(keyCode)
    val info = WearableButtons.getButtonInfo(this, keyCode) ?: return "$name absent"
    val zone = when (info.locationZone) {
      WearableButtons.LOCATION_EAST -> "east"
      WearableButtons.LOCATION_ESE -> "east-south-east"
      else -> "zone ${info.locationZone}"
    }
    return "$name $zone, ${WearableButtons.getButtonLabel(this, keyCode)}"
  }

  // KeyEvent.keyCodeToString has no table of names here: it answers the number.
  private fun name(keyCode: Int) =
    if (keyCode == KeyEvent.KEYCODE_STEM_PRIMARY) "STEM_PRIMARY" else "STEM_${keyCode - KeyEvent.KEYCODE_STEM_PRIMARY}"

  override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
    if (keyCode !in KeyEvent.KEYCODE_STEM_PRIMARY..KeyEvent.KEYCODE_STEM_3) return super.onKeyDown(keyCode, event)
    pressed = name(keyCode)
    return true
  }

  override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
    if (event.action != MotionEvent.ACTION_SCROLL) return super.dispatchGenericMotionEvent(event)
    turned = if (!RotaryEncoder.isFromRotaryEncoder(event)) "by no crown"
      else "${RotaryEncoder.getRotaryAxisValue(event)}, factor ${RotaryEncoder.getScaledScrollFactor(this) > 0}"
    return true
  }
}
