package dev.apksim.composeapp

import android.content.Context
import android.os.Build
import android.os.FileUtils
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.StatFs
import android.os.storage.StorageManager
import android.system.ErrnoException
import android.system.Int64Ref
import android.system.Os
import android.system.OsConstants
import android.system.OsConstants.O_APPEND
import android.system.OsConstants.O_CREAT
import android.system.OsConstants.O_EXCL
import android.system.OsConstants.O_NOFOLLOW
import android.system.OsConstants.O_RDONLY
import android.system.OsConstants.O_RDWR
import android.system.OsConstants.O_TRUNC
import android.system.OsConstants.O_WRONLY
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileDescriptor
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.lang.reflect.InvocationTargetException
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** android.system.Os on files: each call does what it says, or throws the errno the system call gives (issue 1170). */
@RunWith(AndroidJUnit4::class)
class OsFilesTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val dir = File(context.cacheDir, "os-files")

  @Before
  fun emptyFolder() {
    dir.deleteRecursively()
    assertTrue(dir.mkdirs())
  }

  private fun file(name: String, text: String? = null) = File(dir, name).apply { if (text != null) writeText(text) }

  private fun errno(what: String, expected: Int, call: () -> Any?) {
    val e = assertThrows(what, ErrnoException::class.java) { call() }
    assertEquals("$what: ${e.message}", OsConstants.errnoName(expected), OsConstants.errnoName(e.errno))
  }

  private fun write(fd: FileDescriptor, text: String) = assertEquals(text.length, Os.write(fd, text.toByteArray(), 0, text.length))

  @Test
  fun statOfNothingFails() {
    val f = file("file", "hello")
    Os.symlink("nowhere", file("dangling").path)
    for ((name, stat) in listOf("stat" to Os::stat, "lstat" to Os::lstat)) {
      errno("$name of a missing file", OsConstants.ENOENT) { stat(file("missing").path) }
      errno("$name in a missing folder", OsConstants.ENOENT) { stat(file("missing/x").path) }
      errno("$name of nothing", OsConstants.ENOENT) { stat("") }
      errno("$name through a file", OsConstants.ENOTDIR) { stat(File(f, "x").path) }
      errno("$name of a name too long", OsConstants.ENAMETOOLONG) { stat(file("n".repeat(300)).path) }
    }
    errno("stat of a dangling link", OsConstants.ENOENT) { Os.stat(file("dangling").path) }
    Os.symlink("loop", file("loop").path)
    errno("stat of a link to itself", OsConstants.ELOOP) { Os.stat(file("loop").path) }
  }

  @Test
  fun statTellsOfTheFileItself() {
    val f = file("file", "hello")
    val before = System.currentTimeMillis() / 1000
    val s = Os.stat(f.path)
    assertTrue("S_ISREG", OsConstants.S_ISREG(s.st_mode))
    assertEquals(5L, s.st_size)
    assertEquals(1L, s.st_nlink)
    assertTrue("st_ino ${s.st_ino}", s.st_ino != 0L)
    assertTrue("st_blocks ${s.st_blocks}", s.st_blocks > 0)
    for (t in listOf(s.st_atime, s.st_mtime, s.st_ctime)) assertTrue("$t, now $before", t in before - 60..before + 60)
    assertEquals(s.st_mtime, s.st_mtim.tv_sec)
    val other = Os.stat(file("other", "x").path)
    assertNotEquals(s.st_ino, other.st_ino)
    assertEquals(s.st_dev, other.st_dev)
    for (mode in listOf(384 /* 0600 */, 256 /* 0400 */, 448 /* 0700 */)) {
      Os.chmod(f.path, mode)
      assertEquals(mode, Os.stat(f.path).st_mode and OsConstants.S_IRWXU)
    }
    assertTrue("S_ISDIR", OsConstants.S_ISDIR(Os.stat(dir.path).st_mode))
  }

  @Test
  fun lstatTellsOfTheLink() {
    val f = file("file", "hello")
    val link = file("link")
    Os.symlink(f.path, link.path)
    assertEquals(f.path, Os.readlink(link.path))
    assertTrue("S_ISLNK", OsConstants.S_ISLNK(Os.lstat(link.path).st_mode))
    assertTrue("S_ISREG", OsConstants.S_ISREG(Os.stat(link.path).st_mode))
    assertEquals(Os.stat(f.path).st_ino, Os.stat(link.path).st_ino)
    assertNotEquals(Os.stat(f.path).st_ino, Os.lstat(link.path).st_ino)
    errno("symlink over a file", OsConstants.EEXIST) { Os.symlink(f.path, link.path) }
  }

  @Test
  fun fstatTellsOfTheOpenFile() {
    val f = file("file", "hello")
    val stream = RandomAccessFile(f, "rw")
    val fd = stream.fd
    val s = Os.fstat(fd)
    assertTrue("S_ISREG", OsConstants.S_ISREG(s.st_mode))
    assertEquals(5L, s.st_size)
    assertEquals(Os.stat(f.path).st_ino, s.st_ino)
    assertEquals(Os.stat(f.path).st_dev, s.st_dev)
    val toWrite = Os.fstat(Os.open(f.path, O_WRONLY, 0))
    assertEquals("the file's mode and device, however it was opened", s.st_mode to s.st_dev, toWrite.st_mode to toWrite.st_dev)
    assertTrue(f.delete())
    assertEquals("still there while it is open", s.st_ino, Os.fstat(fd).st_ino)
    assertEquals(0L, Os.fstat(fd).st_nlink)
    stream.close()
    errno("fstat of a closed file", OsConstants.EBADF) { Os.fstat(fd) }
    errno("fstat of no file", OsConstants.EBADF) { Os.fstat(FileDescriptor()) }
    errno("fstatvfs of a closed file", OsConstants.EBADF) { Os.fstatvfs(fd) }
  }

  @Test
  fun statvfsTellsOfTheFileSystem() {
    val s = Os.statvfs(dir.path)
    assertTrue("f_bsize ${s.f_bsize}", s.f_bsize >= 512)
    assertTrue("f_frsize ${s.f_frsize}", s.f_frsize >= 512)
    assertTrue("free ${s.f_bfree} of ${s.f_blocks}", s.f_blocks > 0 && s.f_bfree in 1..s.f_blocks && s.f_bavail in 1..s.f_blocks)
    assertEquals(255L, s.f_namemax)
    assertEquals("StatFs tells of the same disk", StatFs(dir.path).totalBytes, s.f_blocks * s.f_frsize)
    assertEquals("ST_RDONLY", 0L, s.f_flag and OsConstants.ST_RDONLY.toLong())
    RandomAccessFile(file("file", "hello"), "r").use { assertEquals(s.f_blocks, Os.fstatvfs(it.fd).f_blocks) }
    errno("statvfs of a missing file", OsConstants.ENOENT) { Os.statvfs(file("missing").path) }
  }

  @Test
  fun openFollowsItsFlags() {
    val f = file("file", "hello")
    write(Os.open(f.path, O_WRONLY or O_APPEND, 384), "X")
    assertEquals("helloX", f.readText())
    write(Os.open(f.path, O_RDWR, 0), "J")
    assertEquals("JelloX", f.readText())
    errno("O_EXCL of a file that is there", OsConstants.EEXIST) { Os.open(f.path, O_WRONLY or O_CREAT or O_EXCL, 384) }
    Os.open(f.path, O_WRONLY or O_CREAT or O_TRUNC, 384)
    assertEquals(0L, f.length())
    val made = file("made")
    write(Os.open(made.path, O_WRONLY or O_CREAT or O_EXCL, 384), "new")
    assertEquals("new", made.readText())
    assertEquals(384, Os.stat(made.path).st_mode and OsConstants.S_IRWXU)
    Os.symlink(made.path, file("link").path)
    errno("O_NOFOLLOW of a link", OsConstants.ELOOP) { Os.open(file("link").path, O_RDONLY or O_NOFOLLOW, 0) }
  }

  @Test
  fun openOfAMissingFileMakesNoneByItself() {
    val missing = file("missing")
    for (flags in listOf(O_RDONLY, O_RDWR, O_WRONLY)) for (mode in listOf(0, 384)) {
      errno("open($flags, $mode) of a missing file", OsConstants.ENOENT) { Os.open(missing.path, flags, mode) }
    }
    assertFalse(missing.exists())
    errno("open through a file", OsConstants.ENOTDIR) { Os.open(File(file("file", "x"), "x").path, O_RDONLY, 0) }
    errno("open of a folder to write", OsConstants.EISDIR) { Os.open(dir.path, O_WRONLY, 0) }
  }

  /** A folder is opened to fsync the names in it, as code that replaces a file safely does. */
  @Test
  fun aFolderIsOpenedAndSynced() {
    val fd = Os.open(dir.path, O_RDONLY, 0)
    assertTrue("S_ISDIR", OsConstants.S_ISDIR(Os.fstat(fd).st_mode))
    Os.fsync(fd)
    errno("read of a folder", OsConstants.EISDIR) { Os.read(fd, ByteArray(1), 0, 1) }
  }

  @Test
  fun aDescriptorIsUsedAsItWasOpened() {
    val f = file("file", "hello")
    val read = Os.open(f.path, O_RDONLY, 384)
    errno("write to a file opened to read", OsConstants.EBADF) { Os.write(read, ByteArray(2), 0, 2) }
    errno("read of a file opened to write", OsConstants.EBADF) { Os.read(Os.open(f.path, O_WRONLY, 384), ByteArray(2), 0, 2) }
    assertEquals("hello", f.readText())
    val append = Os.open(f.path, O_RDWR or O_APPEND, 0)
    Os.ftruncate(append, 8)
    assertEquals(8L, f.length())
    Os.ftruncate(append, 2)
    write(append, "y")
    assertEquals("hey", f.readText())
  }

  @Test
  fun aFileIsReplacedThroughATemporaryOne() {
    val f = file("saved", "old")
    val tmp = file("saved.tmp")
    val fd = Os.open(tmp.path, O_WRONLY or O_CREAT or O_TRUNC, 384)
    write(fd, "new")
    Os.fsync(fd)
    Os.rename(tmp.path, f.path)
    assertEquals("new", f.readText())
    assertFalse(tmp.exists())
  }

  @Test
  fun renameMovesOrFails() {
    val f = file("file", "hello")
    errno("rename of a missing file", OsConstants.ENOENT) { Os.rename(file("missing").path, f.path) }
    errno("rename into a missing folder", OsConstants.ENOENT) { Os.rename(f.path, file("none/x").path) }
    val full = file("full").apply { mkdir() }
    File(full, "x").writeText("x")
    val folder = file("folder").apply { mkdir() }
    errno("rename of a folder over a full one", OsConstants.ENOTEMPTY) { Os.rename(folder.path, full.path) }
    errno("rename of a file over a folder", OsConstants.EISDIR) { Os.rename(f.path, folder.path) }
    errno("rename of a folder over a file", OsConstants.ENOTDIR) { Os.rename(folder.path, f.path) }
    Os.rename(full.path, folder.path)
    assertEquals("x", File(folder, "x").readText())
    assertEquals("hello", f.readText())
  }

  @Test
  fun removeRemoves() {
    val f = file("file", "hello")
    Os.remove(f.path)
    assertFalse(f.exists())
    errno("remove of a missing file", OsConstants.ENOENT) { Os.remove(f.path) }
    val folder = file("folder").apply { mkdir() }
    val inside = File(folder, "x").apply { writeText("x") }
    errno("remove of a full folder", OsConstants.ENOTEMPTY) { Os.remove(folder.path) }
    Os.symlink(inside.path, file("link").path)
    Os.remove(file("link").path)
    assertTrue("a link's file stays", inside.delete())
    Os.remove(folder.path)
    assertFalse(folder.exists())
  }

  @Test
  fun mkdirMakesOneFolder() {
    Os.mkdir(file("a").path, 448)
    assertTrue(file("a").isDirectory)
    assertEquals(448, Os.stat(file("a").path).st_mode and OsConstants.S_IRWXU)
    errno("mkdir of a folder that is there", OsConstants.EEXIST) { Os.mkdir(file("a").path, 448) }
    errno("mkdir in a missing folder", OsConstants.ENOENT) { Os.mkdir(file("b/c").path, 448) }
    assertFalse(file("b").exists())
    errno("mkdir in a file", OsConstants.ENOTDIR) { Os.mkdir(File(file("file", "x"), "c").path, 448) }
  }

  /** The framework makes these with Os.mkdir, which makes no parents. */
  @Test
  fun theFoldersOfAContextAreMade() {
    val protected = context.createDeviceProtectedStorageContext()
    val folders = listOf(context, protected).flatMap {
      listOf(it.dataDir, it.filesDir, it.cacheDir, it.codeCacheDir, it.noBackupFilesDir, it.getDir("made", Context.MODE_PRIVATE),
        it.getDatabasePath("x.db").parentFile!!)
    } + context.getExternalFilesDirs(null) + context.externalCacheDirs + context.obbDirs
    for (f in folders) assertTrue("$f", f.isDirectory)
    for (c in listOf(context, protected)) assertTrue(c.getSharedPreferences("made", Context.MODE_PRIVATE).edit().putInt("a", 1).commit())
  }

  @Test
  fun theExternalFoldersOfAnAppAreInItsOwn() {
    val own = File(android.os.Environment.getExternalStorageDirectory(), "Android/data/${context.packageName}")
    assertEquals(File(own, "files"), context.getExternalFilesDir(null))
    assertEquals(File(own, "files/Download"), context.getExternalFilesDir(android.os.Environment.DIRECTORY_DOWNLOADS))
    assertEquals(File(own, "cache"), context.externalCacheDir)
  }

  @Test
  fun mkfifoMakesAPipe() {
    // A device's SELinux policy may keep an app from it in some folders; its cache is not one.
    Os.mkfifo(file("pipe").path, 384)
    assertTrue("S_ISFIFO", OsConstants.S_ISFIFO(Os.stat(file("pipe").path).st_mode))
    errno("mkfifo of a file that is there", OsConstants.EEXIST) { Os.mkfifo(file("pipe").path, 384) }
  }

  @Test
  fun accessTellsWhatMayBeDone() {
    val f = file("file", "hello")
    for (mode in listOf(OsConstants.F_OK, OsConstants.R_OK, OsConstants.W_OK, OsConstants.R_OK or OsConstants.W_OK)) {
      assertTrue("access($mode)", Os.access(f.path, mode))
    }
    errno("access to run it", OsConstants.EACCES) { Os.access(f.path, OsConstants.X_OK) }
    Os.chmod(f.path, 256)
    assertTrue(Os.access(f.path, OsConstants.R_OK))
    errno("access to write a read-only file", OsConstants.EACCES) { Os.access(f.path, OsConstants.W_OK) }
    errno("access to a missing file", OsConstants.ENOENT) { Os.access(file("missing").path, OsConstants.F_OK) }
  }

  @Test
  fun sendfileCopies() {
    val from = file("from", "hello world")
    val to = file("to", "")
    RandomAccessFile(from, "r").use { input ->
      RandomAccessFile(to, "rw").use { output ->
        input.seek(1)
        val at = Int64Ref(6)
        assertEquals(3L, Os.sendfile(output.fd, input.fd, at, 3))
        assertEquals(9L, at.value)
        assertEquals("the offset is the call's, not the file's", 1L, input.filePointer)
        assertEquals(3L, output.filePointer)
        assertEquals(10L, Os.sendfile(output.fd, input.fd, null, 100))
        assertEquals(11L, input.filePointer)
        assertEquals(0L, Os.sendfile(output.fd, input.fd, null, 100))
      }
    }
    assertEquals("worello world", to.readText())
    errno("sendfile of a closed file", OsConstants.EBADF) { Os.sendfile(FileDescriptor(), FileDescriptor(), null, 1) }
  }

  @Test
  fun aFileIsCopiedWhole() {
    val bytes = ByteArray(1_300_001) { (it * 31 shr 3).toByte() }
    val from = file("from").apply { writeBytes(bytes) }
    val to = file("to")
    assertEquals(bytes.size.toLong(), FileUtils.copy(from.inputStream(), to.outputStream()))
    assertTrue(bytes.contentEquals(to.readBytes()))
    FileInputStream(from).use { a -> FileOutputStream(to).use { b -> assertEquals(bytes.size.toLong(), FileUtils.copy(a.fd, b.fd)) } }
    assertTrue(bytes.contentEquals(to.readBytes()))
    val out = ByteArrayOutputStream()
    FileUtils.copy(ByteArrayInputStream(bytes), out)
    assertEquals(bytes.size, out.size())
  }

  /** An interrupt of the thread is Java's: a system call does not see it, and the app's descriptors stay open. */
  @Test
  fun anInterruptedThreadKeepsItsFiles() {
    val bytes = ByteArray(100_000) { it.toByte() }
    val from = file("from").apply { writeBytes(bytes) }
    val to = file("to", "")
    val (reads, writes) = Os.pipe()
    val a = RandomAccessFile(from, "rw")
    val b = RandomAccessFile(to, "rw")
    Thread.currentThread().interrupt()
    try {
      assertEquals(bytes.size.toLong(), FileUtils.copy(a.fd, b.fd))
      assertEquals(bytes.size.toLong(), Os.lseek(a.fd, 0, OsConstants.SEEK_END))
      write(writes, "hello")
      assertEquals(5, Os.read(reads, ByteArray(8), 0, 8))
      assertEquals(1, Os.pwrite(a.fd, ByteArray(1), 0, 1, 0))
      assertEquals(1, Os.pread(a.fd, ByteArray(1), 0, 1, 0))
      assertEquals(1, Os.writev(b.fd, arrayOf(ByteArray(1)), intArrayOf(0), intArrayOf(1)))
      Os.fsync(a.fd)
      Os.fdatasync(a.fd)
      Os.lseek(a.fd, 0, OsConstants.SEEK_SET)
      assertEquals(4, Os.readv(a.fd, arrayOf(ByteArray(4)), intArrayOf(0), intArrayOf(4)))
      ParcelFileDescriptor.dup(a.fd).use { assertEquals(bytes.size.toLong(), it.statSize) }
    } finally {
      assertTrue("still interrupted", Thread.interrupted())
    }
    for (fd in listOf(a.fd, b.fd, reads, writes)) assertTrue(fd.valid())
    a.close()
    b.close()
  }

  /** Os.splice, a hidden method, with nothing for the offsets but [from]'s. */
  private fun splice(from: FileDescriptor, at: Int64Ref?, to: FileDescriptor, count: Long): Long = try {
    Os::class.java.methods.single { it.name == "splice" }.invoke(null, from, at, to, null, count, 0) as Long
  } catch (e: InvocationTargetException) {
    throw e.targetException
  }

  /** A pipe that does not block, and what is read from it: up to [max] bytes, or all there is. */
  private class Pipe {
    private val ends = Os.pipe().onEach { Os.fcntlInt(it, OsConstants.F_SETFL, Os.fcntlInt(it, OsConstants.F_GETFL, 0) or OsConstants.O_NONBLOCK) }
    val writes: FileDescriptor = ends[1]

    fun drain(): ByteArray {
      val out = ByteArrayOutputStream()
      val chunk = ByteArray(4096)
      val e = assertThrows(ErrnoException::class.java) { while (true) out.write(chunk, 0, Os.read(ends[0], chunk, 0, chunk.size)) }
      assertEquals("EAGAIN", OsConstants.errnoName(e.errno))
      return out.toByteArray()
    }
  }

  /** sendfile to a pipe that does not block gives what went in, and takes no more than that from the input. */
  @Test(timeout = 20_000)
  fun aFullPipeStopsSendfile() {
    val bytes = ByteArray(300_000) { (it * 31 shr 3).toByte() }
    val pipe = Pipe()
    RandomAccessFile(file("from").apply { writeBytes(bytes) }, "r").use { input ->
      val sent = Os.sendfile(pipe.writes, input.fd, null, bytes.size.toLong())
      assertTrue("$sent", sent in 1 until bytes.size)
      assertEquals(sent, input.filePointer)
      errno("sendfile to a full pipe", OsConstants.EAGAIN) { Os.sendfile(pipe.writes, input.fd, null, 100_000) }
      val at = Int64Ref(7)
      errno("sendfile from an offset", OsConstants.EAGAIN) { Os.sendfile(pipe.writes, input.fd, at, 100_000) }
      assertEquals(7L, at.value)
      assertEquals(sent, input.filePointer)
      assertTrue(bytes.copyOf(sent.toInt()).contentEquals(pipe.drain()))
    }
  }

  @Test(timeout = 20_000)
  fun aFullPipeStopsSplice() {
    assumeTrue(Build.FINGERPRINT == "robolectric")  // a hidden method
    val pipe = Pipe()
    val (reads, writes) = Os.pipe()
    write(writes, "hello")
    RandomAccessFile(file("from").apply { writeBytes(ByteArray(300_000)) }, "r").use { input ->
      errno("filling the pipe", OsConstants.EAGAIN) { repeat(50) { splice(input.fd, null, pipe.writes, 1 shl 16) } }
      assertEquals(pipe.drain().size.toLong(), input.filePointer)
      errno("filling it again", OsConstants.EAGAIN) { repeat(50) { splice(input.fd, null, pipe.writes, 1 shl 16) } }
      errno("splice of a pipe to a full one", OsConstants.EAGAIN) { splice(reads, null, pipe.writes, 100) }
      pipe.drain()
    }
    assertEquals("what had no room is still there", 5L, splice(reads, null, pipe.writes, 100))
    assertEquals("hello", String(pipe.drain()))
  }

  @Test
  fun aPipeIsCopied() {
    val pipe = file("pipe")
    Os.mkfifo(pipe.path, 384)
    val bytes = ByteArray(200_000) { it.toByte() }
    val writer = thread { FileOutputStream(pipe).use { it.write(bytes) } }
    FileInputStream(pipe).use { a -> FileOutputStream(file("to")).use { b -> assertEquals(bytes.size.toLong(), FileUtils.copy(a.fd, b.fd)) } }
    writer.join()
    assertTrue(bytes.contentEquals(file("to").readBytes()))
  }

  /** A socket's bytes go through a pipe (FileUtils.copyInternalSpliceSocket): Os.splice to one and from it. */
  @Test
  fun aFileIsCopiedThroughAPipe() {
    assumeTrue(Build.FINGERPRINT == "robolectric")  // a hidden method
    val bytes = ByteArray(100_000) { it.toByte() }
    val from = file("from").apply { writeBytes(bytes) }
    val copy = FileUtils::class.java.methods.single { it.name == "copyInternalSpliceSocket" }
    FileInputStream(from).use { a ->
      FileOutputStream(file("to")).use { b -> assertEquals(bytes.size.toLong(), copy.invoke(null, a.fd, b.fd, Long.MAX_VALUE, null, null, null)) }
    }
    assertTrue(bytes.contentEquals(file("to").readBytes()))
  }

  @Test
  fun aPipeCarriesBytes() {
    val (reads, writes) = Os.pipe()
    write(writes, "hello")
    val got = ByteArray(8)
    assertEquals(3, Os.read(reads, got, 0, 3))
    assertEquals(2, Os.read(reads, got, 3, 5))
    assertEquals("hello", String(got, 0, 5))
    assertTrue("S_ISFIFO", OsConstants.S_ISFIFO(Os.fstat(reads).st_mode))
    errno("lseek of a pipe", OsConstants.ESPIPE) { Os.lseek(reads, 0, OsConstants.SEEK_CUR) }
  }

  @Test
  fun readvAndWritevUseEveryBuffer() {
    val f = file("file", "")
    RandomAccessFile(f, "rw").use {
      val more = ByteBuffer.allocateDirect(4).put("defg".toByteArray()).flip() as ByteBuffer
      assertEquals(5, Os.writev(it.fd, arrayOf("abc".toByteArray(), more), intArrayOf(1, 0), intArrayOf(2, 3)))
      assertEquals("bcdef", f.readText())
      it.seek(1)
      val (one, two) = List(2) { ByteArray(4) }
      assertEquals(4, Os.readv(it.fd, arrayOf(one, two), intArrayOf(1, 0), intArrayOf(2, 4)))
      assertEquals(listOf<Byte>(0, 99, 100, 0, 101, 102, 0, 0), (one + two).toList())
      assertEquals(0, Os.readv(it.fd, arrayOf(one), intArrayOf(0), intArrayOf(4)))
    }
  }

  @Test
  fun spaceIsAllocated() {
    val f = file("file", "hello")
    RandomAccessFile(f, "rw").use {
      Os.posix_fallocate(it.fd, 0, 100)
      assertEquals(100L, f.length())
      Os.posix_fallocate(it.fd, 10, 20)
      assertEquals(100L, f.length())
      assertEquals(0L, it.filePointer)
      assertEquals("hello", String(f.readBytes().copyOf(5)))
      errno("posix_fallocate of nothing", OsConstants.EINVAL) { Os.posix_fallocate(it.fd, 0, 0) }
      context.getSystemService(StorageManager::class.java).allocateBytes(it.fd, 100_000)
      assertEquals(100_000L, f.length())
      assertTrue("st_blocks", Os.fstat(it.fd).st_blocks * 512 >= 100_000)
    }
    RandomAccessFile(f, "r").use { errno("posix_fallocate to read", OsConstants.EBADF) { Os.posix_fallocate(it.fd, 0, 1_000_000) } }
  }

  /** The file is made longer without cutting off what another thread writes past its new end meanwhile. */
  @Test
  fun allocatingLeavesWhatAnotherThreadWritesPastIt() {
    val rounds = 2000
    val room = 4096L
    val go = AtomicInteger()
    val done = AtomicInteger()
    var lost = 0
    RandomAccessFile(file("race", ""), "rw").use { f ->
      var failed: Throwable? = null
      val writer = thread {
        try {
          for (i in 1..rounds) {
            while (go.get() < i) Thread.yield()
            if (go.get() > rounds) break
            Os.pwrite(f.fd, "room".toByteArray(), 0, 4, room)
            done.set(i)
          }
        } catch (e: Throwable) {
          failed = e
        } finally {
          done.set(rounds)  // whatever happened, nobody waits for it
        }
      }
      try {
        val read = ByteArray(4)
        for (i in 1..rounds) {
          Os.ftruncate(f.fd, 0)
          go.set(i)
          Os.posix_fallocate(f.fd, 0, room)
          while (done.get() < i) Thread.yield()
          if (Os.pread(f.fd, read, 0, 4, room) != 4 || String(read) != "room") lost++
        }
      } finally {
        go.set(rounds + 1)
        writer.join()
      }
      failed?.let { throw it }
    }
    assertEquals("writes lost of $rounds", 0, lost)
    // And where it was asked for in a file opened to append to.
    val f = file("append", "hello")
    val fd = Os.open(f.path, O_WRONLY or O_APPEND, 0)
    try { Os.posix_fallocate(fd, 0, 100) } finally { Os.close(fd) }
    assertEquals(100L, f.length())
    assertEquals("hello", String(f.readBytes().copyOf(5)))
  }

  @Test
  fun externalStorageIsTheSameFiles() {
    val folder = context.getExternalFilesDir(null)!!
    val f = File(folder, "os-files.txt").apply { delete() }
    write(Os.open(f.path, O_WRONLY or O_CREAT or O_EXCL, 384), "hello")
    assertEquals(5L, Os.stat(f.path).st_size)
    assertTrue(Os.access(f.path, OsConstants.R_OK))
    val to = File(folder, "os-files-2.txt")
    Os.rename(f.path, to.path)
    assertEquals("hello", to.readText())
    assertTrue(Os.statvfs(folder.path).f_blocks > 0)
    Os.remove(to.path)
    assertFalse(to.exists())
  }

  @Test
  fun theProcessesFilesAreJavas() {
    val stat = ByteArray(4096)
    val fd = Os.open("/proc/self/stat", O_RDONLY, 0)
    val text = String(stat, 0, Os.read(fd, stat, 0, stat.size))
    fun start(s: String) = s.substringAfterLast(')').trim().split(' ')[19]
    assertEquals(start(File("/proc/self/stat").readText()), start(text))
    assertTrue("S_ISDIR", OsConstants.S_ISDIR(Os.fstat(Os.open("/proc/self/fd", O_RDONLY, 0)).st_mode))
    errno("open of no such process", OsConstants.ENOENT) { Os.open("/proc/self/nothing", O_RDONLY, 0) }
  }

  @Test
  fun anErrorSaysWhatItIs() {
    assertEquals("No such file or directory", Os.strerror(OsConstants.ENOENT))
    assertEquals("Try again", Os.strerror(OsConstants.EAGAIN))
    assertEquals("Directory not empty", Os.strerror(OsConstants.ENOTEMPTY))
    assertEquals("Connection refused", Os.strerror(OsConstants.ECONNREFUSED))
    assertEquals("Unknown error 9999", Os.strerror(9999))
    val e = assertThrows(ErrnoException::class.java) { Os.open(file("missing").path, O_RDONLY, 0) }
    assertEquals("open failed: ENOENT (No such file or directory)", e.message)
  }

  /**
   * apksim's own answer: on a device an app's seccomp filter ends it with SIGSYS for each of these but seteuid, whatever
   * the id, so there they are not called.
   */
  @Test
  fun anAppKeepsItsIds() {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    val own = Process.myUid()
    fun hidden(name: String, vararg ids: Int): Any? = try {
      Os::class.java.getMethod(name, *Array(ids.size) { Int::class.java }).invoke(null, *ids.toTypedArray())
    } catch (e: InvocationTargetException) {
      throw e.targetException
    }
    for (name in listOf("setuid", "setgid", "seteuid", "setegid")) {
      hidden(name, own)
      errno("$name(0)", OsConstants.EPERM) { hidden(name, 0) }
    }
    for (name in listOf("setreuid", "setregid")) {
      hidden(name, own, own)
      hidden(name, -1, own)
      errno("$name(0, 0)", OsConstants.EPERM) { hidden(name, 0, 0) }
      errno("$name(own, 0)", OsConstants.EPERM) { hidden(name, own, 0) }
    }
    errno("setuid(-1)", OsConstants.EINVAL) { Os.setuid(-1) }
    assertEquals(own, Os.getuid())
  }
}
