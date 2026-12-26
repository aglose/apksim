package dev.apksim.composeapp

import android.net.Uri
import android.os.Build
import android.webkit.ServiceWorkerClient
import android.webkit.ServiceWorkerController
import android.webkit.TracingConfig
import android.webkit.TracingController
import android.webkit.WebSettings
import android.webkit.WebView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.webkit.ServiceWorkerControllerCompat
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebMessagePortCompat
import androidx.webkit.WebSettingsCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import java.io.ByteArrayOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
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

  // androidx.webkit asks the WebView's own half of it, through WebView.getWebViewClassLoader() (issue 1326).

  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val simulated = Build.FINGERPRINT == "robolectric"

  private fun <T> onMain(block: () -> T): T {
    var result: Result<T>? = null
    instrumentation.runOnMainSync { result = runCatching(block) }
    return result!!.getOrThrow()
  }

  private fun view() = WebView(instrumentation.targetContext)

  @Test fun darkeningIsKeptForEachView() = onMain {
    assertTrue(WebViewFeature.isFeatureSupported(WebViewFeature.ALGORITHMIC_DARKENING))
    val one = view().settings
    val other = view().settings
    assertFalse(WebSettingsCompat.isAlgorithmicDarkeningAllowed(one))
    WebSettingsCompat.setAlgorithmicDarkeningAllowed(one, true)
    assertTrue(WebSettingsCompat.isAlgorithmicDarkeningAllowed(one))
    assertTrue(one.isAlgorithmicDarkeningAllowed)
    assertFalse(WebSettingsCompat.isAlgorithmicDarkeningAllowed(other))
  }

  /**
   * What the library says is there is called, so that it is safe for an app that asks first. A feature that is in neither
   * map fails here: call it, or say why there is nothing to call. A device has many more, which are not this test's.
   */
  @Test fun eachFeatureThatIsSupportedCanBeCalled() = onMain {
    org.junit.Assume.assumeTrue(simulated)
    val web = view()
    val settings = web.settings
    val workers = { ServiceWorkerControllerCompat.getInstance().serviceWorkerWebSettings }
    val port = { WebViewCompat.createWebMessageChannel(web)[0] }
    val calls = mapOf<String, () -> Any?>(
      WebViewFeature.ALGORITHMIC_DARKENING to { WebSettingsCompat.setAlgorithmicDarkeningAllowed(settings, true) },
      WebViewFeature.OFF_SCREEN_PRERASTER to { WebSettingsCompat.setOffscreenPreRaster(settings, true) },
      WebViewFeature.SAFE_BROWSING_ENABLE to { WebSettingsCompat.setSafeBrowsingEnabled(settings, true) },
      WebViewFeature.DISABLED_ACTION_MODE_MENU_ITEMS to { WebSettingsCompat.setDisabledActionModeMenuItems(settings, 0) },
      @Suppress("DEPRECATION") WebViewFeature.FORCE_DARK to { WebSettingsCompat.setForceDark(settings, WebSettingsCompat.FORCE_DARK_OFF) },
      WebViewFeature.GET_WEB_VIEW_CLIENT to { WebViewCompat.getWebViewClient(web) },
      WebViewFeature.GET_WEB_CHROME_CLIENT to { WebViewCompat.getWebChromeClient(web) },
      WebViewFeature.GET_WEB_VIEW_RENDERER to { WebViewCompat.getWebViewRenderProcess(web) },
      WebViewFeature.WEB_VIEW_RENDERER_CLIENT_BASIC_USAGE to { WebViewCompat.setWebViewRenderProcessClient(web, null) },
      WebViewFeature.SAFE_BROWSING_PRIVACY_POLICY_URL to { WebViewCompat.getSafeBrowsingPrivacyPolicyUrl() },
      WebViewFeature.SAFE_BROWSING_ALLOWLIST to { WebViewCompat.setSafeBrowsingAllowlist(emptySet(), null) },
      WebViewFeature.START_SAFE_BROWSING to { @Suppress("DEPRECATION") WebViewCompat.startSafeBrowsing(instrumentation.targetContext, null) },
      WebViewFeature.VISUAL_STATE_CALLBACK to { WebViewCompat.postVisualStateCallback(web, 1) {} },
      WebViewFeature.TRACING_CONTROLLER_BASIC_USAGE to { androidx.webkit.TracingController.getInstance().isTracing },
      WebViewFeature.SERVICE_WORKER_BASIC_USAGE to { ServiceWorkerControllerCompat.getInstance() },
      WebViewFeature.SERVICE_WORKER_CACHE_MODE to { workers().cacheMode },
      WebViewFeature.SERVICE_WORKER_CONTENT_ACCESS to { workers().allowContentAccess },
      WebViewFeature.SERVICE_WORKER_FILE_ACCESS to { workers().allowFileAccess },
      WebViewFeature.SERVICE_WORKER_BLOCK_NETWORK_LOADS to { workers().blockNetworkLoads },
      WebViewFeature.CREATE_WEB_MESSAGE_CHANNEL to { WebViewCompat.createWebMessageChannel(web) },
      WebViewFeature.POST_WEB_MESSAGE to { WebViewCompat.postWebMessage(web, WebMessageCompat("hello"), Uri.EMPTY) },
      WebViewFeature.WEB_MESSAGE_PORT_POST_MESSAGE to { port().postMessage(WebMessageCompat("hello")) },
      WebViewFeature.WEB_MESSAGE_PORT_SET_MESSAGE_CALLBACK to { port().setWebMessageCallback(object : WebMessagePortCompat.WebMessageCallbackCompat() {}) },
      WebViewFeature.WEB_MESSAGE_PORT_CLOSE to { port().close() },
    )
    // Of what WebView hands a client, or another name for one above.
    val told = setOf("SAFE_BROWSING_WHITELIST", "SERVICE_WORKER_SHOULD_INTERCEPT_REQUEST", "RECEIVE_WEB_RESOURCE_ERROR", "RECEIVE_HTTP_ERROR",
      "SHOULD_OVERRIDE_WITH_REDIRECTS", "SAFE_BROWSING_HIT", "WEB_RESOURCE_REQUEST_IS_REDIRECT", "WEB_RESOURCE_ERROR_GET_DESCRIPTION",
      "WEB_RESOURCE_ERROR_GET_CODE", "SAFE_BROWSING_RESPONSE_BACK_TO_SAFETY", "SAFE_BROWSING_RESPONSE_PROCEED",
      "SAFE_BROWSING_RESPONSE_SHOW_INTERSTITIAL", "WEB_MESSAGE_CALLBACK_ON_MESSAGE", "WEB_VIEW_RENDERER_TERMINATE")
    // The library throws for a name it has no feature of: those asked with isStartupFeatureSupported, and some of its own to come.
    val supported = WebViewFeature::class.java.fields.filter { it.type == String::class.java }.map { it.get(null) as String }
      .filter { runCatching { WebViewFeature.isFeatureSupported(it) }.getOrDefault(false) }
    assertTrue("$supported", WebViewFeature.ALGORITHMIC_DARKENING in supported && WebViewFeature.PROXY_OVERRIDE !in supported)
    assertEquals(emptyList<String>(), supported.filter { it !in calls && it !in told })
    val failed = supported.mapNotNull { f -> runCatching { calls[f]?.invoke() }.exceptionOrNull()?.let { "$f: $it" } }
    assertEquals(emptyList<String>(), failed)
  }

  private fun workerSettings() = onMain {
    val settings = ServiceWorkerController.getInstance().serviceWorkerWebSettings
    assertEquals(WebSettings.LOAD_DEFAULT, settings.cacheMode)
    assertTrue(settings.allowContentAccess)
    assertTrue(settings.allowFileAccess)
    assertFalse(settings.blockNetworkLoads)
    settings.cacheMode = WebSettings.LOAD_NO_CACHE
    settings.allowContentAccess = false
    settings.blockNetworkLoads = true
    val again = ServiceWorkerController.getInstance().serviceWorkerWebSettings
    assertEquals(WebSettings.LOAD_NO_CACHE, again.cacheMode)
    assertFalse(again.allowContentAccess)
    assertTrue(again.blockNetworkLoads)
    ServiceWorkerController.getInstance().setServiceWorkerClient(ServiceWorkerClient())
    if (!simulated) {  // where each test has the process of the one before
      settings.cacheMode = WebSettings.LOAD_DEFAULT
      settings.allowContentAccess = true
      settings.blockNetworkLoads = false
      ServiceWorkerController.getInstance().setServiceWorkerClient(null)
    }
  }

  @Test fun serviceWorkerSettingsAreKept() = workerSettings()

  @Test fun serviceWorkerSettingsStartAfresh() = workerSettings()

  @Test fun aTraceStartsAndEnds() {
    val tracing = TracingController.getInstance()
    val config = TracingConfig.Builder().addCategories(TracingConfig.CATEGORIES_WEB_DEVELOPER).build()
    val written = ByteArrayOutputStream()
    val closed = CountDownLatch(1)
    val out = object : java.io.FilterOutputStream(written) {
      override fun close() = closed.countDown()
    }
    val executor = Executors.newSingleThreadExecutor()
    onMain {
      WebView(instrumentation.targetContext)
      assertFalse(tracing.isTracing)
      assertFalse(tracing.stop(null, executor))
      assertThrows(IllegalArgumentException::class.java) { tracing.start(TracingConfig.Builder().addCategories("-blink").build()) }
      tracing.start(config)
      assertTrue(tracing.isTracing)
      assertThrows(IllegalStateException::class.java) { tracing.start(config) }
      assertTrue(tracing.stop(out, executor))
    }
    assertTrue("the trace is written", closed.await(20, TimeUnit.SECONDS))
    executor.shutdown()
    assertNotNull(org.json.JSONObject(written.toString()).getJSONArray("traceEvents"))
    assertFalse(onMain { tracing.isTracing })
  }
}
