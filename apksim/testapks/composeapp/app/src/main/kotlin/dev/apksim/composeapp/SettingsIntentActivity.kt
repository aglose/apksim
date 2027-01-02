package dev.apksim.composeapp

import android.content.ActivityNotFoundException
import android.content.Intent
import android.provider.Settings
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/**
 * apksim://settings-intent opens general Settings without a catch, like a device menu.
 * Wi-Fi and package-scoped settings still have no handler. The app catches the exception there (issue 504).
 */
class SettingsIntentActivity : androidx.activity.ComponentActivity() {
  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    fun attempt(intent: Intent): String =
      try {
        startActivity(intent)
        "started"
      } catch (e: ActivityNotFoundException) {
        "notfound"
      }
    val wifi = attempt(Intent(Settings.ACTION_WIFI_SETTINGS))
    val scoped = attempt(Intent(Settings.ACTION_SETTINGS).setPackage("com.android.settings"))
    val line = "settings: wifi=$wifi, scoped=$scoped"
    if (savedInstanceState == null) startActivity(Intent(Settings.ACTION_SETTINGS))
    setContent {
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.fillMaxSize().padding(24.dp)) {
            Text("Settings intent", style = MaterialTheme.typography.titleLarge)
            Text(line, Modifier.padding(top = 12.dp))
          }
        }
      }
    }
  }
}
