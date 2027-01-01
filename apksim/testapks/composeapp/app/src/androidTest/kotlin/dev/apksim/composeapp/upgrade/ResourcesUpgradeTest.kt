package dev.apksim.composeapp.upgrade

import android.content.Context
import android.content.res.Resources
import android.graphics.Color
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.Animatable2
import android.graphics.drawable.AnimatedVectorDrawable
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.NinePatchDrawable
import android.graphics.text.LineBreaker
import android.os.LocaleList
import android.text.Annotation
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.text.style.StyleSpan
import android.util.TypedValue
import android.view.Gravity
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.appcompat.R as AppCompatR
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import dev.apksim.composeapp.R as AppR
import dev.apksim.composeapp.test.R
import dev.apksim.composeapp.upgrade.UpgResources.assertColor
import dev.apksim.composeapp.upgrade.UpgResources.await
import dev.apksim.composeapp.upgrade.UpgResources.awaitShown
import dev.apksim.composeapp.upgrade.UpgResources.configuration
import dev.apksim.composeapp.upgrade.UpgResources.configured
import dev.apksim.composeapp.upgrade.UpgResources.drawn
import dev.apksim.composeapp.upgrade.UpgResources.hex
import dev.apksim.composeapp.upgrade.UpgResources.near
import dev.apksim.composeapp.upgrade.UpgResources.themed
import dev.apksim.composeapp.upgrade.UpgResources.uiContext
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

private const val RED = 0xFFFF0000.toInt()
private const val BLUE = 0xFF0000FF.toInt()
private const val GREEN = 0xFF00FF00.toInt()
private const val TEAL = 0xFF008577.toInt()
private const val ORANGE = 0xFFFF6600.toInt()
private const val PURPLE = 0xFF663399.toInt()
private const val SURFACE = 0xFFF0E0D0.toInt()
private const val SURFACE_NIGHT = 0xFF102030.toInt()

/** The resource table and what is made from it: which value a configuration gets, its units and what it draws. */
@RunWith(AndroidJUnit4::class)
class ResourcesUpgradeTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val phone = configured()
  private val res = phone.resources
  private val theme = phone.themed(R.style.UpgTheme)

  /** Contexts that differ in one thing each, read in turn: each keeps its own answers, through references too. */
  @Test
  fun contextsOfDifferentConfigurationsReadInTurnKeepTheirOwnValues() {
    val night = configured(night = true).resources
    val german = configured(locale = Locale.GERMANY).resources
    val dense = configured(density = 480).resources
    val wide = configured(widthDp = 840, heightDp = 900).resources
    val arabic = configured(locale = Locale("ar", "EG")).resources
    repeat(10) {
      assertColor(SURFACE, res.getColor(R.color.upg_night_alias, null))
      assertColor(SURFACE_NIGHT, night.getColor(R.color.upg_night_alias, null))
      assertEquals("default", res.getString(R.string.upg_place))
      assertEquals("deutsch", german.getString(R.string.upg_place))
      assertEquals("عربي", arabic.getString(R.string.upg_place))
      assertEquals("Hallo Ada, 3 neu", german.getString(R.string.upg_greeting_alias, "Ada", 3))
      assertEquals("Hello Ada, 3 new", res.getString(R.string.upg_greeting_alias, "Ada", 3))
      assertEquals(20f, res.getDimension(R.dimen.upg_dp), 0f)
      assertEquals(30f, dense.getDimension(R.dimen.upg_dp), 0f)
      assertFalse(res.getBoolean(R.bool.upg_wide))
      assertTrue(wide.getBoolean(R.bool.upg_wide))
      assertFalse(res.getBoolean(R.bool.upg_is_rtl))
      assertTrue("the locale sets the layout direction", arabic.getBoolean(R.bool.upg_is_rtl))
    }
  }

  /** Locale before width, width before orientation, orientation before night mode (the documented table of qualifiers). */
  @Test
  fun theMostSpecificQualifierWinsInTheDocumentedOrder() {
    fun picked(night: Boolean, locale: Locale, width: Int, height: Int) =
      configured(night, locale, widthDp = width, heightDp = height).resources.getString(R.string.upg_precedence)
    assertEquals("default", picked(false, Locale.US, 411, 891))
    assertEquals("night", picked(true, Locale.US, 411, 891))
    assertEquals("land", picked(true, Locale.US, 590, 411))
    assertEquals("w600dp", picked(true, Locale.US, 891, 411))
    assertEquals("de", picked(false, Locale.GERMANY, 891, 411))
    assertEquals("de-night", picked(true, Locale("de", "AT"), 891, 411))
    assertEquals("a language the app has not got", "default", picked(false, Locale.JAPAN, 411, 891))
    assertTrue("values-v31", res.getBoolean(R.bool.upg_is_31))
  }

  /**
   * AOSP's rules are no order of all the variants: one whose region is no better can still win by a later qualifier, as
   * each is compared with the best so far (ResTable_config::isBetterThan and FindEntryInternal in Android 17).
   */
  @Test
  fun aRegionThatIsNoBetterCanWinByALaterQualifier() {
    fun picked(locale: Locale, width: Int, height: Int) =
      configured(locale = locale, widthDp = width, heightDp = height).resources.getString(R.string.upg_region)
    assertEquals("default", picked(Locale.US, 411, 891))
    assertEquals("en-GB-land", picked(Locale.US, 590, 411))
    assertEquals("en-GB-land", picked(Locale.UK, 590, 411))
    assertEquals("de", picked(Locale.GERMANY, 411, 891))
    assertEquals("de-AT-land", picked(Locale.GERMANY, 590, 411))
    assertEquals("default", picked(Locale.JAPAN, 590, 411))
  }

  /** A region's texts come from its parent in CLDR first, and of two as near from the one where the language is mainly from. */
  @Test
  fun aRegionTheAppHasNotGotTakesTheNearestOne() {
    fun picked(language: String, region: String) = configured(locale = Locale(language, region)).resources.getString(R.string.upg_region)
    assertEquals("es", picked("es", "ES"))
    assertEquals("es-US stands for Latin America", "es-US", picked("es", "MX"))
    assertEquals("es-US stands for Latin America", "es-US", picked("es", "AR"))
    assertEquals("fr-CA", picked("fr", "CA"))
    assertEquals("fr-FR", picked("fr", "BE"))
  }

  /** Since Android 13 a screen between two buckets always gets the higher one's, however near the lower one is. */
  @Test
  fun aScreenBetweenTwoDensitiesGetsTheHigherOnes() {
    fun bucket(density: Int) = configured(density = density).resources.getString(R.string.upg_bucket)
    assertEquals(
      listOf("mdpi", "mdpi", "tvdpi", "tvdpi", "xhdpi", "xhdpi", "xhdpi", "xhdpi"),
      listOf(120, 160, 180, 213, 214, 240, 320, 480).map(::bucket),
    )
    val hdpi = configured(density = 240)
    val between = hdpi.getDrawable(R.drawable.upg_between) as BitmapDrawable
    assertColor(BLUE, between.bitmap.getPixel(2, 2), "32 px at xhdpi, not 16 at tvdpi")
    assertEquals(24 to 24, between.intrinsicWidth to between.intrinsicHeight)
    assertEquals("a folder for mdpi before one that names no density", "mdpi", res.getString(R.string.upg_plain))
    assertEquals("nodpi counts as the highest density", "nodpi", hdpi.resources.getString(R.string.upg_any_screen))

    val array = hdpi.resources.obtainTypedArray(R.array.upg_buckets)
    assertEquals("a reference in an array", "xhdpi", array.getString(0))
    array.recycle()
    val value = TypedValue()
    res.getValueForDensity(R.string.upg_bucket, 240, value, true)
    assertEquals("asked for by density", "xhdpi" to 320, value.string.toString() to value.density)
    res.getValueForDensity(R.string.upg_bucket, 200, value, true)
    assertEquals("asked for by density", "tvdpi" to 213, value.string.toString() to value.density)
    val asked = res.getDrawableForDensity(R.drawable.upg_between, 240, null) as BitmapDrawable
    assertColor(BLUE, asked.bitmap.getPixel(2, 2), "asked for by density")
  }

  /** The user's languages in their order: the first one the resources have is used, for the framework's strings too. */
  @Test
  fun theFirstLanguageTheResourcesHaveIsUsed() {
    val irish = Locale("ga", "IE")  // in no values-ga, the libraries' included
    fun context(vararg languages: Locale) = configured(configuration().apply { setLocales(LocaleList(*languages)) }).resources
    assertEquals("deutsch", context(irish, Locale.GERMANY).getString(R.string.upg_place))
    assertEquals("deutsch", context(irish, Locale("de", "CH"), Locale("pl", "PL")).getString(R.string.upg_place))
    assertEquals("5 plików", context(irish, Locale("pl", "PL"), Locale.GERMANY).getQuantityString(R.plurals.upg_files, 5, 5))
    assertEquals("Abbrechen", context(Locale.GERMANY, Locale.FRANCE).getString(android.R.string.cancel))
  }

  /** The framework's own table in the same contexts: its strings and its themes' attributes. */
  @Test
  fun theFrameworksResourcesFollowTheContextToo() {
    val german = configured(locale = Locale.GERMANY).resources
    val french = configured(locale = Locale.FRANCE).resources
    repeat(5) {
      assertEquals("Cancel", res.getString(android.R.string.cancel))
      assertEquals("Abbrechen", german.getString(android.R.string.cancel))
      assertEquals("Annuler", french.getString(android.R.string.cancel))
    }
    assertEquals(listOf("first", "deutsch", "Abbrechen"), german.getStringArray(R.array.upg_names).toList())
    assertEquals(listOf("first", "default", "Cancel"), res.getStringArray(R.array.upg_names).toList())
  }

  @Test
  fun pluralsFollowTheLanguagesRules() {
    fun files(r: Resources, n: Int) = r.getQuantityString(R.plurals.upg_files, n, n)
    val polish = configured(locale = Locale("pl", "PL")).resources
    repeat(2) {
      assertEquals(listOf("0 files", "1 file", "2 files"), listOf(0, 1, 2).map { files(res, it) })
      assertEquals(
        listOf("0 plików", "1 plik", "2 pliki", "5 plików", "12 plików", "22 pliki", "25 plików"),
        listOf(0, 1, 2, 5, 12, 22, 25).map { files(polish, it) },
      )
    }
    // Japanese has one form, "other", and no strings here: the default's "other", for 1 too.
    assertEquals("1 files", files(configured(locale = Locale.JAPAN).resources, 1))
  }

  @Test
  fun styledTextKeepsItsSpansAndAStringDoesNot() {
    val text = res.getText(R.string.upg_styled) as Spanned
    assertEquals("plain bold slanted red noted", text.toString())
    fun <T> covered(type: Class<T>, where: (T) -> Boolean) =
      text.getSpans(0, text.length, type).filter(where).map { text.substring(text.getSpanStart(it), text.getSpanEnd(it)) }
    assertEquals(listOf("bold"), covered(StyleSpan::class.java) { it.style == Typeface.BOLD })
    assertEquals(listOf("slanted"), covered(StyleSpan::class.java) { it.style == Typeface.ITALIC })
    assertEquals(listOf("red"), covered(ForegroundColorSpan::class.java) { it.foregroundColor == 0xFFCC2200.toInt() })
    assertEquals(listOf("noted"), covered(Annotation::class.java) { it.key == "key" && it.value == "link" })

    assertEquals("plain bold slanted red noted", res.getString(R.string.upg_styled))
    assertEquals("  two  spaces \nA @at 'q'", res.getString(R.string.upg_escapes))
  }

  /** Dimensions in each unit, and the three ways of making them pixels. */
  @Test
  fun dimensionsAreScaledAndRoundedAsDocumented() {
    assertEquals(20f, res.getDimension(R.dimen.upg_sp), 0f)
    assertEquals(7f, res.getDimension(R.dimen.upg_px), 0f)
    assertEquals(res.displayMetrics.xdpi, res.getDimension(R.dimen.upg_inch), 0.01f)
    assertEquals("0.4 px is at least one", 1, res.getDimensionPixelSize(R.dimen.upg_tiny))
    assertEquals(0, res.getDimensionPixelOffset(R.dimen.upg_tiny))
    assertEquals("5.5 px rounded", 6, res.getDimensionPixelSize(R.dimen.upg_half))
    assertEquals("5.5 px cut", 5, res.getDimensionPixelOffset(R.dimen.upg_half))
    assertEquals(-5, res.getDimensionPixelOffset(R.dimen.upg_negative))
    val mdpi = configured(density = 160).resources
    assertEquals(3, mdpi.getDimensionPixelSize(R.dimen.upg_half))
    assertEquals(2, mdpi.getDimensionPixelOffset(R.dimen.upg_half))
    assertEquals(4f, mdpi.getDimension(R.dimen.upg_gap_alias), 0f)
    assertEquals("30dp, landscape's", 60f,
      configured(widthDp = 590, heightDp = 411).resources.getDimension(R.dimen.upg_gap_alias), 0f)
    assertEquals(1.25f, res.getFloat(R.dimen.upg_ratio), 0f)
    assertEquals(50f, res.getFraction(R.fraction.upg_of_base, 200, 1000), 0.001f)
    assertEquals(500f, res.getFraction(R.fraction.upg_of_parent, 200, 1000), 0.001f)
  }

  @Test
  fun arraysResolveTheReferencesInThem() {
    assertEquals(listOf(3, 42, -1), res.getIntArray(R.array.upg_numbers).toList())
    assertEquals(Int.MAX_VALUE, res.getInteger(R.integer.upg_hex))
    for (pass in 1..2) {
      res.obtainTypedArray(R.array.upg_mixed).use { a ->
        assertEquals(7, a.length())
        assertColor(SURFACE, a.getColor(0, 0))
        assertEquals(R.color.upg_surface, a.getResourceId(0, 0))
        assertEquals(24, a.getDimensionPixelSize(1, 0))
        assertTrue(a.getBoolean(2, false))
        assertEquals("text", a.getString(3))
        assertEquals(R.drawable.upg_layers, a.getResourceId(4, 0))
        assertEquals("res/drawable/upg_layers.xml", a.getString(4))
        assertFalse(a.hasValue(5))
        assertEquals(33f, a.getFraction(6, 100, 1, 0f), 0.001f)
      }
    }
  }

  @Test
  fun missingResourcesAreReportedAsMissing() {
    assertEquals(0, res.getIdentifier("upg_nowhere", "string", "dev.apksim.composeapp.test"))
    assertEquals("a string's name is no colour's", 0, res.getIdentifier("upg_place", "color", "dev.apksim.composeapp.test"))
    assertEquals(R.string.upg_place, res.getIdentifier("upg_place", "string", "dev.apksim.composeapp.test"))
    assertEquals(R.string.upg_place, res.getIdentifier("dev.apksim.composeapp.test:string/upg_place", null, null))
    // As written in XML, which is how a notification plugin names its icon: one leading "@" is not part of the name.
    assertEquals(R.string.upg_place, res.getIdentifier("@string/upg_place", "drawable", "dev.apksim.composeapp.test"))
    assertEquals(R.string.upg_place, res.getIdentifier("@dev.apksim.composeapp.test:string/upg_place", null, null))
    assertEquals(android.R.string.cancel, res.getIdentifier("@android:string/cancel", null, null))
    assertEquals(0, res.getIdentifier("@@string/upg_place", null, "dev.apksim.composeapp.test"))
    assertEquals(0, res.getIdentifier("@", "string", "dev.apksim.composeapp.test"))
    assertEquals("dev.apksim.composeapp.test:string/upg_place", res.getResourceName(R.string.upg_place))
    assertEquals("upg_place", res.getResourceEntryName(R.string.upg_place))
    assertEquals("android:string/cancel", res.getResourceName(android.R.string.cancel))

    val nothing = 0x7f7f0001
    val missing = assertThrows(Resources.NotFoundException::class.java) { res.getString(nothing) }
    assertEquals("String resource ID #0x7f7f0001", missing.message)
    assertThrows(Resources.NotFoundException::class.java) { res.getResourceName(nothing) }
    val wrongType = assertThrows(Resources.NotFoundException::class.java) { res.getDimension(R.integer.upg_count) }
    assertEquals("Resource ID #0x%x type #0x10 is not valid".format(R.integer.upg_count), wrongType.message)
    assertEquals("the fallback", res.getText(nothing, "the fallback"))
    assertFalse(theme.resolveAttribute(R.attr.upg_unset, TypedValue(), true))
  }

  /** A colour list in a view: the state picks the item, and each item's reference, attribute or alpha is applied. */
  @Test
  fun aColourListFollowsTheViewsState() {
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var view: View
      scenario.onActivity { activity ->
        view = View(uiContext(activity, res, R.style.UpgTheme)).apply {
          setBackgroundColor(Color.WHITE)
          backgroundTintList = res.getColorStateList(R.color.upg_states, context.theme)
        }
        activity.setContentView(view)
      }
      scenario.awaitShown(SURFACE, "by default") { view }
      scenario.onActivity { view.isSelected = true }
      scenario.awaitShown(TEAL, "selected") { view }
      scenario.onActivity { view.isEnabled = false }
      scenario.awaitShown(0xFF777777.toInt(), "disabled") { view }
    }
    val list = res.getColorStateList(R.color.upg_states, theme)
    val activated = list.getColorForState(intArrayOf(android.R.attr.state_enabled, android.R.attr.state_activated), 0)
    assertTrue("half of blue: ${hex(activated)}", near(0x800000FF.toInt(), activated, 1))
    assertTrue(list.isStateful)
  }

  /** A layer list and a shape, drawn: insets, a sized and placed layer, a stroke, rounded corners and a gradient. */
  @Test
  fun layersAndShapesAreDrawnWhereTheyAreDeclared() {
    val layers = res.getDrawable(R.drawable.upg_layers, theme).drawn(100, 100)
    // The inset layer is 8..76 by 16..68 (dp doubled), the small one the last 12 px.
    assertColor(ORANGE, layers.getPixel(7, 40), "left of the inset layer")
    assertColor(TEAL, layers.getPixel(8, 40), "its left edge")
    assertColor(TEAL, layers.getPixel(75, 40), "its right edge")
    assertColor(ORANGE, layers.getPixel(76, 40), "right of it")
    assertColor(ORANGE, layers.getPixel(40, 15), "above it")
    assertColor(TEAL, layers.getPixel(40, 16), "its top edge")
    assertColor(TEAL, layers.getPixel(40, 67), "its bottom edge")
    assertColor(ORANGE, layers.getPixel(40, 68), "below it")
    assertColor(Color.BLACK, layers.getPixel(88, 88), "the small layer")
    assertColor(ORANGE, layers.getPixel(87, 95), "left of the small layer")

    val bordered = res.getDrawable(R.drawable.upg_bordered, theme).drawn(100, 100)
    assertColor(0, bordered.getPixel(1, 1), "outside the corner")
    assertColor(TEAL, bordered.getPixel(50, 3), "the stroke")
    assertColor(TEAL, bordered.getPixel(3, 50), "the stroke")
    assertColor(GREEN, bordered.getPixel(50, 50), "the fill")
    assertColor(GREEN, bordered.getPixel(50, 10), "the fill under the 8 px stroke")

    val shape = res.getDrawable(R.drawable.upg_gradient, theme)
    assertEquals(80 to 40, shape.intrinsicWidth to shape.intrinsicHeight)
    assertEquals(Rect(6, 8, 10, 12), Rect().also { shape.getPadding(it) })
    val gradient = shape.drawn(200, 20)
    assertTrue("starts red: ${hex(gradient.getPixel(0, 10))}", near(RED, gradient.getPixel(0, 10), 4))
    assertTrue("half way: ${hex(gradient.getPixel(100, 10))}", near(0xFF800080.toInt(), gradient.getPixel(100, 10), 4))
    assertTrue("ends blue: ${hex(gradient.getPixel(199, 10))}", near(BLUE, gradient.getPixel(199, 10), 4))
  }

  /** A state list drawable in a view, whose default state is a vector that turns round in a right-to-left layout. */
  @Test
  fun aSelectorAndAMirroredVectorInAView() {
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var image: ImageView
      scenario.onActivity { activity ->
        val context = uiContext(activity, res, R.style.UpgTheme)
        image = ImageView(context).apply { setImageDrawable(context.getDrawable(R.drawable.upg_selector)) }
        activity.setContentView(FrameLayout(context).apply { addView(image, FrameLayout.LayoutParams(-2, -2)) })
      }
      scenario.awaitShown(TEAL, "the vector's left half", atX = 0.25f) { image }
      scenario.awaitShown(SURFACE, "its right half", atX = 0.75f) { image }
      scenario.onActivity {
        assertEquals("24 x 12 dp", 48 to 24, image.width to image.height)
        image.layoutDirection = View.LAYOUT_DIRECTION_RTL
      }
      scenario.awaitShown(SURFACE, "right to left", atX = 0.25f) { image }
      scenario.awaitShown(TEAL, "right to left", atX = 0.75f) { image }
      scenario.onActivity { image.isSelected = true }
      scenario.awaitShown(ORANGE, "selected") { image }
      scenario.onActivity { image.isSelected = false; image.isEnabled = false }
      scenario.awaitShown(0xFF777777.toInt(), "disabled") { image }
    }
  }

  /** An animated vector starts as its vector and ends with every animator's last value, the square moved and blue, and says it ended. */
  @Test
  fun anAnimatedVectorEndsWhereItsAnimatorsSay() {
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var image: ImageView
      lateinit var animated: AnimatedVectorDrawable
      val ends = java.util.concurrent.atomic.AtomicInteger()
      scenario.onActivity { activity ->
        val context = uiContext(activity, res, R.style.UpgTheme)
        animated = context.getDrawable(R.drawable.upg_animated) as AnimatedVectorDrawable
        animated.registerAnimationCallback(object : Animatable2.AnimationCallback() {
          override fun onAnimationEnd(drawable: Drawable) { ends.incrementAndGet() }
        })
        image = ImageView(context).apply {
          setBackgroundColor(Color.WHITE)
          setImageDrawable(animated)
        }
        activity.setContentView(FrameLayout(context).apply { addView(image, FrameLayout.LayoutParams(-2, -2)) })
      }
      scenario.awaitShown(RED, "before it starts", atX = 0.25f) { image }
      scenario.awaitShown(Color.WHITE, "before it starts", atX = 0.75f) { image }
      scenario.onActivity { animated.start() }
      try {
        scenario.awaitShown(Color.WHITE, "after it", atX = 0.25f) { image }
        scenario.awaitShown(BLUE, "after it", atX = 0.75f) { image }
      } catch (e: AssertionError) {
        throw AssertionError("${e.message}; the animation ${if (ends.get() > 0) "ended, the picture is stale" else "never ended"}", e)
      }
      // apksim's test runs step a vector animation in the frames that are drawn, so each look takes one.
      val deadline = System.nanoTime() + 10_000_000_000L
      while (ends.get() == 0 && System.nanoTime() < deadline) scenario.awaitShown(BLUE, "until onAnimationEnd", atX = 0.75f) { image }
      scenario.onActivity {
        assertEquals("ended once", 1, ends.get())
        assertFalse(animated.isRunning)
      }
      scenario.onActivity { animated.reset() }
      scenario.awaitShown(RED, "reset", atX = 0.25f) { image }
    }
  }

  /** A bitmap of one density in a context of another is scaled, the exact density's is taken as it is, nodpi never scaled. */
  @Test
  fun bitmapsAreChosenAndScaledByDensity() {
    fun size(context: Context, id: Int) = context.getDrawable(id)!!.let { it.intrinsicWidth to it.intrinsicHeight }
    fun color(context: Context, id: Int) = (context.getDrawable(id) as BitmapDrawable).bitmap.getPixel(2, 2)
    val mdpi = configured(density = 160)
    val xxhdpi = configured(density = 480)
    repeat(2) {
      assertEquals(16 to 8, size(phone, R.drawable.upg_tile))
      assertEquals(8 to 4, size(mdpi, R.drawable.upg_tile))
      assertEquals(24 to 12, size(xxhdpi, R.drawable.upg_tile))
      assertEquals(16 to 16, size(phone, R.drawable.upg_dense))
      assertEquals("8 px at mdpi and 16 at xhdpi are the same size", 24 to 24, size(xxhdpi, R.drawable.upg_dense))
      assertColor(BLUE, color(phone, R.drawable.upg_dense), "xhdpi's own")
      assertColor(RED, color(mdpi, R.drawable.upg_dense), "mdpi's own")
      assertColor(BLUE, color(xxhdpi, R.drawable.upg_dense), "the larger one is scaled")
      for (context in listOf(phone, mdpi, xxhdpi)) assertEquals(8 to 8, size(context, R.drawable.upg_nodpi))
    }
    val forMdpi = res.getDrawableForDensity(R.drawable.upg_dense, 160, null) as BitmapDrawable
    assertColor(RED, forMdpi.bitmap.getPixel(2, 2), "asked for by density")
    assertColor(BLUE, color(phone, R.drawable.upg_dense), "and the context's own after it")
  }

  /** A nine patch stretches its middle only, and its padding places a view's content. */
  @Test
  fun aNinePatchStretchesItsMiddleAndPadsItsContent() {
    val patch = phone.getDrawable(R.drawable.upg_patch) as NinePatchDrawable
    assertEquals("12 px at mdpi", 24 to 24, patch.intrinsicWidth to patch.intrinsicHeight)
    assertEquals("2, 4, 3 and 5 px at mdpi", Rect(4, 8, 6, 10), Rect().also { patch.getPadding(it) })
    val drawn = patch.drawn(124, 64)
    assertColor(RED, drawn.getPixel(4, 32), "the left side is not stretched")
    assertColor(BLUE, drawn.getPixel(12, 32), "the middle starts after it")
    assertColor(BLUE, drawn.getPixel(111, 32), "and reaches the right side")
    assertColor(RED, drawn.getPixel(119, 32), "which is not stretched")
    assertColor(RED, drawn.getPixel(62, 4), "nor is the top")
    assertColor(BLUE, drawn.getPixel(62, 32), "the middle")

    instrumentation.runOnMainSync {
      val frame = FrameLayout(phone).apply { background = patch }
      val child = View(phone)
      frame.addView(child, ViewGroup.LayoutParams(50, 40))
      frame.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED)
      frame.layout(0, 0, frame.measuredWidth, frame.measuredHeight)
      assertEquals(60 to 58, frame.width to frame.height)
      assertEquals(4 to 8, child.left to child.top)
    }
  }

  /** The sides of a nine patch from mdpi are twice as wide in a window too: the 7th pixel is still its side. */
  @Test
  fun aNinePatchIsScaledInAWindowToo() {
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var view: View
      scenario.onActivity { activity ->
        view = View(activity).apply { background = phone.getDrawable(R.drawable.upg_patch) }
        activity.setContentView(FrameLayout(activity).apply { addView(view, FrameLayout.LayoutParams(124, 64, Gravity.CENTER)) })
      }
      scenario.awaitShown(RED, "the side", atX = 6.5f / 124) { view }
      scenario.awaitShown(BLUE, "the middle", atX = 12.5f / 124) { view }
    }
  }

  /** Two APKs with another picture under the same name and path, read in turn. */
  @Test
  fun picturesOfTwoApksWithOnePathAreTold() {
    val app = instrumentation.targetContext
    repeat(2) {
      assertColor(RED, app.getDrawable(AppR.drawable.upg_shared)!!.drawn(8, 8).getPixel(4, 4), "the app's")
      assertColor(BLUE, phone.getDrawable(R.drawable.upg_shared)!!.drawn(8, 8).getPixel(4, 4), "the test APK's")
    }
  }

  @Test
  fun assetsAreListedFromTheRootAndFromAFolder() {
    for (assets in listOf(phone.assets, instrumentation.context.assets)) {
      val root = assets.list("")!!.toList()
      assertTrue("$root", root.containsAll(listOf("signing", "test_fixture.json")))
      assertTrue("unsigned.apk" in assets.list("signing")!!)
      assertEquals(0, assets.list("missing")!!.size)
    }
  }

  /** While a layout of the test APK is inflated, the app's own context answers from the app, and the test APK's as before. */
  @Test
  fun theAppsContextIsAskedWhileAnotherApksLayoutIsInflated() {
    val app = instrumentation.targetContext
    val name = app.getString(AppR.string.app_name)
    val appTheme = app.resources.newTheme().apply { applyStyle(AppCompatR.style.Theme_AppCompat, true) }
    val colour = TypedValue().let { appTheme.resolveAttribute(AppCompatR.attr.colorPrimary, it, true); it.data to it.data }
    val seen = mutableListOf<String>()
    instrumentation.runOnMainSync {
      val context = uiContext(app, res, R.style.UpgTheme)
      val inflater = LayoutInflater.from(context).cloneInContext(context)
      inflater.factory = LayoutInflater.Factory { _, _, _ ->
        seen += app.getString(AppR.string.app_name)
        seen += app.resources.getString(AppR.string.app_name)
        val out = TypedValue()
        assertTrue(appTheme.resolveAttribute(AppCompatR.attr.colorPrimary, out, true))
        appTheme.obtainStyledAttributes(intArrayOf(AppCompatR.attr.colorPrimary)).run {
          assertEquals(colour, getColor(0, 0) to out.data)
          recycle()
        }
        seen += context.getString(R.string.upg_precedence)
        null
      }
      inflater.inflate(R.layout.upg_badges, null)
    }
    assertTrue("the factory was asked", seen.isNotEmpty())
    assertEquals(setOf(name, "default"), seen.toSet())
  }

  /** A font family whose A is a block half an em wide, and a whole one in bold: the text's width says which was used. */
  @Test
  fun fontsFromResourcesAreUsedByWeight() {
    val family = res.getFont(R.font.upg_blocks)
    instrumentation.runOnMainSync {
      val text = TextView(phone).apply {
        typeface = family
        setTextSize(TypedValue.COMPLEX_UNIT_PX, 40f)
        breakStrategy = LineBreaker.BREAK_STRATEGY_SIMPLE
        setPadding(0, 0, 0, 0)
        includeFontPadding = false
        text = "AAA"
      }
      assertEquals(60f, text.paint.measureText("AAA"), 0.01f)
      text.measure(0, 0)
      assertEquals("three halves of 40 px, and the line 0.8 + 0.2 em high", 60 to 40, text.measuredWidth to text.measuredHeight)
      text.setTypeface(family, Typeface.BOLD)
      assertEquals("the bold face", 120f, text.paint.measureText("AAA"), 0.01f)
      text.measure(0, 0)
      assertEquals(120, text.measuredWidth)
      text.typeface = res.getFont(R.font.upg_blocks_regular)
      assertEquals(60f, text.paint.measureText("AAA"), 0.01f)
    }
  }

  /**
   * Contexts from createConfigurationContext over the app's resources, read in turn: the framework shares and caches
   * what is behind these. `?actionBarSize` is a theme's reference to a dimension with other values in landscape and
   * on tablets.
   */
  @Test
  fun configurationContextsOfTheAppReadInTurnKeepTheirOwnValues() {
    val app = instrumentation.targetContext
    class Expected(val context: Context, val surface: Int, val background: Int, val up: String, val bar: Int)
    val light = 0xFFFFF7FF.toInt()
    val contexts = listOf(
      Expected(app.createConfigurationContext(configuration()), light, 0xFFFAFAFA.toInt(), "Navigate up", 112),
      Expected(app.createConfigurationContext(configuration(night = true)), 0xFF110B1A.toInt(), 0xFF303030.toInt(), "Navigate up", 112),
      Expected(app.createConfigurationContext(configuration(locale = Locale.GERMANY)), light, 0xFFFAFAFA.toInt(), "Nach oben", 112),
      Expected(app.createConfigurationContext(configuration(widthDp = 891, heightDp = 411)), light, 0xFFFAFAFA.toInt(), "Navigate up", 96),
      Expected(app.createConfigurationContext(configuration(widthDp = 800, heightDp = 1200)), light, 0xFFFAFAFA.toInt(), "Navigate up", 128),
      Expected(app.createConfigurationContext(configuration(density = 480)), light, 0xFFFAFAFA.toInt(), "Navigate up", 168),
    )
    val attrs = intArrayOf(android.R.attr.colorBackground, AppCompatR.attr.actionBarSize)
    val themes = contexts.map { it.context.themed(AppCompatR.style.Theme_AppCompat_DayNight) }
    repeat(10) { pass ->
      contexts.forEachIndexed { i, c ->
        assertColor(c.surface, c.context.getColor(AppR.color.app_surface), "pass $pass, context $i")
        assertEquals("pass $pass, context $i", c.up, c.context.getString(AppCompatR.string.abc_action_bar_up_description))
        themes[i].obtainStyledAttributes(attrs).use { a ->
          assertColor(c.background, a.getColor(0, 0), "pass $pass, context $i")
          assertEquals("pass $pass, context $i", c.bar, a.getDimensionPixelSize(1, 0))
        }
      }
    }
  }

  /** A mobile country code's values are read with that code only, and a switch between codes leaves none of the other's. */
  @Test
  @Suppress("DEPRECATION")
  fun aCountryCodesValuesAreReadWithThatCodeOnly() {
    fun check(r: Resources, theme: Resources.Theme, expected: String, what: String) {
      assertEquals(what, expected, r.getString(R.string.upg_network))
      assertColor(if (expected == "mcc310") GREEN else RED, r.getColor(R.color.upg_network, null), what)
      val value = TypedValue()
      assertTrue(what, theme.resolveAttribute(R.attr.upg_base, value, true))
      assertColor(if (expected == "mcc310") GREEN else RED, value.data, what)
      assertEquals("$what: a value with no country's version", "default", r.getString(R.string.upg_place))
      if (expected == "mcc310") assertEquals(what, 310, r.getInteger(R.integer.upg_only_mcc310))
      else assertThrows(what, Resources.NotFoundException::class.java) { r.getInteger(R.integer.upg_only_mcc310) }
    }
    val none = configured()
    val american = configured(configuration(mcc = 310))
    val german = configured(configuration(mcc = 262))
    val themes = listOf(none, american, german).map { it.themed(R.style.UpgNetwork) }
    repeat(3) {
      val changing = configured()
      val live = changing.themed(R.style.UpgNetwork)
      check(none.resources, themes[0], "none", "no code")
      check(american.resources, themes[1], "mcc310", "310")
      check(german.resources, themes[2], "none", "a code the resources have not got")
      check(changing.resources, live, "none", "no code yet")
      // Never back to 0, which in a configuration update means unchanged.
      for ((mcc, expected) in listOf(310 to "mcc310", 262 to "none", 310 to "mcc310")) {
        changing.resources.updateConfiguration(configuration(mcc = mcc), changing.resources.displayMetrics)
        check(changing.resources, live, expected, "switched to $mcc")
      }
    }
  }

  /** A colour resource, a themed shape and a string of a night context in the window, beside a day one's. */
  @Test
  fun dayAndNightViewsSideBySideShowTheirOwnColours() {
    val night = configured(night = true).resources
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      lateinit var columns: List<List<View>>
      scenario.onActivity { activity ->
        columns = listOf(res, night, res, night).map { r ->
          val context = uiContext(activity, r, R.style.UpgDayNight)
          listOf(
            View(context).apply { setBackgroundResource(R.color.upg_night_alias) },
            View(context).apply { setBackgroundResource(R.drawable.upg_bordered) },
            TextView(context).apply { setText(R.string.upg_precedence) },
          )
        }
        activity.setContentView(LinearLayout(activity).apply {
          gravity = Gravity.CENTER_VERTICAL
          columns.forEach { views ->
            val column = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
            views.forEach { column.addView(it, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 100)) }
            addView(column, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
          }
        })
      }
      columns.forEachIndexed { i, (color, shape, _) ->
        val day = i % 2 == 0
        scenario.awaitShown(if (day) SURFACE else SURFACE_NIGHT, "colour $i") { color }
        scenario.awaitShown(GREEN, "shape $i's fill") { shape }
        scenario.awaitShown(if (day) TEAL else PURPLE, "shape $i's stroke, the theme's colour", atY = 0.03f) { shape }
      }
      val device = UiDevice.getInstance(instrumentation)
      assertTrue("the texts are shown", device.wait(Until.hasObject(By.text("night")), 5_000))
      for ((text, at) in listOf("default" to listOf(0, 2), "night" to listOf(1, 3))) {
        val lefts = device.findObjects(By.text(text)).map { it.visibleBounds.left }.sorted()
        scenario.onActivity {
          assertEquals(text, at.map { i -> IntArray(2).also { columns[i][2].getLocationOnScreen(it) }[0] }, lefts)
        }
      }
    }
  }
}
