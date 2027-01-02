package dev.apksim.composeapp

import android.app.GrammaticalInflectionManager
import android.app.UiAutomation
import android.content.res.Configuration
import android.graphics.Insets
import android.graphics.Rect
import android.graphics.RectF
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.view.Display
import android.view.Surface
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.Collections
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The display's mode, flags and shape (ShadowSimDisplayManagerGlobal, SkinShape) and WindowMetrics' insets
 * (ShadowSimWindowMetricsController) as the bars, the rotation and a test change them.
 */
@RunWith(AndroidJUnit4::class)
class DisplayDetailsTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val display = context.getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
  private val onApksim = Build.FINGERPRINT == "robolectric"

  private fun shell(command: String): String {
    val pfd = instrumentation.uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString() }
  }

  @After
  fun asBefore() {
    if (canSetSystemBars) shell("apksim bars status off nav off")
  }

  /** A watch's display is not turned. CI runs this one with `--device watch`; on any other it is skipped. */
  @Test
  fun aSquareDisplayStartsUpright() {
    val mode = display.mode
    assumeTrue("run with --device watch", mode.physicalWidth == mode.physicalHeight)
    assertEquals(Surface.ROTATION_0, display.rotation)
  }

  /** A tablet's or a TV's upright display is the wide one. CI runs this one with `--device tablet`. */
  @Test
  fun aWideDisplayStartsUpright() {
    val mode = display.mode
    assumeTrue("run with --device tablet", mode.physicalWidth > mode.physicalHeight)
    assertEquals(Surface.ROTATION_0, display.rotation)
    // Only there is the Application new for each test, and the display set up after its onCreate.
    if (onApksim) assertEquals(setOf(Surface.ROTATION_0), (context.applicationContext as ComposeApp).displayRotations.toSet())
  }

  /** A DisplayListener hears of the rotation that was asked for, and of no other on the way. */
  @Test
  fun aListenerHearsOneRotation() {
    val displays = context.getSystemService(DisplayManager::class.java)
    val heard = Collections.synchronizedSet(HashSet<Int>())
    val listener = object : DisplayManager.DisplayListener {
      override fun onDisplayAdded(id: Int) {}
      override fun onDisplayRemoved(id: Int) {}
      override fun onDisplayChanged(id: Int) { heard += display.rotation }
    }
    val ui = instrumentation.uiAutomation
    ActivityScenario.launch(EditTextActivity::class.java).use {
      displays.registerDisplayListener(listener, Handler(Looper.getMainLooper()))
      try {
        ui.setRotation(UiAutomation.ROTATION_FREEZE_270)
        val end = SystemClock.uptimeMillis() + 5000
        while (heard.isEmpty() && SystemClock.uptimeMillis() < end) SystemClock.sleep(50)
        instrumentation.waitForIdleSync()
        assertEquals(setOf(Surface.ROTATION_270), heard.toSet())
      } finally {
        displays.unregisterDisplayListener(listener)
        ui.setRotation(UiAutomation.ROTATION_FREEZE_0)
        ui.setRotation(UiAutomation.ROTATION_UNFREEZE)
      }
    }
  }

  /** The app's grammatical gender is no change of its display, which is not worked out again from the shape. */
  @Test
  fun aGrammaticalGenderLeavesTheDisplay() {
    assumeTrue("API 34", Build.VERSION.SDK_INT >= 34)
    assumeTrue("ART has no setRequestedApplicationGrammaticalGender", !Build.FINGERPRINT.startsWith("apksim/standalone/"))
    val grammar = context.getSystemService(GrammaticalInflectionManager::class.java)
    val ui = instrumentation.uiAutomation
    fun shown(): List<Int> {
      val mode = display.mode
      val config = context.resources.configuration
      val size = context.getSystemService(WindowManager::class.java).maximumWindowMetrics.bounds
      return listOf(display.rotation, mode.physicalWidth, mode.physicalHeight, size.width(), size.height(), config.screenWidthDp,
        config.screenHeightDp)
    }
    ActivityScenario.launch(EditTextActivity::class.java).use {
      try {
        for (turn in listOf(UiAutomation.ROTATION_FREEZE_0, UiAutomation.ROTATION_FREEZE_180)) {
          ui.setRotation(turn)
          instrumentation.waitForIdleSync()
          val before = shown()
          assertEquals(turn, before[0])
          for (gender in listOf(Configuration.GRAMMATICAL_GENDER_FEMININE, Configuration.GRAMMATICAL_GENDER_NOT_SPECIFIED)) {
            grammar.setRequestedApplicationGrammaticalGender(gender)
            instrumentation.waitForIdleSync()
            assertEquals(gender, grammar.applicationGrammaticalGender)
            assertEquals("gender $gender at rotation $turn", before, shown())
          }
        }
      } finally {
        grammar.setRequestedApplicationGrammaticalGender(Configuration.GRAMMATICAL_GENDER_NOT_SPECIFIED)
        ui.setRotation(UiAutomation.ROTATION_FREEZE_0)
        ui.setRotation(UiAutomation.ROTATION_UNFREEZE)
      }
    }
  }

  /** The bars WindowMetrics has are the window's own: none, both, buttons, and hidden by the app. */
  @Test
  fun windowMetricsHaveTheWindowsBars() {
    assumeTrue("bars are set with apksim's `bars` command", canSetSystemBars)
    ActivityScenario.launch(SystemBarsActivity::class.java).use { scenario ->
      fun check(what: String) {
        instrumentation.waitForIdleSync()
        scenario.onActivity {
          val wm = it.getSystemService(WindowManager::class.java)
          val window = it.window.decorView.rootWindowInsets
          for (metrics in listOf(wm.currentWindowMetrics, wm.maximumWindowMetrics)) {
            val insets = metrics.windowInsets
            for (type in listOf(WindowInsets.Type.statusBars(), WindowInsets.Type.navigationBars())) {
              assertEquals(what, window.getInsets(type), insets.getInsets(type))
              assertEquals(what, window.getInsetsIgnoringVisibility(type), insets.getInsetsIgnoringVisibility(type))
              assertEquals(what, window.isVisible(type), insets.isVisible(type))
            }
          }
        }
      }
      check("no bars")
      shell("apksim bars status on nav gesture")
      check("gestures")
      shell("apksim bars nav buttons")
      check("buttons")
      scenario.onActivity {
        it.window.insetsController!!.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        it.window.insetsController!!.hide(WindowInsets.Type.systemBars())
      }
      check("hidden")
      scenario.onActivity {
        val insets = it.getSystemService(WindowManager::class.java).currentWindowMetrics.windowInsets
        assertEquals(0, insets.getInsets(WindowInsets.Type.systemBars()).top)
        assertTrue(insets.getInsetsIgnoringVisibility(WindowInsets.Type.systemBars()).top > 0)
      }
    }
  }

  /**
   * `--cutout NAME` (with `-e cutout NAME`) from the Application's onCreate, and then the `cutout` command's: on the display,
   * and in a window opened with it, where the system window insets have it too.
   */
  @Test
  fun theCutoutIsTheOneSimulated() {
    assumeTrue("set with apksim's `cutout` command", onApksim || Build.FINGERPRINT.startsWith("apksim/standalone/"))
    val given = shell("apksim cutout").trim()
    val name = given.substringBefore(' ')
    assertEquals(InstrumentationRegistry.getArguments().getString("cutout") ?: "none", name)
    assertEquals(given, name == "none", display.cutout?.boundingRects.isNullOrEmpty())
    assertEquals(display.cutout?.safeInsetTop ?: 0, (context.applicationContext as ComposeApp).cutoutTopAtCreate)
    try {
      assertTrue(shell("apksim cutout tall").startsWith("tall "))
      val top = display.cutout!!.safeInsetTop
      assertTrue(top > 0)
      ActivityScenario.launch(SystemBarsActivity::class.java).use { scenario ->
        scenario.onActivity {
          assertEquals(top, it.window.decorView.rootWindowInsets.getInsets(WindowInsets.Type.displayCutout()).top)
        }
        shell("apksim cutout waterfall")
        instrumentation.waitForIdleSync()
        scenario.onActivity {
          val insets = it.window.decorView.rootWindowInsets
          val left = insets.getInsets(WindowInsets.Type.displayCutout()).left
          assertTrue(left > 0)
          @Suppress("DEPRECATION")
          assertEquals(left, insets.systemWindowInsetLeft)
          @Suppress("DEPRECATION")
          assertEquals(0, insets.consumeSystemWindowInsets().systemWindowInsetLeft)
          @Suppress("DEPRECATION")
          assertEquals(null, insets.consumeSystemWindowInsets().displayCutout)
          @Suppress("DEPRECATION")
          assertEquals(left, WindowInsets.Builder(insets).build().systemWindowInsetLeft)
          // Set by hand they are without it.
          @Suppress("DEPRECATION")
          assertEquals(0, WindowInsets.Builder(insets).setSystemWindowInsets(Insets.of(0, 10, 0, 0)).build().systemWindowInsetLeft)
        }
        shell("apksim cutout none")
        instrumentation.waitForIdleSync()
        scenario.onActivity {
          assertEquals(0, it.window.decorView.rootWindowInsets.getInsets(WindowInsets.Type.displayCutout()).top)
        }
      }
    } finally {
      shell("apksim cutout $name")
    }
  }

  /** The current mode is one of those listed, so an app can ask for it, and stays after the display changes. */
  @Test
  fun theModeCanBeNamed() {
    fun check() {
      assertTrue(display.mode.modeId > 0)
      assertTrue(display.supportedModes.any { it.modeId == display.mode.modeId })
      assertTrue(display.flags and Display.FLAG_SECURE != 0)
      assertEquals(0, display.mode.supportedHdrTypes.size)
    }
    check()
    if (!onApksim) return
    val density = shell("wm density").substringAfter("density: ").trim()
    shell("wm density 240")
    try {
      instrumentation.waitForIdleSync()
      check()
    } finally {
      shell("wm density $density")
    }
  }

  /** The shape is the display's outline, at its size and rotation. */
  @Test
  fun theShapeCoversTheDisplay() {
    if (Build.VERSION.SDK_INT < 34) return
    val bounds = RectF()
    display.shape!!.path.computeBounds(bounds, true)
    val size = context.getSystemService(WindowManager::class.java).maximumWindowMetrics.bounds
    // Within a pixel: a round screen's outline is made of curves.
    assertEquals(size, Rect().also { bounds.round(it) })
  }

  /** HDR a test gives the display through Robolectric's shadow is what the app reads. */
  @Suppress("DEPRECATION")
  @Test
  fun hdrATestSetsWins() {
    assumeTrue("Robolectric's shadows", onApksim)
    assertEquals(0, display.hdrCapabilities!!.supportedHdrTypes.size)
    val shadow = Class.forName("org.robolectric.shadow.api.Shadow").getMethod("extract", Any::class.java).invoke(null, display)!!
    val set = shadow.javaClass.getMethod("setDisplayHdrCapabilities", Int::class.java, Float::class.java, Float::class.java,
      Float::class.java, IntArray::class.java)
    set.invoke(shadow, display.displayId, 1000f, 400f, 0.1f, intArrayOf(Display.HdrCapabilities.HDR_TYPE_HDR10))
    try {
      assertEquals(listOf(Display.HdrCapabilities.HDR_TYPE_HDR10), display.hdrCapabilities!!.supportedHdrTypes.toList())
      assertEquals(1000f, display.hdrCapabilities!!.desiredMaxLuminance)
      assertTrue(display.isHdr)
    } finally {
      set.invoke(shadow, display.displayId, 500f, 500f, 0f, intArrayOf())
    }
  }
}
