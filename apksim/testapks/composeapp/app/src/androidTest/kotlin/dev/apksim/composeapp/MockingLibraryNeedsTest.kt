package dev.apksim.composeapp

import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.mockk.every
import io.mockk.mockk
import io.mockk.mockkConstructor
import io.mockk.spyk
import io.mockk.unmockkAll
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermission
import java.nio.file.attribute.PosixFilePermissions
import java.util.zip.ZipFile

/** What MockK, Mockito, Dexmaker and Byte Buddy ask of the platform, each by itself. */
@RunWith(AndroidJUnit4::class)
class MockingLibraryNeedsTest {
  @After
  fun unmock() = unmockkAll()

  @Test
  fun theTestApksJavaResourcesAreTheAppLoaders() {
    val name = "mockito-extensions/org.mockito.plugins.MockMaker"
    val url = javaClass.classLoader!!.getResource(name)
    assertNotNull(url)
    val text = url!!.openStream().use { it.readBytes() }
    assertTrue(text.isNotEmpty())
    assertArrayEquals(text, javaClass.classLoader!!.getResourceAsStream(name)!!.use { it.readBytes() })
    ZipFile(InstrumentationRegistry.getInstrumentation().context.packageCodePath).use { zip ->
      assertNotNull(zip.getEntry("AndroidManifest.xml"))
    }
  }

  @Test
  fun aRegistryIsFoundByReflection() {
    val registry = Class.forName("androidx.test.platform.app.InstrumentationRegistry")
    assertSame(InstrumentationRegistry.getInstrumentation(), registry.getMethod("getInstrumentation").invoke(null))
  }

  @Test
  fun aFileIsMadeReadOnlyByItsPermissions() {
    val file = Files.createTempFile("permissions", ".txt")
    Files.setPosixFilePermissions(file, setOf(PosixFilePermission.OWNER_READ))
    assertEquals("r--------", PosixFilePermissions.toString(Files.getPosixFilePermissions(file)))
    Files.setPosixFilePermissions(file, PosixFilePermissions.fromString("rw-r-----"))
    assertEquals("rw-r-----", PosixFilePermissions.toString(Files.getPosixFilePermissions(file)))
    assertTrue(file.toFile().canWrite())
    Files.delete(file)
  }

  private fun caller(): Class<*> = StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE).callerClass

  @Test
  fun theStackIsWalked() {
    assumeTrue("StackWalker is from API 34", Build.VERSION.SDK_INT >= 34)
    val names = StackWalker.getInstance().walk { frames -> frames.limit(2).map { it.methodName }.toArray() }
    assertEquals("theStackIsWalked", names[0])
    assertEquals(javaClass, caller())
    val without = runCatching { StackWalker.getInstance().callerClass }
    assertTrue(without.exceptionOrNull() is UnsupportedOperationException)
  }

  @Test
  fun theBootClassLoaderIsNotNull() {
    assumeTrue("the JVM says null", Build.FINGERPRINT != "robolectric")
    val boot = String::class.java.classLoader
    assertNotNull(boot)
    assertSame(boot, android.content.Context::class.java.classLoader)
    assertSame(String::class.java, boot!!.loadClass("java.lang.String"))
  }

  class Counter { fun next(): Int = 1 }
  private fun sum(counter: Counter, times: Int): Int { var sum = 0; repeat(times) { sum += counter.next() }; return sum }

  // Many registers and few arguments: what calls it is compiled as well, and goes on to its interpreted code after the mock.
  private fun wide(counter: Counter, a: Long, b: Long): Long {
    val c = a * 3; val d = b * 5; val e = c + d; val f = e xor a; val g = f - b
    var all = 0L
    for (i in 0 until 3) all += counter.next() + ((c + d + e + f + g) and 0)
    return all
  }
  private fun calls(counter: Counter, times: Int): Long { var sum = 0L; for (i in 0 until times) sum += wide(counter, i.toLong(), 2L); return sum }

  @Test
  fun aCompiledCallerReachesAMethodWhoseCallsAreMocked() {
    repeat(50) { calls(Counter(), 100); Thread.sleep(2) } // the method is compiled before what calls it is
    assertEquals(300_000, calls(Counter(), 100_000))
    val mock = mockk<Counter>()
    every { mock.next() } returns 5
    assertEquals(15_000, calls(mock, 1_000))
    assertEquals(30_000, calls(Counter(), 10_000))
    unmockkAll()
  }

  class Pair { fun one(): Int = 1; fun twice(): Int = one() + one() }

  private fun twice(pair: Pair, times: Int): Int { var sum = 0; repeat(times) { sum += pair.twice() }; return sum }

  /** Both are mocked at once, and the one had been compiled into the other. No other test may mock this class. */
  @Test
  fun aHotMethodOfAMockedClassCallsAnotherOfIt() {
    repeat(20) { assertEquals(40_000, twice(Pair(), 20_000)); Thread.sleep(5) }
    val spy = spyk(Pair())
    every { spy.one() } returns 5
    assertEquals(10, spy.twice())
    unmockkAll()
    assertEquals(2, Pair().twice())
  }

  /** The method has been compiled into its caller by then, on both engines and on a device. */
  @Test
  fun aHotMethodIsMockedAndThenItselfAgain() {
    assertEquals(200_000, sum(Counter(), 200_000))
    val mock = mockk<Counter>()
    every { mock.next() } returns 5
    assertEquals(50, sum(mock, 10))
    assertEquals(10, sum(Counter(), 10))
    val spy = spyk(Counter())
    assertEquals(1, spy.next())
    every { spy.next() } returns 7
    assertEquals(7, spy.next())
    unmockkAll()
    assertEquals(10, sum(Counter(), 10))
  }

  @Test
  fun aPlatformConstructorIsMocked() {
    mockkConstructor(android.os.Bundle::class)
    every { anyConstructed<android.os.Bundle>().getString("k") } returns "mocked"
    assertEquals("mocked", android.os.Bundle().getString("k"))
    unmockkAll()
    assertEquals(null, android.os.Bundle().getString("k"))
  }

  @Test
  fun aHotPlatformMethodIsMocked() {
    val real = android.graphics.Rect(0, 0, 3, 4)
    var sum = 0
    repeat(100_000) { sum += real.width() }
    assertEquals(300_000, sum)
    val rect = mockk<android.graphics.Rect>()
    every { rect.width() } returns 9
    repeat(3) { i -> assertEquals(if (i == 1) 9 else 3, (if (i == 1) rect else real).width()) }
  }
}
