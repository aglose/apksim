package dev.apksim.webview;

import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.view.View;
import android.webkit.ValueCallback;
import dev.apksim.Host;
import dev.apksim.HostOs;
import dev.apksim.ShadowSimCookieManager;
import dev.apksim.ShadowSimCookieManager.Cookie;
import dev.apksim.net.PageProxy;
import java.lang.ref.WeakReference;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;

/**
 * libwebview (native/webview.m): the WKWebViews, on the AppKit main thread. Calls here only queue work for that thread
 * and return; what WebKit reports comes back through {@link #nativeNextEvent}, read by one thread (apksim-webview) that
 * hands each event to where Android runs it: the app's main thread for the clients and evaluateJavascript's answers, a
 * bridge thread for @JavascriptInterface methods. Loaded with an app's first page.
 */
public final class Mac {
  private Mac() {}

  /** The version of the WebView package an app finds (InstallState), and pages in the user agent. */
  public static final String CHROMIUM = "130.0.6723.102";

  static final int EV_STATE = BrowserProvider.EV_STATE, EV_STARTED = BrowserProvider.EV_STARTED,
      EV_COMMITTED = BrowserProvider.EV_COMMITTED, EV_FINISHED = BrowserProvider.EV_FINISHED,
      EV_ERROR = BrowserProvider.EV_ERROR, EV_POLICY = BrowserProvider.EV_POLICY,
      EV_BRIDGE = BrowserProvider.EV_BRIDGE, EV_EVAL = BrowserProvider.EV_EVAL,
      EV_FRAME = BrowserProvider.EV_FRAME, EV_SIZE = BrowserProvider.EV_SIZE,
      EV_DIALOG = BrowserProvider.EV_DIALOG, EV_CRASHED = BrowserProvider.EV_CRASHED,
      EV_BLOCKED = BrowserProvider.EV_BLOCKED, EV_STOPPED = BrowserProvider.EV_STOPPED,
      EV_INPUT = BrowserProvider.EV_INPUT, EV_PAGE = BrowserProvider.EV_PAGE,
      EV_COPIED = BrowserProvider.EV_COPIED, EV_SAME = BrowserProvider.EV_SAME,
      EV_TAKE_FOCUS = BrowserProvider.EV_TAKE_FOCUS, EV_STILL = BrowserProvider.EV_STILL,
      EV_PLACE = BrowserProvider.EV_PLACE, EV_RESOURCE = BrowserProvider.EV_RESOURCE,
      EV_HTTP_ERROR = BrowserProvider.EV_HTTP_ERROR, EV_FAILED_PART = BrowserProvider.EV_FAILED_PART,
      EV_DOWNLOAD = BrowserProvider.EV_DOWNLOAD, EV_TASK = BrowserProvider.EV_TASK,
      EV_WEB_TASK = BrowserProvider.EV_WEB_TASK, EV_TASK_GONE = BrowserProvider.EV_TASK_GONE,
      EV_FETCH = BrowserProvider.EV_FETCH;

  static final int GOES_MAIN = BrowserProvider.GOES_MAIN, GOES_REDIRECT = BrowserProvider.GOES_REDIRECT,
      GOES_GESTURE = BrowserProvider.GOES_GESTURE, GOES_HISTORY = BrowserProvider.GOES_HISTORY,
      GOES_NEW_WINDOW = BrowserProvider.GOES_NEW_WINDOW, GOES_FILE = BrowserProvider.GOES_FILE,
      GOES_TEXT = BrowserProvider.GOES_TEXT;

  /** apksim-test: and apksim-test-hang: load, pages that take their time (webview.m, TestPages). For webview-check.py. */
  static final boolean TEST_PAGES = Boolean.getBoolean("apksim.webview.testPages");

  /** What a @JavascriptInterface call's prompt() begins with: not something a page says by accident. */
  static final String BRIDGE = "apksim-bridge-" + Long.toHexString(new java.security.SecureRandom().nextLong()) + ":";

  /** --no-network: names only a mapped host or a recording answers, and this Mac's loopback without TLS. */
  static final boolean NO_NETWORK = Boolean.getBoolean("apksim.noNetwork");

  /** Pages' way to the web, once one of them has needed it ({@link #open}). */
  static volatile PageProxy proxy;
  private static boolean opening;  // the proxy lives across tests
  private static boolean openedSinceReset;

  private static Boolean available;
  private static BrowserProvider provider;
  private static HandlerThread bridge;
  /** Weak: an app that drops a WebView without destroy() must not keep its page (the Cleaner ends that). */
  private static final Map<Long, WeakReference<SimWebView>> views = new ConcurrentHashMap<>();
  private static final Map<Long, Evaluation> evaluations = new ConcurrentHashMap<>();
  private static final AtomicLong ids = new AtomicLong(1);
  /** Pages on their way to the screen, for `settle` ({@link Host#drawingElsewhere}). */
  private static final Map<Long, String> busy = new ConcurrentHashMap<>();
  /** Linux form/postUrl bodies kept per view until armed for an actual resubmission or postUrl load. */
  private record SavedPost(long viewId, String url, byte[] body) {}
  private static final Map<Long, SavedPost> savedPosts = new ConcurrentHashMap<>();

  static void savePost(long viewId, long formId, String url, byte[] body) {
    if (url == null) return;
    savedPosts.put(formId, new SavedPost(viewId, url, body == null ? new byte[0] : body.clone()));
  }

  static void armPost(long viewId, long formId) {
    SavedPost sp = savedPosts.get(formId);
    if (sp != null && sp.viewId() == viewId) PageProxy.registerPost(formId, sp.url(), sp.body());
  }

  /** Loads the library and starts its threads, once. False where no page can be shown. */
  static synchronized boolean start() {
    if (available != null) return available;
    available = false;
    try {
      System.load(HostOs.runtimeLib("libwebview").toString());
      String scratch = System.getenv("APKSIM_SCRATCH");
      Path rules;
      if (scratch == null || scratch.isEmpty()) {
        rules = Files.createTempDirectory(Path.of(System.getProperty("java.io.tmpdir")), "apksim-webview-rules-");
        rules.toFile().deleteOnExit();
      } else {
        rules = Files.createDirectories(Path.of(scratch, "webview-rules-" + ProcessHandle.current().pid()));
      }
      if (!nativeInit(BRIDGE, rules.toString(), PageScripts.KEY, PageScripts.PAGE, PageScripts.WATCH, TEST_PAGES)) {
        System.err.println(HostOs.MAC
            ? "[apksim] webview: no page can be shown without a login session on this Mac"
            : "[apksim] webview: no page can be shown (no display or WebKit runtime available)");
        return false;
      }
    } catch (Exception | LinkageError e) {
      System.err.println("[apksim] webview: no page can be shown: " + e);
      return false;
    }
    provider = new NativeBrowser(HostOs.MAC ? "webkit-macos" : "webkit-linux", BRIDGE, Mac::end);
    return available = true;
  }

  /** nativeOpen: what pages reach. Names alone without the INTERNET permission, and for those only what the app answers. */
  private static final int WEB = 0, MAPPED = 1, ASKED = 2;

  /**
   * Before the first thing of an app's pages that may need the web: they have no network until then, and an app that never
   * gets here has neither the proxy's threads nor its keys. What is asked of pages after this waits until they have it.
   */
  static synchronized void open(boolean internet) {
    openedSinceReset = true;
    if (opening) return;
    opening = true;
    nativeOpening();
    daemon(() -> {
      try {
        PageProxy p = PageProxy.start(NO_NETWORK, !internet, Mac::nativeOnlyItsOwn);
        byte[] key = p.leafKey().getEncoded();
        synchronized (Mac.class) {
          if (asking) p.ask(PageRequests::ask);
          proxy = p;
        }
        nativeOpen(null, p.port(), p.user(), p.password(), java.util.Arrays.copyOfRange(key, key.length - 65, key.length), !internet ? ASKED : NO_NETWORK ? MAPPED : WEB,
            NO_NETWORK && internet ? PageProxy.answeredAddresses().toArray(String[]::new) : null);
      } catch (Exception | LinkageError e) {
        nativeOpen(String.valueOf(e), 0, "", "", new byte[0], ASKED, null);
      }
    }, "apksim-webview-open").start();
  }

  /** Some view's client has a shouldInterceptRequest: until the next reset pages' requests are read (PageProxy.ask). */
  private static boolean asking;
  /** Begins each view's mark on its requests (nativeMark), which only its own pages and PageProxy see. */
  private static final String MARK = Long.toHexString(new java.security.SecureRandom().nextLong()) + "-";

  private static final java.util.Set<Long> MARKED = java.util.concurrent.ConcurrentHashMap.newKeySet();  // views whose page has its mark

  static synchronized void ask(long id) {
    if (MARKED.add(id)) nativeMark(id, MARK + id, ownAddresses());
    if (asking) return;
    asking = true;
    if (proxy != null) proxy.ask(PageRequests::ask);
  }

  /** Whether this WebKit puts marks on requests: else the app is not asked about the web's. */
  static boolean marks() {
    if (marks == null) marks = nativeMarks();
    return marks;
  }

  private static Boolean marks;

  /** This Mac's own, as they are in an address: WebKit goes there by itself, so nothing would take the mark away again. */
  private static String[] ownAddresses() {
    List<String> all = new ArrayList<>();
    try {
      for (java.net.NetworkInterface n : java.util.Collections.list(java.net.NetworkInterface.getNetworkInterfaces())) {
        for (java.net.InetAddress a : java.util.Collections.list(n.getInetAddresses())) if (a instanceof java.net.Inet4Address) all.add(a.getHostAddress());
      }
    } catch (java.net.SocketException e) {
      // then a server here sees the mark
    }
    return all.toArray(String[]::new);
  }

  /** The mark of a request of page `id`, or of that page itself. */
  static String mark(long id, boolean main) {
    return MARK + id + (main ? ".1" : ".0");
  }

  /** The view a request is of by its mark, or null. After the last dot of one: 1 for the page itself. */
  static SimWebView marked(String mark) {
    if (mark == null || !mark.startsWith(MARK)) return null;
    WeakReference<SimWebView> r = views.get(Long.parseLong(mark.substring(MARK.length(), mark.lastIndexOf('.'))));
    return r == null ? null : r.get();
  }

  static List<SimWebView> views(long profile) {
    List<SimWebView> all = new ArrayList<>();
    for (WeakReference<SimWebView> r : views.values()) {
      SimWebView v = r.get();
      if (v != null && v.profileId() == profile && !all.contains(v)) all.add(v);  // it has two pages while one is arriving
    }
    return all;
  }

  /** WebKit's cookies, for CookieManager, which has the same. */
  private static final Cookies COOKIES = new Cookies(0);

  private record Cookies(long profile) implements ShadowSimCookieManager.Pages {
    @Override public boolean set(Cookie c) {
      return send(false, c);
    }

    @Override public void delete(Cookie c) {
      send(true, c);
    }

    @Override public void accept(boolean accept) {
      nativeAcceptCookies(accept, profile);
    }

    @Override public void filled() {
      nativeCookiesFilled(profile);
    }

    @Override public All all() {
      String[] f = nativeCookies(COOKIES_MS, profile);
      if (f == null) return null;
      boolean lost = f.length % 8 == 1;
      if (lost) {
        System.err.println("[apksim] webview: WebKit's network process ended, and pages' cookies with it: they have those CookieManager saw last");
      }
      List<Cookie> all = new ArrayList<>();
      for (int i = lost ? 1 : 0; i + 8 <= f.length; i += 8) {
        String domain = f[i + 2];
        boolean host = !domain.startsWith(".");
        all.add(new Cookie(f[i], f[i + 1], (host ? domain : domain.substring(1)).toLowerCase(Locale.ROOT), host, f[i + 3], !f[i + 4].isEmpty(), !f[i + 5].isEmpty(),
            f[i + 6], f[i + 7].isEmpty() ? Cookie.SESSION : Long.parseLong(f[i + 7])));
      }
      return new All(all, lost);
    }

    private boolean send(boolean gone, Cookie c) {
      return nativeCookie(gone, c.name(), c.value(), c.hostOnly() ? c.domain() : "." + c.domain(), c.path(), c.secure(), c.httpOnly(), c.sameSite(),
          c.expiresAt() == Cookie.SESSION ? 0 : c.expiresAt() / 1000.0, profile);
    }
  }

  /** How long CookieManager waits for WebKit's cookies, which take under 1 ms, before it answers with those it saw last. */
  private static final int COOKIES_MS = 250;
  private static java.util.concurrent.ExecutorService saver;
  /** Whether WebKit has cookies since the last reset. */
  private static boolean left;

  /** A web page has loaded: what it set is written down, by a thread that may wait for WebKit. */
  static synchronized void saveCookies(WebProfile profile) {
    if (saver == null) saver = java.util.concurrent.Executors.newSingleThreadExecutor(r -> daemon(r, "apksim-webview-cookies"));
    if (profile == null || profile.id == 0) saver.execute(ShadowSimCookieManager::pageLoaded);
    else saver.execute(profile.cookies::flush);
  }

  /** Once it is there, which takes a moment after `open`; null: it is not to be. Not on the main thread. */
  static PageProxy proxy() {
    for (int i = 0; i < 100 && proxy == null; i++) {
      try {
        Thread.sleep(100);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        return null;
      }
    }
    return proxy;
  }

  /** Whether pages have the web by now, or will before what is asked of them next. */
  static synchronized boolean opened() {
    return opening;
  }

  /** Whether something but an icon has wanted the web since the last test began: an icon alone does not open it. */
  static synchronized boolean wanted() {
    return openedSinceReset;
  }

  private static Thread daemon(Runnable r, String name) {
    Thread t = new Thread(r, name);
    t.setDaemon(true);
    return t;
  }

  /** The listener looks up its view weakly. An abandoned view must release its native page. */
  static BrowserProvider.Page create(SimWebView v, int width, int height, int openWidth, boolean openHeight,
      float density, String userAgent, boolean dark, java.util.Set<String> handled, BrowserProvider.Page before) {
    prepare(v.profile());
    var spec = new BrowserProvider.PageSpec(width, height, openWidth, openHeight, density, userAgent, dark,
        handled, before == null ? 0 : before.id(), v.profileId());
    // A provider can report a creation failure before createPage returns an id.
    // Give the listener its weak association before starting the native page.
    var view = new WeakReference<>(v);
    BrowserProvider.Page page = provider.createPage(spec, new Events(view));
    views.put(page.id(), view);
    return page;
  }

  /** Any page can use cookies, even a text whose script gives no hint that another profile has opened the web for it. */
  private static synchronized void prepare(WebProfile profile) {
    left = true;
    if (profile == null || profile.id == 0) {
      ShadowSimCookieManager.share(null, COOKIES);
    } else if (!profile.prepared) {
      long store = profile.id;
      nativePrepareProfile(store);
      profile.prepared = true;
      ShadowSimCookieManager.share(profile.cookies, new Cookies(store));
    }
  }

  private static void end(long id) {
    views.remove(id);
    MARKED.remove(id);
    busy(id, null);
    telling(id, false);
    evaluations.values().removeIf(e -> e.id() == id);  // unanswered, as on a device
    savedPosts.values().removeIf(sp -> sp.viewId() == id);
  }

  /** The page is gone, not its WebView: nothing will answer what was asked of it, so each gets the answer of a failed script. */
  static void answerAll(long id) {
    evaluations.forEach((key, e) -> {
      if (e.id() == id && evaluations.remove(key, e)) onMain(() -> e.callback().onReceiveValue("null"));
    });
  }

  /** What page `id` keeps `settle` waiting for, or null. */
  static void busy(long id, String why) {
    if (java.util.Objects.equals(why == null ? busy.remove(id) : busy.put(id, why), why)) return;
    Host.drawingElsewhere = busy.values().stream().findAny().orElse(null);
  }

  private static final java.util.Set<Long> telling = ConcurrentHashMap.newKeySet();

  /** Whether page `id` is making its tree ({@link PageTree}). */
  static void telling(long id, boolean is) {
    if (is ? telling.add(id) : telling.remove(id)) Host.tellingElsewhere = !telling.isEmpty();
  }

  private static SimWebView of(View webView) {
    for (WeakReference<SimWebView> r : views.values()) {
      SimWebView v = r.get();
      if (v != null && v.of(webView)) return v;
    }
    return null;
  }

  /**
   * Whether a WebView's page still has to answer an input sent less than `nanos` ago, and the ones before it: until then
   * its focus may be about to move (Host waits with the next character).
   */
  public static boolean unanswered(View webView, long nanos) {
    SimWebView v = of(webView);
    long owes = v == null ? 0 : v.owes();
    return owes > 0 && owes < nanos;
  }

  /** Whether what is typed into a WebView goes to a password field; `unknown` when its page has not answered all input yet, or cannot tell. */
  public static boolean passwordFocused(View webView, boolean unknown) {
    SimWebView v = of(webView);
    return v != null && v.passwordFocused(unknown);
  }

  /** Whether a query of the screen has to wait for what a WebView's page shows ({@link PageTree#awaited}). Main thread. */
  public static boolean treeAwaited(View webView) {
    SimWebView v = of(webView);
    return v != null && v.treeAwaited();
  }

  static long next() {
    return ids.getAndIncrement();
  }

  /** A script page `id` has not answered yet. */
  private record Evaluation(long id, ValueCallback<String> callback) {}

  static void evaluate(BrowserProvider.Page page, String script, ValueCallback<String> callback) {
    evaluate(page, script, false, callback);
  }

  /** `watch`: in PageScripts.WATCH's world, by a script that changes nothing the page shows. */
  static void evaluate(BrowserProvider.Page page, String script, boolean watch, ValueCallback<String> callback) {
    long id = page.id(), key = ids.getAndIncrement();
    if (callback != null) evaluations.put(key, new Evaluation(id, callback));
    page.evaluate(script, watch, callback == null ? null : json -> {
      Evaluation ev = evaluations.remove(key);
      if (ev != null && views.containsKey(id)) onMain(() -> ev.callback().onReceiveValue(json));
    });
  }

  static void onMain(Runnable r) {
    new Handler(Looper.getMainLooper()).post(r);
  }

  /** A test run's reset between tests (SimTestEnvironment.resetState, when this class is loaded): every page ends. */
  public static void reset() {
    synchronized (Mac.class) {
      if (!Boolean.TRUE.equals(available)) return;
    }
    for (WeakReference<SimWebView> r : views.values()) {
      SimWebView v = r.get();
      if (v != null) v.end();
    }
    evaluations.clear();
    savedPosts.clear();
    PageProxy.clearPosts();
    synchronized (Mac.class) {
      asking = openedSinceReset = false;
      if (proxy != null) proxy.ask(null);
    }
    if (proxy != null) proxy.closeConnections();
    synchronized (Mac.class) {
      if (proxy == null && !left) return;
      left = false;
    }
    nativeReset();
  }

  /** On the bridge thread: with a Looper, as Chromium's has, or a @JavascriptInterface method could show no Toast. */
  private static void onBridge(Runnable r) {
    for (int i = 0; i < 2; i++) {  // a test run's reset may have ended the thread
      if (bridge == null || !bridge.isAlive()) {
        bridge = new HandlerThread("apksim-webview-bridge");
        bridge.setDaemon(true);
        bridge.start();
      }
      if (new Handler(bridge.getLooper()).post(r)) return;
      bridge = null;
    }
    throw new IllegalStateException("the bridge thread has ended");
  }

  static void taskGone(long key) { PageHandled.gone(key); }

  private record Events(WeakReference<SimWebView> view) implements BrowserProvider.Listener {
    @Override public void onFrame(long id, int w, int h, long input, ByteBuffer pixels, Runnable done) {
      SimWebView v = view.get();
      if (v == null) done.run();
      else v.picture(id, w, h, input, pixels, done);
    }

    @Override public void onEvent(long id, int type, long[] n, String[] s) {
      long key = n[2];
      SimWebView v = view.get();
      switch (type) {
        case EV_TASK -> PageFiles.start(v, key, s[0], s[1], n[3] != 0);
        case EV_WEB_TASK -> PageHandled.start(v, id, key, s, n[3] != 0, n[4] != 0);
        case EV_TASK_GONE -> PageHandled.gone(key);
        case EV_FETCH -> PageHandled.file(v, id, s);
        case EV_STILL -> {
          if (v != null) v.still();
        }
        case EV_BRIDGE -> onBridge(() -> {
          String result = null;
          try {
            if (v != null) result = v.asked(s[0], s.length > 1 ? s[1] : null, n[3] != 0);
          } finally {
            nativeAnswer(key, result);
          }
        });
        case EV_DIALOG -> {
          if (v == null) nativeAnswer(key, null);
          else onMain(() -> v.event(type, n, s));
        }
        case EV_POLICY -> {
          if (!dev.apksim.HostOs.MAC && s.length > 3) {
            savePost(id, n[2], s[0], s[3].isEmpty() ? new byte[0] : java.util.Base64.getDecoder().decode(s[3]));
          }
          if (v != null) onMain(() -> v.event(type, n, s));
        }
        default -> {
          if (v != null) onMain(() -> v.event(type, n, s));
        }
      }
    }
  }

  private static native boolean nativeInit(String bridgePrefix, String ruleDir, String pageKey, String pageScript, String watchScript, boolean testPages);

  private static native void nativeOpening();

  private static native void nativeOpen(String why, int port, String user, String password, byte[] leafPoint, int reach, String[] answered);

  /** From the next load on each request of page `id` through the proxy has this in a header (PageReader.TAG), with ".1" after it for the page itself, else ".0". */
  private static native void nativeMark(long id, String mark, String[] own);

  private static native boolean nativeMarks();

  private static native void nativeReset();

  private static native boolean nativeOnlyItsOwn(String host);

  /** `domain` begins with a dot unless it is that host alone; `expires`: seconds since 1970, 0 for none. False: WebKit has no such cookie. */
  private static native boolean nativeCookie(boolean gone, String name, String value, String domain, String path, boolean secure, boolean httpOnly, String sameSite, double expires, long profile);

  private static native void nativeAcceptCookies(boolean accept, long profile);

  private static native void nativeCookiesFilled(long profile);

  /** name, value, domain, path, "1" if secure, "1" if HttpOnly, SameSite, milliseconds since 1970 or "", of each; null before nativeCookiesFilled is through, or after `ms`; one more, first: the process that had those of before has ended. */
  private static native String[] nativeCookies(int ms, long profile);

  static native Object[] nativeNextEvent();

  static native void nativeFree(long address, long length);

  static native void nativeFrameDone(long id);

  private static native void nativePrepareProfile(long profile);

  /** openWidth: pixels to lay the page out for where its view is as wide as the page, else 0. openHeight: as high as it. */
  static native void nativeCreate(long id, int width, int height, int openWidth, boolean openHeight, float density, String userAgent, boolean dark, String[] handled, long before, long profile);

  static native void nativeDestroy(long id);

  static native void nativeResize(long id, int width, int height, int openWidth, boolean openHeight, float density);

  /** With the next resize; webview_linux.c alone has it. */
  static native void nativeRoom(long id, boolean enough);

  static native void nativeShown(long id, boolean shown);

  static native void nativeTransparent(long id, boolean transparent);

  /**
   * base null: `data` is the address. data null: the page there is, from its server again. EV_PLACE with `token` follows if it was a
   * move in the page there. `form`: what is sent to the address is what the page posted, by the decision on that; 0: nothing.
   * `item`: one of WebKit's list to go to, by the number EV_COMMITTED and EV_PLACE gave it; `data` is loaded where it is there no more.
   * `anew`: the app takes the page there for gone, so this is no move in it. `headers`: names and values to ask for the address with, or null.
   * `encoding`: of a page that does not say its own. `files`: with a base, that the text may show the app's files whatever the base.
   */
  static native void nativeLoad(long id, long token, byte[] data, String mime, String base, String userAgent, String script, boolean javaScript, boolean dark,
      long form, long item, boolean anew, String[] headers, String encoding, boolean files);

  /** What the app posts to `url` (UTF-8), kept as a page's form is, by a number of Java's: nativeLoad's `form`. */
  static native void nativePost(long id, long form, byte[] url, byte[] body);

  /** WebKit's list is the page there is alone. */
  static native void nativeClearHistory(long id);

  /** EV_STOPPED with `token` follows. */
  static native void nativeStop(long id, long token, boolean say);

  /** WebKit holds a navigation of the page's until this answers its EV_POLICY. Once is enough: a second answer, or one for a page that is gone, does nothing. */
  static native void nativeDecide(long id, long decision, boolean allow);

  static native void nativeEvaluate(long id, String script, long callback, boolean watch);

  // Input. Each of these is done once the one before it has been, and answered with EV_INPUT and its token.

  /** `watch`: in PageScripts.WATCH's world, not the page's. `touch`: as if the user had touched the page, unless it has begun to scroll. */
  static native void nativeCall(long id, long token, String script, boolean watch, boolean touch);

  /** Runs the script; a click at x, y (CSS pixels) if its answer has "click":true. */
  static native void nativeTap(long id, long token, String script, float x, float y);

  /** what: 0 the text goes in, in place of a composed one; 1 it is the composed one, from `start` for `length`, or where that was (-1); 2 the composed one stays. */
  static native void nativeText(long id, long token, int what, String text, int start, int length);

  static native void nativeCommand(long id, long token, String name, String clip);

  /** command: an AppKit selector after "@", a command of WebKit's after "!", or the text the key types. Answered "unhandled" when the page had no use for it. */
  static native void nativeKey(long id, long token, boolean down, int code, String types, int modifiers, boolean repeat, String command, String clip);

  static native void nativeFocus(long id, boolean focused);

  static native void nativeAnswer(long call, String result);

  // What answers EV_TASK (PageFiles), in this order. False: the page does not want it any more. Data waits until WebKit has taken most of what came before.

  /** `length`: -1 where nobody knows. `part`: which of the file it is, as Content-Range has it, or null for all. */
  static native boolean nativeTaskResponse(long key, String type, long length, String part);

  /** The app's own answer. `headers`: names and values. */
  static native boolean nativeTaskAnswer(long key, int status, String[] headers);

  /** What is sent with the request of an EV_WEB_TASK, or null. */
  static native byte[] nativeTaskBody(long key);

  /** The server's answer leads elsewhere: another EV_WEB_TASK of this number follows, or EV_TASK_GONE. */
  static native void nativeTaskRedirect(long key, int status, String[] headers, String to);

  static native boolean nativeTaskData(long key, byte[] data, int length);

  /** `failed`: 0, one of PageFiles' reasons, or below 0 one of NSURLErrorDomain's. */
  static native void nativeTaskEnd(long key, int failed);
}
