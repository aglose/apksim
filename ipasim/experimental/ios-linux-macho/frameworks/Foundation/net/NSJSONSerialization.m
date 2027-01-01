#import "Net_Private.h"
#include <math.h>
#include <stdio.h>

NSString *const NSJSONSerializationErrorIndex = @"NSJSONSerializationErrorIndex";
enum { MAX_DEPTH = 512 };

// ---- Reading ----
typedef struct {
  const uint8_t *p, *end, *start;
  NSJSONReadingOptions opt;
  int depth;
  __strong NSString *error;
  const uint8_t *errorAt;
  __strong NSMutableDictionary *keys;  // the few keys of a big array of objects, once each
} Reader;

static id fail(Reader *r, NSString *what, const uint8_t *at) {
  if (r->error) return nil;
  int line = 1, column = 0;
  for (const uint8_t *c = r->start; c < at; c++) {
    if (*c == '\n') line++, column = 0;
    else if ((*c & 0xc0) != 0x80) column++;
  }
  r->error = [NSString stringWithFormat:@"%@ around line %d, column %d.", what, line, column];
  r->errorAt = at;
  return nil;
}
static BOOL json5(Reader *r) { return (r->opt & NSJSONReadingJSON5Allowed) != 0; }
static BOOL eof(Reader *r) {
  if (r->p < r->end) return NO;
  if (!r->error) {
    r->error = @"Unexpected end of file";
    r->errorAt = r->end;
  }
  return YES;
}

static BOOL skip(Reader *r) {
  for (;;) {
    while (r->p < r->end && (*r->p == ' ' || *r->p == '\t' || *r->p == '\n' || *r->p == '\r')) r->p++;
    if (!json5(r) || r->p >= r->end) return YES;
    if (*r->p == '\v' || *r->p == '\f') { r->p++; continue; }
    if (r->end - r->p >= 2 && r->p[0] == 0xc2 && r->p[1] == 0xa0) { r->p += 2; continue; }
    if (r->end - r->p >= 3 && !memcmp(r->p, "\xef\xbb\xbf", 3)) { r->p += 3; continue; }
    if (r->end - r->p >= 3 && r->p[0] == 0xe2 && r->p[1] == 0x80 && (r->p[2] == 0xa8 || r->p[2] == 0xa9)) { r->p += 3; continue; }
    if (*r->p != '/') return YES;
    const uint8_t *from = r->p;
    if (r->end - r->p < 2 || (r->p[1] != '/' && r->p[1] != '*')) return fail(r, @"Unexpected character '/'", from), NO;
    if (r->p[1] == '/') {
      while (r->p < r->end && *r->p != '\n' && *r->p != '\r') r->p++;
      continue;
    }
    const uint8_t *close = memmem(r->p + 2, r->end - r->p - 2, "*/", 2);
    if (!close) return fail(r, @"Unterminated comment", from), NO;
    r->p = close + 2;
  }
}

static int hexval(uint8_t c) { return isdigit(c) ? c - '0' : isxdigit(c) ? (c | 32) - 'a' + 10 : -1; }
static int hex4(Reader *r) {  // -1 when there are not four digits
  if (r->end - r->p < 4) return -1;
  int v = 0;
  for (int i = 0; i < 4; i++) {
    int d = hexval(r->p[i]);
    if (d < 0) return -1;
    v = v << 4 | d;
  }
  r->p += 4;
  return v;
}

static NSString *string(Reader *r) {
  const uint8_t *open = r->p, *q = r->p + 1;
  uint8_t quote = *open;
  while (q < r->end && *q != quote && *q != '\\' && *q >= 0x20) q++;
  if (q < r->end && *q == quote) {
    r->p = q + 1;
    return APXStringUTF8((const char *)open + 1, q - open - 1) ?: fail(r, @"Unable to convert data to string", open);
  }
  // Escapes: into UTF-16.
  unichar *out = malloc((r->end - open) * sizeof(unichar)), *o = out;
  NSString *why = nil, *result = nil;
  const uint8_t *at = open;
  r->p++;
  for (;;) {
    const uint8_t *from = r->p;
    while (r->p < r->end && *r->p != quote && *r->p != '\\' && (*r->p >= 0x20 || json5(r))) r->p++;
    ssize_t n = APXFromUTF8(from, r->p - from, o);
    if (n < 0) { why = @"Unable to convert data to string"; break; }
    o += n;
    at = r->p;
    if (r->p >= r->end) { why = @"Unterminated string"; at = open; break; }
    uint8_t c = *r->p++;
    if (c == quote) {
      result = [[NSString alloc] initWithCharacters:out length:o - out];
      break;
    }
    if (c < 0x20) { why = @"Unescaped control character"; break; }
    if (r->p >= r->end) { why = @"Unterminated string"; at = open; break; }
    c = *r->p++;
    if (c == 'u') {
      int u = hex4(r);
      if (u < 0) { why = @"Invalid \\u escape"; break; }
      if (u >= 0xd800 && u < 0xdc00) {
        *o++ = u;
        if (r->end - r->p < 2 || r->p[0] != '\\' || r->p[1] != 'u') { why = @"Missing low code point in surrogate pair"; break; }
        r->p += 2;
        u = hex4(r);
        if (u < 0xdc00 || u >= 0xe000) { why = @"Unexpected low code point in surrogate pair"; break; }
      } else if (u >= 0xdc00 && u < 0xe000) { why = @"Unexpected low code point in surrogate pair"; break; }
      *o++ = u;
      continue;
    }
    static const char from5[] = "\"\\/bfnrt'v", to[] = "\"\\/\b\f\n\r\t'\v";
    const char *hit = c ? strchr(from5, c) : NULL;
    if (hit && (hit - from5 < 8 || json5(r))) { *o++ = to[hit - from5]; continue; }
    if (json5(r)) {
      if (c == 'x' && r->end - r->p >= 2 && hexval(r->p[0]) >= 0 && hexval(r->p[1]) >= 0) {
        *o++ = hexval(r->p[0]) << 4 | hexval(r->p[1]);
        r->p += 2;
        continue;
      }
      if (c == '0' && !(r->p < r->end && isdigit(*r->p))) { *o++ = 0; continue; }
      if (c == '\n') continue;
      if (c == '\r') {
        if (r->p < r->end && *r->p == '\n') r->p++;
        continue;
      }
      if (c != 'x' && !isdigit(c)) {
        r->p--;
        if (c < 0x80) { *o++ = c; r->p++; }
        continue;
      }
    }
    why = @"Invalid escape sequence";
    break;
  }
  free(out);
  return result ?: fail(r, why, at);
}

static id number(Reader *r) {
  const uint8_t *from = r->p, *q = from, *end = r->end;
  BOOL negative = *q == '-', five = json5(r), whole = YES;
  if (negative || (five && *q == '+')) q++;
  if (five && end - q >= 8 && !memcmp(q, "Infinity", 8)) {
    r->p = q + 8;
    return @(negative ? -INFINITY : INFINITY);
  }
  if (five && end - q >= 3 && !memcmp(q, "NaN", 3)) {
    r->p = q + 3;
    return @(NAN);
  }
  if (five && end - q >= 3 && *q == '0' && (q[1] | 32) == 'x') {
    unsigned long long v = 0;
    const uint8_t *digits = q += 2;
    for (; q < end && hexval(*q) >= 0; q++) if (__builtin_mul_overflow(v, 16, &v) || (v += hexval(*q), NO)) return fail(r, @"Number is not representable", from);
    if (q == digits) return fail(r, @"Invalid number", from);
    r->p = q;
    return negative ? @(-(long long)v) : v > INT64_MAX ? @(v) : @((long long)v);
  }
  const uint8_t *digits = q;
  while (q < end && isdigit(*q)) q++;
  size_t n = q - digits;
  if (n > 1 && *digits == '0') return fail(r, @"Number with leading zero", from);
  size_t fraction = 0;
  if (q < end && *q == '.' && (n || five)) {
    whole = NO;
    for (q++; q < end && isdigit(*q); q++) fraction++;
    if (!fraction && !(five && n)) return fail(r, @"Number with decimal point but no additional digits", from);
  }
  if (!n && !fraction) return fail(r, @"Number with minus sign but no additional digits", from);
  if (q < end && (*q | 32) == 'e') {
    whole = NO;
    q++;
    if (q < end && (*q == '-' || *q == '+')) q++;
    const uint8_t *exponent = q;
    while (q < end && isdigit(*q)) q++;
    if (q == exponent) return fail(r, @"Number with exponent but no additional digits", from);
  }
  r->p = q;
  if (whole) {
    unsigned long long v = 0;
    BOOL fits = YES;
    for (size_t i = 0; i < n && fits; i++)
      fits = !__builtin_mul_overflow(v, 10, &v) && !__builtin_add_overflow(v, digits[i] - '0', &v);
    if (fits && negative && v <= 1ULL << 63 && v) return [NSNumber numberWithLongLong:(long long)-v];
    if (fits && !negative) return v > INT64_MAX ? [NSNumber numberWithUnsignedLongLong:v] : [NSNumber numberWithLongLong:v];
    if (!fits && n <= 38) return [NSDecimalNumber decimalNumberWithString:APXStringASCII((const char *)from, q - from)];
  }
  double d = APXDoubleOf((const char *)from, q - from);
  return isinf(d) ? fail(r, @"Number wound up as NaN", from) : [NSNumber numberWithDouble:d];
}

static id value(Reader *r);
static id array(Reader *r) {
  const uint8_t *open = r->p++;
  if (++r->depth > MAX_DEPTH) return fail(r, @"Too many nested arrays or dictionaries", open);
  NSMutableArray *a = [NSMutableArray array];
  for (BOOL first = YES;; first = NO) {
    if (!skip(r) || eof(r)) return nil;
    if (*r->p == ']' && (first || json5(r))) break;
    id v = value(r);
    if (!v || !skip(r) || eof(r)) return nil;
    [a addObject:v];
    if (*r->p == ']') break;
    if (*r->p != ',') return fail(r, @"Badly formed array", r->p);
    r->p++;
  }
  r->p++;
  r->depth--;
  return r->opt & NSJSONReadingMutableContainers ? a : [a copy];
}
static NSString *bareKey(Reader *r) {
  const uint8_t *from = r->p;
  while (r->p < r->end && (isalnum(*r->p) || *r->p == '_' || *r->p == '$' || *r->p >= 0x80)) r->p++;
  if (r->p == from || isdigit(*from)) return fail(r, @"No string key for value in object", from);
  return APXStringUTF8((const char *)from, r->p - from) ?: fail(r, @"Unable to convert data to string", from);
}
// The pairs of an object; `close` NO for a file that leaves the outer braces out.
static id object(Reader *r, BOOL close) {
  const uint8_t *open = r->p;
  if (close) r->p++;
  if (++r->depth > MAX_DEPTH) return fail(r, @"Too many nested arrays or dictionaries", open);
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (BOOL first = YES;; first = NO) {
    if (!skip(r)) return nil;
    if (!close && r->p >= r->end) break;
    if (eof(r)) return nil;
    if (close && *r->p == '}' && (first || json5(r))) break;
    NSString *key;
    if (*r->p == '"' || (*r->p == '\'' && json5(r))) key = string(r);
    else if (json5(r)) key = bareKey(r);
    else return fail(r, @"No string key for value in object", r->p);
    if (!key || !skip(r) || eof(r)) return nil;
    if (*r->p != ':') return fail(r, @"No value for key in object", r->p);
    r->p++;
    id v = value(r);
    if (!v || !skip(r)) return nil;
    NSString *known = r->keys[key];
    if (known) key = known;
    else if (r->keys.count < 512) r->keys[key] = key;
    d[key] = v;
    if (!close && r->p >= r->end) break;
    if (eof(r)) return nil;
    if (close && *r->p == '}') break;
    if (*r->p != ',') return fail(r, @"Badly formed object", r->p);
    r->p++;
  }
  if (close) r->p++;
  r->depth--;
  return r->opt & NSJSONReadingMutableContainers ? d : [d copy];
}
static BOOL word(Reader *r, const char *w) {
  size_t n = strlen(w);
  if ((size_t)(r->end - r->p) < n || memcmp(r->p, w, n)) return NO;
  r->p += n;
  return YES;
}
static id value(Reader *r) {
  if (!skip(r) || eof(r)) return nil;
  uint8_t c = *r->p;
  if (c == '{') return object(r, YES);
  if (c == '[') return array(r);
  if (c == '"' || (c == '\'' && json5(r))) {
    NSString *s = string(r);
    return s && r->opt & NSJSONReadingMutableLeaves ? [s mutableCopy] : s;
  }
  if (c == '-' || isdigit(c) || (json5(r) && (c == '+' || c == '.' || c == 'I' || c == 'N'))) return number(r);
  const uint8_t *from = r->p;
  if (word(r, "true")) return @YES;
  if (word(r, "false")) return @NO;
  if (word(r, "null")) return [NSNull null];
  return fail(r, @"Invalid value", from);
}

// UTF-16 and UTF-32 by byte order mark or by where the zeros are (RFC 4627, 3).
static NSData *utf8(NSData *data) {
  const uint8_t *p = data.bytes;
  NSUInteger n = data.length;
  NSStringEncoding e = 0;
  if (n >= 4 && !memcmp(p, "\0\0\xfe\xff", 4)) e = NSUTF32StringEncoding;
  else if (n >= 4 && !memcmp(p, "\xff\xfe\0\0", 4)) e = NSUTF32StringEncoding;
  else if (n >= 2 && ((p[0] == 0xfe && p[1] == 0xff) || (p[0] == 0xff && p[1] == 0xfe))) e = NSUTF16StringEncoding;
  else if (n >= 4 && !p[0] && !p[1] && !p[2] && p[3]) e = NSUTF32BigEndianStringEncoding;
  else if (n >= 4 && p[0] && !p[1] && !p[2] && !p[3]) e = NSUTF32LittleEndianStringEncoding;
  else if (n >= 2 && !p[0] && p[1]) e = NSUTF16BigEndianStringEncoding;
  else if (n >= 2 && p[0] && !p[1]) e = NSUTF16LittleEndianStringEncoding;
  if (!e) return data;
  return [[[NSString alloc] initWithData:data encoding:e] dataUsingEncoding:NSUTF8StringEncoding];
}

// ---- Writing ----
static void writeString(APXBytes *b, NSString *s, NSJSONWritingOptions opt, BOOL *lone) {  // lone: half a surrogate pair, which has no UTF-8
  NSUInteger length;
  unichar *u = APXCopyChars(s, &length);
  APXBytes raw = {.p = malloc(length * 3 + 1)};
  BOOL half = NO;
  raw.n = APXToUTF8(u, length, raw.p, &half);
  free(u);
  *lone = *lone || half;
  APXBytesByte(b, '"');
  for (size_t i = 0; i < raw.n; i++) {
    uint8_t c = raw.p[i];
    static const char from[] = "\"\\\b\f\n\r\t", to[] = "\"\\bfnrt";
    const char *hit = c ? strchr(from, c) : NULL;
    if (hit || (c == '/' && !(opt & NSJSONWritingWithoutEscapingSlashes))) {
      APXBytesByte(b, '\\');
      APXBytesByte(b, hit ? to[hit - from] : '/');
    } else if (c < 0x20) {
      char u[8];
      snprintf(u, sizeof u, "\\u%04x", c);
      APXBytesCStr(b, u);
    } else APXBytesByte(b, c);
  }
  APXBytesByte(b, '"');
  free(raw.p);
}
static void newline(APXBytes *b, NSJSONWritingOptions opt, int level) {
  if (!(opt & NSJSONWritingPrettyPrinted)) return;
  APXBytesByte(b, '\n');
  for (int i = 0; i < level; i++) APXBytesCStr(b, "  ");
}

// Why o cannot be written, or nil.
static NSString *problem(id o, int depth) {
  if (depth > MAX_DEPTH) return @"Too many nested arrays or dictionaries";
  if ([o isKindOfClass:[NSString class]] || o == [NSNull null]) return nil;
  if ([o isKindOfClass:[NSNumber class]]) {
    double d = [o doubleValue];
    if (isnan(d)) return @"Invalid number value (NaN) in JSON write";
    return isinf(d) ? @"Invalid number value (infinite) in JSON write" : nil;
  }
  if ([o isKindOfClass:[NSArray class]]) {
    for (id v in o) {
      NSString *p = problem(v, depth + 1);
      if (p) return p;
    }
    return nil;
  }
  if ([o isKindOfClass:[NSDictionary class]]) {
    for (id k in o) {
      if (![k isKindOfClass:[NSString class]]) return @"Invalid (non-string) key in JSON dictionary";
      NSString *p = problem([o objectForKey:k], depth + 1);
      if (p) return p;
    }
    return nil;
  }
  return [NSString stringWithFormat:@"Invalid type in JSON write (%@)", [o class]];
}

static void emit(APXBytes *b, id o, NSJSONWritingOptions opt, int level, BOOL *lone) {
  if ([o isKindOfClass:[NSString class]]) {
    writeString(b, o, opt, lone);
  } else if (o == [NSNull null]) {
    APXBytesCStr(b, "null");
  } else if (APXIsBool(o)) {
    APXBytesCStr(b, [o boolValue] ? "true" : "false");
  } else if ([o isKindOfClass:[NSNumber class]]) {
    long long i;
    unsigned long long u;
    double d;
    char s[40];
    if ([o isKindOfClass:[NSDecimalNumber class]]) {
      APXBytesString(b, [o stringValue]);
      return;
    }
    int kind = APXNumberValue(o, &i, &u, &d);
    if (kind == 'q') snprintf(s, sizeof s, "%lld", i);
    else if (kind == 'Q') snprintf(s, sizeof s, "%llu", u);
    else snprintf(s, sizeof s, "%.17g", d);  // iOS's: 0.1 is 0.10000000000000001
    APXBytesCStr(b, s);
  } else if ([o isKindOfClass:[NSArray class]]) {
    APXBytesByte(b, '[');
    BOOL first = YES;
    for (id v in o) {
      if (!first) APXBytesByte(b, ',');
      first = NO;
      newline(b, opt, level + 1);
      emit(b, v, opt, level + 1, lone);
    }
    if (first) newline(b, opt, 0);
    newline(b, opt, level);
    APXBytesByte(b, ']');
  } else {
    APXBytesByte(b, '{');
    NSArray *keys = [o allKeys];
    if (opt & NSJSONWritingSortedKeys) {
      keys = [keys sortedArrayUsingComparator:^NSComparisonResult(NSString *x, NSString *y) {
        return [x compare:y options:NSCaseInsensitiveSearch | NSNumericSearch | NSForcedOrderingSearch];
      }];
    }
    BOOL first = YES;
    for (NSString *k in keys) {
      if (!first) APXBytesByte(b, ',');
      first = NO;
      newline(b, opt, level + 1);
      writeString(b, k, opt, lone);
      APXBytesCStr(b, opt & NSJSONWritingPrettyPrinted ? " : " : ":");
      emit(b, [o objectForKey:k], opt, level + 1, lone);
    }
    if (first) newline(b, opt, 0);
    newline(b, opt, level);
    APXBytesByte(b, '}');
  }
}

@implementation NSJSONSerialization
+ (BOOL)isValidJSONObject:(id)o {
  return ([o isKindOfClass:[NSArray class]] || [o isKindOfClass:[NSDictionary class]]) && !problem(o, 1);
}

+ (NSData *)dataWithJSONObject:(id)o options:(NSJSONWritingOptions)opt error:(NSError **)error {
  if (!o) APXRaise(NSInvalidArgumentException, @"*** %@: value parameter is nil", APXMethodName(self, _cmd));
  BOOL container = [o isKindOfClass:[NSArray class]] || [o isKindOfClass:[NSDictionary class]];
  if (!container && !(opt & NSJSONWritingFragmentsAllowed))
    APXRaise(NSInvalidArgumentException, @"*** %@: Invalid top-level type in JSON write", APXMethodName(self, _cmd));
  NSString *why = problem(o, 1);
  if (why) APXRaise(NSInvalidArgumentException, @"%@", why);
  APXBytes b = {0};
  BOOL lone = NO;
  emit(&b, o, opt, 0, &lone);
  if (!lone) return APXBytesData(&b);
  free(b.p);
  if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListWriteInvalidError userInfo:@{NSDebugDescriptionErrorKey : @"Invalid string in JSON write"}];
  return nil;
}

+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)error {
  if (!data) APXRaise(NSInvalidArgumentException, @"data parameter is nil");
  data = utf8(data);
  const uint8_t *p = data.bytes;
  NSUInteger n = data.length;
  if (n >= 3 && !memcmp(p, "\xef\xbb\xbf", 3)) p += 3, n -= 3;
  Reader r = {.p = p, .end = p + n, .start = p, .opt = opt, .keys = [NSMutableDictionary dictionary]};
  id v = nil;
  if (!n) {
    r.error = @"Unable to parse empty data.";
    r.errorAt = NULL;
  } else if (skip(&r)) {
    if (opt & NSJSONReadingTopLevelDictionaryAssumed && !(r.p < r.end && *r.p == '{')) v = object(&r, NO);
    else if (r.p < r.end && *r.p != '{' && *r.p != '[' && !(opt & NSJSONReadingFragmentsAllowed)) {
      // A value that cannot be parsed is reported as such; a good one is only not allowed here.
      v = value(&r);
      if (v) {
        r.error = @"JSON text did not start with array or object and option to allow fragments not set.";
        r.errorAt = r.start;
        v = nil;
      }
    } else v = value(&r);
    if (v && skip(&r) && r.p < r.end) v = fail(&r, @"Garbage at end", r.p);
    if (r.error) v = nil;
  }
  if (!v && error) {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:r.error ?: @"Invalid value" forKey:NSDebugDescriptionErrorKey];
    if (r.errorAt) info[NSJSONSerializationErrorIndex] = @((long long)(r.errorAt - r.start));
    *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListReadCorruptError userInfo:info];
  }
  return v;
}

+ (NSInteger)writeJSONObject:(id)o toStream:(NSOutputStream *)stream options:(NSJSONWritingOptions)opt error:(NSError **)error {
  return APXWriteAll(stream, [self dataWithJSONObject:o options:opt error:error], error);
}
+ (id)JSONObjectWithStream:(NSInputStream *)stream options:(NSJSONReadingOptions)opt error:(NSError **)error {
  NSData *d = APXReadAll(stream, error);
  return d ? [self JSONObjectWithData:d options:opt error:error] : nil;
}
@end
