package dev.apksim.composeapp

import android.content.Context
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The app's content providers are created before its Application.onCreate, as on a device (AndroidX Startup relies on it). */
@RunWith(AndroidJUnit4::class)
class ContentProviderStartupTest {
  @Test
  fun theAppsProvidersAreCreatedBeforeItsOnCreate() {
    assertTrue("StartupProvider.onCreate ran before ComposeApp.onCreate", ComposeApp.providerBeforeCreate)
  }

  // A provider declared with android:process=":other" must never run its onCreate in the app's main process,
  // neither at startup nor when the main process calls its authority (issue 799).
  @Test
  fun otherProcessProviderIsNotCreatedInMainProcessOnFirstUse() {
    val ctx = ApplicationProvider.getApplicationContext<Context>()
    val uri = Uri.parse("content://${ctx.packageName}.otherprocess")
    assertFalse("OtherProcessProvider.onCreate must not run at startup", OtherProcessProvider.created)
    try {
      ctx.contentResolver.call(uri, "ping", null, null)
    } catch (_: IllegalArgumentException) {
      // Unknown authority is expected when the other process is not running.
    }
    ctx.contentResolver.query(uri, null, null, null, null)?.close()
    assertFalse("OtherProcessProvider.onCreate must not run in the main process on first use", OtherProcessProvider.created)
  }
}
