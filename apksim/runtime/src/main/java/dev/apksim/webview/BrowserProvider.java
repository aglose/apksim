package dev.apksim.webview;

import java.nio.ByteBuffer;
import java.util.Set;
import java.util.function.Consumer;

/** Page operations common to the two engines. The host owns provider selection and network policy.
 * A provider must start with network access closed. ART never opens it. */
public interface BrowserProvider {
  // Event codes shared across JNI bridges (native/webview.m, native/linux/webview_linux.c, native/windows/webview_win.cpp)
  int EV_STATE = 1, EV_STARTED = 2, EV_COMMITTED = 3, EV_FINISHED = 4, EV_ERROR = 5, EV_POLICY = 6, EV_BRIDGE = 7,
      EV_EVAL = 8, EV_FRAME = 9, EV_SIZE = 10, EV_DIALOG = 11, EV_CRASHED = 12, EV_BLOCKED = 13, EV_STOPPED = 14,
      EV_INPUT = 15, EV_PAGE = 16, EV_COPIED = 17, EV_SAME = 18, EV_TAKE_FOCUS = 19, EV_STILL = 20, EV_PLACE = 21,
      EV_RESOURCE = 22, EV_HTTP_ERROR = 23, EV_FAILED_PART = 24, EV_DOWNLOAD = 25, EV_TASK = 26, EV_WEB_TASK = 27,
      EV_TASK_GONE = 28, EV_FETCH = 29;

  // Navigation policy bitflags (EV_POLICY nums[3]).
  int GOES_MAIN = 1, GOES_REDIRECT = 2, GOES_GESTURE = 4, GOES_HISTORY = 8, GOES_NEW_WINDOW = 16, GOES_FILE = 32, GOES_TEXT = 64;

  // Text composition actions for Page.text(...).
  int TEXT_INSERT = 0, TEXT_COMPOSE = 1, TEXT_KEEP = 2;

  /** Parameters for creating a browser page. Profile zero is the default store and the only store used by offline ART. */
  record PageSpec(int width, int height, int openWidth, boolean openHeight, float density,
      String userAgent, boolean dark, Set<String> handledSchemes, long beforePageId, long profileId) {
    public PageSpec(int width, int height, float density, String userAgent, boolean dark) {
      this(width, height, 0, false, density, userAgent, dark, Set.of(), 0, 0);
    }
  }

  /** Request to load a document (HTML bytes with baseUrl) or navigate to a URL (baseUrl == null, data == UTF-8 URL).
   * With files the document may show the app's files whatever its baseUrl (PageTexts). */
  record LoadRequest(long token, byte[] data, String mime, String baseUrl, String userAgent, String bridgeScript,
      boolean javaScriptEnabled, boolean dark, long formId, long historyItem, boolean anew,
      String[] headers, String defaultEncoding, boolean files) {}

  /** Called on the event thread. Copy the borrowed BGRA buffer before returning and call done
   * once the app has consumed the frame. Event fields follow native/webview.m. */
  interface Listener {
    void onFrame(long pageId, int width, int height, long inputSeq, ByteBuffer bgra, Runnable done);
    void onEvent(long pageId, int type, long[] nums, String[] strings);
  }

  /** One live browser page handle owned by a WebView instance. */
  interface Page extends AutoCloseable {
    long id();
    void resize(int width, int height, int openWidth, boolean openHeight, float density);
    /** Before a resize: whether the view was laid out as high as its page, so there is room for it. Of use where a page that has no room is laid out otherwise (Linux). */
    default void room(boolean enough) {}
    void shown(boolean visible);
    void transparent(boolean transparent);
    void focus(boolean focused);
    void load(LoadRequest request);
    void post(long formId, byte[] urlUtf8, byte[] body);
    void clearHistory();
    void stop(long token, boolean report);
    void decide(long decision, boolean allow);
    void evaluate(String script, boolean watch, Consumer<String> callback);
    void call(long token, String script, boolean watch, boolean touch);
    void tap(long token, String script, float xCss, float yCss);
    void text(long token, int what, String text, int start, int length);
    void command(long token, String name, String clip);
    void key(long token, boolean down, int code, String text, int modifiers, boolean repeat, String command, String clip);
    /** The answer to EV_BRIDGE, or to an EV_DIALOG with a call: null is cancelled, else what was typed or "". */
    void answerBridge(long callId, String jsonResult);
    @Override void close();
  }

  /** Human-readable backend identifier (e.g. "webkit-macos", "webkit-linux", "webview2-windows"). */
  String name();

  /** Random per-run prefix for prompt()-based @JavascriptInterface calls. */
  String bridgePrefix();

  /** Creates a new browser page bound to listener. */
  Page createPage(PageSpec spec, Listener listener);

}
