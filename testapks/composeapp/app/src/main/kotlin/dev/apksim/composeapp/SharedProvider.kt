package dev.apksim.composeapp

import android.content.ContentProvider
import android.content.ContentValues
import android.content.res.AssetFileDescriptor
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.os.ParcelFileDescriptor
import java.io.File

/**
 * Not exported, with grantUriPermissions, as a FileProvider is: another app reaches its file only through a URI this
 * app grants it (apksim://crossapp's "Ping the peer" sends one with FLAG_GRANT_READ_URI_PERMISSION; docs/multi-app.md).
 */
class SharedProvider : ContentProvider() {
  override fun onCreate() = true

  override fun openTypedAssetFile(uri: Uri, mimeTypeFilter: String, opts: Bundle?): AssetFileDescriptor? {
    if (uri.lastPathSegment != "excerpt" || mimeTypeFilter != "text/*") return super.openTypedAssetFile(uri, mimeTypeFilter, opts)
    return AssetFileDescriptor(openFile(uri, "r"), 10, 8) // Only "the test" of "shared by the test app".
  }

  override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
    if (uri.lastPathSegment == "clip.mp4") {  // WebViewFilesTest
      val clip = File(context!!.cacheDir, "shared-clip.mp4")
      context!!.resources.openRawResource(R.raw.clip).use { from -> clip.outputStream().use { from.copyTo(it) } }
      return ParcelFileDescriptor.open(clip, ParcelFileDescriptor.MODE_READ_ONLY)
    }
    if (uri.lastPathSegment == "mark.js") {  // WebViewFilesTest
      val script = File(context!!.cacheDir, "shared-mark.js").apply { writeText("window.shared = 'read'") }
      return ParcelFileDescriptor.open(script, ParcelFileDescriptor.MODE_READ_ONLY)
    }
    if (uri.lastPathSegment == "photo.jpg") {  // where apksim://camera?capture=file has the camera app write
      return ParcelFileDescriptor.open(File(context!!.cacheDir, "photo.jpg"), ParcelFileDescriptor.parseMode(mode))
    }
    if (uri.lastPathSegment in listOf("photo.command", "..", ".png")) {  // what apksim://documents asks another app to view
      val picture = File(context!!.cacheDir, "shared-picture.png")
      val bitmap = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.BLUE) }
      picture.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
      return ParcelFileDescriptor.open(picture, ParcelFileDescriptor.MODE_READ_ONLY)
    }
    val f = File(context!!.cacheDir, "shared-with-peer.txt").apply { writeText("shared by the test app") }
    return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY)
  }

  override fun query(uri: Uri, p: Array<out String>?, s: String?, a: Array<out String>?, o: String?) = null
  override fun getType(uri: Uri) = when (uri.lastPathSegment) {
    "clip.mp4" -> "video/mp4"
    "mark.js" -> "text/javascript"
    "photo.command", "..", ".png" -> "image/png"
    "no-type" -> throw UnsupportedOperationException("as the template's getType")
    else -> "text/plain"
  }
  override fun insert(uri: Uri, values: ContentValues?): Uri? = null
  override fun delete(uri: Uri, s: String?, a: Array<out String>?) = 0
  override fun update(uri: Uri, v: ContentValues?, s: String?, a: Array<out String>?) = 0
}
