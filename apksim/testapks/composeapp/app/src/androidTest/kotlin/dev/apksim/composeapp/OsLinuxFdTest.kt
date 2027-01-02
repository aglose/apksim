package dev.apksim.composeapp

import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class OsLinuxFdTest {
    private fun tempFile(name: String): File {
        val dir = InstrumentationRegistry.getInstrumentation().targetContext.cacheDir
        return File(dir, name).apply { delete() }
    }

    @Test
    fun lseekMovesFileDescriptorForSetCurEnd() {
        val file = tempFile("lseek-test.bin")
        RandomAccessFile(file, "rw").use { raf ->
            val fd = raf.fd
            assertEquals(3, Os.write(fd, "abc".toByteArray(), 0, 3))
            assertEquals(3L, Os.lseek(fd, 0, OsConstants.SEEK_CUR))
            assertEquals(3L, Os.lseek(fd, 3, OsConstants.SEEK_SET))
            assertEquals(3, Os.write(fd, "def".toByteArray(), 0, 3))
            assertEquals(6L, Os.lseek(fd, 0, OsConstants.SEEK_END))
            assertEquals(2L, Os.lseek(fd, -4, OsConstants.SEEK_END))
            val buf = ByteArray(4)
            assertEquals(4, Os.read(fd, buf, 0, 4))
            assertEquals("cdef", String(buf))
            assertEquals(0, Os.read(fd, buf, 0, 4)) // EOF returns 0
        }
        assertEquals("abcdef", file.readText())
    }

    @Test
    fun lseekRejectsNegativeOffsetAndInvalidWhence() {
        val file = tempFile("lseek-err.bin")
        RandomAccessFile(file, "rw").use { raf ->
            val fd = raf.fd
            try {
                Os.lseek(fd, -1, OsConstants.SEEK_SET)
                fail("expected EINVAL for negative target offset")
            } catch (e: ErrnoException) {
                assertEquals(OsConstants.EINVAL, e.errno)
            }
            try {
                Os.lseek(fd, 0, 999)
                fail("expected EINVAL for unknown whence")
            } catch (e: ErrnoException) {
                assertEquals(OsConstants.EINVAL, e.errno)
            }
        }
    }

    @Test
    fun ftruncateShrinksAndExtendsWithoutMovingPosition() {
        val file = tempFile("ftruncate-test.bin")
        RandomAccessFile(file, "rw").use { raf ->
            val fd = raf.fd
            Os.write(fd, "hello world".toByteArray(), 0, 11)
            assertEquals(5L, Os.lseek(fd, 5, OsConstants.SEEK_SET))

            Os.ftruncate(fd, 5)
            assertEquals(5L, file.length())
            assertEquals(5L, Os.lseek(fd, 0, OsConstants.SEEK_CUR))

            Os.ftruncate(fd, 8)
            assertEquals(8L, file.length())
            assertEquals(5L, Os.lseek(fd, 0, OsConstants.SEEK_CUR))
            assertArrayEquals(byteArrayOf('h'.code.toByte(), 'e'.code.toByte(), 'l'.code.toByte(), 'l'.code.toByte(), 'o'.code.toByte(), 0, 0, 0), file.readBytes())
        }
    }

    @Test
    fun preadPwriteAndSyncWorkOnOffsets() {
        val file = tempFile("pread-pwrite-test.bin")
        RandomAccessFile(file, "rw").use { raf ->
            val fd = raf.fd
            assertEquals(5, Os.pwrite(fd, "world".toByteArray(), 0, 5, 6))
            assertEquals(6, Os.pwrite(fd, ByteBuffer.wrap("hello ".toByteArray()), 0))
            Os.fsync(fd)
            Os.fdatasync(fd)
            assertEquals(0L, Os.lseek(fd, 0, OsConstants.SEEK_CUR))

            val out = ByteBuffer.allocate(5)
            assertEquals(5, Os.pread(fd, out, 6))
            assertEquals("world", String(out.array()))
            assertEquals(0, Os.pread(fd, ByteArray(4), 0, 4, 100))
        }
        assertEquals("hello world", file.readText())
    }
}
