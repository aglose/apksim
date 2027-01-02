package dev.apksim.composeapp

import android.Manifest
import android.app.NotificationManager
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorManager
import android.location.LocationManager
import androidx.activity.result.contract.ActivityResultContracts
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeFalse
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Installing an APK grants the permissions of protection level normal it asks for; runtime ones wait for the user.
 * A framework call that checks a normal permission (VIBRATE here, BLUETOOTH in another app) must not throw.
 */
@RunWith(AndroidJUnit4::class)
class InstallPermissionsTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext

  @Test
  fun normalPermissionsAreGrantedAtInstall() {
    assertEquals(PackageManager.PERMISSION_GRANTED, context.checkSelfPermission(Manifest.permission.VIBRATE))
  }

  /** Granted at install, so the app's own startup can rely on it: its Application's onCreate saw it granted. */
  @Test
  fun normalPermissionsAreGrantedBeforeTheApplicationStarts() {
    assertEquals(PackageManager.PERMISSION_GRANTED, ComposeApp.vibrateAtCreate)
  }

  /** A signature permission of the platform is not an ordinary APK's, whatever it asks for (even with `-e permissions grant`). */
  @Test
  fun signaturePermissionsAreNot() {
    assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS))
  }

  /** Not with `-e permissions grant` (apksim's --permissions grant, an emulator's `adb install -g`). */
  @Test
  fun runtimePermissionsAreNot() {
    assumeFalse(InstrumentationRegistry.getArguments().getString("permissions") == "grant")
    assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.CAMERA))
    assertEquals(PackageManager.PERMISSION_DENIED, context.packageManager.checkPermission(Manifest.permission.CAMERA, context.packageName))
  }

  /**
   * With `-e permissions grant` (instrument.py --grant-permissions, an emulator's `adb install -g`) the app has every
   * runtime permission its manifest asks for from its first line on, and what reads them agrees.
   */
  @Test
  fun runtimePermissionsAreWithAGrantingInstall() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("permissions") == "grant")
    val info = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
    for (p in listOf(Manifest.permission.CAMERA, Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.POST_NOTIFICATIONS,
        Manifest.permission.ACTIVITY_RECOGNITION)) {
      assertEquals(p, PackageManager.PERMISSION_GRANTED, context.checkSelfPermission(p))
      val flags = info.requestedPermissionsFlags!![info.requestedPermissions!!.indexOf(p)]
      assertTrue("$p in PackageInfo", flags and PackageInfo.REQUESTED_PERMISSION_GRANTED != 0)
      assertEquals(p, PackageManager.PERMISSION_GRANTED, context.packageManager.checkPermission(p, context.packageName))
    }
    assertTrue(context.getSystemService(NotificationManager::class.java).areNotificationsEnabled())
    context.getSystemService(LocationManager::class.java).getLastKnownLocation(LocationManager.GPS_PROVIDER)  // does not throw
    assertNotNull(context.getSystemService(SensorManager::class.java).getDefaultSensor(Sensor.TYPE_STEP_COUNTER))
  }

  /** A permission request that needs no dialog is answered: what the app has is granted, what its manifest lacks denied. */
  @Test
  fun aRequestNobodyHasToAnswerIsAnswered() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      repeat(2) { turn ->  // an answered request leaves the activity free to make the next one
        val answered = CountDownLatch(1)
        var answer: Map<String, Boolean>? = null
        scenario.onActivity { activity ->
          activity.activityResultRegistry.register("ask$turn", ActivityResultContracts.RequestMultiplePermissions()) {
            answer = it
            answered.countDown()
          }.launch(arrayOf(Manifest.permission.VIBRATE, Manifest.permission.READ_CONTACTS))
        }
        assertTrue("request $turn was not answered", answered.await(10, TimeUnit.SECONDS))
        assertEquals(mapOf(Manifest.permission.VIBRATE to true, Manifest.permission.READ_CONTACTS to false), answer)
      }
    }
  }

  /** The same for a request from a framework Fragment, which has a way of its own to the system and back. */
  @Suppress("DEPRECATION")
  @Test
  fun aFragmentsRequestNobodyHasToAnswerIsAnswered() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      val asker = AskingFragment()
      scenario.onActivity { activity ->
        activity.fragmentManager.beginTransaction().add(asker, "asker").commit()
        activity.fragmentManager.executePendingTransactions()
        asker.requestPermissions(arrayOf(Manifest.permission.VIBRATE, Manifest.permission.READ_CONTACTS), 5)
      }
      assertTrue("the request was not answered", asker.answered.await(10, TimeUnit.SECONDS))
      assertEquals("5: VIBRATE 0, READ_CONTACTS -1", asker.answer)
    }
  }

  @Suppress("DEPRECATION")
  class AskingFragment : android.app.Fragment() {
    val answered = CountDownLatch(1)
    @Volatile var answer: String? = null

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
      answer = "$requestCode: " + permissions.indices.joinToString { "${permissions[it].substringAfterLast('.')} ${grantResults[it]}" }
      answered.countDown()
    }
  }
}
