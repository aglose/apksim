package dev.apksim.composeapp

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp

/**
 * apksim://settext: "Set text" replaces the field's whole text at once, as the SetText semantics action does, and an
 * effect keyed on the text and its latest layout reads the cursor's place from that layout, as a field that scrolls to
 * its cursor does. On a device the new text is laid out before the effect runs; an effect that sees the new text with
 * the old layout counts as stale (getCursorRect would throw), shown as "stale layouts: N" (scripts/ci-smoke.sh).
 */
class SetTextActivity : androidx.activity.ComponentActivity() {
  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    setContent {
      var value by remember { mutableStateOf(TextFieldValue("")) }
      var layout by remember { mutableStateOf<TextLayoutResult?>(null) }
      var stale by remember { mutableIntStateOf(0) }
      var cursor by remember { mutableStateOf("") }
      LaunchedEffect(value, layout) {
        val l = layout ?: return@LaunchedEffect
        if (value.text.isEmpty()) return@LaunchedEffect
        if (l.layoutInput.text.length != value.text.length) stale++
        else cursor = "cursor at ${value.selection.end}, x=${l.getCursorRect(value.selection.end).left.toInt()}"
      }
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.fillMaxSize().padding(24.dp)) {
            BasicTextField(value = value, onValueChange = { value = it }, onTextLayout = { layout = it },
                modifier = Modifier.fillMaxWidth())
            Button(onClick = {
              val text = "The whole text, set at once..."
              value = TextFieldValue(text, TextRange(text.length))
            }) { Text("Set text") }
            Text("stale layouts: $stale")
            Text(cursor)
          }
        }
      }
    }
  }
}
