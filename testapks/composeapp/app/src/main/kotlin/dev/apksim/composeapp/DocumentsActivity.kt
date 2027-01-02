package dev.apksim.composeapp

import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import java.io.File

/**
 * apksim://documents: a folder chosen (ACTION_OPEN_DOCUMENT_TREE), whose documents are listed and which gets a note, and
 * a report saved (ACTION_CREATE_DOCUMENT) or shared by a chooser started for its result. Each line counts its answers, so one
 * that comes twice or not at all shows.
 */
class DocumentsActivity : androidx.activity.ComponentActivity() {
  private var fromThread by mutableIntStateOf(0)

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
      var files by rememberSaveable { mutableStateOf("none") }
      var picks by rememberSaveable { mutableIntStateOf(0) }
      val picked = { uris: List<Uri> ->
        files = "#${++picks} " + (if (uris.isEmpty()) "cancelled" else runCatching { keep(uris) }.getOrElse { "$it" })
      }
      val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments(), picked)
      val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(2), picked)
      var shared by rememberSaveable { mutableStateOf("none") }
      var shares by rememberSaveable { mutableIntStateOf(0) }
      val share = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { shared = "#${++shares} result ${it.resultCode}" }
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.fillMaxSize().padding(24.dp)) {
            Text("Documents", style = MaterialTheme.typography.titleLarge)
            Button({ choose.launch(last) }, Modifier.padding(top = 12.dp)) { Text("Pick a folder") }
            Text("folder: $folder")
            Button({ save.launch("trip report.txt") }, Modifier.padding(top = 12.dp)) { Text("Export report") }
            Text("saved: $saved")
            Row {
              Button({ pick.launch(arrayOf("*/*")) }) { Text("Pick files") }
              Button({ repeat(2) { pick.launch(arrayOf("*/*")) } }) { Text("Ask twice") }  // the second is cancelled
            }
            Button({ photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }) { Text("Pick two photos") }
            Text("files: $files")
            Button({ share.launch(chooser("trip report words")) }, Modifier.padding(top = 12.dp)) { Text("Share report") }
            Button({ share.launch(chooser(null)) }) { Text("Share nothing") }
            Text("shared: $shared")
            Button({ shareFromThread() }) { Text("Share from a thread") }
            Text("from a thread: $fromThread of $THREAD_SHARES")
            Button({ for (name in listOf("no-type", "..", ".png", "one/photo.command", "two/photo.command")) viewPicture(name) }) { Text("View picture") }
          }
        }
      }
    }
  }

  /** Keeps files chosen together, and says how many of them it may read and has kept. */
  private fun keep(uris: List<Uri>): String {
    for (uri in uris) contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
    val kept = contentResolver.persistedUriPermissions.count { it.uri in uris && it.isReadPermission }
    val read = uris.count { contentResolver.openInputStream(it)!!.use { s -> s.readBytes().isNotEmpty() } }
    val may = uris.count { checkCallingOrSelfUriPermission(it, Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED }
    return "${uris.size} files, $kept kept, $read read, $may allowed"
  }

  /** A picture of the app's own shown by another app: no activity here takes it. SharedProvider throws for the type of one. */
  private fun viewPicture(name: String) {
    try {
      startActivity(
        Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse("content://$packageName.shared/$name"), "image/*").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
      )
    } catch (_: android.content.ActivityNotFoundException) {
      // ART throws synchronously when a provider throws for its type, as a device does for an unhandled intent.
    }
  }

  private fun chooser(text: String?) = Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), "Share report")

  /**
   * Shares for a result off the main thread, as libraries do, while others share without one from the application (not from
   * the activity: only one thread at a time may start from that, whose views are told). The identifier makes each intent its
   * own: among equal ones the answer to one counts for another.
   */
  @Suppress("DEPRECATION")
  private fun shareFromThread() {
    fromThread = 0
    Thread { repeat(THREAD_SHARES) { startActivityForResult(chooser("from a thread").setIdentifier("$it"), FROM_THREAD) } }.start()
    repeat(3) { t ->
      Thread {
        repeat(THREAD_SHARES) {
          applicationContext.startActivity(chooser("plain").setIdentifier("$t-$it").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
      }.start()
    }
  }

  @Deprecated("Deprecated in Java")
  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
    super.onActivityResult(requestCode, resultCode, data)
    if (requestCode == FROM_THREAD) fromThread++
  }

  /** What is in the folder and how long each file is when read, then a note written into it, and whether java.io.File finds that by the path in the id. */
  private fun use(tree: Uri): String {
    contentResolver.takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION)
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

  private companion object {
    const val FROM_THREAD = 71
    const val THREAD_SHARES = 50
  }
}
