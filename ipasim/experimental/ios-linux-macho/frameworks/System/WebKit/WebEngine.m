// The engine's program as the web views see it: its messages in order on the main thread, questions with their answers, cookies and what sites keep.
#import "WebEngine_Private.h"
#include <pthread.h>

// ---- Values and texts ----
NSString *APXWebString(ApxWebIn *in) {
  ApxWebText t = apxweb_text(in);
  return [[NSString alloc] initWithBytes:t.p length:t.n encoding:NSUTF8StringEncoding] ?: @"";
}
id APXWebValue(ApxWebIn *in) {
  switch (apxweb_u8(in)) {
    case APXWEB_NULL: return NSNull.null;
    case APXWEB_FALSE: return @NO;
    case APXWEB_TRUE: return @YES;
    case APXWEB_NUMBER: return @(apxweb_f64(in));
    case APXWEB_DATE: return [NSDate dateWithTimeIntervalSince1970:apxweb_f64(in) / 1000];
    case APXWEB_TEXT_: return APXWebString(in);
    case APXWEB_ARRAY: {
      NSMutableArray *a = [NSMutableArray array];
      for (uint32_t n = apxweb_u32(in); n && !in->bad; n--) [a addObject:APXWebValue(in) ?: NSNull.null];
      return a;
    }
    case APXWEB_DICTIONARY: {
      NSMutableDictionary *d = [NSMutableDictionary dictionary];
      for (uint32_t n = apxweb_u32(in); n && !in->bad; n--) {
        NSString *name = APXWebString(in);
        d[name] = APXWebValue(in) ?: NSNull.null;
      }
      return d;
    }
  }
  return nil;
}
void APXWebPutString(ApxWebOut *o, NSString *s) {
  NSMutableData *d = [[s ?: @"" dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES] mutableCopy];
  char *bytes = d.mutableBytes;  // a zero byte has no place in a text of the protocol; a value's text is put by put_text
  for (NSUInteger i = 0; i < d.length; i++) if (!bytes[i]) bytes[i] = ' ';
  apxweb_put_bytes(o, d.bytes, d.length);
}
static void put_text(ApxWebOut *o, NSString *s) {
  NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
  apxweb_put_bytes(o, d.bytes, d.length);
}
static BOOL put_value(ApxWebOut *o, id value, int depth) {
  if (depth > APXWEB_DEPTH) return NO;
  if (!value) apxweb_put_u8(o, APXWEB_UNDEFINED);
  else if (value == NSNull.null) apxweb_put_u8(o, APXWEB_NULL);
  else if ([value isKindOfClass:NSNumber.class]) {
    if (CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) apxweb_put_u8(o, [value boolValue] ? APXWEB_TRUE : APXWEB_FALSE);
    else { apxweb_put_u8(o, APXWEB_NUMBER); apxweb_put_f64(o, [value doubleValue]); }
  } else if ([value isKindOfClass:NSString.class]) { apxweb_put_u8(o, APXWEB_TEXT_); put_text(o, value); }
  else if ([value isKindOfClass:NSDate.class]) { apxweb_put_u8(o, APXWEB_DATE); apxweb_put_f64(o, [value timeIntervalSince1970] * 1000); }
  else if ([value isKindOfClass:NSArray.class]) {
    apxweb_put_u8(o, APXWEB_ARRAY);
    apxweb_put_u32(o, (uint32_t)[value count]);
    for (id item in value) if (!put_value(o, item, depth + 1)) return NO;
  } else if ([value isKindOfClass:NSDictionary.class]) {
    apxweb_put_u8(o, APXWEB_DICTIONARY);
    apxweb_put_u32(o, (uint32_t)[value count]);
    for (id key in value) {
      if (![key isKindOfClass:NSString.class]) return NO;
      put_text(o, key);
      if (!put_value(o, value[key], depth + 1)) return NO;
    }
  } else return NO;
  return YES;
}
BOOL APXWebPutValue(ApxWebOut *o, id value) {
  size_t n = o->n;
  if (put_value(o, value, 0)) return YES;
  o->n = n;
  apxweb_put_u8(o, APXWEB_UNDEFINED);
  return NO;
}
void APXWebPutList(ApxWebOut *o, NSArray<NSString *> *list) {
  apxweb_put_u32(o, (uint32_t)list.count);
  for (NSString *s in list) APXWebPutString(o, s);
}
NSError *APXWebError(NSString *domain, NSInteger code, NSString *why, NSURL *url) {
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  info[NSLocalizedDescriptionKey] = why;
  info[NSURLErrorFailingURLErrorKey] = url;
  info[NSURLErrorFailingURLStringErrorKey] = url.absoluteString;
  return [NSError errorWithDomain:domain code:code userInfo:info];
}

@interface APXWebSaid : NSObject { @package int op; uint32_t view; uint64_t number; NSData *fields; }
@end
@implementation APXWebSaid
@end

@implementation APXWebEngine {
  ApxWeb *_web;  // under self
  __weak WKWebsiteDataStore *_store;
  BOOL _persistent, _quits;
  APXWebRequests *_requests;
  NSMapTable<NSNumber *, APXWebPage *> *_pages;  // weak
  NSMutableSet<NSString *> *_schemes;
  uint32_t _lastPage;
  uint64_t _lastQuestion;
  NSMutableDictionary<NSNumber *, NSArray *> *_answers;  // [page, block]
  pthread_mutex_t _lock;  // of what follows
  pthread_cond_t _came;
  NSMutableArray<APXWebSaid *> *_said;
  BOOL _drains;
  id _idle;
}
+ (BOOL)there { return apx_web_there(); }
+ (APXWebEngine *)engineOf:(WKWebsiteDataStore *)store schemes:(NSArray<NSString *> *)schemes {
  APXWebEngine *e = store._apxEngine;
  if (!e.runs) {
    e = store._apxEngine = [[self alloc] initWithStore:store schemes:schemes];
    for (NSHTTPCookie *cookie in store._apxKept) [e setCookie:cookie done:nil];
    store._apxKept = nil;
  } else [e addSchemes:schemes];
  return e;
}
static void said(void *ctx, int op, uint32_t view, uint64_t number, const uint8_t *fields, size_t n) {
  @autoreleasepool {
    APXWebEngine *e = (__bridge APXWebEngine *)ctx;
    ApxWebIn in = {fields, fields + n, false};
    // The network does not wait for the app's main thread
    if (op == APXWEB_TAKEN) { [e->_requests taken:apxweb_u32(&in) of:number]; return; }
    if (op == APXWEB_REQUEST_STOP) { [e->_requests stop:number]; return; }
    if (op == APXWEB_BODY) { [e->_requests part:number in:in]; return; }
    if (op == APXWEB_REQUEST) { [e->_requests begin:number view:view in:in]; return; }
    APXWebSaid *s = [APXWebSaid new];
    s->op = op; s->view = view; s->number = number;
    s->fields = [NSData dataWithBytes:fields length:n];
    pthread_mutex_lock(&e->_lock);
    [e->_said addObject:s];
    BOOL drains = e->_drains;
    e->_drains = YES;
    pthread_cond_signal(&e->_came);
    pthread_mutex_unlock(&e->_lock);
    if (!drains) ApxOnMain(^{ [e _apxDrain]; });
    if (!op) { [e->_requests end]; CFRelease(ctx); }
  }
}
NSString *APXWebPhoneAgent(void) {
  UIDevice *d = UIDevice.currentDevice;
  NSString *version = [d.systemVersion stringByReplacingOccurrencesOfString:@"." withString:@"_"];
  BOOL pad = d.userInterfaceIdiom == UIUserInterfaceIdiomPad;
  return [NSString stringWithFormat:@"Mozilla/5.0 (%@; CPU %@OS %@ like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148", pad ? @"iPad" : @"iPhone", pad ? @"" : @"iPhone ", version];
}
static NSArray<NSString *> *own_folders(void) {
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *folder in @[@(apx_param("dataDir") ?: ""), NSBundle.mainBundle.bundlePath]) if (folder.length) [all addObject:folder.stringByResolvingSymlinksInPath];
  return all;
}
static BOOL is_in(NSString *path, NSString *folder) {
  if (!path.length || !folder.length) return NO;
  return [path isEqual:folder] || [path hasPrefix:[folder hasSuffix:@"/"] ? folder : [folder stringByAppendingString:@"/"]];
}
- (NSString *)folder:(NSString *)folder of:(NSString *)file {
  if (!folder.length || !file.length) return nil;
  folder = folder.stringByResolvingSymlinksInPath;
  file = file.stringByResolvingSymlinksInPath;
  for (NSString *own in own_folders()) if (is_in(file, own) && is_in(file, folder)) return is_in(folder, own) ? folder : own;  // "/" is often said
  return nil;
}
static BOOL engine_scheme(NSString *s) {
  static NSSet *reserved;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ reserved = [NSSet setWithArray:@[@"http", @"https", @"ws", @"wss", @"file", @"ftp", @"data", @"blob", @"about", @"javascript", @"resource", @"webkit"]]; });
  if (!s.length || [reserved containsObject:s]) return NO;
  return [s rangeOfString:@"^[a-z][a-z0-9+.-]*$" options:NSRegularExpressionSearch].length == s.length;
}
- (instancetype)initWithStore:(WKWebsiteDataStore *)store schemes:(NSArray<NSString *> *)schemes {
  if (!(self = [super init])) return nil;
  pthread_mutex_init(&_lock, NULL);
  pthread_cond_init(&_came, NULL);
  _store = store;
  _persistent = store.persistent;
  _requests = [[APXWebRequests alloc] initWithEngine:self];
  _pages = [NSMapTable strongToWeakObjectsMapTable];
  _answers = [NSMutableDictionary dictionary];
  _said = [NSMutableArray array];
  NSMutableArray<NSString *> *clean = [NSMutableArray array];
  for (NSString *raw in schemes) {
    NSString *s = raw.lowercaseString;
    if (engine_scheme(s) && ![clean containsObject:s]) [clean addObject:s];
  }
  _schemes = [NSMutableSet setWithArray:clean];
  NSMutableArray<NSString *> *arguments = [NSMutableArray array];
  NSString *data = @(apx_param("dataDir") ?: "");
  if (_persistent && data.length) {
    NSString *folder = [data stringByAppendingPathComponent:@"Library/WebKit"];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    [arguments addObjectsFromArray:@[@"--storage", folder]];
  }
  for (NSString *folder in own_folders()) [arguments addObjectsFromArray:@[@"--read", folder]];
  const char *a[8] = {NULL}, *languages[16] = {NULL}, **names = calloc(clean.count + 1, sizeof *names);
  for (NSUInteger i = 0; i < MIN(arguments.count, 7u); i++) a[i] = arguments[i].fileSystemRepresentation;
  NSArray *preferred = NSLocale.preferredLanguages;
  for (NSUInteger i = 0; i < MIN(preferred.count, 15u); i++) languages[i] = [preferred[i] UTF8String];
  for (NSUInteger i = 0; i < clean.count; i++) names[i] = clean[i].UTF8String;
  void *ctx = (void *)CFBridgingRetain(self);
  _web = apx_web_start(a, APXWebPhoneAgent().UTF8String, languages, names, said, ctx);
  free(names);
  if (!_web) CFRelease(ctx);
  [self _apxRest];
  return self;
}
- (void)dealloc {
  pthread_mutex_destroy(&_lock);
  pthread_cond_destroy(&_came);
}
- (BOOL)runs { @synchronized(self) { return _web != NULL && !_quits; } }
- (void)addSchemes:(NSArray<NSString *> *)schemes {
  NSMutableArray *more = [NSMutableArray array];
  for (NSString *raw in schemes) {
    NSString *s = raw.lowercaseString;
    if (engine_scheme(s) && ![_schemes containsObject:s]) { [_schemes addObject:s]; [more addObject:s]; }
  }
  if (!more.count) return;
  ApxWebOut o = apxweb_begin(APXWEB_SCHEMES, 0, 0);
  APXWebPutList(&o, more);
  [self send:o];
}
- (void)send:(ApxWebOut)o {
  @synchronized(self) {
    if (_web && !_quits) apx_web_send(_web, o.p, o.n);
    else free(o.p);
  }
}
- (void)size:(CGSize)size scale:(CGFloat)scale of:(uint32_t)page {
  if (!isfinite(size.width) || !isfinite(size.height)) return;
  if (!isfinite(scale) || scale <= 0) scale = 1;
  uint32_t most = (uint32_t)(APXWEB_PIXELS / scale);
  @synchronized(self) {
    if (_web) apx_web_size(_web, page, (uint32_t)MIN(MAX(size.width, 1), most), (uint32_t)MIN(MAX(size.height, 1), most), scale);
  }
}
- (BOOL)picture:(ApxWebPicture *)picture of:(uint32_t)page {
  @synchronized(self) { return _web && apx_web_picture(_web, page, picture); }
}

// ---- Pages, and how long the program is needed ----
- (uint32_t)addPage:(APXWebPage *)page {
  ApxCancel(_idle);
  _idle = nil;
  @synchronized(_pages) { [_pages setObject:page forKey:@(++_lastPage)]; }
  return _lastPage;
}
- (APXWebPage *)page:(uint32_t)number { @synchronized(_pages) { return [_pages objectForKey:@(number)]; } }
- (APXWebPage *)pageOfRequest:(uint32_t)number { return [self page:number]; }
- (void)removePage:(uint32_t)number {
  @synchronized(_pages) { [_pages removeObjectForKey:@(number)]; }
  [_requests forgetKeptOf:number];
  for (NSNumber *question in _answers.allKeys) if ([_answers[question][0] unsignedIntValue] == number) [self _apxAnswer:question.unsignedLongLongValue in:NULL];
  [self _apxRest];
}
// It ends some time after its last view: apps close one and open another. What a store in memory holds would be gone with it, so that one goes on until its store goes.
- (void)_apxRest {
  if (!_persistent || _idle) return;
  __weak APXWebEngine *weak = self;
  _idle = ApxAfter(3, ^{ [weak _apxIdle]; });
}
- (BOOL)_apxHasPages { @synchronized(_pages) { return _pages.objectEnumerator.allObjects.count != 0; } }
- (void)_apxIdle {
  _idle = nil;
  if ([self _apxHasPages] || !self.runs) return;
  if (_answers.count) { [self _apxRest]; return; }
  // The cookies of the session live as long as the app
  __weak APXWebEngine *weak = self;
  [self cookies:^(NSArray<NSHTTPCookie *> *all) {
    APXWebEngine *e = weak;
    if (!e || [e _apxHasPages]) return;
    e->_store._apxKept = [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSHTTPCookie *c, id b) { return c.sessionOnly; }]];
    [e _apxQuit];
  }];
}
- (void)stop:(NSString *)url of:(uint32_t)page { [_requests stop:url of:page]; }
- (uint64_t)keep:(NSData *)body of:(uint32_t)page { return [_requests keep:body of:page]; }
- (void)storeGone { [self _apxQuit]; }
- (void)_apxQuit {
  @synchronized(self) {
    if (!_web || _quits) return;
    _quits = YES;
    apx_web_stop(_web);
    _web = NULL;
  }
  if (_store._apxEngine == self) _store._apxEngine = nil;
}

// ---- Messages ----
- (void)ask:(ApxWebOut (^)(uint64_t))message page:(uint32_t)page answer:(APXWebAnswer)answer {
  uint64_t number = ++_lastQuestion;
  _answers[@(number)] = @[@(page), [answer copy]];
  ApxWebOut o = message(number);
  if (o.n - 4 > APXWEB_LIMIT || !self.runs) {
    free(o.p);
    ApxOnMain(^{ [self _apxAnswer:number in:NULL]; });
    return;
  }
  [self send:o];
}
- (BOOL)_apxAnswer:(uint64_t)number in:(ApxWebIn *)in {
  NSArray *waiting = _answers[@(number)];
  if (!waiting) return NO;
  [_answers removeObjectForKey:@(number)];
  ((APXWebAnswer)waiting[1])(in);
  return YES;
}
- (void)_apxHear:(APXWebSaid *)s {
  ApxWebIn in = {s->fields.bytes, (const uint8_t *)s->fields.bytes + s->fields.length, false};
  switch (s->op) {
    case 0: [self _apxOver:s->number != 0]; return;
    case APXWEB_RESULT: case APXWEB_HISTORY_IS: case APXWEB_FENCED: [self _apxAnswer:s->number in:&in]; return;
    case APXWEB_ERROR: if (s->number) [self _apxAnswer:s->number in:NULL]; return;
    case APXWEB_COOKIES_CHANGED: [_store.httpCookieStore _apxChanged]; return;
  }
  if (s->view) [[self page:s->view] said:s->op number:s->number in:&in];
}
// One at a time, and the turn for the next is asked for before: an app may run the run loop in a delegate method, and expects that all else goes on.
- (void)_apxDrain {
  pthread_mutex_lock(&_lock);
  APXWebSaid *s = _said.firstObject;
  if (s) [_said removeObjectAtIndex:0];
  BOOL more = _drains = _said.count != 0;
  pthread_mutex_unlock(&_lock);
  if (more) ApxOnMain(^{ [self _apxDrain]; });
  if (s) [self _apxHear:s];
}
- (BOOL)_apxNeeds:(APXWebSaid *)s {  // does a script that is waited for need this to go on?
  switch (s->op) {
    case 0: case APXWEB_RESULT: case APXWEB_ERROR: case APXWEB_HISTORY_IS: case APXWEB_FENCED: case APXWEB_DIALOG: case APXWEB_ENDED: return YES;
    case APXWEB_POLICY: { uint32_t kind; memcpy(&kind, s->fields.bytes, 4); return kind == APXWEB_POLICY_OPEN; }
  }
  return s->view && [self page:s->view].blanks;
}
- (void)waitUntil:(BOOL (^)(void))done { [self waitUntil:done seconds:30]; }
- (void)waitUntil:(BOOL (^)(void))done seconds:(NSTimeInterval)seconds {
  double limit = apx_now() + seconds;
  while (!done() && apx_now() < limit) {
    APXWebSaid *next = nil;
    BOOL stop = NO;
    pthread_mutex_lock(&_lock);
    for (APXWebSaid *s in _said) if ([self _apxNeeds:s]) { next = s; break; }
    if (next) [_said removeObjectIdenticalTo:next];
    else if (!self.runs) stop = YES;
    else {
      double end = [NSDate dateWithTimeIntervalSinceNow:limit - apx_now()].timeIntervalSince1970;
      time_t sec = (time_t)end;
      long nsec = (long)((end - (double)sec) * 1e9);
      struct timespec t = {sec, nsec < 0 ? 0 : nsec > 999999999 ? 999999999 : nsec};
      pthread_cond_timedwait(&_came, &_lock, &t);
    }
    pthread_mutex_unlock(&_lock);
    if (next) [self _apxHear:next];
    else if (stop) break;
  }
}
- (void)_apxOver:(BOOL)asked {
  BOOL first;
  @synchronized(self) {
    first = _web != NULL;
    if (_web) apx_web_stop(_web);
    _web = NULL;
  }
  WKWebsiteDataStore *store = _store;
  if (first && store._apxEngine == self) store._apxEngine = nil;
  for (NSNumber *question in _answers.allKeys) [self _apxAnswer:question.unsignedLongLongValue in:NULL];
  NSArray *pages;
  @synchronized(_pages) {
    pages = _pages.objectEnumerator.allObjects;
    [_pages removeAllObjects];
  }
  for (APXWebPage *page in pages) [page engineEnded:asked];
}

// ---- Cookies and what sites keep ----
static BOOL fine(ApxWebIn *in) { return in && apxweb_u32(in) == APXWEB_RESULT_VALUE; }
- (void)cookies:(void (^)(NSArray<NSHTTPCookie *> *))done {
  [self ask:^(uint64_t n) { return apxweb_begin(APXWEB_COOKIES, 0, n); } page:0 answer:^(ApxWebIn *in) {
    NSMutableArray *all = [NSMutableArray array];
    id raw = fine(in) ? APXWebValue(in) : nil;
    for (id item in [raw isKindOfClass:NSArray.class] ? raw : @[]) {
      if (![item isKindOfClass:NSDictionary.class]) continue;
      NSDictionary *d = item;
      if (![d[@"name"] isKindOfClass:NSString.class] || ![d[@"value"] isKindOfClass:NSString.class] ||
          ![d[@"domain"] isKindOfClass:NSString.class] || ![d[@"path"] isKindOfClass:NSString.class]) continue;
      NSMutableDictionary *p = [NSMutableDictionary dictionary];
      p[NSHTTPCookieName] = d[@"name"]; p[NSHTTPCookieValue] = d[@"value"]; p[NSHTTPCookieDomain] = d[@"domain"]; p[NSHTTPCookiePath] = d[@"path"];
      if ([d[@"expires"] isKindOfClass:NSNumber.class] && [d[@"expires"] doubleValue] > 0) p[NSHTTPCookieExpires] = [NSDate dateWithTimeIntervalSince1970:[d[@"expires"] doubleValue]];
      if ([d[@"secure"] isKindOfClass:NSNumber.class] && [d[@"secure"] boolValue]) p[NSHTTPCookieSecure] = @"TRUE";
      if ([d[@"httpOnly"] isKindOfClass:NSNumber.class] && [d[@"httpOnly"] boolValue]) p[@"HttpOnly"] = @"TRUE";
      NSString *site = [d[@"sameSite"] isKindOfClass:NSString.class] ? [d[@"sameSite"] lowercaseString] : nil;
      if ([site isEqual:@"lax"]) p[NSHTTPCookieSameSitePolicy] = NSHTTPCookieSameSiteLax;
      if ([site isEqual:@"strict"]) p[NSHTTPCookieSameSitePolicy] = NSHTTPCookieSameSiteStrict;
      NSHTTPCookie *c = [NSHTTPCookie cookieWithProperties:p];
      if (c) [all addObject:c];
    }
    done(all);
  }];
}
- (void)setCookie:(NSHTTPCookie *)c done:(void (^)(void))done {
  [self ask:^(uint64_t n) {
    ApxWebOut o = apxweb_begin(APXWEB_COOKIE_SET, 0, n);
    for (NSString *s in @[c.name ?: @"", c.value ?: @"", c.domain ?: @"", c.path ?: @"/"]) APXWebPutString(&o, s);
    apxweb_put_f64(&o, c.expiresDate ? MAX(c.expiresDate.timeIntervalSince1970, 1) : 0);
    apxweb_put_u32(&o, (c.secure ? APXWEB_COOKIE_SECURE : 0) | (c.HTTPOnly ? APXWEB_COOKIE_HTTP_ONLY : 0) |
                           ([c.sameSitePolicy isEqual:NSHTTPCookieSameSiteLax] ? APXWEB_COOKIE_LAX : 0) | ([c.sameSitePolicy isEqual:NSHTTPCookieSameSiteStrict] ? APXWEB_COOKIE_STRICT : 0));
    return o;
  } page:0 answer:^(ApxWebIn *in) { if (done) done(); }];
}
- (void)deleteCookie:(NSHTTPCookie *)c done:(void (^)(void))done {
  [self ask:^(uint64_t n) {
    ApxWebOut o = apxweb_begin(APXWEB_COOKIE_DELETE, 0, n);
    for (NSString *s in @[c.name ?: @"", c.domain ?: @"", c.path ?: @"/"]) APXWebPutString(&o, s);
    return o;
  } page:0 answer:^(ApxWebIn *in) { if (done) done(); }];
}
- (void)sites:(uint32_t)kinds done:(void (^)(NSArray<NSArray *> *))done {
  [self ask:^(uint64_t n) { ApxWebOut o = apxweb_begin(APXWEB_SITES, 0, n); apxweb_put_u32(&o, kinds); return o; } page:0
      answer:^(ApxWebIn *in) {
        id raw = fine(in) ? APXWebValue(in) : nil;
        done([raw isKindOfClass:NSArray.class] ? raw : @[]);
      }];
}
- (void)clear:(uint32_t)kinds seconds:(double)seconds sites:(NSArray<NSString *> *)sites done:(void (^)(void))done {
  [self ask:^(uint64_t n) {
    ApxWebOut o = apxweb_begin(APXWEB_SITES_CLEAR, 0, n);
    apxweb_put_u32(&o, kinds); apxweb_put_f64(&o, seconds); APXWebPutList(&o, sites);
    return o;
  } page:0 answer:^(ApxWebIn *in) { if (done) done(); }];
}
@end

// ---- WKHTTPCookieStore and WKWebsiteDataStore ----
@interface WKWebsiteDataRecord ()
@property (nonatomic, readwrite, copy) NSString *displayName;
@property (nonatomic, readwrite, copy) NSSet<NSString *> *dataTypes;
@end
@implementation WKHTTPCookieStore {  // without an engine pages are loaded with NSURLSession, so its cookies are theirs
  NSHashTable *_observers;
}
- (APXWebEngine *)_apxEngine { return APXWebEngine.there && self._apxStore ? [APXWebEngine engineOf:self._apxStore schemes:@[]] : nil; }
- (void)getAllCookies:(void (^)(NSArray<NSHTTPCookie *> *))completion {
  APXWebEngine *e = [self _apxEngine];
  if (e) { [e cookies:completion]; return; }
  NSArray *all = NSHTTPCookieStorage.sharedHTTPCookieStorage.cookies ?: @[];
  ApxOnMain(^{ completion(all); });
}
- (void)setCookie:(NSHTTPCookie *)cookie completionHandler:(void (^)(void))completion {
  APXWebEngine *e = [self _apxEngine];
  if (e) { [e setCookie:cookie done:completion]; return; }
  [NSHTTPCookieStorage.sharedHTTPCookieStorage setCookie:cookie];
  if (completion) ApxOnMain(completion);
  ApxOnMain(^{ [self _apxChanged]; });
}
- (void)deleteCookie:(NSHTTPCookie *)cookie completionHandler:(void (^)(void))completion {
  APXWebEngine *e = [self _apxEngine];
  if (e) { [e deleteCookie:cookie done:completion]; return; }
  [NSHTTPCookieStorage.sharedHTTPCookieStorage deleteCookie:cookie];
  if (completion) ApxOnMain(completion);
  ApxOnMain(^{ [self _apxChanged]; });
}
- (void)addObserver:(id<WKHTTPCookieStoreObserver>)observer {
  if (!_observers) _observers = [NSHashTable weakObjectsHashTable];
  [_observers addObject:observer];
}
- (void)removeObserver:(id<WKHTTPCookieStoreObserver>)observer { [_observers removeObject:observer]; }
- (void)_apxChanged {
  for (id<WKHTTPCookieStoreObserver> o in _observers.allObjects) if ([o respondsToSelector:@selector(cookiesDidChangeInCookieStore:)]) [o cookiesDidChangeInCookieStore:self];
}
@end
@implementation WKWebsiteDataRecord
@end
@implementation WKWebsiteDataStore
+ (WKWebsiteDataStore *)defaultDataStore {
  static WKWebsiteDataStore *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [self new];
    shared->_persistent = YES;
  });
  return shared;
}
+ (WKWebsiteDataStore *)nonPersistentDataStore { return [self new]; }
- (instancetype)init {
  if ((self = [super init])) {
    _httpCookieStore = [WKHTTPCookieStore new];
    _httpCookieStore._apxStore = self;
  }
  return self;
}
- (void)dealloc {
  APXWebEngine *e = self._apxEngine;
  if (e) ApxOnMain(^{ [e storeGone]; });
}
+ (NSSet *)allWebsiteDataTypes {
  return [NSSet setWithObjects:WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeCookies,
                               WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage,
                               WKWebsiteDataTypeFetchCache, WKWebsiteDataTypeFileSystem, WKWebsiteDataTypeHashSalt,
                               WKWebsiteDataTypeIndexedDBDatabases, WKWebsiteDataTypeMediaKeys,
                               WKWebsiteDataTypeOfflineWebApplicationCache, WKWebsiteDataTypeSearchFieldRecentSearches,
                               WKWebsiteDataTypeServiceWorkerRegistrations, WKWebsiteDataTypeWebSQLDatabases, nil];
}
// What the engine has a kind of its own for. The other names are of things that it does not keep.
static NSDictionary<NSString *, NSNumber *> *kinds(void) {
  return @{WKWebsiteDataTypeMemoryCache: @(APXWEB_DATA_MEMORY_CACHE), WKWebsiteDataTypeDiskCache: @(APXWEB_DATA_DISK_CACHE), WKWebsiteDataTypeSessionStorage: @(APXWEB_DATA_SESSION),
           WKWebsiteDataTypeLocalStorage: @(APXWEB_DATA_LOCAL), WKWebsiteDataTypeIndexedDBDatabases: @(APXWEB_DATA_DATABASES), WKWebsiteDataTypeCookies: @(APXWEB_DATA_COOKIES),
           WKWebsiteDataTypeHashSalt: @(APXWEB_DATA_SALT), WKWebsiteDataTypeServiceWorkerRegistrations: @(APXWEB_DATA_WORKERS), WKWebsiteDataTypeFetchCache: @(APXWEB_DATA_FETCH_CACHE)};
}
static uint32_t bits_of(NSSet *types) {
  uint32_t bits = 0;
  NSDictionary *all = kinds();
  for (NSString *t in types) bits |= [all[t] unsignedIntValue];
  return bits;
}
- (void)fetchDataRecordsOfTypes:(NSSet *)types completionHandler:(void (^)(NSArray<WKWebsiteDataRecord *> *))completion {
  uint32_t bits = bits_of(types);
  if (!APXWebEngine.there || !bits) {
    ApxOnMain(^{ completion(@[]); });
    return;
  }
  [[APXWebEngine engineOf:self schemes:@[]] sites:bits done:^(NSArray<NSArray *> *sites) {
    NSMutableArray *records = [NSMutableArray array];
    for (id item in sites) {
      if (![item isKindOfClass:NSArray.class] || [item count] < 2) continue;
      NSArray *site = item;
      if (![site[0] isKindOfClass:NSString.class] || ![site[1] isKindOfClass:NSNumber.class]) continue;
      WKWebsiteDataRecord *r = [WKWebsiteDataRecord new];
      r.displayName = site[0];
      NSMutableSet *has = [NSMutableSet set];
      uint32_t got = [site[1] unsignedIntValue];
      [kinds() enumerateKeysAndObjectsUsingBlock:^(NSString *type, NSNumber *bit, BOOL *stop) { if (got & bit.unsignedIntValue & bits) [has addObject:type]; }];
      r.dataTypes = has;
      if (has.count) [records addObject:r];
    }
    completion(records);
  }];
}
- (void)removeDataOfTypes:(NSSet *)types forDataRecords:(NSArray *)records completionHandler:(void (^)(void))completion {
  uint32_t bits = bits_of(types);
  if (!APXWebEngine.there || !bits || !records.count) ApxOnMain(completion);
  else [[APXWebEngine engineOf:self schemes:@[]] clear:bits seconds:0 sites:[records valueForKey:@"displayName"] done:completion];
}
- (void)removeDataOfTypes:(NSSet *)types modifiedSince:(NSDate *)date completionHandler:(void (^)(void))completion {
  uint32_t bits = bits_of(types);
  if (APXWebEngine.there && bits) {
    double seconds = -date.timeIntervalSinceNow;
    [[APXWebEngine engineOf:self schemes:@[]] clear:bits seconds:date.timeIntervalSince1970 <= 0 ? 0 : MAX(seconds, 1) sites:@[] done:completion];
    return;
  }
  if ([types containsObject:WKWebsiteDataTypeCookies])
    [NSHTTPCookieStorage.sharedHTTPCookieStorage removeCookiesSinceDate:date];
  ApxOnMain(completion);
}
@end

WKWebView *ApxBrowserView(CGRect frame, BOOL alone) {
  static WKWebsiteDataStore *safari;  // in memory: what a site keeps there ends with the app
  if (!safari) safari = [WKWebsiteDataStore nonPersistentDataStore];
  WKWebViewConfiguration *c = [WKWebViewConfiguration new];
  c.websiteDataStore = alone ? [WKWebsiteDataStore nonPersistentDataStore] : safari;
  WKWebView *web = [[WKWebView alloc] initWithFrame:frame configuration:c];
  NSString *version = UIDevice.currentDevice.systemVersion;
  web.customUserAgent = [[APXWebPhoneAgent() stringByReplacingOccurrencesOfString:@"Mobile/" withString:[NSString stringWithFormat:@"Version/%@ Mobile/", version]] stringByAppendingString:@" Safari/604.1"];
  return web;
}
