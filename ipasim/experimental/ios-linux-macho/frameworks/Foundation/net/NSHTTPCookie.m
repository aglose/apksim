#import "URLLoading_Private.h"
#include <time.h>

NSHTTPCookiePropertyKey const NSHTTPCookieName = @"Name", NSHTTPCookieValue = @"Value", NSHTTPCookieOriginURL = @"OriginURL",
    NSHTTPCookieVersion = @"Version", NSHTTPCookieDomain = @"Domain", NSHTTPCookiePath = @"Path", NSHTTPCookieSecure = @"Secure",
    NSHTTPCookieExpires = @"Expires", NSHTTPCookieComment = @"Comment", NSHTTPCookieCommentURL = @"CommentURL",
    NSHTTPCookieDiscard = @"Discard", NSHTTPCookieMaximumAge = @"Max-Age", NSHTTPCookiePort = @"Port",
    NSHTTPCookieSameSitePolicy = @"SameSite";
NSHTTPCookieStringPolicy const NSHTTPCookieSameSiteLax = @"lax", NSHTTPCookieSameSiteStrict = @"strict";
static NSString *const HTTPOnlyKey = @"HttpOnly", *const CreatedKey = @"Created";
NSNotificationName const NSHTTPCookieManagerAcceptPolicyChangedNotification = @"NSHTTPCookieManagerAcceptPolicyChangedNotification";
NSNotificationName const NSHTTPCookieManagerCookiesChangedNotification = @"NSHTTPCookieManagerCookiesChangedNotification";

NSDate *APXHTTPDate(NSString *text) {  // RFC 6265, 5.1.1
  const char *s = text.UTF8String ?: "";
  int day = 0, month = -1, year = -1, h = -1, m = 0, sec = 0;
  while (*s) {
    size_t n = strcspn(s, " ,-;\t");
    if (n) {
      int a, b, c;
      static const char months[] = "janfebmaraprmayjunjulaugsepoctnovdec";
      if (h < 0 && memchr(s, ':', n) && sscanf(s, "%d:%d:%d", &a, &b, &c) == 3) h = a, m = b, sec = c;
      else if (isdigit((unsigned char)*s)) {
        int v = atoi(s);
        if (n <= 2 && !day) day = v;
        else if (year < 0) year = n <= 2 ? (v < 70 ? v + 2000 : v + 1900) : v;
      } else if (n >= 3 && month < 0) {
        for (int i = 0; i < 12; i++) if (!strncasecmp(s, months + i * 3, 3)) month = i;
      }
    }
    s += n;
    s += strspn(s, " ,-;\t");
  }
  if (!day || month < 0 || year < 1601 || h < 0 || day > 31 || h > 23 || m > 59 || sec > 60) return nil;
  struct tm t = {.tm_mday = day, .tm_mon = month, .tm_year = year - 1900, .tm_hour = h, .tm_min = m, .tm_sec = sec};
  return [NSDate dateWithTimeIntervalSince1970:timegm(&t)];
}

@implementation NSHTTPCookie {
  NSDictionary *_properties;
  NSString *_name, *_value, *_domain, *_path;
  NSDate *_expires;
  BOOL _secure, _session;
}
- (instancetype)initWithProperties:(NSDictionary *)p {
  NSString *name = p[NSHTTPCookieName], *value = p[NSHTTPCookieValue], *domain = p[NSHTTPCookieDomain], *path = p[NSHTTPCookiePath];
  id origin = p[NSHTTPCookieOriginURL];
  if ([origin isKindOfClass:[NSString class]]) origin = [NSURL URLWithString:origin];
  if (!domain.length) domain = [origin host];
  if (!path.length && origin) path = @"/";
  if (![name isKindOfClass:[NSString class]] || !name.length || ![value isKindOfClass:[NSString class]] || !domain.length || !path.length)
    return nil;
  if (!(self = [super init])) return nil;
  _name = [name copy];
  _value = [value copy];
  _domain = domain.lowercaseString;
  _path = [path copy];
  id secure = p[NSHTTPCookieSecure], expires = p[NSHTTPCookieExpires], age = p[NSHTTPCookieMaximumAge], discard = p[NSHTTPCookieDiscard];
  _secure = [secure isKindOfClass:[NSNumber class]] ? [secure boolValue]
                                                    : [secure length] && [secure caseInsensitiveCompare:@"FALSE"] != NSOrderedSame;
  if (age) _expires = [NSDate dateWithTimeIntervalSinceNow:[age doubleValue]];
  else if ([expires isKindOfClass:[NSDate class]]) _expires = expires;
  else if ([expires isKindOfClass:[NSString class]]) _expires = APXHTTPDate(expires);
  _session = !_expires || [discard caseInsensitiveCompare:@"TRUE"] == NSOrderedSame;
  if (!discard) _session = !_expires;
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  all[NSHTTPCookieName] = _name;
  all[NSHTTPCookieValue] = _value;
  all[NSHTTPCookieDomain] = _domain;
  all[NSHTTPCookiePath] = _path;
  all[NSHTTPCookieVersion] = p[NSHTTPCookieVersion] ?: @"0";
  if (_secure) all[NSHTTPCookieSecure] = @"TRUE";
  if (_expires) all[NSHTTPCookieExpires] = _expires;
  if (_session) all[NSHTTPCookieDiscard] = @"TRUE";
  for (NSString *k in @[NSHTTPCookieComment, NSHTTPCookieCommentURL, NSHTTPCookiePort, NSHTTPCookieSameSitePolicy, HTTPOnlyKey])
    if (p[k]) all[k] = p[k];
  all[CreatedKey] = p[CreatedKey] ?: @(NSDate.timeIntervalSinceReferenceDate);
  _properties = [all copy];
  return self;
}
+ (NSHTTPCookie *)cookieWithProperties:(NSDictionary *)p { return [[self alloc] initWithProperties:p]; }

+ (NSDictionary *)requestHeaderFieldsWithCookies:(NSArray<NSHTTPCookie *> *)cookies {
  if (!cookies.count) return @{};
  NSMutableArray *parts = [NSMutableArray array];
  for (NSHTTPCookie *c in cookies) [parts addObject:[NSString stringWithFormat:@"%@=%@", c.name, c.value]];
  return @{@"Cookie" : [parts componentsJoinedByString:@"; "]};
}

// Several Set-Cookie headers arrive joined by commas, and dates hold commas too: one starts a cookie when "token=" follows.
static NSArray<NSString *> *splitCookies(NSString *s) {
  NSMutableArray *out = [NSMutableArray array];
  NSUInteger n = s.length, from = 0;
  for (NSUInteger i = 0; i < n; i++) {
    if ([s characterAtIndex:i] != ',') continue;
    NSUInteger k = i + 1;
    while (k < n && [s characterAtIndex:k] == ' ') k++;
    NSUInteger token = k;
    while (k < n && [s characterAtIndex:k] > ' ' && ![@"=,;" containsString:[s substringWithRange:NSMakeRange(k, 1)]]) k++;
    if (k == token || k == n || [s characterAtIndex:k] != '=') continue;
    [out addObject:[s substringWithRange:NSMakeRange(from, i - from)]];
    from = token;
  }
  [out addObject:[s substringFromIndex:from]];
  return out;
}

static NSString *defaultPath(NSURL *url) {
  NSString *p = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES].percentEncodedPath;
  NSRange slash = [p rangeOfString:@"/" options:NSBackwardsSearch];
  return [p hasPrefix:@"/"] && slash.location > 0 ? [p substringToIndex:slash.location] : @"/";
}
static BOOL isAddress(NSString *host) {
  return [host containsString:@":"] || ![host rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789."].invertedSet].length;
}
// Names below which strangers register theirs, so that a cookie for all of them would reach other people's servers. The
// most common ones of the public suffix list, which has thousands: single labels, a registry's label below a country, a
// few hosts.
static BOOL isPublicSuffix(NSString *domain) {
  NSCharacterSet *dot = [NSCharacterSet characterSetWithCharactersInString:@"."];
  NSArray<NSString *> *labels = [[domain stringByTrimmingCharactersInSet:dot] componentsSeparatedByString:@"."];
  if (labels.count != 2) return labels.count < 2;
  static NSSet *registries, *others;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSString *second = @"ac co com edu go gob gov mil ne net nom or org";
    NSString *whole = @"ltd.uk me.uk nhs.uk plc.uk police.uk sch.uk asn.au id.au govt.nz school.nz firm.in gen.in "
                      @"ind.in ad.jp ed.jp gr.jp lg.jp pe.kr re.kr idv.tw idv.hk web.za eu.org uk.com us.com "
                      @"appspot.com azurewebsites.net blogspot.com cloudfront.net firebaseapp.com fly.dev github.io "
                      @"gitlab.io herokuapp.com netlify.app onrender.com pages.dev vercel.app web.app workers.dev";
    registries = [NSSet setWithArray:[second componentsSeparatedByString:@" "]];
    others = [NSSet setWithArray:[whole componentsSeparatedByString:@" "]];
  });
  if (labels[1].length == 2 && [registries containsObject:labels[0]]) return YES;
  return [others containsObject:[labels componentsJoinedByString:@"."]];
}
static BOOL domainMatches(NSString *host, NSString *domain) {
  if (![domain hasPrefix:@"."]) return [host isEqualToString:domain];
  return [host isEqualToString:[domain substringFromIndex:1]] || (!isAddress(host) && [host hasSuffix:domain]);
}

+ (NSArray<NSHTTPCookie *> *)cookiesWithResponseHeaderFields:(NSDictionary *)fields forURL:(NSURL *)url {
  NSMutableArray *out = [NSMutableArray array];
  NSString *header = nil, *host = url.host.lowercaseString;
  for (NSString *k in fields) if ([k caseInsensitiveCompare:@"Set-Cookie"] == NSOrderedSame) header = fields[k];
  if (!header) return out;
  NSCharacterSet *blank = NSCharacterSet.whitespaceAndNewlineCharacterSet;
  for (NSString *one in splitCookies(header)) {
    NSArray<NSString *> *parts = [one componentsSeparatedByString:@";"];
    NSRange eq = [parts[0] rangeOfString:@"="];
    if (!eq.length) continue;
    NSMutableDictionary *p = [NSMutableDictionary dictionary];
    p[NSHTTPCookieName] = [[parts[0] substringToIndex:eq.location] stringByTrimmingCharactersInSet:blank];
    p[NSHTTPCookieValue] = [[parts[0] substringFromIndex:NSMaxRange(eq)] stringByTrimmingCharactersInSet:blank];
    p[NSHTTPCookieDomain] = host;
    p[NSHTTPCookiePath] = defaultPath(url);
    BOOL ok = YES;
    for (NSUInteger i = 1; i < parts.count; i++) {
      eq = [parts[i] rangeOfString:@"="];
      NSString *name = [eq.length ? [parts[i] substringToIndex:eq.location] : parts[i] stringByTrimmingCharactersInSet:blank].lowercaseString;
      NSString *value = eq.length ? [[parts[i] substringFromIndex:NSMaxRange(eq)] stringByTrimmingCharactersInSet:blank] : @"";
      if ([name isEqualToString:@"domain"]) {
        NSString *domain = value.lowercaseString;
        if ([domain hasPrefix:@"."]) domain = [domain substringFromIndex:1];
        BOOL alone = isAddress(host) || isPublicSuffix(domain);  // no other host may share it
        if (domain.length && alone && ![domain isEqualToString:host]) ok = NO;
        p[NSHTTPCookieDomain] = !domain.length || alone ? host : [@"." stringByAppendingString:domain];
      } else if ([name isEqualToString:@"path"] && [value hasPrefix:@"/"]) p[NSHTTPCookiePath] = value;
      else if ([name isEqualToString:@"expires"]) p[NSHTTPCookieExpires] = APXHTTPDate(value);
      else if ([name isEqualToString:@"max-age"] && value.length) p[NSHTTPCookieMaximumAge] = value;
      else if ([name isEqualToString:@"secure"]) p[NSHTTPCookieSecure] = @"TRUE";
      else if ([name isEqualToString:@"httponly"]) p[HTTPOnlyKey] = @"TRUE";
      else if ([name isEqualToString:@"samesite"]) p[NSHTTPCookieSameSitePolicy] = value.lowercaseString;
      else if ([name isEqualToString:@"comment"]) p[NSHTTPCookieComment] = value;
      else if ([name isEqualToString:@"version"]) p[NSHTTPCookieVersion] = value;
    }
    if (!ok || !domainMatches(host, p[NSHTTPCookieDomain])) continue;
    NSHTTPCookie *c = [NSHTTPCookie cookieWithProperties:p];
    if (c) [out addObject:c];
  }
  return out;
}
- (NSDictionary *)properties { return _properties; }
- (NSUInteger)version { return [_properties[NSHTTPCookieVersion] integerValue]; }
- (NSString *)name { return _name; }
- (NSString *)value { return _value; }
- (NSDate *)expiresDate { return _expires; }
- (BOOL)isSessionOnly { return _session; }
- (NSString *)domain { return _domain; }
- (NSString *)path { return _path; }
- (BOOL)isSecure { return _secure; }
- (BOOL)isHTTPOnly { return _properties[HTTPOnlyKey] != nil; }
- (NSString *)comment { return _properties[NSHTTPCookieComment]; }
- (NSURL *)commentURL { return _properties[NSHTTPCookieCommentURL]; }
- (NSArray *)portList {
  NSString *ports = _properties[NSHTTPCookiePort];
  if (!ports) return nil;
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *p in [ports componentsSeparatedByString:@","]) [out addObject:@(p.integerValue)];
  return out;
}
- (NSHTTPCookieStringPolicy)sameSitePolicy { return _properties[NSHTTPCookieSameSitePolicy]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[NSHTTPCookie class]]) return NO;
  NSHTTPCookie *c = o;
  return [_name isEqual:c->_name] && [_value isEqual:c->_value] && [_domain isEqual:c->_domain] && [_path isEqual:c->_path] &&
         _secure == c->_secure && (_expires == c->_expires || [_expires isEqual:c->_expires]);
}
- (NSUInteger)hash { return _name.hash ^ _domain.hash; }
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithFormat:@"<NSHTTPCookie\n\tversion:%lu\n\tname:%@\n\tvalue:%@\n", (unsigned long)self.version,
                                                         _name, _value];
  [s appendFormat:@"\texpiresDate:%@\n\tsessionOnly:%s\n\tdomain:%@\n\tpath:%@\n\tisSecure:%s\n", _expires ? [NSString stringWithFormat:@"'%@'", _expires] : @"(null)",
                  _session ? "TRUE" : "FALSE", _domain, _path, _secure ? "TRUE" : "FALSE"];
  if (self.isHTTPOnly) [s appendString:@"\tisHTTPOnly: YES\n"];
  [s appendFormat:@"\tpath:\"%@\"%@>", _path, _secure ? @" isSecure:TRUE" : @""];
  return s;
}
@end

@implementation NSHTTPCookieStorage {
  NSMutableArray<NSHTTPCookie *> *_cookies;  // in the order they were first set
  NSHTTPCookieAcceptPolicy _policy;
  NSString *_file;
}
+ (NSHTTPCookieStorage *)sharedHTTPCookieStorage {
  static NSHTTPCookieStorage *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [[self alloc] _initApxInMemory];
    shared->_file = [APXDataDir() stringByAppendingPathComponent:@"Library/Cookies/Cookies.plist"];
    [shared _apxLoad];
  });
  return shared;
}
- (void)_apxLoad {
  NSData *d = [NSData dataWithContentsOfFile:_file];
  NSArray *saved = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL] : nil;
  [_cookies removeAllObjects];
  if (![saved isKindOfClass:[NSArray class]]) return;
  for (NSDictionary *p in saved) {
    NSHTTPCookie *c = [p isKindOfClass:[NSDictionary class]] ? [NSHTTPCookie cookieWithProperties:p] : nil;
    if (c && c.expiresDate.timeIntervalSinceNow > 0) [_cookies addObject:c];
  }
}
// For the host's import-data, as in NSUserDefaults: each change writes the whole list, and would put the old one back.
+ (void)_apxHoldFiles { objc_sync_enter(self.sharedHTTPCookieStorage); }
+ (void)_apxLoadFiles {
  [self.sharedHTTPCookieStorage _apxLoad];
  [self.sharedHTTPCookieStorage _apxTell];
}
+ (void)_apxLetGoOfFiles { objc_sync_exit(self.sharedHTTPCookieStorage); }
+ (NSHTTPCookieStorage *)sharedCookieStorageForGroupContainerIdentifier:(NSString *)identifier { return self.sharedHTTPCookieStorage; }
- (instancetype)_initApxInMemory {
  if ((self = [super init])) {
    _cookies = [NSMutableArray array];
    _policy = NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain;
  }
  return self;
}
- (instancetype)init { return [self _initApxInMemory]; }

- (void)_apxChanged {  // under the lock
  if (_file) {
    NSMutableArray *save = [NSMutableArray array];
    for (NSHTTPCookie *c in _cookies) if (!c.sessionOnly) [save addObject:c.properties];
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:save format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    [NSFileManager.defaultManager createDirectoryAtPath:_file.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil
                                                  error:NULL];
    [d writeToFile:_file atomically:YES];
  }
  [self _apxTell];
}
- (void)_apxTell {
  dispatch_async(dispatch_get_main_queue(), ^{
    [NSNotificationCenter.defaultCenter postNotificationName:NSHTTPCookieManagerCookiesChangedNotification object:self];
  });
}
- (NSArray<NSHTTPCookie *> *)cookies {
  @synchronized(self) {
    NSMutableArray *live = [NSMutableArray array];
    for (NSHTTPCookie *c in _cookies) if (!c.expiresDate || c.expiresDate.timeIntervalSinceNow > 0) [live addObject:c];
    if (live.count != _cookies.count) _cookies = [live mutableCopy];
    return live;
  }
}
static BOOL sameCookie(NSHTTPCookie *a, NSHTTPCookie *b) {
  return [a.name isEqualToString:b.name] && [a.domain isEqualToString:b.domain] && [a.path isEqualToString:b.path];
}
- (void)_apxReplace:(NSHTTPCookie *)cookie {  // under the lock
  NSUInteger at = [_cookies indexOfObjectPassingTest:^BOOL(NSHTTPCookie *c, NSUInteger i, BOOL *stop) { return sameCookie(c, cookie); }];
  BOOL expired = cookie.expiresDate && cookie.expiresDate.timeIntervalSinceNow <= 0;
  if (at != NSNotFound && expired) [_cookies removeObjectAtIndex:at];
  else if (at != NSNotFound) _cookies[at] = cookie;
  else if (!expired) [_cookies addObject:cookie];
}
- (void)setCookie:(NSHTTPCookie *)cookie {
  if (!cookie) return;
  @synchronized(self) {
    if (_policy == NSHTTPCookieAcceptPolicyNever) return;
    [self _apxReplace:cookie];
    [self _apxChanged];
  }
}
- (void)deleteCookie:(NSHTTPCookie *)cookie {
  @synchronized(self) {
    NSUInteger before = _cookies.count;
    for (NSUInteger i = before; i-- > 0;) if (sameCookie(_cookies[i], cookie)) [_cookies removeObjectAtIndex:i];
    if (_cookies.count != before) [self _apxChanged];
  }
}
- (void)removeCookiesSinceDate:(NSDate *)date {
  @synchronized(self) {
    for (NSUInteger i = _cookies.count; i-- > 0;)
      if ([_cookies[i].properties[CreatedKey] doubleValue] >= date.timeIntervalSinceReferenceDate) [_cookies removeObjectAtIndex:i];
    [self _apxChanged];
  }
}
- (NSArray<NSHTTPCookie *> *)cookiesForURL:(NSURL *)url {
  NSString *host = url.host.lowercaseString, *path = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES].percentEncodedPath;
  if (!host) return @[];
  if (!path.length) path = @"/";
  BOOL secure = [url.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame;
  NSMutableArray *out = [NSMutableArray array];
  for (NSHTTPCookie *c in self.cookies) {
    if (c.isSecure && !secure) continue;
    if (!domainMatches(host, c.domain)) continue;
    NSString *p = c.path;
    if (![path hasPrefix:p] || (path.length > p.length && ![p hasSuffix:@"/"] && [path characterAtIndex:p.length] != '/')) continue;
    [out addObject:c];
  }
  return [out sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSHTTPCookie *a, NSHTTPCookie *b) {
    return a.path.length > b.path.length ? NSOrderedAscending : a.path.length < b.path.length ? NSOrderedDescending : NSOrderedSame;
  }];
}
- (void)setCookies:(NSArray<NSHTTPCookie *> *)cookies forURL:(NSURL *)url mainDocumentURL:(NSURL *)main {
  @synchronized(self) {
    if (!cookies.count || _policy == NSHTTPCookieAcceptPolicyNever) return;
    if (_policy == NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain && main.host && url.host) {
      NSString *a = main.host.lowercaseString, *b = url.host.lowercaseString;
      BOOL same = [a isEqualToString:b] || [a hasSuffix:[@"." stringByAppendingString:b]] || [b hasSuffix:[@"." stringByAppendingString:a]];
      if (!same) return;
    }
    for (NSHTTPCookie *c in cookies) [self _apxReplace:c];
    [self _apxChanged];
  }
}
- (NSHTTPCookieAcceptPolicy)cookieAcceptPolicy { return _policy; }
- (void)setCookieAcceptPolicy:(NSHTTPCookieAcceptPolicy)p {
  if (_policy == p) return;
  _policy = p;
  [NSNotificationCenter.defaultCenter postNotificationName:NSHTTPCookieManagerAcceptPolicyChangedNotification object:self];
}
- (NSArray<NSHTTPCookie *> *)sortedCookiesUsingDescriptors:(NSArray<NSSortDescriptor *> *)d { return [self.cookies sortedArrayUsingDescriptors:d]; }
- (void)storeCookies:(NSArray<NSHTTPCookie *> *)cookies forTask:(NSURLSessionTask *)task {
  [self setCookies:cookies forURL:task.currentRequest.URL mainDocumentURL:task.currentRequest.mainDocumentURL];
}
- (void)getCookiesForTask:(NSURLSessionTask *)task completionHandler:(void (^)(NSArray<NSHTTPCookie *> *))handler {
  handler([self cookiesForURL:task.currentRequest.URL]);
}
@end
