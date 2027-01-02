// Web views with and without the engine of the plugin `web`. Everything loads from the site in server.py, from the bundle, or from this file.
#import <UIKit/UIKit.h>
#import <UIKit/UIWebView.h>
#import <WebKit/WebKit.h>
#import <AuthenticationServices/AuthenticationServices.h>
#import <SafariServices/SafariServices.h>

static int checks, failed;
#define CHECK(...) ((void)(checks++, (__VA_ARGS__) || (failed++, printf("FAIL %s line %d: %s\n", __func__, __LINE__, #__VA_ARGS__), fflush(stdout), 0)))
#define SAME(a, b) do { id _a = (a), _b = (b); checks++; if (_a != _b && ![_a isEqual:_b]) { failed++; printf("FAIL %s line %d: %s is %s, not %s\n", __func__, __LINE__, #a, [_a description].UTF8String, [_b description].UTF8String); fflush(stdout); } } while (0)
static BOOL until_true(BOOL (^good)(void), double seconds) {
  NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (!good() && limit.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  return good();
}
static NSString *env(NSString *name) { return NSProcessInfo.processInfo.environment[name]; }
static NSURL *at(NSString *server, NSString *path) { return [NSURL URLWithString:[env([@"CHECKWEB_" stringByAppendingString:server]) stringByAppendingString:path]]; }

// A view with everything that it tells, as texts in their order.
@interface Web : NSObject <WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply, WKURLSchemeHandler, WKHTTPCookieStoreObserver>
@property (nonatomic) WKWebView *view;
@property (nonatomic) NSMutableArray<NSString *> *told, *seen;
@property (nonatomic) NSError *error;
@property (nonatomic, copy) WKNavigationActionPolicy (^may)(WKNavigationAction *);
@property (nonatomic, copy) void (^message)(WKScriptMessage *);
@property (nonatomic, copy) void (^task)(id<WKURLSchemeTask>);
@property (nonatomic) NSMutableArray *navigations, *frames;
@property (nonatomic) WKNavigationResponse *response;
@property (nonatomic) NSURLSessionAuthChallengeDisposition trust;  // what is said to a server's certificate; default: the default
@property (nonatomic) NSURLCredential *password;
@property (nonatomic) int challenges, changes, ended;
@property (nonatomic) NSString *answer;
@property (nonatomic) Web *opened;
@property (nonatomic) BOOL opens;
@end
@implementation Web
- (instancetype)initWith:(void (^)(WKWebViewConfiguration *))change configuration:(WKWebViewConfiguration *)c in:(UIView *)parent {
  if ((self = [super init])) {
    _told = [NSMutableArray array]; _seen = [NSMutableArray array]; _navigations = [NSMutableArray array]; _frames = [NSMutableArray array];
    _trust = NSURLSessionAuthChallengePerformDefaultHandling;
    if (change) change(c);
    _view = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 300, 400) configuration:c];
    _view.navigationDelegate = self;
    _view.UIDelegate = self;
    for (NSString *key in @[@"title", @"URL", @"loading", @"estimatedProgress", @"canGoBack"]) [_view addObserver:self forKeyPath:key options:NSKeyValueObservingOptionNew context:NULL];
    [parent addSubview:_view];
  }
  return self;
}
- (void)dealloc { for (NSString *key in @[@"title", @"URL", @"loading", @"estimatedProgress", @"canGoBack"]) [_view removeObserver:self forKeyPath:key]; }
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)o change:(NSDictionary *)change context:(void *)context {
  [_seen addObject:[NSString stringWithFormat:@"%@ %@", key, change[NSKeyValueChangeNewKey]]];
}
- (BOOL)waitFor:(NSString *)what { return until_true(^{ return [self->_told containsObject:what]; }, 30); }
- (WKNavigation *)load:(NSURL *)url {
  [_told removeAllObjects]; [_seen removeAllObjects]; [_navigations removeAllObjects];
  _error = nil;
  WKNavigation *n = [_view loadRequest:[NSURLRequest requestWithURL:url]];
  until_true(^{ return (BOOL)([self->_told containsObject:@"finish"] || self->_error); }, 30);
  return n;
}
- (void)html:(NSString *)html {
  [_told removeAllObjects];
  [_view loadHTMLString:html baseURL:nil];
  CHECK([self waitFor:@"finish"]);
}
- (id)run:(NSString *)script { return [self run:script frame:nil world:WKContentWorld.pageWorld]; }
- (id)run:(NSString *)script frame:(WKFrameInfo *)frame world:(WKContentWorld *)world {
  __block id got = nil;
  __block BOOL done = NO;
  [_view evaluateJavaScript:script inFrame:frame inContentWorld:world completionHandler:^(id value, NSError *error) { got = error ?: value; done = YES; }];
  CHECK(!done);
  CHECK(until_true(^{ return done; }, 30));
  return got;
}
- (id)call:(NSString *)body with:(NSDictionary *)arguments {
  __block id got = nil;
  __block BOOL done = NO;
  [_view callAsyncJavaScript:body arguments:arguments inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id value, NSError *error) { got = error ?: value; done = YES; }];
  CHECK(until_true(^{ return done; }, 30));
  return got;
}
- (NSString *)order { return [_told componentsJoinedByString:@" "]; }
// WKNavigationDelegate
- (void)webView:(WKWebView *)v decidePolicyForNavigationAction:(WKNavigationAction *)a decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
  [_told addObject:a.targetFrame ? @"action" : @"window"];
  decide(_may ? _may(a) : WKNavigationActionPolicyAllow);
}
- (void)webView:(WKWebView *)v decidePolicyForNavigationResponse:(WKNavigationResponse *)r decisionHandler:(void (^)(WKNavigationResponsePolicy))decide {
  [_told addObject:@"response"];
  _response = r;
  decide(r.canShowMIMEType ? WKNavigationResponsePolicyAllow : WKNavigationResponsePolicyCancel);
}
- (void)webView:(WKWebView *)v didStartProvisionalNavigation:(WKNavigation *)n { [_told addObject:@"start"]; [_navigations addObject:n]; }
- (void)webView:(WKWebView *)v didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)n { [_told addObject:@"redirect"]; }
- (void)webView:(WKWebView *)v didCommitNavigation:(WKNavigation *)n { [_told addObject:@"commit"]; [_navigations addObject:n]; }
- (void)webView:(WKWebView *)v didFinishNavigation:(WKNavigation *)n { [_told addObjectsFromArray:@[@"finish", [@"title " stringByAppendingString:v.title ?: @"nil"]]]; [_navigations addObject:n]; }
- (void)webView:(WKWebView *)v didFailProvisionalNavigation:(WKNavigation *)n withError:(NSError *)e { [_told addObject:@"fail early"]; _error = e; }
- (void)webView:(WKWebView *)v didFailNavigation:(WKNavigation *)n withError:(NSError *)e { [_told addObject:@"fail"]; _error = e; }
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)v { _ended++; NSLog(@"Web content terminated"); }
- (void)webView:(WKWebView *)v didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  CHECK(NSThread.isMainThread);
  _challenges++;
  if ([c.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust])
    done(_trust, _trust == NSURLSessionAuthChallengeUseCredential ? [NSURLCredential credentialForTrust:c.protectionSpace.serverTrust] : nil);
  else done(_password && !c.previousFailureCount ? NSURLSessionAuthChallengeUseCredential : NSURLSessionAuthChallengePerformDefaultHandling, _password);
}
// WKUIDelegate
- (WKWebView *)webView:(WKWebView *)v createWebViewWithConfiguration:(WKWebViewConfiguration *)c forNavigationAction:(WKNavigationAction *)a windowFeatures:(WKWindowFeatures *)f {
  [_told addObject:[NSString stringWithFormat:@"create %@", a.request.URL.lastPathComponent]];
  CHECK(!a.targetFrame);
  if (!_opens) return nil;
  _opened = [[Web alloc] initWith:nil configuration:c in:v.superview];
  return _opened.view;
}
- (void)webViewDidClose:(WKWebView *)v { [_told addObject:@"close"]; }
- (void)webView:(WKWebView *)v runJavaScriptAlertPanelWithMessage:(NSString *)m initiatedByFrame:(WKFrameInfo *)f completionHandler:(void (^)(void))done {
  [_told addObject:[@"alert " stringByAppendingString:m]];
  [_frames addObject:f];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), done);
}
- (void)webView:(WKWebView *)v runJavaScriptConfirmPanelWithMessage:(NSString *)m initiatedByFrame:(WKFrameInfo *)f completionHandler:(void (^)(BOOL))done { done([m isEqual:@"yes?"]); }
- (void)webView:(WKWebView *)v runJavaScriptTextInputPanelWithPrompt:(NSString *)p defaultText:(NSString *)t initiatedByFrame:(WKFrameInfo *)f completionHandler:(void (^)(NSString *))done {
  [_frames addObject:f];
  done(_answer ? [NSString stringWithFormat:@"%@ %@ %@", p, t, _answer] : nil);
}
// Messages, schemes, cookies
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m {
  [_told addObject:[NSString stringWithFormat:@"%@: %@", m.name, m.body]];
  [_frames addObject:m.frameInfo];
  if (_message) _message(m);
}
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m replyHandler:(void (^)(id, NSString *))reply {
  if ([m.body isEqual:@"bad"]) reply(nil, @"refused");
  else reply(@{@"got": m.body}, nil);
}
- (void)webView:(WKWebView *)v startURLSchemeTask:(id<WKURLSchemeTask>)t { _task(t); }
- (void)webView:(WKWebView *)v stopURLSchemeTask:(id<WKURLSchemeTask>)t { [_told addObject:@"stop"]; }
- (void)cookiesDidChangeInCookieStore:(WKHTTPCookieStore *)s { _changes++; }
@end

static UIView *screen;
static Web *web(void (^change)(WKWebViewConfiguration *)) { return [[Web alloc] initWith:change configuration:[WKWebViewConfiguration new] in:screen]; }

static void check_loads(void) {
  Web *w = web(nil);
  SAME([w run:@"1 + 1"], @2);  // before any page
  WKNavigation *n = [w.view loadHTMLString:@"<meta name=viewport content='width=device-width'><title>A &amp; é</title><p id=p>hello" baseURL:nil];
  CHECK(w.view.loading && w.told.count == 0);
  CHECK([w waitFor:@"finish"]);
  SAME(w.order, @"action start commit finish title A & é");
  CHECK(w.navigations.count == 3 && w.navigations[0] == n && w.navigations[1] == n && w.navigations[2] == n);
  CHECK(!w.view.loading && w.view.estimatedProgress == 1);
  SAME(w.view.URL.absoluteString, @"about:blank");
  SAME([w run:@"document.getElementById('p').textContent"], @"hello");
  SAME([w run:@"undefined"], nil);
  SAME([w run:@"null"], NSNull.null);
  SAME([w run:@"({a: [1.5, 'x', true, null], d: new Date(0)})"], (@{@"a": @[@1.5, @"x", @YES, NSNull.null], @"d": [NSDate dateWithTimeIntervalSince1970:0]}));
  NSError *e = [w run:@"\n nothing.here"];
  CHECK([e isKindOfClass:NSError.class] && e.code == WKErrorJavaScriptExceptionOccurred && [e.domain isEqual:WKErrorDomain]);
  CHECK([[e userInfo][@"WKJavaScriptExceptionMessage"] containsString:@"nothing"]);
  SAME([e userInfo][@"WKJavaScriptExceptionLineNumber"], @2);
  e = [w run:@"document.body"];
  CHECK([e isKindOfClass:NSError.class] && e.code == WKErrorJavaScriptResultTypeIsUnsupported);
  SAME([w call:@"await new Promise(r => setTimeout(r, 20)); return x.y + z" with:(@{@"x": @{@"y": @"é\0"}, @"z": @[@1, @2]})], @"é\0" "1,2");
  CHECK([[w call:@"throw new Error('no')" with:@{}] isKindOfClass:NSError.class]);
  CHECK([[w call:@"return 1" with:@{@"a": [NSObject new]}] isKindOfClass:NSError.class]);
  SAME(([w run:@"[navigator.platform, navigator.maxTouchPoints, 'serviceWorker' in navigator, innerWidth, devicePixelRatio]"]), (@[@"iPhone", @5, @NO, @300, @(UIScreen.mainScreen.scale)]));
  CHECK([[w run:@"navigator.userAgent"] hasPrefix:@"Mozilla/5.0 (iPhone; CPU iPhone OS "]);
}
static void check_site(void) {
  Web *w = web(^(WKWebViewConfiguration *c) { c.applicationNameForUserAgent = @"Check/1"; c.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore; });
  WKHTTPCookieStore *jar = w.view.configuration.websiteDataStore.httpCookieStore;
  [jar addObserver:w];
  WKNavigation *n = [w load:at(@"HTTP", @"/first")];
  SAME(w.order, @"action start response commit finish title first");
  CHECK(w.navigations.firstObject == n);
  SAME(w.response.response.URL, at(@"HTTP", @"/first"));
  CHECK(w.response.forMainFrame && [(NSHTTPURLResponse *)w.response.response statusCode] == 200);
  CHECK([[(NSHTTPURLResponse *)w.response.response allHeaderFields][@"Server"] length] > 0);
  CHECK([w.seen containsObject:@"title first"] && [w.seen containsObject:@"loading 0"] && [w.seen containsObject:@"estimatedProgress 1"]);
  CHECK([w.seen indexOfObject:@"title first"] < [w.seen indexOfObject:@"loading 0"]);
  [w load:at(@"HTTP", @"/redirect")];
  CHECK([w.told containsObject:@"redirect"] && [w.told containsObject:@"title arrived"]);
  SAME(w.view.URL, at(@"HTTP", @"/arrived"));
  // The list
  CHECK(w.view.canGoBack && !w.view.canGoForward && w.view.backForwardList.backList.count == 1);
  WKBackForwardListItem *second = w.view.backForwardList.currentItem, *first = w.view.backForwardList.backItem;
  SAME(first.URL, at(@"HTTP", @"/first"));
  SAME(first.title, @"first");
  SAME(second.URL, at(@"HTTP", @"/arrived"));
  SAME(second.initialURL, at(@"HTTP", @"/redirect"));
  __block WKNavigationType type = 0;
  w.may = ^(WKNavigationAction *a) { type = a.navigationType; return WKNavigationActionPolicyAllow; };
  [w.told removeAllObjects];
  n = [w.view goBack];
  CHECK(n && [w waitFor:@"finish"]);
  CHECK(type == WKNavigationTypeBackForward && w.navigations.lastObject == n);
  CHECK(w.view.backForwardList.currentItem == first && w.view.backForwardList.forwardItem == second && w.view.canGoForward && !w.view.canGoBack);
  SAME(w.view.title, @"first");
  [w.told removeAllObjects];
  CHECK([w.view goToBackForwardListItem:second] && [w waitFor:@"title arrived"]);
  [w.told removeAllObjects];
  CHECK([w.view reload] && [w waitFor:@"finish"] && type == WKNavigationTypeReload);
  w.may = nil;
  // A place in the page
  [w run:@"history.pushState(null, '', '/pushed')"];
  CHECK(until_true(^{ return [w.view.URL isEqual:at(@"HTTP", @"/pushed")]; }, 10));
  CHECK(until_true(^{ return (BOOL)(w.view.backForwardList.backList.count == 2); }, 10));
  // Cookies, both ways
  [w load:at(@"HTTP", @"/cookies")];
  SAME([w run:@"document.cookie.split('; ').sort().join()"], @"one=1,way=over");
  __block NSArray<NSHTTPCookie *> *all = nil;
  [jar getAllCookies:^(NSArray *cookies) { all = cookies; }];
  CHECK(until_true(^{ return (BOOL)(all != nil); }, 10));
  NSMutableDictionary<NSString *, NSHTTPCookie *> *by = [NSMutableDictionary dictionary];
  for (NSHTTPCookie *c in all) by[c.name] = c;
  CHECK(by.count == 3 && [by[@"two"] isHTTPOnly] && ![by[@"two"] isSessionOnly] && [by[@"one"] isSessionOnly]);
  SAME([by[@"one"] value], @"1");
  __block BOOL set = NO;
  int changes = w.changes;
  [jar setCookie:[NSHTTPCookie cookieWithProperties:@{NSHTTPCookieName: @"app", NSHTTPCookieValue: @"mine", NSHTTPCookieDomain: @"127.0.0.1", NSHTTPCookiePath: @"/"}] completionHandler:^{ set = YES; }];
  CHECK(until_true(^{ return set; }, 10));
  CHECK(until_true(^{ return (BOOL)(w.changes > changes); }, 10));
  set = NO;
  [jar deleteCookie:by[@"one"] completionHandler:^{ set = YES; }];
  CHECK(until_true(^{ return set; }, 10));
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:at(@"HTTP", @"/seen")];
  r.HTTPMethod = @"POST";
  r.HTTPBody = [@"a=b" dataUsingEncoding:NSUTF8StringEncoding];
  [r setValue:@"yes" forHTTPHeaderField:@"X-App"];
  [w.told removeAllObjects];
  [w.view loadRequest:r];
  CHECK([w waitFor:@"finish"]);
  NSDictionary *seen = [NSJSONSerialization JSONObjectWithData:[[w run:@"document.querySelector('pre').textContent"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
  SAME(seen[@"method"], @"POST");
  SAME(seen[@"body"], @"a=b");
  SAME(seen[@"x"], @"yes");
  printf("cookies sent: %s\n", [seen[@"cookie"] UTF8String]);
  CHECK([seen[@"cookie"] containsString:@"app=mine"] && [seen[@"cookie"] containsString:@"two=2"] && ![seen[@"cookie"] containsString:@"one="]);
  CHECK([seen[@"agent"] hasPrefix:@"Mozilla/5.0 (iPhone;"] && [seen[@"agent"] hasSuffix:@" Check/1"]);
  CHECK([seen[@"language"] hasPrefix:@"en"]);
  // A body from a stream
  r = [NSMutableURLRequest requestWithURL:at(@"HTTP", @"/seen")];
  r.HTTPMethod = @"POST";
  r.HTTPBodyStream = [NSInputStream inputStreamWithData:[[@"" stringByPaddingToLength:200000 withString:@"stream" startingAtIndex:0] dataUsingEncoding:NSUTF8StringEncoding]];
  [w.told removeAllObjects];
  [w.view loadRequest:r];
  CHECK([w waitFor:@"finish"]);
  SAME([w run:@"JSON.parse(document.querySelector('pre').textContent).body.length"], @200000);
  // One that never ends is stopped, and the next load is heard of as ever.
  CFReadStreamRef from = NULL;
  CFWriteStreamRef into = NULL;
  CFStreamCreateBoundPair(NULL, &from, &into, 4096);
  NSOutputStream *feed = CFBridgingRelease(into);
  [feed open];
  r.HTTPBodyStream = CFBridgingRelease(from);
  [w.told removeAllObjects];
  [w.view loadRequest:r];
  CHECK(w.view.loading);
  [w.view stopLoading];
  CHECK(!w.view.loading);
  [w load:at(@"HTTP", @"/other")];
  SAME(w.order, @"action start response commit finish title other");
  [feed close];
  // What is longer than one message to the engine
  NSString *much = [@"" stringByPaddingToLength:20 << 20 withString:@"much" startingAtIndex:0];
  r = [NSMutableURLRequest requestWithURL:at(@"HTTP", @"/seen")];
  r.HTTPMethod = @"POST";
  r.HTTPBodyStream = [NSInputStream inputStreamWithData:[much dataUsingEncoding:NSUTF8StringEncoding]];
  [w.told removeAllObjects];
  [w.view loadRequest:r];
  CHECK([w waitFor:@"finish"]);
  SAME([w run:@"JSON.parse(document.querySelector('pre').textContent).body.length"], @(20 << 20));
  for (int i = 0; i < 3; i++)  // and what the page itself sends, more than once
    SAME([w call:@"return JSON.parse(new DOMParser().parseFromString(await (await fetch('/seen', {method: 'POST', body: 'm'.repeat(20 << 20)})).text(), 'text/html').querySelector('pre').textContent).body.length" with:@{}], @(20 << 20));
  [w html:[NSString stringWithFormat:@"<title>long</title><p id=a>%@</p><p id=b>end</p>", much]];
  SAME([w run:@"[document.title, a.textContent.length, b.textContent].join()"], @"long,20971520,end");
  [w html:@"<title>short</title>"];
  CHECK([w waitFor:@"title short"]);  // the engine may tell it after the end of the load
  // The app's own cookies are others
  CHECK([NSHTTPCookieStorage.sharedHTTPCookieStorage cookiesForURL:at(@"HTTP", @"/")].count == 0);
  // Errors of the server are pages; large answers come whole; a login
  [w load:at(@"HTTP", @"/missing")];
  CHECK([w.told containsObject:@"title not there"] && [(NSHTTPURLResponse *)w.response.response statusCode] == 404);
  SAME([w call:@"return (await (await fetch('/large')).text()).length" with:@{}], @5000000);
  [w load:at(@"HTTP", @"/private")];
  printf("a login: %s, %d challenges, %s\n", w.order.UTF8String, w.challenges, w.error.description.UTF8String);
  CHECK([w.told containsObject:@"title refused"] && w.challenges > 0);
  w.password = [NSURLCredential credentialWithUser:@"user" password:@"pass" persistence:NSURLCredentialPersistenceNone];
  [w load:at(@"HTTP", @"/private")];
  CHECK([w.told containsObject:@"title let in"]);
  // What it cannot show
  [w load:at(@"HTTP", @"/file.bin")];
  SAME(w.order, @"action start response fail early");
  CHECK(!w.response.canShowMIMEType && w.error.code == 102 && [w.error.domain isEqual:@"WebKitErrorDomain"]);
  SAME([(NSHTTPURLResponse *)w.response.response allHeaderFields][@"X-Kind"], @"file");
  SAME(w.view.title, @"let in");
}
static void check_refusals(void) {
  Web *w = web(nil);
  [w load:[NSURL URLWithString:@"http://blocked.example/"]];  // App Transport Security
  CHECK(w.error.code == NSURLErrorAppTransportSecurityRequiresSecureConnection);
  SAME(w.order, @"action start fail early");
  [w load:[NSURL URLWithString:@"http://127.0.0.1:1/"]];  // a port that no browser goes to
  CHECK(w.error.code == 103 && [w.error.domain isEqual:@"WebKitErrorDomain"]);
  NSURL *closed = at(@"CLOSED", @"/");
  [w load:closed];
  CHECK(w.error.code == NSURLErrorCannotConnectToHost && [w.error.domain isEqual:NSURLErrorDomain]);
  SAME(w.error.userInfo[NSURLErrorFailingURLErrorKey], closed);
  CHECK(!w.view.loading);
  // The app says no
  w.may = ^(WKNavigationAction *a) { return [a.request.URL.path isEqual:@"/no"] ? WKNavigationActionPolicyCancel : WKNavigationActionPolicyAllow; };
  [w load:at(@"HTTP", @"/fine")];
  [w.told removeAllObjects];
  [w.view loadRequest:[NSURLRequest requestWithURL:at(@"HTTP", @"/no")]];
  CHECK([w waitFor:@"action"] && until_true(^{ return (BOOL)!w.view.loading; }, 10));
  SAME(w.view.URL, at(@"HTTP", @"/fine"));
  until_true(^{ return NO; }, 0.3);
  SAME(w.order, @"action");
  // A server that leads to an app: the delegate is asked, and may say no
  __block NSURL *to = nil;
  w.may = ^(WKNavigationAction *a) {
    if (![a.request.URL.scheme isEqual:@"otherapp"]) return WKNavigationActionPolicyAllow;
    CHECK(a.targetFrame.mainFrame);
    to = a.request.URL;
    return WKNavigationActionPolicyCancel;
  };
  [w load:at(@"HTTP", @"/leave")];
  SAME(to.absoluteString, @"otherapp://open?x=1");
  SAME(w.order, @"action start action fail early");
  CHECK(w.error.code == 102 && [w.error.domain isEqual:@"WebKitErrorDomain"] && !w.view.loading);
  w.may = nil;
  [w load:at(@"HTTP", @"/leave")];
  CHECK(w.error.code == NSURLErrorUnsupportedURL);
  // Stopped, and one in the place of another
  [w.told removeAllObjects];
  w.error = nil;
  [w.view loadRequest:[NSURLRequest requestWithURL:at(@"HTTP", @"/slow")]];
  CHECK([w waitFor:@"start"]);
  [w.view stopLoading];
  CHECK([w waitFor:@"fail early"] && w.error.code == NSURLErrorCancelled && !w.view.loading);
  [w.told removeAllObjects];
  [w.view loadRequest:[NSURLRequest requestWithURL:at(@"HTTP", @"/slow")]];
  CHECK([w waitFor:@"start"]);
  [w.view loadRequest:[NSURLRequest requestWithURL:at(@"HTTP", @"/other")]];
  CHECK([w waitFor:@"title other"]);
  CHECK([w.order hasPrefix:@"action start "] && [w.told containsObject:@"fail early"] && [w.told indexOfObject:@"fail early"] < [w.told indexOfObject:@"commit"]);
}
static void check_certificates(void) {
  Web *w = web(nil);
  [w load:at(@"GOOD", @"/safe")];
  CHECK([w.told containsObject:@"title safe"] && w.challenges > 0);
  struct { __unsafe_unretained NSString *server; NSInteger code; } bad[] = {{@"NAME", NSURLErrorServerCertificateUntrusted}, {@"EXPIRED", NSURLErrorServerCertificateHasBadDate}, {@"ALONE", NSURLErrorServerCertificateUntrusted}};
  for (int i = 0; i < 3; i++) {
    int before = w.challenges;
    [w load:at(bad[i].server, @"/bad")];  // the default
    printf("%s: %ld\n", bad[i].server.UTF8String, (long)w.error.code);
    CHECK(w.error.code <= NSURLErrorSecureConnectionFailed && w.error.code >= NSURLErrorServerCertificateNotYetValid && w.challenges == before + 1);
    SAME(w.order, @"action start fail early");
    Web *silent = web(nil);  // nobody to ask
    silent.view.navigationDelegate = nil;
    [silent.view loadRequest:[NSURLRequest requestWithURL:at(bad[i].server, @"/bad")]];
    until_true(^{ return (BOOL)!silent.view.loading; }, 20);
    SAME([silent run:@"document.title + (document.body ? document.body.textContent : '')"], @"");
    w.trust = NSURLSessionAuthChallengeCancelAuthenticationChallenge;
    [w load:at(bad[i].server, @"/bad")];
    CHECK(w.error.code == NSURLErrorCancelled);
    w.trust = NSURLSessionAuthChallengeUseCredential;  // the app takes it
    [w load:at(bad[i].server, @"/bad")];
    CHECK([w.told containsObject:@"title bad"]);
    // What one view's delegate takes is not taken for another's, connections that are open included
    Web *other = web(nil);
    [other load:at(bad[i].server, @"/bad")];
    CHECK(other.error.code < 0 && other.challenges == 1);
    w.trust = NSURLSessionAuthChallengePerformDefaultHandling;
  }
  // Also for what a page loads beside itself
  [w load:at(@"HTTP", @"/plain")];
  NSString *beside = [NSString stringWithFormat:@"try { await fetch('%@', {mode: 'no-cors'}); return 'loaded' } catch (e) { return 'refused' }", at(@"ALONE", @"/bad")];
  w = web(nil);  // the other one has connections that its delegate has taken
  [w load:at(@"HTTP", @"/plain")];
  SAME([w call:beside with:@{}], @"refused");
  w.trust = NSURLSessionAuthChallengeUseCredential;
  SAME([w call:beside with:@{}], @"loaded");
}
static void check_schemes(void) {
  __block int asked = 0;
  __block id<WKURLSchemeTask> held = nil;
  __block Web *w;
  Web *handler = [Web new];
  handler.told = [NSMutableArray array];
  handler.task = ^(id<WKURLSchemeTask> t) {
    asked++;
    NSString *path = t.request.URL.path;
    if ([path isEqual:@"/held"]) { held = t; return; }
    if ([path isEqual:@"/broken"]) { [t didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorResourceUnavailable userInfo:nil]]; return; }
    BOOL page = [path isEqual:@"/"];
    NSData *body = [page ? @"<title>own</title><script src='app.js'></script>" : [NSString stringWithFormat:@"window.origin2 = location.origin; window.method = '%@'", t.request.HTTPMethod] dataUsingEncoding:NSUTF8StringEncoding];
    [t didReceiveResponse:page ? [[NSURLResponse alloc] initWithURL:t.request.URL MIMEType:@"text/html" expectedContentLength:body.length textEncodingName:@"utf-8"]
                               : [[NSHTTPURLResponse alloc] initWithURL:t.request.URL statusCode:200 HTTPVersion:nil headerFields:@{@"Content-Type": @"text/javascript", @"X-Own": @"1"}]];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      [t didReceiveData:[body subdataWithRange:NSMakeRange(0, 5)]];
      [t didReceiveData:[body subdataWithRange:NSMakeRange(5, body.length - 5)]];
      [t didFinish];
    });
  };
  w = web(^(WKWebViewConfiguration *c) { [c setURLSchemeHandler:handler forURLScheme:@"capp"]; });
  [w load:[NSURL URLWithString:@"capp://localhost/"]];
  CHECK([w.told containsObject:@"title own"] && asked == 2);
  SAME(([w run:@"[origin2, method, document.querySelector('script').src]"]), (@[@"capp://localhost", @"GET", @"capp://localhost/app.js"]));
  SAME([w call:@"const r = await fetch('/more'); return r.status + r.headers.get('X-Own') + (await r.text()).length" with:@{}], @"200155");
  [w.view evaluateJavaScript:@"window.c = new AbortController; fetch('/held', {signal: c.signal}).catch(e => window.over = e.name); 1" completionHandler:nil];
  CHECK(until_true(^{ return (BOOL)(held != nil); }, 10));
  [held didReceiveResponse:[[NSURLResponse alloc] initWithURL:held.request.URL MIMEType:@"text/plain" expectedContentLength:100 textEncodingName:nil]];
  [w run:@"c.abort(); 1"];
  CHECK(until_true(^{ return [handler.told containsObject:@"stop"]; }, 10));
  BOOL threw = NO;
  @try { [held didFinish]; } @catch (NSException *e) { threw = YES; }
  CHECK(threw);
  [w load:[NSURL URLWithString:@"capp://localhost/broken"]];
  CHECK(w.error.code == NSURLErrorResourceUnavailable);
  // Another view has no such handler, though it may have the same engine
  Web *other = web(nil);
  int before = asked;
  [other load:[NSURL URLWithString:@"capp://localhost/"]];
  printf("a scheme of nobody: %s %s\n", other.order.UTF8String, other.error.description.UTF8String);
  CHECK(other.error && asked == before);
}
static void check_files(void) {
  NSURL *bundle = NSBundle.mainBundle.bundleURL, *site = [bundle URLByAppendingPathComponent:@"site"], *index = [site URLByAppendingPathComponent:@"index.html"];
  Web *w = web(nil);
  [w.view loadFileURL:index allowingReadAccessToURL:site];
  CHECK([w waitFor:@"finish"] && [w.told containsObject:@"title From the bundle"]);
  SAME([w run:@"beside"], @"read");
  SAME(w.view.URL, index);
  NSString *look = @"return await new Promise(r => { const f = document.createElement('iframe'); f.onload = () => { let t; try { t = f.contentDocument.body.textContent } catch (e) { t = 'closed' } r(t) };"
                    "f.onerror = () => r('error'); f.src = '../outside.txt'; document.body.append(f); setTimeout(() => r('nothing'), 2000) })";
  NSString *got = [w call:look with:@{}];
  CHECK(![got containsString:@"secret"]);
  [w load:[bundle URLByAppendingPathComponent:@"none.html"]];
  CHECK(w.error.code == NSURLErrorFileDoesNotExist);
  SAME(w.order, @"start fail early");
  NSURL *own = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"made here é.html"];
  [@"<title>made</title>" writeToURL:own atomically:YES encoding:NSUTF8StringEncoding error:nil];
  [w load:own];
  CHECK([w.told containsObject:@"title made"]);
  [w load:[NSURL fileURLWithPath:@"/etc/passwd"]];
  printf("a file of the computer: %s, %s\n", w.order.UTF8String, [[w run:@"document.documentElement.textContent.slice(0, 20)"] description].UTF8String);
  CHECK(w.error.code == NSURLErrorNoPermissionsToReadFile);
  [w.told removeAllObjects];
  [w.view loadHTMLString:@"<title>string</title><script src='beside.js'></script>" baseURL:site];
  CHECK([w waitFor:@"title string"]);
  SAME([w run:@"window.beside"], @"read");
}
static void check_messages(void) {
  Web *w = web(nil);
  WKUserContentController *c = w.view.configuration.userContentController;
  WKContentWorld *own = [WKContentWorld worldWithName:@"apksim"];
  [c addScriptMessageHandler:w name:@"note"];
  [c addScriptMessageHandler:w contentWorld:own name:@"own"];
  [c addScriptMessageHandlerWithReply:w contentWorld:WKContentWorld.pageWorld name:@"ask"];
  [c addUserScript:[[WKUserScript alloc] initWithSource:@"window.early = !document.body; webkit.messageHandlers.note.postMessage('start')" injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];
  [c addUserScript:[[WKUserScript alloc] initWithSource:@"window.mine = document.body.textContent; webkit.messageHandlers.own.postMessage({n: 1})" injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES inContentWorld:own]];
  [w load:at(@"HTTP", @"/messages")];
  CHECK([w.told containsObject:@"note: start"] && [w.told indexOfObject:@"note: start"] < [w.told indexOfObject:@"finish"]);
  CHECK([w waitFor:[NSString stringWithFormat:@"own: %@", @{@"n": @1.0}]]);
  SAME(([w run:@"[early, typeof mine, typeof webkit.messageHandlers.own]"]), (@[@YES, @"undefined", @"undefined"]));
  SAME(([w run:@"[typeof early, typeof mine, typeof webkit.messageHandlers.note]" frame:nil world:own]), (@[@"undefined", @"string", @"undefined"]));
  SAME([w call:@"return await webkit.messageHandlers.ask.postMessage([1, 'é'])" with:@{}], (@{@"got": @[@1, @"é"]}));
  SAME([w call:@"try { await webkit.messageHandlers.ask.postMessage('bad') } catch (e) { return String(e.message ?? e) }" with:@{}], @"refused");
  WKFrameInfo *main = w.frames.firstObject;
  CHECK(main.mainFrame && main.webView == w.view && main.securityOrigin.port == at(@"HTTP", @"/").port.integerValue);
  SAME(main.securityOrigin.protocol, @"http");
  SAME(main.securityOrigin.host, @"127.0.0.1");
  SAME(main.request.URL, at(@"HTTP", @"/messages"));
  // A frame of another site
  [w.frames removeAllObjects];
  [w load:at(@"HTTP", @"/frames")];
  CHECK([w waitFor:@"note: inner is here"]);
  WKFrameInfo *inner = nil;
  for (WKFrameInfo *f in w.frames) if (!f.mainFrame) inner = f;
  SAME(inner.securityOrigin.host, @"localhost");
  SAME(inner.request.URL.path, @"/inner");
  SAME([w run:@"document.title" frame:inner world:WKContentWorld.pageWorld], @"inner");
  SAME([w run:@"document.title" frame:inner world:own], @"inner");
  [w run:@"frames[0].postMessage('from main', '*'); 1"];
  CHECK([w waitFor:@"note: from main"] && ![w.frames.lastObject isMainFrame]);
  // Another one now, though the page is there already; and gone again
  [c addScriptMessageHandler:w name:@"later"];
  [w run:@"webkit.messageHandlers.later.postMessage(7)"];
  CHECK([w waitFor:@"later: 7"]);
  [c removeScriptMessageHandlerForName:@"later"];
  SAME([w run:@"typeof webkit.messageHandlers.later"], @"undefined");
  [w load:at(@"HTTP", @"/gone")];
  NSError *e = [w run:@"1" frame:inner world:WKContentWorld.pageWorld];
  CHECK([e isKindOfClass:NSError.class] && e.code == WKErrorJavaScriptInvalidFrameTarget);
  [c removeAllUserScripts];
  [w load:at(@"HTTP", @"/without")];
  SAME([w run:@"typeof early"], @"undefined");
}
static void check_windows(void) {
  Web *w = web(^(WKWebViewConfiguration *c) { c.preferences.javaScriptCanOpenWindowsAutomatically = YES; });
  [w load:at(@"HTTP", @"/opener")];
  w.answer = @"text";
  SAME([w run:@"alert('hey'); [confirm('yes?'), confirm('no?'), prompt('a', 'b')]"], (@[@YES, @NO, @"a b text"]));
  CHECK([w.told containsObject:@"alert hey"] && [w.frames.firstObject isMainFrame]);
  w.answer = nil;
  SAME([w run:@"prompt('a', 'b')"], NSNull.null);
  SAME([w run:@"open('/refused')"], NSNull.null);
  CHECK([w.told containsObject:@"create refused"]);
  w.opens = YES;
  [w.told removeAllObjects];
  SAME([w run:@"window.o = open('/second'); o && typeof o.close"], @"function");
  CHECK([w.opened waitFor:@"title second"]);
  SAME([w.opened run:@"opener.location.pathname"], @"/opener");
  [w run:@"o.close(); 1"];
  CHECK([w.opened waitFor:@"close"]);
  // A link for another window: may it, then the view
  [w.told removeAllObjects];
  [w run:@"document.body.innerHTML = '<a target=_blank rel=opener href=/third>x</a>'; document.querySelector('a').click(); 1"];
  CHECK([w waitFor:@"create third"] && [w.opened waitFor:@"title third"]);
  SAME(w.order, @"window create third");
  // A panel that is not there answers no
  w.view.UIDelegate = nil;
  SAME([w run:@"alert(1); [confirm('yes?'), prompt('a', 'b'), open('/x')]"], (@[@NO, NSNull.null, NSNull.null]));
}
@interface DlDelegate : NSObject <WKDownloadDelegate>
@property (nonatomic) NSURL *dest;
@property (nonatomic) BOOL finished;
@property (nonatomic) NSError *err;
@end
@implementation DlDelegate
- (void)download:(WKDownload *)download decideDestinationUsingResponse:(NSURLResponse *)response suggestedFilename:(NSString *)suggestedFilename
    completionHandler:(void (^)(NSURL *))completionHandler { completionHandler(_dest); }
- (void)downloadDidFinish:(WKDownload *)download { _finished = YES; }
- (void)download:(WKDownload *)download didFailWithError:(NSError *)error resumeData:(NSData *)resumeData { _err = error; _finished = YES; }
@end
static void check_rest(void) {
  Web *w = web(nil);
  [w load:at(@"HTTP", @"/colours")];
  __block UIImage *image = nil;
  __block BOOL done = NO;
  WKSnapshotConfiguration *s = [WKSnapshotConfiguration new];
  s.rect = CGRectMake(50, 50, 100, 100);
  s.snapshotWidth = @50;
  [w.view takeSnapshotWithConfiguration:s completionHandler:^(UIImage *i, NSError *e) { image = i; done = YES; }];
  CHECK(until_true(^{ return done; }, 30) && image.size.width == 50 && image.size.height == 50);
  uint8_t p[4 * 4] = {0};
  CGContextRef g = CGBitmapContextCreate(p, 2, 2, 8, 8, CGColorSpaceCreateDeviceRGB(), kCGImageAlphaPremultipliedLast);
  CGContextDrawImage(g, CGRectMake(0, 0, 2, 2), image.CGImage);
  CHECK(p[0] > 180 && p[1] < 30 && p[4] < 30 && p[5] > 140 && p[13] > 140);  // red, and green beside and below
  WKPDFConfiguration *pdf = [WKPDFConfiguration new];
  CHECK(CGRectIsNull(pdf.rect) && !pdf.allowTransparentBackground);
  pdf.rect = s.rect;
  __block NSData *document = nil;
  done = NO;
  [w.view createPDFWithConfiguration:pdf completionHandler:^(NSData *d, NSError *e) { document = d; done = YES; }];
  CHECK(until_true(^{ return done; }, 30) && document.length > 100 && !memcmp(document.bytes, "%PDF", 4));
  NSString *file = [[NSString alloc] initWithData:document encoding:NSISOLatin1StringEncoding];
  CHECK([file componentsSeparatedByString:@"/Type /Page\n"].count + [file componentsSeparatedByString:@"/Type /Page "].count == 3);  // one page
  CHECK([file rangeOfString:@"/MediaBox *\\[ *0 0 100 100 *\\]" options:NSRegularExpressionSearch].length > 0);
  // And on it the same as in the picture: red, with green beside and below
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)document);
  CGPDFDocumentRef made = CGPDFDocumentCreateWithProvider(from);
  CGDataProviderRelease(from);
  memset(p, 0, sizeof p);
  CGContextScaleCTM(g, 2 / 100.0, 2 / 100.0);
  CGContextDrawPDFPage(g, CGPDFDocumentGetPage(made, 1));
  CGPDFDocumentRelease(made);
  CHECK(p[0] > 180 && p[1] < 30 && p[4] < 30 && p[5] > 140 && p[13] > 140);
  __block NSString *found = @"";
  [w.view loadHTMLString:@"<p>Needle in the hay" baseURL:nil];
  [w.told removeAllObjects];
  CHECK([w waitFor:@"finish"]);
  for (NSString *text in @[@"needle", @"thread"]) {
    done = NO;
    [w.view findString:text withConfiguration:nil completionHandler:^(WKFindResult *r) { found = [found stringByAppendingString:r.matchFound ? @"1" : @"0"]; done = YES; }];
    CHECK(until_true(^{ return done; }, 10));
  }
  SAME(found, @"10");
  // Scripts of the page are off, the app's are not
  Web *quiet = web(^(WKWebViewConfiguration *c) { c.defaultWebpagePreferences.allowsContentJavaScript = NO; });
  [quiet html:@"<title>before</title><script>document.title = 'after'</script>"];
  SAME(quiet.view.title, @"before");
  SAME([quiet run:@"document.title + 1"], @"before1");
  // What a store keeps is its own
  Web *a = web(^(WKWebViewConfiguration *c) { c.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore; });
  [w load:at(@"HTTP", @"/a")];
  [a load:at(@"HTTP", @"/a")];
  [w run:@"localStorage.k = 'kept'; 1"];
  SAME([a run:@"localStorage.k"], nil);
  Web *b = web(nil);
  [b load:at(@"HTTP", @"/a")];
  SAME([b run:@"localStorage.k"], @"kept");
  WKWebsiteDataStore *store = WKWebsiteDataStore.defaultDataStore;
  __block NSArray<WKWebsiteDataRecord *> *records = nil;
  NSSet *local = [NSSet setWithObject:WKWebsiteDataTypeLocalStorage];
  CHECK(until_true(^{
    records = nil;
    [store fetchDataRecordsOfTypes:local completionHandler:^(NSArray *r) { records = r; }];
    return (BOOL)(until_true(^{ return (BOOL)(records != nil); }, 10) && records.count);
  }, 10));
  SAME(records.firstObject.dataTypes, local);
  done = NO;
  [store removeDataOfTypes:WKWebsiteDataStore.allWebsiteDataTypes modifiedSince:[NSDate dateWithTimeIntervalSince1970:0] completionHandler:^{ done = YES; }];
  CHECK(until_true(^{ return done; }, 20));
  // The old view, which answers at once
  UIWebView *old = [[UIWebView alloc] initWithFrame:CGRectMake(0, 0, 300, 300)];
  [old loadHTMLString:@"<title>old</title>" baseURL:nil];
  CHECK(until_true(^{ return (BOOL)!old.loading; }, 20));
  SAME([old stringByEvaluatingJavaScriptFromString:@"document.title + (1 + 0.5)"], @"old1.5");
  SAME([old stringByEvaluatingJavaScriptFromString:@"[1, [true, null]]"], @"1,true,");
  SAME([old stringByEvaluatingJavaScriptFromString:@"nothing.here"], @"");
  // pageZoom and scrollView in step with the page
  [w html:@"<meta name=viewport content='width=device-width,initial-scale=1'><style>body{margin:0}#tall{height:2000px}</style><div id=tall>hi</div>"];
  CHECK(w.view.scrollView.contentSize.height >= 2000);
  w.view.scrollView.contentOffset = CGPointMake(0, 250);
  CHECK(until_true(^{ return (BOOL)([[w run:@"Math.round(window.scrollY)"] intValue] == 250); }, 10));
  w.view.pageZoom = 2.0;
  CHECK(until_true(^{ return (BOOL)([[w run:@"Math.round(window.innerWidth)"] intValue] == 150); }, 10));
  w.view.pageZoom = 1.0;
  CHECK(until_true(^{ return (BOOL)([[w run:@"Math.round(window.innerWidth)"] intValue] == 300); }, 10));
  // scrollView.zoomScale in step with the page
  w.view.scrollView.zoomScale = 2.0;
  CHECK(w.view.scrollView.zoomScale == 2.0);
  CHECK(until_true(^{ return (BOOL)([[w run:@"Math.round(window.innerWidth)"] intValue] == 150); }, 10));
  w.view.scrollView.zoomScale = 1.0;
  CHECK(until_true(^{ return (BOOL)([[w run:@"Math.round(window.innerWidth)"] intValue] == 300); }, 10));
  // Content rule list: empty identifier fails cleanly; valid rules hide #ad and clear cleanly
  __block NSError *emptyRuleErr = nil;
  done = NO;
  [WKContentRuleListStore.defaultStore compileContentRuleListForIdentifier:@"" encodedContentRuleList:@"[]"
                                                         completionHandler:^(WKContentRuleList *l, NSError *e) { emptyRuleErr = e; done = YES; }];
  CHECK(until_true(^{ return done; }, 10) && emptyRuleErr != nil);
  __block WKContentRuleList *ruleList = nil;
  done = NO;
  NSString *rulesJSON = @"[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"css-display-none\",\"selector\":\"#ad\"}},"
                         "{\"trigger\":{\"url-filter\":\".*/blocked-by-rule.*\"},\"action\":{\"type\":\"block\"}}]";
  [WKContentRuleListStore.defaultStore compileContentRuleListForIdentifier:@"checkweb-rules" encodedContentRuleList:rulesJSON
                                                         completionHandler:^(WKContentRuleList *l, NSError *e) { ruleList = l; done = YES; }];
  CHECK(until_true(^{ return done; }, 10) && ruleList != nil);
  Web *filtered = web(^(WKWebViewConfiguration *c) { [c.userContentController addContentRuleList:ruleList]; });
  [filtered html:@"<div id=ad>ad</div><div id=ok>ok</div>"];
  SAME([filtered run:@"getComputedStyle(document.getElementById('ad')).display"], @"none");
  SAME([filtered run:@"getComputedStyle(document.getElementById('ok')).display"], @"block");
  [filtered.view.configuration.userContentController removeAllContentRuleLists];
  [filtered html:@"<div id=ad>ad</div>"];
  SAME([filtered run:@"getComputedStyle(document.getElementById('ad')).display"], @"block");
  // WKDownload via startDownloadUsingRequest:, refusing overwrite, and cancel before start
  NSURL *dlDest = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"checkweb-download.html"]];
  [NSFileManager.defaultManager removeItemAtURL:dlDest error:nil];
  DlDelegate *dlDel = [DlDelegate new];
  dlDel.dest = dlDest;
  __block WKDownload *dl = nil;
  [w.view startDownloadUsingRequest:[NSURLRequest requestWithURL:at(@"HTTP", @"/first")] completionHandler:^(WKDownload *d) {
    d.delegate = dlDel;
    dl = d;
  }];
  CHECK(until_true(^{ return dlDel.finished; }, 15) && !dlDel.err && dl != nil);
  NSString *dlText = [NSString stringWithContentsOfURL:dlDest encoding:NSUTF8StringEncoding error:nil];
  CHECK([dlText containsString:@"first"]);
  // Existing destination must not be overwritten or deleted
  DlDelegate *dlDup = [DlDelegate new];
  dlDup.dest = dlDest;
  [w.view startDownloadUsingRequest:[NSURLRequest requestWithURL:at(@"HTTP", @"/first")] completionHandler:^(WKDownload *d) { d.delegate = dlDup; }];
  CHECK(until_true(^{ return dlDup.finished; }, 15) && dlDup.err != nil);
  CHECK([[NSString stringWithContentsOfURL:dlDest encoding:NSUTF8StringEncoding error:nil] containsString:@"first"]);
  // Cancel before start must still call its completion handler
  __block BOOL cancelDone = NO;
  [w.view startDownloadUsingRequest:[NSURLRequest requestWithURL:at(@"HTTP", @"/first")] completionHandler:^(WKDownload *d) {
    [d cancel:^(NSData *resume) { cancelDone = YES; }];
  }];
  CHECK(until_true(^{ return cancelDone; }, 10));
  // 980-pt default viewport for pages without <meta name="viewport">, and explicit viewport overrides
  [w load:at(@"HTTP", @"/desktop")];
  CHECK(until_true(^{ int iw = [[w run:@"Math.round(window.innerWidth)"] intValue]; return (BOOL)(iw >= 978 && iw <= 982); }, 10));
  [w html:@"<meta name=viewport content='width=600'><p>six hundred</p>"];
  CHECK(until_true(^{ int iw = [[w run:@"Math.round(window.innerWidth)"] intValue]; return (BOOL)(iw >= 598 && iw <= 602); }, 10));
  [w html:@"<meta name=viewport content='width=device-width,initial-scale=1'><p>mobile</p>"];
  CHECK(until_true(^{ return (BOOL)([[w run:@"Math.round(window.innerWidth)"] intValue] == 300); }, 10));
  // mediaType override: @media print and window.matchMedia('print'), live toggle and reset
  [w html:@"<meta name=viewport content='width=device-width'><style>#p{display:none}#s{display:none}#np{display:none}"
           "@media print{#p{display:block}}@media screen{#s{display:block}}@media not print{#np{display:block}}</style>"
           "<div id=p>p</div><div id=s>s</div><div id=np>np</div>"
           "<script>window.changes=[]; const mq=matchMedia('print'); mq.addEventListener('change', e => window.changes.push(e.matches));</script>"];
  SAME([w run:@"[matchMedia('screen').matches, matchMedia('print').matches, getComputedStyle(p).display, getComputedStyle(s).display, getComputedStyle(np).display]"],
       (@[@YES, @NO, @"none", @"block", @"block"]));
  w.view.mediaType = @"print";
  CHECK(until_true(^{ return (BOOL)([[w run:@"matchMedia('print').matches"] boolValue]); }, 10));
  SAME([w run:@"[matchMedia('screen').matches, matchMedia('print').matches, getComputedStyle(p).display, getComputedStyle(s).display, getComputedStyle(np).display, window.changes]"],
       (@[@NO, @YES, @"block", @"none", @"none", @[@YES]]));
  w.view.mediaType = nil;
  CHECK(until_true(^{ return (BOOL)([[w run:@"matchMedia('screen').matches"] boolValue]); }, 10));
  SAME([w run:@"[matchMedia('screen').matches, matchMedia('print').matches, getComputedStyle(p).display, getComputedStyle(s).display, window.changes]"],
       (@[@YES, @NO, @"none", @"block", @[@YES, @NO]]));
  // Safe area insets: env(safe-area-inset-*) and live updates via additionalSafeAreaInsets
  UIViewController *saVC = [UIViewController new];
  saVC.view.frame = CGRectMake(0, 100, 300, 400);
  saVC.additionalSafeAreaInsets = UIEdgeInsetsMake(47, 0, 34, 0);
  [screen.window.rootViewController addChildViewController:saVC];
  [screen addSubview:saVC.view];
  Web *sa = [[Web alloc] initWith:nil configuration:[WKWebViewConfiguration new] in:saVC.view];
  UIEdgeInsets in1 = sa.view.safeAreaInsets;
  CHECK(in1.top >= 47 && in1.bottom >= 34);
  NSString *top1 = [NSString stringWithFormat:@"%gpx", in1.top], *bot1 = [NSString stringWithFormat:@"%gpx", in1.bottom];
  [sa html:@"<meta name=viewport content='width=device-width,viewport-fit=cover'>"
            "<style>#a{padding-top:env(safe-area-inset-top);padding-right:env(safe-area-inset-right);padding-bottom:env(safe-area-inset-bottom)}</style>"
            "<div id=a style='padding-left:env(safe-area-inset-left, 5px)'>safe</div>"];
  CHECK(until_true(^{ return [[sa run:@"getComputedStyle(a).paddingTop"] isEqual:top1]; }, 10));
  SAME([sa run:@"[getComputedStyle(a).paddingTop, getComputedStyle(a).paddingBottom, getComputedStyle(a).paddingLeft]"], (@[top1, bot1, @"0px"]));
  saVC.additionalSafeAreaInsets = UIEdgeInsetsMake(20, 4, 10, 8);
  [saVC.view layoutIfNeeded];
  UIEdgeInsets in2 = sa.view.safeAreaInsets;
  NSString *top2 = [NSString stringWithFormat:@"%gpx", in2.top], *right2 = [NSString stringWithFormat:@"%gpx", in2.right],
           *bot2 = [NSString stringWithFormat:@"%gpx", in2.bottom], *left2 = [NSString stringWithFormat:@"%gpx", in2.left];
  CHECK(until_true(^{ return [[sa run:@"getComputedStyle(a).paddingTop"] isEqual:top2]; }, 10));
  SAME([sa run:@"[getComputedStyle(a).paddingTop, getComputedStyle(a).paddingRight, getComputedStyle(a).paddingBottom, getComputedStyle(a).paddingLeft]"],
       (@[top2, right2, bot2, left2]));
  [saVC.view removeFromSuperview];
  [saVC removeFromParentViewController];
  // Capacitor / Cordova style: mixed-case custom scheme + fetch + bridge + transparent background + allowFileAccessFromFileURLs
  __block NSString *bridgeGot = nil;
  Web *cap = web(^(WKWebViewConfiguration *c) {
    c.limitsNavigationsToAppBoundDomains = YES;
    CHECK(c.upgradeKnownHostsToHTTPS);
    [c.preferences setValue:@YES forKey:@"allowFileAccessFromFileURLs"];
    [c setURLSchemeHandler:nil forURLScheme:@"unused"];
  });
  Web *capApp = [[Web alloc] initWith:^(WKWebViewConfiguration *c) {
    [c.userContentController addScriptMessageHandler:cap name:@"bridge"];
    [c setURLSchemeHandler:cap forURLScheme:@"Capacitor"];
    CHECK([c urlSchemeHandlerForURLScheme:@"capacitor"] == cap);
  } configuration:[WKWebViewConfiguration new] in:screen];
  cap.message = ^(WKScriptMessage *m) { bridgeGot = [m.body description]; };
  cap.task = ^(id<WKURLSchemeTask> t) {
    NSString *path = t.request.URL.path;
    NSString *body = [path isEqual:@"/data.json"] ? @"{\"ok\":42}"
        : @"<meta name=viewport content='width=device-width'><style>html,body{background:transparent;margin:0}</style>"
           "<script>fetch('capacitor://localhost/data.json').then(r=>r.json()).then(d=>{window.capData=d.ok;webkit.messageHandlers.bridge.postMessage('cap:'+d.ok)})</script>";
    NSString *mime = [path isEqual:@"/data.json"] ? @"application/json" : @"text/html";
    NSData *d = [body dataUsingEncoding:NSUTF8StringEncoding];
    [t didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:t.request.URL statusCode:200 HTTPVersion:@"HTTP/1.1"
                                                    headerFields:@{@"Content-Type": mime, @"Content-Length": @(d.length).stringValue}]];
    [t didReceiveData:d];
    [t didFinish];
  };
  capApp.view.opaque = NO;
  capApp.view.backgroundColor = UIColor.clearColor;
  [capApp load:[NSURL URLWithString:@"capacitor://localhost/index.html"]];
  CHECK(until_true(^{ return [bridgeGot isEqual:@"cap:42"]; }, 15));
  SAME([capApp run:@"window.capData"], @42);
  // Cordova-style file:// XHR within allowingReadAccessToURL:, still blocked outside
  NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"checkweb-cordova"];
  NSString *sub = [dir stringByAppendingPathComponent:@"www"];
  [NSFileManager.defaultManager createDirectoryAtPath:sub withIntermediateDirectories:YES attributes:nil error:nil];
  [@"{\"v\":7}" writeToFile:[sub stringByAppendingPathComponent:@"ok.json"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
  [@"secret" writeToFile:[dir stringByAppendingPathComponent:@"secret.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
  NSString *idxPath = [sub stringByAppendingPathComponent:@"index.html"];
  [@"<meta name=viewport content='width=device-width'><script>"
    "function xhr(u){var x=new XMLHttpRequest();try{x.open('GET',u,false);x.send();return x.responseText}catch(e){return 'ERR'}}"
    "window.res=[xhr('ok.json'),xhr('../secret.txt')];"
    "</script>" writeToFile:idxPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
  [cap.told removeAllObjects];
  [cap.view loadFileURL:[NSURL fileURLWithPath:idxPath] allowingReadAccessToURL:[NSURL fileURLWithPath:sub]];
  CHECK([cap waitFor:@"finish"]);
  SAME([cap run:@"window.res[0]"], @"{\"v\":7}");
  CHECK(![[cap run:@"window.res[1]"] isEqual:@"secret"]);
}
@interface SignIn : NSObject <ASWebAuthenticationPresentationContextProviding, SFSafariViewControllerDelegate>
@property (nonatomic) NSMutableArray *told;
@end
@implementation SignIn
- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)s { return screen.window; }
- (void)safariViewController:(SFSafariViewController *)c didCompleteInitialLoad:(BOOL)fine { [_told addObject:fine ? @"loaded" : @"not loaded"]; }
- (void)safariViewController:(SFSafariViewController *)c initialLoadDidRedirectToURL:(NSURL *)url { [_told addObject:url.path]; }
@end
static void check_browser(void) {
  SignIn *by = [SignIn new];
  by.told = [NSMutableArray array];
  __block NSURL *back;
  __block NSError *error;
  __block int calls = 0;
  ASWebAuthenticationSession *(^session)(NSString *, NSString *) = ^(NSString *path, NSString *scheme) {
    back = nil; error = nil; calls = 0;
    return [[ASWebAuthenticationSession alloc] initWithURL:at(@"HTTP", path) callbackURLScheme:scheme completionHandler:^(NSURL *u, NSError *e) { CHECK(NSThread.isMainThread); back = u; error = e; calls++; }];
  };
  ASWebAuthenticationSession *s = session(@"/signin", @"checkweb");
  CHECK(![s start]);  // nobody says where
  CHECK(until_true(^{ return (BOOL)(calls == 1); }, 5) && error.code == ASWebAuthenticationSessionErrorCodePresentationContextNotProvided);
  for (NSString *path in @[@"/signin", @"/signin?frames"]) {  // the server sends it to the app's scheme; a script of a page with another frame does
    s = session(path, @"CheckWeb");
    s.presentationContextProvider = by;
    s.prefersEphemeralWebBrowserSession = YES;
    s.additionalHeaderFields = @{@"X-App": @"yes"};
    CHECK(s.canStart && [s start] && !s.canStart && ![s start]);
    CHECK(until_true(^{ return (BOOL)(calls > 0); }, 30));
    SAME(back.absoluteString, @"checkweb://done?code=yes");
    CHECK(calls == 1 && !error);
    CHECK(until_true(^{ return (BOOL)(screen.window.rootViewController.presentedViewController == nil); }, 5));
  }
  s = session(@"/stays", @"checkweb");
  s.presentationContextProvider = by;
  s.prefersEphemeralWebBrowserSession = YES;
  CHECK([s start]);
  until_true(^{ return NO; }, 0.5);
  [s cancel];
  CHECK(until_true(^{ return (BOOL)(calls == 1); }, 5) && !back && error.code == ASWebAuthenticationSessionErrorCodeCanceledLogin);
  ASWebAuthenticationSessionCallback *c = [ASWebAuthenticationSessionCallback callbackWithHTTPSHost:@"a.example" path:@"/in"];
  CHECK([c matchesURL:[NSURL URLWithString:@"https://A.example/in?x"]] && ![c matchesURL:[NSURL URLWithString:@"https://a.example/other"]] && ![c matchesURL:[NSURL URLWithString:@"http://a.example/in"]]);
  // Safari's page, and that its cookies are not the app's
  until_true(^{ return (BOOL)(screen.window.rootViewController.presentedViewController == nil); }, 5);
  SFSafariViewController *safari = [[SFSafariViewController alloc] initWithURL:at(@"HTTP", @"/redirect")];
  safari.delegate = by;
  [screen.window.rootViewController presentViewController:safari animated:NO completion:nil];
  CHECK(until_true(^{ return [by.told containsObject:@"loaded"]; }, 30));
  SAME([by.told componentsJoinedByString:@" "], @"/arrived loaded");
  Web *w = web(nil);
  [w load:at(@"HTTP", @"/first")];
  CHECK(![[w run:@"document.cookie"] containsString:@"way"]);
  [safari dismissViewControllerAnimated:NO completion:nil];
}
static void check_offline(void) {
  Web *w = web(nil);
  [w load:at(@"HTTP", @"/first")];
  CHECK(w.error.code == NSURLErrorNotConnectedToInternet);
  [w html:@"<title>still</title>"];
  SAME(w.view.title, @"still");
}
static void check_without(void) {  // the text view
  Web *w = web(nil);
  [w load:at(@"HTTP", @"/first")];
  SAME(w.order, @"action start response commit finish title first");
  [w load:at(@"ALONE", @"/bad")];
  CHECK(w.error.code == NSURLErrorServerCertificateUntrusted);
}
static Web *liveWeb;
static void start_interactive(void) {
  liveWeb = web(nil);
  liveWeb.view.frame = screen.bounds;
  [liveWeb.view loadHTMLString:
      @"<!DOCTYPE html><meta name=viewport content='width=device-width,initial-scale=1'>"
       "<style>body{margin:0;font-family:sans-serif}input,button{font-size:18px;padding:8px;margin:8px;display:block}#far{margin-top:1200px}</style>"
       "<h1>Interactive Page</h1>"
       "<input id=f placeholder='Your name' oninput='document.getElementById(\"out\").textContent=\"typed:\"+this.value'>"
       "<button id=b onclick='document.getElementById(\"out\").textContent=\"clicked:\"+document.getElementById(\"f\").value'>Go</button>"
       "<p id=out>ready</p>"
       "<button id=far onclick='document.getElementById(\"out\").textContent=\"far-clicked\"'>Deep Button</button>"
       "<script>window.addEventListener('scroll',()=>{document.title='y='+Math.round(scrollY)});</script>"
      baseURL:nil];
  // Reload button outside web view for crash recovery check
  UIButton *reload = [UIButton buttonWithType:UIButtonTypeSystem];
  reload.frame = CGRectMake(screen.bounds.size.width - 110, 4, 100, 32);
  [reload setTitle:@"Recover" forState:UIControlStateNormal];
  [reload addAction:[UIAction actionWithHandler:^(UIAction *a) {
    NSString *msg = [NSString stringWithFormat:@"<p>recovered:%d</p>", liveWeb.ended];
    [liveWeb.view loadHTMLString:msg baseURL:nil];
  }] forControlEvents:UIControlEventTouchUpInside];
  [screen addSubview:reload];
}

@interface Delegate : UIResponder <UIApplicationDelegate>
@property (nonatomic) UIWindow *window;
@end
@implementation Delegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  _window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  _window.rootViewController = [UIViewController new];
  [_window makeKeyAndVisible];
  screen = _window.rootViewController.view;
  NSString *only = env(@"CHECKWEB_ONLY");
  if ([only isEqual:@"interactive"]) {
    start_interactive();
    return YES;
  }
  // Not from the main queue: its blocks do not run while one of them does, and the checks wait in the run loop
  [NSTimer scheduledTimerWithTimeInterval:0 repeats:NO block:^(NSTimer *t) {
    struct { const char *name; void (*check)(void); } all[] = {{"loads", check_loads}, {"site", check_site}, {"refusals", check_refusals}, {"certificates", check_certificates}, {"schemes", check_schemes},
        {"files", check_files}, {"messages", check_messages}, {"windows", check_windows}, {"rest", check_rest}, {"browser", check_browser}, {"offline", check_offline}, {"without", check_without}};
    BOOL plugin = getenv("APKSIM_WEB_PLUGIN") != NULL;
    for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
      if (only.length ? ![[only componentsSeparatedByString:@","] containsObject:@(all[i].name)] : (i == 10 || (i == 11) == plugin)) continue;
      printf("-- %s %.0f s\n", all[i].name, clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9);
      fflush(stdout);
      @autoreleasepool { all[i].check(); }
    }
    printf("DONE %d checks, %d failed\n", checks, failed);
    fflush(stdout);
    exit(failed != 0);
  }];
  return YES;
}
@end
int main(int argc, char *argv[]) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(Delegate.class)); } }
