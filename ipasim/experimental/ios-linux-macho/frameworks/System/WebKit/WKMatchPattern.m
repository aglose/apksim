// Match patterns (https://developer.mozilla.org/docs/Mozilla/Add-ons/WebExtensions/Match_patterns): <scheme>://<host><path>, or <all_urls>.
#import "WebExtension_Private.h"

NSErrorDomain const WKWebExtensionMatchPatternErrorDomain = @"WKWebExtensionMatchPatternErrorDomain";
static NSString *const kAll = @"<all_urls>";
static NSMutableSet<NSString *> *custom(void) {
  static NSMutableSet *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [NSMutableSet set]; });
  return all;
}
static BOOL isWeb(NSString *scheme) { return [scheme isEqual:@"http"] || [scheme isEqual:@"https"]; }
static BOOL isCustom(NSString *scheme) { @synchronized(custom()) { return [custom() containsObject:scheme]; } }
// Whether a text fits a path where each * stands for any number of characters.
static BOOL fits(NSString *pattern, NSString *text) {
  NSUInteger p = 0, t = 0, star = NSNotFound, from = 0;
  while (t < text.length) {
    if (p < pattern.length && [pattern characterAtIndex:p] == '*') star = p++, from = t;
    else if (p < pattern.length && [pattern characterAtIndex:p] == [text characterAtIndex:t]) p++, t++;
    else if (star != NSNotFound) p = star + 1, t = ++from;
    else return NO;
  }
  while (p < pattern.length && [pattern characterAtIndex:p] == '*') p++;
  return p == pattern.length;
}

@implementation WKWebExtensionMatchPattern
+ (void)registerCustomURLScheme:(NSString *)scheme {
  if (!scheme.length || [scheme rangeOfString:@"^[A-Za-z][A-Za-z0-9+.-]*$" options:NSRegularExpressionSearch].location == NSNotFound) [NSException raise:NSInvalidArgumentException format:@"'%@' is not a valid URL scheme", scheme];
  @synchronized(custom()) { [custom() addObject:scheme.lowercaseString]; }
}
static id wrong(NSError **error, WKWebExtensionMatchPatternError code, NSString *what) {
  if (error) *error = [NSError errorWithDomain:WKWebExtensionMatchPatternErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : what}];
  return nil;
}
+ (instancetype)allURLsMatchPattern { return [[self alloc] initWithString:kAll error:NULL]; }
+ (instancetype)allHostsAndSchemesMatchPattern { return [[self alloc] initWithScheme:@"*" host:@"*" path:@"/*" error:NULL]; }
- (instancetype)initWithString:(NSString *)string error:(NSError **)error {
  if ([string isEqual:kAll]) {
    if ((self = [super init])) _string = kAll, _matchesAllURLs = _matchesAllHosts = YES;
    return self;
  }
  NSRange colon = [string rangeOfString:@"://"];
  if (colon.location == NSNotFound) return wrong(error, WKWebExtensionMatchPatternErrorInvalidScheme, [NSString stringWithFormat:@"The match pattern %@ has no scheme", string]);
  NSString *rest = [string substringFromIndex:NSMaxRange(colon)];
  NSUInteger slash = [rest rangeOfString:@"/"].location;
  if (slash == NSNotFound) return wrong(error, WKWebExtensionMatchPatternErrorInvalidPath, [NSString stringWithFormat:@"The match pattern %@ has no path", string]);
  return [self initWithScheme:[string substringToIndex:colon.location] host:[rest substringToIndex:slash] path:[rest substringFromIndex:slash] error:error];
}
- (instancetype)initWithScheme:(NSString *)scheme host:(NSString *)host path:(NSString *)path error:(NSError **)error {
  scheme = scheme.lowercaseString, host = host.lowercaseString;
  if (![scheme isEqual:@"*"] && !isWeb(scheme) && ![scheme isEqual:kApxExtensionScheme] && !isCustom(scheme)) return wrong(error, WKWebExtensionMatchPatternErrorInvalidScheme, [NSString stringWithFormat:@"A match pattern has no scheme %@", scheme]);
  NSString *fixed = [host hasPrefix:@"*."] ? [host substringFromIndex:2] : host;
  if (![host isEqual:@"*"] && (!fixed.length || [fixed rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"*/?# @"]].length)) return wrong(error, WKWebExtensionMatchPatternErrorInvalidHost, [NSString stringWithFormat:@"%@ is no host of a match pattern", host]);
  if (![path hasPrefix:@"/"]) return wrong(error, WKWebExtensionMatchPatternErrorInvalidPath, [NSString stringWithFormat:@"%@ is no path of a match pattern", path]);
  if ((self = [super init])) {
    _scheme = [scheme copy], _host = [host copy], _path = [path copy];
    _string = [NSString stringWithFormat:@"%@://%@%@", scheme, host, path], _matchesAllHosts = [host isEqual:@"*"];
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithString:[c decodeObjectOfClass:NSString.class forKey:@"string"] ?: @"" error:NULL]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_string forKey:@"string"]; }
- (id)copyWithZone:(NSZone *)z { return self; }
- (NSUInteger)hash { return _string.hash; }
- (BOOL)isEqual:(id)other { return [other isKindOfClass:WKWebExtensionMatchPattern.class] && [_string isEqual:[other string]]; }
- (NSString *)description { return _string; }

- (BOOL)_apxScheme:(NSString *)scheme {
  if (_matchesAllURLs) return isWeb(scheme) || isCustom(scheme) || [scheme isEqual:@"*"];
  return [_scheme isEqual:scheme] || ([_scheme isEqual:@"*"] && isWeb(scheme));
}
- (BOOL)_apxHost:(NSString *)host {
  if (_matchesAllHosts) return YES;
  if (![_host hasPrefix:@"*."]) return [host isEqual:_host];
  NSString *rest = [_host substringFromIndex:2];
  return [host isEqual:rest] || [host hasSuffix:[@"." stringByAppendingString:rest]];
}
- (BOOL)matchesURL:(NSURL *)url { return [self matchesURL:url options:WKWebExtensionMatchPatternOptionsNone]; }
- (BOOL)matchesURL:(NSURL *)url options:(WKWebExtensionMatchPatternOptions)options {
  if (options & WKWebExtensionMatchPatternOptionsMatchBidirectionally) [NSException raise:NSInvalidArgumentException format:@"A URL cannot be matched in both directions"];
  NSURLComponents *c = url ? [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES] : nil;
  NSString *host = c.host.lowercaseString, *path = c.percentEncodedPath.length ? c.percentEncodedPath : @"/";
  if (!host.length || !c.scheme) return NO;
  if (c.percentEncodedQuery) path = [NSString stringWithFormat:@"%@?%@", path, c.percentEncodedQuery];
  if (!(options & WKWebExtensionMatchPatternOptionsIgnoreSchemes) && ![self _apxScheme:c.scheme.lowercaseString]) return NO;
  if (![self _apxHost:c.port ? [NSString stringWithFormat:@"%@:%@", host, c.port] : host] && ![self _apxHost:host]) return NO;
  return _matchesAllURLs || options & WKWebExtensionMatchPatternOptionsIgnorePaths || fits(_path, path);
}
- (BOOL)matchesPattern:(WKWebExtensionMatchPattern *)pattern { return [self matchesPattern:pattern options:WKWebExtensionMatchPatternOptionsNone]; }
- (BOOL)matchesPattern:(WKWebExtensionMatchPattern *)other options:(WKWebExtensionMatchPatternOptions)options {  // whether every URL of the other one is also of this one
  if (!other) return NO;
  if (options & WKWebExtensionMatchPatternOptionsMatchBidirectionally) {
    options &= ~WKWebExtensionMatchPatternOptionsMatchBidirectionally;
    return [self matchesPattern:other options:options] || [other matchesPattern:self options:options];
  }
  if (_matchesAllURLs && other.matchesAllURLs) return YES;
  if (!(options & WKWebExtensionMatchPatternOptionsIgnoreSchemes) && (other.matchesAllURLs || ![self _apxScheme:other.scheme])) return NO;
  // A host "*" or "*.x" of the other one is no host: only a wildcard that is as wide has it.
  if (!_matchesAllHosts && (other.matchesAllHosts || ![self _apxHost:other.host] || ([other.host hasPrefix:@"*."] && ![_host hasPrefix:@"*."]))) return NO;
  return _matchesAllURLs || options & WKWebExtensionMatchPatternOptionsIgnorePaths || fits(_path, other.path ?: @"/*");
}
@end
