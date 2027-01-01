package dev.apksim.composeapp

import android.app.AlertDialog
import android.content.Context
import android.os.Build
import android.os.SystemClock
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.widget.Button
import android.widget.EditText
import androidx.activity.ComponentActivity
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.material3.AlertDialog as M3AlertDialog
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.activity.addCallback
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Instrumentation's input methods (sendKeySync, sendKeyDownUpSync, sendCharacterSync, sendStringSync,
 * sendPointerSync, sendTrackballEventSync) called from a test body. A device runs the body on the instrumentation
 * thread: the event goes to the focused window (a dialog's, when one is open) and the call returns once the app has
 * handled it. Each also switches touch mode as the device's input stages do: a typing or navigation key leaves it, a
 * touch going down enters it. Called on the main thread itself (inside runOnMainSync) they throw, on a device too.
 */
@RunWith(AndroidJUnit4::class)
class InstrumentationInputTest {
  @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()
  // The display keeps its touch mode from test to test, so an earlier test that ended after a key would leave it off.
  // Set as the test is made, before the rule starts the activity.
  private val instrumentation = InstrumentationRegistry.getInstrumentation().also { it.setInTouchMode(true) }

  private val onApksim = Build.FINGERPRINT == "robolectric"

  @After
  fun backToTouchMode() {
    instrumentation.setInTouchMode(true)  // a device keeps the mode from test to test
  }

  private fun activityInTouchMode(): Boolean {
    var t = false
    rule.runOnIdle { t = rule.activity.window.decorView.isInTouchMode }
    return t
  }

  /** The reported pattern: Back from the body closes a Compose dialog. */
  @Test
  fun backKeyDismissesAComposeDialog() {
    var shown by mutableStateOf(true)
    rule.setContent {
      if (shown) M3AlertDialog(onDismissRequest = { shown = false }, confirmButton = {}, text = { Text("hi") })
    }
    rule.waitForIdle()
    instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
    rule.runOnIdle { assertFalse(shown) }
  }

  /** A framework dialog is the focused window: Back goes to it, not to the activity under it. */
  @Test
  fun backKeyGoesToTheFocusedFrameworkDialog() {
    rule.setContent { Box(Modifier.size(100.dp)) }
    lateinit var dialog: AlertDialog
    rule.runOnIdle { dialog = AlertDialog.Builder(rule.activity).setMessage("hi").show() }
    // A device's window manager gives the new window the focus a moment after it is drawn; keys go to the focused one.
    rule.waitUntil(5_000) { dialog.window!!.decorView.hasWindowFocus() }
    instrumentation.sendKeySync(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_BACK))
    instrumentation.sendKeySync(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_BACK))
    instrumentation.waitForIdleSync()
    rule.runOnIdle {
      assertFalse("the dialog", dialog.isShowing)
      assertFalse("the activity stays", rule.activity.isFinishing)
    }
  }

  /** A hidden dialog (Dialog.hide) is not the focused window: Back goes to the activity under it. */
  @Test
  fun backKeyPassesOverAHiddenDialog() {
    rule.setContent { Box(Modifier.size(100.dp)) }
    var backs = 0
    lateinit var dialog: AlertDialog
    rule.runOnIdle {
      rule.activity.onBackPressedDispatcher.addCallback(rule.activity) { backs++ }
      dialog = AlertDialog.Builder(rule.activity).setMessage("hi").show()
    }
    rule.waitUntil(5_000) { dialog.window!!.decorView.hasWindowFocus() }
    rule.runOnIdle { dialog.hide() }
    // A device gives the activity's window the focus back a moment later; apksim picks the window as the key comes.
    if (!onApksim) rule.waitUntil(5_000) { rule.activity.window.decorView.hasWindowFocus() }
    instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
    instrumentation.waitForIdleSync()
    rule.runOnIdle {
      assertEquals("the activity's back", 1, backs)
      assertTrue("the hidden dialog is not dismissed", dialog.window!!.decorView.isAttachedToWindow)
      dialog.dismiss()
    }
  }

  /** A dialog shown just before the key, not laid out yet, gets it all the same, not the activity under it. */
  @Test
  fun backKeyGoesToADialogJustShown() {
    assumeTrue("a device moves the focus a moment after show()", onApksim)
    rule.setContent { Box(Modifier.size(100.dp)) }
    var backs = 0
    lateinit var dialog: AlertDialog
    rule.waitForIdle()
    rule.activity.runOnUiThread {
      rule.activity.onBackPressedDispatcher.addCallback(rule.activity) { backs++ }
      dialog = AlertDialog.Builder(rule.activity).setMessage("hi").show()
    }
    instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
    instrumentation.waitForIdleSync()
    rule.runOnIdle {
      assertFalse("the dialog", dialog.isShowing)
      assertEquals("the activity's back", 0, backs)
    }
  }

  /** With no dialog, Back reaches the activity: its back dispatcher's callback runs. */
  @Test
  fun backKeyReachesTheActivity() {
    rule.setContent { Box(Modifier.size(100.dp)) }
    var backs = 0
    rule.runOnIdle { rule.activity.onBackPressedDispatcher.addCallback(rule.activity) { backs++ } }
    instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
    instrumentation.waitForIdleSync()
    rule.runOnIdle { assertEquals(1, backs) }
  }

  /** A device's keyboard (IME) sees the keys first and may hand the text on a moment after the call returns. */
  private fun awaitText(expected: String, text: () -> String) {
    var last = ""
    try {
      rule.waitUntil(5_000) { last = text(); last == expected }
    } catch (e: Throwable) {
      assertEquals(expected, last)
      throw e
    }
  }

  private fun focusedEditText(): EditText {
    lateinit var edit: EditText
    rule.setContent { AndroidView(factory = { c: Context -> EditText(c).also { edit = it } }, Modifier.fillMaxWidth()) }
    rule.runOnIdle { assertTrue(edit.requestFocus()) }
    return edit
  }

  @Test
  fun sendStringSyncTypesIntoTheFocusedEditText() {
    val edit = focusedEditText()
    instrumentation.sendStringSync("Hi 42!")
    awaitText("Hi 42!") { edit.text.toString() }
  }

  @Test
  fun sendCharacterSyncAndKeyDownUpEditTheFocusedEditText() {
    val edit = focusedEditText()
    instrumentation.sendCharacterSync(KeyEvent.KEYCODE_A)
    instrumentation.sendCharacterSync(KeyEvent.KEYCODE_B)
    instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_DEL)
    instrumentation.sendCharacterSync(KeyEvent.KEYCODE_C)
    awaitText("ac") { edit.text.toString() }
  }

  @Test
  fun sendStringSyncTypesIntoAFocusedComposeTextField() {
    val state = TextFieldState()
    rule.setContent { BasicTextField(state, Modifier.fillMaxWidth().height(80.dp).testTag("field")) }
    rule.onNodeWithTag("field").performSemanticsAction(SemanticsActions.RequestFocus) { it() }
    instrumentation.sendStringSync("abc")
    awaitText("abc") { state.text.toString() }
  }

  private fun screenCenter(v: View): Pair<Float, Float> {
    val at = IntArray(2)
    var c = 0f to 0f
    rule.runOnIdle {
      v.getLocationOnScreen(at)
      c = (at[0] + v.width / 2f) to (at[1] + v.height / 2f)
    }
    return c
  }

  private fun tap(x: Float, y: Float) {
    val down = SystemClock.uptimeMillis()
    instrumentation.sendPointerSync(MotionEvent.obtain(down, down, MotionEvent.ACTION_DOWN, x, y, 0))
    instrumentation.sendPointerSync(MotionEvent.obtain(down, SystemClock.uptimeMillis(), MotionEvent.ACTION_UP, x, y, 0))
    instrumentation.waitForIdleSync()
  }

  @Test
  fun sendPointerSyncClicksAView() {
    var clicks = 0
    lateinit var button: Button
    rule.setContent {
      Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        AndroidView(factory = { c: Context -> Button(c).apply { text = "tap"; setOnClickListener { clicks++ } }.also { button = it } })
      }
    }
    val (x, y) = screenCenter(button)
    tap(x, y)
    rule.runOnIdle { assertEquals(1, clicks) }
  }

  /** The click a view posts on its up has run when the call returns, also behind a frame the press asked for. */
  @Test
  fun sendPointerSyncRunsThePostedClick() {
    assumeTrue("a device's main thread may run it a moment later", onApksim)
    var clicks = 0
    lateinit var button: Button
    rule.setContent {
      AndroidView(factory = { c: Context ->
        Button(c).apply { text = "tap"; setOnClickListener { clicks++ } }.also { button = it }
      })
    }
    val (x, y) = screenCenter(button)
    val down = SystemClock.uptimeMillis()
    instrumentation.sendPointerSync(MotionEvent.obtain(down, down, MotionEvent.ACTION_DOWN, x, y, 0))
    rule.activity.runOnUiThread { button.requestLayout() }  // a traversal, whose barrier holds what is posted after it
    instrumentation.sendPointerSync(MotionEvent.obtain(down, SystemClock.uptimeMillis(), MotionEvent.ACTION_UP, x, y, 0))
    assertEquals(1, clicks)
  }

  @Test
  fun sendPointerSyncClicksAComposeClickable() {
    var clicks = 0
    rule.setContent {
      Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Box(Modifier.size(120.dp).testTag("box").clickable { clicks++ })
      }
    }
    val b = rule.onNodeWithTag("box").fetchSemanticsNode().boundsInWindow
    val at = IntArray(2)
    rule.runOnIdle { rule.activity.window.decorView.getLocationOnScreen(at) }
    tap(at[0] + b.center.x, at[1] + b.center.y)
    rule.runOnIdle { assertEquals(1, clicks) }
  }

  /** A typing or navigation key leaves touch mode, as ViewRootImpl's early input stage does; a touch enters it again. */
  @Test
  fun aKeyLeavesTouchModeAndAPointerDownEntersIt() {
    lateinit var button: Button
    rule.setContent {
      Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        AndroidView(factory = { c: Context -> Button(c).apply { text = "tap" }.also { button = it } })
      }
    }
    assertTrue(activityInTouchMode())
    instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_DPAD_DOWN)
    assertFalse("after a D-pad key", activityInTouchMode())
    val (x, y) = screenCenter(button)
    tap(x, y)
    assertTrue("after a tap", activityInTouchMode())
    instrumentation.sendCharacterSync(KeyEvent.KEYCODE_A)
    assertFalse("after a typing key", activityInTouchMode())
  }

  /** Back is neither a typing nor a navigation key: it leaves touch mode alone. */
  @Test
  fun backLeavesTouchModeAlone() {
    var shown by mutableStateOf(true)
    rule.setContent {
      if (shown) M3AlertDialog(onDismissRequest = { shown = false }, confirmButton = {}, text = { Text("hi") })
    }
    rule.waitForIdle()
    instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
    rule.runOnIdle { assertFalse(shown) }
    assertTrue(activityInTouchMode())
  }

  /** A trackball event goes to the focused view of the focused window. */
  @Test
  fun sendTrackballEventSyncReachesTheFocusedView() {
    var moves = 0
    lateinit var view: View
    rule.setContent {
      AndroidView(factory = { c: Context ->
        object : View(c) {
          override fun onTrackballEvent(event: MotionEvent): Boolean {
            if (event.isFromSource(InputDevice.SOURCE_TRACKBALL)) moves++
            return true
          }
        }.apply { isFocusable = true; isFocusableInTouchMode = true }.also { view = it }
      }, Modifier.size(100.dp))
    }
    rule.runOnIdle { assertTrue(view.requestFocus()) }
    val now = SystemClock.uptimeMillis()
    instrumentation.sendTrackballEventSync(MotionEvent.obtain(now, now, MotionEvent.ACTION_MOVE, 1f, 0f, 0))
    rule.runOnIdle { assertEquals(1, moves) }
  }

  /** As backKeyGoesToADialogJustShown, for a trackball move. */
  @Test
  fun sendTrackballEventSyncGoesToADialogJustShown() {
    assumeTrue("a device moves the focus a moment after show()", onApksim)
    rule.setContent { Box(Modifier.size(100.dp)) }
    var moves = 0
    lateinit var dialog: AlertDialog
    rule.waitForIdle()
    rule.activity.runOnUiThread {
      val view = object : View(rule.activity) {
        override fun onTrackballEvent(event: MotionEvent): Boolean {
          moves++
          return true
        }
      }.apply { isFocusable = true; isFocusableInTouchMode = true; minimumHeight = 100 }
      dialog = AlertDialog.Builder(rule.activity).setView(view).show()
      view.requestFocus()
    }
    val now = SystemClock.uptimeMillis()
    instrumentation.sendTrackballEventSync(MotionEvent.obtain(now, now, MotionEvent.ACTION_MOVE, 1f, 0f, 0))
    rule.runOnIdle {
      assertEquals(1, moves)
      dialog.dismiss()
    }
  }

  /** From a thread of the test's own, as on a device: the call returns once the event has been handled. */
  @Test
  fun aBackgroundThreadCanSendKeys() {
    var shown by mutableStateOf(true)
    rule.setContent {
      if (shown) M3AlertDialog(onDismissRequest = { shown = false }, confirmButton = {}, text = { Text("hi") })
    }
    rule.waitForIdle()
    val done = CountDownLatch(1)
    var failure: Throwable? = null
    Thread {
      try {
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
      } catch (t: Throwable) {
        failure = t
      }
      done.countDown()
    }.start()
    assertTrue(done.await(10, TimeUnit.SECONDS))
    failure?.let { throw it }
    rule.runOnIdle { assertFalse(shown) }
  }

  /** Sends Back from a thread of the test's own, with apksim's limit for undelivered input; gives what it threw. */
  private fun backFromAThread(limitMs: Long, wait: (Thread, CountDownLatch) -> Unit): Throwable? {
    var failure: Throwable? = null
    val done = CountDownLatch(1)
    System.setProperty("apksim.inputTimeout", "$limitMs")
    try {
      val sender = Thread {
        try {
          instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        } catch (t: Throwable) {
          failure = t
        }
        done.countDown()
      }
      sender.start()
      wait(sender, done)
    } finally {
      System.clearProperty("apksim.inputTimeout")
    }
    return failure
  }

  /**
   * A body in Thread.join holds the main thread the key needs, so on apksim neither would go on: the call gives up and
   * says where the main thread waits. A device's main thread is free, and the key arrives.
   */
  @Test(timeout = 20_000)
  fun aKeyTheBlockedBodyHoldsBackSaysSo() {
    assumeTrue("the body has its own thread on a device", onApksim)
    rule.setContent { Box(Modifier.size(100.dp)) }
    rule.waitForIdle()
    val failure = backFromAThread(limitMs = 500) { sender, _ -> sender.join() }
    assertTrue("$failure", failure is IllegalStateException)
    assertTrue(failure!!.message!!, failure.message!!.contains("blocked in"))
    assertTrue("the main thread's stack", failure.cause!!.stackTrace.any { it.methodName == "join" })
  }

  /** A handler slower than that limit is waited for: only input that never reached the main thread is given up. */
  @Test
  fun aSlowHandlerIsWaitedFor() {
    rule.setContent { Box(Modifier.size(100.dp)) }
    var backs = 0
    rule.runOnIdle {
      rule.activity.onBackPressedDispatcher.addCallback(rule.activity) {
        // An untimed wait, as the blocked body's: only that the handler has started tells the two apart.
        Thread { Thread.sleep(1_000) }.also { it.start() }.join()
        backs++
      }
    }
    val failure = backFromAThread(limitMs = 200) { _, done -> assertTrue(done.await(10, TimeUnit.SECONDS)) }
    failure?.let { throw it }
    rule.runOnIdle { assertEquals(1, backs) }
  }

  /** On the main thread itself the framework refuses, on a device too: the call would wait on its own thread. */
  @Test
  fun onTheMainThreadTheyThrow() {
    rule.setContent { Box(Modifier.size(100.dp)) }
    instrumentation.runOnMainSync {
      val e = assertThrows(RuntimeException::class.java) { instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_A) }
      assertNotNull(e.message)
      assertTrue(e.message!!, e.message!!.contains("main application thread"))
      val now = SystemClock.uptimeMillis()
      assertThrows(RuntimeException::class.java) {
        instrumentation.sendPointerSync(MotionEvent.obtain(now, now, MotionEvent.ACTION_DOWN, 1f, 1f, 0))
      }
    }
  }
}
