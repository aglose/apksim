package dev.apksim.composeapp

import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.database.ContentObserver
import android.graphics.Bitmap
import android.graphics.Color
import android.media.MediaPlayer
import android.net.Uri
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.MediaStore.MediaColumns
import android.util.Size
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileNotFoundException
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TestName
import org.junit.runner.RunWith

/**
 * MediaStore as an app without any storage permission has it from API 30: it publishes files into the shared folders and
 * sees its own. Everything here states a device's behaviour.
 */
@RunWith(AndroidJUnit4::class)
class MediaStoreTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val resolver = context.contentResolver
  private val downloads = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
  private val images = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
  private val videos = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)

  @get:Rule val testName = TestName()

  @Before
  @After
  fun nothingLeft() {
    // The selection test owns only the item Uris it inserts and cleans them up itself.
    if (testName.methodName == ::selectionsSortOrdersAndLimits.name) return
    // A device keeps what an earlier run saved.
    val mine = Bundle().apply {
      putString(ContentResolver.QUERY_ARG_SQL_SELECTION, "${MediaColumns.RELATIVE_PATH} LIKE ?")
      putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, arrayOf("%/$FOLDER/%"))
      putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_INCLUDE)
      putInt(MediaStore.QUERY_ARG_MATCH_TRASHED, MediaStore.MATCH_INCLUDE)
    }
    resolver.delete(MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), mine)
  }

  private fun values(name: String, type: String?, folder: String = Environment.DIRECTORY_DOWNLOADS, pending: Boolean = false) =
    ContentValues().apply {
      put(MediaColumns.DISPLAY_NAME, name)
      if (type != null) put(MediaColumns.MIME_TYPE, type)
      put(MediaColumns.RELATIVE_PATH, "$folder/$FOLDER")
      if (pending) put(MediaColumns.IS_PENDING, 1)
    }

  private fun save(uri: Uri, bytes: ByteArray, mode: String = "w") = resolver.openOutputStream(uri, mode)!!.use { it.write(bytes) }

  private fun asset(name: String) = context.assets.open("media/$name").use { it.readBytes() }

  private fun names(uri: Uri, args: Bundle? = null): List<String> = resolver.query(uri, arrayOf(MediaColumns.DISPLAY_NAME), args, null)!!.use {
    buildList { while (it.moveToNext()) add(it.getString(0)) }
  }

  /** The item's columns by name, as strings. */
  private fun row(uri: Uri, vararg columns: String): Map<String, String?> = resolver.query(uri, columns, null, null, null)!!.use {
    assertTrue("$uri has a row", it.moveToFirst())
    columns.associateWith { c -> it.getString(it.getColumnIndexOrThrow(c)) }
  }

  @Test
  fun aPendingDownloadIsHiddenUntilItIsPublished() {
    val uri = resolver.insert(downloads, values("report.txt", "text/plain", pending = true))!!
    assertEquals("media", uri.authority)
    assertTrue("$uri", uri.toString().startsWith("$downloads/"))
    resolver.openFileDescriptor(uri, "rw")!!.use { fd ->
      java.io.FileOutputStream(fd.fileDescriptor).use { it.write("half ".toByteArray()) }
    }
    save(uri, "done".toByteArray(), "wa")

    assertEquals("not listed", emptyList<String>(), names(downloads))
    assertEquals(listOf("report.txt"), names(downloads, Bundle().apply { putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_INCLUDE) }))
    assertEquals("1", row(uri, MediaColumns.IS_PENDING)[MediaColumns.IS_PENDING])
    val hidden = File(row(uri, MediaColumns.DATA)[MediaColumns.DATA]!!)
    assertTrue(hidden.name, hidden.name.matches(Regex("\\.pending-\\d+-report\\.txt")))

    assertEquals(1, resolver.update(uri, ContentValues().apply { put(MediaColumns.IS_PENDING, 0) }, null, null))
    assertEquals(listOf("report.txt"), names(downloads))
    val saved = row(uri, MediaColumns.SIZE, MediaColumns.DATA, MediaColumns.RELATIVE_PATH, MediaColumns.MIME_TYPE, MediaColumns.TITLE,
      MediaColumns.DATE_EXPIRES, MediaColumns.OWNER_PACKAGE_NAME)
    assertEquals("9", saved[MediaColumns.SIZE])
    assertEquals("${Environment.DIRECTORY_DOWNLOADS}/$FOLDER/", saved[MediaColumns.RELATIVE_PATH])
    assertEquals("text/plain", saved[MediaColumns.MIME_TYPE])
    assertEquals("report", saved[MediaColumns.TITLE])
    assertNull(saved[MediaColumns.DATE_EXPIRES])
    assertEquals(context.packageName, saved[MediaColumns.OWNER_PACKAGE_NAME])
    // The file is on the shared storage, where the app may open what it wrote.
    val file = File(Environment.getExternalStorageDirectory(), "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER/report.txt")
    assertEquals(file.path, saved[MediaColumns.DATA])
    assertEquals("half done", file.readText())
    assertFalse("the pending name is gone", hidden.exists())
    assertEquals("half done", resolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() })
    assertEquals(9L, resolver.openAssetFileDescriptor(uri, "r")!!.use { it.length })
    assertEquals("text/plain", resolver.getType(uri))

    assertEquals(1, resolver.delete(uri, null, null))
    assertFalse(file.exists())
    assertThrows(FileNotFoundException::class.java) { resolver.openInputStream(uri) }
    assertEquals(0, resolver.query(uri, null, null, null, null)!!.use { it.count })
  }

  @Test
  fun aNameThatIsTakenGetsANumberAndAMissingExtensionItsTypes() {
    fun add(name: String, type: String?, into: Uri = downloads): String? {
      val uri = resolver.insert(into, values(name, type))!!
      save(uri, byteArrayOf(1))
      return row(uri, MediaColumns.DISPLAY_NAME)[MediaColumns.DISPLAY_NAME]
    }
    assertEquals("notes.txt", add("notes.txt", "text/plain"))
    assertEquals("notes (1).txt", add("notes.txt", "text/plain"))
    assertEquals("notes (2).txt", add("notes.txt", null))
    assertEquals("clip.mp4", add("clip", "video/mp4"))
    assertEquals("a name with a type that is not its own", "clip.txt.mp4", add("clip.txt", "video/mp4"))
    assertEquals("a_b_c.txt", add("a:b?c.txt", "text/plain"))
  }

  @Test
  fun renamingAndMovingTakeTheFileAlong() {
    val uri = resolver.insert(downloads, values("before.txt", "text/plain"))!!
    save(uri, "x".toByteArray())
    assertEquals(1, resolver.update(uri, ContentValues().apply { put(MediaColumns.DISPLAY_NAME, "after.txt") }, null, null))
    val folder = File(Environment.getExternalStorageDirectory(), "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER")
    assertEquals(listOf("after.txt"), folder.list()!!.toList())
    resolver.update(uri, ContentValues().apply { put(MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER/deeper") }, null, null)
    assertEquals("x", File(folder, "deeper/after.txt").readText())
    assertEquals("x", resolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() })
  }

  @Test
  fun selectionsSortOrdersAndLimits() {
    val path = "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER-${UUID.randomUUID()}/"
    val created = mutableListOf<Uri>()
    fun add(name: String, bytes: ByteArray, folder: String = path, type: String = "application/octet-stream"): Uri {
      val data = ContentValues().apply {
        put(MediaColumns.DISPLAY_NAME, name)
        put(MediaColumns.MIME_TYPE, type)
        put(MediaColumns.RELATIVE_PATH, folder)
      }
      val uri = resolver.insert(downloads, data)!!
      created += uri
      save(uri, bytes)
      return uri
    }

    try {
      val before = System.currentTimeMillis() / 1000
      add("b.bin", ByteArray(30))
      add("a.bin", ByteArray(10))
      add("c.bin", ByteArray(20))
      add("b.txt", byteArrayOf(1), type = "text/plain") // In scope, but does not match LIKE.
      // A writable download that matches LIKE but belongs to another folder.
      val bytes = byteArrayOf(42)
      val bystander = add("b2.bin", bytes, "${path}other/")
      checkSelections(before, path, created)
      assertEquals("b2.bin", row(bystander, MediaColumns.DISPLAY_NAME)[MediaColumns.DISPLAY_NAME])
      assertArrayEquals(bytes, resolver.openInputStream(bystander)!!.use { it.readBytes() })
    } finally {
      for (uri in created) resolver.delete(uri, null, null)
    }
  }

  private fun checkSelections(before: Long, path: String, created: List<Uri>) {
    val ids = created.map { ContentUris.parseId(it).toString() }
    val selection = "${MediaColumns.RELATIVE_PATH} = ? AND ${MediaColumns._ID} IN (${ids.joinToString { "?" }})"
    val args = (listOf(path) + ids).toTypedArray()
    fun scoped() = Bundle().apply {
      putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
      putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
    }
    val projection = arrayOf(MediaColumns._ID, MediaColumns.DISPLAY_NAME, MediaColumns.SIZE, MediaColumns.DATE_ADDED)
    resolver.query(downloads, projection, "$selection AND ${MediaColumns.SIZE} >= ?", args + "20", "${MediaColumns.SIZE} DESC")!!.use {
      assertEquals(projection.toList(), it.columnNames.toList())
      assertEquals(2, it.count)
      it.moveToFirst()
      assertEquals("b.bin", it.getString(1))
      assertEquals(30, it.getInt(2))
      assertTrue("DATE_ADDED is in seconds: ${it.getLong(3)}", it.getLong(3) in before - 5..before + 600)
    }
    assertEquals(listOf("c.bin"), names(downloads, scoped().apply {
      putStringArray(ContentResolver.QUERY_ARG_SORT_COLUMNS, arrayOf(MediaColumns.DISPLAY_NAME))
      putInt(ContentResolver.QUERY_ARG_SORT_DIRECTION, ContentResolver.QUERY_SORT_DIRECTION_DESCENDING)
      putInt(ContentResolver.QUERY_ARG_LIMIT, 1)
    }))
    assertEquals(listOf("b.bin"), names(downloads, scoped().apply {
      putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "${MediaColumns.DISPLAY_NAME} ASC")
      putInt(ContentResolver.QUERY_ARG_LIMIT, 1)
      putInt(ContentResolver.QUERY_ARG_OFFSET, 1)
    }))
    assertThrows("a limit in the sort order", IllegalArgumentException::class.java) {
      resolver.query(downloads, projection, selection, args, "${MediaColumns.SIZE} DESC LIMIT 1")
    }
    assertThrows("a column MediaStore does not have", IllegalArgumentException::class.java) {
      resolver.query(downloads, arrayOf("nonsense"), selection, args, null)
    }
    assertEquals(3, resolver.delete(downloads, "$selection AND ${MediaColumns.DISPLAY_NAME} LIKE ?", args + "%.bin"))
    assertEquals(listOf("b.txt"), names(downloads, scoped()))
  }

  @Test
  fun eachCollectionTakesItsOwnTypesAndFolders() {
    val wrongFolder = assertThrows(IllegalArgumentException::class.java) {
      resolver.insert(downloads, values("a.txt", "text/plain", Environment.DIRECTORY_PICTURES))
    }
    assertEquals("Primary directory Pictures not allowed for $downloads; allowed directories are [Download]", wrongFolder.message)
    val wrongType = assertThrows(IllegalArgumentException::class.java) {
      resolver.insert(images, values("a.mp4", "video/mp4", Environment.DIRECTORY_PICTURES))
    }
    assertTrue(wrongType.message, wrongType.message!!.contains("expected MIME type under image/*"))
    assertThrows("a volume that is not there", IllegalArgumentException::class.java) {
      resolver.insert(MediaStore.Images.Media.getContentUri("1234-5678"), values("a.png", "image/png", "Pictures"))
    }
    // No folder: the collection's.
    val uri = resolver.insert(images, ContentValues().apply { put(MediaColumns.DISPLAY_NAME, "apksim-default.png"); put(MediaColumns.MIME_TYPE, "image/png") })!!
    assertEquals("Pictures/", row(uri, MediaColumns.RELATIVE_PATH)[MediaColumns.RELATIVE_PATH])
    resolver.delete(uri, null, null)
    assertEquals("vnd.android.cursor.dir/image", resolver.getType(images))
    assertEquals("vnd.android.cursor.dir/video", resolver.getType(videos))
  }

  @Test
  fun aRewrittenItemIsOfALaterGeneration() {
    val uri = resolver.insert(downloads, values("notes.txt", "text/plain"))!!
    save(uri, "first".toByteArray())
    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
    val added = row(uri, MediaColumns.GENERATION_MODIFIED)[MediaColumns.GENERATION_MODIFIED]!!.toLong()
    val before = MediaStore.getGeneration(context, MediaStore.VOLUME_EXTERNAL_PRIMARY)

    val closed = java.util.concurrent.CountDownLatch(1)
    val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
      override fun onChange(selfChange: Boolean) = closed.countDown()
    }
    resolver.registerContentObserver(uri, true, observer)
    try {
      save(uri, "and another, longer".toByteArray(), "wt")
      // The scan at the close comes before any query here.
      assertTrue("observers hear of it", closed.await(10, java.util.concurrent.TimeUnit.SECONDS))
    } finally {
      resolver.unregisterContentObserver(observer)
    }
    val after = MediaStore.getGeneration(context, MediaStore.VOLUME_EXTERNAL_PRIMARY)
    assertTrue("$after after $before", after > before)
    val modified = row(uri, MediaColumns.GENERATION_MODIFIED)[MediaColumns.GENERATION_MODIFIED]!!.toLong()
    assertTrue("$modified after $added and $before", modified > added && modified > before && modified <= after)
  }

  @Test
  fun aSavedPictureHasItsSizeAndAThumbnail() {
    val uri = resolver.insert(images, values("red.png", "image/png", Environment.DIRECTORY_PICTURES))!!
    val bitmap = Bitmap.createBitmap(400, 200, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.RED) }
    resolver.openOutputStream(uri)!!.use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    // A device scans a file when its writer closes it, and publishing waits for the scan.
    resolver.update(uri, ContentValues().apply { put(MediaColumns.IS_PENDING, 1) }, null, null)
    resolver.update(uri, ContentValues().apply { put(MediaColumns.IS_PENDING, 0) }, null, null)
    val saved = row(uri, MediaColumns.WIDTH, MediaColumns.HEIGHT, MediaColumns.BUCKET_DISPLAY_NAME)
    assertEquals(listOf("400", "200", FOLDER), saved.values.toList())
    val thumbnail = resolver.loadThumbnail(uri, Size(100, 100), null)
    assertTrue("${thumbnail.width}x${thumbnail.height}", thumbnail.width in 50..100 && thumbnail.height in 25..100)
    val middle = thumbnail.copy(Bitmap.Config.ARGB_8888, false).getPixel(thumbnail.width / 2, thumbnail.height / 2)
    assertTrue(Integer.toHexString(middle), Color.red(middle) > 240 && Color.green(middle) < 20)
    assertEquals(listOf("red.png"), names(images, null))
    assertEquals("not a download", emptyList<String>(), names(downloads))
    // The one row under every collection that holds it.
    assertEquals("image/png", resolver.getType(MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL, ContentUris.parseId(uri))))
  }

  @Test
  fun aVideoSavedToDownloadsHasItsFactsAndPlaysFromItsUri() {
    val uri = resolver.insert(downloads, values("clip.mp4", "video/mp4", pending = true))!!
    save(uri, asset("h264-baseline.mp4"))
    resolver.update(uri, ContentValues().apply { put(MediaColumns.IS_PENDING, 0) }, null, null)
    val video = ContentUris.withAppendedId(videos, ContentUris.parseId(uri))
    val saved = row(video, MediaColumns.DURATION, MediaColumns.WIDTH, MediaColumns.HEIGHT, MediaColumns.IS_DOWNLOAD)
    assertTrue("$saved", saved[MediaColumns.DURATION]!!.toLong() > 0 && saved[MediaColumns.WIDTH]!!.toInt() > 0)
    assertEquals("1", saved[MediaColumns.IS_DOWNLOAD])

    val player = MediaPlayer()
    player.setDataSource(context, uri)
    player.prepare()
    assertEquals(saved[MediaColumns.DURATION]!!.toInt().toFloat(), player.duration.toFloat(), 50f)
    assertEquals(saved[MediaColumns.WIDTH]!!.toInt(), player.videoWidth)
    assertEquals(saved[MediaColumns.HEIGHT]!!.toInt(), player.videoHeight)
    player.release()

    val ended = java.util.concurrent.CountDownLatch(1)
    val errors = CopyOnWriteArrayList<String>()
    lateinit var exo: ExoPlayer
    InstrumentationRegistry.getInstrumentation().runOnMainSync {
      exo = ExoPlayer.Builder(context).build()
      exo.addListener(object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
          if (state == Player.STATE_ENDED) ended.countDown()
        }

        override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
          errors += error.stackTraceToString()
          ended.countDown()
        }
      })
      exo.setMediaItem(MediaItem.fromUri(uri))
      exo.prepare()
      exo.play()
    }
    try {
      val deadline = System.nanoTime() + 30_000_000_000
      while (ended.count > 0 && System.nanoTime() < deadline) {
        InstrumentationRegistry.getInstrumentation().waitForIdleSync()
        Thread.sleep(20)  // the loader and decoder threads' time
        SystemClock.sleep(20)  // and the player's clock, which stands still in a simulated test run otherwise
      }
      assertEquals(emptyList<String>(), errors.toList())
      assertEquals("played to its end", 0, ended.count)
      InstrumentationRegistry.getInstrumentation().runOnMainSync {
        assertEquals(saved[MediaColumns.DURATION]!!.toFloat(), exo.duration.toFloat(), 100f)
      }
    } finally {
      InstrumentationRegistry.getInstrumentation().runOnMainSync { exo.release() }
    }
  }

  @Test
  fun observersHearOfAnItemFromInsertToDelete() {
    val heard = CopyOnWriteArrayList<Uri>()
    val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
      override fun onChange(selfChange: Boolean, uri: Uri?) {
        if (uri != null) heard += uri
      }
    }
    resolver.registerContentObserver(MediaStore.Downloads.EXTERNAL_CONTENT_URI, true, observer)
    try {
      fun waitFor(what: String) {
        val deadline = System.nanoTime() + 10_000_000_000
        while (heard.isEmpty() && System.nanoTime() < deadline) {
          InstrumentationRegistry.getInstrumentation().waitForIdleSync()
          SystemClock.sleep(20)
        }
        assertTrue(what, heard.isNotEmpty())
      }
      val uri = resolver.insert(downloads, values("seen.txt", "text/plain"))!!
      waitFor("insert")
      assertTrue("$heard", heard.any { it.lastPathSegment == uri.lastPathSegment })
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      heard.clear()
      save(uri, byteArrayOf(1, 2))
      waitFor("written")
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      heard.clear()
      resolver.delete(uri, null, null)
      waitFor("delete")
    } finally {
      resolver.unregisterContentObserver(observer)
    }
  }

  @Test
  fun aFileWrittenWithoutMediaStoreIsListedOnceScanned() {
    val file = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "$FOLDER/direct.txt")
    file.parentFile!!.mkdirs()
    file.writeText("by path")
    val scanned = CopyOnWriteArrayList<Uri?>()
    val done = java.util.concurrent.CountDownLatch(1)
    android.media.MediaScannerConnection.scanFile(context, arrayOf(file.path), null) { _, uri -> scanned += uri; done.countDown() }
    val deadline = System.nanoTime() + 10_000_000_000
    while (done.count > 0 && System.nanoTime() < deadline) {
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      SystemClock.sleep(20)
    }
    assertEquals(listOf("direct.txt"), names(downloads))
    assertNotNull("scanFile's Uri", scanned.singleOrNull())
    assertEquals("by path", resolver.openInputStream(scanned.single()!!)!!.use { it.readBytes().decodeToString() })
  }

  /** Saves [name] and opens it, so that its row and its file are known to agree. */
  private fun savedAndOpened(name: String): Pair<Uri, File> {
    val uri = resolver.insert(downloads, values(name, "text/plain"))!!
    save(uri, "first".toByteArray())
    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
    assertEquals("5", row(uri, MediaColumns.SIZE)[MediaColumns.SIZE])
    assertEquals("first", resolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() })
    return uri to File(row(uri, MediaColumns.DATA)[MediaColumns.DATA]!!)
  }

  /** A device's scan of a file written by path may come a moment after the write. */
  private fun waitUntil(what: String, met: () -> Boolean) {
    val deadline = System.nanoTime() + 10_000_000_000
    while (!met()) {
      assertTrue(what, System.nanoTime() < deadline)
      SystemClock.sleep(20)
    }
  }

  @Test
  fun anItemWhoseFileWasRewrittenByPathIsReadAgain() {
    val (uri, file) = savedAndOpened("rewritten.txt")
    file.writeText("second, longer")
    assertEquals("second, longer", resolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() })
    waitUntil("the row has the new size") { row(uri, MediaColumns.SIZE)[MediaColumns.SIZE] == "14" }
    assertEquals(listOf("rewritten.txt"), names(downloads))
  }

  /** Shared storage ignores case, so the old path still opens the file: only its name on disk tells. */
  @Test
  fun anItemWhoseFileWasRenamedInCaseByPathHasTheNewName() {
    val (uri, file) = savedAndOpened("case.txt")
    assertTrue(file.renameTo(File(file.parentFile, "Case.txt")))
    waitUntil("the row has the new name") { row(uri, MediaColumns.DISPLAY_NAME)[MediaColumns.DISPLAY_NAME] == "Case.txt" }
    assertEquals("first", resolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() })
  }

  @Test
  fun anItemWhoseFileWasDeletedByPathIsGone() {
    val (uri, file) = savedAndOpened("deleted.txt")
    assertTrue(file.delete())
    assertThrows(FileNotFoundException::class.java) { resolver.openInputStream(uri) }
    assertEquals(0, resolver.query(uri, null, null, null, null)!!.use { it.count })
    assertEquals(emptyList<String>(), names(downloads))
  }

  @Test
  fun aFileAddedByPathIsListedAlsoAfterAnotherItemWasOpened() {
    val (uri, file) = savedAndOpened("there.txt")
    File(file.parentFile, "added.txt").writeText("by path")
    assertEquals("first", resolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() })
    assertEquals("5", row(uri, MediaColumns.SIZE)[MediaColumns.SIZE])
    waitUntil("the added file is listed") { names(downloads).toSet() == setOf("there.txt", "added.txt") }
  }

  @Test
  fun aTrashedItemIsHiddenButNotGone() {
    val uri = resolver.insert(downloads, values("old.txt", "text/plain"))!!
    save(uri, byteArrayOf(1))
    resolver.update(uri, ContentValues().apply { put(MediaColumns.IS_TRASHED, 1) }, null, null)
    assertEquals(emptyList<String>(), names(downloads))
    assertEquals(listOf("old.txt"), names(downloads, Bundle().apply { putInt(MediaStore.QUERY_ARG_MATCH_TRASHED, MediaStore.MATCH_ONLY) }))
    resolver.update(uri, ContentValues().apply { put(MediaColumns.IS_TRASHED, 0) }, null, null)
    assertEquals(listOf("old.txt"), names(downloads))
  }

  @Test
  fun namesThatDifferOnlyInCaseAreTheSameName() {
    val folder = File(Environment.getExternalStorageDirectory(), "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER")
    val first = resolver.insert(downloads, values("Photo.txt", "text/plain"))!!
    save(first, "1".toByteArray())
    val second = resolver.insert(downloads, values("photo.txt", "text/plain"))!!
    save(second, "2".toByteArray())
    assertEquals(listOf("Photo.txt", "photo (1).txt"), names(downloads))
    assertEquals("1", resolver.openInputStream(first)!!.use { it.readBytes().decodeToString() })
    assertEquals("2", resolver.openInputStream(second)!!.use { it.readBytes().decodeToString() })
    resolver.delete(second, null, null)

    // Its own name in another case is free to an item.
    assertEquals(1, resolver.update(first, ContentValues().apply { put(MediaColumns.DISPLAY_NAME, "PHOTO.txt") }, null, null))
    assertEquals(listOf("PHOTO.txt"), folder.list()!!.toList())
    assertEquals(listOf("PHOTO.txt"), names(downloads))
    assertEquals("1", resolver.openInputStream(first)!!.use { it.readBytes().decodeToString() })

    // And so is a folder's: no second one beside it.
    val third = resolver.insert(downloads, values("third.txt", "text/plain", Environment.DIRECTORY_DOWNLOADS.lowercase()))!!
    save(third, "3".toByteArray())
    assertEquals(setOf("PHOTO.txt", "third.txt"), folder.list()!!.toSet())
    assertEquals(setOf("PHOTO.txt", "third.txt"), names(downloads).toSet())
  }

  @Test
  fun filesThatDifferOnlyInCaseAreListedOnce() {
    val folder = File(Environment.getExternalStorageDirectory(), "${Environment.DIRECTORY_DOWNLOADS}/$FOLDER").apply { mkdirs() }
    // Inserted but never written, and then written by path in another case.
    resolver.insert(downloads, values("Later.txt", "text/plain"))!!
    File(folder, "later.txt").writeText("by path")
    assertEquals(listOf("later.txt"), names(downloads))
    // One file on a device and a Mac, two on a Linux host.
    File(folder, "A.txt").writeText("upper")
    File(folder, "a.txt").writeText("lower")
    assertEquals(listOf("a.txt", "later.txt"), names(downloads).map { it.lowercase() }.sorted())
    save(resolver.insert(downloads, values("after.txt", "text/plain"))!!, byteArrayOf(1))
    assertEquals(3, names(downloads).size)
  }

  @Test
  fun aBrokenVideoIsListedAndHoldsUpNothing() {
    // 172 bytes, with a fragment of two billion samples.
    save(resolver.insert(downloads, values("broken.mp4", "video/mp4"))!!, BrokenMp4.fragment(2_000_000_000))
    save(resolver.insert(downloads, values("fine.txt", "text/plain"))!!, byteArrayOf(1))
    assertEquals(setOf("broken.mp4", "fine.txt"), names(downloads).toSet())
    assertEquals(listOf("broken.mp4"), names(videos))
  }

  @Test
  @Suppress("DEPRECATION")
  fun theOldCallsGiveTheSavedPicture() {
    val picture = Bitmap.createBitmap(40, 30, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.BLUE) }
    val uri = Uri.parse(MediaStore.Images.Media.insertImage(resolver, picture, "apksim-old", null))
    try {
      val saved = MediaStore.Images.Media.getBitmap(resolver, uri)
      assertEquals(40 to 30, saved.width to saved.height)
      val middle = saved.getPixel(20, 15)
      assertTrue(Integer.toHexString(middle), Color.blue(middle) > 240 && Color.red(middle) < 20)
      val small = MediaStore.Images.Thumbnails.getThumbnail(resolver, ContentUris.parseId(uri), MediaStore.Images.Thumbnails.MINI_KIND, null)
      assertTrue(small != null && Color.blue(small.copy(Bitmap.Config.ARGB_8888, false).getPixel(small.width / 2, small.height / 2)) > 240)
    } finally {
      resolver.delete(uri, null, null)
    }
    assertThrows(FileNotFoundException::class.java) { MediaStore.Images.Media.getBitmap(resolver, uri) }

    val clip = resolver.insert(videos, values("clip.mp4", "video/mp4", Environment.DIRECTORY_MOVIES))!!
    save(clip, asset("h264-baseline.mp4"))
    assertNotNull(MediaStore.Video.Thumbnails.getThumbnail(resolver, ContentUris.parseId(clip), MediaStore.Video.Thumbnails.MINI_KIND, null))
  }

  @Test
  fun theSharedStorageIsMounted() {
    val root = Environment.getExternalStorageDirectory()
    assertEquals(Environment.MEDIA_MOUNTED, Environment.getExternalStorageState())
    assertEquals(Environment.MEDIA_MOUNTED, Environment.getExternalStorageState(File(root, Environment.DIRECTORY_DOWNLOADS)))
    assertTrue(Environment.isExternalStorageEmulated())
    assertTrue(MediaStore.VOLUME_EXTERNAL_PRIMARY in MediaStore.getExternalVolumeNames(context))
    val volume = context.getSystemService(android.os.storage.StorageManager::class.java).primaryStorageVolume
    assertEquals(Environment.MEDIA_MOUNTED, volume.state)
    assertEquals(root, volume.directory)
  }

  /** On apksim, a state or volume a test registers with Robolectric's shadows is what the app gets. */
  @Test
  fun theStorageATestRegisteredWins() {
    val environment = shadowClass("org.robolectric.shadows.ShadowEnvironment")
    val manager = context.getSystemService(android.os.storage.StorageManager::class.java)
    val root = Environment.getExternalStorageDirectory()
    val card = File(root, "card")
    environment.getMethod("setExternalStorageState", File::class.java, String::class.java).invoke(null, card, Environment.MEDIA_UNMOUNTED)
    assertEquals(Environment.MEDIA_UNMOUNTED, Environment.getExternalStorageState(card))
    assertEquals(Environment.MEDIA_MOUNTED, Environment.getExternalStorageState(root))
    environment.getMethod("setExternalStorageState", String::class.java).invoke(null, Environment.MEDIA_REMOVED)
    assertEquals(Environment.MEDIA_REMOVED, Environment.getExternalStorageState())
    assertEquals(Environment.MEDIA_REMOVED, Environment.getExternalStorageState(root))
    assertEquals(emptySet<String>(), MediaStore.getExternalVolumeNames(context))

    val volume = manager.primaryStorageVolume
    val shadow = shadowClass("org.robolectric.shadow.api.Shadow").getMethod("extract", Any::class.java).invoke(null, manager)!!
    shadow.javaClass.getMethod("addStorageVolume", volume.javaClass).invoke(shadow, volume)
    environment.getMethod("setExternalStorageState", String::class.java).invoke(null, Environment.MEDIA_MOUNTED)
    assertEquals("the test's volume alone", listOf(Environment.MEDIA_REMOVED), manager.storageVolumes.map { it.state })
  }

  private fun shadowClass(name: String): Class<*> = try {
    Class.forName(name, true, MediaStore::class.java.classLoader)
  } catch (e: ClassNotFoundException) {
    org.junit.Assume.assumeNoException("a device has no shadows", e)
    throw e
  }

  /**
   * On apksim, what a test registers with Robolectric's ShadowContentResolver (registerInputStream, registerOutputStream)
   * answers for its Uri before MediaStore does.
   */
  @Test
  fun aStreamATestRegisteredWins() {
    val shadow = shadowClass("org.robolectric.shadow.api.Shadow").getMethod("extract", Any::class.java).invoke(null, resolver)!!
    val uri = ContentUris.withAppendedId(images, 987654)
    shadow.javaClass.getMethod("registerInputStream", Uri::class.java, java.io.InputStream::class.java)
      .invoke(shadow, uri, "registered".byteInputStream())
    assertEquals("registered", resolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() })
    val out = java.io.ByteArrayOutputStream()
    shadow.javaClass.getMethod("registerOutputStream", Uri::class.java, java.io.OutputStream::class.java).invoke(shadow, uri, out)
    save(uri, "taken".toByteArray())
    assertEquals("taken", out.toString())
  }

  private companion object {
    const val FOLDER = "apksim-mediastore"
  }
}
