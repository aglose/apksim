package dev.apksim.webview;

import android.webkit.WebSettings;
import java.lang.reflect.InvocationHandler;

/**
 * The WebView application's half of androidx.webkit (issue 1326). The library casts each handler here to an interface of
 * its own copy in the app (org.chromium.support_lib_boundary), so methods are told apart by name. A feature is listed only
 * when its methods return: the library asks for the list, and calls nothing of a feature that is not in it.
 */
public final class SupportLibGlue {
  /**
   * ALGORITHMIC_DARKENING: the library says it is there from Android 13 on, and then needs the WebView's half to set it.
   * Every other feature it finds in the framework it also calls there.
   */
  private static final String[] FEATURES = {"ALGORITHMIC_DARKENING"};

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

  private static UnsupportedOperationException missing(String method) {
    return new UnsupportedOperationException("apksim's WebView has no " + method + " for androidx.webkit");
  }
}
