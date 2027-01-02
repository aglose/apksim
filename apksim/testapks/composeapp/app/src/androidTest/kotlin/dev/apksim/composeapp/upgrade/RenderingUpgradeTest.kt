package dev.apksim.composeapp.upgrade

import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.content.res.Configuration
import android.graphics.*
import android.graphics.drawable.AnimatedVectorDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.media.Image
import android.media.ImageReader
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewOutlineProvider
import android.view.Window
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.apksim.composeapp.test.R
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * What android.graphics and the view system draw, read back by pixel: from a bitmap's canvas (Skia on the CPU), and from
 * the window's surface (HWUI) with PixelCopy. Expected values come from the documented geometry and equations.
 */
@RunWith(AndroidJUnit4::class)
class RenderingUpgradeTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val testContext: Context get() = instrumentation.context
  private lateinit var scenario: ActivityScenario<ComponentActivity>
  private lateinit var activity: Activity

  @Before
  fun launch() {
    scenario = ActivityScenario.launch(ComponentActivity::class.java)
    scenario.onActivity { activity = it }
  }

  @After
  fun close() = scenario.close()

  /** A white frame of [width] x [height] px in the middle of the window, with what [build] makes in it. */
  private fun <T : View> show(width: Int, height: Int, build: (Context) -> T): Pair<FrameLayout, T> {
    lateinit var frame: FrameLayout
    lateinit var view: T
    instrumentation.runOnMainSync {
      view = build(activity)
      frame = FrameLayout(activity).apply { setBackgroundColor(Color.WHITE) }
      frame.addView(view, view.layoutParams ?: FrameLayout.LayoutParams(width, height))
      val root = FrameLayout(activity)
      root.addView(frame, FrameLayout.LayoutParams(width, height, Gravity.CENTER))
      activity.setContentView(root)
    }
    await("layout") { frame.width == width && view.width > 0 }
    return frame to view
  }

  private fun await(what: String, condition: () -> Boolean) {
    val deadline = System.currentTimeMillis() + 10_000
    while (true) {
      var met = false
      instrumentation.runOnMainSync { met = condition() }
      if (met) return
      assertTrue("$what: not within 10 s", System.currentTimeMillis() < deadline)
      Thread.sleep(20)
    }
  }

  private fun onMain(block: () -> Unit) = instrumentation.runOnMainSync(block)

  /** Runs [check] on what [draw] gives on white, through a bitmap's canvas and then through the window. */
  private fun onBothCanvases(width: Int, height: Int, draw: (Canvas) -> Unit, check: (String, Bitmap) -> Unit) {
    val soft = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    soft.eraseColor(Color.WHITE)
    draw(Canvas(soft))
    check("bitmap canvas", soft)
    val (frame, _) = show(width, height) { DrawView(it, draw) }
    check("window", windowPixels(activity, frame))
  }

  private fun fill(color: Int) = Paint().apply { this.color = color }

  private fun smooth(color: Int) = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }

  @Test
  fun primitivesCoverTheirGeometry() {
    fun areaOf(draw: (Canvas) -> Unit, expected: Double, shape: String) =
      onBothCanvases(120, 120, draw) { where, shot -> assertNear("$shape area on $where", expected, shot.ink(), expected * 0.02) }

    onBothCanvases(120, 120, { it.drawRect(10f, 20f, 70f, 90f, fill(Color.BLACK)) }) { where, shot ->
      assertBounds(where, Rect(10, 20, 70, 90), shot.boundsOf { it != Color.WHITE })
      assertEquals(where, 60 * 70.0, shot.ink(), 0.0)
    }
    areaOf({ it.drawCircle(60f, 60f, 40f, smooth(Color.BLACK)) }, PI * 40 * 40, "circle")
    areaOf({ it.drawOval(10f, 30f, 110f, 90f, smooth(Color.BLACK)) }, PI * 50 * 30, "oval")
    areaOf({ it.drawRoundRect(10f, 10f, 110f, 90f, 20f, 20f, smooth(Color.BLACK)) }, 100.0 * 80 - (4 - PI) * 20 * 20, "round rect")
    val ring = smooth(Color.BLACK).apply { style = Paint.Style.STROKE; strokeWidth = 10f }
    areaOf({ it.drawCircle(60f, 60f, 40f, ring) }, PI * (45 * 45 - 35 * 35), "ring")
    val star = Path().apply {
      addCircle(60f, 60f, 50f, Path.Direction.CW)
      addCircle(60f, 60f, 30f, Path.Direction.CW)
      fillType = Path.FillType.EVEN_ODD
    }
    areaOf({ it.drawPath(star, smooth(Color.BLACK)) }, PI * (50 * 50 - 30 * 30), "even-odd path")

    // Angles run clockwise from three o'clock: the first 90 degrees are the bottom right quarter.
    onBothCanvases(120, 120, { it.drawArc(20f, 20f, 100f, 100f, 0f, 90f, true, smooth(Color.BLACK)) }) { where, shot ->
      assertNear("arc area on $where", PI * 40 * 40 / 4, shot.ink(), 30.0)
      assertBounds("arc on $where", Rect(60, 60, 100, 100), shot.boundsOf(::isInk), 1)
    }
    val line = fill(Color.BLACK).apply { strokeWidth = 8f }
    onBothCanvases(120, 120, {
      it.drawLine(20f, 20f, 60f, 20f, line)
      it.drawLine(20f, 60f, 60f, 60f, Paint(line).apply { strokeCap = Paint.Cap.SQUARE })
    }) { where, shot ->
      assertBounds("butt cap on $where", Rect(20, 16, 60, 24), Bitmap.createBitmap(shot, 0, 0, 120, 40).boundsOf(::isInk))
      assertBounds("square cap on $where", Rect(16, 16, 64, 24), Bitmap.createBitmap(shot, 0, 40, 120, 40).boundsOf(::isInk))
    }
  }

  @Test
  fun clipsIntersectExcludeAndAreRestored() {
    onBothCanvases(100, 100, { canvas ->
      val saved = canvas.save()
      canvas.clipRect(10, 10, 60, 60)
      canvas.save()
      canvas.clipRect(40, 40, 100, 100)
      canvas.drawColor(Color.RED)
      canvas.restore()
      canvas.clipOutRect(30, 30, 60, 60)
      canvas.drawColor(Color.BLUE)
      canvas.restoreToCount(saved)
      canvas.clipPath(Path().apply { moveTo(100f, 0f); lineTo(100f, 40f); lineTo(60f, 0f); close() })
      canvas.drawColor(Color.GREEN)
    }) { where, shot ->
      assertBounds("intersection on $where", Rect(40, 40, 60, 60), shot.boundsOf { it == Color.RED })
      assertBounds("outer clip on $where", Rect(10, 10, 60, 60), shot.boundsOf { it == Color.BLUE || it == Color.RED })
      assertPixel("clipped out on $where", Color.WHITE, shot, 35, 35)
      assertPixel("left of the clipped out part on $where", Color.BLUE, shot, 29, 45)
      assertPixel("inside the triangle on $where", Color.GREEN, shot, 92, 10)
      assertPixel("beyond the triangle's diagonal on $where", Color.WHITE, shot, 70, 30)
      assertPixel("outside every clip on $where", Color.WHITE, shot, 80, 80)
    }
  }

  /** Each mode's equation on premultiplied colours, as BlendMode documents it, in a layer that then goes over white. */
  @Test
  fun blendModesFollowTheirEquations() {
    val source = Color.argb(160, 200, 40, 90)
    val below = Color.argb(200, 30, 120, 240)
    val sa = 160 / 255.0
    val da = 200 / 255.0
    val union = sa + da - sa * da
    // (alpha, colour) from a channel's premultiplied source and destination.
    val modes = listOf<Triple<BlendMode, Double, (Double, Double) -> Double>>(
      Triple(BlendMode.CLEAR, 0.0) { _, _ -> 0.0 },
      Triple(BlendMode.SRC, sa) { s, _ -> s },
      Triple(BlendMode.SRC_OVER, union) { s, d -> s + d * (1 - sa) },
      Triple(BlendMode.DST_OVER, union) { s, d -> d + s * (1 - da) },
      Triple(BlendMode.SRC_IN, sa * da) { s, _ -> s * da },
      Triple(BlendMode.DST_IN, sa * da) { _, d -> d * sa },
      Triple(BlendMode.SRC_OUT, sa * (1 - da)) { s, _ -> s * (1 - da) },
      Triple(BlendMode.DST_OUT, da * (1 - sa)) { _, d -> d * (1 - sa) },
      Triple(BlendMode.SRC_ATOP, da) { s, d -> s * da + d * (1 - sa) },
      Triple(BlendMode.XOR, sa * (1 - da) + da * (1 - sa)) { s, d -> s * (1 - da) + d * (1 - sa) },
      Triple(BlendMode.PLUS, min(1.0, sa + da)) { s, d -> min(1.0, s + d) },
      Triple(BlendMode.MODULATE, sa * da) { s, d -> s * d },
      Triple(BlendMode.SCREEN, union) { s, d -> s + d - s * d },
      Triple(BlendMode.MULTIPLY, union) { s, d -> s * (1 - da) + d * (1 - sa) + s * d },
      Triple(BlendMode.DARKEN, union) { s, d -> s + d - max(s * da, d * sa) },
      Triple(BlendMode.LIGHTEN, union) { s, d -> s + d - min(s * da, d * sa) },
      Triple(BlendMode.DIFFERENCE, union) { s, d -> s + d - 2 * min(s * da, d * sa) },
      Triple(BlendMode.EXCLUSION, union) { s, d -> s + d - 2 * s * d },
    )
    fun expected(alpha: Double, blend: (Double, Double) -> Double): Int {
      fun channel(of: (Int) -> Int): Int {
        val premultiplied = blend(of(source) / 255.0 * sa, of(below) / 255.0 * da)
        return Math.round((premultiplied + 1 - alpha) * 255).toInt().coerceIn(0, 255)
      }
      return Color.rgb(channel(Color::red), channel(Color::green), channel(Color::blue))
    }
    onBothCanvases(modes.size * 10, 10, { canvas ->
      modes.forEachIndexed { i, (mode, _, _) ->
        canvas.saveLayer(i * 10f, 0f, i * 10f + 10, 10f, null)
        canvas.drawRect(i * 10f, 0f, i * 10f + 10, 10f, fill(below))
        canvas.drawRect(i * 10f, 0f, i * 10f + 10, 10f, fill(source).apply { blendMode = mode })
        canvas.restore()
      }
    }) { where, shot ->
      modes.forEachIndexed { i, (mode, alpha, blend) -> assertPixel("$mode on $where", expected(alpha, blend), shot, i * 10 + 5, 5) }
    }
  }

  /** A layer is composited once, so shapes that overlap in it do not show through each other; drawn straight they do. */
  @Test
  fun aLayersAlphaAppliesToTheWholeGroup() {
    val half = 128 / 255.0
    onBothCanvases(80, 80, { canvas ->
      canvas.saveLayerAlpha(0f, 0f, 80f, 40f, 128)
      canvas.drawRect(0f, 0f, 50f, 40f, fill(Color.RED))
      canvas.drawRect(30f, 0f, 80f, 40f, fill(Color.BLUE))
      canvas.restore()
      canvas.drawRect(0f, 40f, 50f, 80f, fill(Color.argb(128, 255, 0, 0)))
      canvas.drawRect(30f, 40f, 80f, 80f, fill(Color.argb(128, 0, 0, 255)))
    }) { where, shot ->
      val red = over(Color.RED, Color.WHITE, half)
      assertPixel("layer, red alone on $where", red, shot, 15, 20)
      assertPixel("layer, overlap on $where", over(Color.BLUE, Color.WHITE, half), shot, 40, 20)
      assertPixel("straight, red alone on $where", red, shot, 15, 60)
      assertPixel("straight, overlap on $where", over(Color.BLUE, red, half), shot, 40, 60)
    }
  }

  @Test
  fun colorFiltersTransformWhatIsDrawn() {
    val base = Color.rgb(200, 100, 50)
    val swap = ColorMatrix(floatArrayOf(
      0f, 0f, 1f, 0f, 0f,
      0f, .5f, 0f, 0f, 20f,
      1f, 0f, 0f, 0f, 0f,
      0f, 0f, 0f, 1f, 0f))
    // ColorMatrix.setSaturation's documented luminance weights.
    val gray = (200 * 0.213 + 100 * 0.715 + 50 * 0.072).toInt()
    val cases = listOf(
      ColorMatrixColorFilter(swap) to Color.rgb(50, 70, 200),
      ColorMatrixColorFilter(ColorMatrix().apply { setSaturation(0f) }) to Color.rgb(gray, gray, gray),
      LightingColorFilter(0x80FF00, 0x00000A) to Color.rgb(100, 100, 10),
      PorterDuffColorFilter(Color.GREEN, PorterDuff.Mode.SRC_IN) to Color.GREEN,
      BlendModeColorFilter(Color.rgb(128, 128, 128), BlendMode.MULTIPLY) to Color.rgb(100, 50, 25),
    )
    val picture = Bitmap.createBitmap(10, 10, Bitmap.Config.ARGB_8888).apply { eraseColor(base) }
    onBothCanvases(cases.size * 20, 20, { canvas ->
      cases.forEachIndexed { i, (filter, _) ->
        canvas.drawRect(i * 20f, 0f, i * 20f + 10, 20f, fill(base).apply { colorFilter = filter })
        canvas.drawBitmap(picture, i * 20f + 10, 0f, Paint().apply { colorFilter = filter })
      }
    }) { where, shot ->
      cases.forEachIndexed { i, (filter, expected) ->
        assertPixel("${filter.javaClass.simpleName} $i, shape on $where", expected, shot, i * 20 + 5, 5)
        assertPixel("${filter.javaClass.simpleName} $i, bitmap on $where", expected, shot, i * 20 + 15, 5)
      }
      assertPixel("below the filtered bitmap on $where", Color.WHITE, shot, 15, 15)
    }
  }

  @Test
  fun gradientsInterpolateAndTile() {
    fun gray(t: Double) = Math.round(255 * t).toInt().let { Color.rgb(it, it, it) }
    // A pixel's colour is the gradient's at its centre; the window may add a dither of a step.
    onBothCanvases(200, 60, { canvas ->
      listOf(Shader.TileMode.CLAMP, Shader.TileMode.REPEAT, Shader.TileMode.MIRROR).forEachIndexed { row, mode ->
        val ramp = Paint().apply { shader = LinearGradient(0f, 0f, 50f, 0f, Color.BLACK, Color.WHITE, mode) }
        canvas.drawRect(0f, row * 20f, 200f, row * 20f + 20, ramp)
      }
    }) { where, shot ->
      for (x in listOf(5, 25, 45)) for (row in 0..2) assertPixel("ramp $row on $where", gray((x + .5) / 50), shot, x, row * 20 + 10, 5)
      assertPixel("clamp on $where", Color.WHITE, shot, 120, 10)
      assertPixel("repeat on $where", gray(10.5 / 50), shot, 60, 30, 5)
      assertPixel("mirror on $where", gray(1 - 10.5 / 50), shot, 60, 50, 5)
      assertPixel("mirror, second turn on $where", gray(10.5 / 50), shot, 110, 50, 5)
    }
    onBothCanvases(101, 101, { canvas ->
      canvas.drawPaint(Paint().apply {
        shader = RadialGradient(50.5f, 50.5f, 50f, intArrayOf(Color.RED, Color.RED, Color.BLUE), floatArrayOf(0f, .4f, 1f), Shader.TileMode.CLAMP)
      })
    }) { where, shot ->
      assertPixel("centre on $where", Color.RED, shot, 50, 50)
      for ((x, y) in listOf(85 to 50, 15 to 50, 50 to 85, 50 to 15)) {
        assertPixel("35 of 50 out on $where", Color.rgb(128, 0, 128), shot, x, y, 5)
      }
      assertPixel("beyond the radius on $where", Color.BLUE, shot, 2, 2)
    }
    onBothCanvases(101, 101, { canvas ->
      canvas.drawPaint(Paint().apply { shader = SweepGradient(50.5f, 50.5f, Color.BLACK, Color.WHITE) })
    }) { where, shot ->
      // Clockwise from three o'clock.
      for ((x, y) in listOf(80 to 90, 20 to 90, 10 to 30, 90 to 10)) {
        val turn = Math.atan2(y - 50.0, x - 50.0) / (2 * PI)
        assertPixel("sweep on $where", gray(if (turn < 0) turn + 1 else turn), shot, x, y, 5)
      }
    }
  }

  @Test
  fun bitmapsScaleByFilterDensityAndMatrix() {
    val two = Bitmap.createBitmap(intArrayOf(Color.BLACK, Color.WHITE), 2, 1, Bitmap.Config.ARGB_8888)
    onBothCanvases(80, 20, { canvas ->
      canvas.drawBitmap(two, null, Rect(0, 0, 80, 10), Paint().apply { isFilterBitmap = false })
      canvas.drawBitmap(two, null, Rect(0, 10, 80, 20), Paint().apply { isFilterBitmap = true })
    }) { where, shot ->
      assertPixel("nearest, left of the middle on $where", Color.BLACK, shot, 38, 5)
      assertPixel("nearest, right of the middle on $where", Color.WHITE, shot, 41, 5)
      // Texel centres are at 20 and 60; between them the colour is linear, beyond them it is the edge's.
      assertPixel("bilinear, left edge on $where", Color.BLACK, shot, 10, 15)
      for (x in listOf(30, 40, 50)) {
        val v = Math.round(255 * (x + .5 - 20) / 40).toInt()
        assertPixel("bilinear on $where", Color.rgb(v, v, v), shot, x, 15, 6)
      }
      assertPixel("bilinear, right edge on $where", Color.WHITE, shot, 70, 15)
    }

    val arrow = Bitmap.createBitmap(10, 10, Bitmap.Config.ARGB_8888).apply {
      eraseColor(Color.GREEN)
      setPixel(0, 0, Color.RED)
      density = 160
    }
    val target = Bitmap.createBitmap(40, 40, Bitmap.Config.ARGB_8888).apply { density = 320 }
    Canvas(target).drawBitmap(arrow, 5f, 5f, Paint().apply { isFilterBitmap = false })
    assertBounds("a 160 dpi bitmap on a 320 dpi canvas", Rect(5, 5, 25, 25), target.boundsOf { it != 0 })
    assertPixel("its top left corner", Color.RED, target, 5, 5)
    assertPixel("past its first pixel, twice as big", Color.GREEN, target, 8, 8)

    val turned = Bitmap.createBitmap(arrow, 0, 0, 10, 10, Matrix().apply { setRotate(90f) }, false)
    assertEquals("a quarter turn clockwise takes the top left to the top right", hex(Color.RED), hex(turned.getPixel(9, 0)))
    assertEquals(hex(Color.GREEN), hex(turned.getPixel(0, 0)))
  }

  @Test
  fun bitmapConfigsKeepTheirPrecision() {
    val color = Color.rgb(0x93, 0x57, 0xD1)
    fun drawn(config: Bitmap.Config) = Bitmap.createBitmap(4, 4, config).also { Canvas(it).drawColor(color) }
    val rgb565 = drawn(Bitmap.Config.RGB_565).getPixel(1, 1)
    assertColor("565", color, rgb565, 8)
    for (channel in listOf<(Int) -> Int>(Color::red, Color::blue)) {
      val v = channel(rgb565)
      assertEquals("five bits, the high ones repeated in the low ones", v shr 3 shl 3 or (v shr 5), v)
    }
    assertColor("F16", color, drawn(Bitmap.Config.RGBA_F16).getPixel(1, 1), 1)
    // Above 1.0 only a float bitmap can hold it.
    val extended = Bitmap.createBitmap(1, 1, Bitmap.Config.RGBA_F16, true, ColorSpace.get(ColorSpace.Named.LINEAR_EXTENDED_SRGB))
    extended.eraseColor(Color.pack(2.5f, .5f, 0f, 1f, ColorSpace.get(ColorSpace.Named.LINEAR_EXTENDED_SRGB)))
    assertEquals(2.5f, extended.getColor(0, 0).red(), .01f)

    // An alpha mask takes the paint's colour.
    val mask = Bitmap.createBitmap(10, 10, Bitmap.Config.ALPHA_8)
    Canvas(mask).drawRect(0f, 0f, 5f, 10f, fill(Color.BLACK))
    val (frame, _) = show(40, 20) {
      DrawView(it) { canvas ->
        canvas.drawBitmap(mask, 0f, 0f, fill(Color.MAGENTA))
      }
    }
    val shot = windowPixels(activity, frame)
    assertPixel("mask", Color.MAGENTA, shot, 2, 5)
    assertPixel("outside the mask", Color.WHITE, shot, 7, 5)
  }

  @Test
  fun wideGamutColorsConvertToTheBitmapsColorSpace() {
    val p3 = ColorSpace.get(ColorSpace.Named.DISPLAY_P3)
    val inGamut = Color.valueOf(.5f, .4f, .3f, 1f, p3)
    val expected = inGamut.convert(ColorSpace.get(ColorSpace.Named.SRGB)).toArgb()
    val srgb = Bitmap.createBitmap(20, 10, Bitmap.Config.ARGB_8888)
    Canvas(srgb).drawRect(0f, 0f, 10f, 10f, Paint().apply { setColor(inGamut.pack()) })
    val wide = Bitmap.createBitmap(10, 10, Bitmap.Config.ARGB_8888, true, p3)
    wide.eraseColor(Color.pack(1f, 0f, 0f, 1f, p3))
    assertEquals(1f, wide.getColor(3, 3).convert(p3).red(), .01f)
    Canvas(srgb).drawBitmap(wide, 10f, 0f, null)
    assertPixel("a P3 paint in sRGB", expected, srgb, 5, 5)
    assertPixel("P3's red, clipped to sRGB", Color.RED, srgb, 15, 5)
    // And the other way: sRGB's red is inside P3, (0.917, 0.2, 0.139) there.
    val red = Color.valueOf(Color.RED).convert(p3)
    Canvas(wide).drawColor(Color.RED)
    for (i in 0..2) assertEquals("channel $i of sRGB red in P3", red.getComponent(i), wide.getColor(3, 3).getComponent(i), .02f)
  }

  /** 60 x 40: red, green, blue and white quarters. */
  private fun quartersPng(): ByteArray {
    val picture = Bitmap.createBitmap(60, 40, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(picture)
    canvas.drawRect(0f, 0f, 30f, 20f, fill(Color.RED))
    canvas.drawRect(30f, 0f, 60f, 20f, fill(Color.GREEN))
    canvas.drawRect(0f, 20f, 30f, 40f, fill(Color.BLUE))
    canvas.drawRect(30f, 20f, 60f, 40f, fill(Color.WHITE))
    return ByteArrayOutputStream().also { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
  }

  @Test
  fun imageDecoderScalesCropsAndPostProcesses() {
    val source = ImageDecoder.createSource(ByteBuffer.wrap(quartersPng()))
    var info: ImageDecoder.ImageInfo? = null
    val decoded = ImageDecoder.decodeBitmap(source) { decoder, header, _ ->
      info = header
      decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
      decoder.isMutableRequired = true
      decoder.setTargetSize(120, 80)
      decoder.crop = Rect(40, 20, 120, 80) // in the scaled picture
      decoder.setPostProcessor { canvas ->
        assertEquals(80, canvas.width)
        canvas.drawRect(0f, 0f, 10f, 10f, fill(Color.BLACK))
        PixelFormat.OPAQUE
      }
    }
    assertEquals("image/png", info!!.mimeType)
    assertEquals(60, info!!.size.width)
    assertEquals(40, info!!.size.height)
    assertEquals(80, decoded.width)
    assertEquals(60, decoded.height)
    assertTrue(decoded.isMutable)
    assertFalse("the post processor said opaque", decoded.hasAlpha())
    assertPixel("post processed", Color.BLACK, decoded, 5, 5)
    assertPixel("red, left of x 60 in the scaled picture", Color.RED, decoded, 15, 10)
    assertPixel("green", Color.GREEN, decoded, 24, 10)
    assertPixel("blue", Color.BLUE, decoded, 15, 24)
    assertPixel("white", Color.WHITE, decoded, 24, 24)
    val sampled = ImageDecoder.decodeBitmap(source) { decoder, _, _ ->
      decoder.setTargetSampleSize(4)
      decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
    }
    assertEquals(15, sampled.width)
    assertEquals(10, sampled.height)
    assertPixel("sampled", Color.BLUE, sampled, 3, 7)
  }

  @Test
  fun runtimeShaderDrawsItsUniformsAndInputs() {
    val shader = RuntimeShader("""
      uniform float2 size;
      uniform float threshold;
      layout(color) uniform half4 tint;
      uniform shader picture;
      half4 main(float2 p) {
        if (p.x / size.x < threshold) return tint;
        return picture.eval(p).bgra;
      }
    """)
    val (frame, view) = show(100, 40) { context ->
      shader.setFloatUniform("size", 100f, 40f)
      shader.setFloatUniform("threshold", .3f)
      shader.setColorUniform("tint", Color.rgb(10, 180, 90))
      shader.setInputShader("picture", LinearGradient(0f, 0f, 0f, 40f, Color.RED, Color.RED, Shader.TileMode.CLAMP))
      DrawView(context) { it.drawRect(0f, 0f, 100f, 40f, Paint().apply { this.shader = shader }) }
    }
    var shot = windowPixels(activity, frame)
    assertPixel("tint", Color.rgb(10, 180, 90), shot, 28, 20)
    assertPixel("the input, red and blue swapped", Color.BLUE, shot, 32, 20)
    onMain {
      shader.setFloatUniform("threshold", .8f)
      shader.setColorUniform("tint", Color.rgb(250, 120, 0))
      view.invalidate()
    }
    shot = windowPixels(activity, frame)
    assertPixel("the new tint up to the new threshold", Color.rgb(250, 120, 0), shot, 78, 20)
    assertPixel("the input", Color.BLUE, shot, 82, 20)
    assertThrows(IllegalArgumentException::class.java) { RuntimeShader("half4 main(float2 p) { return nothing; }") }
  }

  /** The standard normal distribution. */
  private fun normal(x: Double): Double {
    // Abramowitz and Stegun 26.2.17, good to 1e-7.
    val t = 1 / (1 + .2316419 * abs(x))
    val tail = exp(-x * x / 2) / Math.sqrt(2 * PI) *
      t * (.319381530 + t * (-.356563782 + t * (1.781477937 + t * (-1.821255978 + t * 1.330274429))))
    return if (x >= 0) 1 - tail else tail
  }

  /** A blurred step is the normal distribution's S-curve. HWUI's sigma for a radius r is 0.57735 r + 0.5. */
  @Test
  fun blurEffectSpreadsAnEdgeAsAGaussian() {
    val (frame, view) = show(200, 80) { context ->
      DrawView(context) {
        it.drawColor(Color.WHITE)
        it.drawRect(0f, 0f, 100f, 80f, fill(Color.BLACK))
      }.apply { setRenderEffect(RenderEffect.createBlurEffect(20f, 20f, Shader.TileMode.CLAMP)) }
    }
    val blurred = windowPixels(activity, frame)
    val sigma = .57735 * 20 + .5
    for (x in listOf(40, 76, 88, 94, 99, 106, 112, 124, 160)) {
      val expected = 255 * normal((x + .5 - 100) / sigma)
      assertNear("blurred edge at $x", expected, Color.green(blurred.getPixel(x, 40)).toDouble(), 8.0)
    }
    onMain { view.setRenderEffect(null) }
    val sharp = windowPixelsOnce(activity, frame) { distance(it.getPixel(101, 40), Color.WHITE) <= ROUNDING }
    assertPixel("sharp again", Color.BLACK, sharp, 98, 40)
    assertPixel("sharp again", Color.WHITE, sharp, 101, 40)
  }

  @Test
  fun renderEffectsShadeAndChainAViewsOwnDrawing() {
    val invert = RuntimeShader("""
      uniform shader content;
      uniform float shift;
      half4 main(float2 p) {
        half4 c = content.eval(p + float2(shift, 0));
        return half4(c.a - c.rgb, c.a);
      }
    """).apply { setFloatUniform("shift", 20f) }
    val (frame, view) = show(100, 60) { context ->
      FrameLayout(context).apply {
        addView(View(context).apply { setBackgroundColor(Color.RED) }, FrameLayout.LayoutParams(50, 60))
        addView(View(context).apply { setBackgroundColor(Color.BLUE) }, FrameLayout.LayoutParams(50, 60, Gravity.END))
        setRenderEffect(RenderEffect.createRuntimeShaderEffect(invert, "content"))
      }
    }
    var shot = windowPixels(activity, frame)
    assertPixel("red, inverted, 20 px further left", Color.CYAN, shot, 27, 30)
    assertPixel("blue, inverted, from x 30", Color.YELLOW, shot, 33, 30)
    onMain {
      // Offset first, then the filter: the right half moves out, and what is left behind shows the frame's white.
      val half = ColorMatrixColorFilter(ColorMatrix().apply { setScale(.5f, .5f, .5f, 1f) })
      view.setRenderEffect(RenderEffect.createColorFilterEffect(half, RenderEffect.createOffsetEffect(0f, 25f)))
    }
    shot = windowPixelsOnce(activity, frame) { distance(it.getPixel(20, 20), Color.WHITE) <= ROUNDING }
    assertPixel("uncovered by the offset", Color.WHITE, shot, 20, 20)
    assertPixel("moved and dimmed red", Color.rgb(128, 0, 0), shot, 20, 30)
    assertPixel("moved and dimmed blue", Color.rgb(0, 0, 128), shot, 70, 50)
  }

  /**
   * The light is above the window's middle, so a raised view's shadow is even at its sides and heavier below. It is no
   * darker than the theme's two shadow alphas together, and half as dark for a shadow colour of half the alpha.
   */
  @Test
  fun elevationCastsAShadowOfTheOutline() {
    val (frame, card) = show(160, 160) { context ->
      View(context).apply {
        layoutParams = FrameLayout.LayoutParams(80, 80, Gravity.CENTER)
        background = GradientDrawable().apply { setColor(Color.WHITE); cornerRadius = 40f }
        elevation = 16f
      }
    }
    fun shade(shot: Bitmap, x: Int, y: Int) = 255 - Color.green(shot.getPixel(x, y))
    var shot = windowPixels(activity, frame)
    val below = shade(shot, 80, 124)
    val strongest = 255 * themeShadowAlpha(activity)
    assertTrue("below the card: $below of $strongest", below >= 10 && below <= strongest + 1)
    assertTrue("heavier below ($below) than above (${shade(shot, 80, 35)})", below > shade(shot, 80, 35))
    assertNear("as dark at both sides", shade(shot, 36, 80).toDouble(), shade(shot, 123, 80).toDouble(), 4.0)
    assertTrue("a round outline leaves the corner lighter", shade(shot, 119, 121) < below)
    assertPixel("the card itself", Color.WHITE, shot, 80, 80)
    assertPixel("far from it", Color.WHITE, shot, 4, 4)

    val half = Color.argb(128, 0, 0, 0)
    onMain { card.outlineSpotShadowColor = half; card.outlineAmbientShadowColor = half }
    assertNear("half the alpha", below / 2.0, shade(windowPixels(activity, frame), 80, 124).toDouble(), 2.0)
    onMain { card.outlineSpotShadowColor = Color.RED; card.outlineAmbientShadowColor = Color.RED }
    shot = windowPixels(activity, frame)
    val red = shot.getPixel(80, 124)
    assertTrue("a red shadow: ${hex(red)}", Color.red(red) > 245 && Color.green(red) < 245 && Color.blue(red) < 245)

    onMain { card.outlineProvider = null }
    shot = windowPixels(activity, frame)
    assertPixel("no outline, no shadow", Color.WHITE, shot, 80, 124, 0)
    onMain { card.outlineProvider = ViewOutlineProvider.BACKGROUND; card.elevation = 0f }
    shot = windowPixels(activity, frame)
    assertPixel("no elevation, no shadow", Color.WHITE, shot, 80, 124, 0)
    onMain { card.translationZ = 16f }
    shot = windowPixelsOnce(activity, frame) { Color.green(it.getPixel(80, 124)) < 245 }
    assertTrue("translationZ raises it too", Color.green(shot.getPixel(80, 124)) < 245)
  }

  @Test
  fun viewsClipToTheirRoundOutline() {
    val (frame, view) = show(100, 100) { context ->
      FrameLayout(context).apply {
        outlineProvider = object : ViewOutlineProvider() {
          override fun getOutline(view: View, outline: Outline) = outline.setRoundRect(0, 0, 100, 100, 30f)
        }
        clipToOutline = true
        addView(View(context).apply { setBackgroundColor(Color.BLACK) })
      }
    }
    val rounded = windowPixels(activity, frame)
    assertNear("area", 100.0 * 100 - (4 - PI) * 30 * 30, rounded.ink(), 60.0)
    // The arc crosses the diagonal 30 (1 - 1/sqrt 2) = 8.8 px in from each side.
    for ((near, far) in listOf(7 to 11, 92 to 88)) {
      assertPixel("outside the arc", Color.WHITE, rounded, near, near)
      assertPixel("inside the arc", Color.BLACK, rounded, far, far)
    }
    onMain { view.clipToOutline = false }
    assertEquals("the whole square", 100.0 * 100, windowPixels(activity, frame).ink(), 0.0)
  }

  /** Each property change asks for its own frame: the test invalidates nothing after it. */
  @Test
  fun viewPropertiesTransformAndFadeWithoutRedrawing() {
    lateinit var quarters: DrawView
    val (frame, holder) = show(200, 200) { context ->
      quarters = DrawView(context) {
        it.drawColor(Color.BLUE)
        it.drawRect(0f, 0f, 20f, 20f, fill(Color.RED))
      }
      FrameLayout(context).apply { addView(quarters, FrameLayout.LayoutParams(40, 40).apply { leftMargin = 80; topMargin = 80 }) }
    }
    fun shotWith(x: Int, y: Int, color: Int) =
      windowPixelsOnce(activity, frame) { distance(it.getPixel(x, y), color) <= ROUNDING }
    assertBounds("red at first", Rect(80, 80, 100, 100), windowPixels(activity, frame).boundsOf { it == Color.RED })
    val draws = quarters.draws
    onMain { quarters.rotation = 90f }
    assertBounds("red after a quarter turn clockwise", Rect(100, 80, 120, 100), shotWith(110, 90, Color.RED).boundsOf { distance(it, Color.RED) < 64 }, 1)
    onMain { quarters.rotation = 0f; quarters.pivotX = 0f; quarters.pivotY = 0f; quarters.scaleX = 2f; quarters.scaleY = .5f }
    val scaled = shotWith(150, 90, Color.BLUE)
    assertBounds("scaled about the top left", Rect(80, 80, 160, 100), scaled.boundsOf { it != Color.WHITE })
    assertBounds("red, scaled", Rect(80, 80, 120, 90), scaled.boundsOf { it == Color.RED })
    onMain { quarters.scaleX = 1f; quarters.scaleY = 1f; quarters.translationX = -30f; quarters.translationY = 12f; quarters.alpha = .4f }
    val moved = shotWith(55, 97, over(Color.RED, Color.WHITE, .4))
    assertBounds("moved", Rect(50, 92, 90, 132), moved.boundsOf { it != Color.WHITE })
    assertPixel("faded red", over(Color.RED, Color.WHITE, .4), moved, 55, 97)
    assertPixel("faded blue", over(Color.BLUE, Color.WHITE, .4), moved, 80, 120)
    assertEquals("a property change alone does not call onDraw", draws, quarters.draws)
    assertEquals(200, holder.width)
  }

  /** A group with alpha is one layer, unless it says its children do not overlap; a layer's paint filters all of it. */
  @Test
  fun groupAlphaAndLayerPaintsApplyToTheWholeSubtree() {
    class Group(context: Context, private val overlapping: Boolean) : FrameLayout(context) {
      override fun hasOverlappingRendering() = overlapping
    }
    fun build(context: Context, overlapping: Boolean) = Group(context, overlapping).apply {
      addView(View(context).apply { setBackgroundColor(Color.RED) }, FrameLayout.LayoutParams(60, 40))
      addView(View(context).apply { setBackgroundColor(Color.BLUE) }, FrameLayout.LayoutParams(60, 40, Gravity.END))
      alpha = .5f
    }
    lateinit var grouped: Group
    val (frame, _) = show(100, 80) { context ->
      FrameLayout(context).apply {
        grouped = build(context, true)
        addView(grouped, FrameLayout.LayoutParams(100, 40))
        addView(build(context, false), FrameLayout.LayoutParams(100, 40).apply { topMargin = 40 })
      }
    }
    val shot = windowPixels(activity, frame)
    val red = over(Color.RED, Color.WHITE, .5)
    assertPixel("grouped, red", red, shot, 20, 20)
    assertPixel("grouped, overlap", over(Color.BLUE, Color.WHITE, .5), shot, 50, 20)
    assertPixel("each alone, red", red, shot, 20, 60)
    assertPixel("each alone, overlap", over(Color.BLUE, red, .5), shot, 50, 60)
    onMain {
      grouped.alpha = 1f
      grouped.setLayerType(View.LAYER_TYPE_HARDWARE, Paint().apply {
        colorFilter = ColorMatrixColorFilter(ColorMatrix().apply { setSaturation(0f) })
      })
    }
    val gray = windowPixels(activity, frame)
    assertPixel("red without its saturation", Color.rgb(54, 54, 54), gray, 20, 20)
    assertPixel("blue without its saturation", Color.rgb(18, 18, 18), gray, 80, 20)
  }

  @Test
  fun onlyTheInvalidatedViewIsDrawnAgain() {
    var color = Color.RED
    lateinit var changing: DrawView
    lateinit var still: DrawView
    val (frame, _) = show(100, 50) { context ->
      changing = DrawView(context) { it.drawColor(color) }
      still = DrawView(context) { it.drawColor(Color.GRAY) }
      LinearLayout(context).apply {
        addView(changing, LinearLayout.LayoutParams(50, 50))
        addView(still, LinearLayout.LayoutParams(50, 50))
      }
    }
    assertPixel("first", Color.RED, windowPixels(activity, frame), 25, 25)
    val before = changing.draws to still.draws
    onMain { color = Color.GREEN }
    assertPixel("a new colour nobody invalidated for", Color.RED, windowPixels(activity, frame), 25, 25)
    onMain { changing.invalidate() }
    val shot = windowPixels(activity, frame)
    assertPixel("invalidated", Color.GREEN, shot, 25, 25)
    assertPixel("its sibling", Color.GRAY, shot, 75, 25)
    assertEquals("draws of the invalidated view", before.first + 1, changing.draws)
    assertEquals("draws of its sibling", before.second, still.draws)
  }

  /**
   * A renderer of the test's own, with RenderNodes it records, into an ImageReader. The image's bytes go through a bitmap:
   * apksim on Android 16 has them as BGRA in both, so the plane's documented RGBA order is not checked.
   */
  @Test
  fun hardwareRendererDrawsRenderNodesIntoASurface() {
    val reader = ImageReader.newInstance(100, 100, PixelFormat.RGBA_8888, 3)
    val child = RenderNode("child").apply { setPosition(10, 10, 50, 50) }
    child.beginRecording().drawColor(Color.BLUE)
    child.endRecording()
    val root = RenderNode("root").apply { setPosition(0, 0, 100, 100) }
    root.beginRecording().apply {
      drawColor(Color.WHITE)
      drawRenderNode(child)
      drawRect(60f, 60f, 70f, 70f, fill(Color.RED))
    }
    root.endRecording()
    val renderer = HardwareRenderer()
    try {
      renderer.setSurface(reader.surface)
      renderer.setContentRoot(root)
      fun frame(): Bitmap {
        val result = renderer.createRenderRequest().setWaitForPresent(true).syncAndDraw()
        assertEquals("syncAndDraw", HardwareRenderer.SYNC_OK, result)
        var image: Image? = null
        val deadline = System.currentTimeMillis() + 10_000
        while (image == null && System.currentTimeMillis() < deadline) {
          image = reader.acquireNextImage()
          if (image == null) Thread.sleep(10)
        }
        return image!!.use {
          val plane = it.planes[0]
          val stride = plane.rowStride / plane.pixelStride
          val padded = Bitmap.createBitmap(stride, 100, Bitmap.Config.ARGB_8888)
          // The last row may end at its last pixel.
          val bytes = ByteBuffer.allocate(plane.rowStride * 100)
          bytes.put(plane.buffer)
          bytes.rewind()
          padded.copyPixelsFromBuffer(bytes)
          Bitmap.createBitmap(padded, 0, 0, 100, 100)
        }
      }
      var shot = frame()
      assertBounds("child", Rect(10, 10, 50, 50), shot.boundsOf { it == Color.BLUE })
      assertBounds("drawn after it", Rect(60, 60, 70, 70), shot.boundsOf { it == Color.RED })
      // The child's properties change; nothing is recorded again.
      child.setTranslationX(30f)
      child.setAlpha(.5f)
      child.setClipRect(Rect(0, 0, 40, 10))
      assertTrue(child.hasDisplayList())
      shot = frame()
      val faded = over(Color.BLUE, Color.WHITE, .5)
      assertBounds("child, moved and clipped", Rect(40, 10, 80, 20), shot.boundsOf { distance(it, faded) <= ROUNDING })
      assertPixel("red still there", Color.RED, shot, 65, 65)
      child.discardDisplayList()
      assertFalse(child.hasDisplayList())
    } finally {
      renderer.destroy()
      reader.close()
    }
  }

  @Test
  fun vectorsDrawTheirGroupsTrimsAndTint() {
    fun load(id: Int): Drawable = testContext.resources.getDrawable(id, testContext.resources.newTheme())!!.mutate()
    val vector = load(R.drawable.upg_rendering_vector).apply { setBounds(0, 0, 100, 100) }
    val still = Bitmap.createBitmap(100, 100, Bitmap.Config.ARGB_8888)
    vector.draw(Canvas(still))
    assertBounds("the square", Rect(0, 0, 50, 50), still.boundsOf { it == Color.RED })
    // A bar 50 x 20 along the top of the right quarter; a quarter turn puts it along that quarter's right side.
    assertBounds("the turned bar", Rect(80, 0, 100, 50), still.boundsOf { it == Color.GREEN }, 1)
    assertBounds("the first half of the stroke", Rect(0, 70, 50, 90), still.boundsOf { it == Color.BLUE }, 1)
    vector.setTint(Color.MAGENTA)
    still.eraseColor(0)
    vector.draw(Canvas(still))
    assertPixel("tinted", Color.MAGENTA, still, 20, 20)
    assertPixel("not painted", Color.TRANSPARENT, still, 60, 60)

    val slide = load(R.drawable.upg_rendering_slide) as AnimatedVectorDrawable
    val (frame, _) = show(100, 100) { ImageView(it).apply { setImageDrawable(slide) } }
    val first = windowPixels(activity, frame)
    assertBounds("an animated vector's first frame", Rect(0, 25, 50, 75), first.boundsOf { distance(it, Color.RED) <= ROUNDING }, 1)
    assertFalse(slide.isRunning)
  }

  /** An animator seeked by hand, so no clock is involved: each step asks for its frame, whose pixels are the interpolated values. */
  @Test
  fun animatorFramesDrawTheirInterpolatedValues() {
    val (frame, view) = show(200, 40) { View(it).apply { layoutParams = FrameLayout.LayoutParams(20, 40) } }
    val move = ObjectAnimator.ofFloat(view, View.TRANSLATION_X, 0f, 160f).setDuration(1000)
    move.interpolator = null // linear
    val tint = ValueAnimator.ofArgb(Color.BLACK, Color.rgb(0, 0, 200)).setDuration(1000)
    tint.interpolator = null
    tint.addUpdateListener { view.setBackgroundColor(it.animatedValue as Int) }
    for (step in listOf(0, 1, 2, 3, 4)) {
      onMain {
        move.setCurrentFraction(step / 4f)
        tint.setCurrentFraction(step / 4f)
      }
      // ArgbEvaluator interpolates in linear light, with a 2.2 power.
      val blue = Math.round(200 * Math.pow(step / 4.0, 1 / 2.2)).toInt()
      val color = Color.rgb(0, 0, blue)
      val shot = windowPixelsOnce(activity, frame) { distance(it.getPixel(step * 40 + 10, 20), color) <= ROUNDING }
      assertBounds("at $step/4", Rect(step * 40, 0, step * 40 + 20, 40), shot.boundsOf { it != Color.WHITE })
      assertPixel("colour at $step/4", color, shot, step * 40 + 10, 20)
    }
  }

  private fun textShot(width: Int, height: Int, text: String, x: Float, baseline: Float, paint: Paint): Bitmap {
    val shot = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    shot.eraseColor(Color.WHITE)
    Canvas(shot).drawText(text, x, baseline, paint)
    return shot
  }

  @Test
  fun textStandsOnItsBaselineInItsColorWeightAndSpacing() {
    val paint = smooth(Color.BLACK).apply { textSize = 80f; typeface = Typeface.create("sans-serif", Typeface.NORMAL) }
    val regular = textShot(300, 140, "HI", 20f, 100f, paint)
    val bounds = Rect().also { paint.getTextBounds("HI", 0, 2, it) }
    bounds.offset(20, 100)
    val ink = regular.boundsOf(::isInk)
    assertBounds("ink where getTextBounds says", bounds, ink, 1)
    assertEquals("H stands on the baseline", 100, ink.bottom)
    val descender = textShot(300, 140, "p", 20f, 100f, paint).boundsOf(::isInk)
    assertTrue("p goes below it: ${descender.bottom}", descender.bottom in 110..125)

    val bold = Paint(paint).apply { typeface = Typeface.create(Typeface.create("sans-serif", Typeface.NORMAL), 700, false) }
    val boldShot = textShot(300, 140, "HI", 20f, 100f, bold)
    assertTrue("bold has more ink: ${boldShot.ink()} and ${regular.ink()}", boldShot.ink() > regular.ink() * 1.25)
    assertNear("at the same height", ink.height().toDouble(), boldShot.boundsOf(::isInk).height().toDouble(), 1.0)

    // The gap between two stems grows by the spacing, in ems.
    fun stems(shot: Bitmap): Int {
      val row = (0 until shot.width).filter { isInk(shot.getPixel(it, 70)) }
      return row.zipWithNext().first { (a, b) -> b > a + 1 }.second - row.first()
    }
    val spaced = Paint(paint).apply { letterSpacing = .5f }
    val wider = stems(textShot(300, 140, "II", 20f, 100f, spaced)) - stems(textShot(300, 140, "II", 20f, 100f, paint))
    assertNear("half an em of 80 px", 40.0, wider.toDouble(), 1.0)

    val colored = textShot(300, 140, "I", 20f, 100f, Paint(paint).apply { color = Color.rgb(200, 30, 90) })
    val stem = colored.boundsOf { it != Color.WHITE }
    assertPixel("inside the stem", Color.rgb(200, 30, 90), colored, stem.centerX(), stem.centerY())

    val shadowed = Paint(paint).apply { setShadowLayer(1f, 60f, 10f, Color.RED) }
    val shadow = textShot(300, 140, "I", 20f, 100f, shadowed).boundsOf { Color.red(it) > 200 && Color.green(it) < 128 }
    val letter = textShot(300, 140, "I", 20f, 100f, paint).boundsOf(::isInk).apply { offset(60, 10) }
    assertBounds("the shadow is the letter, moved", letter, shadow, 1)

    // A face is drawn in its own colours, not the paint's.
    val emoji = textShot(140, 140, "\uD83D\uDE00", 10f, 100f, paint)
    val yellow = (0 until 140).sumOf { y -> (0 until 140).count { x -> emoji.getPixel(x, y).let { Color.red(it) > 200 && Color.green(it) > 150 && Color.blue(it) < 120 } } }
    assertTrue("a mostly yellow face: $yellow px", yellow > 2000)
  }

  @Test
  fun textViewsKeepLineHeightAndScaleSmallTextMoreThanLarge() {
    val (frame, _) = show(200, 400) { context ->
      TextView(context).apply {
        text = "H\nH\nH"
        setTextSize(TypedValue.COMPLEX_UNIT_PX, 40f)
        setTextColor(Color.BLACK)
        lineHeight = 90
      }
    }
    val shot = windowPixels(activity, frame)
    fun rowHasInk(y: Int) = (0 until shot.width).any { isInk(shot.getPixel(it, y)) }
    val baselines = (1 until shot.height).filter { !rowHasInk(it) && rowHasInk(it - 1) }
    assertEquals("three lines of text: $baselines", 3, baselines.size)
    assertEquals(90, baselines[1] - baselines[0])
    assertEquals(90, baselines[2] - baselines[1])

    /** A capital's height in px at [sp] in a context with this font scale. */
    fun capital(sp: Float, scale: Float): Int {
      val config = Configuration(activity.resources.configuration).apply { fontScale = scale }
      val scaled = activity.createConfigurationContext(config)
      val (box, _) = show(400, 400) {
        TextView(scaled).apply { text = "H"; setTextSize(TypedValue.COMPLEX_UNIT_SP, sp); setTextColor(Color.BLACK) }
      }
      return windowPixels(activity, box).boundsOf(::isInk).height()
    }
    // Since Android 14 a font scale of 2 doubles text up to 12 sp and leaves 100 sp as it is.
    assertNear("12 sp doubles", 2.0 * capital(12f, 1f), capital(12f, 2f).toDouble(), 1.0)
    assertEquals("100 sp stays", capital(100f, 1f), capital(100f, 2f))
  }

  /** The same scrolled list in the window's surface, in UiAutomation's screenshot and drawn to a bitmap. */
  @Test
  fun aScrolledViewLooksTheSameInEverySnapshot() {
    val colors = List(20) { Color.rgb(250 - it * 10, 20 + it * 11, (it * 67) % 256) }
    val (frame, scroll) = show(120, 200) { context ->
      ScrollView(context).apply {
        isVerticalScrollBarEnabled = false
        addView(LinearLayout(context).apply {
          orientation = LinearLayout.VERTICAL
          colors.forEach { color -> addView(View(context).apply { setBackgroundColor(color) }, LinearLayout.LayoutParams(120, 50)) }
        })
      }
    }
    assertPixel("not scrolled yet", colors[0], windowPixels(activity, frame), 60, 0)
    onMain { scroll.scrollTo(0, 325) }
    val at = IntArray(2)
    val drawn = Bitmap.createBitmap(120, 200, Bitmap.Config.ARGB_8888)
    onMain { frame.getLocationOnScreen(at); frame.draw(Canvas(drawn)) }
    val window = windowPixelsOnce(activity, frame) { distance(it.getPixel(60, 0), colors[325 / 50]) <= ROUNDING }
    fun check(where: String, shot: Bitmap, left: Int, top: Int) {
      for (y in 0 until 200 step 8) assertPixel("scrolled, $where, row $y", colors[(y + 325) / 50], shot, left + 60, top + y)
    }
    check("drawn to a bitmap", drawn, 0, 0)
    check("window", window, 0, 0)
    val first = colors[325 / 50]
    var screen = instrumentation.uiAutomation.takeScreenshot()!!.copy(Bitmap.Config.ARGB_8888, false)
    val deadline = System.currentTimeMillis() + 10_000
    while (distance(screen.getPixel(at[0] + 60, at[1] + 5), first) > ROUNDING && System.currentTimeMillis() < deadline) {
      Thread.sleep(50)
      screen = instrumentation.uiAutomation.takeScreenshot()!!.copy(Bitmap.Config.ARGB_8888, false)
    }
    check("screenshot", screen, at[0], at[1])
    onMain { scroll.scrollTo(0, 100_000) }
    val end = windowPixelsOnce(activity, frame) { distance(it.getPixel(60, 199), colors[19]) <= ROUNDING }
    assertPixel("the last row, at the end", colors[19], end, 60, 199)
    assertPixel("the row four up", colors[16], end, 60, 0)
  }

  /**
   * A screenshot has each window over the one it was opened from: a dialog over the activity, a smaller one over that.
   * No popup of a dialog is used: apksim on Android 16 has those at the screen's top left corner in a screenshot.
   */
  @Test
  fun aScreenshotStacksDialogsOverTheActivity() {
    val (frame, _) = show(400, 400) { View(it).apply { setBackgroundColor(Color.YELLOW) } }
    val at = IntArray(2)
    onMain { frame.getLocationOnScreen(at) }
    fun screen() = instrumentation.uiAutomation.takeScreenshot()!!.copy(Bitmap.Config.ARGB_8888, false)
    fun assertScreen(what: String, vararg pixels: Triple<Int, Int, Int>) {
      val deadline = System.currentTimeMillis() + 10_000
      var shot = screen()
      while (pixels.any { (x, y, color) -> distance(shot.getPixel(x, y), color) > ROUNDING } && System.currentTimeMillis() < deadline) {
        Thread.sleep(50)
        shot = screen()
      }
      for ((x, y, color) in pixels) assertPixel(what, color, shot, x, y)
    }
    val dialogs = mutableListOf<Dialog>()
    /** Shows a dialog that is one flat square and returns its middle on the screen. */
    fun open(size: Int, color: Int): Point {
      lateinit var content: View
      onMain {
        content = View(activity).apply { setBackgroundColor(color) }
        dialogs += Dialog(activity).apply {
          requestWindowFeature(Window.FEATURE_NO_TITLE)
          setContentView(content, FrameLayout.LayoutParams(size, size))
          window!!.setBackgroundDrawable(null)
          window!!.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
          show()
        }
      }
      await("the dialog") { content.width == size && content.hasWindowFocus() }
      val on = IntArray(2)
      onMain { content.getLocationOnScreen(on) }
      return Point(on[0] + size / 2, on[1] + size / 2)
    }
    try {
      val middle = open(200, Color.BLUE)
      val activityBeside = Triple(at[0] + 10, at[1] + 10, Color.YELLOW)
      val dialogBeside = Triple(middle.x - 80, middle.y, Color.BLUE)
      assertScreen("a dialog over the activity", activityBeside, dialogBeside, Triple(middle.x, middle.y, Color.BLUE))
      val second = open(100, Color.RED)
      assertScreen("a dialog over a dialog", activityBeside, dialogBeside, Triple(second.x, second.y, Color.RED))
      onMain { dialogs.removeAt(1).dismiss() }
      assertScreen("the second one gone", activityBeside, dialogBeside, Triple(second.x, second.y, Color.BLUE))
    } finally {
      onMain { dialogs.forEach { it.dismiss() } }
    }
    assertScreen("the activity alone", Triple(at[0] + 200, at[1] + 200, Color.YELLOW))
  }

  @Test
  fun drawablesTakeTheThemesColors() {
    fun drawn(style: Int): Bitmap {
      val resources = testContext.resources
      val theme = resources.newTheme().apply { applyStyle(style, true) }
      val (frame, _) = show(40, 40) { View(it).apply { background = resources.getDrawable(R.drawable.upg_rendering_themed, theme) } }
      return windowPixels(activity, frame)
    }
    val teal = Color.rgb(0x10, 0x80, 0x70)
    val plum = Color.rgb(0x70, 0x20, 0x80)
    for ((style, accent) in listOf(R.style.upg_rendering_Teal to teal, R.style.upg_rendering_Plum to plum)) {
      val shot = drawn(style)
      assertPixel("paper", Color.rgb(0xF0, 0xE0, 0xD0), shot, 5, 20)
      assertBounds("the inset block", Rect(10, 10, 30, 30), shot.boundsOf { distance(it, accent) <= ROUNDING })
    }
  }
}
