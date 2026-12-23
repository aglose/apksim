package dev.apksim.wearapp

import android.os.ParcelFileDescriptor
import androidx.health.services.client.HealthServices
import androidx.health.services.client.MeasureCallback
import androidx.health.services.client.data.Availability
import androidx.health.services.client.data.DataPointContainer
import androidx.health.services.client.data.DataType
import androidx.health.services.client.data.DeltaDataType
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Health Services in a test run. Each client is used by two tests: it is a static of the app and stays connected, so what
 * the second one registers must still hear the device (scripts/health-services-check.sh runs this).
 */
@RunWith(AndroidJUnit4::class)
class HealthServicesTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val client = HealthServices.getClient(instrumentation.targetContext)
  private val heard = CopyOnWriteArrayList<String>()

  @Before
  fun grant() {
    instrumentation.uiAutomation.grantRuntimePermission("dev.apksim.wearapp", "android.permission.health.READ_HEART_RATE")
  }

  @Test
  fun measureOnce() = measure()

  @Test
  fun measureAgain() = measure()

  /** Never unregistered: the next test must not hear this one's either. */
  private fun measure() {
    client.measureClient.registerMeasureCallback(DataType.HEART_RATE_BPM, object : MeasureCallback {
      override fun onAvailabilityChanged(dataType: DeltaDataType<*, *>, availability: Availability) {
        heard += "$availability"
      }

      override fun onDataReceived(data: DataPointContainer) {
        data.getData(DataType.HEART_RATE_BPM).forEach { heard += "${it.value}" }
      }
    })
    hears("ACQUIRING")
    apksim("sensor heart-rate 72")
    hears("ACQUIRING", "AVAILABLE", "72.0")
  }

  private fun hears(vararg events: String) {
    val deadline = System.nanoTime() + 5_000_000_000  // real time: a test run's clock stands still here
    while (heard != events.toList()) {
      assertTrue("heard $heard, not ${events.toList()}", System.nanoTime() < deadline)
      instrumentation.waitForIdleSync()
      Thread.sleep(10)
    }
  }

  private fun apksim(command: String) {
    val out = instrumentation.uiAutomation.executeShellCommand("apksim $command")
    val answer = ParcelFileDescriptor.AutoCloseInputStream(out).use { it.readBytes().decodeToString() }
    assertTrue(answer, !answer.startsWith("error"))
  }
}
