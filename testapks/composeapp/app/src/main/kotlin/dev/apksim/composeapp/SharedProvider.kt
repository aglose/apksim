package dev.apksim.composeapp

import android.content.ContentProvider
import android.content.ContentValues
import android.net.Uri
import android.os.ParcelFileDescriptor
import java.io.File

/**
 * Not exported, with grantUriPermissions, as a FileProvider is: another app reaches its file only through a URI this
 * app grants it (apksim://crossapp's "Ping the peer" sends one with FLAG_GRANT_READ_URI_PERMISSION; docs/multi-app.md).
 */
class SharedProvider : ContentProvider() {
  override fun onCreate() = true

  override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
    val f = File(context!!.cacheDir, "shared-with-peer.txt").apply { writeText("shared by the test app") }
    return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY)
  }

  override fun query(uri: Uri, p: Array<out String>?, s: String?, a: Array<out String>?, o: String?) = null
  override fun getType(uri: Uri) = "text/plain"
  override fun insert(uri: Uri, values: ContentValues?): Uri? = null
  override fun delete(uri: Uri, s: String?, a: Array<out String>?) = 0
  override fun update(uri: Uri, v: ContentValues?, s: String?, a: Array<out String>?) = 0
}
