package dev.apksim.composeapp

import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.SharedMemory
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.system.OsConstants.MAP_ANONYMOUS
import android.system.OsConstants.MAP_FIXED
import android.system.OsConstants.MAP_PRIVATE
import android.system.OsConstants.MAP_SHARED
import android.system.OsConstants.MS_ASYNC
import android.system.OsConstants.MS_SYNC
import android.system.OsConstants.PROT_READ
import android.system.OsConstants.PROT_WRITE
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileDescriptor
import java.io.RandomAccessFile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/** android.system.Os's mmap and what goes with it (issue 1172); the memory is read and written by address, as native code would. */
@RunWith(AndroidJUnit4::class)
class OsMemoryTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val page = Os.sysconf(OsConstants._SC_PAGESIZE)

  private fun file(text: String) = File.createTempFile("os-memory", null, context.cacheDir).apply { writeText(text) }

  private fun errno(what: String, expected: Int, call: () -> Any?) {
    val e = assertThrows(what, ErrnoException::class.java) { call() }
    assertEquals("$what: ${e.message}", OsConstants.errnoName(expected), OsConstants.errnoName(e.errno))
  }

  private object Memory {
    private val type = Class.forName("sun.misc.Unsafe")
    private val unsafe = type.getDeclaredField("theUnsafe").apply { isAccessible = true }.get(null)
    private val get = type.getMethod("getByte", Long::class.java)
    private val put = type.getMethod("putByte", Long::class.java, Byte::class.java)

    fun read(at: Long, n: Int) = String(ByteArray(n) { get.invoke(unsafe, at + it) as Byte })
    fun write(at: Long, text: String) = text.toByteArray().forEachIndexed { i, b -> put.invoke(unsafe, at + i, b) }
  }

  @Test
  fun aSharedMappingIsTheFile() {
    val f = file("hello world")
    val at = RandomAccessFile(f, "rw").use { Os.mmap(0, 11, PROT_READ or PROT_WRITE, MAP_SHARED, it.fd, 0) }  // it outlives the descriptor
    assertTrue("$at", at > 0 && at % page == 0L)
    assertEquals("hello world", Memory.read(at, 11))
    Memory.write(at, "HE")
    Os.msync(at, 11, MS_SYNC)
    assertEquals("HEllo world", f.readText())
    Os.msync(at, 11, MS_ASYNC)
    Os.munmap(at, 11)
  }

  @Test
  fun aPrivateMappingKeepsItsChanges() {
    val f = file("hello")
    val at = RandomAccessFile(f, "r").use { Os.mmap(0, 5, PROT_READ or PROT_WRITE, MAP_PRIVATE, it.fd, 0) }
    Memory.write(at, "J")
    assertEquals("Jello", Memory.read(at, 5))
    assertEquals("hello", f.readText())
    Os.munmap(at, 5)
  }

  @Test
  fun aLaterPageIsMapped() {
    val f = file("x".repeat(page.toInt()) + "second")
    RandomAccessFile(f, "r").use {
      val at = Os.mmap(0, 6, PROT_READ, MAP_SHARED, it.fd, page)
      assertEquals("second", Memory.read(at, 6))
      Os.munmap(at, 6)
    }
  }

  @Test
  fun anonymousMemoryIsEmptyAndTheApps() {
    val at = Os.mmap(0, 2 * page, PROT_READ or PROT_WRITE, MAP_PRIVATE or MAP_ANONYMOUS, null, 0)
    assertTrue("$at", at > 0)
    assertEquals("\u0000\u0000", Memory.read(at + 2 * page - 2, 2))
    Memory.write(at, "mine")
    assertEquals("mine", Memory.read(at, 4))
    val there = ByteArray(2) { 2 }
    Os.mincore(at, 2 * page, there)
    assertEquals("the page written to is there", 1, there[0].toInt() and 1)
    Os.mlock(at, page)
    Os.munlock(at, page)
    // Over a part of it: new memory at that very address.
    assertEquals(at + page, Os.mmap(at + page, page, PROT_READ, MAP_PRIVATE or MAP_ANONYMOUS or MAP_FIXED, null, 0))
    assertEquals("mine", Memory.read(at, 4))
    Os.munmap(at, 2 * page)
  }

  @Test
  fun wrongArgumentsAreRefused() {
    val f = file("hello")
    RandomAccessFile(f, "r").use {
      errno("mmap of nothing", OsConstants.EINVAL) { Os.mmap(0, 0, PROT_READ, MAP_SHARED, it.fd, 0) }
      errno("mmap from inside a page", OsConstants.EINVAL) { Os.mmap(0, 5, PROT_READ, MAP_SHARED, it.fd, 1) }
      errno("mmap neither shared nor private", OsConstants.EINVAL) { Os.mmap(0, 5, PROT_READ, 0, it.fd, 0) }
      errno("a mapping to write of a file opened to read", OsConstants.EACCES) {
        Os.mmap(0, 5, PROT_READ or PROT_WRITE, MAP_SHARED, it.fd, 0)
      }
    }
    errno("mmap of a closed file", OsConstants.EBADF) { Os.mmap(0, 5, PROT_READ, MAP_SHARED, FileDescriptor(), 0) }
    errno("mmap of no file", OsConstants.EBADF) { Os.mmap(0, 5, PROT_READ, MAP_SHARED, null, 0) }
    errno("munmap from inside a page", OsConstants.EINVAL) { Os.munmap(1, 1) }
    errno("munmap of nothing", OsConstants.EINVAL) { Os.munmap(page, 0) }
    // The first page of a process is never mapped.
    errno("msync of what is not mapped", OsConstants.ENOMEM) { Os.msync(0, page, MS_SYNC) }
    errno("msync from inside a page", OsConstants.EINVAL) { Os.msync(1, page, MS_SYNC) }
    errno("msync both ways", OsConstants.EINVAL) { Os.msync(0, page, MS_SYNC or MS_ASYNC) }
    errno("mincore of what is not mapped", OsConstants.ENOMEM) { Os.mincore(0, page, ByteArray(1)) }
    errno("mincore from inside a page", OsConstants.EINVAL) { Os.mincore(1, page, ByteArray(2)) }
    val gone = Os.mmap(0, 4096 * page, PROT_READ, MAP_PRIVATE or MAP_ANONYMOUS, null, 0)
    Os.munmap(gone, 4096 * page)
    errno("mlock of what is not mapped", OsConstants.ENOMEM) { Os.mlock(gone + 2048 * page, page) }  // not page 0: a Mac says yes
    Os.msync(gone, 0, MS_SYNC)
  }

  /** What SharedMemory.setProtect took away, mmap of any descriptor of the memory does not give either. */
  @Test
  fun aReadOnlySharedMemoryIsNotMappedToWrite() {
    val memory = SharedMemory.create("mmap", 5000)
    val fd = SharedMemory::class.java.getMethod("getFdDup").invoke(memory) as ParcelFileDescriptor
    Os.munmap(Os.mmap(0, 5000, PROT_READ or PROT_WRITE, MAP_SHARED, fd.fileDescriptor, 0), 5000)
    errno("longer than the memory", OsConstants.EINVAL) { Os.mmap(0, 1 shl 20, PROT_READ, MAP_SHARED, fd.fileDescriptor, 0) }
    assertTrue(memory.setProtect(PROT_READ))
    memory.close()
    errno("to write", OsConstants.EPERM) { Os.mmap(0, 5000, PROT_READ or PROT_WRITE, MAP_SHARED, fd.fileDescriptor, 0) }
    Os.munmap(Os.mmap(0, 5000, PROT_READ, MAP_SHARED, fd.fileDescriptor, 0), 5000)
    fd.close()
  }

  /** A fixed address outside the app's own mappings would be over the runtime's memory: apksim refuses it, a device does not look. */
  @Test
  fun aFixedMappingStaysInTheAppsOwn() {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    val at = Os.mmap(0, page, PROT_READ, MAP_PRIVATE or MAP_ANONYMOUS, null, 0)
    assertTrue("$at", at > 0)
    val flags = MAP_PRIVATE or MAP_ANONYMOUS or MAP_FIXED
    errno("over its end", OsConstants.EINVAL) { Os.mmap(at, 2 * page, PROT_READ, flags, null, 0) }
    Os.munmap(at, page)
    errno("where it was", OsConstants.EINVAL) { Os.mmap(at, page, PROT_READ, flags, null, 0) }
    errno("mincore with too short an answer", OsConstants.EFAULT) { Os.mincore(at, 2 * page, ByteArray(1)) }
  }
}
