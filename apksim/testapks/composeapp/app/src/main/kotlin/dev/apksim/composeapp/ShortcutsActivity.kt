package dev.apksim.composeapp

import android.app.Activity
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.net.Uri
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/** apksim://shortcuts: publishes shortcuts, pins one, and says which one opened the screen (the manifest's too: xml/shortcuts). */
class ShortcutsActivity : Activity() {
  private fun screen(name: String) = Intent(Intent.ACTION_VIEW, Uri.parse(name), this, ShortcutsActivity::class.java)

  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    val manager = getSystemService(ShortcutManager::class.java)
    fun trip(id: String, label: String) = ShortcutInfo.Builder(this, id).setShortLabel(label).setIntent(screen(id)).build()
    setContentView(LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      fitsSystemWindows = true
      addView(TextView(context).apply { text = "Opened by ${intent.data}" })
      addView(Button(context).apply {
        text = "Publish"
        isAllCaps = false
        setOnClickListener { manager.dynamicShortcuts = listOf(trip("bergen", "Bergen"), trip("lisbon", "Lisbon"), trip("porto", "Porto")) }
      })
      addView(Button(context).apply {
        text = "Pin"
        isAllCaps = false
        // A moment later, for the home screen to be in front by then.
        setOnClickListener { postDelayed({ manager.requestPinShortcut(ShortcutInfo.Builder(context, "lisbon").build(), null) }, 3000) }
      })
      addView(Button(context).apply {
        text = "Disable"
        isAllCaps = false
        setOnClickListener { manager.disableShortcuts(listOf("lisbon", "bergen")) }
      })
      addView(Button(context).apply {
        text = "Remove"
        isAllCaps = false
        // Later, for the menu that shows it to be open by then.
        setOnClickListener { postDelayed({ manager.removeDynamicShortcuts(listOf("porto")) }, 8000) }
      })
    })
  }
}
