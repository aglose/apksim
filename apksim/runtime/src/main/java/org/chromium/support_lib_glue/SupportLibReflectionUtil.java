package org.chromium.support_lib_glue;

import dev.apksim.webview.SupportLibGlue;
import java.lang.reflect.InvocationHandler;

/**
 * Where androidx.webkit enters the WebView application: it loads this class by name from WebView.getWebViewClassLoader()
 * and calls this method. The name and the signature are Chromium's.
 */
public final class SupportLibReflectionUtil {
  private SupportLibReflectionUtil() {}

  public static InvocationHandler createWebViewProviderFactory() {
    return SupportLibGlue.factory();
  }
}
