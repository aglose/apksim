package dev.apksim.composeapp

import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.database.ContentObserver
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.MediaStore.MediaColumns
import android.util.Size
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.FileNotFoundException
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Only in the simulator, where each test has fresh storage and the internal volume is empty. */
@RunWith(AndroidJUnit4::class)
class MediaStoreTargetTest {
  private val resolver = InstrumentationRegistry.getInstrumentation().targetContext.contentResolver
  private val downloads = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
  private val selection = "${MediaColumns.RELATIVE_PATH} = ?"
  private val folder = arrayOf("Download/MediaStoreTargetTest/")
  private val args = Bundle().apply {
    putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
    putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, folder)
  }

  @Before fun simulatorOnly() = assumeTrue(Build.FINGERPRINT == "robolectric")

  private fun download(name: String): Uri {
    val uri = resolver.insert(downloads, ContentValues().apply {
      put(MediaColumns.DISPLAY_NAME, name)
      put(MediaColumns.RELATIVE_PATH, folder.single())
      put(MediaColumns.MIME_TYPE, "text/plain")
    })!!
    resolver.openOutputStream(uri)!!.use { it.write(name.toByteArray()) }
    return uri
  }

  private fun checkDownload(uri: Uri, name: String, contents: String) {
    resolver.query(uri, arrayOf(MediaColumns.DISPLAY_NAME), null, null, null)!!.use {
      assertEquals(1, it.count)
      assertTrue(it.moveToFirst())
      assertEquals(name, it.getString(0))
    }
    assertArrayEquals(contents.toByteArray(), resolver.openInputStream(uri)!!.use { it.readBytes() })
  }

  private fun invalidItems(operation: (Uri) -> Unit) {
    val first = download("first.txt")
    val second = download("second.txt")
    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
    val changes = mutableListOf<Uri?>()
    val observer = object : ContentObserver(null) {
      override fun onChange(selfChange: Boolean, uri: Uri?) { changes.add(uri) }
    }
    resolver.registerContentObserver(downloads, true, observer)
    try {
      for (id in listOf("-1", "missing", "9223372036854775808", "+${first.lastPathSegment}", "")) {
        val uri = Uri.withAppendedPath(downloads, id)
        assertThrows(uri.toString(), IllegalArgumentException::class.java) { operation(uri) }
        checkDownload(first, "first.txt", "first.txt")
        checkDownload(second, "second.txt", "second.txt")
      }
      assertTrue(changes.toString(), changes.isEmpty())
      assertEquals(1, resolver.delete(first, null, null))
      assertTrue(first in changes)
    } finally {
      resolver.unregisterContentObserver(observer)
    }
  }

  @Test fun invalidItemQuery() = invalidItems { resolver.query(it, null, args, null)?.close() }

  private val rename = ContentValues().apply { put(MediaColumns.DISPLAY_NAME, "changed.txt") }

  @Test fun invalidItemUpdate() = invalidItems { resolver.update(it, rename, selection, folder) }

  @Test fun invalidItemUpdateWithBundle() = invalidItems { resolver.update(it, rename, args) }

  @Test fun invalidItemDelete() = invalidItems { resolver.delete(it, selection, folder) }

  @Test fun invalidItemDeleteWithBundle() = invalidItems { resolver.delete(it, args) }

  @Test fun validItemsAndCollectionsKeepTheirScope() {
    val first = download("first.txt")
    val second = download("second.txt")
    assertEquals(1, resolver.update(first, rename, null, null))
    checkDownload(first, "changed.txt", "first.txt")
    checkDownload(second, "second.txt", "second.txt")
    assertEquals(1, resolver.delete(first, null, null))
    checkDownload(second, "second.txt", "second.txt")
    download("third.txt")
    assertEquals(2, resolver.query(downloads, null, args, null)!!.use { it.count })
    assertEquals(2, resolver.delete(downloads, args))
  }

  private fun internalPicture(open: (Uri) -> Unit) {
    val images = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
    val primary = resolver.insert(images, ContentValues().apply {
      put(MediaColumns.DISPLAY_NAME, "sample.png")
      put(MediaColumns.MIME_TYPE, "image/png")
    })!!
    val id = ContentUris.parseId(primary)
    val external = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
    val internal = ContentUris.withAppendedId(MediaStore.Images.Media.INTERNAL_CONTENT_URI, id)
    val bitmap = Bitmap.createBitmap(20, 20, Bitmap.Config.ARGB_8888)
    resolver.openOutputStream(primary)!!.use { assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
    bitmap.recycle()
    val bytes = resolver.openInputStream(external)!!.use { it.readBytes() }
    resolver.openOutputStream(external)!!.use { it.write(bytes) }
    val size = Size(10, 10)
    resolver.loadThumbnail(primary, size, null).recycle()
    assertEquals(0, resolver.query(internal, null, null, null, null)!!.use { it.count })
    assertThrows(FileNotFoundException::class.java) { open(internal) }
    assertArrayEquals(bytes, resolver.openInputStream(primary)!!.use { it.readBytes() })
  }

  @Test fun internalRead() = internalPicture { resolver.openFileDescriptor(it, "r")?.close() }

  @Test fun internalWrite() = internalPicture { resolver.openFileDescriptor(it, "wt")?.close() }

  @Test fun internalThumbnail() = internalPicture { resolver.loadThumbnail(it, Size(10, 10), null).recycle() }
}
