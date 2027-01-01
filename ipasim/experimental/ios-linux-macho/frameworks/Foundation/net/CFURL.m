// The CFURL and CFPropertyList functions, over NSURL and NSPropertyListSerialization.
#import "Net_Private.h"
#import <CoreFoundation/CFPropertyList.h>
#import <CoreFoundation/CFURL.h>
#include <ctype.h>

#define U(ref) ((__bridge NSURL *)(ref))
#define S(ref) ((__bridge NSString *)(ref))
#define KEEP(object) CFBridgingRetain(object)

CFURLRef CFURLCreateWithString(CFAllocatorRef a, CFStringRef s, CFURLRef base) {
  return s && S(s).length ? KEEP([NSURL URLWithString:S(s) relativeToURL:U(base)]) : NULL;
}
CFURLRef CFURLCreateWithBytes(CFAllocatorRef a, const UInt8 *bytes, CFIndex n, CFStringEncoding encoding, CFURLRef base) {
  NSString *s = [[NSString alloc] initWithBytes:bytes length:n encoding:CFStringConvertEncodingToNSStringEncoding(encoding)];
  return s.length ? KEEP([NSURL URLWithString:s relativeToURL:U(base)]) : NULL;
}
CFURLRef CFURLCreateAbsoluteURLWithBytes(CFAllocatorRef a, const UInt8 *bytes, CFIndex n, CFStringEncoding encoding, CFURLRef base, Boolean compatible) {
  NSURL *url = CFBridgingRelease(CFURLCreateWithBytes(a, bytes, n, encoding, base));
  return url.absoluteURL.scheme ? KEEP(url.absoluteURL) : NULL;
}
CFIndex CFURLGetBytes(CFURLRef url, UInt8 *buffer, CFIndex max) {  // without a buffer: how long it has to be
  const char *s = U(url).relativeString.UTF8String;
  CFIndex n = (CFIndex)strlen(s);
  if (!buffer) return n;
  if (n > max) return -1;
  memcpy(buffer, s, n);
  return n;
}
// UNDOCUMENTED: a separator is counted for the parts on both of its sides, and a part that is missing has the place where it would go.
CFRange CFURLGetByteRangeForComponent(CFURLRef url, CFURLComponentType component, CFRange *outside) {
  const char *s = U(url).relativeString.UTF8String;
  CFIndex end = (CFIndex)strlen(s), at = 0, k = (CFIndex)strcspn(s, ":/?#");
  CFIndex from[13], to[13], before[13] = {0}, after[13] = {0};
  for (int i = 0; i < 13; i++) from[i] = -1, to[i] = 0;
#define PART(name, a, b) (from[kCFURLComponent##name] = (a), to[kCFURLComponent##name] = (b))
#define NONE(name, a) (to[kCFURLComponent##name] = (a))
#define BETWEEN(name, a, b) (before[kCFURLComponent##name] = (a), after[kCFURLComponent##name] = (b))
  BOOL hasScheme = k && s[k] == ':', hasPlace;
  if (hasScheme) PART(Scheme, 0, k), at = k + 1;
  hasPlace = !strncmp(s + at, "//", 2);
  if (hasScheme) BETWEEN(Scheme, 0, hasPlace ? 3 : 1);
  if (hasScheme && s[at] != '/') {  // mailto: and the like have nothing but this
    PART(ResourceSpecifier, at, end); BETWEEN(ResourceSpecifier, 1, 0);
    for (int i = kCFURLComponentNetLocation; i < 13; i++) if (from[i] < 0) to[i] = i == kCFURLComponentPath || i == kCFURLComponentNetLocation ? at : end;
  } else {
    CFIndex start = at + (hasPlace ? 2 : 0), stop = hasPlace ? start + (CFIndex)strcspn(s + start, "/?#") : at;
    for (int i = kCFURLComponentUser; i <= kCFURLComponentPort; i++) to[i] = start;
    NONE(NetLocation, start);
    if (hasPlace) {
      PART(NetLocation, start, stop); BETWEEN(NetLocation, hasScheme ? 3 : 2, 0);
      CFIndex host = start;
      for (CFIndex i = start; i < stop; i++) if (s[i] == '@') host = i + 1;
      if (host > start) {
        CFIndex colon = start + (CFIndex)strcspn(s + start, ":@");
        PART(UserInfo, start, host - 1); BETWEEN(UserInfo, hasScheme ? 3 : 2, 1);
        PART(User, start, colon); BETWEEN(User, hasScheme ? 3 : 2, 1);
        if (s[colon] == ':') PART(Password, colon + 1, host - 1), BETWEEN(Password, 1, 1); else NONE(Password, colon);
      }
      CFIndex port = stop;
      while (port > host && isdigit(s[port - 1])) port--;
      BOOL hasPort = port > host && s[port - 1] == ':';
      CFIndex last = hasPort ? port - 1 : stop;
      PART(Host, host, last); BETWEEN(Host, host > start ? 1 : hasScheme ? 3 : 2, hasPort);
      if (hasPort) PART(Port, port, stop), BETWEEN(Port, 1, 0); else NONE(Port, stop);
    }
    CFIndex path = stop, rest = path + (CFIndex)strcspn(s + path, "?#"), mark = s[rest] == '?' ? rest + (CFIndex)strcspn(s + rest, "#") : rest;
    if (rest > path) PART(Path, path, rest); else NONE(Path, path);
    if (rest < end) PART(ResourceSpecifier, rest, end); else NONE(ResourceSpecifier, end);
    NONE(ParameterString, rest);
    if (s[rest] == '?') PART(Query, rest + 1, mark), BETWEEN(Query, 1, s[mark] == '#'), after[kCFURLComponentPath] = 1; else NONE(Query, rest);
    if (s[mark] == '#') { PART(Fragment, mark + 1, end); BETWEEN(Fragment, 1, 0); if (mark == rest) after[kCFURLComponentPath] = 1; } else NONE(Fragment, end);
  }
#undef PART
#undef NONE
#undef BETWEEN
  CFIndex i = component >= kCFURLComponentScheme && component <= kCFURLComponentFragment ? component : 0;
  BOOL there = from[i] >= 0;
  if (outside) *outside = there ? CFRangeMake(from[i] - before[i], to[i] - from[i] + before[i] + after[i]) : CFRangeMake(to[i], 0);
  return there ? CFRangeMake(from[i], to[i] - from[i]) : CFRangeMake(kCFNotFound, 0);
}
CFURLRef CFURLCreateWithFileSystemPath(CFAllocatorRef a, CFStringRef path, CFURLPathStyle style, Boolean dir) {
  return path ? KEEP([NSURL fileURLWithPath:S(path) isDirectory:dir]) : NULL;
}
CFURLRef CFURLCreateFromFileSystemRepresentation(CFAllocatorRef a, const UInt8 *buffer, CFIndex n, Boolean dir) {
  NSString *path = [[NSString alloc] initWithBytes:buffer length:n encoding:NSUTF8StringEncoding];
  return path ? KEEP([NSURL fileURLWithPath:path isDirectory:dir]) : NULL;
}
Boolean CFURLGetFileSystemRepresentation(CFURLRef url, Boolean resolve, UInt8 *buffer, CFIndex max) {
  const char *p = (resolve ? U(url).path : U(url).relativePath).UTF8String;
  if (!p || (CFIndex)strlen(p) >= max) return false;
  strcpy((char *)buffer, p);
  return true;
}
CFURLRef CFURLCopyAbsoluteURL(CFURLRef url) { return KEEP(U(url).absoluteURL); }
CFStringRef CFURLGetString(CFURLRef url) { return (__bridge CFStringRef)U(url).relativeString; }  // the url's own string
CFStringRef CFURLCopyScheme(CFURLRef url) { return KEEP(U(url).scheme); }
CFStringRef CFURLCopyHostName(CFURLRef url) { return KEEP(U(url).host); }
CFStringRef CFURLCopyPath(CFURLRef url) {  // still percent-encoded
  NSURLComponents *c = [NSURLComponents componentsWithURL:U(url) resolvingAgainstBaseURL:NO];
  return KEEP(c.percentEncodedPath);
}
static NSURLComponents *parts(CFURLRef url) { return [NSURLComponents componentsWithURL:U(url) resolvingAgainstBaseURL:NO]; }
CFStringRef CFURLCopyNetLocation(CFURLRef url) {  // user:password@host:port
  NSURLComponents *c = parts(url);
  if (!c.percentEncodedHost) return NULL;
  NSString *user = !c.percentEncodedUser ? @"" : c.percentEncodedPassword ? [NSString stringWithFormat:@"%@:%@@", c.percentEncodedUser, c.percentEncodedPassword]
                                                                          : [c.percentEncodedUser stringByAppendingString:@"@"];
  return KEEP(([NSString stringWithFormat:@"%@%@%@", user, c.percentEncodedHost, c.port ? [NSString stringWithFormat:@":%@", c.port] : @""]));
}
CFStringRef CFURLCopyResourceSpecifier(CFURLRef url) {  // what comes after the path
  NSURLComponents *c = parts(url);
  NSString *s = [NSString stringWithFormat:@"%@%@%@%@", c.percentEncodedQuery ? @"?" : @"", c.percentEncodedQuery ?: @"", c.percentEncodedFragment ? @"#" : @"", c.percentEncodedFragment ?: @""];
  return s.length ? KEEP(s) : NULL;
}
CFStringRef CFURLCopyUserName(CFURLRef url) { return KEEP(U(url).user); }
CFStringRef CFURLCopyPassword(CFURLRef url) { return KEEP(U(url).password); }
static CFStringRef unescaped(NSString *s, CFStringRef leave) {  // leave NULL: as it is
  return !s ? NULL : leave ? CFURLCreateStringByReplacingPercentEscapes(NULL, (__bridge CFStringRef)s, leave) : KEEP(s);
}
CFStringRef CFURLCopyQueryString(CFURLRef url, CFStringRef leave) { return unescaped(parts(url).percentEncodedQuery, leave); }
CFStringRef CFURLCopyFragment(CFURLRef url, CFStringRef leave) { return unescaped(parts(url).percentEncodedFragment, leave); }
CFURLRef CFURLGetBaseURL(CFURLRef url) { return (__bridge CFURLRef)U(url).baseURL; }
SInt32 CFURLGetPortNumber(CFURLRef url) { return U(url).port ? U(url).port.intValue : -1; }
Boolean CFURLCanBeDecomposed(CFURLRef url) { return !U(url).scheme || [U(url).resourceSpecifier hasPrefix:@"/"]; }
Boolean CFURLHasDirectoryPath(CFURLRef url) { return U(url).hasDirectoryPath; }
CFStringRef CFURLCopyFileSystemPath(CFURLRef url, CFURLPathStyle style) { return KEEP(U(url).relativePath); }
CFStringRef CFURLCopyLastPathComponent(CFURLRef url) { return KEEP(U(url).lastPathComponent); }
CFStringRef CFURLCopyPathExtension(CFURLRef url) { return U(url).pathExtension.length ? KEEP(U(url).pathExtension) : NULL; }
CFURLRef CFURLCreateCopyAppendingPathComponent(CFAllocatorRef a, CFURLRef url, CFStringRef component, Boolean dir) {
  return KEEP([U(url) URLByAppendingPathComponent:S(component) isDirectory:dir]);
}
CFStringRef CFURLCreateStringByAddingPercentEscapes(CFAllocatorRef a, CFStringRef original, CFStringRef leave, CFStringRef escape,
                                                    CFStringEncoding encoding) {
  static const char digits[] = "0123456789ABCDEF";
  if (!original) return NULL;
  NSData *d = [S(original) dataUsingEncoding:CFStringConvertEncodingToNSStringEncoding(encoding)];
  if (!d) return NULL;
  const uint8_t *p = d.bytes;
  APXBytes out = {0};
  for (NSUInteger i = 0; i < d.length; i++) {
    uint8_t c = p[i];
    BOOL keep = c > 32 && c < 127 && !strchr("\"#%<>[\\]^`{|}", c);
    if (c < 128) {
      NSString *s = [NSString stringWithFormat:@"%c", c];
      if (leave && [S(leave) containsString:s]) keep = YES;
      if (escape && [S(escape) containsString:s]) keep = NO;
    }
    if (keep) { APXBytesByte(&out, c); continue; }
    APXBytesByte(&out, '%');
    APXBytesByte(&out, digits[c >> 4]);
    APXBytesByte(&out, digits[c & 15]);
  }
  return KEEP(APXBytesNSString(&out));
}

// No characters to leave: every escape is replaced; NULL for them: none is. NULL comes back for bytes that are no text.
CFStringRef CFURLCreateStringByReplacingPercentEscapesUsingEncoding(CFAllocatorRef a, CFStringRef original,
                                                                    CFStringRef leave, CFStringEncoding encoding) {
  if (!original) return NULL;
  if (!leave) return KEEP([S(original) copy]);
  NSStringEncoding e = CFStringConvertEncodingToNSStringEncoding(encoding);
  NSData *d = [S(original) dataUsingEncoding:e];
  if (!d) return NULL;
  const uint8_t *p = d.bytes;
  NSMutableData *out = [NSMutableData dataWithCapacity:d.length];
  for (NSUInteger i = 0; i < d.length; i++) {
    uint8_t c = p[i];
    if (c == '%' && i + 2 < d.length && isxdigit(p[i + 1]) && isxdigit(p[i + 2])) {
      uint8_t was = (uint8_t)(digittoint(p[i + 1]) << 4 | digittoint(p[i + 2]));
      if (was >= 128 || [S(leave) rangeOfString:[NSString stringWithFormat:@"%c", was]].location == NSNotFound)
        c = was, i += 2;
    }
    [out appendBytes:&c length:1];
  }
  NSString *s = [[NSString alloc] initWithData:out encoding:e];
  return s ? KEEP(s) : NULL;
}
CFStringRef CFURLCreateStringByReplacingPercentEscapes(CFAllocatorRef a, CFStringRef original, CFStringRef leave) {
  return CFURLCreateStringByReplacingPercentEscapesUsingEncoding(a, original, leave, kCFStringEncodingUTF8);
}

static void giveError(CFErrorRef *out, NSError *e) { if (out) *out = e ? (CFErrorRef)CFBridgingRetain(e) : NULL; }
CFDataRef CFPropertyListCreateData(CFAllocatorRef a, CFPropertyListRef plist, CFPropertyListFormat format, CFOptionFlags options,
                                   CFErrorRef *error) {
  NSError *e = nil;
  NSData *d = [NSPropertyListSerialization dataWithPropertyList:(__bridge id)plist format:format options:options error:&e];
  giveError(error, e);
  return KEEP(d);
}
CFPropertyListRef CFPropertyListCreateWithData(CFAllocatorRef a, CFDataRef data, CFOptionFlags options, CFPropertyListFormat *format,
                                               CFErrorRef *error) {
  NSError *e = nil;
  NSPropertyListFormat f = 0;
  id v = [NSPropertyListSerialization propertyListWithData:(__bridge NSData *)data options:options format:&f error:&e];
  if (format) *format = f;
  giveError(error, e);
  return KEEP(v);
}
