package dev.apksim.composeapp

import android.graphics.Bitmap
import android.media.ExifInterface
import android.os.Build
import android.os.Parcel
import android.os.ParcelFileDescriptor
import android.os.SharedMemory
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.system.OsConstants.O_APPEND
import android.system.OsConstants.O_NONBLOCK
import android.system.OsConstants.O_RDONLY
import android.system.OsConstants.O_RDWR
import android.system.OsConstants.SEEK_CUR
import android.system.OsConstants.SEEK_SET
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileDescriptor
import java.io.FileInputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * android.system.Os on descriptors: close closes there and then, and what still holds the file by a descriptor of its
 * own (a duplicate, a Parcel, a SharedMemory's copy) keeps it (issue 1171).
 */
@RunWith(AndroidJUnit4::class)
class OsDescriptorsTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val dir = File(context.cacheDir, "os-descriptors")

  @Before
  fun emptyFolder() {
    dir.deleteRecursively()
    assertTrue(dir.mkdirs())
  }

  private fun file(name: String, text: String = "abcdef") = File(dir, name).apply { writeText(text) }

  private fun open(f: File, flags: Int = O_RDWR): FileDescriptor = Os.open(f.path, flags, 384)

  private fun errno(what: String, expected: Int, call: () -> Any?) {
    val e = assertThrows(what, ErrnoException::class.java) { call() }
    assertEquals("$what: ${e.message}", OsConstants.errnoName(expected), OsConstants.errnoName(e.errno))
  }

  private fun read(fd: FileDescriptor, max: Int = 256): String {
    val b = ByteArray(max)
    return String(b, 0, Os.read(fd, b, 0, max))
  }

  private fun write(fd: FileDescriptor, text: String) = assertEquals(text.length, Os.write(fd, text.toByteArray(), 0, text.length))

  private fun openNumbers() = File("/proc/self/fd").list()!!.size

  private fun <T> parcel(use: (Parcel) -> T): T {
    val p = Parcel.obtain()
    try {
      return use(p)
    } finally {
      p.recycle()
    }
  }

  private fun collect() = repeat(3) {
    Runtime.getRuntime().gc()
    Thread.sleep(50)
  }

  // ---------------------------------------------------------------- close

  @Test
  fun aClosedDescriptorIsClosed() {
    val f = file("closed")
    val fd = open(f)
    Os.close(fd)
    assertFalse(fd.valid())
    errno("read", OsConstants.EBADF) { Os.read(fd, ByteArray(5), 0, 5) }
    errno("fstat", OsConstants.EBADF) { Os.fstat(fd) }
    errno("a second close", OsConstants.EBADF) { Os.close(fd) }
    errno("one never opened", OsConstants.EBADF) { Os.close(FileDescriptor()) }
    assertThrows(NullPointerException::class.java) { Os.close(null) }
  }

  @Test
  fun aNativeDescriptorIsClosed() {
    val n = FdFixture.open(file("native").path)
    val inode = FdFixture.inode(n)
    val pfd = ParcelFileDescriptor.adoptFd(n)
    Os.close(pfd.fileDescriptor)
    assertNotEquals(inode, FdFixture.inode(n))
    println("number $n of $inode")
    pfd.close()
  }

  @Test
  fun openAndCloseLeaveNothingOpen() {
    val f = file("many")
    val before = openNumbers()
    repeat(200) { Os.close(open(f)) }
    val after = openNumbers()
    assertTrue("$before before, $after after", after < before + 50)
  }

  @Test
  fun aStreamsDescriptorIsClosedOnce() {
    val f = file("stream")
    val stream = RandomAccessFile(f, "rw")
    Os.close(stream.fd)
    assertThrows(IOException::class.java) { stream.read() }
    val others = List(8) { open(f) }  // one of these has the number now
    stream.close()
    others.forEach { assertEquals("abcdef", read(it)) }
    others.forEach { Os.close(it) }
  }

  @Test
  fun aClosedStreamsDescriptorIsNotClosedAgain() {
    val f = file("closed-stream")
    val stream = FileInputStream(f)
    val fd = stream.fd
    stream.close()
    val others = List(8) { open(f) }
    errno("close", OsConstants.EBADF) { Os.close(fd) }
    others.forEach { assertEquals("abcdef", read(it)) }
    others.forEach { Os.close(it) }
  }

  @Test
  fun aParcelFileDescriptorsOwnIsClosed() {
    val f = file("pfd")
    val pfd = ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_WRITE)
    Os.close(pfd.fileDescriptor)
    assertThrows(IOException::class.java) { ParcelFileDescriptor.dup(pfd.fileDescriptor) }
    val others = List(8) { open(f) }
    pfd.close()
    others.forEach { assertEquals("abcdef", read(it)) }
    others.forEach { Os.close(it) }
  }

  /** The framework's IoUtils.closeQuietly takes the number out of the FileDescriptor and closes that: the object's collection closes nothing more. */
  @Test
  fun whatIoUtilsClosedStaysOneClose() {
    val f = file("quietly")
    val close = Class.forName("libcore.io.IoUtils").getMethod("closeQuietly", FileDescriptor::class.java)
    val before = openNumbers()
    fun closed() = repeat(100) { close.invoke(null, open(f)) }
    closed()
    val after = openNumbers()
    assertTrue("$before before, $after after", after < before + 50)
    val others = List(120) { open(f) }  // on the numbers just closed
    collect()
    others.forEach { assertEquals("abcdef", read(it)) }
    others.forEach { Os.close(it) }
  }

  @Test
  fun standardOutputStaysOpen() {
    System.out.println("before")
    Os.close(FileDescriptor.out)
    assertTrue(FileDescriptor.out.valid())
    System.out.println("still printed")
  }

  // ---------------------------------------------------------------- dup, dup2, fcntl, pipe

  @Test
  fun aDuplicateSharesTheOpenFileAndOutlivesIt() {
    val fd = open(file("dup"))
    val copy = Os.dup(fd)
    assertEquals("ab", read(fd, 2))
    assertEquals(2L, Os.lseek(copy, 0, SEEK_CUR))
    Os.close(fd)
    assertEquals("cdef", read(copy))
    Os.close(copy)
    errno("dup", OsConstants.EBADF) { Os.dup(copy) }
  }

  @Test
  fun dup2TakesTheNumberAsked() {
    val a = open(file("first", "first"))
    val b = open(file("second", "second"))
    val free = Os.fcntlInt(a, OsConstants.F_DUPFD, 500)  // far from the numbers the process is given
    assertEquals(0, FdFixture.close(free))
    val on = Os.dup2(a, free)
    val inode = FdFixture.inode(free)
    assertEquals(Os.fstat(a).st_ino, inode)
    assertEquals("first", read(on))
    val again = Os.dup2(b, free)  // closes what was there
    assertEquals(Os.fstat(b).st_ino, FdFixture.inode(free))
    assertEquals("second", read(again))
    Os.close(again)
    assertNotEquals(Os.fstat(b).st_ino, FdFixture.inode(free))
    errno("a negative number", OsConstants.EBADF) { Os.dup2(a, -1) }
    Os.close(a)
    Os.close(b)
    errno("a closed one", OsConstants.EBADF) { Os.dup2(a, free) }
  }

  /** apksim's own answer: the process is the JVM's too, and a device's dup2 would close whatever is there. */
  @Test
  fun dup2LeavesWhatIsNotTheApps() {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    val fd = open(file("dup2"))
    val theirs = (3..500).first {  // a jar or the JDK's own file, which a Mac's /proc keeps to itself
      val link = runCatching { Os.readlink("/proc/self/fd/$it") }.getOrNull()
      FdFixture.inode(it) > 0 && (link == null || link.endsWith(".jar") || link.endsWith("/modules"))
    }
    val inode = FdFixture.inode(theirs)
    errno("over the JVM's $theirs", OsConstants.EBUSY) { Os.dup2(fd, theirs) }
    errno("over the process's input", OsConstants.EBUSY) { Os.dup2(fd, 0) }
    assertEquals(inode, FdFixture.inode(theirs))
    // What the app was given the number of is its own to replace.
    val pfd = ParcelFileDescriptor.open(file("replaced", "old"), ParcelFileDescriptor.MODE_READ_WRITE)
    Os.dup2(fd, pfd.fd)
    assertEquals("abcdef", read(pfd.fileDescriptor))
    Os.dup2(pfd.fileDescriptor, pfd.fd)  // over itself: nothing happens
    assertTrue(Os.fstat(pfd.fileDescriptor).st_size == 6L)
    pfd.close()
    // But no longer once it closed that: the number may be the JVM's next file's.
    val held = ParcelFileDescriptor.open(file("held"), ParcelFileDescriptor.MODE_READ_ONLY)
    val number = held.fd
    held.close()
    val next = RandomAccessFile(file("next"), "r")
    val others = generateSequence { RandomAccessFile(file("next"), "r") }.take(50).toList()
    assumeTrue("nothing got $number", FdFixture.inode(number) > 0)
    errno("over what has $number now", OsConstants.EBUSY) { Os.dup2(fd, number) }
    (others + next).forEach { it.close() }
    Os.close(fd)
  }

  /** The JDK's FileDescriptor keeps each stream made over it, so a call may not make one. */
  @Test
  fun readsAndWritesLeaveNothingBehind() {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    val fd = open(file("many"))
    repeat(100) {
      Os.pread(fd, ByteArray(1), 0, 1, 0)
      Os.pwrite(fd, ByteArray(1), 0, 1, 0)
    }
    val kept = FileDescriptor::class.java.getDeclaredField("otherParents").apply { isAccessible = true }.get(fd) as List<*>?
    assertTrue("${kept?.size} streams", (kept?.size ?: 0) < 10)
    Os.close(fd)
  }

  @Test
  fun fcntlAsksAndSets() {
    val f = file("fcntl")
    val fd = open(f, O_RDWR or O_APPEND)
    val flags = Os.fcntlInt(fd, OsConstants.F_GETFL, 0)
    assertEquals(O_RDWR or O_APPEND, flags and (OsConstants.O_ACCMODE or O_APPEND or O_NONBLOCK))
    Os.fcntlInt(fd, OsConstants.F_SETFL, flags and O_APPEND.inv())
    Os.lseek(fd, 0, SEEK_SET)
    write(fd, "AB")
    assertEquals("ABcdef", f.readText())

    Os.fcntlInt(fd, OsConstants.F_SETFD, OsConstants.FD_CLOEXEC)
    assertEquals(OsConstants.FD_CLOEXEC, Os.fcntlInt(fd, OsConstants.F_GETFD, 0))
    for (dup in listOf(OsConstants.F_DUPFD, OsConstants.F_DUPFD_CLOEXEC)) {
      val n = Os.fcntlInt(fd, dup, 200)
      assertTrue("$n", n >= 200)
      ParcelFileDescriptor.adoptFd(n).use {
        assertEquals(if (dup == OsConstants.F_DUPFD) 0 else 1, Os.fcntlInt(it.fileDescriptor, OsConstants.F_GETFD, 0))
        assertEquals(2L, Os.lseek(it.fileDescriptor, 0, SEEK_CUR))
      }
    }
    errno("an unknown command", OsConstants.EINVAL) { Os.fcntlInt(fd, 9999, 0) }
    errno("seals of a plain file", OsConstants.EINVAL) { Os.fcntlInt(fd, 1034 /* F_GET_SEALS */, 0) }
    if (!File("/dev/ashmem").exists()) {
      SharedMemory.create("seals", 4096).use { memory ->
        val dup = SharedMemory::class.java.getMethod("getFdDup").invoke(memory) as ParcelFileDescriptor
        dup.use { pfd ->
          assertEquals(0x06, Os.fcntlInt(pfd.fileDescriptor, 1034, 0))
          assertTrue(memory.setProtect(OsConstants.PROT_READ))
          assertEquals(0x16, Os.fcntlInt(pfd.fileDescriptor, 1034, 0))
        }
      }
    }
    Os.close(fd)
    errno("a closed descriptor", OsConstants.EBADF) { Os.fcntlInt(fd, OsConstants.F_GETFL, 0) }
    errno("seals of a closed descriptor", OsConstants.EBADF) { Os.fcntlInt(fd, 1034, 0) }
  }

  @Test(timeout = 10_000)
  fun aPipeEndsWhenItsWriterIsClosed() {
    val (from, to) = Os.pipe()
    write(to, "abc")
    val second = Os.dup(to)
    Os.close(to)
    write(second, "def")
    Os.close(second)
    assertEquals("abcdef", FileInputStream(from).use { String(it.readBytes()) })
  }

  @Test
  fun aWriteToAPipeNobodyReadsIsEpipe() {
    val (from, to) = Os.pipe()
    Os.close(from)
    errno("write", OsConstants.EPIPE) { Os.write(to, ByteArray(1), 0, 1) }
    Os.close(to)
  }

  @Test(timeout = 10_000)
  fun aNonBlockingPipeSaysTryAgain() {
    val (from, to) = Os.pipe()
    for (end in listOf(from, to)) Os.fcntlInt(end, OsConstants.F_SETFL, Os.fcntlInt(end, OsConstants.F_GETFL, 0) or O_NONBLOCK)
    errno("nothing to read", OsConstants.EAGAIN) { Os.read(from, ByteArray(8), 0, 8) }
    val chunk = ByteArray(4096)
    errno("a full pipe", OsConstants.EAGAIN) { repeat(1000) { Os.write(to, chunk, 0, chunk.size) } }
    Os.close(to)
    Os.close(from)
  }

  // ---------------------------------------------------------------- through a Parcel

  @Test
  fun aParcelHasADescriptorOfItsOwn() {
    val fd = open(file("parcel"))
    parcel { p ->
      p.writeInt(7)
      p.writeFileDescriptor(fd)
      p.writeString("after")
      Os.close(fd)
      repeat(2) {  // each read gives another
        p.setDataPosition(0)
        assertEquals(7, p.readInt())
        p.readFileDescriptor()!!.use { pfd ->
          assertEquals("after", p.readString())
          Os.lseek(pfd.fileDescriptor, 0, SEEK_SET)
          assertEquals("abcdef", read(pfd.fileDescriptor))
        }
      }
    }
  }

  @Test
  fun aReadersDescriptorOutlivesTheParcel() {
    val received = parcel { p ->
      val fd = open(file("outlives"))
      p.writeFileDescriptor(fd)
      Os.close(fd)
      p.setDataPosition(0)
      p.readFileDescriptor()!!
    }
    collect()
    assertEquals("abcdef", ParcelFileDescriptor.AutoCloseInputStream(received).use { String(it.readBytes()) })
  }

  @Test(timeout = 10_000)
  fun aRecycledParcelLetsGo() {
    val (from, to) = Os.pipe()
    val copy = Parcel.obtain()
    parcel { p ->
      p.writeFileDescriptor(to)
      Os.close(to)
      copy.appendFrom(p, 0, p.dataSize())
    }
    copy.setDataPosition(0)
    val received = copy.readFileDescriptor()!!  // the first Parcel's end does not take the copy's
    copy.recycle()
    write(received.fileDescriptor, "abc")
    received.close()
    assertEquals("abc", FileInputStream(from).use { String(it.readBytes()) })  // ends: no writer is left
  }

  @Test
  fun anAdoptedParcelFileDescriptorGoesThroughAParcel() {
    val fd = open(file("adopted"))
    val pfd = ParcelFileDescriptor.dup(fd)
    Os.close(fd)
    parcel { p ->
      pfd.writeToParcel(p, 0)
      pfd.close()
      p.setDataPosition(0)
      val received = ParcelFileDescriptor.CREATOR.createFromParcel(p)
      assertEquals("abcdef", ParcelFileDescriptor.AutoCloseInputStream(received).use { String(it.readBytes()) })
    }
  }

  @Test
  fun aParcelFileDescriptorSentAndClosedIsRead() {
    val pfd = ParcelFileDescriptor.open(file("sent"), ParcelFileDescriptor.MODE_READ_ONLY)
    parcel { p ->
      p.writeTypedObject(pfd, 0)
      pfd.close()
      p.setDataPosition(0)
      p.readTypedObject(ParcelFileDescriptor.CREATOR)!!.use { assertEquals("abcdef", read(it.fileDescriptor)) }
    }
  }

  // ---------------------------------------------------------------- SharedMemory

  private fun received(memory: SharedMemory) = parcel { p ->
    memory.writeToParcel(p, 0)
    memory.close()
    p.setDataPosition(0)
    SharedMemory.CREATOR.createFromParcel(p)
  }

  private fun text(memory: SharedMemory): String {
    val map = memory.mapReadOnly()
    return String(ByteArray(5).also { map.get(it) }).also { SharedMemory.unmap(map) }
  }

  private fun memory(text: String, size: Int = 8192): SharedMemory = SharedMemory.create(text, size).also {
    val map = it.mapReadWrite()
    map.put(text.toByteArray())
    SharedMemory.unmap(map)
  }

  @Test
  fun aSentSharedMemoryOutlivesItsMaker() {
    val first = received(memory("first"))
    val second = received(memory("other", 4096))  // on the first one's old number
    assertEquals(8192, first.size)
    assertEquals(4096, second.size)
    assertEquals("first", text(first))
    assertEquals("other", text(second))
    first.close()
    assertThrows(IllegalStateException::class.java) { first.mapReadOnly() }
    assertEquals("other", text(second))
    second.close()
  }

  @Test
  fun aSharedMemorysProtectionGoesWithItsCopies() {
    val memory = memory("first")
    assertTrue(memory.setProtect(OsConstants.PROT_READ))
    val copy = received(memory)
    val fresh = memory("fresh")  // on the closed one's number, and not under its rule
    fresh.mapReadWrite()
    fresh.close()
    errno("a writable map", OsConstants.EPERM) { copy.mapReadWrite() }
    assertEquals("first", text(copy))
    val again = SharedMemory.fromFileDescriptor(SharedMemory::class.java.getMethod("getFdDup").invoke(copy) as ParcelFileDescriptor)
    copy.close()
    assertEquals("first", text(again))
    errno("a writable map of the duplicate", OsConstants.EPERM) { again.mapReadWrite() }
    again.close()
  }

  @Test
  fun aFileIsNoSharedMemory() {
    val pfd = ParcelFileDescriptor.dup(open(file("plain")))
    assertThrows(IllegalArgumentException::class.java) { SharedMemory.fromFileDescriptor(pfd) }
  }

  /** SharedMemory closes its number by a cleaner of its own, so nothing else may. */
  @Test
  fun aDroppedSharedMemoryClosesOnlyItsOwn() {
    val f = file("bystander")
    fun drop() = repeat(20) { received(memory("first")) }
    drop()
    val others = List(60) { open(f) }
    collect()
    val later = List(60) { open(f) }
    collect()
    (others + later).forEach { assertEquals("abcdef", read(it)) }
    (others + later).forEach { Os.close(it) }
  }

  // ---------------------------------------------------------------- who runs into it

  @Test
  fun anImagesExifIsReadByDescriptor() {
    val f = File(dir, "photo.jpg")
    f.outputStream().use { Bitmap.createBitmap(8, 8, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.JPEG, 90, it) }
    ExifInterface(f.path).apply {
      setAttribute(ExifInterface.TAG_ORIENTATION, "6")
      saveAttributes()
    }
    val fd = open(f, O_RDONLY)
    val exif = ExifInterface(fd)
    assertEquals(6, exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, 0))
    assertTrue("the app's own stays open", fd.valid())
    Os.close(fd)
    assertNull(exif.getAttribute(ExifInterface.TAG_MAKE))
  }

  /** Many threads open, share and close at once: a number closed twice would take another thread's file. */
  @Test
  fun closesOfManyThreadsHitTheirOwnFiles() {
    val failure = AtomicReference<Throwable>()
    val end = System.nanoTime() + 3_000_000_000L
    val threads = List(8) { t ->
      thread {
        val name = "thread-$t"
        val f = file(name, name)
        try {
          var round = 0
          while (System.nanoTime() < end && failure.get() == null) {
            val fd = open(f)
            val copy = if (round++ % 2 == 0) ParcelFileDescriptor.dup(fd) else parcel { p ->
              p.writeFileDescriptor(fd)
              p.setDataPosition(0)
              p.readFileDescriptor()!!
            }
            val stream = RandomAccessFile(f, "r")
            Os.close(fd)
            assertEquals(name, read(copy.fileDescriptor))
            copy.close()
            Os.close(stream.fd)
            stream.close()
            val memory = received(memory("mem-$t"))
            assertEquals("mem-$t", text(memory))
            memory.close()
            assertEquals(name, f.readText())
          }
        } catch (e: Throwable) {
          failure.compareAndSet(null, e)
        }
      }
    }
    threads.forEach { it.join() }
    failure.get()?.let { throw AssertionError(it) }
  }
}
