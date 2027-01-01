package dev.apksim.composeapp

import android.content.Intent
import android.graphics.Rect
import android.net.Uri
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import java.util.regex.Pattern
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * UiAutomator, as Macrobenchmark journeys and device-level E2E suites drive an app: no Compose rule, only what the
 * accessibility tree shows (apksim's ShadowSimUiAutomation on apksim, the system's UiAutomation on a device).
 */
@RunWith(AndroidJUnit4::class)
class UiAutomatorTest {
  private val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())

  @Test
  fun findsByTextAndClicksByDescription() {
    ActivityScenario.launch(MainActivity::class.java).use {
      assertNotNull(device.wait(Until.findObject(By.text("FAB clicks: 0")), 5_000))
      device.findObject(By.desc("Add")).click()
      device.findObject(By.desc("Add")).click()
      assertTrue(device.wait(Until.hasObject(By.text("FAB clicks: 2")), 5_000))
    }
  }

  @Test
  fun findsByResourceId() {
    ActivityScenario.launch(MainActivity::class.java).use {
      val fab = device.wait(Until.findObject(By.res("fab")), 5_000)
      assertNotNull(fab)
      assertTrue(fab.isClickable)
      assertTrue(fab.visibleBounds.width() > 0)
    }
  }

  @Test
  fun opensATabAndReadsTheList() {
    ActivityScenario.launch(MainActivity::class.java).use {
      device.wait(Until.findObject(By.text("Trips")), 5_000).click()
      assertNotNull(device.wait(Until.findObject(By.text(Pattern.compile("(Italian|Roman) vacation"))), 5_000))
    }
  }

  /**
   * UiDevice.swipe (and drag, UiObject.swipe*, UiScrollable) waits for a Choreographer frame after every step: it
   * posts to the main looper and blocks on a latch. A test body runs on the main thread here, where that wait used to
   * time out after 5 s a step ("Timed out waiting for VSync frame."): 20 steps took 100 s.
   */
  @Test
  fun swipeScrollsTheListWithoutWaitingForFrames() {
    ActivityScenario.launch(MainActivity::class.java).use {
      val item = Pattern.compile("Item (\\d+)")
      assertNotNull(device.wait(Until.findObject(By.text("Item 1")), 5_000))
      // With --realtime-clock the list may still be settling after the swipe, so a row matched by text can have none
      // when read again: skip it.
      fun firstItem() = device.findObjects(By.text(item)).mapNotNull { it.text }
        .minOf { item.matcher(it).also { m -> m.find() }.group(1).toInt() }
      val before = firstItem()
      val start = System.nanoTime()
      val x = device.displayWidth / 2
      assertTrue(device.swipe(x, device.displayHeight * 3 / 4, x, device.displayHeight / 4, 20))
      device.waitForIdle()
      val ms = (System.nanoTime() - start) / 1_000_000
      assertTrue("swipe took $ms ms", ms < 5_000)
      // The list moved: the first item on screen is further down it, and past item 3 only if it was flung too. In real
      // time that is up to the machine: 40 ms without a step just before the finger lifts is a finger that had stopped
      // to Compose's velocity tracker (on a device as well), and the list stays where it was let go.
      val realTime = InstrumentationRegistry.getArguments().getString("realtimeClock") == "true"
      val first = firstItem()
      assertTrue("first item on screen: $first, before the swipe $before", first > if (realTime) before else 3)
    }
  }

  @Test
  fun rotationTurnsTheDisplayAndTheApp() {
    ActivityScenario.launch(MainActivity::class.java).use {
      val size = Pattern.compile("(compact|medium|expanded) (\\d+)×(\\d+)")
      assertNotNull(device.wait(Until.findObject(By.text(size)), 5_000))
      try {
        device.setOrientationLeft()
        assertTrue("display ${device.displayWidth}x${device.displayHeight}", device.displayWidth > device.displayHeight)
        // The top bar shows the window size class and size in dp: on its side, wider than tall.
        val label = device.wait(Until.findObject(By.text(size)), 5_000).text
        val m = size.matcher(label).also { it.find() }
        assertTrue(label, m.group(2).toInt() > m.group(3).toInt())
        device.setOrientationNatural()
        assertTrue(device.displayWidth < device.displayHeight)
        assertEquals(0, device.displayRotation)
      } finally {
        device.setOrientationNatural()
        device.unfreezeRotation()
      }
    }
  }

  @Test
  fun clippedScrolledOutViewsAreInvisibleAndNeverInverted() {
    val intent = Intent(ApplicationProvider.getApplicationContext(), InspectActivity::class.java)
      .setData(Uri.parse("apksim://inspect?scrollClip=1"))
    ActivityScenario.launch<InspectActivity>(intent).use {
      val visibleRow = device.wait(Until.findObject(By.text("Visible row")), 5_000)
      assertNotNull(visibleRow)
      val vb = visibleRow.visibleBounds
      assertTrue("visible row bounds should be positive: $vb", vb.left < vb.right && vb.top < vb.bottom)
      val visibleCol = device.findObject(By.text("Visible col"))
      assertNotNull(visibleCol)
      val hb = visibleCol.visibleBounds
      assertTrue("visible col bounds should be positive: $hb", hb.left < hb.right && hb.top < hb.bottom)
      for (hidden in listOf(
        "Top clipped row",
        "Exact edge clipped row",
        "Bottom clipped row",
        "Left clipped col",
        "Right clipped col",
        "Offscreen compose row",
        "Off display node",
      )) {
        assertNull("clipped/off-display view '$hidden' should not be visible to UiAutomator", device.findObject(By.text(hidden)))
      }
      // Direct AccessibilityNodeInfo lookup APIs (findAccessibilityNodeInfosByText / ByViewId) must also normalize
      // inverted bounds and mark empty/off-display nodes invisible.
      val root = InstrumentationRegistry.getInstrumentation().uiAutomation.rootInActiveWindow
      assertNotNull(root)
      val byTextTop = root!!.findAccessibilityNodeInfosByText("Top clipped row")
      assertTrue("expected Top clipped row by text", byTextTop.isNotEmpty())
      for (n in byTextTop) {
        val r = Rect().also { n.getBoundsInScreen(it) }
        assertEquals("Top clipped row inverted bounds must collapse to empty", Rect(0, 0, 0, 0), r)
        assertFalse("Top clipped row must be invisible", n.isVisibleToUser)
      }
      val byTextEdge = root.findAccessibilityNodeInfosByText("Exact edge clipped row")
      assertTrue("expected Exact edge clipped row by text", byTextEdge.isNotEmpty())
      for (n in byTextEdge) {
        val r = Rect().also { n.getBoundsInScreen(it) }
        assertTrue("Exact edge clipped row bounds must be non-inverted empty: $r", r.left <= r.right && r.top == r.bottom)
        assertFalse("Exact edge clipped row must be invisible", n.isVisibleToUser)
      }
      val byTextOffDisplay = root.findAccessibilityNodeInfosByText("Off display node")
      assertTrue("expected Off display node by text", byTextOffDisplay.isNotEmpty())
      for (n in byTextOffDisplay) {
        assertFalse("Off display node must be invisible", n.isVisibleToUser)
      }
      for (resId in listOf("dev.apksim.composeapp:id/scroll_clip_top", "dev.apksim.composeapp:id/scroll_clip_exact_edge")) {
        val byId = root.findAccessibilityNodeInfosByViewId(resId)
        assertTrue("expected $resId by viewId", byId.isNotEmpty())
        for (n in byId) {
          val r = Rect().also { n.getBoundsInScreen(it) }
          assertTrue("$resId bounds must be non-inverted empty: $r", r.left <= r.right && r.top <= r.bottom && r.isEmpty)
          assertFalse("$resId must be invisible", n.isVisibleToUser)
        }
      }
    }
  }
}
