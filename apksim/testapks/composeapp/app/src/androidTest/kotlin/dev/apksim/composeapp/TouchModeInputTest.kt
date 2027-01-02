package dev.apksim.composeapp

import android.os.Build
import android.os.SystemClock
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.widget.PopupWindow
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.input.InputModeManager
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.platform.LocalInputModeManager
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.click
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.test.core.app.ActivityScenario
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.action.ViewActions
import androidx.test.espresso.matcher.RootMatchers.isPlatformPopup
import androidx.test.espresso.matcher.ViewMatchers.withId
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Touch mode in test runs: it belongs to the display, not to a window. A key injected the way a device's input
 * arrives (UiAutomation, Espresso, UiDevice) leaves it for every window, a touch injected so enters it again, and a
 * window opened afterwards starts in the display's mode, as does one an app opens after leaving it itself (Compose's
 * requestInputMode(Keyboard), View.requestFocusFromTouch). Compose's own performTouchInput/performKeyInput hand
 * events to the view and change nothing, on a device too. Each step here was checked on API 31 (ATD) and 36
 * emulators. A device keeps the mode from test to test, so each test here puts it back as it found it (touch).
 */
@RunWith(AndroidJUnit4::class)
class TouchModeInputTest {
  @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
  // The display keeps its touch mode from test to test, so an earlier test that ended after a key would leave it off.
  // Set as the test is made, before the rule starts the activity.
  private val instrumentation = InstrumentationRegistry.getInstrumentation().also { it.setInTouchMode(true) }

  @After
  fun backToTouchMode() {
    instrumentation.setInTouchMode(true)  // the display's, for the next test (on API 31 too, for its windows)
  }

  private fun activityInTouchMode(): Boolean {
    var t = false
    rule.runOnIdle { t = rule.activity.window.decorView.isInTouchMode }
    return t
  }

  private fun injectKey(code: Int) {
    val now = SystemClock.uptimeMillis()
    assertTrue(instrumentation.uiAutomation.injectInputEvent(KeyEvent(now, now, KeyEvent.ACTION_DOWN, code, 0), true))
    assertTrue(instrumentation.uiAutomation.injectInputEvent(KeyEvent(now, now, KeyEvent.ACTION_UP, code, 0), true))
    rule.waitForIdle()
  }

  /** The issue's first pattern: a clickable takes focus from RequestFocus only out of touch mode (Compose 1.8+). */
  @Test
  fun aClickableTakesRequestFocusOnlyOutOfTouchMode() {
    rule.setContent { Box(Modifier.size(100.dp).testTag("row").clickable {}) }
    assertTrue("the window starts in the display's mode, touch", activityInTouchMode())
    rule.onNodeWithTag("row").performSemanticsAction(SemanticsActions.RequestFocus) { it() }
    rule.onNodeWithTag("row").assertIsNotFocused()
    injectKey(KeyEvent.KEYCODE_TAB)
    assertFalse("an injected Tab leaves touch mode", activityInTouchMode())
    rule.onNodeWithTag("row").performSemanticsAction(SemanticsActions.RequestFocus) { it() }
    rule.onNodeWithTag("row").assertIsFocused()
  }

  /** The issue's second pattern: leaving touch mode in the activity applies to a dialog opened afterwards. */
  @Test
  fun keyboardModeCarriesIntoADialog() {
    var dialogView: View? = null
    rule.setContent {
      val inputMode = LocalInputModeManager.current
      LaunchedEffect(Unit) { inputMode.requestInputMode(InputMode.Keyboard) }
      Dialog(onDismissRequest = {}) {
        dialogView = LocalView.current
        Box(Modifier.size(100.dp).testTag("inDialog").clickable {})
      }
    }
    rule.waitForIdle()
    assertFalse(activityInTouchMode())
    rule.runOnIdle { assertFalse("the dialog's window starts out of touch mode", dialogView!!.isInTouchMode) }
    rule.onNodeWithTag("inDialog").performSemanticsAction(SemanticsActions.RequestFocus) { it() }
    rule.onNodeWithTag("inDialog").assertIsFocused()
  }

  /** The issue's third pattern: a tap injected with UiDevice.click puts the window back in touch mode. */
  @Test
  fun uiDeviceClickReentersTouchMode() {
    lateinit var inputModeManager: InputModeManager
    rule.setContent {
      inputModeManager = LocalInputModeManager.current
      BasicTextField(rememberTextFieldState(), Modifier.fillMaxWidth().height(80.dp).testTag("field"))
    }
    rule.runOnIdle { inputModeManager.requestInputMode(InputMode.Keyboard) }
    rule.waitUntil(5_000) { inputModeManager.inputMode == InputMode.Keyboard }
    val c = rule.onNodeWithTag("field").fetchSemanticsNode().boundsInWindow.center
    val onScreen = IntArray(2)
    rule.runOnIdle { rule.activity.window.decorView.getLocationOnScreen(onScreen) }
    UiDevice.getInstance(instrumentation).click((c.x + onScreen[0]).toInt(), (c.y + onScreen[1]).toInt())
    rule.waitUntil(5_000) { inputModeManager.inputMode == InputMode.Touch }
  }

  /** Espresso injects through the input system on a device: its keys leave touch mode, its clicks enter it. */
  @Test
  fun espressoKeysLeaveTouchModeAndClicksEnterIt() {
    rule.setContent { Box(Modifier.size(100.dp).clickable {}) }
    onView(withId(android.R.id.content)).perform(ViewActions.pressKey(KeyEvent.KEYCODE_TAB))
    assertFalse(activityInTouchMode())
    onView(withId(android.R.id.content)).perform(ViewActions.click())
    assertTrue(activityInTouchMode())
  }

  /** A PopupWindow (a Spinner's list, a menu) is a window of its own: a click in it re-enters touch mode for all. */
  @Test
  fun espressoClickInAPopupWindowReentersTouchMode() {
    rule.setContent { Box(Modifier.size(100.dp)) }
    lateinit var popup: PopupWindow
    rule.runOnIdle {
      val text = TextView(rule.activity).apply { text = "in popup" }
      popup = PopupWindow(text, 400, 200, true)
      popup.showAtLocation(rule.activity.window.decorView, Gravity.CENTER, 0, 0)
    }
    injectKey(KeyEvent.KEYCODE_TAB)  // to the popup, the focused window
    rule.runOnIdle { assertFalse("the popup after a key", popup.contentView.isInTouchMode) }
    onView(withText("in popup")).inRoot(isPlatformPopup()).perform(ViewActions.click())
    rule.runOnIdle { assertTrue("the popup after a click", popup.contentView.isInTouchMode) }
    rule.runOnIdle { popup.dismiss() }
  }

  /**
   * A typing key leaves touch mode too (not only navigation keys), in every window at once on API 36 (on
   * API 31 a window below the focused one heard of it only when it gained focus).
   */
  @Test
  fun anInjectedKeyLeavesTouchModeInEveryWindow() {
    var dialogView: View? = null
    rule.setContent {
      Dialog(onDismissRequest = {}) {
        dialogView = LocalView.current
        Box(Modifier.size(100.dp))
      }
    }
    rule.waitForIdle()
    rule.runOnIdle { assertTrue(dialogView!!.isInTouchMode) }
    injectKey(KeyEvent.KEYCODE_A)
    rule.runOnIdle { assertFalse("the dialog (focused window)", dialogView!!.isInTouchMode) }
    if (Build.VERSION.SDK_INT >= 36) assertFalse("the activity under it", activityInTouchMode())
  }

  /** Compose's test input goes straight to the view, past the input system, so it leaves the mode alone. */
  @OptIn(ExperimentalTestApi::class)
  @Test
  fun composeTestInputLeavesTouchModeAlone() {
    rule.setContent { Box(Modifier.size(100.dp).testTag("box").clickable {}) }
    rule.onNodeWithTag("box").performKeyInput { pressKey(Key.Tab) }
    assertTrue("performKeyInput", activityInTouchMode())
    injectKey(KeyEvent.KEYCODE_TAB)
    rule.onNodeWithTag("box").performTouchInput { click() }
    assertFalse("performTouchInput", activityInTouchMode())
  }

  /** The mode is the display's: an activity started after another left touch mode starts out of it. */
  @Test
  fun aLaterActivityStartsInTheDisplaysMode() {
    rule.setContent { Box(Modifier.size(100.dp)) }
    injectKey(KeyEvent.KEYCODE_TAB)
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      instrumentation.waitForIdleSync()
      scenario.onActivity { assertFalse(it.window.decorView.isInTouchMode) }
    }
  }

  /** Instrumentation.setInTouchMode reaches the windows already open (API 36; API 31 told only later windows). */
  @Test
  fun setInTouchModeReachesOpenWindows() {
    assumeTrue(Build.VERSION.SDK_INT >= 36)
    rule.setContent { Box(Modifier.size(100.dp)) }
    instrumentation.setInTouchMode(false)
    instrumentation.waitForIdleSync()
    assertEquals(false, activityInTouchMode())
    instrumentation.setInTouchMode(true)
    instrumentation.waitForIdleSync()
    assertEquals(true, activityInTouchMode())
  }
}
