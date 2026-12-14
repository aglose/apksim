package dev.apksim.composeapp

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.Bundle

/**
 * A provider declared with android:process=":other" in the manifest (issue 799). On a device its onCreate runs only
 * in that other process, never in the app's main process, even when the main process calls its authority.
 */
class OtherProcessProvider : ContentProvider() {
  override fun onCreate(): Boolean {
    created = true
    return true
  }

  override fun query(uri: Uri, projection: Array<String>?, selection: String?, selectionArgs: Array<String>?, sortOrder: String?): Cursor? = null
  override fun getType(uri: Uri): String? = null
  override fun insert(uri: Uri, values: ContentValues?): Uri? = null
  override fun delete(uri: Uri, selection: String?, selectionArgs: Array<String>?): Int = 0
  override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<String>?): Int = 0
  override fun call(method: String, arg: String?, extras: Bundle?): Bundle? = Bundle.EMPTY

  companion object {
    @Volatile var created = false
  }
}
