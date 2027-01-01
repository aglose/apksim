package dev.apksim.composeapp

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.IBinder
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.assertion.ViewAssertions.matches
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.ViewMatchers.isRoot
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.BeforeClass
import org.junit.ClassRule
import org.junit.FixMethodOrder
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.runner.Description
import org.junit.runner.RunWith
import org.junit.runner.Runner
import org.junit.runner.notification.RunNotifier
import org.junit.runners.BlockJUnit4ClassRunner
import org.junit.runners.JUnit4
import org.junit.runners.MethodSorters
import org.junit.runners.Suite

/**
 * Whatever runner a class names in @RunWith, its tests run inside the instrumentation, as on a device: the Application
 * is the one the suite's runner asks for in newApplication (HarnessRunner), however it is reached. Hilt's rule checks
 * that while the test is built (issue 1206), hence the checks in field initializers.
 */
private fun runnersApplication(): Application {
  val instrumentation = InstrumentationRegistry.getInstrumentation()
  val app = ApplicationProvider.getApplicationContext<Application>()
  assertEquals("ApplicationProvider", HarnessTestApplication::class.java, app.javaClass)
  assertSame("the target context's", app, instrumentation.targetContext.applicationContext)
  assertEquals("the test APK's context", "dev.apksim.composeapp.test", instrumentation.context.packageName)
  assertNotNull(InstrumentationRegistry.getArguments())
  return app
}

@RunWith(JUnit4::class)
class JUnit4RunnerTest {
  private val app = runnersApplication()

  @Test
  fun anActivitysApplication() {
    ActivityScenario.launch(SecondActivity::class.java).use { scenario ->
      scenario.onActivity { assertSame(app, it.application) }
    }
  }

  @Test
  fun aServicesAndAProvidersApplication() {
    val provider = app.contentResolver.acquireContentProviderClient("${app.packageName}.startup")!!
    assertSame(app, provider.localContentProvider!!.context!!.applicationContext)
    provider.close()
    val connected = java.util.concurrent.CountDownLatch(1)
    var service: BinderService? = null
    val connection = object : ServiceConnection {
      override fun onServiceConnected(name: ComponentName, binder: IBinder) {
        service = (binder as BinderService.Local).service
        connected.countDown()
      }
      override fun onServiceDisconnected(name: ComponentName) {}
    }
    assertTrue(app.bindService(Intent(app, BinderService::class.java), connection, Context.BIND_AUTO_CREATE))
    assertTrue(connected.await(10, java.util.concurrent.TimeUnit.SECONDS))
    assertSame(app, service!!.application)
    app.unbindService(connection)
  }
}

/** What a class sets up once is there for its tests, and was set up in the Application they get. */
@RunWith(JUnit4::class)
class JUnit4FixturesTest {
  private val app = runnersApplication()

  @Test
  fun oneTestReadsWhatBeforeClassStored() = readsIt()

  @Test
  fun theOtherReadsItToo() = readsIt()

  private fun readsIt() {
    assertEquals("before the class", app.getSharedPreferences("fixtures", Context.MODE_PRIVATE).getString("stored", null))
    assertSame("the @ClassRule's", app, ruled)
  }

  companion object {
    private var ruled: Application? = null

    @JvmField
    @ClassRule
    val rule = object : ExternalResource() {
      override fun before() {
        ruled = runnersApplication()
      }
    }

    @JvmStatic
    @BeforeClass
    fun beforeClass() {
      runnersApplication().getSharedPreferences("fixtures", Context.MODE_PRIVATE).edit()
        .putString("stored", "before the class").commit()
    }

    @JvmStatic
    @AfterClass
    fun afterClass() {
      runnersApplication().getSharedPreferences("fixtures", Context.MODE_PRIVATE).edit().clear().commit()
      ruled = null
    }
  }
}

/** Compose's rule and Espresso, test after test in the one environment such a class has. */
@RunWith(JUnit4::class)
class JUnit4SharedUiTest {
  @get:Rule
  val compose = createComposeRule()

  @Test
  fun oneTestDrivesItsScreen() = drive()

  @Test
  fun theNextDrivesOneOfItsOwn() = drive()

  private fun drive() {
    assertSame("the class's Application", shared, runnersApplication())
    compose.setContent {
      var taps by remember { mutableIntStateOf(0) }
      Button(onClick = { taps++ }) { Text("taps $taps") }
    }
    compose.onNodeWithText("taps 0").performClick()
    compose.onNodeWithText("taps 1").assertIsDisplayed()
    onView(isRoot()).check(matches(isDisplayed()))
  }

  companion object {
    private var shared: Application? = null

    @JvmStatic
    @BeforeClass
    fun beforeClass() {
      shared = runnersApplication()
    }

    @JvmStatic
    @AfterClass
    fun afterClass() {
      shared = null
    }
  }
}

@RunWith(BlockJUnit4ClassRunner::class)
class BlockRunnerTest {
  private val app = runnersApplication()

  @Test
  fun theApplicationIsTheRunnersChoice() = assertTrue(HarnessTestApplication.created)
}

/** The runner AndroidJUnit4 stands for on a device, named directly. */
@RunWith(androidx.test.internal.runner.junit4.AndroidJUnit4ClassRunner::class)
class AndroidClassRunnerTest {
  private val app = runnersApplication()

  @Test
  fun theApplicationIsTheRunnersChoice() = assertTrue(HarnessTestApplication.created)
}

/**
 * A runner of the suite's own, as TestParameterInjector and JUnitParams are: each test runs twice. Both names have a
 * [suffix], as theirs do: `-e class A#m` means m and every m[...], so with a plain m a sharded run would repeat m[...].
 */
class TwiceRunner(c: Class<*>) : BlockJUnit4ClassRunner(c) {
  override fun computeTestMethods() = super.computeTestMethods().flatMap { m -> listOf(Time(m, "first"), Time(m, "second")) }

  protected class Time(m: org.junit.runners.model.FrameworkMethod, private val time: String) :
    org.junit.runners.model.FrameworkMethod(m.method) {
    override fun getName() = "${super.getName()}[$time]"
    override fun equals(other: Any?) = this === other
    override fun hashCode() = System.identityHashCode(this)
  }
}

@RunWith(TwiceRunner::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class OwnRunnerTest {
  private val app = runnersApplication()

  @Test
  fun a_leavesAnActivityOpen() {
    var activity: SecondActivity? = null
    ActivityScenario.launch(SecondActivity::class.java).onActivity { activity = it }
    assertSame(app, activity!!.application)
    left = activity
  }

  @Test
  fun b_itWasFinishedAfterItsTest() {
    left?.let { assertTrue("an activity an earlier test left open", it.isDestroyed) }
  }

  companion object {
    private var left: SecondActivity? = null
    private var beforeClass: Application? = null

    @JvmStatic
    @BeforeClass
    fun beforeClass() {
      beforeClass = runnersApplication()
    }

    @JvmStatic
    @AfterClass
    fun afterClass() {
      assertSame("one Application for the class's tests", beforeClass, runnersApplication())
      left = null
    }
  }
}

/** A runner that hands the class to AndroidJUnit4 only when it runs it. */
class LateRunner(private val c: Class<*>) : Runner() {
  override fun getDescription(): Description = Description.createSuiteDescription(c).also {
    it.addChild(Description.createTestDescription(c, "theApplicationIsTheRunnersChoice"))
  }

  override fun run(notifier: RunNotifier) = AndroidJUnit4(c).run(notifier)
}

@RunWith(LateRunner::class)
class LateRunnerTest {
  private val app = runnersApplication()

  @Test
  fun theApplicationIsTheRunnersChoice() = assertTrue(HarnessTestApplication.created)
}

/** A suite's classes are made by the same rules: one that names no runner, and one that names JUnit's. */
@RunWith(Suite::class)
@Suite.SuiteClasses(SuiteRunnerTest.Unnamed::class, SuiteRunnerTest.Named::class)
class SuiteRunnerTest {
  class Unnamed {
    private val app = runnersApplication()

    @Test
    fun theApplicationIsTheRunnersChoice() = assertTrue(HarnessTestApplication.created)
  }

  @RunWith(JUnit4::class)
  class Named {
    private val app = runnersApplication()

    @Test
    fun theApplicationIsTheRunnersChoice() = assertTrue(HarnessTestApplication.created)
  }
}
