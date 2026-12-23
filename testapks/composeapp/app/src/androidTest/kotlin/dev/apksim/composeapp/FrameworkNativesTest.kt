package dev.apksim.composeapp

import android.content.Context
import android.database.Cursor
import android.database.CursorWindow
import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Parcel
import android.os.Process
import android.os.SharedMemory
import android.os.SystemClock
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.widget.FrameLayout
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.io.FileDescriptor
import java.io.FileInputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ReadOnlyBufferException
import java.nio.file.Files
import java.nio.file.attribute.UserDefinedFileAttributeView
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeNotNull
import org.junit.Test
import org.junit.runner.RunWith

/** Framework natives whose default answer (0, null) misled the code that asked, found by the `gaps` tripwire in CI. */
@RunWith(AndroidJUnit4::class)
class FrameworkNativesTest {
  private val context = ApplicationProvider.getApplicationContext<Context>()

  /**
   * A view group looks for the child under a mouse event at its cursor position, not at its pointer's. Unanswered, that
   * was (0, 0): a wheel over a list below a toolbar went to the toolbar, or to nothing.
   */
  @Test
  fun aMouseWheelReachesTheViewUnderIt() {
    val hits = mutableListOf<String>()
    val root = FrameLayout(context)
    fun child(name: String, top: Int) = root.addView(View(context).apply {
      setOnGenericMotionListener { _, e -> hits += "$name ${e.x.toInt()},${e.y.toInt()}"; true }
    }, FrameLayout.LayoutParams(100, 50).apply { topMargin = top })
    child("top", 0)
    child("below", 50)
    val exactly = { px: Int -> View.MeasureSpec.makeMeasureSpec(px, View.MeasureSpec.EXACTLY) }
    root.measure(exactly(100), exactly(100))
    root.layout(0, 0, 100, 100)

    val now = SystemClock.uptimeMillis()
    val props = MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_MOUSE }
    val coords = MotionEvent.PointerCoords().apply { x = 40f; y = 80f; setAxisValue(MotionEvent.AXIS_VSCROLL, -1f) }
    val wheel = MotionEvent.obtain(now, now, MotionEvent.ACTION_SCROLL, 1, arrayOf(props), arrayOf(coords), 0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0)
    root.dispatchGenericMotionEvent(wheel)
    wheel.recycle()
    assertEquals(listOf("below 40,30"), hits)
  }

  /** getName and getCanonicalName were null for a codec made by type, where the API says they never are. */
  @Test
  fun aCodecMadeByTypeHasItsName() {
    val type = MediaFormat.MIMETYPE_AUDIO_AAC
    val listed = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder && type in it.supportedTypes }
    assumeNotNull(listed.firstOrNull())
    val codec = MediaCodec.createDecoderByType(type)
    try {
      assertNotNull(codec.name)
      assertNotNull("${codec.name} is not listed", listed.find { it.name == codec.name })
      assertNotNull(codec.canonicalName)
    } finally {
      codec.release()
    }
  }

  /** So does one whose type has no codec in apksim (a phone has all three; MediaCodecsTest has the encoders that are listed), and it is not a decoder's name for an encoder. */
  @Test
  fun aCodecOfAnotherTypeHasANameToo() {
    val decoders = MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.filter { !it.isEncoder }.map { it.name }
    fun check(what: String, codec: MediaCodec, encoder: Boolean) {
      try {
        assertNotNull("$what: name", codec.name)
        assertNotNull("$what: canonicalName", codec.canonicalName)
        if (encoder) assertFalse("$what is the decoder ${codec.name}", codec.name in decoders)
      } finally {
        codec.release()
      }
    }
    check("FLAC decoder", MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_FLAC), false)
    check("VP8 encoder", MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_VP8), true)
    check("FLAC encoder", MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_FLAC), true)
  }

  /** SharedMemory.isRegionReadOnly, which only the newest levels have. */
  private fun readOnly(memory: SharedMemory) =
    SharedMemory::class.java.methods.find { it.name == "isRegionReadOnly" }?.invoke(memory) as Boolean?

  private fun errno(what: String, expected: Int, call: () -> Any?) {
    val e = assertThrows(what, ErrnoException::class.java) { call() }
    assertEquals("$what: ${e.message}", OsConstants.errnoName(expected), OsConstants.errnoName(e.errno))
  }

  /** A provider or service in another process hands a Cursor over as a CursorWindow in a Parcel. */
  @Test
  fun aCursorWindowGoesThroughAParcel() {
    val blob = ByteArray(300_000) { it.toByte() }
    fun sent(window: CursorWindow): CursorWindow {
      val parcel = Parcel.obtain()
      parcel.writeInt(1)
      window.writeToParcel(parcel, 0)
      parcel.writeInt(2)
      parcel.setDataPosition(0)
      assertEquals(1, parcel.readInt())
      val copy = CursorWindow.CREATOR.createFromParcel(parcel)
      assertEquals("what follows the window", 2, parcel.readInt())
      parcel.recycle()
      return copy
    }
    CursorWindow("rows").use { window ->
      window.startPosition = 5
      assertTrue(window.setNumColumns(6))
      assertTrue(window.allocRow() && window.allocRow())
      assertTrue(window.putLong(Long.MIN_VALUE, 5, 0) && window.putDouble(0.1, 5, 1) && window.putString("Zoë 🙂", 5, 2))
      assertTrue(window.putBlob(blob, 5, 3) && window.putNull(5, 4))  // the sixth is left unset, which is null
      assertTrue(window.putString("", 6, 0) && window.putBlob(ByteArray(0), 6, 1))
      sent(window).use { copy ->
        assertEquals(listOf(5, 2), listOf(copy.startPosition, copy.numRows))
        assertEquals(Long.MIN_VALUE, copy.getLong(5, 0))
        assertEquals(0.1, copy.getDouble(5, 1), 0.0)
        assertEquals("Zoë 🙂", copy.getString(5, 2))
        assertArrayEquals(blob, copy.getBlob(5, 3))
        assertEquals(listOf(Cursor.FIELD_TYPE_NULL, Cursor.FIELD_TYPE_NULL), listOf(copy.getType(5, 4), copy.getType(5, 5)))
        assertEquals("", copy.getString(6, 0))
        assertEquals(listOf(Cursor.FIELD_TYPE_BLOB, 0), listOf(copy.getType(6, 1), copy.getBlob(6, 1).size))
      }
    }
    // Text alone, of more bytes than characters: the copy's size is reckoned from its length.
    CursorWindow("text", 2L shl 20).use { window ->
      val text = "Zoë 🙂 日本語 ".repeat(100)
      assertTrue(window.setNumColumns(2))
      for (row in 0 until 400) {
        assertTrue(window.allocRow() && window.putLong(row.toLong(), row, 0) && window.putString("$row $text", row, 1))
      }
      sent(window).use { copy ->
        assertEquals(400, copy.numRows)
        for (row in 0 until 400) assertEquals("$row $text", copy.getString(row, 1))
      }
    }
    CursorWindow("empty").use { window -> sent(window).use { assertEquals(0, it.numRows) } }
  }

  /** What setProtect took away stays away for every later map, also of the memory's copy read from a Parcel (issue 1058). */
  @Test
  fun aSharedMemoryMadeReadOnlyCannotBeMappedToWrite() {
    val (read, write) = OsConstants.PROT_READ to OsConstants.PROT_WRITE
    SharedMemory.create("apksim", 64).use { memory ->
      val before = memory.mapReadWrite()
      before.put(0, 7)
      assertTrue(memory.setProtect(read or write))
      assertFalse(readOnly(memory) ?: false)
      assertTrue(memory.setProtect(read))
      assertTrue(readOnly(memory) ?: true)
      errno("mapReadWrite", OsConstants.EPERM) { memory.mapReadWrite() }
      errno("map(PROT_WRITE)", OsConstants.EPERM) { memory.map(write, 0, 64) }
      assertFalse("protection given back", memory.setProtect(read or write))
      assertTrue(memory.setProtect(read))

      val after = memory.mapReadOnly()
      before.put(1, 8)  // a map made before keeps what it could do
      assertEquals(listOf<Byte>(7, 8), listOf(after[0], after[1]))
      assertTrue("a read-only map is a read-only buffer", after.isReadOnly)
      assertThrows(ReadOnlyBufferException::class.java) { after.put(0, 1) }

      val parcel = Parcel.obtain()
      memory.writeToParcel(parcel, 0)
      parcel.setDataPosition(0)
      val copy = SharedMemory.CREATOR.createFromParcel(parcel)
      parcel.recycle()
      errno("mapReadWrite of the copy", OsConstants.EPERM) { copy.mapReadWrite() }
      assertEquals(7.toByte(), copy.mapReadOnly()[0])
      SharedMemory.unmap(after)
      SharedMemory.unmap(before)

      assertTrue(memory.setProtect(OsConstants.PROT_NONE))
      errno("mapReadOnly of nothing", OsConstants.EPERM) { memory.mapReadOnly() }
    }
    // One made later, whose descriptor may have the first's number, starts with everything allowed.
    SharedMemory.create(null, 1).use { SharedMemory.unmap(it.mapReadWrite()) }
  }

  /** An app may "change" a file's owner to itself and its group to one of its own, and nothing else. */
  @Test
  fun chownTakesOnlyTheAppsOwnIds() {
    val file = File.createTempFile("owner", null, context.cacheDir)
    val own = Process.myUid()
    assertEquals("getuid, geteuid, getgid, getegid", List(4) { own }, listOf(Os.getuid(), Os.geteuid(), Os.getgid(), Os.getegid()))
    RandomAccessFile(file, "rw").use { open ->
      val calls = listOf<Pair<String, (Int, Int) -> Unit>>(
        "chown" to { u, g -> Os.chown(file.path, u, g) },
        "lchown" to { u, g -> Os.lchown(file.path, u, g) },
        "fchown" to { u, g -> Os.fchown(open.fd, u, g) })
      for ((name, call) in calls) {
        call(own, own)
        call(-1, own)
        call(own, -1)
        call(-1, -1)
        call(Os.getuid(), Os.getgid())
        errno("$name to root", OsConstants.EPERM) { call(0, -1) }
        errno("$name to another app", OsConstants.EPERM) { call(own + 1, own) }
        errno("$name to root's group", OsConstants.EPERM) { call(-1, 0) }
        // A file takes the owner another of the app's has, as code that replaces a file gives it.
        for (s in listOf(Os.stat(file.path), Os.lstat(file.path), Os.fstat(open.fd), Os.stat(context.cacheDir.path))) {
          assertEquals("st_uid", own, s.st_uid)
          call(s.st_uid, if (s.st_gid == Os.stat(file.path).st_gid) s.st_gid else -1)
        }
      }
      assertEquals("the system's files are root's", 0, Os.stat("/").st_uid)  // not /system: the Linux image has none
      for (path in listOf("/proc/self", "/proc/self/stat")) assertEquals("$path is the process's own", own, Os.stat(path).st_uid)
      FileInputStream("/proc/self/stat").use { assertEquals("/proc/self/stat, open", own, Os.fstat(it.fd).st_uid) }
      for (path in listOf("/dev/urandom", "/etc/hosts")) {
        FileInputStream(path).use { assertEquals("$path, open", 0, Os.fstat(it.fd).st_uid) }
        assertEquals(path, 0, Os.stat(path).st_uid)
      }
    }
    file.delete()
    errno("chown of nothing", OsConstants.ENOENT) { Os.chown(file.path, own, own) }
    errno("lchown of nothing", OsConstants.ENOENT) { Os.lchown(file.path, 0, 0) }
    errno("fchown of a closed file", OsConstants.EBADF) { Os.fchown(FileDescriptor(), own, own) }
  }

  /** The mode through a descriptor is the file's, as Os.chmod's. */
  @Test
  fun fchmodAppliesTheMode() {
    val file = File.createTempFile("mode", null, context.cacheDir)
    try {
      // Owner bits only: file.canWrite() stays true as root in a container, and group/other stay what the host gave.
      fun owner() = Files.getPosixFilePermissions(file.toPath()).map { it.name }.filter { it.startsWith("OWNER_") }.toSet()
      RandomAccessFile(file, "rw").use { open ->
        Os.fchmod(open.fd, 0b100_000_000)  // 0400
        assertEquals(setOf("OWNER_READ"), owner())
        Os.fchmod(open.fd, 0b110_000_000)  // 0600
        assertEquals(setOf("OWNER_READ", "OWNER_WRITE"), owner())
      }
    } finally {
      file.delete()
    }
    errno("fchmod of a closed file", OsConstants.EBADF) { Os.fchmod(FileDescriptor(), 0b110_000_000) }
  }

  @Test
  fun extendedAttributesAreKeptWithTheFile() {
    val file = File.createTempFile("attributes", null, context.cacheDir)
    val folder = File(file.path + ".dir").apply { mkdir() }
    val (one, two) = "user.one" to "user.two"
    val (create, replace) = 1 to 2  // Linux's; OsConstants.XATTR_CREATE and XATTR_REPLACE are hidden
    for (path in listOf(file.path, folder.path)) {
      fun names() = Os.listxattr(path).filter { !it.startsWith("security.") }.sorted()  // a device lists SELinux's
      assertEquals(emptyList<String>(), names())
      errno("getxattr of none", OsConstants.ENODATA) { Os.getxattr(path, one) }
      errno("removexattr of none", OsConstants.ENODATA) { Os.removexattr(path, one) }
      errno("XATTR_REPLACE of none", OsConstants.ENODATA) { Os.setxattr(path, one, byteArrayOf(1), replace) }
      Os.setxattr(path, one, byteArrayOf(1, 0, -1), create)
      errno("XATTR_CREATE again", OsConstants.EEXIST) { Os.setxattr(path, one, byteArrayOf(2), create) }
      assertArrayEquals(byteArrayOf(1, 0, -1), Os.getxattr(path, one))
      Os.setxattr(path, one, byteArrayOf(3), replace)
      Os.setxattr(path, two, byteArrayOf(), 0)
      assertArrayEquals(byteArrayOf(3), Os.getxattr(path, one))
      assertArrayEquals(byteArrayOf(), Os.getxattr(path, two))
      assertEquals(listOf(one, two), names())
      // Other namespaces are the system's.
      errno("trusted.", OsConstants.EPERM) { Os.setxattr(path, "trusted.x", byteArrayOf(1), 0) }
      errno("trusted.", OsConstants.ENODATA) { Os.getxattr(path, "trusted.x") }
      errno("no namespace", OsConstants.EOPNOTSUPP) { Os.setxattr(path, "x", byteArrayOf(1), 0) }
      errno("an unknown flag", OsConstants.EINVAL) { Os.setxattr(path, one, byteArrayOf(1), 4) }
      errno("a name too long", OsConstants.ERANGE) { Os.setxattr(path, "user." + "x".repeat(300), byteArrayOf(1), 0) }
      Os.removexattr(path, one)
      assertEquals(listOf(two), names())
    }
    val moved = File(file.path + ".moved")
    assertTrue(file.renameTo(moved))
    assertEquals("an attribute goes with its file", 0, Os.getxattr(moved.path, two).size)
    assertTrue(moved.setWritable(false))
    errno("setxattr of a read-only file", OsConstants.EACCES) { Os.setxattr(moved.path, one, byteArrayOf(1), 0) }
    moved.delete()
    folder.delete()
    errno("getxattr of no file", OsConstants.ENOENT) { Os.getxattr(moved.path, two) }
    errno("setxattr of no file", OsConstants.ENOENT) { Os.setxattr(moved.path, two, byteArrayOf(1), 0) }
    errno("listxattr of no file", OsConstants.ENOENT) { Os.listxattr(moved.path) }
  }

  /** What apksim notes on a file put on /sdcard from outside (MediaStore's owner) is in no device's list, nor the app's to take off. */
  @Test
  fun apksimsMarkOnAPushedFileIsNotTheApps() {
    val file = File.createTempFile("pushed", null, context.cacheDir)
    val host = Files.getFileAttributeView(file.toPath(), UserDefinedFileAttributeView::class.java)
    assumeNotNull(host)  // a device has none
    host.write("apksim.pushed", ByteBuffer.wrap(byteArrayOf(1)))
    val mark = "user.apksim.pushed"
    assertEquals(emptyList<String>(), Os.listxattr(file.path).toList())
    errno("getxattr", OsConstants.ENODATA) { Os.getxattr(file.path, mark) }
    errno("removexattr", OsConstants.ENODATA) { Os.removexattr(file.path, mark) }
    errno("setxattr", OsConstants.EPERM) { Os.setxattr(file.path, mark, byteArrayOf(), 0) }
    assertEquals(listOf("apksim.pushed"), host.list())
    file.delete()
  }
}
