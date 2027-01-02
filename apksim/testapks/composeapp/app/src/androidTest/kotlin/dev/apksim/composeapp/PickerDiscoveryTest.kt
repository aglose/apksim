package dev.apksim.composeapp

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Process
import android.provider.MediaStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Whether something picks files, which apps ask before they open a picker (Flutter's file_picker does, and picks nothing
 * when nothing resolves): the system's documents app is on every device. The picking itself is ActivityResults' (`pick`).
 */
@RunWith(AndroidJUnit4::class)
class PickerDiscoveryTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext

  @Test fun aDocumentPickerIsThere() {
    for (action in listOf(Intent.ACTION_OPEN_DOCUMENT, Intent.ACTION_GET_CONTENT)) {
      for (type in listOf("*/*", "image/*", "text/csv")) {
        val pick = Intent(action).addCategory(Intent.CATEGORY_OPENABLE).setType(type)
        val at = pick.resolveActivity(context.packageManager)
        assertNotNull("$action $type", at)
        assertEquals("$action $type resolves outside the app", false, at.packageName == context.packageName)
      }
    }
  }

  @Test fun aFolderIsChosenAndAFileIsSaved() {
    val folder = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
    val saves = listOf("*/*", "application/pdf", "text/plain").flatMap { type ->
      val save = Intent(Intent.ACTION_CREATE_DOCUMENT).setType(type).putExtra(Intent.EXTRA_TITLE, "a")
      listOf(save, Intent(save).addCategory(Intent.CATEGORY_OPENABLE))
    }
    for (ask in saves + folder) {
      val at = ask.resolveActivity(context.packageManager)
      assertNotNull("$ask", at)
      assertEquals("$ask resolves outside the app", false, at.packageName == context.packageName)
    }
  }

  @Test fun aPhotoIsPickedFromTheImages() {
    val images = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
    val videos = MediaStore.Video.Media.EXTERNAL_CONTENT_URI
    val picks = listOf(
      Intent(Intent.ACTION_PICK, images),  // the form most apps use: a device asks the provider for the type
      Intent(Intent.ACTION_PICK, videos),
      Intent(Intent.ACTION_PICK, MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)),
      Intent(Intent.ACTION_PICK).setDataAndType(images, "image/*"),
      Intent(Intent.ACTION_PICK).setType("image/*"),
      Intent(Intent.ACTION_PICK).setType(MediaStore.Images.Media.CONTENT_TYPE),
      Intent(Intent.ACTION_PICK).setType(MediaStore.Video.Media.CONTENT_TYPE),
    )
    assertEquals(emptyList<Intent>(), picks.filter { it.resolveActivity(context.packageManager) == null })
    // Not a yes to every pick: nothing here has contacts.
    assumeTrue("a device's contacts app", Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/"))
    assertNull(Intent(Intent.ACTION_PICK, Uri.parse("content://com.android.contacts/contacts")).resolveActivity(context.packageManager))
  }

  @Test fun thePhotoPickerIsThere() {
    val picks = listOf(null, "image/*", "video/*", "image/png").map { Intent(MediaStore.ACTION_PICK_IMAGES).setType(it) }
    assertEquals(emptyList<Intent>(), picks.filter { it.resolveActivity(context.packageManager) == null })
  }

  @Test fun aTypeIsWhatItPicks() {
    assertNull(Intent(Intent.ACTION_GET_CONTENT).addCategory("no.such.CATEGORY").setType("*/*").resolveActivity(context.packageManager))
    val all = context.packageManager.queryIntentActivities(Intent(Intent.ACTION_VIEW).setType("text/csv"), PackageManager.MATCH_DEFAULT_ONLY)
    assertEquals(emptyList<String>(), all.map { it.activityInfo.packageName }.filter { "documentsui" in it })
  }

  // It has everything a gallery or a file manager has a filter for too, and those are what a request for their type opens.
  @Test fun theAppsOwnPickerComesBeforeIt() {
    val pick = Intent(Intent.ACTION_PICK).setType("image/vnd.apksim.sample")
    val all = context.packageManager.queryIntentActivities(pick, PackageManager.MATCH_DEFAULT_ONLY).map { it.activityInfo.packageName }
    assertTrue("$all", context.packageName in all)
    assumeTrue("a device asks which of several", Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/"))
    assertEquals(listOf(context.packageName, DOCUMENTS), all)
    assertEquals(SamplePickerActivity::class.java.name, pick.resolveActivity(context.packageManager).className)
  }

  // A part of the system with a name, as the browser is: apps leave the system's out of a list of what the user installed.
  @Test fun itIsPartOfTheSystem() {
    val pm = context.packageManager
    val at = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*").resolveActivity(pm)
    val app = pm.getApplicationInfo(at.packageName, 0)
    assertTrue("system", app.flags and ApplicationInfo.FLAG_SYSTEM != 0)
    assertEquals("Files", pm.getApplicationLabel(app).toString())
    assertTrue("exported", pm.getActivityInfo(at, 0).exported)
    val listed = pm.getInstalledApplications(0).filter { it.flags and ApplicationInfo.FLAG_SYSTEM == 0 }.map { it.packageName }
    assertFalse("$listed", at.packageName in listed)
  }

  // What stands in for the system runs in the app's process, but the app's uid stays the app's alone: a provider or a
  // service that checks its caller asks whose the uid is.
  @Test fun theAppsUidIsItsOwn() {
    val pm = context.packageManager
    assertNotNull("the device's documents", pm.resolveContentProvider("com.android.externalstorage.documents", 0))
    assertEquals(context.packageName, pm.getNameForUid(Process.myUid()))
    assertEquals(listOf(context.packageName), pm.getPackagesForUid(Process.myUid())!!.toList())
  }

  private companion object {
    const val DOCUMENTS = "com.google.android.documentsui"
  }
}
