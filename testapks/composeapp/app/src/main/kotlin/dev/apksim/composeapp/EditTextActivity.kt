package dev.apksim.composeapp

import android.app.Activity
import android.os.Bundle
import android.widget.EditText
import android.widget.LinearLayout

/** apksim://edittext: a View EditText with focus, whose caret blinks (Editor$Blink); `settle` must still answer (issue 479).
 *  With `?window=never` the activity takes its window away before its first layout: keys wait for it, then go (issue 1178). */
class EditTextActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val field = EditText(this).apply { hint = "Type here"; requestFocus() }
    setContentView(LinearLayout(this).apply { addView(field) })
  }

  private var windowTaken = false

  override fun onAttachedToWindow() {
    super.onAttachedToWindow()
    if (windowTaken || intent.data?.getQueryParameter("window") != "never") return
    windowTaken = true
    windowManager.removeViewImmediate(window.decorView)
  }

  override fun onDestroy() {
    super.onDestroy()
    if (windowTaken) windowManager.addView(window.decorView, window.attributes)  // the framework removes it next
  }
}
