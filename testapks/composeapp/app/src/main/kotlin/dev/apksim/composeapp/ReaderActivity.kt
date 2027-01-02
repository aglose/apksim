package dev.apksim.composeapp

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/**
 * apksim://reader: what the `screenreader` command goes through (scripts/ui-inspect-check.py): buttons, whose
 * text and role Compose publishes as nodes inside them, a row with a long click and an action of its own, a filled field,
 * headings, one in a row that can be clicked, and two lists.
 */
class ReaderActivity : ComponentActivity() {
  @OptIn(ExperimentalFoundationApi::class)
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    setContent {
      var did by remember { mutableStateOf("nothing") }
      Column(Modifier.padding(16.dp)) {
        Text("Inbox", Modifier.semantics { heading() })
        Button(onClick = { did = "refreshed" }) { Text("Refresh") }
        Text(
          "Letter",
          Modifier.fillMaxWidth()
            .combinedClickable(onLongClick = { did = "selected" }, onClick = { did = "opened" })
            .padding(16.dp)
            .semantics {
              customActions = listOf(CustomAccessibilityAction("Move to archive") { did = "archived"; true })
            },
        )
        Text("Did: $did")
        Button(onClick = {}) {
          LinearProgressIndicator({ 0.5f }, Modifier.fillMaxWidth(0.2f))
          Text("Saving")
        }
        OutlinedTextField("bob", {}, label = { Text("User") }, supportingText = { Text("Taken") })
        LazyColumn(Modifier.height(80.dp)) { items(20) { Text("New $it", Modifier.fillMaxWidth()) } }
        Column(Modifier.clickable {}) { Text("Older", Modifier.semantics { heading() }) }
        LazyColumn { items(60) { Text("Old $it", Modifier.fillMaxWidth().padding(16.dp)) } }
      }
    }
  }
}
