package dev.apksim.composeapp

import android.app.ActivityManager
import android.content.Context
import android.media.MediaRouter
import android.os.Process
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

/**
 * androidx's MediaRouter is a static which keeps the framework's MediaRouter and its routes, and so uses them from one
 * test to the next, as here. On a device they last as long as the process.
 */
@RunWith(AndroidJUnit4::class)
class MediaRoutesLastTest {
  private fun name(name: String) {
    kept.name = name
    assertEquals(name, kept.name)
  }

  @Test fun inOneTest() = name("one")

  @Test fun andInTheNext() = name("next")

  /** An ActivityManager that a library kept: the process that asks is still one of those that run. */
  private fun runs() {
    val all = manager.runningAppProcesses
    assertEquals(1, all.count { it.pid == Process.myPid() })
    all.clear()  // the caller's own list
  }

  @Test fun theProcessRunsInOneTest() = runs()

  @Test fun theProcessRunsInTheNext() = runs()

  private companion object {
    val manager: ActivityManager by lazy { ApplicationProvider.getApplicationContext<Context>().getSystemService(ActivityManager::class.java) }
    val kept: MediaRouter.UserRouteInfo by lazy {
      val context = ApplicationProvider.getApplicationContext<Context>()
      val router = context.getSystemService(MediaRouter::class.java)
      router.createUserRoute(router.createRouteCategory("Devices", false))
    }
  }
}
