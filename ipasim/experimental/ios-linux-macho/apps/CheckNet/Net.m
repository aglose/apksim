// URL loading against server.py. Expected values are what iOS gives.
#import "Net.h"
#import <Security/Security.h>
#include <stdlib.h>

NSString *env(const char *name) { return getenv(name) ? @(getenv(name)) : nil; }
NSURL *at(NSString *path) { return [NSURL URLWithString:[env("CHECKNET_HTTP") stringByAppendingString:path]]; }
BOOL Wait(double seconds, BOOL (^done)(void)) {
  NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (!done()) {
    if (end.timeIntervalSinceNow < 0) return NO;
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
  return YES;
}
@implementation Answer
- (NSString *)text { return self.data ? [[NSString alloc] initWithData:self.data encoding:NSUTF8StringEncoding] : nil; }
- (id)json { return self.data ? [NSJSONSerialization JSONObjectWithData:self.data options:0 error:NULL] : nil; }
@end
Answer *get(NSURLSession *s, id what) {
  Answer *a = [Answer new];
  NSURLRequest *r = [what isKindOfClass:[NSURLRequest class]] ? what : [NSURLRequest requestWithURL:[what isKindOfClass:[NSURL class]] ? what : at(what)];
  [[s dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *response, NSError *e) {
    a.data = d;
    a.response = (id)response;
    a.error = e;
    a.done = YES;
  }] resume];
  if (!Wait(20, ^{ return a.done; })) Report("Net.m", __LINE__, @"no answer", [what description]);
  return a;
}
NSMutableURLRequest *request(NSString *path, NSString *method, NSString *body) {
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:at(path)];
  r.HTTPMethod = method;
  r.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
  return r;
}
NSURLSession *fresh(void) {
  return [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
}

// ---- Completion handlers ----
void CheckHTTP(void) {
  NSURLSession *s = fresh();
  Answer *a = get(s, @"/text");
  EQ(a.text, @"hello");
  EQI(a.response.statusCode, 200);
  OK([a.response isKindOfClass:[NSHTTPURLResponse class]]);
  EQ(a.response.MIMEType, @"text/plain");
  EQ(a.response.textEncodingName, @"utf-8");
  EQI(a.response.expectedContentLength, 5);
  EQ(a.response.URL, at(@"/text"));
  EQ([a.response valueForHTTPHeaderField:@"content-LENGTH"], @"5");
  EQ(a.response.allHeaderFields[@"Content-Length"], @"5");
  EQ(a.response.suggestedFilename, @"text.txt");
  EQI(a.error, nil);
  EQ(get(NSURLSession.sharedSession, @"/text").text, @"hello");

  a = get(s, @"/echo?q=%20x");
  EQ(a.json[@"method"], @"GET");
  EQ(a.json[@"path"], @"/echo?q=%20x");
  NSDictionary *h = a.json[@"headers"];
  EQ(h[@"accept"], @"*/*");
  EQ(h[@"accept-encoding"], @"gzip, deflate");  // br only over TLS
  OK([h[@"user-agent"] hasPrefix:@"Check%20Net/7 CFNetwork/"]);
  OK([h[@"accept-language"] hasPrefix:@"en"]);
  EQI(h[@"content-type"], nil);
  NSMutableURLRequest *r = request(@"/echo", @"POST", @"a=1&b=é");
  [r setValue:@"one" forHTTPHeaderField:@"X-Test"];
  a = get(s, r);
  EQ(a.json[@"method"], @"POST");
  EQI([a.json[@"length"] intValue], 8);
  EQ(a.json[@"headers"][@"content-type"], @"application/x-www-form-urlencoded");
  EQ(a.json[@"headers"][@"content-length"], @"8");
  EQ(a.json[@"headers"][@"x-test"], @"one");
  EQ(get(s, request(@"/echo", @"PUT", @"x")).json[@"method"], @"PUT");
  EQ(get(s, request(@"/echo", @"DELETE", nil)).json[@"method"], @"DELETE");
  a = get(s, request(@"/text", @"HEAD", nil));
  EQI(a.response.statusCode, 200);
  EQI(a.data.length, 0);
  EQI(a.response.expectedContentLength, 5);

  a = get(s, @"/status/404");  // not an error
  EQI(a.response.statusCode, 404);
  EQ(a.text, @"status 404");
  EQI(a.error, nil);
  EQI(get(s, @"/status/500").response.statusCode, 500);
  EQI(get(s, @"/status/204").data.length, 0);
  EQI(get(s, @"/gzip").data.length, 9000);
  EQI(get(s, @"/gzip").response.expectedContentLength, -1);
  EQI(get(s, @"/slow").data.length, 50);
  a = get(s, @"/named");
  EQ(a.response.suggestedFilename, @"report one.pdf");
  EQ(a.response.MIMEType, @"application/pdf");
  a = get(s, @"/big/3000000");
  EQI(a.data.length, 3000000);
  const uint8_t *b = a.data.bytes;
  int wrong = 0;
  for (int i = 0; i < 3000000 && a.data.length == 3000000; i++) wrong += b[i] != i % 251;
  EQI(wrong, 0);

  // Redirects
  a = get(s, @"/redirect/3");
  EQ(a.text, @"hello");
  EQ(a.response.URL, at(@"/text"));
  r = request(@"/redirect/1?to=/echo", @"POST", @"body");
  a = get(s, r);
  EQ(a.json[@"method"], @"GET");
  EQI([a.json[@"length"] intValue], 0);
  a = get(s, request(@"/redirect/1?to=/echo&code=307", @"POST", @"body"));
  EQ(a.json[@"method"], @"POST");
  EQ(a.json[@"body"], @"body");
  a = get(s, request(@"/redirect/1?to=/echo&code=303", @"PUT", @"body"));
  EQ(a.json[@"method"], @"GET");
  a = get(s, @"/loop");
  EQ(a.error.domain, NSURLErrorDomain);
  EQI(a.error.code, NSURLErrorHTTPTooManyRedirects);

  // Failures
  a = get(s, @"/drop");
  EQI(a.error.code, NSURLErrorNetworkConnectionLost);
  EQ(a.error.localizedDescription, @"The network connection was lost.");
  EQI(a.data, nil);
  EQI(a.response, nil);
  EQI(get(s, @"/drop/half").error.code, NSURLErrorNetworkConnectionLost);
  EQI(get(s, @"/nonsense").error.code, NSURLErrorCannotParseResponse);
  a = get(s, [NSURL URLWithString:@"http://127.0.0.1:1/x"]);
  EQI(a.error.code, NSURLErrorCannotConnectToHost);
  EQ(a.error.localizedDescription, @"Could not connect to the server.");
  EQ(a.error.userInfo[NSURLErrorFailingURLStringErrorKey], @"http://127.0.0.1:1/x");
  EQ([a.error.userInfo[NSURLErrorFailingURLErrorKey] absoluteString], @"http://127.0.0.1:1/x");
  r = request(@"/stall", @"GET", nil);
  r.timeoutInterval = 1;
  NSDate *start = [NSDate date];
  a = get(s, r);
  EQI(a.error.code, NSURLErrorTimedOut);
  EQ(a.error.localizedDescription, @"The request timed out.");
  double took = -start.timeIntervalSinceNow;
  OK(took > 0.9 && took < 4);
  EQI(get(s, [NSURL URLWithString:@"foo://bar"]).error.code, NSURLErrorUnsupportedURL);
  a = get(s, [NSURL URLWithString:@"http://plain.example/"]);  // App Transport Security
  EQI(a.error.code, NSURLErrorAppTransportSecurityRequiresSecureConnection);

  // Other schemes
  a = get(s, [NSURL URLWithString:@"data:text/plain;charset=utf-8,a%20b"]);
  EQ(a.text, @"a b");
  EQ(a.response.MIMEType, @"text/plain");
  NSURL *file = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"in.txt"];
  [@"from a file" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  a = get(s, file);
  EQ(a.text, @"from a file");
  EQI(a.response.expectedContentLength, 11);
  EQI(get(s, [file URLByAppendingPathExtension:@"gone"]).error.code, NSURLErrorFileDoesNotExist);
  EQ([NSString stringWithContentsOfURL:at(@"/text") encoding:NSUTF8StringEncoding error:NULL], @"hello");
  EQ([NSData dataWithContentsOfURL:at(@"/text")], [@"hello" dataUsingEncoding:NSUTF8StringEncoding]);

  // Uploads
  NSMutableData *big = [NSMutableData dataWithLength:700000];
  arc4random_buf(big.mutableBytes, big.length);
  Answer *up = [Answer new];
  [[s uploadTaskWithRequest:request(@"/echo", @"POST", nil) fromData:big completionHandler:^(NSData *d, NSURLResponse *q, NSError *e) {
    up.data = d;
    up.error = e;
    up.done = YES;
  }] resume];
  OK(Wait(20, ^{ return up.done; }));
  EQI([up.json[@"length"] intValue], 700000);
  [big writeToURL:file atomically:YES];
  up.done = NO;
  [[s uploadTaskWithRequest:request(@"/echo", @"PUT", nil) fromFile:file completionHandler:^(NSData *d, NSURLResponse *q, NSError *e) {
    up.data = d;
    up.done = YES;
  }] resume];
  OK(Wait(20, ^{ return up.done; }));
  EQI([up.json[@"length"] intValue], 700000);
  r = request(@"/echo", @"POST", nil);
  r.HTTPBodyStream = [NSInputStream inputStreamWithData:[@"streamed" dataUsingEncoding:NSUTF8StringEncoding]];
  EQ(get(s, r).json[@"body"], @"streamed");
  EQI([s dataTaskWithRequest:r].countOfBytesExpectedToSend, NSURLSessionTransferSizeUnknown);
  [r setValue:@"8" forHTTPHeaderField:@"Content-Length"];
  EQI([s dataTaskWithRequest:r].countOfBytesExpectedToSend, 8);
  EQI([s uploadTaskWithStreamedRequest:r].countOfBytesExpectedToSend, 8);

  // Downloads
  __block NSString *path = nil, *text = nil;
  __block BOOL done = NO;
  [[s downloadTaskWithURL:at(@"/text") completionHandler:^(NSURL *where, NSURLResponse *q, NSError *e) {
    path = where.path;
    text = [NSString stringWithContentsOfURL:where encoding:NSUTF8StringEncoding error:NULL];
    done = YES;
  }] resume];
  OK(Wait(20, ^{ return done; }));
  EQ(text, @"hello");
  OK(Wait(3, ^{ return (BOOL)![NSFileManager.defaultManager fileExistsAtPath:path]; }));  // gone once the handler returned
  EQ(path.pathExtension, @"tmp");

  // Cancel
  __block NSError *error = nil;
  NSURLSessionDataTask *t = [s dataTaskWithURL:at(@"/stall") completionHandler:^(NSData *d, NSURLResponse *q, NSError *e) { error = e; }];
  EQI(t.state, NSURLSessionTaskStateSuspended);
  [t resume];
  EQI(t.state, NSURLSessionTaskStateRunning);
  Wait(0.3, ^{ return NO; });
  [t cancel];
  OK(Wait(3, ^{ return (BOOL)(error != nil); }));
  EQI(error.code, NSURLErrorCancelled);
  EQ(error.localizedDescription, @"cancelled");
  EQI(t.state, NSURLSessionTaskStateCompleted);
  __block NSUInteger open = 9;
  [[s dataTaskWithURL:at(@"/text")] taskIdentifier];
  [s getAllTasksWithCompletionHandler:^(NSArray *all) { open = all.count; }];
  OK(Wait(3, ^{ return (BOOL)(open != 9); }));

  // A task that has ended is not one of the session's any more when its handler runs
  NSURLSession *own = fresh();
  __block NSUInteger left = 9;
  [[own dataTaskWithURL:at(@"/text") completionHandler:^(NSData *d, NSURLResponse *q, NSError *e) {
    [own getAllTasksWithCompletionHandler:^(NSArray *all) { left = all.count; }];
  }] resume];
  OK(Wait(20, ^{ return (BOOL)(left != 9); }));
  EQI(left, 0);

  // Many at once
  __block int ok = 0;
  __block int ended = 0;
  NSLock *lock = [NSLock new];
  for (int i = 0; i < 30; i++)
    [[s dataTaskWithURL:at([NSString stringWithFormat:@"/echo?i=%d", i]) completionHandler:^(NSData *d, NSURLResponse *q, NSError *e) {
      id json = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
      [lock lock];
      ok += [json[@"path"] isEqual:[NSString stringWithFormat:@"/echo?i=%d", i]];
      ended++;  // last: the wait below does not take the lock
      [lock unlock];
    }] resume];
  OK(Wait(30, ^{ return (BOOL)(ended == 30); }));
  EQI(ok, 30);

  // Old ways
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  NSURLResponse *old = nil;
  EQI([NSURLConnection sendSynchronousRequest:request(@"/text", @"GET", nil) returningResponse:&old error:NULL].length, 5);
  EQI(((NSHTTPURLResponse *)old).statusCode, 200);
  __block BOOL main = NO, got = NO;
  [NSURLConnection sendAsynchronousRequest:request(@"/text", @"GET", nil) queue:NSOperationQueue.mainQueue
                         completionHandler:^(NSURLResponse *q, NSData *d, NSError *e) {
    main = NSThread.isMainThread;
    got = d.length == 5;
  }];
  OK(Wait(10, ^{ return got; }));
  OK(main);
#pragma clang diagnostic pop
}

// ---- Cookies, credentials, the cache ----
@interface Login : NSObject <NSURLSessionTaskDelegate, NSURLSessionDataDelegate>
@property(strong) NSMutableArray *log;
@property(strong) NSURLCredential *credential;
@property NSURLSessionAuthChallengeDisposition disposition;
@end
@implementation Login
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didReceiveChallenge:(NSURLAuthenticationChallenge *)c
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  NSURLProtectionSpace *p = c.protectionSpace;
  [self.log addObject:[NSString stringWithFormat:@"%@ %@ %ld", [p.authenticationMethod substringFromIndex:25], p.realm, (long)c.previousFailureCount]];
  done(c.previousFailureCount ? NSURLSessionAuthChallengePerformDefaultHandling : self.disposition, self.credential);
}
@end

void CheckState(void) {
  NSURLSession *s = fresh();
  EQ(get(s, @"/cookie").text, @"none");
  get(s, @"/cookie/set");
  EQ(get(s, @"/cookie").text, @"b=2; a=1");  // the longer path first
  NSHTTPCookieStorage *jar = s.configuration.HTTPCookieStorage;
  EQI(jar.cookies.count, 3);
  EQI([jar cookiesForURL:at(@"/elsewhere/x")].count, 2);
  NSMutableURLRequest *r = request(@"/cookie", @"GET", nil);
  r.HTTPShouldHandleCookies = NO;
  EQ(get(s, r).text, @"none");
  EQ(get(fresh(), @"/cookie").text, @"none");
  OK(s.configuration.HTTPCookieStorage != NSHTTPCookieStorage.sharedHTTPCookieStorage);
  EQ(NSURLSession.sharedSession.configuration.HTTPCookieStorage, NSHTTPCookieStorage.sharedHTTPCookieStorage);

  // Basic and digest
  EQI(get(s, @"/auth").response.statusCode, 401);
  Login *login = [Login new];
  login.log = [NSMutableArray array];
  login.credential = [NSURLCredential credentialWithUser:@"user" password:@"pa:ss" persistence:NSURLCredentialPersistenceForSession];
  s = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:login delegateQueue:nil];
  Answer *a = get(s, @"/auth");
  EQI(a.response.statusCode, 200);
  EQ(a.text, @"welcome");
  EQ(login.log, (@[@"HTTPBasic Check 0"]));
  // From then on it is sent along, but not in the place of the app's own header, whose refusal is not the credential's.
  EQ(get(s, @"/authorization").text, @"Basic dXNlcjpwYTpzcw==");
  NSMutableURLRequest *bearer = request(@"/authorization", @"GET", nil);
  [bearer setValue:@"Bearer t0ken" forHTTPHeaderField:@"Authorization"];
  EQ(get(s, bearer).text, @"Bearer t0ken");
  bearer.URL = at(@"/bearer");
  EQI(get(s, bearer).response.statusCode, 401);
  EQ(get(s, @"/authorization").text, @"Basic dXNlcjpwYTpzcw==");
  EQI(login.log.count, 1);
  login.credential = [NSURLCredential credentialWithUser:@"user" password:@"secret" persistence:NSURLCredentialPersistenceNone];
  EQ(get(s, @"/digest").text, @"digested");
  EQ(login.log.lastObject, @"HTTPDigest Digest realm 0");
  [login.log removeAllObjects];
  login.credential = [NSURLCredential credentialWithUser:@"user" password:@"wrong" persistence:NSURLCredentialPersistenceNone];
  s = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:login delegateQueue:nil];
  EQI(get(s, @"/auth").response.statusCode, 401);
  EQ(login.log, (@[@"HTTPBasic Check 0", @"HTTPBasic Check 1"]));
  login.disposition = NSURLSessionAuthChallengeCancelAuthenticationChallenge;
  s = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:login delegateQueue:nil];
  EQI(get(s, @"/auth").error.code, NSURLErrorCancelled);
  r = request(@"/auth", @"GET", nil);
  [r setValue:@"Basic dXNlcjpwYTpzcw==" forHTTPHeaderField:@"Authorization"];
  EQ(get(fresh(), r).text, @"welcome");

  // Cache
  s = fresh();
  EQ(get(s, @"/cached/a").text, @"copy 1");
  EQ(get(s, @"/cached/a").text, @"copy 1");
  EQ(get(s, @"/count/cached/a").text, @"1");
  r = request(@"/cached/a", @"GET", nil);
  r.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
  EQ(get(s, r).text, @"copy 2");
  EQ(get(s, @"/cached/a").text, @"copy 2");
  r.cachePolicy = NSURLRequestReturnCacheDataDontLoad;
  EQ(get(s, r).text, @"copy 2");
  r.URL = at(@"/cached/b");
  EQI(get(s, r).error.code, NSURLErrorResourceUnavailable);
  EQ(get(s, @"/etag/a").text, @"tagged 1");
  a = get(s, @"/etag/a");
  EQ(a.text, @"tagged 1");
  EQI(a.response.statusCode, 200);
  EQ(get(s, @"/count/etag/a").text, @"2");
  EQ(get(s, @"/nostore/a").text, @"copy 1");
  EQ(get(s, @"/nostore/a").text, @"copy 2");
  NSCachedURLResponse *c = [s.configuration.URLCache cachedResponseForRequest:[NSURLRequest requestWithURL:at(@"/cached/a")]];
  EQ(([[NSString alloc] initWithData:c.data encoding:NSUTF8StringEncoding]), @"copy 2");
  [s.configuration.URLCache removeAllCachedResponses];
  EQ(get(s, @"/cached/a").text, @"copy 3");

  // On disk it outlives the object, as it outlives the app; what is for the memory only does not.
  NSURLCache *(^cache)(NSUInteger) = ^(NSUInteger disk) {
    return [[NSURLCache alloc] initWithMemoryCapacity:100000 diskCapacity:disk diskPath:@"check"];
  };
  NSURLRequest *(^of)(NSString *) = ^(NSString *path) { return [NSURLRequest requestWithURL:at(path)]; };
  NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  config.HTTPAdditionalHeaders = @{@"X-Kept" : @"yes"};
  NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:config requiringSecureCoding:YES error:NULL];
  NSURLSessionConfiguration *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSURLSessionConfiguration class] fromData:archive error:NULL];
  EQ(back.HTTPAdditionalHeaders, config.HTTPAdditionalHeaders);
  EQI(back.HTTPCookieStorage != nil && back.HTTPCookieStorage != NSHTTPCookieStorage.sharedHTTPCookieStorage, YES);  // still keeps nothing
  config.URLCache = cache(100000);
  EQ(get([NSURLSession sessionWithConfiguration:config], @"/cached/disk").text, @"copy 1");
  c = [[NSCachedURLResponse alloc] initWithResponse:[[NSURLResponse alloc] initWithURL:at(@"/own") MIMEType:@"text/x-own" expectedContentLength:3
                                                                      textEncodingName:@"utf-8"]
                                               data:[NSData dataWithBytes:"own" length:3] userInfo:@{@"rank" : @7} storagePolicy:NSURLCacheStorageAllowed];
  [config.URLCache storeCachedResponse:c forRequest:of(@"/own")];
  c = [[NSCachedURLResponse alloc] initWithResponse:c.response data:c.data userInfo:nil storagePolicy:NSURLCacheStorageAllowedInMemoryOnly];
  [config.URLCache storeCachedResponse:c forRequest:of(@"/memory")];
  OK([config.URLCache cachedResponseForRequest:of(@"/memory")] != nil);
  OK(config.URLCache.currentDiskUsage > 0);
  config.URLCache = cache(100000);
  config.requestCachePolicy = NSURLRequestReturnCacheDataDontLoad;
  a = get([NSURLSession sessionWithConfiguration:config], @"/cached/disk");
  EQ(a.text, @"copy 1");
  EQI(a.response.statusCode, 200);
  c = [config.URLCache cachedResponseForRequest:of(@"/own")];
  EQ(c.response.MIMEType, @"text/x-own");
  EQ(c.userInfo, @{@"rank" : @7});
  EQ([config.URLCache cachedResponseForRequest:of(@"/memory")], nil);
  [config.URLCache removeCachedResponseForRequest:of(@"/own")];
  EQ([cache(100000) cachedResponseForRequest:of(@"/own")], nil);
  OK([cache(100000) cachedResponseForRequest:of(@"/cached/disk")] != nil);
  EQ([cache(0) cachedResponseForRequest:of(@"/cached/disk")], nil);
  // A full disk: what was used the longest time ago goes.
  [config.URLCache removeAllCachedResponses];
  EQI(config.URLCache.currentDiskUsage, 0);
  config.URLCache = cache(40000);
  for (NSString *path in @[ @"/1", @"/2", @"/3", @"/1", @"/4" ]) {
    c = [[NSCachedURLResponse alloc] initWithResponse:c.response ?: [[NSURLResponse alloc] init] data:[NSMutableData dataWithLength:10000]];
    if (![config.URLCache cachedResponseForRequest:of(path)]) [config.URLCache storeCachedResponse:c forRequest:of(path)];
  }
  OK(config.URLCache.currentDiskUsage <= 40000 && config.URLCache.currentDiskUsage > 30000);
  EQ([cache(40000) cachedResponseForRequest:of(@"/2")], nil);
  OK([cache(40000) cachedResponseForRequest:of(@"/1")] != nil && [cache(40000) cachedResponseForRequest:of(@"/4")] != nil);
  [config.URLCache removeCachedResponsesSinceDate:[NSDate dateWithTimeIntervalSinceNow:-60]];
  EQI(cache(40000).currentDiskUsage, 0);
}

// ---- Delegates ----
@interface TaskWatcher : NSObject <NSURLSessionDataDelegate, NSURLSessionDownloadDelegate>
@property(strong) NSMutableString *log;
@property BOOL done, refuse, toDownload, offMain, slow;  // slow: more comes while the delegate is still busy
@property(strong) NSError *error;
@property int64_t received, expected, body;
@property int now, most;  // of calls about data at one time
@property(strong) NSString *file;
@property(strong) NSURLSessionTaskMetrics *metrics;
@end
@implementation TaskWatcher
- (void)say:(NSString *)s {
  if (!NSThread.isMainThread) self.offMain = YES;
  if (![self.log hasSuffix:[s stringByAppendingString:@" "]]) [self.log appendFormat:@"%@ ", s];
}
// The counts of a task are those that its delegate was told, not more: apps take them for their progress bars.
- (void)told:(int64_t)told count:(int64_t (^)(void))count {
  if (self.slow) usleep(150000);
  EQI(count(), told);
}
- (void)URLSession:(NSURLSession *)s didBecomeInvalidWithError:(NSError *)e { [self say:e ? @"invalid-error" : @"invalid"]; }
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r newRequest:(NSURLRequest *)q
    completionHandler:(void (^)(NSURLRequest *))done {
  [self say:[NSString stringWithFormat:@"redirect%ld:%@", (long)r.statusCode, q.URL.path]];
  done(self.refuse ? nil : q);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didSendBodyData:(int64_t)n totalBytesSent:(int64_t)sent
    totalBytesExpectedToSend:(int64_t)all {
  [self say:@"sent"];
  self.received = sent;
  self.expected = all;
  [self told:sent count:^{ return t.countOfBytesSent; }];
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r
    completionHandler:(void (^)(NSURLSessionResponseDisposition))done {
  [self say:@"response"];
  dispatch_async(dispatch_get_main_queue(), ^{ done(self.toDownload ? NSURLSessionResponseBecomeDownload : NSURLSessionResponseAllow); });
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didBecomeDownloadTask:(NSURLSessionDownloadTask *)d { [self say:@"became"]; }
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d {
  @synchronized(self) { self.most = MAX(self.most, ++self.now); }
  [self told:self.body + d.length count:^{ return t.countOfBytesReceived; }];
  [self say:@"data"];  // after its time: what does not wait for it is before it in the log
  self.received += d.length;
  self.body += d.length;
  @synchronized(self) { self.now--; }
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didWriteData:(int64_t)n totalBytesWritten:(int64_t)w
    totalBytesExpectedToWrite:(int64_t)all {
  [self say:@"wrote"];
  self.received = w;
  self.expected = all;
  [self told:w count:^{ return t.countOfBytesReceived; }];
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didResumeAtOffset:(int64_t)o expectedTotalBytes:(int64_t)all {
  [self say:o > 0 && all == 40000000 ? @"resumed" : @"resumed-wrong"];
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didFinishDownloadingToURL:(NSURL *)where {
  [self say:@"file"];
  self.file = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
  OK([NSFileManager.defaultManager moveItemAtURL:where toURL:[NSURL fileURLWithPath:self.file] error:NULL]);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)m {
  [self say:@"metrics"];
  self.metrics = m;
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e {
  [self say:e ? [NSString stringWithFormat:@"error%ld", (long)e.code] : @"complete"];
  self.error = e;
  self.done = YES;
}
@end
@interface Farewell : NSObject <NSURLSessionTaskDelegate> { @public _Atomic int _began, _ended, _invalid; }
@end
@implementation Farewell
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e {
  usleep(_began++ ? 200000 : 700000);  // the first to begin is the last to end
  _ended++;
}
- (void)URLSession:(NSURLSession *)s didBecomeInvalidWithError:(NSError *)e { _invalid = _ended ?: -1; }
@end
static TaskWatcher *watch(NSURLSession *(^make)(TaskWatcher *), NSURLSessionTask *(^task)(NSURLSession *)) {
  TaskWatcher *w = [TaskWatcher new];
  w.log = [NSMutableString string];
  NSURLSession *s = make(w);
  [task(s) resume];
  if (!Wait(30, ^{ return w.done; })) Report("Net.m", __LINE__, @"the task did not end", w.log);
  return w;
}

void CheckDelegates(void) {
  NSURLSession * (^plain)(TaskWatcher *) = ^(TaskWatcher *w) {
    return [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:w delegateQueue:nil];
  };
  TaskWatcher *w = watch(plain, ^(NSURLSession *s) { return (NSURLSessionTask *)[s dataTaskWithURL:at(@"/redirect/2")]; });
  EQ(w.log, @"redirect302:/redirect/1 redirect302:/text response data metrics complete ");
  EQI(w.received, 5);
  OK(w.offMain);
  EQI(w.metrics.redirectCount, 2);
  w = watch(^(TaskWatcher *x) {
    x.refuse = YES;
    return [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:x delegateQueue:NSOperationQueue.mainQueue];
  }, ^(NSURLSession *s) { return (NSURLSessionTask *)[s dataTaskWithURL:at(@"/redirect/2")]; });
  EQ(w.log, @"redirect302:/redirect/1 response data metrics complete ");  // the redirect itself is the answer
  OK(!w.offMain);
  w = watch(plain, ^(NSURLSession *s) { return (NSURLSessionTask *)[s dataTaskWithURL:at(@"/status/204")]; });
  EQ(w.log, @"response metrics complete ");
  w = watch(plain, ^(NSURLSession *s) { return (NSURLSessionTask *)[s dataTaskWithURL:at(@"/drop/half")]; });
  EQ(w.log, @"response data metrics error-1005 ");
  w = watch(plain, ^(NSURLSession *s) {
    return (NSURLSessionTask *)[s uploadTaskWithRequest:request(@"/text", @"POST", nil) fromData:[NSMutableData dataWithLength:300000]];
  });
  EQ(w.log, @"sent response data metrics complete ");
  EQI(w.expected, 300000);
  w = watch(plain, ^(NSURLSession *s) { return (NSURLSessionTask *)[s downloadTaskWithURL:at(@"/big/2000000")]; });
  EQ(w.log, @"wrote file metrics complete ");
  EQI(w.received, 2000000);
  EQI(w.expected, 2000000);
  EQI([[NSFileManager.defaultManager attributesOfItemAtPath:w.file error:NULL] fileSize], 2000000);
  w = watch(^(TaskWatcher *x) {
    x.toDownload = YES;
    return plain(x);
  }, ^(NSURLSession *s) { return (NSURLSessionTask *)[s dataTaskWithURL:at(@"/text")]; });
  EQ(w.log, @"response became wrote file metrics complete ");
  EQ(([NSString stringWithContentsOfFile:w.file encoding:NSUTF8StringEncoding error:NULL]), @"hello");

  // A download that stops and goes on
  w = [TaskWatcher new];
  w.log = [NSMutableString string];
  NSURLSession *s = plain(w);
  NSURLSessionDownloadTask *t = [s downloadTaskWithURL:at(@"/big/40000000")];
  [t resume];
  OK(Wait(20, ^{ return (BOOL)(w.received > 0); }));
  __block NSData *resume = nil;
  __block BOOL answered = NO;
  [t cancelByProducingResumeData:^(NSData *d) { resume = d; answered = YES; }];
  OK(Wait(5, ^{ return (BOOL)(answered && w.done); }));
  EQI(w.error.code, NSURLErrorCancelled);
  OK(resume.length > 0);
  OK([w.error.userInfo[NSURLSessionDownloadTaskResumeData] isKindOfClass:[NSData class]]);
  w.done = NO;
  [w.log setString:@""];
  if (resume) [[s downloadTaskWithResumeData:resume] resume];
  OK(Wait(40, ^{ return w.done; }));
  EQ(w.log, @"resumed wrote file metrics complete ");
  NSData *all = [NSData dataWithContentsOfFile:w.file options:NSDataReadingMappedIfSafe error:NULL];
  EQI(all.length, 40000000);
  const uint8_t *b = all.bytes;
  long wrong = 0;
  for (long i = 0; i < 40000000 && all.length == 40000000; i += 97) wrong += b[i] != i % 251;
  EQI(wrong, 0);

  // A delegate that takes its time
  NSURLSession * (^busy)(TaskWatcher *) = ^(TaskWatcher *x) {
    x.slow = YES;
    return plain(x);
  };
  w = watch(busy, ^(NSURLSession *t) { return (NSURLSessionTask *)[t dataTaskWithURL:at(@"/slow?n=8")]; });
  EQI(w.received, 80);
  w = watch(busy, ^(NSURLSession *t) { return (NSURLSessionTask *)[t downloadTaskWithURL:at(@"/slow?n=8")]; });
  EQI(w.received, 80);
  w = watch(busy, ^(NSURLSession *t) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:at(@"/echo")];
    r.HTTPMethod = @"POST";
    return (NSURLSessionTask *)[t uploadTaskWithRequest:r fromData:[NSMutableData dataWithLength:20000000]];
  });
  OK([w.log hasPrefix:@"sent response"]);
  // Also on a queue that runs several at once: one call at a time, and the end last.
  w = watch(^(TaskWatcher *x) {
    x.slow = YES;
    NSOperationQueue *wide = [NSOperationQueue new];
    wide.maxConcurrentOperationCount = 8;
    return [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:x delegateQueue:wide];
  }, ^(NSURLSession *t) { return (NSURLSessionTask *)[t dataTaskWithURL:at(@"/slow?n=8")]; });
  EQ(w.log, @"response data metrics complete ");
  EQI(w.received, 80);
  EQI(w.most, 1);
  // The session's own end comes after the last call of every task, here of two at once.
  Farewell *f = [Farewell new];
  NSOperationQueue *wide = [NSOperationQueue new];
  wide.maxConcurrentOperationCount = 8;
  NSURLSession *leaving = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:f delegateQueue:wide];
  for (int i = 0; i < 2; i++) [[leaving dataTaskWithURL:at(@"/text")] resume];
  [leaving finishTasksAndInvalidate];
  OK(Wait(20, ^{ return (BOOL)(f->_invalid != 0); }));
  EQI(f->_invalid, 2);  // that many tasks had their last call behind them

  // Suspend, resume and progress
  w = [TaskWatcher new];
  w.log = [NSMutableString string];
  s = plain(w);
  NSURLSessionDataTask *d = [s dataTaskWithURL:at(@"/slow?n=10")];
  [d resume];
  OK(Wait(10, ^{ return (BOOL)(w.received > 0); }));
  [d suspend];
  EQI(d.state, NSURLSessionTaskStateSuspended);
  Wait(0.3, ^{ return NO; });
  int64_t had = w.received;
  Wait(0.5, ^{ return NO; });
  EQI(w.received, had);
  [d resume];
  OK(Wait(10, ^{ return w.done; }));
  EQI(w.received, 100);
  EQI(d.countOfBytesReceived, 100);
  EQD(d.progress.fractionCompleted, 1);
  [s finishTasksAndInvalidate];
  OK(Wait(5, ^{ return [w.log hasSuffix:@"invalid "]; }));
  EQ(Raises(^{ [s dataTaskWithURL:at(@"/text")]; }), NSGenericException);
}

// ---- NSURLProtocol ----
@interface Fake : NSURLProtocol
@end
@implementation Fake
+ (BOOL)canInitWithRequest:(NSURLRequest *)r { return [r.URL.host isEqualToString:@"fake.test"]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r { return r; }
- (void)startLoading {
  NSURL *u = self.request.URL;
  if ([u.path isEqualToString:@"/fail"]) {
    [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:@"Fake" code:7 userInfo:nil]];
    return;
  }
  NSHTTPURLResponse *r = [[NSHTTPURLResponse alloc] initWithURL:u statusCode:201 HTTPVersion:@"HTTP/1.1" headerFields:@{@"X-Fake" : @"yes"}];
  [self.client URLProtocol:self didReceiveResponse:r cacheStoragePolicy:NSURLCacheStorageNotAllowed];
  [self.client URLProtocol:self didLoadData:[@"fa" dataUsingEncoding:NSUTF8StringEncoding]];
  [self.client URLProtocol:self didLoadData:[@"ke" dataUsingEncoding:NSUTF8StringEncoding]];
  [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end
void CheckProtocol(void) {
  NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  c.protocolClasses = @[[Fake class]];
  NSURLSession *s = [NSURLSession sessionWithConfiguration:c];
  Answer *a = get(s, [NSURL URLWithString:@"https://fake.test/x"]);
  EQ(a.text, @"fake");
  EQI(a.response.statusCode, 201);
  EQ([a.response valueForHTTPHeaderField:@"x-fake"], @"yes");
  a = get(s, [NSURL URLWithString:@"https://fake.test/fail"]);
  EQ(a.error.domain, @"Fake");
  EQI(a.error.code, 7);
  EQ(get(s, @"/text").text, @"hello");
  [NSURLProtocol registerClass:[Fake class]];
  EQ(get(NSURLSession.sharedSession, [NSURL URLWithString:@"https://fake.test/x"]).text, @"fake");
  [NSURLProtocol unregisterClass:[Fake class]];
}

// ---- TLS ----
@interface Trust : NSObject <NSURLSessionDelegate>
@property int asked;
@property BOOL refuse;
@property id trust;
@end
@implementation Trust
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  if ([c.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust]) self.asked++;
  SecTrustRef t = c.protectionSpace.serverTrust;
  self.trust = (__bridge id)t;
  if (self.refuse || !t) done(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
  else done(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:t]);
}
@end
void CheckTLS(void) {
  NSURL *good = [NSURL URLWithString:[env("CHECKNET_TLS") stringByAppendingString:@"/echo"]];
  NSURL *bad = [NSURL URLWithString:[env("CHECKNET_UNTRUSTED") stringByAppendingString:@"/text"]];
  Answer *a = get(fresh(), good);
  EQI(a.response.statusCode, 200);
  EQ(a.json[@"headers"][@"accept-encoding"], @"gzip, deflate, br");
  a = get(fresh(), bad);
  EQI(a.error.code, NSURLErrorServerCertificateUntrusted);
  EQ(a.error.domain, NSURLErrorDomain);
  EQI(a.data, nil);
  Trust *trust = [Trust new];
  NSURLSession *s = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:trust delegateQueue:nil];
  EQI(get(s, good).response.statusCode, 200);
  EQI(trust.asked, 1);
  EQI(get(s, good).response.statusCode, 200);
  EQI(trust.asked, 1);  // the connection is still open
  EQ(get(s, bad).text, @"hello");  // the delegate takes them all
  EQI(trust.asked, 2);
  trust.refuse = YES;
  s = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:trust delegateQueue:nil];
  EQI(get(s, good).error.code, NSURLErrorCancelled);
}

// ---- Chains of certificates ----
static id certificate(NSString *name) {
  NSString *pem = [NSString stringWithContentsOfFile:[[env("CHECKNET_CERTIFICATES") stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"pem"]
                                            encoding:NSUTF8StringEncoding error:NULL];
  NSArray *parts = [pem componentsSeparatedByString:@"-----"];
  NSData *der = [[NSData alloc] initWithBase64EncodedString:parts[2] options:NSDataBase64DecodingIgnoreUnknownCharacters];
  return CFBridgingRelease(SecCertificateCreateWithData(NULL, (__bridge CFDataRef)der));
}
static NSArray *chainOf(id trust) { return CFBridgingRelease(SecTrustCopyCertificateChain((__bridge SecTrustRef)trust)); }
static NSInteger evaluate(id trust) {  // 0: trusted
  CFErrorRef error = NULL;
  bool ok = SecTrustEvaluateWithError((__bridge SecTrustRef)trust, &error);
  NSError *e = CFBridgingRelease(error);
  return ok == !e ? e.code : -1;
}
static id trustOf(NSArray *certificates, NSArray *anchors, NSString *host) {
  SecTrustRef t = NULL;
  id policy = CFBridgingRelease(host ? SecPolicyCreateSSL(true, (__bridge CFStringRef)host) : SecPolicyCreateBasicX509());
  EQI(SecTrustCreateWithCertificates((__bridge CFTypeRef)certificates, (__bridge CFTypeRef)policy, &t), errSecSuccess);
  if (anchors) SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef)anchors);
  return CFBridgingRelease(t);
}
static void setAnchors(id trust, NSArray *anchors) {
  EQI(SecTrustSetAnchorCertificates((__bridge SecTrustRef)trust, (__bridge CFArrayRef)anchors), errSecSuccess);
}
static void setAnchorsOnly(id trust, BOOL only) {
  EQI(SecTrustSetAnchorCertificatesOnly((__bridge SecTrustRef)trust, only), errSecSuccess);
}
static void CheckAnchors(id ca, id good, id bad) {
  // The CA is one of the system's here (check.py). Anchors of the app's own take their place until it says otherwise.
  id trust = trustOf(@[ good ], nil, @"localhost");
  EQI(evaluate(trust), 0);
  setAnchorsOnly(trust, YES);
  EQI(evaluate(trust), errSecNotTrusted);
  setAnchorsOnly(trust, NO);
  EQI(evaluate(trust), 0);
  setAnchors(trust, @[ bad ]);
  EQI(evaluate(trust), errSecNotTrusted);
  setAnchorsOnly(trust, NO);
  EQI(evaluate(trust), 0);
  setAnchors(trust, @[ bad ]);
  EQI(evaluate(trust), errSecNotTrusted);
  setAnchors(trust, nil);
  EQI(evaluate(trust), 0);
  // Somebody else's certificate with the CA's name as its issuer: the CA did not sign it, so it is not in the path,
  // where an app would find its pinned certificate
  id evil = certificate(@"evil");
  for (NSArray *sent in @[ @[ evil ], @[ evil, ca ] ])
    for (id anchors in @[ @[ ca ], @[], NSNull.null ]) {
      trust = trustOf(sent, anchors == NSNull.null ? nil : anchors, @"localhost");
      EQI(evaluate(trust), errSecNotTrusted);
      EQ(chainOf(trust), @[ evil ]);
    }
  trust = trustOf(@[ evil, certificate(@"other") ], @[ ca ], @"localhost");
  EQI(evaluate(trust), errSecNotTrusted);
  EQ(chainOf(trust), (@[ evil, certificate(@"other") ]));
}
static void CheckServerCertificates(id ca, id good) {
  NSDictionary *wanted = @{
    @"client" : @(errSecNotTrusted),
    @"nothing" : @(errSecNotTrusted),
    @"days825" : @0,
    @"days826" : @(errSecCertificateValidityPeriodTooLong),
    @"sha1" : @(errSecNotTrusted),
    @"rsa1024" : @(errSecNotTrusted),
    @"rsa2048" : @0,
  };
  for (NSString *name in wanted) {
    EQ((@[ name, @(evaluate(trustOf(@[ certificate(name) ], @[ ca ], @"localhost"))) ]), (@[ name, wanted[name] ]));
    EQ((@[ name, @(evaluate(trustOf(@[ certificate(name) ], @[ ca ], nil))) ]), (@[ name, @0 ]));  // for anything
  }
  // A client's
  id policy = CFBridgingRelease(SecPolicyCreateSSL(false, NULL));
  for (NSString *name in @[ @"client", @"nothing", @"good" ]) {
    id trust = trustOf(@[ certificate(name) ], @[ ca ], nil);
    EQI(SecTrustSetPolicies((__bridge SecTrustRef)trust, (__bridge CFTypeRef)policy), errSecSuccess);
    EQI(evaluate(trust), [name isEqual:@"good"] ? errSecNotTrusted : 0);
  }
  // Names
  EQI(evaluate(trustOf(@[ good ], @[ ca ], @"localhost.")), 0);
  EQI(evaluate(trustOf(@[ good ], @[ ca ], @"LOCALHOST")), 0);
  unichar half = 0xD800;
  for (NSString *name in @[
         @"", @".", @".localhost", @"localhost..", @"localhost\0", @"localhost\0.example.com",
         [NSString stringWithCharacters:&half length:1]
       ])
    EQI(evaluate(trustOf(@[ good ], @[ ca ], name)), errSecHostNameMismatch);
  // Without policies there would be nothing left to check
  id trust = trustOf(@[ good ], @[ ca ], @"example.com");
  EQI(SecTrustSetPolicies((__bridge SecTrustRef)trust, NULL), errSecParam);
  EQI(evaluate(trust), errSecHostNameMismatch);
}
static void setHost(id trust, NSString *host) {
  id policy = CFBridgingRelease(SecPolicyCreateSSL(true, (__bridge CFStringRef)host));
  EQI(SecTrustSetPolicies((__bridge SecTrustRef)trust, (__bridge CFTypeRef)policy), errSecSuccess);
}
static void CheckExceptions(id ca, id good) {
  // What was wrong when the app took the exceptions is accepted, and nothing else.
  id trust = trustOf(@[ good ], @[], @"localhost");
  SecTrustRef t = (__bridge SecTrustRef)trust;
  EQI(evaluate(trust), errSecNotTrusted);
  EQI(SecTrustSetExceptions(t, (__bridge CFDataRef)CFBridgingRelease(SecTrustCopyExceptions(t))), YES);
  EQI(evaluate(trust), 0);
  setHost(trust, @"example.com");
  EQI(evaluate(trust), errSecHostNameMismatch);
  setHost(trust, @"localhost");
  EQI(evaluate(trust), 0);
  NSDate *later = [NSDate dateWithTimeIntervalSinceNow:400 * 86400.0];
  SecTrustSetVerifyDate(t, (__bridge CFDateRef)later);
  EQI(evaluate(trust), errSecCertificateExpired);
  // Several at once
  setHost(trust, @"example.com");
  EQI(SecTrustSetExceptions(t, (__bridge CFDataRef)CFBridgingRelease(SecTrustCopyExceptions(t))), YES);
  EQI(evaluate(trust), 0);
  EQI(SecTrustSetExceptions(t, NULL), NO);
  EQI(evaluate(trust), errSecNotTrusted);
  id another = trustOf(@[ certificate(@"bad") ], @[], @"localhost");
  EQI(SecTrustSetExceptions((__bridge SecTrustRef)another,
                            (__bridge CFDataRef)CFBridgingRelease(SecTrustCopyExceptions(t))),
      NO);
}
static void CheckTrustInThreads(id ca, id good, id bad) {
  id trust = trustOf(@[ good ], @[ ca ], @"localhost");
  SecTrustRef t = (__bridge SecTrustRef)trust;
  __block _Atomic int wrong = 0;
  dispatch_apply(400, dispatch_get_global_queue(0, 0), ^(size_t i) {
    CFArrayRef anchors = NULL, policies = NULL;
    SecTrustResultType result;
    switch (i % 5) {
      case 0: SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef) @[ i % 2 ? ca : bad ]); break;
      case 1: SecTrustSetVerifyDate(t, (__bridge CFDateRef)[NSDate date]); break;
      case 2: SecTrustSetExceptions(t, (__bridge CFDataRef)CFBridgingRelease(SecTrustCopyExceptions(t))); break;
      case 3: setHost(trust, @"localhost"); break;
      default: SecTrustEvaluate(t, &result);
    }
    SecTrustCopyCustomAnchorCertificates(t, &anchors), SecTrustCopyPolicies(t, &policies);
    if (CFArrayGetCount(anchors) != 1 || CFArrayGetCount(policies) != 1 || !SecTrustGetCertificateCount(t) ||
        !SecTrustGetVerifyTime(t))
      wrong++;
    CFRelease(anchors), CFRelease(policies);
  });
  EQI(wrong, 0);
}
void CheckTrust(void) {
  id ca = certificate(@"ca"), good = certificate(@"good"), bad = certificate(@"bad");
  // A session's challenge: the path up to the root, which the server does not send
  Trust *trust = [Trust new];
  NSURLSession *s = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:trust delegateQueue:nil];
  EQI(get(s, [NSURL URLWithString:[env("CHECKNET_TLS") stringByAppendingString:@"/text"]]).response.statusCode, 200);
  EQ(chainOf(trust.trust), (@[ good, ca ]));
  SecTrustRef t = (__bridge SecTrustRef)trust.trust;
  SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef) @[ ca ]);
  EQI(evaluate(trust.trust), 0);
  EQ(chainOf(trust.trust), (@[ good, ca ]));
  SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef) @[ good ]);
  EQI(evaluate(trust.trust), 0);
  EQ(chainOf(trust.trust), (@[ good ]));
  SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef) @[ bad ]);
  EQI(evaluate(trust.trust), errSecNotTrusted);
  SecTrustSetAnchorCertificatesOnly(t, false);
  EQI(evaluate(trust.trust), 0);
  SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef) @[ bad ]);  // only these again
  EQI(evaluate(trust.trust), errSecNotTrusted);
  SecTrustSetAnchorCertificates(t, NULL);
  EQI(evaluate(trust.trust), 0);
  SecTrustSetAnchorCertificatesOnly(t, true);  // none at all
  EQI(evaluate(trust.trust), errSecNotTrusted);
  // A server that sends somebody else's certificate behind its own: it is not part of the path, and trust in it does not help
  EQI(get(s, [NSURL URLWithString:[env("CHECKNET_PADDED") stringByAppendingString:@"/text"]]).response.statusCode, 200);
  t = (__bridge SecTrustRef)trust.trust;
  EQI(SecTrustGetCertificateCount(t), 2);
  EQ((__bridge id)SecTrustGetCertificateAtIndex(t, 1), ca);
  EQ(chainOf(trust.trust), (@[ good, ca ]));
  SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef) @[ bad ]);
  EQI(evaluate(trust.trust), errSecNotTrusted);
  EQI([chainOf(trust.trust) containsObject:bad], NO);
  // One that has the name of the CA but did not sign is not part of the path either.
  id twin = certificate(@"twin"), alone = trustOf(@[ good, twin ], @[ twin ], nil);
  EQI(evaluate(alone), errSecNotTrusted);
  EQ(chainOf(alone), (@[ good ]));
  // Chains of the app's own
  EQI(evaluate(trustOf(@[ good, bad ], @[ bad ], nil)), errSecNotTrusted);
  EQI(evaluate(trustOf(@[ good ], @[ ca ], @"localhost")), 0);
  EQI(evaluate(trustOf(@[ good ], @[ ca ], @"127.0.0.1")), 0);
  EQI(evaluate(trustOf(@[ good ], @[ ca ], @"example.com")), errSecHostNameMismatch);
  EQI(evaluate(trustOf(@[ good ], @[], nil)), errSecNotTrusted);
  EQI(evaluate(trustOf(@[ bad ], nil, nil)), errSecNotTrusted);
  EQI(evaluate(trustOf(@[ bad ], @[ bad ], @"localhost")), 0);
  id later = trustOf(@[ good ], @[ ca ], nil);
  t = (__bridge SecTrustRef)later;
  SecTrustResultType result;
  SecTrustSetVerifyDate(t, (__bridge CFDateRef)[NSDate dateWithTimeIntervalSinceNow:400 * 86400.0]);
  EQI(evaluate(later), errSecCertificateExpired);
  SecTrustEvaluate(t, &result);
  EQI(result, kSecTrustResultRecoverableTrustFailure);
  NSData *exceptions = CFBridgingRelease(SecTrustCopyExceptions(t));
  EQI(SecTrustSetExceptions(t, (__bridge CFDataRef)exceptions), YES);
  SecTrustEvaluate(t, &result);
  EQI(result, kSecTrustResultProceed);
  SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef) @[ bad ]);  // another error than the one that was accepted
  EQI(evaluate(later), errSecNotTrusted);
  SecTrustSetVerifyDate(t, (__bridge CFDateRef)[NSDate dateWithTimeIntervalSinceNow:-86400.0]);
  SecTrustSetAnchorCertificates(t, (__bridge CFArrayRef) @[ ca ]);
  EQI(evaluate(later), errSecCertificateNotValidYet);
  CheckAnchors(ca, good, bad);
  CheckServerCertificates(ca, good);
  CheckExceptions(ca, good);
  CheckTrustInThreads(ca, good, bad);
}

// ---- With other launch options ----
void CheckOffline(void) {
  Answer *a = get(fresh(), @"/text");
  EQI(a.error.code, NSURLErrorNotConnectedToInternet);
  EQ(a.error.localizedDescription, @"The Internet connection appears to be offline.");
  EQ(get(fresh(), [NSURL URLWithString:@"data:,x"]).text, @"x");
  EQI([NSData dataWithContentsOfURL:at(@"/text")], nil);
}
void CheckProxy(void) {
  EQ(get(fresh(), [NSURL URLWithString:@"http://allowed.test/through?a=b"]).text, @"from the proxy");
  EQI(get(fresh(), [NSURL URLWithString:[env("CHECKNET_TLS") stringByAppendingString:@"/echo"]]).response.statusCode, 200);
  EQI(get(fresh(), [NSURL URLWithString:[env("CHECKNET_UNTRUSTED") stringByAppendingString:@"/text"]]).error.code, NSURLErrorServerCertificateUntrusted);
  CheckOwnTrustByName();
}

// ---- Streams, handles and pipes ----
@interface StreamLog : NSObject <NSStreamDelegate>
@property(strong) NSMutableString *log;
@property(strong) NSMutableData *data;
@end
@implementation StreamLog
- (void)stream:(NSStream *)s handleEvent:(NSStreamEvent)e {
  [self.log appendFormat:@"%lu ", (unsigned long)e];
  if (e != NSStreamEventHasBytesAvailable) return;
  uint8_t buffer[4];
  NSInteger n = [(NSInputStream *)s read:buffer maxLength:4];
  if (n > 0) [self.data appendBytes:buffer length:n];
}
@end
// Has both ends of a pair and hears what happens at one.
@interface StreamOwner : NSObject <NSStreamDelegate>
@property int events;
@end
@implementation StreamOwner {
  NSInputStream *_from;
  NSOutputStream *_to;
}
- (void)open {
  NSInputStream *from;
  NSOutputStream *to;
  [NSStream getBoundStreamsWithBufferSize:1 inputStream:&from outputStream:&to];
  _from = from;
  _to = to;
  [_from open];
  [_to open];
  _to.delegate = self;
  [_to scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
}
- (void)stream:(NSStream *)s handleEvent:(NSStreamEvent)e { self.events++; }
- (void)dealloc { _from = nil; }  // first, which is news for the other end
@end
void CheckStreams(void) {
  uint8_t buffer[16];
  NSInputStream *in = [NSInputStream inputStreamWithData:[@"abcdef" dataUsingEncoding:NSUTF8StringEncoding]];
  EQI(in.streamStatus, NSStreamStatusNotOpen);
  [in open];
  OK(in.hasBytesAvailable);
  EQI([in read:buffer maxLength:4], 4);
  EQI([in read:buffer maxLength:4], 2);
  EQI([in read:buffer maxLength:4], 0);
  EQI(in.streamStatus, NSStreamStatusAtEnd);
  [in close];
  EQI(in.streamStatus, NSStreamStatusClosed);
  NSOutputStream *out = [NSOutputStream outputStreamToMemory];
  [out open];
  EQI([out write:(const uint8_t *)"xyz" maxLength:3], 3);
  EQ([out propertyForKey:NSStreamDataWrittenToMemoryStreamKey], [@"xyz" dataUsingEncoding:NSUTF8StringEncoding]);
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"stream"];
  for (int i = 0; i < 2; i++) {
    out = [NSOutputStream outputStreamToFileAtPath:path append:i];
    [out open];
    [out write:(const uint8_t *)"12345" maxLength:5];
    [out close];
  }
  EQ(([NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL]), @"1234512345");
  in = [NSInputStream inputStreamWithFileAtPath:@"/none"];
  [in open];
  EQI(in.streamStatus, NSStreamStatusError);
  EQI(in.streamError.code, 2);

  StreamLog *log = [StreamLog new];
  log.log = [NSMutableString string];
  log.data = [NSMutableData data];
  in = [NSInputStream inputStreamWithData:[@"abcdef" dataUsingEncoding:NSUTF8StringEncoding]];
  in.delegate = log;
  [in scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
  [in open];
  OK(Wait(3, ^{ return (BOOL)([log.log rangeOfString:@"16"].length > 0); }));
  EQ(log.log, @"1 2 2 16 ");
  EQI(log.data.length, 6);
  NSInputStream *from;
  NSOutputStream *to;
  [NSStream getBoundStreamsWithBufferSize:8 inputStream:&from outputStream:&to];
  [from open];
  [to open];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    const uint8_t *text = (const uint8_t *)"a long text that does not fit";
    for (NSInteger done = 0, n; done < 29 && (n = [to write:text + done maxLength:29 - done]) > 0; done += n) {}
    [to close];
  });
  NSMutableData *got = [NSMutableData data];
  for (NSInteger n; (n = [from read:buffer maxLength:16]) > 0;) [got appendBytes:buffer length:n];
  EQ(([[NSString alloc] initWithData:got encoding:NSUTF8StringEncoding]), @"a long text that does not fit");
  // An end that is let go without close is closed, and the other one does not wait for it.
  for (int reads = 0; reads < 2; reads++) {
    __block NSInteger last = -2;
    @autoreleasepool {
      NSInputStream *i;
      NSOutputStream *o;
      [NSStream getBoundStreamsWithBufferSize:4 inputStream:&i outputStream:&o];
      [i open];
      [o open];
      EQI([o write:(const uint8_t *)"1234" maxLength:4], 4);
      if (reads) dispatch_async(dispatch_get_global_queue(0, 0), ^{
        uint8_t bytes[4];
        EQI([i read:bytes maxLength:4], 4);
        last = [i read:bytes maxLength:4];
      });
      else dispatch_async(dispatch_get_global_queue(0, 0), ^{ last = [o write:(const uint8_t *)"5" maxLength:1]; });
      Wait(0.2, ^{ return NO; });
      EQI(last, -2);  // it waits
    }
    OK(Wait(3, ^{ return (BOOL)(last != -2); }));
    EQI(last, reads ? 0 : -1);
  }
  // The same for one that waits in a run loop
  log = [StreamLog new];
  log.log = [NSMutableString string];
  @autoreleasepool {
    NSInputStream *i;
    [NSStream getBoundStreamsWithBufferSize:1 inputStream:&i outputStream:&to];
    [i open];
    [to open];
    EQI([to write:(const uint8_t *)"1" maxLength:1], 1);
    to.delegate = log;
    [to scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
    Wait(0.2, ^{ return NO; });
    EQ(log.log, @"1 ");
  }
  BOOL told = Wait(3, ^{ return [log.log isEqual:@"1 4 "]; });  // there is room, for a write that hears the truth
  OK(told);
  if (told) EQI([to write:(const uint8_t *)"2" maxLength:1], -1);
  OK(Wait(3, ^{ return [log.log isEqual:@"1 4 8 "]; }));
  [to close];
  // Nobody hears of it after the delegate is gone, nor does whatever has its memory now.
  @autoreleasepool {
    StreamOwner *owner = [StreamOwner new];
    @autoreleasepool { [owner open]; }  // so that nobody else keeps the streams
    OK(Wait(3, ^{ return (BOOL)(owner.events == 2); }));
  }
  NSMutableArray<StreamOwner *> *others = [NSMutableArray array];
  while (others.count < 100) [others addObject:[StreamOwner new]];
  Wait(0.2, ^{ return NO; });
  int heard = 0;
  for (StreamOwner *other in others) heard += other.events;
  EQI(heard, 0);

  // Handles
  EQI([NSFileHandle fileHandleForReadingAtPath:@"/none"], nil);
  NSError *e = nil;
  EQI([NSFileHandle fileHandleForReadingFromURL:[NSURL fileURLWithPath:@"/none"] error:&e], nil);
  EQI(e.code, NSFileReadNoSuchFileError);
  NSFileHandle *h = [NSFileHandle fileHandleForUpdatingAtPath:path];
  EQI([h seekToEndOfFile], 10);
  [h writeData:[@"end" dataUsingEncoding:NSUTF8StringEncoding]];
  [h seekToFileOffset:8];
  EQ(([[NSString alloc] initWithData:[h readDataOfLength:3] encoding:NSUTF8StringEncoding]), @"45e");
  EQI(h.offsetInFile, 11);
  EQI([h readDataToEndOfFile].length, 2);
  EQI([h readDataToEndOfFile].length, 0);
  [h truncateFileAtOffset:4];
  EQI(h.offsetInFile, 4);
  EQI([NSData dataWithContentsOfFile:path].length, 4);
  [h closeFile];
  EQ(Raises(^{ [h readDataToEndOfFile]; }), NSFileHandleOperationException);
  NSPipe *p = [NSPipe pipe];
  __block NSString *read = nil;
  p.fileHandleForReading.readabilityHandler = ^(NSFileHandle *x) {
    NSData *d = x.availableData;
    if (d.length) read = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    else x.readabilityHandler = nil;
  };
  [p.fileHandleForWriting writeData:[@"through" dataUsingEncoding:NSUTF8StringEncoding]];
  OK(Wait(3, ^{ return (BOOL)(read != nil); }));
  EQ(read, @"through");
  [p.fileHandleForWriting closeFile];
  OK(Wait(3, ^{ return (BOOL)(p.fileHandleForReading.readabilityHandler == nil); }));
}
