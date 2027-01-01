package dev.apksim;

import android.app.PendingIntent;
import android.media.MediaRecorder;
import android.telephony.SmsManager;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewFactoryProvider;
import java.util.ArrayList;
import java.util.Map;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import dev.apksim.video.ShadowSimMediaRecorder;
import dev.apksim.webview.KeptWebSettings;
import dev.apksim.webview.WebViewShadows;
import org.robolectric.shadows.ShadowSmsManager;
import org.robolectric.shadows.ShadowWebView;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;
import org.robolectric.util.reflector.Reflector;

/**
 * Robolectric's stand-ins for subsystems apksim lacks, unchanged but for one line the first time an app really uses one
 * ({@link KnownGaps#used}): they do nothing and say nothing, so a page stays blank (issue 903), a message is never sent
 * and a recording is empty, with no cause to find. Creating the object, or the about:blank page a pool of WebViews is
 * warmed up with, is no use. Lazy (SimRunner.BASE_SHADOWS): an app that only refers to these classes loads none of it.
 */
final class ShadowKnownGaps {
  private ShadowKnownGaps() {}

  @Implements(WebView.class)
  public static class ShadowAnnouncedWebView extends ShadowWebView {
    @RealObject private WebView real;
    private final WebSettings settings = new KeptWebSettings();

    /** Robolectric's own is a proxy without the class loader androidx.webkit asks for (issue 1326). */
    @Implementation
    protected static WebViewFactoryProvider getFactory() {
      return WebViewShadows.standIn();
    }

    @Implementation
    @Override
    protected WebSettings getSettings() {
      return settings;
    }

    @Implementation
    @Override
    protected void loadUrl(String url) {
      page(url, "loadUrl");
      super.loadUrl(url);
    }

    @Implementation
    @Override
    protected void loadUrl(String url, Map<String, String> headers) {
      page(url, "loadUrl");
      super.loadUrl(url, headers);
    }

    @Implementation
    @Override
    protected void loadData(String data, String mimeType, String encoding) {
      page(data, "loadData");
      super.loadData(data, mimeType, encoding);
    }

    @Implementation
    @Override
    protected void loadDataWithBaseURL(String baseUrl, String data, String mimeType, String encoding, String historyUrl) {
      page(data, "loadDataWithBaseURL");
      super.loadDataWithBaseURL(baseUrl, data, mimeType, encoding, historyUrl);
    }

    /** Robolectric has none: the framework's own goes on to its provider, a proxy that does nothing. */
    @Implementation
    protected void postUrl(String url, byte[] postData) {
      page(url, "postUrl");
      Reflector.reflector(WebViewReflector.class, real).postUrl(url, postData);
    }

    private static void page(String what, String call) {
      if (what == null || what.isEmpty() || what.startsWith("about:") || what.startsWith("javascript:")) return;
      KnownGaps.used("webview", "WebView." + call);
    }
  }

  @ForType(WebView.class)
  interface WebViewReflector {
    @Direct
    void postUrl(String url, byte[] postData);
  }

  @Implements(SmsManager.class)
  public static class ShadowAnnouncedSmsManager extends ShadowSmsManager {
    @org.robolectric.annotation.RealObject private android.telephony.SmsManager realSmsManager;

    @Implementation
    protected int getSubscriptionId() {
      int subId = org.robolectric.util.ReflectionHelpers.getField(realSmsManager, "mSubId");
      return subId == android.telephony.SubscriptionManager.DEFAULT_SUBSCRIPTION_ID
          ? android.telephony.SubscriptionManager.INVALID_SUBSCRIPTION_ID
          : subId;
    }

    @Implementation
    @Override
    protected void sendTextMessage(String to, String center, String text, PendingIntent sent, PendingIntent delivered) {
      KnownGaps.used("telephony-sms", "SmsManager.sendTextMessage");
      super.sendTextMessage(to, center, text, sent, delivered);
    }

    @Implementation
    @Override
    protected void sendTextMessage(String to, String center, String text, PendingIntent sent, PendingIntent delivered, long id) {
      KnownGaps.used("telephony-sms", "SmsManager.sendTextMessage");
      super.sendTextMessage(to, center, text, sent, delivered, id);
    }

    @Implementation
    @Override
    protected void sendMultipartTextMessage(String to, String center, ArrayList<String> parts, ArrayList<PendingIntent> sent,
        ArrayList<PendingIntent> delivered) {
      KnownGaps.used("telephony-sms", "SmsManager.sendMultipartTextMessage");
      super.sendMultipartTextMessage(to, center, parts, sent, delivered);
    }
  }

  @Implements(MediaRecorder.class)
  public static class ShadowAnnouncedMediaRecorder extends ShadowSimMediaRecorder {
    @Implementation
    @Override
    protected void start() {
      if (hasAudio() && !Microphone.present()) KnownGaps.used("microphone", "MediaRecorder.start");
      super.start();
    }
  }
}
