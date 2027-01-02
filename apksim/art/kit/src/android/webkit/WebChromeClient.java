package android.webkit;

/** What a WebView does about its surroundings when the app does not say otherwise. */
public class WebChromeClient {
  public android.graphics.Bitmap getDefaultVideoPoster() { return null; }
  public android.view.View getVideoLoadingProgressView() { return null; }
  public void getVisitedHistory(ValueCallback<String[]> a) {}
  public void onCloseWindow(WebView a) {}
  public boolean onConsoleMessage(ConsoleMessage a) { onConsoleMessage(a.message(), a.lineNumber(), a.sourceId()); return false; }
  public void onConsoleMessage(String a, int b, String c) {}
  public boolean onCreateWindow(WebView a, boolean b, boolean c, android.os.Message d) { return false; }
  public void onExceededDatabaseQuota(String a, String b, long c, long d, long e, WebStorage.QuotaUpdater f) { f.updateQuota(c); }
  public void onGeolocationPermissionsHidePrompt() {}
  public void onGeolocationPermissionsShowPrompt(String a, GeolocationPermissions.Callback b) {}
  public void onHideCustomView() {}
  public boolean onJsAlert(WebView a, String b, String c, JsResult d) { return false; }
  public boolean onJsBeforeUnload(WebView a, String b, String c, JsResult d) { return false; }
  public boolean onJsConfirm(WebView a, String b, String c, JsResult d) { return false; }
  public boolean onJsPrompt(WebView a, String b, String c, String d, JsPromptResult e) { return false; }
  public boolean onJsTimeout() { return true; }
  public void onPermissionRequest(PermissionRequest a) { a.deny(); }
  public void onPermissionRequestCanceled(PermissionRequest a) {}
  public void onProgressChanged(WebView a, int b) {}
  public void onReceivedIcon(WebView a, android.graphics.Bitmap b) {}
  public void onReceivedTitle(WebView a, String b) {}
  public void onReceivedTouchIconUrl(WebView a, String b, boolean c) {}
  public void onRequestFocus(WebView a) {}
  public void onShowCustomView(android.view.View a, WebChromeClient.CustomViewCallback b) {}
  public void onShowCustomView(android.view.View a, int b, WebChromeClient.CustomViewCallback c) {}
  public boolean onShowFileChooser(WebView a, ValueCallback<android.net.Uri[]> b, WebChromeClient.FileChooserParams c) { return false; }

  public interface CustomViewCallback { void onCustomViewHidden(); }

  public abstract static class FileChooserParams {
    public static final int MODE_OPEN = 0, MODE_OPEN_FOLDER = 2, MODE_OPEN_MULTIPLE = 1, MODE_SAVE = 3,
        PERMISSION_MODE_READ = 0, PERMISSION_MODE_READ_WRITE = 1;
    public FileChooserParams() {}
    public static android.net.Uri[] parseResult(int result, android.content.Intent data) {
      if (result != android.app.Activity.RESULT_OK || data == null || data.getData() == null) return null;
      return new android.net.Uri[]{data.getData()};
    }
    public abstract int getMode();
    public abstract String[] getAcceptTypes();
    public abstract boolean isCaptureEnabled();
    public abstract CharSequence getTitle();
    public abstract String getFilenameHint();
    public int getPermissionMode() { return 0; }
    public abstract android.content.Intent createIntent();
  }
}
