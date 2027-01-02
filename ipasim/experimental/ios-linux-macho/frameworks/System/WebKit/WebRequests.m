// Every request of the engine, answered by the runner's network as if the app had made it with NSURLSession: App Transport Security, --no-network, the
// proxy, the tap and --ios-ca-cert apply here, once. The engine follows redirections, keeps the cookies and the cache; certificates it leaves to us,
// so a server is trusted by the system's rules or by the view's navigation delegate, and nothing else.
#import "WebEngine_Private.h"
#import "URLSession_Private.h"

// One answer on its way to the engine, which takes APXWEB_WINDOW bytes at a time. Under itself.
@interface APXWebLoad : NSObject {
 @package
  uint64_t number;
  uint32_t view;
  NSString *url;
  BOOL head, answered, ended, held;
  NSURLSessionTask *task;
  APXSchemeTask *scheme;
  NSMutableData *left;
  NSUInteger room;
}
@end
@implementation APXWebLoad
@end

@interface APXWebRequests () <NSURLSessionDataDelegate>
@end
@implementation APXWebRequests {
  __weak APXWebEngine *_engine;
  NSURLSession *_session;
  NSMutableDictionary<NSNumber *, APXWebLoad *> *_loads;  // under self, and what follows too
  uint64_t _partsOf;  // the request that has not come yet, whose body these are
  NSMutableData *_parts;
  BOOL _partsOver;  // there were too many
  NSMutableDictionary<NSNumber *, NSArray *> *_kept;         // view, body
  uint64_t _lastKept;
}
- (instancetype)initWithEngine:(APXWebEngine *)engine {
  if ((self = [super init])) {
    _engine = engine;
    _loads = [NSMutableDictionary dictionary];
    _kept = [NSMutableDictionary dictionary];
  }
  return self;
}
- (APXWebLoad *)_apxLoad:(uint64_t)number { @synchronized(self) { return _loads[@(number)]; } }
- (void)_apxForget:(APXWebLoad *)l { @synchronized(self) { [_loads removeObjectForKey:@(l->number)]; } }
- (NSURLSession *)_apxSession {
  @synchronized(self) {
    if (_session) return _session;
    NSURLSessionConfiguration *c = NSURLSessionConfiguration.defaultSessionConfiguration;
    c.URLCache = nil;
    c.HTTPCookieStorage = nil;
    c.HTTPShouldSetCookies = NO;
    c.protocolClasses = @[];  // an app's NSURLProtocol does not see what its web views load
    NSOperationQueue *q = [NSOperationQueue new];
    q.maxConcurrentOperationCount = 1;
    return _session = [NSURLSession sessionWithConfiguration:c delegate:self delegateQueue:q];
  }
}
- (void)end {
  NSArray *loads;
  @synchronized(self) {
    loads = _loads.allValues;
    [_loads removeAllObjects];
    _parts = nil;
    [_kept removeAllObjects];
    [_session invalidateAndCancel];
    _session = nil;
  }
  for (APXWebLoad *l in loads) [self _apxStopped:l];
}
// Nobody waits for it any more.
- (void)_apxStopped:(APXWebLoad *)l {
  NSURLSessionTask *task;
  APXSchemeTask *scheme;
  @synchronized(l) {
    l->ended = YES;
    l->left = nil;
    task = l->task;
    scheme = l->scheme;
  }
  [task cancel];
  if (scheme) {
    APXWebEngine *e = _engine;
    void (^tell)(void) = ^{
      if (![scheme stop]) return;
      WKWebView *view = [e page:l->view].view;
      [[view.configuration urlSchemeHandlerForURLScheme:scheme.request.URL.scheme] webView:view stopURLSchemeTask:scheme];
    };
    if (NSThread.isMainThread) tell(); else ApxOnMain(tell);
  }
}
- (void)stop:(NSString *)url of:(uint32_t)view {
  NSMutableArray<APXWebLoad *> *loads = [NSMutableArray array];
  @synchronized(self) { for (APXWebLoad *l in _loads.allValues) if (l->view == view && l->scheme && [l->url isEqual:url]) [loads addObject:l]; }
  for (APXWebLoad *l in loads) { [self _apxForget:l]; [self _apxStopped:l]; }
}
- (void)stop:(uint64_t)number {
  APXWebLoad *l = [self _apxLoad:number];
  if (!l) return;
  [self _apxForget:l];
  [self _apxStopped:l];
}

// ---- To the engine ----
- (void)_apxFail:(APXWebLoad *)l code:(NSInteger)code text:(NSString *)text {
  [self _apxForget:l];
  @synchronized(l) { l->ended = YES; l->left = nil; }
  ApxWebOut o = apxweb_begin(APXWEB_FAIL, 0, l->number);
  apxweb_put_u32(&o, (uint32_t)(int32_t)code);
  APXWebPutString(&o, text);
  [_engine send:o];
}
- (void)_apxAnswer:(APXWebLoad *)l response:(NSURLResponse *)response {
  NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
  NSMutableArray<NSString *> *headers = [NSMutableArray array];
  BOOL decoded = NO;
  NSString *cookies = http._apxCookieLines;
  for (NSString *name in http.allHeaderFields) {
    NSString *lower = name.lowercaseString, *value = http.allHeaderFields[name];
    if ([lower isEqual:@"content-encoding"]) decoded = YES;
    // The body comes as it was before it was packed and cut up for the way
    if ([@[@"content-encoding", @"content-length", @"transfer-encoding", @"connection", @"keep-alive", @"proxy-connection"] containsObject:lower]) continue;
    if (cookies && [lower isEqual:@"set-cookie"]) continue;
    [headers addObjectsFromArray:@[name, value]];
  }
  for (NSString *line in [cookies componentsSeparatedByString:@"\n"]) if (line.length) [headers addObjectsFromArray:@[@"Set-Cookie", line]];
  if (![http valueForHTTPHeaderField:@"Content-Type"] && response.MIMEType && !(http && l->task))
    [headers addObjectsFromArray:@[@"Content-Type", response.textEncodingName ? [NSString stringWithFormat:@"%@; charset=%@", response.MIMEType, response.textEncodingName] : response.MIMEType]];
  int64_t length = response.expectedContentLength;
  ApxWebOut o = apxweb_begin(APXWEB_RESPOND, 0, l->number);
  apxweb_put_u32(&o, http ? (uint32_t)http.statusCode : 200);
  APXWebPutString(&o, http ? [NSHTTPURLResponse localizedStringForStatusCode:http.statusCode] : @"OK");
  APXWebPutList(&o, headers);
  apxweb_put_u64(&o, length < 0 || decoded || l->head ? ~0ull : (uint64_t)length);
  @synchronized(l) { l->answered = YES; }
  [_engine send:o];
}
// Sends what the engine has room for. The rest waits, and a transfer that is not the app's own waits with it.
- (void)_apxFlow:(APXWebLoad *)l {
  BOOL over = NO;
  @synchronized(l) {
    while (l->left.length && l->room) {
      NSUInteger n = MIN(MIN(l->left.length, l->room), 256u << 10);
      ApxWebOut o = apxweb_begin(APXWEB_DATA, 0, l->number);
      apxweb_put_bytes(&o, l->left.bytes, n);
      [_engine send:o];
      [l->left replaceBytesInRange:NSMakeRange(0, n) withBytes:NULL length:0];
      l->room -= n;
    }
    BOOL wait = l->left.length != 0;
    if (l->ended && !wait) over = YES;
    else if (l->task && !l->ended && wait != l->held) {
      l->held = wait;
      if (wait) [l->task suspend]; else [l->task resume];
    }
  }
  if (!over) return;
  @synchronized(self) {
    if (!_loads[@(l->number)]) return;
    [_loads removeObjectForKey:@(l->number)];
  }
  [_engine send:apxweb_begin(APXWEB_END, 0, l->number)];
}
- (void)_apxGot:(APXWebLoad *)l data:(NSData *)data {
  @synchronized(l) {
    if (l->ended) return;
    if (!l->left) l->left = [NSMutableData data];
    [l->left appendData:data];
  }
  [self _apxFlow:l];
}
- (void)_apxDone:(APXWebLoad *)l { @synchronized(l) { l->ended = YES; } [self _apxFlow:l]; }
- (void)taken:(uint32_t)bytes of:(uint64_t)number {
  APXWebLoad *l = [self _apxLoad:number];
  if (!l) return;
  @synchronized(l) { l->room = MIN(l->room + bytes, (NSUInteger)APXWEB_WINDOW); }
  [self _apxFlow:l];
}

// ---- From the engine ----
static BOOL is_http_token(NSString *s) {
  if (!s.length || s.length > 1024) return NO;
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (c <= 0x20 || c >= 0x7f || strchr("()<>@,;:\\\"/[]?={}", (char)c)) return NO;
  }
  return YES;
}
static BOOL has_crlf(NSString *s) {
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (c == '\r' || c == '\n' || (c < 0x20 && c != '\t') || c == 0x7f) return YES;
  }
  return NO;
}
- (void)part:(uint64_t)number in:(ApxWebIn)in {
  ApxWebText part = apxweb_text(&in);
  @synchronized(self) {
    // The parts of one body come one behind the other. Those of another request are of one that was given up: it does not come any more.
    if (!_parts || _partsOf != number) _parts = [NSMutableData data], _partsOf = number, _partsOver = NO;
    if (_partsOver || _parts.length + part.n > APXWEB_UPLOAD) _partsOver = YES, _parts.length = 0;
    else [_parts appendBytes:part.p length:part.n];
  }
}
// The oldest go when there are too many: going back to a page that was made from one fails then.
- (uint64_t)keep:(NSData *)body of:(uint32_t)view {
  if (body.length > APXWEB_WHOLE) return 0;
  @synchronized(self) {
    NSUInteger all = body.length;
    for (NSArray *k in _kept.allValues) all += [k[1] length];
    for (NSNumber *n in [_kept.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
      if (all <= APXWEB_WHOLE) break;
      all -= [_kept[n][1] length];
      [_kept removeObjectForKey:n];
    }
    _kept[@(++_lastKept)] = @[@(view), [body copy]];
    return _lastKept;
  }
}
- (void)forgetKeptOf:(uint32_t)view {
  @synchronized(self) { for (NSNumber *n in _kept.allKeys) if ([_kept[n][0] unsignedIntValue] == view) [_kept removeObjectForKey:n]; }
}
- (void)begin:(uint64_t)number view:(uint32_t)view in:(ApxWebIn)in {
  APXWebLoad *l = [APXWebLoad new];
  l->number = number;
  l->view = view;
  l->room = APXWEB_WINDOW;
  NSString *scheme = APXWebString(&in).lowercaseString, *method = APXWebString(&in);
  l->url = APXWebString(&in);
  l->head = [method isEqual:@"HEAD"];
  NSURL *url = [NSURL URLWithString:l->url];
  BOOL duplicate = NO, full = NO, over = NO;
  NSMutableData *parts;
  @synchronized(self) {
    if (_parts && _partsOf == number) parts = _parts, over = _partsOver;
    _parts = nil;
    if (_loads[@(number)]) duplicate = YES;
    else if (_loads.count >= 512) full = YES;
    else _loads[@(number)] = l;
  }
  if (duplicate) return;
  if (full) { [self _apxFail:l code:NSURLErrorCannotConnectToHost text:@"too many requests"]; return; }
  if (!url || !is_http_token(method)) { [self _apxFail:l code:NSURLErrorBadURL text:@"bad URL"]; return; }
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
  r.HTTPMethod = method;
  r.HTTPShouldHandleCookies = NO;
  uint32_t headers = apxweb_u32(&in) / 2;
  while (headers--) {
    NSString *name = APXWebString(&in), *value = APXWebString(&in);
    if (!is_http_token(name) || has_crlf(value)) continue;
    // What packs and cuts up is between the runner and the server
    if (![@[@"accept-encoding", @"host", @"connection", @"proxy-connection", @"content-length", @"transfer-encoding"] containsObject:name.lowercaseString]) [r addValue:value forHTTPHeaderField:name];
  }
  ApxWebText body = apxweb_text(&in);
  if (over || parts.length + body.n > APXWEB_UPLOAD) { [self _apxFail:l code:NSURLErrorDataLengthExceedsMaximum text:@"the body is too long"]; return; }
  [parts appendBytes:body.p length:body.n];
  if (parts || body.n) r.HTTPBody = parts ?: [NSData dataWithBytes:body.p length:body.n];
  BOOL own = apxweb_u32(&in) != 0;
  uint64_t kept = apxweb_u64(&in);
  if (kept) {
    @synchronized(self) { r.HTTPBody = _kept[@(kept)][1]; }
    if (!r.HTTPBody) { [self _apxFail:l code:NSURLErrorRequestBodyStreamExhausted text:@"request body stream exhausted"]; return; }
  }
  if (own) { ApxOnMain(^{ [self _apxStart:l scheme:r]; }); return; }
  NSString *urlScheme = url.scheme.lowercaseString;
  if ((![urlScheme isEqual:@"http"] && ![urlScheme isEqual:@"https"]) || ![urlScheme isEqual:scheme]) { [self _apxFail:l code:NSURLErrorUnsupportedURL text:@"unsupported URL"]; return; }
  [NSURLProtocol setProperty:@YES forKey:APXWebContent inRequest:r];
  NSURLSessionDataTask *t = [[self _apxSession] dataTaskWithRequest:r];
  t.taskDescription = @(number).stringValue;
  t.delegate = [_engine pageOfRequest:l->view].trust;  // without a view, nobody lets in what the system refuses
  @synchronized(l) {
    if (l->ended) return;
    l->task = t;
  }
  [t _apxResume];
}
// The request of an app's own scheme, for its handler. Only for the view that asked, whose page may do what this app lets it.
- (void)_apxStart:(APXWebLoad *)l scheme:(NSURLRequest *)request {
  @synchronized(l) { if (l->ended) return; }
  WKWebView *view = [_engine page:l->view].view;
  NSString *scheme = request.URL.scheme;
  id<WKURLSchemeHandler> handler = [view.configuration urlSchemeHandlerForURLScheme:scheme] ?: [view.configuration urlSchemeHandlerForURLScheme:scheme.lowercaseString];
  if (!handler) { [self _apxFail:l code:NSURLErrorUnsupportedURL text:@"unsupported URL"]; return; }
  __weak APXWebRequests *weak = self;
  __weak APXWebPage *page = [_engine page:l->view];
  APXSchemeTask *task = [[APXSchemeTask alloc] initWithRequest:request steps:^(NSURLResponse *response, NSData *data, NSError *error, BOOL ended) {
    APXWebRequests *s = weak;
    if (response) { [page answered:response error:nil url:l->url]; [s _apxAnswer:l response:response]; }
    else if (data) [s _apxGot:l data:data];
    else if (error) { [page answered:nil error:error url:l->url]; [s _apxFail:l code:[error.domain isEqual:NSURLErrorDomain] ? error.code : NSURLErrorUnknown text:error.localizedDescription]; }
    else if (ended) [s _apxDone:l];
  }];
  @synchronized(l) {
    if (l->ended) return;
    l->scheme = task;
  }
  [handler webView:view startURLSchemeTask:task];
}

// ---- NSURLSession ----
- (APXWebLoad *)_apxOf:(NSURLSessionTask *)task { return [self _apxLoad:strtoull(task.taskDescription.UTF8String, NULL, 10)]; }
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))completion { completion(nil); }  // the engine goes there itself
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
  APXWebLoad *l = [self _apxOf:task];
  if (l) {
    [[_engine pageOfRequest:l->view] answered:response error:nil url:l->url];
    [self _apxAnswer:l response:response];
  }
  completion(l ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
  APXWebLoad *l = [self _apxOf:task];
  if (l) [self _apxGot:l data:data];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
  APXWebLoad *l = [self _apxOf:task];
  if (!l) return;
  if (!error) { [self _apxDone:l]; return; }
  [[_engine pageOfRequest:l->view] answered:nil error:error url:l->url];
  [self _apxFail:l code:[error.domain isEqual:NSURLErrorDomain] ? error.code : NSURLErrorUnknown text:error.localizedDescription];
}
@end
