package dev.apksim.composeapp

import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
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

/** android.system.Os environment variable calls: getenv, setenv, unsetenv, environ, and native interop. */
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
  fun androidDefaultsArePresentAndAligned() {
    assertEquals("/system", Os.getenv("ANDROID_ROOT"))
    assertEquals("/data", Os.getenv("ANDROID_DATA"))
    assertEquals("/storage", Os.getenv("ANDROID_STORAGE"))

    val env = Os.environ()
    assertTrue("missing ANDROID_ROOT in environ", env.contains("ANDROID_ROOT=/system"))
    assertTrue("missing ANDROID_DATA in environ", env.contains("ANDROID_DATA=/data"))
    assertTrue("missing ANDROID_STORAGE in environ", env.contains("ANDROID_STORAGE=/storage"))

    // overwrite=false preserves the Android default
    Os.setenv("ANDROID_STORAGE", "/ignored", false)
    assertEquals("/storage", Os.getenv("ANDROID_STORAGE"))

    // overwrite=true updates and can be restored
    try {
      Os.setenv("ANDROID_STORAGE", "/custom-storage", true)
      assertEquals("/custom-storage", Os.getenv("ANDROID_STORAGE"))
      assertTrue(Os.environ().contains("ANDROID_STORAGE=/custom-storage"))
      assertFalse(Os.environ().contains("ANDROID_STORAGE=/storage"))
    } finally {
      Os.setenv("ANDROID_STORAGE", "/storage", true)
    }
    assertEquals("/storage", Os.getenv("ANDROID_STORAGE"))
  }

  /** A device's PATH however the app asks, and no su of the host's in its folders. */
  @Test
  fun pathIsTheDevices() {
    val path = System.getenv("PATH")!!
    assertTrue(path, path.split(":").contains("/system/bin"))
    assertFalse(path, path.split(":").any { it.startsWith("/usr") || it == "/bin" })
    assertEquals(path, System.getenv()["PATH"])
    assertEquals(path, Os.getenv("PATH"))
    assertEquals(path, EnvFixture.getenv("PATH"))
    val read: (String) -> String? = System::getenv
    assertEquals(path, read("PATH"))
    assertFalse(path.split(":").any { File(it, "su").exists() })
  }

  /** Nor for a `which` the app runs. */
  @Test
  fun aProgramFindsNoSuOfTheHosts() {
    fun output(p: Process) = p.inputStream.bufferedReader().readText().trim().also { p.waitFor() }
    val runtime = Runtime.getRuntime()
    assertEquals("", output(runtime.exec("which su")))
    assertEquals("", output(runtime.exec(arrayOf("which", "su"))))
    assertEquals("", output(ProcessBuilder("which", "su").start()))
    val longer = ProcessBuilder("which", "su")
    longer.environment()["PATH"] += ":/mine"
    assertEquals("", output(longer.start()))
    // One the app gives stays, and a shell still finds its commands.
    assertEquals("PATH=/mine", output(runtime.exec(arrayOf("env"), arrayOf("PATH=/mine"))))
    assertEquals("x", output(runtime.exec(arrayOf("sh", "-c", "echo x | cat"))))
  }

  /** A program gets the app's PATH as it is now; one that finds others (a shell) still does with a PATH built on it. */
  @Test
  fun programsGetTheAppsPath() {
    fun output(p: Process) = p.inputStream.bufferedReader().readText().trim().also { p.waitFor() }
    val runtime = Runtime.getRuntime()
    val path = System.getenv("PATH")!!
    val longer = "/mine:$path"
    val shell = listOf("sh", "-c", "echo x | cat")
    try {
      Os.setenv("PATH", longer, true)
      assertEquals(longer, output(runtime.exec("printenv PATH")))
      assertEquals(longer, output(ProcessBuilder("printenv", "PATH").start()))
      assertEquals("x", output(runtime.exec(shell.toTypedArray())))
    } finally {
      Os.setenv("PATH", path, true)
    }
    assertEquals("x", output(runtime.exec(shell.toTypedArray(), arrayOf("PATH=$longer"))))
    assertEquals("x", output(runtime.exec(arrayOf("env") + shell)))
    assertEquals("x", output(runtime.exec(arrayOf("nice") + shell)))

    // The builder is the app's: a start leaves its environment alone, and the next command gets what suits it.
    val builder = ProcessBuilder("printenv", "PATH")
    val before = HashMap(builder.environment())
    assertEquals(path, before["PATH"])
    assertEquals(path, output(builder.start()))
    assertEquals(before, HashMap(builder.environment()))
    assertEquals("x", output(builder.command(shell).start()))
    builder.environment()["PATH"] = longer
    assertEquals("x", output(builder.start()))
    assertEquals(longer, builder.environment()["PATH"])

    // It starts as the app's environment, and what the app takes out stays out.
    val key = track("APKSIM_OS_ENV_TEST_BUILDER")
    val zone = Os.getenv("TZ")
    try {
      Os.setenv(key, "one", true)
      Os.setenv("TZ", "Asia/Tokyo", true)
      assertEquals("one", output(ProcessBuilder("printenv", key).start()))
      val cleared = ProcessBuilder("printenv", "TZ")
      assertEquals("one", cleared.environment()[key])
      assertEquals("Asia/Tokyo", cleared.environment().remove("TZ"))
      assertNull(cleared.environment()["TZ"])
      assertEquals("", output(cleared.start()))
    } finally {
      if (zone == null) Os.unsetenv("TZ") else Os.setenv("TZ", zone, true)
    }
  }

  /** As on a device, System.getenv sees what Os.setenv set. */
  @Test
  fun systemGetenvReadsTheSameEnvironment() {
    val key = track("APKSIM_OS_ENV_TEST_SYSTEM")
    assertNull(System.getenv(key))
    Os.setenv(key, "one", true)
    assertEquals("one", System.getenv(key))
    assertEquals("one", System.getenv()[key])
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

    // Values may contain '=' and UTF-8 text (including supplementary code points)
    Os.setenv(key, "a=b=café-\uD83D\uDE80", true)
    assertEquals("a=b=café-\uD83D\uDE80", Os.getenv(key))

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

    for (bad in listOf("", "A=B", "=")) {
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
  fun nativeAndJavaShareAppScopedEnvironment() {
    val preKey = track("APKSIM_OS_ENV_PRE_NATIVE")
    val javaKey = track("APKSIM_OS_ENV_FROM_JAVA")
    val nativeKey = track("APKSIM_OS_ENV_FROM_NATIVE")
    val putKey = track("APKSIM_OS_ENV_FROM_PUTENV")

    // Set a variable in Java before loading/calling the native fixture.
    Os.setenv(preKey, "before-load", true)
    assertEquals("before-load", EnvFixture.getenv(preKey))

    // Android defaults agree between Java Os and native getenv / environ.
    assertEquals("/system", EnvFixture.getenv("ANDROID_ROOT"))
    assertEquals("/data", EnvFixture.getenv("ANDROID_DATA"))
    assertEquals("/storage", EnvFixture.getenv("ANDROID_STORAGE"))
    val nativeEnv = EnvFixture.environ()
    assertTrue("missing ANDROID_ROOT in native environ", nativeEnv.contains("ANDROID_ROOT=/system"))
    assertTrue("missing ANDROID_DATA in native environ", nativeEnv.contains("ANDROID_DATA=/data"))
    assertTrue("missing ANDROID_STORAGE in native environ", nativeEnv.contains("ANDROID_STORAGE=/storage"))

    // Java setenv -> native getenv and environ
    Os.setenv(javaKey, "java-val", true)
    assertEquals("java-val", EnvFixture.getenv(javaKey))
    assertTrue(EnvFixture.environ().contains("$javaKey=java-val"))

    // Native setenv -> Java Os.getenv and Os.environ
    assertEquals(0, EnvFixture.setenv(nativeKey, "native-val", 1))
    assertEquals("native-val", Os.getenv(nativeKey))
    assertTrue(Os.environ().contains("$nativeKey=native-val"))

    // Native setenv with overwrite=0 preserves existing value
    assertEquals(0, EnvFixture.setenv(nativeKey, "ignored", 0))
    assertEquals("native-val", Os.getenv(nativeKey))

    // Native putenv -> Java Os.getenv
    assertEquals(0, EnvFixture.putenv("$putKey=put-val"))
    assertEquals("put-val", Os.getenv(putKey))
    assertTrue(Os.environ().contains("$putKey=put-val"))

    // Updating an Android default in Java is visible in native (and restored cleanly)
    try {
      Os.setenv("ANDROID_STORAGE", "/alt-storage", true)
      assertEquals("/alt-storage", EnvFixture.getenv("ANDROID_STORAGE"))
    } finally {
      Os.setenv("ANDROID_STORAGE", "/storage", true)
    }
    assertEquals("/storage", EnvFixture.getenv("ANDROID_STORAGE"))

    // Cross-side unsetenv
    assertEquals(0, EnvFixture.unsetenv(javaKey))
    assertNull(Os.getenv(javaKey))
    assertFalse(Os.environ().any { it.startsWith("$javaKey=") })

    Os.unsetenv(nativeKey)
    assertNull(EnvFixture.getenv(nativeKey))
    assertFalse(EnvFixture.environ().any { it.startsWith("$nativeKey=") })

    // Invalid names fail with EINVAL on the native side too
    assertEquals(-OsConstants.EINVAL, EnvFixture.setenv("", "x", 1))
    assertEquals(-OsConstants.EINVAL, EnvFixture.setenv("A=B", "x", 1))
    assertEquals(-OsConstants.EINVAL, EnvFixture.unsetenv("A=B"))
  }

  @Test
  fun concurrentReadAndWriteStayConsistent() {
    val keys = List(4) { track("APKSIM_OS_ENV_CONC_$it") }
    // Ensure native env store is attached before mixing Java and native threads.
    assertEquals("/system", EnvFixture.getenv("ANDROID_ROOT"))
    val failure = AtomicReference<Throwable>()
    val threads = keys.mapIndexed { idx, key ->
      thread {
        try {
          for (i in 0 until 200) {
            val value = "v-$idx-$i"
            if (idx % 2 == 0) {
              Os.setenv(key, value, true)
              assertEquals(value, EnvFixture.getenv(key))
              if (i % 10 == 0) assertTrue(Os.environ().contains("$key=$value"))
              Os.unsetenv(key)
              assertNull(EnvFixture.getenv(key))
            } else {
              assertEquals(0, EnvFixture.setenv(key, value, 1))
              assertEquals(value, Os.getenv(key))
              if (i % 10 == 0) assertTrue(Os.environ().contains("$key=$value"))
              assertEquals(0, EnvFixture.unsetenv(key))
              assertNull(Os.getenv(key))
            }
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
