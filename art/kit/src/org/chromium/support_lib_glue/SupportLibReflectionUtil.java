package org.chromium.support_lib_glue;

import android.webkit.WebSettings;
import android.webkit.WebView;
import java.lang.reflect.InvocationHandler;

/**
 * The WebView provider entry point that AndroidX loads by name. The APK supplies its own
 * boundary interfaces, so only invocation handlers cross that boundary. No host classes
 * are loaded. As in the default runtime, darkening is a per-view setting, not a page filter.
 */
public final class SupportLibReflectionUtil {
  private SupportLibReflectionUtil() {}

  public static InvocationHandler createWebViewProviderFactory() {
    return (self, method, args) -> switch (method.getName()) {
      case "getSupportedFeatures" -> WebView.getCurrentWebViewPackage() == null
          ? new String[0] : new String[]{"ALGORITHMIC_DARKENING"};
      case "getWebkitToCompatConverter" -> converter();
      default -> throw missing(method.getName());
    };
  }

  private static InvocationHandler converter() {
    return (self, method, args) -> {
      if (method.getName().equals("convertSettings")) return settings((WebSettings) args[0]);
      throw missing(method.getName());
    };
  }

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
    return new UnsupportedOperationException("WebView does not support " + method + " for androidx.webkit");
  }
}
