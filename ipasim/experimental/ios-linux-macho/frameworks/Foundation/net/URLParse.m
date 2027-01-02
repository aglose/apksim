// URL text: splitting by RFC 3986, and percent-encoding. As NSURL and NSURLComponents do for apps built with an iOS 17
// or newer SDK, what a component does not allow is encoded instead of making the string invalid.
#import "Net_Private.h"

static uint16_t table[128];
static void allow(const char *chars, int components) {
  for (; *chars; chars++) table[(int)*chars] |= components;
}
__attribute__((constructor)) static void fill(void) {
  enum { PATHS = APXURLPath | APXURLFilePath | APXURLPathNoColon, QUERIES = APXURLQuery | APXURLQueryItem | APXURLFragment };
  const int all = 1023;
  allow("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~", all);
  allow("!$'()*+,", all & ~APXURLUnreserved);
  allow("&=", all & ~APXURLUnreserved & ~APXURLQueryItem);
  allow(";", all & ~APXURLUnreserved & ~APXURLFilePath);
  allow(":", PATHS - APXURLPathNoColon + QUERIES);
  allow("@", PATHS | QUERIES);
  allow("/", PATHS | QUERIES);
  allow("?", QUERIES);
}
BOOL APXURLAllowed(unichar c, int component) { return c < 128 && (table[c] & component); }

static BOOL hex(unichar c) { return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'); }
static int hexval(unichar c) { return c <= '9' ? c - '0' : (c | 32) - 'a' + 10; }
static BOOL isEscape(const unichar *s, NSUInteger i, NSUInteger end) {
  return s[i] == '%' && i + 2 < end && hex(s[i + 1]) && hex(s[i + 2]);
}

static BOOL validChars(const unichar *s, NSRange r, int component) {
  for (NSUInteger i = r.location, end = NSMaxRange(r); i < end; i++) {
    if (isEscape(s, i, end)) i += 2;
    else if (!APXURLAllowed(s[i], component)) return NO;
  }
  return YES;
}
BOOL APXURLIsValid(NSString *str, int component) {
  NSUInteger n;
  unichar *s = APXCopyChars(str, &n);
  BOOL ok = validChars(s, NSMakeRange(0, n), component);
  free(s);
  return ok;
}

static void encodeRange(APXBytes *out, const unichar *s, NSRange r, int component, BOOL keepEscapes) {
  static const char digits[] = "0123456789ABCDEF";
  for (NSUInteger i = r.location, end = NSMaxRange(r); i < end; i++) {
    if (APXURLAllowed(s[i], component)) { APXBytesByte(out, s[i]); continue; }
    if (keepEscapes && isEscape(s, i, end)) {
      for (int k = 0; k < 3; k++) APXBytesByte(out, s[i + k]);
      i += 2;
      continue;
    }
    NSUInteger units = s[i] >= 0xd800 && s[i] < 0xdc00 && i + 1 < end ? 2 : 1;
    uint8_t bytes[6];
    size_t n = APXToUTF8(s + i, units, bytes, NULL);
    for (size_t k = 0; k < n; k++) {
      APXBytesByte(out, '%');
      APXBytesByte(out, digits[bytes[k] >> 4]);
      APXBytesByte(out, digits[bytes[k] & 15]);
    }
    i += units - 1;
  }
}
NSString *APXPercentEncode(NSString *str, int component, BOOL keepEscapes) {
  NSUInteger n;
  unichar *s = APXCopyChars(str, &n);
  APXBytes out = {0};
  encodeRange(&out, s, NSMakeRange(0, n), component, keepEscapes);
  free(s);
  return APXBytesNSString(&out);
}

NSString *APXPercentDecode(NSString *str) {
  NSUInteger n;
  unichar *s = APXCopyChars(str, &n);
  if (!memchr(s, '%', n * sizeof(unichar))) {
    free(s);
    return [str copy];
  }
  uint8_t *out = malloc(n * 3 + 1), *o = out;
  BOOL ok = YES;
  for (NSUInteger i = 0; i < n && ok;) {
    if (s[i] == '%') {
      ok = isEscape(s, i, n);
      if (ok) *o++ = hexval(s[i + 1]) << 4 | hexval(s[i + 2]);
      i += 3;
    } else {
      NSUInteger units = s[i] >= 0xd800 && s[i] < 0xdc00 && i + 1 < n ? 2 : 1;
      o += APXToUTF8(s + i, units, o, NULL);
      i += units;
    }
  }
  NSString *r = ok ? APXStringUTF8((char *)out, o - out) : nil;
  free(out);
  free(s);
  return r;
}

// ---- Host names ----
// One label of an internationalized name, by RFC 3492.
static void punycode(APXBytes *out, const uint32_t *cp, size_t n) {
  size_t basic = 0;
  APXBytesCStr(out, "xn--");
  for (size_t i = 0; i < n; i++) if (cp[i] < 128) { APXBytesByte(out, cp[i]); basic++; }
  if (basic) APXBytesByte(out, '-');
  uint32_t code = 128, delta = 0, bias = 72;
  for (size_t done = basic; done < n;) {
    uint32_t next = UINT32_MAX;
    for (size_t i = 0; i < n; i++) if (cp[i] >= code && cp[i] < next) next = cp[i];
    delta += (next - code) * (done + 1);
    code = next;
    for (size_t i = 0; i < n; i++) {
      if (cp[i] < code) delta++;
      if (cp[i] != code) continue;
      uint32_t q = delta;
      for (uint32_t k = 36;; k += 36) {
        uint32_t t = k <= bias ? 1 : k >= bias + 26 ? 26 : k - bias;
        if (q < t) break;
        uint32_t d = t + (q - t) % (36 - t);
        APXBytesByte(out, d < 26 ? 'a' + d : '0' + d - 26);
        q = (q - t) / (36 - t);
      }
      APXBytesByte(out, q < 26 ? 'a' + q : '0' + q - 26);
      delta = done == basic ? delta / 700 : delta / 2;
      delta += delta / (done + 1);
      uint32_t k = 0;
      for (; delta > 455; k += 36) delta /= 35;
      bias = k + 36 * delta / (delta + 38);
      delta = 0;
      done++;
    }
    delta++;
    code++;
  }
}

// A host with characters a URL does not allow, for a scheme whose hosts are DNS names. NO when it cannot be one.
static BOOL idna(APXBytes *out, NSString *host) {
  host = host.lowercaseString.precomposedStringWithCanonicalMapping;
  NSUInteger n;
  unichar *s = APXCopyChars(host, &n);
  uint32_t *label = malloc((n + 1) * 4);
  size_t len = 0;
  BOOL ascii = YES, ok = YES;
  for (NSUInteger i = 0; i <= n && ok; i++) {
    uint32_t c = i < n ? s[i] : '.';
    if (c == 0x3002 || c == 0xff0e || c == 0xff61) c = '.';
    if (c == '.') {
      if (ascii) for (size_t k = 0; k < len; k++) APXBytesByte(out, label[k]);
      else punycode(out, label, len);
      if (i < n) APXBytesByte(out, '.');
      len = 0;
      ascii = YES;
      continue;
    }
    if (c >= 0xd800 && c < 0xe000) {
      ok = c < 0xdc00 && i + 1 < n && s[i + 1] >= 0xdc00 && s[i + 1] < 0xe000;
      if (ok) c = 0x10000 + ((c - 0xd800) << 10) + (s[++i] - 0xdc00);
    }
    if (c < 128 && !APXURLAllowed(c, APXURLHost)) ok = NO;
    if (c >= 128) ascii = NO;
    label[len++] = c;
  }
  free(label);
  free(s);
  return ok;
}

static BOOL validHost(const unichar *s, NSRange r) {
  if (r.length && s[r.location] == '[') {
    if (r.length < 4 || s[NSMaxRange(r) - 1] != ']') return NO;
    for (NSUInteger i = r.location + 1; i < NSMaxRange(r) - 1; i++) {
      if (s[i] == '%') return i > r.location + 2;  // a zone
      if (!hex(s[i]) && s[i] != ':' && s[i] != '.' && s[i] != 'v') return NO;
    }
    return YES;
  }
  return validChars(s, r, APXURLHost);
}

// ---- Splitting ----
static NSUInteger find(const unichar *s, NSUInteger from, NSUInteger to, unichar a, unichar b, unichar c) {
  while (from < to && s[from] != a && s[from] != b && s[from] != c) from++;
  return from;
}
static BOOL split(const unichar *s, NSUInteger n, APXURLRanges *r) {
  const NSRange none = {NSNotFound, 0};
  *r = (APXURLRanges){none, none, none, none, none, none, none, none, NO};
  NSUInteger i = 0, end;
  if (n && ((s[0] | 32) >= 'a' && (s[0] | 32) <= 'z')) {
    for (i = 1; i < n && s[i] < 128 && (isalnum(s[i]) || s[i] == '+' || s[i] == '-' || s[i] == '.'); i++) {}
    if (i < n && s[i] == ':') r->scheme = NSMakeRange(0, i++);
    else i = 0;
  }
  if (i + 1 < n && s[i] == '/' && s[i + 1] == '/') {
    r->authority = YES;
    i += 2;
    end = find(s, i, n, '/', '?', '#');
    for (NSUInteger at = end; at > i; at--) {
      if (s[at - 1] != '@') continue;
      NSUInteger colon = find(s, i, at - 1, ':', ':', ':');
      r->user = NSMakeRange(i, colon - i);
      if (colon < at - 1) r->password = NSMakeRange(colon + 1, at - 1 - colon - 1);
      i = at;
      break;
    }
    NSUInteger hostEnd = end;
    if (i < end && s[i] == '[') {
      hostEnd = find(s, i, end, ']', ']', ']');
      if (hostEnd == end) return NO;
      hostEnd++;
      if (hostEnd < end && s[hostEnd] != ':') return NO;
    } else {
      for (NSUInteger k = end; k > i; k--) if (s[k - 1] == ':') { hostEnd = k - 1; break; }
    }
    r->host = NSMakeRange(i, hostEnd - i);
    if (hostEnd < end) {
      r->port = NSMakeRange(hostEnd + 1, end - hostEnd - 1);
      for (NSUInteger k = hostEnd + 1; k < end; k++) if (s[k] < '0' || s[k] > '9') return NO;
    }
    i = end;
  }
  end = find(s, i, n, '?', '#', '#');
  r->path = NSMakeRange(i, end - i);
  i = end;
  if (i < n && s[i] == '?') {
    end = find(s, i + 1, n, '#', '#', '#');
    r->query = NSMakeRange(i + 1, end - i - 1);
    i = end;
  }
  if (i < n) r->fragment = NSMakeRange(i + 1, n - i - 1);
  return YES;
}

// Schemes whose "host" is no DNS name: it is percent-encoded like any other text.
static BOOL plainHost(const unichar *s, NSRange scheme) {
  static const char *const names[] = {"tel", "telemarketing", "callto", "facetime", "facetime-prompt", "facetime-audio",
      "facetime-audio-prompt", "sms", "mailto", "file", NULL};
  if (scheme.location == NSNotFound) return YES;
  for (int i = 0; names[i]; i++) {
    if (strlen(names[i]) != scheme.length) continue;
    NSUInteger k = 0;
    while (k < scheme.length && (s[k] | 32) == names[i][k]) k++;
    if (k == scheme.length) return YES;
  }
  return NO;
}

NSString *APXURLParse(NSString *str, BOOL encode, APXURLRanges *r) {
  NSUInteger n;
  unichar *s = APXCopyChars(str, &n);
  NSString *result = nil;
  APXBytes out = {0};
  if (!split(s, n, r)) goto done;
  // Without a scheme, a colon in the first segment would read as one.
  NSRange first = r->path;
  if (r->scheme.location != NSNotFound || r->authority) first.length = 0;
  else first.length = find(s, first.location, NSMaxRange(first), '/', '/', '/') - first.location;
  NSRange rest = NSMakeRange(NSMaxRange(first), NSMaxRange(r->path) - NSMaxRange(first));
#define HAS(x) (r->x.location != NSNotFound)
  BOOL user = !HAS(user) || validChars(s, r->user, APXURLUser), password = !HAS(password) || validChars(s, r->password, APXURLPassword),
       host = !HAS(host) || validHost(s, r->host),
       path = validChars(s, first, APXURLPathNoColon) && validChars(s, rest, APXURLPath),
       query = !HAS(query) || validChars(s, r->query, APXURLQuery), fragment = !HAS(fragment) || validChars(s, r->fragment, APXURLFragment);
  if (user && password && host && path && query && fragment) {
    result = [str copy];
    goto done;
  }
  if (!encode) goto done;
  if (HAS(scheme)) {
    encodeRange(&out, s, r->scheme, APXURLUnreserved, NO);
    for (NSUInteger k = 0; k < r->scheme.length; k++) out.p[k] = s[k];  // '+' is no unreserved character
    out.n = r->scheme.length;
    APXBytesByte(&out, ':');
  }
  if (r->authority) {
    APXBytesCStr(&out, "//");
    if (HAS(user)) encodeRange(&out, s, r->user, APXURLUser, YES);
    if (HAS(password)) {
      APXBytesByte(&out, ':');
      encodeRange(&out, s, r->password, APXURLPassword, YES);
    }
    if (HAS(user)) APXBytesByte(&out, '@');
    if (host) for (NSUInteger k = r->host.location; k < NSMaxRange(r->host); k++) APXBytesByte(&out, s[k]);
    else if (s[r->host.location] == '[') goto done;
    else if (plainHost(s, r->scheme)) encodeRange(&out, s, r->host, APXURLHost, YES);
    else if (!idna(&out, [str substringWithRange:r->host])) goto done;
    if (HAS(port)) {
      APXBytesByte(&out, ':');
      for (NSUInteger k = r->port.location; k < NSMaxRange(r->port); k++) APXBytesByte(&out, s[k]);
    }
  }
  encodeRange(&out, s, first, APXURLPathNoColon, YES);
  encodeRange(&out, s, rest, APXURLPath, YES);
  if (HAS(query)) {
    APXBytesByte(&out, '?');
    encodeRange(&out, s, r->query, APXURLQuery, YES);
  }
  if (HAS(fragment)) {
    APXBytesByte(&out, '#');
    encodeRange(&out, s, r->fragment, APXURLFragment, YES);
  }
  result = APXBytesNSString(&out);
  free(s);
  s = APXCopyChars(result, &n);
  if (!split(s, n, r)) result = nil;
done:
  free(out.p);
  free(s);
  return result;
}

@implementation NSString (NSURLUtilities)
- (NSString *)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet *)allowed {
  static const char digits[] = "0123456789ABCDEF";
  BOOL keep[128];
  for (int c = 0; c < 128; c++) keep[c] = [allowed characterIsMember:c];
  NSUInteger n;
  unichar *s = APXCopyChars(self, &n);
  uint8_t *utf8 = malloc(n * 3 + 1);
  BOOL lone = NO;
  size_t len = APXToUTF8(s, n, utf8, &lone);
  free(s);
  char *out = malloc(len * 3 + 1), *o = out;
  for (size_t i = 0; i < len; i++) {
    uint8_t c = utf8[i];
    if (c < 128 && keep[c]) *o++ = c;
    else {
      *o++ = '%';
      *o++ = digits[c >> 4];
      *o++ = digits[c & 15];
    }
  }
  NSString *r = lone ? nil : APXStringASCII(out, o - out);
  free(utf8);
  free(out);
  return r;
}
- (NSString *)stringByRemovingPercentEncoding { return APXPercentDecode(self); }

- (NSString *)stringByAddingPercentEscapesUsingEncoding:(NSStringEncoding)enc {
  static const char digits[] = "0123456789ABCDEF";
  NSData *d = [self dataUsingEncoding:enc];
  if (!d) return nil;
  const uint8_t *p = d.bytes;
  APXBytes out = {0};
  for (NSUInteger i = 0; i < d.length; i++) {
    uint8_t c = p[i];
    if (c > 32 && c < 127 && !strchr("\"#%<>[\\]^`{|}", c)) { APXBytesByte(&out, c); continue; }
    APXBytesByte(&out, '%');
    APXBytesByte(&out, digits[c >> 4]);
    APXBytesByte(&out, digits[c & 15]);
  }
  return APXBytesNSString(&out);
}
- (NSString *)stringByReplacingPercentEscapesUsingEncoding:(NSStringEncoding)enc {
  NSUInteger n;
  unichar *s = APXCopyChars(self, &n);
  NSMutableData *d = [NSMutableData data];
  BOOL ok = YES;
  for (NSUInteger i = 0; i < n && ok;) {
    if (s[i] == '%') {
      ok = isEscape(s, i, n);
      if (ok) [d appendBytes:&(uint8_t){hexval(s[i + 1]) << 4 | hexval(s[i + 2])} length:1];
      i += 3;
    } else {
      NSUInteger from = i;
      while (i < n && s[i] != '%') i++;
      NSData *part = [[self substringWithRange:NSMakeRange(from, i - from)] dataUsingEncoding:enc];
      if (part) [d appendData:part];
      else ok = NO;
    }
  }
  free(s);
  return ok ? [[NSString alloc] initWithData:d encoding:enc] : nil;
}
@end
