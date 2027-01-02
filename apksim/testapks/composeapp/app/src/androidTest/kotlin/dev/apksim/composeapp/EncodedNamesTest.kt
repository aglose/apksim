package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Names the JDK percent-encodes when it asks the class path for them. Kotlin puts a method's name in the names of the
 * classes made for its body, so a test called `when tapped then ...` with an object or a coroutine in it asks for a
 * class with spaces in its name. DEX takes those only from minSdk 30, above this app's, so a letter outside ASCII
 * stands in for the space here, and a Java resource has the space itself.
 */
@RunWith(AndroidJUnit4::class)
class EncodedNamesTest {
  @Test
  fun größerLoadsTheClassOfItsBody() {
    val inBody = object : Runnable {
      override fun run() {}
    }
    assertTrue(inBody.javaClass.name, inBody.javaClass.name.contains("größer"))
  }

  @Test
  fun aResourceWithASpaceInItsNameIsRead() {
    val text = javaClass.classLoader!!.getResourceAsStream("name with a+b space.txt")?.use { it.readBytes().decodeToString() }
    assertEquals("found", text)
  }
}
