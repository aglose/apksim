package dev.apksim.composeapp.upgrade

import android.app.Activity
import android.app.Application
import android.content.res.Configuration
import android.os.Bundle
import android.view.KeyEvent
import android.view.WindowInsetsController
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import androidx.activity.compose.setContent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.swipeUp
import androidx.test.espresso.Espresso
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import dev.apksim.composeapp.Db
import dev.apksim.composeapp.MainActivity
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Journeys through the app's own screens, as a user goes: each crosses several screens, windows or configurations. */
@RunWith(AndroidJUnit4::class)
class AppJourneyUpgradeTest {
  @get:Rule val compose = createAndroidComposeRule<MainActivity>()
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val device = UiDevice.getInstance(instrumentation)
  private val list get() = compose.onNode(hasScrollToIndexAction())

  private fun text(text: String) = compose.onNodeWithText(text)
  private fun label(text: String) = compose.onNodeWithContentDescription(text)
  private fun count(text: String) = compose.onAllNodes(hasText(text)).fetchSemanticsNodes().size
  private fun bounds(text: String) = text(text).fetchSemanticsNode().boundsInRoot
  private fun slider() = compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo))
  private fun role(role: Role) = SemanticsMatcher.expectValue(SemanticsProperties.Role, role)

  /** The activity may still be relaunched for the display's last rotation when the rule hands it over: wait for its content. */
  @Before
  fun homeIsShown() = compose.waitUntil("Home is shown", 10_000) { runCatching { count("Where to next?") == 1 }.getOrDefault(false) }

  private fun recreate() = compose.activityRule.scenario.recreate().also { compose.waitForIdle() }

  /** The search, the filter and the saved set narrow the list together; hearts and rows save alike. */
  @Test
  fun searchAndTheSavedFilterNarrowTheListTogether() {
    label("Save Item 1").performClick()
    text("Item 3").performClick()
    compose.onNode(hasSetTextAction()).performTextInput(" REYK ")  // trimmed, in any case
    text("10 places").assertIsDisplayed()
    text("Item 13").assertIsDisplayed()
    assertEquals("Lisbon's Item 1 is filtered out", 0, count("Item 1"))
    text("Item 13").performClick()
    text("Saved 3").performClick().assertIsOn()
    text("All").assertIsOff()
    text("2 places").assertIsDisplayed()
    assertTrue("13 comes after 3", bounds("Item 3").bottom <= bounds("Item 13").top)
    text("Item 3").performClick()  // no longer saved, so it leaves the filtered list at once
    text("1 place").assertIsDisplayed()
    assertEquals(0, count("Item 3"))
    label("Clear search").performClick()
    text("2 places").assertIsDisplayed()
    text("Item 1").assertIsDisplayed()
    text("Search places").assertIsDisplayed()
  }

  /** rememberSaveable state is back after the activity is recreated, through the saved instance state's Bundle. */
  @Test
  fun recreationKeepsTheCounterTheSearchTheFilterAndTheSavedPlaces() {
    repeat(4) { label("Add").performClick() }
    text("Item 2").performClick()
    compose.onNode(hasSetTextAction()).performTextInput("kyoto")
    text("Saved 1").performClick()
    val before = compose.activity
    recreate()
    assertTrue("a new activity", compose.activity !== before)
    text("FAB clicks: 4").assertIsDisplayed()
    text("kyoto").assertIsDisplayed()
    text("Saved 1").assertIsOn()
    text("1 place").assertIsDisplayed()
    label("Saved").assertIsOn()
    label("Clear search").performClick()
    text("All").performClick()
    text("100 places").assertIsDisplayed()
  }

  /** Scrolls a place's page to its end, where its last controls are clear of the floating toolbar over them. */
  private fun toTheEnd() =
    repeat(3) { compose.onRoot().performTouchInput { swipeUp(startY = height * 0.7f, endY = height * 0.2f) } }

  /** What is only remembered starts again after a recreation, though the tab (saved) stays. */
  @Test
  fun recreationForgetsWhatIsOnlyRemembered() {
    text("Settings").performClick()
    compose.onNode(isToggleable()).assertIsOn().performClick().assertIsOff()
    recreate()
    text("Settings").assertIsSelected()
    compose.onNode(isToggleable()).assertIsOn()
  }

  /** A whole booking form survives a recreation: the page, every control, and the open confirmation over it. */
  @Test
  fun aHalfFilledBookingAndItsDialogSurviveRecreation() {
    label("Open Item 3").performClick()
    repeat(2) { text("More").performClick() }
    toTheEnd()
    text("Car").performClick()
    text("Camera").performClick()
    label("Book").performClick()
    val question = "4 by car to Reykjavik, 1 of 3 things packed."
    text(question).assertIsDisplayed()
    recreate()
    text(question).assertIsDisplayed()
    Espresso.pressBack()  // the dialog's own window takes the first back
    assertEquals(0, count(question))
    text("Travellers: 4").performScrollTo().assertIsDisplayed()
    text("Car").performScrollTo().assertIsOn()
    text("Train").assertIsOff()
    text("Camera").performScrollTo().assertIsOn()
    text("Passport").assertIsOff()
    Espresso.pressBack()  // the page's BackHandler the second
    text("Where to next?").assertIsDisplayed()
    assertFalse(compose.activity.isFinishing)
  }

  /** Typed in as month, day, year; the calendar then opens on that month with that day selected, and names its days. */
  @Test
  fun aDateTypedThenPickedOnTheCalendar() {
    val language = compose.activity.resources.configuration.locales[0].toLanguageTag()
    assumeTrue("the typed order and the names of the days are those of en-US, not $language", language == "en-US")
    label("Open Item 3").performClick()
    text("No date yet").assertIsDisplayed()
    label("Pick a date").performClick()
    label("Switch to text input mode").performClick()
    compose.onNode(hasSetTextAction()).performTextInput("02282028")
    text("Set date").performClick()
    text("Leaving Feb 28, 2028").assertIsDisplayed()

    label("Pick a date").performClick()
    text("February 2028").assertIsDisplayed()
    day("Monday, February 28, 2028").assertIsSelected()
    day("Tuesday, February 29, 2028").assertIsNotSelected().performClick()  // a leap year's
    text("Cancel").performClick()
    text("Leaving Feb 28, 2028").assertIsDisplayed()

    label("Pick a date").performClick()
    label("Change to next month").performClick()
    text("March 2028").assertIsDisplayed()
    day("Wednesday, March 1, 2028").performClick()
    text("Set date").performClick()
    text("Leaving Mar 1, 2028").assertIsDisplayed()
    recreate()
    text("Leaving Mar 1, 2028").assertIsDisplayed()
  }

  private fun day(name: String) = compose.onNode(hasText(name, substring = true) and hasClickAction())

  /** The slider answers a drag past either end and a tap on its track, in steps of 50, and the page's two texts follow it. */
  @Test
  fun theBudgetSliderFollowsTheFingerToBothEnds() {
    label("Open Item 3").performClick()
    text("11 days from $500").assertIsDisplayed()
    slider().performScrollTo().performTouchInput { swipe(center, centerRight + Offset(40f, 0f), 300) }
    text("Budget: $2000").assertIsDisplayed()
    slider().performTouchInput { swipe(center, centerLeft - Offset(40f, 0f), 300) }
    text("Budget: $100").assertIsDisplayed()
    slider().performTouchInput { click(Offset(width * 0.7f, centerY)) }
    val info = slider().fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo]
    assertEquals(100f..2000f, info.range)
    assertEquals("steps of 50: ${info.current}", 0f, info.current % 50f, 0f)
    assertEquals("70% of the way", 1430f, info.current, 80f)
    text("11 days from $${info.current.toInt()}").performScrollTo().assertIsDisplayed()
  }

  /** The stepper stops at 1 and 9, with its buttons disabled there, and one transport is chosen at a time. */
  @Test
  fun theStepperStopsAtItsLimitsAndOneTransportIsChosen() {
    label("Open Item 1").performClick()
    text("Fewer").performClick()
    text("Travellers: 1").assertIsDisplayed()
    text("Fewer").assertIsNotEnabled().performClick()
    text("Travellers: 1").assertIsDisplayed()
    repeat(8) { text("More").performClick() }
    text("Travellers: 9").assertIsDisplayed()
    text("More").assertIsNotEnabled()
    text("Fewer").assertIsEnabled()
    for (chosen in listOf("Plane", "Car", "Train")) {
      text(chosen).performScrollTo().performClick()
      for (t in listOf("Train", "Plane", "Car")) text(t).run { if (t == chosen) assertIsOn() else assertIsOff() }
    }
  }

  /** Scrolled to its end, the page's last button clears the floating toolbar; booking shows a snackbar that leaves. */
  @Test
  fun bookingFromTheEndOfThePageShowsASnackbar() {
    label("Open Item 4").performClick()
    toTheEnd()
    val book = text("Book Item 4").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
    val toolbar = label("Book").fetchSemanticsNode().boundsInRoot
    assertTrue("button $book above the toolbar $toolbar", book.bottom <= toolbar.top)
    text("Book Item 4").performClick()
    text("2 by train to Marrakesh, 0 of 3 things packed.").assertIsDisplayed()
    text("Not yet").performClick()
    assertEquals(0, count("Book Item 4?"))
    assertEquals("not booked", 0, count("Booked Item 4 for 2"))
    text("Book Item 4").performClick()
    text("Book").performClick()
    text("Booked Item 4 for 2").assertIsDisplayed()
    compose.mainClock.advanceTimeBy(6_000)  // SnackbarDuration.Short is 4 s
    assertEquals(0, count("Booked Item 4 for 2"))
  }

  /** A place saved on its page is saved in the list, and the list is where it was left. */
  @Test
  fun theListKeepsItsPlaceWhileAPageIsOpen() {
    list.performScrollToIndex(56)  // the header is item 0: 56 at the top, 57 under it
    val top = bounds("Item 57").top
    label("Open Item 57").performClick()
    text("Tbilisi").assertIsDisplayed()
    label("Save").performClick()
    label("Remove from saved").assertIsDisplayed()
    label("Back").performClick()
    assertEquals(top, bounds("Item 57").top, 0.5f)
    label("Saved").assertIsOn()
    assertEquals("only Item 57 is saved", 0, count("Save Item 57"))
    list.performScrollToNode(hasText("Where to next?"))
    text("Saved 1").assertIsDisplayed()
  }

  /** Flung to its end, the list shows its last row whole, clear of the FAB and the navigation bar. */
  @Test
  fun theLastRowScrollsClearOfTheFabAndTheNavigationBar() {
    var swipes = 0
    while (count("Item 100") == 0 && swipes++ < 60) list.performTouchInput { swipeUp(durationMillis = 60) }
    repeat(2) { list.performTouchInput { swipeUp() } }
    val row = text("Item 100").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
    val fab = compose.onNodeWithTag("fab").fetchSemanticsNode().boundsInRoot
    assertTrue("row $row above the FAB $fab", row.bottom <= fab.top)
    assertTrue(fab.bottom <= bounds("Home").top)
    assertTrue("99 above 100", bounds("Item 99").bottom <= row.top)
    assertEquals("the first rows have left", 0, count("Item 1"))
  }

  /** The menu's items are enabled by the state they act on, and the menu drops down from its button. */
  @Test
  fun theMenuFollowsWhatThereIsToClear() {
    label("More options").performClick()
    text("Clear saved places").assertIsNotEnabled()
    Espresso.pressBack()
    assertEquals(0, count("Clear saved places"))
    text("Item 1").performClick()
    label("More options").performClick()
    val clear = text("Clear saved places").assertIsEnabled().fetchSemanticsNode()
    val reset = text("Reset counter").fetchSemanticsNode()
    assertTrue(clear.positionOnScreen.y + clear.size.height <= reset.positionOnScreen.y + 0.5f)
    val button = label("More options").fetchSemanticsNode()
    assertTrue("the menu covers no less than its button's row down", clear.positionOnScreen.y >= button.positionOnScreen.y)
    val root = compose.activity.window.decorView.width
    assertTrue("at the window's end", clear.positionOnScreen.x > root / 2f - clear.size.width / 2f)
    assertTrue("inside the window", clear.positionOnScreen.x + clear.size.width <= root)
    text("Clear saved places").performClick()
    assertEquals(0, count("Clear saved places"))
    text("Saved 0").assertIsDisplayed()
    label("Save Item 1").assertIsOff()
  }

  /** A trip renamed in SQLite is renamed for the next activity too, and the other rows are as they were. */
  @Test
  fun aRenamedTripIsThereForTheNextActivity() {
    text("Trips").performClick()
    val names = listOf("Italian vacation", "Roman vacation")
    val before = names.single { count(it) == 1 }
    val after = names.single { it != before }
    try {
      text("Packing for $before").assertIsDisplayed()
      text(before).performClick()
      text("Packing for $after").assertIsDisplayed()
      recreate()
      text(after).assertIsDisplayed()
      assertEquals(0, count(before))
      assertTrue(bounds(after).bottom <= bounds("Tokyo weekend").top)
      assertTrue(bounds("Tokyo weekend").bottom <= bounds("Alps ski trip").top)
    } finally {
      Db(instrumentation.targetContext).use { it.rename(1, "Italian vacation") }
    }
  }

  /** Key events from a keyboard edit the focused field where its caret is. */
  @Test
  fun aHardwareKeyboardEditsTheTripNote() {
    text("Trips").performClick()
    val note = compose.onNode(hasSetTextAction())
    note.performClick().assertIsFocused()
    type("Pack Maps!")
    press(KeyEvent.KEYCODE_DEL)
    repeat(4) { press(KeyEvent.KEYCODE_DPAD_LEFT) }
    type("2 ")
    assertEquals("Pack 2 Maps", note.fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
    press(KeyEvent.KEYCODE_MOVE_HOME)
    press(KeyEvent.KEYCODE_FORWARD_DEL)
    assertEquals("ack 2 Maps", note.fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
    text("Trips").assertIsSelected()
  }

  private fun type(text: String) = text.forEach { compose.waitForIdle(); device.typeKeys("$it") }.also { compose.waitForIdle() }

  /** One key at a time: Compose's field moves the caret in the value of its last composition. */
  private fun press(code: Int) {
    compose.waitForIdle()
    device.pressKeyCode(code)
    compose.waitForIdle()
  }

  /** What an input method does: it is told of the Search action, composes a word, replaces it and commits. */
  @Test
  fun anInputMethodComposesTheSearch() {
    val field = compose.onNode(hasSetTextAction())
    field.performClick().assertIsFocused()
    val info = EditorInfo()
    lateinit var connection: InputConnection
    compose.runOnIdle {
      val view = checkNotNull(compose.activity.window.decorView.findFocus()) { "no view has focus" }
      assertTrue(view.onCheckIsTextEditor())
      connection = checkNotNull(view.onCreateInputConnection(info)) { "no input connection from $view" }
    }
    assertEquals(EditorInfo.IME_ACTION_SEARCH, info.imeOptions and EditorInfo.IME_MASK_ACTION)
    compose.runOnIdle {  // in one go: the device's own input method may end a composition it did not start
      connection.setComposingText("ber", 1)
      connection.setComposingText("hano", 1)  // replaces the composing word
      connection.commitText("hanoi", 1)
    }
    text("hanoi").assertIsDisplayed()
    text("Item 6").assertIsDisplayed()
    compose.runOnIdle {
      assertEquals("hanoi", connection.getTextBeforeCursor(20, 0).toString())
      connection.deleteSurroundingText(5, 0)
      connection.commitText("item 77", 1)
      assertTrue("the field takes the Search action", connection.performEditorAction(EditorInfo.IME_ACTION_SEARCH))
    }
    text("1 place").assertIsDisplayed()
    text("Item 77").assertIsDisplayed()
  }

  /**
   * An activity created with a night configuration paints the dark palette, icons of the status bar included, and keeps
   * its state. The test forces the configuration on the new instance: the system's own change to night is not covered.
   */
  @Test
  fun aNightConfigurationPaintsTheDarkPalette() {
    assertPalette(surface = 0xFFFFF7FF, counter = 0xFFC7B7FF, fab = 0xFFC6FE9E)
    assertTrue("dark icons on light", darkStatusIcons())
    repeat(2) { label("Add").performClick() }
    val night = object : Application.ActivityLifecycleCallbacks {
      @Suppress("DEPRECATION")
      override fun onActivityPreCreated(activity: Activity, state: Bundle?) {
        val config = Configuration(activity.resources.configuration)
        config.uiMode = (config.uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or Configuration.UI_MODE_NIGHT_YES
        activity.resources.updateConfiguration(config, activity.resources.displayMetrics)
      }
      override fun onActivityCreated(activity: Activity, state: Bundle?) {}
      override fun onActivityStarted(activity: Activity) {}
      override fun onActivityResumed(activity: Activity) {}
      override fun onActivityPaused(activity: Activity) {}
      override fun onActivityStopped(activity: Activity) {}
      override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}
      override fun onActivityDestroyed(activity: Activity) {}
    }
    val app = compose.activity.application
    app.registerActivityLifecycleCallbacks(night)
    try {
      recreate()
    } finally {
      app.unregisterActivityLifecycleCallbacks(night)
    }
    text("FAB clicks: 2").assertIsDisplayed()
    assertPalette(surface = 0xFF110B1A, counter = 0xFFCCBDFF, fab = 0xFFC4FB9B)
    assertFalse("light icons on dark", darkStatusIcons())
  }

  /** One activity shows one content after another, and each changes itself: every capture has the latest pixels. */
  @Test
  fun eachCaptureShowsTheContentSetLast() {
    for ((i, before, after) in listOf(Triple(1, Color.Red, Color.Blue), Triple(2, Color.Green, Color.Magenta), Triple(3, Color.Cyan, Color.Yellow))) {
      compose.runOnUiThread {
        compose.activity.setContent {
          var color by remember(i) { mutableStateOf(before) }  // the same place in the composition: without a key it is kept
          Box(Modifier.fillMaxSize().testTag("page $i").drawBehind { drawRect(color) }
            .clickable(interactionSource = null, indication = null) { color = after })
        }
      }
      fun middle() = compose.onNodeWithTag("page $i").captureToImage().toPixelMap().run { get(width / 2, height / 4) }
      assertEquals("content $i", before.toArgb(), middle().toArgb())
      compose.onNodeWithTag("page $i").performSemanticsAction(SemanticsActions.OnClick)
      assertEquals("content $i after its click", after.toArgb(), middle().toArgb())
    }
  }

  private fun darkStatusIcons() = compose.runOnUiThread {
    compose.activity.window.insetsController!!.systemBarsAppearance and WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS != 0
  }

  private fun assertPalette(surface: Long, counter: Long, fab: Long) {
    val title = bounds("ComposeApp")
    val card = bounds("Where to next?")
    val button = compose.onNodeWithTag("fab").fetchSemanticsNode().boundsInRoot
    val pixels = compose.onRoot().captureToImage().toPixelMap()
    fun check(what: String, expected: Long, x: Float, y: Float) {
      val got = pixels[x.toInt(), y.toInt()]
      val want = Color(expected)
      assertTrue("$what: ${"%08X".format(got.toArgb())}, not ${"%08X".format(want.toArgb())}", abs(got.red - want.red) < 0.012f &&
          abs(got.green - want.green) < 0.012f && abs(got.blue - want.blue) < 0.012f)
    }
    check("surface", surface, 8f, title.center.y)
    check("counter card", counter, card.left - 12f, card.center.y)
    check("fab", fab, button.left + button.width * 0.2f, button.center.y)
  }

  /** On its side the window is expanded: a rail at the start and several columns, with the state carried over. */
  @Test
  fun landscapeHasARailAndAGridAndPortraitTheBarAgain() {
    label("Add").performClick()
    text("Item 2").performClick()
    assertWindowBadge("compact")
    assertTrue("a bar: tabs side by side", bounds("Home").right <= bounds("Trips").left)
    try {
      device.setOrientationLeft()
      compose.waitUntil("landscape", 10_000) { compose.runOnUiThread { compose.activity.resources.configuration.orientation } ==
          Configuration.ORIENTATION_LANDSCAPE }
      compose.waitForIdle()
      assertWindowBadge("expanded")
      assertTrue("a rail: tabs one under another", bounds("Home").bottom <= bounds("Trips").top)
      text("Home").assertIsSelected()
      text("FAB clicks: 1").assertIsDisplayed()
      assertTrue(bounds("Trips").right <= bounds("FAB clicks: 1").left)
      list.performScrollToNode(hasText("Item 4"))
      assertEquals("one row", bounds("Item 1").top, bounds("Item 2").top, 0.5f)
      assertTrue("two columns", bounds("Item 1").right <= bounds("Item 2").left)
      label("Saved").assertIsOn()
    } finally {
      device.setOrientationNatural()
      device.unfreezeRotation()
    }
    compose.waitUntil("portrait", 10_000) { compose.runOnUiThread { compose.activity.resources.configuration.orientation } ==
        Configuration.ORIENTATION_PORTRAIT }
    compose.waitForIdle()
    assertWindowBadge("compact")
    assertTrue(bounds("Home").right <= bounds("Trips").left)
    list.performScrollToNode(hasText("FAB clicks: 1"))
  }

  /** The top bar's badge: the width class and the window's size in dp, from the platform's own window metrics. */
  private fun assertWindowBadge(widthClass: String) {
    val window = compose.runOnUiThread {
      val b = compose.activity.windowManager.currentWindowMetrics.bounds
      val d = compose.activity.resources.displayMetrics.density
      "${(b.width() / d).toInt()}×${(b.height() / d).toInt()}"
    }
    text("$widthClass $window").assertIsDisplayed()
  }

  /** What a screen reader is told: roles, states, labels that follow the state, and targets of 48 dp at least. */
  @Test
  fun controlsHaveRolesStatesAndLabels() {
    label("Add").assert(role(Role.Button))
    for (tab in listOf("Home", "Trips", "Settings", "Shader")) text(tab).assert(role(Role.Tab))
    text("Home").assertIsSelected()
    text("Trips").assertIsNotSelected()
    label("Save Item 1").assertIsOff().performClick()
    assertEquals("the label follows the state", 0, compose.onAllNodes(hasContentDescription("Save Item 1")).fetchSemanticsNodes().size)
    label("Saved").assertIsOn()
    val least = 48 * compose.activity.resources.displayMetrics.density - 0.5f
    for (name in listOf("Saved", "Open Item 1", "More options", "Add")) {
      val target = label(name).fetchSemanticsNode().touchBoundsInRoot
      assertTrue("$name $target", target.width >= least && target.height >= least)
    }
    label("Open Item 1").performClick()
    toTheEnd()
    text("Passport").assert(role(Role.Checkbox)).assertIsOff().performClick().assertIsOn()
    text("More").performScrollTo().assert(role(Role.Button))
  }
}
