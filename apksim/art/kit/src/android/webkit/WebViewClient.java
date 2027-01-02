package android.webkit;

/** What a WebView does about a page when the app does not say otherwise. */
public class WebViewClient {
  public static final int ERROR_AUTHENTICATION = -4, ERROR_BAD_URL = -12, ERROR_CONNECT = -6,
      ERROR_FAILED_SSL_HANDSHAKE = -11, ERROR_FILE = -13, ERROR_FILE_NOT_FOUND = -14, ERROR_HOST_LOOKUP = -2,
      ERROR_IO = -7, ERROR_PROXY_AUTHENTICATION = -5, ERROR_REDIRECT_LOOP = -9, ERROR_TIMEOUT = -8,
      ERROR_TOO_MANY_REQUESTS = -15, ERROR_UNKNOWN = -1, ERROR_UNSAFE_RESOURCE = -16,
      ERROR_UNSUPPORTED_AUTH_SCHEME = -3, ERROR_UNSUPPORTED_SCHEME = -10, SAFE_BROWSING_THREAT_BILLING = 4,
      SAFE_BROWSING_THREAT_MALWARE = 1, SAFE_BROWSING_THREAT_PHISHING = 2, SAFE_BROWSING_THREAT_UNKNOWN = 0,
      SAFE_BROWSING_THREAT_UNWANTED_SOFTWARE = 3;
  public void doUpdateVisitedHistory(WebView a, String b, boolean c) {}
  public void onFormResubmission(WebView a, android.os.Message b, android.os.Message c) { b.sendToTarget(); }
  public void onLoadResource(WebView a, String b) {}
  public void onPageCommitVisible(WebView a, String b) {}
  public void onPageFinished(WebView a, String b) {}
  public void onPageStarted(WebView a, String b, android.graphics.Bitmap c) {}
  public void onReceivedClientCertRequest(WebView a, ClientCertRequest b) { b.cancel(); }
  public void onReceivedError(WebView a, WebResourceRequest b, WebResourceError c) { if (b.isForMainFrame()) onReceivedError(a, c.getErrorCode(), c.getDescription().toString(), b.getUrl().toString()); }
  public void onReceivedError(WebView a, int b, String c, String d) {}
  public void onReceivedHttpAuthRequest(WebView a, HttpAuthHandler b, String c, String d) { b.cancel(); }
  public void onReceivedHttpError(WebView a, WebResourceRequest b, WebResourceResponse c) {}
  public void onReceivedLoginRequest(WebView a, String b, String c, String d) {}
  public void onReceivedSslError(WebView a, SslErrorHandler b, android.net.http.SslError c) { b.cancel(); }
  public boolean onRenderProcessGone(WebView a, RenderProcessGoneDetail b) { return false; }
  public void onSafeBrowsingHit(WebView a, WebResourceRequest b, int c, SafeBrowsingResponse d) { d.showInterstitial(true); }
  public void onScaleChanged(WebView a, float b, float c) {}
  public void onTooManyRedirects(WebView a, android.os.Message b, android.os.Message c) { b.sendToTarget(); }
  public void onUnhandledKeyEvent(WebView a, android.view.KeyEvent b) {}
  public WebResourceResponse shouldInterceptRequest(WebView a, WebResourceRequest b) { return shouldInterceptRequest(a, b.getUrl().toString()); }
  public WebResourceResponse shouldInterceptRequest(WebView a, String b) { return null; }
  public boolean shouldOverrideKeyEvent(WebView a, android.view.KeyEvent b) { return false; }
  public boolean shouldOverrideUrlLoading(WebView a, WebResourceRequest b) { return shouldOverrideUrlLoading(a, b.getUrl().toString()); }
  public boolean shouldOverrideUrlLoading(WebView a, String b) { return false; }
}
