package dev.apksim.composeapp

import android.content.Context
import android.database.MatrixCursor
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.TreeSet
import java.util.concurrent.Callable
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CompletionException
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.ForkJoinPool
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.function.Consumer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith

/** An exception keeps its type on its way through Java code that called the app's, whoever threw it. */
@RunWith(AndroidJUnit4::class)
class CallbackExceptionsTest {
  /** Uri.getQueryParameter throws an UnsupportedOperationException for such an address (Android 16's Uri.java). */
  private fun refused(): Int = if (Uri.parse("mailto:a@b").getQueryParameter("k") == null) 0 else 1

  private fun refusal(call: () -> Unit) =
    assertEquals("This isn't a hierarchical URI.", assertThrows(UnsupportedOperationException::class.java) { call() }.message)

  @Test
  fun aPlatformMethodsExceptionComesOutOfForEach() = refusal { java.util.List.of(1).forEach(Consumer { refused() }) }

  @Test
  fun aPlatformMethodsExceptionComesOutOfAComparator() = refusal { TreeSet<Int> { _, _ -> refused() }.add(1) }

  @Test
  fun aPlatformMethodsExceptionComesOutOfAStream() = refusal { java.util.List.of(1).stream().mapToInt { refused() }.sum() }

  @Test
  fun aPlatformMethodsExceptionComesOutOfAnExecutor() {
    val pool = Executors.newSingleThreadExecutor()
    try {
      val thrown = assertThrows(ExecutionException::class.java) { pool.submit(Callable { refused() }).get() }
      refusal { throw thrown.cause!! }
    } finally { pool.shutdown() }
  }

  @Test
  fun aPlatformMethodsExceptionComesOutOfAFuture() {
    val future = CompletableFuture.supplyAsync { refused() }
    val thrown = assertThrows(CompletionException::class.java) { future.join() }
    refusal { throw thrown.cause!! }
    assertEquals("UnsupportedOperationException", future.handle { _, t -> (t.cause ?: t).javaClass.simpleName }.join())
  }

  /** The thread's handler hears of it, as of any other exception. */
  @Test
  fun aPlatformMethodsExceptionEndsAThread() {
    val seen = LinkedBlockingQueue<Throwable>()
    val own = Thread { java.util.List.of(1).forEach(Consumer { refused() }) }
    own.setUncaughtExceptionHandler { _, t -> seen += t }
    own.start()
    refusal { throw seen.poll(10, TimeUnit.SECONDS)!! }
    val pool = ForkJoinPool(1, ForkJoinPool.defaultForkJoinWorkerThreadFactory, { _, t -> seen += t }, true)
    try {
      pool.execute(Runnable { refused() })
      refusal { throw seen.poll(10, TimeUnit.SECONDS)!! }
    } finally { pool.shutdown() }
  }

  /** The platform reads the app's list, which throws (Android 16's AbstractCursor.java). */
  @Test
  fun anAppsExceptionComesOutOfAPlatformMethodInForEach() {
    val own = object : AbstractList<Uri>() {
      override val size = 1
      override fun get(index: Int): Uri = throw UnsupportedOperationException("This isn't a hierarchical URI.")
    }
    val resolver = ApplicationProvider.getApplicationContext<Context>().contentResolver
    refusal { java.util.List.of(1).forEach(Consumer { MatrixCursor(arrayOf("a")).setNotificationUris(resolver, own) }) }
  }

  private class OwnException(message: String) : RuntimeException(message)

  /** The same, caught right around the platform call rather than around a JDK callback. */
  @Test
  fun anAppsExceptionComesOutOfAPlatformMethod() {
    val resolver = ApplicationProvider.getApplicationContext<Context>().contentResolver
    val cursor = MatrixCursor(arrayOf("a"))
    for (thrown in listOf(
      UnsupportedOperationException("This isn't a hierarchical URI."),
      AssertionError("own"),
      InternalError("own"),
      OwnException("own"),
    )) {
      val own = object : AbstractList<Uri>() {
        override val size = 1
        override fun get(index: Int): Uri = throw thrown
      }
      // Run twice to cover both initial dispatch and the cached PlatformCall path.
      repeat(2) {
        assertSame(thrown, assertThrows(thrown.javaClass) { cursor.setNotificationUris(resolver, own) })
      }
    }
  }

  @Test
  fun anAppsErrorComesOutOfForEach() {
    for (error in listOf(InternalError("own"), AssertionError("own"), UnsupportedOperationException("own")))
      assertSame(error, assertThrows(error.javaClass) { java.util.List.of(1).forEach(Consumer { throw error }) })
  }
}
