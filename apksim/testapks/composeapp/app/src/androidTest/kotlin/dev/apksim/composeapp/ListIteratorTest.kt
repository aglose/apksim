package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.ConcurrentModificationException
import java.util.Stack
import java.util.Vector
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Android's limit-bounded ArrayList and Vector iterators (dev.apksim.ArtListIterators): clearing or shrinking the list
 * during the last element's loop body terminates the loop cleanly instead of throwing ConcurrentModificationException.
 */
@RunWith(AndroidJUnit4::class)
class ListIteratorTest {
  @Test
  fun clearingArrayListOnLastElementExitsCleanly() {
    val list = ArrayList(listOf("first", "last"))
    val seen = mutableListOf<String>()
    for (item in list) {
      seen.add(item)
      if (item == "last") list.clear()
    }
    assertEquals(listOf("first", "last"), seen)
    assertEquals(0, list.size)
  }

  @Test
  fun clearingArrayListBeforeLastElementStillThrows() {
    val list = ArrayList(listOf("first", "second"))
    assertThrows(ConcurrentModificationException::class.java) {
      for (item in list) {
        if (item == "first") list.clear()
      }
    }
  }

  @Test
  fun vectorAndStackIteratorsCaptureInitialLimit() {
    val vec = Vector(listOf("a", "b"))
    val seen = mutableListOf<String>()
    for (item in vec) {
      seen.add(item)
      if (item == "b") vec.clear()
    }
    assertEquals(listOf("a", "b"), seen)

    val stack = Stack<String>()
    stack.push("x")
    val it = stack.listIterator()
    assertEquals("x", it.next())
    stack.clear()
    assertFalse(it.hasNext())
  }
}
