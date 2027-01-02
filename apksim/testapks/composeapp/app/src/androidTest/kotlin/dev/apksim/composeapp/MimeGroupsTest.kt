package dev.apksim.composeapp

import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

private var ran = 0

/**
 * What an app sets its MIME group to is gone in the next app that a test run starts. Neither test clears it. The second one fails
 * at first on ART, in an app that another test has used, and then gets an app of its own, as in LeftBehindTest. A device keeps it.
 */
@SdkSuppress(minSdkVersion = 30)
@RunWith(AndroidJUnit4::class)
class MimeGroupsTest {
  private val onArt = Build.FINGERPRINT.startsWith("apksim/standalone/")

  @Before
  fun onApksim() = assumeTrue(Build.FINGERPRINT == "robolectric" || onArt)

  private fun findsItEmptyAndLeavesAType() {
    if (onArt) assertEquals("earlier tests in this app", 0, ran++)
    val context = ApplicationProvider.getApplicationContext<Context>()
    val pm = context.packageManager
    val group = "${context.packageName}.documents"
    fun found() = pm.queryIntentActivities(Intent("${context.packageName}.OPEN_GROUP").setType("image/gif").setPackage(context.packageName), 0).size
    assertTrue(pm.getMimeGroup(group).isEmpty())
    assertEquals(0, found())
    pm.setMimeGroup(group, setOf("image/gif"))
    assertEquals(1, found())
  }

  @Test
  fun oneAppSetsIt() = findsItEmptyAndLeavesAType()

  @Test
  fun theOtherStartsWithoutIt() = findsItEmptyAndLeavesAType()
}
