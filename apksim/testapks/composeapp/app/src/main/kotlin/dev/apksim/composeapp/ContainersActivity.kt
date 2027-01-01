package dev.apksim.composeapp

import android.app.Activity
import android.os.Bundle
import android.view.View
import android.widget.LinearLayout
import android.widget.TextView

/** apksim://containers: a plain layout (not important for accessibility) around a label, as an app's layouts are; both are
 *  in a device's hierarchy, with their ids (scripts/maestro-containers-check.py). */
class ContainersActivity : Activity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val label = TextView(this).apply { id = R.id.containers_label; text = "Inside a plain layout" }
    setContentView(LinearLayout(this).apply {
      id = R.id.containers_layout
      importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
      addView(label)
    })
  }
}
