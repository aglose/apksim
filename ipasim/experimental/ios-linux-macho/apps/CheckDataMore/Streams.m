// Streams over a SOCKS proxy, both sides of TLS, and a server that wants to know who asks.
#import "Check.h"
#import <CFNetwork/CFNetwork.h>
#import <Security/SecureTransport.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
#define S(name) ((__bridge id)name)

id identity_named(const char *name);
static NSString *all(NSInputStream *in, NSUInteger wanted) {  // what comes, up to that many bytes
  NSMutableData *d = [NSMutableData data];
  uint8_t room[100];
  while (d.length < wanted) {
    NSInteger n = [in read:room maxLength:MIN(sizeof room, wanted - d.length)];
    if (n <= 0) return n ? F(@"%@ %ld", in.streamError.domain, (long)in.streamError.code) : F(@"end after %@", [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]);
    [d appendBytes:room length:(NSUInteger)n];
  }
  return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}
static NSString *echo(NSString *host, NSInteger port, NSDictionary *proxy) {
  NSInputStream *in;
  NSOutputStream *out;
  [NSStream getStreamsToHostWithName:host port:port inputStream:&in outputStream:&out];
  CHECK([out setProperty:proxy forKey:NSStreamSOCKSProxyConfigurationKey]);
  [in open];
  [out open];
  [out write:(const uint8_t *)"hello" maxLength:5];
  NSString *s = all(in, 5);
  [in close];
  [out close];
  return s;
}

// ---- A server of ours in this app ----
static int listening(int *port) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t n = sizeof a;
  bind(fd, (struct sockaddr *)&a, sizeof a);
  listen(fd, 2);
  getsockname(fd, (struct sockaddr *)&a, &n);
  *port = ntohs(a.sin_port);
  return fd;
}
static NSString *secure(NSArray *certificates) {
  int port, fd = listening(&port);
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    int one = accept(fd, NULL, NULL);
    CFReadStreamRef r = NULL;
    CFWriteStreamRef w = NULL;
    CFStreamCreatePairWithSocket(NULL, one, &r, &w);
    NSInputStream *in = CFBridgingRelease(r);
    NSOutputStream *out = CFBridgingRelease(w);
    [in setProperty:@{S(kCFStreamSSLIsServer) : @YES, S(kCFStreamSSLCertificates) : certificates} forKey:S(kCFStreamPropertySSLSettings)];
    [in setProperty:@YES forKey:S(kCFStreamPropertyShouldCloseNativeSocket)];
    [in open];
    [out open];
    NSString *asked = all(in, 4);
    NSData *answer = [[asked stringByAppendingString:@" to you"] dataUsingEncoding:NSUTF8StringEncoding];
    [out write:answer.bytes maxLength:answer.length];
    [out close];
    [in close];
  });
  NSInputStream *in;
  NSOutputStream *out;
  [NSStream getStreamsToHostWithName:@"localhost" port:port inputStream:&in outputStream:&out];
  [in setProperty:@{S(kCFStreamSSLPeerName) : @"localhost"} forKey:S(kCFStreamPropertySSLSettings)];
  [in open];
  [out open];
  [out write:(const uint8_t *)"good" maxLength:4];
  NSString *s = all(in, 11);
  if ([s isEqual:@"good to you"]) s = [s stringByAppendingString:all(in, 1)];  // its end, without an error
  [in close];
  [out close];
  close(fd);
  return s;
}

@interface Asker : NSObject <NSURLSessionTaskDelegate>
@end
@implementation Asker {
 @public
  id _identity;
  NSMutableArray *_asked;
}
- (void)URLSession:(NSURLSession *)s didReceiveChallenge:(NSURLAuthenticationChallenge *)c completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  [_asked addObject:[c.protectionSpace.authenticationMethod stringByReplacingOccurrencesOfString:@"NSURLAuthenticationMethod" withString:@""]];
  if (_identity && [c.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodClientCertificate]) {
    CHECK(c.protectionSpace.distinguishedNames);
    NSURLCredential *own = [NSURLCredential credentialWithIdentity:(__bridge SecIdentityRef)_identity certificates:nil persistence:NSURLCredentialPersistenceForSession];
    SAME((__bridge id)own.identity, _identity);
    done(NSURLSessionAuthChallengeUseCredential, own);
  } else if ([c.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodHTTPDigest] && !c.previousFailureCount) {
    done(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialWithUser:@"ann" password:@"pass" persistence:NSURLCredentialPersistenceNone]);
  } else {
    done(NSURLSessionAuthChallengePerformDefaultHandling, nil);
  }
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)c
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  [self URLSession:s didReceiveChallenge:c completionHandler:done];
}
@end
static NSString *whoami(id identity, const char *server, NSArray<NSString *> *paths, NSArray **asked) {  // what the last of them answers
  Asker *a = [Asker new];
  a->_identity = identity;
  a->_asked = [NSMutableArray array];
  NSURLSession *s = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration delegate:a delegateQueue:nil];
  __block NSString *got = nil;
  for (NSString *path in paths) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [[s dataTaskWithURL:[NSURL URLWithString:F(@"https://localhost:%s/%@", getenv(server), path)] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
      got = e ? F(@"error %ld", (long)e.code) : [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
      dispatch_semaphore_signal(done);
    }] resume];
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
  }
  [s finishTasksAndInvalidate];
  *asked = a->_asked;
  return got;
}

void check_streams(void) {
  if (!getenv("DATA_SOCKS")) return;  // the servers are its test's
  int port = atoi(getenv("DATA_SOCKS"));
  NSDictionary *plain = @{NSStreamSOCKSProxyHostKey : @"127.0.0.1", NSStreamSOCKSProxyPortKey : @(port)};
  NSMutableDictionary *named = [plain mutableCopy], *four = [plain mutableCopy];
  named[NSStreamSOCKSProxyUserKey] = @"ann", named[NSStreamSOCKSProxyPasswordKey] = @"pass";
  four[NSStreamSOCKSProxyVersionKey] = NSStreamSOCKSProxyVersion4;
  SAME(echo(@"echo.test", 7, named), @"5hell");
  SAME(echo(@"10.1.2.3", 8, named), @"5hell");
  SAME(echo(@"echo.test", 7, four), @"4hell");
  SAME(echo(@"echo.test", 7, plain), F(@"%@ 255", NSStreamSOCKSErrorDomain));  // it wants a name
  SAME(echo(@"closed.test", 7, named), F(@"%@ 5", NSStreamSOCKSErrorDomain));
  named[NSStreamSOCKSProxyPasswordKey] = @"wrong";
  SAME(echo(@"echo.test", 7, named), F(@"%@ 1", NSStreamSOCKSErrorDomain));

  id server = identity_named("P12_SERVER");
  SAME(secure(@[ server ]), @"good to youend after ");
  CHECK([secure(@[]) hasPrefix:NSOSStatusErrorDomain]);

  NSArray *asked;
  id ann = identity_named("P12_NEW");
  SAME(whoami(ann, "DATA_MUTUAL", @[ @"" ], &asked), @"Ann");
  SAME(asked, (@[ @"ServerTrust", @"ClientCertificate" ]));
  SAME(whoami(nil, "DATA_MUTUAL", @[ @"" ], &asked), F(@"error %ld", (long)NSURLErrorClientCertificateRequired));
  // Each connection is asked about: the one that says who may come in, the one that brings its number, and the one with the answer.
  SAME(whoami(ann, "DATA_MUTUAL", @[ @"digest" ], &asked), @"Ann by digest");
  SAME(asked, (@[ @"ServerTrust", @"ClientCertificate", @"HTTPDigest", @"ServerTrust", @"ClientCertificate", @"ServerTrust", @"ClientCertificate" ]));
  // A server with the certificate of another host does not hear who this is.
  SAME(whoami(ann, "DATA_OTHER", @[ @"" ], &asked), F(@"error %ld", (long)NSURLErrorServerCertificateUntrusted));
  CHECK(![asked containsObject:@"ClientCertificate"]);
  // Nor can one ask on a connection that is open since an earlier request.
  SAME(whoami(ann, "DATA_LATE", @[ @"open", @"open", @"private" ], &asked), @"cannot ask");
  SAME(asked, @[ @"ServerTrust" ]);
}
