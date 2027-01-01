#import "Net_Private.h"

@implementation NSURLQueryItem {
  NSString *_name, *_value;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithName:(NSString *)name value:(NSString *)value {
  if ((self = [super init])) {
    _name = [name copy] ?: @"";
    _value = [value copy];
  }
  return self;
}
- (instancetype)init { return [self initWithName:@"" value:nil]; }
+ (instancetype)queryItemWithName:(NSString *)name value:(NSString *)value { return [[self alloc] initWithName:name value:value]; }
- (NSString *)name { return _name; }
- (NSString *)value { return _value; }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[NSURLQueryItem class]]) return NO;
  NSURLQueryItem *q = o;
  return [_name isEqualToString:q.name] && (_value == q.value || [_value isEqualToString:q.value]);
}
- (NSUInteger)hash { return _name.hash ^ _value.hash; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)description { return [NSString stringWithFormat:@"<NSURLQueryItem %p> {name = %@, value = %@}", self, _name, _value]; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_name forKey:@"NS.name"];
  [c encodeObject:_value forKey:@"NS.value"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithName:[c decodeObjectOfClass:[NSString class] forKey:@"NS.name"]
                      value:[c decodeObjectOfClass:[NSString class] forKey:@"NS.value"]];
}
@end

// Every component is kept percent-encoded; nil means absent. The path is never nil.
@implementation NSURLComponents {
  NSString *_scheme, *_user, *_password, *_host, *_path, *_query, *_fragment;
  NSNumber *_port;
}
- (instancetype)init {
  if ((self = [super init])) _path = @"";
  return self;
}
- (instancetype)initWithString:(NSString *)str encodingInvalidCharacters:(BOOL)encode {
  APXURLRanges r;
  NSString *s = str ? APXURLParse(str, encode, &r) : nil;
  if (!s || !(self = [self init])) return nil;
#define TAKE(x) (r.x.location != NSNotFound ? [s substringWithRange:r.x] : nil)
  _scheme = TAKE(scheme);
  _user = TAKE(user);
  _password = TAKE(password);
  _host = TAKE(host);
  _port = r.port.location != NSNotFound && r.port.length ? @(TAKE(port).longLongValue) : nil;
  _path = TAKE(path);
  _query = TAKE(query);
  _fragment = TAKE(fragment);
  return self;
}
- (instancetype)initWithString:(NSString *)s { return [self initWithString:s encodingInvalidCharacters:YES]; }
- (instancetype)initWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve {
  return [self initWithString:resolve ? url.absoluteString : url.relativeString encodingInvalidCharacters:NO];
}
+ (instancetype)componentsWithString:(NSString *)s { return [[self alloc] initWithString:s]; }
+ (instancetype)componentsWithString:(NSString *)s encodingInvalidCharacters:(BOOL)e {
  return [[self alloc] initWithString:s encodingInvalidCharacters:e];
}
+ (instancetype)componentsWithURL:(NSURL *)u resolvingAgainstBaseURL:(BOOL)r {
  return [[self alloc] initWithURL:u resolvingAgainstBaseURL:r];
}

// The text, and where each component went.
- (NSString *)_apxBuild:(APXURLRanges *)r {
  const NSRange none = {NSNotFound, 0};
  *r = (APXURLRanges){none, none, none, none, none, none, none, none, NO};
  BOOL authority = _user || _password || _host || _port;
  if (authority ? _path.length && ![_path hasPrefix:@"/"] : [_path hasPrefix:@"//"]) return nil;
  NSMutableString *s = [NSMutableString string];
  void (^add)(NSString *, NSRange *) = ^(NSString *text, NSRange *range) {
    *range = NSMakeRange(s.length, text.length);
    [s appendString:text];
  };
  if (_scheme) {
    add(_scheme, &r->scheme);
    [s appendString:@":"];
  }
  if (authority) {
    [s appendString:@"//"];
    if (_user) add(_user, &r->user);
    if (_password) {
      [s appendString:@":"];
      add(_password, &r->password);
    }
    if (_user || _password) [s appendString:@"@"];
    if (_host) add(_host, &r->host);
    if (_port) {
      [s appendString:@":"];
      add(_port.stringValue, &r->port);
    }
  }
  // Without a scheme, a colon in the first segment would make it one.
  NSString *path = _path;
  if (!_scheme && !authority) {
    NSUInteger slash = [path rangeOfString:@"/"].location, colon = [path rangeOfString:@":"].location;
    if (colon != NSNotFound && colon < slash) path = [path stringByReplacingOccurrencesOfString:@":" withString:@"%3A" options:0
                                                       range:NSMakeRange(0, MIN(slash, path.length))];
  }
  add(path, &r->path);
  if (_query) {
    [s appendString:@"?"];
    add(_query, &r->query);
  }
  if (_fragment) {
    [s appendString:@"#"];
    add(_fragment, &r->fragment);
  }
  return s;
}
- (NSString *)string {
  APXURLRanges r;
  return [[self _apxBuild:&r] copy];
}
- (NSURL *)URL {
  NSString *s = self.string;
  return s ? [[NSURL alloc] initWithString:s encodingInvalidCharacters:NO] : nil;
}
- (NSURL *)URLRelativeToURL:(NSURL *)base {
  NSString *s = self.string;
  return s ? [[NSURL alloc] initWithString:s relativeToURL:base] : nil;
}
#define RANGE(getter, field) - (NSRange)getter { APXURLRanges r; [self _apxBuild:&r]; return r.field; }
RANGE(rangeOfScheme, scheme) RANGE(rangeOfUser, user) RANGE(rangeOfPassword, password) RANGE(rangeOfHost, host)
RANGE(rangeOfPort, port) RANGE(rangeOfPath, path) RANGE(rangeOfQuery, query) RANGE(rangeOfFragment, fragment)

- (NSString *)scheme { return _scheme; }
- (void)setScheme:(NSString *)s {
  BOOL ok = !s || (s.length && isalpha([s characterAtIndex:0]) && [s characterAtIndex:0] < 128);
  for (NSUInteger i = 1; ok && i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    ok = c < 128 && (isalnum(c) || c == '+' || c == '-' || c == '.');
  }
  if (!ok) APXRaise(NSInvalidArgumentException, @"%@: invalid characters in scheme", APXMethodName(self, _cmd));
  _scheme = [s copy];
}
- (NSNumber *)port { return _port; }
- (void)setPort:(NSNumber *)p {
  if (p && p.longLongValue < 0) APXRaise(NSInvalidArgumentException, @"%@: negative port", APXMethodName(self, _cmd));
  _port = [p copy];
}
#define COMPONENT(get, set, getEncoded, setEncoded, field, chars, legal, none) \
  - (NSString *)get { return field ? APXPercentDecode(field) : nil; } \
  - (void)set:(NSString *)s { field = s ? APXPercentEncode(s, chars, NO) : none; } \
  - (NSString *)getEncoded { return field; } \
  - (void)setEncoded:(NSString *)s { \
    if (s && !APXURLIsValid(s, legal)) \
      APXRaise(NSInvalidArgumentException, @"%@: invalid characters in %s", APXMethodName(self, _cmd), #getEncoded); \
    field = s ? [s copy] : none; \
  }
COMPONENT(user, setUser, percentEncodedUser, setPercentEncodedUser, _user, APXURLUser, APXURLUser, nil)
COMPONENT(password, setPassword, percentEncodedPassword, setPercentEncodedPassword, _password, APXURLPassword, APXURLPassword, nil)
COMPONENT(path, setPath, percentEncodedPath, setPercentEncodedPath, _path, APXURLFilePath, APXURLPath, @"")
COMPONENT(query, setQuery, percentEncodedQuery, setPercentEncodedQuery, _query, APXURLQuery, APXURLQuery, nil)
COMPONENT(fragment, setFragment, percentEncodedFragment, setPercentEncodedFragment, _fragment, APXURLFragment, APXURLFragment, nil)

- (NSString *)host { return _host ? APXPercentDecode(_host) : nil; }
- (void)setHost:(NSString *)h {
  if ([h hasPrefix:@"["] && [h hasSuffix:@"]"]) _host = [h copy];
  else _host = h ? APXPercentEncode(h, APXURLHost, NO) : nil;
}
- (NSString *)percentEncodedHost { return _host; }
- (void)setPercentEncodedHost:(NSString *)h {
  if (h && ![h hasPrefix:@"["] && !APXURLIsValid(h, APXURLHost))
    APXRaise(NSInvalidArgumentException, @"%@: invalid characters in percentEncodedHost", APXMethodName(self, _cmd));
  _host = [h copy];
}
- (NSString *)encodedHost { return _host; }
- (void)setEncodedHost:(NSString *)h { self.percentEncodedHost = h; }

- (NSArray<NSURLQueryItem *> *)_apxItemsDecoded:(BOOL)decode {
  if (!_query) return nil;
  if (!_query.length) return @[];
  NSMutableArray *items = [NSMutableArray array];
  for (NSString *part in [_query componentsSeparatedByString:@"&"]) {
    NSRange eq = [part rangeOfString:@"="];
    NSString *name = eq.length ? [part substringToIndex:eq.location] : part;
    NSString *value = eq.length ? [part substringFromIndex:NSMaxRange(eq)] : nil;
    if (decode) {
      name = APXPercentDecode(name);
      if (value) value = APXPercentDecode(value);
    }
    [items addObject:[NSURLQueryItem queryItemWithName:name ?: @"" value:value]];
  }
  return items;
}
- (NSArray<NSURLQueryItem *> *)queryItems { return [self _apxItemsDecoded:YES]; }
- (NSArray<NSURLQueryItem *> *)percentEncodedQueryItems { return [self _apxItemsDecoded:NO]; }
- (void)setQueryItems:(NSArray<NSURLQueryItem *> *)items {
  if (!items) { _query = nil; return; }
  NSMutableArray *parts = [NSMutableArray array];
  for (NSURLQueryItem *i in items) {
    NSString *name = APXPercentEncode(i.name, APXURLQueryItem, NO);
    [parts addObject:i.value ? [NSString stringWithFormat:@"%@=%@", name, APXPercentEncode(i.value, APXURLQueryItem, NO)] : name];
  }
  _query = [parts componentsJoinedByString:@"&"];
}
- (void)setPercentEncodedQueryItems:(NSArray<NSURLQueryItem *> *)items {
  if (!items) { _query = nil; return; }
  NSMutableArray *parts = [NSMutableArray array];
  for (NSURLQueryItem *i in items) {
    if (!APXURLIsValid(i.name, APXURLQueryItem) || (i.value && !APXURLIsValid(i.value, APXURLQuery)))
      APXRaise(NSInvalidArgumentException, @"%@: invalid characters in percentEncodedQueryItems", APXMethodName(self, _cmd));
    [parts addObject:i.value ? [NSString stringWithFormat:@"%@=%@", i.name, i.value] : i.name];
  }
  _query = [parts componentsJoinedByString:@"&"];
}

- (id)copyWithZone:(NSZone *)zone {
  NSURLComponents *c = [[[self class] alloc] init];
  c->_scheme = _scheme; c->_user = _user; c->_password = _password; c->_host = _host; c->_port = _port;
  c->_path = _path; c->_query = _query; c->_fragment = _fragment;
  return c;
}
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[NSURLComponents class]]) return NO;
  NSURLComponents *c = o;
#define SAME(f) (f == c->f || [f isEqual:c->f])
  return SAME(_scheme) && SAME(_user) && SAME(_password) && SAME(_host) && SAME(_port) && SAME(_path) && SAME(_query) && SAME(_fragment);
}
- (NSUInteger)hash { return _host.hash ^ _path.hash * 31 ^ _query.hash; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<NSURLComponents %p> {scheme = %@, user = %@, password = %@, host = %@, port = %@, path = %@, "
                                    @"query = %@, fragment = %@}", self, _scheme, _user, _password, _host, _port, _path, _query, _fragment];
}
@end
