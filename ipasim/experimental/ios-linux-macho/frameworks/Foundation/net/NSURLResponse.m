#import "URLLoading_Private.h"

NSString *APXCanonicalHeader(NSString *name) {
  static NSDictionary *known;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *n in @[@"Accept-Ranges", @"Age", @"Allow", @"Cache-Control", @"Connection", @"Content-Disposition", @"Content-Encoding",
                          @"Content-Language", @"Content-Length", @"Content-Location", @"Content-Range", @"Content-Security-Policy",
                          @"Content-Type", @"Date", @"Expires", @"Keep-Alive", @"Last-Modified", @"Link", @"Location", @"Pragma",
                          @"Retry-After", @"Server", @"Set-Cookie", @"Strict-Transport-Security", @"Transfer-Encoding", @"Upgrade", @"Vary",
                          @"Via", @"Warning"])
      d[n.lowercaseString] = n;
    d[@"etag"] = @"Etag";
    d[@"www-authenticate"] = @"Www-Authenticate";
    known = d;
  });
  return known[name] ?: name;  // only what is all lowercase
}

@implementation __APXHeaders {
  NSDictionary *_fields;
  NSDictionary *_byLowercase;  // -> the key as it was written
}
+ (__APXHeaders *)headersWithDictionary:(NSDictionary *)d {
  __APXHeaders *h = [[self alloc] init];
  NSMutableDictionary *fields = [NSMutableDictionary dictionary], *lower = [NSMutableDictionary dictionary];
  for (id k in d) {
    if (![k isKindOfClass:[NSString class]]) continue;
    NSString *l = [k lowercaseString], *old = lower[l];
    if (old) [fields removeObjectForKey:old];
    lower[l] = k;
    fields[k] = d[k];
  }
  h->_fields = fields;
  h->_byLowercase = lower;
  return h;
}
- (instancetype)init { return [super init]; }
- (NSUInteger)count { return _fields.count; }
- (id)objectForKey:(id)key {
  if (![key isKindOfClass:[NSString class]]) return nil;
  id v = _fields[key];
  if (v) return v;
  NSString *k = _byLowercase[[key lowercaseString]];
  return k ? _fields[k] : nil;
}
- (NSEnumerator *)keyEnumerator { return _fields.keyEnumerator; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (Class)classForCoder { return [NSDictionary class]; }
@end

// "name=value" or name="value" among the parameters of a header such as Content-Type.
static NSString *parameter(NSString *header, NSString *name) {
  NSUInteger from = 0;
  BOOL quoted = NO;
  NSMutableArray *parts = [NSMutableArray array];
  for (NSUInteger i = 0; i <= header.length; i++) {
    unichar c = i < header.length ? [header characterAtIndex:i] : ';';
    if (c == '"') quoted = !quoted;
    if ((c == ';' && !quoted) || i == header.length) {
      [parts addObject:[header substringWithRange:NSMakeRange(from, i - from)]];
      from = i + 1;
    }
  }
  NSCharacterSet *blank = NSCharacterSet.whitespaceCharacterSet;
  for (NSUInteger i = 1; i < parts.count; i++) {
    NSRange eq = [parts[i] rangeOfString:@"="];
    if (!eq.length || [[[parts[i] substringToIndex:eq.location] stringByTrimmingCharactersInSet:blank] caseInsensitiveCompare:name]) continue;
    NSString *v = [[parts[i] substringFromIndex:NSMaxRange(eq)] stringByTrimmingCharactersInSet:blank];
    if (v.length >= 2 && [v hasPrefix:@"\""] && [v hasSuffix:@"\""])
      v = [[v substringWithRange:NSMakeRange(1, v.length - 2)] stringByReplacingOccurrencesOfString:@"\\\"" withString:@"\""];
    return v;
  }
  return nil;
}

static NSString *extensionFor(NSString *mime) {
  static NSDictionary *map;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    map = @{@"text/html" : @"html", @"text/plain" : @"txt", @"text/css" : @"css", @"text/csv" : @"csv", @"text/xml" : @"xml",
            @"application/xml" : @"xml", @"application/json" : @"json", @"application/pdf" : @"pdf", @"application/zip" : @"zip",
            @"image/png" : @"png", @"image/jpeg" : @"jpg", @"image/gif" : @"gif", @"image/webp" : @"webp", @"image/svg+xml" : @"svg",
            @"video/mp4" : @"mp4", @"audio/mpeg" : @"mp3", @"text/javascript" : @"js", @"application/javascript" : @"js"};
  });
  return mime ? map[mime] : nil;
}

@implementation NSURLResponse {
 @protected
  NSURL *_URL;
  NSString *_MIMEType, *_encoding;
  long long _length;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithURL:(NSURL *)url MIMEType:(NSString *)type expectedContentLength:(NSInteger)length textEncodingName:(NSString *)name {
  if ((self = [super init])) {
    _URL = [url copy];
    _MIMEType = [type copy];
    _length = length;
    _encoding = [name copy];
  }
  return self;
}
- (instancetype)init { return [self initWithURL:(NSURL *_Nonnull)nil MIMEType:nil expectedContentLength:-1 textEncodingName:nil]; }
- (NSURL *)URL { return _URL; }
- (NSString *)MIMEType { return _MIMEType; }
- (long long)expectedContentLength { return _length; }
- (NSString *)textEncodingName { return _encoding; }
- (NSString *)suggestedFilename {
  NSString *name = _URL.lastPathComponent;
  if (!name.length || [name isEqualToString:@"/"]) name = _URL.host;
  if (!name.length) name = @"Unknown";
  NSString *ext = extensionFor(_MIMEType);
  if (ext && (!name.pathExtension.length || [name isEqualToString:_URL.host])) name = [name stringByAppendingPathExtension:ext];
  return name;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  return o == self || ([o isMemberOfClass:[self class]] && [_URL isEqual:[o URL]] && _length == [o expectedContentLength] &&
                       (_MIMEType == [o MIMEType] || [_MIMEType isEqual:[o MIMEType]]));
}
- (NSUInteger)hash { return _URL.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p> { URL: %@ }", [self class], self, _URL]; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_URL forKey:@"URL"];
  [c encodeObject:_MIMEType forKey:@"MIMEType"];
  [c encodeInt64:_length forKey:@"expectedContentLength"];
  [c encodeObject:_encoding forKey:@"textEncodingName"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithURL:[c decodeObjectOfClass:[NSURL class] forKey:@"URL"] MIMEType:[c decodeObjectOfClass:[NSString class] forKey:@"MIMEType"]
      expectedContentLength:[c decodeInt64ForKey:@"expectedContentLength"]
           textEncodingName:[c decodeObjectOfClass:[NSString class] forKey:@"textEncodingName"]];
}
@end

@implementation NSHTTPURLResponse {
  NSString *_cookies;
  NSInteger _status;
  NSDictionary *_headers;
}
- (instancetype)initWithURL:(NSURL *)url statusCode:(NSInteger)status HTTPVersion:(NSString *)version headerFields:(NSDictionary *)fields {
  NSDictionary *h = [__APXHeaders headersWithDictionary:fields ?: @{}];
  NSString *type = h[@"Content-Type"], *length = h[@"Content-Length"], *coding = h[@"Content-Encoding"];
  NSCharacterSet *blank = NSCharacterSet.whitespaceCharacterSet;
  NSString *mime = [[type componentsSeparatedByString:@";"].firstObject stringByTrimmingCharactersInSet:blank].lowercaseString;
  BOOL encoded = coding.length && [coding caseInsensitiveCompare:@"identity"];  // the length is that of the encoded bytes
  self = [super initWithURL:url MIMEType:mime.length ? mime : nil expectedContentLength:length && !encoded ? length.longLongValue : -1
           textEncodingName:type ? parameter(type, @"charset").lowercaseString : nil];
  if (self) {
    _status = status;
    _headers = h;
  }
  return self;
}
+ (NSHTTPURLResponse *)_apxResponseWithURL:(NSURL *)url status:(NSInteger)status lines:(const char *)lines {
  NSMutableDictionary *fields = [NSMutableDictionary dictionary], *spelling = [NSMutableDictionary dictionary];
  NSString *cookies = nil;
  for (const char *p = strchr(lines, '\n'); p; p = strchr(p, '\n')) {
    p++;
    size_t n = strcspn(p, "\n");
    const char *colon = memchr(p, ':', n);
    if (!colon || colon == p) continue;
    const char *v = colon + 1, *end = p + n;
    while (v < end && (*v == ' ' || *v == '\t')) v++;
    while (end > v && (end[-1] == ' ' || end[-1] == '\t')) end--;
    NSString *name = APXCanonicalHeader(APXStringUTF8(p, colon - p) ?: @"");
    NSString *value = APXStringUTF8(v, end - v) ?: [[NSString alloc] initWithBytes:v length:end - v encoding:NSISOLatin1StringEncoding];
    if (!name.length || !value) continue;
    name = spelling[name.lowercaseString] ?: (spelling[name.lowercaseString] = name);
    if (![name caseInsensitiveCompare:@"Set-Cookie"]) cookies = cookies ? [NSString stringWithFormat:@"%@\n%@", cookies, value] : value;
    NSString *old = fields[name];
    fields[name] = old ? [NSString stringWithFormat:@"%@, %@", old, value] : value;
  }
  const char *space = memchr(lines, ' ', strcspn(lines, "\n"));
  NSString *version = APXStringASCII(lines, space ? space - lines : 0);
  NSHTTPURLResponse *r = [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:version headerFields:fields];
  r->_cookies = cookies;
  return r;
}
- (NSString *)_apxCookieLines { return _cookies; }
- (NSInteger)statusCode { return _status; }
- (NSDictionary *)allHeaderFields { return _headers; }
- (NSString *)valueForHTTPHeaderField:(NSString *)field { return _headers[field]; }
- (NSString *)suggestedFilename {
  NSString *disposition = _headers[@"Content-Disposition"];
  NSString *extended = disposition ? parameter(disposition, @"filename*") : nil, *name = nil;
  NSRange tick = [extended rangeOfString:@"'" options:NSBackwardsSearch];  // charset'language'escaped
  if (tick.length) name = [extended substringFromIndex:NSMaxRange(tick)].stringByRemovingPercentEncoding;
  if (!name.length && disposition) name = parameter(disposition, @"filename");
  name = name.lastPathComponent;
  if (!name.length || [name isEqual:@"."] || [name isEqual:@".."] || [name isEqual:@"/"] ||
      [name rangeOfString:@"/"].length || [name rangeOfString:@"\\"].length || [name rangeOfString:@"\0"].length)
    name = nil;
  return name.length ? name : [super suggestedFilename];
}
- (BOOL)isEqual:(id)o { return [super isEqual:o] && _status == [o statusCode] && [_headers isEqual:[o allHeaderFields]]; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p> { URL: %@ } { Status Code: %ld, Headers %@ }", [self class], self, self.URL, (long)_status,
                                    _headers];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:self.URL forKey:@"URL"];
  [c encodeInteger:_status forKey:@"statusCode"];
  [c encodeObject:[NSDictionary dictionaryWithDictionary:_headers] forKey:@"allHeaderFields"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithURL:[c decodeObjectOfClass:[NSURL class] forKey:@"URL"] statusCode:[c decodeIntegerForKey:@"statusCode"] HTTPVersion:nil
              headerFields:[c decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], nil] forKey:@"allHeaderFields"]];
}
+ (NSString *)localizedStringForStatusCode:(NSInteger)code {
  static const struct { int code; const char *text; } texts[] = {{100, "continue"}, {101, "switching protocols"}, {200, "no error"},
      {201, "created"}, {202, "accepted"}, {203, "non-authoritative information"}, {204, "no content"}, {205, "reset content"},
      {206, "partial content"}, {300, "multiple choices"}, {301, "moved permanently"}, {302, "found"}, {303, "see other"},
      {304, "not modified"}, {305, "needs proxy"}, {307, "temporarily redirected"}, {308, "permanently redirected"}, {400, "bad request"},
      {401, "unauthorized"}, {402, "payment required"}, {403, "forbidden"}, {404, "not found"}, {405, "method not allowed"},
      {406, "unacceptable"}, {407, "proxy authentication required"}, {408, "request timed out"}, {409, "conflict"}, {410, "no longer exists"},
      {411, "length required"}, {412, "precondition failed"}, {413, "request too large"}, {414, "requested URL too long"},
      {415, "unsupported media type"}, {416, "requested range not satisfiable"}, {417, "expectation failed"},
      {500, "internal server error"}, {501, "unimplemented"}, {502, "bad gateway"}, {503, "service unavailable"}, {504, "gateway timed out"},
      {505, "unsupported version"}};
  for (size_t i = 0; i < sizeof texts / sizeof *texts; i++) if (texts[i].code == code) return @(texts[i].text);
  static NSString *const kinds[] = {@"informational", @"success", @"redirected", @"client error", @"server error"};
  return code >= 100 && code < 600 ? kinds[code / 100 - 1] : @"server error";
}
@end
