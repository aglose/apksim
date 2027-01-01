#import "URLLoading_Private.h"

static NSMutableArray<Class> *registered;  // the newest first; guarded by NSURLProtocol's class

@implementation NSURLProtocol {
  NSURLRequest *_request;
  NSCachedURLResponse *_cached;
  id<NSURLProtocolClient> _client;
  NSURLSessionTask *_task;
}
- (instancetype)initWithRequest:(NSURLRequest *)request cachedResponse:(NSCachedURLResponse *)cached client:(id<NSURLProtocolClient>)client {
  if ((self = [super init])) {
    _request = [request copy];
    _cached = cached;
    _client = client;
  }
  return self;
}
- (instancetype)init { return [self initWithRequest:(NSURLRequest *_Nonnull)nil cachedResponse:nil client:nil]; }
- (instancetype)initWithTask:(NSURLSessionTask *)task cachedResponse:(NSCachedURLResponse *)cached client:(id<NSURLProtocolClient>)client {
  if ((self = [self initWithRequest:task.currentRequest cachedResponse:cached client:client])) _task = task;
  return self;
}
- (id<NSURLProtocolClient>)client { return _client; }
- (NSURLRequest *)request { return _request; }
- (NSCachedURLResponse *)cachedResponse { return _cached; }
- (NSURLSessionTask *)task { return _task; }

static void abstract(Class cls, SEL method) {
  APXRaise(NSInvalidArgumentException, @"*** -%s only defined for abstract class.  Define +[%@ %s]!", sel_getName(method), cls, sel_getName(method));
}
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
  abstract(self, _cmd);
  return NO;
}
+ (BOOL)canInitWithTask:(NSURLSessionTask *)task { return task.currentRequest && [self canInitWithRequest:task.currentRequest]; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
  abstract(self, _cmd);
  return request;
}
+ (BOOL)requestIsCacheEquivalent:(NSURLRequest *)a toRequest:(NSURLRequest *)b {
  return a == b || [[self canonicalRequestForRequest:a] isEqual:[self canonicalRequestForRequest:b]];
}
- (void)startLoading { abstract([self class], _cmd); }
- (void)stopLoading { abstract([self class], _cmd); }

+ (id)propertyForKey:(NSString *)key inRequest:(NSURLRequest *)r { return [r _apxProtocolProperties][key]; }
+ (void)setProperty:(id)value forKey:(NSString *)key inRequest:(NSMutableURLRequest *)r { [r _apxProtocolProperties][key] = value; }
+ (void)removePropertyForKey:(NSString *)key inRequest:(NSMutableURLRequest *)r { [[r _apxProtocolProperties] removeObjectForKey:key]; }

+ (BOOL)registerClass:(Class)cls {
  if (![cls isSubclassOfClass:[NSURLProtocol class]]) return NO;
  @synchronized([NSURLProtocol class]) {
    if (!registered) registered = [NSMutableArray array];
    [registered insertObject:cls atIndex:0];
  }
  return YES;
}
+ (void)unregisterClass:(Class)cls {
  @synchronized([NSURLProtocol class]) {
    NSUInteger at = [registered indexOfObjectIdenticalTo:cls];
    if (registered && at != NSNotFound) [registered removeObjectAtIndex:at];
  }
}
NSArray<Class> *APXRegisteredProtocols(void) {
  @synchronized([NSURLProtocol class]) { return registered ? [registered copy] : @[]; }
}
@end

// What a configuration's protocolClasses lists for the schemes that NSURLSession loads itself (NSURLSession.m).
@interface _NSURLHTTPProtocol : NSURLProtocol
@end
@interface _NSURLDataProtocol : NSURLProtocol
@end
@interface _NSURLFileProtocol : NSURLProtocol
@end
@interface NSAboutURLProtocol : NSURLProtocol
@end
static BOOL hasScheme(NSURLRequest *r, NSString *a) { return r.URL.scheme && [r.URL.scheme caseInsensitiveCompare:a] == NSOrderedSame; }
#define BUILTIN(cls, test) \
  @implementation cls      \
  +(BOOL)canInitWithRequest:(NSURLRequest *)r { return test; } \
  +(NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r { return r; } \
  -(void)startLoading { [self.client URLProtocol:self didFailWithError:APXURLError(NSURLErrorUnsupportedURL, self.request.URL)]; } \
  -(void)stopLoading {}    \
  @end
BUILTIN(_NSURLHTTPProtocol, hasScheme(r, @"http") || hasScheme(r, @"https"))
BUILTIN(_NSURLDataProtocol, hasScheme(r, @"data"))
BUILTIN(_NSURLFileProtocol, hasScheme(r, @"file"))
BUILTIN(NSAboutURLProtocol, hasScheme(r, @"about"))
NSArray<Class> *APXBuiltinProtocols(void) {
  return @[[_NSURLHTTPProtocol class], [_NSURLDataProtocol class], [_NSURLFileProtocol class], [NSAboutURLProtocol class]];
}
