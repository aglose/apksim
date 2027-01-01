package dev.apksim.composeapp

import android.app.Activity
import android.app.Dialog
import android.graphics.Rect
import android.os.Bundle
import android.text.Editable
import android.text.TextWatcher
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout

/** apksim://edittext: a View EditText with focus, whose caret blinks (Editor$Blink); `settle` must still answer (issue 479).
 *  With `?window=never` the activity takes its window away before its first layout: keys wait for it, then go (issue 1178). */
class EditTextActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val field = EditText(this).apply { hint = "Type here"; requestFocus() }
    if (intent.data?.getQueryParameter("resume") != null) {
      field.id = android.R.id.edit  // Android saves the text and selection under this ID.
      if (savedInstanceState == null) {
        field.setText("abcd")
        field.setSelection(1, 3)
      }
      refresh = savedInstanceState != null
    }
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
    intent.data?.getQueryParameter("move")?.let { move ->
      // A form that advances to another editor on clear, on the first letter or on a line break.
      parent.orientation = LinearLayout.VERTICAL
      val other = EditText(this).apply { hint = "Other field" }
      parent.addView(other)
      field.setText("Original")
      field.addTextChangedListener(object : TextWatcher {
        override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
        override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
        override fun afterTextChanged(s: Editable) {
          if ((move == "clear" && s.isEmpty()) || (move == "letter" && s.length == 1) ||
              (move == "line" && s.endsWith("\n"))) other.requestFocus()
        }
      })
    }
    setContentView(parent)
    if (intent.data?.getQueryParameter("window") == "dialog") {
      // The editor keeps local focus but this non-modal window receives keys.
      field.setText("Original")
      dialog = Dialog(this).apply {
        setContentView(Button(context).apply { text = "Overlay" })
        window!!.addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL)
        show()
      }
    }
  }

  // Rebinding the same string resets the selection. A different string or an
  // explicit cursor move must keep the app's selection, even at offset zero.
  private var refresh = false

  override fun onResume() {
    super.onResume()
    val mode = intent.data?.getQueryParameter("resume") ?: return
    if (refresh) {
      val field = findViewById<EditText>(android.R.id.edit)
      when (mode) {
        "rebind" -> field.setText(field.text.toString())
        "change" -> field.setText("wxyz")
        "move" -> field.setSelection(0)
      }
    }
    refresh = true
  }

  private var dialog: Dialog? = null
  private var windowTaken = false

  override fun onAttachedToWindow() {
    super.onAttachedToWindow()
    if (windowTaken || intent.data?.getQueryParameter("window") != "never") return
    windowTaken = true
    windowManager.removeViewImmediate(window.decorView)
  }

  override fun onDestroy() {
    dialog?.dismiss()
    super.onDestroy()
    if (windowTaken) windowManager.addView(window.decorView, window.attributes)  // the framework removes it next
  }
}
