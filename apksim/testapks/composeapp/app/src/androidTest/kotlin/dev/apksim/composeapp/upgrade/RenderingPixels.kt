package dev.apksim.composeapp.upgrade

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Choreographer
import android.view.PixelCopy
import android.view.View
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail

/** 8-bit steps a flat colour may be off by: one rounding each for premultiplying, blending and the surface. */
internal const val ROUNDING = 3

/** A view that draws with [paint] and counts how often it was asked to. */
internal class DrawView(context: Context, private val paint: (Canvas) -> Unit) : View(context) {
  var draws = 0

  override fun onDraw(canvas: Canvas) {
    draws++
    paint(canvas)
  }
}

/** The pixels of [view]'s place in its window, as the window's surface has them after a frame drawn from now on. */
internal fun windowPixels(activity: Activity, view: View): Bitmap {
  val instrumentation = InstrumentationRegistry.getInstrumentation()
  instrumentation.waitForIdleSync()
  val drawn = CountDownLatch(1)
  val at = IntArray(2)
  instrumentation.runOnMainSync {
    view.getLocationInWindow(at)
    view.invalidate()
    // The frame's callbacks come before its draw, and a message posted there after it. The render thread has the frame
    // by then, and PixelCopy reads the surface on that thread.
    Choreographer.getInstance().postFrameCallback { view.post { drawn.countDown() } }
  }
  assertTrue("no frame in 10 s", drawn.await(10, TimeUnit.SECONDS))
  return surfacePixels(activity, view, at)
}

/**
 * The pixels of [view]'s place in its window once [ready] takes them, or as they are after 5 s. Nothing is invalidated
 * here: what changed has to have asked for its frame itself.
 */
internal fun windowPixelsOnce(activity: Activity, view: View, ready: (Bitmap) -> Boolean): Bitmap {
  val at = IntArray(2)
  InstrumentationRegistry.getInstrumentation().runOnMainSync { view.getLocationInWindow(at) }
  val end = System.currentTimeMillis() + 5_000
  while (true) {
    val shot = surfacePixels(activity, view, at)
    if (ready(shot) || System.currentTimeMillis() > end) return shot
    Thread.sleep(20)
  }
}

/** What the window's surface has now at [at], in [view]'s size. */
private fun surfacePixels(activity: Activity, view: View, at: IntArray): Bitmap {
  val shot = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
  val source = Rect(at[0], at[1], at[0] + view.width, at[1] + view.height)
  val copied = CountDownLatch(1)
  val result = AtomicInteger(-1)
  PixelCopy.request(activity.window, source, shot, { result.set(it); copied.countDown() }, Handler(Looper.getMainLooper()))
  assertTrue("no PixelCopy result in 10 s", copied.await(10, TimeUnit.SECONDS))
  assertEquals("PixelCopy", PixelCopy.SUCCESS, result.get())
  return shot
}

/** How dark the theme lets a black shadow get, from 0 to 1: its spot and ambient alphas together. */
internal fun themeShadowAlpha(activity: Activity): Float {
  fun alpha(attribute: Int) = TypedValue().also { assertTrue(activity.theme.resolveAttribute(attribute, it, true)) }.float
  return alpha(android.R.attr.spotShadowAlpha) + alpha(android.R.attr.ambientShadowAlpha)
}

internal fun hex(color: Int) = "#%08X".format(color)

/** The largest difference of any channel, alpha included. */
internal fun distance(a: Int, b: Int) = maxOf(
  abs(Color.alpha(a) - Color.alpha(b)), abs(Color.red(a) - Color.red(b)),
  abs(Color.green(a) - Color.green(b)), abs(Color.blue(a) - Color.blue(b)))

internal fun assertColor(what: String, expected: Int, actual: Int, tolerance: Int = ROUNDING) {
  if (distance(expected, actual) > tolerance) fail("$what: expected ${hex(expected)} +-$tolerance, was ${hex(actual)}")
}

internal fun assertPixel(what: String, expected: Int, shot: Bitmap, x: Int, y: Int, tolerance: Int = ROUNDING) =
  assertColor("$what at $x,$y", expected, shot.getPixel(x, y), tolerance)

internal fun assertNear(what: String, expected: Double, actual: Double, tolerance: Double) =
  assertTrue("$what: expected $expected +-$tolerance, was $actual", abs(expected - actual) <= tolerance)

/** The bounds of the pixels [matches] takes, right and bottom exclusive, or an empty Rect. */
internal fun Bitmap.boundsOf(matches: (Int) -> Boolean): Rect {
  val found = Rect(width, height, 0, 0)
  for (y in 0 until height) for (x in 0 until width) if (matches(getPixel(x, y))) {
    found.left = minOf(found.left, x)
    found.top = minOf(found.top, y)
    found.right = maxOf(found.right, x + 1)
    found.bottom = maxOf(found.bottom, y + 1)
  }
  return if (found.left >= found.right) Rect() else found
}

/** Dark ink on white: its area in whole pixels, anti-aliased ones by how dark they are. */
internal fun Bitmap.ink(): Double {
  var sum = 0.0
  for (y in 0 until height) for (x in 0 until width) sum += 1 - Color.green(getPixel(x, y)) / 255.0
  return sum
}

internal fun isInk(color: Int) = Color.green(color) < 128

internal fun assertBounds(what: String, expected: Rect, actual: Rect, tolerance: Int = 0) = assertTrue(
  "$what: expected $expected +-$tolerance, was $actual",
  abs(expected.left - actual.left) <= tolerance && abs(expected.top - actual.top) <= tolerance &&
    abs(expected.right - actual.right) <= tolerance && abs(expected.bottom - actual.bottom) <= tolerance)

/** [top], with its own alpha times [alpha], over the opaque [bottom]. */
internal fun over(top: Int, bottom: Int, alpha: Double = 1.0): Int {
  val a = Color.alpha(top) / 255.0 * alpha
  fun mix(t: Int, b: Int) = Math.round(t * a + b * (1 - a)).toInt()
  return Color.rgb(mix(Color.red(top), Color.red(bottom)), mix(Color.green(top), Color.green(bottom)),
    mix(Color.blue(top), Color.blue(bottom)))
}
