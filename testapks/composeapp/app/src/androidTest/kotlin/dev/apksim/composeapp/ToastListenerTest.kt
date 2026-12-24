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
 * starts afresh, so a listener an earlier test set hears nothing of a later one. The two tests run in this order, in one process.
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
  }

  @Test
  fun b_aLaterTestThatNeverUsedUiAutomationDoesNotFeedThatListener() {
    toast("second")
    assertFalse("heard: $heard", heard.contains("second"))
  }

  private companion object {
    val heard: MutableList<String> = java.util.Collections.synchronizedList(ArrayList())
  }
}
