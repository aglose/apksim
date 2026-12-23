package dev.apksim.webview;

import android.content.pm.PackageInfo;
import android.os.RemoteException;
import android.os.ServiceManager;
import android.webkit.IWebViewUpdateService;
import android.webkit.WebView;
import android.webkit.WebViewFactoryProvider;
import android.webkit.WebViewProvider;
import java.lang.reflect.Proxy;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowViewGroup;
import org.robolectric.util.ReflectionHelpers;

/**
 * What gives android.webkit.WebView its pages on a Mac (SimRunner.addLazyShadows): the framework's own WebView class
 * runs, not Robolectric's stand-in for it, and the provider it asks WebViewFactory for makes {@link SimWebView}s.
 * Named in SimRunner as strings: an app that never makes a WebView loads none of this package.
 */
final class WebViewShadows {
  private WebViewShadows() {}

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
    private static WebViewFactoryProvider provider;

    /** Makes the WebViews; the rest (cookies, storage, statics) goes on being Robolectric's, or an empty answer. */
    @Implementation
    protected static synchronized WebViewFactoryProvider getProvider() {
      if (provider == null) {
        WebViewFactoryProvider empty = ReflectionHelpers.createDeepProxy(WebViewFactoryProvider.class);
        provider = (WebViewFactoryProvider) Proxy.newProxyInstance(WebViewShadows.class.getClassLoader(),
            new Class<?>[] {WebViewFactoryProvider.class}, (self, method, args) -> method.getName().equals("createWebView")
                ? SimWebView.provider((WebView) args[0], (WebView.PrivateAccess) args[1])
                : method.invoke(empty, args));
      }
      return provider;
    }
  }
}
