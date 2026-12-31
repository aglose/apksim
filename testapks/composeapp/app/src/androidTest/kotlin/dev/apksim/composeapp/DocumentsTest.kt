package dev.apksim.composeapp

import android.content.Intent
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.MediaStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * What an app does with a folder it was given (ACTION_OPEN_DOCUMENT_TREE): the system's documents provider over
 * /sdcard. The URI is written here as the chooser would give it; a device refuses one nobody granted, so all but the
 * app's own provider is for apksim, which does not check who reads. ci-smoke chooses one (apksim://documents).
 */
@RunWith(AndroidJUnit4::class)
class DocumentsTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val resolver = context.contentResolver
  private val sdcard = Environment.getExternalStorageDirectory()
  private val folder = File(sdcard, "Saf Trips")
  private val tree = DocumentsContract.buildTreeDocumentUri(AUTHORITY, "primary:Saf Trips")

  @Before fun aFolder() {
    assumeTrue("a device wants a grant", Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/"))
    folder.deleteRecursively()
    assertTrue(folder.mkdirs())
  }

  @After fun nothingLeft() {
    folder.deleteRecursively()
  }

  private fun doc(path: String = "") = DocumentsContract.buildDocumentUriUsingTree(tree, "primary:Saf Trips$path")
  private fun create(name: String, type: String = "text/plain", parent: Uri = doc()) = DocumentsContract.createDocument(resolver, parent, type, name)!!
  private fun write(uri: Uri, text: String, mode: String = "w") = resolver.openOutputStream(uri, mode)!!.use { it.write(text.toByteArray()) }
  private fun read(uri: Uri) = resolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() }
  private fun id(uri: Uri) = DocumentsContract.getDocumentId(uri)

  private fun children(of: Uri): Map<String, Int> =
    resolver.query(DocumentsContract.buildChildDocumentsUriUsingTree(tree, id(of)), arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_FLAGS), null, null, null)!!
      .use { c -> buildMap { while (c.moveToNext()) put(c.getString(0), c.getInt(1)) } }

  // Whoever asks first makes the provider. Nothing in this test has (whatever ran before it: the framework, and its
  // providers with it, is reset between tests), so this thread does.
  @Test fun aThreadWithoutALooperCanAskFirst() {
    var type: String? = null
    Thread { type = runCatching { resolver.query(doc(), null, null, null, null)!!.use { it.moveToFirst(); it.getString(it.getColumnIndexOrThrow(Document.COLUMN_MIME_TYPE)) } }.getOrElse { "$it" } }
      .apply { start(); join() }
    assertEquals(Document.MIME_TYPE_DIR, type)
  }

  @Test fun itsUrisAreDocuments() {
    assertTrue(DocumentsContract.isTreeUri(tree))
    assertTrue(DocumentsContract.isDocumentUri(context, doc()))
    assertFalse(DocumentsContract.isDocumentUri(context, MediaStore.Files.getContentUri("external", 1)))
  }

  @Test fun filesAreMadeWrittenAndRead() {
    val note = create("note")
    assertEquals("primary:Saf Trips/note.txt", id(note))
    write(note, "hello")
    assertEquals("hello", File(folder, "note.txt").readText())
    write(note, "by", "wt")
    write(note, "e", "wa")
    assertEquals("bye", read(note))
    assertEquals(3, resolver.openFileDescriptor(note, "rw")!!.use { it.statSize })
    assertEquals("text/plain", resolver.getType(note))
    assertEquals("primary:Saf Trips/note (1).txt", id(create("note")))
    assertEquals("primary:Saf Trips/a_b.pdf", id(create("a/b.pdf", "application/pdf")))
  }

  @Test fun whatIsInItIsListed() {
    File(folder, "by hand.txt").writeText("x")  // put there by java.io.File, as another app's would be
    create("sub", Document.MIME_TYPE_DIR)
    val all = children(doc())
    assertEquals(setOf("by hand.txt", "sub"), all.keys)
    val file = Document.FLAG_SUPPORTS_WRITE or Document.FLAG_SUPPORTS_DELETE or Document.FLAG_SUPPORTS_RENAME or Document.FLAG_SUPPORTS_MOVE
    assertEquals(file, all.getValue("by hand.txt") and file)
    assertTrue(all.getValue("sub") and Document.FLAG_DIR_SUPPORTS_CREATE != 0)
    assertEquals(emptySet<String>(), children(doc("/sub")).keys)
  }

  @Test fun filesAreRenamedMovedAndDeleted() {
    val sub = create("sub", Document.MIME_TYPE_DIR)
    val renamed = DocumentsContract.renameDocument(resolver, create("note"), "other.txt")!!
    val moved = DocumentsContract.moveDocument(resolver, renamed, doc(), sub)!!
    assertEquals("primary:Saf Trips/sub/other.txt", id(moved))
    assertEquals(listOf("sub", "sub/other.txt"), folder.walk().drop(1).map { it.relativeTo(folder).path }.toList())
    val path = DocumentsContract.findDocumentPath(resolver, moved)!!
    assertEquals(listOf("primary:Saf Trips", "primary:Saf Trips/sub", "primary:Saf Trips/sub/other.txt"), path.path)
    assertTrue(DocumentsContract.deleteDocument(resolver, sub))
    assertEquals(emptyList<String>(), folder.list()!!.toList())
  }

  @Test fun whoWatchesAFolderHearsOfANewFile() {
    val told = CountDownLatch(1)
    resolver.query(DocumentsContract.buildChildDocumentsUriUsingTree(tree, "primary:Saf Trips"), null, null, null, null)!!.use { c ->
      c.registerContentObserver(object : ContentObserver(Handler(Looper.getMainLooper())) {
        override fun onChange(self: Boolean) = told.countDown()
      })
      create("note")
      assertTrue(told.await(20, TimeUnit.SECONDS))
    }
  }

  @Test fun nothingOutsideItIsReached() {
    val outside = File(sdcard, "saf-outside.txt").apply { writeText("x") }
    try {
      for (at in listOf("primary:saf-outside.txt", "primary:Saf Trips/../saf-outside.txt", "other:Saf Trips")) {
        val thrown = assertThrows(at, Exception::class.java) { read(DocumentsContract.buildDocumentUriUsingTree(tree, at)) }
        assertTrue("$thrown", thrown is SecurityException || thrown is IllegalArgumentException || thrown is java.io.FileNotFoundException)
      }
    } finally {
      outside.delete()
    }
  }

  // Since Android 11 no app gets these as a whole, and other apps' folders are not shown.
  @Test fun theFoldersNoAppIsGivenAreMarked() {
    File(sdcard, "Android/data").mkdirs()
    File(sdcard, "Download").mkdirs()
    fun of(id: String) = resolver.query(DocumentsContract.buildChildDocumentsUri(AUTHORITY, id), arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_FLAGS), null, null, null)!!
      .use { c -> buildMap { while (c.moveToNext()) put(c.getString(0), c.getInt(1) and Document.FLAG_DIR_BLOCKS_OPEN_DOCUMENT_TREE != 0) } }
    val root = of("primary:")
    assertEquals(mapOf("Android" to true, "Download" to true, "Saf Trips" to false), root.filterKeys { it in setOf("Android", "Download", "Saf Trips") })
    assertFalse("data" in of("primary:Android"))
    // Nor under an id of the app's own making, with a slash too many.
    val flags = resolver.query(DocumentsContract.buildDocumentUri(AUTHORITY, "primary:Download/"), arrayOf(Document.COLUMN_FLAGS), null, null, null)!!.use { c -> c.moveToFirst(); c.getInt(0) }
    assertTrue(flags and Document.FLAG_DIR_BLOCKS_OPEN_DOCUMENT_TREE != 0)
  }

  // ContentResolver asked it in a way DocumentsProvider refuses.
  @Test fun aProviderTheAppShipsIsListed() {
    val names = resolver.query(DocumentsContract.buildChildDocumentsUri("${context.packageName}.documents", "all"), arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null)!!
      .use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
    assertEquals(listOf("one.txt", "two.txt"), names)
  }

  @Test fun aFolderIsKept() {
    if (Build.FINGERPRINT.startsWith("apksim/standalone/")) {  // that engine keeps what a chooser gave, as a device does (scripts/picker-check.py)
      assertThrows(SecurityException::class.java) { resolver.takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
      assertEquals(listOf<Uri>(), resolver.persistedUriPermissions.map { it.uri })
      return
    }
    resolver.takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION)
    assertEquals(listOf(tree), resolver.persistedUriPermissions.map { it.uri })
  }

  private companion object {
    const val AUTHORITY = "com.android.externalstorage.documents"
  }
}
