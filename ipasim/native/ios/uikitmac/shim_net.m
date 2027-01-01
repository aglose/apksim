// In-process network proxy routing and custom root CA trust for UIKitForMac apps.
// Uses standard Foundation + Security APIs (Mac Catalyst / iOS-on-Mac compatible).
#import "shim_net.h"

#import <Security/Security.h>
#import <objc/runtime.h>
#import <os/lock.h>
#include <stdio.h>

static os_unfair_lock gNetLock = OS_UNFAIR_LOCK_INIT;
static NSString *gProxyHost = nil;
static NSInteger gProxyPort = 0;
static BOOL gOffline = NO;
static NSArray *gCustomAnchorCerts = nil;  // Array of (__bridge id)SecCertificateRef
static BOOL gSwizzled = NO;
static NSURLSession *gProxiedSharedSession = nil;

// Parses "host:port" or "[ipv6]:port" into host and port. Returns YES on valid port 1..65535.
static BOOL parse_host_port(NSString *spec, NSString **hostOut, NSInteger *portOut) {
  if (spec.length == 0) return NO;
  NSString *trimmed = [spec stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([trimmed hasPrefix:@"http://"]) trimmed = [trimmed substringFromIndex:7];
  if ([trimmed hasPrefix:@"https://"]) trimmed = [trimmed substringFromIndex:8];
  NSRange slash = [trimmed rangeOfString:@"/"];
  if (slash.location != NSNotFound) trimmed = [trimmed substringToIndex:slash.location];

  NSString *host = nil;
  NSString *portStr = nil;
  if ([trimmed hasPrefix:@"["]) {
    NSRange close = [trimmed rangeOfString:@"]:"];
    if (close.location == NSNotFound) return NO;
    host = [trimmed substringWithRange:NSMakeRange(1, close.location - 1)];
    portStr = [trimmed substringFromIndex:close.location + 2];
  } else {
    NSRange colon = [trimmed rangeOfString:@":" options:NSBackwardsSearch];
    if (colon.location == NSNotFound) return NO;
    host = [trimmed substringToIndex:colon.location];
    portStr = [trimmed substringFromIndex:colon.location + 1];
  }
  NSInteger port = [portStr integerValue];
  if (host.length == 0 || port < 1 || port > 65535) return NO;
  if (hostOut) *hostOut = host;
  if (portOut) *portOut = port;
  return YES;
}

// Loads one or more PEM or DER X.509 certificates from disk as SecCertificateRef objects.
static NSArray *load_ca_certificates(NSString *path) {
  if (path.length == 0) return nil;
  NSData *raw = [NSData dataWithContentsOfFile:path];
  if (raw.length == 0) return nil;

  NSMutableArray *certs = [NSMutableArray array];
  NSString *text = [[NSString alloc] initWithData:raw encoding:NSUTF8StringEncoding];
  if (text && [text containsString:@"-----BEGIN CERTIFICATE-----"]) {
    NSArray<NSString *> *parts = [text componentsSeparatedByString:@"-----BEGIN CERTIFICATE-----"];
    for (NSUInteger i = 1; i < parts.count; i++) {
      NSRange endRange = [parts[i] rangeOfString:@"-----END CERTIFICATE-----"];
      if (endRange.location == NSNotFound) continue;
      NSString *b64 = [parts[i] substringToIndex:endRange.location];
      NSData *der = [[NSData alloc] initWithBase64EncodedString:b64
                                                        options:NSDataBase64DecodingIgnoreUnknownCharacters];
      if (der.length == 0) continue;
      SecCertificateRef cert = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)der);
      if (cert) {
        [certs addObject:(__bridge_transfer id)cert];
      }
    }
  } else {
    SecCertificateRef cert = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)raw);
    if (cert) {
      [certs addObject:(__bridge_transfer id)cert];
    }
  }
  return certs.count > 0 ? [certs copy] : nil;
}

static NSDictionary *current_proxy_dictionary(void) {
  os_unfair_lock_lock(&gNetLock);
  NSString *host = gProxyHost;
  NSInteger port = gProxyPort;
  os_unfair_lock_unlock(&gNetLock);

  if (host.length == 0 || port <= 0) return nil;
  // String literal keys match CFNetwork's connectionProxyDictionary keys without
  // referencing macOS-only kCFNetworkProxies* symbols unavailable in Mac Catalyst.
  return @{
    @"HTTPEnable": @1,
    @"HTTPProxy": host,
    @"HTTPPort": @(port),
    @"HTTPSEnable": @1,
    @"HTTPSProxy": host,
    @"HTTPSPort": @(port),
  };
}

static NSArray *current_anchor_certs(void) {
  os_unfair_lock_lock(&gNetLock);
  NSArray *certs = gCustomAnchorCerts;
  os_unfair_lock_unlock(&gNetLock);
  return certs;
}

static BOOL is_offline_now(void) {
  os_unfair_lock_lock(&gNetLock);
  BOOL off = gOffline;
  os_unfair_lock_unlock(&gNetLock);
  return off;
}

// NSURLProtocol that short-circuits requests with NSURLErrorNotConnectedToInternet
// when local offline mode is enabled.
@interface ApksimOfflineURLProtocol : NSURLProtocol
@end

@implementation ApksimOfflineURLProtocol

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
  if (!is_offline_now()) return NO;
  NSString *scheme = request.URL.scheme.lowercaseString;
  return [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] ||
         [scheme isEqualToString:@"ws"] || [scheme isEqualToString:@"wss"];
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
  return request;
}

- (void)startLoading {
  NSError *err = [NSError errorWithDomain:NSURLErrorDomain
                                     code:NSURLErrorNotConnectedToInternet
                                 userInfo:@{NSLocalizedDescriptionKey: @"The Internet connection appears to be offline."}];
  [self.client URLProtocol:self didFailWithError:err];
}

- (void)stopLoading {
}

@end

// Evaluates serverTrust against system roots plus apksim's custom root CA certificate(s).
static BOOL evaluate_with_custom_ca(SecTrustRef trust, NSArray *extraAnchors) {
  if (!trust || extraAnchors.count == 0) return NO;
  OSStatus st = SecTrustSetAnchorCertificates(trust, (__bridge CFArrayRef)extraAnchors);
  if (st != errSecSuccess) return NO;
  // Keep built-in system roots trusted in addition to our custom CA.
  (void)SecTrustSetAnchorCertificatesOnly(trust, false);
  CFErrorRef err = NULL;
  bool ok = SecTrustEvaluateWithError(trust, &err);
  if (err) CFRelease(err);
  return ok ? YES : NO;
}

// Proxy NSURLSession delegate that injects custom root CA evaluation for server trust
// challenges while forwarding all other NSURLSession/Task/Data/Download callbacks to
// the app's original delegate unchanged.
@interface ApksimTrustProxyDelegate : NSObject <NSURLSessionDelegate, NSURLSessionTaskDelegate>
@property (nonatomic, strong) id innerDelegate;
- (instancetype)initWithInnerDelegate:(id)inner;
@end

@implementation ApksimTrustProxyDelegate

- (instancetype)initWithInnerDelegate:(id)inner {
  self = [super init];
  if (self) {
    _innerDelegate = inner;
  }
  return self;
}

- (BOOL)respondsToSelector:(SEL)aSelector {
  if (aSelector == @selector(URLSession:didReceiveChallenge:completionHandler:)) {
    // The session asks the task method for server trust only when this one is missing. An app that has the task
    // method alone must still get its challenges there.
    return [self.innerDelegate respondsToSelector:aSelector] ||
           ![self.innerDelegate respondsToSelector:@selector(URLSession:task:didReceiveChallenge:completionHandler:)];
  }
  if (aSelector == @selector(URLSession:task:didReceiveChallenge:completionHandler:)) {
    return YES;
  }
  return [super respondsToSelector:aSelector] || [self.innerDelegate respondsToSelector:aSelector];
}

- (id)forwardingTargetForSelector:(SEL)aSelector {
  if ([self.innerDelegate respondsToSelector:aSelector]) {
    return self.innerDelegate;
  }
  return [super forwardingTargetForSelector:aSelector];
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector {
  NSMethodSignature *sig = [super methodSignatureForSelector:aSelector];
  if (!sig && self.innerDelegate) {
    sig = [self.innerDelegate methodSignatureForSelector:aSelector];
  }
  return sig;
}

- (void)forwardInvocation:(NSInvocation *)anInvocation {
  if ([self.innerDelegate respondsToSelector:anInvocation.selector]) {
    [anInvocation invokeWithTarget:self.innerDelegate];
  } else {
    [super forwardInvocation:anInvocation];
  }
}

- (void)URLSession:(NSURLSession *)session
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
      completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential * _Nullable))completionHandler {
  NSArray *anchors = current_anchor_certs();
  if (anchors.count > 0 &&
      [challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust] &&
      challenge.protectionSpace.serverTrust != NULL) {
    SecTrustRef trust = challenge.protectionSpace.serverTrust;
    if (evaluate_with_custom_ca(trust, anchors)) {
      completionHandler(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:trust]);
      return;
    }
  }
  id inner = self.innerDelegate;
  if ([inner respondsToSelector:@selector(URLSession:didReceiveChallenge:completionHandler:)]) {
    [inner URLSession:session didReceiveChallenge:challenge completionHandler:completionHandler];
  } else {
    completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
  }
}

- (void)URLSession:(NSURLSession *)session
                  task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
      completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential * _Nullable))completionHandler {
  NSArray *anchors = current_anchor_certs();
  if (anchors.count > 0 &&
      [challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust] &&
      challenge.protectionSpace.serverTrust != NULL) {
    SecTrustRef trust = challenge.protectionSpace.serverTrust;
    if (evaluate_with_custom_ca(trust, anchors)) {
      completionHandler(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:trust]);
      return;
    }
  }
  id inner = self.innerDelegate;
  if ([inner respondsToSelector:@selector(URLSession:task:didReceiveChallenge:completionHandler:)]) {
    [inner URLSession:session task:task didReceiveChallenge:challenge completionHandler:completionHandler];
  } else if ([inner respondsToSelector:@selector(URLSession:didReceiveChallenge:completionHandler:)]) {
    [inner URLSession:session didReceiveChallenge:challenge completionHandler:completionHandler];
  } else {
    completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
  }
}

@end

// Applies proxy dictionary and offline URLProtocol to a freshly created configuration.
static void apply_config_hooks(NSURLSessionConfiguration *config) {
  if (!config) return;
  NSDictionary *proxyDict = current_proxy_dictionary();
  if (proxyDict) {
    config.connectionProxyDictionary = proxyDict;
  }
  NSMutableArray<Class> *protos = [NSMutableArray arrayWithObject:[ApksimOfflineURLProtocol class]];
  if (config.protocolClasses.count > 0) {
    for (Class cls in config.protocolClasses) {
      if (cls != [ApksimOfflineURLProtocol class]) {
        [protos addObject:cls];
      }
    }
  }
  config.protocolClasses = protos;
}

@interface NSURLSessionConfiguration (ApksimNetHook)
+ (NSURLSessionConfiguration *)apksim_defaultSessionConfiguration;
+ (NSURLSessionConfiguration *)apksim_ephemeralSessionConfiguration;
@end

@implementation NSURLSessionConfiguration (ApksimNetHook)

+ (NSURLSessionConfiguration *)apksim_defaultSessionConfiguration {
  NSURLSessionConfiguration *cfg = [self apksim_defaultSessionConfiguration];
  apply_config_hooks(cfg);
  return cfg;
}

+ (NSURLSessionConfiguration *)apksim_ephemeralSessionConfiguration {
  NSURLSessionConfiguration *cfg = [self apksim_ephemeralSessionConfiguration];
  apply_config_hooks(cfg);
  return cfg;
}

@end

@interface NSURLSession (ApksimNetHook)
+ (NSURLSession *)apksim_sessionWithConfiguration:(NSURLSessionConfiguration *)configuration;
+ (NSURLSession *)apksim_sessionWithConfiguration:(NSURLSessionConfiguration *)configuration
                                         delegate:(id<NSURLSessionDelegate>)delegate
                                    delegateQueue:(NSOperationQueue *)queue;
+ (NSURLSession *)apksim_sharedSession;
@end

@implementation NSURLSession (ApksimNetHook)

+ (NSURLSession *)apksim_sessionWithConfiguration:(NSURLSessionConfiguration *)configuration {
  apply_config_hooks(configuration);
  NSArray *anchors = current_anchor_certs();
  if (anchors.count > 0) {
    ApksimTrustProxyDelegate *proxy = [[ApksimTrustProxyDelegate alloc] initWithInnerDelegate:nil];
    return [self apksim_sessionWithConfiguration:configuration delegate:proxy delegateQueue:nil];
  }
  return [self apksim_sessionWithConfiguration:configuration];
}

+ (NSURLSession *)apksim_sessionWithConfiguration:(NSURLSessionConfiguration *)configuration
                                         delegate:(id<NSURLSessionDelegate>)delegate
                                    delegateQueue:(NSOperationQueue *)queue {
  apply_config_hooks(configuration);
  NSArray *anchors = current_anchor_certs();
  if (anchors.count > 0 && ![delegate isKindOfClass:[ApksimTrustProxyDelegate class]]) {
    ApksimTrustProxyDelegate *proxy = [[ApksimTrustProxyDelegate alloc] initWithInnerDelegate:delegate];
    return [self apksim_sessionWithConfiguration:configuration delegate:proxy delegateQueue:queue];
  }
  return [self apksim_sessionWithConfiguration:configuration delegate:delegate delegateQueue:queue];
}

+ (NSURLSession *)apksim_sharedSession {
  // When a proxy or custom CA is active, provide a lazy singleton backed by our hooked
  // defaultSessionConfiguration and trust delegate so even sharedSession traffic is covered.
  if (current_proxy_dictionary() != nil || current_anchor_certs().count > 0 || is_offline_now()) {
    os_unfair_lock_lock(&gNetLock);
    NSURLSession *s = gProxiedSharedSession;
    os_unfair_lock_unlock(&gNetLock);
    if (s) return s;

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
    ApksimTrustProxyDelegate *proxy = current_anchor_certs().count > 0
        ? [[ApksimTrustProxyDelegate alloc] initWithInnerDelegate:nil]
        : nil;
    NSURLSession *created = [self apksim_sessionWithConfiguration:cfg delegate:proxy delegateQueue:nil];
    os_unfair_lock_lock(&gNetLock);
    if (!gProxiedSharedSession) {
      gProxiedSharedSession = created;
    }
    s = gProxiedSharedSession;
    os_unfair_lock_unlock(&gNetLock);
    if (s != created) {
      [created invalidateAndCancel];
    }
    return s;
  }
  return [self apksim_sharedSession];
}

@end

static void swizzle_class_method(Class cls, SEL orig, SEL replacement) {
  Method m1 = class_getClassMethod(cls, orig);
  Method m2 = class_getClassMethod(cls, replacement);
  if (m1 && m2) {
    method_exchangeImplementations(m1, m2);
  }
}

void apksim_shim_net_install(NSString *proxyHostPort, NSString *caCertPath, BOOL startOffline) {
  NSString *host = nil;
  NSInteger port = 0;
  if (proxyHostPort.length > 0 && !parse_host_port(proxyHostPort, &host, &port)) {
    fprintf(stderr, "[apksim] --ios-net-proxy %s is not HOST:PORT: the app connects directly\n",
            proxyHostPort.UTF8String);
  }
  NSArray *certs = load_ca_certificates(caCertPath);
  if (caCertPath.length > 0 && certs.count == 0) {
    fprintf(stderr, "[apksim] no certificate in --ios-ca-cert %s: HTTPS through the proxy will fail\n",
            caCertPath.UTF8String);
  }

  os_unfair_lock_lock(&gNetLock);
  gProxyHost = host;
  gProxyPort = port;
  gCustomAnchorCerts = certs;
  gOffline = startOffline;
  BOOL shouldSwizzle = !gSwizzled;
  gSwizzled = YES;
  os_unfair_lock_unlock(&gNetLock);

  if (shouldSwizzle) {
    [NSURLProtocol registerClass:[ApksimOfflineURLProtocol class]];
    swizzle_class_method([NSURLSessionConfiguration class],
                         @selector(defaultSessionConfiguration),
                         @selector(apksim_defaultSessionConfiguration));
    swizzle_class_method([NSURLSessionConfiguration class],
                         @selector(ephemeralSessionConfiguration),
                         @selector(apksim_ephemeralSessionConfiguration));
    swizzle_class_method([NSURLSession class],
                         @selector(sessionWithConfiguration:),
                         @selector(apksim_sessionWithConfiguration:));
    swizzle_class_method([NSURLSession class],
                         @selector(sessionWithConfiguration:delegate:delegateQueue:),
                         @selector(apksim_sessionWithConfiguration:delegate:delegateQueue:));
    swizzle_class_method([NSURLSession class],
                         @selector(sharedSession),
                         @selector(apksim_sharedSession));
  }
}

NSString *apksim_shim_net_command(NSArray<NSString *> *args) {
  if (args.count < 2 || [args[1] isEqualToString:@"status"]) {
    os_unfair_lock_lock(&gNetLock);
    NSString *host = gProxyHost;
    NSInteger port = gProxyPort;
    BOOL offline = gOffline;
    NSUInteger certCount = gCustomAnchorCerts.count;
    os_unfair_lock_unlock(&gNetLock);
    NSString *proxyDesc = (host.length > 0 && port > 0)
        ? [NSString stringWithFormat:@"%@:%ld", host, (long)port]
        : @"none";
    return [NSString stringWithFormat:@"%@ proxy=%@ ca=%lu",
            offline ? @"offline" : @"online", proxyDesc, (unsigned long)certCount];
  }

  NSString *sub = args[1];
  if ([sub isEqualToString:@"offline"]) {
    os_unfair_lock_lock(&gNetLock);
    gOffline = YES;
    os_unfair_lock_unlock(&gNetLock);
    return @"ok";
  }
  if ([sub isEqualToString:@"online"]) {
    os_unfair_lock_lock(&gNetLock);
    gOffline = NO;
    os_unfair_lock_unlock(&gNetLock);
    return @"ok";
  }
  if ([sub isEqualToString:@"proxy"] && args.count >= 3) {
    if ([args[2] isEqualToString:@"off"] || [args[2] isEqualToString:@"none"]) {
      os_unfair_lock_lock(&gNetLock);
      gProxyHost = nil;
      gProxyPort = 0;
      NSURLSession *old = gProxiedSharedSession;
      gProxiedSharedSession = nil;
      os_unfair_lock_unlock(&gNetLock);
      [old finishTasksAndInvalidate];
      return @"ok";
    }
    NSString *host = nil;
    NSInteger port = 0;
    if (!parse_host_port(args[2], &host, &port)) {
      return @"error: expected network proxy HOST:PORT";
    }
    os_unfair_lock_lock(&gNetLock);
    gProxyHost = host;
    gProxyPort = port;
    NSURLSession *old = gProxiedSharedSession;
    gProxiedSharedSession = nil;
    os_unfair_lock_unlock(&gNetLock);
    [old finishTasksAndInvalidate];
    return @"ok";
  }
  // `apksim serve` hands these to its StandaloneProxy; one that arrives here changes nothing.
  return [NSString stringWithFormat:@"error: network %@ needs apksim's proxy: `apksim serve` applies it "
                                     "(here: online, offline, proxy HOST:PORT|off, status)", sub];
}
