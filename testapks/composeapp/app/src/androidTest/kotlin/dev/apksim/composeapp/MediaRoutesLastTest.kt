package dev.apksim.composeapp

import android.content.Context
import android.media.MediaRouter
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

  private companion object {
    val kept: MediaRouter.UserRouteInfo by lazy {
      val context = ApplicationProvider.getApplicationContext<Context>()
      val router = context.getSystemService(MediaRouter::class.java)
      router.createUserRoute(router.createRouteCategory("Devices", false))
    }
  }
}
