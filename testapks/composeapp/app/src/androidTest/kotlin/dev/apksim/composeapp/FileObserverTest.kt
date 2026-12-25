package dev.apksim.composeapp

import android.os.FileObserver
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertTrue
import org.junit.Test

class FileObserverTest {
  @Test fun missingParentDoesNotPreventAnotherWatch() {
    val cache = InstrumentationRegistry.getInstrumentation().targetContext.cacheDir
    val dir = File(cache, "watch-" + System.nanoTime())
    assertTrue(dir.mkdir())
    val seen = CountDownLatch(1)
    val observer = object : FileObserver(listOf(File(dir, "missing/child"), dir), FileObserver.CREATE) {
      override fun onEvent(event: Int, path: String?) {
        if (path == "created") seen.countDown()
      }
    }
    try {
      observer.startWatching()
      File(dir, "created").writeText("created")
      assertTrue(seen.await(10, TimeUnit.SECONDS))
    } finally {
      observer.stopWatching()
      dir.deleteRecursively()
    }
  }

  @Test fun aLaterStartRetriesAMissingParent() {
    org.junit.Assume.assumeTrue(android.os.Build.FINGERPRINT == "robolectric")
    val cache = InstrumentationRegistry.getInstrumentation().targetContext.cacheDir
    val parent = File(cache, "missing-" + System.nanoTime())
    val target = File(parent, "created")
    val seen = CountDownLatch(1)
    val observer = object : FileObserver(target, FileObserver.CREATE) {
      override fun onEvent(event: Int, path: String?) {
        if (event and FileObserver.CREATE != 0) seen.countDown()
      }
    }
    try {
      observer.startWatching()
      observer.stopWatching()
      assertTrue(parent.mkdir())
      observer.startWatching()
      target.writeText("created")
      assertTrue(seen.await(10, TimeUnit.SECONDS))
    } finally {
      observer.stopWatching()
      parent.deleteRecursively()
    }
  }
}
