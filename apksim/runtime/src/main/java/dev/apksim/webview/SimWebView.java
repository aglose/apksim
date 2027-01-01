package dev.apksim.webview;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Rect;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.Message;
import android.util.TypedValue;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import android.webkit.DownloadListener;
import android.webkit.JsDialogHelper;
import android.webkit.JsPromptResult;
import android.webkit.JsResult;
import android.webkit.ValueCallback;
import android.webkit.WebBackForwardList;
import android.webkit.WebChromeClient;
import android.webkit.WebMessagePort;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.webkit.WebViewProvider;
import dev.apksim.KnownGaps;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.regex.Pattern;
import org.json.JSONObject;
import org.robolectric.fakes.RoboWebMessagePort;
import org.robolectric.fakes.RoboWebSettings;
import org.robolectric.util.ReflectionHelpers;

/**
 * One android.webkit.WebView's pages: the provider the framework's own WebView class hands every call to, as a device's
 * Chromium provider is, over a WKWebView (native/webview.m; docs/internals/webview.md).
 *
 * <p>Nothing of WebKit exists until a page is loaded (but for about:blank, {@link #blank}) or a script evaluated
 * ({@link #page}). From then on calls are
 * queued for the AppKit main thread and return; what the app reads back (address, title, progress, size) is the last
 * state WebKit reported, and the clients are called on the app's main thread in WebKit's order.
 *
 * <p>Web addresses load for an app with the INTERNET permission, through {@link dev.apksim.net.PageProxy}; the first thing that
 * may need one opens that way ({@link #openWeb}). Every other address is refused here, and for what a page asks for itself in
 * webview.m: the app hears the error a device gives, and {@link KnownGaps} says why in the log.
 *
 * <p>Touches, the wheel and scrolling are {@link PageInput}'s; keys and the focused field {@link PageField}'s.
 *
 * <p>The public methods are those of WebViewProvider, its ViewDelegate and its ScrollDelegate that do something;
 * {@link #invoke} answers the others.
 */
final class SimWebView implements java.lang.reflect.InvocationHandler {
  private WebProfile profile;
  private boolean evaluated;

  /** WebViewProviderBoundaryInterface. Reading the profile fixes the choice too, even before a page exists. */
  java.lang.reflect.InvocationHandler boundary() {
    return (self, method, args) -> {
      if (destroyed) throw new IllegalStateException("WebView has been destroyed");
      return switch (method.getName()) {
        case "getProfile" -> {
          if (profile == null) profile = WebProfile.get(WebProfile.DEFAULT, true);
          yield profile;
        }
        case "setProfile" -> {
          if (profile != null || evaluated || loads != 0 || page != null) throw new IllegalStateException("WebView already has a profile");
          profile = WebProfile.get((String) args[0], true);
          yield null;
        }
        case "addWebMessageListener" -> {
          messages.add((String) args[0], (String[]) args[1], (java.lang.reflect.InvocationHandler) args[2]);
          yield null;
        }
        case "removeWebMessageListener" -> {
          messages.remove((String) args[0]);
          yield null;
        }
        default -> throw SupportLibGlue.missing(method.getName());
      };
    };
  }

  /** What a page's script asks of the app (EV_BRIDGE), on the bridge thread. */
  String asked(String json, String origin, boolean main) {
    return WebMessageListeners.isMessage(json) ? messages.call(json, origin, main) : bridge.call(json);
  }

  /** A page's message for the app's WebMessageListener. */
  void message(java.lang.reflect.InvocationHandler listener, Object... message) {
    if (destroyed) return;
    Object[] args = new Object[message.length + 1];
    args[0] = webView;
    System.arraycopy(message, 0, args, 1, message.length);
    try {
      WebMessageListeners.deliver(listener, args);
    } catch (RuntimeException | Error e) {
      throw e;
    } catch (Throwable e) {
      throw new IllegalStateException(e);
    }
  }

  void reply(String script) {
    if (!destroyed && page != null) Mac.evaluate(page, script, null);
  }

  WebProfile profile() { return profile; }

  long profileId() { return profile == null ? 0 : profile.id; }

  private static final WebViewClient NO_CLIENT = new WebViewClient();

  private final WebView webView;
  private final WebView.PrivateAccess view;
  private final float density;
  private final WebSettings settings = new KeptWebSettings();
  final JsBridge bridge = new JsBridge();
  private final WebMessageListeners messages = new WebMessageListeners(this);
  final Handler handler = new Handler(Looper.getMainLooper());
  private final PageInput input;
  private final PageField field;
  private final PageTree tree;
  private final PageIcons icons = new PageIcons(this);

  private volatile WebViewClient client;  // shouldInterceptRequest is on other threads
  private WebChromeClient chrome;
  private DownloadListener downloads;

  private BrowserProvider.Page page;     // null: no WKWebView yet
  private Set<String> handled = Set.of();  // http, https: what it leaves to PageHandled, which only a new one changes
  /** Where the next page needs another WKWebView (`handles`), that one, until its page is there: the one before stays the page, as on a device. */
  private BrowserProvider.Page arriving;
  private Set<String> arrivingHandled = Set.of();
  private boolean destroyed;
  private Runnable again;    // reload()
  private int loads;
  private int errorOf = -1;  // the load whose error page is still to come (errorPage)
  private boolean errorAgain;  // and whether it was a reload
  private String errorOver;    // and the title the app had last heard, null: it hears the error page's whatever that was
  private String url;
  private String title = "";
  private String documentTitle = "";  // as WebKit last said it
  private int progress = 100;
  private int contentWidth;  // CSS pixels
  private int contentHeight;
  private boolean loading;
  private boolean within;    // it stays in the document there is
  private boolean started;   // WebKit has begun with it: what it said before that was of the page there was
  private boolean committed; // its page is the one there
  private boolean stopping;  // by stopLoading()
  private boolean unfinished;  // the app has heard onPageStarted, and no onPageFinished yet
  private long deciding;     // the navigation the app is being asked about just now (EV_POLICY), which WebKit holds; 0: none
  private long decidingOf;   // and the page it is of
  private boolean titleSent;
  private String titleHeard;    // the last onReceivedTitle there was
  private boolean reloaded;     // the page there, which says its title again only if it is another
  private String instead;       // the javascript: base of the app's text, which WebKit has at about:blank
  private Bitmap icon;          // the last there was, whichever page's, as on a device
  private boolean undrawn;   // no picture of the finished page yet
  /** loadDataWithBaseURL: what getUrl() says for the page (its history address), where the page itself has the base. */
  private String dataUrl;
  private volatile String coming;  // the address of the load that has not committed yet
  private long comingAs;     // the decision that let the page go there; 0: a load of the app's
  private boolean opened;    // or one that stands in for the page's own window.open()
  private boolean served;    // it is of a server, not from memory
  /** What the app last gave loadUrl for an address, which reload() and back and forward ask for it with too: names and values. */
  private final Map<String, String[]> headers = new java.util.LinkedHashMap<>() {
    @Override protected boolean removeEldestEntry(Map.Entry<String, String[]> e) {
      return size() > 100;
    }
  };
  private String[] sent;     // those of the load on its way, or null
  private boolean asks;      // it is a load of the app's by address, which has those or none
  private String asked;      // what the app's load asked for, before any redirect, as WebKit writes it
  private Runnable file;     // it is one, for the DownloadListener
  private long form;         // it is what a server answered to a form: the decision that let the form go; 0: it is not
  private long pageForm;     // the same of the page there
  private volatile boolean touched;  // it is where a touch of the page's led
  private long since;        // the load began after this (System.nanoTime)
  private String pageUrl;    // `url` and `dataUrl` of the page there, for when that load is stopped
  private String pageDataUrl;
  private volatile String pageAt;  // its address as onPageStarted had it: a text's base
  /** Where the app can go back and forward to. */
  private final PageHistory history = new PageHistory();
  private PageHistory.Entry target;  // where in it the app's load on its way goes, or the page's own entry (reload()); null: to a new one
  private PageHistory.Entry next;    // that of the load about to be asked for
  private PageHistory.Text text;     // it is one of these
  private long documents;    // how many pages have come: the number of the last
  private Runnable pageAgain;  // `again` of the page there
  private Runnable gone;     // a load that failed has the place of the page WebKit still has, as its error page has on a device: loads that again

  // The picture: replaced whenever a look at the page differs from the last. Two bitmaps while the page changes, as HWUI
  // may still be drawing the one before.
  private Bitmap front;
  private Bitmap back;
  private int pictures;      // copied: the last may not be on screen yet
  private int background = Color.WHITE;
  private boolean attached;
  private boolean wasAttached;
  private boolean paused;
  private boolean shown;

  // Where the parent leaves the view's size to the page (webview.m, applyLayout).
  private boolean unboundedWidth;
  private boolean unboundedHeight;
  private boolean openHeight;  // what the page was last told
  private boolean room = true;  // that too: the last layout was as high as the page
  private int openWidth;
  private static boolean saidTooLong;

  private SimWebView(WebView webView, WebView.PrivateAccess view) {
    this.webView = webView;
    this.view = view;
    this.density = webView.getResources().getDisplayMetrics().density;
    int target = webView.getContext().getApplicationInfo().targetSdkVersion;  // these are Robolectric's else, which allows all
    settings.setAllowFileAccess(target < 30);
    settings.setAllowFileAccessFromFileURLs(target < 16);
    settings.setAllowUniversalAccessFromFileURLs(target < 16);
    settings.setMixedContentMode(target < 21 ? WebSettings.MIXED_CONTENT_ALWAYS_ALLOW : WebSettings.MIXED_CONTENT_NEVER_ALLOW);  // read back, and for PageIcons; WebKit has its own rule
    RoboWebSettings.setDefaultUserAgentOverride(WebViewShadows.userAgent(webView.getContext()));
    input = new PageInput(this, webView, view, density);
    field = new PageField(this, webView);
    tree = new PageTree(this, webView, density);
  }

  // ---------------------------------------------------------------- the provider

  private static final Map<Method, Method> MINE = new ConcurrentHashMap<>();
  private static final Method NONE = Object.class.getMethods()[0];
  private static final WebViewProvider EMPTY = ReflectionHelpers.createDeepProxy(WebViewProvider.class);
  /** Calls an app would expect something of, which do nothing here: said once each. */
  private static final Set<String> NOT_YET = Set.of("postMessageToMainFrame", "findAllAsync", "saveWebArchive",
      "createPrintDocumentAdapter", "capturePicture", "documentHasImages", "zoomIn", "zoomOut", "zoomBy");
  private static final Set<String> SAID = ConcurrentHashMap.newKeySet();

  static WebViewProvider provider(WebView webView, WebView.PrivateAccess view) {
    SimWebView v = new SimWebView(webView, view);
    return (WebViewProvider) Proxy.newProxyInstance(SimWebView.class.getClassLoader(),
        new Class<?>[] {WebViewProvider.class, WebViewProvider.ViewDelegate.class, WebViewProvider.ScrollDelegate.class},
        v);
  }

  /** This class's method of that name, else the View's own behaviour (PrivateAccess.super_NAME), else an empty answer. */
  @Override public Object invoke(Object self, Method m, Object[] args) throws Throwable {
    if (args == null) args = new Object[0];
    String name = m.getName();
    if (name.equals("getViewDelegate") || name.equals("getScrollDelegate")) return self;
    Method mine = MINE.computeIfAbsent(m, k -> {
      Method found = find(SimWebView.class, name, k);
      return found != null ? found : Objects.requireNonNullElse(find(WebView.PrivateAccess.class, "super_" + name, k), NONE);
    });
    try {
      if (mine != NONE) return mine.invoke(mine.getDeclaringClass() == SimWebView.class ? this : view, args);
      if (NOT_YET.contains(name)) once("WebView." + name + " does nothing yet");
      if (m.getDeclaringClass() == WebViewProvider.class && !m.isDefault()) return m.invoke(EMPTY, args);
    } catch (InvocationTargetException e) {
      throw e.getCause();
    }
    return ReflectionHelpers.defaultValueForType(m.getReturnType().getName());
  }

  private static Method find(Class<?> in, String name, Method like) {
    for (Method m : in.getDeclaredMethods()) {
      if (!m.getName().equals(name) || !Arrays.equals(m.getParameterTypes(), like.getParameterTypes())) continue;
      if (in == SimWebView.class && !java.lang.reflect.Modifier.isPublic(m.getModifiers())) continue;
      m.setAccessible(true);
      return m;
    }
    return null;
  }

  static void once(String line) {
    if (SAID.add(line)) System.err.println("[apksim] webview: " + line);
  }

  public void init(Map<String, Object> javaScriptInterfaces, boolean privateBrowsing) {
    if (javaScriptInterfaces != null) javaScriptInterfaces.forEach(this::addNamed);
    webView.setWillNotDraw(false);  // a ViewGroup that draws: the page is this view's own picture
  }

  public android.os.Handler getHandler(android.os.Handler own) {
    return own;
  }

  public View findFocus(View own) {
    return own;
  }

  public boolean shouldDelayChildPressedState() {
    return true;
  }

  // ---------------------------------------------------------------- the page

  /** The WKWebView, made when first needed; null, with the reason said, where there can be none. */
  private BrowserProvider.Page page(String call) {
    if (destroyed) return null;
    if (page != null) return page;
    if (!Mac.start()) {
      KnownGaps.used("webview", "WebView." + call);
      return null;
    }
    page = make(handled, null);
    shown = focused = false;
    updateShown();
    updateFocus();
    return page;
  }

  private BrowserProvider.Page make(Set<String> handled, BrowserProvider.Page before) {
    // Before its first layout a page is laid out for the display, not for a view of no size.
    android.util.DisplayMetrics dm = webView.getResources().getDisplayMetrics();
    int w = webView.getWidth(), h = webView.getHeight();
    if (w <= 0) w = dm.widthPixels;
    if (h <= 0) h = dm.heightPixels;
    readOpen();
    BrowserProvider.Page made = Mac.create(this, Math.min(w, MAX_SIDE), drawnHeight(w, h), openWidth, openHeight, density, settings.getUserAgentString(), dark(), handled, before);
    room = true;  // as the page has it, until a layout says otherwise
    if (Color.alpha(background) < 255) made.transparent(true);
    return made;
  }

  /** What loads go to. */
  private BrowserProvider.Page loader() {
    return arriving != null ? arriving : page;
  }

  /** The WKWebView goes, the WebView stays (destroy(), or a test run's reset). */
  void end() {
    icons.left();
    dropArriving();
    if (page != null) page.close();
    page = null;
    handled = Set.of();
    again = pageAgain = gone = null;
    form = pageForm = 0;
    pageAt = null;
    loading = undrawn = shown = started = committed = unfinished = false;
    deciding = dialog = 0;  // webview.m answers what is open
    coming = null;
    target = next = null;
    text = null;
    history.forgetItems(true);
    forgetInput();
    input.reset();
    field.reset();
    tree.reset();
  }

  /** What was sent to a page that is gone. */
  private void forgetInput() {
    answers.clear();
    inputDone = inputDrawn = 0;  // the next page counts from there
    handler.removeCallbacks(lost);
  }

  /** Another WKWebView for the next page: a scheme can be left to PageHandled only when one is made. */
  private void renew(Set<String> handles) {
    if (unfinished) {
      String of = pageAt;
      unfinished = false;
      Mac.onMain(() -> finished(of));  // WebKit would say that the page there has ended
    }
    if (coming != null) page.stop(-1, false);  // where it was going itself
    arriving = make(arrivingHandled = handles, page);
    // Only the page on screen may take pictures: both views would write to the same back bitmap.
  }

  /** Its page is there, and the one before goes. */
  private void arrive() {
    BrowserProvider.Page was = page;
    page = arriving;
    if (dialogOf == was) dialog = 0;  // which was.close() answers
    handled = arrivingHandled;
    arriving = null;
    Mac.answerAll(was.id());
    was.close();
    if (shown) page.shown(true);
    history.forgetItems(false);
    forgetInput();
    focused = false;
    updateFocus();
    busy();
  }

  /** It came to nothing, or another load needs another: the page there stays, and so does its picture. */
  private void dropArriving() {
    file = null;
    if (arriving == null) return;
    arriving.close();
    arriving = null;
    undrawn = false;
  }

  /**
   * What the next page needs left to PageHandled: its scheme where it is at localhost and the app answers requests itself. What the page
   * goes to by itself, and back and forward to it, stay in the view there is: a sign-in elsewhere finds its way back.
   */
  private Set<String> handles(boolean text, boolean own, String to) {
    if (!dev.apksim.HostOs.MAC) return Set.of();  // Linux SOCKS5 routes localhost through PageProxy directly
    String scheme = scheme(to);
    if (!text && asks() && internet() && !Mac.NO_NETWORK && PageHandled.itself(to)) {
      if (handled.contains(scheme)) return handled;
      Set<String> more = new java.util.TreeSet<>(handled);
      more.add(scheme);
      return more;
    }
    return own || !text && scheme.equals("about") ? handled : Set.of();
  }

  boolean openHeight() {
    return openHeight;
  }

  public void destroy() {
    icons.clear();
    end();
    destroyed = true;
    // Pixels are native memory, which the collector does not count.
    synchronized (this) {
      if (front != null) front.recycle();
      if (back != null) back.recycle();
      front = back = null;
    }
    bridge.clear();
    messages.clear();
    client = null;
    chrome = null;
    downloads = null;
  }

  private void updateShown() {
    // A view that was never in a window but was given a size is one an app draws by itself (a receipt, a share image).
    boolean seen = attached ? webView.getWindowVisibility() == View.VISIBLE && webView.isShown()
        : !wasAttached && webView.getWidth() > 0 && webView.getHeight() > 0;
    boolean now = seen && !paused;
    if (page == null || now == shown) return;
    shown = now;
    page.shown(now);
    busy();
  }

  /**
   * `settle` waits for a page that loads or has input on its way, and for the picture of what came of it, when it will have
   * one. A load in a view nobody sees counts only from memory: a server may never answer.
   */
  private void busy() {
    if (page == null) return;
    boolean drawn = shown && webView.getWidth() > 0 && webView.getHeight() > 0;
    long left = dialog == 0 && (!answers.isEmpty() || inputDrawn < inputDone && drawn) ? sentAt + LOST_NANOS - System.nanoTime() : 0;
    handler.removeCallbacks(lost);
    if (left > 0) handler.postDelayed(lost, left / 1_000_000 + 1);
    Mac.busy(page.id(), dialog != 0 ? null : loading && (shown || !served) || undrawn && drawn ? "a WebView page is loading" : left > 0 ? "a WebView page has input" : null);
  }

  // ---------------------------------------------------------------- loading

  public void loadUrl(String to) {
    loadUrl(to, null);
  }

  public void loadUrl(String to, Map<String, String> with) {
    if (to == null || destroyed) return;
    List<String> all = new ArrayList<>();
    if (with != null) {
      with.forEach((name, value) -> {
        for (String s : new String[] {name, value})
          if (s != null && BAD_HEADER.matcher(s).find()) throw new IllegalArgumentException("HTTP headers must not contain null, CR, or NL characters. Header '" + name + "' has '" + value + "'");
        // The user agent stays the settings', as on a device.
        if (name != null && !name.isEmpty() && value != null && !name.equalsIgnoreCase("User-Agent")) all.addAll(List.of(name, value));
      });
    }
    if (all.isEmpty()) headers.remove(written(to));
    else headers.put(written(to), all.toArray(new String[0]));
    open(to);
  }

  private static final Pattern BAD_HEADER = Pattern.compile("[\\x00\r\n]");

  /** An address about as WebKit writes it (EV_STARTED has its own word), so that one the app writes in two ways is one of `headers`. */
  private static String written(String url) {
    java.util.regex.Matcher m = WRITTEN.matcher(url.trim());
    if (!m.matches()) return url.trim();
    String scheme = m.group(1).toLowerCase(java.util.Locale.ROOT), host = m.group(2).toLowerCase(java.util.Locale.ROOT);
    String port = scheme.equals("https") ? ":443" : ":80";
    if (host.endsWith(port)) host = host.substring(0, host.length() - port.length());
    return scheme + "://" + host + (m.group(3).startsWith("/") ? "" : "/") + m.group(3);
  }

  private static final Pattern WRITTEN = Pattern.compile("(?is)(https?)://([^/?#]*)(.*)");

  /** With the headers the app last gave for that address. */
  private void open(String to) {
    String scheme = scheme(to);
    if (scheme.equals("javascript")) {
      evaluateJavaScript(Uri.decode(to.substring("javascript:".length())), null);
    } else if (page == null && to.trim().equalsIgnoreCase("about:blank") && bridge.isEmpty() && messages.isEmpty()) {
      blank(to);
    } else if (scheme.equals("data") || scheme.equals("about") || testPage(scheme)) {
      load("loadUrl", asciiUrl(to), null, null, to, null, false, 0);
    } else if (PageFiles.local(scheme)) {
      load("loadUrl", asciiUrl(to.trim()), null, null, to.trim(), null, true, 0);
    } else if (web(scheme) && reaches()) {
      load("loadUrl", to.trim().getBytes(StandardCharsets.UTF_8), null, null, to.trim(), null, true, 0);
    } else {
      refuse(to, "GET", () -> open(to));
    }
  }

  private static boolean web(String scheme) {
    return scheme.equals("http") || scheme.equals("https");
  }

  /** Asked for by its address, of a server or of the app, and not from memory. */
  private static boolean fetched(String scheme) {
    return web(scheme) || PageFiles.local(scheme);
  }

  /** The manifest's permission is all it takes, on a device too. */
  boolean internet() {
    return webView.getContext().checkSelfPermission(android.Manifest.permission.INTERNET) == android.content.pm.PackageManager.PERMISSION_GRANTED;
  }

  public void setDownloadListener(DownloadListener listener) {
    downloads = listener;
  }

  /** The page's way to the web, before what may need it. */
  private void openWeb() {
    if (reaches()) Mac.open(internet());
    if (asks() && page != null) Mac.ask(page.id());
    if (asks() && arriving != null) Mac.ask(arriving.id());
  }

  /** Whether the app may answer requests of this view itself. */
  boolean asks() {
    return PageRequests.asks(client);
  }

  /** Pages have the web, or what the app answers in its place, which takes no permission. */
  private boolean reaches() {
    return internet() || asks();
  }

  /** A request goes to its server without anyone asking the app. On any thread. */
  void leaves(String url) {
    Mac.onMain(() -> {
      if (client != null) client.onLoadResource(webView, url);
    });
  }

  /** On any thread. */
  void download(String url, String disposition, String type, long length) {
    Mac.onMain(() -> {
      if (page != null) downloads(url, disposition, type, length);
    });
  }

  private void downloads(String url, String disposition, String type, long length) {
    if (downloads == null) once("a download goes nowhere, as the app has set no DownloadListener: " + (url.length() > 200 ? url.substring(0, 200) + "..." : url));
    else downloads.onDownloadStart(url, settings.getUserAgentString(), disposition, type, length);
  }

  /** Whether the page there or on its way is of this site ("https://host"). On any thread. */
  boolean isAt(String origin) {
    String to = coming, at = pageAt;
    return to != null && written(to).startsWith(origin + "/") || at != null && written(at).startsWith(origin + "/");
  }

  /** The app's answer to a request, or null: it is for the server or the file, which the app hears of. On a thread that may wait. */
  WebResourceResponse intercept(String url, String method, Map<String, String> headers, boolean main) {
    WebViewClient c = client;
    if (!PageRequests.asks(c)) return null;
    String to = coming;
    String whole = main && to != null && to.contains("#") && withoutPlace(written(to)).equals(url) ? to : url;  // WebKit asks without the #place
    Request r = new Request(Uri.parse(whole), main, method, false, main && touched, headers);
    WebResourceResponse answer;
    try {
      answer = c.shouldInterceptRequest(webView, r);
    } catch (RuntimeException | Error e) {
      Mac.onMain(() -> {
        throw e;  // the app's crash, as on a device
      });
      throw e;
    }
    if (answer != null && answer.getData() != null) return answer;
    Mac.onMain(() -> {
      if (client == null) return;
      if (answer == null) client.onLoadResource(webView, whole);
      else client.onReceivedError(webView, r, new Failure(WebViewClient.ERROR_UNKNOWN, "There was a network error."));  // an answer with nothing in it: a 404 to the page
    });
    return answer;
  }

  private static final Pattern ADDRESS = Pattern.compile("(?i)\\b(?:https?|wss?):(?!//www\\.w3\\.org/)");
  private static final Pattern RELATIVE = Pattern.compile("(?i)\\b(?:src|srcset|poster)\\s*=|<link\\b|url\\(|@import|\\bfetch\\(|XMLHttpRequest|\\bimport\\(|\\bcookie\\b");

  /** A text or script that names something on the web, or the cookies of its address there. One that puts an address together finds its page without a network, once. */
  private static boolean needsWeb(String text, String base) {
    return ADDRESS.matcher(text).find() || fetched(scheme(base)) && RELATIVE.matcher(text).find();
  }

  /** A load of the app's that cannot be: it ends the one before all the same (EV_STOPPED), whose page stays. */
  private void refuse(String to, String method, Runnable anew) {
    ends(to, anew, 0);
    refuse(to, true, method, false, false);
  }

  private void ends(String to, Runnable anew, long form) {
    overtake();
    dismiss();
    loads++;
    target = next;
    next = null;
    failed(to, anew, form, true);
    within = started = stopping = false;
    if (page != null) page.stop(loads, false);
  }

  /**
   * about:blank in a view that has had no page, as apps warm one up or empty it before destroy(): not worth starting
   * WebKit for. A script asked for later finds the empty page a WKWebView begins with, which is about:blank too.
   */
  private void blank(String to) {
    again = () -> open(to);
    dataUrl = null;
    coming = asked = to;
    target = next;
    next = null;
    if (target == null) url = to;
    int load = ++loads;
    Mac.onMain(() -> {
      if (destroyed || load != loads) return;
      coming = null;
      url = to;
      pageAgain = again;
      arrived(true, 0, to, null, 0);
      progress(10);
      icons.left();
      titleSent = reloaded = false;
      title = "";
      if (client != null) client.onPageStarted(webView, to, icon);
      if (client != null) client.doUpdateVisitedHistory(webView, to, false);
      if (client != null) client.onPageCommitVisible(webView, to);
      progress(100);
      if (load == loads) untitled();
      if (client != null) client.onPageFinished(webView, to);
    });
  }

  public void postUrl(String to, byte[] body) {
    if (to == null || destroyed) return;
    if (!web(scheme(to))) {
      loadUrl(to);  // as a device does
      return;
    }
    if (!reaches()) {
      refuse(to, "POST", () -> postUrl(to, body));
      return;
    }
    byte[] url = to.trim().getBytes(StandardCharsets.UTF_8);
    byte[] copy = body == null ? new byte[0] : body.clone();
    long form = 0;
    if (page("postUrl") != null) {
      form = ++posts;
      if (!dev.apksim.HostOs.MAC) Mac.savePost(page.id(), form, to.trim(), copy);
      page.post(form, url, copy);
    }
    load("postUrl", url, null, null, to.trim(), null, true, form);  // from here on it is a page's form
  }

  private static long posts = 1L << 40;  // beyond any decision's number (webview.m)

  public void loadData(String data, String mimeType, String encoding) {
    if (destroyed) return;
    String mime = mimeType == null || mimeType.isEmpty() ? "text/html" : mimeType.replaceAll("\\s", "");  // "text/html; charset=utf-8"
    String text = data == null ? "" : data;
    // A '#' ends the document for an app that targets Android 10 or later, as in any data: URL.
    if (webView.getContext().getApplicationInfo().targetSdkVersion < 29) text = text.replace("#", "%23");
    boolean base64 = "base64".equalsIgnoreCase(encoding);
    String to = "data:" + mime + (base64 ? ";base64" : "") + "," + text;
    load("loadData", asciiUrl(to), null, null, to, null, needsWeb(base64 ? new String(base64(text), StandardCharsets.UTF_8) : text, ""), 0);
  }

  public void loadDataWithBaseURL(String baseUrl, String data, String mimeType, String encoding, String historyUrl) {
    if (destroyed) return;
    String base = baseUrl == null || baseUrl.isEmpty() ? "about:blank" : baseUrl;
    if (scheme(base).equals("data")) {
      loadData(data, mimeType, encoding);
      return;
    }
    String text = data == null ? "" : data;
    byte[] bytes = "base64".equalsIgnoreCase(encoding) ? base64(text) : text.getBytes(StandardCharsets.UTF_8);
    String mime = mimeType == null || mimeType.isEmpty() ? "text/html" : mimeType.split(";", 2)[0].trim();
    String history = historyUrl == null || historyUrl.isEmpty() ? "about:blank" : historyUrl;
    load("loadDataWithBaseURL", bytes, mime, base, history, history, needsWeb(new String(bytes, StandardCharsets.UTF_8), base), 0);
  }

  private static byte[] base64(String text) {
    try {
      return Base64.getMimeDecoder().decode(text);
    } catch (IllegalArgumentException e) {
      return new byte[0];
    }
  }

  private void load(String call, byte[] data, String mime, String base, String shownUrl, String dataUrl, boolean needsWeb, long form) {
    load(call, data, mime, base, shownUrl, dataUrl, needsWeb, form, 0);
  }

  /**
   * Without `data`: the page there is, from its server again. `form`: the decision on what is posted there, or 0. `item`: WebKit's
   * of the entry to go to, which is the address in `data` where WebKit has it no more; 0: none.
   */
  private void load(String call, byte[] data, String mime, String base, String shownUrl, String dataUrl, boolean needsWeb, long form, long item) {
    overtake();
    Set<String> handles = handles(base != null, data == null || item != 0 || call.equals("window.open"), shownUrl);
    within = page != null && gone == null && form == 0 && handles.equals(handled) && within(call, base != null, shownUrl, item);
    if (!within) dismiss();
    if (page == null) {
      handled = handles;
    } else if (handles.equals(handled)) {
      dropArriving();
    } else {
      if (data == null) {  // reload(), of a page whose client has come after it
        load(call, shownUrl.getBytes(StandardCharsets.UTF_8), null, null, shownUrl, null, true, form, 0);
        return;
      }
      dropArriving();  // not used again: its page may be there by now, and then a #place in it would be a move without a load
      renew(handles);
    }
    target = next;
    next = null;
    long before = documents;  // more of them later: the text has been there
    if (form != 0) again = sendsAgain(shownUrl, form);
    else if (data != null) again = () -> load(base != null && documents != before ? "reload" : call, data, mime, base, shownUrl, dataUrl, needsWeb, 0, item);
    else again = () -> load(call, shownUrl.getBytes(StandardCharsets.UTF_8), null, null, shownUrl, null, true, 0);  // for a reload() before this one's page is there
    loads++;
    this.dataUrl = dataUrl;
    text = base == null ? null : new PageHistory.Text(data, mime, base, dataUrl, needsWeb);
    if (target == null) url = shownUrl;  // back and forward: that of the page there, until the other one is
    if (page(call) == null) {
      fail(base == null ? shownUrl : base, WebViewClient.ERROR_UNKNOWN, "net::ERR_FAILED", true, "GET", false, false);
      return;
    }
    if (needsWeb || asks()) openWeb();  // where the app may answer, before the page is there: its requests say whose they are from then on
    if (Mac.proxy != null) {
      Mac.proxy.forgetFailures();
      Mac.proxy.anew(profileId(), written(base == null ? shownUrl : base));
    }
    touched = false;
    since = System.nanoTime();
    loading = undrawn = true;
    started = committed = stopping = false;
    this.form = form;
    coming = base == null ? shownUrl : base;
    asked = coming;
    asks = data != null && base == null && form == 0 && !call.equals("window.open");  // that one is the page's doing
    sent = asks ? headers.get(written(shownUrl)) : null;
    comingAs = 0;
    opened = call.equals("window.open");
    served = base == null && (web(scheme(shownUrl)) || testPage(scheme(shownUrl)));
    busy();
    if (!dev.apksim.HostOs.MAC && form != 0) Mac.armPost(loader().id(), form);
    // To WebKit a javascript: base is no address, and it drops the load; on a device the text is a page like any.
    instead = base != null && scheme(base).equals("javascript") ? base : null;
    // As on a phone: by reload(), back, forward and restoreState() such a text comes without the files it showed.
    boolean files = call.equals("loadDataWithBaseURL");
    byte[] shows = files && dev.apksim.HostOs.MAC && !(base != null && scheme(base).equals("file")) ? PageTexts.withFiles(data, mime) : data;
    loader().load(new BrowserProvider.LoadRequest(loads, shows, mime, instead == null ? base : "about:blank", settings.getUserAgentString(), script(), settings.getJavaScriptEnabled(), dark(), form, item, gone != null, sent,
        settings.getDefaultTextEncodingName(), files));
  }

  /** Whether WebKit gets there in the document it shows: to an entry of the same one, or a #place in it. */
  private boolean within(String call, boolean text, String to, long item) {
    if (item != 0) return next != null && next != history.current() && next.document == documents;
    if (!call.equals("loadUrl") || text || pageDataUrl != null || pageAt == null || to.indexOf('#') < 0) return false;
    String there = written(pageAt), asked = written(to);
    return !asked.equals(there) && withoutPlace(asked).equals(withoutPlace(there));
  }

  /** What runs in each document before its own scripts. */
  private String script() {
    String objects = bridge.script(), listeners = messages.script();
    if (listeners != null) objects = objects == null ? listeners : listeners + ";" + objects;  // first: before anything that could read its key
    if (!(arriving != null ? arrivingHandled : handled).isEmpty()) objects = objects == null ? PageScripts.BODIES : objects + ";" + PageScripts.BODIES;
    if (settings.getAllowFileAccessFromFileURLs() || settings.getAllowUniversalAccessFromFileURLs()) return objects;
    return objects == null ? PageScripts.NO_READING : objects + ";" + PageScripts.NO_READING;
  }

  public void reload() {
    if (page == null || !committed || pageUrl == null || pageDataUrl != null || !fetched(scheme(pageUrl))) {
      next = coming != null ? target : history.current();  // or, of a load on its way, that again
      if (again != null) again.run();
      next = null;
    } else if (pageForm != 0) {
      resubmission(this::refresh);
    } else {
      refresh();
    }
  }

  private void refresh() {
    if (page == null) return;
    next = history.current();
    load("reload", null, null, null, pageUrl, null, false, pageForm);
  }

  /** What is posted once goes out again only if the app says so. */
  private void resubmission(Runnable send) {
    getWebViewClient().onFormResubmission(webView, Message.obtain(handler, () -> {}), Message.obtain(handler, send));
  }

  /** reload() of what a form was sent to, where there is no page of it. */
  private Runnable sendsAgain(String to, long form) {
    return () -> resubmission(() -> {
      if (page == null) return;
      next = coming != null ? target : history.current();
      load("reload", to.getBytes(StandardCharsets.UTF_8), null, null, to, null, true, form);
    });
  }

  public void stopLoading() {
    overtake();
    if (page == null || !loading) return;
    stopping = true;
    loader().stop(loads, coming != null);
  }

  /** The app loads or stops from within shouldOverrideUrlLoading: the navigation it is being asked about ends first. */
  private void overtake() {
    if (deciding != 0) decide(false);
  }

  private void decide(boolean allow) {
    long decision = deciding;
    deciding = 0;
    Mac.nativeDecide(decidingOf, decision, allow);
  }

  /** What a page goes to loads, or is refused. */
  private boolean loads(String scheme) {
    return web(scheme) && reaches() || PageFiles.local(scheme) || scheme.equals("data") || scheme.equals("about") || scheme.equals("blob") || testPage(scheme);
  }

  private static boolean testPage(String scheme) {
    return Mac.TEST_PAGES && scheme.startsWith("apksim-test");
  }

  /**
   * Where the page goes by itself (EV_POLICY). As Chromium's ShouldOverrideUrlLoading asks: for what is got, in the page
   * or, where it is neither a web address nor about:blank, in a frame of it; not for back and forward, but for a redirect.
   */
  private void policy(long of, long decision, int goes, String to, String method, String from) {
    boolean main = (goes & Mac.GOES_MAIN) != 0, redirect = (goes & Mac.GOES_REDIRECT) != 0, gesture = (goes & Mac.GOES_GESTURE) != 0;
    String scheme = scheme(to);
    if ((goes & Mac.GOES_FILE) != 0) {  // <a download> while the web was closed: the app is not asked about it
      if (web(scheme)) openWeb();
      Mac.nativeDecide(of, decision, true);  // where there is no web it is EV_BLOCKED next
      return;
    }
    deciding = decision;
    decidingOf = of;
    // Files and content are for a page or frame that is one, or has the address of one. WebKit says so of file:, but not in a new window.
    boolean closed = PageFiles.local(scheme) && (redirect || (goes & Mac.GOES_HISTORY) == 0 && !PageFiles.local(from));
    if (closed && !redirect) {
      decide(false);
      return;
    }
    if (loading && (!started || main && arriving != null && of == page.id())) {  // the page the app's load is about to replace
      decide(false);
      return;
    }
    if (main && redirect) coming = to;
    else if (main) touched = gesture;
    if (main && !redirect && (goes & Mac.GOES_HISTORY) != 0 && !method.equalsIgnoreCase("GET")) {  // WebKit would send it again
      once("a page went back to what a server had answered to a form: that is not sent again, and WebKit has not kept it");
      decide(false);
      return;
    }
    // A new window has the view's page make way for it, as on a device without setSupportMultipleWindows; one nobody has touched
    // the page for does not open.
    boolean window = (goes & Mac.GOES_NEW_WINDOW) != 0;
    if (window && !gesture && !settings.getJavaScriptCanOpenWindowsAutomatically()) {
      decide(false);
      return;
    }
    boolean asks = method.equalsIgnoreCase("GET") && (redirect || (goes & Mac.GOES_HISTORY) == 0)
        && (main || !(scheme.equals("http") || scheme.equals("https") || scheme.equals("about")));
    boolean taken = true;
    try {
      taken = asks && client != null && client.shouldOverrideUrlLoading(webView, new Request(Uri.parse(to), main, method, redirect, gesture));
    } finally {
      if (taken) overtake();  // an app that throws has not answered either
    }
    if (deciding == 0) return;  // taken, or the app loads something else, or has destroyed the view
    if (window && loads(scheme)) {
      if (settings.supportMultipleWindows()) once("WebChromeClient.onCreateWindow is not called yet: a new window's page loads in the view it came from");
      load("window.open", to.getBytes(StandardCharsets.UTF_8), null, null, to, null, true, method.equalsIgnoreCase("GET") ? 0 : decision);  // which answers this one
      return;
    }
    if (main && !redirect && (goes & Mac.GOES_HISTORY) == 0 && method.equalsIgnoreCase("GET") && loads(scheme) && ((goes & Mac.GOES_TEXT) != 0 || !handles(false, true, to).equals(handled))
        && !(to.contains("#") && withoutPlace(to).equals(withoutPlace(pageAt)))) {  // the page's own way to the app's pages, which this WKWebView would not ask it for, or a text's to a file
      load("window.open", to.getBytes(StandardCharsets.UTF_8), null, null, to, null, true, 0);
      return;
    }
    boolean goesOn = loads(scheme) && !closed;
    if (goesOn && fetched(scheme)) openWeb();
    if (goesOn && main) {
      if (redirect && !dev.apksim.HostOs.MAC && Mac.proxy != null) {
        Mac.proxy.leads(new dev.apksim.net.PageProxy.Ask("GET", pageAt != null ? pageAt : "", Mac.mark(of, true), java.util.Map.of(), profileId()), to);
      }
      loading = undrawn = started = true;  // `settle` waits from here on
      coming = to;
      served = web(scheme) || testPage(scheme);
      form = method.equalsIgnoreCase("GET") ? 0 : redirect && form != 0 ? form : decision;
      since = System.nanoTime() - 1_000_000_000L;  // WebKit may have asked the proxy for a connection to it by now
      if (!redirect) {
        comingAs = decision;
        asked = to;
        target = null;
        text = null;
      }
      busy();
    } else if (main && redirect) {  // the load ends with it, and not once more when WebKit says so
      loading = false;
      failed(to, () -> open(to), 0, comingAs == 0 && !opened);
      busy();
    }
    decide(goesOn);
    if (!goesOn) refuse(to, main, method, redirect, gesture);
  }

  public void evaluateJavaScript(String script, ValueCallback<String> callback) {
    if (script == null || destroyed) return;
    evaluated = true;
    if (!settings.getJavaScriptEnabled() || page("evaluateJavascript") == null) {
      if (callback != null) Mac.onMain(() -> callback.onReceiveValue("null"));
      return;
    }
    if (needsWeb(script, coming != null ? coming : pageAt != null ? pageAt : "")) openWeb();
    Mac.evaluate(page, script, callback);
  }

  public void insertVisualStateCallback(long requestId, WebView.VisualStateCallback callback) {
    if (page == null) Mac.onMain(() -> callback.onComplete(requestId));
    else Mac.evaluate(page, "0", r -> callback.onComplete(requestId));
  }

  private static String scheme(String url) {
    int colon = url.indexOf(':');
    return colon < 0 ? "" : url.substring(0, colon).trim().toLowerCase(java.util.Locale.ROOT);
  }

  /** The address with everything a URL may not hold escaped, and a '%' that escapes nothing taken for itself. */
  private static byte[] asciiUrl(String url) {
    byte[] in = url.getBytes(StandardCharsets.UTF_8);
    java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream(in.length + in.length / 4);
    boolean fragment = false;
    for (int i = 0; i < in.length; i++) {
      int c = in[i] & 0xff;
      boolean escape = c == '%' && !(i + 2 < in.length && Character.digit(in[i + 1], 16) >= 0 && Character.digit(in[i + 2], 16) >= 0);
      if (escape || c <= ' ' || c >= 0x7f || "\"<>\\^`{|}[]".indexOf(c) >= 0 || c == '#' && fragment) {
        out.write('%');
        out.write("0123456789ABCDEF".charAt(c >> 4));
        out.write("0123456789ABCDEF".charAt(c & 15));
      } else {
        out.write(c);
        fragment |= c == '#';
      }
    }
    return out.toByteArray();
  }

  /** prefers-color-scheme: dark for an app that targets Android 13 or later and shows this view in a dark theme. */
  private boolean dark() {
    TypedValue light = new TypedValue();
    return webView.getContext().getApplicationInfo().targetSdkVersion >= 33
        && webView.getContext().getTheme().resolveAttribute(android.R.attr.isLightTheme, light, true) && light.data == 0;
  }

  // ---------------------------------------------------------------- what fails

  private record Request(Uri url, boolean main, String method, boolean redirect, boolean gesture, Map<String, String> headers) implements WebResourceRequest {
    Request(Uri url, boolean main, String method, boolean redirect, boolean gesture) {
      this(url, main, method, redirect, gesture, new HashMap<>());
    }

    @Override public Uri getUrl() { return url; }
    @Override public boolean isForMainFrame() { return main; }
    @Override public boolean isRedirect() { return redirect; }
    @Override public boolean hasGesture() { return gesture; }
    @Override public String getMethod() { return method; }
    @Override public Map<String, String> getRequestHeaders() { return headers; }
  }

  private static final class Failure extends WebResourceError {
    private final int code;
    private final String description;

    Failure(int code, String description) {
      this.code = code;
      this.description = description;
    }

    // Robolectric's instrumented class has this, which javac does not see.
    public Object $$robo$getData() {
      return RoboData.of(this);
    }

    @Override public int getErrorCode() { return code; }
    @Override public CharSequence getDescription() { return description; }
  }

  void failedPart(String url, String method, PageErrors e) {
    if (client != null) client.onReceivedError(webView, new Request(Uri.parse(url), false, method, false, false), new Failure(e.code(), e.text()));
  }

  void iconRefused(String url, int status, String reason, String type, Map<String, String> headers) {
    if (client != null) client.onReceivedHttpError(webView, new Request(Uri.parse(url), false, "GET", false, false),
        new WebResourceResponse(true, type, null, status, reason, headers, null));
  }

  void icon(Bitmap b) {
    icon = b;
    if (chrome != null) chrome.onReceivedIcon(webView, b);
  }

  /** An address pages do not have: the error a device gives offline, or for a scheme it does not know. */
  private void refuse(String to, boolean main, String method, boolean redirect, boolean gesture) {
    int code = WebViewClient.ERROR_HOST_LOOKUP;
    String text = "net::ERR_INTERNET_DISCONNECTED";
    switch (scheme(to)) {
      case "http", "https" -> {
        if (!internet()) once("the app has no INTERNET permission, so its pages have no network");
      }
      case "file", "content" -> {
        code = WebViewClient.ERROR_UNKNOWN;
        text = "net::ERR_UNSAFE_REDIRECT";
      }
      default -> {
        code = WebViewClient.ERROR_UNSUPPORTED_SCHEME;
        text = "net::ERR_UNKNOWN_URL_SCHEME";
      }
    }
    fail(to, code, text, main, method, redirect, gesture);
  }

  private void fail(String to, int code, String text, boolean main, String method, boolean redirect, boolean gesture) {
    Request r = new Request(Uri.parse(to), main, method, redirect, gesture);
    // A second refusal can replace the pending error before this runs, or from one of the callbacks below.
    int load = main && errorOf == loads ? loads : -1;
    Mac.onMain(() -> {
      if (client != null && main) client.onPageStarted(webView, to, icon);
      if (client != null) client.onReceivedError(webView, r, new Failure(code, text));
      if (main) finished(to);
      if (load != -1 && load == loads && errorOf == load && !destroyed) errorPage(to);
    });
  }

  /** WebView's own page for the load that failed takes its place, after onPageFinished as on a device. */
  private void errorPage(String of) {
    errorOf = -1;
    int load = loads;
    if (client != null) client.doUpdateVisitedHistory(webView, of, errorAgain);
    if (load != loads || destroyed) return;
    String name = ErrorPage.title();
    title = history.current().title = name;
    titleHeard = name;
    if (!name.equals(errorOver) && chrome != null) chrome.onReceivedTitle(webView, title);
    if (load == loads && !destroyed && client != null) client.onPageCommitVisible(webView, of);
  }

  /** An app may take onPageFinished for the end only with the progress at 100. */
  private void finished(String of) {
    unfinished = false;
    ended(of);
  }

  private void ended(String of) {
    progress(100);
    if (client != null) client.onPageFinished(webView, of);
  }

  // ---------------------------------------------------------------- what WebKit reported, on the app's main thread

  void event(int type, long[] n, String[] s) {
    boolean arrives = arriving != null && arriving.id() == n[1];
    if (page == null || !arrives && page.id() != n[1]) return;
    if (instead != null) switch (type) {
      case Mac.EV_COMMITTED, Mac.EV_STARTED, Mac.EV_FINISHED, Mac.EV_STOPPED, Mac.EV_ERROR -> {
        if (type == Mac.EV_COMMITTED && n[2] == 0) instead = null;  // the page went there itself
        else if ((type != Mac.EV_STARTED || n[2] == 0) && s[0].equals("about:blank")) s[0] = instead;
      }
      default -> {}
    }
    if (type == Mac.EV_ERROR && file != null) {  // the app hears of it once the page is back in its place
      Runnable then = file;
      file = null;
      event(type, n, s);
      then.run();
      return;
    }
    if (arrives) {
      switch (type) {
        case Mac.EV_COMMITTED -> {
          if (!started) return;  // the app has asked it for another since
          arrive();
        }
        case Mac.EV_SIZE, Mac.EV_SAME, Mac.EV_PAGE, Mac.EV_FINISHED, Mac.EV_PLACE -> {
          return;  // of the empty page it begins with
        }
        default -> {}
      }
    } else if (arriving != null) {
      switch (type) {
        case Mac.EV_STATE, Mac.EV_STARTED, Mac.EV_COMMITTED, Mac.EV_FINISHED, Mac.EV_ERROR, Mac.EV_STOPPED -> {
          return;  // the app waits for the other
        }
        default -> {}
      }
    }
    switch (type) {
      case Mac.EV_STATE -> {
        progress((int) n[2]);
        // Until a load commits it is the title of the page that was there.
        if ((committed || loads == 0) && !s[0].isEmpty()) title(s[0]);
      }
      case Mac.EV_STARTED -> {  // the app hears of it once the page is there, or has failed
        if (n[2] == 0 && n[3] != loads) return;  // another load since
        if (n[2] > 0 && n[2] < comingAs) return;  // already allowed a later link: this one's error must leave it loading
        boolean first = !started;
        loading = undrawn = started = true;
        coming = s[0];
        comingAs = n[2];
        if (n[2] == 0 && first) {  // not where a redirect led it (webview.m, `leaves:`)
          asked = s[0];
          if (sent != null) headers.put(asked, sent);
          else if (asks) headers.remove(asked);
        }
        busy();
      }
      case Mac.EV_COMMITTED -> {
        input.reset();
        field.reset();
        tree.reset();
        view.super_scrollTo(0, 0);
        if (!started) return;  // the app has asked for another since, and hears of that one
        coming = null;
        bridge.committed();
        messages.committed();
        if (n[2] == 0) dataUrl = null;  // the page went there itself
        boolean server = fetched(scheme(s[0])) && dataUrl == null;
        reloaded = n[2] != 0 && (server && asked.equals(pageUrl) && (target == null ? form == 0 : target == history.current())
            || target != null && target == history.current() && (dataUrl != null || scheme(s[0]).equals("data")));
        url = pageUrl = dataUrl == null ? s[0] : dataUrl;
        pageDataUrl = dataUrl;
        pageForm = form;
        pageAt = s[0];
        gone = null;
        titleSent = false;
        title = "";
        pageAgain = again;
        arrived(n[2] != 0, n[4], url, dataUrl == null ? null : text, form);
        committed = unfinished = true;
        icons.left();
        boolean reload = reloaded;  // the app may load another from within these
        if (client != null) client.onPageStarted(webView, s[0], icon);
        if (client != null) client.doUpdateVisitedHistory(webView, s[0], reload);  // a text's base, though getUrl() is its history URL
        if (client != null) client.onPageCommitVisible(webView, s[0]);
      }
      case Mac.EV_FINISHED -> {
        if (web(scheme(s[0]))) Mac.saveCookies(profile);
        if (started && coming == null) loading = stopping = false;  // else the page is on its way elsewhere by now
        size((int) n[2], (int) n[3]);
        if (unfinished) {  // or the app has heard an error in its place (`refuse`)
          progress(100);
          if (committed && !s[1].isEmpty()) title(s[1]);
          else if (committed) untitled();
          int load = loads;
          finished(s[0]);
          if (page != null && load == loads && Mac.wanted()) icons.finished(page, settings);  // where the web is closed no icon opens it
        }
        busy();
      }
      case Mac.EV_STOPPED -> {
        if (n[2] != loads) return;  // another load since
        boolean ends = stopping && (coming != null || unfinished);
        loading = stopping = false;  // first: the app may load another from within onPageFinished
        if (ends) endsWithout(s[0], true);
        busy();
      }
      case Mac.EV_PLACE -> {
        if (n[2] < 0) {  // the page's own doing, a web page's
          if (pageUrl == null || gone != null) return;
          boolean moved = moved(false, n[4], s[0]) || !s[0].equals(pageUrl);  // WebKit tells of a #place twice
          pageUrl = pageAt = s[0];
          if (committed || target != null) url = s[0];  // else getUrl() is the address of the app's load, on its way
          if (moved && client != null) client.doUpdateVisitedHistory(webView, s[0], false);
          if (n[3] == 0 && client != null) client.onPageFinished(webView, s[0]);  // a link to a #place, not pushState
          if (committed) untitled();
          return;
        }
        if (n[2] != loads) return;  // another load since
        coming = null;
        loading = stopping = false;
        started = committed = true;
        // Back over a pushState() ends without onPageFinished, over a #place with it. An error page had this one's place: it comes again.
        boolean anew = gone != null, ends = anew || n[3] == 0 || !s[0].equals(pageUrl) && withoutPlace(s[0]).equals(withoutPlace(pageUrl));
        String previousTitle = title;
        moved(true, n[4], s[0]);
        gone = null;
        pageAgain = again;
        url = pageUrl = pageAt = s[0];
        dataUrl = pageDataUrl = null;
        if (anew && client != null) client.onPageStarted(webView, s[0], icon);
        if (client != null) client.doUpdateVisitedHistory(webView, s[0], false);
        // WebKit kept this document behind the error page and will not announce its title again.
        if (anew && n[2] == loads && !destroyed && chrome != null && !title.equals(previousTitle)) {
          titleHeard = getTitle();
          chrome.onReceivedTitle(webView, titleHeard);
        }
        if (ends) finished(s[0]);
        else if (!unfinished) progress(100);
        busy();
      }
      case Mac.EV_SIZE -> size((int) n[2], (int) n[3]);
      case Mac.EV_ERROR -> {
        boolean before = n[4] != 0;  // the page was there
        if (before ? left(n[3]) : coming != null) {  // it gave way to where the page went next: what Java waits for is that
          if (started && before) ended(s[0]);
          else if (started && unfinished) finished(s[0]);
          return;
        }
        // Cancelled by the page: window.stop(), or gone elsewhere. Or a redirect the app has taken (WebKit's 102).
        if (s[1].equals("NSURLErrorDomain") && n[2] == -999 || s[1].equals("WebKitErrorDomain") && n[2] == 102) {
          if (!loading || !started) return;
          endsWithout(s[0], true);  // the picture of what it has comes next (webview.m)
        } else if (s[1].equals("apksim.download")) {
          endsWithout(s[0], false);
        } else if (!before) {  // it broke off: what there is of the page stays
          loading = false;
          if (unfinished) finished(s[0]);
        } else {
          loading = undrawn = false;
          if (coming != null) failed(s[0], form != 0 ? sendsAgain(s[0], form) : () -> open(s[0]), form, comingAs == 0 && !opened);
          PageErrors e = PageErrors.of(s[1], n[2], s[0], since);
          fail(s[0], e.code(), e.text(), true, form != 0 ? "POST" : "GET", false, false);
        }
        busy();
      }
      case Mac.EV_POLICY -> policy(n[1], n[2], (int) n[3], s[0], s[1], s[2]);
      case Mac.EV_BLOCKED -> {
        String scheme = scheme(s[0]);
        boolean socket = scheme.equals("ws") || scheme.equals("wss");  // whose failure is the page's alone to hear, as on a device
        if ((socket || web(scheme)) && !Mac.opened() && reaches()) {  // nothing had said that the page would need it: it is there from now on
          once("a page asked for " + s[0] + " before it had a network, and nothing in its text had said that it would: that request failed, the next ones do not for this reason");
          openWeb();
        }
        if (!socket) refuse(s[0], false, "GET", false, false);
      }
      case Mac.EV_RESOURCE -> {
        if (n[2] == 0) {
          if (PageFiles.unasked(s[0])) return;
          boolean asks = asks();
          if (asks && Mac.marks() && PageRequests.asked(scheme(s[0]), s[0])) return;  // `intercept` says it, once the app has left it
          if (asks && web(scheme(s[0]))) KnownGaps.used("webview-network", "WebViewClient.shouldInterceptRequest");
          if (client != null) client.onLoadResource(webView, s[0]);
        } else if (!settings.getAllowUniversalAccessFromFileURLs()) {
          once("a script of a page from a file has read " + s[0] + ", which does not allow it (no Access-Control-Allow-Origin): a device refuses that without setAllowUniversalAccessFromFileURLs(true)");
        }
      }
      case Mac.EV_FAILED_PART -> {
        if (client == null || !fetched(scheme(s[0]))) return;
        PageErrors e = PageErrors.of(s[2], n[2], s[0], since);
        failedPart(s[0], s[1], e);
      }
      case Mac.EV_HTTP_ERROR -> {
        if (client == null) return;
        Map<String, String> headers = new HashMap<>();
        for (int i = 4; i + 1 < s.length; i += 2) headers.put(s[i], s[i + 1]);
        client.onReceivedHttpError(webView, new Request(Uri.parse(s[0]), n[3] != 0, n[3] != 0 && form != 0 ? "POST" : s[1], false, false),
            new WebResourceResponse(true, s[2], s[3], (int) n[2], reason((int) n[2]), headers, null));  // the public one throws for a status like 999
      }
      case Mac.EV_DOWNLOAD -> {
        if (web(scheme(s[0]))) Mac.saveCookies(profile);
        if (n[3] == 0) downloads(s[0], s[1], s[2], n[2]);
        else file = () -> downloads(s[0], s[1], s[2], n[2]);
      }
      case Mac.EV_INPUT -> {
        if (n[3] > 0) inputDone = n[3];  // the last there was: a picture taken since shows what came of it
        Sent sent = answers.remove(n[2]);
        if (sent != null) sent.then().accept(s[0]);
        if (answers.isEmpty()) field.settled();
        busy();
      }
      case Mac.EV_SAME -> {
        inputDrawn = n[2];
        busy();
      }
      case Mac.EV_PAGE -> {
        JSONObject m = json(s[0]);
        switch (m.optString("k")) {
          case "field" -> field.report(m, answers.isEmpty());
          case "scroll" -> input.scrolled(m);
          case "tree" -> tree.changed();
          case "select" -> SelectDialog.show(webView.getContext(), m, i -> watch("window.apksimChoose?apksimChoose(" + i + "):''", r -> {}));
          default -> {}
        }
      }
      case Mac.EV_COPIED -> webView.getContext().getSystemService(android.content.ClipboardManager.class)
          .setPrimaryClip(android.content.ClipData.newPlainText(null, s[0]));
      case Mac.EV_TAKE_FOCUS -> moveFocus(n[2] != 0 ? View.FOCUS_LEFT : View.FOCUS_RIGHT, n[2] != 0 ? View.FOCUS_UP : View.FOCUS_DOWN);
      case Mac.EV_DIALOG -> {
        if (n[2] == 0) KnownGaps.used("webview-dialogs", s[0] + " in a page");
        else if (!arrives && (gone != null || loading && !started && !within)) page.answerBridge(n[2], null);  // of the page behind an error page, or of one the app's load is about to replace, and which holds it up
        else dialog(arrives ? arriving : page, n[2], s[0], s[2], s[3], s.length > 4 && !s[4].isEmpty() ? s[1] : dialogAddress(s[1]));
      }
      case Mac.EV_CRASHED -> {
        System.err.println("[apksim] webview: " + (n[2] != 0 ? "no page can be shown: " + s[0] : "the page's process ended"));
        String was = url;
        Mac.answerAll(page.id());
        end();
        fail(was == null ? "about:blank" : was, WebViewClient.ERROR_UNKNOWN, "net::ERR_FAILED", true, "GET", false, false);
      }
      default -> {}
    }
  }

  /** WebKit does not give the server's words. Android's for a server that has none (HTTP/2) are the last. */
  static String reason(int status) {
    return switch (status) {
      case 400 -> "Bad Request";
      case 401 -> "Unauthorized";
      case 403 -> "Forbidden";
      case 404 -> "Not Found";
      case 405 -> "Method Not Allowed";
      case 429 -> "Too Many Requests";
      case 500 -> "Internal Server Error";
      case 502 -> "Bad Gateway";
      case 503 -> "Service Unavailable";
      case 504 -> "Gateway Timeout";
      default -> "UNKNOWN REASON";
    };
  }

  /** Whether a load WebKit speaks of is one the page has since left for another. */
  private boolean left(long as) {
    return as >= 0 && comingAs >= 0 && as != comingAs;
  }

  /** A load has ended before its page: the one before is still there. Which address ended; `there` is the page's. */
  private String stopped(String there) {
    dropArriving();
    if (coming == null) return there;
    String of = coming;
    coming = null;
    target = null;
    url = pageUrl;
    dataUrl = pageDataUrl;
    committed = pageUrl != null && gone == null;
    if (gone != null) again = gone;
    else if (pageAgain != null) again = pageAgain;  // else no page has come: that load again
    return of;
  }

  /**
   * The same, which the app hears of or not (`say`). It ends the page there is too, if that was still loading: WebKit gave the rest
   * of it up for the load, without a word.
   */
  private void endsWithout(String there, boolean say) {
    loading = false;
    boolean its = coming != null && unfinished;
    String of = stopped(there);
    if (say) finished(of);
    if (its) finished(pageAt);
  }

  /** A load that has failed has the page's place, its error page's on a device. `anew` loads it again; `app`: it was the app's, not a link. */
  private void failed(String of, Runnable anew, long form, boolean app) {
    dropArriving();
    PageHistory.Entry now = history.current();
    // As on a phone: loadUrl() of the address it is at is a reload too, but only reload(), back and forward keep the entry's title.
    errorAgain = now != null && (target == null ? app && now.text == null && of.equals(now.url) : target == now);
    errorOver = target == null || pageUrl == null ? null : title;  // without a page yet the title is a restored list's, which the app has not heard
    errorOf = loads;
    PageHistory.Entry e = history.failed(target, of);
    e.form = form;
    target = null;
    again = gone = anew;
    coming = null;
    committed = false;
    url = pageUrl = of;
    dataUrl = pageDataUrl = null;
    title = e.title;
  }

  private void progress(int p) {
    if (p == progress || p <= 0) return;
    progress = p;
    if (chrome != null) chrome.onProgressChanged(webView, p);
  }

  private void title(String t) {
    if (titleSent && t.equals(documentTitle)) return;
    title = documentTitle = t;
    boolean known = !titleSent && reloaded && t.equals(titleHeard);
    titleSent = true;
    if (coming == null && history.current() != null) history.current().title = t;
    titleHeard = t;
    if (chrome != null && !known) chrome.onReceivedTitle(webView, t);
  }

  /** A page without a title has its address for one (getTitle), which the app hears of if it is not what it heard last. */
  private void untitled() {
    String name = getTitle();
    if (titleSent || name == null || name.equals(titleHeard)) return;
    titleHeard = name;
    if (chrome != null) chrome.onReceivedTitle(webView, name);
  }

  private void size(int w, int h) {
    if (w == contentWidth && h == contentHeight) return;
    contentWidth = w;
    contentHeight = h;
    webView.requestLayout();  // a view as high as its content
  }

  // ---------------------------------------------------------------- the picture

  /**
   * A new picture's pixels, on the event thread: into the bitmap that is not on screen, shown from the main thread. The
   * next one may come after `done`: once this one is on screen, or it would be copied over it.
   */
  void picture(long id, int w, int h, long input, ByteBuffer pixels, Runnable done) {
    Bitmap target;
    synchronized (this) {
      if (destroyed) return;
      if (back == null || back.getWidth() != w || back.getHeight() != h) {
        if (back != null) back.recycle();
        back = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
      }
      target = back;
      target.copyPixelsFromBuffer(pixels);
      pictures++;
    }
    Mac.onMain(() -> {
      if (page == null || page.id() != id) return;
      synchronized (this) {
        back = front;
        front = target;
      }
      done.run();
      if (!loading) undrawn = false;
      inputDrawn = Math.max(inputDrawn, input);
      webView.invalidate();
      busy();
    });
  }

  /**
   * On the event thread, a second after the last picture: a page that is still needs one bitmap (6 MB for a phone's screen).
   * Not a delayed message of the app's, which `settle` would wait for after each touch.
   */
  void still() {
    int now;
    synchronized (this) {
      now = pictures;
    }
    Mac.onMain(() -> {
      synchronized (this) {
        if (pictures != now || back == null) return;
        back.recycle();
        back = null;
      }
    });
  }

  public void onDraw(Canvas canvas) {
    input.follow();
    int x = webView.getScrollX(), y = webView.getScrollY();
    canvas.save();
    canvas.clipRect(x, y, x + webView.getWidth(), y + webView.getHeight());
    canvas.drawColor(background);
    Bitmap b;
    synchronized (this) {
      b = front;
    }
    if (b != null) canvas.drawBitmap(b, x, y, null);
    canvas.restore();
  }

  public void setBackgroundColor(int color) {
    background = color;
    if (page != null) page.transparent(Color.alpha(color) < 255);
    if (arriving != null) arriving.transparent(Color.alpha(color) < 255);
    webView.invalidate();
  }

  /** A picture's largest side, and its largest size: HWUI draws no bitmap of more than 100 MB, and one side of a texture ends here. */
  private static final int MAX_SIDE = 16384, MAX_PIXELS = 16 << 20;

  /** How much of a view of that size has a picture, from its top. */
  private static int drawnHeight(int w, int h) {
    int most = Math.min(MAX_SIDE, MAX_PIXELS / Math.clamp(w, 1, MAX_SIDE));
    if (h > most && !saidTooLong) {
      saidTooLong = true;
      System.err.println("[apksim] webview: a WebView " + h + " pixels high is drawn down to " + most + " only");
    }
    return Math.min(h, most);
  }

  /** Whether the page decides the view's size: as Chromium asks (wrap_content), or because the parent gave no bound. */
  private void readOpen() {
    ViewGroup.LayoutParams lp = webView.getLayoutParams();
    openHeight = unboundedHeight || lp != null && lp.height == ViewGroup.LayoutParams.WRAP_CONTENT;
    openWidth = unboundedWidth ? webView.getResources().getDisplayMetrics().widthPixels : 0;
  }

  private boolean enoughRoom(int h) {
    return unboundedHeight || h >= (int) Math.ceil(contentHeight * density);
  }

  private void viewport(int w, int h) {
    if (page == null) return;
    readOpen();
    room = enoughRoom(h);
    undrawn = true;
    for (BrowserProvider.Page p : arriving == null ? new BrowserProvider.Page[] {page} : new BrowserProvider.Page[] {page, arriving}) {
      p.room(room);
      p.resize(Math.min(w, MAX_SIDE), drawnHeight(w, h), openWidth, openHeight, density);
    }
    updateShown();
    busy();
  }

  public void onSizeChanged(int w, int h, int oldWidth, int oldHeight) {
    viewport(w, h);
  }

  /**
   * Each layout: a view of the same size may now have it from the page, or no longer. Not in onMeasure: a LinearLayout
   * may have changed the view's layout params for the time of it.
   */
  public boolean setFrame(int left, int top, int right, int bottom) {
    boolean changed = view.super_setFrame(left, top, right, bottom);
    boolean wasHeight = openHeight;
    int wasWidth = openWidth;
    readOpen();
    // Now, as a page that grew is higher than its view until this layout, also where there is room for it.
    if (wasHeight != openHeight || wasWidth != openWidth || openHeight && room != enoughRoom(bottom - top)) viewport(right - left, bottom - top);
    return changed;
  }

  public void onAttachedToWindow() {
    attached = wasAttached = true;
    unboundedWidth = unboundedHeight = false;  // another parent, perhaps
    updateShown();
    updateFocus();
  }

  public void onDetachedFromWindow() {
    attached = false;
    updateShown();
    updateFocus();
  }

  public void onWindowVisibilityChanged(int visibility) {
    updateShown();
  }

  public void onVisibilityChanged(View changed, int visibility) {
    updateShown();
  }

  public void onPause() {
    paused = true;
    updateShown();
  }

  public void onResume() {
    paused = false;
    updateShown();
  }

  public boolean isPaused() {
    return paused;
  }

  /** As Chromium's layout sizer: the given size, but the page's own where the parent leaves it open. */
  public void onMeasure(int widthSpec, int heightSpec) {
    int widthMode = View.MeasureSpec.getMode(widthSpec), heightMode = View.MeasureSpec.getMode(heightSpec);
    int width = View.MeasureSpec.getSize(widthSpec), height = View.MeasureSpec.getSize(heightSpec);
    int pageWidth = (int) Math.ceil(contentWidth * density), pageHeight = (int) Math.ceil(contentHeight * density);
    // Kept while attached: a ScrollView with fillViewport measures twice, the second time with a bound.
    unboundedWidth |= widthMode == View.MeasureSpec.UNSPECIFIED;
    unboundedHeight |= heightMode == View.MeasureSpec.UNSPECIFIED;
    if (heightMode == View.MeasureSpec.UNSPECIFIED || heightMode == View.MeasureSpec.AT_MOST && pageHeight < height) height = pageHeight;
    if (widthMode == View.MeasureSpec.UNSPECIFIED) width = pageWidth;
    if (height < pageHeight) height |= View.MEASURED_STATE_TOO_SMALL;
    if (width < pageWidth) width |= View.MEASURED_STATE_TOO_SMALL;
    view.setMeasuredDimension(width, height);
  }

  // ---------------------------------------------------------------- alert, confirm, prompt

  private BrowserProvider.Page dialogOf;
  private long looking;  // the page whose tree is on its way, 0: none
  private long dialog;  // the one that is open, 0: none. Its page's scripts wait, and with them everything asked of the page

  /** The app loads something else, for which WebKit would wait until the dialog is answered. Chromium cancels it too. */
  private void dismiss() {
    if (dialog == 0) return;
    long call = dialog;
    dialog = 0;
    if (looking == dialogOf.id()) Mac.telling(looking, true);
    dialogOf.answerBridge(call, null);
  }

  private void answered(BrowserProvider.Page of, long call, String type, JsResult r) {
    if (dialog == call) {
      dialog = 0;
      if (looking == dialogOf.id()) Mac.telling(looking, true);
      if (!answers.isEmpty()) sentAt = System.nanoTime();  // the input that raised it goes on now
    }
    of.answerBridge(call, !r.getResult() ? null : type.equals("prompt") ? java.util.Objects.requireNonNullElse(((JsPromptResult) r).getStringResult(), "") : "");
    busy();
  }

  /** The page's: of a text the app gave a base address, that one, and not the one it gave for the history. */
  private String dialogAddress(String said) {
    // popstate runs before EV_PLACE on a Mac, where WebKit says the document's own. WebKitGTK says where the view is going, but tells of a move first.
    if (dev.apksim.HostOs.MAC && pageDataUrl == null && fetched(scheme(said))) return said;
    if (pageUrl == null) return "about:blank";
    return pageDataUrl != null && pageAt != null && !scheme(pageAt).equals("data") ? pageAt : pageUrl;
  }

  /** As WebContentsClientAdapter: the app's WebChromeClient first, then the framework's own dialog; without either it is cancelled. */
  private void dialog(BrowserProvider.Page of, long call, String type, String message, String text, String at) {
    dialog = call;
    dialogOf = of;
    Mac.telling(of.id(), false);  // it does not before the answer
    busy();
    JsPromptResult result = new JsPromptResult(r -> {
      if (Looper.myLooper() == Looper.getMainLooper()) answered(of, call, type, r);
      else Mac.onMain(() -> answered(of, call, type, r));
    });
    if (chrome == null) {
      result.cancel();
      return;
    }
    boolean taken = switch (type) {
      case "alert" -> chrome.onJsAlert(webView, at, message, result);
      case "confirm" -> chrome.onJsConfirm(webView, at, message, result);
      default -> chrome.onJsPrompt(webView, at, message, text, result);
    };
    if (taken) return;
    int kind = switch (type) {
      case "alert" -> JsDialogHelper.ALERT;
      case "confirm" -> JsDialogHelper.CONFIRM;
      default -> JsDialogHelper.PROMPT;
    };
    android.content.Context activity = webView.getContext();
    while (!(activity instanceof android.app.Activity) && activity instanceof android.content.ContextWrapper w) activity = w.getBaseContext();
    try {
      if (activity instanceof android.app.Activity) {
        new JsDialogHelper(result, kind, text, message, at).showDialog(activity);
        return;
      }
    } catch (android.view.WindowManager.BadTokenException e) {
      // it is cancelled, as without an activity
    }
    result.cancel();
  }

  // ---------------------------------------------------------------- input, on its way to the page

  static final int INSERT = 0, COMPOSE = 1, KEEP = 2;  // webview.m, nativeText

  /** What was sent and has not been answered, in order: webview.m does one after the other. */
  private final Map<Long, Sent> answers = new java.util.LinkedHashMap<>();

  private record Sent(long at, java.util.function.Consumer<String> then) {}

  private long inputDone;    // webview.m's count of the times all input had arrived, and the one the last picture shows
  private long inputDrawn;
  private long sentAt;
  /** A page whose script never ends takes no input, on a device either: `settle` does not wait for that one for good. */
  private static final long LOST_NANOS = 5_000_000_000L;
  private final Runnable lost = this::busy;

  boolean there() {
    return page != null;
  }

  boolean of(View v) {
    return webView == v;
  }

  /** For how long the page has owed an answer to something sent to it, in nanoseconds; 0: it owes none. */
  long owes() {
    return answers.isEmpty() ? 0 : System.nanoTime() - answers.values().iterator().next().at();
  }

  /** When the page was last sent an input (System.nanoTime). */
  long sentAt() {
    return sentAt;
  }

  /** `unknown`: the answer while the page has not answered all input, or cannot tell. */
  boolean passwordFocused(boolean unknown) {
    return answers.isEmpty() ? field.password(unknown) : unknown;
  }

  private long sent(java.util.function.Consumer<String> then) {
    long token = Mac.next();
    sentAt = System.nanoTime();
    answers.put(token, new Sent(sentAt, then));
    busy();
    return token;
  }

  private static JSONObject json(String s) {
    try {
      return s.isEmpty() ? new JSONObject() : new JSONObject(s);
    } catch (org.json.JSONException e) {
      return new JSONObject();
    }
  }

  /** Runs a script beside the page's own. `then` gets the object it answers as JSON: an empty one if it fails. */
  void call(String script, boolean touch, java.util.function.Consumer<JSONObject> then) {
    if (page != null) page.call(sent(r -> then.accept(json(r))), script, false, touch);
  }

  void callText(String script, java.util.function.Consumer<String> then) {
    if (page != null) page.call(sent(then), script, false, false);
  }

  /** In the world of PageScripts.WATCH. */
  void watch(String script, java.util.function.Consumer<String> then) {
    if (page != null) page.call(sent(then), script, true, false);
  }

  /** In that world, with user activation only for an accessibility click. */
  void act(String script, boolean click) {
    if (page != null) page.call(sent(r -> {}), script, true, click);
  }

  /** In that world, and no input: nothing waits for it. */
  void look(String script, ValueCallback<String> then) {
    if (page == null) return;
    long id = page.id();
    looking = id;
    Mac.telling(id, dialog == 0);
    Mac.evaluate(page, script, true, r -> {
      if (looking == id) looking = 0;
      Mac.telling(id, false);
      then.onReceiveValue(r);
    });
  }

  boolean treeAwaited() {
    return page != null && shown && dialog == 0 && tree.awaited();
  }

  /** What the page shows; without one, the view has its own node alone. */
  public android.view.accessibility.AccessibilityNodeProvider getAccessibilityNodeProvider() {
    return page == null ? null : tree;
  }

  /** The end of a touch that may be a tap: a click there unless the page took the touch. */
  void tap(String script, float x, float y, java.util.function.Consumer<JSONObject> then) {
    if (page != null) page.tap(sent(r -> then.accept(json(r))), script, x, y);
  }

  void text(int what, String text, int start, int length) {
    if (page != null) page.text(sent(r -> {}), what, text, start, length);
  }

  /** One of WebKit's editing commands. `clip`: what a paste finds. */
  void command(String name, String clip) {
    if (page != null) page.command(sent(r -> {}), name, clip);
  }

  void key(boolean down, int code, String types, int modifiers, boolean repeat, String command, String clip, KeyEvent e) {
    if (page != null) page.key(sent(r -> {
      if (r.equals("unhandled")) unhandled(e);
    }), down, code, types, modifiers, repeat, command, clip);
  }

  /** A key the page had no use for (AwWebContentsDelegateAdapter.handleKeyboardEvent). */
  void unhandled(KeyEvent e) {
    if (e.getAction() == KeyEvent.ACTION_DOWN) {
      int k = e.getKeyCode(), to = k == KeyEvent.KEYCODE_DPAD_DOWN ? View.FOCUS_DOWN : k == KeyEvent.KEYCODE_DPAD_UP ? View.FOCUS_UP
          : k == KeyEvent.KEYCODE_DPAD_LEFT ? View.FOCUS_LEFT : k == KeyEvent.KEYCODE_DPAD_RIGHT ? View.FOCUS_RIGHT : 0;
      if (to != 0 && moveFocus(to)) return;
    }
    getWebViewClient().onUnhandledKeyEvent(webView, e);
  }

  private boolean moveFocus(int... directions) {
    for (int d : directions) {
      View next = webView.focusSearch(d);
      if (next != null && next != webView && next.requestFocus(d)) return true;
    }
    return false;
  }

  public boolean onTouchEvent(MotionEvent e) {
    if (page != null) input.touch(e);
    return true;  // a WebView takes its touches: what is under it does not get them on a device either
  }

  public boolean onGenericMotionEvent(MotionEvent e) {
    return page != null && input.generic(e) || view.super_onGenericMotionEvent(e);
  }

  public boolean dispatchKeyEvent(KeyEvent e) {
    if (page == null || PageField.theSystems(e) || client != null && client.shouldOverrideKeyEvent(webView, e)) return view.super_dispatchKeyEvent(e);
    return field.key(e);
  }

  public boolean onCheckIsTextEditor() {
    return field.editable();
  }

  public InputConnection onCreateInputConnection(EditorInfo out) {
    return field.connection(out);
  }

  /** The page has the focus as long as the view has it, in a window that has it. */
  private boolean focused;

  private void updateFocus() {
    boolean now = webView.hasFocus() && webView.hasWindowFocus();
    if (page == null || now == focused) return;
    focused = now;
    page.focus(now);
  }

  public void onFocusChanged(boolean has, int direction, Rect from) {
    updateFocus();
  }

  public void onWindowFocusChanged(boolean has) {
    updateFocus();
  }

  // ---------------------------------------------------------------- scrolling

  public void onOverScrolled(int x, int y, boolean clampedX, boolean clampedY) {
    input.overScrolled(x, y);
  }

  public void onScrollChanged(int l, int t, int oldl, int oldt) {
    input.follow();
  }

  public void computeScroll() {
    input.computeScroll();
  }

  public int computeHorizontalScrollRange() {
    return webView.getWidth() + input.maxX();
  }

  public int computeHorizontalScrollOffset() {
    return webView.getScrollX();
  }

  public int computeVerticalScrollRange() {
    return webView.getHeight() + input.maxY();
  }

  public int computeVerticalScrollOffset() {
    return webView.getScrollY();
  }

  public int computeVerticalScrollExtent() {
    return webView.getHeight();
  }

  public void flingScroll(int vx, int vy) {
    input.flingScroll(vx, vy);
  }

  public boolean pageUp(boolean top) {
    return input.page(false, top);
  }

  public boolean pageDown(boolean bottom) {
    return input.page(true, bottom);
  }

  // ---------------------------------------------------------------- what the app reads and sets

  public WebSettings getSettings() {
    return settings;
  }

  public void setWebViewClient(WebViewClient client) {
    if (this.client != client) icons.clear();
    this.client = client;
    if (page != null && asks()) openWeb();  // for the page there is, too
    // One set right after loadUrl is asked as well: nothing of that load has been said yet.
    if (page != null && loading && coming != null && !started && asks && form == 0 && again != null && !handles(false, false, coming).equals(arriving != null ? arrivingHandled : handled)) {
      next = target;
      again.run();
      next = null;
    }
  }

  public WebViewClient getWebViewClient() {
    return client == null ? NO_CLIENT : client;
  }

  public void setWebChromeClient(WebChromeClient client) {
    chrome = client;
  }

  public WebChromeClient getWebChromeClient() {
    return chrome;
  }

  android.content.Context context() {
    return webView.getContext();
  }

  /** For the next page loaded, as on a device. */
  public void addJavascriptInterface(Object object, String name) {
    addNamed(name, object);
  }

  private void addNamed(String name, Object object) {
    if (name != null && object != null) bridge.add(name, object);
  }

  public void removeJavascriptInterface(String name) {
    bridge.remove(name);
  }

  public WebMessagePort[] createWebMessageChannel() {
    return RoboWebMessagePort.createPair();  // as before: ports that reach each other, and no page
  }

  public String getUrl() {
    return url;
  }

  public String getOriginalUrl() {
    return coming != null && target == null || history.current() == null ? url : history.current().original;
  }

  public String getTitle() {
    return url == null ? title.isEmpty() ? null : title : PageHistory.title(title, url);
  }

  public Bitmap getFavicon() {
    return icon;
  }

  public int getProgress() {
    return progress;
  }

  public int getContentHeight() {
    return contentHeight;
  }

  public int getContentWidth() {
    return contentWidth;
  }

  public float getScale() {
    return density;
  }

  public WebView.HitTestResult getHitTestResult() {
    return input.hit();
  }

  // ---------------------------------------------------------------- back and forward

  /** `place`: webview.m's word on WebKit's own list. */
  private PageHistory.Entry arrived(boolean app, long place, String url, PageHistory.Text text, long form) {
    PageHistory.Entry e = history.arrived(app, target, asked, place >> 1, (place & 1) != 0);
    target = null;
    if (text != null || asked == null) e.original = url;
    else if (e.original == null || !asked.equals(e.url)) e.original = asked;  // else it came to this address from there once
    e.url = url;
    e.title = "";
    e.document = ++documents;
    e.text = text;
    e.form = form;
    e.moved = e.failed = false;
    return e;
  }

  /** The same for a move in the page there is, whose title stays. Whether that is another entry now. */
  private boolean moved(boolean app, long place, String to) {
    PageHistory.Entry was = history.current(), e = history.arrived(app, app ? target : null, to, place >> 1, (place & 1) != 0);
    if (app) target = null;
    if (e.url == null) {
      e.title = title;
      e.moved = true;
    } else if (e.failed) {
      e.title = "";  // its error page's: the page is there now
      e.failed = false;
    }
    if (e != was || gone != null) title = e.title;  // an entry keeps its own, whatever the document's is by now
    if (!to.equals(e.url)) e.original = to;
    e.url = to;
    e.document = documents;
    e.text = null;
    e.form = pageForm;
    return e != was;
  }

  private static String withoutPlace(String of) {
    int hash = of == null ? -1 : of.indexOf('#');
    return hash < 0 ? String.valueOf(of) : of.substring(0, hash);
  }

  /** From where the app is going already, as on a device: two goBack() go back two. */
  private PageHistory.Entry entry(int steps) {
    return destroyed ? null : history.from(stopping ? null : target, steps);
  }

  public boolean canGoBack() {
    return canGoBackOrForward(-1);
  }

  public boolean canGoForward() {
    return canGoBackOrForward(1);
  }

  public boolean canGoBackOrForward(int steps) {
    return entry(steps) != null;
  }

  public void goBack() {
    goBackOrForward(-1);
  }

  public void goForward() {
    goBackOrForward(1);
  }

  public void goBackOrForward(int steps) {
    PageHistory.Entry to = entry(steps);
    if (to != null) go(to);
  }

  private void go(PageHistory.Entry to) {
    next = to;
    boolean here = to.item != 0 && gone == null && to.document == documents;  // in the page there
    if (to.form != 0 && !here && to.moved) {
      open(to.url);  // WebKit's item would post
    } else if (to.form != 0 && !here) {
      // Sent again only by a reload() the app allows. A device shows the answer it has kept, and this where it may not keep it.
      ends(to.url, to.form < 0 ? () -> go(to) : sendsAgain(to.url, to.form), to.form);
      fail(to.url, WebViewClient.ERROR_UNKNOWN, "net::ERR_CACHE_MISS", true, "POST", false, false);
    } else if (to.text != null) {
      PageHistory.Text t = to.text;
      load("goBackOrForward", t.data(), t.mime(), t.base(), t.history(), t.history(), t.needsWeb(), 0);
    } else if (to.item != 0 && (here || !headers.containsKey(written(to.url)))) {  // WebKit would go to its item without them
      load("goBackOrForward", asciiUrl(to.url), null, null, to.url, null, fetched(scheme(to.url)), 0, to.item);
    } else {
      open(to.url);
    }
    next = null;
  }

  public void clearCache(boolean includeDiskFiles) {
    icons.clear();
  }

  /** The current page alone stays, but while the app is on its way to another of the list. */
  public void clearHistory() {
    if (destroyed || !stopping && target != null && target != history.current()) return;
    history.clear();
    if (page != null) page.clearHistory();
  }

  public WebBackForwardList copyBackForwardList() {
    return history.copy();
  }

  private static final String STATE = "WEBVIEW_CHROMIUM_STATE";

  /** null: there is no page. */
  public WebBackForwardList saveState(android.os.Bundle out) {
    byte[] state = out == null || destroyed ? null : history.save();
    if (state == null) return null;
    out.putByteArray(STATE, state);
    return history.copy();
  }

  /** The current page is loaded, the others when the app goes to them. */
  public WebBackForwardList restoreState(android.os.Bundle in) {
    byte[] state = in == null || destroyed ? null : in.getByteArray(STATE);
    if (state == null || !history.restore(state)) return null;
    WebBackForwardList list = history.copy();
    url = history.current().url;
    title = history.current().title;
    go(history.current());
    return list;
  }
}
