package dev.apksim.composeapp

import android.app.Activity
import android.app.Service
import android.content.ComponentCallbacks
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Intent
import android.content.res.Configuration
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import android.os.IBinder
import android.widget.TextView

/**
 * apksim://configuration: what hears of a change to the dark theme and with what its own resources say by then: a
 * ComponentCallbacks registered with the Application, a started service, a provider, and then this activity, which handles
 * the change itself.
 */
class ConfigurationActivity : Activity() {
  private lateinit var status: TextView
  private val registered = object : ComponentCallbacks {
    override fun onConfigurationChanged(newConfig: Configuration) {
      note("app", newConfig, application.resources.configuration)
      newConfig.uiMode = 0  // its own copy: nobody after it may see this
    }
    @Deprecated("ComponentCallbacks") override fun onLowMemory() {}
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    shown = this
    status = TextView(this).apply { textSize = 18f }
    setContentView(status)
    heard.clear()
    application.registerComponentCallbacks(registered)
    startService(Intent(this, ConfigurationService::class.java))
  }

  override fun onConfigurationChanged(newConfig: Configuration) {
    super.onConfigurationChanged(newConfig)
    note("activity", newConfig, resources.configuration)
    status.text = "heard: ${heard.joinToString()}"
    heard.clear()
  }

  override fun onTrimMemory(level: Int) {
    super.onTrimMemory(level)
    trimmed("activity")
  }

  override fun onDestroy() {
    shown = null
    application.unregisterComponentCallbacks(registered)
    stopService(Intent(this, ConfigurationService::class.java))
    super.onDestroy()
  }

  companion object {
    private val heard = mutableListOf<String>()
    private var shown: ConfigurationActivity? = null

    /** The device ran short of memory (`memory moderate`), or the app went home. */
    fun trimmed(who: String) { shown?.status?.append(" trimmed: $who") }

    fun note(who: String, given: Configuration, own: Configuration) {
      val night = { c: Configuration -> if (c.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES) "dark" else "light" }
      heard += "$who ${night(given)}" + if (night(own) == night(given)) "" else " but ${night(own)}"
    }
  }
}

class ConfigurationService : Service() {
  override fun onBind(intent: Intent?): IBinder? = null
  override fun onConfigurationChanged(newConfig: Configuration) = ConfigurationActivity.note("service", newConfig, resources.configuration)
  override fun onTrimMemory(level: Int) = ConfigurationActivity.trimmed("service")
}

class ConfigurationProvider : ContentProvider() {
  override fun onCreate() = true
  override fun onConfigurationChanged(newConfig: Configuration) =
    ConfigurationActivity.note("provider", newConfig, context!!.resources.configuration)
  override fun onTrimMemory(level: Int) = ConfigurationActivity.trimmed("provider")
  override fun query(uri: Uri, projection: Array<String>?, selection: String?, args: Array<String>?, order: String?): Cursor? = null
  override fun getType(uri: Uri): String? = null
  override fun insert(uri: Uri, values: ContentValues?): Uri? = null
  override fun delete(uri: Uri, selection: String?, args: Array<String>?) = 0
  override fun update(uri: Uri, values: ContentValues?, selection: String?, args: Array<String>?) = 0
}
