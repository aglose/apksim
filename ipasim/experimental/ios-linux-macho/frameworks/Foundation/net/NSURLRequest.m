#import "URLLoading_Private.h"

@interface NSURLRequest () {
 @protected
  NSURL *_URL, *_mainDocumentURL;
  NSURLRequestCachePolicy _policy;
  NSTimeInterval _timeout;
  BOOL _timeoutSet, _cellular, _expensive, _constrained, _cookies, _pipelining;
  NSURLRequestNetworkServiceType _service;
  NSString *_method;
  NSMutableDictionary<NSString *, NSString *> *_headers;
  NSData *_body;
  NSInputStream *_stream;
  NSMutableDictionary *_properties;  // NSURLProtocol's
}
@end

@implementation NSURLRequest
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithURL:(NSURL *)url cachePolicy:(NSURLRequestCachePolicy)policy timeoutInterval:(NSTimeInterval)timeout {
  if ((self = [super init])) {
    _URL = [url copy];
    _policy = policy;
    _timeout = timeout;
    _timeoutSet = YES;
    _cellular = _expensive = _constrained = _cookies = YES;
    _method = @"GET";
  }
  return self;
}
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [self initWithURL:url cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:60])) _timeoutSet = NO;
  return self;
}
- (instancetype)init { return [self initWithURL:(NSURL *_Nonnull)nil]; }
+ (instancetype)requestWithURL:(NSURL *)url { return [[self alloc] initWithURL:url]; }
+ (instancetype)requestWithURL:(NSURL *)url cachePolicy:(NSURLRequestCachePolicy)policy timeoutInterval:(NSTimeInterval)timeout {
  return [[self alloc] initWithURL:url cachePolicy:policy timeoutInterval:timeout];
}
- (NSURLRequest *)_apxCopyInto:(Class)cls {
  NSURLRequest *r = [[cls alloc] initWithURL:_URL cachePolicy:_policy timeoutInterval:_timeout];
  r->_timeoutSet = _timeoutSet;
  r->_mainDocumentURL = _mainDocumentURL;
  r->_cellular = _cellular;
  r->_expensive = _expensive;
  r->_constrained = _constrained;
  r->_cookies = _cookies;
  r->_pipelining = _pipelining;
  r->_service = _service;
  r->_method = _method;
  r->_headers = [_headers mutableCopy];
  r->_body = _body;
  r->_stream = _stream;
  r->_properties = [_properties mutableCopy];
  return r;
}
- (id)copyWithZone:(NSZone *)zone { return [self _apxCopyInto:[NSURLRequest class]]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxCopyInto:[NSMutableURLRequest class]]; }

- (NSURL *)URL { return _URL; }
- (NSURLRequestCachePolicy)cachePolicy { return _policy; }
- (NSTimeInterval)timeoutInterval { return _timeout; }
- (BOOL)_apxTimeoutWasSet { return _timeoutSet; }
- (NSURL *)mainDocumentURL { return _mainDocumentURL; }
- (NSURLRequestNetworkServiceType)networkServiceType { return _service; }
- (BOOL)allowsCellularAccess { return _cellular; }
- (BOOL)allowsExpensiveNetworkAccess { return _expensive; }
- (BOOL)allowsConstrainedNetworkAccess { return _constrained; }
- (NSString *)HTTPMethod { return _method; }
- (NSDictionary *)allHTTPHeaderFields { return _headers ? [_headers copy] : nil; }
- (NSString *)valueForHTTPHeaderField:(NSString *)field {
  NSString *exact = field ? _headers[field] : nil;
  if (exact) return exact;
  for (NSString *k in _headers) if (field && [k caseInsensitiveCompare:field] == NSOrderedSame) return _headers[k];
  return nil;
}
- (NSData *)HTTPBody { return _body; }
- (NSInputStream *)HTTPBodyStream { return _stream; }
- (BOOL)HTTPShouldHandleCookies { return _cookies; }
- (BOOL)HTTPShouldUsePipelining { return _pipelining; }
- (NSMutableDictionary *)_apxProtocolProperties { return _properties ?: (_properties = [NSMutableDictionary dictionary]); }

- (BOOL)isEqual:(id)o {
  if (o == self) return YES;
  if (![o isKindOfClass:[NSURLRequest class]]) return NO;
  NSURLRequest *r = o;
#define SAME(f) (f == r->f || [f isEqual:r->f])
  return SAME(_URL) && SAME(_mainDocumentURL) && _policy == r->_policy && _timeout == r->_timeout && SAME(_method) &&
         (SAME(_headers) || _headers.count + r->_headers.count == 0) && SAME(_body) && _stream == r->_stream && _cookies == r->_cookies;
}
- (NSUInteger)hash { return _URL.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p> { URL: %@ }", [self class], self, _URL]; }

- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_URL forKey:@"URL"];
  [c encodeObject:_mainDocumentURL forKey:@"mainDocumentURL"];
  [c encodeInteger:_policy forKey:@"cachePolicy"];
  [c encodeDouble:_timeout forKey:@"timeoutInterval"];
  [c encodeBool:_timeoutSet forKey:@"timeoutSet"];
  [c encodeObject:_method forKey:@"HTTPMethod"];
  [c encodeObject:_headers forKey:@"allHTTPHeaderFields"];
  [c encodeObject:_body forKey:@"HTTPBody"];
  [c encodeBool:_cookies forKey:@"HTTPShouldHandleCookies"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  self = [self initWithURL:[c decodeObjectOfClass:[NSURL class] forKey:@"URL"] cachePolicy:[c decodeIntegerForKey:@"cachePolicy"]
           timeoutInterval:[c decodeDoubleForKey:@"timeoutInterval"]];
  if (!self) return nil;
  _timeoutSet = [c decodeBoolForKey:@"timeoutSet"];
  _mainDocumentURL = [c decodeObjectOfClass:[NSURL class] forKey:@"mainDocumentURL"];
  _method = [c decodeObjectOfClass:[NSString class] forKey:@"HTTPMethod"] ?: @"GET";
  _headers = [[c decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], nil] forKey:@"allHTTPHeaderFields"] mutableCopy];
  _body = [c decodeObjectOfClass:[NSData class] forKey:@"HTTPBody"];
  _cookies = [c decodeBoolForKey:@"HTTPShouldHandleCookies"];
  return self;
}
@end

@implementation NSMutableURLRequest
@dynamic URL, cachePolicy, timeoutInterval, mainDocumentURL, networkServiceType, allowsCellularAccess, allowsExpensiveNetworkAccess,
    allowsConstrainedNetworkAccess;
- (id)copyWithZone:(NSZone *)zone { return [self _apxCopyInto:[NSMutableURLRequest class]]; }  // Swift's URLRequest casts it to that
- (void)setURL:(NSURL *)u { _URL = [u copy]; }
- (void)setCachePolicy:(NSURLRequestCachePolicy)p { _policy = p; }
- (void)setTimeoutInterval:(NSTimeInterval)t {
  _timeout = t;
  _timeoutSet = YES;
}
- (void)setMainDocumentURL:(NSURL *)u { _mainDocumentURL = [u copy]; }
- (void)setNetworkServiceType:(NSURLRequestNetworkServiceType)t { _service = t; }
- (void)setAllowsCellularAccess:(BOOL)v { _cellular = v; }
- (void)setAllowsExpensiveNetworkAccess:(BOOL)v { _expensive = v; }
- (void)setAllowsConstrainedNetworkAccess:(BOOL)v { _constrained = v; }
- (void)setHTTPMethod:(NSString *)m { _method = m.length ? [m copy] : @"GET"; }
- (void)setHTTPShouldHandleCookies:(BOOL)v { _cookies = v; }
- (void)setHTTPShouldUsePipelining:(BOOL)v { _pipelining = v; }
- (void)setHTTPBody:(NSData *)d {
  _body = [d copy];
  if (d) _stream = nil;
}
- (void)setHTTPBodyStream:(NSInputStream *)s {
  _stream = s;
  if (s) _body = nil;
}
- (NSString *)_apxKeyFor:(NSString *)field {
  for (NSString *k in _headers) if ([k caseInsensitiveCompare:field] == NSOrderedSame) return k;
  return field;
}
- (void)setAllHTTPHeaderFields:(NSDictionary *)d {
  _headers = nil;
  for (NSString *k in d) [self setValue:d[k] forHTTPHeaderField:k];
}
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
  NSString *key = [self _apxKeyFor:field];
  if (value && !_headers) _headers = [NSMutableDictionary dictionary];
  if (value) _headers[key] = [value copy];
  else [_headers removeObjectForKey:key];
}
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
  NSString *old = [self valueForHTTPHeaderField:field];
  [self setValue:old ? [NSString stringWithFormat:@"%@,%@", old, value] : value forHTTPHeaderField:field];
}
@end
