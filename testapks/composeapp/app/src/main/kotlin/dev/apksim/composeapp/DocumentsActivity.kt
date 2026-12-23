package dev.apksim.composeapp

import android.net.Uri
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import java.io.File

/**
 * apksim://documents: a folder chosen (ACTION_OPEN_DOCUMENT_TREE), whose documents are listed and which gets a note, and
 * a report saved (ACTION_CREATE_DOCUMENT). Each line counts its answers, so one that comes twice or not at all shows.
 */
class DocumentsActivity : androidx.activity.ComponentActivity() {
  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    setContent {
      var folder by rememberSaveable { mutableStateOf("none") }
      var folders by rememberSaveable { mutableStateOf(0) }
      var last by rememberSaveable { mutableStateOf<Uri?>(null) }  // where the next chooser opens (EXTRA_INITIAL_URI)
      var saved by rememberSaveable { mutableStateOf("none") }
      var saves by rememberSaveable { mutableStateOf(0) }
      val choose = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) last = uri
        folder = "#${++folders} " + (if (uri == null) "cancelled" else runCatching { use(uri) }.getOrElse { "$it" })
      }
      val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        saved = "#${++saves} " + (if (uri == null) "cancelled" else runCatching { write(uri) }.getOrElse { "$it" })
      }
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.fillMaxSize().padding(24.dp)) {
            Text("Documents", style = MaterialTheme.typography.titleLarge)
            Button({ choose.launch(last) }, Modifier.padding(top = 12.dp)) { Text("Pick a folder") }
            Text("folder: $folder")
            Button({ save.launch("trip report.txt") }, Modifier.padding(top = 12.dp)) { Text("Export report") }
            Text("saved: $saved")
          }
        }
      }
    }
  }

  /** What is in the folder and how long each file is when read, then a note written into it, and whether java.io.File finds that by the path in the id. */
  private fun use(tree: Uri): String {
    contentResolver.takePersistableUriPermission(tree, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
    val id = DocumentsContract.getTreeDocumentId(tree)
    val files = contentResolver.query(DocumentsContract.buildChildDocumentsUriUsingTree(tree, id), arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE), null, null, null)!!
      .use { c ->
        buildList {
          while (c.moveToNext()) {
            add(c.getString(1) + if (c.getString(2) == Document.MIME_TYPE_DIR) "/" else {
              " " + contentResolver.openInputStream(DocumentsContract.buildDocumentUriUsingTree(tree, c.getString(0)))!!.use { it.readBytes().size }
            })
          }
        }
      }.sorted()
    val note = DocumentsContract.createDocument(contentResolver, DocumentsContract.buildDocumentUriUsingTree(tree, id), "text/plain", "note")!!
    contentResolver.openOutputStream(note)!!.use { it.write("hi".toByteArray()) }
    val file = File(Environment.getExternalStorageDirectory(), DocumentsContract.getDocumentId(note).substringAfter(':'))
    return "$id has $files, note ${file.readText()}"
  }

  private fun write(uri: Uri): String {
    contentResolver.openOutputStream(uri, "wt")!!.use { it.write("7 bytes".toByteArray()) }
    return DocumentsContract.getDocumentId(uri) + " = " + contentResolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() }
  }
}
