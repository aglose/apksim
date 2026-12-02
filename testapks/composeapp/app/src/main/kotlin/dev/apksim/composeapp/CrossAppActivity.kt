package dev.apksim.composeapp

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/**
 * apksim://crossapp: another app's activities, when apksim runs several apps (`apksim os`, docs/multi-app.md phase 3,
 * scripts/crossapp-check.py). The peer fixture (testapks/composeapp/peer, dev.apksim.peer) is named in this app's
 * <queries>, so its PackageManager shows it.
 *
 * - "peer installed": whether PackageManager knows dev.apksim.peer.
 * - "Ask the peer": startActivityForResult with the peer's dev.apksim.peer.ANSWER action (an implicit intent); the
 *   "answer" line shows the result code and the peer's answer.
 * - "Ask a hidden activity": an explicit intent for the peer's activity that is not exported, which must be refused
 *   (answer: cancelled).
 * - "Open the peer": a plain startActivity of the peer's launcher activity.
 */
class CrossAppActivity : androidx.activity.ComponentActivity() {
  private var answer by mutableStateOf("none yet")

  private val ask = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { r ->
    answer = if (r.resultCode == Activity.RESULT_OK) {
      "ok, ${r.data?.getStringExtra("answer")} from ${r.data?.getStringExtra("from")}"
    } else {
      "cancelled"
    }
  }

  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    val installed = try {
      packageManager.getPackageInfo(PEER, 0)
      "yes"
    } catch (e: Exception) {
      "no"
    }
    setContent {
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.safeDrawingPadding().padding(24.dp)) {
            Text("Another app", style = MaterialTheme.typography.headlineMedium)
            Text("peer installed: $installed", Modifier.padding(top = 16.dp))
            Text("answer: $answer", Modifier.padding(top = 8.dp))
            Button({ answer = "asking"; ask.launch(Intent("$PEER.ANSWER").putExtra("question", "six times seven?")) }, Modifier.fillMaxWidth().padding(top = 24.dp)) {
              Text("Ask the peer")
            }
            OutlinedButton({ answer = "asking"; ask.launch(Intent().setComponent(ComponentName(PEER, "$PEER.SecretActivity"))) }, Modifier.fillMaxWidth().padding(top = 8.dp)) {
              Text("Ask a hidden activity")
            }
            OutlinedButton({ startActivity(Intent().setComponent(ComponentName(PEER, "$PEER.MainActivity"))) }, Modifier.fillMaxWidth().padding(top = 8.dp)) {
              Text("Open the peer")
            }
          }
        }
      }
    }
  }

  private companion object {
    const val PEER = "dev.apksim.peer"
  }
}
