package dev.apksim.composeapp

import android.app.Activity
import android.content.res.AssetFileDescriptor
import android.os.Bundle
import android.os.Parcel
import android.os.ParcelFileDescriptor
import android.system.Os
import androidx.javascriptengine.JavaScriptSandbox
import java.util.concurrent.CountDownLatch
import java.util.concurrent.FutureTask
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** scripts/jsengine-check.py launches this with --peer. An instrumentation run has no peers. */
class LinkedSandboxActivity : Activity() {
  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    check(ComposeApp.peerAtCreate)
    Thread {
      val script = cacheDir.resolve("replacement.js").apply { writeText("'file'") }
      checkRacingCopies(script)
      // The caller can create the pipe even before binding the sandbox.
      val (reader, writer) = ParcelFileDescriptor.createPipe()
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
          val pending = reader.use { isolate.evaluateJavaScriptAsync(it) }
          ParcelFileDescriptor.AutoCloseOutputStream(writer).use {
            Thread.sleep(150)
            it.write("'caller".toByteArray())
            Thread.sleep(150)
            it.write(" pipe'".toByteArray())
          }
          val result = pending.get(10, TimeUnit.SECONDS)
          check(result == "caller pipe") { "caller pipe returned '$result'" }

          // Duplicating a pipe by number keeps the reader streaming and the writer alive.
          val (source, sink) = ParcelFileDescriptor.createPipe()
          val copy = source.use { ParcelFileDescriptor.fromFd(it.fd) }
          val output = sink.use { ParcelFileDescriptor.fromFd(it.fd) }
          val delayed = copy.use { isolate.evaluateJavaScriptAsync(it) }
          ParcelFileDescriptor.AutoCloseOutputStream(output).use {
            Thread.sleep(150)
            it.write("'copy'".toByteArray())
          }
          val copied = delayed.get(10, TimeUnit.SECONDS)
          check(copied == "copy") { "fromFd pipe returned '$copied'" }

          // dup2 keeps the destination number but changes what its owner and fromFd should see.
          val (target, oldWriter) = ParcelFileDescriptor.createPipe()
          oldWriter.use {
            target.use {
              script.inputStream().use { file -> Os.dup2(file.fd, target.fd) }
              ParcelFileDescriptor.fromFd(target.fd).use { regular ->
                check(regular.statSize == script.length()) { "replaced reader still looks like a pipe" }
                check(isolate.evaluateJavaScriptAsync(regular).get(10, TimeUnit.SECONDS) == "file")
              }
              val (next, producer) = ParcelFileDescriptor.createPipe()
              next.use { Os.dup2(it.fileDescriptor, target.fd) }
              Os.dup2(target.fileDescriptor, target.fd)  // replacing itself preserves the pipe
              val fromPipe = ParcelFileDescriptor.fromFd(target.fd).use { isolate.evaluateJavaScriptAsync(it) }
              ParcelFileDescriptor.AutoCloseOutputStream(producer).use {
                Thread.sleep(150)
                it.write("'new'".toByteArray())
              }
              check(fromPipe.get(10, TimeUnit.SECONDS) == "new")
            }
          }
          // A replaced writer no longer holds the pipe open. Its earlier duplicate still does.
          val (inbox, original) = ParcelFileDescriptor.createPipe()
          original.use {
            val spare = Os.dup(original.fileDescriptor)
            try {
              script.inputStream().use { file -> Os.dup2(file.fd, original.fd) }
              val last = inbox.use { isolate.evaluateJavaScriptAsync(it) }
              Thread.sleep(150)
              val bytes = "'last'".toByteArray()
              check(Os.write(spare, bytes, 0, bytes.size) == bytes.size)
              Os.close(spare)
              check(last.get(10, TimeUnit.SECONDS) == "last")
            } finally {
              if (spare.valid()) Os.close(spare)
            }
          }
          script.delete()

          // The header has already been consumed. Wait for four more bytes, without requiring EOF.
          val (framed, send) = ParcelFileDescriptor.createPipe()
          ParcelFileDescriptor.AutoCloseOutputStream(send).use { out ->
            out.write("head".toByteArray())
            ParcelFileDescriptor.AutoCloseInputStream(framed).use { input ->
              val header = ByteArray(4)
              check(input.read(header) == 4 && String(header) == "head")
              val part = AssetFileDescriptor(framed, 0, 4).use { isolate.evaluateJavaScriptAsync(it) }
              Thread.sleep(150)
              out.write("'ok'".toByteArray())
              check(part.get(10, TimeUnit.SECONDS) == "ok")
            }
          }
        }
      }
      System.err.println("linked sandbox passed")
      runOnUiThread { finish() }
    }.start()
  }

  private fun checkRacingCopies(script: java.io.File) {
    // A racing copy must get both the bytes and the pipe role from the same side of dup2.
    script.inputStream().use { file ->
      ParcelFileDescriptor.dup(file.fd).use { changing ->
        val number = changing.fd
        val stop = AtomicBoolean()
        val started = CountDownLatch(1)
        val replace = FutureTask {
          val (empty, hold) = ParcelFileDescriptor.createPipe()
          hold.use {
            empty.use {
              while (!stop.get()) {
                Os.dup2(empty.fileDescriptor, number)
                Os.dup2(file.fd, number)
                started.countDown()
              }
            }
          }
        }
        // Start copying a live file before the first pipe exists. Keep copying through its
        // creation, then require the replacement thread to have run before testing all paths.
        ParcelFileDescriptor.fromFd(number).use { check(it.statSize == script.length()) }
        Thread(replace).start()
        try {
          repeat(600) { i ->
            if (i == 30) check(started.await(5, TimeUnit.SECONDS))
            val duplicate = when (i % 3) {
              0 -> ParcelFileDescriptor.fromFd(number)
              1 -> changing.dup()
              else -> parcelCopy(changing)
            }
            duplicate.use {
              val bytes = Os.fstat(it.fileDescriptor).st_size
              val size = it.statSize
              check(size == (if (bytes == 0L) -1L else script.length())) {
                "racing copy ${i % 3} has $bytes bytes but reported $size"
              }
            }
          }
        } finally {
          stop.set(true)
          replace.get(5, TimeUnit.SECONDS)
        }
      }
    }
  }

  private fun parcelCopy(source: ParcelFileDescriptor): ParcelFileDescriptor {
    val parcel = Parcel.obtain()
    try {
      source.writeToParcel(parcel, 0)
      parcel.setDataPosition(0)
      return ParcelFileDescriptor.CREATOR.createFromParcel(parcel)
    } finally {
      parcel.recycle()
    }
  }
}
