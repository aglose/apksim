// The URL loading classes' view of each other.
#ifndef APX_URLLOADING_PRIVATE_H
#define APX_URLLOADING_PRIVATE_H
#import "Net_Private.h"

// Header fields: found whatever their case, kept as they were written.
@interface __APXHeaders : NSDictionary
+ (__APXHeaders *)headersWithDictionary:(NSDictionary *)d;
@end
NSString *APXCanonicalHeader(NSString *name);  // "content-type" of HTTP/2 to "Content-Type"

@interface NSURLRequest ()
- (BOOL)_apxTimeoutWasSet;
- (NSMutableDictionary *)_apxProtocolProperties;
@end

@interface NSHTTPURLResponse ()
// From header lines ("\n"-separated, the status line first).
+ (NSHTTPURLResponse *)_apxResponseWithURL:(NSURL *)url status:(NSInteger)status lines:(const char *)lines;
- (NSString *)_apxCookieLines;  // the values of its Set-Cookie lines, which allHeaderFields joins with commas; "\n"-separated, or nil
@end

// An RFC 1123, RFC 850 or asctime date, as headers and cookies carry them.
NSDate *APXHTTPDate(NSString *s);
// A request of a web view's engine carries this as a property: Info.plist may allow those more (NSAllowsArbitraryLoadsInWebContent).
static NSString *const APXWebContent = @"dev.apksim.web-content";

@interface NSHTTPCookieStorage ()
- (instancetype)_initApxInMemory;
@end
@interface NSURLCredential ()
- (BOOL)_apxIsForTrust;
@end
@interface NSURLCredentialStorage ()
- (instancetype)_initApxInMemory;
@end
@interface NSURLAuthenticationChallenge ()
- (NSString *)_apxAuthorizationWith:(NSURLCredential *)credential;
@end

@interface NSURLProtectionSpace ()
- (instancetype)_initApxWithNames:(NSArray<NSData *> *)names host:(NSString *)host port:(NSInteger)port;  // for a client's certificate
- (instancetype)_initApxWithTrust:(NSArray<NSData *> *)certificates verified:(BOOL)verified host:(NSString *)host port:(NSInteger)port;
@end

// DER, the server's first. verified: the connection's own check has passed.
NSData *APXDataOfPEM(const char *pem);  // the certificate in it, as DER; nil when there is none
CFTypeRef APXTrustCreate(NSArray<NSData *> *certificates, NSString *host, BOOL verified) CF_RETURNS_RETAINED;

// Fresh: usable as it is. Stale: only after the server agreed.
typedef NS_ENUM(int, APXFreshness) { APXStale, APXFresh };
APXFreshness APXCacheFreshness(NSCachedURLResponse *cached, NSURLRequest *request);
BOOL APXMayCache(NSURLRequest *request, NSHTTPURLResponse *response);

NSError *APXURLError(NSInteger code, NSURL *url);  // NSURLErrorDomain, with iOS's text and keys
NSArray<Class> *APXRegisteredProtocols(void);      // +[NSURLProtocol registerClass:], the newest first
NSArray<Class> *APXBuiltinProtocols(void);         // HTTP, data, file and about, in this order
#endif
