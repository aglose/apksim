package dev.apksim.composeapp.upgrade

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.content.res.Resources
import android.graphics.Color
import android.util.AttributeSet
import android.util.TypedValue
import android.view.ContextThemeWrapper
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.appcompat.R as AppCompatR
import androidx.appcompat.app.AppCompatDelegate
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import dev.apksim.composeapp.AppCompatCheckActivity
import dev.apksim.composeapp.R as AppR
import dev.apksim.composeapp.TripChooserActivity
import dev.apksim.composeapp.test.R
import dev.apksim.composeapp.upgrade.UpgResources.assertColor
import dev.apksim.composeapp.upgrade.UpgResources.await
import dev.apksim.composeapp.upgrade.UpgResources.addTestApk
import dev.apksim.composeapp.upgrade.UpgResources.awaitShown
import dev.apksim.composeapp.upgrade.UpgResources.configuration
import dev.apksim.composeapp.upgrade.UpgResources.configured
import dev.apksim.composeapp.upgrade.UpgResources.drawn
import dev.apksim.composeapp.upgrade.UpgResources.resources
import dev.apksim.composeapp.upgrade.UpgResources.themed
import dev.apksim.composeapp.upgrade.UpgResources.uiContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.xmlpull.v1.XmlPullParser

private const val ANDROID = "http://schemas.android.com/apk/res/android"
private const val TEAL = 0xFF008577.toInt()
private const val ORANGE = 0xFFFF6600.toInt()
private const val PURPLE = 0xFF663399.toInt()
private const val DAY = 0xFFE0F0FF.toInt()
private const val NIGHT = 0xFF001122.toInt()
private const val LAND = 0xFF335500.toInt()

/** Themes and styles: how an attribute gets its value, and that a lookup repeated elsewhere does not change it. */
@RunWith(AndroidJUnit4::class)
class ThemesUpgradeTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val day = configured()

  private fun Resources.Theme.value(attr: Int, resolve: Boolean = true) =
    TypedValue().also { assertTrue("the theme has the attribute", resolveAttribute(attr, it, resolve)) }

  private fun Resources.Theme.color(attr: Int) = value(attr).data

  private fun Resources.Theme.title() = value(R.attr.upg_title).string?.toString()

  private fun Resources.Theme.number() = value(R.attr.upg_number).data

  /** The attributes of the tag whose id is [id] in the badges layout, as an inflater hands them to a view. */
  private fun <T> Context.withTag(id: Int, block: (AttributeSet) -> T): T =
    resources.getLayout(R.layout.upg_badges).use { parser ->
      while (parser.next() != XmlPullParser.END_DOCUMENT) {
        if (parser.eventType == XmlPullParser.START_TAG && (parser as AttributeSet).getAttributeResourceValue(ANDROID, "id", 0) == id) return@use block(parser)
      }
      throw AssertionError("no tag with that id")
    }

  /**
   * attr -> attr -> attr -> attr -> colour -> colour -> colour. The first lookup and the repeated ones (which a cache
   * may answer) say the same, and resourceId is the last reference walked: the colour itself.
   */
  @Test
  fun anAttributeIsFollowedThroughEveryReference() {
    val theme = day.themed(R.style.UpgTheme)
    repeat(3) { pass ->
      for (attr in listOf(R.attr.upg_level3, R.attr.upg_base, android.R.attr.colorAccent)) {
        val value = theme.value(attr)
        assertEquals("pass $pass", TypedValue.TYPE_INT_COLOR_ARGB8, value.type)
        assertColor(TEAL, value.data)
        assertEquals("pass $pass", R.color.upg_teal, value.resourceId)
      }
      // Unresolved, the attributes are walked but the colour's reference is left as it is.
      val raw = theme.value(R.attr.upg_level3, resolve = false)
      assertEquals(TypedValue.TYPE_REFERENCE, raw.type)
      assertEquals(R.color.upg_teal_alias, raw.data)
    }
  }

  @Test
  fun stylesInheritByNameAndByParentAndOverrideOnlyWhatTheySay() {
    val child = day.themed(R.style.UpgTheme_Child)
    assertEquals("child", child.title())
    assertEquals(2, child.number())
    assertColor(TEAL, child.color(R.attr.upg_level3))

    val grandchild = day.themed(R.style.UpgTheme_Child_Grandchild)
    assertEquals("child", grandchild.title())
    assertEquals(3, grandchild.number())
    assertColor(ORANGE, grandchild.color(R.attr.upg_level3), "an overridden base reaches the attributes that name it")
    assertColor(ORANGE, grandchild.color(android.R.attr.colorAccent), "a framework attribute too")

    val orphan = day.themed(R.style.UpgTheme_Orphan)
    assertEquals(9, orphan.number())
    assertFalse("parent=\"\" ends the chain", orphan.resolveAttribute(R.attr.upg_title, TypedValue(), true))
    assertFalse(orphan.resolveAttribute(android.R.attr.colorAccent, TypedValue(), true))

    // Theme.Material.Light's background, inherited through the framework's own chain.
    assertColor(0xFFFAFAFA.toInt(), child.color(android.R.attr.colorBackground))
  }

  @Test
  fun applyStyleKeepsWhatIsSetUnlessForced() {
    val theme = day.themed(R.style.UpgTheme_Orphan)
    theme.applyStyle(R.style.UpgTheme_Child, false)
    assertEquals("already set", 9, theme.number())
    assertEquals("was not set", "child", theme.title())
    assertColor(TEAL, theme.color(R.attr.upg_level3))
    theme.applyStyle(R.style.UpgOverlay, false)
    assertEquals("child", theme.title())
    theme.applyStyle(R.style.UpgOverlay, true)
    assertEquals("overlay", theme.title())
    assertColor(PURPLE, theme.color(R.attr.upg_level3))
    assertEquals("not in the overlay", 9, theme.number())
  }

  /** `@null` and `@empty` laid over a value take it away; only `@empty` counts as a value, and an unforced style fills neither. */
  @Test
  fun nullAndEmptyItemsTakeAValueAway() {
    val theme = day.themed(R.style.UpgTheme, R.style.UpgOverlay_Nulls)
    val attrs = intArrayOf(R.attr.upg_title, R.attr.upg_base).apply { sort() }
    val title = attrs.indexOf(R.attr.upg_title)
    val base = attrs.indexOf(R.attr.upg_base)
    theme.obtainStyledAttributes(attrs).use { a ->
      assertFalse(a.hasValue(title))
      assertNull(a.getString(title))
      assertFalse(a.hasValue(base))
      assertFalse("null is no value", a.hasValueOrEmpty(title))
      assertTrue("empty is one", a.hasValueOrEmpty(base))
      assertColor(Color.MAGENTA, a.getColor(base, Color.MAGENTA), "the default, not the colour under it")
    }
    theme.applyStyle(R.style.UpgTheme, false)
    theme.obtainStyledAttributes(attrs).use { a ->
      assertFalse(a.hasValue(title))
      assertTrue(a.hasValueOrEmpty(base))
      assertFalse(a.hasValue(base))
    }
  }

  /** The tag, its style, the theme's default style, the default style resource, the theme: the first that has a value gives it. */
  @Test
  fun aViewsAttributesComeFromTheFirstSourceThatHasThem() {
    val plain = day.themed(R.style.UpgTheme)
    val withDefault = day.themed(R.style.UpgTheme, R.style.UpgOverlay_Badge)
    day.withTag(R.id.upg_styled) { tag ->
      withDefault.obtainStyledAttributes(tag, R.styleable.UpgBadge, R.attr.upg_badge_style, R.style.UpgBadge).use { a ->
        assertEquals("inline", a.getString(R.styleable.UpgBadge_upg_title))
        assertEquals("style=", 300, a.getInt(R.styleable.UpgBadge_upg_number, -1))
        assertColor(TEAL, a.getColor(R.styleable.UpgBadge_android_background, 0), "the style's ?attr")
        // The default style attribute is set, so the default style resource is not read: its 20dp is not used.
        assertEquals("the theme", 20f, a.getDimension(R.styleable.UpgBadge_upg_size, -1f), 0f)
        assertFalse(a.hasValue(R.styleable.UpgBadge_upg_unset))
      }
    }
    withDefault.obtainStyledAttributes(null, R.styleable.UpgBadge, R.attr.upg_badge_style, R.style.UpgBadge).use { a ->
      assertEquals("attr", a.getString(R.styleable.UpgBadge_upg_title))
      assertEquals(200, a.getInt(R.styleable.UpgBadge_upg_number, -1))
      assertColor(PURPLE, a.getColor(R.styleable.UpgBadge_android_background, 0))
      assertEquals("10dp, the theme's", 20, a.getDimensionPixelSize(R.styleable.UpgBadge_upg_size, -1))
    }
    plain.obtainStyledAttributes(null, R.styleable.UpgBadge, R.attr.upg_badge_style, R.style.UpgBadge).use { a ->
      assertEquals("res", a.getString(R.styleable.UpgBadge_upg_title))
      assertEquals(100, a.getInt(R.styleable.UpgBadge_upg_number, -1))
      assertColor(ORANGE, a.getColor(R.styleable.UpgBadge_android_background, 0))
      assertEquals("20dp, the default style's", 40, a.getDimensionPixelSize(R.styleable.UpgBadge_upg_size, -1))
    }
    plain.obtainStyledAttributes(R.styleable.UpgBadge).use { a ->
      assertEquals("base", a.getString(R.styleable.UpgBadge_upg_title))
      assertEquals(1, a.getInt(R.styleable.UpgBadge_upg_number, -1))
      assertFalse(a.hasValue(R.styleable.UpgBadge_android_background))
    }
  }

  /** What a TypedArray says of a value besides the value: its type, the resource it came from and the style that set it. */
  @Test
  fun aTypedArrayTellsWhereEachValueCameFrom() {
    val theme = day.themed(R.style.UpgTheme)
    repeat(2) {
      day.withTag(R.id.upg_styled) { tag ->
        theme.obtainStyledAttributes(tag, R.styleable.UpgBadge, 0, R.style.UpgBadge).use { a ->
          val background = R.styleable.UpgBadge_android_background
          assertEquals(TypedValue.TYPE_INT_COLOR_ARGB8, a.getType(background))
          assertEquals(R.color.upg_teal, a.getResourceId(background, 0))
          assertEquals(R.style.UpgBadge_Explicit, a.getSourceResourceId(background, 0))

          val size = R.styleable.UpgBadge_upg_size
          assertEquals(TypedValue.TYPE_DIMENSION, a.getType(size))
          assertEquals("a literal is no resource", 0, a.getResourceId(size, 0))
          assertEquals(R.style.UpgBadge, a.getSourceResourceId(size, 0))

          val title = R.styleable.UpgBadge_upg_title
          assertEquals(TypedValue.TYPE_STRING, a.getType(title))

          val unset = R.styleable.UpgBadge_upg_unset
          assertEquals(TypedValue.TYPE_NULL, a.getType(unset))
          assertNull(a.peekValue(unset))
          assertEquals(-1, a.getSourceResourceId(unset, -1))

          // In the order of the styleable, only what is set.
          val set = (0 until a.indexCount).map { a.getIndex(it) }
          assertEquals(
            listOf(background, size, title, R.styleable.UpgBadge_upg_number, R.styleable.UpgBadge_upg_level3).sorted(), set,
          )
        }
      }
    }
    day.withTag(R.id.upg_styled) { tag ->
      assertEquals(R.style.UpgBadge_Explicit, theme.getExplicitStyle(tag))
    }
  }

  /** A value that night mode changes says so each time it is looked up, or nothing would know to look it up again. */
  @Test
  fun aLookupNamesTheConfigurationChangesItDependsOn() {
    val theme = day.themed(R.style.UpgTheme)
    val attrs = intArrayOf(R.attr.upg_night_surface)
    repeat(3) { pass ->
      theme.obtainStyledAttributes(attrs).use { a ->
        assertEquals("pass $pass", ActivityInfo.CONFIG_UI_MODE, a.changingConfigurations and ActivityInfo.CONFIG_UI_MODE)
      }
      val value = theme.value(R.attr.upg_night_surface)
      assertEquals("pass $pass", ActivityInfo.CONFIG_UI_MODE, value.changingConfigurations and ActivityInfo.CONFIG_UI_MODE)
      assertEquals("pass $pass: teal is the same in every configuration", 0, theme.value(R.attr.upg_level3).changingConfigurations)
    }
    assertEquals(ActivityInfo.CONFIG_UI_MODE, day.themed(R.style.UpgDayNight).changingConfigurations and ActivityInfo.CONFIG_UI_MODE)
  }

  /** Themes copied with setTo are separate from then on, and a copy has nothing the other lacks. */
  @Test
  fun aCopiedThemeIsTheSameAndThenItsOwn() {
    val source = day.themed(R.style.UpgTheme_Child)
    val copy = day.themed(R.style.UpgOverlay_Badge)
    copy.setTo(source)
    assertFalse("cleared", copy.resolveAttribute(R.attr.upg_badge_style, TypedValue(), true))
    assertEquals("child", copy.title())
    assertColor(TEAL, copy.color(android.R.attr.colorAccent))

    copy.applyStyle(R.style.UpgOverlay, true)
    assertEquals("overlay", copy.title())
    assertEquals("child", source.title())
    assertColor(TEAL, source.color(R.attr.upg_level3))
    source.applyStyle(R.style.UpgTheme_Child_Grandchild, true)
    assertColor(ORANGE, source.color(R.attr.upg_level3))
    assertColor(PURPLE, copy.color(R.attr.upg_level3))
    assertEquals(2, copy.number())
  }

  /**
   * Between two resource tables only the framework's attributes can be copied: the test APK's ids are the app's ids
   * too, and mean something else there.
   */
  @Test
  fun aThemeCopiedToOtherResourcesKeepsOnlyTheFrameworksAttributes() {
    val source = day.themed(R.style.UpgTheme)
    source.applyStyle(android.R.style.Theme_Material, true)
    val other = instrumentation.targetContext.createConfigurationContext(configuration()).resources.newTheme()
    other.setTo(source)
    assertColor(0xFF303030.toInt(), other.color(android.R.attr.colorBackground), "the dark theme's")
    assertFalse(other.resolveAttribute(R.attr.upg_title, TypedValue(), true))
    assertFalse(other.resolveAttribute(R.attr.upg_number, TypedValue(), true))
  }

  /**
   * A framework attribute that a style of the test APK sets to a literal is copied to resources without that APK: it
   * means the same anywhere. A device leaves out references and strings, which need the APK; apksim on Android 16
   * copies those too, so they are not checked.
   */
  @Test
  fun aThemeCopiedToOtherResourcesTakesTheLiteralsOfFrameworkAttributes() {
    val source = day.themed(R.style.UpgFrameworkItems)
    val resources = instrumentation.targetContext.createConfigurationContext(configuration()).resources
    val other = resources.newTheme()
    other.setTo(source)
    assertColor(0xFF123456.toInt(), other.color(android.R.attr.colorPrimary), "a literal colour")
    assertEquals("a literal dimension", 34f, other.value(android.R.attr.actionBarSize).getDimension(resources.displayMetrics), 0f)
    assertEquals("a literal number", 7, other.value(android.R.attr.maxLines).data)
  }

  /**
   * A theme copied between contexts of two languages, as a ContextThemeWrapper with its own locale does, keeps the
   * framework's references. Run alone this is the process's first use of the second language, when apksim reads the
   * framework's table again.
   */
  @Test
  fun aThemeCopiedToAnotherLanguageKeepsTheFrameworksReferences() {
    val app = instrumentation.targetContext
    val source = app.resources.newTheme().apply { applyStyle(android.R.style.Theme_Material, true) }
    val french = app.createConfigurationContext(Configuration().apply { setLocale(java.util.Locale.FRENCH) }).resources
    val attributes = listOf(android.R.attr.textAppearance, android.R.attr.buttonStyle, android.R.attr.listDivider)
    fun check(from: Resources.Theme, to: Resources, way: String): Resources.Theme {
      val copy = to.newTheme().apply { setTo(from) }
      for (a in attributes) {
        val name = to.getResourceEntryName(a)
        val (want, got) = TypedValue() to TypedValue()
        assertTrue("$way: $name in the source", from.resolveAttribute(a, want, false))
        assertTrue("$way: $name in the copy", copy.resolveAttribute(a, got, false))
        assertEquals("$way: $name", want.data, got.data)
      }
      return copy
    }
    check(check(source, french, "to French"), app.resources, "and back")
  }

  /** An APK added to resources that already have a theme: the theme keeps its values, and can take the new APK's styles. */
  @Test
  fun anApkAddedUnderALiveThemeIsFoundByIt() {
    val resources = resources(configuration(), withTestApk = false)
    val theme = resources.newTheme().apply { applyStyle(android.R.style.Theme_Material_Light, true) }
    val accent = theme.color(android.R.attr.colorAccent)
    repeat(2) {
      assertColor(0xFFFAFAFA.toInt(), theme.color(android.R.attr.colorBackground))
      assertFalse("not there yet", theme.resolveAttribute(R.attr.upg_level3, TypedValue(), true))
      assertThrows(Resources.NotFoundException::class.java) { resources.getColor(R.color.upg_teal_alias, null) }
    }
    addTestApk(resources.assets)
    assertColor(TEAL, resources.getColor(R.color.upg_teal_alias, null))
    assertColor(accent, theme.color(android.R.attr.colorAccent), "the theme is as it was")
    theme.applyStyle(R.style.UpgTheme, true)
    repeat(2) {
      assertColor(TEAL, theme.color(R.attr.upg_level3))
      assertColor(TEAL, theme.color(android.R.attr.colorAccent), "the new style's")
      assertColor(0xFFFAFAFA.toInt(), theme.color(android.R.attr.colorBackground))
    }
  }

  /** One theme by day and one by night, read in turn: neither may answer with what the other found. */
  @Test
  fun dayAndNightThemesReadInTurnKeepTheirOwnValues() {
    val light = day.themed(R.style.UpgDayNight)
    val dark = configured(night = true).themed(R.style.UpgDayNight)
    val land = configured(widthDp = 891, heightDp = 411).themed(R.style.UpgDayNight)
    repeat(20) {
      assertColor(DAY, light.color(R.attr.upg_night_surface))
      assertColor(NIGHT, dark.color(R.attr.upg_night_surface))
      assertColor(LAND, land.color(R.attr.upg_night_surface))
      assertEquals("day", light.title())
      assertEquals("night", dark.title())
      assertEquals("day", land.title())
      assertColor(TEAL, light.color(R.attr.upg_level3))
      assertColor(PURPLE, dark.color(R.attr.upg_level3))
      assertEquals("the night style does not set the day one's 5", 1, dark.number())
      assertEquals(5, light.number())
    }
  }

  /** The configuration changes under a theme: the references it holds are looked up again, not taken from a cache. */
  @Test
  @Suppress("DEPRECATION")
  fun aThemeFollowsItsResourcesToANewConfiguration() {
    val context = configured()
    val resources = context.resources
    val theme = context.themed(R.style.UpgDayNight)
    repeat(3) { pass ->
      assertColor(DAY, theme.color(R.attr.upg_night_surface), "pass $pass, day")
      assertEquals(20f, theme.value(R.attr.upg_size).getDimension(resources.displayMetrics), 0f)
      resources.updateConfiguration(configuration(night = true), resources.displayMetrics)
      assertColor(NIGHT, theme.color(R.attr.upg_night_surface), "pass $pass, night")
      resources.updateConfiguration(configuration(density = 480, widthDp = 891, heightDp = 411), resources.displayMetrics)
      assertColor(LAND, theme.color(R.attr.upg_night_surface), "pass $pass, landscape")
      assertEquals(30f, theme.value(R.attr.upg_size).getDimension(resources.displayMetrics), 0f)
      assertColor(TEAL, theme.color(R.attr.upg_level3))
      resources.updateConfiguration(configuration(), resources.displayMetrics)
    }
  }

  /** Two hundred themes of one AssetManager, kept and then read again in another order, with others dropped in between. */
  @Test
  fun manyThemesOfTheSameResourcesStayApart() {
    val styles = listOf(R.style.UpgTheme, R.style.UpgTheme_Child, R.style.UpgTheme_Child_Grandchild)
    val titles = listOf("base", "child", "child")
    val themes = List(200) { i ->
      day.themed(styles[i % 3]).apply {
        if (i % 2 == 1) applyStyle(R.style.UpgOverlay, true)
        day.themed(styles[(i + 1) % 3]).color(R.attr.upg_level3)
      }
    }
    Runtime.getRuntime().gc()
    for (i in themes.indices.reversed()) {
      val overlaid = i % 2 == 1
      assertEquals("theme $i", if (overlaid) "overlay" else titles[i % 3], themes[i].title())
      assertEquals("theme $i", i % 3 + 1, themes[i].number())
      val base = if (overlaid) PURPLE else if (i % 3 == 2) ORANGE else TEAL
      assertColor(base, themes[i].color(android.R.attr.colorAccent), "theme $i")
    }
  }

  /** One AssetManager's colour lists and drawables with ?attr colours, for two themes in turn: the caches are per theme. */
  @Test
  fun colourListsAndDrawablesTakeTheColoursOfTheThemeTheyAreLoadedWith() {
    val res = day.resources
    val teal = day.themed(R.style.UpgTheme)
    val orange = day.themed(R.style.UpgTheme_Child_Grandchild)
    val selected = intArrayOf(android.R.attr.state_enabled, android.R.attr.state_selected)
    repeat(5) {
      for ((theme, color) in listOf(teal to TEAL, orange to ORANGE)) {
        assertColor(color, res.getColorStateList(R.color.upg_states, theme).getColorForState(selected, 0))
        assertColor(color, res.getDrawable(R.drawable.upg_layers, theme).drawn(80, 80).getPixel(20, 30))
        assertColor(color, res.getDrawable(R.drawable.upg_vector, theme).drawn(48, 24).getPixel(10, 12))
      }
    }
    // A drawable already loaded keeps its colours when another theme's copy is made.
    val first = res.getDrawable(R.drawable.upg_layers, teal)
    res.getDrawable(R.drawable.upg_layers, orange)
    assertColor(TEAL, first.drawn(80, 80).getPixel(20, 30))
  }

  /** android:theme on a view is laid over its parent's for that view and those in it, and ends there. */
  @Test
  fun aThemeOnAViewColoursItAndItsChildrenOnly() {
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      scenario.onActivity { activity ->
        val context = uiContext(activity, day.resources, R.style.UpgTheme)
        activity.setContentView(LayoutInflater.from(context).inflate(R.layout.upg_badges, FrameLayout(context), false))
      }
      val expected = listOf(
        Triple(R.id.upg_plain, "the activity's theme", TEAL),
        Triple(R.id.upg_overlaid, "under the overlay", PURPLE),
        Triple(R.id.upg_nested, "under a second one", ORANGE),
        Triple(R.id.upg_after, "after them", TEAL),
        Triple(R.id.upg_styled, "a style's ?attr", TEAL),
        Triple(R.id.upg_styled_inline, "the tag over its style", ORANGE),
      )
      for ((id, what, color) in expected) scenario.awaitShown(color, what) { it.findViewById(id) }
      scenario.onActivity { activity ->
        assertEquals("a width of ?attr/upg_size, 10dp", 20, activity.findViewById<View>(R.id.upg_after).width)
        val label = activity.findViewById<TextView>(R.id.upg_label)
        assertEquals("base", label.text.toString())
        label.isSelected = true
        assertColor(TEAL, label.currentTextColor)
        label.isEnabled = false
        assertColor(0xFF777777.toInt(), label.currentTextColor)
      }
    }
  }

  /**
   * An AppCompat DayNight activity when the app turns night mode on and off: it is recreated with the night's colours,
   * theme and drawable, while the application's own context stays by day.
   */
  @Test
  fun anAppCompatActivityIsRecreatedWithTheNightsTheme() {
    fun nightMode(mode: Int) = instrumentation.runOnMainSync { AppCompatDelegate.setDefaultNightMode(mode) }
    fun image(activity: Activity) = ((activity.findViewById<ViewGroup>(android.R.id.content)).getChildAt(0) as ViewGroup).getChildAt(0)
    val before = AppCompatDelegate.getDefaultNightMode()
    nightMode(AppCompatDelegate.MODE_NIGHT_NO)
    try {
      ActivityScenario.launch(AppCompatCheckActivity::class.java).use { scenario ->
        for (night in listOf(false, true, false)) {
          nightMode(if (night) AppCompatDelegate.MODE_NIGHT_YES else AppCompatDelegate.MODE_NIGHT_NO)
          scenario.awaitShown(if (night) Color.YELLOW else Color.BLUE, "the drawable, night $night") { image(it) }
          scenario.onActivity { activity ->
            val background = if (night) 0xFF303030.toInt() else 0xFFFAFAFA.toInt()
            assertColor(background, activity.theme.color(android.R.attr.colorBackground), "the theme, night $night")
            assertColor(if (night) Color.YELLOW else Color.BLUE, activity.getColor(AppR.color.appcompat_check_mode))
          }
        }
      }
    } finally {
      nightMode(before)
    }
  }

  /** An activity that handles a rotation itself: its theme's attributes follow in place. */
  @Test
  fun aRotatedActivitysThemeGivesTheLandscapeValues() {
    val device = UiDevice.getInstance(instrumentation)
    ActivityScenario.launch<TripChooserActivity>(Intent(instrumentation.targetContext, TripChooserActivity::class.java)).use { scenario ->
      lateinit var themed: Context
      lateinit var first: Activity
      fun barHeight() = themed.obtainStyledAttributes(intArrayOf(AppCompatR.attr.actionBarSize)).use { it.getDimensionPixelSize(0, 0) }
      scenario.onActivity { activity ->
        first = activity
        themed = ContextThemeWrapper(activity, AppCompatR.style.Theme_AppCompat_DayNight)
        assertEquals("56dp", 112, barHeight())
      }
      try {
        device.setOrientationLeft()
        scenario.await("landscape") { it.resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE }
        scenario.onActivity { activity ->
          assertSame("not recreated", first, activity)
          assertEquals("48dp", 96, barHeight())
        }
        device.setOrientationNatural()
        scenario.await("portrait") { it.resources.configuration.orientation == Configuration.ORIENTATION_PORTRAIT }
        scenario.onActivity { assertEquals(112, barHeight()) }
      } finally {
        device.setOrientationNatural()
        device.unfreezeRotation()
      }
    }
  }
}
