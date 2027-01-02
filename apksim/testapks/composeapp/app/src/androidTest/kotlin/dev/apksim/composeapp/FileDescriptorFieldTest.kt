package dev.apksim.composeapp

import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileDescriptor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * ART keeps a FileDescriptor's POSIX number in a private `int descriptor`, while OpenJDK names the field `int fd`.
 * Both JNI `GetFieldID` (native/jnifields.h) and translated Java reflection (`ArtAccess.getDeclaredField`) map
 * `java.io.FileDescriptor.descriptor` to OpenJDK's `fd` field while leaving other classes and wrong signatures alone.
 */
@RunWith(AndroidJUnit4::class)
class FileDescriptorFieldTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext

  private fun tempFile(name: String) = File(context.cacheDir, "fd-field-$name").apply { writeText("hello") }

  @Test
  fun jniGetsAndSetsFileDescriptorField() {
    ParcelFileDescriptor.open(tempFile("jni"), ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
      val expected = pfd.fd
      assertTrue("valid posix fd: $expected", expected > 2)
      assertEquals(expected, FileDescriptorFieldFixture.getDescriptor(pfd.fileDescriptor))
      assertEquals(expected, FileDescriptorFieldFixture.getDescriptorOnAttachedThread(pfd.fileDescriptor))
      // Sanity check against POSIX fcntl on the same FileDescriptor.
      assertTrue(Os.fcntlInt(pfd.fileDescriptor, OsConstants.F_GETFL, 0) >= 0)

      val reflected = FileDescriptorFieldFixture.toReflectedDescriptorField()
      reflected.isAccessible = true
      assertEquals(expected, reflected.getInt(pfd.fileDescriptor))

      val javaField = FileDescriptor::class.java.getDeclaredField("descriptor")
      assertEquals(expected, FileDescriptorFieldFixture.fromReflectedFieldGetInt(javaField, pfd.fileDescriptor))
    }

    val fresh = FileDescriptor()
    assertFalse(fresh.valid())
    assertEquals(-1, FileDescriptorFieldFixture.getDescriptor(fresh))
    FileDescriptorFieldFixture.setDescriptor(fresh, 42)
    try {
      assertTrue(fresh.valid())
      assertEquals(42, FileDescriptorFieldFixture.getDescriptor(fresh))
    } finally {
      FileDescriptorFieldFixture.setDescriptor(fresh, -1)
    }
    assertFalse(fresh.valid())
    assertEquals(-1, FileDescriptorFieldFixture.getDescriptor(fresh))
  }

  @Test
  fun jniGetFieldIdDoesNotRewriteOtherClassesOrWrongSignatures() {
    val other = FileDescriptorFieldFixture.OtherDescriptorHolder(77)
    assertEquals(77, FileDescriptorFieldFixture.getOtherClassDescriptor(other))
    assertThrows(NoSuchFieldError::class.java) { FileDescriptorFieldFixture.getDescriptorWrongSig() }
  }

  @Test
  fun reflectionGetsAndSetsFileDescriptorField() {
    val field = FileDescriptor::class.java.getDeclaredField("descriptor")
    ParcelFileDescriptor.open(tempFile("reflect"), ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
      assertThrows(IllegalAccessException::class.java) { field.getInt(pfd.fileDescriptor) }
      field.isAccessible = true
      assertEquals(pfd.fd, field.getInt(pfd.fileDescriptor))
    }

    val fresh = FileDescriptor()
    assertFalse(fresh.valid())
    field.setInt(fresh, 99)
    try {
      assertTrue(fresh.valid())
      assertEquals(99, field.getInt(fresh))
      assertEquals(99, FileDescriptorFieldFixture.getDescriptor(fresh))
    } finally {
      field.setInt(fresh, -1)
    }
    assertFalse(fresh.valid())

    val otherField = FileDescriptorFieldFixture.OtherDescriptorHolder::class.java.getDeclaredField("descriptor")
    assertEquals(88, otherField.getInt(FileDescriptorFieldFixture.OtherDescriptorHolder(88)))
    assertThrows(NoSuchFieldException::class.java) { FileDescriptor::class.java.getField("descriptor") }
  }
}
