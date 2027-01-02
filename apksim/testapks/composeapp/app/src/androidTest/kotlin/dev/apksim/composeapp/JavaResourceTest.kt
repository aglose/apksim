package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The address of a Java resource of the app: its path has a device's form, file:/…/base.apk!/NAME, from which libraries read
 * the path of their own APK. And it still opens (AppClasses).
 */
@RunWith(AndroidJUnit4::class)
class JavaResourceTest {
  private val loader = MainActivity::class.java.classLoader!!

  @Test
  fun aResourcesPathNamesTheApkItIsIn() {
    val url = loader.getResource(RESOURCE)
    assertNotNull("getResource($RESOURCE)", url)
    val path = url!!.path
    assertTrue(path, path.startsWith("file:/") && path.endsWith(".apk!/$RESOURCE"))
    val apk = java.io.File(java.net.URI(path.substringBefore("!/")))
    java.util.zip.ZipFile(apk).use { assertNotNull("$apk has $RESOURCE", it.getEntry(RESOURCE)) }
  }

  @Test
  fun aResourceOpensByItsAddress() {
    val expected = loader.getResourceAsStream(RESOURCE)!!.use { it.readBytes() }
    assertTrue("$RESOURCE is empty", expected.isNotEmpty())
    assertEquals(expected.toList(), loader.getResource(RESOURCE)!!.openStream().use { it.readBytes() }.toList())
  }

  /** kotlin/collections/collections.kotlin_builtins and kotlin/kotlin.kotlin_builtins, one from the address of the other. */
  @Test
  fun aNameIsRelativeToTheResourceItIsAskedFrom() {
    val collections = loader.getResource("kotlin/collections/collections.kotlin_builtins")!!
    assertEquals(loader.getResource(RESOURCE)!!.path, java.net.URL(collections, "../kotlin.kotlin_builtins").path)
    // From inside a folder, the name of an entry at the APK's root is not that entry.
    val here = java.net.URL(collections, "AndroidManifest.xml")
    assertTrue(here.path, here.path.endsWith("!/kotlin/collections/AndroidManifest.xml"))
  }

  @Test
  fun aFragmentNamesTheSameEntryInTheArchive() {
    val base = loader.getResource(RESOURCE)!!
    val section = java.net.URL(base, "#section")
    assertEquals(base.path, section.path)
    assertEquals("section", section.ref)
    assertEquals(base.openStream().use { it.readBytes() }.toList(), section.openStream().use { it.readBytes() }.toList())
  }

  @Test
  fun aMissingResourceHasNoAddress() {
    assertNull(loader.getResource("dev/apksim/composeapp/missing.txt"))
  }

  private companion object {
    const val RESOURCE = "kotlin/kotlin.kotlin_builtins"
  }
}
