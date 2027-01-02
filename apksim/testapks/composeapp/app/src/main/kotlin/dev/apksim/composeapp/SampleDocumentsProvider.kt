package dev.apksim.composeapp

import android.database.Cursor
import android.database.MatrixCursor
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.provider.DocumentsProvider
import java.io.FileNotFoundException

/** A documents provider an app ships, as a cloud drive's: one folder with two documents and no bytes in them. */
class SampleDocumentsProvider : DocumentsProvider() {
  override fun onCreate() = true

  override fun queryRoots(projection: Array<String>?): Cursor =
    MatrixCursor(projection ?: arrayOf(Root.COLUMN_ROOT_ID, Root.COLUMN_DOCUMENT_ID, Root.COLUMN_TITLE, Root.COLUMN_FLAGS, Root.COLUMN_ICON)).apply {
      newRow().add(Root.COLUMN_ROOT_ID, "sample").add(Root.COLUMN_DOCUMENT_ID, "all").add(Root.COLUMN_TITLE, "ComposeApp samples")
        .add(Root.COLUMN_FLAGS, 0).add(Root.COLUMN_ICON, android.R.drawable.ic_menu_agenda)
    }

  override fun queryDocument(id: String, projection: Array<String>?): Cursor = rows(projection, listOf(id))

  override fun queryChildDocuments(parent: String, projection: Array<String>?, sort: String?): Cursor =
    rows(projection, listOf("one.txt", "two.txt"))

  override fun openDocument(id: String, mode: String, signal: CancellationSignal?): ParcelFileDescriptor = throw FileNotFoundException(id)

  private fun rows(projection: Array<String>?, ids: List<String>) =
    MatrixCursor(projection ?: arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE)).apply {
      for (id in ids) newRow().add(Document.COLUMN_DOCUMENT_ID, id).add(Document.COLUMN_DISPLAY_NAME, id)
        .add(Document.COLUMN_MIME_TYPE, if (id == "all") Document.MIME_TYPE_DIR else "text/plain")
    }
}
