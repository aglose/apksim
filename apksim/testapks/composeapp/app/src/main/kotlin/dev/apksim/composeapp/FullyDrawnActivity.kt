package dev.apksim.composeapp

import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.activity.compose.ReportDrawnWhen
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/**
 * apksim://fullydrawn: a screen whose content comes 700 ms after it opens, and which then says it is fully drawn
 * (androidx's ReportDrawnWhen, which waits for the window's next draw), and 1.5 s later does something of its own. What
 * a Baseline Profile recorded from it says is the start (scripts/baseline-profile-check.py): [loadContent] is in it,
 * though it runs after the first frame, and [afterStart] is not.
 */
class FullyDrawnActivity : androidx.activity.ComponentActivity() {
  private var content by mutableStateOf<String?>(null)
  private var note by mutableStateOf("")

  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    val handler = Handler(Looper.getMainLooper())
    handler.postDelayed({ loadContent() }, 700)
    setContent {
      ReportDrawnWhen { content != null }
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.fillMaxSize().padding(24.dp)) {
            Text("Fully drawn", style = MaterialTheme.typography.titleLarge)
            Text(content ?: "Loading", Modifier.padding(top = 12.dp))
            Text(note, Modifier.padding(top = 12.dp))
          }
        }
      }
    }
  }

  private fun loadContent() {
    content = "Content is here"
  }

  override fun reportFullyDrawn() {
    super.reportFullyDrawn()
    Log.i("FullyDrawnActivity", "reportFullyDrawn with content $content")
    Handler(Looper.getMainLooper()).postDelayed({ afterStart() }, 1500)
  }

  private fun afterStart() {
    note = "After the start"
  }
}
