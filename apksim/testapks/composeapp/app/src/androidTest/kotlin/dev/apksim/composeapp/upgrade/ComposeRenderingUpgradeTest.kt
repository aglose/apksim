package dev.apksim.composeapp.upgrade

import android.graphics.Bitmap
import android.graphics.RuntimeShader
import android.view.View
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.ClipOp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.PathOperation
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.graphics.rememberGraphicsLayer
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlin.math.PI
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * What Compose draws, by pixel of captureToImage (the window's own surface on a device). Every screen here is composed
 * at density 1, so a dp is a pixel.
 */
@RunWith(AndroidJUnit4::class)
class ComposeRenderingUpgradeTest {
  @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

  /** [content] on a white [width] x [height] px box in the middle of the window. */
  private fun show(width: Int, height: Int, fontScale: Float = 1f, content: @Composable () -> Unit) = compose.setContent {
    CompositionLocalProvider(LocalDensity provides Density(1f, fontScale)) {
      Box(Modifier.fillMaxSize().background(Color.White), Alignment.Center) {
        Box(Modifier.size(width.dp, height.dp).testTag("shot").background(Color.White)) { content() }
      }
    }
  }

  private fun shot(tag: String = "shot"): Bitmap =
    compose.onNodeWithTag(tag).captureToImage().asAndroidBitmap().copy(Bitmap.Config.ARGB_8888, false)

  private fun bounds(left: Int, top: Int, right: Int, bottom: Int) = android.graphics.Rect(left, top, right, bottom)

  private fun Bitmap.boundsOf(color: Color, tolerance: Int = ROUNDING) =
    boundsOf { distance(it, color.toArgb()) <= tolerance }

  private val white = Color.White.toArgb()

  @Composable
  private fun Block(color: Color, width: Dp, height: Dp, modifier: Modifier = Modifier) =
    Box(modifier.size(width, height).background(color))

  @Test
  fun graphicsLayerTransformsAboutItsOrigin() {
    var origin by mutableStateOf(TransformOrigin.Center)
    var turn by mutableFloatStateOf(0f)
    var stretch by mutableFloatStateOf(1f)
    var shift by mutableFloatStateOf(0f)
    show(200, 200) {
      Box(Modifier.offset(80.dp, 80.dp).graphicsLayer {
        transformOrigin = origin
        rotationZ = turn
        scaleX = stretch
        translationY = shift
      }.size(40.dp).background(Color.Blue)) { Block(Color.Red, 20.dp, 20.dp) }
    }
    assertBounds("untouched", bounds(80, 80, 100, 100), shot().boundsOf(Color.Red))
    turn = 90f
    assertBounds("a quarter turn clockwise", bounds(100, 80, 120, 100), shot().boundsOf(Color.Red), 1)
    turn = 0f
    stretch = 2f
    assertBounds("twice as wide about the centre", bounds(60, 80, 140, 120), shot().boundsOf { it != white })
    origin = TransformOrigin(0f, 0f)
    shift = -30f
    val moved = shot()
    assertBounds("twice as wide about the left edge, 30 up", bounds(80, 50, 160, 90), moved.boundsOf { it != white })
    assertBounds("its first quarter", bounds(80, 50, 120, 70), moved.boundsOf(Color.Red))
  }

  /** Alpha on a layer fades the whole; ModulateAlpha fades each draw, so the overlap shows through. */
  @Test
  fun layerAlphaFollowsItsCompositingStrategy() {
    var strategy by mutableStateOf(CompositingStrategy.Auto)
    show(100, 40) {
      Box(Modifier.size(100.dp, 40.dp).graphicsLayer { alpha = .5f; compositingStrategy = strategy }) {
        Block(Color.Red, 60.dp, 40.dp)
        Block(Color.Blue, 60.dp, 40.dp, Modifier.align(Alignment.CenterEnd))
      }
    }
    val red = over(Color.Red.toArgb(), white, .5)
    val blue = over(Color.Blue.toArgb(), white, .5)
    for (grouped in listOf(CompositingStrategy.Auto, CompositingStrategy.Offscreen)) {
      strategy = grouped
      val shot = shot()
      assertPixel("red, $grouped", red, shot, 20, 20)
      assertPixel("overlap, $grouped", blue, shot, 50, 20)
    }
    strategy = CompositingStrategy.ModulateAlpha
    val shot = shot()
    assertPixel("red, modulated", red, shot, 20, 20)
    assertPixel("overlap, modulated", over(Color.Blue.toArgb(), red, .5), shot, 50, 20)
    assertPixel("blue, modulated", blue, shot, 80, 20)
  }

  @Test
  fun shapesClipAndFillTheirArea() {
    show(220, 100) {
      Block(Color.Black, 100.dp, 100.dp, Modifier.clip(CircleShape))
      Box(Modifier.offset(120.dp, 0.dp).size(100.dp).background(Color.Black, RoundedCornerShape(topStart = 40.dp, bottomEnd = 20.dp)))
    }
    val shot = shot()
    val circle = Bitmap.createBitmap(shot, 0, 0, 100, 100)
    assertNear("circle", PI * 50 * 50, circle.ink(), 60.0)
    assertPixel("outside the circle", white, circle, 12, 12)
    assertPixel("inside the circle", Color.Black.toArgb(), circle, 17, 17)
    val corners = Bitmap.createBitmap(shot, 120, 0, 100, 100)
    assertNear("two round corners", 100.0 * 100 - (1 - PI / 4) * (40 * 40 + 20 * 20), corners.ink(), 60.0)
    assertPixel("the round top left", white, corners, 8, 8)
    assertPixel("the square top right", Color.Black.toArgb(), corners, 99, 0)
    assertPixel("the round bottom right", white, corners, 98, 98)
    assertPixel("the square bottom left", Color.Black.toArgb(), corners, 0, 99)
  }

  @Test
  fun shadowsFallBelowRaisedShapes() {
    var elevation by mutableStateOf(0.dp)
    var tint by mutableStateOf(Color.Black)
    show(160, 160) {
      Box(Modifier.offset(40.dp, 40.dp)
        .shadow(elevation, RoundedCornerShape(10.dp), ambientColor = tint, spotColor = tint).size(80.dp).background(Color.White))
    }
    assertPixel("flat", white, shot(), 80, 122, 0)
    elevation = 12.dp
    val raised = shot()
    fun shade(x: Int, y: Int) = 255 - android.graphics.Color.green(raised.getPixel(x, y))
    val strongest = 255 * themeShadowAlpha(compose.activity)
    assertTrue("a shadow below: ${shade(80, 122)} of $strongest", shade(80, 122) >= 10 && shade(80, 122) <= strongest + 1)
    assertTrue("heavier below (${shade(80, 122)}) than above (${shade(80, 37)})", shade(80, 122) > shade(80, 37))
    assertTrue("fading outwards", shade(80, 122) > shade(80, 132))
    assertPixel("the shape's own pixels", white, raised, 80, 80)
    tint = Color.Black.copy(alpha = .5f)
    val faint = 255 - android.graphics.Color.green(shot().getPixel(80, 122))
    assertNear("half the alpha", shade(80, 122) / 2.0, faint.toDouble(), 2.0)
  }

  /** New content and each change to it are in the very next capture, however often one activity is given new content. */
  @Test
  fun everyCaptureHasTheLatestContent() {
    repeat(10) { round ->
      val first = Color(20 * round, 100, 250 - 20 * round)
      val second = Color(250 - 20 * round, 20 * round, 60)
      var color by mutableStateOf(first)
      compose.runOnUiThread {
        compose.activity.setContent { Box(Modifier.size(60.dp).testTag("shot").background(color)) }
      }
      assertPixel("new content, round $round", first.toArgb(), shot(), 20, 20)
      color = second
      assertPixel("changed content, round $round", second.toArgb(), shot(), 20, 20)
    }
  }

  /** Blend modes other than SrcOver need the layer's own transparent background: Offscreen keeps them off what is under it. */
  @Test
  fun blendModesMaskWithinAnOffscreenLayer() {
    show(100, 100) {
      Box(Modifier.size(100.dp).background(Color.Yellow))
      Box(Modifier.size(100.dp).graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
        drawContent()
        drawRect(Brush.horizontalGradient(0f to Color.Black, 1f to Color.Transparent), blendMode = BlendMode.DstIn)
        drawRect(Color.Black, Offset(0f, 80f), Size(100f, 20f), blendMode = BlendMode.Clear)
      }.background(Color.Blue))
    }
    val shot = shot()
    for (x in listOf(5, 30, 50, 70, 95)) {
      val expected = over(Color.Blue.toArgb(), Color.Yellow.toArgb(), 1 - (x + .5) / 100)
      assertPixel("blue fading into yellow", expected, shot, x, 40, 5)
      assertPixel("cleared", Color.Yellow.toArgb(), shot, x, 90)
    }
  }

  @Test
  fun brushesPaintGradientsStopsAndShaders() {
    show(200, 90) {
      Column {
        Box(Modifier.size(200.dp, 30.dp).background(Brush.horizontalGradient(
          .25f to Color.Red, .25f to Color.Green, .75f to Color.Blue)))
        Box(Modifier.size(200.dp, 30.dp).background(Brush.horizontalGradient(
          listOf(Color.Black, Color.White), startX = 0f, endX = 50f, tileMode = TileMode.Mirror)))
        Box(Modifier.size(200.dp, 30.dp).background(ShaderBrush(RuntimeShader(
          "half4 main(float2 p) { return p.x < 64 ? half4(1, 0.5, 0, 1) : half4(0, 0, 0.25, 0.25); }"))))
      }
    }
    val shot = shot()
    assertPixel("before the first stop", Color.Red.toArgb(), shot, 48, 15)
    assertPixel("after the hard stop", Color.Green.toArgb(), shot, 51, 15, 5)
    val middle = (100.5f / 200 - .25f) / .5f
    assertPixel("halfway to blue", Color(0f, 1 - middle, middle).toArgb(), shot, 100, 15, 5)
    assertPixel("after the last stop", Color.Blue.toArgb(), shot, 160, 15)
    fun gray(v: Float) = Color(v, v, v).toArgb()
    assertPixel("mirrored, up", gray(25.5f / 50), shot, 25, 45, 5)
    assertPixel("mirrored, down", gray(1 - 10.5f / 50), shot, 60, 45, 5)
    assertPixel("shader", Color(1f, .5f, 0f).toArgb(), shot, 62, 75)
    assertPixel("shader, a premultiplied quarter of blue", over(Color.Blue.toArgb(), white, .25), shot, 66, 75)
  }

  @Test
  fun renderEffectsBlurAndShadeTheLayersContent() {
    var effect by mutableStateOf<androidx.compose.ui.graphics.RenderEffect?>(null)
    show(200, 60) {
      Box(Modifier.size(200.dp, 60.dp).graphicsLayer { renderEffect = effect }.background(Color.White)) {
        Block(Color.Black, 100.dp, 60.dp)
      }
    }
    var shot = shot()
    assertEquals("a sharp edge", white to Color.Black.toArgb(), shot.getPixel(101, 30) to shot.getPixel(98, 30))
    effect = BlurEffect(16f, 16f, TileMode.Clamp)
    shot = shot()
    fun gray(x: Int) = android.graphics.Color.green(shot.getPixel(x, 30))
    assertNear("the middle of a blurred edge", 127.5, (gray(99) + gray(100)) / 2.0, 6.0)
    // One sigma (0.57735 * 16 + 0.5 = 9.7 px) out, a Gaussian has 15.9 % of the step left.
    assertNear("one sigma left", 255 * .159, (gray(89) + gray(90)) / 2.0, 8.0)
    assertNear("one sigma right", 255 * .841, (gray(109) + gray(110)) / 2.0, 8.0)
    assertPixel("far left", Color.Black.toArgb(), shot, 40, 30, 4)
    assertPixel("far right", white, shot, 160, 30, 4)

    val shader = RuntimeShader("""
      uniform shader content;
      uniform float amount;
      half4 main(float2 p) {
        half4 c = content.eval(p);
        return half4(c.r, c.g * amount, c.b, c.a);
      }
    """)
    for (amount in listOf(0f, .5f)) {
      shader.setFloatUniform("amount", amount)
      effect = android.graphics.RenderEffect.createRuntimeShaderEffect(shader, "content").asComposeRenderEffect()
      shot = shot()
      assertPixel("white with $amount of its green", Color(1f, amount, 1f).toArgb(), shot, 150, 30)
      assertPixel("black", Color.Black.toArgb(), shot, 50, 30)
    }
  }

  @Test
  fun drawWithCacheRebuildsOnlyForSizeAndItsOwnState() {
    var size by mutableStateOf(40.dp)
    var color by mutableStateOf(Color.Red)
    var left by mutableFloatStateOf(0f)
    var built = 0
    var composed = 0
    show(120, 60) {
      composed++
      Box(Modifier.drawWithCache {
        built++
        val brush = SolidColor(color)
        val half = Size(this.size.width / 2, this.size.height)
        onDrawBehind { drawRect(brush, Offset(left, 0f), half) }
      }.size(size))
    }
    assertBounds("half the box", bounds(0, 0, 20, 40), shot().boundsOf(Color.Red))
    val builds = built
    left = 15f
    assertBounds("moved by state the draw reads", bounds(15, 0, 35, 40), shot().boundsOf(Color.Red))
    assertEquals("builds after a draw-only change", builds, built)
    color = Color.Blue
    val blue = shot()
    assertBounds("the cached brush, made again", bounds(15, 0, 35, 40), blue.boundsOf(Color.Blue))
    assertBounds("nothing left of the old one", bounds(0, 0, 0, 0), blue.boundsOf(Color.Red))
    assertEquals("builds after a colour change", builds + 1, built)
    assertEquals("a draw's state does not recompose", 1, composed)
    size = 60.dp
    assertBounds("half the new size", bounds(15, 0, 45, 60), shot().boundsOf(Color.Blue))
    assertEquals("builds after a size change", builds + 2, built)
  }

  @Test
  fun drawScopeComposesPathsClipsDashesAndTransforms() {
    show(200, 100) {
      Canvas(Modifier.size(200.dp, 100.dp)) {
        val square = Path().apply { addRect(Rect(0f, 0f, 60f, 60f)) }
        val disc = Path().apply { addOval(Rect(15f, 15f, 45f, 45f)) }
        drawPath(Path().apply { op(square, disc, PathOperation.Difference) }, Color.Black)
        drawLine(Color.Red, Offset(80f, 10f), Offset(180f, 10f), 6f, pathEffect = PathEffect.dashPathEffect(floatArrayOf(20f, 10f)))
        clipPath(Path().apply { addRect(Rect(100f, 40f, 120f, 60f)) }, ClipOp.Difference) {
          drawRect(Color.Blue, Offset(80f, 30f), Size(60f, 40f))
        }
        translate(160f, 40f) { rotate(90f, Offset(10f, 10f)) { drawRect(Color.Green, Offset(0f, 0f), Size(20f, 5f)) } }
        clipRect(0f, 70f, 30f, 100f) { drawRoundRect(Color.Magenta, Offset(0f, 70f), Size(60f, 30f), CornerRadius(5f), Stroke(8f)) }
      }
    }
    val shot = shot()
    val cut = Bitmap.createBitmap(shot, 0, 0, 60, 60)
    assertNear("a square less a disc", 60.0 * 60 - PI * 15 * 15, cut.ink(), 15.0)
    assertPixel("in the hole", white, cut, 30, 30)
    for (x in listOf(90, 115, 145, 175)) assertPixel("a dash", Color.Red.toArgb(), shot, x, 10)
    for (x in listOf(105, 135, 165)) assertPixel("a gap", white, shot, x, 10)
    assertBounds("the dashes' height", bounds(80, 7, 180, 13), shot.boundsOf(Color.Red))
    assertBounds("around the clipped out part", bounds(80, 30, 140, 70), shot.boundsOf(Color.Blue))
    assertPixel("clipped out", white, shot, 110, 50)
    assertBounds("the top bar, turned to the right side", bounds(175, 40, 180, 60), shot.boundsOf(Color.Green))
    assertEquals("the stroke, clipped at 30", 30, shot.boundsOf(Color.Magenta).right)
    assertPixel("inside the stroked frame", white, shot, 15, 85)
  }

  @Test
  fun imagesScaleFilterAndTint() {
    val two = Bitmap.createBitmap(intArrayOf(Color.Red.toArgb(), Color.Blue.toArgb()), 2, 1, Bitmap.Config.ARGB_8888).asImageBitmap()
    val inverted = ColorMatrix(floatArrayOf(-1f, 0f, 0f, 0f, 255f, 0f, -1f, 0f, 0f, 255f, 0f, 0f, -1f, 0f, 255f, 0f, 0f, 0f, 1f, 0f))
    show(160, 120) {
      Column {
        Image(BitmapPainter(two, filterQuality = FilterQuality.None), null, Modifier.size(80.dp, 20.dp), contentScale = ContentScale.FillBounds)
        Image(BitmapPainter(two, filterQuality = FilterQuality.None), null, Modifier.size(80.dp, 60.dp), contentScale = ContentScale.Fit)
        Image(BitmapPainter(two, filterQuality = FilterQuality.None), null, Modifier.size(80.dp, 20.dp),
          contentScale = ContentScale.FillBounds, colorFilter = ColorFilter.colorMatrix(inverted))
        val icon = ImageVector.Builder("icon", 20.dp, 20.dp, 10f, 10f)
          .apply { path(fill = SolidColor(Color.Black)) { moveTo(0f, 0f); lineTo(10f, 0f); lineTo(10f, 5f); lineTo(0f, 5f); close() } }.build()
        Image(rememberVectorPainter(icon), null, Modifier.size(20.dp), colorFilter = ColorFilter.tint(Color.Green))
      }
    }
    val shot = shot()
    assertPixel("no filtering, left", Color.Red.toArgb(), shot, 38, 10)
    assertPixel("no filtering, right", Color.Blue.toArgb(), shot, 41, 10)
    // 2:1 in 80 x 60 fits as 80 x 40, centred: 10 px above and below it.
    assertPixel("fitted, above", white, shot, 40, 28)
    assertPixel("fitted", Color.Red.toArgb(), shot, 10, 31)
    assertPixel("fitted, bottom", Color.Red.toArgb(), shot, 10, 68)
    assertPixel("fitted, below", white, shot, 40, 72)
    assertPixel("inverted red", Color.Cyan.toArgb(), shot, 20, 90)
    assertPixel("inverted blue", Color.Yellow.toArgb(), shot, 60, 90)
    assertBounds("the tinted vector", bounds(0, 100, 20, 110), shot.boundsOf(Color.Green))
  }

  /** Frames of a linear tween at chosen times of the test's clock. */
  @Test
  fun animationFramesFollowTheTestClock() {
    var target by mutableFloatStateOf(0f)
    var value = 0f
    show(220, 20) {
      val x by animateFloatAsState(target, tween(1000, easing = LinearEasing))
      Canvas(Modifier.size(220.dp, 20.dp)) {
        value = x
        drawRect(Color.Black, Offset(x, 0f), Size(20f, 20f))
      }
    }
    assertBounds("at rest", bounds(0, 0, 20, 20), shot().boundsOf(Color.Black))
    compose.mainClock.autoAdvance = false
    target = 200f
    compose.mainClock.advanceTimeBy(100)
    shot()
    val first = value
    val start = compose.mainClock.currentTime
    assertTrue("it has started: $first", first in 5f..25f)
    for (millis in listOf(160L, 320L, 480L, 640L)) {
      compose.mainClock.advanceTimeBy(start + millis - compose.mainClock.currentTime)
      val shot = shot()
      val expected = first + 200 * (compose.mainClock.currentTime - start) / 1000.0
      assertNear("value after $millis ms", expected, value.toDouble(), .01)
      assertNear("drawn after $millis ms", 20 * 20.0, shot.ink(), 2.0)
      val ink = shot.boundsOf(::isInk)
      assertNear("left edge after $millis ms", expected, ink.left.toDouble(), 1.0)
    }
    compose.mainClock.advanceTimeBy(1000)
    assertBounds("at its end", bounds(200, 0, 220, 20), shot().boundsOf(Color.Black))
    compose.mainClock.autoAdvance = true
  }

  @Test
  fun aScrolledListAndAChangedThemeAreDrawnAnew() {
    val state = LazyListState()
    var dark by mutableStateOf(false)
    val light = lightColorScheme(surface = Color(0xFFEEDDCC), primary = Color(0xFF116622))
    val night = darkColorScheme(surface = Color(0xFF112233), primary = Color(0xFFDD88FF))
    fun row(i: Int) = Color(250 - i * 6, 20 + i * 5, (i * 37) % 256)
    show(100, 200) {
      MaterialTheme(if (dark) night else light) {
        Surface {
          LazyColumn(Modifier.size(80.dp, 200.dp), state) {
            items(40) { i ->
              Box(Modifier.size(80.dp, 40.dp).padding(end = 20.dp).background(MaterialTheme.colorScheme.primary)) { Block(row(i), 30.dp, 40.dp) }
            }
          }
        }
      }
    }
    fun check(scheme: androidx.compose.material3.ColorScheme, first: Int, offset: Int) {
      val shot = shot()
      for (y in 4 until 200 step 8) {
        assertPixel("row at $y", row(first + (y + offset) / 40).toArgb(), shot, 15, y)
        assertPixel("primary at $y", scheme.primary.toArgb(), shot, 45, y)
        assertPixel("surface at $y", scheme.surface.toArgb(), shot, 70, y)
      }
    }
    check(light, 0, 0)
    compose.runOnUiThread { runBlocking { state.scrollToItem(21, 16) } }
    check(light, 21, 16)
    dark = true
    check(night, 21, 16)
  }

  @Test
  fun aRecordedLayerDrawsInPlaceAndIntoABitmap() {
    lateinit var layer: GraphicsLayer
    var fade by mutableFloatStateOf(1f)
    show(120, 60) {
      layer = rememberGraphicsLayer()
      Box(Modifier.size(50.dp).drawWithContent {
        layer.record(IntSize(50, 50)) { this@drawWithContent.drawContent() }
        layer.alpha = fade
        drawLayer(layer)
        translate(60f, 10f) { drawLayer(layer) }
      }.background(Color.Red)) { Block(Color.Blue, 25.dp, 25.dp) }
    }
    val both = shot()
    assertPixel("in place", Color.Red.toArgb(), both, 40, 40)
    assertPixel("drawn again", Color.Blue.toArgb(), both, 62, 12)
    assertPixel("drawn again", Color.Red.toArgb(), both, 108, 58)
    assertPixel("above the second", white, both, 70, 5)
    val image = runBlocking { layer.toImageBitmap() }.asAndroidBitmap().copy(Bitmap.Config.ARGB_8888, false)
    assertEquals(50 to 50, image.width to image.height)
    assertBounds("its bitmap", bounds(0, 0, 25, 25), image.boundsOf(Color.Blue))
    assertPixel("its bitmap", Color.Red.toArgb(), image, 49, 49)
    fade = .25f
    assertPixel("with the layer's alpha", over(Color.Red.toArgb(), white, .25), shot(), 108, 58)
  }

  /** A framework View inside a Compose layer is clipped, turned and faded with it. */
  @Test
  fun anAndroidViewTakesItsLayersClipAndAlpha() {
    show(120, 120) {
      Box(Modifier.offset(20.dp, 20.dp).graphicsLayer { alpha = .5f; rotationZ = 180f; clip = true; shape = CircleShape }.size(80.dp)) {
        AndroidView({ context ->
          object : View(context) {
            override fun onDraw(canvas: android.graphics.Canvas) {
              canvas.drawColor(android.graphics.Color.BLUE)
              canvas.drawRect(0f, 0f, width.toFloat(), height / 2f, android.graphics.Paint().apply { color = android.graphics.Color.RED })
            }
          }
        }, Modifier.fillMaxSize())
      }
    }
    val shot = shot()
    assertPixel("its top, at the bottom", over(Color.Red.toArgb(), white, .5), shot, 60, 85)
    assertPixel("its bottom, at the top", over(Color.Blue.toArgb(), white, .5), shot, 60, 35)
    assertPixel("outside the circle", white, shot, 24, 24)
    assertBounds("the circle", bounds(20, 20, 100, 100), shot.boundsOf { distance(it, white) > 40 }, 1)
  }

  @Test
  fun textIsDrawnWhereItsLayoutSays() {
    lateinit var result: TextLayoutResult
    show(300, 260) {
      BasicText("H\nH\nH", style = TextStyle(fontSize = 40.sp, lineHeight = 80.sp), onTextLayout = { result = it })
    }
    val shot = shot()
    fun rowHasInk(y: Int) = (0 until 300).any { isInk(shot.getPixel(it, y)) }
    val bottoms = (1 until 260).filter { !rowHasInk(it) && rowHasInk(it - 1) }
    assertEquals("lines: $bottoms", 3, bottoms.size)
    bottoms.forEachIndexed { line, y -> assertNear("baseline of line $line", result.getLineBaseline(line).toDouble(), y.toDouble(), 1.0) }
    assertEquals("a line height apart", listOf(80, 80), bottoms.zipWithNext { a, b -> b - a })
  }

  @Test
  fun spansWeighColorUnderlineAndSpaceTheirText() {
    show(400, 300) {
      Column {
        val plain = TextStyle(fontSize = 60.sp)
        BasicText("HH", Modifier.testTag("plain").background(Color.White), plain)
        BasicText("HH", Modifier.testTag("bold").background(Color.White), plain.copy(fontWeight = FontWeight.Bold))
        BasicText("HH", Modifier.testTag("spaced").background(Color.White), plain.copy(letterSpacing = .5.em))
        BasicText(buildAnnotatedString {
          withStyle(SpanStyle(Color.Red)) { append("H") }
          withStyle(SpanStyle(Color.Blue, background = Color.Yellow, textDecoration = TextDecoration.Underline)) { append("H") }
        }, Modifier.testTag("spans").background(Color.White), plain)
      }
    }
    val plain = shot("plain")
    val bold = shot("bold")
    assertTrue("bold ${bold.ink()}, normal ${plain.ink()}", bold.ink() > plain.ink() * 1.25)
    fun secondStart(shot: Bitmap): Int {
      // A column just inside the cap height, above the H's bar: the four stems.
      val ink = shot.boundsOf(::isInk)
      val y = ink.top + ink.height() / 4
      val starts = (1 until shot.width).filter { isInk(shot.getPixel(it, y)) && !isInk(shot.getPixel(it - 1, y)) }
      assertEquals("stems at $starts", 4, starts.size)
      return starts[2] - starts[0]
    }
    assertNear("half an em of 60 px more", 30.0, (secondStart(shot("spaced")) - secondStart(plain)).toDouble(), 1.0)
    val spans = shot("spans")
    val red = spans.boundsOf(Color.Red)
    val blue = spans.boundsOf(Color.Blue)
    val yellow = spans.boundsOf(Color.Yellow)
    assertTrue("red $red, then blue $blue", !red.isEmpty && red.right <= yellow.left && yellow.contains(blue.centerX(), blue.centerY()))
    assertTrue("the underline $blue is below the letters $red", blue.bottom > red.bottom + 1)
    assertEquals("the background is the line's height", 0 to spans.height, yellow.top to yellow.bottom)
  }

  @Test
  fun fontScaleGrowsTextAndDrawTextPlacesIt() {
    val sizes = mutableStateOf(Size.Zero)
    show(300, 200, fontScale = 2f) {
      val measurer = rememberTextMeasurer()
      Canvas(Modifier.fillMaxSize()) {
        val small = measurer.measure("H", TextStyle(fontSize = 12.sp), density = Density(1f, 1f))
        val large = measurer.measure("H", TextStyle(fontSize = 12.sp))
        val shadowed = measurer.measure("I", TextStyle(Color.Blue, 60.sp, shadow = Shadow(Color.Red, Offset(50f, 5f), 1f)), density = Density(1f, 1f))
        sizes.value = Size(small.firstBaseline, large.firstBaseline)
        drawText(small, Color.Black, Offset(10f, 0f))
        drawText(large, Color.Black, Offset(60f, 0f))
        drawText(shadowed, topLeft = Offset(120f, 0f))
      }
    }
    val shot = shot()
    val small = Bitmap.createBitmap(shot, 0, 0, 50, 60).boundsOf(::isInk)
    val large = Bitmap.createBitmap(shot, 60, 0, 50, 60).boundsOf(::isInk)
    assertNear("twice the height", small.height() * 2.0, large.height().toDouble(), 1.0)
    assertNear("small baseline", sizes.value.width.toDouble(), small.bottom.toDouble(), 1.0)
    assertNear("large baseline", sizes.value.height.toDouble(), large.bottom.toDouble(), 1.0)
    val letter = shot.boundsOf(Color.Blue, 40)
    val shadow = shot.boundsOf(Color.Red, 90)
    letter.offset(50, 5)
    assertBounds("the shadow is the letter, moved", letter, shadow, 1)
  }
}
