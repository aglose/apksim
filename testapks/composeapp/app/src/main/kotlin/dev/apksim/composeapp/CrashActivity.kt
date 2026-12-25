package dev.apksim.composeapp

import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * apksim://crash?kind=KIND: an uncaught exception 300 ms after the screen opens, as an app's bug would throw one
 * (issue 104). On a device each of these logs `FATAL EXCEPTION: <thread>` and ends the process, unless the app has its
 * own handler:
 * - `coroutine`: thrown in a ViewModel's viewModelScope.launch (Dispatchers.Main), which kotlinx.coroutines hands to the
 *   thread's uncaught-exception handler.
 * - `post`: thrown from a Runnable posted to the main thread's Handler (it leaves Looper.loop).
 * - `worker`: thrown on a thread of the app's own ("crash-worker").
 * - `bare`: thrown on a thread of the app's own ("crash-bare"), an exception made without a stack trace, so nothing in
 *   it says the app's code ran.
 * - `resume`: thrown from onResume after the first (a `restart` or `recreate` resumes it again).
 * - `config`: thrown from onConfigurationChanged (the activity handles configuration changes itself, so `rotate`
 *   or `appearance dark` reach it; `recreate` recreates it whatever it handles).
 * - `destroy`: thrown from onDestroy (`restart` or `process-death` destroys it).
 * - `handled`: the app installs a default handler of its own that does not pass the exception on, then crashes as
 *   `coroutine`: the app keeps running and the screen says what its handler got.
 * - `chained`: the app installs a handler that records the crash and passes it on to the one before it, as crash
 *   reporters do, then crashes as `coroutine`: the process ends as without it.
 * - `library`: catches the error of a library that does not load (with `--skip-library loaderfixture`), then crashes
 *   with a guess at the reason, as loader helpers do; `library-unrelated` crashes over something else after it, and
 *   `library-native` calls a native method that library has, `library-other` loads one that no APK has,
 *   `library-framework` ends as over a framework method without a body, and `library-first` tries another library
 *   before it crashes as `library`. `library-unasked` crashes naming it without having tried
 *   to load it, as SoLoader does when it finds no such file.
 * - `memory`: thrown on a thread of the app's own ("crash-memory") with the heap full, until its handler returns.
 */
class CrashActivity : androidx.activity.ComponentActivity() {
  class CrashModel : ViewModel() {
    var armed = false

    fun crashSoon(divisor: Int) {
      if (armed) return
      armed = true
      viewModelScope.launch {
        delay(300)
        Log.i(TAG, "crash: throwing in viewModelScope")
        Log.i(TAG, "never: ${10 / divisor}")
      }
    }
  }

  private external fun bodyless()

  private val model: CrashModel by viewModels()
  private var status by mutableStateOf("")

  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    status = "crash: $kind armed"
    val handler = Handler(Looper.getMainLooper())
    when (kind) {
      "coroutine" -> model.crashSoon(intent.data?.getQueryParameter("divisor")?.toInt() ?: 0)
      "post" -> handler.postDelayed({ throw IllegalStateException("thrown from a posted Runnable") }, 300)
      "worker" -> handler.postDelayed({
        Thread({ throw IllegalStateException("thrown on a worker thread") }, "crash-worker").start()
      }, 300)
      "bare" -> handler.postDelayed({ Thread({ throw Bare() }, "crash-bare").start() }, 300)
      "memory" -> handler.postDelayed({
        Thread({ throw FullHeap() }, "crash-memory").apply { start() }.join()  // the main thread needs no memory meanwhile
      }, 300)
      "handled" -> {
        Thread.setDefaultUncaughtExceptionHandler { t, e ->
          Log.e(TAG, "crash: app handler got ${e.javaClass.name} on ${t.name}")
          handler.post { status = "crash: handled by the app (${e.javaClass.simpleName} on ${t.name})" }
        }
        model.crashSoon(0)
      }
      "chained" -> {
        val before = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { t, e ->
          Log.e(TAG, "crash: reporter recorded ${e.javaClass.name} on ${t.name}, passing it on")
          before?.uncaughtException(t, e)
        }
        model.crashSoon(0)
      }
      "library-unasked" -> handler.postDelayed({
        throw UnsatisfiedLinkError("couldn't find DSO to load: libloaderfixture.so")
      }, 300)
      "library", "library-unrelated", "library-native", "library-other", "library-framework", "library-first" -> handler.postDelayed({
        try {
          System.loadLibrary("loaderfixture")
        } catch (e: UnsatisfiedLinkError) {
          Log.w(TAG, "crash: ${e.message}")
        }
        if (kind == "library-native") bodyless()
        if (kind == "library-other") System.loadLibrary("nosuchfixture")
        if (kind == "library-framework") throw UnsatisfiedLinkError("'int android.graphics.Fixture.nativeNone(long)'")
        if (kind == "library-first") {
          try {
            System.loadLibrary("bitmapfixture")
          } catch (e: UnsatisfiedLinkError) {
            Log.w(TAG, "crash: ${e.message}")
          }
        }
        throw IllegalStateException(if (kind == "library" || kind == "library-first") "Could not find 'libloaderfixture.so'. Looked for: [armeabi-v7a]" else "something else")
      }, 300)
      "resume", "config", "destroy" -> {}
      else -> status = "crash: unknown kind $kind"
    }
    setContent {
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.fillMaxSize().padding(24.dp)) {
            Text("Crash", style = MaterialTheme.typography.titleLarge)
            Text(status, Modifier.padding(top = 12.dp))
          }
        }
      }
    }
  }

  // `--activity .CrashActivity --jvm -Ddev.apksim.testapp.crash_kind=KIND` for a launch of its own.
  private val kind: String
    get() = intent.data?.getQueryParameter("kind") ?: System.getProperty("dev.apksim.testapp.crash_kind") ?: "coroutine"

  override fun onResume() {
    super.onResume()
    if (kind == "resume" && resumes++ > 0) throw IllegalStateException("thrown from onResume")
  }

  override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
    super.onConfigurationChanged(newConfig)
    if (kind == "config") throw IllegalStateException("thrown from onConfigurationChanged")
  }

  override fun onDestroy() {
    super.onDestroy()
    if (kind == "destroy") throw IllegalStateException("thrown from onDestroy")
  }

  /** An exception with no stack trace (writableStackTrace false). */
  class Bare : RuntimeException("thrown without a stack trace", null, false, false)

  /** Holds the free heap: a few small objects still fit, a class that has not been loaded does not. */
  class FullHeap : RuntimeException("thrown with the heap full", null, false, false) {
    private var held: Array<Any?>? = null

    init {
      var size = 64 shl 20
      while (size >= 4096) {
        try {
          while (true) held = arrayOf(held, ByteArray(size))
        } catch (e: OutOfMemoryError) {
          size /= 2
        }
      }
    }
  }

  private companion object {
    const val TAG = "CrashActivity"
    /** onResume calls of every CrashActivity: `restart` and `recreate` make a new one. */
    var resumes = 0
  }
}
