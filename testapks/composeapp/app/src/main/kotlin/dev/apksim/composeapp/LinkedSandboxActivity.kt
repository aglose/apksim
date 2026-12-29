package dev.apksim.composeapp

import android.app.Activity
import android.os.Bundle
import androidx.javascriptengine.JavaScriptSandbox
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** scripts/jsengine-check.py launches this with --peer. An instrumentation run has no peers. */
class LinkedSandboxActivity : Activity() {
  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    check(ComposeApp.peerAtCreate)
    Thread {
      JavaScriptSandbox.createConnectedInstanceAsync(this).get(10, TimeUnit.SECONDS).use { sandbox ->
        // Delay the library's first writer so even a very fast Mac reads before the first byte arrives.
        val pool = JavaScriptSandbox::class.java.getDeclaredField("mThreadPoolTaskExecutor")
          .apply { isAccessible = true }.get(sandbox) as ThreadPoolExecutor
        val factory = pool.threadFactory
        pool.threadFactory = java.util.concurrent.ThreadFactory { task ->
          factory.newThread { Thread.sleep(300); task.run() }
        }
        sandbox.createIsolate().use { isolate ->
          val text = "x".repeat(3_000_000)
          check(isolate.evaluateJavaScriptAsync("'$text'").get(15, TimeUnit.SECONDS) == text)
        }
      }
      System.err.println("linked sandbox passed")
      runOnUiThread { finish() }
    }.start()
  }
}
