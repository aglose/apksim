package dev.apksim.composeapp

import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.database.ContentObserver
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.MediaStore.MediaColumns
import android.util.Size
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileNotFoundException
import java.nio.ByteBuffer
import java.nio.file.Files
import java.nio.file.attribute.UserDefinedFileAttributeView
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeNotNull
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

  @Before fun simulatorOnly() = assumeTrue(Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/"))

  private fun download(name: String): Uri {
    val uri = resolver.insert(downloads, ContentValues().apply {
      put(MediaColumns.DISPLAY_NAME, name)
      put(MediaColumns.RELATIVE_PATH, folder.single())
      put(MediaColumns.MIME_TYPE, "text/plain")
    })!!
    resolver.openOutputStream(uri)!!.use { it.write(name.toByteArray()) }
    return uri
  }

  private fun checkItem(uri: Uri, name: String, contents: String) {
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
      for (id in listOf("-1", "missing", "9223372036854775808", "+${first.lastPathSegment}")) {
        val uri = Uri.withAppendedPath(downloads, id)
        assertThrows(uri.toString(), IllegalArgumentException::class.java) { operation(uri) }
        checkItem(first, "first.txt", "first.txt")
        checkItem(second, "second.txt", "second.txt")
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

  private fun collectionWithSlash(collection: Uri, path: String, name: String, mime: String, type: String) {
    val slash = Uri.withAppendedPath(collection, "")
    val item = resolver.insert(slash, ContentValues().apply {
      put(MediaColumns.DISPLAY_NAME, name)
      put(MediaColumns.RELATIVE_PATH, path)
      put(MediaColumns.MIME_TYPE, mime)
    })!!
    resolver.openOutputStream(item)!!.use { it.write(name.toByteArray()) }
    assertEquals(type, resolver.getType(slash))
    val paths = arrayOf(path)
    for (uri in listOf(collection, slash)) {
      resolver.query(uri, arrayOf(MediaColumns._ID), selection, paths, null)!!.use {
        assertEquals(1, it.count)
        assertTrue(it.moveToFirst())
        assertEquals(ContentUris.parseId(item), it.getLong(0))
      }
    }
    assertThrows(IllegalArgumentException::class.java) { resolver.update(slash, rename, selection, paths) }
    assertThrows(IllegalArgumentException::class.java) { resolver.delete(slash, selection, paths) }
    checkItem(item, name, name)
  }

  @Test fun downloadsWithSlash() = collectionWithSlash(
    downloads, folder.single(), "sample.txt", "text/plain", MediaStore.Downloads.CONTENT_TYPE
  )

  @Test fun imagesWithSlash() = collectionWithSlash(
    MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "Pictures/MediaStoreTargetTest/", "sample.png", "image/png",
    MediaStore.Images.Media.CONTENT_TYPE
  )

  @Test fun validItemsAndCollectionsKeepTheirScope() {
    val first = download("first.txt")
    val second = download("second.txt")
    assertEquals(1, resolver.update(first, rename, null, null))
    checkItem(first, "changed.txt", "first.txt")
    checkItem(second, "second.txt", "second.txt")
    assertEquals(1, resolver.delete(first, null, null))
    checkItem(second, "second.txt", "second.txt")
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

  @Test fun internalMutationsIgnoreOwnershipOfAnExternalPicture() {
    val pictures = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES)
    pictures.mkdirs()
    val file = File.createTempFile("pushed", ".png", pictures)
    file.writeText("untouched")
    val attributes = Files.getFileAttributeView(file.toPath(), UserDefinedFileAttributeView::class.java)
    assumeNotNull(attributes)
    attributes.write("apksim.pushed", ByteBuffer.wrap(byteArrayOf(1)))
    val scan = resolver.call(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "scan_file", file.path, null)!!
    val external = scan.getParcelable(Intent.EXTRA_STREAM, Uri::class.java)!!
    val internal = ContentUris.withAppendedId(MediaStore.Images.Media.INTERNAL_CONTENT_URI, ContentUris.parseId(external))
    assertThrows(SecurityException::class.java) { resolver.delete(external, null, null) }
    assertEquals(0, resolver.update(internal, rename, null, null))
    assertEquals(0, resolver.delete(internal, null, null))
    assertEquals("untouched", file.readText())
  }
}
