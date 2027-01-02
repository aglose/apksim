// CFHTTPMessage: requests and responses, built or parsed from bytes as they come.
#import "../../Foundation/net/URLLoading_Private.h"
#import <CFNetwork/CFNetwork.h>

const CFStringRef kCFErrorDomainCFNetwork = CFSTR("kCFErrorDomainCFNetwork");
const CFStringRef kCFHTTPVersion1_0 = CFSTR("HTTP/1.0"), kCFHTTPVersion1_1 = CFSTR("HTTP/1.1"), kCFHTTPVersion2_0 = CFSTR("HTTP/2.0"), kCFHTTPVersion3_0 = CFSTR("HTTP/3.0");
#define S(ref) ((__bridge NSString *)(ref))

@interface __APXHTTPMessage : NSObject {
 @package
  BOOL _request, _headerDone;
  NSString *_method, *_version, *_reason;  // of a request: method and version
  NSURL *_url;
  NSInteger _status;
  NSMutableArray<NSString *> *_names;  // as spelt, in their order
  NSMutableDictionary<NSString *, NSString *> *_values;  // by name in lower case
  NSMutableData *_body, *_head;  // _head: bytes of a header that is not complete
}
@end
@implementation __APXHTTPMessage
- (instancetype)init {
  if ((self = [super init])) _names = [NSMutableArray array], _values = [NSMutableDictionary dictionary], _body = [NSMutableData data], _head = [NSMutableData data];
  return self;
}
- (CFTypeID)_cfTypeID { return CFHTTPMessageGetTypeID(); }
- (NSString *)description { return [NSString stringWithFormat:@"<CFHTTPMessage %p>{%s}", self, _request ? "request" : "response"]; }
- (void)set:(NSString *)value of:(NSString *)name {
  NSString *key = name.lowercaseString;
  NSString *known = APXCanonicalHeader(key);  // it sends `Etag` for `ETag`
  if (!_values[key] && value) [_names addObject:[known isEqualToString:key] ? [name copy] : known];
  if (!value && _values[key])
    [_names removeObjectAtIndex:[_names indexOfObjectPassingTest:^(NSString *n, NSUInteger i, BOOL *stop) { return (BOOL)![n caseInsensitiveCompare:name]; }]];
  _values[key] = value;
}
- (NSString *)firstLine {
  if (_request) return _method ? [NSString stringWithFormat:@"%@ %@ %@", _method, [self target], _version] : nil;
  return _status ? [NSString stringWithFormat:@"%@ %ld%@%@", _version, (long)_status, _reason.length ? @" " : @"", _reason] : nil;
}
- (NSString *)target {  // what goes into the first line: the path and the query
  if (!_url.scheme) return _url.relativeString;
  NSURLComponents *c = [NSURLComponents componentsWithURL:_url resolvingAgainstBaseURL:YES];
  NSString *path = c.percentEncodedPath.length ? c.percentEncodedPath : @"/";
  return c.percentEncodedQuery ? [NSString stringWithFormat:@"%@?%@", path, c.percentEncodedQuery] : path;
}
static NSString *text(const char *p, size_t n) {
  return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithBytes:p length:n encoding:NSISOLatin1StringEncoding];
}
- (BOOL)parseFirstLine:(const char *)p length:(size_t)n {
  const char *end = p + n, *a = memchr(p, ' ', n);
  if (!a) return NO;
  const char *rest = a + 1;
  while (rest < end && *rest == ' ') rest++;
  if (_request) {
    const char *b = end;
    while (b > rest && b[-1] != ' ') b--;
    if (b <= rest || strncmp(b, "HTTP/", 5)) return NO;
    _version = text(b, end - b);
    while (b > rest && b[-1] == ' ') b--;
    _method = text(p, a - p);
    _url = [NSURL URLWithString:text(rest, b - rest)];
    return b > rest;
  }
  if (strncmp(p, "HTTP/", 5) || rest == end || !isdigit(*rest)) return NO;
  _version = text(p, a - p);
  _status = strtol(rest, (char **)&rest, 10);
  while (rest < end && *rest == ' ') rest++;
  _reason = text(rest, end - rest);
  return YES;
}
- (BOOL)parseHead:(const char *)p length:(size_t)n {
  const char *end = p + n;
  BOOL first = YES;
  NSString *last = nil;
  while (p < end) {
    const char *eol = memchr(p, '\n', end - p) ?: end, *stop = eol > p && eol[-1] == '\r' ? eol - 1 : eol;
    if (stop == p && !first) break;
    if (first) {
      if (stop > p && ![self parseFirstLine:p length:stop - p]) return NO;
      first = stop == p;  // empty lines before it are not an error
    } else if (last && (*p == ' ' || *p == '\t')) {  // the line before goes on
      while (p < stop && (*p == ' ' || *p == '\t')) p++;
      [self set:[NSString stringWithFormat:@"%@ %@", _values[last.lowercaseString], text(p, stop - p)] of:last];
    } else {
      const char *colon = memchr(p, ':', stop - p);
      if (!colon || colon == p) return NO;
      const char *v = colon + 1;
      while (v < stop && (*v == ' ' || *v == '\t')) v++;
      while (stop > v && (stop[-1] == ' ' || stop[-1] == '\t')) stop--;
      last = text(p, colon - p);
      NSString *old = _values[last.lowercaseString], *value = text(v, stop - v);
      [self set:old ? [NSString stringWithFormat:@"%@, %@", old, value] : value of:last];
    }
    p = eol + 1;
  }
  return !first;
}
- (BOOL)append:(const uint8_t *)bytes length:(size_t)n {
  if (_headerDone) {
    [_body appendBytes:bytes length:n];
    return YES;
  }
  size_t from = _head.length > 3 ? _head.length - 3 : 0;
  [_head appendBytes:bytes length:n];
  const char *p = _head.bytes;
  for (size_t i = from; i < _head.length; i++) {
    if (p[i] != '\n' || i == 0) continue;
    if (p[i - 1] != '\n' && !(i > 1 && p[i - 1] == '\r' && p[i - 2] == '\n')) continue;
    if (![self parseHead:p length:i + 1]) return NO;
    _headerDone = YES;
    [_body appendBytes:p + i + 1 length:_head.length - i - 1];
    _head.length = 0;
    break;
  }
  return YES;
}
@end

static __APXHTTPMessage *M(CFHTTPMessageRef m) { return (__bridge __APXHTTPMessage *)m; }
static CFHTTPMessageRef made(__APXHTTPMessage *m) { return (__bridge_retained CFHTTPMessageRef)m; }
static NSString *phrase(NSInteger status) {  // RFC 2616
  static NSDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    all = @{@100 : @"Continue", @101 : @"Switching Protocols", @200 : @"OK", @201 : @"Created", @202 : @"Accepted", @203 : @"Non-Authoritative Information",
            @204 : @"No Content", @205 : @"Reset Content", @206 : @"Partial Content", @300 : @"Multiple Choices", @301 : @"Moved Permanently", @302 : @"Found",
            @303 : @"See Other", @304 : @"Not Modified", @305 : @"Use Proxy", @307 : @"Temporary Redirect", @400 : @"Bad Request", @401 : @"Unauthorized",
            @402 : @"Payment Required", @403 : @"Forbidden", @404 : @"Not Found", @405 : @"Method Not Allowed", @406 : @"Not Acceptable",
            @407 : @"Proxy Authentication Required", @408 : @"Request Time-out", @409 : @"Conflict", @410 : @"Gone", @411 : @"Length Required",
            @412 : @"Precondition Failed", @413 : @"Request Entity Too Large", @414 : @"Request-URI Too Large", @415 : @"Unsupported Media Type",
            @416 : @"Requested range not satisfiable", @417 : @"Expectation Failed", @500 : @"Internal Server Error", @501 : @"Not Implemented",
            @502 : @"Bad Gateway", @503 : @"Service Unavailable", @504 : @"Gateway Time-out", @505 : @"HTTP Version not supported"};
  });
  return all[@(status)] ?: @"";
}

CFTypeID CFHTTPMessageGetTypeID(void) { return (CFTypeID)(__bridge void *)[__APXHTTPMessage class]; }
CFHTTPMessageRef CFHTTPMessageCreateEmpty(CFAllocatorRef a, Boolean request) {
  __APXHTTPMessage *m = [__APXHTTPMessage new];
  m->_request = request;
  return made(m);
}
CFHTTPMessageRef CFHTTPMessageCreateRequest(CFAllocatorRef a, CFStringRef method, CFURLRef url, CFStringRef version) {
  if (!method || !url || !version) return NULL;
  __APXHTTPMessage *m = [__APXHTTPMessage new];
  m->_request = m->_headerDone = YES;
  m->_method = [S(method) copy], m->_version = [S(version) copy], m->_url = (__bridge NSURL *)url;
  return made(m);
}
CFHTTPMessageRef CFHTTPMessageCreateResponse(CFAllocatorRef a, CFIndex status, CFStringRef text, CFStringRef version) {
  __APXHTTPMessage *m = [__APXHTTPMessage new];
  m->_headerDone = YES;
  m->_status = status, m->_reason = text ? [S(text) copy] : phrase(status), m->_version = [S(version) copy];
  return made(m);
}
CFHTTPMessageRef CFHTTPMessageCreateCopy(CFAllocatorRef a, CFHTTPMessageRef from) {
  __APXHTTPMessage *m = [__APXHTTPMessage new], *f = M(from);
  m->_request = f->_request, m->_headerDone = f->_headerDone, m->_method = f->_method, m->_version = f->_version, m->_reason = f->_reason;
  m->_url = f->_url, m->_status = f->_status, m->_names = [f->_names mutableCopy], m->_values = [f->_values mutableCopy];
  m->_body = [f->_body mutableCopy], m->_head = [f->_head mutableCopy];
  return made(m);
}
Boolean CFHTTPMessageIsRequest(CFHTTPMessageRef m) { return M(m)->_request; }
CFStringRef CFHTTPMessageCopyVersion(CFHTTPMessageRef m) { return CFBridgingRetain(M(m)->_version); }
CFDataRef CFHTTPMessageCopyBody(CFHTTPMessageRef m) { return M(m)->_body.length ? CFBridgingRetain([M(m)->_body copy]) : NULL; }
void CFHTTPMessageSetBody(CFHTTPMessageRef m, CFDataRef body) { M(m)->_body = [(__bridge NSData *)body mutableCopy] ?: [NSMutableData data]; }
CFStringRef CFHTTPMessageCopyHeaderFieldValue(CFHTTPMessageRef m, CFStringRef name) { return CFBridgingRetain(M(m)->_values[S(name).lowercaseString]); }
CFDictionaryRef CFHTTPMessageCopyAllHeaderFields(CFHTTPMessageRef m) {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *name in M(m)->_names) all[name] = M(m)->_values[name.lowercaseString];
  return CFBridgingRetain([__APXHeaders headersWithDictionary:all]);
}
void CFHTTPMessageSetHeaderFieldValue(CFHTTPMessageRef m, CFStringRef name, CFStringRef value) { [M(m) set:[S(value) copy] of:S(name)]; }
Boolean CFHTTPMessageAppendBytes(CFHTTPMessageRef m, const UInt8 *bytes, CFIndex n) { return [M(m) append:bytes length:n]; }
Boolean CFHTTPMessageIsHeaderComplete(CFHTTPMessageRef m) { return M(m)->_headerDone; }
CFDataRef CFHTTPMessageCopySerializedMessage(CFHTTPMessageRef ref) {
  __APXHTTPMessage *m = M(ref);
  NSString *first = m.firstLine;
  if (!first) return NULL;
  NSMutableString *head = [NSMutableString stringWithFormat:@"%@\r\n", first];
  for (NSString *name in m->_names) [head appendFormat:@"%@: %@\r\n", name, m->_values[name.lowercaseString]];
  [head appendString:@"\r\n"];
  NSMutableData *out = [[head dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
  [out appendData:m->_body];
  return CFBridgingRetain(out);
}
CFURLRef CFHTTPMessageCopyRequestURL(CFHTTPMessageRef m) { return CFBridgingRetain(M(m)->_url); }
CFStringRef CFHTTPMessageCopyRequestMethod(CFHTTPMessageRef m) { return CFBridgingRetain(M(m)->_method); }
CFIndex CFHTTPMessageGetResponseStatusCode(CFHTTPMessageRef m) { return M(m)->_status; }
CFStringRef CFHTTPMessageCopyResponseStatusLine(CFHTTPMessageRef m) { return M(m)->_request ? NULL : CFBridgingRetain(M(m).firstLine); }
