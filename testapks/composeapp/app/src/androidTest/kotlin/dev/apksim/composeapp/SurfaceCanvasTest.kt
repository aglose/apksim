package dev.apksim.composeapp

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.os.Build
import android.view.Surface
import android.view.TextureView
import androidx.activity.ComponentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SurfaceCanvasTest {
  // A software draw creates the texture on apksim. A device needs a hardware window traversal.
  private fun withSurface(check: (Surface, TextureView) -> Unit) {
    assumeTrue(Build.FINGERPRINT == "robolectric")
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      scenario.onActivity { activity ->
        val view = TextureView(activity)
        activity.setContentView(view)
        view.layout(0, 0, 48, 32)
        view.draw(Canvas())
        val surface = Surface(checkNotNull(view.surfaceTexture))
        try {
          check(surface, view)
        } finally {
          surface.release()
        }
      }
    }
  }

  @Test fun postedCanvasReachesTheTextureView() = withSurface { surface, view ->
    val output = Bitmap.createBitmap(48, 32, Bitmap.Config.ARGB_8888)
    val first = surface.lockCanvas(null)
    assertEquals(48, first.width)
    assertEquals(32, first.height)
    first.drawColor(Color.RED)
    surface.unlockCanvasAndPost(first)
    view.draw(Canvas(output))
    assertEquals(Color.RED, output.getPixel(24, 16))

    checkNotNull(view.surfaceTexture).setDefaultBufferSize(24, 16)
    val dirty = Rect(1, 1, 4, 4)
    val next = surface.lockCanvas(dirty)
    assertEquals(Rect(0, 0, 24, 16), dirty)
    assertEquals(24, next.width)
    assertEquals(16, next.height)
    next.drawColor(Color.BLUE)
    view.draw(Canvas(output))
    assertEquals(Color.RED, output.getPixel(24, 16))
    surface.unlockCanvasAndPost(next)
    view.draw(Canvas(output))
    assertEquals(Color.BLUE, output.getPixel(24, 16))
  }

  @Test fun reusedBuffersDoNotChangeTheDisplayedFrameUntilPost() = withSurface { surface, view ->
    val output = Bitmap.createBitmap(48, 32, Bitmap.Config.ARGB_8888)
    var previous = Color.TRANSPARENT
    // More than one trip around the three buffers, including a resize after all three are allocated.
    for (i in 0..6) {
      if (i == 3) checkNotNull(view.surfaceTexture).setDefaultBufferSize(24, 16)
      val frame = surface.lockCanvas(null)
      assertEquals(if (i < 3) 48 else 24, frame.width)
      val color = Color.rgb(i * 30, 80, 120)
      frame.drawColor(color)
      if (i > 0) {
        view.draw(Canvas(output))
        assertEquals(previous, output.getPixel(24, 16))
      }
      surface.unlockCanvasAndPost(frame)
      view.draw(Canvas(output))
      assertEquals(color, output.getPixel(24, 16))
      previous = color
    }
  }

  @Test fun releaseDuringDrawDiscardsTheFrameAndKeepsTheSurfaceInvalid() = withSurface { surface, view ->
    val first = surface.lockCanvas(null)
    first.drawColor(Color.RED)
    surface.unlockCanvasAndPost(first)
    val last = surface.lockCanvas(null)
    last.drawColor(Color.BLUE)
    surface.release()
    surface.unlockCanvasAndPost(last)
    val output = Bitmap.createBitmap(48, 32, Bitmap.Config.ARGB_8888)
    view.draw(Canvas(output))
    assertEquals(Color.RED, output.getPixel(24, 16))
    assertThrows(IllegalStateException::class.java) { surface.lockCanvas(null) }
  }

  @Test fun onlyTheLockedCanvasCanBePosted() = withSurface { surface, _ ->
    val canvas = surface.lockCanvas(null)
    assertThrows(IllegalArgumentException::class.java) { surface.lockCanvas(null) }
    assertThrows(IllegalArgumentException::class.java) { surface.unlockCanvasAndPost(Canvas()) }
    surface.unlockCanvasAndPost(canvas)
    assertThrows(IllegalStateException::class.java) { surface.unlockCanvasAndPost(canvas) }
  }

  @Test fun slowDrawKeepsItsPixelsThroughReuseResizeAndRelease() = withSurface { surface, view ->
    val texture = checkNotNull(view.surfaceTexture)
    val output = Bitmap.createBitmap(48, 32, Bitmap.Config.ARGB_8888)
    fun post(color: Int) {
      val frame = surface.lockCanvas(null)
      frame.drawColor(color)
      surface.unlockCanvasAndPost(frame)
    }
    post(Color.RED)
    val slow = object : Canvas(output) {
      override fun drawBitmap(bitmap: Bitmap, src: Rect?, dst: Rect, paint: Paint?) {
        // Hold the selected frame while another thread laps the buffer pool, resizes and releases.
        val producer = FutureTask {
          repeat(24) { post(Color.BLUE) }
          texture.setDefaultBufferSize(24, 16)
          repeat(12) { post(Color.GREEN) }
          surface.release()
        }
        Thread(producer).start()
        producer.get(10, TimeUnit.SECONDS)
        super.drawBitmap(bitmap, src, dst, paint)
      }
    }
    view.draw(slow)
    assertEquals(Color.RED, output.getPixel(24, 16))
    view.draw(Canvas(output))
    assertEquals(Color.GREEN, output.getPixel(24, 16))
    assertThrows(IllegalStateException::class.java) { surface.lockCanvas(null) }
  }
}
