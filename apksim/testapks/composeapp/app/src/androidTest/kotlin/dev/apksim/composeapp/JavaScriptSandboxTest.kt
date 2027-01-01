package dev.apksim.composeapp

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.res.AssetFileDescriptor
import android.os.Binder
import android.os.Build
import android.os.IBinder
import android.os.Parcel
import android.os.ParcelFileDescriptor
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.webkit.WebView
import androidx.javascriptengine.DataInputException
import androidx.javascriptengine.EvaluationFailedException
import androidx.javascriptengine.EvaluationResultSizeLimitExceededException
import androidx.javascriptengine.IsolateStartupParameters
import androidx.javascriptengine.IsolateTerminatedException
import androidx.javascriptengine.JavaScriptIsolate
import androidx.javascriptengine.JavaScriptSandbox
import androidx.javascriptengine.MemoryLimitExceededException
import androidx.javascriptengine.SandboxDeadException
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.google.common.util.concurrent.ListenableFuture
import java.io.File
import java.lang.invoke.MethodHandle
import java.lang.invoke.MethodHandles
import java.util.TimeZone
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CountDownLatch
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.ExecutionException
import java.util.concurrent.TimeUnit
import org.chromium.android_webview.js_sandbox.common.IJsSandboxIsolateCallback
import org.chromium.android_webview.js_sandbox.common.IJsSandboxIsolateSyncCallback
import org.chromium.android_webview.js_sandbox.common.IJsSandboxService
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/**
 * androidx.javascriptengine: scripts in the sandbox service of the WebView package (issue 1378). [connectsOrIsRefused] runs
 * everywhere. The rest needs an engine, which apksim has on a Mac only, and `-e jsengine true`
 * (scripts/jsengine-check.py); it is written to hold on a device too, but for what [simulated] guards.
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class JavaScriptSandboxTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val simulated = Build.FINGERPRINT == "robolectric"

  private fun needsAnEngine() =
    assumeTrue("no -e jsengine true", InstrumentationRegistry.getArguments().getString("jsengine") == "true")

  private fun <T> ListenableFuture<T>.value(): T = get(20, TimeUnit.SECONDS)

  private inline fun <reified E : Throwable> ListenableFuture<*>.fails(): E {
    val e = assertThrows(ExecutionException::class.java) { value() }
    assertTrue("${e.cause}", e.cause is E)
    return e.cause as E
  }

  private fun connect() = JavaScriptSandbox.createConnectedInstanceAsync(context).value()

  private fun JavaScriptIsolate.run(script: String): String = evaluateJavaScriptAsync(script).value()

  private fun workers() = Thread.getAllStackTraces().keys.filter { it.isAlive && it.name.startsWith("apksim-js-isolate-") }

  private fun noWorkers() {
    val end = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
    while (workers().isNotEmpty() && System.nanoTime() < end) Thread.sleep(10)
    assertEquals(emptyList<Thread>(), workers())
  }

  @Test fun connectsOrIsRefused() {
    assertTrue(JavaScriptSandbox.isSupported())
    val sandbox = try {
      connect()
    } catch (e: ExecutionException) {
      // Linux: no engine. The library is told at once, and its next try is refused in the same way.
      assertTrue("$e", simulated && e.message!!.contains("bindService() returned false"))
      assertTrue(assertThrows(ExecutionException::class.java) { connect() }.message!!.contains("bindService() returned false"))
      assertFalse("refused where there is an engine", InstrumentationRegistry.getArguments().getString("jsengine") == "true")
      return
    }
    sandbox.use { s -> s.createIsolate().use { assertEquals("42", it.run("String(6 * 7)")) } }
  }

  @Test fun offersWhatItDoes() {
    needsAnEngine()
    connect().use { s ->
      val all = listOf(
        JavaScriptSandbox.JS_FEATURE_ISOLATE_TERMINATION, JavaScriptSandbox.JS_FEATURE_PROMISE_RETURN,
        JavaScriptSandbox.JS_FEATURE_PROVIDE_CONSUME_ARRAY_BUFFER, JavaScriptSandbox.JS_FEATURE_WASM_COMPILATION,
        JavaScriptSandbox.JS_FEATURE_ISOLATE_MAX_HEAP_SIZE, JavaScriptSandbox.JS_FEATURE_EVALUATE_WITHOUT_TRANSACTION_LIMIT,
        JavaScriptSandbox.JS_FEATURE_CONSOLE_MESSAGING, JavaScriptSandbox.JS_FEATURE_EVALUATE_FROM_FD,
        JavaScriptSandbox.JS_FEATURE_MESSAGE_PORTS,
      )
      val expected = setOf(
        JavaScriptSandbox.JS_FEATURE_ISOLATE_TERMINATION, JavaScriptSandbox.JS_FEATURE_EVALUATE_WITHOUT_TRANSACTION_LIMIT,
        JavaScriptSandbox.JS_FEATURE_EVALUATE_FROM_FD,
      )
      val offered = all.filter { s.isFeatureSupported(it) }.toSet()
      if (simulated) assertEquals(expected, offered) else assertTrue("$offered", offered.containsAll(expected))
      // A heap limit is not among them: the isolate runs without it.
      s.createIsolate(IsolateStartupParameters().apply { maxHeapSizeBytes = 64L shl 20 }).use { assertEquals("1", it.run("'1'")) }
    }
  }

  @Test fun valuesAndErrors() {
    needsAnEngine()
    connect().use { s ->
      s.createIsolate().use { i ->
        assertEquals("grüße 世界 \uD83C\uDF0D", i.run("'grüße 世界 \\uD83C\\uDF0D'"))
        assertEquals("世界".repeat(3), i.run("'世界'.repeat(3)"))
        for (other in listOf("6 * 7", "true", "null", "undefined", "({a: 1})", "")) assertEquals(other, "", i.run(other))
        // More than a binder transaction or a pipe holds, there and back.
        val long = "x".repeat(3_000_000)
        assertEquals(long, i.run("'$long'"))
        assertEquals("" + TimeZone.getDefault().getOffset(0) / -60_000, i.run("String(new Date(0).getTimezoneOffset())"))

        val thrown = i.evaluateJavaScriptAsync("throw new Error('boom')").fails<EvaluationFailedException>()
        assertTrue(thrown.message, thrown.message!!.startsWith("Uncaught Error: boom"))
        val syntax = i.evaluateJavaScriptAsync("function (").fails<EvaluationFailedException>()
        assertTrue(syntax.message, syntax.message!!.startsWith("Uncaught SyntaxError: "))
        i.evaluateJavaScriptAsync("throw {toString() { throw 1 }}").fails<EvaluationFailedException>()
        assertEquals("after", i.run("'after'"))
      }
      s.createIsolate(IsolateStartupParameters().apply { maxEvaluationReturnSizeBytes = 100 }).use { i ->
        i.evaluateJavaScriptAsync("'x'.repeat(200000)").fails<EvaluationResultSizeLimitExceededException>()
        assertEquals("fits", i.run("'fits'"))
      }
    }
  }

  @Test fun isolatesAreApartAndKeepTheirState() {
    needsAnEngine()
    connect().use { s ->
      s.createIsolate().use { a ->
        s.createIsolate().use { b ->
          a.run("var secret = 'a'; Array.prototype.join = () => 'changed'")
          assertEquals("a", a.run("secret"))
          assertEquals("changed", a.run("[1, 2].join()"))
          assertEquals("undefined", b.run("typeof secret"))
          assertEquals("1,2", b.run("[1, 2].join()"))
          val order = (1..20).map { b.evaluateJavaScriptAsync("var n = (globalThis.n || 0) + 1; String(n)") }
          assertEquals((1..20).map { "$it" }, order.map { it.value() })
        }
      }
    }
  }

  /** The language and nothing else: no files, network, modules or programs. */
  @Test fun aScriptHasNothingButTheLanguage() {
    needsAnEngine()
    val names = listOf("fetch", "XMLHttpRequest", "WebSocket", "require", "process", "load", "read", "readFile", "print", "run",
      "importScripts", "Java", "java", "android", "document", "window", "setTimeout", "\$vm")
    connect().use { s ->
      s.createIsolate().use { i ->
        assertEquals("", i.run("[${names.joinToString { "'$it'" }}].filter(n => n in globalThis).join()"))
        i.run("var loaded = 'no'; import('file:///etc/hosts').then(() => loaded = 'yes', () => {})")
        assertEquals("no", i.run("loaded"))
      }
    }
  }

  @Test fun scriptsFromFiles() {
    needsAnEngine()
    val file = File(context.cacheDir, "sandbox.js").apply { writeText("ignored'slice'ignored") }
    fun open() = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    connect().use { s ->
      s.createIsolate().use { i ->
        // Closed as soon as the library has it, before the script is read.
        val slice = AssetFileDescriptor(open(), 7, 7).use { i.evaluateJavaScriptAsync(it) }
        assertEquals("slice", slice.value())
        AssetFileDescriptor(open(), 0, 1000).use { i.evaluateJavaScriptAsync(it) }.fails<DataInputException>()
        file.writeText("throw new Error('from a file')")
        val e = open().use { i.evaluateJavaScriptAsync(it) }.fails<EvaluationFailedException>()
        assertTrue(e.message, e.message!!.startsWith("Uncaught Error: from a file"))
        assertEquals("after", i.run("'after'"))
      }
    }
  }

  @Test fun slicesShareNoCursor() {
    needsAnEngine()
    val file = File(context.cacheDir, "slices.js").apply { writeText("'first''second'") }
    connect().use { s ->
      s.createIsolate().use { a ->
        s.createIsolate().use { b ->
          AssetFileDescriptor(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY), 0, 7).use { first ->
            repeat(2) { assertEquals("first", a.evaluateJavaScriptAsync(first).value()) }
            AssetFileDescriptor(first.parcelFileDescriptor.dup(), 7, 8).use { second ->
              val results = (1..10).map { a.evaluateJavaScriptAsync(first) to b.evaluateJavaScriptAsync(second) }
              for ((left, right) in results) {
                assertEquals("first", left.value())
                assertEquals("second", right.value())
              }
            }
            assertEquals(0L, Os.lseek(first.fileDescriptor, 0, OsConstants.SEEK_CUR))
          }
        }
      }
    }
  }

  @Test fun concurrentSubmissionsOfOneDescriptor() {
    needsAnEngine()
    val file = File(context.cacheDir, "concurrent.js").apply { writeText("'both'") }
    val first = CountDownLatch(1)
    val written = CyclicBarrier(2)
    // Keep both calls between writeToParcel and transact at once, as two caller threads can be.
    val script = object : AssetFileDescriptor(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY), 0, 6) {
      override fun writeToParcel(out: Parcel, flags: Int) {
        super.writeToParcel(out, flags)
        first.countDown()
        written.await(5, TimeUnit.SECONDS)
      }
    }
    script.use {
      connect().use { s ->
        val calls = List(2) {
          if (it == 1) assertTrue(first.await(5, TimeUnit.SECONDS))
          val isolate = s.createIsolate()
          CompletableFuture.supplyAsync { isolate.evaluateJavaScriptAsync(script) }
        }
        for (call in calls) assertEquals("both", call.get(10, TimeUnit.SECONDS).value())
      }
    }
  }

  @Test fun concurrentSubmissionsAfterUnparceling() {
    needsAnEngine()
    val file = File(context.cacheDir, "unopened.js").apply { writeText("'shared'") }
    connect().use { s ->
      val isolates = List(2) { s.createIsolate() }
      val start = CyclicBarrier(2)
      repeat(40) {
        val parcel = Parcel.obtain()
        ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { it.writeToParcel(parcel, 0) }
        parcel.setDataPosition(0)
        val pfd = ParcelFileDescriptor.CREATOR.createFromParcel(parcel)
        parcel.recycle()
        pfd.use {
          val calls = isolates.map { isolate ->
            CompletableFuture.supplyAsync {
              start.await(5, TimeUnit.SECONDS)
              isolate.evaluateJavaScriptAsync(pfd)
            }
          }
          for (call in calls) assertEquals("shared", call.get(10, TimeUnit.SECONDS).value())
        }
      }
    }
  }

  @Test fun noResultPipeEndsTheSandbox() {
    needsAnEngine()
    assumeTrue("apksim's pipe implementation", simulated)
    val before = boundConnections().toList()
    guestConnect().use { s ->
      val i = s.createIsolate()
      assertEquals("ready", i.run("'ready'"))
      val other = s.createIsolate().evaluateJavaScriptAsync("while (true) {}")
      // Give just this test's pipe() EMFILE without filling the process's descriptor table. Input is a file.
      val libc = Class.forName("dev.apksim.Libc", true, WebView::class.java.classLoader)
      @Suppress("UNCHECKED_CAST")
      val functions = libc.getDeclaredField("FUNCTIONS").apply { isAccessible = true }.get(null) as MutableMap<String, MethodHandle>
      val fail = MethodHandles.throwException(Long::class.javaPrimitiveType, ErrnoException::class.java)
        .bindTo(ErrnoException("pipe", OsConstants.EMFILE))
      val file = File(context.cacheDir, "result.js").apply { writeText("'answer'") }
      ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { input ->
        val pipe = functions.getValue("pipe")
        functions["pipe"] = MethodHandles.dropArguments(fail, 0, Array<Any>::class.java)
        try {
          i.evaluateJavaScriptAsync(input).fails<SandboxDeadException>()
          other.fails<SandboxDeadException>()
        } finally {
          functions["pipe"] = pipe
        }
      }
      // AndroidX has unbound after service death but the guest never called close().
      assertEquals(before, boundConnections())
      ipc.getMethod("teardown", String::class.java).invoke(null, guest)
      guestConnect().use { again -> assertEquals("revived", again.createIsolate().run("'revived'")) }
    }
    noWorkers()
  }

  private val wasmLoop = "const b = new Uint8Array([0,97,115,109,1,0,0,0,1,4,1,96,0,0,3,2,1,0,7,5,1,1,102,0,0,10,9,1,7,0,3,64,12,0," +
    "11,11]); new WebAssembly.Instance(new WebAssembly.Module(b)).exports.f()"

  /** Closing an isolate ends its script wherever it is, answers what waited, and leaves the others alone. */
  @Test fun closingStopsRunawayScripts() {
    needsAnEngine()
    val runaways = listOf(
      "while (true) {}",
      "while (true) try { while (true); } catch (e) {} finally {}",
      "(function f() { Promise.resolve().then(f) })()",
      "/(a+)+$/.test('a'.repeat(70) + 'b')",
      "throw {toString() { while (true); }}",
      wasmLoop,
    )
    connect().use { s ->
      s.createIsolate().use { other ->
        for (script in runaways) {
          val i = s.createIsolate()
          val running = i.evaluateJavaScriptAsync(script)
          val waiting = i.evaluateJavaScriptAsync("'never'")
          Thread.sleep(200)
          assertFalse(script, running.isDone)
          assertEquals("not held up", other.run("'not held up'"))
          i.close()
          running.fails<IsolateTerminatedException>()
          waiting.fails<IsolateTerminatedException>()
          assertThrows(IllegalStateException::class.java) { i.evaluateJavaScriptAsync("''") }
        }
        if (simulated) {
          val end = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
          while (workers().size > 1 && System.nanoTime() < end) Thread.sleep(10)
          assertEquals(1, workers().size)
        }
        assertEquals("still here", other.run("'still here'"))
      }
    }
    if (simulated) noWorkers()
  }

  @Test fun closingTheSandboxAnswersEverything() {
    needsAnEngine()
    val s = connect()
    val waiting = (1..3).map { s.createIsolate() }.flatMap { i ->
      listOf(i.evaluateJavaScriptAsync("while (true) {}"), i.evaluateJavaScriptAsync("'never'"))
    }
    Thread.sleep(100)
    s.close()
    for (f in waiting) f.fails<SandboxDeadException>()
    assertThrows(IllegalStateException::class.java) { s.createIsolate() }
    if (simulated) noWorkers()
    connect().use { again -> again.createIsolate().use { assertEquals("again", it.run("'again'")) } }
  }

  @Test fun tooMuchMemoryEndsTheSandboxAndNotTheApp() {
    needsAnEngine()
    assumeTrue("apksim limits each engine process", simulated)
    val s = connect()
    val other = s.createIsolate().evaluateJavaScriptAsync("while (true) {}")
    val i = s.createIsolate()
    val hungry = i.evaluateJavaScriptAsync("const a = []; while (true) a.push(new Uint8Array(1e6).fill(1))")
    val waiting = i.evaluateJavaScriptAsync("'never'")
    hungry.fails<MemoryLimitExceededException>()
    assertTrue(assertThrows(ExecutionException::class.java) { waiting.value() }.cause
      .let { it is MemoryLimitExceededException || it is SandboxDeadException })
    other.fails<SandboxDeadException>()
    s.createIsolate().evaluateJavaScriptAsync("''").fails<SandboxDeadException>()
    s.close()
    if (simulated) noWorkers()
    connect().use { again -> again.createIsolate().use { assertEquals("again", it.run("'again'")) } }
  }

  /** Kill only the engine started for this isolate. Beam forbids the signal, so close must work by pipe alone. */
  @Test fun aDeadEngineAnswersEverything() {
    needsAnEngine()
    assumeTrue("apksim's own processes", simulated)
    val beam = InstrumentationRegistry.getArguments().getString("beam") == "true"
    val type = Class.forName("java.lang.ProcessHandle")
    val current = type.getMethod("current").invoke(null)
    fun engines(): List<Any> {
      val info = Class.forName("java.lang.ProcessHandle\$Info").getMethod("command")
      val children = type.getMethod("children").invoke(current) as java.util.stream.Stream<*>
      return children.use { stream -> stream.toArray().filterNotNull().filter { p ->
        info.invoke(type.getMethod("info").invoke(p)).toString().endsWith("/apksim-jsengine]")
      } }
    }
    for (idle in listOf(false, true)) {
      connect().use { s ->
        val before = engines()
        val a = s.createIsolate()
        assertEquals("ready", a.run("'ready'"))
        val engine = (engines() - before.toSet()).single()
        val b = s.createIsolate()
        assertEquals("ready", b.run("'ready'"))
        val pending = listOfNotNull(
          if (idle) null else a.evaluateJavaScriptAsync("while (true) {}"),
          b.evaluateJavaScriptAsync("while (true) {}"), b.evaluateJavaScriptAsync("'never'"),
        )
        assertEquals(!beam, type.getMethod("destroyForcibly").invoke(engine))
        if (beam) s.close()
        for (f in pending) f.fails<SandboxDeadException>()
        if (!beam) s.createIsolate().evaluateJavaScriptAsync("''").fails<SandboxDeadException>()
      }
      noWorkers()
    }
    connect().use { again -> again.createIsolate().use { assertEquals("again", it.run("'again'")) } }
  }

  @Test fun closeWhileWaitingForInput() {
    needsAnEngine()
    val pipe = ParcelFileDescriptor.createPipe()
    pipe[1].use {
      connect().use { s ->
        val i = s.createIsolate()
        val reading = pipe[0].use { i.evaluateJavaScriptAsync(it) }
        Thread.sleep(100)
        assertFalse(reading.isDone)
        i.close()
        reading.fails<IsolateTerminatedException>()
        if (simulated) noWorkers()
      }
    }
  }

  private fun bindSandbox(disconnected: CompletableFuture<Unit>? = null): CompletableFuture<IBinder> {
    val bound = CompletableFuture<IBinder>()
    val connection = object : ServiceConnection {
      override fun onServiceConnected(name: ComponentName, service: IBinder) { bound.complete(service) }
      override fun onServiceDisconnected(name: ComponentName) { disconnected?.complete(Unit) }
    }
    val intent = Intent().setClassName(WebView.getCurrentWebViewPackage()!!.packageName,
      "org.chromium.android_webview.js_sandbox.service.JsSandboxService0")
    assertTrue(context.bindService(intent, connection, Context.BIND_AUTO_CREATE or Context.BIND_EXTERNAL_SERVICE))
    return bound
  }

  @Test fun rejectedResultReleasesThePipe() {
    needsAnEngine()
    assumeTrue("apksim's worker threads", simulated)
    val disconnected = CompletableFuture<Unit>()
    val bound = bindSandbox(disconnected)
    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
    val service = IJsSandboxService.Stub.asInterface(bound.get(10, TimeUnit.SECONDS))
    val reject = object : Binder() {
      override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int) = false
    }
    val file = File(context.cacheDir, "rejected.js").apply { writeText("'x'.repeat(3000000)") }
    AssetFileDescriptor(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY), 0, file.length()).use {
      service.createIsolate().evaluateJavascriptWithFd(it, IJsSandboxIsolateSyncCallback.Stub.asInterface(reject))
    }
    noWorkers()
    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
    disconnected.get(5, TimeUnit.SECONDS)
    val writers = Thread.getAllStackTraces().keys.filter { it.name == "apksim-js-result" }
    for (writer in writers) writer.join(2000)
    assertFalse(writers.any { it.isAlive })
  }

  private fun boundConnections(): List<*> {
    val loader = WebView::class.java.classLoader
    val shadow = Class.forName("org.robolectric.shadow.api.Shadow", true, loader)
      .getMethod("extract", Any::class.java).invoke(null, context.applicationContext)
    return shadow.javaClass.getMethod("getBoundServiceConnections").invoke(shadow) as List<*>
  }

  private val ipc get() = Class.forName("dev.apksim.DesktopIpc", true, WebView::class.java.classLoader)
  private val guest = "dev.apksim.guest"
  private fun guestConnect(): JavaScriptSandbox {
    lateinit var future: ListenableFuture<JavaScriptSandbox>
    ipc.getMethod("withPackage", String::class.java, Runnable::class.java)
      .invoke(null, guest, Runnable { future = JavaScriptSandbox.createConnectedInstanceAsync(context) })
    return future.value()
  }

  @Test fun desktopRevivalCanReconnect() {
    needsAnEngine()
    assumeTrue("apksim's desktop", simulated)
    val before = boundConnections().toList()
    guestConnect().use { old ->
      val isolate = old.createIsolate()
      assertEquals("ready", isolate.run("'ready'"))
      val pending = isolate.evaluateJavaScriptAsync("while (true) {}")
      ipc.getMethod("teardown", String::class.java).invoke(null, guest)
      guestConnect().use { again -> assertEquals("again", again.createIsolate().run("'again'")) }
      pending.fails<SandboxDeadException>()
      assertEquals(before, boundConnections())
    }
    noWorkers()
  }

  @Test fun desktopTeardownEndsOnlyTheOwnersScripts() {
    needsAnEngine()
    assumeTrue("apksim's desktop", simulated)
    connect().use { s ->
      s.createIsolate().use { survivor ->
        assertEquals("ready", survivor.run("'ready'"))
        val survivorThread = workers().single()
        val before = boundConnections().toList()
        lateinit var bound: CompletableFuture<IBinder>
        ipc.getMethod("withPackage", String::class.java, Runnable::class.java)
          .invoke(null, guest, Runnable { bound = bindSandbox() })
        InstrumentationRegistry.getInstrumentation().waitForIdleSync()
        val service = IJsSandboxService.Stub.asInterface(bound.get(10, TimeUnit.SECONDS))
        val isolate = service.createIsolate()
        val ready = CompletableFuture<String>()
        val callback = object : IJsSandboxIsolateCallback.Stub() {
          override fun reportResult(result: String) { ready.complete(result) }
          override fun reportError(type: Int, error: String) { ready.completeExceptionally(AssertionError(error)) }
          override fun getInterfaceVersion() = 1
        }
        isolate.evaluateJavascript("'running'", callback)
        assertEquals("running", ready.get(10, TimeUnit.SECONDS))
        isolate.evaluateJavascript("while (true) {}", callback)
        val worker = workers().single { it !== survivorThread }
        ipc.getMethod("teardown", String::class.java).invoke(null, guest)
        worker.join(5000)
        assertFalse(worker.isAlive)
        assertEquals(before, boundConnections())
        assertEquals("still here", survivor.run("'still here'"))
      }
    }
    noWorkers()
  }

  /** Bound without the library, whose own state would outlive the test: a script left running ends with its test. */
  @Test fun zLeft1Running() {
    needsAnEngine()
    assumeTrue("the reset between apksim's tests", simulated)
    val bound = bindSandbox()
    InstrumentationRegistry.getInstrumentation().waitForIdleSync()
    val service = IJsSandboxService.Stub.asInterface(bound.get(10, TimeUnit.SECONDS))
    // Its callback throws: the isolate goes on.
    val called = CompletableFuture<String>()
    val isolate = service.createIsolate()
    isolate.evaluateJavascript("'first'", object : IJsSandboxIsolateCallback.Stub() {
      override fun reportResult(result: String) { called.complete(result); throw IllegalStateException("the app's") }
      override fun reportError(type: Int, error: String) = Unit
      override fun getInterfaceVersion() = 1
    })
    assertEquals("first", called.get(10, TimeUnit.SECONDS))
    isolate.evaluateJavascript("while (true) {}", object : IJsSandboxIsolateCallback.Stub() {
      override fun reportResult(result: String) = Unit
      override fun reportError(type: Int, error: String) = Unit
      override fun getInterfaceVersion() = 1
    })
    assertEquals(1, workers().size)
  }

  @Test fun zLeft2IsGone() {
    needsAnEngine()
    assumeTrue("the reset between apksim's tests", simulated)
    assertEquals(emptyList<Thread>(), workers())
  }
}
