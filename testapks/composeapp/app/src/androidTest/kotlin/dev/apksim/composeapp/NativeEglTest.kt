package dev.apksim.composeapp

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.os.SystemClock
import android.view.Surface
import android.view.TextureView
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * Native EGL, GLES and ANativeWindow (testapks/loader-fixture/eglfixture.c), as a Flutter engine, a game or a video
 * player's native code uses them: libEGL.so, libGLESv2.so/libGLESv3.so and libandroid.so's ANativeWindow_*. Each passes
 * on a device. On the Mac they run on ANGLE (native/nativegl.c), and a window surface's frames reach the view that
 * shows the Surface.
 */
@RunWith(AndroidJUnit4::class)
class NativeEglTest {
  @get:Rule val timeout: Timeout = Timeout.seconds(60)

  // apksim has EGL for native code on an Apple Silicon Mac with a GLES library (ANGLE) only: the Linux image and a Mac
  // without one skip these (scripts/native-loader-check.sh says so, and fails where one was found and they did not run).
  @Before fun nativeEglIsHere() {
    val apksim = System.getProperties().stringPropertyNames().any { it.startsWith("apksim.") }
    assumeTrue("no EGL for native code on this machine", !apksim || EglFixture.available())
  }

  // A context on a pbuffer, drawn into and read back; functions with arguments on the stack; eglGetProcAddress.
  @Test fun aNativeContextDrawsIntoAPbuffer() = assertEquals("ok", EglFixture.offscreen())

  // eglCreateWindowSurface on a TextureView's Surface: the view shows what the frame before eglSwapBuffers drew.
  @Test fun aWindowSurfacesFramesReachTheTextureView() = onTexture { view, surface ->
    val drawn = EglFixture.window(surface)
    assertTrue(drawn, drawn.startsWith("ok "))
    assertEquals("the window's size", "ok ${view.width}x${view.height}", drawn)
    awaitQuarters(view, Color.BLUE)
  }

  // Buffers of an odd width the app fixed, scaled to the view, with the app's own glReadPixels padding its rows.
  @Test fun aFixedOddSizeKeepsItsRows() = onTexture { view, surface ->
    assertEquals("ok 333x177", EglFixture.window(surface, 333, 177))
    awaitQuarters(view, Color.BLUE)
  }

  // ANativeWindow_lock and unlockAndPost: a 32x24 buffer drawn in software, scaled to the view.
  @Test fun aLockedWindowsPixelsReachTheTextureView() = onTexture { view, surface ->
    assertEquals("ok", EglFixture.software(surface))
    awaitQuarters(view, Color.GREEN)
  }

  // RGBX_8888's fourth byte means nothing, and players leave it 0: the pixels cover what is behind them all the same.
  @Test fun anRgbxBufferIsOpaque() = onTexture { view, surface ->
    assertEquals("ok", EglFixture.software(surface, rgbx = true))
    awaitQuarters(view, Color.GREEN)
  }

  // An opaque TextureView (the default) shows a frame cleared to alpha 0 as if it had none.
  @Test fun anOpaqueTextureViewIgnoresAlpha() = onTexture { view, surface ->
    val drawn = EglFixture.window(surface, alpha = 0f)
    assertTrue(drawn, drawn.startsWith("ok "))
    awaitQuarters(view, Color.BLUE)
  }

  // A render thread, as an engine's: frames until it is stopped, and the surface freed for the next producer.
  @Test fun aRenderThreadDrawsUntilItIsStopped() = onTexture { view, surface ->
    val renderer = EglFixture.start(surface)
    assertTrue("the render thread did not start", renderer != 0L)
    try {
      val deadline = SystemClock.elapsedRealtime() + 20_000
      while (EglFixture.frames(renderer) in 0..2 && SystemClock.elapsedRealtime() < deadline) Thread.sleep(20)
      assertTrue("frames: ${EglFixture.frames(renderer)}", EglFixture.frames(renderer) >= 3)
      awaitQuarters(view, Color.BLUE)
    } finally {
      assertEquals("ok", EglFixture.stop(renderer))
    }
    assertEquals("ok", EglFixture.software(surface))
    awaitQuarters(view, Color.GREEN)
  }

  /** Runs [body] with a TextureView on screen and a Surface of its SurfaceTexture. */
  private fun onTexture(body: (TextureView, Surface) -> Unit) {
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    val intent = Intent(context, NativeSurfaceActivity::class.java).putExtra("auto", false)
    ActivityScenario.launch<NativeSurfaceActivity>(intent).use { scenario ->
      lateinit var view: TextureView
      scenario.onActivity { view = it.texture }
      val deadline = SystemClock.elapsedRealtime() + 20_000
      while (!view.isAvailable && SystemClock.elapsedRealtime() < deadline) {
        InstrumentationRegistry.getInstrumentation().waitForIdleSync()
        Thread.sleep(20)
      }
      assertTrue("the TextureView never got its SurfaceTexture", view.isAvailable)
      val surface = Surface(view.surfaceTexture)
      try {
        body(view, surface)
      } finally {
        surface.release()
      }
    }
  }

  /** Waits until the view shows [rest] with its top left quarter red. */
  private fun awaitQuarters(view: TextureView, rest: Int) {
    val deadline = SystemClock.elapsedRealtime() + 20_000
    var seen = ""
    while (SystemClock.elapsedRealtime() < deadline) {
      var bitmap: Bitmap? = null
      InstrumentationRegistry.getInstrumentation().runOnMainSync { bitmap = view.bitmap }
      val b = bitmap
      if (b != null) {
        val w = b.width
        val h = b.height
        val at = listOf(b.getPixel(w / 4, h / 4), b.getPixel(w * 3 / 4, h / 4), b.getPixel(w / 4, h * 3 / 4), b.getPixel(w * 3 / 4, h * 3 / 4))
        b.recycle()
        if (near(at[0], Color.RED) && at.drop(1).all { near(it, rest) }) return
        seen = at.joinToString { "#%08x".format(it) }
      }
      Thread.sleep(50)
    }
    throw AssertionError("the view shows $seen at its quarters, not red then #%08x".format(rest))
  }

  private fun near(colour: Int, want: Int): Boolean =
    Math.abs(Color.red(colour) - Color.red(want)) <= 8 && Math.abs(Color.green(colour) - Color.green(want)) <= 8 &&
      Math.abs(Color.blue(colour) - Color.blue(want)) <= 8
}
