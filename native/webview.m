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
// prompt() until Java answers, which is how the call returns a value. Where a page wants to go waits the same way for
// Java's answer (EV_POLICY, nativeDecide): WebKit holds the navigation, not this thread.
//
// Network. WebKit loads in helper processes that launchd starts, outside the launcher's sandbox: `--no-network` does
// not hold for them, nor does the network tap see them. So pages have none until the app first loads a web address, and
// from then on only through dev.apksim.net.PageProxy in this process: see `closeNetwork` and `nativeOpen`, without
// every part of which no page is made.
#import <Cocoa/Cocoa.h>
#import <Network/Network.h>
#import <WebKit/WebKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <Carbon/Carbon.h>  // DisableSecureEventInput
#include <arpa/inet.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <jni.h>
#include <signal.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

enum {                 // the same numbers in Mac.java
  EV_STATE = 1,        // progress | title
  EV_STARTED = 2,      // of: | url
  EV_COMMITTED = 3,    // 1: a load of the app's, 0, `item` | url
  EV_FINISHED = 4,     // content width, height (CSS px) | url, title
  EV_ERROR = 5,        // code, of:, 1: before its page was there | url, domain, description
  EV_POLICY = 6,       // decision, GOES_ flags | url, method, scheme of the page or frame it was asked in: answered by nativeDecide
  EV_BRIDGE = 7,       // call | json
  EV_EVAL = 8,         // callback | json
  EV_FRAME = 9,        // width, height, EV_INPUT's count when it was taken (pixels: BGRA premultiplied, freed by nativeFree)
  EV_SIZE = 10,        // content width, height (CSS px)
  EV_DIALOG = 11,      // call | alert, confirm or prompt, address, message, default text, "frame" when it is not the page's own
  EV_CRASHED = 12,      // 1: no page could be made | why
  EV_BLOCKED = 13,      // | url
  EV_STOPPED = 14,      // nativeStop's token | url
  EV_INPUT = 15,        // token, 0 or the count of times no input was left | answer
  EV_PAGE = 16,         // | a message of PageScripts.WATCH's, JSON
  EV_COPIED = 17,       // | text the page copied
  EV_SAME = 18,         // the count EV_INPUT gave, when the picture taken since is the one there was
  EV_TAKE_FOCUS = 19,   // 1: backwards
  EV_STILL = 20,        // no new picture for a second
  EV_PLACE = 21,        // nativeLoad's token, whose load was a move in the page, 0: to a #place, `item` | url. Token -1: the page went itself;
                        // 0: to a #place, else its history says so (3: also what goes back or forward in the page)
  EV_RESOURCE = 22,     // 0 | url: a request is sent for it. 1: a script of a page from a file has read it, though the server does not say it may
  EV_HTTP_ERROR = 23,   // status, 1: the page itself | url, method, MIME type, encoding, then each header's name and value
  EV_FAILED_PART = 24,  // code | url, method, domain: something in the page did not load
  EV_DOWNLOAD = 25,     // bytes or -1, 1: the page itself, whose EV_ERROR is next | url, Content-Disposition, MIME type: a file, which is not loaded
  EV_TASK = 26,         // its number | url, what it asks for of it (Range) or "": a file or content the page wants, answered by nativeTaskResponse, nativeTaskData and nativeTaskEnd
  EV_WEB_TASK = 27,     // its number, 1: the page itself, 1: led there | url, method, then each header's name and value: the same of a web address (WebTasks)
  EV_TASK_GONE = 28,    // its number: the page wants it no more
  EV_FETCH = 29,        // | url, method, names and values: <a download> of such an address
};

enum { GOES_MAIN = 1, GOES_REDIRECT = 2, GOES_GESTURE = 4, GOES_HISTORY = 8, GOES_NEW_WINDOW = 16, GOES_FILE = 32, GOES_TEXT = 64 };  // EV_POLICY's, as in Mac.java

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

static double nowSec(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec + ts.tv_nsec * 1e-9;
}

static NSString *str(JNIEnv *env, jstring s) {
  if (!s) return nil;
  jsize n = (*env)->GetStringLength(env, s);
  const jchar *c = (*env)->GetStringChars(env, s, NULL);
  NSString *r = [NSString stringWithCharacters:c length:n];
  (*env)->ReleaseStringChars(env, s, c);
  return r;
}

static NSArray<NSString *> *strings(JNIEnv *env, jobjectArray from) {
  NSMutableArray *all = [NSMutableArray array];
  for (jsize i = 0, n = from ? (*env)->GetArrayLength(env, from) : 0; i < n; i++) {
    jstring s = (*env)->GetObjectArrayElement(env, from, i);
    [all addObject:str(env, s)];
    (*env)->DeleteLocalRef(env, s);
  }
  return all;
}

// Not absoluteString first: that has "%23" for the '#' of a data: or about: address, and `fragment` is nil there.
// Java and the app know no other name for a file: a text asks for one by a scheme of its own (PageTexts).
static BOOL ofText(NSURL *u) { return [u.scheme.lowercaseString isEqualToString:@"apksim-file"]; }

static NSString *urlString(NSURL *u) {
  NSString *s = (u ? [[NSString alloc] initWithData:u.absoluteURL.dataRepresentation encoding:NSUTF8StringEncoding] : nil) ?: u.absoluteString ?: @"";
  return ofText(u) ? [@"file" stringByAppendingString:[s substringFromIndex:u.scheme.length]] : s;
}

// ---------------------------------------------------------------- the network

// macOS 15.7.7 calls the switch DNSPrefetchingEnabled. Both names need the same readback.
static BOOL dnsPrefetchFeature(NSString *key) {
  return [key isEqualToString:@"LinkDNSPrefetchEnabled"] || [key isEqualToString:@"DNSPrefetchingEnabled"];
}

// What WebKit can reach something with that a content rule list or a proxy does not cover, or uses a service of the Mac's: turned
// off by name. A page then finds no RTCPeerConnection (which sends UDP whatever the rules say), no speech recognition
// (a server of Apple's, and the microphone), no speech, no notifications. The rules do hold for a SharedWorker (seen on
// macOS 26), but it does not run in the page they were given to; Android's WebView has neither it nor navigator.share.
//
// The second half is what a page may do with a touch, on the Mac's screen: ask for its clipboard with a menu, open a date,
// time or colour picker (such a field takes text instead) or a <datalist>'s list, show a video over other windows.
static NSArray<NSString *> *offFeatures(void) {
  return @[@"PeerConnectionEnabled", @"WebTransportEnabled", @"MediaDevicesEnabled", @"LinkPreconnect",
           @"LinkPreconnectEarlyHintsEnabled", @"SpeechRecognitionEnabled", @"SpeechSynthesisAPIEnabled", @"NotificationsEnabled",
           @"SharedWorkerEnabled", @"WebShareEnabled", @"PrivateClickMeasurementEnabled",
           @"DOMPasteAccessRequestsEnabled", @"InputTypeDateEnabled", @"InputTypeTimeEnabled", @"InputTypeDateTimeLocalEnabled", @"InputTypeMonthEnabled",
           @"InputTypeWeekEnabled", @"InputTypeColorEnabled", @"DataListElementEnabled", @"PictureInPictureAPIEnabled", @"AllowsPictureInPictureMediaPlayback",
           @"FullScreenEnabled"];
}

static NSArray *webkitFeatures(void);

// Whether it is off by now, or this WebKit has none of that name.
static BOOL turnOff(WKPreferences *p, NSString *name) {
  SEL set = NSSelectorFromString(@"_setEnabled:forFeature:"), get = NSSelectorFromString(@"_isEnabledForFeature:");
  if (![p respondsToSelector:set] || ![p respondsToSelector:get]) return NO;
  for (id f in webkitFeatures()) {
    if (![[f valueForKey:@"key"] isEqualToString:name]) continue;
    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(p, set, NO, f);
    return !((BOOL (*)(id, SEL, id))objc_msgSend)(p, get, f);
  }
  return NO;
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
    if (!dnsPrefetchFeature(key) && ![offFeatures() containsObject:key]) continue;
    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(p, set, NO, f);
    if (((BOOL (*)(id, SEL, id))objc_msgSend)(p, get, f)) return key;
    [left removeObject:key];
  }
  return left.anyObject;
}

// All access on the AppKit thread. A late cookie callback belongs to the old store even across a test reset.
@interface PageStore : NSObject {
@public
  WKWebsiteDataStore *data;
  jlong profile;
  int fills;
  BOOL filled;
  pid_t filledIn;
}
@end
@implementation PageStore
- (instancetype)init {
  if ((self = [super init])) data = [WKWebsiteDataStore nonPersistentDataStore];
  return self;
}
@end

static PageStore *defaultStore;
static NSMutableDictionary<NSNumber *, PageStore *> *profiles;
static PageStore *storeFor(jlong profile) {
  return profile ? profiles[@(profile)] : defaultStore;
}
static NSString *proxyPort, *proxyUser, *proxyPassword;  // nil while the network is closed
static WKContentRuleList *ruleList;
static NSString *rulesFolder;
static BOOL artTasks;                    // HTTP(S) goes to the guest only, never to a WebKit connection
static BOOL webOpen;                      // pages reach the web, by PageProxy
static BOOL noNetwork;                    // --no-network, set with it, or:
static BOOL namesAlone;                   // the app has no INTERNET permission, and answers some requests itself: they go by PageProxy
static NSSet<NSString *> *answered;       // the addresses in digits a page may ask for with it: what the options map or replay
static NSData *proxyKey;                  // the public key of the certificates PageProxy answers with
static NSArray<NSString *> *testSchemes;  // TestPages', or nil
static NSString *whyNot;  // no page can be made: the reason, said once by Java
static BOOL ready;
static NSMutableArray<dispatch_block_t> *waiting;

// Runs `block`, after those that came before it, once pages have the network they are to have: none (closeNetwork), or
// the web's (nativeOpen).
static void whenReady(dispatch_block_t block) {
  if (ready) block();
  else [waiting addObject:[block copy]];
}

static void pagesAreReady(void) {
  ready = YES;
  while (ready && waiting.count) {  // one of them may be to open the network, which the rest waits for
    dispatch_block_t next = waiting.firstObject;
    [waiting removeObjectAtIndex:0];
    next();
  }
}

// <link rel=dns-prefetch> sends a name the page chose to the Mac's DNS server, and WebKit on macOS 27.2 has no
// LinkDNSPrefetchEnabled to turn off (-[WKPreferences _setDNSPrefetchingEnabled:] is there and does nothing). A rule list
// that blocks all stops it, and so does a data store with a proxy, which this one always has. WebKit can be asked about the second, so it
// is, in place of the switch: no page is made unless it says that names cannot be looked up. WebKit's network process
// answers, and when that ends first every question still open is answered NO. So a store without a proxy is asked right
// after, of the same process: its YES says that the NO before it was an answer.
static void namesAreKept(WKWebsiteDataStore *dataStore, dispatch_block_t then) {
  for (id f in webkitFeatures()) {
    if (dnsPrefetchFeature([f valueForKey:@"key"])) {
      then();
      return;
    }
  }
  __block BOOL said = NO;
  void (^say)(NSString *) = ^(NSString *why) {
    if (said) return;
    said = YES;
    if (why) whyNot = why;
    then();
  };
  NSString *no = @"this macOS's WebKit cannot be told to keep a page from looking up names";
  SEL ask = NSSelectorFromString(@"_canPrefetchDNSForTesting:");
  if (![dataStore respondsToSelector:ask]) {
    say(no);
    return;
  }
  void (*canPrefetch)(id, SEL, void (^)(BOOL)) = (void (*)(id, SEL, void (^)(BOOL)))objc_msgSend;
  __block BOOL can = YES;
  canPrefetch(dataStore, ask, ^(BOOL answer) { can = answer; });
  canPrefetch([WKWebsiteDataStore nonPersistentDataStore], ask, ^(BOOL answered) {
    say(!answered ? @"WebKit's network process ended before it said whether it looks up names" : can ? no : nil);
  });
  onMainAfter(20, ^{ say(@"WebKit did not say within 20 s whether it looks up names"); });  // no answer is not a no
}

// A CONNECT identifies the store even for a CORS preflight, where WebKit omits the view's mark.
// The same PageProxy and password for every store. No profile name or id goes to the server.
static void useProxy(PageStore *store) {
  if (@available(macOS 14.0, *)) {
    WKWebsiteDataStore *dataStore = store->data;
    nw_proxy_config_t proxy;
    if (proxyPort) {
      NSString *user = store->profile ? [NSString stringWithFormat:@"%@-%@", @(store->profile), proxyUser] : proxyUser;
      proxy = nw_proxy_config_create_http_connect(nw_endpoint_create_host("127.0.0.1", proxyPort.UTF8String), NULL);
      nw_proxy_config_set_username_and_password(proxy, user.UTF8String, proxyPassword.UTF8String);
    } else {
      proxy = nw_proxy_config_create_socksv5(nw_endpoint_create_host("127.0.0.1", "1"));
    }
    nw_proxy_config_set_failover_allowed(proxy, false);
    dataStore.proxyConfigurations = @[proxy];
    if (dataStore.proxyConfigurations.count == 1 && !nw_proxy_config_get_failover_allowed(dataStore.proxyConfigurations[0])) return;
  }
  whyNot = @"WebKit does not take a proxy for pages";
}

// The rules of every page: one that blocks all, and what is let through or blocked after it. WebKit applies them to
// documents, subresources, fetch, workers, WebSockets and media. One rule per scheme: its expressions have no alternation.
static void useRules(NSString *name, NSArray<NSString *> *schemes, NSString *rest, dispatch_block_t then) {
  NSMutableString *rules = [@"[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"block\"}}" mutableCopy];
  for (NSString *s in [schemes arrayByAddingObjectsFromArray:testSchemes ?: @[]])
    [rules appendFormat:@",{\"trigger\":{\"url-filter\":\"^%@:\"},\"action\":{\"type\":\"ignore-previous-rules\"}}", s];
  [rules appendFormat:@"%@]", rest];
  // In the run's scratch folder: the default store is in ~/Library, which the launcher's sandbox keeps from this process.
  WKContentRuleListStore *store = [WKContentRuleListStore storeWithURL:[NSURL fileURLWithPath:rulesFolder isDirectory:YES]];
  [store compileContentRuleListForIdentifier:name encodedContentRuleList:rules completionHandler:^(WKContentRuleList *list, NSError *error) {
    if (list) ruleList = list;
    else whyNot = [NSString stringWithFormat:@"the rules of what a page may reach did not compile: %@", error.localizedDescription];
    then();
  }];
}

// Pages from memory and the app only: a rule list that blocks every address but data:, blob:, about:, file: and content:, the features above, and a
// proxy nothing listens on (file: and content: are asked of the app, PageTasks), for what WebKit's network process would do by itself (it exempts this machine's own
// addresses, so it is not enough). Where WebKit has no feature for DNS prefetching (macOS 27.2), the proxy stands in for it.
static void closeNetwork(void) {
  if (@available(macOS 14.0, *)) {
    useProxy(defaultStore);
  } else {
    whyNot = @"pages need macOS 14 or later";
  }
  useRules(@"apksim-no-network", @[@"data", @"blob", @"about", @"file", @"apksim-file", @"content"], @"", ^{
    if (whyNot) pagesAreReady();
    else namesAreKept(defaultStore->data, ^{ pagesAreReady(); });
  });
}

// What a page may not reach although `nativeOpen` let its scheme through: WebKit goes to this machine's own addresses without
// a proxy, for https with a look at the certificate that may fetch what the certificate names, from anywhere, in a process of
// the Mac's. So with --no-network https is for names alone, which the proxy gets, and http for them and loopback. The proxy
// also gets the addresses in digits that something here answers for (`answered`, none of them this machine's).
// Without the permission nothing may go there, loopback neither: only the proxy asks the app.
static NSString *closedAddresses(void) {
  NSMutableString *rules = [NSMutableString string];
  void (^block)(NSString *, NSString *) = ^(NSString *scheme, NSString *host) {
    [rules appendFormat:@",{\"trigger\":{\"url-filter\":\"^%@://([^/]*@)?%@\"},\"action\":{\"type\":\"block\"}}", scheme, host];
  };
  // The whole host and nothing before it: in http://127.0.0.1:x@192.168.1.2/ that is somebody's name and password.
  void (^let)(NSString *, NSString *) = ^(NSString *scheme, NSString *host) {
    [rules appendFormat:@",{\"trigger\":{\"url-filter\":\"^%@://%@(:[0-9]+)?/\"},\"action\":{\"type\":\"ignore-previous-rules\"}}", scheme, host];
  };
  for (NSString *s in @[@"https", @"wss", @"http", @"ws"]) {
    block(s, @"[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+[:/]");
    block(s, @"\\\\[");
    if (namesAlone || s.length > 4 || [s isEqualToString:@"wss"]) {
      block(s, @"localhost[.]?[:/]");
    } else {
      let(s, @"127[.][0-9.]*");
      let(s, @"\\\\[::1\\\\]");
    }
    for (NSString *a in answered) {
      NSString *host = [a stringByReplacingOccurrencesOfString:@"." withString:@"[.]"];
      let(s, [a containsString:@":"] ? [NSString stringWithFormat:@"\\\\[%@\\\\]", host] : host);
    }
  }
  return rules;
}

// The addresses in digits of `list`, written as WebKit writes them.
static NSSet<NSString *> *digits(NSArray<NSString *> *list) {
  NSMutableSet *set = [NSMutableSet set];
  for (NSString *a in list) {
    char b[INET6_ADDRSTRLEN];
    struct in_addr v4;
    struct in6_addr v6;
    if (inet_pton(AF_INET, a.UTF8String, &v4) == 1) [set addObject:@(inet_ntop(AF_INET, &v4, b, sizeof b))];
    else if (inet_pton(AF_INET6, a.UTF8String, &v6) == 1 && !IN6_IS_ADDR_V4MAPPED(&v6) && !IN6_IS_ADDR_V4COMPAT(&v6)) [set addObject:@(inet_ntop(AF_INET6, &v6, b, sizeof b))];
  }
  return set;
}

// A web address as WebKit reads it, by WebKit's own parser (a C interface of its framework): a host in capitals, with an accent
// or in digits of any kind (0x7f.1, 2130706433) has one spelling after that, the one `barred` looks at, and all is ASCII, as
// the bytes of an NSURL with an accent are taken for Latin-1. Nil: no address. `text` nil: whether there is such a parser.
static NSURL *webAddress(NSString *text, BOOL *can) {
  static void *(*make)(const char *), *(*within)(void *, const char *), *(*hostOf)(void *), *(*textOf)(void *);
  static CFStringRef (*copy)(CFAllocatorRef, void *);
  static void (*drop)(void *);
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    make = dlsym(RTLD_DEFAULT, "WKURLCreateWithUTF8CString");
    within = dlsym(RTLD_DEFAULT, "WKURLCreateWithBaseURL");
    hostOf = dlsym(RTLD_DEFAULT, "WKURLCopyHostName");
    textOf = dlsym(RTLD_DEFAULT, "WKURLCopyString");
    copy = dlsym(RTLD_DEFAULT, "WKStringCopyCFString");
    drop = dlsym(RTLD_DEFAULT, "WKRelease");
  });
  BOOL there = make && within && hostOf && textOf && copy && drop;
  if (can) *can = there;
  if (!there || !text.UTF8String) return nil;
  void *none = make("about:blank"), *url = within(none, text.UTF8String), *host = url ? hostOf(url) : NULL, *all = url ? textOf(url) : NULL;
  NSString *name = host ? CFBridgingRelease(copy(NULL, host)) : nil, *address = all ? CFBridgingRelease(copy(NULL, all)) : nil;
  void *made[] = {none, url, host, all};
  for (int i = 0; i < 4; i++) if (made[i]) drop(made[i]);
  NSData *bytes = [address dataUsingEncoding:NSASCIIStringEncoding];
  if (!name.length || !bytes) return nil;
  // Bytes: NSURL would have some escaped that go to the server as they are.
  return CFBridgingRelease(CFURLCreateAbsoluteURLWithBytes(NULL, bytes.bytes, (CFIndex)bytes.length, kCFStringEncodingUTF8, NULL, true));
}

// The app's own, which PageTasks gets from it.
static NSString *inFrame(WKFrameInfo *frame, NSURL *url) {
  SEL s = NSSelectorFromString(@"_handle"), number = NSSelectorFromString(@"frameID");
  id handle = [frame respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(frame, s) : nil;
  return [NSString stringWithFormat:@"%llu %@", [handle respondsToSelector:number] ? ((uint64_t (*)(id, SEL))objc_msgSend)(handle, number) : 0, url.absoluteString];
}

static BOOL local(NSURL *url) { return [@[@"file", @"content"] containsObject:url.scheme.lowercaseString ?: @""]; }

static BOOL ofTheWeb(NSURL *url) { return [@[@"http", @"https"] containsObject:url.scheme.lowercaseString ?: @""]; }

// The same for where a page goes, its address as WebKit writes it: WebKit opens a connection for a document that may load before it looks at the rules.
static BOOL barred(NSURL *url) {
  if (!ofTheWeb(url)) return NO;
  if (!webOpen || !noNetwork) return !webOpen;
  NSString *host = url.host.lowercaseString ?: @"";
  if (!host.length) return YES;
  if ([answered containsObject:host]) return NO;
  struct in_addr v4;
  BOOL four = inet_pton(AF_INET, host.UTF8String, &v4) == 1, literal = four || [host containsString:@":"];
  if (!namesAlone && [url.scheme.lowercaseString isEqualToString:@"http"]) return literal && !(four && [host hasPrefix:@"127."]) && ![host isEqualToString:@"::1"];
  return literal || [host isEqualToString:@"localhost"] || [host isEqualToString:@"localhost."];
}

// The part of a host's name that one owner has: "example.co.uk" of "www.example.co.uk", or all of an IP address.
static NSString *site(NSString *host) {
  static Boolean (*everybodys)(CFStringRef);
  static dispatch_once_t once;
  dispatch_once(&once, ^{ everybodys = dlsym(RTLD_DEFAULT, "_CFHostIsDomainTopLevel"); });  // private: Apple's list of public suffixes
  struct in_addr v4;
  if (!everybodys || [host containsString:@":"] || inet_pton(AF_INET, host.UTF8String, &v4) == 1) return host;
  NSArray<NSString *> *names = [host componentsSeparatedByString:@"."];
  for (NSInteger from = (NSInteger)names.count - 2; from >= 0; from--) {
    NSString *some = [[names subarrayWithRange:NSMakeRange(from, names.count - from)] componentsJoinedByString:@"."];
    if (!everybodys((__bridge CFStringRef)some)) return some;
  }
  return host;
}

static BOOL sameOrigin(NSURL *a, NSURL *b) {
  int usual[2] = {[a.scheme.lowercaseString isEqualToString:@"https"] ? 443 : 80, [b.scheme.lowercaseString isEqualToString:@"https"] ? 443 : 80};
  return [a.scheme.lowercaseString isEqualToString:b.scheme.lowercaseString ?: @""] && [a.host.lowercaseString isEqualToString:b.host.lowercaseString ?: @""]
      && (a.port ? a.port.intValue : usual[0]) == (b.port ? b.port.intValue : usual[1]);
}

static BOOL sameSite(NSURL *a, NSURL *b) {
  NSString *one = a.host.lowercaseString, *other = b.host.lowercaseString;
  return one.length && other.length && ([one isEqualToString:other] || [site(one) isEqualToString:site(other)]);
}

static NSError *barredError(NSURL *url) {
  return [NSError errorWithDomain:@"WebKitErrorDomain" code:104 userInfo:@{NSURLErrorFailingURLErrorKey: url}];  // as a rule's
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
- (void)addChildWindow:(NSWindow *)child ordered:(NSWindowOrderingMode)place {}  // WebKit's lists and bubbles: AppKit would put them on a screen
@end

// What WebKit asks about text input, which AppKit's own object would pass to the Mac's input methods and to its keyboard
// layout. Here a key does what Java said it does (`command`), whatever the Mac's keyboard is set to. WebKit collects it, sends the
// page its keydown, and does it if the page lets it.
@interface PageInputContext : NSObject {
 @public
  __weak WKWebView *web;
  NSString *command;  // "@selector:", or text to type
}
@end
@implementation PageInputContext
- (void)handleEventByInputMethod:(NSEvent *)e completionHandler:(void (^)(BOOL))done { done(NO); }
- (void)handleEvent:(NSEvent *)e completionHandler:(void (^)(BOOL))done { done(NO); }  // a mouse event
- (BOOL)handleEventByInputMethod:(NSEvent *)e { return NO; }
- (BOOL)handleEvent:(NSEvent *)e { return NO; }
- (BOOL)handleEventByKeyboardLayout:(NSEvent *)e {
  if (command.length > 1 && [command hasPrefix:@"!"]) return NO;  // nativeKey's, once the page has left the key alone
  if (command.length > 1 && [command hasPrefix:@"@"]) [(id)web doCommandBySelector:NSSelectorFromString([command substringFromIndex:1])];
  else if (command.length) [(id<NSTextInputClient>)web insertText:command replacementRange:NSMakeRange(NSNotFound, 0)];
  return YES;
}
// For a password field WebKit has turned on secure keyboard entry just before this call: a switch of the whole Mac, that
// keeps other apps from its keyboard. No key of the Mac's comes here.
- (void)setAllowedInputSourceLocales:(NSArray *)locales {
  if (locales) DisableSecureEventInput();
}
- (NSArray *)allowedInputSourceLocales { return nil; }
// Anything else a WebKit asks of an NSTextInputContext is left undone.
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s { return [super methodSignatureForSelector:s] ?: [NSTextInputContext instanceMethodSignatureForSelector:s]; }
- (void)forwardInvocation:(NSInvocation *)call {
  NSUInteger n = call.methodSignature.methodReturnLength;
  if (!n) return;
  void *zero = calloc(1, n);
  [call setReturnValue:zero];
  free(zero);
}
@end

@interface PageWebView : WKWebView {
 @public
  PageInputContext *context;
}
@end
@implementation PageWebView
- (NSTextInputContext *)_web_superInputContext {
  if (!context) {
    context = [PageInputContext new];
    context->web = self;
  }
  return (NSTextInputContext *)context;
}
@end

// The Mac's clipboard is not the page's: WebKit asks for it by name, in this process, and gets this one. What a page
// copied goes on to Java, and is the simulated device's clipboard.
static NSPasteboard *pageClipboard;
static NSInteger clipboardSeen;
static long long clipboardView;  // the page that last had input: who else could have copied

static NSString *copied;  // the last text a page copied, and how often one has
static uint64_t copies;

// In-memory NSPasteboard stand-in when the macOS sandbox denies com.apple.pasteboard.1.
@interface LocalPasteboard : NSObject {
 @public
  NSMutableDictionary<NSPasteboardType, NSData *> *store;
  NSMutableArray<NSPasteboardType> *order;
  NSInteger count;
}
@end
@implementation LocalPasteboard
- (instancetype)init {
  if ((self = [super init])) { store = [NSMutableDictionary dictionary]; order = [NSMutableArray array]; }
  return self;
}
- (NSPasteboardName)name { return @"dev.apksim.local-pasteboard"; }
- (NSInteger)changeCount { return count; }
- (NSInteger)clearContents { [store removeAllObjects]; [order removeAllObjects]; return ++count; }
- (NSArray<NSPasteboardType> *)types { return [order copy]; }
- (NSPasteboardType)availableTypeFromArray:(NSArray<NSPasteboardType> *)wanted {
  for (NSPasteboardType t in wanted) if (store[t]) return t;
  return nil;
}
- (NSInteger)declareTypes:(NSArray<NSPasteboardType> *)newTypes owner:(id)owner {
  [store removeAllObjects];
  [order removeAllObjects];
  for (NSPasteboardType t in newTypes) if (![order containsObject:t]) [order addObject:t];
  return ++count;
}
- (NSInteger)addTypes:(NSArray<NSPasteboardType> *)newTypes owner:(id)owner {
  for (NSPasteboardType t in newTypes) if (![order containsObject:t]) [order addObject:t];
  return ++count;
}
- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)type {
  if (!type) return NO;
  if (![order containsObject:type]) [order addObject:type];
  if (data) store[type] = [data copy]; else [store removeObjectForKey:type];
  count++;
  return YES;
}
- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)type {
  if (!type || !string) return NO;
  NSData *d = [string dataUsingEncoding:NSUTF8StringEncoding];
  BOOL ok = [self setData:d forType:type];
  if ([type isEqualToString:NSPasteboardTypeString]) [self setData:d forType:@"NSStringPboardType"];
  else if ([type isEqualToString:@"NSStringPboardType"]) [self setData:d forType:NSPasteboardTypeString];
  return ok;
}
- (NSData *)dataForType:(NSPasteboardType)type { return type ? store[type] : nil; }
- (NSString *)stringForType:(NSPasteboardType)type {
  NSData *d = [self dataForType:type];
  if (!d && [type isEqualToString:NSPasteboardTypeString]) d = store[@"NSStringPboardType"];
  if (!d && [type isEqualToString:@"NSStringPboardType"]) d = store[NSPasteboardTypeString];
  return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
}
- (BOOL)writeObjects:(NSArray<id<NSPasteboardWriting>> *)objects {
  for (id obj in objects) {
    if ([obj isKindOfClass:[NSString class]]) [self setString:(NSString *)obj forType:NSPasteboardTypeString];
    else if ([obj isKindOfClass:[NSPasteboardItem class]]) {
      NSPasteboardItem *item = (NSPasteboardItem *)obj;
      for (NSPasteboardType t in item.types) {
        NSData *d = [item dataForType:t];
        if (d) [self setData:d forType:t];
        else { NSString *s = [item stringForType:t]; if (s) [self setString:s forType:t]; }
      }
    }
  }
  return YES;
}
- (NSArray<NSPasteboardItem *> *)pasteboardItems {
  if (!store.count) return @[];
  NSPasteboardItem *item = [NSPasteboardItem new];
  for (NSPasteboardType t in order) {
    NSData *d = store[t];
    if (d) [item setData:d forType:t];
  }
  return @[item];
}
- (NSArray *)readObjectsForClasses:(NSArray<Class> *)classes options:(NSDictionary<NSPasteboardReadingOptionKey, id> *)options {
  for (Class c in classes) {
    if (c == [NSString class]) {
      NSString *s = [self stringForType:NSPasteboardTypeString];
      return s ? @[s] : @[];
    }
  }
  return @[];
}
- (BOOL)canReadObjectForClasses:(NSArray<Class> *)classes options:(NSDictionary<NSPasteboardReadingOptionKey, id> *)options {
  return [self readObjectsForClasses:classes options:options].count > 0;
}
- (BOOL)canReadItemWithDataConformingToTypes:(NSArray<NSString *> *)types {
  for (NSString *t in types) if (store[t]) return YES;
  return NO;
}
- (BOOL)isKindOfClass:(Class)aClass { return aClass == [NSPasteboard class] || [super isKindOfClass:aClass]; }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s { return [super methodSignatureForSelector:s] ?: [NSPasteboard instanceMethodSignatureForSelector:s]; }
- (void)forwardInvocation:(NSInvocation *)call {
  NSUInteger n = call.methodSignature.methodReturnLength;
  if (!n) return;
  char zero[n];
  memset(zero, 0, n);
  [call setReturnValue:zero];
}
@end

static NSPasteboard *makePageClipboard(void) {
  NSPasteboard *pb = [NSPasteboard pasteboardWithUniqueName];
  if (pb) {
    [pb clearContents];
    if ([pb setString:@"x" forType:NSPasteboardTypeString] && [[pb stringForType:NSPasteboardTypeString] isEqualToString:@"x"]) {
      [pb clearContents];
      return pb;
    }
  }
  return (NSPasteboard *)[LocalPasteboard new];
}

static void setPageClipboard(NSString *text) {
  if (!pageClipboard) pageClipboard = makePageClipboard();
  [pageClipboard clearContents];
  if (text.length) [pageClipboard setString:text forType:NSPasteboardTypeString];
  clipboardSeen = pageClipboard.changeCount;
}

// Nothing stays in it: it is the Mac's pasteboard server that keeps it, past this process.
static void collectCopied(void) {
  if (!pageClipboard || pageClipboard.changeCount == clipboardSeen) return;
  NSString *text = [pageClipboard stringForType:NSPasteboardTypeString];
  if (text) {
    copied = text;
    copies++;
    emit(EV_COPIED, clipboardView, 0, 0, 0, @[text]);
  }
  setPageClipboard(nil);
}

static BOOL fromWebKit(void *caller) {
  Dl_info i;
  if (!dladdr(caller, &i) || !i.dli_fname) return NO;
  return strstr(i.dli_fname, "/WebKit.framework/") || strstr(i.dli_fname, "/WebCore.framework/");
}

static void replace(Method m, id (^make)(IMP real)) {
  if (m) method_setImplementation(m, imp_implementationWithBlock(make(method_getImplementation(m))));
}

static void unhandledKey(NSEvent *e);
static BOOL ofAPage(NSView *view) { return [view.window isKindOfClass:WebHostWindow.class]; }

// What WebKit does with input reaches past its view into the app, and from there the Mac: each of these is kept back for
// a page, and is as ever for the rest of the process (apksim's window). Seen on macOS 26: a key a page has no use for is sent
// to the app again, typing hides the mouse pointer, a form that is not filled in shows a bubble, <select> a menu.
static void keepInputIn(void) {
  replace(class_getClassMethod(NSPasteboard.class, @selector(pasteboardWithName:)), ^id(IMP real) {
    return ^NSPasteboard *(id self, NSString *name) {
      if (![name isEqualToString:NSPasteboardNameGeneral] || !fromWebKit(__builtin_return_address(0)))
        return ((NSPasteboard * (*)(id, SEL, NSString *))real)(self, @selector(pasteboardWithName:), name);
      if (!pageClipboard) setPageClipboard(nil);
      onMainAfter(0.05, ^{ collectCopied(); });  // a page's own copy, which nothing tells of when it is done
      return pageClipboard;
    };
  });
  replace(class_getInstanceMethod(NSApplication.class, @selector(sendEvent:)), ^id(IMP real) {
    return ^(NSApplication *self, NSEvent *e) {
      if ((e.type == NSEventTypeKeyDown || e.type == NSEventTypeKeyUp) && [e.window isKindOfClass:WebHostWindow.class]) unhandledKey(e);
      else ((void (*)(id, SEL, NSEvent *))real)(self, @selector(sendEvent:), e);
    };
  });
  replace(class_getClassMethod(NSCursor.class, @selector(setHiddenUntilMouseMoves:)), ^id(IMP real) {
    return ^(id self, BOOL hidden) {
      if (!fromWebKit(__builtin_return_address(0))) ((void (*)(id, SEL, BOOL))real)(self, @selector(setHiddenUntilMouseMoves:), hidden);
    };
  });
  replace(class_getInstanceMethod(NSCursor.class, @selector(set)), ^id(IMP real) {
    return ^(id self) {
      if (!fromWebKit(__builtin_return_address(0))) ((void (*)(id, SEL))real)(self, @selector(set));
    };
  });
  replace(class_getInstanceMethod(NSPopover.class, @selector(showRelativeToRect:ofView:preferredEdge:)), ^id(IMP real) {
    return ^(id self, NSRect rect, NSView *view, NSRectEdge edge) {
      if (!ofAPage(view)) ((void (*)(id, SEL, NSRect, NSView *, NSRectEdge))real)(self, @selector(showRelativeToRect:ofView:preferredEdge:), rect, view, edge);
    };
  });
  replace(class_getClassMethod(NSMenu.class, @selector(popUpContextMenu:withEvent:forView:)), ^id(IMP real) {
    return ^(id self, NSMenu *menu, NSEvent *e, NSView *view) {
      if (!ofAPage(view)) ((void (*)(id, SEL, NSMenu *, NSEvent *, NSView *))real)(self, @selector(popUpContextMenu:withEvent:forView:), menu, e, view);
    };
  });
  // <select>'s menu, which PageScripts.PAGE prevents before it comes to this.
  SEL popUp = NSSelectorFromString(@"popUpMenu:atLocation:width:forView:withSelectedItem:withFont:withFlags:withOptions:");
  replace(class_getInstanceMethod(NSClassFromString(@"NSCocoaMenuImpl") ?: NSClassFromString(@"NSCarbonMenuImpl"), popUp), ^id(IMP real) {
    return ^(id self, NSMenu *menu, NSPoint at, CGFloat width, NSView *view, NSInteger item, NSFont *font, NSUInteger flags, id options) {
      if (!ofAPage(view))
        ((void (*)(id, SEL, NSMenu *, NSPoint, CGFloat, NSView *, NSInteger, NSFont *, NSUInteger, id))real)(self, popUp, menu, at, width, view, item, font, flags, options);
    };
  });
  // The Mac's spelling correction, smart quotes and text replacements would change what is typed. In this process only.
  NSMutableDictionary *own = [[NSUserDefaults.standardUserDefaults volatileDomainForName:NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
  for (NSString *k in @[@"WebAutomaticSpellingCorrectionEnabled", @"WebAutomaticQuoteSubstitutionEnabled", @"WebAutomaticDashSubstitutionEnabled",
                        @"WebAutomaticLinkDetectionEnabled", @"WebAutomaticTextReplacementEnabled", @"WebContinuousSpellCheckingEnabled", @"WebGrammarCheckingEnabled",
                        @"WebSmartInsertDeleteEnabled"]) own[k] = @NO;
  [NSUserDefaults.standardUserDefaults setVolatileDomain:own forName:NSArgumentDomain];
}

@interface SimWebView : NSObject <WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate>
- (void)dropped;
@end

static NSMutableDictionary<NSNumber *, SimWebView *> *views;
static NSString *bridgePrefix;
static NSString *pageKey, *pageScript, *watchScript;  // PageScripts.java
static long long nextCall = 1;
static NSMutableDictionary<NSNumber *, void (^)(NSString *)> *calls;   // @JavascriptInterface calls in progress
static NSMutableDictionary<NSNumber *, NSNumber *> *callOwner;         // call -> view

static void appendJson(NSMutableString *out, id v);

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
    "if(window.apksimScrolled)apksimScrolled();return[document.title,d.scrollWidth,Math.ceil(h)]})()";

// A script in the page as Android evaluates one: not as if the user had touched the page. WKWebView's public
// evaluateJavaScript: counts as a touch, and with one a page may write the Mac's clipboard and open menus on its screen.
static SEL evaluateSelector(void) {
  return NSSelectorFromString(@"_evaluateJavaScript:asAsyncFunction:withSourceURL:withArguments:forceUserGesture:inFrame:inWorld:completionHandler:");
}

static void evaluateAs(BOOL touch, WKWebView *web, NSString *script, WKContentWorld *world, void (^then)(id result, NSError *error)) {
  ((void (*)(id, SEL, NSString *, BOOL, NSURL *, NSDictionary *, BOOL, WKFrameInfo *, WKContentWorld *, void (^)(id, NSError *)))objc_msgSend)(
      web, evaluateSelector(), script, NO, nil, nil, touch, nil, world, then);
}

static void evaluate(WKWebView *web, NSString *script, WKContentWorld *world, void (^then)(id result, NSError *error)) {
  evaluateAs(NO, web, script, world, then);
}

// Only with -Dapksim.webview.testPages=true (webview-check.py): pages that take their time, which none from memory does.
//   apksim-test-hang://x      never answers. A scheme of its own: WebKit gives the next task of one this one's request
//   apksim-test://page?ms=N   a page, after N ms
//   apksim-test://to?URL      a redirect there
//   apksim-test://crash       ends the page's process
@interface TestPages : NSObject <WKURLSchemeHandler>
@end
@implementation TestPages
- (void)webView:(WKWebView *)w startURLSchemeTask:(id<WKURLSchemeTask>)task {
  NSURL *url = task.request.URL;
  if ([url.host isEqualToString:@"crash"]) {
    pid_t page = ((pid_t (*)(id, SEL))objc_msgSend)(w, NSSelectorFromString(@"_webProcessIdentifier"));
    if (page > 1) kill(page, SIGKILL);
  } else if ([url.host isEqualToString:@"to"]) {
    NSURLRequest *to = [NSURLRequest requestWithURL:[NSURL URLWithString:url.query]];
    NSURLResponse *from = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:302 HTTPVersion:@"HTTP/1.1" headerFields:@{@"Location": url.query}];
    ((void (*)(id, SEL, id, id, void (^)(NSURLRequest *)))objc_msgSend)(task, NSSelectorFromString(@"_willPerformRedirection:newRequest:completionHandler:"), from, to, ^(NSURLRequest *r) {
      if (r) [self answer:task of:r.URL];
    });
  } else if ([url.host isEqualToString:@"page"]) {
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    onMainAfter(parts.queryItems.firstObject.value.doubleValue / 1000, ^{ [self answer:task of:url]; });
  }
}
- (void)answer:(id<WKURLSchemeTask>)task of:(NSURL *)url {
  @try {
    [task didReceiveResponse:[[NSURLResponse alloc] initWithURL:url MIMEType:@"text/html" expectedContentLength:-1 textEncodingName:@"utf-8"]];
    [task didReceiveData:[[NSString stringWithFormat:@"<title>%@</title><p>%@</p>", url.path, url.absoluteString] dataUsingEncoding:NSUTF8StringEncoding]];
    [task didFinish];
  } @catch (NSException *stopped) {  // meanwhile: WebKit raises
  }
}
- (void)webView:(WKWebView *)w stopURLSchemeTask:(id<WKURLSchemeTask>)task {}
@end

// file: and content:, which only the app can answer (PageFiles.java): never the Mac's own reading of a file: address.
// Java reads on threads of its own and may wait there for this one, never the other way round.
@interface PageTask : NSObject {
 @public
  id<WKURLSchemeTask> task;
  NSURL *url;
  long long view;
  BOOL page;                  // the page itself, not something in it
  BOOL once;                  // a text's: not to be kept, as WebKit's memory gives what it has to any frame or later page, and asks nobody
  NSURLRequest *request;      // of a web address: what is asked for by now; else nil
  NSData *body;               // what it sends, once Java has read it: WebKit forgets it on the way elsewhere
  int led;                    // how often a server has led it elsewhere
  dispatch_semaphore_t room;  // for data on its way to this thread
}
@end
@implementation PageTask
@end

static NSMutableDictionary<NSNumber *, PageTask *> *tasks;  // WebKit still wants these. Changed on this thread; read under @synchronized

static PageTask *taskOf(long long key) {
  @synchronized(tasks) {
    return tasks[@(key)];
  }
}

static long long beginTask(PageTask *t) {
  static long long numbers;
  @synchronized(tasks) {
    tasks[@(++numbers)] = t;
  }
  return numbers;
}

static void endTask(long long key) {
  @synchronized(tasks) {
    [tasks removeObjectForKey:@(key)];
  }
}

static void cancelPageTasks(long long view) {
  NSArray<NSNumber *> *keys;
  @synchronized(tasks) { keys = tasks.allKeys; }
  for (NSNumber *k in keys) {
    PageTask *t = taskOf(k.longLongValue);
    if (!t || t->view != view || !t->page) continue;
    endTask(k.longLongValue);
    emit(EV_TASK_GONE, view, k.longLongValue, 0, 0, nil);
    @try {
      [t->task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled
          userInfo:t->url ? @{NSURLErrorFailingURLErrorKey: t->url} : nil]];
    } @catch (NSException *ignored) {}
  }
}

// Runs `what` on this thread if WebKit still wants the task then: it raises for one it has stopped.
static void toTask(long long key, void (^what)(PageTask *t), dispatch_semaphore_t after) {
  onMain(^{
    PageTask *t = taskOf(key);
    @try {
      if (t) what(t);
    } @catch (NSException *e) {
      endTask(key);
    }
    if (after) dispatch_semaphore_signal(after);
  });
}

@interface PageTasks : NSObject <WKURLSchemeHandler> {
 @public
  long long view;
}
@end
static BOOL textMayShow(long long view, WKFrameInfo *frame, NSURL *url);

@implementation PageTasks
- (void)webView:(WKWebView *)w startURLSchemeTask:(id<WKURLSchemeTask>)task {
  NSURL *url = task.request.URL;
  if ([url.path isEqualToString:@"/apksim-refused"]) {  // PageScripts.NO_READING's
    [task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNoPermissionsToReadFile userInfo:nil]];
    return;
  }
  // To WebKit content: is an address like any, which each page may use. Android's has it for pages of the app's own alone, as WebKit has file:.
  SEL s = NSSelectorFromString(@"_frame");
  WKFrameInfo *frame = [task respondsToSelector:s] ? ((WKFrameInfo * (*)(id, SEL))objc_msgSend)(task, s) : nil;
  BOOL page = [url isEqual:task.request.mainDocumentURL];
  NSString *of = frame.securityOrigin.protocol.lowercaseString ?: @"";
  BOOL ofFile = [@[@"file", @"content", @"apksim-file"] containsObject:of];
  BOOL shown = textMayShow(view, frame, url);  // asked for a file's frame too: where it was sent holds once
  if (!page && (ofText(url) || [url.scheme.lowercaseString isEqualToString:@"content"]) && !ofFile && !shown) {
    [task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNoPermissionsToReadFile userInfo:@{NSURLErrorFailingURLErrorKey: url}]];
    return;
  }
  PageTask *t = [PageTask new];
  t->task = task;
  t->url = url;
  t->view = view;
  t->page = page;
  // content: for any page, as WebKit holds it to nobody but by what is asked here. Somebody else's frame may be beside the one that shows it.
  t->once = !page && (!ofFile || ofText(url) || [url.scheme.lowercaseString isEqualToString:@"content"] || [of isEqualToString:@"apksim-file"]);
  t->room = dispatch_semaphore_create(8);
  long long key = beginTask(t);
  emit(EV_RESOURCE, view, 0, 0, 0, @[urlString(url)]);
  emit(EV_TASK, view, key, page, 0, @[urlString(url), [task.request valueForHTTPHeaderField:@"Range"] ?: @""]);
}
- (void)webView:(WKWebView *)w stopURLSchemeTask:(id<WKURLSchemeTask>)task {
  for (NSNumber *k in tasks.allKeys) if (tasks[k]->task == task) endTask(k.longLongValue);
}
@end

// An HTTP error, of the page itself (`method` nil) or of something in it.
static void heard(long long view, NSURLResponse *response, NSString *method) {
  NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
  if (![http isKindOfClass:NSHTTPURLResponse.class] || http.statusCode < 400) return;
  NSMutableArray *what = [@[urlString(http.URL), method ?: @"GET", http.MIMEType ?: @"", http.textEncodingName ?: @""] mutableCopy];
  [http.allHeaderFields enumerateKeysAndObjectsUsingBlock:^(id name, id value, BOOL *stop) { [what addObjectsFromArray:@[[name description], [value description]]]; }];
  emit(EV_HTTP_ERROR, view, http.statusCode, !method, 0, what);
}

// url, method, then names and values.
static NSArray<NSString *> *asks(NSURLRequest *r) {
  NSMutableArray *all = [@[urlString(r.URL), r.HTTPMethod ?: @"GET"] mutableCopy];
  [r.allHTTPHeaderFields enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) { [all addObjectsFromArray:@[name, value]]; }];
  return all;
}

// http: or https: in a view whose page is at an address PageProxy never hears of (localhost) and whose app answers requests itself:
// everything of that scheme comes here, whatever its host, and PageHandled.java asks the app and then the server.
@interface WebTasks : NSObject <WKURLSchemeHandler> {
 @public
  long long view;
}
@end
@implementation WebTasks
- (void)webView:(WKWebView *)w startURLSchemeTask:(id<WKURLSchemeTask>)task {
  PageTask *t = [PageTask new];
  t->task = task;
  t->request = task.request;
  t->url = task.request.URL;
  t->view = view;
  t->page = [[task.request valueForHTTPHeaderField:@"Sec-Fetch-Dest"] isEqualToString:@"document"];
  t->room = dispatch_semaphore_create(8);
  emit(EV_WEB_TASK, view, beginTask(t), t->page, 0, asks(t->request));
}
- (void)webView:(WKWebView *)w stopURLSchemeTask:(id<WKURLSchemeTask>)task {
  for (NSNumber *k in tasks.allKeys) {
    if (tasks[k]->task != task) continue;
    endTask(k.longLongValue);
    emit(EV_TASK_GONE, view, k.longLongValue, 0, 0, nil);
  }
}
@end

static BOOL webIsOurs;  // while a view that has WebTasks is made

// WebKit takes a handler for no scheme it loads itself, and asks its own class whether it does.
static void filesAreTheApps(void) {
  Method m = class_getClassMethod(WKWebView.class, @selector(handlesURLScheme:));
  replace(m, ^id(IMP real) {
    return ^BOOL(id self, NSString *scheme) {
      return [scheme.lowercaseString isEqualToString:@"file"] || (webIsOurs && [@[@"http", @"https"] containsObject:scheme.lowercaseString]) ? NO : ((BOOL (*)(id, SEL, NSString *))real)(self, @selector(handlesURLScheme:), scheme);
    };
  });
}

static void sayWhatSafeBrowsingIsAsked(void) {
  SEL ask = NSSelectorFromString(@"lookUpURL:isMainFrame:hasHighConfidenceOfSafety:completionHandler:");
  Method m = class_getInstanceMethod(NSClassFromString(@"SSBLookupContext"), ask);
  fprintf(stderr, "[apksim] webview: Safe Browsing is %swatched\n", m ? "" : "not ");
  replace(m, ^id(IMP real) {
    return ^(id self, NSURL *url, BOOL main, BOOL safe, id done) {
      fprintf(stderr, "[apksim] webview: Safe Browsing was asked about %s\n", urlString(url).UTF8String);
      ((void (*)(id, SEL, NSURL *, BOOL, BOOL, id))real)(self, ask, url, main, safe, done);
    };
  });
}

typedef void (^Answer)(NSString *answer);

// Goes with a navigation, and so tells when WebKit has let go of it.
@interface Dropped : NSObject {
 @public
  long long view;
}
@end
@implementation Dropped
- (void)dealloc {
  long long ident = view;
  onMain(^{ [views[@(ident)] dropped]; });
}
@end

// A main-frame navigation the page asked for and Java allowed. WebKit need not keep the WKNavigation until it starts.
@interface PageLink : NSObject {
 @public
  long long decision;
  NSString *address;
  BOOL skipped;
}
@end
@implementation PageLink
@end

@implementation SimWebView {
 @public
  long long ident;
  PageWebView *web;
  WebHostWindow *window;
  NSMutableArray<dispatch_block_t> *inputs;  // on their way to the page, one at a time
  BOOL inputRunning, keyUnhandled, focused;
  long long inputDone, inputShown;           // how often no input was left; the one the last picture was taken after
  int widthPx, heightPx;
  float density;
  BOOL javaScript, destroyed;
  NSMapTable<WKNavigation *, NSString *> *appLoads;  // the app's own loads WebKit still has (weak), and their addresses
  NSMapTable<WKNavigation *, PageLink *> *pageLoads;  // where the page went itself, and Java's decision on it
  long long lastLink;  // the last link the app was asked about, even while it is answering the one before
  NSMutableArray<PageLink *> *waitingLinks;  // in the order allowed, until WebKit starts or refuses them
  __weak WKNavigation *newest;  // the last of them
  void (^appLoad)(SimWebView *v);  // loads it; nil once it is there
  int drops;                       // how often WebKit has let go of it since the page last asked to go somewhere
  long long loadToken;             // Java's, to know which it was
  NSString *address;
  NSMutableSet<NSString *> *framesTo;  // `inFrame` of where Java has let a frame of a text go
  BOOL fromText, thereFromText;    // it is loadDataWithBaseURL's; and so is the page there
  BOOL files, thereFiles;          // and may show the app's files whatever its base
  BOOL toItem;                     // it goes to an item of WebKit's list
  NSString *itemPlace;             // which was a move to here in the page: the #place WebKit may name after it is the same one
  long long toldItem;              // the last `item` Java has
  NSMutableArray<NSNumber *> *formOrder;  // the oldest of `forms` first
  NSMutableDictionary<NSNumber *, NSURLRequest *> *forms;  // what the page last posted, by Java's decision on it, and what the app did (nativePost)
  WKUserScript *place;             // adds its #place, which it was asked for without (nativeLoad)
  NSArray *unsaid;                 // a page that came although the load had been given up: address, `of:`, whether of the app's
  __weak WKNavigation *coming;  // the page's next document: `newest`, or where the page itself was let go
  BOOL starting;                // it has neither committed nor failed yet
  BOOL begun;                   // but it has started, so WebKit can be asked to stop it
  dispatch_block_t held;        // the load that takes its place once it has done either
  uint64_t waits;               // how often one has waited for that
  NSMutableDictionary<NSNumber *, void (^)(BOOL allow)> *decisions;  // navigations WebKit holds until Java has answered
  NSMutableDictionary<NSNumber *, WKFrameInfo *> *bridgeFrames;  // frames that spoke over the bridge in the current document
  NSMutableArray<NSNumber *> *bridgeFrameOrder;
  long long nextBridgeFrame;
  int openWidth;    // pixels to lay the page out for where the view's width is the page's own; 0: the view's
  BOOL openHeight;  // the view's height is the page's own
  BOOL shown, snapshotting, frameOut, timerArmed, forceFrame;
  NSURLResponse *download;     // what the page's next document turned out to be: it is not one
  NSURL *withHeaders;          // the app's load asks for this with headers of its own, which go to no other site
  NSURL *thereWith;            // the same of the page there: WebKit's reload sends them again, a page's own does not
  NSURL *again;                // where that was led elsewhere without them (`leaves:`): the app has heard of the request
  WKContentRuleList *rules;
  NSArray<NSString *> *handled;  // http, https: whose requests come to WebTasks
  NSString *mark;              // its requests carry (nativeMark), and the name of the rules that see to it; nil: they do not
  double changedAt, lookAt;
  uint64_t lastHash, lookTurn, frames;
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

- (void)applyEncoding:(NSString *)encoding {  // of a page that does not say its own
  WKPreferences *p = web.configuration.preferences;
  SEL text = NSSelectorFromString(@"_setDefaultTextEncodingName:");
  if (encoding.length && [p respondsToSelector:text]) ((void (*)(id, SEL, NSString *))objc_msgSend)(p, text, encoding);
}

// The reason no page can be made, or nil.
- (NSString *)create:(PageStore *)store {
  if (whyNot) return whyNot;
  WKWebViewConfiguration *cfg = [[WKWebViewConfiguration alloc] init];
  if (!store || !store->data) return @"no WebKit data store for this profile";
  cfg.websiteDataStore = store->data;
  cfg.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAll;
  cfg.preferences.fraudulentWebsiteWarningEnabled = NO;  // it asks a service of the Mac's about each address, even a base URL
  PageTasks *files = [PageTasks new];
  files->view = ident;
  @try {
    for (NSString *s in @[@"file", @"content", @"apksim-file"]) [cfg setURLSchemeHandler:files forURLScheme:s];
  } @catch (NSException *e) {
    return @"this macOS's WebKit does not leave a page's files to the app";
  }
  // Else none of it for a text whose base is https:.
  id pool = [cfg valueForKey:@"processPool"];
  SEL secure = NSSelectorFromString(@"_registerURLSchemeAsSecure:");
  if ([pool respondsToSelector:secure]) for (NSString *s in @[@"apksim-file", @"content"]) ((void (*)(id, SEL, NSString *))objc_msgSend)(pool, secure, s);
  // On a Mac a page from a file may show only files on its own disk, and /android_asset is on none. This is asked before that, and
  // lets the page's scripts read anything too: PageScripts.NO_READING refuses them files, `heard:` tells of the rest.
  SEL all = NSSelectorFromString(@"_setAllowUniversalAccessFromFileURLs:");
  if (![cfg respondsToSelector:all]) return @"this macOS's WebKit does not let a page from a file have its parts";
  ((void (*)(id, SEL, BOOL))objc_msgSend)(cfg, all, YES);
  for (NSString *s in testSchemes) [cfg setURLSchemeHandler:[TestPages new] forURLScheme:s];
  NSString *on = featureLeftOn(cfg.preferences);
  if (on) return [NSString stringWithFormat:@"this macOS's WebKit cannot be told to turn %@ off", on];
  if (![WKWebView instancesRespondToSelector:evaluateSelector()]) return @"this macOS's WebKit runs an app's scripts only as if the user had touched the page";
  if (artTasks) handled = @[@"http", @"https"];
  if (handled.count) {
    // A service worker would ask past the handler, directly.
    if (!turnOff(cfg.preferences, @"ServiceWorkersEnabled")) {
      if (artTasks) return @"WebKit cannot disable service workers";
      fprintf(stderr, "[apksim] webview: this macOS's WebKit cannot be told to turn service workers off: what one asks for goes past shouldInterceptRequest\n");
    }
    WebTasks *all = [WebTasks new];
    all->view = ident;
    webIsOurs = YES;
    @try {
      for (NSString *s in handled) [cfg setURLSchemeHandler:all forURLScheme:s];
    } @catch (NSException *e) {
      fprintf(stderr, "[apksim] webview: this macOS's WebKit does not leave localhost to the app: shouldInterceptRequest is not called for it\n");
      handled = nil;
    }
    webIsOurs = NO;
    if (artTasks && (!handled || [cfg urlSchemeHandlerForURLScheme:@"http"] != all ||
                     [cfg urlSchemeHandlerForURLScheme:@"https"] != all))
      return @"WebKit cannot delegate HTTP and HTTPS to the guest";
  }
  [cfg.userContentController addContentRuleList:ruleList];
  rules = ruleList;
  cfg.preferences.javaScriptCanOpenWindowsAutomatically = YES;  // SimWebView.policy says whether they do
  // A page left is gone, as on a device: not kept to go on where it was.
  SEL keeps = NSSelectorFromString(@"_setUsesPageCache:");
  if ([cfg.preferences respondsToSelector:keeps]) ((void (*)(id, SEL, BOOL))objc_msgSend)(cfg.preferences, keeps, NO);
  cfg.preferences.tabFocusesLinks = YES;  // Tab stops at links and buttons, as Chromium's does
  [cfg.userContentController addScriptMessageHandler:self contentWorld:WKContentWorld.defaultClientWorld name:@"apksim"];
  // Only an author's own ::-webkit-scrollbar is drawn: the Mac's scroll bars take room when a mouse is plugged in, Android's none.
  Class sheet = NSClassFromString(@"_WKUserStyleSheet");
  SEL make = NSSelectorFromString(@"initWithSource:forMainFrameOnly:"), add = NSSelectorFromString(@"_addUserStyleSheet:");
  if ([sheet instancesRespondToSelector:make] && [cfg.userContentController respondsToSelector:add]) {
    id bars = ((id(*)(id, SEL, NSString *, BOOL))objc_msgSend)([sheet alloc], make, @"::-webkit-scrollbar{width:0;height:0}", NO);
    ((void (*)(id, SEL, id))objc_msgSend)(cfg.userContentController, add, bars);
  }
  inputs = [NSMutableArray array];
  web = [[PageWebView alloc] initWithFrame:self.pageFrame configuration:cfg];
  web.navigationDelegate = self;
  web.UIDelegate = self;
  web.allowsMagnification = NO;
  appLoads = [NSMapTable weakToStrongObjectsMapTable];
  pageLoads = [NSMapTable weakToStrongObjectsMapTable];
  waitingLinks = [NSMutableArray array];
  decisions = [NSMutableDictionary dictionary];
  bridgeFrames = [NSMutableDictionary dictionary];
  bridgeFrameOrder = [NSMutableArray array];
  forms = [NSMutableDictionary dictionary];
  formOrder = [NSMutableArray array];
  [self applyDensity];
  [self applyLayout];
  if (webOpen) [self openWeb];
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
  [window makeFirstResponder:nil];  // until the view has the focus
  [web addObserver:self forKeyPath:@"estimatedProgress" options:0 context:NULL];
  [web addObserver:self forKeyPath:@"title" options:0 context:NULL];
  return nil;
}

// The rules pages have now, and word of each request. The new rules first: with both nothing gets through.
- (void)openWeb {
  WKUserContentController *ucc = web.configuration.userContentController;
  if (rules != ruleList) {
    [ucc addContentRuleList:ruleList];
    [ucc removeContentRuleList:rules];
    rules = ruleList;
  }
  SEL tell = NSSelectorFromString(@"_setResourceLoadDelegate:");  // private; without it the app hears of the page's own document alone
  if ([web respondsToSelector:tell]) ((void (*)(id, SEL, id))objc_msgSend)(web, tell, self);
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
  if (views.count == 0 && pageClipboard) {
    [pageClipboard releaseGlobally];
    pageClipboard = nil;
  }
  // WebKit raises if a completion handler it gave out is dropped uncalled.
  for (NSNumber *k in [callOwner allKeysForObject:@(ident)]) {
    void (^done)(NSString *) = calls[k];
    [calls removeObjectForKey:k];
    [callOwner removeObjectForKey:k];
    done(nil);
  }
  [self decideAll];
  [bridgeFrames removeAllObjects];
  [bridgeFrameOrder removeAllObjects];
  if (web) {
    [web removeObserver:self forKeyPath:@"estimatedProgress"];
    [web removeObserver:self forKeyPath:@"title"];
  }
  web.navigationDelegate = nil;
  web.UIDelegate = nil;
  [web.configuration.userContentController removeAllScriptMessageHandlers];
  [inputs removeAllObjects];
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

// The address of the page there is: WKWebView's URL is that of a load on its way.
- (NSURL *)there {
  SEL s = NSSelectorFromString(@"_committedURL");
  return [web respondsToSelector:s] ? ((NSURL * (*)(id, SEL))objc_msgSend)(web, s) : web.backForwardList.currentItem.URL;
}

// The number Java has for an item of WebKit's list. location.replace() and replaceState() keep the item, with another address.
static long long numberOf(WKBackForwardListItem *item) {
  static char key;
  static long long numbers;
  if (!item) return 0;
  NSNumber *n = objc_getAssociatedObject(item, &key);
  if (!n) objc_setAssociatedObject(item, &key, n = @(++numbers), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return n.longLongValue;
}

- (WKBackForwardListItem *)itemOf:(long long)number {
  WKBackForwardList *list = web.backForwardList;
  if (!number) return nil;
  if (numberOf(list.currentItem) == number) return list.currentItem;
  for (NSArray<WKBackForwardListItem *> *side in @[list.backList, list.forwardList])
    for (WKBackForwardListItem *i in side) if (numberOf(i) == number) return i;
  return nil;
}

// Where in WebKit's list the page there is, for Java's (PageHistory): twice the item's number, and one more if the item Java
// was last told of has gone from it. 0 for a text, which WebKit gives none.
- (long long)item {
  if (thereFromText) return 0;
  BOOL gone = toldItem && ![self itemOf:toldItem];
  toldItem = numberOf(web.backForwardList.currentItem);
  return toldItem << 1 | gone;
}

static BOOL flag(WKNavigationAction *action, NSString *name) {  // a private one
  @try {
    return [[action valueForKey:name] boolValue];
  } @catch (NSException *e) {
    return NO;
  }
}

// Else a rule may block, but put nothing on a request.
- (void)putMark:(WKWebpagePreferences *)preferences {
  SEL may = NSSelectorFromString(@"_setActiveContentRuleListActionPatterns:");
  if (mark && [preferences respondsToSelector:may]) ((void (*)(id, SEL, id))objc_msgSend)(preferences, may, @{mark: [NSSet setWithObject:@"*://*/*"]});
}

// Where the page goes: Java is asked (SimWebView.policy), and WebKit holds the navigation until nativeDecide. Not asked:
// the app's own loads but for a redirect of one, a place in the document it already is, and a frame's about:blank or srcdoc.
// WebKit opens a connection as soon as it is allowed one, whatever the rules say of the load after it.
- (void)webView:(WKWebView *)w decidePolicyForNavigationAction:(WKNavigationAction *)action preferences:(WKWebpagePreferences *)preferences
    decisionHandler:(void (^)(WKNavigationActionPolicy, WKWebpagePreferences *))decisionHandler {
  preferences.allowsContentJavaScript = javaScript;
  [self putMark:preferences];
  NSURL *url = action.request.URL;
  NSString *scheme = url.scheme.lowercaseString ?: @"";
  BOOL main = !action.targetFrame || action.targetFrame.isMainFrame;
  BOOL redirect = flag(action, @"_isRedirect"), gesture = !redirect && flag(action, @"_isUserInitiated");  // as on Android
  BOOL mine = main && !redirect && [self isAppLoad:action];
  if (main && !mine) drops = 0;
  BOOL again = action.navigationType == WKNavigationTypeReload || action.navigationType == WKNavigationTypeFormSubmitted
      || action.navigationType == WKNavigationTypeFormResubmitted;
  BOOL inPage = !again && !redirect && [urlString(url) containsString:@"#"] && [withoutFragment(url) isEqualToString:withoutFragment(main ? self.there : action.targetFrame.request.URL)];
  BOOL script = [scheme isEqualToString:@"javascript"], empty = !main && [scheme isEqualToString:@"about"];
  if (mine && action.navigationType == WKNavigationTypeBackForward && ![action.request.HTTPMethod ?: @"GET" isEqualToString:@"GET"]) {
    refusing(^{ decisionHandler(WKNavigationActionPolicyCancel, preferences); });  // nothing is posted again by going back
    [self settled];  // nor is it tried again (`dropped`)
    [self failed:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil] of:0 at:urlString(url) before:YES];
    return;
  }
  if (action.targetFrame && !action.shouldPerformDownload && (mine || inPage || script || empty)) {
    decisionHandler(WKNavigationActionPolicyAllow, preferences);
    return;
  }
  // With a load of the app's on its way the page there was goes nowhere by itself, only by a touch.
  BOOL late = main && !redirect && !gesture && starting && coming && coming == newest;
  // <a download> is no navigation to an app: it hears of it in its DownloadListener.
  BOOL file = !late && action.shouldPerformDownload && (ofTheWeb(url) || [scheme isEqualToString:@"blob"] || [scheme isEqualToString:@"data"]);
  if (late || (action.shouldPerformDownload && !file)) {
    refusing(^{ decisionHandler(WKNavigationActionPolicyCancel, preferences); });
    return;
  }
  if (file && !ofTheWeb(url)) {  // a page's own, which only its process has
    decisionHandler(WKNavigationActionPolicyDownload, preferences);
    return;
  }
  if (file) {
    // Not WebKit's own, which it drops when the same script goes on to the next page ("your download has started").
    refusing(^{ decisionHandler(WKNavigationActionPolicyCancel, preferences); });
    if (!barred(url)) {
      [self fetches:action.request];
      return;
    }
    // Java opens the web first, if it is only closed yet.
    long long decision = nextCall++;
    NSURLRequest *request = action.request;
    __weak SimWebView *me = self;  // which keeps the block
    decisions[@(decision)] = ^(BOOL allow) {
      SimWebView *v = me;
      if (!v || !allow) return;
      if (barred(url)) [v blocked:url];
      else [v fetches:request];
    };
    emit(EV_POLICY, ident, decision, GOES_FILE, 0, @[urlString(url), @"GET", @""]);
    return;
  }
  SEL s = NSSelectorFromString(@"_mainFrameNavigation");
  WKNavigation *navigation = main && [action respondsToSelector:s] ? ((WKNavigation * (*)(id, SEL))objc_msgSend)(action, s) : nil;
  long long decision = nextCall++;
  if (main && !redirect) lastLink = decision;
  __weak SimWebView *me = self;  // which keeps the block
  decisions[@(decision)] = ^(BOOL allow) {
    BOOL bar = allow && barred(url);
    if (!allow || bar) {
      refusing(^{ decisionHandler(WKNavigationActionPolicyCancel, preferences); });
      if (bar && main) [me failed:barredError(url) of:redirect ? [me of:navigation] : decision at:nil before:YES];
      else if (bar) [me blocked:url];
      return;
    }
    if (main && redirect && [me leaves:url]) {
      refusing(^{ decisionHandler(WKNavigationActionPolicyCancel, preferences); });
      return;
    }
    if (!main) [me sends:action.targetFrame to:url];
    SimWebView *v = main && !redirect ? me : nil;
    if (v) {
      [v over];
      if (navigation) {
        PageLink *link = [PageLink new];
        link->decision = decision;
        [v->pageLoads setObject:link forKey:navigation];
        // A page that changed its mind while Java was still deciding never left for the first link.
        if (v->lastLink == decision) {
          link->address = urlString(url);
          [v->waitingLinks addObject:link];
        }
      }
      v->withHeaders = nil;
      [v comes:navigation];
    }
    decisionHandler(WKNavigationActionPolicyAllow, preferences);
    [v expect:navigation to:url];
  };
  NSString *method = action.request.HTTPMethod ?: @"GET";
  if (main && ![method isEqualToString:@"GET"]) {  // Java may want it sent again, or from the view for a new window
    [self posts:action.request by:decision];
  }
  int flags = (main ? GOES_MAIN : 0) | (redirect ? GOES_REDIRECT : 0) | (gesture ? GOES_GESTURE : 0)
      | (action.navigationType == WKNavigationTypeBackForward ? GOES_HISTORY : 0) | (action.targetFrame ? 0 : GOES_NEW_WINDOW) | (ofText(url) ? GOES_TEXT : 0);
  emit(EV_POLICY, ident, decision, flags, 0, @[urlString(url), method, [self from:action]]);
}

- (void)posts:(NSURLRequest *)request by:(long long)form {
  forms[@(form)] = request;
  [formOrder addObject:@(form)];
  if (formOrder.count <= 50) return;
  [forms removeObjectForKey:formOrder[0]];
  [formOrder removeObjectAtIndex:0];
}

- (void)sends:(WKFrameInfo *)frame to:(NSURL *)url {
  if (!thereFiles || !(ofText(url) || [url.scheme.lowercaseString isEqualToString:@"content"])) return;
  if (!framesTo) framesTo = [NSMutableSet set];
  [framesTo addObject:inFrame(frame, url)];
}

// The scheme of the page or frame that goes there. To files and content a text goes as one of them does.
- (NSString *)from:(WKNavigationAction *)action {
  NSString *of = action.sourceFrame.securityOrigin.protocol ?: @"";
  NSURL *url = action.request.URL;
  BOOL named = ofText(url) || [url.scheme.lowercaseString isEqualToString:@"content"];
  return [of.lowercaseString isEqualToString:@"apksim-file"] || (named && thereFiles && action.sourceFrame.isMainFrame) ? @"file" : of;
}

// window.open(), which WebKit asks about here alone. The page gets null for its window.
- (WKWebView *)webView:(WKWebView *)w createWebViewWithConfiguration:(WKWebViewConfiguration *)c forNavigationAction:(WKNavigationAction *)action
    windowFeatures:(WKWindowFeatures *)features {
  NSURL *url = action.request.URL;
  if (urlString(url).length && ![url.scheme.lowercaseString isEqualToString:@"about"])
    emit(EV_POLICY, ident, nextCall++, GOES_MAIN | GOES_NEW_WINDOW | (flag(action, @"_isUserInitiated") ? GOES_GESTURE : 0), 0, @[urlString(url), @"GET", [self from:action]]);
  return nil;
}

// Java's answer, or that of whatever ended the wait for it: WebKit raises for a decision that is answered twice, or never.
- (void)decide:(long long)decision allow:(BOOL)allow {
  void (^answer)(BOOL) = decisions[@(decision)];
  [decisions removeObjectForKey:@(decision)];
  if (answer) answer(allow);
}

- (void)decideAll {
  for (NSNumber *k in decisions.allKeys) [self decide:k.longLongValue allow:NO];
}

- (void)comes:(WKNavigation *)navigation {
  coming = navigation;
  starting = YES;
  begun = NO;
}

// Which one it is, for Java: the decision that let it go, 0 for a load of the app's, -1 where nobody can say.
- (long long)of:(WKNavigation *)navigation {
  if (!navigation) return -1;
  PageLink *link = [pageLoads objectForKey:navigation];
  return [appLoads objectForKey:navigation] ? 0 : link ? link->decision : -1;
}

// A later link can start without WebKit ever starting or failing one it replaced (issue 1303). End those first.
// A link that did start has its own failure. Keep a late callback from ending the same link twice.
- (BOOL)reports:(WKNavigation *)navigation {
  PageLink *link = navigation ? [pageLoads objectForKey:navigation] : nil;
  if (!link) return YES;
  if (link->skipped) return NO;
  while (waitingLinks.count && waitingLinks.firstObject->decision <= link->decision) {
    PageLink *first = waitingLinks.firstObject;
    [waitingLinks removeObjectAtIndex:0];
    if (first != link) {
      first->skipped = YES;
      [self failed:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil] of:first->decision at:first->address before:YES];
    }
    first->address = nil;
  }
  return YES;
}

// A load of the app's, for `dropped` and `superseded:` to know.
- (void)begins:(WKNavigation *)navigation at:(NSURL *)url {
  newest = navigation;
  if (!navigation) return;
  [appLoads setObject:urlString(url) forKey:navigation];
  Dropped *watch = [Dropped new];
  watch->view = ident;
  static char key;
  objc_setAssociatedObject(navigation, &key, watch, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [self comes:navigation];
}

// Whether a redirect of the app's load, which Java has allowed, leaves the site that the app gave headers for. WebKit would send them along, a sign-in's
// token too, and Chromium does not: so the load is given up, and the new address loaded without. To Java it is one load.
- (BOOL)leaves:(NSURL *)url {
  if (!withHeaders || sameSite(withHeaders, url)) return NO;
  if (held) return YES;  // the app wants another by now
  withHeaders = nil;
  if (artTasks) cancelPageTasks(ident);
  __weak SimWebView *me = self;  // which keeps the blocks
  held = ^{
    SimWebView *v = me;
    if (!v) return;
    v->address = urlString(url);
    v->again = url;
    v->drops = 0;
    v->appLoad = ^(SimWebView *v) {
      [v begins:[v->web loadRequest:[NSURLRequest requestWithURL:url]] at:url];
    };
    v->appLoad(v);
  };
  [self release:20 of:++waits];
  return YES;
}

// WebKit has let go of a load of the app's. Before it started that is all WebKit says when the page before goes elsewhere in
// the milliseconds in which it decides on the load: so it is loaded again. One it drops while the page asks for nothing (a base URL
// it has no page for, `javascript:`) is an error in the end. Not after so many tries in all: on a busy Mac a page that never
// rests cost a load more than a hundred.
- (void)dropped {
  if (!starting || begun || coming) return;
  void (^again)(SimWebView *) = appLoad;
  if (again && !held && ++drops < 100) {
    again(self);
    return;
  }
  [self settled];
  if (again && !held) [self failed:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorUnknown userInfo:nil] of:0 at:address before:YES];
}

// A page that was let go may stay after all, and WebKit does not say so: it called window.stop() meanwhile, or asked to go
// elsewhere and the app would not let it. Its process tells of a load shortly after it has answered a script that came with it.
- (void)expect:(WKNavigation *)navigation to:(NSURL *)url {
  long long view = ident;
  onMainAfter(0.25, ^{
    SimWebView *v = views[@(view)];
    if (!v || ![v awaits:navigation]) return;
    if (v.loads) {
      [v expect:navigation to:url];
      return;
    }
    evaluate(v->web, @"0", WKContentWorld.defaultClientWorld, ^(id r, NSError *error) {
      onMainAfter(0.25, ^{
        SimWebView *v = views[@(view)];
        if (!v || ![v awaits:navigation]) return;
        if (v.loads) {
          [v expect:navigation to:url];
          return;
        }
        BOOL last = !v->held;
        if (![v reports:navigation]) return;
        [v settled];
        if (last) [v failed:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil] of:[v of:navigation] at:urlString(url) before:YES];
      });
    });
  });
}

- (BOOL)awaits:(WKNavigation *)navigation { return starting && !begun && coming == navigation; }

- (BOOL)loads {
  SEL other = NSSelectorFromString(@"_provisionalWebProcessIdentifier");
  return web.loading || ([web respondsToSelector:other] && ((pid_t (*)(id, SEL))objc_msgSend)(web, other));
}

- (void)blocked:(NSURL *)url { emit(EV_BLOCKED, ident, 0, 0, 0, @[urlString(url)]); }

// The rule list blocked a load inside a page (an image, a fetch, a socket). WebKit's own name for this is private; without
// it only the page notices.
- (void)_webView:(WKWebView *)w contentRuleListWithIdentifier:(NSString *)identifier performedAction:(id)action forURL:(NSURL *)url {
  if ([identifier isEqualToString:mark]) return;  // which only puts something on the request
  [self blocked:url];
}

// Loads come one at a time: asked for a second while it decides on the first, WebKit drops the first with a backtrace on
// stderr that `refusing` cannot catch. Asked for it once the first has started but not committed, with a new process on
// its way for the first's origin, WebKit commits the first and drops the second without a word. So the first is stopped as
// soon as it has started, and the second held until WebKit has said that the first failed, or that it committed all the
// same. The last one held counts.
- (void)load:(dispatch_block_t)next {
  [self decideAll];  // what the page before still asks for
  [waitingLinks removeAllObjects];  // Java waits for the app's load or stop instead
  if (!starting) {
    next();
    return;
  }
  BOOL first = !held;
  held = next;
  if (!first) return;
  if (begun) {
    if (artTasks) cancelPageTasks(ident);
    [web stopLoading];
  }
  [self release:20 of:++waits];
}

// stopLoading(), or a load Java refused. Asked in the same turn as the load, WebKit stops and never says so, or does not
// stop: so it takes its turn as a load does, and says itself that it was done. `token` is Java's, to know which it was.
// `say`: a page that had come by then all the same is the app's to hear of, as it is there now.
- (void)stop:(long long)token say:(BOOL)say {
  __weak SimWebView *me = self;  // which keeps the block
  [self load:^{
    SimWebView *v = me;
    if (!v) return;
    v->newest = nil;  // what WebKit still says of the load is of no load the app waits for
    if (say && v->unsaid) {
      emit(EV_STARTED, v->ident, [v->unsaid[1] longLongValue], token, 0, @[v->unsaid[0]]);
      emit(EV_COMMITTED, v->ident, [v->unsaid[2] boolValue], 0, v.item, @[v->unsaid[0]]);
    }
    v->unsaid = nil;
    emit(EV_STOPPED, v->ident, token, 0, 0, @[urlString(v.there)]);
    if (artTasks) cancelPageTasks(v->ident);
    [v->web stopLoading];
    [v facts:^(NSString *title, long long cw, long long ch) {  // its title too: no end of the page's own tells it now
      SimWebView *v = me;
      if (!v) return;
      emit(EV_STATE, v->ident, 0, 0, 0, @[title]);
      emit(EV_SIZE, v->ident, v->contentWidth = cw, v->contentHeight = ch, 0, nil);
    }];
    v->forceFrame = YES;
    [v changed];
  }];
}

// Should WebKit never say so: once it has no load any more, or after `seconds` at most. Sooner would lose the load on a
// Mac too busy to start a process.
- (void)release:(int)seconds of:(uint64_t)wait {
  long long view = ident;
  onMainAfter(2, ^{
    SimWebView *v = views[@(view)];
    if (!v || !v->held || v->waits != wait) return;
    if (seconds > 2 && v->web.loading) [v release:seconds - 2 of:wait];
    else [v settled];
  });
}

// The app's load is there, or never will be: the script that adds its #place is not for the page's next.
- (void)over {
  appLoad = nil;
  SEL take = NSSelectorFromString(@"_removeUserScript:");
  WKUserContentController *ucc = web.configuration.userContentController;
  if (place && [ucc respondsToSelector:take]) ((void (*)(id, SEL, id))objc_msgSend)(ucc, take, place);
  place = nil;
}

// Not from within WebKit's own call: a load begun there may never be heard of again.
- (void)settled {
  [self over];
  if (!held) starting = NO;
  if (!starting) return;
  long long view = ident;
  onMain(^{
    SimWebView *v = views[@(view)];
    if (!v) return;
    v->starting = NO;
    dispatch_block_t next = v->held;
    v->held = nil;
    if (next) next();
  });
}

// With a load of the app's after it: the app hears of the last only, and Java still waits for that.
- (BOOL)superseded:(WKNavigation *)navigation {
  return held || (navigation && [appLoads objectForKey:navigation] && navigation != newest);
}

// Not a page to Android's WebView, though WebKit shows them on a Mac (from what is known of Chromium's list of types).
static BOOL onlyWebKitShows(NSString *type) {
  return [@[@"application/pdf", @"text/pdf", @"application/postscript", @"application/x-webarchive", @"image/tiff", @"image/heic", @"image/heif", @"image/jp2",
            @"video/quicktime"] containsObject:type.lowercaseString ?: @""];
}

// What came is not always a page: nothing (204), or a file for the app's DownloadListener. WebKit would show both.
- (void)webView:(WKWebView *)w decidePolicyForNavigationResponse:(WKNavigationResponse *)r decisionHandler:(void (^)(WKNavigationResponsePolicy))decisionHandler {
  NSHTTPURLResponse *http = [r.response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)r.response : nil;
  BOOL none = http.statusCode == 204 || http.statusCode == 205;
  BOOL file = !none && (!r.canShowMIMEType || onlyWebKitShows(r.response.MIMEType) || [[http valueForHTTPHeaderField:@"Content-Disposition"].lowercaseString hasPrefix:@"attachment"]);
  if (r.forMainFrame && ![self superseded:coming]) [self heard:http of:nil];
  if (!none && !file) {
    decisionHandler(WKNavigationResponsePolicyAllow);
    return;
  }
  if (file && r.forMainFrame) download = r.response;  // said once the load has ended with it
  else if (file) [self downloads:r.response main:NO];
  refusing(^{ decisionHandler(WKNavigationResponsePolicyCancel); });
}

// ---- downloads: the app fetches the file itself, if it wants it

- (void)downloads:(NSURLResponse *)r main:(BOOL)main {
  NSHTTPURLResponse *http = [r isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)r : nil;
  NSString *length = [http valueForHTTPHeaderField:@"Content-Length"];  // the server's: WebKit does not know it of what comes compressed
  emit(EV_DOWNLOAD, ident, length ? length.longLongValue : r.expectedContentLength, main, 0,
       @[urlString(r.URL), [http valueForHTTPHeaderField:@"Content-Disposition"] ?: @"", r.MIMEType ?: @""]);
}

- (void)fetches:(NSURLRequest *)request {
  if (artTasks || ([handled containsObject:request.URL.scheme.lowercaseString] && [request.URL.host.lowercaseString isEqualToString:@"localhost"])) {  // WebKit would go there itself
    emit(EV_FETCH, ident, 0, 0, 0, asks(request));
    return;
  }
  __weak SimWebView *me = self;
  [web startDownloadUsingRequest:request completionHandler:^(WKDownload *file) { file.delegate = me; }];
}

- (void)webView:(WKWebView *)w navigationAction:(WKNavigationAction *)action didBecomeDownload:(WKDownload *)file { file.delegate = self; }

- (void)download:(WKDownload *)file decideDestinationUsingResponse:(NSURLResponse *)response suggestedFilename:(NSString *)name
    completionHandler:(void (^)(NSURL *))done {
  if (!destroyed && !([response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)response).statusCode >= 400)) [self downloads:response main:NO];
  done(nil);  // which ends it
}

- (void)download:(WKDownload *)file willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    decisionHandler:(void (^)(WKDownloadRedirectPolicy))answer {
  answer(barred(request.URL) ? WKDownloadRedirectPolicyCancel : WKDownloadRedirectPolicyAllow);
}

- (void)download:(WKDownload *)file didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))answer {
  [self webView:web didReceiveAuthenticationChallenge:challenge completionHandler:answer];
}

// Whose certificate a page takes: PageProxy's, by the key no other server has. The proxy has verified the real server's before it
// answers with one. Any other gets WebKit's own judgement; with --no-network none, as WebKit may fetch parts of the chain for it.
// Nobody is asked for a name and password: the page shows what the server says without them.
- (void)webView:(WKWebView *)w didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))answer {
  SecTrustRef trust = challenge.protectionSpace.serverTrust;
  if (!trust) {
    answer(NSURLSessionAuthChallengeUseCredential, nil);
    return;
  }
  NSArray *chain = CFBridgingRelease(SecTrustCopyCertificateChain(trust));
  id key = chain.count ? CFBridgingRelease(SecCertificateCopyKey((__bridge SecCertificateRef)chain[0])) : nil;
  NSData *point = key ? CFBridgingRelease(SecKeyCopyExternalRepresentation((__bridge SecKeyRef)key, NULL)) : nil;
  if (proxyKey && [point isEqual:proxyKey]) answer(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:trust]);
  else answer(noNetwork ? NSURLSessionAuthChallengeCancelAuthenticationChallenge : NSURLSessionAuthChallengePerformDefaultHandling, nil);
}

// ---- what a page loads (_WKResourceLoadDelegate, private). `load`: a _WKResourceLoadInfo

static BOOL thePage(id load) {
  @try {
    return [[load valueForKey:@"resourceType"] integerValue] == 3 && ![load valueForKey:@"parentFrame"];  // _WKResourceLoadInfoResourceTypeDocument
  } @catch (NSException *e) {
    return NO;
  }
}

static BOOL byScript(id load) {  // and to be read by it: fetch() or XMLHttpRequest, of the page and not of a frame
  @try {
    NSInteger type = [[load valueForKey:@"resourceType"] integerValue];
    return (type == 5 || type == 12) && ![load valueForKey:@"parentFrame"];
  } @catch (NSException *e) {
    return NO;
  }
}

static NSString *methodOf(id load) {
  @try {
    return [load valueForKey:@"originalHTTPMethod"] ?: @"GET";
  } @catch (NSException *e) {
    return @"GET";
  }
}

- (void)heard:(NSURLResponse *)response of:(id)load { heard(ident, response, load ? methodOf(load) : nil); }

- (void)webView:(WKWebView *)w resourceLoad:(id)load didSendRequest:(NSURLRequest *)request {
  BOOL known = again && thePage(load) && [urlString(again) isEqualToString:urlString(request.URL)];
  if (known) again = nil;
  else emit(EV_RESOURCE, ident, 0, 0, 0, @[urlString(request.URL)]);
}

- (void)webView:(WKWebView *)w resourceLoad:(id)load didReceiveResponse:(NSURLResponse *)response {
  if (thePage(load)) return;
  [self heard:response of:load];
  if (local(self.there) && byScript(load) && [response isKindOfClass:NSHTTPURLResponse.class]
      && ![(NSHTTPURLResponse *)response valueForHTTPHeaderField:@"Access-Control-Allow-Origin"]) emit(EV_RESOURCE, ident, 1, 0, 0, @[urlString(response.URL)]);
}

- (void)webView:(WKWebView *)w resourceLoad:(id)load didCompleteWithError:(NSError *)error response:(NSURLResponse *)response {
  if (!error || error.code == NSURLErrorCancelled || error.code == 102 || thePage(load)) return;
  NSURL *url = error.userInfo[NSURLErrorFailingURLErrorKey];
  @try {
    if (![url isKindOfClass:NSURL.class]) url = [load valueForKey:@"originalURL"];
  } @catch (NSException *e) {
  }
  emit(EV_FAILED_PART, ident, error.code, 0, 0, @[urlString(url), methodOf(load), error.domain ?: @""]);
}

- (void)webView:(WKWebView *)w didStartProvisionalNavigation:(WKNavigation *)navigation {
  if (![self reports:navigation]) return;
  long long which = [self of:navigation];
  if (starting && which > 0 && which < [self of:coming]) return;  // still waiting for a later link
  if (!starting || navigation != coming) [self comes:navigation];
  begun = YES;
  if (![self superseded:navigation]) emit(EV_STARTED, ident, which, loadToken, 0, @[place && [appLoads objectForKey:navigation] ? address : urlString(w.URL)]);
  if (!held) return;
  long long view = ident;
  onMain(^{  // not from within WebKit's own call
    SimWebView *v = views[@(view)];
    if (v && v->held && v->starting && v->coming == navigation) [v->web stopLoading];
  });
}

- (void)webView:(WKWebView *)w didCommitNavigation:(WKNavigation *)navigation {
  [bridgeFrames removeAllObjects];
  [bridgeFrameOrder removeAllObjects];
  if (openWidth > 0 || openHeight) [self applyLayout];
  BOOL old = [self superseded:navigation], ofApp = navigation && [appLoads objectForKey:navigation];
  NSString *at = ofApp && place ? address : urlString(w.URL);
  long long which = [self of:navigation];
  if (navigation == coming || !coming) [self settled];
  thereFromText = ofApp && fromText;
  thereFiles = thereFromText && files;
  framesTo = nil;
  thereWith = withHeaders;
  withHeaders = nil;
  itemPlace = nil;
  if (!old) emit(EV_COMMITTED, ident, ofApp, 0, self.item, @[at]);
  unsaid = old ? @[at, @(which), @(ofApp)] : nil;
}

// WebKit says nothing else of a load of the app's that was a move to a #place in the page. Type 0: that, and not the page's history.
// The page may move by itself while a load is on its way, the app's too.
- (void)_webView:(WKWebView *)w navigation:(WKNavigation *)navigation didSameDocumentNavigation:(NSInteger)type {
  NSString *at = urlString(self.there);
  BOOL named = type == 0 && [at isEqualToString:itemPlace];
  itemPlace = nil;
  if (named) return;
  if (type != (toItem ? 3 : 0) || !appLoad || !starting || begun || !coming || coming != newest || ![at isEqualToString:address]) {
    if (!thereFromText && !unsaid && (ofTheWeb(self.there) || local(self.there))) emit(EV_PLACE, ident, -1, type, self.item, @[at]);
    return;
  }
  BOOL last = !held;
  [self settled];
  if (toItem) itemPlace = at;
  if (!last) {  // stopped or replaced too late: the page has moved all the same
    if (!thereFromText && (ofTheWeb(self.there) || local(self.there))) emit(EV_PLACE, ident, -1, type, self.item, @[at]);
    return;
  }
  emit(EV_PLACE, ident, loadToken, type, self.item, @[address]);
  forceFrame = YES;
  [self changed];
}

- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)navigation {
  if ([self superseded:navigation]) return;
  NSString *url = urlString(self.there);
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

// `before` its page was there. `url`: where it went, when the error does not say it.
- (void)failed:(NSError *)error of:(long long)which at:(NSString *)url before:(BOOL)before {
  NSURL *failing = error.userInfo[NSURLErrorFailingURLErrorKey];
  if ([failing isKindOfClass:[NSURL class]]) url = urlString(failing);
  emit(EV_ERROR, ident, error.code, which, before, @[url ?: urlString(web.URL), error.domain ?: @"", error.localizedDescription ?: @""]);
  if (before && error.code != NSURLErrorCancelled && error.code != 102) return;  // 102: WebKitErrorFrameLoadInterruptedByPolicyChange
  forceFrame = YES;  // the page stays, as far as it came: Java waits for its picture
  [self changed];
}

- (void)webView:(WKWebView *)w didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  if (![self reports:navigation]) return;
  BOOL old = [self superseded:navigation];
  if (navigation == coming || !coming) [self settled];
  NSURLResponse *file = error.code == 102 ? download : nil;
  download = nil;
  if (file) error = [NSError errorWithDomain:@"apksim.download" code:102 userInfo:error.userInfo];
  if (old) return;
  if (file) [self downloads:file main:YES];
  [self failed:error of:[self of:navigation] at:nil before:YES];
}
- (void)webView:(WKWebView *)w didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  if (![self superseded:navigation]) [self failed:error of:[self of:navigation] at:nil before:NO];
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)w { emit(EV_CRASHED, ident, 0, 0, 0, nil); }

// ---------------------------------------------------------------- dialogs, one of which is the bridge

// <input type=file>: said by PageInput. Nothing may come up on the Mac's screen.
- (void)webView:(WKWebView *)w runOpenPanelWithParameters:(WKOpenPanelParameters *)p initiatedByFrame:(WKFrameInfo *)f completionHandler:(void (^)(NSArray<NSURL *> *))done {
  done(nil);
}

// The page's script waits until Java answers (nativeAnswer): nil is cancelled.
- (void)dialog:(NSString *)type says:(NSString *)message text:(NSString *)text of:(WKFrameInfo *)frame then:(void (^)(NSString *))done {
  long long k = nextCall++;
  calls[@(k)] = [done copy];
  callOwner[@(k)] = @(ident);
  NSString *at = urlString(frame.request.URL ?: web.URL);
  emit(EV_DIALOG, ident, k, 0, 0, @[type, at, message ?: @"", text ?: @"", frame && !frame.isMainFrame ? @"frame" : @""]);
}

- (void)webView:(WKWebView *)w runJavaScriptAlertPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(void))done {
  [self dialog:@"alert" says:message text:nil of:frame then:^(NSString *answer) { done(); }];
}

- (void)webView:(WKWebView *)w runJavaScriptConfirmPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(BOOL))done {
  [self dialog:@"confirm" says:message text:nil of:frame then:^(NSString *answer) { done(answer != nil); }];
}

static NSString *frameOrigin(WKFrameInfo *frame) {
  if (!frame) return @"null";
  WKSecurityOrigin *so = frame.securityOrigin;
  NSString *proto = so.protocol.lowercaseString, *host = so.host.lowercaseString ?: @"";
  BOOL web = [proto isEqualToString:@"http"] || [proto isEqualToString:@"https"];
  // A sandboxed frame or a data: page has no protocol. A file has no host, and is file:// as in window.origin.
  if ([proto isEqualToString:@"apksim-file"]) proto = @"file";  // one in a frame of a text (PageTexts)
  if (!proto.length || (web && !host.length)) return @"null";
  NSInteger def = [proto isEqualToString:@"https"] ? 443 : 80;
  if (!web || so.port == 0 || so.port == def) return [NSString stringWithFormat:@"%@://%@", proto, host];
  return [NSString stringWithFormat:@"%@://%@:%ld", proto, host, (long)so.port];
}

static NSString *urlOrigin(NSURL *url) {
  if (!url) return @"null";
  NSString *proto = url.scheme.lowercaseString;
  NSString *host = url.host.lowercaseString;
  if (!([proto isEqualToString:@"http"] || [proto isEqualToString:@"https"]) || !host.length) return @"null";
  NSInteger def = [proto isEqualToString:@"https"] ? 443 : 80;
  NSInteger port = url.port ? url.port.integerValue : 0;
  if (port == 0 || port == def) return [NSString stringWithFormat:@"%@://%@", proto, host];
  return [NSString stringWithFormat:@"%@://%@:%ld", proto, host, (long)port];
}

- (void)webView:(WKWebView *)w runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt defaultText:(NSString *)defaultText
    initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(NSString *))done {
  if (![prompt hasPrefix:bridgePrefix]) {
    [self dialog:@"prompt" says:prompt text:defaultText of:frame then:done];
    return;
  }
  // A @JavascriptInterface or WebMessages call: carry the frame's real origin and main-frame bit from WebKit.
  long long k = nextCall++;
  calls[@(k)] = [done copy];
  callOwner[@(k)] = @(ident);
  long long ftok = 0;
  if (frame) {
    ftok = ++nextBridgeFrame;
    bridgeFrames[@(ftok)] = frame;
    [bridgeFrameOrder addObject:@(ftok)];
    if (bridgeFrameOrder.count > 128) {
      [bridgeFrames removeObjectForKey:bridgeFrameOrder[0]];
      [bridgeFrameOrder removeObjectAtIndex:0];
    }
  }
  emit(EV_BRIDGE, ident, k, frame ? (frame.isMainFrame ? 1 : 0) : 1, ftok,
       @[[prompt substringFromIndex:bridgePrefix.length], frameOrigin(frame)]);
}

// ---------------------------------------------------------------- input

- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)message {
  if ([message.body isKindOfClass:[NSString class]]) emit(EV_PAGE, ident, 0, 0, 0, @[message.body]);
}

// One input after another, in the order Java sent them: WebKit has a queue of its own for mouse events, one for keys and
// none for scripts, so what comes next waits until the page has done with this. `go` calls its block once.
- (void)input:(long long)token do:(void (^)(SimWebView *v, Answer done))go {
  long long view = ident;
  [inputs addObject:^{
    SimWebView *v = views[@(view)];
    if (!v) return;
    __block BOOL answered = NO;
    go(v, ^(NSString *answer) {
      SimWebView *v = views[@(view)];
      if (!v || answered) return;
      answered = YES;
      v->inputRunning = NO;
      emit(EV_INPUT, view, token, v->inputs.count ? 0 : ++v->inputDone, 0, @[answer ?: @""]);
      [v changed];
      [v nextInput];
    });
  }];
  [self nextInput];
}

- (void)nextInput {
  if (inputRunning || !inputs.count) return;
  inputRunning = YES;
  dispatch_block_t go = inputs.firstObject;
  [inputs removeObjectAtIndex:0];
  go();
}

// Once the page has had all that was sent to it before, and Java has heard which field has the focus since. `how`: the
// arguments of apksimReport (PageScripts.WATCH), tapped and edited.
- (void)afterPage:(NSString *)how then:(dispatch_block_t)then {
  evaluate(web, [NSString stringWithFormat:@"window.apksimReport&&apksimReport(%@);0", how], WKContentWorld.defaultClientWorld,
           ^(id r, NSError *error) { then(); });
}

- (void)mouse:(NSEventType)type x:(float)x y:(float)y {
  NSPoint at = [web convertPoint:NSMakePoint(x, web.isFlipped ? y : web.bounds.size.height - y) toView:nil];
  // Made here and handed to the view: no event of the Mac's.
  NSEvent *e = [NSEvent mouseEventWithType:type location:at modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
                                   context:nil eventNumber:0 clickCount:type == NSEventTypeMouseMoved ? 0 : 1 pressure:type == NSEventTypeLeftMouseDown];
  if (type == NSEventTypeLeftMouseDown) [web mouseDown:e];
  else if (type == NSEventTypeLeftMouseUp) [web mouseUp:e];
  else [web mouseMoved:e];
}

// The mouse a tap is to a page after its touch: moved there, down, up, and WebKit's click, focus, link or form.
- (void)clickAt:(float)x y:(float)y then:(dispatch_block_t)then {
  clipboardView = ident;
  [self mouse:NSEventTypeMouseMoved x:x y:y];
  [self mouse:NSEventTypeLeftMouseDown x:x y:y];
  [self mouse:NSEventTypeLeftMouseUp x:x y:y];
  long long view = ident;
  dispatch_block_t after = ^{ [views[@(view)] afterPage:@"true" then:then]; };
  SEL all = NSSelectorFromString(@"_doAfterProcessingAllPendingMouseEvents:");
  if ([web respondsToSelector:all]) ((void (*)(id, SEL, dispatch_block_t))objc_msgSend)(web, all, after);
  else after();
}

- (void)key:(BOOL)down code:(int)code types:(NSString *)types modifiers:(int)modifiers repeat:(BOOL)repeat command:(NSString *)command {
  if (![WKWebView instancesRespondToSelector:NSSelectorFromString(@"_web_superInputContext")]) return;  // the Mac's input methods would have it
  [web _web_superInputContext];
  web->context->command = command;
  clipboardView = ident;
  keyUnhandled = NO;
  BOOL modifier = code >= 54 && code <= 62;  // kVK_RightCommand to kVK_RightControl
  NSEvent *e = [NSEvent keyEventWithType:modifier ? NSEventTypeFlagsChanged : down ? NSEventTypeKeyDown : NSEventTypeKeyUp location:NSZeroPoint modifierFlags:(NSEventModifierFlags)modifiers
                               timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil characters:types
                     charactersIgnoringModifiers:types isARepeat:repeat keyCode:(unsigned short)code];
  if (modifier) [web flagsChanged:e];
  else if (down) [web keyDown:e];
  else [web keyUp:e];
}

- (void)editCommand:(NSString *)name {
  SEL run = NSSelectorFromString(@"_executeEditCommand:argument:completion:");
  if ([web respondsToSelector:run]) ((void (*)(id, SEL, NSString *, NSString *, void (^)(BOOL)))objc_msgSend)(web, run, name, nil, ^(BOOL ok) {});
}

- (void)focus:(BOOL)on {
  if (focused == on) return;
  focused = on;
  [window makeFirstResponder:on ? web : nil];
  [self changed];
}

// One of WebKit's commands, with `clip` for a paste; what it copied is on its way to Java when it is done. The device's
// clipboard was read as the key was pressed (`asOf`, the copies there were): a cut before it may not have arrived there.
- (void)command:(NSString *)name clip:(NSString *)clip asOf:(uint64_t)asOf then:(dispatch_block_t)then {
  if (clip) setPageClipboard(asOf == copies ? clip : copied);
  clipboardView = ident;
  [self editCommand:name];
  [self afterPage:@"" then:^{
    collectCopied();
    if (clip) setPageClipboard(nil);
    then();
  }];
}

// Tab past the page's last element, or back past its first.
- (void)_webView:(WKWebView *)w takeFocus:(NSInteger)direction { emit(EV_TAKE_FOCUS, ident, direction == 0, 0, 0, nil); }

// ---------------------------------------------------------------- the picture

static const double FAST_POLL = 1.0 / 60;

// The page may look different: loaded, resized, a script ran in it, or its last picture differed from the one before.
- (void)changed {
  double now = nowSec();
  changedAt = now;
  if (destroyed || !shown) return;
  if (timerArmed && lookAt <= now + FAST_POLL) return;  // already due at least as soon; cancelling it would starve snapshots at >60 Hz
  timerArmed = NO;  // sooner than the look that was planned, which finds a newer turn and stops
  [self schedule];
}

static uint64_t turns;

// Nothing in WebKit's API says that a page painted, so it is looked at: 60 times a second for 0.6 s after a change, 4
// times a second for 5 s, then once a second.
- (void)schedule {
  if (destroyed || !shown || timerArmed) return;
  timerArmed = YES;
  double now = nowSec();
  double still = now - changedAt;
  double delay = still < 0.6 ? FAST_POLL : still < 5 ? 0.25 : 1;
  lookAt = now + delay;
  uint64_t turn = ++turns;
  lookTurn = turn;
  long long view = ident;
  onMainAfter(delay, ^{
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
  long long view = ident, input = inputDone;
  [web takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *image, NSError *error) {
    SimWebView *v = views[@(view)];
    if (!v) return;
    v->snapshotting = NO;
    CGImageRef cg = image ? [image CGImageForProposedRect:NULL context:nil hints:nil] : NULL;
    if (cg && w == v->widthPx && h == v->heightPx) [v picture:cg width:w height:h force:force input:input];
    else if (force) v->forceFrame = YES;
    [v schedule];
  }];
}

- (void)picture:(CGImageRef)image width:(int)w height:(int)h force:(BOOL)force input:(long long)input {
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
    if (ctx && input != inputShown) emit(EV_SAME, ident, input, 0, 0, nil);
    inputShown = input;
    return;
  }
  inputShown = input;
  BOOL differs = hash != lastHash;
  lastHash = hash;
  frameOut = YES;
  Ev *e = [Ev new];
  e->type = EV_FRAME;
  e->view = ident;
  e->n[0] = w;
  e->n[1] = h;
  e->n[2] = input;
  e->pixels = px;
  e->pixelBytes = n;
  push(e);
  uint64_t frame = ++frames;
  long long view = ident;
  onMainAfter(1, ^{
    SimWebView *v = views[@(view)];
    if (v && v->frames == frame) emit(EV_STILL, view, 0, 0, 0, nil);
  });
  if (!differs) return;
  changedAt = nowSec();
  [self measure];  // a script may have made the page longer
}

@end

// Files and content are for pages and frames that are one, and for a text of the app's: not for a frame of somebody else's in it, but as where the text sends
// that frame, nor for the page before or after it.
static BOOL textMayShow(long long view, WKFrameInfo *frame, NSURL *url) {
  SimWebView *v = views[@(view)];
  if (!v || !v->thereFiles) return NO;
  NSString *there = inFrame(frame, url);
  BOOL sent = [v->framesTo containsObject:there];
  [v->framesTo removeObject:there];
  return sent || frame.isMainFrame;
}

// WebKit sends a key the page had no use for to the app again (WebViewImpl::doneWithKeyEvent).
static void unhandledKey(NSEvent *e) {
  for (SimWebView *v in views.allValues) if (v->window == e.window) v->keyUnhandled = YES;
}

// ---------------------------------------------------------------- JNI

// False where there is no window server to draw for (an ssh session with nobody logged in): AppKit ends the process if
// asked to start there.
JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeInit(JNIEnv *env, jclass c, jstring jprefix, jstring jruleDir, jstring jkey, jstring jpageScript, jstring jwatchScript,
                                                                    jboolean testPages) {
  // App Transport Security would refuse a page all of http, and PageProxy's certificates: `java` has an Info.plist that does
  // not say otherwise. CFNetwork reads it once, when a process first uses it, so this is before anything else.
  CFMutableDictionaryRef info = (CFMutableDictionaryRef)CFBundleGetInfoDictionary(CFBundleGetMainBundle());
  if (info) CFDictionarySetValue(info, CFSTR("NSAppTransportSecurity"), (__bridge CFDictionaryRef)@{@"NSAllowsArbitraryLoads": @YES});
  CFDictionaryRef session = CGSessionCopyCurrentDictionary();
  if (!session) return JNI_FALSE;
  CFRelease(session);
  queueLock = [NSCondition new];
  queue = [NSMutableArray array];
  NSString *prefix = str(env, jprefix), *dir = str(env, jruleDir), *key = str(env, jkey), *page = str(env, jpageScript), *watch = str(env, jwatchScript);
  onMain(^{
    if (!NSApp) {
      // Headless: no Dock icon, never active.
      [NSApplication sharedApplication];
      [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    }
    noSharingServices();
    keepInputIn();
    filesAreTheApps();
    tasks = [NSMutableDictionary dictionary];
    pageKey = key;
    pageScript = page;
    watchScript = watch;
    if (testPages) {
      testSchemes = @[@"apksim-test", @"apksim-test-hang"];
      sayWhatSafeBrowsingIsAsked();
    }
    views = [NSMutableDictionary dictionary];
    calls = [NSMutableDictionary dictionary];
    callOwner = [NSMutableDictionary dictionary];
    waiting = [NSMutableArray array];
    bridgePrefix = prefix;
    defaultStore = [PageStore new];  // nothing of a page is left in the user's ~/Library
    rulesFolder = dir;
    closeNetwork();
  });
  return JNI_TRUE;
}

// ART delegates both schemes to the JVM. Keep the closed proxy and all the feature
// checks. No page can be created under these rules without both scheme handlers.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeArtTasks(JNIEnv *env, jclass c) {
  onMain(^{
    whenReady(^{
      if (whyNot) return;
      ready = NO;
      artTasks = YES;
      useRules(@"apksim-art-tasks", @[@"data", @"blob", @"about", @"file", @"apksim-file", @"content", @"http", @"https"], @"", ^{
        webOpen = !whyNot;
        pagesAreReady();
      });
    });
  });
}

static BOOL opening;
static dispatch_block_t openNow;

// The app has asked for the web: what is asked of pages from here on waits for nativeOpen.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeOpening(JNIEnv *env, jclass c) {
  onMain(^{
    whenReady(^{
      ready = NO;
      opening = YES;
      if (openNow) openNow();
    });
  });
}

// A store made while the network was closed must pass the same checks again before any page gets the open rules.
static void checkProfiles(NSEnumerator<PageStore *> *stores, dispatch_block_t done) {
  PageStore *store = stores.nextObject;
  if (!store || whyNot) { done(); return; }
  useProxy(store);
  if (whyNot) { done(); return; }
  namesAreKept(store->data, ^{ checkProfiles(stores, done); });
}

// The way to the web: PageProxy at this port, for whoever has the password, with certificates for `key`. `why`: there is none.
// The rules let the web through last, once all else is in place.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeOpen(JNIEnv *env, jclass c, jstring jwhy, jint port, jstring juser, jstring jpassword, jbyteArray jkey,
                                                               jint reach, jobjectArray janswered) {
  NSString *why = str(env, jwhy), *user = str(env, juser), *password = str(env, jpassword);
  NSArray *addresses = strings(env, janswered);
  NSMutableData *key = nil;
  if (jkey) {
    key = [[NSMutableData alloc] initWithLength:(*env)->GetArrayLength(env, jkey)];
    (*env)->GetByteArrayRegion(env, jkey, 0, (jsize)key.length, key.mutableBytes);
  }
  dispatch_block_t done = ^{
    if (whyNot) {
      fprintf(stderr, "[apksim] webview: pages have no network: %s\n", whyNot.UTF8String);
    } else {
      webOpen = YES;
      for (SimWebView *v in views.allValues) [v openWeb];
    }
    pagesAreReady();
  };
  dispatch_block_t open = ^{
    if (!whyNot) whyNot = why;
    BOOL can;
    webAddress(nil, &can);
    if (!whyNot && !can) whyNot = @"this macOS's WebKit does not say how it reads an address";
    if (@available(macOS 14.0, *)) {
      if (!whyNot) {
        proxyKey = key;
        noNetwork = reach != 0;  // Mac.WEB
        namesAlone = reach == 2;  // Mac.ASKED
        answered = digits(addresses);
        proxyPort = @(port).stringValue;
        proxyUser = user;
        proxyPassword = password;
        useProxy(defaultStore);
      }
    }
    if (whyNot) {
      done();
      return;
    }
    namesAreKept(defaultStore->data, ^{
      checkProfiles(profiles.objectEnumerator, ^{
        if (whyNot) done();
        else useRules(@"apksim-web", @[@"data", @"blob", @"about", @"file", @"apksim-file", @"content", @"http", @"https", @"ws", @"wss"], noNetwork ? closedAddresses() : @"", done);
      });
    });
  };
  onMain(^{
    openNow = open;
    if (opening) open();  // else pages still wait for closeNetwork, and nativeOpening's block with them
  });
}

static BOOL mayMark(void) {
  return [WKWebpagePreferences instancesRespondToSelector:NSSelectorFromString(@"_setActiveContentRuleListActionPatterns:")];
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeMarks(JNIEnv *env, jclass c) {
  return mayMark();
}

// Which view a request is of: a header the rules put on it. WebKit's own reading of the rules does it for a page's workers and frames too, not for
// a WebSocket and the question before a request to another site, and no such question comes of the header. Where nothing would take it away
// again it is not put: loopback and the addresses in `jown`, to which WebKit goes by itself, IPv6 ones, and https to a name with an underscore, which the proxy cannot read.
// One of the page itself says so. The page there is gets it as well as the next ones.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeMark(JNIEnv *env, jclass c, jlong ident, jstring jmark, jobjectArray jown) {
  NSString *mark = str(env, jmark);
  NSArray<NSString *> *own = strings(env, jown);
  onMain(^{
    whenReady(^{
      SimWebView *v = views[@(ident)];
      if (!v || v->mark || !v->web) return;
      if (!mayMark()) {
        static BOOL said;
        if (!said) fprintf(stderr, "[apksim] webview: this macOS's WebKit does not say which WebView a request is of: shouldInterceptRequest is not called for the web\n");
        said = YES;
        return;
      }
      v->mark = [@"apksim-mark-" stringByAppendingString:mark];
      NSString *put = @"{\"trigger\":{\"url-filter\":\"^https?:\"%@},\"action\":{\"type\":\"modify-headers\",\"priority\":%d,\"request-headers\":"
                      @"[{\"operation\":\"set\",\"header\":\"X-Apksim-View\",\"value\":\"%@.%d\"}]}}";  // PageReader.TAG
      NSMutableString *rules = [NSMutableString stringWithFormat:@"[%@,", [NSString stringWithFormat:put, @"", 1, mark, 0]];
      [rules appendFormat:put, @",\"resource-type\":[\"document\"],\"load-context\":[\"top-frame\"]", 2, mark, 1];
      for (NSString *host in @[@"localhost[.]?[:/]", @"127[.][0-9.]*[:/]", @"\\\\["])
        [rules appendFormat:@",{\"trigger\":{\"url-filter\":\"^https?://%@\"},\"action\":{\"type\":\"ignore-previous-rules\"}}", host];
      for (NSString *address in own)
        [rules appendFormat:@",{\"trigger\":{\"url-filter\":\"^https?://%@[:/]\"},\"action\":{\"type\":\"ignore-previous-rules\"}}", [address stringByReplacingOccurrencesOfString:@"." withString:@"[.]"]];
      [rules appendString:@",{\"trigger\":{\"url-filter\":\"^https://[^/:]*_[^/]*/\"},\"action\":{\"type\":\"ignore-previous-rules\"}}"];
      [rules appendString:@"]"];
      ready = NO;
      WKContentRuleListStore *store = [WKContentRuleListStore storeWithURL:[NSURL fileURLWithPath:rulesFolder isDirectory:YES]];
      [store compileContentRuleListForIdentifier:v->mark encodedContentRuleList:rules completionHandler:^(WKContentRuleList *list, NSError *error) {
        if (list) {
          [v->web.configuration.userContentController addContentRuleList:list];
          SEL update = NSSelectorFromString(@"_updateWebpagePreferences:");
          if ([v->web respondsToSelector:update]) {
            WKWebpagePreferences *now = [WKWebpagePreferences new];
            now.allowsContentJavaScript = v->javaScript;
            [v putMark:now];
            ((void (*)(id, SEL, id))objc_msgSend)(v->web, update, now);
          }
        }
        else fprintf(stderr, "[apksim] webview: requests do not say which WebView they are of: %s\n", error.localizedDescription.UTF8String);
        [store removeContentRuleListForIdentifier:v->mark completionHandler:^(NSError *e) {}];
        pagesAreReady();
      }];
    });
  });
}

// Queue ahead of the first cookie and page of a named profile. Never inherit WebKit's default proxy settings.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativePrepareProfile(JNIEnv *env, jclass c, jlong profile) {
  onMain(^{
    whenReady(^{
      if (whyNot || storeFor(profile)) return;
      if (!profiles) profiles = [NSMutableDictionary dictionary];
      PageStore *store = [PageStore new];
      store->profile = profile;
      profiles[@(profile)] = store;
      ready = NO;
      useProxy(store);
      if (whyNot) pagesAreReady();
      else namesAreKept(store->data, ^{ pagesAreReady(); });
    });
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeClearStorage(JNIEnv *env, jclass c, jlong profile) {
  onMain(^{
    PageStore *store = storeFor(profile);
    if (!store || !store->data) return;
    NSSet<NSString *> *types = [NSSet setWithObjects:
        WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage,
        WKWebsiteDataTypeIndexedDBDatabases, WKWebsiteDataTypeWebSQLDatabases,
        WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, nil];
    [store->data removeDataOfTypes:types modifiedSince:[NSDate distantPast] completionHandler:^{}];
  });
}

// Between two tests: nothing a page has left (cookies, cache, storage) is there for the next.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeReset(JNIEnv *env, jclass c) {
  onMain(^{
    whenReady(^{
      profiles = nil;
      if (whyNot) return;
      ready = NO;
      defaultStore = [PageStore new];
      useProxy(defaultStore);
      namesAreKept(defaultStore->data, ^{ pagesAreReady(); });
    });
  });
}

// CookieManager's cookies, which pages have too (ShadowSimCookieManager.Pages). Nothing of WebKit's says when a page has changed them
// (an observer of the store hears of one change and never again), so they are read when asked for: WebKit answers in the order it
// was asked, for loads too.
static void withCookies(jlong profile, void (^block)(PageStore *store, WKHTTPCookieStore *cookies)) {
  onMain(^{
    whenReady(^{
      PageStore *store = storeFor(profile);
      if (store) block(store, store->data.httpCookieStore);
    });
  });
}

// WebKit's network process, or 0 where it does not say (private).
static pid_t networkProcess(WKWebsiteDataStore *dataStore) {
  SEL ask = NSSelectorFromString(@"_networkProcessIdentifier");
  return [dataStore respondsToSelector:ask] ? ((pid_t (*)(id, SEL))objc_msgSend)(dataStore, ask) : 0;
}

static NSHTTPCookie *cookie(NSString *name, NSString *value, NSString *domain, NSString *path, BOOL secure, BOOL httpOnly, NSString *sameSite, double expires) {
  NSMutableDictionary *p = [@{NSHTTPCookieName: name, NSHTTPCookieValue: value, NSHTTPCookieDomain: domain, NSHTTPCookiePath: path} mutableCopy];
  if (secure) p[NSHTTPCookieSecure] = @"TRUE";
  if (httpOnly) p[@"HttpOnly"] = @"TRUE";
  if (sameSite.length) p[NSHTTPCookieSameSitePolicy] = sameSite;  // "lax" and "strict" are Foundation's own words
  if (expires) p[NSHTTPCookieExpires] = [NSDate dateWithTimeIntervalSince1970:expires];
  return name.length ? [NSHTTPCookie cookieWithProperties:p] : nil;
}

// `gone`: it goes instead, for which WebKit wants all of it, HttpOnly too.
JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeCookie(JNIEnv *env, jclass c, jboolean gone, jstring jname, jstring jvalue, jstring jdomain, jstring jpath,
                                                                     jboolean secure, jboolean httpOnly, jstring jsameSite, jdouble expires, jlong profile) {
  @autoreleasepool {
    NSHTTPCookie *made = cookie(str(env, jname), str(env, jvalue), str(env, jdomain), str(env, jpath), secure, httpOnly, str(env, jsameSite), expires);
    if (!made) return JNI_FALSE;
    withCookies(profile, ^(PageStore *store, WKHTTPCookieStore *cookies) {
      if (gone) [cookies deleteCookie:made completionHandler:nil];
      else [cookies setCookie:made completionHandler:nil];
    });
    return JNI_TRUE;
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeAcceptCookies(JNIEnv *env, jclass c, jboolean accept, jlong profile) {
  withCookies(profile, ^(PageStore *store, WKHTTPCookieStore *cookies) {
    if (!accept) {
      store->filled = NO;
      store->fills++;
    }
    if (@available(macOS 14.0, *)) [cookies setCookiePolicy:accept ? WKCookiePolicyAllow : WKCookiePolicyDisallow completionHandler:^{}];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeCookiesFilled(JNIEnv *env, jclass c, jlong profile) {
  withCookies(profile, ^(PageStore *store, WKHTTPCookieStore *cookies) {
    store->filled = NO;
    int fill = ++store->fills;
    [cookies getAllCookies:^(NSArray<NSHTTPCookie *> *all) {
      if (fill != store->fills) return;
      store->filledIn = networkProcess(store->data);
      store->filled = YES;
    }];
  });
}

JNIEXPORT jobjectArray JNICALL Java_dev_apksim_webview_Mac_nativeCookies(JNIEnv *env, jclass c, jint ms, jlong profile) {
  @autoreleasepool {
    dispatch_semaphore_t answered = dispatch_semaphore_create(0);
    __block NSMutableArray<NSString *> *fields;
    onMain(^{
      // A different view may be compiling rules or preparing its store. Wait in order with writes and loads.
      // Reset reuses id zero, so check the actual store both when starting the read and when WebKit answers.
      PageStore *store = storeFor(profile);
      whenReady(^{
        if (!store || store != storeFor(profile) || !store->filled) {
          dispatch_semaphore_signal(answered);
          return;
        }
        int fill = store->fills;
        [store->data.httpCookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *all) {
          if (store != storeFor(profile) || fill != store->fills) {
            dispatch_semaphore_signal(answered);
            return;
          }
          fields = [NSMutableArray array];
          if (networkProcess(store->data) != store->filledIn) {  // another one answers, or none: that there are no cookies is not the pages' doing
            [fields addObject:@"lost"];
          }
          for (NSHTTPCookie *k in all) {
            NSString *site = [k.sameSitePolicy isEqual:NSHTTPCookieSameSiteLax] ? @"lax" : [k.sameSitePolicy isEqual:NSHTTPCookieSameSiteStrict] ? @"strict" : @"";
            [fields addObjectsFromArray:@[k.name, k.value, k.domain, k.path, k.secure ? @"1" : @"", k.HTTPOnly ? @"1" : @"", site,
                                          k.expiresDate ? [NSString stringWithFormat:@"%lld", (long long)floor(k.expiresDate.timeIntervalSince1970 * 1000)] : @""]];
          }
          dispatch_semaphore_signal(answered);
        }];
      });
    });
    if (dispatch_semaphore_wait(answered, dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC))) {
      static dispatch_once_t once;
      dispatch_once(&once, ^{ fprintf(stderr, "[apksim] webview: WebKit did not say within %d ms which cookies there are: CookieManager answers with those it saw last\n", ms); });
      return NULL;
    }
    if (!fields) return NULL;
    jobjectArray out = (*env)->NewObjectArray(env, (jsize)fields.count, (*env)->FindClass(env, "java/lang/String"), NULL);
    for (jsize i = 0; out && i < (jsize)fields.count; i++) {
      NSString *f = fields[i];
      jsize n = (jsize)f.length;
      jchar *chars = malloc((n + 1) * sizeof(jchar));
      [f getCharacters:chars range:NSMakeRange(0, n)];
      jstring s = (*env)->NewString(env, chars, n);
      free(chars);
      (*env)->SetObjectArrayElement(env, out, i, s);
      (*env)->DeleteLocalRef(env, s);
    }
    return out;
  }
}

// Whether a page takes no certificate for this host but its own: WebKit knows it for one of https only.
JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeOnlyItsOwn(JNIEnv *env, jclass c, jstring jhost) {
  static Boolean (*known)(CFURLRef, void *);
  static dispatch_once_t once;
  dispatch_once(&once, ^{ known = dlsym(RTLD_DEFAULT, "_CFNetworkIsKnownHSTSHostWithSession"); });
  NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/", str(env, jhost)]];
  return known && url && known((__bridge CFURLRef)url, NULL);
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
                                                                 jstring juserAgent, jboolean dark, jobjectArray jhandled, jlong before, jlong profile) {
  NSString *userAgent = str(env, juserAgent);
  NSArray<NSString *> *handled = strings(env, jhandled);
  onMain(^{
    whenReady(^{
      SimWebView *v = [SimWebView new];
      v->ident = ident;
      v->widthPx = w;
      v->heightPx = h;
      v->openWidth = openWidth;
      v->openHeight = openHeight;
      v->density = density;
      v->handled = handled;
      NSString *why = [v create:storeFor(profile)];
      if (why) {
        emit(EV_CRASHED, ident, 1, 0, 0, @[why]);
        return;
      }
      [v applyAgent:userAgent dark:dark];
      views[@(ident)] = v;
      SimWebView *was = views[@(before)];
      if (!was) return;
      v->forms = was->forms;  // whose numbers Java still has; it is destroyed next
      v->formOrder = was->formOrder;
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
// scripts. Without a base the data is an address, else a document at that one; no data: the page there again. `token`: for EV_PLACE.
// `item`: goes to that one of WebKit's list, if it is there still. `form`: what the page posted there is sent (Java's decision on it). `anew`: to the app the page there has gone, so nothing is a move in it.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeLoad(JNIEnv *env, jclass c, jlong ident, jlong token, jbyteArray jdata, jstring jmime, jstring jbase,
                                                               jstring juserAgent, jstring jscript, jboolean javaScript, jboolean dark, jlong form, jlong item, jboolean anew, jobjectArray jheaders, jstring jencoding, jboolean files) {
  NSMutableData *data = jdata ? [[NSMutableData alloc] initWithLength:(*env)->GetArrayLength(env, jdata)] : nil;
  if (data) (*env)->GetByteArrayRegion(env, jdata, 0, (jsize)data.length, data.mutableBytes);
  NSString *mime = str(env, jmime), *base = str(env, jbase), *userAgent = str(env, juserAgent), *script = str(env, jscript);
  NSArray<NSString *> *headers = strings(env, jheaders);
  NSString *encoding = str(env, jencoding);
  void (^load)(SimWebView *) = ^(SimWebView *v) {
    v->javaScript = javaScript;
    [v applyAgent:userAgent dark:dark];
    [v applyEncoding:encoding];
    v->withHeaders = data ? nil : v->thereWith;
    v->again = nil;
    NSURLRequest *posted = data && form ? v->forms[@(form)] : nil;
    BOOL web = data.length > 4 && !base && strncasecmp(data.bytes, "http", 4) == 0;
    WKBackForwardListItem *to = [v itemOf:item];
    // From a text WebKit would take a place in the page before it for a move in that, and leave the text there.
    if (v->thereFromText && to != v->web.backForwardList.currentItem) to = nil;
    v->toItem = to != nil;
    NSURL *url = to ? to.URL : !data ? v.there : posted ? posted.URL : base ? [NSURL URLWithString:base]
        : web ? webAddress([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding], NULL)
        : CFBridgingRelease(CFURLCreateAbsoluteURLWithBytes(NULL, data.bytes, (CFIndex)data.length, kCFStringEncodingUTF8, NULL, true));
    if (base && !url) url = [NSURL URLWithString:@"about:blank"];
    v->address = urlString(url);
    v->loadToken = token;
    v->fromText = base != nil;
    v->files = files;
    // An address that differs from the page's behind the '#' only is a move in that page to WebKit, a text's base URL too,
    // which was then not loaded. Where either is a text it is a new page: loaded without its #place, which a script adds.
    v->place = nil;
    v->unsaid = nil;
    if (!to && [v->address containsString:@"#"] && (base || v->thereFromText || anew) && [withoutFragment(url) isEqualToString:withoutFragment(v.there)]) {
      NSMutableString *add = [NSMutableString stringWithString:@"try{history.replaceState(null,'',"];
      appendJson(add, [v->address substringFromIndex:[v->address rangeOfString:@"#"].location]);
      [add appendString:@")}catch(e){}"];
      v->place = [[WKUserScript alloc] initWithSource:add injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES];
      NSData *rest = [withoutFragment(url) dataUsingEncoding:NSUTF8StringEncoding];
      url = CFBridgingRelease(CFURLCreateAbsoluteURLWithBytes(NULL, rest.bytes, (CFIndex)rest.length, kCFStringEncodingUTF8, NULL, true));
    }
    WKUserContentController *ucc = v->web.configuration.userContentController;
    [ucc removeAllUserScripts];
    if (v->place) [ucc addUserScript:v->place];
    [ucc addUserScript:[[WKUserScript alloc] initWithSource:pageScript injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
    [ucc addUserScript:[[WKUserScript alloc] initWithSource:watchScript injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO
                                             inContentWorld:WKContentWorld.defaultClientWorld]];
    if (script) [ucc addUserScript:[[WKUserScript alloc] initWithSource:script injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO]];
    WKNavigation *navigation = nil;
    if (data && !base && barred(url)) [v failed:barredError(url) of:0 at:nil before:YES];  // told to load it, WebKit connects before it asks
    else if (to) navigation = [v->web goToBackForwardListItem:to];
    else if (!data) navigation = [v->web reload];
    else if (base) navigation = [v->web loadData:data MIMEType:mime characterEncodingName:@"utf-8" baseURL:url];
    else if (url && (posted || !form)) {
      NSMutableURLRequest *request = [posted ?: [NSURLRequest requestWithURL:url] mutableCopy];
      for (NSUInteger i = 0; web && i + 1 < headers.count; i += 2) [request setValue:headers[i + 1] forHTTPHeaderField:headers[i]];
      if (web && headers.count) v->withHeaders = url;
      navigation = [v->web loadRequest:request];
    }
    else [v failed:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadURL userInfo:nil] of:0
                               at:data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil before:YES];
    [v begins:navigation at:url];
    [v changed];
  };
  with(ident, ^(SimWebView *v) {
    __weak SimWebView *w = v;  // v keeps the block
    [v load:^{
      SimWebView *v = w;
      if (!v) return;
      v->appLoad = load;
      v->drops = 0;
      load(v);
    }];
  });
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeTaskResponse(JNIEnv *env, jclass c, jlong key, jstring jtype, jlong length, jstring jpart) {
 @autoreleasepool {  // Java's threads have none of their own
  NSString *type = str(env, jtype), *part = str(env, jpart);
  toTask(key, ^(PageTask *t) {
    NSURLResponse *r = part ? [[NSHTTPURLResponse alloc] initWithURL:t->url statusCode:206 HTTPVersion:@"HTTP/1.1"
                                                        headerFields:@{@"Content-Type": type, @"Content-Length": @(length).stringValue, @"Content-Range": part, @"Accept-Ranges": @"bytes", @"Cache-Control": t->once ? @"no-store" : @"no-cache"}]
                    : t->once ? [[NSHTTPURLResponse alloc] initWithURL:t->url statusCode:200 HTTPVersion:@"HTTP/1.1"
                                                        headerFields:@{@"Content-Type": type, @"Content-Length": @(length).stringValue, @"Cache-Control": @"no-store"}]
                            : [[NSURLResponse alloc] initWithURL:t->url MIMEType:type expectedContentLength:(NSInteger)length textEncodingName:nil];
    [t->task didReceiveResponse:r];
  }, nil);
  return taskOf(key) != nil;
 }
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeTaskAnswer(JNIEnv *env, jclass c, jlong key, jint status, jobjectArray jheaders) {
 @autoreleasepool {
  NSArray<NSString *> *list = strings(env, jheaders);
  NSMutableDictionary *headers = [NSMutableDictionary dictionary];
  for (NSUInteger i = 0; i + 1 < list.count; i += 2) headers[list[i]] = list[i + 1];
  toTask(key, ^(PageTask *t) {
    if (t->once) {
      for (NSString *name in headers.allKeys) if ([name caseInsensitiveCompare:@"Cache-Control"] == NSOrderedSame) [headers removeObjectForKey:name];
      headers[@"Cache-Control"] = @"no-store";
    }
    NSHTTPURLResponse *r = [[NSHTTPURLResponse alloc] initWithURL:t->url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
    if (t->request && !t->page) heard(t->view, r, t->request.HTTPMethod);  // _WKResourceLoadDelegate does not say it of these
    [t->task didReceiveResponse:r];
  }, nil);
  return taskOf(key) != nil;
 }
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_webview_Mac_nativeTaskData(JNIEnv *env, jclass c, jlong key, jbyteArray jdata, jint length) {
 @autoreleasepool {
  PageTask *t = taskOf(key);
  if (!t) return JNI_FALSE;
  NSMutableData *data = [[NSMutableData alloc] initWithLength:(NSUInteger)length];
  (*env)->GetByteArrayRegion(env, jdata, 0, length, data.mutableBytes);
  dispatch_semaphore_t room = t->room;
  dispatch_semaphore_wait(room, DISPATCH_TIME_FOREVER);  // each block of `toTask` makes some, wanted or not
  toTask(key, ^(PageTask *t) { [t->task didReceiveData:data]; }, room);
  return JNI_TRUE;
 }
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeTaskEnd(JNIEnv *env, jclass c, jlong key, jint failed) {
 @autoreleasepool {
  toTask(key, ^(PageTask *t) {
    endTask(key);
    if (!failed) {
      [t->task didFinish];
      return;
    }
    NSString *domain = failed < 0 ? NSURLErrorDomain : @"apksim.file";  // PageFiles.DOMAIN
    if (!t->page) emit(EV_FAILED_PART, t->view, failed, 0, 0, @[urlString(t->url), t->request.HTTPMethod ?: @"GET", domain]);
    [t->task didFailWithError:[NSError errorWithDomain:domain code:failed userInfo:@{NSURLErrorFailingURLErrorKey: t->url}]];
  }, nil);
 }
}

// What a page sends with a request, or null: there is none.
JNIEXPORT jbyteArray JNICALL Java_dev_apksim_webview_Mac_nativeTaskBody(JNIEnv *env, jclass c, jlong key) {
 @autoreleasepool {
  PageTask *t = taskOf(key);
  NSURLRequest *r = t ? t->request : nil;
  NSData *body = r.HTTPBody ?: (t ? t->body : nil);
  if (!body && r.HTTPBodyStream) {
    NSMutableData *all = [NSMutableData data];
    NSInputStream *in = r.HTTPBodyStream;
    uint8_t piece[65536];
    [in open];
    for (NSInteger n; (n = [in read:piece maxLength:sizeof piece]) > 0;) [all appendBytes:piece length:(NSUInteger)n];
    [in close];
    body = all;
  }
  if (t) t->body = body;
  jbyteArray out = body ? (*env)->NewByteArray(env, (jsize)body.length) : NULL;
  if (out) (*env)->SetByteArrayRegion(env, out, 0, (jsize)body.length, body.bytes);
  return out;
 }
}

// The server leads it to `to`. As a browser: a form's answer is then got, not posted again, and another site hears nothing that was for the first.
// WebKit asks about the page's own way there as about any (decidePolicyForNavigationAction:), and EV_WEB_TASK follows once it may go.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeTaskRedirect(JNIEnv *env, jclass c, jlong key, jint status, jobjectArray jheaders, jstring jto) {
 @autoreleasepool {
  NSArray<NSString *> *list = strings(env, jheaders);
  NSString *address = str(env, jto);
  NSMutableDictionary *headers = [NSMutableDictionary dictionary];
  for (NSUInteger i = 0; i + 1 < list.count; i += 2) headers[list[i]] = list[i + 1];
  toTask(key, ^(PageTask *t) {
    void (^fail)(NSInteger) = ^(NSInteger code) {
      endTask(key);
      if (!t->page) emit(EV_FAILED_PART, t->view, code, 0, 0, @[urlString(t->url), t->request.HTTPMethod ?: @"GET", NSURLErrorDomain]);
      [t->task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:code userInfo:@{NSURLErrorFailingURLErrorKey: t->url}]];
    };
    SEL go = NSSelectorFromString(@"_willPerformRedirection:newRequest:completionHandler:");
    NSString *target = address;
    if (![target containsString:@"#"] && t->url.fragment != nil)
      target = [target stringByAppendingString:[t->url.absoluteString substringFromIndex:[t->url.absoluteString rangeOfString:@"#"].location]];
    // PageFetch resolved web addresses already. NSURL would escape | and braces in the query before WebKit sees them.
    NSURL *to;
    if ([target hasPrefix:@"http://"] || [target hasPrefix:@"https://"]) to = webAddress(target, NULL);
    else {
      to = [NSURL URLWithString:target relativeToURL:t->url].absoluteURL;
      if (!to || ofTheWeb(to)) to = webAddress(to.absoluteString ?: target, NULL);
    }
    if (++t->led > 20 || !to || ![t->task respondsToSelector:go]) {
      if (to && t->led <= 20) fprintf(stderr, "[apksim] webview: this macOS's WebKit does not let a request to %s be led elsewhere\n", urlString(t->url).UTF8String);
      fail(t->led > 20 ? NSURLErrorHTTPTooManyRedirects : NSURLErrorBadURL);
      return;
    }
    NSMutableURLRequest *next = [t->request mutableCopy];
    NSString *method = t->request.HTTPMethod ?: @"GET";
    next.URL = to;
    if (t->page) next.mainDocumentURL = to;
    if ((status == 303 && ![@[@"GET", @"HEAD"] containsObject:method]) || ((status == 301 || status == 302) && [method isEqualToString:@"POST"])) {
      next.HTTPMethod = @"GET";
      next.HTTPBody = t->body = nil;
      for (NSString *name in next.allHTTPHeaderFields.allKeys) if ([name.lowercaseString hasPrefix:@"content-"]) [next setValue:nil forHTTPHeaderField:name];
    }
    if (!sameOrigin(t->url, to)) {
      for (NSString *name in @[@"Authorization", @"Proxy-Authorization", @"Cookie"]) [next setValue:nil forHTTPHeaderField:name];
      NSURL *from = [NSURL URLWithString:[next valueForHTTPHeaderField:@"Referer"] ?: @""];
      BOOL less = [from.scheme.lowercaseString isEqualToString:@"https"] && ![to.scheme.lowercaseString isEqualToString:@"https"];
      if (from) [next setValue:less || !from.host ? nil : [NSURL URLWithString:@"/" relativeToURL:from].absoluteString forHTTPHeaderField:@"Referer"];
    }
    NSHTTPURLResponse *from = [[NSHTTPURLResponse alloc] initWithURL:t->url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
    ((void (*)(id, SEL, id, id, void (^)(NSURLRequest *)))objc_msgSend)(t->task, go, from, next, ^(NSURLRequest *r) {
      toTask(key, ^(PageTask *t) {
        if (!r) return;  // WebKit ends it
        if (!ofTheWeb(r.URL)) {
          fail(NSURLErrorUnsupportedURL);
          return;
        }
        t->request = r;
        t->url = r.URL;
        emit(EV_WEB_TASK, t->view, key, t->page, 1, asks(r));
      }, nil);
    });
  }, nil);
 }
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativePost(JNIEnv *env, jclass c, jlong ident, jlong form, jbyteArray jurl, jbyteArray jbody) {
  NSMutableData *url = [[NSMutableData alloc] initWithLength:(*env)->GetArrayLength(env, jurl)], *body = [[NSMutableData alloc] initWithLength:(*env)->GetArrayLength(env, jbody)];
  (*env)->GetByteArrayRegion(env, jurl, 0, (jsize)url.length, url.mutableBytes);
  (*env)->GetByteArrayRegion(env, jbody, 0, (jsize)body.length, body.mutableBytes);
  with(ident, ^(SimWebView *v) {
    NSURL *to = webAddress([[NSString alloc] initWithData:url encoding:NSUTF8StringEncoding], NULL);
    if (!to) return;  // nativeLoad finds nothing by the number: an error
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:to];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [v posts:request by:form];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeClearHistory(JNIEnv *env, jclass c, jlong ident) {
  with(ident, ^(SimWebView *v) {
    SEL clear = NSSelectorFromString(@"_clear");  // private; without it the page's own history.back() finds what was there
    if ([v->web.backForwardList respondsToSelector:clear]) ((void (*)(id, SEL))objc_msgSend)(v->web.backForwardList, clear);
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeStop(JNIEnv *env, jclass c, jlong ident, jlong token, jboolean say) {
  with(ident, ^(SimWebView *v) { [v stop:token say:say]; });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeDecide(JNIEnv *env, jclass c, jlong ident, jlong decision, jboolean allow) {
  with(ident, ^(SimWebView *v) { [v decide:decision allow:allow]; });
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

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeEvaluate(JNIEnv *env, jclass c, jlong ident, jstring jscript, jlong callback, jboolean watch) {
  NSString *script = str(env, jscript);
  with(ident, ^(SimWebView *v) {
    evaluate(v->web, script, watch ? WKContentWorld.defaultClientWorld : WKContentWorld.pageWorld, ^(id result, NSError *error) {
      if (!watch) [views[@(ident)] changed];
      if (!callback) return;
      NSMutableString *json = [NSMutableString string];
      appendJson(json, error ? nil : result);
      emit(EV_EVAL, ident, callback, 0, 0, @[json]);
    });
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeEvaluateFrame(JNIEnv *env, jclass c, jlong ident, jlong frameToken,
                                                                        jstring jexpectedOrigin, jstring jscript) {
  NSString *expectedOrigin = str(env, jexpectedOrigin);
  NSString *script = str(env, jscript);
  with(ident, ^(SimWebView *v) {
    WKFrameInfo *frame = nil;
    if (frameToken != 0) {
      frame = v->bridgeFrames[@(frameToken)];
      if (!frame) return;
    }
    if (expectedOrigin.length && ![expectedOrigin isEqualToString:@"*"]) {
      NSString *actual = frame ? frameOrigin(frame) : urlOrigin(v->web.URL);
      if (![actual.lowercaseString isEqualToString:expectedOrigin.lowercaseString]) return;
    }
    [v->web evaluateJavaScript:script inFrame:frame inContentWorld:WKContentWorld.pageWorld completionHandler:^(id result, NSError *error) {
      [views[@(ident)] changed];
    }];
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

// ---------------------------------------------------------------- input

static NSString *answerOf(id result) { return [result isKindOfClass:[NSString class]] ? result : @""; }

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeCall(JNIEnv *env, jclass c, jlong ident, jlong token, jstring jscript, jboolean watch, jboolean touch) {
  NSString *script = str(env, jscript);
  with(ident, ^(SimWebView *v) {
    [v input:token do:^(SimWebView *v, Answer done) {
      WKContentWorld *world = watch ? WKContentWorld.defaultClientWorld : WKContentWorld.pageWorld;
      // A click in the accessibility tree is a gesture of its own, independent of the last swipe.
      if (!touch || watch) {
        if (touch) clipboardView = ident;
        evaluateAs(touch, v->web, script, world, ^(id result, NSError *error) { done(answerOf(result)); });
        return;
      }
      // A swipe's end is no touch to the page once the page scrolls by it, which Java may not have heard yet.
      evaluate(v->web, [NSString stringWithFormat:@"window.%@?%@.own():''", pageKey, pageKey], world, ^(id own, NSError *error) {
        SimWebView *v = views[@(ident)];
        if (!v) return;
        BOOL touched = [answerOf(own) isEqualToString:@"true"];
        if (touched) clipboardView = ident;
        evaluateAs(touched, v->web, script, world, ^(id result, NSError *error) { done(answerOf(result)); });
      });
    }];
  });
}

// The finger is up, and that much is a touch to the page: its touchend may write the clipboard or play a sound, as Chromium lets it.
JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeTap(JNIEnv *env, jclass c, jlong ident, jlong token, jstring jscript, jfloat x, jfloat y) {
  NSString *script = str(env, jscript);
  with(ident, ^(SimWebView *v) {
    [v input:token do:^(SimWebView *v, Answer done) {
      clipboardView = ident;
      evaluateAs(YES, v->web, script, WKContentWorld.pageWorld, ^(id result, NSError *error) {
        SimWebView *v = views[@(ident)];
        NSString *answer = answerOf(result);
        // No answer: a page without the script (the one WebKit begins with), which gets its click all the same.
        if (!v || (answer.length && ![answer containsString:@"\"click\":true"])) done(answer);
        else [v clickAt:x y:y then:^{ done(answer); }];
      });
    }];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeText(JNIEnv *env, jclass c, jlong ident, jlong token, jint what, jstring jtext, jint start, jint length) {
  NSString *text = str(env, jtext);
  with(ident, ^(SimWebView *v) {
    [v input:token do:^(SimWebView *v, Answer done) {
      NSString *around = [NSString stringWithFormat:@"window.%@&&%@.composing('%%@');0", pageKey, pageKey];
      id<NSTextInputClient> client = (id<NSTextInputClient>)v->web;
      NSRange at = start < 0 || what != 1 ? NSMakeRange(NSNotFound, 0) : NSMakeRange((NSUInteger)start, (NSUInteger)length);
      if (what != 2) evaluate(v->web, [NSString stringWithFormat:around, @"keydown"], WKContentWorld.pageWorld, ^(id r, NSError *error) {});
      if (what == 0) [client insertText:text replacementRange:at];
      else if (what == 1) [client setMarkedText:text selectedRange:NSMakeRange(text.length, 0) replacementRange:at];
      else [client unmarkText];
      if (what != 2) evaluate(v->web, [NSString stringWithFormat:around, @"keyup"], WKContentWorld.pageWorld, ^(id r, NSError *error) {});
      [v afterPage:@"false,true" then:^{ done(nil); }];
    }];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeCommand(JNIEnv *env, jclass c, jlong ident, jlong token, jstring jname, jstring jclip) {
  NSString *name = str(env, jname), *clip = str(env, jclip);
  with(ident, ^(SimWebView *v) {
    uint64_t asOf = copies;
    [v input:token do:^(SimWebView *v, Answer done) { [v command:name clip:clip asOf:asOf then:^{ done(nil); }]; }];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeKey(JNIEnv *env, jclass c, jlong ident, jlong token, jboolean down, jint code, jstring jtypes, jint modifiers,
                                                              jboolean repeat, jstring jcommand, jstring jclip) {
  NSString *types = str(env, jtypes), *command = str(env, jcommand), *clip = str(env, jclip);
  with(ident, ^(SimWebView *v) {
    uint64_t asOf = copies;
    [v input:token do:^(SimWebView *v, Answer done) {
      [v key:down code:code types:types modifiers:modifiers repeat:repeat command:command];
      [v afterPage:@"" then:^{
        SimWebView *v = views[@(ident)];
        BOOL left = v && v->keyUnhandled;
        if (left && down && command.length > 1 && [command hasPrefix:@"!"]) {
          [v command:[command substringFromIndex:1] clip:clip asOf:asOf then:^{ done(nil); }];
        } else done(left ? @"unhandled" : nil);
      }];
    }];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_webview_Mac_nativeFocus(JNIEnv *env, jclass c, jlong ident, jboolean on) {
  with(ident, ^(SimWebView *v) { [v focus:on]; });
}
