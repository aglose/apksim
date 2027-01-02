package dev.apksim.composeapp

import android.accounts.Account
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.ContentResolver
import android.content.Context
import android.content.SyncRequest
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import android.os.storage.StorageManager
import android.view.autofill.AutofillManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileNotFoundException
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Managers whose Robolectric binder answers null for everything, where the answer follows the app's or the device's state
 * (ServiceAnswers, ShadowSimJobScheduler, ShadowSimStorageManager, Thermal); the plain getters are the device-difference
 * probe's.
 */
@RunWith(AndroidJUnit4::class)
class ServiceAnswersTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val jobs = context.getSystemService(JobScheduler::class.java)
  private val onApksim = Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/")

  @After
  fun noJobs() {
    if (Build.VERSION.SDK_INT >= 34) jobs.cancelInAllNamespaces()
  }

  private fun job(id: Int) = JobInfo.Builder(id, ComponentName(context, TripSyncJob::class.java)).setMinimumLatency(86_400_000).build()
  private fun all() = jobs.pendingJobsInAllNamespaces.mapValues { (_, l) -> l.map { it.id }.toSet() }

  @Test
  fun everySchedulerSeesTheAppsJobsByNamespace() {
    assumeTrue(Build.VERSION.SDK_INT >= 34)
    assertEquals(JobScheduler.RESULT_SUCCESS, jobs.schedule(job(1)))
    jobs.forNamespace("sync").schedule(job(1))
    jobs.forNamespace("sync").schedule(job(2))
    assertEquals(mapOf(null to setOf(1), "sync" to setOf(1, 2)), all())
    assertEquals(listOf(1), jobs.allPendingJobs.map { it.id })
    assertEquals(setOf(1, 2), jobs.forNamespace("sync").allPendingJobs.map { it.id }.toSet())
    val other = context.createConfigurationContext(context.resources.configuration).getSystemService(JobScheduler::class.java)
    assertEquals("another context's scheduler", 1, other.getPendingJob(1)?.id)
    jobs.forNamespace("sync").cancel(1)
    assertEquals(mapOf(null to setOf(1), "sync" to setOf(2)), all())
    jobs.cancelAll()
    assertEquals(mapOf("sync" to setOf(2)), all())
    jobs.cancelInAllNamespaces()
    assertTrue(all().isEmpty())
  }

  @Test
  fun theAppsFoldersAreOnTheInternalStorage() {
    val storage = context.getSystemService(StorageManager::class.java)
    for (f in listOf(context.filesDir, context.cacheDir, context.getExternalFilesDir(null), Environment.getExternalStorageDirectory())) {
      assertEquals("$f", StorageManager.UUID_DEFAULT, storage.getUuidForPath(f!!))
    }
    assertThrows(FileNotFoundException::class.java) { storage.getUuidForPath(File("/system")) }
  }

  @Test
  fun theCacheSizeFollowsTheCache() {
    val storage = context.getSystemService(StorageManager::class.java)
    val before = storage.getCacheSizeBytes(StorageManager.UUID_DEFAULT)
    val f = File(context.cacheDir, "service-answers").apply { writeBytes(ByteArray(200_000) { 1 }) }
    try {
      assertTrue(storage.getCacheSizeBytes(StorageManager.UUID_DEFAULT) >= before + 200_000)
    } finally {
      f.delete()
    }
  }

  @Test
  fun theHeadroomFollowsTheThermalStatus() {
    assumeTrue("apksim's thermal command", onApksim)
    val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
    val thresholds = power.thermalHeadroomThresholds
    assertTrue(power.getThermalHeadroom(10) < thresholds.getValue(PowerManager.THERMAL_STATUS_LIGHT))
    val pfd = instrumentation.uiAutomation.executeShellCommand("apksim thermal severe")
    ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes() }
    assertEquals(PowerManager.THERMAL_STATUS_SEVERE, power.currentThermalStatus)
    assertEquals(1f, thresholds.getValue(PowerManager.THERMAL_STATUS_SEVERE), 0f)
    assertEquals(1f, power.getThermalHeadroom(0), 0f)
  }

  /** MediaSession2's manager: the platform's own session (deprecated) could not be made. */
  @Test
  @Suppress("DEPRECATION")
  fun aMediaSession2CanBeMade() {
    val session = android.media.MediaSession2.Builder(context).setId("service-answers").build()
    try {
      assertEquals(context.packageName, session.token.packageName)
    } finally {
      session.close()
    }
  }

  /** What ContentResolver asks the content service itself: an app's sync settings screen listens and asks. */
  @Test
  fun anAppListensForSyncsAndAsksForOne() {
    val everything = ContentResolver.SYNC_OBSERVER_TYPE_ACTIVE or ContentResolver.SYNC_OBSERVER_TYPE_PENDING or
      ContentResolver.SYNC_OBSERVER_TYPE_SETTINGS
    val listener = ContentResolver.addStatusChangeListener(everything) {}
    val account = Account("nobody", "dev.apksim.none")
    val authority = "dev.apksim.none"
    // The test app has no READ_SYNC_STATS.
    assertThrows(SecurityException::class.java) { ContentResolver.isSyncPending(account, authority) }
    val request = SyncRequest.Builder().setSyncAdapter(account, authority).setExtras(Bundle()).syncOnce().build()
    ContentResolver.requestSync(request)
    ContentResolver.cancelSync(request)
    ContentResolver.removeStatusChangeListener(listener)
  }

  @Test
  fun anAppThatIsNoAutofillServiceSetsNoUserData() {
    val autofill = context.getSystemService(AutofillManager::class.java)
    val strings = android.service.autofill.UserData.Builder("id", "a value", "category").build()
    autofill.setUserData(strings)
    assertNull(autofill.userData)
    assertFalse(autofill.isFieldClassificationEnabled)
  }
}
