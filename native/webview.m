// android.webkit.WebView's pages on the Mac's WKWebView (dev.apksim.webview; docs/internals/webview.md). Loaded when
// an app first loads a page, never before.
//
// Each Android WebView has a WKWebView in a window of its own that is never seen (far off every screen, transparent),
// so a page lays out, runs its timers and paints as a visible one, headless or not. Its picture reaches the app as
// snapshots: BGRA pixels (Skia's order on macOS), copied into the Bitmap WebView.onDraw draws, so HWUI, `shot` and
// `record` see a page as they see any view.
//
// Threads. WKWebView and its delegates belong to the AppKit main thread. Java only queues blocks there and never waits
// for one; what WebKit reports goes into a queue that one Java thread (apksim-webview) empties in nativeNextEvent. So
// neither main thread waits for the other. A page's script that calls a @JavascriptInterface method is stopped inside
// prompt() until Java answers, which is how the call returns a value.
//
// Network. WebKit loads in helper processes that launchd starts, outside the launcher's sandbox: `--no-network` does
// not hold for them, nor does the network tap see them. Until pages have the network through apksim's own layer they
// have none: see `closed` below, which refuses to make a page unless every part of that is in place.
#import <Cocoa/Cocoa.h>
#import <Network/Network.h>
#import <WebKit/WebKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <fcntl.h>
#include <jni.h>
#include <sys/mman.h>
#include <unistd.h>

enum {                 // the same numbers in Mac.java
  EV_STATE = 1,        // progress | title
  EV_STARTED = 2,      // | url
  EV_COMMITTED = 3,    // 1: a load of the app's | url
  EV_FINISHED = 4,     // content width, height (CSS px) | url, title
  EV_ERROR = 5,        // code | url, domain, description
  EV_REFUSED = 6,      // main frame, redirect, user gesture | url, method
  EV_BRIDGE = 7,       // call | json
  EV_EVAL = 8,         // callback | json
  EV_FRAME = 9,        // width, height (pixels: BGRA premultiplied, freed by nativeFree)
  EV_SIZE = 10,        // content width, height (CSS px)
  EV_DIALOG = 11,      // | alert, confirm or prompt
  EV_CRASHED = 12,      // 1: no page could be made | why
  EV_BLOCKED = 13,      // | url
  EV_STOPPED = 14,      // nativeStop's token | url
};

@interface Ev : NSObject {
 @public
  int type;
  long long view;
  long long n[3];
  void *pixels;
  size_t pixelBytes;
}
@property(strong) NSArray<NSString *> *strs;
@end
@implementation Ev
@end

static NSCondition *queueLock;
static NSMutableArray<Ev *> *queue;

static void push(Ev *e) {
  [queueLock lock];
  [queue addObject:e];
  [queueLock signal];
  [queueLock unlock];
}

static void emit(int type, long long view, long long a, long long b, long long c, NSArray<NSString *> *strs) {
  Ev *e = [Ev new];
  e->type = type;
  e->view = view;
  e->n[0] = a;
  e->n[1] = b;
  e->n[2] = c;
  e.strs = strs;
  push(e);
}

// Not the GCD main queue: with a window the main thread is inside [NSApp run] (simwindow.m).
static void onMain(dispatch_block_t block) {
  CFRunLoopRef main = CFRunLoopGetMain();
  CFRunLoopPerformBlock(main, kCFRunLoopCommonModes, block);
  CFRunLoopWakeUp(main);
}

static void onMainAfter(double seconds, dispatch_block_t block) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0),
                 ^{ onMain(block); });
}

static NSString *str(JNIEnv *env, jstring s) {
  if (!s) return nil;
  jsize n = (*env)->GetStringLength(env, s);
  const jchar *c = (*env)->GetStringChars(env, s, NULL);
  NSString *r = [NSString stringWithCharacters:c length:n];
  (*env)->ReleaseStringChars(env, s, c);
  return r;
}

static NSString *urlString(NSURL *u) { return u.absoluteString ?: @""; }

// ---------------------------------------------------------------- no network

// What WebKit can reach something with that a content rule list does not cover, or uses a service of the Mac's: turned
// off by name. A page then finds no RTCPeerConnection (which sends UDP whatever the rules say), no speech recognition
// (a server of Apple's, and the microphone), no speech, no notifications. The rules do hold for a SharedWorker (seen on
// macOS 26), but it does not run in the page they were given to; Android's WebView has neither it nor navigator.share.
static NSArray<NSString *> *offFeatures(void) {
  return @[@"PeerConnectionEnabled", @"WebTransportEnabled", @"MediaDevicesEnabled", @"LinkDNSPrefetchEnabled", @"LinkPreconnect",
           @"LinkPreconnectEarlyHintsEnabled", @"SpeechRecognitionEnabled", @"SpeechSynthesisAPIEnabled", @"NotificationsEnabled",
           @"SharedWorkerEnabled", @"WebShareEnabled"];
}

static NSArray *webkitFeatures(void) {
  SEL list = NSSelectorFromString(@"_features");
  return [WKPreferences respondsToSelector:list] ? ((NSArray * (*)(id, SEL))objc_msgSend)([WKPreferences class], list) : @[];
}

// Nil when the features are off, or the name of one that is not: each one this WebKit has must read back as off, and it
// must have those that reach the network past the rule list, so a WebKit that renames them stops pages rather than open
// them. WebTransport is asked for where it was seen (macOS 26): an older WebKit may not have it at all. DNS prefetching
// has no such switch on macOS 27.2: namesAreKept() asks about it there.
static NSString *featureLeftOn(WKPreferences *p) {
  SEL set = NSSelectorFromString(@"_setEnabled:forFeature:"), get = NSSelectorFromString(@"_isEnabledForFeature:");
  if (![p respondsToSelector:set] || ![p respondsToSelector:get]) return @"any feature";
  NSMutableSet *left = [NSMutableSet setWithArray:@[@"PeerConnectionEnabled", @"LinkPreconnect"]];
  if (@available(macOS 26.0, *)) [left addObject:@"WebTransportEnabled"];
  for (id f in webkitFeatures()) {
    NSString *key = [f valueForKey:@"key"];
    if (![offFeatures() containsObject:key]) continue;
    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(p, set, NO, f);
    if (((BOOL (*)(id, SEL, id))objc_msgSend)(p, get, f)) return key;
    [left removeObject:key];
  }
  return left.anyObject;
}

static WKWebsiteDataStore *dataStore;
static WKContentRuleList *ruleList;
static NSString *whyNot;  // no page can be made: the reason, said once by Java
static BOOL ready;
static NSMutableArray<dispatch_block_t> *waiting;

// Runs `block` once it is known whether a page can be shut off from the network. Three things do that, in the order
// they matter: a content rule list that blocks every address but data:, blob: and about: (WebKit applies it to
// documents, subresources, fetch, workers, WebSockets and media); the features above; and a proxy nothing listens on,
// for what WebKit's network process would do by itself (it exempts this machine's own addresses, so it is not enough).
// Where WebKit has no feature for DNS prefetching (macOS 27.2), the proxy stands in for it: namesAreKept().
static void whenReady(dispatch_block_t block) {
  if (ready) {
    block();
    return;
  }
  [waiting addObject:[block copy]];
}

static void pagesAreReady(void) {
  if (ready) return;
  ready = YES;
  NSArray<dispatch_block_t> *run = [waiting copy];
  [waiting removeAllObjects];
  for (dispatch_block_t b in run) b();
}

// <link rel=dns-prefetch> sends a name the page chose to the Mac's DNS server, and WebKit on macOS 27.2 has no
// LinkDNSPrefetchEnabled to turn off (-[WKPreferences _setDNSPrefetchingEnabled:] is there and does nothing). The rule
// list stops it, and so does a data store with a proxy, which this one has. WebKit can be asked about the second, so it
// is, in place of the switch: no page is made unless it says that names cannot be looked up. WebKit's network process
// answers, and when that ends first every question still open is answered NO. So a store without a proxy is asked right
// after, of the same process: its YES says that the NO before it was an answer.
static void namesAreKept(void) {
  for (id f in webkitFeatures()) {
    if ([[f valueForKey:@"key"] isEqual:@"LinkDNSPrefetchEnabled"]) {
      pagesAreReady();
      return;
    }
  }
  NSString *no = @"this macOS's WebKit cannot be told to keep a page from looking up names";
  SEL ask = NSSelectorFromString(@"_canPrefetchDNSForTesting:");
  if (![dataStore respondsToSelector:ask]) {
    whyNot = no;
    pagesAreReady();
    return;
  }
  void (*canPrefetch)(id, SEL, void (^)(BOOL)) = (void (*)(id, SEL, void (^)(BOOL)))objc_msgSend;
  __block BOOL can = YES;
  canPrefetch(dataStore, ask, ^(BOOL answer) { can = answer; });
  canPrefetch([WKWebsiteDataStore nonPersistentDataStore], ask, ^(BOOL answered) {
    if (!answered) whyNot = @"WebKit's network process ended before it said whether it looks up names";
    else if (can) whyNot = no;
    pagesAreReady();
  });
  onMainAfter(20, ^{  // no answer is not a no
    if (!ready) whyNot = @"WebKit did not say within 20 s whether it looks up names";
    pagesAreReady();
  });
}

static void closeNetwork(NSString *ruleDir) {
  if (@available(macOS 14.0, *)) {
    nw_proxy_config_t none = nw_proxy_config_create_socksv5(nw_endpoint_create_host("127.0.0.1", "1"));
    nw_proxy_config_set_failover_allowed(none, false);
    dataStore.proxyConfigurations = @[none];
  } else {
    whyNot = @"pages need macOS 14 or later";
  }
  // One rule per scheme: WebKit's expressions have no alternation.
  NSString *allow = @",{\"trigger\":{\"url-filter\":\"^%@:\"},\"action\":{\"type\":\"ignore-previous-rules\"}}";
  NSMutableString *rules = [@"[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"block\"}}" mutableCopy];
  for (NSString *s in @[@"data", @"blob", @"about"]) [rules appendFormat:allow, s];
  [rules appendString:@"]"];
  // In the run's scratch folder: the default store is in ~/Library, which the launcher's sandbox keeps from this process.
  WKContentRuleListStore *store = [WKContentRuleListStore storeWithURL:[NSURL fileURLWithPath:ruleDir isDirectory:YES]];
  [store compileContentRuleListForIdentifier:@"apksim-no-network" encodedContentRuleList:rules
                           completionHandler:^(WKContentRuleList *list, NSError *error) {
    ruleList = list;
    if (!list) whyNot = [NSString stringWithFormat:@"the rules that keep a page off the network did not compile: %@", error.localizedDescription];
    if (whyNot) pagesAreReady();
    else namesAreKept();
  }];
}

// ---------------------------------------------------------------- memory

// With its first page WebKit asks which of the Mac's sharing services take an image or a selection, for a menu no page
// here has. AppKit loads them all and draws their icons, which cost 10 MB for good in about every other run (Core Image
// brings Metal's compiler cache in). WebKit asks from a background queue; anybody else's question is answered as ever.
static void noSharingServices(void) {
  SEL ask = NSSelectorFromString(@"getSharingServicesForItems:mask:completion:");
  Method m = class_getClassMethod(NSSharingService.class, ask);
  if (!m) return;
  typedef void (^Done)(NSArray *);
  void (*real)(id, SEL, NSArray *, NSUInteger, Done) = (void (*)(id, SEL, NSArray *, NSUInteger, Done))method_getImplementation(m);
  method_setImplementation(m, imp_implementationWithBlock(^(id self, NSArray *items, NSUInteger mask, Done done) {
    if (NSThread.isMainThread) real(self, ask, items, mask, done);
    else if (done) done(@[]);
  }));
}

// ---------------------------------------------------------------- a page

// WebKit paints and runs timers at full rate only for a page it takes for visible and active.
@interface WebHostWindow : NSWindow
@end
@implementation WebHostWindow
- (BOOL)isKeyWindow { return YES; }
- (BOOL)isMainWindow { return YES; }
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface SimWebView : NSObject <WKNavigationDelegate, WKUIDelegate>
@end

static NSMutableDictionary<NSNumber *, SimWebView *> *views;
static NSString *bridgePrefix;
static long long nextCall = 1;
static NSMutableDictionary<NSNumber *, void (^)(NSString *)> *calls;   // @JavascriptInterface calls in progress
static NSMutableDictionary<NSNumber *, NSNumber *> *callOwner;         // call -> view

// Refusing a navigation makes the system's WebKit print a backtrace of this thread to stderr
// (WebFramePolicyListenerProxy::ignore, macOS 26), which reads like a crash in the app's log. The refusal runs with
// stderr on a pipe; what was written meanwhile goes on to the real stderr but for the backtrace's frames.
static void refusing(dispatch_block_t refuse) {
  int fds[2];
  fflush(stderr);
  int saved = dup(STDERR_FILENO);
  if (saved < 0 || pipe(fds) != 0) {
    if (saved >= 0) close(saved);
    refuse();
    return;
  }
  fcntl(fds[0], F_SETFL, O_NONBLOCK);
  fcntl(fds[1], F_SETFL, O_NONBLOCK);  // a full pipe drops, rather than stop the main thread
  dup2(fds[1], STDERR_FILENO);
  close(fds[1]);
  refuse();
  fflush(stderr);
  dup2(saved, STDERR_FILENO);
  close(saved);
  NSMutableData *said = [NSMutableData data];
  char buf[4096];
  for (ssize_t n; (n = read(fds[0], buf, sizeof buf)) > 0;) [said appendBytes:buf length:(NSUInteger)n];
  close(fds[0]);
  NSString *text = said.length ? [[NSString alloc] initWithData:said encoding:NSUTF8StringEncoding] : nil;
  if (!text) {
    fwrite(said.bytes, 1, said.length, stderr);
    return;
  }
  NSRegularExpression *frame = [NSRegularExpression regularExpressionWithPattern:@"^\\d+\\s+0x[0-9a-f]+ " options:0 error:NULL];
  for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
    if (line.length && ![frame firstMatchInString:line options:0 range:NSMakeRange(0, line.length)]) fprintf(stderr, "%s\n", line.UTF8String);
  }
}

static NSString *withoutFragment(NSURL *u) {
  NSString *s = urlString(u);
  NSRange hash = [s rangeOfString:@"#"];
  return hash.location == NSNotFound ? s : [s substringToIndex:hash.location];
}

// The page's title and size. The height of a page shorter than the view is what its content takes, not the view's; one
// laid out for no height (openHeight) says it itself. %@: the height it is laid out for.
static NSString *const PAGE_FACTS = @"(function(){var d=document.documentElement,b=document.body;if(!d)return[document.title,0,0];"
    "var y=window.scrollY,h=d.scrollHeight;if(h<=%@)h=Math.max(d.getBoundingClientRect().bottom,b?b.getBoundingClientRect().bottom:0)+y;"
    "return[document.title,d.scrollWidth,Math.ceil(h)]})()";

// A script in the page as Android evaluates one: not as if the user had touched the page. WKWebView's public
// evaluateJavaScript: counts as a touch, and with one a page may write the Mac's clipboard and open menus on its screen.
static SEL evaluateSelector(void) {
  return NSSelectorFromString(@"_evaluateJavaScript:asAsyncFunction:withSourceURL:withArguments:forceUserGesture:inFrame:inWorld:completionHandler:");
}

static void evaluate(WKWebView *web, NSString *script, WKContentWorld *world, void (^then)(id result, NSError *error)) {
  ((void (*)(id, SEL, NSString *, BOOL, NSURL *, NSDictionary *, BOOL, WKFrameInfo *, WKContentWorld *, void (^)(id, NSError *)))objc_msgSend)(
      web, evaluateSelector(), script, NO, nil, nil, NO, nil, world, then);
}

@implementation SimWebView {
 @public
  long long ident;
  WKWebView *web;
  WebHostWindow *window;
  int widthPx, heightPx;
  float density;
  BOOL javaScript, destroyed;
  NSMapTable<WKNavigation *, NSString *> *appLoads;  // the app's own loads WebKit still has (weak), and their addresses
  __weak WKNavigation *newest;  // the last of them
  BOOL starting;                // it has neither committed nor failed yet
  dispatch_block_t held;        // the load that takes its place once it has done either
  int openWidth;    // pixels to lay the page out for where the view's width is the page's own; 0: the view's
  BOOL openHeight;  // the view's height is the page's own
  BOOL shown, snapshotting, frameOut, timerArmed, forceFrame;
  CFAbsoluteTime changedAt;
  uint64_t lastHash, lookTurn;
  long long contentWidth, contentHeight;
}

- (CGFloat)scale { return density > 0 ? density : 1; }

- (NSRect)pageFrame { return NSMakeRect(0, 0, MAX(1, widthPx / self.scale), MAX(1, heightPx / self.scale)); }

// The page's devicePixelRatio is the Android display's density, whatever screen the Mac has, or none.
- (void)applyDensity {
  SEL s = NSSelectorFromString(@"_setOverrideDeviceScaleFactor:");
  if ([web respondsToSelector:s]) ((void (*)(id, SEL, CGFloat))objc_msgSend)(web, s, self.scale);
}

// The size a page is laid out for: the view's, but where the view asks the page for its size. There a page that asks
// back (100vh and a line more, height: 100% and a margin) would grow with every answer, so it is laid out for next to no
// height, as Chromium does for a WebView with wrap_content, and for the display's width.
- (void)applyLayout {
  SEL mode = NSSelectorFromString(@"_setLayoutMode:"), size = NSSelectorFromString(@"_setFixedLayoutSize:");
  if (![web respondsToSelector:mode] || ![web respondsToSelector:size]) return;  // it grows as far as SimWebView.viewport lets it
  BOOL fixed = openWidth > 0 || openHeight;
  ((void (*)(id, SEL, NSUInteger))objc_msgSend)(web, mode, fixed ? 1 : 0);  // _WKLayoutModeFixedSize, _WKLayoutModeViewSize
  if (!fixed) return;
  NSSize own = self.pageFrame.size;
  CGSize to = CGSizeMake(openWidth > 0 ? openWidth / self.scale : own.width, openHeight ? 1 : own.height);
  // WebKit passes on only a size that is another, and forgets it in the page's process when the mode changes or the
  // page gets a new process, as it may with each load: so another one first, and all of it again at every commit.
  ((void (*)(id, SEL, CGSize))objc_msgSend)(web, size, CGSizeMake(to.width, to.height + 1));
  ((void (*)(id, SEL, CGSize))objc_msgSend)(web, size, to);
}

// What a page can read of the app: its user agent, and the app's theme, not the Mac's, for prefers-color-scheme.
- (void)applyAgent:(NSString *)userAgent dark:(BOOL)dark {
  web.customUserAgent = userAgent;
  web.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
}

// The reason no page can be made, or nil.
- (NSString *)create {
  if (whyNot) return whyNot;
  WKWebViewConfiguration *cfg = [[WKWebViewConfiguration alloc] init];
  cfg.websiteDataStore = dataStore;
  cfg.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAll;
  NSString *on = featureLeftOn(cfg.preferences);
  if (on) return [NSString stringWithFormat:@"this macOS's WebKit cannot be told to turn %@ off", on];
  if (![WKWebView instancesRespondToSelector:evaluateSelector()]) return @"this macOS's WebKit runs an app's scripts only as if the user had touched the page";
  [cfg.userContentController addContentRuleList:ruleList];
  web = [[WKWebView alloc] initWithFrame:self.pageFrame configuration:cfg];
  web.navigationDelegate = self;
  web.UIDelegate = self;
  web.allowsMagnification = NO;
  appLoads = [NSMapTable weakToStrongObjectsMapTable];
  [self applyDensity];
  [self applyLayout];
  SEL mute = NSSelectorFromString(@"_setPageMuted:");
  if ([web respondsToSelector:mute]) ((void (*)(id, SEL, NSUInteger))objc_msgSend)(web, mute, 1);  // no sound from the Mac
  // A window off every screen is occluded, and WebKit stops painting for one.
  SEL occlusion = NSSelectorFromString(@"_setWindowOcclusionDetectionEnabled:");
  if ([web respondsToSelector:occlusion]) ((void (*)(id, SEL, BOOL))objc_msgSend)(web, occlusion, NO);
  window = [[WebHostWindow alloc] initWithContentRect:NSOffsetRect(self.pageFrame, -30000, -30000) styleMask:NSWindowStyleMaskBorderless
                                              backing:NSBackingStoreBuffered defer:NO];
  window.releasedWhenClosed = NO;
  window.alphaValue = 0;
  window.ignoresMouseEvents = YES;
  window.excludedFromWindowsMenu = YES;
  window.hasShadow = NO;
  window.collectionBehavior = NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorIgnoresCycle | NSWindowCollectionBehaviorStationary;
  window.contentView = web;
  [window orderBack:nil];
  [web addObserver:self forKeyPath:@"estimatedProgress" options:0 context:NULL];
  [web addObserver:self forKeyPath:@"title" options:0 context:NULL];
  return nil;
}

- (void)resizeTo:(int)w height:(int)h density:(float)d {
  widthPx = w;
  heightPx = h;
  if (d != density) {
    density = d;
    [self applyDensity];
  }
  [window setFrame:NSOffsetRect(self.pageFrame, -30000, -30000) display:NO];
  web.frame = self.pageFrame;
  [self applyLayout];
  forceFrame = YES;
  [self measure];
  [self changed];
}

- (void)destroy {
  if (destroyed) return;
  destroyed = YES;
  held = nil;
  [views removeObjectForKey:@(ident)];
  // WebKit raises if a completion handler it gave out is dropped uncalled.
  for (NSNumber *k in [callOwner allKeysForObject:@(ident)]) {
    void (^done)(NSString *) = calls[k];
    [calls removeObjectForKey:k];
    [callOwner removeObjectForKey:k];
    done(nil);
  }
  if (web) {
    [web removeObserver:self forKeyPath:@"estimatedProgress"];
    [web removeObserver:self forKeyPath:@"title"];
  }
  web.navigationDelegate = nil;
  web.UIDelegate = nil;
  [web stopLoading];
  window.contentView = nil;
  [window close];
  web = nil;
  window = nil;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  if (destroyed) return;
  emit(EV_STATE, ident, lround(web.estimatedProgress * 100), 0, 0, @[web.title ?: @""]);
  [self changed];
}

- (void)facts:(void (^)(NSString *title, long long w, long long h))then {
  long long view = ident;
  NSString *script = [NSString stringWithFormat:PAGE_FACTS, openHeight ? @"0" : @"window.innerHeight"];
  evaluate(web, script, WKContentWorld.defaultClientWorld, ^(id r, NSError *error) {
    if (!views[@(view)]) return;
    BOOL ok = [r isKindOfClass:[NSArray class]] && [r count] == 3;
    then(ok ? [r[0] description] : @"", ok ? [r[1] longLongValue] : 0, ok ? [r[2] longLongValue] : 0);
  });
}

// The page's size again, for Java when it is another.
- (void)measure {
  [self facts:^(NSString *title, long long cw, long long ch) {
    if (cw == self->contentWidth && ch == self->contentHeight) return;
    self->contentWidth = cw;
    self->contentHeight = ch;
    emit(EV_SIZE, self->ident, cw, ch, 0, nil);
  }];
}

// ---------------------------------------------------------------- navigation

// A load of the app's own, by the navigation nativeLoad was given for it: it may start one before WebKit has asked about
// the last, or while the page is on its way elsewhere. A WebKit that does not name the navigation is asked by address.
- (BOOL)isAppLoad:(WKNavigationAction *)action {
  SEL s = NSSelectorFromString(@"_mainFrameNavigation");
  if (![action respondsToSelector:s])
    return action.navigationType == WKNavigationTypeOther && [appLoads.objectEnumerator.allObjects containsObject:urlString(action.request.URL)];
  WKNavigation *navigation = ((WKNavigation * (*)(id, SEL))objc_msgSend)(action, s);
  return navigation && [appLoads objectForKey:navigation];
}

// What a page may go to by itself: the schemes above, and a place in the document it already is. Anything else is
// refused here, before WebKit opens a connection (it does so on being allowed, whatever the rules say of the load
// after it), and Java decides what the app hears.
- (void)webView:(WKWebView *)w decidePolicyForNavigationAction:(WKNavigationAction *)action preferences:(WKWebpagePreferences *)preferences
    decisionHandler:(void (^)(WKNavigationActionPolicy, WKWebpagePreferences *))decisionHandler {
  preferences.allowsContentJavaScript = javaScript;
  NSURL *url = action.request.URL;
  BOOL main = !action.targetFrame || action.targetFrame.isMainFrame;
  BOOL mine = main && [self isAppLoad:action];
  BOOL again = action.navigationType == WKNavigationTypeReload || action.navigationType == WKNavigationTypeFormSubmitted
      || action.navigationType == WKNavigationTypeFormResubmitted;
  BOOL inPage = !again && url.fragment && [withoutFragment(url) isEqualToString:withoutFragment(main ? w.URL : action.targetFrame.request.URL)];
  BOOL local = [@[@"about", @"data", @"blob", @"javascript"] containsObject:url.scheme.lowercaseString ?: @""];
  if (action.targetFrame && !action.shouldPerformDownload && (mine || local || inPage)) {
    decisionHandler(WKNavigationActionPolicyAllow, preferences);
    return;
  }
  refusing(^{ decisionHandler(WKNavigationActionPolicyCancel, preferences); });
  // A download is no navigation to an app: it would hear of it in its DownloadListener.
  if (action.shouldPerformDownload) return;
  BOOL redirect = NO;
  @try {
    redirect = [[action valueForKey:@"_isRedirect"] boolValue];
  } @catch (NSException *e) {
  }
  emit(EV_REFUSED, ident, main, redirect, action.navigationType == WKNavigationTypeLinkActivated, @[urlString(url), action.request.HTTPMethod ?: @"GET"]);
}

// The rule list blocked a load inside a page (an image, a fetch, a socket). WebKit's own name for this is private; without
// it only the page notices.
- (void)_webView:(WKWebView *)w contentRuleListWithIdentifier:(NSString *)identifier performedAction:(id)action forURL:(NSURL *)url {
  emit(EV_BLOCKED, ident, 0, 0, 0, @[urlString(url)]);
}

// Loads come one at a time: asked for a second while it decides on the first, WebKit drops the first with a backtrace on
// stderr that `refusing` cannot catch. Asked for it once the first has started but not committed, with a new process on
// its way for the first's origin, WebKit commits the first and drops the second without a word. So the second is held
// until the first has committed or failed, and the last one held counts.
- (void)load:(dispatch_block_t)go {
  if (!starting) {
    go();
    return;
  }
  BOOL first = !held;
  held = go;
  if (first) [self release:20];
}

// stopLoading(), or a load Java refused. Asked in the same turn as the load, WebKit stops and never says so, or does not
// stop: so it takes its turn as a load does, and says itself that it was done. `token` is Java's, to know which it was.
- (void)stop:(long long)token {
  __weak SimWebView *me = self;  // which keeps the block
  [self load:^{
    SimWebView *v = me;
    if (!v) return;
    v->newest = nil;  // what WebKit still says of the load is of no load the app waits for
    emit(EV_STOPPED, v->ident, token, 0, 0, @[urlString(v->web.URL)]);
    [v->web stopLoading];
    [v measure];
    v->forceFrame = YES;
    [v changed];
  }];
}

// Should WebKit never say so: once it has no load any more, or after `seconds` at most. Sooner would lose the load on a
// Mac too busy to start a process.
- (void)release:(int)seconds {
  long long view = ident;
  WKNavigation *of = newest;
  onMainAfter(2, ^{
    SimWebView *v = views[@(view)];
    if (!v || !v->held || v->newest != of) return;
    if (seconds > 2 && v->web.loading) [v release:seconds - 2];
    else [v settled];
  });
}

// Not from within WebKit's own call: a load begun there may never be heard of again.
- (void)settled {
  if (!held) starting = NO;
  if (!starting) return;
  long long view = ident;
  onMain(^{
    SimWebView *v = views[@(view)];
    if (!v) return;
    v->starting = NO;
    dispatch_block_t go = v->held;
    v->held = nil;
    if (go) go();
  });
}

// A load of the app's with another after it: the app hears of the last only, and Java still waits for that.
- (BOOL)superseded:(WKNavigation *)navigation {
  return navigation && [appLoads objectForKey:navigation] && (held || navigation != newest);
}

- (void)webView:(WKWebView *)w didStartProvisionalNavigation:(WKNavigation *)navigation {
  if (![self superseded:navigation]) emit(EV_STARTED, ident, 0, 0, 0, @[urlString(w.URL)]);
}

- (void)webView:(WKWebView *)w didCommitNavigation:(WKNavigation *)navigation {
  if (openWidth > 0 || openHeight) [self applyLayout];
  BOOL old = [self superseded:navigation];
  if (navigation && navigation == newest) [self settled];
  if (!old) emit(EV_COMMITTED, ident, navigation && [appLoads objectForKey:navigation], 0, 0, @[urlString(w.URL)]);
}

- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)navigation {
  if ([self superseded:navigation]) return;
  NSString *url = urlString(w.URL);
  // WebKit's title property follows the document's a moment later: asked for, so that the app hears the title first.
  [self facts:^(NSString *title, long long cw, long long ch) {
    if ([self superseded:navigation]) return;  // stopped or replaced while the page answered: `stop` has told the app
    self->contentWidth = cw;
    self->contentHeight = ch;
    emit(EV_FINISHED, self->ident, cw, ch, 0, @[url, title]);
    self->forceFrame = YES;
    [self changed];
  }];
}

- (void)failed:(NSError *)error {
  NSURL *failing = error.userInfo[NSURLErrorFailingURLErrorKey];
  NSString *url = [failing isKindOfClass:[NSURL class]] ? urlString(failing) : urlString(web.URL);
  emit(EV_ERROR, ident, error.code, 0, 0, @[url, error.domain ?: @"", error.localizedDescription ?: @""]);
  if (error.code != NSURLErrorCancelled) return;
  forceFrame = YES;  // the page stays, as far as it came: Java waits for its picture
  [self changed];
}

- (void)webView:(WKWebView *)w didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  BOOL old = [self superseded:navigation];
  if (navigation && navigation == newest) [self settled];
  if (!old) [self failed:error];
}
- (void)webView:(WKWebView *)w didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  if (![self superseded:navigation]) [self failed:error];
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)w { emit(EV_CRASHED, ident, 0, 0, 0, nil); }

// ---------------------------------------------------------------- dialogs, one of which is the bridge

- (void)webView:(WKWebView *)w runJavaScriptAlertPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(void))done {
  emit(EV_DIALOG, ident, 0, 0, 0, @[@"alert"]);
  done();
}

- (void)webView:(WKWebView *)w runJavaScriptConfirmPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(BOOL))done {
  emit(EV_DIALOG, ident, 0, 0, 0, @[@"confirm"]);
  done(NO);
}

- (void)webView:(WKWebView *)w runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt defaultText:(NSString *)defaultText
    initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(NSString *))done {
  if (![prompt hasPrefix:bridgePrefix]) {
    emit(EV_DIALOG, ident, 0, 0, 0, @[@"prompt"]);
    done(nil);
    return;
  }
  // A @JavascriptInterface call: the page's script waits until Java answers, this thread does not.
  long long k = nextCall++;
  calls[@(k)] = [done copy];
  callOwner[@(k)] = @(ident);
  emit(EV_BRIDGE, ident, k, 0, 0, @[[prompt substringFromIndex:bridgePrefix.length]]);
}

// ---------------------------------------------------------------- the picture

// The page may look different: loaded, resized, a script ran in it, or its last picture differed from the one before.
- (void)changed {
  changedAt = CFAbsoluteTimeGetCurrent();
  timerArmed = NO;  // sooner than the look that was planned, which finds a newer turn and stops
  [self schedule];
}

static uint64_t turns;

// Nothing in WebKit's API says that a page painted, so it is looked at: 60 times a second for 0.6 s after a change, 4
// times a second for 5 s, then once a second.
- (void)schedule {
  if (destroyed || !shown || timerArmed) return;
  timerArmed = YES;
  double still = CFAbsoluteTimeGetCurrent() - changedAt;
  uint64_t turn = ++turns;
  lookTurn = turn;
  long long view = ident;
  onMainAfter(still < 0.6 ? 1.0 / 60 : still < 5 ? 0.25 : 1, ^{
    SimWebView *v = views[@(view)];
    if (!v || v->lookTurn != turn) return;
    v->timerArmed = NO;
    [v snapshot];
  });
}

- (void)snapshot {
  if (destroyed || !shown) return;
  if (snapshotting || frameOut || widthPx < 1 || heightPx < 1) {
    [self schedule];
    return;
  }
  snapshotting = YES;
  BOOL force = forceFrame;
  forceFrame = NO;
  int w = widthPx, h = heightPx;
  long long view = ident;
  [web takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *image, NSError *error) {
    SimWebView *v = views[@(view)];
    if (!v) return;
    v->snapshotting = NO;
    CGImageRef cg = image ? [image CGImageForProposedRect:NULL context:nil hints:nil] : NULL;
    if (cg && w == v->widthPx && h == v->heightPx) [v picture:cg width:w height:h force:force];
    else if (force) v->forceFrame = YES;
    [v schedule];
  }];
}

- (void)picture:(CGImageRef)image width:(int)w height:(int)h force:(BOOL)force {
  size_t n = (size_t)w * h * 4;
  // Mapped, not malloc'ed: a phone-sized page is ~6 MB, and malloc keeps freed blocks of that size dirty.
  uint8_t *px = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (px == MAP_FAILED) return;
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(px, w, h, 8, (size_t)w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(cs);
  uint64_t hash = 1469598103934665603ULL ^ ((uint64_t)w << 32 | (uint32_t)h);
  if (ctx) {
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
    CGContextRelease(ctx);
    const uint64_t *q = (const uint64_t *)px;
    for (size_t i = 0; i < n / 8; i++) hash = (hash ^ q[i]) * 1099511628211ULL;
  }
  if (!ctx || (hash == lastHash && !force)) {
    munmap(px, n);
    return;
  }
  BOOL differs = hash != lastHash;
  lastHash = hash;
  frameOut = YES;
  Ev *e = [Ev new];
  e->type = EV_FRAME;
  e->view = ident;
  e->n[0] = w;
  e->n[1] = h;
  e->pixels = px;
  e->pixelBytes = n;
  push(e);
  if (!differs) return;
  changedAt = CFAbsoluteTimeGetCurrent();
  [self measure];  // a script may have made the page longer
}

@end

// ---------------------------------------------------------------- JNI

// False where there is no window server to draw for (an ssh session with nobody logged in): AppKit ends the process if
// asked to start there.
JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeInit(JNIEnv *env, jclass c, jstring jprefix, jstring jruleDir) {
  CFDictionaryRef session = CGSessionCopyCurrentDictionary();
  if (!session) return JNI_FALSE;
  CFRelease(session);
  queueLock = [NSCondition new];
  queue = [NSMutableArray array];
  NSString *prefix = str(env, jprefix), *dir = str(env, jruleDir);
  onMain(^{
    if (!NSApp) {
      // Headless: no Dock icon, never active.
      [NSApplication sharedApplication];
      [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    }
    noSharingServices();
    views = [NSMutableDictionary dictionary];
    calls = [NSMutableDictionary dictionary];
    callOwner = [NSMutableDictionary dictionary];
    waiting = [NSMutableArray array];
    bridgePrefix = prefix;
    dataStore = [WKWebsiteDataStore nonPersistentDataStore];  // nothing of a page is left in the user's ~/Library
    closeNetwork(dir);
  });
  return JNI_TRUE;
}

JNIEXPORT jobjectArray JNICALL Java_dev_apksim_webview_Mac_nativeNextEvent(JNIEnv *env, jclass c) {
  @autoreleasepool {
    [queueLock lock];
    while (queue.count == 0) [queueLock wait];
    Ev *e = queue.firstObject;
    [queue removeObjectAtIndex:0];
    [queueLock unlock];
    jlong nums[7] = {e->type, e->view, e->n[0], e->n[1], e->n[2], (jlong)(intptr_t)e->pixels, (jlong)e->pixelBytes};
    jlongArray jn = (*env)->NewLongArray(env, 7);
    (*env)->SetLongArrayRegion(env, jn, 0, 7, nums);
    NSArray<NSString *> *strs = e.strs ?: @[];
    jobjectArray js = (*env)->NewObjectArray(env, (jsize)strs.count, (*env)->FindClass(env, "java/lang/String"), NULL);
    for (NSUInteger i = 0; i < strs.count; i++) {
      NSUInteger n = strs[i].length;
      unichar *chars = malloc(sizeof(unichar) * (n + 1));
      [strs[i] getCharacters:chars range:NSMakeRange(0, n)];
      jstring j = (*env)->NewString(env, chars, (jsize)n);
      free(chars);
      (*env)->SetObjectArrayElement(env, js, (jsize)i, j);
      (*env)->DeleteLocalRef(env, j);
    }
    jobjectArray out = (*env)->NewObjectArray(env, 3, (*env)->FindClass(env, "java/lang/Object"), NULL);
    (*env)->SetObjectArrayElement(env, out, 0, jn);
    (*env)->SetObjectArrayElement(env, out, 1, js);
    if (e->pixels) (*env)->SetObjectArrayElement(env, out, 2, (*env)->NewDirectByteBuffer(env, e->pixels, (jlong)e->pixelBytes));
    return out;
  }
}

// A picture's pixels, once Java has copied them.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeFree(JNIEnv *env, jclass c, jlong address, jlong length) {
  munmap((void *)(intptr_t)address, (size_t)length);
}

// The view may send its next picture.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeFrameDone(JNIEnv *env, jclass c, jlong ident) {
  onMain(^{
    SimWebView *v = views[@(ident)];
    if (v) v->frameOut = NO;
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeCreate(JNIEnv *env, jclass c, jlong ident, jint w, jint h, jint openWidth, jboolean openHeight, jfloat density,
                                                                 jstring juserAgent, jboolean dark) {
  NSString *userAgent = str(env, juserAgent);
  onMain(^{
    whenReady(^{
      SimWebView *v = [SimWebView new];
      v->ident = ident;
      v->widthPx = w;
      v->heightPx = h;
      v->openWidth = openWidth;
      v->openHeight = openHeight;
      v->density = density;
      NSString *why = [v create];
      if (why) {
        emit(EV_CRASHED, ident, 1, 0, 0, @[why]);
        return;
      }
      [v applyAgent:userAgent dark:dark];
      views[@(ident)] = v;
    });
  });
}

// For every call after nativeCreate: in order behind it, though that waits for the rules. No view, nothing done.
static void with(jlong ident, void (^block)(SimWebView *v)) {
  onMain(^{
    whenReady(^{
      SimWebView *v = views[@(ident)];
      if (v) block(v);
    });
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeDestroy(JNIEnv *env, jclass c, jlong ident) {
  with(ident, ^(SimWebView *v) { [v destroy]; });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeResize(JNIEnv *env, jclass c, jlong ident, jint w, jint h, jint openWidth, jboolean openHeight, jfloat density) {
  with(ident, ^(SimWebView *v) {
    v->openWidth = openWidth;
    v->openHeight = openHeight;
    [v resizeTo:w height:h density:density];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeShown(JNIEnv *env, jclass c, jlong ident, jboolean shown) {
  with(ident, ^(SimWebView *v) {
    v->shown = shown;
    v->forceFrame = YES;
    [v changed];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeTransparent(JNIEnv *env, jclass c, jlong ident, jboolean transparent) {
  with(ident, ^(SimWebView *v) {
    @try {
      [v->web setValue:@(!transparent) forKey:@"drawsBackground"];
    } @catch (NSException *e) {
    }
    [v changed];
  });
}

// A document from memory. `script`: the @JavascriptInterface objects, defined in every frame before the page's own
// scripts. Without a base the data is a data: URL (loadData), else a document at that address.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeLoad(JNIEnv *env, jclass c, jlong ident, jbyteArray jdata, jstring jmime, jstring jbase,
                                                               jstring juserAgent, jstring jscript, jboolean javaScript, jboolean dark) {
  NSMutableData *data = [NSMutableData dataWithLength:(*env)->GetArrayLength(env, jdata)];
  (*env)->GetByteArrayRegion(env, jdata, 0, (jsize)data.length, data.mutableBytes);
  NSString *mime = str(env, jmime), *base = str(env, jbase), *userAgent = str(env, juserAgent), *script = str(env, jscript);
  void (^load)(SimWebView *) = ^(SimWebView *v) {
    v->javaScript = javaScript;
    [v applyAgent:userAgent dark:dark];
    WKUserContentController *ucc = v->web.configuration.userContentController;
    [ucc removeAllUserScripts];
    if (script) [ucc addUserScript:[[WKUserScript alloc] initWithSource:script injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
    NSURL *url = base ? [NSURL URLWithString:base] : [NSURL URLWithString:[[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding]];
    if (base && !url) url = [NSURL URLWithString:@"about:blank"];
    WKNavigation *navigation = nil;
    if (base) navigation = [v->web loadData:data MIMEType:mime characterEncodingName:@"utf-8" baseURL:url];
    else if (url) navigation = [v->web loadRequest:[NSURLRequest requestWithURL:url]];
    else [v failed:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadURL userInfo:nil]];
    if (navigation) [v->appLoads setObject:urlString(url) forKey:navigation];
    v->newest = navigation;
    v->starting = navigation != nil;
    [v changed];
  };
  with(ident, ^(SimWebView *v) {
    __weak SimWebView *w = v;  // v keeps the block
    [v load:^{
      if (w) load(w);
    }];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeStop(JNIEnv *env, jclass c, jlong ident, jlong token) {
  with(ident, ^(SimWebView *v) { [v stop:token]; });
}

// A script's result as JSON.stringify writes it. NSJSONSerialization makes 0.10000000000000001 of 0.1, and raises for NaN.
static void appendJson(NSMutableString *out, id v) {
  if ([v isKindOfClass:[NSNumber class]]) {
    double d = [v doubleValue];
    if (CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID()) {
      [out appendString:[v boolValue] ? @"true" : @"false"];
    } else if (!isfinite(d)) {
      [out appendString:@"null"];
    } else {
      char text[32];
      for (int digits = 15; digits <= 17; digits++) {
        snprintf(text, sizeof text, "%.*g", digits, d);
        if (strtod(text, NULL) == d) break;
      }
      [out appendString:@(text)];
    }
  } else if ([v isKindOfClass:[NSArray class]]) {
    [out appendString:@"["];
    NSUInteger i = 0;
    for (id e in v) {
      if (i++) [out appendString:@","];
      appendJson(out, e);
    }
    [out appendString:@"]"];
  } else if ([v isKindOfClass:[NSDictionary class]]) {
    [out appendString:@"{"];
    NSUInteger i = 0;
    for (id k in v) {
      if (i++) [out appendString:@","];
      appendJson(out, [k description]);
      [out appendString:@":"];
      appendJson(out, v[k]);
    }
    [out appendString:@"}"];
  } else if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSDate class]]) {
    NSString *text = v;
    if ([v isKindOfClass:[NSDate class]]) {
      NSISO8601DateFormatter *f = [NSISO8601DateFormatter new];
      f.formatOptions |= NSISO8601DateFormatWithFractionalSeconds;
      text = [f stringFromDate:v];
    }
    NSData *d = [NSJSONSerialization dataWithJSONObject:text options:NSJSONWritingFragmentsAllowed | NSJSONWritingWithoutEscapingSlashes error:NULL];
    [out appendString:d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"null"];
  } else {
    [out appendString:@"null"];
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeEvaluate(JNIEnv *env, jclass c, jlong ident, jstring jscript, jlong callback) {
  NSString *script = str(env, jscript);
  with(ident, ^(SimWebView *v) {
    evaluate(v->web, script, WKContentWorld.pageWorld, ^(id result, NSError *error) {
      [views[@(ident)] changed];
      if (!callback) return;
      NSMutableString *json = [NSMutableString string];
      appendJson(json, error ? nil : result);
      emit(EV_EVAL, ident, callback, 0, 0, @[json]);
    });
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeAnswer(JNIEnv *env, jclass c, jlong call, jstring jresult) {
  NSString *result = str(env, jresult);
  onMain(^{
    void (^done)(NSString *) = calls[@(call)];
    [calls removeObjectForKey:@(call)];
    [callOwner removeObjectForKey:@(call)];
    if (done) done(result);
  });
}
