package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.dex.DexFile.FieldRef;
import dev.apksim.net.BrowserJson;
import dev.apksim.webview.BrowserProvider;
import dev.apksim.webview.Mac;
import dev.apksim.webview.PageTexts;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * android.webkit.WebView. Opted-in macOS WebKit handles local, intercepted, and online pages via
 * BrowserProvider + WebRequests + WebTransport. Without --webview, plain markup shows its text
 * (kit's WebText) and other pages report an error.
 */
final class Web extends Box.Absolute {
  private static final String WEB = "Landroid/webkit/WebView;", REASON = "WebView pages are not supported by the ART engine";
  private static final String REQUEST = "Landroid/webkit/WebResourceRequest;", ERROR = "Landroid/webkit/WebResourceError;";
  private static final String RESPONSE = "Landroid/webkit/WebResourceResponse;", CLIENT = "Landroid/webkit/WebViewClient;";
  private static final String LIST = "Landroid/webkit/WebBackForwardList;", ITEM = "Landroid/webkit/WebHistoryItem;";
  private static final String TEXT = "Lcom/android/internal/WebText;", S = "Ljava/lang/String;";
  private static final String COOKIES = "Landroid/webkit/CookieManager;";
  private static final String STORAGE = "Landroid/webkit/WebStorage;", LOCATIONS = "Landroid/webkit/GeolocationPermissions;";
  private static final String STATE_KEY = "WEBVIEW_CHROMIUM_STATE";
  static final String GLUE = "Lorg/chromium/support_lib_glue/SupportLibReflectionUtil;";
  private static final long LOST_NANOS = 5_000_000_000L;
  private static final Pattern BAD_HEADER = Pattern.compile("[\\x00\r\n]");
  private static final Pattern WRITTEN = Pattern.compile("(?is)(https?)://([^/?#]*)(.*)");
  private static long posts = 1L << 40;

  private Obj settings;
  private volatile Obj client;
  private Obj chrome;
  private Object downloads, finds;
  private String url, title = "", documentTitle = "";
  private final ArtJsBridge bridge;
  private final WebInput webInput;
  private final WebField webField;
  private final WebSockets webSockets;
  private final WebMessages webMessages;
  private final WebServiceWorkers webServiceWorkers;
  private final WebIcons webIcons = new WebIcons(this);
  private final WebHistory webHistory = new WebHistory();
  private final List<Entry> textHistory = new ArrayList<>();
  private int at = -1, color = 0xffffffff;
  private String titleHeard;    // the last onReceivedTitle there was
  private boolean reloaded;     // the page there, which says its title again only if it is another
  private String instead;       // the javascript: base of the app's text, which WebKit has at about:blank
  private Obj icon;

  Web(Vm vm, Obj peer) {
    super(vm, peer);
    skipDraw = false;
    bridge = new ArtJsBridge(vm);
    webInput = new WebInput(this);
    webField = new WebField(this);
    webSockets = new WebSockets(this);
    webMessages = new WebMessages(this);
    webServiceWorkers = new WebServiceWorkers(this);
  }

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
    Hosts.host("Landroid/webkit/JsResult;", JsDialogResult.class);
    Hosts.host("Landroid/webkit/JsPromptResult;", JsDialogResult.class);
  }

  private static final String JS_RESULT = "Landroid/webkit/JsResult;";
  private static final String JS_PROMPT_RESULT = "Landroid/webkit/JsPromptResult;";

  private JsDialogResult dialog;
  private boolean within;

  static final class JsDialogResult implements Hosts.Attached {
    private Web web;
    private Obj fallback;
    private final Obj peer;
    private final BrowserProvider.Page owner;
    private final long callId;
    private final boolean isPrompt;
    private final String defaultValue;
    private final java.util.concurrent.atomic.AtomicBoolean answered = new java.util.concurrent.atomic.AtomicBoolean();

    JsDialogResult(Web web, Obj peer, BrowserProvider.Page owner, long callId, boolean isPrompt, String defaultValue) {
      this.web = web;
      this.peer = peer;
      this.owner = owner;
      this.callId = callId;
      this.isPrompt = isPrompt;
      this.defaultValue = defaultValue;
    }

    @Override public Obj peer() { return peer; }

    void confirm() { confirm(isPrompt ? defaultValue : ""); }
    void confirm(String result) { answer(result == null ? "" : result); }
    void cancel() { answer(null); }

    private void answer(String value) {
      if (!answered.compareAndSet(false, true)) return;
      Web view = web;
      web = null;
      if (owner != null && callId != 0) owner.answerBridge(callId, value);
      if (view.vm.threads.isMain()) view.answered(this);
      else view.vm.framework.loopers.postMain(() -> view.answered(this));
    }
  }

  private void answered(JsDialogResult result) {
    if (dialog != result) return;
    dialog = null;
    if (result.fallback != null) {
      vm.call(result.fallback, "dismiss", "()V");
      result.fallback = null;
    }
    if (!inputCallbacks.isEmpty()) lastInputSentAt = System.nanoTime();
    updateBusy();
  }

  private void dismissDialog() {
    if (dialog != null) dialog.cancel();
  }

  // ---- Request / Error / Settings / History / HitTest hosts ----

  private record Request(Obj peer, String address, String method, int flags, Map<String, String> headers) implements Hosts.Attached {
    Obj getUrl() { return GuestUri.parse(address); }
    String getMethod() { return method; }
    boolean isForMainFrame() { return (flags & BrowserProvider.GOES_MAIN) != 0; }
    boolean hasGesture() { return (flags & BrowserProvider.GOES_GESTURE) != 0; }
    boolean isRedirect() { return (flags & BrowserProvider.GOES_REDIRECT) != 0; }
    Map<String, String> getRequestHeaders() { return headers; }
  }

  private record Failure(Obj peer, int code, String description) implements Hosts.Attached {
    int getErrorCode() { return code; }
    CharSequence getDescription() { return description; }
  }

  Obj makeRequest(String address, String method, int flags, Map<String, String> headers) {
    return request(address, method, flags, headers);
  }

  private Obj request(String address, String method, int flags, Map<String, String> headers) {
    Obj r = vm.allocate(REQUEST);
    r.data = new Request(r, address, method, flags, headers == null ? new HashMap<>() : headers);
    return r;
  }

  private void error(Obj request, int code, String description) {
    if (client == null) return;
    Obj failure = vm.allocate(ERROR);
    failure.data = new Failure(failure, code, description);
    vm.call(client, "onReceivedError", "(" + WEB + REQUEST + ERROR + ")V", peer, request, failure);
  }

  static final class Settings implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private java.lang.ref.WeakReference<Web> view;
    private volatile boolean darkeningAllowed;
    boolean isAlgorithmicDarkeningAllowed() { return darkeningAllowed; }
    void setAlgorithmicDarkeningAllowed(boolean allowed) {
      darkeningAllowed = allowed;
      Web web = view == null ? null : view.get();
      BrowserProvider.Page owner = web == null ? null : web.browser;
      if (owner == null) return;
      if (vm.threads.isMain()) web.updateDarkening();
      else vm.framework.loopers.postMain(() -> {
        if (web.browser == owner) web.updateDarkening();
      });
    }
    Settings(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static String getDefaultUserAgent(Vm vm, Obj context) {
      String release = strVal(vm.callField("Landroid/os/Build$VERSION;", "RELEASE", "Ljava/lang/String;"), "17");
      String model = strVal(vm.callField("Landroid/os/Build;", "MODEL", "Ljava/lang/String;"), "apksim Phone");
      String id = strVal(vm.callField("Landroid/os/Build;", "ID", "Ljava/lang/String;"), "ART");
      float density = Math.max(1f, vm.framework.dpi / 160f);
      int swDp = Math.round(Math.min(vm.framework.width, vm.framework.height) / density);
      return "Mozilla/5.0 (Linux; Android " + release + "; " + model + " Build/" + id
          + "; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/" + Mac.CHROMIUM
          + (swDp < 600 ? " Mobile" : "") + " Safari/537.36";
    }
    private static String strVal(Object o, String fallback) { return o instanceof String s && !s.isEmpty() ? s : fallback; }
  }

  static final class Pages implements Hosts.Attached {
    private final Vm vm;
    private final Obj peer;
    private List<WebHistory.Snapshot> all;
    private int at;
    Pages(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    private Obj of(List<WebHistory.Snapshot> all, int at) { this.all = all; this.at = at; return peer; }
    int getSize() { return all.size(); }
    int getCurrentIndex() { return at; }
    Obj getCurrentItem() { return getItemAtIndex(at); }
    Obj getItemAtIndex(int i) {
      if (i < 0 || i >= all.size()) return null;
      WebHistory.Snapshot s = all.get(i);
      Obj o = vm.allocate(ITEM);
      Page p = new Page(vm, o);
      p.url = s.url();
      p.original = s.original();
      p.title = s.title();
      o.data = p;
      return o;
    }
  }

  static final class Page implements Hosts.Attached {
    private final Obj peer;
    private String url, original, title;
    Page(Vm vm, Obj peer) { this.peer = peer; }
    @Override public Obj peer() { return peer; }
    int getId() { return -1; }
    String getUrl() { return url; }
    String getOriginalUrl() { return original != null ? original : url; }
    String getTitle() { return title != null ? title : url; }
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
    h.type = webInput.hitType;
    h.extra = webInput.hitExtra;
    o.data = h;
    return o;
  }

  Obj getSettings() {
    if (settings == null) {
      settings = vm.allocate("Landroid/webkit/WebSettings;");
      Settings data = new Settings(vm, settings);
      data.view = new java.lang.ref.WeakReference<>(this);
      settings.data = data;
      int target = vm.framework.targetSdk();
      Beans.set(settings, "AllowContentAccess", 1);
      Beans.set(settings, "AllowFileAccess", vm.framework.manifest == null || target < 30 ? 1 : 0);
      Beans.set(settings, "AllowFileAccessFromFileURLs", target < 16 ? 1 : 0);
      Beans.set(settings, "AllowUniversalAccessFromFileURLs", target < 16 ? 1 : 0);
      Beans.set(settings, "MixedContentMode", target < 21 ? 0 : 1);
      Beans.set(settings, "CacheMode", -1);
      Beans.set(settings, "DefaultTextEncodingName", "UTF-8");
      Beans.set(settings, "SupportZoom", 1);
    }
    return settings;
  }

  static Object setting(Vm vm, Obj self, String name, String desc, Object[] a) {
    if (name.startsWith("set") && a.length == 1) { Beans.set(self, name.substring(3), a[0]); return null; }
    if (name.equals("getUserAgentString")) { Object own = Beans.value(self, "UserAgentString", "Ljava/lang/String;"); return own != null ? own : Settings.getDefaultUserAgent(vm, null); }
    if (name.equals("supportMultipleWindows") && a.length == 0) return Beans.value(self, "SupportMultipleWindows", "Z");
    if (name.equals("supportZoom") && a.length == 0) return Beans.value(self, "SupportZoom", "Z");
    if ((name.startsWith("get") || name.startsWith("is")) && a.length == 0) return Beans.value(self, name.substring(name.startsWith("is") ? 2 : 3), desc.substring(desc.indexOf(')') + 1));
    return Hosts.NONE;
  }

  boolean allowFileAccess() { return (int) Beans.value(getSettings(), "AllowFileAccess", "Z") != 0; }
  boolean allowContentAccess() { return (int) Beans.value(getSettings(), "AllowContentAccess", "Z") != 0; }
  boolean blockNetworkLoads() { return (int) Beans.value(getSettings(), "BlockNetworkLoads", "Z") != 0; }
  int mixedContentMode() { return (int) Beans.value(getSettings(), "MixedContentMode", "I"); }
  int cacheMode() { return (int) Beans.value(getSettings(), "CacheMode", "I"); }
  private boolean allowFileFromFile() { return (int) Beans.value(getSettings(), "AllowFileAccessFromFileURLs", "Z") != 0; }
  private boolean allowUniversalFromFile() { return (int) Beans.value(getSettings(), "AllowUniversalAccessFromFileURLs", "Z") != 0; }
  private boolean jsEnabled() { return (int) Beans.value(getSettings(), "JavaScriptEnabled", "Z") != 0; }
  private boolean jsCanOpenWindows() { return (int) Beans.value(getSettings(), "JavaScriptCanOpenWindowsAutomatically", "Z") != 0; }
  String userAgent() { return (String) setting(vm, getSettings(), "getUserAgentString", "()" + S, new Object[0]); }
  private String defaultEncoding() {
    Object v = Beans.value(getSettings(), "DefaultTextEncodingName", S);
    return v instanceof String s && !s.isEmpty() ? s : "UTF-8";
  }

  // ---- Profiles, Storage, Locations, Cookies ----

  private Obj profile, profileCookies;
  private boolean evaluated;

  static Object[] managers(Vm vm, String key) {
    if (key == null) return new Object[]{vm.callStatic(COOKIES, "getInstance", "()" + COOKIES),
        WebControllers.Workers.getInstance(vm), Storage.getInstance(vm), Locations.getInstance(vm)};
    Obj jar = vm.construct(COOKIES, "(" + S + ")V", key);
    long id = Mac.nextProfile();
    Beans.set(jar, "apksimStore", id);
    return new Object[]{jar, new WebControllers.Workers(vm).peer, new Storage(vm, id).peer, new Locations(vm).peer};
  }

  static long store(Object jar) { return jar == null ? 0 : (long) Beans.value((Obj) jar, "apksimStore", "J"); }

  long profileId() { return store(profileCookies); }

  WebControllers.Workers serviceWorkers() {
    if (profile != null) {
      Obj sw = (Obj) vm.call(profile, "workers", "()Landroid/webkit/ServiceWorkerController;");
      if (sw != null && sw.data instanceof WebControllers.Workers w) return w;
    }
    return (WebControllers.Workers) WebControllers.Workers.getInstance(vm).data;
  }

  Obj profile(String name) {
    if (destroyed || name != null && (profile != null || evaluated || loads != 0 || at >= 0 || browser != null))
      throw new Vm.Thrown(new IllegalStateException("WebView destroyed or already has a profile"));
    if (profile == null) {
      profile = (Obj) vm.callStatic(GLUE, "get", "(" + S + "Z)Lorg/chromium/support_lib_glue/SupportLibReflectionUtil$Profile;",
          name == null ? "Default" : name, 1);
      profileCookies = (Obj) vm.call(profile, "cookies", "()" + COOKIES);
    }
    return profile;
  }

  private Object cookieJar() {
    return profileCookies == null ? vm.callStatic(COOKIES, "getInstance", "()" + COOKIES) : profileCookies;
  }

  private void attachCookies() {
    Mac.attach(vm, () -> vm.clockOffset, store(profileCookies));
    vm.call(cookieJar(), "attachPages", "()V");
  }

  String cookieFor(String targetUrl) {
    Object jar = cookieJar();
    if ((int) vm.call(jar, "acceptCookie", "()Z") == 0) return null;
    return (String) vm.call(jar, "getCookie", "(" + S + ")" + S, targetUrl);
  }

  void keepCookie(String targetUrl, String setCookie) {
    Object jar = cookieJar();
    if ((int) vm.call(jar, "acceptCookie", "()Z") == 0) return;
    vm.call(jar, "setCookie", "(" + S + S + ")V", targetUrl, setCookie);
  }

  static final class Storage implements Hosts.Peer {
    final Obj peer;
    private final Vm vm;
    private final long profileId;
    Storage(Vm vm) { this(vm, 0L); }
    Storage(Vm vm, long profileId) {
      this.vm = vm;
      this.profileId = profileId;
      peer = vm.allocate(STORAGE);
      peer.data = this;
    }
    static Obj getInstance(Vm vm) { return vm.state(Storage.class, Storage::new).peer; }
    void getOrigins(Object callback) { vm.call(callback, "onReceiveValue", "(Ljava/lang/Object;)V", new HashMap<>()); }
    void getUsageForOrigin(String origin, Object callback) { vm.call(callback, "onReceiveValue", "(Ljava/lang/Object;)V", Interpreter.boxed(0L)); }
    void getQuotaForOrigin(String origin, Object callback) { getUsageForOrigin(origin, callback); }
    void setQuotaForOrigin(String origin, long quota) {}
    void deleteOrigin(String origin) { WebServiceWorkers.registry(vm).clearCaches(profileId, origin); }
    void deleteAllData() {
      WebServiceWorkers.registry(vm).clearCaches(profileId);
      Mac.clearStorage(vm, profileId);
    }
  }

  static final class Locations implements Hosts.Peer {
    final Obj peer;
    private final Vm vm;
    private final Set<String> allowed = new HashSet<>();
    Locations(Vm vm) { this.vm = vm; peer = vm.allocate(LOCATIONS); peer.data = this; }
    static Obj getInstance(Vm vm) { return vm.state(Locations.class, Locations::new).peer; }
    void allow(String origin) { allowed.add(origin); }
    void clear(String origin) { allowed.remove(origin); }
    void clearAll() { allowed.clear(); }
    void getAllowed(String origin, Object callback) { vm.call(callback, "onReceiveValue", "(Ljava/lang/Object;)V", Interpreter.boxed(allowed.contains(origin))); }
    void getOrigins(Object callback) { vm.call(callback, "onReceiveValue", "(Ljava/lang/Object;)V", new HashSet<>(allowed)); }
  }

  // ---- Native browser state (SimWebView state machine) ----

  private record Entry(String url, String base, String html, boolean file) {
    Entry(String url, String base, String html) { this(url, base, html, false); }
  }
  private View page;
  private volatile BrowserProvider.Page browser;
  private BufferedImage picture;
  private int progress = 100, contentWidth, contentHeight;
  private boolean loading, started, committed, stopping, unfinished, titleSent, painted, paused, destroyed, pageFocused;
  private boolean wasAttached, unboundedWidth, unboundedHeight, sentOpenHeight;
  private int sentOpenWidth, loads, errorOf = -1;
  private boolean errorAgain;
  private String errorOver;
  private long deciding, comingAs, form, pageForm, documents, since;
  private volatile String coming, pageAt;
  private volatile boolean touched;
  private String dataUrl, pageUrl, pageDataUrl, asked;
  private boolean opened, served, asksHeaders;
  private String[] sentHeaders;
  private Runnable again, pageAgain, gone, pendingDownload;
  private WebHistory.Entry target, next;
  private WebHistory.Text pendingText;
  private final Map<String, String[]> headers = new LinkedHashMap<>() {
    @Override protected boolean removeEldestEntry(Map.Entry<String, String[]> e) { return size() > 100; }
  };
  private final Map<Long, Object> evaluations = new LinkedHashMap<>();
  private final Map<Long, java.util.function.Consumer<String>> inputCallbacks = new LinkedHashMap<>();
  private long token, expectedPicture, receivedPicture, navigation, lastInputSentAt;
  private boolean empty = true;
  private WebTree tree;
  private Obj bridgeThread;
  private volatile Obj bridgeHandler;

  long lastInputSentAt() { return lastInputSentAt; }
  boolean isDestroyed() { return destroyed; }
  BrowserProvider.Page pageHandle() { return browser; }
  float density() { return Math.max(1f, vm.framework.dpi / 160f); }
  private static int side(int px) { return Math.min(16384, Math.max(1, px)); }

  private void startBridge() {
    if (bridgeThread != null) return;
    bridgeThread = vm.construct(Loopers.THREAD, "(Ljava/lang/String;)V", "apksim-art-webview-bridge");
    vm.call(bridgeThread, "start", "()V");
    bridgeHandler = vm.construct(Loopers.HANDLER, "(Landroid/os/Looper;)V",
        vm.call(bridgeThread, "getLooper", "()Landroid/os/Looper;"));
  }

  void updateBusy() {
    if (browser == null) return;
    // While the page waits for the app's answer it cannot paint or evaluate scripts.
    if (dialog != null) { Mac.busy(browser.id(), 0L); return; }
    boolean drawn = drawPage();
    boolean hardBusy = loading && (drawn || !served) || !evaluations.isEmpty() || drawn && !painted || errorOf == loads;
    if (hardBusy) {
      Mac.busy(browser.id(), Long.MAX_VALUE);
      return;
    }
    boolean inputPending = !inputCallbacks.isEmpty() || drawn && receivedPicture < expectedPicture;
    long until = Math.max(inputPending ? lastInputSentAt + LOST_NANOS : 0L, webField.awaitingFrameUntil());
    Mac.busy(browser.id(), until > System.nanoTime() ? until : 0L);
  }

  @Override Object getAccessibilityNodeProvider() {
    Object custom = super.getAccessibilityNodeProvider();
    if (custom != null || browser == null) return custom;
    if (tree == null) tree = new WebTree(this);
    return tree.provider;
  }

  // ---- Darkening ----

  private boolean darkTheme, darkening;
  private static final String LIGHT = "window.apksimUndoDark?.();0";
  private static final String DARK = """
      (() => {
        const attrs = ['style','color','bgcolor','background','text','link','vlink','alink','is'];
        const styled = 'style,link[rel~="stylesheet"],meta[name="color-scheme" i],svg,canvas,' +
            attrs.map(a => '[' + a + ']').join(',');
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

  private boolean isDarkTheme() {
    return vm.framework.targetSdk() >= 33 && !new Attrs(vm, (Obj) context, null, 0, 0).b(0x01010590, true);
  }

  private void updateDarkening() {
    if (browser == null || loading || !darkTheme) return;
    boolean allowed = settings != null && ((Settings) settings.data).isAlgorithmicDarkeningAllowed();
    if (allowed == darkening) return;
    darkening = allowed;
    callPage(allowed ? DARK : LIGHT, true, false, null);
  }

  // ---- Page lifecycle ----

  private BrowserProvider.Page ensurePage() {
    if (destroyed) return null;
    if (browser != null) return browser;
    BrowserProvider provider;
    try { provider = Mac.require(); }
    catch (java.io.IOException e) { throw new IllegalStateException(e); }
    if (provider.name().equals("webkit-macos")) attachCookies();
    int w = side(width > 0 ? width : vm.framework.width), h = side(height > 0 ? height : vm.framework.height);
    sentOpenWidth = openWidth();
    sentOpenHeight = openHeight();
    boolean dark = isDarkTheme();
    PageListener listener = new PageListener(vm, this);
    browser = provider.createPage(new BrowserProvider.PageSpec(w, h, sentOpenWidth, sentOpenHeight,
        density(), userAgent(), dark, Set.of(), 0, store(profileCookies)), listener);
    listener.owner = browser;
    browser.shown(drawPage());
    pageFocused = false;
    updateFocus();
    if ((color >>> 24) < 255) browser.transparent(true);
    updateBusy();
    return browser;
  }

  private void closePage() {
    dismissDialog();
    webIcons.left();
    if (tree != null) tree.reset();
    webInput.reset();
    webField.reset();
    webMessages.clearDocument();
    BrowserProvider.Page old = browser;
    browser = null;
    if (old != null) old.close();
    if (!destroyed) {
      for (Object callback : evaluations.values()) answerNull(callback);
    }
    evaluations.clear();
    inputCallbacks.clear();
    darkTheme = darkening = false;
    picture = null;
    again = pageAgain = gone = pendingDownload = null;
    form = pageForm = 0;
    pageAt = coming = null;
    loading = stopping = started = committed = unfinished = painted = pageFocused = false;
    deciding = 0;
    target = next = null;
    pendingText = null;
    expectedPicture = receivedPicture = 0;
    errorOf = -1;
    contentHeight = contentWidth = 0;
    webHistory.forgetItems(true);
    super.scrollTo(0, 0);
    progress = 100;
  }

  // ---- Client & interception helpers ----

  private static final class InterceptCache {
    final Map<String, Boolean> map = new ConcurrentHashMap<>();
  }

  boolean asks() {
    Obj c = client;
    if (c == null) return false;
    if (c.data instanceof Dynamic.Target t) {
      return t.matches("shouldInterceptRequest(" + WEB + REQUEST + ")" + RESPONSE)
          || t.matches("shouldInterceptRequest(" + WEB + S + ")" + RESPONSE);
    }
    Map<String, Boolean> cache = vm.state(InterceptCache.class, ignored -> new InterceptCache()).map;
    return cache.computeIfAbsent(c.type, type -> {
      try {
        DexClass d = vm.definition(type);
        if (d == null) return false;
        for (String desc : new String[]{"(" + WEB + REQUEST + ")" + RESPONSE, "(" + WEB + S + ")" + RESPONSE}) {
          DexMethod m = d.declared(vm.key("shouldInterceptRequest", desc));
          if (m != null && !m.owner.type.equals(CLIENT)) return true;
        }
        return false;
      } catch (LinkageError | Vm.Thrown e) {
        return true;
      }
    });
  }

  boolean internet() { return vm.framework.context.permission("android.permission.INTERNET") == 0; }
  private boolean reaches() { return Mac.artTasks() && (internet() || asks()); }
  private static boolean webScheme(String s) { return s.equals("http") || s.equals("https"); }
  private static boolean fetched(String s) { return webScheme(s) || WebRequests.local(s); }

  private boolean loadable(String scheme) {
    return webScheme(scheme) && reaches() || WebRequests.local(scheme)
        || scheme.equals("data") || scheme.equals("about") || scheme.equals("blob");
  }

  void leaves(String targetUrl) {
    vm.framework.loopers.postMain(() -> {
      if (client != null && !destroyed) vm.call(client, "onLoadResource", "(" + WEB + S + ")V", peer, targetUrl);
    });
  }

  void download(String targetUrl, String disposition, String mime, long length) {
    vm.framework.loopers.postMain(() -> {
      if (browser != null && !destroyed) downloads(targetUrl, disposition, mime, length);
    });
  }

  private void downloads(String targetUrl, String disposition, String mime, long length) {
    if (downloads != null) {
      vm.call(downloads, "onDownloadStart", "(" + S + S + S + S + "J)V",
          targetUrl, userAgent(), disposition == null ? "" : disposition, mime == null ? "" : mime, length);
    }
  }

  Obj intercept(String reqUrl, String method, Map<String, String> reqHeaders, boolean main, boolean say) {
    Obj c = client;
    if (c == null || !asks()) return null;
    String to = coming;
    String whole = main && to != null && to.contains("#") && withoutPlace(written(to)).equals(reqUrl) ? to : reqUrl;
    int flags = (main ? BrowserProvider.GOES_MAIN : 0) | (main && touched ? BrowserProvider.GOES_GESTURE : 0);
    Obj r = request(whole, method, flags, reqHeaders);
    Object ans;
    try {
      ans = vm.call(c, "shouldInterceptRequest", "(" + WEB + REQUEST + ")" + RESPONSE, peer, r);
    } catch (RuntimeException | Error e) {
      vm.framework.loopers.postMain(() -> { throw e; });
      throw e;
    }
    Obj resp = ans instanceof Obj o ? o : null;
    if (resp == null ? !say : vm.call(resp, "getData", "()Ljava/io/InputStream;") != null) return resp;
    vm.framework.loopers.postMain(() -> {
      if (client == null || destroyed) return;
      if (resp == null) vm.call(client, "onLoadResource", "(" + WEB + S + ")V", peer, whole);
      else error(r, -1, "There was a network error.");
    });
    return resp;
  }

  // ---- Native loading ----

  private String buildScript() {
    BrowserProvider provider;
    try { provider = Mac.require(); }
    catch (java.io.IOException e) { return null; }
    String objects = bridge.script(provider.bridgePrefix(), jsEnabled());
    if (objects != null) startBridge();
    if (jsEnabled()) {
      String mp = webMessages.script(provider.bridgePrefix(), webMessages.nextGen());
      objects = objects == null ? mp : objects + ";" + mp;
      String sw = WebServiceWorkers.script(provider.bridgePrefix());
      objects = objects + ";" + sw;
    }
    if (Mac.artTasks()) {
      String extra = Mac.BODIES + ";" + WebSockets.script(provider.bridgePrefix(), webSockets.nextGen());
      objects = objects == null ? extra : objects + ";" + extra;
    }
    if (allowFileFromFile() || allowUniversalFromFile()) return objects;
    return objects == null ? Mac.NO_READING : objects + ";" + Mac.NO_READING;
  }

  private void openNative(String to) {
    String sc = scheme(to);
    if (sc.equals("javascript")) {
      evaluateJavascript(decode(to.substring(11)), null);
    } else if (browser == null && to.trim().equalsIgnoreCase("about:blank") && !bridge.hasObjects()) {
      blankNative(to);
    } else if (sc.equals("data") || sc.equals("about")) {
      loadNative("loadUrl", asciiUrl(to), null, null, to, null, false, 0, 0);
    } else if (WebRequests.local(sc)) {
      loadNative("loadUrl", asciiUrl(to.trim()), null, null, to.trim(), null, true, 0, 0);
    } else if (webScheme(sc) && reaches()) {
      loadNative("loadUrl", to.trim().getBytes(StandardCharsets.UTF_8), null, null, to.trim(), null, true, 0, 0);
    } else {
      refuseApp(to, "GET", () -> openNative(to));
    }
  }

  private void blankNative(String to) {
    again = () -> openNative(to);
    dataUrl = null;
    coming = asked = to;
    target = next;
    next = null;
    if (target == null) url = to;
    int load = ++loads;
    empty = false;
    vm.framework.loopers.postMain(() -> {
      if (destroyed || load != loads) return;
      coming = null;
      url = to;
      pageAgain = again;
      arrived(true, 0, to, null, 0);
      reportProgress(10);
      webIcons.left();
      titleSent = reloaded = false;
      title = "";
      if (client != null) vm.call(client, "onPageStarted", "(" + WEB + S + "Landroid/graphics/Bitmap;)V", peer, to, icon);
      if (destroyed || load != loads) return;
      if (client != null) vm.call(client, "doUpdateVisitedHistory", "(" + WEB + S + "Z)V", peer, to, 0);
      if (destroyed || load != loads) return;
      if (client != null) vm.call(client, "onPageCommitVisible", "(" + WEB + S + ")V", peer, to);
      if (destroyed || load != loads) return;
      reportProgress(100);
      if (destroyed) return;
      if (load == loads) untitled();
      if (client != null) vm.call(client, "onPageFinished", "(" + WEB + S + ")V", peer, to);
    });
  }

  // A move in this document can itself ask the app a question in popstate.
  private boolean sameDocument(String call, String base, String to, long item) {
    if (gone != null || browser == null) return false;
    if (item != 0) return next != null && next != webHistory.current() && next.document == documents;
    if (!call.equals("loadUrl") || base != null || pageDataUrl != null || pageAt == null || to.indexOf('#') < 0) return false;
    String there = written(pageAt), asked = written(to);
    return !asked.equals(there) && withoutPlace(asked).equals(withoutPlace(there));
  }

  private void loadNative(String call, byte[] data, String mime, String base, String shownUrl, String dataUrl,
      boolean needsWeb, long formId, long item) {
    overtake();
    WebControllers.navigation(vm);
    within = sameDocument(call, base, shownUrl, item);
    if (!within) dismissDialog();
    target = next;
    next = null;
    long before = documents; // more of them later: the text has been there
    if (formId != 0) again = sendsAgain(shownUrl, formId);
    else if (data != null) again = () -> loadNative(base != null && documents != before ? "reload" : call, data, mime, base, shownUrl, dataUrl, needsWeb, 0, item);
    else again = () -> loadNative(call, shownUrl.getBytes(StandardCharsets.UTF_8), null, null, shownUrl, null, true, 0, 0);
    loads++;
    this.dataUrl = dataUrl;
    pendingText = base == null ? null : new WebHistory.Text(data, mime, base, dataUrl, needsWeb);
    if (target == null) url = shownUrl;
    empty = false;
    BrowserProvider.Page p = ensurePage();
    if (p == null) {
      fail(base == null ? shownUrl : base, -1, "net::ERR_FAILED", true, "GET", false, false);
      return;
    }
    vm.webTransport.forgetFailures();
    vm.webTransport.forgetLeads(p.id());
    touched = false;
    since = System.nanoTime();
    loading = true;
    painted = false;
    started = committed = stopping = false;
    darkTheme = isDarkTheme();
    darkening = false;
    this.form = formId;
    coming = base == null ? shownUrl : base;
    asked = coming;
    asksHeaders = data != null && base == null && formId == 0 && !call.equals("window.open");
    sentHeaders = asksHeaders ? headers.get(written(shownUrl)) : null;
    comingAs = 0;
    opened = call.equals("window.open");
    served = base == null && webScheme(scheme(shownUrl));
    updateBusy();
    // To WebKit a javascript: base is no address, and it drops the load; on a device the text is a page like any.
    instead = base != null && scheme(base).equals("javascript") ? base : null;
    // As on a phone: by reload(), back, forward and restoreState() such a text comes without the files it showed.
    boolean files = call.equals("loadDataWithBaseURL");
    byte[] shows = files && dev.apksim.HostOs.MAC && !(base != null && scheme(base).equals("file")) ? PageTexts.withFiles(data, mime) : data;
    p.load(new BrowserProvider.LoadRequest(loads, shows, mime, instead == null ? base : "about:blank", userAgent(), buildScript(),
        jsEnabled(), darkTheme, formId, item, gone != null, sentHeaders, defaultEncoding(), files));
    invalidate();
  }

  private void overtake() {
    if (deciding != 0) decide(false);
  }

  private void decide(boolean allow) {
    long decision = deciding;
    deciding = 0;
    if (browser != null) browser.decide(decision, allow);
  }

  private void refuseApp(String to, String method, Runnable anew) {
    ends(to, anew, 0);
    refuse(to, true, method, false, false);
  }

  private void ends(String to, Runnable anew, long formId) {
    overtake();
    loads++;
    target = next;
    next = null;
    failed(to, anew, formId, true);
    started = stopping = false;
    if (browser != null) browser.stop(loads, false);
  }

  private void refuse(String to, boolean main, String method, boolean redirect, boolean gesture) {
    int code = -2;
    String text = "net::ERR_INTERNET_DISCONNECTED";
    switch (scheme(to)) {
      case "http", "https" -> {}
      case "file", "content" -> { code = -1; text = "net::ERR_UNSAFE_REDIRECT"; }
      default -> { code = -10; text = "net::ERR_UNKNOWN_URL_SCHEME"; }
    }
    fail(to, code, text, main, method, redirect, gesture);
  }

  private void fail(String to, int code, String text, boolean main, String method, boolean redirect, boolean gesture) {
    int flags = (main ? BrowserProvider.GOES_MAIN : 0) | (redirect ? BrowserProvider.GOES_REDIRECT : 0)
        | (gesture ? BrowserProvider.GOES_GESTURE : 0);
    Obj r = request(to, method, flags, null);
    int load = main && errorOf == loads ? loads : -1;
    if (load != -1) updateBusy();
    vm.framework.loopers.postMain(() -> {
      if (destroyed) return;
      if (client != null && main) vm.call(client, "onPageStarted", "(" + WEB + S + "Landroid/graphics/Bitmap;)V", peer, to, icon);
      if (destroyed) return;
      if (client != null) error(r, code, text);
      if (destroyed) return;
      if (main) finished(to);
      if (load != -1 && load == loads && errorOf == load && !destroyed) errorPage(to);
      updateBusy();
    });
  }

  private void errorPage(String of) {
    errorOf = -1;
    int load = loads;
    if (client != null) vm.call(client, "doUpdateVisitedHistory", "(" + WEB + S + "Z)V", peer, of, errorAgain ? 1 : 0);
    if (load != loads || destroyed) return;
    String name = WebErrors.title(vm.system.locale());
    title = name;
    if (webHistory.current() != null) webHistory.current().title = name;
    titleHeard = name;
    if (!name.equals(errorOver) && chrome != null) vm.call(chrome, "onReceivedTitle", "(" + WEB + S + ")V", peer, title);
    if (load == loads && !destroyed && client != null) vm.call(client, "onPageCommitVisible", "(" + WEB + S + ")V", peer, of);
  }

  private void finished(String of) {
    unfinished = false;
    ended(of);
  }

  private void ended(String of) {
    reportProgress(100);
    if (client != null && !destroyed) vm.call(client, "onPageFinished", "(" + WEB + S + ")V", peer, of);
  }

  private void failed(String of, Runnable anew, long formId, boolean app) {
    dismissDialog();
    WebHistory.Entry now = webHistory.current();
    errorAgain = now != null && (target == null ? app && now.text == null && of.equals(now.url) : target == now);
    errorOver = target == null || pageUrl == null ? null : title;
    errorOf = loads;
    WebHistory.Entry e = webHistory.failed(target, of);
    e.form = formId;
    target = null;
    again = gone = anew;
    coming = null;
    committed = false;
    url = pageUrl = of;
    dataUrl = pageDataUrl = null;
    title = e.title;
  }

  private void reportProgress(int p) {
    if (p == progress || p <= 0) return;
    progress = p;
    if (chrome != null && !destroyed) vm.call(chrome, "onProgressChanged", "(" + WEB + "I)V", peer, p);
  }

  private void reportTitle(String t) {
    if (titleSent && t.equals(documentTitle)) return;
    title = documentTitle = t;
    boolean known = !titleSent && reloaded && t.equals(titleHeard);
    titleSent = true;
    if (coming == null && webHistory.current() != null) webHistory.current().title = t;
    titleHeard = t;
    if (chrome != null && !destroyed && !known) vm.call(chrome, "onReceivedTitle", "(" + WEB + S + ")V", peer, t);
  }

  /** A page without a title has its address for one (getTitle), which the app hears of if it is not what it heard last. */
  private void untitled() {
    String name = getTitle();
    if (titleSent || name == null || name.equals(titleHeard)) return;
    titleHeard = name;
    if (chrome != null && !destroyed) vm.call(chrome, "onReceivedTitle", "(" + WEB + S + ")V", peer, name);
  }

  private void resubmission(Runnable send) {
    if (client == null) return;
    Obj cancel = (Obj) vm.callStatic("Landroid/os/Message;", "obtain", "(Landroid/os/Handler;Ljava/lang/Runnable;)Landroid/os/Message;",
        vm.framework.loopers.mainHandler(), Tasks.of(() -> {}));
    Obj resend = (Obj) vm.callStatic("Landroid/os/Message;", "obtain", "(Landroid/os/Handler;Ljava/lang/Runnable;)Landroid/os/Message;",
        vm.framework.loopers.mainHandler(), Tasks.of(send));
    vm.call(client, "onFormResubmission", "(" + WEB + "Landroid/os/Message;Landroid/os/Message;)V", peer, cancel, resend);
  }

  private Runnable sendsAgain(String to, long formId) {
    return () -> resubmission(() -> {
      if (browser == null || destroyed) return;
      next = coming != null ? target : webHistory.current();
      loadNative("reload", to.getBytes(StandardCharsets.UTF_8), null, null, to, null, true, formId, 0);
    });
  }

  private void policy(long decision, int goes, String to, String method, String from) {
    boolean main = (goes & BrowserProvider.GOES_MAIN) != 0;
    boolean redirect = (goes & BrowserProvider.GOES_REDIRECT) != 0;
    boolean gesture = (goes & BrowserProvider.GOES_GESTURE) != 0;
    String sc = scheme(to);
    if ((goes & BrowserProvider.GOES_FILE) != 0) {
      if (browser != null) browser.decide(decision, true);
      return;
    }
    deciding = decision;
    boolean closed = WebRequests.local(sc) && (redirect || (goes & BrowserProvider.GOES_HISTORY) == 0 && !WebRequests.local(from));
    if (closed && !redirect) {
      decide(false);
      return;
    }
    if (loading && !started) {
      decide(false);
      return;
    }
    if (main && redirect) coming = to;
    else if (main) touched = gesture;
    if (main && !redirect && (goes & BrowserProvider.GOES_HISTORY) != 0 && !method.equalsIgnoreCase("GET")) {
      decide(false);
      return;
    }
    boolean win = (goes & BrowserProvider.GOES_NEW_WINDOW) != 0;
    if (win && !gesture && !jsCanOpenWindows()) {
      decide(false);
      return;
    }
    boolean asks = method.equalsIgnoreCase("GET") && (redirect || (goes & BrowserProvider.GOES_HISTORY) == 0)
        && (main || !(sc.equals("http") || sc.equals("https") || sc.equals("about")));
    boolean taken = true;
    try {
      taken = asks && client != null && (int) vm.call(client, "shouldOverrideUrlLoading", "(" + WEB + REQUEST + ")Z",
          peer, request(to, method, goes, null)) != 0;
    } finally {
      if (taken) overtake();
    }
    if (deciding == 0) return;
    if (win && loadable(sc)) {
      loadNative("window.open", to.getBytes(StandardCharsets.UTF_8), null, null, to, null, true,
          method.equalsIgnoreCase("GET") ? 0 : decision, 0);
      return;
    }
    // A text's way to a file: WebKit goes there only as the app does.
    if (main && !redirect && (goes & BrowserProvider.GOES_HISTORY) == 0 && method.equalsIgnoreCase("GET") && loadable(sc)
        && (goes & BrowserProvider.GOES_TEXT) != 0) {
      loadNative("window.open", to.getBytes(StandardCharsets.UTF_8), null, null, to, null, true, 0, 0);
      return;
    }
    boolean goesOn = loadable(sc) && !closed;
    if (goesOn && main) {
      loading = started = true;
      painted = false;
      coming = to;
      served = webScheme(sc);
      form = method.equalsIgnoreCase("GET") ? 0 : redirect && form != 0 ? form : decision;
      since = System.nanoTime() - 1_000_000_000L;
      if (!redirect) {
        comingAs = decision;
        asked = to;
        target = null;
        pendingText = null;
      }
      updateBusy();
    } else if (main && redirect) {
      loading = false;
      failed(to, () -> openNative(to), 0, comingAs == 0 && !opened);
      updateBusy();
    }
    decide(goesOn);
    if (!goesOn) refuse(to, main, method, redirect, gesture);
  }

  // ---- PageListener (events from native/webview.m) ----

  static final class PageListener implements BrowserProvider.Listener {
    private final Vm vm;
    private final java.lang.ref.WeakReference<Web> ref;
    volatile BrowserProvider.Page owner;

    PageListener(Vm vm, Web web) {
      this.vm = vm;
      this.ref = new java.lang.ref.WeakReference<>(web);
    }

    @Override public void onFrame(long id, int w, int h, long seq, ByteBuffer pixels, Runnable done) {
      Web web = ref.get();
      if (web == null) { done.run(); return; }
      BufferedImage image = Mac.copyBgra(w, h, pixels);
      vm.framework.loopers.postMain(() -> {
        try {
          Web current = ref.get();
          if (current == null || current.browser == null || current.browser.id() != id) return;
          current.picture = image;
          if (!current.loading) current.painted = true;
          current.receivedPicture = Math.max(current.receivedPicture, seq);
          current.updateBusy();
          current.invalidate();
        } finally {
          done.run();
        }
      });
    }

    // The native page can still be alive after the guest view has been collected. In
    // particular, WebKit is waiting for a decision even if the main queue lost its view.
    private void abandoned(int type, long key) {
      BrowserProvider.Page page = owner;
      if (page == null) return;
      if (type == BrowserProvider.EV_POLICY) page.decide(key, false);
      else if (type == BrowserProvider.EV_BRIDGE || type == BrowserProvider.EV_DIALOG && key != 0)
        page.answerBridge(key, null);
    }

    @Override public void onEvent(long id, int type, long[] n, String[] s) {
      Web web = ref.get();
      if (web == null) {
        abandoned(type, n[2]);
        if (type == BrowserProvider.EV_TASK_GONE) WebRequests.gone(n[2]);
        return;
      }
      switch (type) {
        case BrowserProvider.EV_TASK -> WebRequests.startFile(web, n[2], s[0], s[1], n[3] != 0);
        case BrowserProvider.EV_WEB_TASK -> WebRequests.startWeb(web, id, n[2], s, n[3] != 0, n[4] != 0);
        case BrowserProvider.EV_TASK_GONE -> WebRequests.gone(n[2]);
        case BrowserProvider.EV_FETCH -> WebRequests.downloadFile(web, id, s);
        case BrowserProvider.EV_BRIDGE -> {
          if (s.length > 0 && s[0].startsWith("{\"k\":\"sw\"")) {
            if (owner != null && (web.browser != owner || web.destroyed)) owner.answerBridge(n[2], null);
            else web.webServiceWorkers.handleBridge(owner, n[2], s[0], s.length > 1 ? s[1] : null);
            return;
          }
          if (s.length > 0 && s[0].startsWith("{\"k\":\"ws\"")) {
            if (owner != null) owner.answerBridge(n[2], "");
            Map<String, Object> msg = BrowserJson.parseObject(s[0]);
            vm.framework.loopers.postMain(() -> {
              Web current = ref.get();
              if (current != null && current.browser == owner && !current.destroyed) current.webSockets.handle(msg);
            });
            return;
          }
          if (s.length > 0 && s[0].startsWith("{\"k\":\"mp\"")) {
            if (owner != null) owner.answerBridge(n[2], "");
            Map<String, Object> msg = BrowserJson.parseObject(s[0]);
            String origin = s.length > 1 && s[1] != null ? s[1] : "null";
            boolean mainFrame = n.length <= 3 || n[3] != 0;
            long frameToken = n.length > 4 ? n[4] : 0;
            vm.framework.loopers.postMain(() -> {
              Web current = ref.get();
              if (current != null && current.browser == owner && !current.destroyed) current.webMessages.handle(msg, origin, mainFrame, frameToken);
            });
            return;
          }
          if (web.bridgeHandler == null || web.browser != owner) {
            if (owner != null) owner.answerBridge(n[2], null);
            return;
          }
          Tasks.post(vm, web.bridgeHandler, () -> {
            String reply = null;
            try {
              Web current = ref.get();
              if (current != null && owner != null && current.browser == owner) reply = current.bridge.call(s[0]);
            } finally {
              if (owner != null) owner.answerBridge(n[2], reply);
            }
          });
        }
        default -> vm.framework.loopers.postMain(() -> {
          Web current = ref.get();
          if (current != null && current.browser != null && current.browser.id() == id) current.event(owner, type, n, s);
          else abandoned(type, n[2]);
        });
      }
    }
  }

  private void event(BrowserProvider.Page owner, int type, long[] n, String[] s) {
    if (instead != null) switch (type) {
      case BrowserProvider.EV_COMMITTED, BrowserProvider.EV_STARTED, BrowserProvider.EV_FINISHED, BrowserProvider.EV_STOPPED,
          BrowserProvider.EV_ERROR -> {
        if (type == BrowserProvider.EV_COMMITTED && n[2] == 0) instead = null;  // the page went there itself
        else if ((type != BrowserProvider.EV_STARTED || n[2] == 0) && s[0].equals("about:blank")) s[0] = instead;
      }
      default -> {}
    }
    if (type == BrowserProvider.EV_ERROR && pendingDownload != null) {
      Runnable then = pendingDownload;
      pendingDownload = null;
      event(owner, type, n, s);
      then.run();
      return;
    }
      switch (type) {
        case BrowserProvider.EV_STATE -> {
          reportProgress((int) n[2]);
          if ((committed || loads == 0) && s.length > 0 && !s[0].isEmpty()) reportTitle(s[0]);
        }
        case BrowserProvider.EV_STARTED -> {
          if (n[2] == 0 && n[3] != loads) return;
          if (n[2] > 0 && n[2] < comingAs) return;
          boolean first = !started;
          loading = started = true;
          painted = false;
          coming = s[0];
          comingAs = n[2];
          if (n[2] == 0 && first) {
            asked = s[0];
            if (sentHeaders != null) headers.put(asked, sentHeaders);
            else if (asksHeaders) headers.remove(asked);
          }
          updateBusy();
        }
        case BrowserProvider.EV_COMMITTED -> {
          webSockets.closeAll();
          webMessages.onCommit(s.length > 0 ? s[0] : null);
          webInput.reset();
          webField.reset();
          if (tree != null) tree.reset();
          superScrollTo(0, 0);
          if (!started) return;
          coming = null;
          if (n[2] == 0) dataUrl = null;
          boolean server = fetched(scheme(s[0])) && dataUrl == null;
          reloaded = n[2] != 0 && (server && pageDataUrl == null && asked != null && asked.equals(pageUrl)
              && (target == null ? form == 0 : target == webHistory.current())
              || target != null && target == webHistory.current() && (dataUrl != null || scheme(s[0]).equals("data")));
          url = pageUrl = dataUrl == null ? s[0] : dataUrl;
          pageDataUrl = dataUrl;
          pageForm = form;
          pageAt = s[0];
          gone = null;
          titleSent = false;
          title = "";
          pageAgain = again;
          arrived(n[2] != 0, n[4], url, dataUrl == null ? null : pendingText, form);
          committed = unfinished = true;
          webIcons.left();
          boolean reload = reloaded;  // the app may load another from within these
          if (client != null) vm.call(client, "onPageStarted", "(" + WEB + S + "Landroid/graphics/Bitmap;)V", peer, s[0], icon);
          // A text's base, though getUrl() is its history URL.
          if (browser == owner && client != null) vm.call(client, "doUpdateVisitedHistory", "(" + WEB + S + "Z)V", peer, s[0], reload ? 1 : 0);
          if (browser == owner && client != null) vm.call(client, "onPageCommitVisible", "(" + WEB + S + ")V", peer, s[0]);
        }
        case BrowserProvider.EV_FINISHED -> {
          if (started && coming == null) loading = stopping = false;
          size((int) n[2], (int) n[3]);
          if (tree != null) tree.changed();
          if (!loading) updateDarkening();
          if (unfinished) {
            reportProgress(100);
            if (committed && s.length > 1 && !s[1].isEmpty()) reportTitle(s[1]);
            else if (committed) untitled();
            int load = loads;
            finished(s[0]);
            if (browser == owner && load == loads && !destroyed) webIcons.finished(owner);
          }
          updateBusy();
        }
        case BrowserProvider.EV_STOPPED -> {
          if (n[2] != loads) return;
          boolean ends = stopping && (coming != null || unfinished);
          loading = stopping = false;
          if (ends) endsWithout(s[0], true);
          updateBusy();
        }
        case BrowserProvider.EV_PLACE -> {
          if (n[2] < 0) {
            if (pageUrl == null || gone != null) return;
            boolean mv = moved(false, n[4], s[0]) || !s[0].equals(pageUrl);
            pageUrl = pageAt = s[0];
            if (committed || target != null) url = s[0];
            if (mv && client != null) vm.call(client, "doUpdateVisitedHistory", "(" + WEB + S + "Z)V", peer, s[0], 0);
            if (n[3] == 0 && client != null) vm.call(client, "onPageFinished", "(" + WEB + S + ")V", peer, s[0]);
            if (committed) untitled();
            return;
          }
          if (n[2] != loads) return;
          coming = null;
          loading = stopping = false;
          started = committed = true;
          boolean anew = gone != null, ends = anew || n[3] == 0 || !s[0].equals(pageUrl) && withoutPlace(s[0]).equals(withoutPlace(pageUrl));
          String previousTitle = title;
          moved(true, n[4], s[0]);
          gone = null;
          pageAgain = again;
          url = pageUrl = pageAt = s[0];
          dataUrl = pageDataUrl = null;
          if (anew && client != null) vm.call(client, "onPageStarted", "(" + WEB + S + "Landroid/graphics/Bitmap;)V", peer, s[0], icon);
          if (client != null) vm.call(client, "doUpdateVisitedHistory", "(" + WEB + S + "Z)V", peer, s[0], 0);
          if (anew && n[2] == loads && !destroyed && chrome != null && !title.equals(previousTitle)) {
            titleHeard = getTitle();
            vm.call(chrome, "onReceivedTitle", "(" + WEB + S + ")V", peer, titleHeard);
          }
          if (ends) finished(s[0]);
          else if (!unfinished) reportProgress(100);
          updateBusy();
        }
        case BrowserProvider.EV_SIZE -> size((int) n[2], (int) n[3]);
        case BrowserProvider.EV_ERROR -> {
          boolean before = n[4] != 0;
          if (before ? left(n[3]) : coming != null) {
            if (started && before) ended(s[0]);
            else if (started && unfinished) finished(s[0]);
            return;
          }
          if (s[1].equals("NSURLErrorDomain") && n[2] == -999 || s[1].equals("WebKitErrorDomain") && n[2] == 102) {
            if (!loading || !started) return;
            endsWithout(s[0], true);
          } else if (s[1].equals("apksim.download")) {
            endsWithout(s[0], false);
          } else if (!before) {
            loading = false;
            if (unfinished) finished(s[0]);
          } else {
            loading = false;
            painted = true;
            if (coming != null) failed(s[0], form != 0 ? sendsAgain(s[0], form) : () -> openNative(s[0]), form, comingAs == 0 && !opened);
            WebErrors e = WebErrors.of(s[1], n[2], s[0], vm.webTransport, since);
            fail(s[0], e.code(), e.text(), true, form != 0 ? "POST" : "GET", false, false);
          }
          updateBusy();
        }
        case BrowserProvider.EV_POLICY -> policy(n[2], (int) n[3], s[0], s[1], s[2]);
        case BrowserProvider.EV_BLOCKED -> {
          String sc = scheme(s[0]);
          if (!sc.equals("ws") && !sc.equals("wss")) refuse(s[0], false, "GET", false, false);
        }
        case BrowserProvider.EV_RESOURCE -> {
          if (n[2] == 0) {
            String sc = scheme(s[0]);
            if (webScheme(sc) && Mac.artTasks()) return; // WebRequests already reported onLoadResource for http(s)
            if (WebRequests.unasked(sc, pathOf(s[0]))) return;
            if (sc.equals("file") && asks()) return;  // `intercept` says it, once the app has left it
            if (client != null) vm.call(client, "onLoadResource", "(" + WEB + S + ")V", peer, s[0]);
          }
        }
        case BrowserProvider.EV_FAILED_PART -> {
          if (client == null || !fetched(scheme(s[0]))) return;
          WebErrors e = WebErrors.of(s[2], n[2], s[0], vm.webTransport, since);
          error(request(s[0], s[1], 0, null), e.code(), e.text());
        }
        case BrowserProvider.EV_HTTP_ERROR -> {
          if (client == null) return;
          Map<String, String> hdrs = new HashMap<>();
          for (int i = 4; i + 1 < s.length; i += 2) hdrs.put(s[i], s[i + 1]);
          boolean main = n[3] != 0;
          int status = (int) n[2];
          Obj resp = vm.construct(RESPONSE, "(" + S + S + "Ljava/io/InputStream;)V", s[2], s[3], null);
          vm.put(new FieldRef(RESPONSE, "I", "status"), resp, status);
          vm.put(new FieldRef(RESPONSE, S, "reason"), resp, reason(status));
          vm.put(new FieldRef(RESPONSE, "Ljava/util/Map;", "headers"), resp, hdrs);
          vm.call(client, "onReceivedHttpError", "(" + WEB + REQUEST + RESPONSE + ")V",
              peer, request(s[0], main && form != 0 ? "POST" : s[1], main ? BrowserProvider.GOES_MAIN : 0, null), resp);
        }
        case BrowserProvider.EV_DOWNLOAD -> {
          if (n[3] == 0) downloads(s[0], s[1], s[2], n[2]);
          else pendingDownload = () -> downloads(s[0], s[1], s[2], n[2]);
        }
        case BrowserProvider.EV_INPUT -> {
          if (n.length > 3 && n[3] > 0) expectedPicture = Math.max(expectedPicture, n[3]);
          var callback = inputCallbacks.remove(n[2]);
          if (callback != null) callback.accept(s.length > 0 ? s[0] : "");
          if (inputCallbacks.isEmpty()) webField.settled();
          if (tree != null) tree.changed();
          updateBusy();
        }
        case BrowserProvider.EV_COPIED -> {
          Object clip = vm.callStatic("Landroid/content/ClipData;", "newPlainText",
              "(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Landroid/content/ClipData;", null, s[0]);
          vm.call(clipboard(), "setPrimaryClip", "(Landroid/content/ClipData;)V", clip);
        }
        case BrowserProvider.EV_TAKE_FOCUS -> moveFocus(n[2] != 0 ? 17 : 66, n[2] != 0 ? 33 : 130);
        case BrowserProvider.EV_SAME -> {
          receivedPicture = Math.max(receivedPicture, n[2]);
          updateBusy();
        }
        case BrowserProvider.EV_PAGE -> handlePageWatch(message(s));
        case BrowserProvider.EV_DIALOG -> handleDialog(owner, n[2], s);
        case BrowserProvider.EV_CRASHED -> {
          String was = url;
          closePage();
          fail(was == null ? "about:blank" : was, -1, "net::ERR_FAILED", true, "GET", false, false);
        }
        default -> {}
      }
    }

  private void size(int w, int h) {
    if (w == contentWidth && h == contentHeight) return;
    contentWidth = w;
    contentHeight = h;
    if (openHeight() || unboundedWidth) requestLayout();
  }

  private boolean left(long as) { return as >= 0 && comingAs >= 0 && as != comingAs; }

  private String stopped(String there) {
    if (coming == null) return there;
    String of = coming;
    coming = null;
    target = null;
    url = pageUrl;
    dataUrl = pageDataUrl;
    committed = pageUrl != null && gone == null;
    if (gone != null) again = gone;
    else if (pageAgain != null) again = pageAgain;
    return of;
  }

  private void endsWithout(String there, boolean say) {
    loading = false;
    boolean its = coming != null && unfinished;
    String of = stopped(there);
    if (say) finished(of);
    if (its) finished(pageAt);
  }

  private WebHistory.Entry arrived(boolean app, long place, String targetUrl, WebHistory.Text txt, long formId) {
    WebHistory.Entry e = webHistory.arrived(app, target, asked, place >> 1, (place & 1) != 0);
    target = null;
    if (txt != null || asked == null) e.original = targetUrl;
    else if (e.original == null || !asked.equals(e.url)) e.original = asked;
    e.url = targetUrl;
    e.title = "";
    e.document = ++documents;
    e.text = txt;
    e.form = formId;
    e.moved = e.failed = false;
    return e;
  }

  private boolean moved(boolean app, long place, String to) {
    WebHistory.Entry was = webHistory.current();
    WebHistory.Entry e = webHistory.arrived(app, app ? target : null, to, place >> 1, (place & 1) != 0);
    if (app) target = null;
    if (e.url == null) {
      e.title = title;
      e.moved = true;
    } else if (e.failed) {
      e.title = "";
      e.failed = false;
    }
    if (e != was || gone != null) title = e.title;
    if (!to.equals(e.url)) e.original = to;
    e.url = to;
    e.document = documents;
    e.text = null;
    e.form = pageForm;
    return e != was;
  }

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

  private static Map<String, Object> message(String[] s) {
    return s.length > 0 && s[0].startsWith("{") ? BrowserJson.parseObject(s[0]) : Map.of();
  }

  private void handleDialog(BrowserProvider.Page owner, long callId, String[] s) {
    String kind = s.length > 0 && s[0] != null ? s[0] : "";
    String dialogUrl = s.length > 1 && s[1] != null && !s[1].isEmpty() ? s[1] : (url == null ? "" : url);
    String message = s.length > 2 && s[2] != null ? s[2] : "";
    String defaultText = s.length > 3 && s[3] != null ? s[3] : "";
    boolean isPrompt = kind.equals("prompt");
    Obj resultObj = vm.allocate(isPrompt ? JS_PROMPT_RESULT : JS_RESULT);
    JsDialogResult result = new JsDialogResult(this, resultObj, owner, callId, isPrompt, defaultText);
    resultObj.data = result;
    // WebKit keeps the old page behind an error, and may run more dialogs on it
    // before the replacement load can even start. Answer them without asking the app.
    if (chrome == null || destroyed || gone != null || loading && !started && !within) {
      result.cancel();
      return;
    }
    dialog = result;
    updateBusy();
    boolean handled = false;
    try {
      handled = switch (kind) {
        case "alert" -> (int) vm.call(chrome, "onJsAlert", "(" + WEB + S + S + JS_RESULT + ")Z",
            peer, dialogUrl, message, resultObj) != 0;
        case "confirm" -> (int) vm.call(chrome, "onJsConfirm", "(" + WEB + S + S + JS_RESULT + ")Z",
            peer, dialogUrl, message, resultObj) != 0;
        case "prompt" -> (int) vm.call(chrome, "onJsPrompt", "(" + WEB + S + S + S + JS_PROMPT_RESULT + ")Z",
            peer, dialogUrl, message, defaultText, resultObj) != 0;
        default -> false;
      };
      if (!handled && dialog == result && !result.answered.get()) {
        Screen screen = Launches.screen(getContext());
        if (screen != null && vm.framework.stack.contains(screen)) {
          Dialogs.Builder builder = Dialogs.Builder.make(vm, screen.activity).setMessage(message);
          // Show the page origin, never a path, query or user info.
          String title = "JavaScript";
          try {
            var address = java.net.URI.create(dialogUrl);
            if (address.getHost() != null && ("https".equalsIgnoreCase(address.getScheme()) || "http".equalsIgnoreCase(address.getScheme())))
              title = address.getScheme() + "://" + address.getHost() + (address.getPort() == -1 ? "" : ":" + address.getPort());
          } catch (IllegalArgumentException ignored) {}
          builder.setTitle(title);
          Text field = isPrompt ? Views.make(vm, "Landroid/widget/EditText;", builder.getContext(), Text.class) : null;
          if (field != null) {
            field.setText(defaultText);
            builder.setView(field);
          }
          builder.setPositiveButton(0x0104000a, Guest.callback("Landroid/content/DialogInterface$OnClickListener;", (n, a) -> {
            result.confirm(field == null ? "" : field.getText().toString());
            return null;
          }));
          if (!kind.equals("alert")) builder.setNegativeButton(0x01040000,
              Guest.callback("Landroid/content/DialogInterface$OnClickListener;", (n, a) -> { result.cancel(); return null; }));
          builder.setOnCancelListener(Guest.callback("Landroid/content/DialogInterface$OnCancelListener;", (n, a) -> { result.cancel(); return null; }));
          result.fallback = builder.show();
          handled = true;
        }
      }
    } finally {
      if (!handled) result.cancel();
    }
  }

  private void handlePageWatch(Map<String, Object> m) {
    switch (String.valueOf(m.get("k"))) {
      case "field" -> webField.report(m, inputCallbacks.isEmpty());
      case "scroll" -> {
        if (tree != null) tree.changed();
        webInput.scrolled(m);
      }
      case "tree" -> { if (tree != null) tree.changed(); }
      case "select" -> webField.showSelect(m);
      case "ws" -> webSockets.handle(m);
      default -> {}
    }
  }

  // ---- Layout, visibility, focus & scrolling ----

  private boolean moveFocus(int... directions) {
    for (int d : directions) {
      View next = focusSearch(d);
      if (next != null && next != this && ((Widget) next).vRequestFocus(d, null)) return true;
    }
    return false;
  }

  private void updateFocus() {
    boolean now = focused && (!wasAttached || hasWindowFocus());
    if (browser == null || now == pageFocused) return;
    pageFocused = now;
    browser.focus(now);
  }

  private boolean drawPage() {
    return !paused && width > 0 && height > 0 && (!wasAttached || isShown());
  }

  private boolean openHeight() { return unboundedHeight || lp != null && lp.height == Lp.WRAP; }
  private int openWidth() { return unboundedWidth ? vm.framework.width : 0; }

  @Override void onMeasure(int ws, int hs) {
    if (!vm.nativeWebView || page != null) { super.onMeasure(ws, hs); return; }
    unboundedWidth |= mode(ws) == 0;
    unboundedHeight |= mode(hs) == 0;
    measureChildren(ws, hs);
    int w = mode(ws) == 0 ? (int) Math.ceil(contentWidth * density()) : size(ws);
    int h = (int) Math.ceil(contentHeight * density());
    setMeasuredDimension(w, resolveSizeAndState(h, hs, 0));
  }

  @Override void onSizeChanged(int w, int h, int oldW, int oldH) {
    super.onSizeChanged(w, h, oldW, oldH);
    if (browser != null) resizePage(w, h);
  }

  @Override boolean setFrame(int l, int t, int r, int b) {
    boolean changed = super.setFrame(l, t, r, b);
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
      updateBusy();
    }
    super.onDetachedFromWindow();
    updateFocus();
  }

  @Override void onAttachedToWindow() {
    super.onAttachedToWindow();
    wasAttached = true;
    unboundedWidth = unboundedHeight = false;
    if (browser != null) {
      browser.shown(drawPage());
      updateBusy();
    }
    updateFocus();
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
    updateFocus();
  }

  @Override void onWindowFocusChanged(boolean gain) {
    super.onWindowFocusChanged(gain);
    updateFocus();
  }

  void superScrollTo(int x, int y) { super.scrollTo(x, y); }

  @Override void onOverScrolled(int x, int y, boolean cx, boolean cy) {
    if (browser != null) webInput.overScrolled(x, y);
  }

  @Override void onScrollChanged(int l, int t, int oldl, int oldt) {
    super.onScrollChanged(l, t, oldl, oldt);
    if (browser != null) webInput.follow();
  }

  @Override void computeScroll() {
    if (browser != null) webInput.computeScroll();
  }

  @Override int computeHorizontalScrollRange() { return browser == null ? super.computeHorizontalScrollRange() : width + webInput.maxX; }
  @Override int computeVerticalScrollRange() { return browser == null ? super.computeVerticalScrollRange() : height + webInput.maxY; }

  @Override boolean canScrollVertically(int direction) {
    if (browser == null) return super.canScrollVertically(direction);
    return direction < 0 ? scrollY > 0 : scrollY < webInput.maxY;
  }

  @Override boolean canScrollHorizontally(int direction) {
    if (browser == null) return super.canScrollHorizontally(direction);
    return direction < 0 ? scrollX > 0 : scrollX < webInput.maxX;
  }

  boolean pageUp(boolean top) { return browser != null && webInput.page(false, top); }
  boolean pageDown(boolean bottom) { return browser != null && webInput.page(true, bottom); }
  void flingScroll(int vx, int vy) { if (browser != null) webInput.flingScroll(vx, vy); }

  // ---- Interactive Touch, Wheel, Keyboard & IME ----

  private long sent(java.util.function.Consumer<String> cb) {
    long t = ++this.token;
    lastInputSentAt = System.nanoTime();
    inputCallbacks.put(t, cb);
    updateBusy();
    return t;
  }

  void callPageText(String script, boolean watch, boolean touch, java.util.function.Consumer<String> cb) {
    if (browser == null) return;
    browser.call(sent(cb), script, watch, touch);
  }

  void callPage(String script, boolean watch, boolean touch, java.util.function.Consumer<Map<String, Object>> cb) {
    if (browser == null) return;
    callPageText(script, watch, touch, cb == null ? null : r -> cb.accept(r.startsWith("{") ? BrowserJson.parseObject(r) : Map.of()));
  }

  void tapPage(String script, float xCss, float yCss) {
    if (browser == null) return;
    browser.tap(sent(null), script, xCss, yCss);
  }

  void sendText(int what, String text, int start, int len) {
    if (browser == null) return;
    browser.text(sent(null), what, text, start, len);
  }

  void sendCommand(String name, String clip) {
    if (browser == null) return;
    browser.command(sent(null), name, clip);
  }

  void sendKey(boolean down, int macCode, String text, int mods, boolean repeat, String command, String clip, Keys copy) {
    if (browser == null) return;
    browser.key(sent(r -> { if ("unhandled".equals(r)) unhandledKey(copy); }), down, macCode, text, mods, repeat, command, clip);
  }

  void unhandledKey(Keys e) {
    if (e.action == 0) {
      int to = e.code == 20 ? 130 : e.code == 19 ? 33 : e.code == 21 ? 17 : e.code == 22 ? 66 : 0;
      if (to != 0 && moveFocus(to)) return;
    }
    if (client != null) vm.call(client, "onUnhandledKeyEvent", "(" + WEB + Keys.TYPE + ")V", peer, e.peer);
  }

  @Override boolean onTouchEvent(Motion event) {
    if (browser == null) return super.onTouchEvent(event);
    webInput.touch(event);
    return true;
  }

  @Override boolean onGenericMotionEvent(Motion event) {
    return browser != null && webInput.generic(event) || super.onGenericMotionEvent(event);
  }

  @Override boolean dispatchKeyEvent(Keys e) {
    BrowserProvider.Page owner = browser;
    if (owner == null || WebField.theSystems(e) || client != null &&
        (int) vm.call(client, "shouldOverrideKeyEvent", "(" + WEB + Keys.TYPE + ")Z", peer, e.peer) != 0)
      return super.dispatchKeyEvent(e);
    if (browser != owner) return true;
    return webField.key(e);
  }

  @Override boolean onKeyDown(int code, Keys e) {
    if (browser == null || WebField.theSystems(e)) return super.onKeyDown(code, e);
    return dispatchKeyEvent(e);
  }

  @Override boolean onKeyUp(int code, Keys e) {
    if (browser == null || WebField.theSystems(e)) return super.onKeyUp(code, e);
    return dispatchKeyEvent(e);
  }

  @Override boolean onCheckIsTextEditor() { return browser != null && webField.editable(); }
  @Override Object onCreateInputConnection(Obj info) { return browser == null ? null : webField.connection(info); }

  private Object clipboard() {
    return vm.call(context, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "clipboard");
  }

  static int intVal(Map<String, Object> m, String key, int fallback) {
    Object v = m.get(key);
    return v instanceof Number n ? n.intValue() : fallback;
  }

  static double doubleVal(Map<String, Object> m, String key, double fallback) {
    Object v = m.get(key);
    return v instanceof Number n ? n.doubleValue() : fallback;
  }

  // ---- Public Android WebView API ----

  void loadUrl(String u) { loadUrl(u, null); }

  void loadUrl(String u, Object with) {
    if (u == null || destroyed) return;
    if (vm.nativeWebView) {
      List<String> all = new ArrayList<>();
      if (with instanceof Map<?, ?> map) {
        map.forEach((k, v) -> addHeader(all, k == null ? null : k.toString(), v == null ? null : v.toString()));
      } else if (with instanceof Obj o) {
        Object entries = vm.call(o, "entrySet", "()Ljava/util/Set;");
        Object it = vm.call(entries, "iterator", "()Ljava/util/Iterator;");
        while ((int) vm.call(it, "hasNext", "()Z") != 0) {
          Object entry = vm.call(it, "next", "()Ljava/lang/Object;");
          Object k = vm.call(entry, "getKey", "()Ljava/lang/Object;");
          Object v = vm.call(entry, "getValue", "()Ljava/lang/Object;");
          addHeader(all, k == null ? null : k.toString(), v == null ? null : v.toString());
        }
      }
      if (all.isEmpty()) headers.remove(written(u));
      else headers.put(written(u), all.toArray(new String[0]));
      openNative(u);
      return;
    }
    if (u.startsWith("javascript:")) evaluateJavascript(decode(u.substring(11)), null);
    else loadText(u);
  }

  private void addHeader(List<String> all, String name, String value) {
    for (String s : new String[]{name, value}) {
      if (s != null && BAD_HEADER.matcher(s).find())
        throw new Vm.Thrown(new IllegalArgumentException("HTTP headers must not contain null, CR, or NL characters. Header '" + name + "' has '" + value + "'"));
    }
    if (name != null && !name.isEmpty() && value != null && !name.equalsIgnoreCase("User-Agent")) {
      all.add(name);
      all.add(value);
    }
  }

  void postUrl(String u, byte[] body) {
    if (u == null || destroyed) return;
    if (!vm.nativeWebView) { loadText(u); return; }
    if (!webScheme(scheme(u))) { loadUrl(u); return; }
    if (!reaches()) { refuseApp(u, "POST", () -> postUrl(u, body)); return; }
    byte[] urlBytes = u.trim().getBytes(StandardCharsets.UTF_8);
    byte[] copy = body == null ? new byte[0] : body.clone();
    long formId = ++posts;
    BrowserProvider.Page p = ensurePage();
    if (p != null) p.post(formId, urlBytes, copy);
    loadNative("postUrl", urlBytes, null, null, u.trim(), null, true, formId, 0);
  }

  void loadData(String data, String mime, String encoding) {
    if (destroyed) return;
    if (vm.nativeWebView) {
      String m = mime == null || mime.isEmpty() ? "text/html" : mime.replaceAll("\\s", "");
      String text = data == null ? "" : data;
      if (vm.framework.targetSdk() < 29) text = text.replace("#", "%23");
      boolean base64 = "base64".equalsIgnoreCase(encoding);
      String to = "data:" + m + (base64 ? ";base64" : "") + "," + text;
      loadNative("loadData", asciiUrl(to), null, null, to, null, false, 0, 0);
      return;
    }
    loadTextEntry(new Entry("data:" + mime + "," + data, null, markup("base64".equals(encoding) ? data : decode(data), mime, encoding)));
  }

  void loadDataWithBaseURL(String baseUrl, String data, String mime, String encoding, String historyUrl) {
    if (destroyed) return;
    if (vm.nativeWebView) {
      String base = baseUrl == null || baseUrl.isEmpty() ? "about:blank" : baseUrl;
      if (scheme(base).equals("data")) { loadData(data, mime, encoding); return; }
      String text = data == null ? "" : data;
      byte[] bytes = "base64".equalsIgnoreCase(encoding) ? base64(text) : text.getBytes(StandardCharsets.UTF_8);
      String m = mime == null || mime.isEmpty() ? "text/html" : mime.split(";", 2)[0].trim();
      String hist = historyUrl == null || historyUrl.isEmpty() ? "about:blank" : historyUrl;
      loadNative("loadDataWithBaseURL", bytes, m, base, hist, hist, false, 0, 0);
      return;
    }
    loadTextEntry(new Entry(historyUrl == null || historyUrl.isEmpty() ? "about:blank" : historyUrl, baseUrl, markup(data, mime, null)));
  }

  void evaluateJavascript(String script, Object callback) {
    evaluated = true;
    if (destroyed || script == null) { answerNull(callback); return; }
    if (!vm.nativeWebView || !jsEnabled()) { answerNull(callback); return; }
    BrowserProvider.Page p = ensurePage();
    if (p == null) { answerNull(callback); return; }
    if (callback == null) {
      p.evaluate(script, false, null);
      return;
    }
    long req = ++token;
    evaluations.put(req, callback);
    updateBusy();
    p.evaluate(script, false, json -> vm.framework.loopers.postMain(() -> {
      Object waiting = evaluations.remove(req);
      if (waiting == null) return;
      updateBusy();
      vm.call(waiting, "onReceiveValue", "(Ljava/lang/Object;)V", json);
    }));
  }

  private void answerNull(Object callback) {
    if (callback != null) vm.framework.loopers.postMain(() -> {
      if (!destroyed) vm.call(callback, "onReceiveValue", "(Ljava/lang/Object;)V", "null");
    });
  }

  void postVisualStateCallback(long id, Object callback) {
    if (browser == null) vm.framework.loopers.postMain(() -> vm.call(callback, "onComplete", "(J)V", id));
    else browser.evaluate("0", false, r -> vm.framework.loopers.postMain(() -> vm.call(callback, "onComplete", "(J)V", id)));
  }

  // ---- Back / Forward / Reload / Stop / Save / Restore ----

  private WebHistory.Entry historyEntry(int steps) {
    return destroyed ? null : webHistory.from(stopping ? null : target, steps);
  }

  boolean canGoBack() { return vm.nativeWebView ? canGoBackOrForward(-1) : at > 0; }
  boolean canGoForward() { return vm.nativeWebView ? canGoBackOrForward(1) : at < textHistory.size() - 1; }
  boolean canGoBackOrForward(int n) { return vm.nativeWebView ? historyEntry(n) != null : at + n >= 0 && at + n < textHistory.size(); }
  void goBack() { goBackOrForward(-1); }
  void goForward() { goBackOrForward(1); }

  void goBackOrForward(int n) {
    if (!vm.nativeWebView) {
      if (canGoBackOrForward(n)) { at += n; goText(); }
      return;
    }
    WebHistory.Entry to = historyEntry(n);
    if (to != null) goNative(to);
  }

  private void goNative(WebHistory.Entry to) {
    next = to;
    boolean here = to.item != 0 && gone == null && to.document == documents;
    if (to.form != 0 && !here && to.moved) {
      openNative(to.url);
    } else if (to.form != 0 && !here) {
      ends(to.url, to.form < 0 ? () -> goNative(to) : sendsAgain(to.url, to.form), to.form);
      fail(to.url, -1, "net::ERR_CACHE_MISS", true, "POST", false, false);
    } else if (to.text != null) {
      WebHistory.Text t = to.text;
      loadNative("goBackOrForward", t.data(), t.mime(), t.base(), t.history(), t.history(), t.needsWeb(), 0, 0);
    } else if (to.item != 0 && (here || !headers.containsKey(written(to.url)))) {
      loadNative("goBackOrForward", asciiUrl(to.url), null, null, to.url, null, fetched(scheme(to.url)), 0, to.item);
    } else {
      openNative(to.url);
    }
    next = null;
  }

  void reload() {
    if (!vm.nativeWebView) { if (at >= 0) goText(); return; }
    if (browser == null || !committed || pageUrl == null || pageDataUrl != null || !fetched(scheme(pageUrl))) {
      next = coming != null ? target : webHistory.current();
      if (again != null) again.run();
      next = null;
    } else if (pageForm != 0) {
      resubmission(this::refresh);
    } else {
      refresh();
    }
  }

  private void refresh() {
    if (browser == null || destroyed) return;
    next = webHistory.current();
    loadNative("reload", null, null, null, pageUrl, null, false, pageForm, 0);
  }

  void stopLoading() {
    if (!vm.nativeWebView) return;
    overtake();
    if (browser == null || !loading) return;
    stopping = true;
    browser.stop(loads, coming != null);
  }

  void clearHistory() {
    if (!vm.nativeWebView) {
      if (at >= 0) { Entry now = textHistory.get(at); textHistory.clear(); textHistory.add(now); at = 0; }
      return;
    }
    if (destroyed || !stopping && target != null && target != webHistory.current()) return;
    webHistory.clear();
    if (browser != null) browser.clearHistory();
  }

  Obj copyBackForwardList() {
    Obj o = vm.allocate(LIST);
    Pages list = new Pages(vm, o);
    o.data = list;
    if (vm.nativeWebView) return list.of(webHistory.snapshot(), webHistory.currentIndex());
    List<WebHistory.Snapshot> snaps = textHistory.stream().map(e -> new WebHistory.Snapshot(e.url, e.url, e.url)).toList();
    return list.of(snaps, at);
  }

  Obj saveState(Obj out) {
    if (vm.nativeWebView) {
      byte[] state = out == null || destroyed ? null : webHistory.save();
      if (state == null) return null;
      vm.call(out, "putByteArray", "(" + S + "[B)V", STATE_KEY, state);
      return copyBackForwardList();
    }
    if (at < 0) return null;
    vm.call(out, "putStringArray", "(" + S + "[" + S + ")V", "webview.pages",
        (Object) textHistory.stream().flatMap(e -> java.util.stream.Stream.of(e.url, e.base, e.html)).toArray(String[]::new));
    vm.call(out, "putInt", "(" + S + "I)V", "webview.at", at);
    return copyBackForwardList();
  }

  Obj restoreState(Obj in) {
    if (vm.nativeWebView) {
      if (in == null || destroyed) return null;
      byte[] state = (byte[]) vm.call(in, "getByteArray", "(" + S + ")[B", STATE_KEY);
      if (state == null || !webHistory.restore(state)) return null;
      Obj list = copyBackForwardList();
      url = webHistory.current().url;
      title = webHistory.current().title;
      goNative(webHistory.current());
      return list;
    }
    Object pages = vm.call(in, "getStringArray", "(" + S + ")[" + S, "webview.pages");
    if (!(pages instanceof Object[] all) || all.length == 0 || all.length % 3 != 0) return null;
    textHistory.clear();
    for (int i = 0; i + 2 < all.length; i += 3) textHistory.add(new Entry((String) all[i], (String) all[i + 1], (String) all[i + 2]));
    at = Math.max(0, Math.min(textHistory.size() - 1, (int) vm.call(in, "getInt", "(" + S + ")I", "webview.at")));
    goText();
    return copyBackForwardList();
  }

  // ---- Non-native WebText fallback ----

  private void loadText(String nextUrl) {
    String[] parts = nextUrl.startsWith("data:text/") ? nextUrl.substring(5).split(",", 2) : null;
    String html = parts != null && parts.length == 2 ? markup(decode(parts[1]), parts[0], parts[0].endsWith(";base64") ? "base64" : null)
        : textResult(vm.callStatic(TEXT, "read", "(Landroid/content/Context;" + S + ")" + S, context, nextUrl));
    loadTextEntry(new Entry(nextUrl, nextUrl, html));
  }

  private void loadTextEntry(Entry nextEntry) {
    while (textHistory.size() > at + 1) textHistory.remove(textHistory.size() - 1);
    textHistory.add(nextEntry);
    at++;
    goText();
  }

  private void goText() {
    long gen = ++navigation;
    WebControllers.navigation(vm);
    Entry entry = textHistory.get(at);
    url = entry.url;
    String pageUrl = entry.base == null || entry.base.isEmpty() ? url : entry.base;
    String html = entry.html;
    boolean shown = html != null && (int) vm.callStatic(TEXT, "shows", "(" + S + ")Z", html) != 0;
    boolean blank = pageUrl.equals("about:blank") && html == null;
    title = shown ? textResult(vm.callStatic(TEXT, "title", "(" + S + ")" + S, html)) : pageUrl;
    if (title == null) title = pageUrl;
    if (this.page != null) { removeView(this.page); this.page = null; }
    if (shown) {
      this.page = (View) ((Obj) vm.callStatic(TEXT, "show", "(" + WEB + S + S + "I)Landroid/view/View;", peer, html, entry.base, color)).data;
      Lp all = make();
      all.width = all.height = Lp.MATCH;
      addView(this.page, 0, all);
    } else if (!blank) System.err.println("W/apksim: " + REASON + ": " + pageUrl.substring(0, Math.min(200, pageUrl.length())));
    empty = blank;
    invalidate();
    String name = title;
    vm.framework.loopers.postMain(() -> {
      if (destroyed || gen != navigation) return;
      if (client != null) vm.call(client, "onPageStarted", "(" + WEB + S + "Landroid/graphics/Bitmap;)V", peer, pageUrl, null);
      if (destroyed || gen != navigation) return;
      if (chrome != null) vm.call(chrome, "onProgressChanged", "(" + WEB + "I)V", peer, 100);
      if (destroyed || gen != navigation) return;
      if (chrome != null && shown) vm.call(chrome, "onReceivedTitle", "(" + WEB + S + ")V", peer, name);
      if (!destroyed && gen == navigation && client != null) {
        if (!shown && !blank) vm.call(client, "onReceivedError", "(" + WEB + "I" + S + S + ")V", peer, -1, REASON, pageUrl);
        if (destroyed || gen != navigation || client == null) return;
        vm.call(client, "onPageFinished", "(" + WEB + S + ")V", peer, pageUrl);
      }
    });
  }

  private String markup(String data, String mime, String encoding) {
    return textResult(vm.callStatic(TEXT, "data", "(" + S + S + S + ")" + S, data, mime, encoding));
  }

  private static String textResult(Object result) { return (String) (result instanceof Obj value ? value.data : result); }

  // ---- URL helpers ----

  private static String scheme(String address) {
    int colon = address.indexOf(':');
    return colon < 0 ? "" : address.substring(0, colon).trim().toLowerCase(Locale.ROOT);
  }

  private static String written(String u) {
    Matcher m = WRITTEN.matcher(u.trim());
    if (!m.matches()) return u.trim();
    String sc = m.group(1).toLowerCase(Locale.ROOT), host = m.group(2).toLowerCase(Locale.ROOT);
    String port = sc.equals("https") ? ":443" : ":80";
    if (host.endsWith(port)) host = host.substring(0, host.length() - port.length());
    return sc + "://" + host + (m.group(3).startsWith("/") ? "" : "/") + m.group(3);
  }

  private static String withoutPlace(String of) {
    int hash = of == null ? -1 : of.indexOf('#');
    return hash < 0 ? String.valueOf(of) : of.substring(0, hash);
  }

  private static String pathOf(String u) {
    try { String p = new java.net.URI(u).getPath(); return p == null ? "" : p; }
    catch (Exception e) { return ""; }
  }

  private static byte[] asciiUrl(String u) {
    byte[] in = u.getBytes(StandardCharsets.UTF_8);
    ByteArrayOutputStream out = new ByteArrayOutputStream(in.length + in.length / 4);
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

  private static byte[] base64(String text) {
    try { return Base64.getMimeDecoder().decode(text); }
    catch (IllegalArgumentException e) { return new byte[0]; }
  }

  void failedPart(String reqUrl, String method, WebErrors e) {
    if (client != null && !destroyed) error(request(reqUrl, method, 0, null), e.code(), e.text());
  }

  void iconRefused(String reqUrl, int status, String reasonPhrase, String mime, Map<String, String> hdrs) {
    if (client == null || destroyed) return;
    Obj resp = vm.construct(RESPONSE, "(" + S + S + "Ljava/io/InputStream;)V", mime, null, null);
    vm.put(new FieldRef(RESPONSE, "I", "status"), resp, status);
    vm.put(new FieldRef(RESPONSE, S, "reason"), resp, reasonPhrase == null || reasonPhrase.isEmpty() ? reason(status) : reasonPhrase);
    vm.put(new FieldRef(RESPONSE, "Ljava/util/Map;", "headers"), resp, hdrs == null ? new HashMap<>() : new HashMap<>(hdrs));
    vm.call(client, "onReceivedHttpError", "(" + WEB + REQUEST + RESPONSE + ")V",
        peer, request(reqUrl, "GET", 0, null), resp);
  }

  /** Whether the app has an onReceivedIcon of its own. */
  boolean takesIcons() {
    Obj to = chrome;
    if (to == null) return false;
    String name = "onReceivedIcon", desc = "(" + WEB + "Landroid/graphics/Bitmap;)V";
    if (to.data instanceof Dynamic.Target t && t.matches(name + desc)) return true;
    DexClass c = vm.definition(to.type);
    DexMethod m = c == null ? null : c.select(null, vm.key(name, desc));
    return m != null && !m.owner.type.equals("Landroid/webkit/WebChromeClient;"); // the kit's, which does nothing
  }

  void icon(Obj bitmap) {
    icon = bitmap;
    if (chrome != null && !destroyed) vm.call(chrome, "onReceivedIcon", "(" + WEB + "Landroid/graphics/Bitmap;)V", peer, bitmap);
  }

  static String decode(String s) {
    if (s.indexOf('%') < 0) return s;
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (int i = 0; i < s.length(); ) {
      int code = s.charAt(i) == '%' && i + 2 < s.length() ? digits(s, i + 1) : -1;
      if (code >= 0) { out.write(code); i += 3; continue; }
      int end = s.offsetByCodePoints(i, 1);
      out.writeBytes(s.substring(i, end).getBytes(StandardCharsets.UTF_8));
      i = end;
    }
    return out.toString(StandardCharsets.UTF_8);
  }

  private static int digits(String s, int i) {
    int a = Character.digit(s.charAt(i), 16), b = Character.digit(s.charAt(i + 1), 16);
    return a < 0 || b < 0 ? -1 : a * 16 + b;
  }

  // ---- Misc WebView API ----

  Object[] createWebMessageChannel() {
    return (Object[]) vm.callStatic("Landroid/webkit/WebMessagePort;", "pair", "()[Landroid/webkit/WebMessagePort;");
  }

  void postWebMessage(Obj message, Obj targetOrigin) {
    webMessages.postWebMessage(message, targetOrigin);
  }

  void postPortMessage(int gen, int portId, String data, Object[] ports) {
    webMessages.postToJs(gen, portId, data, ports);
  }

  void closePortInJs(int gen, int portId) {
    webMessages.closeInJs(gen, portId);
  }

  void addWebMessageListener(String name, String[] rules, Obj handler) {
    webMessages.addListener(name, rules, handler);
  }

  void removeWebMessageListener(String name) {
    webMessages.removeListener(name);
  }

  void replyWebMessage(int gen, String name, String data) {
    webMessages.replyListener(gen, name, data);
  }

  int currentMessageGen() { return webMessages.currentGen(); }

  Obj createPrintDocumentAdapter() {
    return createPrintDocumentAdapter("default");
  }

  Obj createPrintDocumentAdapter(String documentName) {
    String name = documentName == null || documentName.isEmpty() ? "default" : documentName;
    Obj adapter = vm.valueObject("Landroid/print/PrintDocumentAdapter;");
    adapter.data = new Dynamic.Target() {
      @Override public boolean matches(String key) {
        return key.equals("onStart()V") || key.equals("onFinish()V")
            || key.startsWith("onLayout(") || key.startsWith("onWrite(");
      }

      @Override public Object call(Vm guest, String key, Object[] words) {
        if (key.equals("onStart()V") || key.equals("onFinish()V")) return null;
        if (key.startsWith("onLayout(")) {
          Obj cancel = words[3] instanceof Obj o ? o : null;
          Obj cb = words[4] instanceof Obj o ? o : null;
          if (cb == null) return null;
          if (cancel != null && (int) guest.call(cancel, "isCanceled", "()Z") != 0) {
            guest.call(cb, "onLayoutCancelled", "()V");
            return null;
          }
          if (destroyed) {
            guest.call(cb, "onLayoutFailed", "(Ljava/lang/CharSequence;)V", "WebView destroyed");
            return null;
          }
          Obj builder = guest.construct("Landroid/print/PrintDocumentInfo$Builder;", "(Ljava/lang/String;)V", name);
          guest.call(builder, "setContentType", "(I)Landroid/print/PrintDocumentInfo$Builder;", 0);
          guest.call(builder, "setPageCount", "(I)Landroid/print/PrintDocumentInfo$Builder;", 1);
          Obj info = (Obj) guest.call(builder, "build", "()Landroid/print/PrintDocumentInfo;");
          guest.call(cb, "onLayoutFinished", "(Landroid/print/PrintDocumentInfo;Z)V", info, 1);
          return null;
        }
        if (key.startsWith("onWrite(")) {
          Obj dest = words[2] instanceof Obj o ? o : null;
          Obj cancel = words[3] instanceof Obj o ? o : null;
          Obj cb = words[4] instanceof Obj o ? o : null;
          if (cb == null) return null;
          if (cancel != null && (int) guest.call(cancel, "isCanceled", "()Z") != 0) {
            guest.call(cb, "onWriteCancelled", "()V");
            return null;
          }
          if (destroyed || dest == null) {
            guest.call(cb, "onWriteFailed", "(Ljava/lang/CharSequence;)V", destroyed ? "WebView destroyed" : "Missing destination");
            return null;
          }
          try {
            Obj pdf = guest.construct("Landroid/graphics/pdf/PdfDocument;");
            int pw = Math.max(1, width > 0 ? width : 612);
            int ph = Math.max(1, height > 0 ? height : 792);
            Obj pageBuilder = guest.construct("Landroid/graphics/pdf/PdfDocument$PageInfo$Builder;", "(III)V", pw, ph, 1);
            Obj pageInfo = (Obj) guest.call(pageBuilder, "create", "()Landroid/graphics/pdf/PdfDocument$PageInfo;");
            Obj pageObj = (Obj) guest.call(pdf, "startPage", "(Landroid/graphics/pdf/PdfDocument$PageInfo;)Landroid/graphics/pdf/PdfDocument$Page;", pageInfo);
            Obj canvas = (Obj) guest.call(pageObj, "getCanvas", "()Landroid/graphics/Canvas;");
            onDraw(canvas);
            guest.call(pdf, "finishPage", "(Landroid/graphics/pdf/PdfDocument$Page;)V", pageObj);
            Obj fd = (Obj) guest.call(dest, "getFileDescriptor", "()Ljava/io/FileDescriptor;");
            Obj fos = guest.construct("Ljava/io/FileOutputStream;", "(Ljava/io/FileDescriptor;)V", fd);
            try {
              guest.call(pdf, "writeTo", "(Ljava/io/OutputStream;)V", fos);
            } finally {
              guest.call(fos, "flush", "()V");
              guest.call(pdf, "close", "()V");
            }
            Object allPages = guest.callField("Landroid/print/PageRange;", "ALL_PAGES", "Landroid/print/PageRange;");
            Object[] written = (Object[]) Interpreter.newArray(guest, "[Landroid/print/PageRange;", 1);
            written[0] = allPages;
            guest.call(cb, "onWriteFinished", "([Landroid/print/PageRange;)V", (Object) written);
          } catch (RuntimeException e) {
            guest.call(cb, "onWriteFailed", "(Ljava/lang/CharSequence;)V", e.getMessage() == null ? e.toString() : e.getMessage());
          }
          return null;
        }
        return null;
      }
    };
    return adapter;
  }

  void addJavascriptInterface(Object o, String name) {
    if (vm.nativeWebView && o instanceof Obj target && name != null && !destroyed) bridge.add(name, target);
  }
  void removeJavascriptInterface(String name) { bridge.remove(name); }
  void setWebViewClient(Obj v) {
    if (client != v) webIcons.clear();
    client = v;
  }
  Obj getWebViewClient() { return client; }
  void setWebChromeClient(Obj v) { chrome = v; }
  Obj getWebChromeClient() { return chrome; }
  void setDownloadListener(Object v) { downloads = v; }
  void setFindListener(Object v) { finds = v; }
  void findAllAsync(String text) {
    Object l = finds;
    if (l != null) vm.framework.loopers.postMain(() -> vm.call(l, "onFindResultReceived", "(IIZ)V", 0, 0, 1));
  }
  int findAll(String text) { findAllAsync(text); return 0; }
  void findNext(boolean on) { findAllAsync(null); }
  Obj getWebViewLooper() { return (Obj) vm.callStatic("Landroid/os/Looper;", "getMainLooper", "()Landroid/os/Looper;"); }
  Obj getWebViewRenderProcess() { return null; }
  static Obj getSafeBrowsingPrivacyPolicyUrl(Vm vm) { return GuestUri.parse("https://policies.google.com/privacy"); }
  static Object getWebViewClassLoader(Vm vm) { return vm.call(vm.framework.app, "getClassLoader", "()Ljava/lang/ClassLoader;"); }
  static Obj getCurrentWebViewPackage(Vm vm) { return Packages.webView(vm, false); }

  String getUrl() { return url; }
  String getOriginalUrl() {
    if (!vm.nativeWebView) return url;
    return coming != null && target == null || webHistory.current() == null ? url : webHistory.current().original;
  }
  String getTitle() {
    if (!vm.nativeWebView) return title;
    return url == null ? title.isEmpty() ? null : title : WebHistory.title(title, url);
  }
  Obj getFavicon() { return icon; }
  int getProgress() { return progress; }
  int getContentHeight() { return contentHeight; }
  float getScale() { return density(); }
  void clearCache(boolean files) { webIcons.clear(); }
  void clearFormData() {}
  void clearMatches() {}
  void clearSslPreferences() {}
  void freeMemory() {}
  void evalInternal(String script) {
    if (browser != null && !destroyed && jsEnabled()) browser.evaluate(script, false, null);
  }

  void evalInFrame(long frameToken, String expectedOrigin, String script) {
    if (browser == null || destroyed || !jsEnabled()) return;
    if (Mac.profiles()) Mac.evaluateInFrame(browser.id(), frameToken, expectedOrigin, script);
    else browser.evaluate(script, false, null);
  }

  void destroy() {
    destroyed = true;
    webIcons.clear();
    webSockets.closeAll();
    webMessages.closeAll();
    closePage();
    bridge.clear();
    if (bridgeThread != null) vm.call(bridgeThread, "quitSafely", "()Z");
    client = chrome = null;
    downloads = null;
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

  @Override void setBackgroundColor(int c) {
    color = c;
    if (browser != null) browser.transparent((c >>> 24) < 255);
    invalidate();
  }

  @Override void onDraw(Obj canvas) {
    if (browser != null) webInput.follow();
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
      for (String line : new String[]{vm.nativeWebView ? "Webpage not available" : "Web page (not shown: no WebView in this engine)", url == null ? "" : url}) {
        while (line.length() > 8 && m.stringWidth(line) > width - 48) line = line.substring(0, line.length() - 4) + "\u2026";
        g.drawString(line, Math.max(24, (width - m.stringWidth(line)) / 2), y);
        y += 48;
      }
    });
  }

  @Override Object getAccessibilityClassName() { return "android.webkit.WebView"; }
}
