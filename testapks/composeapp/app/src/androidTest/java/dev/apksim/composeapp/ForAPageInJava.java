package dev.apksim.composeapp;

import android.webkit.JavascriptInterface;

/** Defaults in Java, because Kotlin copies those of its own interfaces, with their annotations, into each class (WebViewInterceptTest). */
public interface ForAPageInJava {
  @JavascriptInterface default String shadowed() { return "the one below has no annotation"; }

  @JavascriptInterface default String fromAbove() { return "above"; }

  interface Below extends ForAPageInJava {
    @Override default String shadowed() { return "no annotation"; }
  }
}
