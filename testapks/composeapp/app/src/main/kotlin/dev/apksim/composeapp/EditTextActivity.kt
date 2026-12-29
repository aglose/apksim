package dev.apksim.composeapp

import android.app.Activity
import android.graphics.Rect
import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.EditText
import android.widget.LinearLayout

/** apksim://edittext: a View EditText with focus, whose caret blinks (Editor$Blink); `settle` must still answer (issue 479).
 *  With `?window=never` the activity takes its window away before its first layout: keys wait for it, then go (issue 1178). */
class EditTextActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val field = EditText(this).apply { hint = "Type here"; requestFocus() }
    val strip = intent.data?.getQueryParameter("strip")?.toIntOrNull()
    val parent = if (strip == null) LinearLayout(this) else object : LinearLayout(this) {
      // Like a virtual editor reporting its full rectangle inside a partly scrolled viewport.
      override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.isScrollable = true
        val at = IntArray(2)
        field.getLocationOnScreen(at)
        info.setBoundsInScreen(Rect(at[0], at[1], at[0] + field.width, at[1] + strip))
      }
    }
    parent.addView(field)
    setContentView(parent)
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
