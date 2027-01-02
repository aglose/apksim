package dev.apksim.probe

import android.content.Context
import android.os.Looper
import java.lang.reflect.InvocationTargetException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * The device-difference probe (docs/conformance.md "Device-difference probe"), one source for its three contexts: `test` (the
 * target context of a test run: DeviceProbeTest, whose source set takes this folder), and `app` and `activity` (the
 * application context and an Activity of a running app: the `:probe` module's MainActivity).
 * [run] reads every value of [CommonGetters] and [Sweep] from [context] and returns KEY to value.
 * Each getter runs on a worker thread with a prepared Looper (some getters make a Handler) and gets [LIMIT_MS]; one that takes longer is
 * recorded as `TIMEOUT`, its thread is interrupted and told to end, and the next getter gets a new one. No worker outlives [run]: a
 * live thread whose Looper has messages nobody handles would keep a test run from settling (apksim's SystemLimits).
 */
class DeviceProbe(private val context: Context) {
  private val values = sortedMapOf<String, String>()
  private val workers = mutableListOf(Worker())

  fun run(): Map<String, String> {
    try {
      CommonGetters(context, ::read).run()
      Sweep(context, this).run()
    } finally {
      workers.forEach { it.end() }
      workers.forEach { it.thread.join(LIMIT_MS) }
      // Such a getter cannot be interrupted: it belongs in Sweep.SKIP.
      workers.filter { it.thread.isAlive }.forEach { w -> System.err.println("device probe: still running: " + w.thread.stackTrace.joinToString(" < ")) }
    }
    return values
  }

  private fun read(key: String, getter: () -> Any?) {
    fetch(key, { it }, getter)
  }

  /** Calls [get] once, under the limit, records what [show] makes of its answer, and gives the answer back: null if there is none. */
  internal fun <T> fetch(key: String, show: (T) -> Any?, get: () -> T): T? {
    val lock = Any()
    var value = "TIMEOUT"
    var answer: T? = null
    var waiting = true
    val done = CountDownLatch(1)
    workers.last().jobs.add {
      var a: T? = null
      val v = try { show(get().also { a = it }).toString() } catch (e: Throwable) { "EXCEPTION:" + cause(e).javaClass.simpleName }
      synchronized(lock) {
        if (waiting) {
          value = v
          answer = a
        }
      }
      done.countDown()
    }
    val late = !done.await(LIMIT_MS, TimeUnit.MILLISECONDS)
    return synchronized(lock) {
      waiting = false
      if (late) {
        workers.last().end()
        workers.add(Worker())
      }
      check(values.put(key, value) == null) { "the probe reads $key twice" }
      answer
    }
  }

  private fun cause(e: Throwable): Throwable = if (e is InvocationTargetException) e.targetException else e

  private class Worker {
    val jobs = LinkedBlockingQueue<() -> Unit>()
    @Volatile private var ended = false
    val thread = Thread({
      Looper.prepare()
      try {
        while (!ended) jobs.take()()
      } catch (e: InterruptedException) {
        // end()
      } finally {
        Looper.myLooper()!!.quit()
      }
    }, "device-probe").apply { isDaemon = true; start() }

    fun end() {
      ended = true
      thread.interrupt()
    }
  }

  companion object {
    const val LIMIT_MS = 3000L

    /** The lines of one context's values, as scripts/device_probe.py reads them. */
    fun lines(context: String, values: Map<String, String>): List<String> = values.map { (k, v) -> "probe.$context.$k=$v" }
  }
}
