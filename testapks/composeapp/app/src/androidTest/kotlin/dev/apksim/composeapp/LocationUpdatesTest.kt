package dev.apksim.composeapp

import android.Manifest
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.location.LocationRequest
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executor
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** ART instrumentation supports simulated route injection. The default engine only accepts it outside tests. */
@RunWith(AndroidJUnit4::class)
class LocationUpdatesTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val manager = context.getSystemService(LocationManager::class.java)
  private val gps = LocationManager.GPS_PROVIDER
  private var granted = false
  private var started = false

  private fun shell(command: String) {
    val fd = instrumentation.uiAutomation.executeShellCommand(command)
    val result = ParcelFileDescriptor.AutoCloseInputStream(fd).use { it.readBytes().decodeToString().trim() }
    assertFalse(result, result.startsWith("error"))
  }

  @Before
  fun prepare() {
    assumeTrue(Build.VERSION.SDK_INT >= 31 && Build.FINGERPRINT.startsWith("apksim/standalone/"))
    if (context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
      shell("pm grant ${context.packageName} ${Manifest.permission.ACCESS_FINE_LOCATION}")
      granted = true
    }
    started = true
  }

  @After
  fun cleanup() {
    if (started) shell("apksim location none")
    if (granted) shell("pm revoke ${context.packageName} ${Manifest.permission.ACCESS_FINE_LOCATION}")
  }

  @Test
  fun movingFixHasSpeedAndBearing() {
    shell("apksim location bike")
    val moving = manager.getLastKnownLocation(gps)!!
    assertTrue(moving.hasSpeed() && moving.speed in 5.5f..6.5f)
    assertTrue(moving.hasBearing() && moving.bearing >= 0f && moving.bearing < 360f)
    shell("apksim location 1 2")
    val stationary = manager.getLastKnownLocation(gps)!!
    assertFalse(stationary.hasSpeed())
    assertFalse(stationary.hasBearing())
    assertEquals(1.0, stationary.latitude, 0.00001)
  }

  @Test
  fun requestUpdatesAndFlushOnExecutor() {
    shell("apksim location 1 2")
    val events = CopyOnWriteArrayList<String>()
    val listener = object : LocationListener {
      override fun onLocationChanged(location: Location) {
        if (location.latitude == 3.0) events.add("fix")
      }
      override fun onFlushComplete(requestCode: Int) { events.add("flush ${requestCode}") }
    }
    val request = LocationRequest.Builder(0L).setMinUpdateDistanceMeters(1f).build()
    manager.requestLocationUpdates(gps, request, Executor { it.run() }, listener)
    try {
      shell("apksim location 3 4")
      manager.requestFlush(gps, listener, 17)
      instrumentation.waitForIdleSync()
      assertEquals(listOf("fix", "flush 17"), events.toList())
    } finally {
      manager.removeUpdates(listener)
    }
  }
}
