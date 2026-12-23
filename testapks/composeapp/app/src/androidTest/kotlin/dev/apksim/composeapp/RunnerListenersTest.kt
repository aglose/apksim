package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.services.storage.TestStorage
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.BeforeClass
import org.junit.ClassRule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.runner.RunWith

/**
 * The suite's runner prepares the run as on a device: the listener its onCreate adds (HarnessRunner, RecordingListener)
 * hears the tests, and the Test Storage service takes the files a test or listener writes and answers the run's
 * arguments. CI checks that the file RecordingListener writes after each test's teardown is under --test-outputs.
 */
@RunWith(AndroidJUnit4::class)
class RunnerListenersTest {
  /** exit-check.py reads this block from --instrument. Its zero is a measurement, not another test result. */
  @Test
  fun aTestReportsItsOwnStatus() {
    val instrumentation = androidx.test.platform.app.InstrumentationRegistry.getInstrumentation()
    instrumentation.sendStatus(0, android.os.Bundle().apply { putString("stream", "\nmeasurement from the test\n") })
  }

  @Test
  fun theRunnersListenerHearsTheTest() {
    val me = "theRunnersListenerHearsTheTest(${RunnerListenersTest::class.java.name})"
    assertTrue("RecordingListener heard: ${RecordingListener.started}", me in RecordingListener.started)
  }

  @Test
  fun theListenerHearsTheStartWithThisTestsApplication() {
    val me = "theListenerHearsTheStartWithThisTestsApplication(${RunnerListenersTest::class.java.name})"
    val app = androidx.test.core.app.ApplicationProvider.getApplicationContext<android.content.Context>()
    assertEquals(System.identityHashCode(app), RecordingListener.applicationAtStart[me])
  }

  @Test
  fun theRunnersOnCreateHadItsContextsAndItsArgumentsAreTheRuns() {
    val instrumentation = androidx.test.platform.app.InstrumentationRegistry.getInstrumentation()
    assertEquals(instrumentation.targetContext.packageName, onCreateTargetPackage)
    val listeners = androidx.test.platform.app.InstrumentationRegistry.getArguments().getString("listener")
    assertTrue("listener argument: $listeners", listeners?.contains(RecordingListener::class.java.name) == true)
  }

  @Test
  fun testStorageReadsNoFileItWasNotGiven() {
    val uri = android.net.Uri.parse("content://androidx.test.services.storage.outputfiles/never-written/missing.txt")
    val resolver = androidx.test.core.app.ApplicationProvider.getApplicationContext<android.content.Context>().contentResolver
    org.junit.Assert.assertThrows(java.io.FileNotFoundException::class.java) { resolver.openInputStream(uri) }
  }

  @Test
  fun testStorageKeepsAnOutputFile() {
    val storage = TestStorage()
    storage.openOutputFile("storage-check/out.txt").use { it.write("written\n".toByteArray()) }
    storage.openOutputFile("storage-check/out.txt", true).use { it.write("appended\n".toByteArray()) }
    val uri = android.net.Uri.parse("content://androidx.test.services.storage.outputfiles/storage-check/out.txt")
    val text = androidx.test.core.app.ApplicationProvider.getApplicationContext<android.content.Context>()
      .contentResolver.openInputStream(uri)!!.use { it.readBytes().decodeToString() }
    assertEquals("written\nappended\n", text)
  }

  @Test
  fun testStorageAnswersTheRunsArguments() {
    val run = androidx.test.platform.app.InstrumentationRegistry.getArguments()
    val expected = run.keySet().associateWith { run.get(it).toString() }
    assertEquals(expected, TestStorage().inputArgs)
  }
}

/**
 * A class's own fixtures get the arguments its tests do, the ones HarnessRunner.onCreate passed on, in the first class
 * of a run too (issue 1311). CI runs it by itself, as in a whole suite an earlier class has set them up.
 */
@RunWith(AndroidJUnit4::class)
class ClassFixtureArgumentsTest {
  @Test
  fun theClassesFixturesHadTheTestsArguments() {
    val listeners = listener()
    assertTrue("listener argument: $listeners", listeners?.contains(RecordingListener::class.java.name) == true)
    assertEquals("the @ClassRule's", listeners, ruled)
    assertEquals("@BeforeClass's", listeners, before)
  }

  companion object {
    private var ruled: String? = null
    private var before: String? = null

    private fun listener() = InstrumentationRegistry.getArguments().getString("listener")

    @JvmField
    @ClassRule
    val rule = object : ExternalResource() {
      override fun before() {
        ruled = listener()
      }

      override fun after() = assertEquals("at the @ClassRule's end", ruled, listener())
    }

    @JvmStatic
    @BeforeClass
    fun beforeClass() {
      before = listener()
    }

    @JvmStatic
    @AfterClass
    fun afterClass() = assertEquals("in @AfterClass", before, listener())
  }
}
