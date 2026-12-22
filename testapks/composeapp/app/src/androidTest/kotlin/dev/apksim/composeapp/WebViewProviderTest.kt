package dev.apksim.composeapp

import android.content.pm.PackageManager
import android.os.Build
import android.webkit.WebView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Apps read the WebView's version at startup (crash reporters, device info): the current provider's package, then
 * its PackageInfo. A device has one, so both answer (issue 874). Holds on an emulator as well; each test starts from a
 * reset device, so the second checks the registration again.
 */
@RunWith(AndroidJUnit4::class)
class WebViewProviderTest {
  private val pm = InstrumentationRegistry.getInstrumentation().targetContext.packageManager

  private fun check() {
    val current = WebView.getCurrentWebViewPackage()
    assertNotNull("current WebView package", current)
    val name = current!!.packageName
    assertTrue(name, name == "com.google.android.webview" || name == "com.android.webview")
    val info = pm.getPackageInfo(name, 0)
    assertNotNull(info.versionName)
    val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()
    assertTrue("version code $code", code > 0)
    assertEquals(name, info.applicationInfo!!.packageName)
    assertEquals(current.versionName, info.versionName)
  }

  @Test fun preloaderGetsProviderContext() {
    org.junit.Assume.assumeTrue(Build.FINGERPRINT == "robolectric")
    val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext
    assertNotNull(app.getSystemService("webviewupdate"))
    val method = Class.forName("android.webkit.WebViewFactory")
      .getDeclaredMethod("getWebViewContextAndSetProvider")
    method.isAccessible = true
    val provider = method.invoke(null) as android.content.Context
    assertEquals(WebView.getCurrentWebViewPackage()!!.packageName, provider.packageName)
  }

  @Test fun currentProviderIsInstalled() = check()

  @Test fun againAfterTheDeviceWasReset() = check()
}
