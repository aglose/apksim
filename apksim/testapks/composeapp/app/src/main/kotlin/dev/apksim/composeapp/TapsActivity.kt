package dev.apksim.composeapp

import android.app.Activity
import android.database.ContentObserver
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * apksim://taps: a plain screen to try Developer options' "Show taps" (`debug taps on`, Debug > Show Taps). Three
 * buttons count taps and long presses, and a line reads Settings.System `show_touches` as an app would, again whenever
 * it changes, so `nodes` shows both what the app received and what the setting says. Nothing here draws the dots: they
 * are the system's, above the app, and must not change what this screen counts or shows.
 */
class TapsActivity : Activity() {
  private var taps = 0
  private var longPresses = 0
  private lateinit var setting: TextView
  private lateinit var counts: TextView
  private val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
    override fun onChange(selfChange: Boolean) = showSetting()
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    taps = savedInstanceState?.getInt("taps") ?: 0
    longPresses = savedInstanceState?.getInt("longPresses") ?: 0
    val title = TextView(this).apply {
      text = "Show taps"
      textSize = 24f
      setTextColor(Color.BLACK)
    }
    setting = TextView(this).apply { textSize = 18f; setTextColor(Color.DKGRAY) }
    counts = TextView(this).apply { textSize = 18f; setTextColor(Color.DKGRAY) }
    val tap = Button(this).apply {
      text = "Tap me"
      isAllCaps = false
      setOnClickListener { taps++; showCounts() }
    }
    val hold = Button(this).apply {
      text = "Long press me"
      isAllCaps = false
      setOnLongClickListener { longPresses++; showCounts(); true }
    }
    val reset = Button(this).apply {
      text = "Reset"
      isAllCaps = false
      setOnClickListener { taps = 0; longPresses = 0; showCounts() }
    }
    setContentView(LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      gravity = Gravity.CENTER
      setBackgroundColor(Color.WHITE)
      addView(title)
      addView(setting)
      addView(counts)
      addView(tap)
      addView(hold)
      addView(reset)
    })
    showCounts()
  }

  override fun onResume() {
    super.onResume()
    contentResolver.registerContentObserver(Settings.System.getUriFor(SHOW_TOUCHES), false, observer)
    showSetting()
  }

  override fun onPause() {
    contentResolver.unregisterContentObserver(observer)
    super.onPause()
  }

  override fun onSaveInstanceState(outState: Bundle) {
    super.onSaveInstanceState(outState)
    outState.putInt("taps", taps)
    outState.putInt("longPresses", longPresses)
  }

  private fun showCounts() {
    counts.text = "Taps: $taps, long presses: $longPresses"
    showSetting()  // also after each tap: an observer is not every runtime's to call
  }

  private fun showSetting() {
    // A device that never turned the option on has no value: getString is null, getInt with a default 0.
    setting.text = "show_touches: ${Settings.System.getString(contentResolver, SHOW_TOUCHES) ?: "unset"}"
  }

  private companion object {
    /** Settings.System.SHOW_TOUCHES, which is hidden from apps. */
    const val SHOW_TOUCHES = "show_touches"
  }
}
