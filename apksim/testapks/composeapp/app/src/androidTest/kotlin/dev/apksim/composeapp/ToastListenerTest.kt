package dev.apksim.composeapp

import android.view.accessibility.AccessibilityEvent
import android.widget.Toast
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/**
 * A shown toast reaches the listener of the test's UiAutomation (ShadowSimToast), and only that test's: each test of a run
 * starts afresh, so a listener an earlier test set hears nothing of a later one, not even the toast that the later test's
 * Application shows as it is made. The two tests run in this order, in one process.
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class ToastListenerTest {
  private fun toast(text: String) {
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    instrumentation.runOnMainSync { Toast.makeText(instrumentation.targetContext, text, Toast.LENGTH_SHORT).show() }
  }

  @Test
  fun a_aToastReachesTheListenerOfTheTestsUiAutomation() {
    InstrumentationRegistry.getInstrumentation().uiAutomation.setOnAccessibilityEventListener { event ->
      if (event.eventType == AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED && event.className == Toast::class.java.name) {
        heard.addAll(event.text.map { it.toString() })
      }
    }
    toast("first")
    assertTrue("heard: $heard", heard.contains("first"))
    // For the next test's setup: with the engine on, this listener is connected (getWindows), and the toast that test's
    // Application shows while it is made must not reach it.
    InstrumentationRegistry.getInstrumentation().uiAutomation.windows
    System.setProperty(TOAST_ON_CREATE, "created")
  }

  @Test
  fun b_aLaterTestThatNeverUsedUiAutomationDoesNotFeedThatListener() {
    System.clearProperty(TOAST_ON_CREATE)
    toast("second")
    assertFalse("heard: $heard", heard.contains("second"))
    assertFalse("the toast of this test's Application reached an earlier test's listener: $heard", heard.contains("created"))
  }

  private companion object {
    const val TOAST_ON_CREATE = "dev.apksim.testapp.toast_on_create"
    val heard: MutableList<String> = java.util.Collections.synchronizedList(ArrayList())
  }
}
