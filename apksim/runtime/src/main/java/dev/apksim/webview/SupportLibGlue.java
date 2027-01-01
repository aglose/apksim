package dev.apksim.webview;

import android.webkit.WebSettings;
import android.webkit.WebView;
import dev.apksim.HostOs;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Proxy;

/**
 * The WebView application's half of androidx.webkit (issue 1326). The library casts each handler here to an interface of
 * its own copy in the app (org.chromium.support_lib_boundary), so methods are told apart by name. A feature is listed only
 * when its methods return: the library asks for the list, and calls nothing of a feature that is not in it.
 */
public final class SupportLibGlue {
  // AndroidX gates MULTI_PROFILE on isMultiProcessEnabled(). Only WKWebView has separate stores here.
  private static final boolean PAGES = !Boolean.getBoolean("apksim.beamSandbox")
      && !"false".equals(System.getProperty("apksim.webview")) && System.getProperty("apksim.runtime") != null
      && java.nio.file.Files.isRegularFile(HostOs.runtimeLib("libwebview"));
  private static final boolean PROFILES = HostOs.MAC && PAGES;
  private static final String[] FEATURES = PROFILES
      ? new String[] {"ALGORITHMIC_DARKENING", "WEB_MESSAGE_LISTENER", "MULTI_PROCESS_QUERY", "MULTI_PROFILE"}
      : PAGES ? new String[] {"ALGORITHMIC_DARKENING", "WEB_MESSAGE_LISTENER"} : new String[] {"ALGORITHMIC_DARKENING"};

  private SupportLibGlue() {}

  /** WebView.getWebViewClassLoader(): has the library's way in, and otherwise what the system has, as nothing here is Chromium's. */
  static final ClassLoader LOADER = new ClassLoader("WebView", ClassLoader.getPlatformClassLoader()) {
    @Override
    protected Class<?> findClass(String name) throws ClassNotFoundException {
      if (name.equals("org.chromium.support_lib_glue.SupportLibReflectionUtil")) {
        return org.chromium.support_lib_glue.SupportLibReflectionUtil.class;
      }
      throw new ClassNotFoundException(name);
    }
  };

  /** WebViewProviderFactoryBoundaryInterface. */
  public static InvocationHandler factory() {
    return (self, method, args) -> switch (method.getName()) {
      case "getSupportedFeatures" -> FEATURES.clone();
      case "getStatics" -> (InvocationHandler) (s, m, a) -> {
        if (m.getName().equals("isMultiProcessEnabled")) return PROFILES;
        throw missing(m.getName());
      };
      case "getProfileStore" -> {
        if (!PROFILES) throw missing(method.getName());
        yield WebProfile.store();
      }
      case "createWebView" -> {
        if (!PAGES) throw missing(method.getName());
        yield ((SimWebView) Proxy.getInvocationHandler(((WebView) args[0]).getWebViewProvider())).boundary();
      }
      case "getWebkitToCompatConverter" -> converter();
      default -> throw missing(method.getName());
    };
  }

  /** WebkitToCompatConverterBoundaryInterface. */
  private static InvocationHandler converter() {
    return (self, method, args) -> switch (method.getName()) {
      case "convertSettings" -> settings((WebSettings) args[0]);
      default -> throw missing(method.getName());
    };
  }

  /** WebSettingsBoundaryInterface. */
  private static InvocationHandler settings(WebSettings settings) {
    return (self, method, args) -> switch (method.getName()) {
      case "setAlgorithmicDarkeningAllowed" -> {
        settings.setAlgorithmicDarkeningAllowed((Boolean) args[0]);
        yield null;
      }
      case "isAlgorithmicDarkeningAllowed" -> settings.isAlgorithmicDarkeningAllowed();
      default -> throw missing(method.getName());
    };
  }

  static UnsupportedOperationException missing(String method) {
    return new UnsupportedOperationException("apksim's WebView has no " + method + " for androidx.webkit");
  }
}
