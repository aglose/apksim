package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.concurrent.CountDownLatch
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith

/** What an app reads from a trace that it set itself (Android 16's libcore Throwable.java). */
@RunWith(AndroidJUnit4::class)
class StackTracesTest {
  private val set = listOf("dev.apksim.art.Made", "java.lang.invoke.Made", "jdk.internal.reflect.Made", "a.Made")
    .map { StackTraceElement(it, "<init>", "Made.java", 7) }

  private class Refilled : Exception() {
    override fun fillInStackTrace(): Throwable = super.fillInStackTrace()
  }

  /** As coroutines make a CancellationException. */
  private class Bare : Exception() {
    override fun fillInStackTrace(): Throwable = also { it.stackTrace = emptyArray() }
  }

  /** One that the app made, one that an instruction made, and one of the platform's own classes. */
  private fun exceptions() = listOf(IllegalStateException("own"), assertThrows(ArithmeticException::class.java) { 1 / "0".toInt() },
    android.os.RemoteException("platform"))

  private fun names(e: Throwable) = e.stackTrace.map { it.className.substringAfterLast('.') + "." + it.methodName }

  /** Kotlin cuts its own frames off an exception of its own and sets the rest again. */
  @Test
  fun anExceptionOfKotlinsShowsTheApp() {
    val none: String? = System.getProperty("there is none")
    val thrown = try { none!!; throw AssertionError("not null") } catch (e: NullPointerException) { e }
    assertEquals("StackTracesTest.anExceptionOfKotlinsShowsTheApp", names(thrown)[0])
  }

  @Test
  fun aTraceThatIsSetIsKept() {
    for (e in exceptions()) {
      e.stackTrace = set.toTypedArray()
      assertEquals(set, e.stackTrace.toList())
      assertEquals(listOf("$e") + set.map { "\tat $it" }, e.stackTraceToString().trim().lines())
    }
  }

  @Test
  fun aTraceThatCannotBeSetIsAsItWas() {
    for (e in exceptions()) {
      val before = names(e)
      @Suppress("UNCHECKED_CAST")
      assertThrows(NullPointerException::class.java) { e.stackTrace = arrayOfNulls<StackTraceElement>(1) as Array<StackTraceElement> }
      assertEquals(before, names(e))
    }
  }

  /** ART leaves out the frames of the exception itself (Android 16's runtime/thread.cc, FetchStackTraceVisitor). */
  @Test
  fun anExceptionMayFillInItsTraceItself() {
    val e = Refilled()
    assertEquals("StackTracesTest.anExceptionMayFillInItsTraceItself", names(e)[0])
    assertEquals(names(Exception()), names(e))
    e.fillInStackTrace()
    assertEquals(names(Exception()), names(e))
    assertEquals(emptyList<String>(), names(Bare()))
  }

  /** Object is a superclass of every exception, but Thread.join waits with its method (Android 16's Thread.java). */
  @Test
  fun anInterruptedJoinShowsTheWait() {
    val done = CountDownLatch(1)
    val other = Thread { done.await() }
    other.start()
    Thread.currentThread().interrupt()
    val thrown = assertThrows(InterruptedException::class.java) { other.join() }
    done.countDown()
    assertEquals("Object.wait", names(thrown)[0].take(11)) // wait0 on some JDKs
    assertEquals("Thread.join", names(thrown).first { !it.startsWith("Object.") })
  }

  @Test
  fun aTraceThatIsFilledInAgainIsOfThisCall() {
    for (e in exceptions()) {
      e.fillInStackTrace()
      assertEquals("StackTracesTest.aTraceThatIsFilledInAgainIsOfThisCall", names(e)[0])
      e.stackTrace = set.toTypedArray()
      e.fillInStackTrace()
      assertEquals("StackTracesTest.aTraceThatIsFilledInAgainIsOfThisCall", names(e)[0])
    }
  }
}
