package dev.apksim.composeapp.upgrade

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.res.AssetManager
import android.content.res.Configuration
import android.content.res.Resources
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.Drawable
import android.os.Handler
import android.os.HandlerThread
import android.util.DisplayMetrics
import android.view.ContextThemeWrapper
import android.view.PixelCopy
import android.view.View
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail

/** What ResourcesUpgradeTest and ThemesUpgradeTest share: configured contexts of the test APK, and what is drawn. */
internal object UpgResources {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()

  fun configuration(
    night: Boolean = false,
    locale: Locale = Locale.US,
    density: Int = 320,
    widthDp: Int = 411,
    heightDp: Int = 891,
    mcc: Int = 0,
  ) = Configuration().apply {
    this.mcc = mcc
    uiMode = Configuration.UI_MODE_TYPE_NORMAL or if (night) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO
    setLocale(locale)
    densityDpi = density
    screenWidthDp = widthDp
    screenHeightDp = heightDp
    smallestScreenWidthDp = minOf(widthDp, heightDp)
    orientation = if (widthDp > heightDp) Configuration.ORIENTATION_LANDSCAPE else Configuration.ORIENTATION_PORTRAIT
    fontScale = 1f
  }

  /** A context over the test APK's resources in [config], spelled out in full so that the device's own does not matter. */
  fun configured(config: Configuration): Context = uiContext(instrumentation.targetContext, resources(config), 0)

  fun configured(
    night: Boolean = false, locale: Locale = Locale.US, density: Int = 320, widthDp: Int = 411, heightDp: Int = 891,
  ): Context = configured(configuration(night, locale, density, widthDp, heightDp))

  /**
   * The test APK's resources with an AssetManager of their own, made as apps that load another package's resources
   * (skins, plug-ins) make one, through the AssetManager constructor and addAssetPath, which are open to apps.
   */
  @Suppress("DEPRECATION")
  @SuppressLint("DiscouragedPrivateApi", "PrivateApi")
  fun resources(config: Configuration, withTestApk: Boolean = true): Resources {
    val assets = AssetManager::class.java.getDeclaredConstructor().newInstance()
    if (withTestApk) addTestApk(assets)
    return Resources(assets, DisplayMetrics().apply { setTo(instrumentation.targetContext.resources.displayMetrics) }, config)
  }

  @SuppressLint("DiscouragedPrivateApi", "PrivateApi")
  fun addTestApk(assets: AssetManager) {
    val cookie = AssetManager::class.java.getDeclaredMethod("addAssetPath", String::class.java).invoke(assets, testApk)
    check(cookie != 0) { "cannot load $testApk" }
  }

  /** The test APK's file: its context's package path, or else the last file its assets come from. */
  private val testApk: String by lazy {
    val loaded = AssetManager::class.java.getDeclaredMethod("getApkAssets").invoke(instrumentation.context.assets) as Array<*>
    val paths = loaded.map { it!!.javaClass.getDeclaredMethod("getAssetPath").invoke(it) as String }
    paths.find { it == instrumentation.context.packageCodePath } ?: paths.last()
  }

  fun Context.themed(vararg styles: Int): Resources.Theme = resources.newTheme().apply { styles.forEach { applyStyle(it, true) } }

  /** A UI context over [base] with [resources], the test APK's: as a library's inflater makes one for its own layouts. */
  fun uiContext(base: Context, resources: Resources, theme: Int): Context =
    object : ContextThemeWrapper(base, theme) {
      override fun getResources() = resources
      override fun getAssets() = resources.assets
    }

  fun Drawable.drawn(width: Int, height: Int): Bitmap {
    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    setBounds(0, 0, width, height)
    draw(Canvas(bitmap))
    return bitmap
  }

  fun hex(color: Int) = "#%08X".format(color)

  fun assertColor(expected: Int, actual: Int, what: String = "colour") = assertEquals(what, hex(expected), hex(actual))

  fun near(a: Int, b: Int, tolerance: Int) =
    abs(Color.red(a) - Color.red(b)) <= tolerance && abs(Color.green(a) - Color.green(b)) <= tolerance &&
      abs(Color.blue(a) - Color.blue(b)) <= tolerance && abs(Color.alpha(a) - Color.alpha(b)) <= tolerance

  /** Waits until the window shows [expected] at the middle of [view] (or at a fraction of its size), and fails with what it shows. */
  fun ActivityScenario<*>.awaitShown(expected: Int, what: String, atX: Float = 0.5f, atY: Float = 0.5f, view: (Activity) -> View) {
    var last = "nothing"
    val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
    while (System.nanoTime() < deadline) {
      val pixel = shownPixel(view, atX, atY)
      if (pixel != null) {
        if (near(pixel, expected, 2)) return
        last = hex(pixel)
      }
      Thread.sleep(30)
    }
    fail("$what: expected ${hex(expected)}, the window shows $last")
  }

  private fun ActivityScenario<*>.shownPixel(view: (Activity) -> View, atX: Float, atY: Float): Int? {
    val thread = HandlerThread("upg-pixel-copy").apply { start() }
    try {
      val bitmap = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
      val copied = CountDownLatch(1)
      var result = -1
      onActivity { activity ->
        val v = view(activity)
        if (!v.isLaidOut || v.width == 0 || v.height == 0) return@onActivity copied.countDown()
        val at = IntArray(2).also { v.getLocationInWindow(it) }
        val x = at[0] + (v.width * atX).toInt()
        val y = at[1] + (v.height * atY).toInt()
        try {
          PixelCopy.request(activity.window, Rect(x, y, x + 1, y + 1), bitmap, { result = it; copied.countDown() }, Handler(thread.looper))
        } catch (e: IllegalArgumentException) {
          // The window has no surface yet.
          copied.countDown()
        }
      }
      assertTrue("a pixel copy ends", copied.await(10, TimeUnit.SECONDS))
      return if (result == PixelCopy.SUCCESS) bitmap.getPixel(0, 0) else null
    } finally {
      thread.quitSafely()
    }
  }

  /** Waits on the main thread's state: [condition] runs there until it is true. */
  fun ActivityScenario<*>.await(what: String, condition: (Activity) -> Boolean) {
    val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
    while (true) {
      var met = false
      onActivity { met = condition(it) }
      if (met) return
      if (System.nanoTime() > deadline) fail("not within 10 s: $what")
      Thread.sleep(30)
    }
  }
}
