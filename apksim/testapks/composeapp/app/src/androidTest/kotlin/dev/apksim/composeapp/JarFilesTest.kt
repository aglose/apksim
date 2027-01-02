package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.jar.JarEntry
import java.util.jar.JarFile
import java.util.zip.ZipEntry
import java.util.zip.ZipException
import java.util.zip.ZipFile
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/** Archives an app reads itself. A store checks its signed index this way, before it believes a word of it. */
@RunWith(AndroidJUnit4::class)
class JarFilesTest {
  private val context = InstrumentationRegistry.getInstrumentation().context
  private val file = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "jar-files-test.jar")

  @After
  fun remove() { file.delete() }

  private fun signed() = file.also { to -> context.assets.open("signing/v1-rsa.apk").use { from -> to.outputStream().use(from::copyTo) } }

  private fun JarFile.text(entry: ZipEntry) = getInputStream(entry).use { it.readBytes() }.decodeToString()

  @Test
  fun anEntryHasTheAttributesTheManifestGivesIt() = JarFile(signed()).use { jar ->
    val digest = "+3NuCpUPHGkB863UsNq4QyRuHfATtggjlJ08fxgmdBk="
    assertEquals(digest, jar.getJarEntry("assets/stored.txt").attributes.getValue("SHA-256-Digest"))
    assertEquals(digest, (jar.getEntry("assets/stored.txt") as JarEntry).attributes.getValue("SHA-256-Digest"))
    assertEquals(digest, jar.entries().toList().single { it.name == "assets/stored.txt" }.attributes.getValue("SHA-256-Digest"))
    assertEquals(digest, jar.manifest.getAttributes("assets/stored.txt").getValue("SHA-256-Digest"))
  }

  @Test
  fun anEntryThatWasReadToItsEndHasItsSigners() = JarFile(signed(), true).use { jar ->
    val entry = jar.getJarEntry("assets/deflated.txt")
    assertNull(entry.codeSigners)
    assertEquals(9000, jar.text(entry).length)
    assertEquals(1, entry.codeSigners.size)
    assertEquals(1, entry.certificates.size)
    assertEquals("X.509", entry.certificates[0].type)
    assertArrayEquals(entry.certificates, entry.codeSigners[0].signerCertPath.certificates.toTypedArray())
  }

  @Test
  fun anEntryThatWasChangedIsRefused() {
    val packed = ZipInputStream(signed().inputStream()).use { zip -> generateSequence { zip.nextEntry }.map { it.name to zip.readBytes() }.toList() }
    ZipOutputStream(file.outputStream()).use { zip ->
      for ((name, bytes) in packed) {
        zip.putNextEntry(ZipEntry(name))
        zip.write(if (name == "assets/stored.txt") "changed".encodeToByteArray() else bytes)
      }
    }
    JarFile(file).use { jar ->
      assertThrows(SecurityException::class.java) { jar.text(jar.getEntry("assets/stored.txt")) }
      assertEquals(9000, jar.text(jar.getEntry("assets/deflated.txt")).length)
    }
    JarFile(file, false).use { jar ->
      val entry = jar.getJarEntry("assets/stored.txt")
      assertEquals("changed", jar.text(entry))
      assertNull(entry.certificates)
    }
  }

  @Test
  fun anArchiveIsReadFromItsDirectory() {
    ZipOutputStream(file.outputStream()).use { zip ->
      zip.setComment("a comment")
      for (name in listOf("folder/", "folder/b", "a")) {
        zip.putNextEntry(ZipEntry(name).apply { comment = "of $name" })
        if (!name.endsWith("/")) zip.write(name.encodeToByteArray())
      }
    }
    val zip = ZipFile(file)
    assertEquals(file.path, zip.name)
    assertEquals("a comment", zip.comment)
    assertEquals(3, zip.size())
    assertEquals(listOf("folder/", "folder/b", "a"), zip.entries().toList().map { it.name })
    assertEquals("of a", zip.getEntry("a").comment)
    assertEquals(1, zip.getEntry("a").size)
    assertTrue(zip.getEntry("folder").isDirectory)
    assertNull(zip.getEntry("missing"))
    assertNull(zip.getInputStream(ZipEntry("missing")))
    assertEquals("folder/b", zip.getInputStream(ZipEntry("folder/b")).readBytes().decodeToString())
    zip.close()
    assertThrows(IllegalStateException::class.java) { zip.getEntry("a") }
  }

  @Test
  fun aFileCanGoAsItIsOpened() {
    ZipFile(signed(), ZipFile.OPEN_READ or ZipFile.OPEN_DELETE).use { zip ->
      assertFalse(file.exists())
      assertEquals(9000, zip.getInputStream(zip.getEntry("assets/deflated.txt")).readBytes().size)
    }
    assertThrows(IllegalArgumentException::class.java) { ZipFile(signed(), 0) }
  }

  @Test
  fun whatIsNoArchiveDoesNotOpen() {
    file.writeText("no archive")
    assertThrows(ZipException::class.java) { ZipFile(file) }
    file.delete()
    assertThrows(java.io.IOException::class.java) { JarFile(file) }
  }

  @Test
  fun theAppsOwnApkOpens() = JarFile(InstrumentationRegistry.getInstrumentation().targetContext.packageCodePath).use { apk ->
    assertNotNull(apk.getJarEntry("AndroidManifest.xml"))
    assertTrue(apk.getInputStream(apk.getEntry("classes.dex")).use { it.readBytes() }.size > 100)
  }
}
