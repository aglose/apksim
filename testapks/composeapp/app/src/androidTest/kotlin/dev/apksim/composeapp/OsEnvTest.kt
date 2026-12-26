package dev.apksim.composeapp

import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** android.system.Os environment variable calls: getenv, setenv, unsetenv and environ. */
@RunWith(AndroidJUnit4::class)
class OsEnvTest {
  private val touched = mutableListOf<String>()

  private fun track(name: String): String {
    touched.add(name)
    return name
  }

  @After
  fun cleanup() {
    for (name in touched) runCatching { Os.unsetenv(name) }
    touched.clear()
  }

  private fun errno(what: String, expected: Int, call: () -> Any?) {
    val e = assertThrows(what, ErrnoException::class.java) { call() }
    assertEquals("$what: ${e.message}", OsConstants.errnoName(expected), OsConstants.errnoName(e.errno))
  }

  @Test
  fun setGetAndOverwriteEnvironmentVariables() {
    val key = track("APKSIM_OS_ENV_TEST_KEY")
    Os.unsetenv(key)
    assertNull(Os.getenv(key))

    // overwrite=false sets a missing variable
    Os.setenv(key, "first", false)
    assertEquals("first", Os.getenv(key))

    // overwrite=false preserves an existing variable
    Os.setenv(key, "ignored", false)
    assertEquals("first", Os.getenv(key))

    // overwrite=true replaces an existing variable
    Os.setenv(key, "second", true)
    assertEquals("second", Os.getenv(key))

    // Empty value is distinct from unset, and preserved when overwrite=false
    Os.setenv(key, "", true)
    assertEquals("", Os.getenv(key))
    Os.setenv(key, "still-ignored", false)
    assertEquals("", Os.getenv(key))

    // Values may contain '=' and UTF-8 text
    Os.setenv(key, "a=b=café", true)
    assertEquals("a=b=café", Os.getenv(key))

    Os.unsetenv(key)
    assertNull(Os.getenv(key))
  }

  @Test
  fun environReflectsSetAndUnset() {
    val key = track("APKSIM_OS_ENV_TEST_LIST")
    val emptyKey = track("APKSIM_OS_ENV_TEST_EMPTY")
    Os.unsetenv(key)
    Os.unsetenv(emptyKey)

    val before = Os.environ()
    assertNotNull(before)
    assertFalse(before.any { it.startsWith("$key=") })

    Os.setenv(key, "hello=world", true)
    Os.setenv(emptyKey, "", true)
    val during = Os.environ()
    assertNotSame(before, during)
    assertTrue("missing $key in environ", during.contains("$key=hello=world"))
    assertTrue("missing $emptyKey in environ", during.contains("$emptyKey="))

    Os.setenv(key, "updated", true)
    val replaced = Os.environ()
    assertTrue(replaced.contains("$key=updated"))
    assertFalse(replaced.contains("$key=hello=world"))

    Os.unsetenv(key)
    Os.unsetenv(emptyKey)
    val after = Os.environ()
    assertFalse(after.any { it.startsWith("$key=") })
    assertFalse(after.any { it.startsWith("$emptyKey=") })
  }

  @Test
  fun unsetenvOfMissingVariableSucceeds() {
    val missing = "APKSIM_OS_ENV_NEVER_SET_987654"
    assertNull(Os.getenv(missing))
    Os.unsetenv(missing)
    assertNull(Os.getenv(missing))
  }

  @Test
  fun invalidNamesAndNullsAreRejected() {
    assertNull(Os.getenv(""))
    assertNull(Os.getenv("A=B"))
    assertNull(Os.getenv("PATH\u0000extra"))

    for (bad in listOf("", "A=B", "=", "A\u0000B")) {
      errno("setenv($bad)", OsConstants.EINVAL) { Os.setenv(bad, "v", true) }
      errno("unsetenv($bad)", OsConstants.EINVAL) { Os.unsetenv(bad) }
    }

    val e = assertThrows(ErrnoException::class.java) { Os.setenv("A=B", "v", true) }
    assertEquals("setenv failed: EINVAL (Invalid argument)", e.message)

    assertThrows(NullPointerException::class.java) { Os.getenv(null) }
    assertThrows(NullPointerException::class.java) { Os.setenv(null, "v", true) }
    assertThrows(NullPointerException::class.java) { Os.setenv("APKSIM_OS_ENV_NULL_VAL", null, true) }
    assertThrows(NullPointerException::class.java) { Os.unsetenv(null) }
  }

  @Test
  fun concurrentReadAndWriteStayConsistent() {
    val keys = List(4) { track("APKSIM_OS_ENV_CONC_$it") }
    val failure = AtomicReference<Throwable>()
    val threads = keys.mapIndexed { idx, key ->
      thread {
        try {
          for (i in 0 until 200) {
            val value = "v-$idx-$i"
            Os.setenv(key, value, true)
            assertEquals(value, Os.getenv(key))
            if (i % 10 == 0) {
              assertTrue(Os.environ().contains("$key=$value"))
            }
            Os.unsetenv(key)
            assertNull(Os.getenv(key))
          }
        } catch (t: Throwable) {
          failure.compareAndSet(null, t)
        }
      }
    }
    threads.forEach { it.join() }
    failure.get()?.let { throw AssertionError(it) }
  }
}
