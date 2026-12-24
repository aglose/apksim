package dev.apksim.wearapp

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.os.Bundle
import android.view.Gravity
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Shows the lifecycle callbacks it got, a letter each: create, start, resume, user Leave hint, pause, sTop, rEstart, new Intent. A tap
 * on Finish finishes it, one on "Dialog later" shows a dialog in two seconds. scripts/wear-home-check.sh reads them after the watch face and the list of apps were in front.
 */
open class LifeActivity : Activity() {
  private val life = StringBuilder()
  private lateinit var shown: TextView

  private fun got(letter: Char) {
    life.append(letter)
    shown.text = "${javaClass.simpleName} $life"
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    shown = TextView(this)
    val finish = TextView(this).apply { text = "Finish"; setOnClickListener { finish() } }
    val later = TextView(this).apply {
      text = "Dialog later"
      setOnClickListener { postDelayed({ AlertDialog.Builder(this@LifeActivity).setMessage("A late dialog").show() }, 2000) }
    }
    setContentView(LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      gravity = Gravity.CENTER
      listOf(shown, finish, later).forEach { it.gravity = Gravity.CENTER; it.setPadding(0, 20, 0, 20); addView(it) }
    })
    got('c')
  }

  override fun onStart() { super.onStart(); got('s') }
  override fun onResume() { super.onResume(); got('r') }
  override fun onUserLeaveHint() { super.onUserLeaveHint(); got('L') }
  override fun onPause() { got('p'); super.onPause() }
  override fun onStop() { got('T'); super.onStop() }
  override fun onRestart() { super.onRestart(); got('E') }
  override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); got('I') }
}

/** The same with a task affinity of its own, which the list of apps starts beside the app's first task. It is singleTask, so it gets the list's intent when it is there. */
class OtherActivity : LifeActivity()
