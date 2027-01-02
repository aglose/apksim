@file:Suppress("DEPRECATION")  // the framework's Fragment: what is checked here

package dev.apksim.composeapp

import android.Manifest
import android.app.Activity
import android.app.Fragment
import android.content.pm.PackageManager
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * apksim://permissions: runtime permissions asked for by a framework android.app.Fragment with no view, as
 * flutter_webrtc and older SDKs do, and by the activity itself. Each line says what its asker's
 * onRequestPermissionsResult heard last, and in which instance of the activity: "fragment: CAMERA granted (request 7,
 * instance 1)". "Ask from both" makes the fragment's request and then the activity's, which wait one behind the other.
 */
class PermissionsActivity : Activity() {
  private val lines = LinkedHashMap<String, TextView>()

  override fun onCreate(savedInstanceState: Bundle?) {
    if (savedInstanceState == null) instances = 0
    super.onCreate(savedInstanceState)
    instances++
    val root = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      gravity = Gravity.CENTER
    }
    for (who in listOf("fragment", "activity")) {
      lines[who] = TextView(this).apply { textSize = 18f; text = "$who: nothing yet" }
      root.addView(lines[who])
    }
    fun button(label: String, onClick: () -> Unit) =
      root.addView(Button(this).apply { text = label; setOnClickListener { onClick() } })
    button("Ask from fragment") { asker().ask() }
    button("Ask from both") {
      asker().ask()
      requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 8)
    }
    setContentView(root)
  }

  private fun asker(): Asker {
    (fragmentManager.findFragmentByTag("asker") as Asker?)?.let { return it }
    return Asker().also {
      fragmentManager.beginTransaction().add(it, "asker").commit()
      fragmentManager.executePendingTransactions()
    }
  }

  override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
    show("activity", requestCode, permissions, grantResults)
  }

  private fun show(who: String, requestCode: Int, permissions: Array<out String>, results: IntArray) {
    val each = permissions.indices.joinToString { i ->
      permissions[i].substringAfterLast('.') + if (results[i] == PackageManager.PERMISSION_GRANTED) " granted" else " denied"
    }
    lines.getValue(who).text = "$who: ${each.ifEmpty { "cancelled" }} (request $requestCode, instance $instances)"
  }

  class Asker : Fragment() {
    fun ask() = requestPermissions(arrayOf(Manifest.permission.CAMERA), 7)

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
      (activity as PermissionsActivity).show("fragment", requestCode, permissions, grantResults)
    }
  }

  companion object {
    private var instances = 0
  }
}
