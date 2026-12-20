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
 * recorded as `TIMEOUT`, its thread is left behind, and the next getter gets a new one.
 */
class DeviceProbe(private val context: Context) {
  private val values = sortedMapOf<String, String>()
  private var worker = Worker()

  fun run(): Map<String, String> {
    CommonGetters(context, ::read).run()
    Sweep(context, ::read).run()
    worker.jobs.add { throw InterruptedException() }
    return values
  }

  private fun read(key: String, getter: () -> Any?) {
    var value = "TIMEOUT"
    val done = CountDownLatch(1)
    worker.jobs.add {
      val v = try { getter().toString() } catch (e: Throwable) { "EXCEPTION:" + cause(e).javaClass.simpleName }
      synchronized(done) { if (done.count > 0) value = v }
      done.countDown()
    }
    if (!done.await(LIMIT_MS, TimeUnit.MILLISECONDS)) worker = Worker()
    val v = synchronized(done) { value }
    check(values.put(key, v) == null) { "the probe reads $key twice" }
  }

  private fun cause(e: Throwable): Throwable = if (e is InvocationTargetException) e.targetException else e

  private class Worker {
    val jobs = LinkedBlockingQueue<() -> Unit>()
    init {
      Thread({
        Looper.prepare()
        try { while (true) jobs.take()() } catch (e: InterruptedException) { }
      }, "device-probe").apply { isDaemon = true; start() }
    }
  }

  companion object {
    const val LIMIT_MS = 3000L

    /** The lines of one context's values, as scripts/device_probe.py reads them. */
    fun lines(context: String, values: Map<String, String>): List<String> = values.map { (k, v) -> "probe.$context.$k=$v" }
  }
}
