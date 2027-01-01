// What a server, or the network in between, may not do to an app: where redirects lead, who gets a cookie, and
// connections that the app has refused. And the old NSURLConnection, whose delegate decides about the same things.
#import "Net.h"
#import <Security/Security.h>
#include <unistd.h>

static NSURLSession *with(id delegate) {
  NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  return [NSURLSession sessionWithConfiguration:c delegate:delegate delegateQueue:nil];
}
static NSString *redirectTo(NSString *url) {
  NSString *q = [url stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
  return [@"/redirect/1?to=" stringByAppendingString:q];
}

// ---- Redirects ----
@interface Guide : NSObject <NSURLSessionTaskDelegate>
@property(copy) NSURLRequest * (^choose)(NSURLRequest *);
@property(strong) NSURL *proposed;
@end
@implementation Guide
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r
        newRequest:(NSURLRequest *)q completionHandler:(void (^)(NSURLRequest *))done {
  self.proposed = q.URL;
  done(self.choose(q));
}
@end
// hop://here/to?URL redirects to that URL, everything else at hop: is "landed".
static NSHTTPURLResponse *answer(NSURL *u, int status) {
  return [[NSHTTPURLResponse alloc] initWithURL:u statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:@{}];
}
@interface Hop : NSURLProtocol
@end
@implementation Hop
+ (BOOL)canInitWithRequest:(NSURLRequest *)r { return [r.URL.scheme isEqualToString:@"hop"]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r { return r; }
- (void)startLoading {
  NSURL *u = self.request.URL;
  if ([u.path isEqualToString:@"/to"]) {
    NSURLRequest *next = [NSURLRequest requestWithURL:[NSURL URLWithString:u.query.stringByRemovingPercentEncoding]];
    [self.client URLProtocol:self wasRedirectedToRequest:next redirectResponse:answer(u, 302)];
    return;
  }
  [self.client URLProtocol:self didReceiveResponse:answer(u, 200) cacheStoragePolicy:NSURLCacheStorageNotAllowed];
  [self.client URLProtocol:self didLoadData:[@"landed" dataUsingEncoding:NSUTF8StringEncoding]];
  [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end
static NSURL *hop(NSString *to) {
  NSString *q = [to stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
  return [NSURL URLWithString:[@"hop://here/to?" stringByAppendingString:q]];
}

void CheckRedirects(void) {
  NSURL *file = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"secret.txt"];
  [@"secret" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  NSURLSession *s = fresh();
  NSArray *others = @[@"FILE:///etc/passwd", @"data:text/plain,made%20up", @"about:blank", @"foo://bar"];
  for (NSString *to in [others arrayByAddingObject:file.absoluteString]) {
    Answer *a = get(s, redirectTo(to));
    EQI(a.error.code, NSURLErrorUnsupportedURL);
    EQ([a.error.userInfo[NSURLErrorFailingURLErrorKey] absoluteString], to);
    EQ(a.text, nil);
  }
  EQ(get(s, redirectTo(at(@"/text").absoluteString)).text, @"hello");
  __block NSURL *kept = nil;
  __block NSError *error = nil;
  NSURL *download = at(redirectTo(file.absoluteString));
  [[s downloadTaskWithURL:download completionHandler:^(NSURL *where, NSURLResponse *r, NSError *e) {
    kept = where;
    error = e;
  }] resume];
  OK(Wait(10, ^{ return (BOOL)(error || kept); }));
  EQ(kept, nil);
  EQI(error.code, NSURLErrorUnsupportedURL);

  // The delegate hears of every address, as apps need it that wait for a sign-in page to lead back to them, and may
  // keep the response. What it lets through is judged all the same, and so is what it makes up.
  Guide *guide = [Guide new];
  s = with(guide);
  guide.choose = ^(NSURLRequest *r) { return (NSURLRequest *)nil; };
  Answer *a = get(s, redirectTo(@"checknet://back?code=7"));
  EQ(guide.proposed.absoluteString, @"checknet://back?code=7");
  EQI(a.response.statusCode, 302);
  EQ(a.error, nil);
  guide.choose = ^(NSURLRequest *r) { return r; };
  EQI(get(s, redirectTo(file.absoluteString)).error.code, NSURLErrorUnsupportedURL);
  EQ(guide.proposed, file);
  EQ(get(s, @"/redirect/1").text, @"hello");
  guide.choose = ^(NSURLRequest *r) { return [NSURLRequest requestWithURL:file]; };
  EQI(get(s, @"/redirect/1").error.code, NSURLErrorUnsupportedURL);

  // An app's own protocol leads to its own scheme and to the web, but not to a file: it may be passing on what a server
  // said.
  NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  c.protocolClasses = @[[Hop class]];
  s = [NSURLSession sessionWithConfiguration:c];
  EQ(get(s, hop(@"hop://here/there")).text, @"landed");
  EQ(get(s, hop(at(@"/text").absoluteString)).text, @"hello");
  a = get(s, hop(file.absoluteString));
  EQI(a.error.code, NSURLErrorUnsupportedURL);
  EQ(a.text, nil);
  EQI(get(s, hop(@"data:,x")).error.code, NSURLErrorUnsupportedURL);
  EQI(get(s, redirectTo(@"hop://here/there")).error.code, NSURLErrorUnsupportedURL);
  EQ(get(s, file).text, @"secret");  // the app itself may
}

// ---- Cookies ----
void CheckCookies(void) {
  // Host, the Domain attribute, and the cookie's domain or "" when it is refused (RFC 6265, 5.3)
  static const char *const rows[][3] = {
      {"www.example.com", "example.com", ".example.com"}, {"www.example.com", ".example.com", ".example.com"},
      {"www.example.com", "WWW.Example.com", ".www.example.com"}, {"example.com", "example.com", ".example.com"},
      {"www.example.com", "com", ""}, {"www.example.com", ".com", ""}, {"example.com", ".com", ""},
      {"www.example.com", ".com.", ""}, {"shop.example.co.uk", ".co.uk", ""}, {"shop.example.co.uk", "co.uk", ""},
      {"shop.example.co.uk", "example.co.uk", ".example.co.uk"}, {"example.com.au", ".com.au", ""},
      {"a.or.jp", "or.jp", ""}, {"mine.github.io", ".github.io", ""},
      {"mine.github.io", "mine.github.io", ".mine.github.io"}, {"www.example.com", "ample.com", ""},
      {"www.example.com", "other.example.com", ""}, {"example.com", "www.example.com", ""},
      {"www.example.com", "example.org", ""},
      // A suffix that is the host itself makes a cookie of that host alone; so does an attribute that says nothing.
      {"localhost", "localhost", "localhost"}, {"localhost", ".localhost", "localhost"}, {"co.uk", "co.uk", "co.uk"},
      {"www.example.com", "", "www.example.com"}, {"www.example.com", ".", "www.example.com"},
      {"127.0.0.1", "127.0.0.1", "127.0.0.1"}, {"127.0.0.1", "0.0.1", ""}, {"127.0.0.1", ".0.0.1", ""},
      {"10.0.0.1", "example.com", ""}};
  for (size_t i = 0; i < sizeof rows / sizeof *rows; i++) {
    NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"https://%s/", rows[i][0]]];
    NSDictionary *fields = @{@"Set-Cookie" : [NSString stringWithFormat:@"session=x; Domain=%s", rows[i][1]]};
    NSString *domain = [NSHTTPCookie cookiesWithResponseHeaderFields:fields forURL:u].firstObject.domain;
    gChecks++;
    if (![domain ?: @"" isEqual:@(rows[i][2])])
      Report(__FILE__, __LINE__, [NSString stringWithFormat:@"%s sets a cookie for %s", rows[i][0], rows[i][1]],
             [NSString stringWithFormat:@"got %@, want %s", domain, rows[i][2]]);
  }
  NSHTTPCookieStorage *jar = NSURLSessionConfiguration.ephemeralSessionConfiguration.HTTPCookieStorage;
  NSURL *from = [NSURL URLWithString:@"https://www.example.com/"];
  NSDictionary *fields = @{@"Set-Cookie" : @"a=1; Domain=.com, b=2; Domain=example.com, c=3"};
  [jar setCookies:[NSHTTPCookie cookiesWithResponseHeaderFields:fields forURL:from] forURL:from mainDocumentURL:nil];
  NSUInteger (^to)(NSString *) = ^(NSString *host) {
    return [jar cookiesForURL:[NSURL URLWithString:[NSString stringWithFormat:@"https://%@/", host]]].count;
  };
  EQI(to(@"www.example.com"), 2);
  EQI(to(@"example.com"), 1);
  EQI(to(@"a.b.example.com"), 1);
  EQI(to(@"badexample.com"), 0);
  EQI(to(@"other.com"), 0);
}

// ---- A server that the app does not trust ----
static NSURL *secure(NSString *path) {
  return [NSURL URLWithString:[env("CHECKNET_TLS") stringByAppendingString:path]];
}
@interface Doorman : NSObject <NSURLSessionDelegate>
@property int asked;
@property NSURLSessionAuthChallengeDisposition answer;
@property(strong) NSURLSessionTask *cancels;  // instead of an answer
@property(copy) NSURLCredential * (^credential)(SecTrustRef);  // another one than for the trust
@property OSStatus status;  // what the app's own look at the trust said
@end
@implementation Doorman
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  self.asked++;
  SecTrustRef trust = c.protectionSpace.serverTrust;
  CFErrorRef error = NULL;
  self.status = SecTrustEvaluateWithError(trust, &error) ? errSecSuccess : (OSStatus)CFErrorGetCode(error);
  if (error) CFRelease(error);
  if (self.cancels) [self.cancels cancel];
  else if (self.credential) done(self.answer, self.credential(trust));
  else done(self.answer, self.answer ? nil : [NSURLCredential credentialForTrust:trust]);
}
@end
void CheckRefused(void) {
  // Whatever the version of HTTP: the refused connection is gone, so the next request asks again and does not reach the
  // server either.
  NSDictionary *servers = @{@"/refused" : secure(@"/refused"), @"/two" : [NSURL URLWithString:env("CHECKNET_TWO")]};
  for (NSString *count in servers) {
    NSString *counter = [@"/count" stringByAppendingString:count];
    Doorman *doorman = [Doorman new];
    NSURLSession *s = with(doorman);
    int before = get(fresh(), counter).text.intValue;
    for (int i = 0; i < 3; i++) {
      doorman.answer = NSURLSessionAuthChallengeCancelAuthenticationChallenge;
      if (i == 2) doorman.answer = NSURLSessionAuthChallengeRejectProtectionSpace;
      EQI(get(s, servers[count]).error.code, NSURLErrorCancelled);
      EQI(doorman.asked, i + 1);
    }
    __block NSError *error = nil;
    doorman.cancels = [s dataTaskWithURL:servers[count] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
      error = e;
    }];
    [doorman.cancels resume];
    OK(Wait(10, ^{ return (BOOL)(error != nil); }));
    EQI(error.code, NSURLErrorCancelled);
    doorman.cancels = nil;
    EQI(get(fresh(), counter).text.intValue, before);
    doorman.answer = NSURLSessionAuthChallengeUseCredential;
    doorman.asked = 0;
    EQI(get(s, servers[count]).data.length > 0, YES);
    EQI(get(s, servers[count]).data.length > 0, YES);
    EQI(doorman.asked, 1);  // one that was accepted stays open
    EQI(get(fresh(), counter).text.intValue, before + 2);
  }
}

// ---- A server that only the app trusts ----
static NSURL *untrusted(NSString *host, NSString *path) {
  NSURLComponents *u = [NSURLComponents componentsWithString:[env("CHECKNET_UNTRUSTED") stringByAppendingString:path]];
  if (host) u.host = host;
  return u.URL;
}
@interface TaskDoorman : NSObject <NSURLSessionTaskDelegate>
@property int asked;
@end
@implementation TaskDoorman
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didReceiveChallenge:(NSURLAuthenticationChallenge *)c
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  self.asked++;
  done(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:c.protectionSpace.serverTrust]);
}
@end
void CheckOwnTrust(void) {
  Doorman *doorman = [Doorman new];
  NSURLSession *s = with(doorman);
  int before = get(fresh(), @"/count/own").text.intValue;
  // Only a credential for the trust lets it in; anything else leaves the system's refusal, and no request is sent.
  doorman.answer = NSURLSessionAuthChallengePerformDefaultHandling;
  EQI(get(s, untrusted(nil, @"/own")).error.code, NSURLErrorServerCertificateUntrusted);
  EQI(doorman.asked, 1);
  EQI(doorman.status, errSecNotTrusted);
  doorman.answer = NSURLSessionAuthChallengeUseCredential;
  doorman.credential = ^NSURLCredential *(SecTrustRef t) { return nil; };
  EQI(get(s, untrusted(nil, @"/own")).error.code, NSURLErrorServerCertificateUntrusted);
  doorman.credential = ^(SecTrustRef t) {
    return [NSURLCredential credentialWithUser:@"a" password:@"b" persistence:NSURLCredentialPersistenceNone];
  };
  EQI(get(s, untrusted(nil, @"/own")).error.code, NSURLErrorServerCertificateUntrusted);
  doorman.answer = NSURLSessionAuthChallengeCancelAuthenticationChallenge;
  EQI(get(s, untrusted(nil, @"/own")).error.code, NSURLErrorCancelled);
  EQI(doorman.asked, 4);
  EQI(get(fresh(), @"/count/own").text.intValue, before);
  doorman.answer = NSURLSessionAuthChallengeUseCredential;
  doorman.credential = nil;
  EQ(get(s, untrusted(nil, @"/text")).text, @"hello");
  EQI(doorman.asked, 5);
  // The body goes out once, also one from a stream, which cannot be read twice.
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:untrusted(nil, @"/echo")];
  r.HTTPMethod = @"POST";
  r.HTTPBodyStream = [NSInputStream inputStreamWithData:[@"a stream" dataUsingEncoding:NSUTF8StringEncoding]];
  EQ(get(s, r).json[@"body"], @"a stream");
  EQI(doorman.asked, 5);  // over the connection that is still open
  // It holds for this session alone.
  EQI(get(fresh(), untrusted(nil, @"/text")).error.code, NSURLErrorServerCertificateUntrusted);
  Doorman *other = [Doorman new];
  other.answer = NSURLSessionAuthChallengePerformDefaultHandling;
  EQI(get(with(other), untrusted(nil, @"/text")).error.code, NSURLErrorServerCertificateUntrusted);
  EQI(get(with(other), secure(@"/text")).response.statusCode, 200);
  EQI(other.status, errSecSuccess);
  // Nor does what a task's own delegate accepts hold for the others of its session, which have not been asked.
  s = with(other);
  TaskDoorman *own = [TaskDoorman new];
  for (int i = 0; i < 2; i++) {
    NSURLSessionDataTask *t = [s dataTaskWithURL:untrusted(nil, @"/text")];
    t.delegate = own;
    [t resume];
    OK(Wait(10, ^{ return (BOOL)(t.state == NSURLSessionTaskStateCompleted); }));
    EQI([(NSHTTPURLResponse *)t.response statusCode], 200);
    EQI(own.asked, 1);
    other.asked = 0;
    EQI(get(s, untrusted(nil, @"/text")).error.code, NSURLErrorServerCertificateUntrusted);
    EQI(other.asked, 1);
  }
}
// Through the proxy, which knows the names. App Transport Security: only allowed.test has an exception in Info.plist.
void CheckOwnTrustByName(void) {
  Doorman *doorman = [Doorman new];
  EQ(get(with(doorman), untrusted(@"allowed.test", @"/text")).text, @"hello");
  EQI(doorman.asked, 1);
  EQI(get(with(doorman), untrusted(@"other.test", @"/text")).error.code, NSURLErrorServerCertificateUntrusted);
  EQI(doorman.asked, 1);
}

// ---- NSURLConnection ----
static NSString *methodOf(NSURLProtectionSpace *p) {
  return [p.authenticationMethod substringFromIndex:@"NSURLAuthenticationMethod".length];
}
@interface Old : NSObject
@property(strong) NSMutableString *log;
@property(strong) NSMutableData *data;
@property(strong) NSError *error;
@property(strong) NSHTTPURLResponse *response;
@property(strong) NSURLCredential *credential;
@property(copy) NSURLRequest * (^choose)(NSURLRequest *, NSURLResponse *);
@property BOOL done, refuse, uncached, twice, careful;  // careful: leaves a certificate to the system
@property(strong) NSURLAuthenticationChallenge *challenge;
@end
@implementation Old
- (instancetype)init {
  if ((self = [super init])) {
    _log = [NSMutableString string];
    _data = [NSMutableData data];
  }
  return self;
}
- (void)say:(NSString *)s {
  OK(NSThread.isMainThread);
  if (![self.log hasSuffix:[s stringByAppendingString:@" "]]) [self.log appendFormat:@"%@ ", s];
}
- (NSURLRequest *)connection:(NSURLConnection *)c willSendRequest:(NSURLRequest *)r
            redirectResponse:(NSURLResponse *)from {
  long status = from ? (long)((NSHTTPURLResponse *)from).statusCode : 0;
  [self say:[NSString stringWithFormat:@"send%ld:%@", status, r.URL.path]];
  return self.choose ? self.choose(r, from) : r;
}
- (void)connection:(NSURLConnection *)c didSendBodyData:(NSInteger)n totalBytesWritten:(NSInteger)written
    totalBytesExpectedToWrite:(NSInteger)all {
  [self say:[NSString stringWithFormat:@"sent%ld", (long)all]];
}
- (void)connection:(NSURLConnection *)c didReceiveResponse:(NSURLResponse *)r {
  [self say:@"response"];
  self.response = (NSHTTPURLResponse *)r;
}
- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)d {
  [self say:@"data"];
  [self.data appendData:d];
}
- (NSCachedURLResponse *)connection:(NSURLConnection *)c willCacheResponse:(NSCachedURLResponse *)r {
  [self say:@"cache"];
  return self.uncached ? nil : r;
}
- (void)connectionDidFinishLoading:(NSURLConnection *)c {
  [self say:@"finish"];
  self.done = YES;
}
- (void)connection:(NSURLConnection *)c didFailWithError:(NSError *)e {
  [self say:[NSString stringWithFormat:@"error%ld", (long)e.code]];
  self.error = e;
  self.done = YES;
}
- (void)answer:(NSURLAuthenticationChallenge *)c {
  NSURLProtectionSpace *p = c.protectionSpace;
  [self say:[NSString stringWithFormat:@"%@%ld", methodOf(p), (long)c.previousFailureCount]];
  self.challenge = c;
  NSURLCredential *with = c.previousFailureCount ? nil : self.credential;
  if (p.serverTrust && !self.careful) with = [NSURLCredential credentialForTrust:p.serverTrust];
  if (self.refuse) [c.sender cancelAuthenticationChallenge:c];
  else if (with) [c.sender useCredential:with forAuthenticationChallenge:c];
  else [c.sender continueWithoutCredentialForAuthenticationChallenge:c];
  if (self.twice) [c.sender cancelAuthenticationChallenge:c];  // the first one counts
}
@end
@interface OldModern : Old
@end
@implementation OldModern
- (void)connection:(NSURLConnection *)c willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)what {
  [self answer:what];
}
- (BOOL)connection:(NSURLConnection *)c canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)p {
  [self say:@"wrong"];  // nobody asks for less when there is more
  return NO;
}
@end
@interface OldPair : Old
@property BOOL cannot;
@end
@implementation OldPair
- (BOOL)connection:(NSURLConnection *)c canAuthenticateAgainstProtectionSpace:(NSURLProtectionSpace *)p {
  [self say:[@"can" stringByAppendingString:methodOf(p)]];
  return !self.cannot;
}
- (void)connection:(NSURLConnection *)c didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
  [self answer:challenge];
}
@end
@interface OldLast : Old  // without canAuthenticate...: asked about passwords, not about trust
@property BOOL noStorage;
@end
@implementation OldLast
- (void)connection:(NSURLConnection *)c didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
  [self answer:challenge];
}
- (BOOL)connectionShouldUseCredentialStorage:(NSURLConnection *)c {
  [self say:@"storage"];
  return !self.noStorage;
}
@end
// Cancels in its first data. The load is over by then, but for what the delegate says about the cache.
@interface OldLeaver : Old
@end
@implementation OldLeaver
- (void)connection:(NSURLConnection *)c didReceiveData:(NSData *)d {
  [super connection:c didReceiveData:d];
  usleep(500000);
  [c cancel];
  self.done = YES;
}
@end
static void run(Old *old, id what) {
  [old.log setString:@""];
  old.data.length = 0;
  old.error = nil;
  old.response = nil;
  old.done = NO;
  if ([what isKindOfClass:[NSString class]]) what = at(what);
  NSURLRequest *r = [what isKindOfClass:[NSURL class]] ? [NSURLRequest requestWithURL:what] : what;
  __unused NSURLConnection *c = [NSURLConnection connectionWithRequest:r delegate:old];
  if (!Wait(10, ^{ return old.done; })) Report("Safety.m", __LINE__, @"the connection did not end", old.log);
}
static NSString *text(Old *old) { return [[NSString alloc] initWithData:old.data encoding:NSUTF8StringEncoding]; }
void CheckOldTrust(void) {
  for (int i = 0; i < 2; i++) {
    OldModern *lenient = [OldModern new], *strict = [OldModern new];  // one class, and only one of them accepts
    run(lenient, untrusted(nil, @"/text"));
    EQ(text(lenient), @"hello");
    strict.careful = YES;
    run(strict, untrusted(nil, @"/text"));
    EQI(strict.error.code, NSURLErrorServerCertificateUntrusted);
    EQ(strict.log, @"send0:/text ServerTrust0 error-1202 ");
  }
}

void CheckConnection(void) {
  Old *old = [Old new];
  run(old, @"/redirect/2");
  EQ(old.log, @"send0:/redirect/2 send302:/redirect/1 send302:/text response data finish ");
  EQ(text(old), @"hello");
  old.choose = ^(NSURLRequest *r, NSURLResponse *from) { return from ? nil : r; };
  run(old, @"/redirect/1");  // the redirect itself is the answer
  EQ(old.log, @"send0:/redirect/1 send302:/text response data finish ");
  EQI(old.response.statusCode, 302);
  old.choose = ^(NSURLRequest *r, NSURLResponse *from) {
    NSMutableURLRequest *more = [r mutableCopy];
    [more setValue:from ? @"second" : @"first" forHTTPHeaderField:from ? @"X-Two" : @"X-One"];
    return (NSURLRequest *)more;
  };
  run(old, redirectTo(@"/echo"));
  NSDictionary *echo = [NSJSONSerialization JSONObjectWithData:old.data options:0 error:NULL];
  EQ(echo[@"headers"][@"x-one"], @"first");
  EQ(echo[@"headers"][@"x-two"], @"second");
  old.choose = nil;
  run(old, redirectTo(@"file:///etc/passwd"));
  EQI(old.error.code, NSURLErrorUnsupportedURL);
  run(old, request(@"/text", @"POST", @"twelve bytes"));
  EQ(old.log, @"send0:/text sent12 response data finish ");

  [NSURLCache.sharedURLCache removeAllCachedResponses];
  old.uncached = YES;
  run(old, @"/cached/old");
  EQ(old.log, @"send0:/cached/old response data cache finish ");
  old.uncached = NO;
  run(old, @"/cached/old");
  EQ(text(old), @"copy 2");
  run(old, @"/cached/old");
  EQ(text(old), @"copy 2");
  [NSURLCache.sharedURLCache removeAllCachedResponses];
  // Cancelled before it says so: neither the load nor the delegate stays behind.
  __weak Old *asked = nil;
  __weak NSURLConnection *left = nil;
  NSURLConnection *kept = nil;
  for (int keep = 0; keep < 2; keep++) {
    @autoreleasepool {
      OldLeaver *leaver = [OldLeaver new];
      asked = leaver;
      left = [NSURLConnection connectionWithRequest:request(@"/cached/left", @"GET", nil) delegate:leaver];
      if (keep) kept = left;
      OK(Wait(10, ^{ return leaver.done; }));
      Wait(0.2, ^{ return NO; });
      EQ(leaver.log, @"send0:/cached/left response data ");
    }
    OK(Wait(5, ^{ return (BOOL)(!asked && (keep || !left)); }));
  }
  EQ([NSURLCache.sharedURLCache cachedResponseForRequest:kept.originalRequest], nil);

  // Passwords
  NSURLCredentialPersistence none = NSURLCredentialPersistenceNone;
  NSURLCredential *right = [NSURLCredential credentialWithUser:@"user" password:@"pa:ss" persistence:none];
  NSURLCredential *wrong = [NSURLCredential credentialWithUser:@"user" password:@"wrong" persistence:none];
  run(old, @"/auth");  // nobody to ask
  EQI(old.response.statusCode, 401);
  old = [OldModern new];
  old.credential = right;
  old.twice = YES;
  run(old, @"/auth");
  EQ(old.log, @"send0:/auth HTTPBasic0 response data finish ");
  EQ(text(old), @"welcome");
  old.credential = wrong;
  run(old, @"/auth");
  EQ(old.log, @"send0:/auth HTTPBasic0 HTTPBasic1 response data finish ");
  EQI(old.response.statusCode, 401);
  old.refuse = YES;
  run(old, @"/auth");
  EQ(old.log, @"send0:/auth HTTPBasic0 error-1012 ");
  EQ(old.error.domain, NSURLErrorDomain);
  EQ(old.error.userInfo[NSURLErrorFailingURLStringErrorKey], at(@"/auth").absoluteString);
  OldPair *pair = [OldPair new];
  pair.credential = right;
  run(pair, @"/auth");
  EQ(pair.log, @"send0:/auth canHTTPBasic HTTPBasic0 response data finish ");
  EQ(text(pair), @"welcome");
  pair.cannot = YES;
  run(pair, @"/auth");
  EQ(pair.log, @"send0:/auth canHTTPBasic response data finish ");
  EQI(pair.response.statusCode, 401);

  // The certificate: what the app refuses gets no request.
  int before = get(fresh(), @"/count/pinned").text.intValue;
  old = [OldModern new];
  old.refuse = YES;
  run(old, secure(@"/pinned"));
  EQ(old.log, @"send0:/pinned ServerTrust0 error-1012 ");
  pair.refuse = YES;
  pair.cannot = NO;
  run(pair, secure(@"/pinned"));
  EQ(pair.log, @"send0:/pinned canServerTrust ServerTrust0 error-1012 ");
  OK(SecTrustGetCertificateCount(pair.challenge.protectionSpace.serverTrust) == 2);
  EQI(get(fresh(), @"/count/pinned").text.intValue, before);
  old.refuse = pair.refuse = NO;
  run(old, secure(@"/text"));
  EQ(old.log, @"send0:/text ServerTrust0 response data finish ");
  run(pair, secure(@"/text"));  // what one class of delegates let through is not for another
  EQ(pair.log, @"send0:/text canServerTrust ServerTrust0 response data finish ");
  // The connection stays open for the next one of the class, which is not asked again.
  run(old, secure(@"/port"));
  EQ(old.log, @"send0:/port response data finish ");
  Old *next = [OldModern new];
  run(next, secure(@"/port"));
  EQ(next.log, @"send0:/port response data finish ");
  EQ(text(next), text(old));
  pair.cannot = YES;  // the system decides, on a connection of its own to another name of the server
  NSString *here = [secure(@"/text").absoluteString stringByReplacingOccurrencesOfString:@"localhost"
                                                                              withString:@"127.0.0.1"];
  run(pair, [NSURL URLWithString:here]);
  EQ(pair.log, @"send0:/text canServerTrust response data finish ");
  // Without a certificate to ask about, open connections are everybody's.
  run(old, @"/port");
  EQ(text(old), get(fresh(), @"/port").text);

  // Without canAuthenticate...; and the stored password, which is not used when the delegate says so.
  OldLast *last = [OldLast new];
  run(last, secure(@"/text"));
  EQ(last.log, @"send0:/text storage response data finish ");
  run(last, secure(@"/port"));
  EQ(text(last), get(fresh(), secure(@"/port")).text);
  last.credential = wrong;
  run(last, @"/auth");
  EQ(last.log, @"send0:/auth storage HTTPBasic0 HTTPBasic1 response data finish ");
  NSURLProtectionSpace *space = last.challenge.protectionSpace;
  [NSURLCredentialStorage.sharedCredentialStorage setDefaultCredential:right forProtectionSpace:space];
  EQ([NSURLCredentialStorage.sharedCredentialStorage defaultCredentialForProtectionSpace:space], right);
  run(last, @"/auth");
  EQ(last.challenge.proposedCredential, right);
  last.noStorage = YES;
  run(last, @"/auth");
  EQ(last.challenge.proposedCredential, nil);
  [NSURLCredentialStorage.sharedCredentialStorage removeCredential:right forProtectionSpace:space];

  // Until it is told to start, nothing happens; and once cancelled, nothing more.
  old = [Old new];
  NSURLRequest *plain = request(@"/text", @"GET", nil);
  NSURLConnection *c = [[NSURLConnection alloc] initWithRequest:plain delegate:old startImmediately:NO];
  EQ(c.currentRequest.URL, at(@"/text"));
  Wait(0.3, ^{ return NO; });
  EQ(old.log, @"");
  [c start];
  OK(Wait(10, ^{ return old.done; }));
  EQ(text(old), @"hello");
  old = [Old new];
  c = [NSURLConnection connectionWithRequest:request(@"/text", @"GET", nil) delegate:old];
  [c cancel];
  Wait(0.3, ^{ return NO; });
  EQ(old.log, @"");
}

// ---- Cancelled while it starts, or as it ends ----
@interface Hasty : NSObject
@end
@implementation Hasty
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)task change:(NSDictionary *)change context:(void *)x {
  if ([task state] == NSURLSessionTaskStateRunning) [task cancel];
}
@end
@interface Leaver : NSObject <NSURLSessionDataDelegate>
@property(strong) NSError *error;
@property BOOL asked;
@end
@implementation Leaver
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d {
  usleep(500000);  // all of it is there by then
  [t cancel];
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t willCacheResponse:(NSCachedURLResponse *)r
    completionHandler:(void (^)(NSCachedURLResponse *))done {
  self.asked = YES;
  done(r);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e { self.error = e; }
@end
@interface OnlyTasks : NSObject <NSURLSessionDataDelegate>
@property(copy) void (^end)(void);
@end
@implementation OnlyTasks
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e { self.end(); }
@end
// Slow to take what it is given, and looks how the task is meanwhile.
@interface Slowpoke : NSObject <NSURLSessionDataDelegate>
@property NSURLSessionTaskState atData, atEnd;
@property BOOL ended;
@end
@implementation Slowpoke
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)d {
  usleep(500000);  // all of it is there by then, and nothing is asked before the end
  self.atData = t.state;
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e {
  self.atEnd = t.state;
  self.ended = YES;
}
@end
void CheckSlots(void) {
  NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  c.HTTPMaximumConnectionsPerHost = 2;
  NSURLSession *s = [NSURLSession sessionWithConfiguration:c];
  Hasty *hasty = [Hasty new];
  __block int ended = 0;
  for (int i = 0; i < 5; i++) {
    NSURLSessionTask *t = [s dataTaskWithURL:at(@"/text") completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
      ended += e.code == NSURLErrorCancelled;
    }];
    [t addObserver:hasty forKeyPath:@"state" options:0 context:NULL];
    [t resume];
    [t removeObserver:hasty forKeyPath:@"state"];
  }
  OK(Wait(10, ^{ return (BOOL)(ended == 5); }));
  // Its place among the connections to this host is free again.
  __block int answers = 0;
  for (int i = 0; i < 3; i++) {
    [[s dataTaskWithURL:at(@"/text") completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
      answers += d.length == 5;
    }] resume];
  }
  OK(Wait(5, ^{ return (BOOL)(answers == 3); }));
  [s invalidateAndCancel];
  // Nobody but the task has its delegate.
  __block BOOL heard = NO;
  __weak OnlyTasks *weak;
  @autoreleasepool {
    s = [NSURLSession sessionWithConfiguration:c];
    NSURLSessionTask *t = [s dataTaskWithURL:at(@"/text")];
    OnlyTasks *own = [OnlyTasks new];
    own.end = ^{ heard = YES; };
    t.delegate = weak = own;
    [t resume];
  }
  OK(Wait(10, ^{ return heard; }));
  [s finishTasksAndInvalidate];
  OK(Wait(5, ^{ return (BOOL)(weak == nil); }));
  // It is completed when the delegate has heard of all but the end, not when the last byte is there.
  Slowpoke *slow = [Slowpoke new];
  s = [NSURLSession sessionWithConfiguration:c delegate:slow delegateQueue:nil];
  [[s dataTaskWithURL:at(@"/text")] resume];
  OK(Wait(10, ^{ return slow.ended; }));
  EQI(slow.atData, NSURLSessionTaskStateRunning);
  EQI(slow.atEnd, NSURLSessionTaskStateCompleted);
  [s invalidateAndCancel];
  // With all of its data there, a task can still be cancelled.
  Leaver *leaver = [Leaver new];
  s = with(leaver);
  NSURLSessionTask *t = [s dataTaskWithURL:at(@"/cached/leaver")];
  [t resume];
  OK(Wait(10, ^{ return (BOOL)(t.state == NSURLSessionTaskStateCompleted); }));
  OK(Wait(5, ^{ return (BOOL)(leaver.error != nil); }));
  EQI(leaver.error.code, NSURLErrorCancelled);
  EQI(leaver.asked, NO);
  EQ([s.configuration.URLCache cachedResponseForRequest:t.originalRequest], nil);
}
