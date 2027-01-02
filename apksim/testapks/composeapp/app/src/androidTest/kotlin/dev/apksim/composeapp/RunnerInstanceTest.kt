package dev.apksim.composeapp

import android.app.Instrumentation
import android.content.Intent
import android.os.Looper
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.MonitoringInstrumentation
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiObject
import androidx.test.uiautomator.UiScrollable
import androidx.test.uiautomator.UiSelector
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.BeforeClass
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/**
 * InstrumentationRegistry gives the tests the runner that the test APK's manifest names, HarnessRunner, and not an
 * instrumentation of apksim's own (issue 1869): the one instance of the process, whose newApplication, onCreate and
 * onStart prepared the run and which the activities go through.
 */
@RunWith(AndroidJUnit4::class)
class RunnerInstanceTest {
  private val runner get() = InstrumentationRegistry.getInstrumentation() as HarnessRunner

  @Test
  fun theRunnerIsTheOneThatPreparedTheRun() {
    // In ActivityThread.handleBindApplication's order, and onStart does not go on after AndroidJUnitRunner's.
    assertEquals(listOf("newApplication", "onCreate", "callApplicationOnCreate", "onStart"), runner.asked.minus("listTests").toList())
    assertEquals("runners made", 1, runnersMade)
    assertEquals("the listeners its onCreate asked for", 1, RecordingListener.made)
    assertSame(runner, InstrumentationRegistry.getInstrumentation() as MonitoringInstrumentation)
  }

  @Test
  fun theActivitiesGoThroughTheRunner() {
    runner.made.clear()
    runner.created.clear()
    ActivityScenario.launch(MainActivity::class.java).use {
      assertEquals(1, runner.made.count { it == MainActivity::class.java.name })
      assertEquals(1, runner.created.count { it == MainActivity::class.java })
    }
  }

  /** What an Instrumentation does for a test, asked of the runner by its own type. */
  @Test
  fun theRunnerDoesWhatAnInstrumentationDoes() {
    val target = runner.targetContext
    assertEquals("dev.apksim.composeapp", target.packageName)
    assertEquals("dev.apksim.composeapp.test", runner.context.packageName)
    assertEquals(HarnessRunner::class.java.name, runner.componentName.className)
    val monitor = Instrumentation.ActivityMonitor(MainActivity::class.java.name, null, false)
    runner.addMonitor(monitor)
    val started =
      runner.startActivitySync(Intent(target, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    assertSame(started, runner.waitForMonitorWithTimeout(monitor, 5000))
    var onMain = false
    runner.runOnMainSync { onMain = Looper.myLooper() == Looper.getMainLooper() }
    assertTrue(onMain)
    assertNotNull(runner.uiAutomation)
    runner.runOnMainSync { started.finish() }
    runner.waitForIdleSync()
  }
}

/** A class that gets its UiDevice once: UiObject and UiScrollable ask UiAutomator for that one, in every test. */
@RunWith(AndroidJUnit4::class)
class RunnerUiDeviceTest {
  @Test
  fun aScrollableFindsTheDevice() = scrolls()

  @Test
  fun aScrollableFindsTheDeviceInTheNextTest() = scrolls()

  private fun scrolls() {
    assertNotNull(UiDevice.getInstance())
    ActivityScenario.launch(MainActivity::class.java).use {
      assertTrue(UiScrollable(UiSelector().scrollable(true)).waitForExists(5_000))
      assertTrue(UiObject(UiSelector().text("FAB clicks: 0")).exists())
      // The display is this test's, which the class's device looks at too.
      device.setOrientationLeft()
      try {
        assertTrue("display ${device.displayWidth}x${device.displayHeight}", device.displayWidth > device.displayHeight)
      } finally {
        device.setOrientationNatural()
        device.unfreezeRotation()
      }
    }
  }

  companion object {
    private lateinit var device: UiDevice

    @JvmStatic
    @BeforeClass
    fun getDevice() {
      device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())
    }
  }
}

/** Patrol's entry class: @Parameters casts the instrumentation to the suite's own runner and asks it for the tests. */
@RunWith(Parameterized::class)
class RunnerParametersTest(private val name: String) {
  @Test
  fun theTestHasTheRunnerThatListedIt() {
    val runner = InstrumentationRegistry.getInstrumentation() as HarnessRunner
    assertSame(listedBy, runner)
    assertTrue("$name in ${runner.asked}", "listTests" in runner.asked)
  }

  companion object {
    private var listedBy: HarnessRunner? = null

    @JvmStatic
    @Parameterized.Parameters(name = "{0}")
    fun tests(): Array<Any> {
      val runner = InstrumentationRegistry.getInstrumentation() as HarnessRunner
      listedBy = runner
      return runner.listTests()
    }
  }
}
