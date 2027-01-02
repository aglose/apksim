// Pages of the app's own schemes: WKURLSchemeHandler and its tasks.
#import "Check.h"

@interface Pages : NSObject <WKURLSchemeHandler, WKNavigationDelegate>
@property (nonatomic) NSMutableArray<NSString *> *log;
@property (nonatomic) NSMutableArray<id<WKURLSchemeTask>> *open;  // that are not answered yet
@end
@implementation Pages
- (instancetype)init {
  if ((self = [super init])) { _log = [NSMutableArray array]; _open = [NSMutableArray array]; }
  return self;
}
static BOOL raises(void (^f)(void)) { @try { f(); } @catch (NSException *e) { return YES; } return NO; }
static NSURLResponse *html(NSURL *url) { return [[NSURLResponse alloc] initWithURL:url MIMEType:@"text/html" expectedContentLength:-1 textEncodingName:@"utf-8"]; }
static NSData *bytes(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
- (void)webView:(WKWebView *)web startURLSchemeTask:(id<WKURLSchemeTask>)task {
  NSURL *url = task.request.URL;
  [_log addObject:[@"start " stringByAppendingString:url.path]];
  if ([url.path isEqual:@"/slow"]) [_open addObject:task];
  else if ([url.path isEqual:@"/error"]) [task didFailWithError:[NSError errorWithDomain:@"Mine" code:7 userInfo:@{NSLocalizedDescriptionKey: @"none of that name"}]];
  else if ([url.path isEqual:@"/data"]) {
    [task didReceiveResponse:[[NSURLResponse alloc] initWithURL:url MIMEType:@"application/x-other" expectedContentLength:0 textEncodingName:nil]];
    [task didFinish];
  } else {
    CHECK(raises(^{ [task didReceiveData:bytes(@"x")]; }) && raises(^{ [task didFinish]; }));  // before a response
    dispatch_async(dispatch_get_global_queue(0, 0), ^{  // where an app reads its files
      [task didReceiveResponse:html(url)];
      [task didReceiveData:bytes(@"<title>Of the app</title><p>First gr")];
      [task didReceiveData:bytes(@"\u00fc\u00dfe</p>")];
      [task didFinish];
      CHECK(raises(^{ [task didFinish]; }) && raises(^{ [task didReceiveData:bytes(@"x")]; }) && raises(^{ [task didReceiveResponse:html(url)]; }) &&
            raises(^{ [task didFailWithError:[NSError errorWithDomain:@"Mine" code:1 userInfo:nil]]; }));
    });
  }
}
- (void)webView:(WKWebView *)web stopURLSchemeTask:(id<WKURLSchemeTask>)task {
  [_log addObject:[@"stop " stringByAppendingString:task.request.URL.path]];
  [_open removeObject:task];
  CHECK(raises(^{ [task didReceiveResponse:html(task.request.URL)]; }) && raises(^{ [task didFailWithError:[NSError errorWithDomain:@"Mine" code:1 userInfo:nil]]; }));
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
  [_log addObject:[@"asked " stringByAppendingString:action.request.URL.path]];
  decide(WKNavigationActionPolicyAllow);
}
- (void)webView:(WKWebView *)web didCommitNavigation:(WKNavigation *)navigation { [_log addObject:@"commit"]; }
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation { [_log addObject:@"finish"]; }
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  [_log addObject:[NSString stringWithFormat:@"fail %@ %d", error.domain, (int)error.code]];
}
- (NSString *)after:(void (^)(void))work until:(NSString *)last {
  [_log removeAllObjects];
  work();
  wait_for(^{ return [self->_log.lastObject isEqual:last]; });
  return [_log componentsJoinedByString:@", "];
}
@end

void check_schemes(void) {
  Pages *pages = [Pages new];
  WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
  [configuration setURLSchemeHandler:pages forURLScheme:@"apx-page"];
  CHECK([configuration urlSchemeHandlerForURLScheme:@"apx-page"] == pages && ![configuration urlSchemeHandlerForURLScheme:@"other"] && ![configuration urlSchemeHandlerForURLScheme:@""]);
  for (NSString *wrong in @[@"https", @"about", @"", @"1a", @"a b", @"\u00fc", @"apx-page"])
    CHECK(raises(^{ [configuration setURLSchemeHandler:pages forURLScheme:wrong]; }));
  WKWebView *web = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 300, 400) configuration:configuration];
  CHECK([web.configuration urlSchemeHandlerForURLScheme:@"apx-page"] == pages);
  web.navigationDelegate = pages;
  void (^load)(NSString *) = ^(NSString *path) { [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[@"apx-page://host" stringByAppendingString:path]]]]; };

  CHECK([[pages after:^{ load(@"/one"); } until:@"finish"] isEqual:@"asked /one, start /one, commit, finish"]);
  CHECK([web.title isEqual:@"Of the app"] && [web.URL.absoluteString isEqual:@"apx-page://host/one"] && !web.loading);
  __block id text;
  [web evaluateJavaScript:@"location.protocol + document.body.innerText.trim()" completionHandler:^(id value, NSError *error) { text = value ?: error; }];
  wait_for(^{ return (BOOL)(text != nil); });
  CHECK([text isEqual:@"apx-page:First gr\u00fc\u00dfe"]);
  CHECK([[pages after:^{ [web reload]; } until:@"finish"] isEqual:@"asked /one, start /one, commit, finish"]);
  CHECK([[pages after:^{ load(@"/error"); } until:@"fail Mine 7"] isEqual:@"asked /error, start /error, fail Mine 7"] && [web.URL.path isEqual:@"/one"]);
  CHECK([[pages after:^{ load(@"/data"); } until:@"fail WebKitErrorDomain 102"] isEqual:@"asked /data, start /data, fail WebKitErrorDomain 102"]);

  // What is not needed any more is stopped, and can say nothing after that.
  [pages after:^{ load(@"/slow"); } until:@"start /slow"];
  CHECK([[pages after:^{ load(@"/two"); } until:@"finish"] isEqual:@"stop /slow, fail NSURLErrorDomain -999, asked /two, start /two, commit, finish"] && !pages.open.count);
  [pages after:^{ load(@"/slow"); } until:@"start /slow"];
  CHECK([[pages after:^{ [web stopLoading]; } until:@"fail NSURLErrorDomain -999"] isEqual:@"stop /slow, fail NSURLErrorDomain -999"]);
  // A view that is gone waits for nothing.
  __weak WKWebView *weak;
  @autoreleasepool {
    WKWebView *other = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
    weak = other;
    [pages after:^{ [other loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"apx-page://host/slow"]]]; } until:@"start /slow"];
  }
  wait_for(^{ return (BOOL)(weak == nil); });
  id<WKURLSchemeTask> task = pages.open.firstObject;
  CHECK(!weak && task && !raises(^{ [task didReceiveResponse:html(task.request.URL)]; [task didFinish]; }));
  // A scheme of nobody's.
  CHECK([[pages after:^{ [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@"apx-none://x/y"]]]; } until:@"fail NSURLErrorDomain -1002"] isEqual:@"asked /y, fail NSURLErrorDomain -1002"]);
}
