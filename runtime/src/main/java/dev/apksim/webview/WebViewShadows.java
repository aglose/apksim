package dev.apksim.webview;

import android.content.Context;
import android.content.pm.PackageInfo;
import android.os.Build;
import android.os.RemoteException;
import android.os.ServiceManager;
import android.webkit.IWebViewUpdateService;
import android.webkit.JsResult;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewFactoryProvider;
import android.webkit.WebViewProvider;
import java.lang.reflect.Proxy;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowViewGroup;
import org.robolectric.shadows.ShadowWebSettings;
import org.robolectric.util.ReflectionHelpers;

/**
 * What gives android.webkit.WebView its pages on a Mac (SimRunner.addLazyShadows): the framework's own WebView class
 * runs, not Robolectric's stand-in for it, and the provider it asks WebViewFactory for makes {@link SimWebView}s.
 * Named in SimRunner as strings: an app that never makes a WebView loads none of this package.
 */
public final class WebViewShadows {
  private WebViewShadows() {}

  /** An Android WebView's, of the package InstallState.standInWebView shows, on this device. */
  static String userAgent(Context context) {
    return "Mozilla/5.0 (Linux; Android " + Build.VERSION.RELEASE + "; " + Build.MODEL + " Build/" + Build.ID + "; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/"
        + Mac.CHROMIUM + (context.getResources().getConfiguration().smallestScreenWidthDp < 600 ? " Mobile" : "") + " Safari/537.36";
  }

  @Implements(WebSettings.class)
  public static class ShadowSimWebSettings extends ShadowWebSettings {
    @Implementation
    protected static String getDefaultUserAgent(Context context) {
      return userAgent(context);
    }
  }

  /** In place of Robolectric's two, whose cancel() tells nobody: here the framework's own code runs. */
  @Implements(JsResult.class)
  public static class ShadowSimJsResult {}

  /** In place of Robolectric's ShadowWebView, which answers every method itself: here WebView's own code runs. */
  @Implements(WebView.class)
  public static class ShadowSimWebView extends ShadowViewGroup {
    /** The update service's (InstallState.standInWebView). WebView's own code asks only a device with the webview feature. */
    @Implementation
    protected static PackageInfo getCurrentWebViewPackage() throws RemoteException {
      IWebViewUpdateService updates = IWebViewUpdateService.Stub.asInterface(ServiceManager.getService("webviewupdate"));
      return updates == null ? null : updates.getCurrentWebViewPackage();
    }
  }

  @Implements(className = "android.webkit.WebViewFactory", isInAndroidSdk = false)
  public static class ShadowSimWebViewFactory {
    private static final WebViewFactoryProvider PROVIDER = factory(true);

    @Implementation
    protected static WebViewFactoryProvider getProvider() {
      return PROVIDER;
    }
  }

  /** Where Robolectric's WebView stands in and no page loads (beam, -Dapksim.webview=false): the framework's own getProvider threw. */
  @Implements(className = "android.webkit.WebViewFactory", isInAndroidSdk = false)
  public static class ShadowStandInWebViewFactory {
    private static final WebViewFactoryProvider PROVIDER = factory(false);

    @Implementation
    protected static WebViewFactoryProvider getProvider() {
      return PROVIDER;
    }
  }

  /** What WebView.getFactory() answers where no page loads. */
  public static WebViewFactoryProvider standIn() {
    return ShadowStandInWebViewFactory.PROVIDER;
  }

  private static WebProfile.Locations locations;

  private static synchronized WebProfile.Locations locations() {
    if (locations == null) locations = new WebProfile.Locations();
    return locations;
  }

  /** Makes the WebViews, if [pages]; the rest (cookies, storage, statics) goes on being Robolectric's, or an empty answer. */
  private static WebViewFactoryProvider factory(boolean pages) {
    WebViewFactoryProvider empty = ReflectionHelpers.createDeepProxy(WebViewFactoryProvider.class);
    return (WebViewFactoryProvider) Proxy.newProxyInstance(WebViewShadows.class.getClassLoader(),
        new Class<?>[] {WebViewFactoryProvider.class}, (self, method, args) -> switch (method.getName()) {
          case "createWebView" -> pages ? SimWebView.provider((WebView) args[0], (WebView.PrivateAccess) args[1]) : method.invoke(empty, args);
          case "getWebViewClassLoader" -> SupportLibGlue.LOADER;
          case "getGeolocationPermissions" -> locations();
          case "getServiceWorkerController" -> SimServiceWorkers.get();
          case "getTracingController" -> SimTracing.get();
          default -> method.invoke(empty, args);
        });
  }

  /** What an app set for the whole process goes with its test (SimRunner's resetState). */
  public static void reset() {
    locations = null;
    WebProfile.reset();
    SimServiceWorkers.reset();
    SimTracing.reset();
  }
}
