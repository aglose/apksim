package dev.apksim.composeapp

import android.net.Uri
import android.os.Handler
import android.os.HandlerThread
import android.os.Parcel
import android.os.ParcelFileDescriptor
import android.os.Parcelable
import android.system.Os
import android.system.OsConstants
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Who owns an open file: detachFd gives its caller the number and lets go of it, adoptFd takes a number over, and a
 * close really closes. Native code (testapks/fd-fixture) reads, writes and closes the numbers and asks the kernel
 * which file they have open. On a device all of these end in ART's own methods of java.io.FileDescriptor (getInt$,
 * release$, getOwnerId$, isSocket$...), which the host's JDK lacks.
 */
@RunWith(AndroidJUnit4::class)
class DescriptorOwnershipTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext

  private fun file(name: String, text: String) = File(context.cacheDir, "fd-$name").apply { writeText(text) }

  private fun readOnly(f: File) = ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY)

  private fun read(fd: Int, max: Int = 256) = FdFixture.read(fd, max)?.let { String(it) }

  /** [fd], which had [inode] open, is closed: another thread may be given the number at once, for another file. */
  private fun assertClosed(fd: Int, inode: Long) = assertNotEquals(inode, FdFixture.inode(fd))

  /** What native code reads from [fd], which it then closes. */
  private fun readAndClose(fd: Int): String? {
    val text = read(fd)
    assertEquals(0, FdFixture.close(fd))
    return text
  }

  /** Has the collector run and cleaners act: an owner nobody holds any more closes its descriptor here. */
  private fun collect() {
    repeat(3) {
      Runtime.getRuntime().gc()
      Thread.sleep(50)
    }
  }

  @Test
  fun anApksDescriptorIsDetachedForNativeCode() {
    val fd = ParcelFileDescriptor.open(File(context.packageCodePath), ParcelFileDescriptor.MODE_READ_ONLY).detachFd()
    assertTrue("$fd", fd > 2)
    collect()
    assertEquals("PK", read(fd, 2))
    assertEquals(0, FdFixture.close(fd))
  }

  @Test
  fun aDetachedDescriptorIsNoLongerItsParcelFileDescriptors() {
    val pfd = readOnly(file("detached", "abcdef"))
    val number = pfd.fd
    val javas = pfd.fileDescriptor
    val fd = pfd.detachFd()
    assertEquals(number, fd)
    assertFalse(javas.valid())
    assertFalse(pfd.fileDescriptor.valid())
    assertThrows(IllegalStateException::class.java) { pfd.fd }
    assertThrows(IllegalStateException::class.java) { pfd.detachFd() }
    pfd.close()
    assertEquals("abcdef", readAndClose(fd))
  }

  @Test
  fun theOffsetGoesWithTheDescriptor() {
    val pfd = readOnly(file("offset", "abcdef"))
    val start = ByteArray(2)
    assertEquals(2, Os.read(pfd.fileDescriptor, start, 0, 2))
    assertEquals("cdef", readAndClose(pfd.detachFd()))
  }

  @Test
  fun aDetachedDescriptorIsAdopted() {
    val fd = readOnly(file("adopted", "abcdef")).detachFd()
    val inode = FdFixture.inode(fd)
    assertEquals("ab", read(fd, 2))
    val pfd = ParcelFileDescriptor.adoptFd(fd)
    assertEquals(fd, pfd.fd)
    assertEquals(6L, pfd.statSize)
    assertEquals("cdef", ParcelFileDescriptor.AutoCloseInputStream(pfd).use { String(it.readBytes()) })
    assertClosed(fd, inode)
    assertThrows(IllegalStateException::class.java) { pfd.fd }
  }

  @Test
  fun aNativeDescriptorIsAdoptedAndDetachedAgain() {
    val f = file("native", "abcdef")
    val fd = FdFixture.open(f.path)
    assertTrue("$fd", fd > 2)
    val pfd = ParcelFileDescriptor.adoptFd(fd)
    assertEquals(1L, Os.lseek(pfd.fileDescriptor, 1, OsConstants.SEEK_SET))
    assertEquals(fd, pfd.detachFd())
    pfd.close()
    assertEquals(1, FdFixture.write(fd, "B".toByteArray()))
    assertEquals("cdef", readAndClose(fd))
    assertEquals("aBcdef", f.readText())
  }

  @Test
  fun anAdoptedSocketIsClosed() {
    val fd = FdFixture.socket()
    assertTrue("$fd", fd > 2)
    val inode = FdFixture.inode(fd)
    ParcelFileDescriptor.adoptFd(fd).close()
    assertClosed(fd, inode)
  }

  @Test
  fun aCopyOfANumberIsADescriptorOfItsOwn() {
    val fd = FdFixture.open(file("copy", "abcdef").path)
    val copy = ParcelFileDescriptor.fromFd(fd)
    assertNotEquals(fd, copy.fd)
    assertTrue("${copy.fd}", copy.fd > 2)
    val second = copy.dup()
    assertNotEquals(copy.fd, second.fd)
    copy.close()
    assertEquals("ab", read(fd, 2))
    // The three share one open file, so its offset.
    assertEquals("cdef", readAndClose(second.detachFd()))
    assertEquals(0, FdFixture.close(fd))
  }

  @Test
  fun aContentUrisCopyLeavesTheOriginalOpen() {
    val uri = Uri.parse("content://${context.packageName}.shared/note")
    context.contentResolver.openFileDescriptor(uri, "r")!!.use { pfd ->
      val number = pfd.fd
      repeat(2) {
        val fd = pfd.dup().detachFd()
        assertNotEquals(number, fd)
        assertEquals("shar", read(fd, 4))
        assertEquals(0, FdFixture.close(fd))
        assertEquals(number, pfd.fd)
        assertEquals(22L, pfd.statSize)
        Os.lseek(pfd.fileDescriptor, 0, OsConstants.SEEK_SET)
      }
      pfd.dup().close()
      assertEquals("shared by the test app", read(pfd.fd))
    }
  }

  @Test
  fun aCopyIsOfTheOpenFileNotOfItsPath() {
    val f = file("reopened", "abcdef")
    val mode = ParcelFileDescriptor.MODE_READ_WRITE or ParcelFileDescriptor.MODE_CREATE or ParcelFileDescriptor.MODE_TRUNCATE
    ParcelFileDescriptor.open(f, mode).use { pfd ->
      assertEquals(3, FdFixture.write(pfd.fd, "xyz".toByteArray()))
      assertTrue(f.delete())
      val copy = pfd.dup()
      assertEquals(3L, copy.statSize)  // not truncated again
      assertEquals(1L, Os.lseek(pfd.fileDescriptor, 1, OsConstants.SEEK_SET))
      assertEquals("yz", readAndClose(copy.detachFd()))
      pfd.close()
      assertThrows(IOException::class.java) { pfd.dup() }
    }
  }

  @Test
  fun aCopyOfAStreamsDescriptorWritesTheSameFile() {
    val f = file("stream", "abcdef")
    RandomAccessFile(f, "rw").use { stream ->
      val copy = ParcelFileDescriptor.dup(stream.fd)
      val number = copy.fd
      val inode = FdFixture.inode(number)
      val fd = copy.dup().detachFd()
      copy.close()
      assertClosed(number, inode)
      assertEquals(2, FdFixture.write(fd, "AB".toByteArray()))
      assertEquals(0, FdFixture.close(fd))
      assertEquals(2L, stream.filePointer)
      assertEquals("ABcdef", f.readText())
    }
  }

  @Test
  fun aSocketsDescriptorIsCopied() {
    ParcelFileDescriptor.adoptFd(FdFixture.socket()).use { pfd ->
      val fd = ParcelFileDescriptor.dup(pfd.fileDescriptor).detachFd()
      assertNotEquals(pfd.fd, fd)
      assertEquals(FdFixture.inode(pfd.fd), FdFixture.inode(fd))
      assertEquals(0, FdFixture.close(fd))
    }
  }

  @Test
  fun aCopyGoesThroughAParcel() {
    val pfd = readOnly(file("copied-parcel", "abcdef"))
    val received = throughAParcel(pfd.dup())
    val again = throughAParcel(received.dup())
    val fd = again.dup().detachFd()
    assertEquals("abc", read(fd, 3))
    assertEquals("def", ParcelFileDescriptor.AutoCloseInputStream(again).use { String(it.readBytes()) })
    assertEquals(0, FdFixture.close(fd))
    assertEquals(6L, received.statSize)
    received.close()
    assertEquals(6L, pfd.statSize)
    pfd.close()
  }

  /** [pfd] as a call's receiver gets it; [pfd] itself is closed, as its sender does. */
  private fun throughAParcel(pfd: ParcelFileDescriptor): ParcelFileDescriptor {
    val parcel = Parcel.obtain()
    try {
      pfd.writeToParcel(parcel, 0)
      pfd.close()
      parcel.setDataPosition(0)
      return ParcelFileDescriptor.CREATOR.createFromParcel(parcel)
    } finally {
      parcel.recycle()
    }
  }

  @Test
  fun aWrappedDescriptorIsDetachedFromBoth() {
    val inner = readOnly(file("wrapped", "abcdef"))
    val outer = ParcelFileDescriptor(inner)
    val fd = outer.detachFd()
    outer.close()
    inner.close()
    assertThrows(IllegalStateException::class.java) { inner.fd }
    assertThrows(IllegalStateException::class.java) { outer.fd }
    assertEquals("abcdef", readAndClose(fd))
  }

  @Test
  fun aPipesEndsAreDetached() {
    val (reads, writes) = ParcelFileDescriptor.createPipe()
    val w = writes.detachFd()
    assertEquals(3, FdFixture.write(w, "abc".toByteArray()))
    assertEquals(0, FdFixture.close(w))
    assertEquals("abc", readAndClose(reads.detachFd()))
  }

  /** What a reader gets from a Parcel [pfd] was written to. */
  private fun sent(pfd: ParcelFileDescriptor, flags: Int = 0): ParcelFileDescriptor {
    val parcel = Parcel.obtain()
    try {
      pfd.writeToParcel(parcel, flags)
      parcel.setDataPosition(0)
      return ParcelFileDescriptor.CREATOR.createFromParcel(parcel)
    } finally {
      parcel.recycle()
    }
  }

  /** A call's receiver reads the file while the caller still has it open. Both have one offset. */
  @Test
  fun aParcelsReaderNeedNotWaitForItsWriter() {
    for (pfd in listOf(readOnly(file("both", "abcdef")), ParcelFileDescriptor.adoptFd(readOnly(file("bare", "abcdef")).detachFd()))) {
      sent(pfd).use { theirs ->
        assertNotEquals(pfd.fd, theirs.fd)
        assertEquals("abc", read(theirs.fd, 3))
        assertEquals("def", read(pfd.fd))
      }
      assertEquals(6L, pfd.statSize)
      pfd.close()
    }
  }

  @Test
  fun twoTransfersOfOneDescriptorAreIndependent() {
    readOnly(file("twice", "abcdef")).use { pfd ->
      val first = sent(pfd)
      sent(pfd).use { second ->
        first.close()  // never used by the recipient
        assertEquals("abc", read(second.fd, 3))
        assertEquals("def", read(pfd.fd))
      }
    }
  }

  /** A read waits for what is written, and the content ends when the last writer closes, not when it is caught up with. */
  @Test
  fun aPipesReaderWaitsForItsWriter() {
    val content = ByteArray(300_000) { (it * 7).toByte() }  // more than a pipe holds
    val (reads, writes) = ParcelFileDescriptor.createPipe()
    assertEquals(-1L, reads.statSize)
    val writer = thread {
      ParcelFileDescriptor.AutoCloseOutputStream(writes).use { out ->
        Thread.sleep(100)
        out.write(content, 0, 1000)
        Thread.sleep(100)
        out.write(content, 1000, content.size - 1000)
      }
    }
    val read = ParcelFileDescriptor.AutoCloseInputStream(reads).use { it.readBytes() }
    writer.join()
    assertArrayEquals(content, read)
  }

  /** How a service answers with a stream: it keeps writing to its end after the caller has the other. */
  @Test
  fun aPipesEndWorksOnBothSidesOfAParcel() {
    val (reads, writes) = ParcelFileDescriptor.createPipe()
    val theirs = sent(reads, Parcelable.PARCELABLE_WRITE_RETURN_VALUE)
    assertThrows(IllegalStateException::class.java) { reads.fd }  // written as a return value: closed here
    assertEquals(-1L, theirs.statSize)
    val second = sent(writes)
    val input = ParcelFileDescriptor.AutoCloseInputStream(sent(theirs))
    theirs.close()
    ParcelFileDescriptor.AutoCloseOutputStream(writes).use { it.write("abc".toByteArray()) }
    ParcelFileDescriptor.AutoCloseOutputStream(second).use { it.write("def".toByteArray()) }
    assertEquals("abcdef", input.use { String(it.readBytes()) })  // ends, so no descriptor was left open
  }

  @Test
  fun discardedParcelDataReleasesUnreadWriters() {
    for (truncate in listOf(false, true)) {
      val (reads, writes) = ParcelFileDescriptor.createPipe()
      reads.use {
        val parcel = Parcel.obtain()
        try {
          parcel.writeInt(42)
          val start = parcel.dataPosition()
          writes.use { repeat(20) { writes.writeToParcel(parcel, 0) } }
          if (truncate) parcel.setDataSize(start) else parcel.recycle()
          // A leaked writer would block a normal read forever. A nonblocking one gets EAGAIN.
          Os.fcntlInt(reads.fileDescriptor, OsConstants.F_SETFL, OsConstants.O_NONBLOCK)
          assertEquals(0, Os.read(reads.fileDescriptor, ByteArray(1), 0, 1))
        } finally {
          if (truncate) parcel.recycle()
        }
      }
    }
  }

  @Test
  fun appendedDescriptorOutlivesBothParcels() {
    copiedDescriptor { source, copy -> copy.appendFrom(source, 0, source.dataSize()) }
  }

  @Test
  fun desktopDescriptorOutlivesBothParcels() {
    org.junit.Assume.assumeTrue(android.os.Build.FINGERPRINT == "robolectric")
    val binders = Class.forName("dev.apksim.DesktopBinders", true, Parcel::class.java.classLoader)
    val transfer = binders.getDeclaredMethod("copyParcel", Parcel::class.java, Parcel::class.java,
      String::class.java, String::class.java).apply { isAccessible = true }
    copiedDescriptor { source, copy -> transfer.invoke(null, source, copy, context.packageName, "dev.apksim.guest") }
  }

  private fun copiedDescriptor(transfer: (Parcel, Parcel) -> Unit) {
    val source = Parcel.obtain()
    val copy = Parcel.obtain()
    readOnly(file("append", "abcdef")).use { it.writeToParcel(source, 0) }
    transfer(source, copy)
    source.recycle()
    copy.setDataPosition(0)
    val received = ParcelFileDescriptor.CREATOR.createFromParcel(copy)
    copy.setDataSize(0)
    copy.recycle()
    received.use { assertEquals("abcdef", read(it.fd)) }
  }

  @Test
  fun aDescriptorFromAParcelClosesUnused() {
    val (reads, writes) = ParcelFileDescriptor.createPipe()
    sent(writes).close()
    writes.close()
    assertEquals(-1, ParcelFileDescriptor.AutoCloseInputStream(reads).use { it.read() })
    // Also the reading end's, or the writer would not learn that nobody reads.
    val (unread, writer) = ParcelFileDescriptor.createPipe()
    sent(unread).close()
    unread.close()
    ParcelFileDescriptor.AutoCloseOutputStream(writer).use { out -> assertThrows(IOException::class.java) { out.write(1) } }
  }

  /** The error itself does not reach the reader, but the end of the content does. */
  @Test
  fun aPipesEndClosesWithAnError() {
    val (reads, writes) = ParcelFileDescriptor.createReliablePipe()
    val theirs = sent(writes, Parcelable.PARCELABLE_WRITE_RETURN_VALUE)
    assertEquals(3, FdFixture.write(theirs.fd, "abc".toByteArray()))
    theirs.closeWithError("failed")
    assertThrows(IllegalStateException::class.java) { theirs.fd }
    assertEquals("abc", ParcelFileDescriptor.AutoCloseInputStream(reads).use { String(it.readBytes()) })
  }

  @Test
  fun aPipeWithoutAReaderIsBroken() {
    val (reads, writes) = ParcelFileDescriptor.createPipe()
    reads.close()
    ParcelFileDescriptor.AutoCloseOutputStream(writes).use { out ->
      assertThrows(IOException::class.java) { out.write(1) }
    }
  }

  @Test
  fun aParcelKeepsItsOwnDescriptor() {
    val pfd = readOnly(file("parcel", "abcdef"))
    val parcel = Parcel.obtain()
    try {
      pfd.writeToParcel(parcel, 0)
      val fd = pfd.detachFd()
      assertEquals(0, FdFixture.close(fd))
      parcel.setDataPosition(0)
      val received = ParcelFileDescriptor.CREATOR.createFromParcel(parcel)
      assertEquals("abcdef", ParcelFileDescriptor.AutoCloseInputStream(received).use { String(it.readBytes()) })
    } finally {
      parcel.recycle()
    }
  }

  @Test
  fun theCloseListenerIsToldOfADetach() {
    val thread = HandlerThread("fd-listener").apply { start() }
    try {
      val told = CountDownLatch(1)
      var error: IOException? = null
      val f = file("listener", "abcdef")
      val fd = ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY, Handler(thread.looper)) {
        error = it
        told.countDown()
      }.detachFd()
      assertTrue(told.await(5, TimeUnit.SECONDS))
      assertTrue("$error", error is ParcelFileDescriptor.FileDescriptorDetachedException)
      assertEquals("abcdef", readAndClose(fd))
    } finally {
      thread.quitSafely()
    }
  }

  @Test
  fun aWrappedDescriptorTellsItsListener() {
    val thread = HandlerThread("fd-wrap").apply { start() }
    try {
      val told = CountDownLatch(1)
      var error: IOException? = IOException("not told")
      val fd = FdFixture.open(file("wrap", "abcdef").path)
      val inode = FdFixture.inode(fd)
      val pfd = ParcelFileDescriptor.wrap(ParcelFileDescriptor.adoptFd(fd), Handler(thread.looper)) {
        error = it
        told.countDown()
      }
      assertEquals(fd, pfd.fd)
      assertEquals(1L, told.count)
      pfd.close()
      assertTrue(told.await(5, TimeUnit.SECONDS))
      assertNull(error)
      assertClosed(fd, inode)
    } finally {
      thread.quitSafely()
    }
  }

  @Test
  fun adoptedDescriptorsNobodyHoldsAreClosed() {
    val f = file("dropped", "abcdef")
    val numbers = List(10) { FdFixture.open(f.path) }
    val inode = FdFixture.inode(numbers[0])
    adoptAndDrop(numbers)
    val end = System.nanoTime() + 10_000_000_000L
    while (numbers.any { FdFixture.inode(it) == inode } && System.nanoTime() < end) collect()
    numbers.forEach { assertClosed(it, inode) }
  }

  private fun adoptAndDrop(numbers: List<Int>) = numbers.forEach { assertEquals(it, ParcelFileDescriptor.adoptFd(it).fd) }
}
