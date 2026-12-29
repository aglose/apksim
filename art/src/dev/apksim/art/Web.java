package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.net.BrowserJson;
import dev.apksim.webview.BrowserProvider;
import dev.apksim.webview.Mac;
import java.awt.image.BufferedImage;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * android.webkit.WebView. Opted-in browsers handle local documents from memory. Otherwise plain markup shows
 * its text (kit's WebText). For every other page it says on the screen that it cannot, and reports the page as failed
 * to the WebViewClient, as a phone does for a page it cannot load.
 */
final class Web extends Box.Absolute {
  private static final String WEB = "Landroid/webkit/WebView;", REASON = "WebView pages are not supported by the ART engine";
  private Obj settings;
  private Obj client, chrome;
  private String url, title;
  private final ArtJsBridge bridge;
  private final java.util.List<Entry> history = new java.util.ArrayList<>();
  private int at = -1, color = 0xffffffff;
  Web(Vm vm, Obj peer) { super(vm, peer); skipDraw = false; bridge = new ArtJsBridge(vm); }
  @Override void styled(Attrs a) { focusable = focusInTouch = true; super.styled(a); }

  static void hosts() {
    WebControllers.hosts();
    Hosts.host(STORAGE, Storage.class);
    Hosts.host(LOCATIONS, Locations.class);
    Hosts.host("Landroid/webkit/WebSettings;", Settings.class);
    Hosts.host(LIST, Pages.class);
    Hosts.host(ITEM, Page.class);
    Hosts.host(REQUEST, Request.class);
    Hosts.host(ERROR, Failure.class);
    Hosts.host("Landroid/webkit/WebView$HitTestResult;", Hit.class);
  }

  private static final String REQUEST = "Landroid/webkit/WebResourceRequest;", ERROR = "Landroid/webkit/WebResourceError;";
  private static final String UNAVAILABLE = "Webpage not available";

  private record Request(Obj peer, String address, String method, int flags) implements Hosts.Attached {
    Obj getUrl() { return GuestUri.parse(address); }
    String getMethod() { return method; }
    boolean isForMainFrame() { return (flags & BrowserProvider.GOES_MAIN) != 0; }
    boolean hasGesture() { return (flags & BrowserProvider.GOES_GESTURE) != 0; }
    boolean isRedirect() { return (flags & BrowserProvider.GOES_REDIRECT) != 0; }
    Map<String, String> getRequestHeaders() { return Map.of(); }
  }

  private record Failure(Obj peer, int code, String description) implements Hosts.Attached {
    int getErrorCode() { return code; }
    CharSequence getDescription() { return description; }
  }

  private Obj request(String address, String method, int flags) {
    Obj r = vm.allocate(REQUEST);
    r.data = new Request(r, address, method, flags);
    return r;
  }

  private void error(Obj request, int code, String description) {
    if (client == null) return;
    Obj failure = vm.allocate(ERROR);
    failure.data = new Failure(failure, code, description);
    // The kit's modern overload delegates to the legacy callback for main-frame errors.
    vm.call(client, "onReceivedError", "(" + WEB + REQUEST + ERROR + ")V", peer, request, failure);
  }

  private void refused(Obj request, String scheme) {
    switch (scheme) {
      case "http", "https" -> error(request, -2, "net::ERR_INTERNET_DISCONNECTED");
      case "file", "content" -> error(request, -1, "net::ERR_FILE_NOT_FOUND");
      default -> error(request, -10, "net::ERR_UNKNOWN_URL_SCHEME");
    }
  }

  private static String scheme(String address) {
    int colon = address.indexOf(':');
    return colon < 0 ? "" : address.substring(0, colon).toLowerCase(java.util.Locale.ROOT);
  }

  /** Remembers what the app sets. */
  static final class Settings implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private java.lang.ref.WeakReference<Web> view;
    private volatile boolean darkeningAllowed;
    boolean isAlgorithmicDarkeningAllowed() { return darkeningAllowed; }
    void setAlgorithmicDarkeningAllowed(boolean allowed) {
      darkeningAllowed = allowed;
      Web web = view == null ? null : view.get();
      // A guest worker may change the preference. Only the main looper owns the
      // input queue, and the next document reads its own preference on finish.
      BrowserProvider.Page owner = web == null ? null : web.browser;
      if (owner == null) return;
      if (vm.threads.isMain()) web.updateDarkening();
      else vm.framework.loopers.postMain(() -> {
        if (web.browser == owner) web.updateDarkening();
      });
    }
    Settings(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static String getDefaultUserAgent(Vm vm, Obj context) { return "Mozilla/5.0 (Linux; Android 16) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Mobile Safari/537.36"; }
  }

  private static final String LIST = "Landroid/webkit/WebBackForwardList;", ITEM = "Landroid/webkit/WebHistoryItem;";
  /** The pages a view has been to, as they were when asked. */
  static final class Pages implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private java.util.List<String> all;
    private int at;
    Pages(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    private Obj of(java.util.List<String> all, int at) { this.all = java.util.List.copyOf(all); this.at = at; return peer; }
    int getSize() { return all.size(); }
    int getCurrentIndex() { return at; }
    Obj getCurrentItem() { return getItemAtIndex(at); }
    Obj getItemAtIndex(int i) {
      if (i < 0 || i >= all.size()) return null;
      Obj o = vm.allocate(ITEM);
      o.data = new Page(vm, o);
      ((Page) o.data).url = all.get(i);
      return o;
    }
  }
  static final class Page implements Hosts.Attached {
    private final Obj peer;
    private String url;
    Page(Vm vm, Obj peer) { this.peer = peer; }
    @Override public Obj peer() { return peer; }
    String getUrl() { return url; }
    String getOriginalUrl() { return url; }
    String getTitle() { return url; }
    Obj getFavicon() { return null; }
  }
  static final class Hit implements Hosts.Attached {
    private final Obj peer;
    int type;
    String extra;
    Hit(Vm vm, Obj peer) { this.peer = peer; }
    @Override public Obj peer() { return peer; }
    int getType() { return type; }
    String getExtra() { return extra; }
  }

  Obj getHitTestResult() {
    Obj o = vm.allocate("Landroid/webkit/WebView$HitTestResult;");
    Hit h = new Hit(vm, o);
    h.type = hitType;
    h.extra = hitExtra;
    o.data = h;
    return o;
  }

  Obj copyBackForwardList() {
    Obj o = vm.allocate(LIST);
    Pages list = new Pages(vm, o);
    o.data = list;
    return list.of(history.stream().map(Entry::url).toList(), at);
  }
  Obj saveState(Obj out) {
    if (at < 0) return null;
    vm.call(out, "putStringArray", "(Ljava/lang/String;[Ljava/lang/String;)V", "webview.pages", (Object) history.stream().flatMap(e -> java.util.stream.Stream.of(e.url, e.base, e.html)).toArray(String[]::new));
    boolean[] files = new boolean[history.size()];
    for (int i = 0; i < files.length; i++) files[i] = history.get(i).file;
    vm.call(out, "putBooleanArray", "(Ljava/lang/String;[Z)V", "webview.files", files);
    vm.call(out, "putInt", "(Ljava/lang/String;I)V", "webview.at", at);
    return copyBackForwardList();
  }
  Obj restoreState(Obj in) {
    Object pages = vm.call(in, "getStringArray", "(Ljava/lang/String;)[Ljava/lang/String;", "webview.pages");
    if (!(pages instanceof Object[] all) || all.length == 0 || all.length % 3 != 0) return null;
    history.clear();
    boolean[] files = (boolean[]) vm.call(in, "getBooleanArray", "(Ljava/lang/String;)[Z", "webview.files");
    for (int i = 0; i + 2 < all.length; i += 3) {
      String address = (String) all[i];
      if (files != null && i / 3 < files.length && files[i / 3] && address != null && address.startsWith("file:///"))
        history.add(new Entry(address, address, null, true));
      else history.add(new Entry(address, (String) all[i + 1], (String) all[i + 2]));
    }
    at = Math.max(0, Math.min(history.size() - 1, (int) vm.call(in, "getInt", "(Ljava/lang/String;)I", "webview.at")));
    go();
    return copyBackForwardList();
  }
  void findAllAsync(String text) {
    Object l = finds;
    if (l != null) vm.framework.loopers.postMain(() -> vm.call(l, "onFindResultReceived", "(IIZ)V", 0, 0, 1)); // no page holds it
  }
  int findAll(String text) { findAllAsync(text); return 0; }
  void findNext(boolean on) { findAllAsync(null); }
  void postVisualStateCallback(long id, Object callback) { vm.framework.loopers.postMain(() -> vm.call(callback, "onComplete", "(J)V", id)); }
  Obj getWebViewLooper() { return (Obj) vm.callStatic("Landroid/os/Looper;", "getMainLooper", "()Landroid/os/Looper;"); }
  Obj getWebViewRenderProcess() { return null; } // there is none
  static Obj getSafeBrowsingPrivacyPolicyUrl(Vm vm) { return GuestUri.parse("https://policies.google.com/privacy"); }
  /** AndroidX finds the guest compatibility entry point through this loader. */
  static Object getWebViewClassLoader(Vm vm) { return vm.call(vm.framework.app, "getClassLoader", "()Ljava/lang/ClassLoader;"); }
  static Obj getCurrentWebViewPackage(Vm vm) { return vm.offlineWebView ? Packages.webView(vm, false) : null; }

  Obj getSettings() {
    if (settings == null) {
      settings = vm.allocate("Landroid/webkit/WebSettings;");
      Settings data = new Settings(vm, settings);
      data.view = new java.lang.ref.WeakReference<>(this);
      settings.data = data;
    }
    return settings;
  }
  /** Any setter and getter of WebSettings. */
  static Object setting(Vm vm, Obj self, String name, String desc, Object[] a) {
    if (name.startsWith("set") && a.length == 1) { Beans.set(self, name.substring(3), a[0]); return null; }
    if (name.equals("getUserAgentString")) { Object own = Beans.value(self, "UserAgentString", "Ljava/lang/String;"); return own != null ? own : Settings.getDefaultUserAgent(vm, null); }
    if ((name.startsWith("get") || name.startsWith("is")) && a.length == 0) return Beans.value(self, name.substring(name.startsWith("is") ? 2 : 3), desc.substring(desc.indexOf(')') + 1));
    return Hosts.NONE;
  }

  /** A page: its address, and its markup when that is here. */
  private record Entry(String url, String base, String html, boolean file) {
    Entry(String url, String base, String html) { this(url, base, html, false); }
  }
  private static final String TEXT = "Lcom/android/internal/WebText;", S = "Ljava/lang/String;";
  private View page;
  private volatile BrowserProvider.Page browser;
  private BufferedImage picture;
  private int progress = 100, contentWidth, contentHeight, maxScrollX, maxScrollY, scrollOrders;
  private boolean scriptEnabled, loading, stopping, painted, paused, destroyed;
  private boolean wasAttached, unboundedWidth, unboundedHeight;
  private boolean sentOpenHeight;
  private int sentOpenWidth;
  private final Map<Long, Object> evaluations = new java.util.LinkedHashMap<>();
  private final Map<Long, java.util.function.Consumer<Map<String, Object>>> inputCallbacks = new HashMap<>();
  private long token, expectedPicture, receivedPicture, navigation;
  private int hitType;
  private String hitExtra;
  private static final int PAGE_SCROLL = 2, TOUCH_SLOP_DP = 8;
  // Touch/scroll gesture state
  private float downX, downY, fromX, fromY, doneX, doneY, lastX, lastY;
  private boolean fingerDown, moved, tapCandidate, fingerTaken;
  private int scrollMode; // 0 none, 1 element, 2 page
  // Focused editable field reported by PageScripts.WATCH (EV_PAGE)
  private Map<String, Object> focusedField;
  private String fieldText = "";
  private int selStart, selEnd;

  // A guest HandlerThread gives @JavascriptInterface calls their own Looper and serializes
  // their callbacks without blocking either the page event pump or Android's main thread.
  private Obj bridgeThread;
  private volatile Obj bridgeHandler;
  private void startBridge() {
    if (bridgeThread != null) return;
    bridgeThread = vm.construct(Loopers.THREAD, "(Ljava/lang/String;)V", "apksim-art-webview-bridge");
    vm.call(bridgeThread, "start", "()V");
    bridgeHandler = vm.construct(Loopers.HANDLER, "(Landroid/os/Looper;)V",
        vm.call(bridgeThread, "getLooper", "()Landroid/os/Looper;"));
  }

  private record Script(String source, Object callback) {}
  private final List<Script> initialScripts = new java.util.ArrayList<>();

  private float density() { return Math.max(1f, vm.framework.dpi / 160f); }
  private static int side(int px) { return Math.min(4096, Math.max(1, px)); }

  private void updateBusy() {
    if (browser != null) Mac.busy(browser.id(), loading || !evaluations.isEmpty() || !inputCallbacks.isEmpty()
        || drawPage() && (!painted || receivedPicture < expectedPicture));
  }

  private void closePage() {
    BrowserProvider.Page old = browser;
    browser = null;
    if (old != null) old.close();
    // Closing a native page forgets its callbacks. While the WebView itself
    // survives, answer once per request, including repeated use of one callback.
    if (!destroyed) {
      for (Object callback : evaluations.values()) answerNull(callback);
      for (Script script : initialScripts) answerNull(script.callback);
    }
    evaluations.clear();
    initialScripts.clear();
    darkTheme = darkening = false;
    picture = null;
    loading = stopping = painted = fingerDown = false;
    expectedPicture = receivedPicture = 0;
    contentHeight = contentWidth = maxScrollX = maxScrollY = scrollOrders = hitType = 0;
    hitExtra = null;
    boolean editing = focusedField != null;
    focusedField = null;
    if (focused && editing) restartEditor();
    fieldText = "";
    selStart = selEnd = 0;
    inputCallbacks.clear();
    super.scrollTo(0, 0);
    progress = 100;
  }

  // Only an explicit secure web base for an in-memory document can supply its origin.
  // Pass bytes to WebKit, never a navigation request. No file, data or custom scheme
  // can acquire an origin here, and the native offline resource policy remains in force.
  private static String documentBase(String base) {
    if (base != null && base.regionMatches(true, 0, "https://", 0, 8)) {
      try {
        java.net.URI uri = new java.net.URI(base);
        if (uri.getHost() != null && uri.getRawUserInfo() == null && uri.getPort() <= 65535)
          return uri.toASCIIString();
      } catch (java.net.URISyntaxException ignored) {}
    }
    return "about:blank";
  }

  // Let WebKit choose its own dark canvas, text, link and control colors for unstyled
  // documents. Leave authored palettes alone. The isolated world keeps page scripts
  // disabled when requested, and the adopted sheet adds no elements to the document.
  private boolean darkTheme, darkening;
  private static final String LIGHT = "window.apksimUndoDark?.();0";
  private static final String DARK = """
      (() => {
        const attrs = ['style','color','bgcolor','background','text','link','vlink','alink','is'];
        const styled = 'style,link[rel~="stylesheet"],meta[name="color-scheme" i],svg,canvas,' +
            attrs.map(a => '[' + a + ']').join(',');
        // Component sheets are invisible to document.styleSheets. A custom element
        // may have a closed root or acquire one when it upgrades.
        const component = e => e.shadowRoot || e.localName.includes('-');
        const authored = root => {
          if (root.matches(styled) || root.querySelector(styled) || component(root)) return true;
          for (const e of root.getElementsByTagName('*')) if (component(e)) return true;
          return false;
        };
        if (document.styleSheets.length || document.adoptedStyleSheets.length || authored(document.documentElement)) return;
        const sheet = new CSSStyleSheet();
        sheet.replaceSync(':root { color-scheme: dark }');
        document.adoptedStyleSheets = [sheet];
        const observer = new MutationObserver(records => {
          for (const m of records) {
            if (m.type === 'attributes' && m.target.matches(styled)) return window.apksimUndoDark();
            for (const n of m.addedNodes)
              if (n.nodeType === 1 && authored(n)) return window.apksimUndoDark();
          }
        });
        window.apksimUndoDark = () => {
          observer.disconnect();
          document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== sheet);
          delete window.apksimUndoDark;
        };
        observer.observe(document, {subtree:true, childList:true, attributes:true, attributeFilter:[...attrs,'name','rel']});
      })();0
      """;

  private void updateDarkening() {
    if (browser == null || loading || !darkTheme) return;
    boolean allowed = ((Settings) settings.data).isAlgorithmicDarkeningAllowed();
    if (allowed == darkening) return;
    darkening = allowed;
    callPage(allowed ? DARK : LIGHT, true, false, null);
  }

  static final String GLUE = "Lorg/chromium/support_lib_glue/SupportLibReflectionUtil;";
  private static final String COOKIES = "Landroid/webkit/CookieManager;";
  private static final String STORAGE = "Landroid/webkit/WebStorage;", LOCATIONS = "Landroid/webkit/GeolocationPermissions;";
  private Obj profile, profileCookies;
  private boolean evaluated;

  // AndroidX Profile's managers, in the order expected by SupportLibReflectionUtil.
  static Object[] managers(Vm vm, String key) {
    if (key == null) return new Object[]{vm.callStatic(COOKIES, "getInstance", "()" + COOKIES),
        WebControllers.Workers.getInstance(vm), Storage.getInstance(vm), Locations.getInstance(vm)};
    Obj jar = vm.construct(COOKIES, "(" + S + ")V", key);
    Beans.set(jar, "apksimStore", Mac.nextProfile());
    return new Object[]{jar, new WebControllers.Workers(vm).peer, new Storage(vm).peer, new Locations(vm).peer};
  }

  static long store(Object jar) { return jar == null ? 0 : (long) Beans.value((Obj) jar, "apksimStore", "J"); }

  Obj profile(String name) {
    if (destroyed || name != null && (profile != null || evaluated || at >= 0 || browser != null))
      throw new Vm.Thrown(new IllegalStateException("WebView destroyed or already has a profile"));
    if (profile == null) {
      profile = (Obj) vm.callStatic(GLUE, "get", "(" + S + "Z)Lorg/chromium/support_lib_glue/SupportLibReflectionUtil$Profile;",
          name == null ? "Default" : name, 1);
      profileCookies = (Obj) vm.call(profile, "cookies", "()" + COOKIES);
    }
    return profile;
  }

  // WebKit owns DOM storage. The framework handles carry no Web SQL databases.
  static final class Storage implements Hosts.Peer {
    final Obj peer;
    private final Vm vm;
    Storage(Vm vm) { this.vm = vm; peer = vm.allocate(STORAGE); peer.data = this; }
    static Obj getInstance(Vm vm) { return vm.state(Storage.class, Storage::new).peer; }
    void getOrigins(Object callback) { vm.call(callback, "onReceiveValue", "(Ljava/lang/Object;)V", new HashMap<>()); }
    void getUsageForOrigin(String origin, Object callback) { vm.call(callback, "onReceiveValue", "(Ljava/lang/Object;)V", Interpreter.boxed(0L)); }
    void getQuotaForOrigin(String origin, Object callback) { getUsageForOrigin(origin, callback); }
    void setQuotaForOrigin(String origin, long quota) {}
    void deleteOrigin(String origin) {}
    void deleteAllData() {}
  }

  static final class Locations implements Hosts.Peer {
    final Obj peer;
    private final Vm vm;
    private final java.util.Set<String> allowed = new java.util.HashSet<>();
    Locations(Vm vm) { this.vm = vm; peer = vm.allocate(LOCATIONS); peer.data = this; }
    static Obj getInstance(Vm vm) { return vm.state(Locations.class, Locations::new).peer; }
    void allow(String origin) { allowed.add(origin); }
    void clear(String origin) { allowed.remove(origin); }
    void clearAll() { allowed.clear(); }
    void getAllowed(String origin, Object callback) {
      vm.call(callback, "onReceiveValue", "(Ljava/lang/Object;)V", Interpreter.boxed(allowed.contains(origin)));
    }
    void getOrigins(Object callback) {
      vm.call(callback, "onReceiveValue", "(Ljava/lang/Object;)V", new java.util.HashSet<>(allowed));
    }
  }

  private void attachCookies() {
    Mac.attach(vm, () -> vm.clockOffset, store(profileCookies));
    Object cookies = profileCookies == null ? vm.callStatic(COOKIES, "getInstance", "()" + COOKIES) : profileCookies;
    vm.call(cookies, "attachPages", "()V");
  }

  private void showHtml(String address, String html, String base, boolean reload) {
    boolean initial = address == null;
    if (!initial) title = address;
    progress = 0;
    loading = true;
    empty = false;
    String agent = (String) setting(vm, getSettings(), "getUserAgentString", "()" + S, new Object[0]);
    scriptEnabled = (int) Beans.value(settings, "JavaScriptEnabled", "Z") != 0;
    boolean night = (vm.framework.context.nightMode & 0x30) == 0x20;
    BrowserProvider provider;
    try { provider = Mac.require(); }
    catch (java.io.IOException e) { throw new IllegalStateException(e); }
    // As in SimWebView, require an explicit false for android.R.attr.isLightTheme.
    boolean mac = provider.name().equals("webkit-macos");
    if (mac) attachCookies();
    boolean dark = mac ? vm.framework.targetSdk() >= 33 && !new Attrs(vm, (Obj) context, null, 0, 0).b(0x01010590, true) : night;
    darkTheme = mac && dark && !initial;
    // A fresh handle per document keeps old frames, prompts and callbacks out of the next document.
    int w = side(width > 0 ? width : vm.framework.width), h = side(height > 0 ? height : vm.framework.height);
    PageListener listener = new PageListener(address, reload);
    sentOpenWidth = openWidth();
    sentOpenHeight = openHeight();
    browser = provider.createPage(new BrowserProvider.PageSpec(w, h, sentOpenWidth, sentOpenHeight,
        density(), agent, dark, java.util.Set.of(), 0, store(profileCookies)), listener);
    listener.owner = browser;
    browser.shown(drawPage());
    browser.focus(focused);
    if ((color >>> 24) < 255) browser.transparent(true);
    updateBusy();
    if (!initial && client != null) vm.framework.loopers.postMain(() -> {
      if (browser == listener.owner && client != null)
        vm.call(client, "onPageStarted", "(" + WEB + S + "Landroid/graphics/Bitmap;)V", peer, address, null);
    });
    String script = initial ? null : bridge.script(provider.bridgePrefix(), scriptEnabled);
    if (script != null) startBridge();
    browser.load(new BrowserProvider.LoadRequest(++token, html.getBytes(StandardCharsets.UTF_8), "text/html",
        mac ? documentBase(base) : "about:blank",
        agent, script, scriptEnabled, dark, 0, 0, true, null, "utf-8"));
    invalidate();
  }

  private final class PageListener implements BrowserProvider.Listener {
    final String address;
    volatile BrowserProvider.Page owner;
    final boolean reload;
    PageListener(String address, boolean reload) { this.address = address; this.reload = reload; }

    @Override public void onFrame(long id, int w, int h, long seq, ByteBuffer pixels, Runnable done) {
      BufferedImage image = Mac.copyBgra(w, h, pixels);
      vm.framework.loopers.postMain(() -> {
        try {
          if (browser == null || browser.id() != id) return;
          picture = image;
          painted = true;
          receivedPicture = Math.max(receivedPicture, seq);
          updateBusy();
          invalidate();
        } finally {
          done.run();
        }
      });
    }

    @Override public void onEvent(long id, int type, long[] n, String[] s) {
      if (type == BrowserProvider.EV_BRIDGE) {
        if (bridgeHandler == null || browser != owner) {
          if (owner != null) owner.answerBridge(n[2], null);
          return;
        }
        Tasks.post(vm, bridgeHandler, () -> {
          String reply = null;
          try {
            if (owner != null && browser == owner) reply = bridge.call(s[0]);
          } finally {
            if (owner != null) owner.answerBridge(n[2], reply);
          }
        });
      } else if (type == BrowserProvider.EV_POLICY) {
        // Never let WebKit issue a request. The guest may handle the link itself,
        // and about:blank can be recreated from bytes like an app's own load.
        if (owner != null) owner.decide(n[2], false);
        if (n.length > 3 && s.length > 1) vm.framework.loopers.postMain(() -> {
          if (browser == owner && owner != null) navigate(s[0], s[1], (int) n[3]);
        });
      } else if (type == BrowserProvider.EV_TASK || type == BrowserProvider.EV_WEB_TASK) {
        Mac.refuseTask(n[2]);
      } else {
        vm.framework.loopers.postMain(() -> {
          if (browser != null && browser.id() == id) event(type, n, s);
        });
      }
    }

    private void navigate(String to, String method, int flags) {
      if ((flags & BrowserProvider.GOES_MAIN) == 0 ||
          (flags & (BrowserProvider.GOES_FILE | BrowserProvider.GOES_HISTORY | BrowserProvider.GOES_NEW_WINDOW)) != 0) return;
      String scheme = scheme(to);
      if (scheme.equals("file") || scheme.equals("content")) return;
      Obj r = request(to, method, flags);
      if (client != null && method.equalsIgnoreCase("GET") &&
          (int) vm.call(client, "shouldOverrideUrlLoading", "(" + WEB + REQUEST + ")Z", peer, r) != 0) return;
      if (browser != owner) return; // The callback loaded another page or destroyed the view.
      if (to.equalsIgnoreCase("about:blank")) {
        load(to);
        return;
      }
      // A rejected page-initiated navigation leaves the current document usable.
      if (client != null) vm.call(client, "onPageStarted", "(" + WEB + S + "Landroid/graphics/Bitmap;)V", peer, to, null);
      if (browser == owner) refused(r, scheme);
      if (browser == owner && client != null) vm.call(client, "onPageFinished", "(" + WEB + S + ")V", peer, to);
    }

    // A stop and the normal finish can pass one another on the way to the
    // guest. Finish only the first, keeping whatever WebKit already drew.
    private void stopped() {
      if (!loading) return;
      loading = stopping = false;
      progress = 100;
      if (chrome != null) vm.call(chrome, "onProgressChanged", "(" + WEB + "I)V", peer, progress);
      if (browser == owner && client != null) vm.call(client, "onPageFinished", "(" + WEB + S + ")V", peer, address);
      updateBusy();
    }

    private void event(int type, long[] n, String[] s) {
      if (address == null) {
        if (type == BrowserProvider.EV_ERROR || type == BrowserProvider.EV_CRASHED) { closePage(); return; }
        if (type == BrowserProvider.EV_STATE && loading) return;
        if (type == BrowserProvider.EV_FINISHED) {
          loading = false;
          progress = 100;
          for (Script script : initialScripts) evaluateJavascript(script.source, script.callback);
          initialScripts.clear();
          updateBusy();
          return;
        }
      }
      switch (type) {
        case BrowserProvider.EV_STATE -> {
          if (loading) progress = (int) n[2];
          if (s.length > 0 && !s[0].isEmpty() && !s[0].equals(title)) {
            title = s[0];
            if (!loading && chrome != null) vm.call(chrome, "onReceivedTitle", "(" + WEB + S + ")V", peer, title);
          }
          if (loading && address != null && browser == owner && chrome != null)
            vm.call(chrome, "onProgressChanged", "(" + WEB + "I)V", peer, progress);
        }
        case BrowserProvider.EV_COMMITTED -> {
          // A text load visits the history URL but exposes its base in page
          // callbacks. The initial empty document contributes neither.
          if (address == null || client == null) return;
          vm.call(client, "doUpdateVisitedHistory", "(" + WEB + S + "Z)V", peer, url, reload ? 1 : 0);
          if (browser == owner && client != null)
            vm.call(client, "onPageCommitVisible", "(" + WEB + S + ")V", peer, address);
        }
        case BrowserProvider.EV_SIZE, BrowserProvider.EV_FINISHED -> {
          if (contentWidth != n[2] || contentHeight != n[3]) {
            contentWidth = (int) n[2];
            contentHeight = (int) n[3];
            updateScrollBounds();
            if (openHeight() || unboundedWidth) requestLayout();
          }
          if (type == BrowserProvider.EV_FINISHED && loading) {
            loading = stopping = false;
            updateDarkening();
            title = s.length > 1 && !s[1].isEmpty() ? s[1] : address;
            progress = 100;
            if (chrome != null) vm.call(chrome, "onProgressChanged", "(" + WEB + "I)V", peer, progress);
            if (chrome != null && browser == owner) vm.call(chrome, "onReceivedTitle", "(" + WEB + S + ")V", peer, title);
            if (client != null && browser == owner) vm.call(client, "onPageFinished", "(" + WEB + S + ")V", peer, address);
          }
        }
        case BrowserProvider.EV_STOPPED -> stopped();
        case BrowserProvider.EV_ERROR, BrowserProvider.EV_CRASHED -> {
          if (type == BrowserProvider.EV_ERROR && s.length > 1 &&
              (s[1].equals("NSURLErrorDomain") && n[2] == -999 || s[1].equals("WebKitErrorDomain") && n[2] == 102)) {
            stopped(); // window.stop() or a cancelled navigation
            return;
          }
          closePage();
          invalidate();
          String reason = s.length > 2 ? s[2] : "WebView failed";
          if (client != null) {
            error(request(address, "GET", BrowserProvider.GOES_MAIN), -1, reason);
            if (client != null) vm.call(client, "onPageFinished", "(" + WEB + S + ")V", peer, address);
          }
        }
        case BrowserProvider.EV_INPUT -> {
          var callback = inputCallbacks.remove(n[2]);
          if (n.length > 3) expectedPicture = Math.max(expectedPicture, n[3]);
          if (callback != null) callback.accept(message(s));
        }
        case BrowserProvider.EV_COPIED -> vm.call(clipboard(), "setText", "(Ljava/lang/CharSequence;)V", s[0]);
        case BrowserProvider.EV_SAME -> receivedPicture = Math.max(receivedPicture, n[2]);
        case BrowserProvider.EV_PAGE -> handlePageWatch(message(s));
        default -> { return; }
      }
      updateBusy();
    }
  }

  private static Map<String, Object> message(String[] s) {
    return s.length > 0 && s[0].startsWith("{") ? BrowserJson.parseObject(s[0]) : Map.of();
  }

  private void handlePageWatch(Map<String, Object> m) {
    if ("scroll".equals(m.get("k")) && intVal(m, "n", 0) >= scrollOrders) {
      maxScrollX = Math.round(floatVal(m, "mx", 0) * density());
      maxScrollY = Math.round(floatVal(m, "my", 0) * density());
      super.scrollTo(Math.round(floatVal(m, "x", 0) * density()), Math.round(floatVal(m, "y", 0) * density()));
    }
    // Focused editable field report
    if ("field".equals(m.get("k"))) {
      Map<String, Object> previous = focusedField;
      if (m.containsKey("t")) {
        focusedField = m;
        fieldText = m.get("text") instanceof String str ? str : "";
        selStart = Math.max(0, Math.min(fieldText.length(), intVal(m, "s", fieldText.length())));
        selEnd = Math.max(selStart, Math.min(fieldText.length(), intVal(m, "e", selStart)));
      } else {
        focusedField = null;
        fieldText = "";
        selStart = selEnd = 0;
      }
      if (!focused) return;
      boolean changed = previous == null || focusedField == null ? previous != focusedField
          : !java.util.Objects.equals(previous.get("i"), m.get("i"))
              || !java.util.Objects.equals(previous.get("t"), m.get("t"));
      if (changed) restartEditor();
      if (focusedField != null && (changed || Boolean.TRUE.equals(m.get("tap")))
          && Boolean.TRUE.equals(m.get("user")) && !"none".equals(m.get("m"))) vm.framework.keyboard(true);
    }
  }

  // Android still sees the same View when a new page or another HTML field takes over.
  private void restartEditor() {
    vm.framework.input.call("restartInput(Landroid/view/View;)V", new Object[] {peer});
    if (focusedField == null) vm.framework.keyboard(false);
  }

  // ---- Layout, visibility, focus & scrolling ----

  private void updateScrollBounds() {
    float d = density();
    maxScrollX = Math.max(0, Math.round(contentWidth * d) - width);
    maxScrollY = Math.max(0, Math.round(contentHeight * d) - height);
  }

  // A measured view that never had a window can be drawn into an app bitmap.
  // Once attached, a detached page stays hidden until its next attachment.
  private boolean drawPage() {
    return !paused && width > 0 && height > 0 && (!wasAttached || isShown());
  }

  // Let WebKit use a fixed layout viewport where the page decides the view
  // size. Otherwise a 100vh child plus a footer grows on every layout.
  private boolean openHeight() { return unboundedHeight || lp != null && lp.height == Lp.WRAP; }
  private int openWidth() { return unboundedWidth ? vm.framework.width : 0; }

  @Override void onMeasure(int ws, int hs) {
    if (!vm.offlineWebView || page != null) { super.onMeasure(ws, hs); return; }
    // A fillViewport ScrollView can follow an unbounded pass with an exact one.
    unboundedWidth |= mode(ws) == 0;
    unboundedHeight |= mode(hs) == 0;
    measureChildren(ws, hs);
    int w = mode(ws) == 0 ? (int) Math.ceil(contentWidth * density()) : size(ws);
    int h = (int) Math.ceil(contentHeight * density());
    setMeasuredDimension(w, resolveSizeAndState(h, hs, 0));
  }

  @Override void onSizeChanged(int w, int h, int oldW, int oldH) {
    super.onSizeChanged(w, h, oldW, oldH);
    updateScrollBounds();
    if (browser != null) resizePage(w, h);
  }

  @Override boolean setFrame(int l, int t, int r, int b) {
    boolean changed = super.setFrame(l, t, r, b);
    // Layout parameters can change while the measured size stays the same.
    if (browser != null && (sentOpenWidth != openWidth() || sentOpenHeight != openHeight())) resizePage(width, height);
    return changed;
  }

  private void resizePage(int w, int h) {
    sentOpenWidth = openWidth();
    sentOpenHeight = openHeight();
    painted = false;
    browser.resize(side(w), side(h), sentOpenWidth, sentOpenHeight, density());
    browser.shown(drawPage());
    updateBusy();
  }

  @Override void onDetachedFromWindow() {
    if (browser != null) {
      browser.shown(false);
      Mac.busy(browser.id(), loading || !evaluations.isEmpty());
    }
    super.onDetachedFromWindow();
  }

  @Override void onAttachedToWindow() {
    super.onAttachedToWindow();
    wasAttached = true;
    unboundedWidth = unboundedHeight = false;
    if (browser != null) {
      browser.shown(drawPage());
      updateBusy();
    }
  }

  @Override void onVisibilityChanged(View changed, int visibility) {
    super.onVisibilityChanged(changed, visibility);
    if (browser != null) {
      browser.shown(drawPage());
      updateBusy();
    }
  }

  @Override void onFocusChanged(boolean gain, int direction, Obj rect) {
    super.onFocusChanged(gain, direction, rect);
    if (browser != null) browser.focus(gain);
  }

  @Override void scrollTo(int x, int y) {
    int nx = Math.max(0, Math.min(maxScrollX, x));
    int ny = Math.max(0, Math.min(maxScrollY, y));
    super.scrollTo(nx, ny);
    pushScrollToPage(nx, ny);
  }

  private void pushScrollToPage(int xPx, int yPx) {
    if (browser == null) return;
    int order = ++scrollOrders;
    float d = density();
    callPage("window.apksimScrollTo?apksimScrollTo(" + (xPx / d) + "," + (yPx / d) + "," + order + "):window.scrollTo("
        + (xPx / d) + "," + (yPx / d) + ")", true, false, null);
  }

  @Override boolean canScrollVertically(int direction) {
    if (browser == null) return super.canScrollVertically(direction);
    return direction < 0 ? scrollY > 0 : scrollY < maxScrollY;
  }

  @Override boolean canScrollHorizontally(int direction) {
    if (browser == null) return super.canScrollHorizontally(direction);
    return direction < 0 ? scrollX > 0 : scrollX < maxScrollX;
  }

  boolean pageUp(boolean top) {
    if (browser == null) return false;
    int next = top ? 0 : Math.max(0, scrollY - Math.max(1, height - Math.round(24 * density())));
    if (next == scrollY) return false;
    scrollTo(scrollX, next);
    return true;
  }

  boolean pageDown(boolean bottom) {
    if (browser == null) return false;
    int next = bottom ? maxScrollY : Math.min(maxScrollY, scrollY + Math.max(1, height - Math.round(24 * density())));
    if (next == scrollY) return false;
    scrollTo(scrollX, next);
    return true;
  }

  void flingScroll(int vx, int vy) {
    if (browser == null) return;
    scrollTo(scrollX + vx / 4, scrollY + vy / 4);
  }

  // ---- Interactive Touch, Wheel, Keyboard & IME ----

  private void callPage(String script, boolean watch, boolean touch, java.util.function.Consumer<Map<String, Object>> cb) {
    if (browser == null) return;
    long token = ++this.token;
    inputCallbacks.put(token, cb);
    updateBusy();
    browser.call(token, script, watch, touch);
  }

  private String touchScript(int kind, Motion e, int index, float dx, float dy, boolean tap) {
    float d = density();
    StringBuilder b = new StringBuilder("window[").append(BrowserJson.quote(Mac.PAGE_KEY))
        .append("].touch(").append(kind).append(',').append(e.id(index)).append(",[");
    for (int i = 0; i < e.ids.length; i++) {
      if (i > 0) b.append(',');
      b.append('[').append(e.id(i)).append(',').append(e.x(i) / d).append(',').append(e.y(i) / d).append(']');
    }
    return b.append("],").append(dx / d).append(',').append(dy / d).append(',').append(tap).append(')').toString();
  }

  @Override boolean onTouchEvent(Motion event) {
    if (browser == null) return super.onTouchEvent(event);
    int action = event.masked();
    float x = event.x(), y = event.y();
    float slop = TOUCH_SLOP_DP * density();
    switch (action) {
      case 0 -> { // ACTION_DOWN
        if (!focused) requestFocus();
        fingerDown = true;
        moved = false;
        tapCandidate = true;
        fingerTaken = false;
        scrollMode = 0;
        downX = fromX = lastX = x;
        downY = fromY = lastY = y;
        doneX = doneY = 0;
        callPage(touchScript(0, event, 0, 0, 0, false), false, false, r -> {
          if (Boolean.TRUE.equals(r.get("p"))) fingerTaken = true;
          if (r.get("h") instanceof List<?> h && h.size() >= 2) {
            hitType = h.get(0) instanceof Number num ? num.intValue() : 0;
            hitExtra = h.get(1) == null ? null : h.get(1).toString();
          }
        });
      }
      case 2 -> { // ACTION_MOVE
        if (!fingerDown) return true;
        lastX = x;
        lastY = y;
        float dx = x - downX, dy = y - downY;
        float dist = (float) Math.hypot(dx, dy);
        if (!moved && dist > slop) {
          moved = true;
          tapCandidate = false;
          fromX = downX + dx * slop / dist;
          fromY = downY + dy * slop / dist;
        }
        if (!moved) return true;
        if (scrollMode == PAGE_SCROLL) applyDragScroll(x, y);
        callPage(touchScript(1, event, 0, x - fromX, y - fromY, false), false, false, r -> {
          if (scrollMode == 0) {
            int s = intVal(r, "s", 0);
            if (s != 0) {
              scrollMode = s;
              if (scrollMode == PAGE_SCROLL) applyDragScroll(lastX, lastY);
            } else if (Boolean.TRUE.equals(r.get("p"))) {
              fromX = lastX;
              fromY = lastY;
            }
          }
        });
      }
      case 1 -> { // ACTION_UP
        if (!fingerDown) return true;
        fingerDown = false;
        boolean doTap = tapCandidate && !fingerTaken;
        if (moved && scrollMode == PAGE_SCROLL) applyDragScroll(x, y);
        String script = touchScript(2, event, 0, 0, 0, doTap);
        long token = ++this.token;
        inputCallbacks.put(token, null);
        updateBusy();
        if (doTap) {
          browser.tap(token, script, x / density(), y / density());
        } else {
          browser.call(token, script, false, true);
        }
      }
      case 3 -> { // ACTION_CANCEL
        fingerDown = false;
        callPage(touchScript(3, event, 0, 0, 0, false), false, false, null);
      }
      default -> {}
    }
    return true;
  }

  private void applyDragScroll(float x, float y) {
    float dx = (x - fromX) - doneX;
    float dy = (y - fromY) - doneY;
    doneX = x - fromX;
    doneY = y - fromY;
    int stepX = Math.round(-dx), stepY = Math.round(-dy);
    if (stepX != 0 || stepY != 0) scrollTo(scrollX + stepX, scrollY + stepY);
  }

  @Override boolean onGenericMotionEvent(Motion event) {
    if (browser == null || event.masked() != 8) return super.onGenericMotionEvent(event); // ACTION_SCROLL
    int step = Math.round(48 * density());
    int dx = Math.round(event.scrollX * step);
    int dy = Math.round(-event.scrollY * step);
    if (dx != 0 || dy != 0) {
      scrollTo(scrollX + dx, scrollY + dy);
      return true;
    }
    return super.onGenericMotionEvent(event);
  }

  @Override boolean onCheckIsTextEditor() {
    return browser != null && focusedField != null;
  }

  @Override Object onCreateInputConnection(Obj info) {
    if (!onCheckIsTextEditor()) return null;
    BrowserProvider.Page owner = browser;
    if (info != null) {
      Beans.set(info, "inputType", "password".equals(focusedField.get("t")) ? 0xe1 : 0xa1);
      Beans.set(info, "imeOptions", 0x12000000); // NO_FULLSCREEN | NO_EXTRACT_UI
    }
    Obj conn = vm.valueObject(InputConnections.TYPE);
    conn.data = new Dynamic.Target() {
      @Override public boolean matches(String key) { return !key.startsWith("getClass(") && !Monitors.handles(key); }
      @Override public Object call(Vm vm, String key, Object[] words) {
        if (browser != owner) return 0;
        return switch (key) {
          case "beginBatchEdit()Z", "endBatchEdit()Z" -> 1;
          case "closeConnection()V" -> null;
          case "getSelectedText(I)Ljava/lang/CharSequence;" ->
              selEnd > selStart && selEnd <= fieldText.length() ? fieldText.substring(selStart, selEnd) : "";
          case "commitText(Ljava/lang/CharSequence;I)Z" -> {
            String text = words[1] == null ? "" : words[1].toString();
            if ("\n".equals(text)) {
              sendKey(true, 66, "\r", 0, false, "@insertNewline:");
              sendKey(false, 66, "\r", 0, false, "");
            } else {
              sendText(BrowserProvider.TEXT_INSERT, text, 0, 0);
            }
            yield 1;
          }
          case "setComposingText(Ljava/lang/CharSequence;I)Z" -> {
            String text = words[1] == null ? "" : words[1].toString();
            sendText(BrowserProvider.TEXT_COMPOSE, text, -1, 0);
            yield 1;
          }
          case "finishComposingText()Z" -> {
            sendText(BrowserProvider.TEXT_KEEP, "", 0, 0);
            yield 1;
          }
          case "deleteSurroundingText(II)Z", "deleteSurroundingTextInCodePoints(II)Z" -> {
            int before = Math.max(0, (int) words[1]);
            int after = Math.max(0, (int) words[2]);
            callPage("window.apksimDelete?apksimDelete(" + before + "," + after + "):''", true, false, null);
            yield 1;
          }
          case "performEditorAction(I)Z" -> {
            sendKey(true, 66, "\r", 0, false, "@insertNewline:");
            sendKey(false, 66, "\r", 0, false, "");
            yield 1;
          }
          default -> 0;
        };
      }
    };
    return conn;
  }

  private void sendText(int what, String text, int start, int len) {
    if (browser == null) return;
    long token = ++this.token;
    inputCallbacks.put(token, null);
    updateBusy();
    browser.text(token, what, text, start, len);
  }

  private void sendKey(boolean down, int androidCode, String text, int meta, boolean repeat, String command) {
    if (browser == null) return;
    int macCode = mapKeyCode(androidCode);
    int mods = mapModifiers(meta);
    long token = ++this.token;
    inputCallbacks.put(token, null);
    updateBusy();
    browser.key(token, down, macCode, text, mods, repeat, command, "");
  }

  private Object clipboard() {
    return vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "clipboard");
  }

  private String pasteText() {
    Object text = vm.call(clipboard(), "getText", "()Ljava/lang/CharSequence;");
    return text == null ? "" : (String) vm.call(text, "toString", "()Ljava/lang/String;");
  }

  @Override boolean onKeyDown(int code, Keys e) {
    BrowserProvider.Page owner = browser;
    if (owner == null || e.isSystem()) return super.onKeyDown(code, e);
    if (client != null && (int) vm.call(client, "shouldOverrideKeyEvent", "(" + WEB + Keys.TYPE + ")Z", peer, e.peer) != 0) {
      return false;
    }
    if (browser != owner) return true; // The client replaced the page.
    if (e.isCtrlPressed()) {
      String cmd = switch (code) {
        case 29 -> "SelectAll"; // KEYCODE_A
        case 31 -> "Copy";      // KEYCODE_C
        case 52 -> "Cut";       // KEYCODE_X
        case 50 -> "Paste";     // KEYCODE_V
        case 54 -> "Undo";      // KEYCODE_Z
        case 53 -> "Redo";      // KEYCODE_Y
        default -> null;
      };
      if (cmd != null) {
        // Only paste may read the guest clipboard. Coercing a clip to text can
        // run app code, so don't send its result to a replacement document.
        String clip = cmd.equals("Paste") ? pasteText() : null;
        if (browser != owner) return true;
        long token = ++this.token;
        inputCallbacks.put(token, null);
        updateBusy();
        owner.command(token, cmd, clip);
        return true;
      }
    }
    String text = keyText(code, e);
    String cmd = keyCommand(code, text);
    sendKey(true, code, text, e.meta, e.repeat > 0, cmd);
    return true;
  }

  @Override boolean onKeyUp(int code, Keys e) {
    if (browser == null || e.isSystem()) return super.onKeyUp(code, e);
    String text = keyText(code, e);
    sendKey(false, code, text, e.meta, false, "");
    return true;
  }

  private static String keyText(int code, Keys e) {
    return switch (code) {
      case 66, 160 -> "\r";    // ENTER
      case 67 -> "\u007f";     // DEL (Backspace)
      case 112 -> "\uf728";    // FORWARD_DEL
      case 61 -> "\t";         // TAB
      case 111 -> "\u001b";    // ESCAPE
      case 19 -> "\uf700";     // DPAD_UP
      case 20 -> "\uf701";     // DPAD_DOWN
      case 21 -> "\uf702";     // DPAD_LEFT
      case 22 -> "\uf703";     // DPAD_RIGHT
      default -> {
        int ch = e.getUnicodeChar();
        yield ch > 0 ? Character.toString((char) ch) : "";
      }
    };
  }

  private static String keyCommand(int code, String text) {
    return switch (code) {
      case 66, 160 -> "@insertNewline:";
      case 67 -> "@deleteBackward:";
      case 112 -> "@deleteForward:";
      case 61 -> "@insertTab:";
      case 19 -> "@moveUp:";
      case 20 -> "@moveDown:";
      case 21 -> "@moveLeft:";
      case 22 -> "@moveRight:";
      default -> text;
    };
  }

  private static int mapKeyCode(int androidCode) {
    return switch (androidCode) {
      case 66, 160 -> 36;  // Return
      case 67 -> 51;       // Backspace
      case 112 -> 117;     // Forward delete
      case 61 -> 48;       // Tab
      case 111 -> 53;      // Escape
      case 62 -> 49;       // Space
      case 19 -> 126;      // Up
      case 20 -> 125;      // Down
      case 21 -> 123;      // Left
      case 22 -> 124;      // Right
      default -> 0;
    };
  }

  private static int mapModifiers(int meta) {
    int out = 0;
    if ((meta & 1) != 0) out |= 1 << 17;      // Shift
    if ((meta & 0x1000) != 0) out |= 1 << 18; // Control
    if ((meta & 2) != 0) out |= 1 << 19;      // Alt/Option
    if ((meta & 0x10000) != 0) out |= 1 << 20;// Meta/Command
    return out;
  }

  private static int intVal(Map<String, Object> m, String key, int fallback) {
    Object v = m.get(key);
    return v instanceof Number n ? n.intValue() : fallback;
  }

  private static float floatVal(Map<String, Object> m, String key, float fallback) {
    Object v = m.get(key);
    return v instanceof Number n ? n.floatValue() : fallback;
  }

  private void load(String next) {
    if (next == null) return;
    if (vm.offlineWebView && next.startsWith("file:///")) {
      // Record where the bytes came from. A file-looking history URL on a
      // loadDataWithBaseURL document must never trigger a guest file read.
      load(new Entry(next, next, null, true));
      return;
    }
    String[] parts = next.startsWith("data:text/") ? next.substring(5).split(",", 2) : null;
    String html = parts != null && parts.length == 2 ? markup(decode(parts[1]), parts[0], parts[0].endsWith(";base64") ? "base64" : null)
        : textResult(vm.callStatic(TEXT, "read", "(Landroid/content/Context;" + S + ")" + S, context, next));
    load(new Entry(next, next, html));
  }
  private String markup(String data, String mime, String encoding) {
    return textResult(vm.callStatic(TEXT, "data", "(" + S + S + S + ")" + S, data, mime, encoding));
  }
  // The kit constructs a guest String from bytes when decoding Base64 or reading a file.
  private static String textResult(Object result) {
    return (String) (result instanceof Obj value ? value.data : result);
  }
  /** The percent signs of a data URL. Text that is not one is left as it is. */
  private static String decode(String s) {
    if (s.indexOf('%') < 0) return s;
    java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
    for (int i = 0; i < s.length();) {
      int code = s.charAt(i) == '%' && i + 2 < s.length() ? digits(s, i + 1) : -1;
      if (code >= 0) { out.write(code); i += 3; continue; }
      int end = s.offsetByCodePoints(i, 1);
      out.writeBytes(s.substring(i, end).getBytes(java.nio.charset.StandardCharsets.UTF_8));
      i = end;
    }
    return out.toString(java.nio.charset.StandardCharsets.UTF_8);
  }
  private static int digits(String s, int i) {
    int a = Character.digit(s.charAt(i), 16), b = Character.digit(s.charAt(i + 1), 16);
    return a < 0 || b < 0 ? -1 : a * 16 + b;
  }
  private void load(Entry next) { load(next, "GET"); }
  private void load(Entry next, String method) {
    boolean sameFile = next.file && at >= 0 && history.get(at).file && next.url.equals(url);
    while (history.size() > at + 1) history.remove(history.size() - 1);
    history.add(next);
    at++;
    go(sameFile, method);
  }
  private boolean current(long generation) { return !destroyed && generation == navigation; }
  private void go() { go(false); }
  private void go(boolean reload) { go(reload, "GET"); }
  private void go(boolean reload, String method) {
    // Refused loads have no native page to identify them. Even a reload of
    // the same history entry supersedes the previous callback sequence.
    long generation = ++navigation;
    WebControllers.navigation(vm);
    Entry entry = history.get(at);
    url = entry.url;
    String page = entry.base == null || entry.base.isEmpty() ? url : entry.base;
    closePage();
    if (!current(generation)) return;
    String html = entry.file ? textResult(vm.callStatic(TEXT, "read", "(Landroid/content/Context;" + S + ")" + S, context, entry.url)) : entry.html;
    if (vm.offlineWebView && (html != null || page.equalsIgnoreCase("about:blank"))) {
      showHtml(page, html == null ? "<!doctype html><body></body>" : html, entry.base, reload && entry.file);
      return;
    }
    if (vm.offlineWebView) {
      empty = false;
      title = UNAVAILABLE;
      invalidate();
      vm.framework.loopers.postMain(() -> {
        if (!current(generation)) return;
        if (client != null) vm.call(client, "onPageStarted", "(" + WEB + S + "Landroid/graphics/Bitmap;)V", peer, page, null);
        if (!current(generation)) return;
        refused(request(page, method, BrowserProvider.GOES_MAIN), scheme(page));
        if (!current(generation)) return;
        if (client != null) vm.call(client, "onPageFinished", "(" + WEB + S + ")V", peer, page);
        if (current(generation) && chrome != null) vm.call(chrome, "onReceivedTitle", "(" + WEB + S + ")V", peer, title);
      });
      return;
    }
    boolean shown = html != null && (int) vm.callStatic(TEXT, "shows", "(" + S + ")Z", html) != 0, blank = page.equals("about:blank") && html == null;
    title = shown ? textResult(vm.callStatic(TEXT, "title", "(" + S + ")" + S, html)) : page;
    if (title == null) title = page;
    if (this.page != null) { removeView(this.page); this.page = null; }
    if (shown) {
      this.page = (View) ((Obj) vm.callStatic(TEXT, "show", "(" + WEB + S + S + "I)Landroid/view/View;", peer, html, entry.base, color)).data;
      Lp all = make();
      all.width = all.height = Lp.MATCH;
      addView(this.page, 0, all);
    } else if (!blank) System.err.println("W/apksim: " + REASON + ": " + page.substring(0, Math.min(200, page.length())));
    empty = blank;
    invalidate();
    String name = title;
    vm.framework.loopers.postMain(() -> {
      if (!current(generation)) return;
      if (client != null) vm.call(client, "onPageStarted", "(" + WEB + S + "Landroid/graphics/Bitmap;)V", peer, page, null);
      if (!current(generation)) return;
      if (chrome != null) vm.call(chrome, "onProgressChanged", "(" + WEB + "I)V", peer, 100);
      if (!current(generation)) return;
      if (chrome != null && shown) vm.call(chrome, "onReceivedTitle", "(" + WEB + S + ")V", peer, name);
      if (current(generation) && client != null) {
        if (!shown && !blank) vm.call(client, "onReceivedError", "(" + WEB + "I" + S + S + ")V", peer, -1, REASON, page);
        if (!current(generation) || client == null) return;
        vm.call(client, "onPageFinished", "(" + WEB + S + ")V", peer, page);
      }
    });
  }
  private boolean empty = true;
  void loadUrl(String u) {
    if (u != null && u.startsWith("javascript:")) evaluateJavascript(decode(u.substring(11)), null);
    else load(u);
  }
  void loadUrl(String u, Object headers) { loadUrl(u); }
  void postUrl(String u, byte[] body) {
    if (vm.offlineWebView && u != null && (scheme(u).equals("http") || scheme(u).equals("https")))
      load(new Entry(u, u, null), "POST");
    else load(u);
  }
  void loadData(String data, String mime, String encoding) { load(new Entry("data:" + mime + "," + data, null, markup("base64".equals(encoding) ? data : decode(data), mime, encoding))); }
  void loadDataWithBaseURL(String base, String data, String mime, String encoding, String was) { load(new Entry(was == null || was.isEmpty() ? "about:blank" : was, base, markup(data, mime, null))); }
  void evaluateJavascript(String script, Object callback) {
    evaluated = true;
    // Before the first navigation the view already has an empty JavaScript document. Its
    // creation neither inserts history nor notifies the application's page clients.
    if (vm.offlineWebView && !destroyed && at < 0 && script != null &&
        (int) Beans.value(getSettings(), "JavaScriptEnabled", "Z") != 0) {
      if (browser == null) showHtml(null, "<!doctype html><body></body>", null, false);
      if (loading) {
        initialScripts.add(new Script(script, callback));
        return;
      }
    }
    if (browser != null && scriptEnabled && script != null) {
      if (callback == null) {
        browser.evaluate(script, false, null);
        return;
      }
      long request = ++token;
      evaluations.put(request, callback);
      updateBusy();
      browser.evaluate(script, false, json -> vm.framework.loopers.postMain(() -> {
        Object waiting = evaluations.remove(request);
        if (waiting == null) return; // A replacement document already ended this request.
        updateBusy();
        vm.call(waiting, "onReceiveValue", "(Ljava/lang/Object;)V", json);
      }));
      return;
    }
    answerNull(callback);
  }
  private void answerNull(Object callback) {
    if (callback != null) vm.framework.loopers.postMain(() -> {
      if (!destroyed) vm.call(callback, "onReceiveValue", "(Ljava/lang/Object;)V", "null");
    });
  }
  Object[] createWebMessageChannel() {
    return (Object[]) vm.callStatic("Landroid/webkit/WebMessagePort;", "pair", "()[Landroid/webkit/WebMessagePort;");
  }

  void addJavascriptInterface(Object o, String name) {
    if (vm.offlineWebView && o instanceof Obj target && !destroyed) bridge.add(name, target);
  }
  void removeJavascriptInterface(String name) { bridge.remove(name); }
  void setWebViewClient(Obj v) { client = v; }
  Obj getWebViewClient() { return client; }
  void setWebChromeClient(Obj v) { chrome = v; }
  Obj getWebChromeClient() { return chrome; }
  void setDownloadListener(Object v) {}
  private Object finds;
  void setFindListener(Object v) { finds = v; }
  String getUrl() { return url; }
  String getOriginalUrl() { return url; }
  String getTitle() { return title; }
  Obj getFavicon() { return null; }
  int getProgress() { return progress; }
  int getContentHeight() { return contentHeight; }
  float getScale() { return density(); }
  boolean canGoBack() { return at > 0; }
  boolean canGoForward() { return at < history.size() - 1; }
  boolean canGoBackOrForward(int n) { return at + n >= 0 && at + n < history.size(); }
  void goBack() { if (canGoBack()) { at--; go(); } }
  void goForward() { if (canGoForward()) { at++; go(); } }
  void goBackOrForward(int n) { if (canGoBackOrForward(n)) { at += n; go(); } }
  void reload() { if (at >= 0) go(true); }
  void stopLoading() {
    if (browser == null || !loading || stopping || at < 0) return;
    stopping = true;
    browser.stop(++token, true);
  }
  void clearCache(boolean files) {}
  void clearHistory() { if (at >= 0) { Entry now = history.get(at); history.clear(); history.add(now); at = 0; } }
  void clearFormData() {}
  void clearMatches() {}
  void clearSslPreferences() {}
  void freeMemory() {}
  void destroy() {
    destroyed = true;
    closePage();
    bridge.clear();
    if (bridgeThread != null) vm.call(bridgeThread, "quitSafely", "()Z");
    client = chrome = null;
  }
  void onPause() { paused = true; if (browser != null) browser.shown(false); updateBusy(); }
  void onResume() { paused = false; if (browser != null) browser.shown(drawPage()); updateBusy(); }
  void pauseTimers() {}
  void resumeTimers() {}
  boolean zoomIn() { return false; }
  boolean zoomOut() { return false; }
  void setInitialScale(int v) {}
  void setNetworkAvailable(boolean v) {}
  void setRendererPriorityPolicy(int p, boolean waive) {}
  void setHorizontalScrollbarOverlay(boolean v) {}
  void setVerticalScrollbarOverlay(boolean v) {}
  static void setWebContentsDebuggingEnabled(boolean v) {}
  static void setDataDirectorySuffix(String v) {}
  @Override void setBackgroundColor(int c) { color = c; invalidate(); }
  @Override void onDraw(Obj canvas) {
    GuestCanvas c = (GuestCanvas) canvas.data;
    if (c.dry && !c.recordingView()) return;
    c.draw(new java.awt.Rectangle(scrollX, scrollY, width, height), new GuestCanvas.Ink(color));
    if (c.recordingView()) {
      BufferedImage frame = picture;
      if (frame != null) c.image(frame, new java.awt.Rectangle(frame.getWidth(), frame.getHeight()),
          new java.awt.Rectangle(scrollX, scrollY, width, height), null);
      return;
    }
    if (browser != null) {
      if (picture != null) c.host(g -> g.drawImage(picture, scrollX, scrollY, width, height, null));
      return;
    }
    if (empty || page != null) return;
    c.host(g -> {
      g.setColor(new java.awt.Color(0x757575));
      g.setFont(new java.awt.Font(java.awt.Font.SANS_SERIF, java.awt.Font.PLAIN, 28));
      var m = g.getFontMetrics();
      int y = Math.min(height / 2, 240);
      for (String line : new String[]{vm.offlineWebView ? UNAVAILABLE : "Web page (not shown: no WebView in this engine)", url}) {
        while (line.length() > 8 && m.stringWidth(line) > width - 48) line = line.substring(0, line.length() - 4) + "\u2026";
        g.drawString(line, Math.max(24, (width - m.stringWidth(line)) / 2), y);
        y += 48;
      }
    });
  }
  @Override Object getAccessibilityClassName() { return "android.webkit.WebView"; }
}
