package dev.apksim.composeapp;

import android.webkit.JavascriptInterface;
import java.util.BitSet;

/** Defaults in Java, because Kotlin copies those of its own interfaces, with their annotations, into each class (WebViewInterceptTest). */
public interface ForAPageInJava {
  @JavascriptInterface default String shadowed() { return "the one below has no annotation"; }

  @JavascriptInterface default String fromAbove() { return "above"; }

  @JavascriptInterface static String onlyOnTheInterface() { return "not inherited"; }

  /** BitSet has one, without the annotation. */
  @JavascriptInterface void clear();

  @JavascriptInterface default String besideAPrivateOne() { return "the interface's"; }

  class Base extends BitSet {
    private String besideAPrivateOne() { return "private"; }
  }

  interface Below extends ForAPageInJava {
    @Override default String shadowed() { return "no annotation"; }
  }
}
