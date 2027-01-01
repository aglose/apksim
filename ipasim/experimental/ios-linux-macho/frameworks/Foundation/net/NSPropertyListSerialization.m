// Property lists: XML and binary, both ways, and the old OpenStep text (with .strings files), read only.
#import "Net_Private.h"
#include <math.h>
#include <stdio.h>

enum { MAX_DEPTH = 512 };

// ---- Reading: common ----
typedef struct {
  const uint8_t *p, *end, *start;
  NSPropertyListReadOptions opt;
  int depth;
  __strong NSString *error;
} Reader;

static int line(Reader *r) {
  int n = 1;
  for (const uint8_t *c = r->start; c < r->p && c < r->end; c++) n += *c == '\n';
  return n;
}
static id fail(Reader *r, NSString *what) {
  if (!r->error) r->error = [NSString stringWithFormat:@"%@ at line %d", what, line(r)];
  return nil;
}
static id leaf(Reader *r, NSString *s) {
  return r->opt & 2 ? [s mutableCopy] : s;
}
static id dataLeaf(Reader *r, NSData *d) { return r->opt & 2 ? [d mutableCopy] : d; }
static BOOL mutableContainers(Reader *r) { return (r->opt & 3) != 0; }

// ---- Reading: XML ----
static BOOL at(Reader *r, const char *text) {
  size_t n = strlen(text);
  return (size_t)(r->end - r->p) >= n && !memcmp(r->p, text, n);
}
static BOOL skipPast(Reader *r, const char *text) {
  const uint8_t *q = memmem(r->p, r->end - r->p, text, strlen(text));
  r->p = q ? q + strlen(text) : r->end;
  return q != NULL;
}
static BOOL space(uint8_t c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r'; }
// White space, comments, processing instructions and the DOCTYPE. NO when one of them does not end.
static BOOL skipMisc(Reader *r) {
  for (;;) {
    while (r->p < r->end && space(*r->p)) r->p++;
    if (at(r, "<!--")) {
      r->p += 4;
      if (!skipPast(r, "-->")) return fail(r, @"Unterminated comment started"), NO;
    } else if (at(r, "<?")) {
      if (!skipPast(r, "?>")) return fail(r, @"Unterminated processing instruction"), NO;
    } else if (at(r, "<!DOCTYPE")) {
      int subset = 0;
      for (; r->p < r->end; r->p++) {
        if (*r->p == '[') subset++;
        else if (*r->p == ']') subset--;
        else if (*r->p == '>' && subset <= 0) break;
      }
      if (r->p == r->end) return fail(r, @"Encountered unexpected EOF while parsing DTD"), NO;
      r->p++;
    } else return YES;
  }
}

// Text up to the closing tag, which it consumes. NULL-initialized *out gets the UTF-8.
static BOOL text(Reader *r, const char *tag, APXBytes *out) {
  for (;;) {
    const uint8_t *q = r->p;
    while (q < r->end && *q != '<' && *q != '&') q++;
    APXBytesAdd(out, r->p, q - r->p);
    r->p = q;
    if (q == r->end) return fail(r, @"Encountered unexpected EOF"), NO;
    if (*q == '&') {
      static const struct { const char *name; char c; } named[] = {{"&lt;", '<'}, {"&gt;", '>'}, {"&amp;", '&'}, {"&quot;", '"'}, {"&apos;", '\''}};
      int k = 0;
      while (k < 5 && !at(r, named[k].name)) k++;
      if (k < 5) {
        APXBytesByte(out, named[k].c);
        r->p += strlen(named[k].name);
        continue;
      }
      if (!at(r, "&#")) return fail(r, @"Encountered unknown ampersand-escape sequence"), NO;
      r->p += 2;
      int base = r->p < r->end && *r->p == 'x' ? 16 : 10;
      if (base == 16) r->p++;
      uint32_t c = 0;
      int digits = 0;
      for (; r->p < r->end && isxdigit(*r->p) && (base == 16 || isdigit(*r->p)) && c < 0x110000; r->p++, digits++)
        c = c * base + (isdigit(*r->p) ? *r->p - '0' : (*r->p | 32) - 'a' + 10);
      if (!digits || r->p >= r->end || *r->p != ';' || c > 0x10ffff || (c >= 0xd800 && c < 0xe000) || !c)
        return fail(r, @"Encountered an invalid character reference"), NO;
      r->p++;
      unichar u[2] = {c, 0};
      if (c >= 0x10000) {
        u[0] = 0xd800 + ((c - 0x10000) >> 10);
        u[1] = 0xdc00 + ((c - 0x10000) & 0x3ff);
      }
      uint8_t utf8[6];
      APXBytesAdd(out, utf8, APXToUTF8(u, c >= 0x10000 ? 2 : 1, utf8, NULL));
      continue;
    }
    if (at(r, "<![CDATA[")) {
      r->p += 9;
      const uint8_t *e = memmem(r->p, r->end - r->p, "]]>", 3);
      if (!e) return fail(r, @"Encountered unexpected EOF in CDATA"), NO;
      APXBytesAdd(out, r->p, e - r->p);
      r->p = e + 3;
      continue;
    }
    if (at(r, "<!--")) {
      if (!skipPast(r, "-->")) return fail(r, @"Unterminated comment started"), NO;
      continue;
    }
    size_t n = strlen(tag);
    if (at(r, "</") && (size_t)(r->end - r->p) > n + 2 && !memcmp(r->p + 2, tag, n)) {
      r->p += n + 2;
      while (r->p < r->end && space(*r->p)) r->p++;
      if (r->p < r->end && *r->p == '>') {
        r->p++;
        return YES;
      }
    }
    return fail(r, [NSString stringWithFormat:@"Close tag for '%s' not found", tag]), NO;
  }
}

static NSDate *parseDate(const char *s, size_t n) {
  int v[6] = {0};
  static const char *const form = "0000-11-22T33:44:55Z";
  BOOL negative = n && *s == '-';
  if (negative) s++, n--;
  if (n != 20) return nil;
  for (int i = 0; i < 20; i++) {
    if (isdigit(form[i])) {
      if (!isdigit((unsigned char)s[i])) return nil;
      v[form[i] - '0'] = v[form[i] - '0'] * 10 + s[i] - '0';
    } else if (s[i] != form[i]) return nil;
  }
  // Days since 1970-01-01 in the proleptic Gregorian calendar.
  long y = negative ? -v[0] : v[0], m = v[1], d = v[2];
  y -= m <= 2;
  long era = (y >= 0 ? y : y - 399) / 400, yoe = y - era * 400, doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  long days = era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468;
  return [NSDate dateWithTimeIntervalSince1970:days * 86400.0 + v[3] * 3600 + v[4] * 60 + v[5]];
}

static NSData *parseBase64(const uint8_t *p, size_t n) {
  uint8_t *out = malloc(n / 4 * 3 + 4), *o = out;
  uint32_t acc = 0;
  int bits = 0;
  for (size_t i = 0; i < n; i++) {
    uint8_t c = p[i];
    int v = c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ? c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52
          : c == '+' ? 62 : c == '/' ? 63 : -1;
    if (c == '=') break;
    if (v < 0) {
      if (space(c)) continue;
      free(out);
      return nil;
    }
    acc = acc << 6 | v;
    if ((bits += 6) >= 8) *o++ = acc >> (bits -= 8);
  }
  return [[NSData alloc] initWithBytesNoCopy:out length:o - out freeWhenDone:YES];
}

static NSNumber *parseInteger(const char *s, size_t n) {
  while (n && space(*s)) s++, n--;
  while (n && space(s[n - 1])) n--;
  BOOL negative = n && *s == '-';
  if (n && (*s == '-' || *s == '+')) s++, n--;
  int base = 10;
  if (n > 2 && s[0] == '0' && (s[1] | 32) == 'x') base = 16, s += 2, n -= 2;
  if (!n) return nil;
  unsigned long long v = 0;
  for (size_t i = 0; i < n; i++) {
    int d = isdigit((unsigned char)s[i]) ? s[i] - '0' : isxdigit((unsigned char)s[i]) ? (s[i] | 32) - 'a' + 10 : 99;
    if (d >= base || __builtin_mul_overflow(v, base, &v) || __builtin_add_overflow(v, d, &v)) return nil;
  }
  if (negative) return v > (1ULL << 63) ? nil : [NSNumber numberWithLongLong:(long long)-v];
  return v > INT64_MAX ? [NSNumber numberWithUnsignedLongLong:v] : [NSNumber numberWithLongLong:v];
}

static NSNumber *parseReal(const char *s, size_t n) {
  while (n && space(*s)) s++, n--;
  while (n && space(s[n - 1])) n--;
  static const struct { const char *name; double v; } special[] = {{"nan", NAN}, {"inf", INFINITY}, {"+inf", INFINITY}, {"-inf", -INFINITY},
      {"infinity", INFINITY}, {"+infinity", INFINITY}, {"-infinity", -INFINITY}};
  for (int i = 0; i < 7; i++)
    if (n == strlen(special[i].name) && !strncasecmp(s, special[i].name, n)) return [NSNumber numberWithDouble:special[i].v];
  if (!n || n > 400) return nil;
  for (size_t i = 0; i < n; i++) if (!isdigit((unsigned char)s[i]) && !strchr("+-.eE", s[i])) return nil;
  char z[401], *end;
  memcpy(z, s, n);
  z[n] = 0;
  double v = strtod(z, &end);
  return *end || end == z ? nil : [NSNumber numberWithDouble:v];
}

static id xmlValue(Reader *r);
static id xmlContainer(Reader *r, BOOL dict) {
  NSMutableArray *array = dict ? nil : [NSMutableArray array];
  NSMutableDictionary *map = dict ? [NSMutableDictionary dictionary] : nil;
  for (;;) {
    if (!skipMisc(r)) return nil;
    if (at(r, dict ? "</dict>" : "</array>")) {
      r->p += dict ? 7 : 8;
      break;
    }
    if (r->p >= r->end) return fail(r, @"Encountered unexpected EOF");
    if (!dict) {
      id v = xmlValue(r);
      if (!v) return nil;
      [array addObject:v];
      continue;
    }
    NSString *key;
    if (at(r, "<key/>")) {
      r->p += 6;
      key = @"";
    } else {
      if (!at(r, "<key>")) return fail(r, @"Found non-key inside <dict>");
      r->p += 5;
      APXBytes b = {0};
      BOOL ok = text(r, "key", &b);
      key = APXBytesNSString(&b);
      if (!ok) return nil;
      if (!key) return fail(r, @"Unable to convert string to correct encoding");
    }
    if (!skipMisc(r)) return nil;
    if (at(r, "</dict>") || at(r, "<key>")) return fail(r, @"Value missing for key inside <dict>");
    id v = xmlValue(r);
    if (!v) return nil;
    map[key] = v;
  }
  if (dict && map.count == 1 && [map[@"CF$UID"] isKindOfClass:[NSNumber class]]) {
    long long uid = [map[@"CF$UID"] longLongValue];
    if (uid >= 0 && uid <= UINT32_MAX) return [__APXArchiverUID uid:(uint32_t)uid];
  }
  if (mutableContainers(r)) return dict ? map : array;
  return dict ? [map copy] : [array copy];
}

static id xmlValue(Reader *r) {
  if (!skipMisc(r)) return nil;
  if (r->p >= r->end) return fail(r, @"Encountered unexpected EOF");
  if (*r->p != '<') return fail(r, [NSString stringWithFormat:@"Encountered unexpected character %c", *r->p]);
  const uint8_t *name = ++r->p;
  while (r->p < r->end && *r->p != '>' && *r->p != '/' && !space(*r->p)) r->p++;
  char tag[16];
  size_t n = r->p - name;
  if (n && n < sizeof tag) memcpy(tag, name, n);
  tag[n < sizeof tag ? n : 0] = 0;
  while (r->p < r->end && *r->p != '>') r->p++;  // attributes mean nothing
  if (r->p >= r->end) return fail(r, @"Encountered unexpected EOF");
  BOOL empty = r->p[-1] == '/';
  r->p++;
  BOOL dict = !strcmp(tag, "dict"), array = !strcmp(tag, "array");
  if (dict || array) {
    if (empty) return dict ? (mutableContainers(r) ? [NSMutableDictionary dictionary] : @{}) : mutableContainers(r) ? [NSMutableArray array] : @[];
    if (++r->depth > MAX_DEPTH) return fail(r, @"Too many nested arrays or dictionaries");
    id v = xmlContainer(r, dict);
    r->depth--;
    return v;
  }
  if (!strcmp(tag, "true") || !strcmp(tag, "false")) {
    if (!empty) {
      APXBytes b = {0};
      BOOL ok = text(r, tag, &b);
      free(b.p);
      if (!ok) return nil;
    }
    return *tag == 't' ? @YES : @NO;
  }
  static const char *const texts[] = {"string", "integer", "real", "date", "data"};
  int kind = 0;
  while (kind < 5 && strcmp(tag, texts[kind])) kind++;
  if (kind == 5) return fail(r, [NSString stringWithFormat:@"Encountered unknown tag %@", APXStringUTF8((const char *)name, n) ?: @"?"]);
  APXBytes b = {0};
  if (!empty && !text(r, tag, &b)) {
    free(b.p);
    return nil;
  }
  if (!b.p) APXBytesAdd(&b, "", 1), b.n = 0;
  if (kind == 0) {
    NSString *s = APXBytesNSString(&b);
    return s ? leaf(r, s) : fail(r, @"Unable to convert string to correct encoding");
  }
  id v = kind == 1 ? parseInteger((char *)b.p, b.n) : kind == 2 ? parseReal((char *)b.p, b.n)
       : kind == 3 ? parseDate((char *)b.p, b.n) : dataLeaf(r, parseBase64(b.p, b.n));
  free(b.p);
  return v ?: fail(r, [NSString stringWithFormat:@"Could not interpret <%s>", tag]);
}

static id readXML(Reader *r) {
  if (!skipMisc(r)) return nil;
  BOOL wrapped = at(r, "<plist") && r->p + 6 < r->end && (space(r->p[6]) || r->p[6] == '>' || r->p[6] == '/');
  if (!wrapped) return xmlValue(r);
  if (!skipPast(r, ">")) return fail(r, @"Encountered unexpected EOF");
  if (r->p[-2] == '/' || (skipMisc(r) && at(r, "</plist>"))) return fail(r, @"Encountered empty plist tag");
  id v = r->error ? nil : xmlValue(r);
  if (!v || !skipMisc(r)) return nil;
  return at(r, "</plist") ? v : fail(r, @"Encountered unexpected element (plist can only include one object)");
}

// ---- Reading: OpenStep text ----
static BOOL skipOld(Reader *r) {
  for (;;) {
    while (r->p < r->end && (space(*r->p) || *r->p == '\f' || *r->p == '\v')) r->p++;
    if (at(r, "//")) while (r->p < r->end && *r->p != '\n' && *r->p != '\r') r->p++;
    else if (at(r, "/*")) {
      r->p += 2;
      if (!skipPast(r, "*/")) return fail(r, @"Unterminated comment"), NO;
    } else return YES;
  }
}
static BOOL bare(uint8_t c) { return isalnum(c) || (c && strchr("_$/:.-", c)); }

static NSString *oldString(Reader *r) {
  if (r->p >= r->end) return fail(r, @"Unexpected EOF");
  uint8_t q = *r->p;
  if (q != '"' && q != '\'') {
    const uint8_t *from = r->p;
    while (r->p < r->end && bare(*r->p)) r->p++;
    if (r->p == from) return fail(r, [NSString stringWithFormat:@"Unexpected character %c", q < 128 ? q : '?']);
    return APXStringASCII((const char *)from, r->p - from);
  }
  APXBytes b = {0};
  NSMutableString *s = [NSMutableString string];
  BOOL ok = YES;
  for (r->p++;;) {
    if (r->p >= r->end) { ok = NO; break; }
    uint8_t c = *r->p++;
    if (c == q) break;
    if (c != '\\') { APXBytesByte(&b, c); continue; }
    if (r->p >= r->end) { ok = NO; break; }
    c = *r->p++;
    static const char from[] = "abfnrtv", to[] = "\a\b\f\n\r\t\v";
    const char *hit = c ? strchr(from, c) : NULL;
    unichar u = 0;
    int digits = 0;
    if (hit) { APXBytesByte(&b, to[hit - from]); continue; }
    if (c == 'U' || c == 'u') {
      for (; digits < 4 && r->p < r->end && isxdigit(*r->p); digits++, r->p++)
        u = u * 16 + (isdigit(*r->p) ? *r->p - '0' : (*r->p | 32) - 'a' + 10);
    } else if (c >= '0' && c <= '7') {
      for (r->p--; digits < 3 && r->p < r->end && *r->p >= '0' && *r->p <= '7'; digits++, r->p++) u = u * 8 + *r->p - '0';
    }
    if (!digits) { APXBytesByte(&b, c); continue; }
    // Code units, not code points: two escapes may form a pair.
    NSString *part = APXBytesNSString(&b);
    if (!part) return fail(r, @"Invalid string");
    [s appendString:part];
    [s appendString:[NSString stringWithCharacters:&u length:1]];
  }
  NSString *part = APXBytesNSString(&b);
  if (!ok) return fail(r, @"Unterminated quoted string starting");
  if (!part) return fail(r, @"Unable to convert string to correct encoding");
  [s appendString:part];
  return [s copy];
}

static id oldValue(Reader *r);
// "key = value;" pairs up to `close`, or to the end of the text for a .strings file (close 0).
static id oldPairs(Reader *r, uint8_t close, NSString *firstKey) {
  NSMutableDictionary *map = [NSMutableDictionary dictionary];
  for (;;) {
    if (!skipOld(r)) return nil;
    if (!firstKey) {
      if (r->p >= r->end) {
        if (close) return fail(r, @"Unexpected EOF");
        break;
      }
      if (close && *r->p == close) {
        r->p++;
        break;
      }
    }
    NSString *key = firstKey ?: oldString(r);
    firstKey = nil;
    if (!key || !skipOld(r)) return nil;
    id value = key;
    if (r->p < r->end && *r->p == '=') {
      r->p++;
      if (!(value = oldValue(r)) || !skipOld(r)) return nil;
    }
    if (r->p >= r->end || *r->p != ';') return fail(r, @"Missing ';' on line");
    r->p++;
    if (!map[key]) map[key] = value;  // the first one stays
  }
  return mutableContainers(r) ? map : [map copy];
}
static id oldContainer(Reader *r) {
  uint8_t c = *r->p++;
  if (c == '{') return oldPairs(r, '}', nil);
  if (c == '(') {
    NSMutableArray *a = [NSMutableArray array];
    for (;;) {
      if (!skipOld(r)) return nil;
      if (r->p < r->end && *r->p == ')') break;
      id v = oldValue(r);
      if (!v || !skipOld(r)) return nil;
      [a addObject:v];
      if (r->p < r->end && *r->p == ',') r->p++;
      else if (r->p >= r->end || *r->p != ')') return fail(r, @"Expected terminating ')' for array");
    }
    r->p++;
    return mutableContainers(r) ? a : [a copy];
  }
  NSMutableData *d = [NSMutableData data];
  int high = -1;
  for (; r->p < r->end && *r->p != '>'; r->p++) {
    if (space(*r->p)) continue;
    if (!isxdigit(*r->p)) return fail(r, @"Malformed data byte group");
    int v = isdigit(*r->p) ? *r->p - '0' : (*r->p | 32) - 'a' + 10;
    if (high < 0) high = v;
    else {
      [d appendBytes:&(uint8_t){high << 4 | v} length:1];
      high = -1;
    }
  }
  if (r->p >= r->end || high >= 0) return fail(r, @"Malformed data byte group");
  r->p++;
  return r->opt & 2 ? d : [d copy];
}
static id oldValue(Reader *r) {
  if (!skipOld(r)) return nil;
  if (r->p >= r->end) return fail(r, @"Unexpected EOF");
  if (*r->p == '{' || *r->p == '(' || *r->p == '<') {
    if (++r->depth > MAX_DEPTH) return fail(r, @"Too many nested arrays or dictionaries");
    id v = oldContainer(r);
    r->depth--;
    return v;
  }
  return leaf(r, oldString(r));
}
static id readOld(Reader *r) {
  if (!skipOld(r)) return nil;
  if (r->p >= r->end) return mutableContainers(r) ? [NSMutableDictionary dictionary] : @{};  // an empty .strings file
  BOOL string = *r->p != '{' && *r->p != '(' && *r->p != '<';
  id v = oldValue(r);
  if (!v || !skipOld(r)) return nil;
  if (r->p >= r->end) return v;
  if (string && (*r->p == '=' || *r->p == ';')) return oldPairs(r, 0, v);
  return fail(r, @"Junk after plist");
}

// ---- Reading: binary ----
typedef struct {
  const uint8_t *p;
  uint64_t size, count, table;
  int offsetSize, refSize;
  NSPropertyListReadOptions opt;
  __strong NSMutableDictionary *done;  // object number -> object, unless each use needs its own (mutable) one
  uint8_t *open;                       // containers being read, to find cycles
  uint64_t made;
  int depth;
  __strong NSString *error;
} Binary;

static uint64_t bigEndian(const uint8_t *p, int n) {
  uint64_t v = 0;
  while (n--) v = v << 8 | *p++;
  return v;
}
static id bad(Binary *b, NSString *why) {
  if (!b->error) b->error = why;
  return nil;
}
// The count of a marker, and where the content starts. NO when it is not inside the data.
static BOOL length(Binary *b, uint64_t at, uint64_t *n, uint64_t *from) {
  *n = b->p[at] & 15;
  *from = at + 1;
  if (*n < 15) return YES;
  if (*from >= b->table || b->p[*from] >> 4 != 1 || (b->p[*from] & 15) > 3) return NO;
  int size = 1 << (b->p[*from] & 15);
  if (*from + 1 + size > b->table) return NO;
  *n = bigEndian(b->p + *from + 1, size);
  *from += 1 + size;
  return YES;
}

static id binaryObject(Binary *b, uint64_t ref) {
  if (ref >= b->count) return bad(b, @"Object reference out of range");
  NSNumber *key = @(ref);
  id seen = b->done[key];
  if (seen) return seen;
  // A small file can name the same mutable container exponentially often.
  if (++b->made > b->count + 4000000) return bad(b, @"Too many objects");
  uint64_t at = bigEndian(b->p + b->table + ref * b->offsetSize, b->offsetSize), n, from;
  if (at < 8 || at >= b->table) return bad(b, @"Object offset out of range");
  uint8_t kind = b->p[at] >> 4, low = b->p[at] & 15;
  uint64_t left = b->table - at - 1;
  id v = nil;
  BOOL shared = YES;
  switch (kind) {
    case 0:
      v = low == 8 ? @NO : low == 9 ? @YES : low == 0 ? [NSNull null] : nil;
      break;
    case 1:
      n = 1ULL << low;
      if (low > 4 || n > left) break;
      if (n == 16) {
        uint64_t hi = bigEndian(b->p + at + 1, 8), lo = bigEndian(b->p + at + 9, 8);
        if (hi == 0) v = lo > INT64_MAX ? [NSNumber numberWithUnsignedLongLong:lo] : [NSNumber numberWithLongLong:lo];
        else if (hi == UINT64_MAX) v = [NSNumber numberWithLongLong:lo];
      } else v = [NSNumber numberWithLongLong:(long long)bigEndian(b->p + at + 1, (int)n)];  // only 8 bytes are signed
      break;
    case 2: case 3: {
      if ((kind == 3 && low != 3) || (low != 2 && low != 3) || (1ULL << low) > left) break;
      uint64_t bits = bigEndian(b->p + at + 1, 1 << low);
      if (low == 2) {
        float f;
        memcpy(&f, &(uint32_t){(uint32_t)bits}, 4);
        v = [NSNumber numberWithFloat:f];
      } else {
        double d;
        memcpy(&d, &bits, 8);
        v = kind == 3 ? [NSDate dateWithTimeIntervalSinceReferenceDate:d] : [NSNumber numberWithDouble:d];
      }
      break;
    }
    case 4: case 5: case 6:
      if (!length(b, at, &n, &from) || n > b->table - from || (kind == 6 && n * 2 > b->table - from)) break;
      if (kind == 4) {
        v = [NSData dataWithBytes:b->p + from length:n];
        if (b->opt & 2) v = [v mutableCopy];
      } else {
        if (kind == 5) v = [[NSString alloc] initWithBytes:b->p + from length:n encoding:NSASCIIStringEncoding];
        else {
          unichar *u = malloc(n * 2 + 1);
          for (uint64_t i = 0; i < n; i++) u[i] = b->p[from + i * 2] << 8 | b->p[from + i * 2 + 1];
          v = [[NSString alloc] initWithCharacters:u length:n];
          free(u);
        }
        if (b->opt & 2) v = [v mutableCopy];
      }
      if (b->opt & 2) shared = NO;
      break;
    case 8:
      n = low + 1;
      if (n <= left && n <= 8) v = [__APXArchiverUID uid:(uint32_t)bigEndian(b->p + at + 1, (int)n)];
      break;
    case 10: case 11: case 12: case 13: {
      if (!length(b, at, &n, &from) || n > b->table || n * b->refSize * (kind == 13 ? 2 : 1) > b->table - from) break;
      if (b->open[ref / 8] & 1 << ref % 8) return bad(b, @"A container contains itself");
      if (++b->depth > MAX_DEPTH) return bad(b, @"Too many nested arrays or dictionaries");
      b->open[ref / 8] |= 1 << ref % 8;
      BOOL mutable = (b->opt & 3) != 0;
#define REF(i) bigEndian(b->p + from + (i) * b->refSize, b->refSize)
      if (kind == 13) {
        NSMutableDictionary *d = [NSMutableDictionary dictionaryWithCapacity:n];
        for (uint64_t i = 0; i < n; i++) {
          id k = binaryObject(b, REF(i)), o = k ? binaryObject(b, REF(n + i)) : nil;
          if (!o) return nil;
          if (![k conformsToProtocol:@protocol(NSCopying)]) return bad(b, @"Invalid key");
          d[k] = o;
        }
        v = mutable ? d : [d copy];
      } else {
        NSMutableArray *a = [NSMutableArray arrayWithCapacity:n];
        for (uint64_t i = 0; i < n; i++) {
          id o = binaryObject(b, REF(i));
          if (!o) return nil;
          [a addObject:o];
        }
        v = kind == 10 ? (mutable ? a : [a copy]) : kind == 11 ? [NSOrderedSet orderedSetWithArray:a] : [NSSet setWithArray:a];
      }
      b->open[ref / 8] &= ~(1 << ref % 8);
      b->depth--;
      if (mutable) shared = NO;
      break;
    }
  }
  if (!v) return bad(b, [NSString stringWithFormat:@"Invalid object (marker 0x%02x)", b->p[at]]);
  if (shared) b->done[key] = v;
  return v;
}

static id readBinary(NSData *data, NSPropertyListReadOptions opt, NSString **error) {
  const uint8_t *p = data.bytes;
  uint64_t size = data.length;
  *error = @"Unexpected EOF in a binary property list";
  if (size < 8 + 1 + 1 + 32) return nil;
  const uint8_t *t = p + size - 32;
  Binary b = {.p = p, .size = size, .opt = opt, .offsetSize = t[6], .refSize = t[7], .count = bigEndian(t + 8, 8)};
  uint64_t top = bigEndian(t + 16, 8);
  b.table = bigEndian(t + 24, 8);
  *error = @"Invalid trailer in a binary property list";
  if (!b.count || top >= b.count || b.table < 9 || b.table > size - 32 || b.offsetSize < 1 || b.offsetSize > 8 || b.refSize < 1 ||
      b.refSize > 8 || b.count > (size - 32 - b.table) / b.offsetSize) return nil;
  b.done = [NSMutableDictionary dictionary];
  b.open = calloc(b.count / 8 + 1, 1);
  id v = binaryObject(&b, top);
  free(b.open);
  *error = b.error;
  return v;
}

// ---- Writing ----
static NSString *typeProblem(id o, int depth) {
  if (!o) return @"the root object must not be nil";
  if (depth > MAX_DEPTH) return @"property lists cannot be nested this deeply";
  if ([o isKindOfClass:[NSString class]] || [o isKindOfClass:[NSNumber class]] || [o isKindOfClass:[NSData class]] ||
      [o isKindOfClass:[NSDate class]] || [o isKindOfClass:[__APXArchiverUID class]]) return nil;
  if ([o isKindOfClass:[NSArray class]]) {
    for (id v in o) {
      NSString *p = typeProblem(v, depth + 1);
      if (p) return p;
    }
    return nil;
  }
  if ([o isKindOfClass:[NSDictionary class]]) {
    for (id k in o) {
      if (![k isKindOfClass:[NSString class]])
        return [NSString stringWithFormat:@"property list dictionaries may only have keys which are CFStrings, not '%@'", [k class]];
      NSString *p = typeProblem([o objectForKey:k], depth + 1);
      if (p) return p;
    }
    return nil;
  }
  return [NSString stringWithFormat:@"property lists cannot contain objects of type '%@'",
                                    o == [NSNull null] ? @"CFNull" : NSStringFromClass([o class])];
}

static void escape(APXBytes *b, NSString *s) {
  APXBytes raw = {0};
  APXBytesString(&raw, s);
  for (size_t i = 0; i < raw.n; i++) {
    uint8_t c = raw.p[i];
    if (c == '<') APXBytesCStr(b, "&lt;");
    else if (c == '>') APXBytesCStr(b, "&gt;");
    else if (c == '&') APXBytesCStr(b, "&amp;");
    else APXBytesByte(b, c);
  }
  free(raw.p);
}
static void indent(APXBytes *b, int n) { while (n-- > 0) APXBytesByte(b, '\t'); }
static NSArray *sortedKeys(NSDictionary *d) {
  return [d.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *x, NSString *y) { return [x compare:y options:NSLiteralSearch]; }];
}
static void writeDate(APXBytes *b, NSDate *date) {
  long long t = floor(date.timeIntervalSince1970), days = t / 86400, sec = t % 86400;
  if (sec < 0) sec += 86400, days--;
  days += 719468;
  long long era = (days >= 0 ? days : days - 146096) / 146097, doe = days - era * 146097;
  long long yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365, doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153;
  long long m = mp < 10 ? mp + 3 : mp - 9, y = yoe + era * 400 + (m <= 2);
  char s[64];
  snprintf(s, sizeof s, "%04lld-%02lld-%02lldT%02lld:%02lld:%02lldZ", y, m, doy - (153 * mp + 2) / 5 + 1, sec / 3600, sec / 60 % 60, sec % 60);
  APXBytesCStr(b, s);
}
static void writeXML(APXBytes *b, id o, int level) {
  indent(b, level);
  if ([o isKindOfClass:[NSString class]]) {
    APXBytesCStr(b, "<string>");
    escape(b, o);
    APXBytesCStr(b, "</string>\n");
  } else if (APXIsBool(o)) {
    APXBytesCStr(b, [o boolValue] ? "<true/>\n" : "<false/>\n");
  } else if ([o isKindOfClass:[NSNumber class]]) {
    long long i;
    unsigned long long u;
    double d;
    char s[64], num[40];
    int kind = APXNumberValue(o, &i, &u, &d);
    if (kind == 'q') snprintf(s, sizeof s, "<integer>%lld</integer>\n", i);
    else if (kind == 'Q') snprintf(s, sizeof s, "<integer>%llu</integer>\n", u);
    else if (isnan(d)) strcpy(s, "<real>nan</real>\n");
    else if (isinf(d)) strcpy(s, d > 0 ? "<real>+infinity</real>\n" : "<real>-infinity</real>\n");
    else {
      APXFormatDouble(num, d);
      snprintf(s, sizeof s, "<real>%s</real>\n", num);
    }
    APXBytesCStr(b, s);
  } else if ([o isKindOfClass:[NSDate class]]) {
    APXBytesCStr(b, "<date>");
    writeDate(b, o);
    APXBytesCStr(b, "</date>\n");
  } else if ([o isKindOfClass:[NSData class]]) {
    static const char digits[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    int shown = MIN(level, 8), width = (76 - shown * 8) / 4;  // groups of four per line
    const uint8_t *p = [o bytes];
    NSUInteger n = [o length];
    APXBytesCStr(b, "<data>\n");
    for (NSUInteger i = 0, col = 0; i < n; i += 3) {
      if (!col) indent(b, shown);
      uint32_t v = p[i] << 16 | (i + 1 < n ? p[i + 1] << 8 : 0) | (i + 2 < n ? p[i + 2] : 0);
      APXBytesByte(b, digits[v >> 18]);
      APXBytesByte(b, digits[v >> 12 & 63]);
      APXBytesByte(b, i + 1 < n ? digits[v >> 6 & 63] : '=');
      APXBytesByte(b, i + 2 < n ? digits[v & 63] : '=');
      if (++col == (NSUInteger)width || i + 3 >= n) {
        APXBytesByte(b, '\n');
        col = 0;
      }
    }
    indent(b, level);
    APXBytesCStr(b, "</data>\n");
  } else if ([o isKindOfClass:[NSArray class]]) {
    if (![o count]) { APXBytesCStr(b, "<array/>\n"); return; }
    APXBytesCStr(b, "<array>\n");
    for (id v in o) writeXML(b, v, level + 1);
    indent(b, level);
    APXBytesCStr(b, "</array>\n");
  } else if ([o isKindOfClass:[__APXArchiverUID class]]) {
    char s[32];
    APXBytesCStr(b, "<dict>\n");
    indent(b, level + 1);
    APXBytesCStr(b, "<key>CF$UID</key>\n");
    indent(b, level + 1);
    snprintf(s, sizeof s, "<integer>%u</integer>\n", ((__APXArchiverUID *)o)->_value);
    APXBytesCStr(b, s);
    indent(b, level);
    APXBytesCStr(b, "</dict>\n");
  } else {
    if (![o count]) { APXBytesCStr(b, "<dict/>\n"); return; }
    APXBytesCStr(b, "<dict>\n");
    for (NSString *k in sortedKeys(o)) {
      indent(b, level + 1);
      APXBytesCStr(b, "<key>");
      escape(b, k);
      APXBytesCStr(b, "</key>\n");
      writeXML(b, [o objectForKey:k], level + 1);
    }
    indent(b, level);
    APXBytesCStr(b, "</dict>\n");
  }
}

// Numbers the objects depth first: a dictionary's keys, then its values. Equal scalars are written once.
@interface __APXPlistFlattener : NSObject {
 @public
  NSMutableArray *_objects;
  NSMutableArray *_refs;  // per object: its members' numbers, or NSNull
  NSMutableDictionary *_strings, *_numbers, *_datas, *_dates, *_uids;
}
@end
@implementation __APXPlistFlattener
- (instancetype)init {
  if ((self = [super init])) {
    _objects = [NSMutableArray array];
    _refs = [NSMutableArray array];
    _strings = [NSMutableDictionary dictionary];
    _numbers = [NSMutableDictionary dictionary];
    _datas = [NSMutableDictionary dictionary];
    _dates = [NSMutableDictionary dictionary];
    _uids = [NSMutableDictionary dictionary];
  }
  return self;
}
- (uint32_t)add:(id)o {
  NSMutableDictionary *unique = nil;
  id key = o;
  if ([o isKindOfClass:[NSString class]]) unique = _strings;
  else if ([o isKindOfClass:[NSNumber class]]) {
    // 1, 1.0 and YES are equal numbers but different property lists.
    unique = _numbers;
    long long i = 0;
    unsigned long long u = 0;
    double d = 0;
    int kind = APXIsBool(o) ? 'B' : APXNumberValue(o, &i, &u, &d);
    uint64_t bits = kind == 'B' ? [o boolValue] : kind == 'q' ? (uint64_t)i : u;
    if (kind == 'd') memcpy(&bits, &d, 8);
    key = [NSString stringWithFormat:@"%c%llx", kind, (unsigned long long)bits];
  } else if ([o isKindOfClass:[NSData class]]) unique = _datas;
  else if ([o isKindOfClass:[NSDate class]]) unique = _dates;
  else if ([o isKindOfClass:[__APXArchiverUID class]]) {
    unique = _uids;
    key = @(((__APXArchiverUID *)o)->_value);
  }
  NSNumber *known = unique[key];
  if (known) return known.unsignedIntValue;
  uint32_t ref = (uint32_t)_objects.count;
  if (unique) unique[key] = @(ref);
  [_objects addObject:o];
  [_refs addObject:[NSNull null]];
  if (!unique) {
    BOOL dict = [o isKindOfClass:[NSDictionary class]];
    NSMutableData *refs = [NSMutableData dataWithCapacity:[o count] * 4 * (dict ? 2 : 1)];
    if (dict) {
      NSArray *keys = [o allKeys];
      for (id k in keys) [refs appendBytes:&(uint32_t){[self add:k]} length:4];
      for (id k in keys) [refs appendBytes:&(uint32_t){[self add:[o objectForKey:k]]} length:4];
    } else {
      for (id v in o) [refs appendBytes:&(uint32_t){[self add:v]} length:4];
    }
    _refs[ref] = refs;
  }
  return ref;
}
@end

static void putInt(APXBytes *b, uint64_t v, int size) {
  while (size--) APXBytesByte(b, size > 7 ? 0 : v >> (8 * size));
}
static void putMarker(APXBytes *b, uint8_t kind, uint64_t n) {
  if (n < 15) { APXBytesByte(b, kind << 4 | n); return; }
  int log = n < 256 ? 0 : n < 65536 ? 1 : n >> 32 ? 3 : 2;
  APXBytesByte(b, kind << 4 | 15);
  APXBytesByte(b, 0x10 | log);
  putInt(b, n, 1 << log);
}
static int sizeFor(uint64_t v) { return v < 256 ? 1 : v < 65536 ? 2 : v >> 32 ? 8 : 4; }

static NSData *writeBinary(id root) {
  __APXPlistFlattener *f = [__APXPlistFlattener new];
  [f add:root];
  NSUInteger count = f->_objects.count;
  int refSize = sizeFor(count);
  uint64_t *offsets = malloc(count * 8);
  APXBytes b = {0};
  APXBytesCStr(&b, "bplist00");
  for (NSUInteger i = 0; i < count; i++) {
    offsets[i] = b.n;
    id o = f->_objects[i];
    if ([o isKindOfClass:[NSString class]]) {
      NSUInteger n, k = 0;
      unichar *u = APXCopyChars(o, &n);
      while (k < n && u[k] < 128) k++;
      putMarker(&b, k == n ? 5 : 6, n);
      if (k == n) for (k = 0; k < n; k++) APXBytesByte(&b, u[k]);
      else for (k = 0; k < n; k++) putInt(&b, u[k], 2);
      free(u);
    } else if (APXIsBool(o)) {
      APXBytesByte(&b, [o boolValue] ? 9 : 8);
    } else if ([o isKindOfClass:[NSNumber class]]) {
      long long v;
      unsigned long long u;
      double d;
      int kind = APXNumberValue(o, &v, &u, &d);
      if (kind == 'q') {
        int size = v < 0 ? 8 : sizeFor(v);
        APXBytesByte(&b, 0x10 | __builtin_ctz(size));
        putInt(&b, v, size);
      } else if (kind == 'Q') {
        APXBytesByte(&b, 0x14);
        putInt(&b, u, 16);
      } else if (*[o objCType] == 'f') {
        float s = d;
        uint32_t bits;
        memcpy(&bits, &s, 4);
        APXBytesByte(&b, 0x22);
        putInt(&b, bits, 4);
      } else {
        uint64_t bits;
        memcpy(&bits, &d, 8);
        APXBytesByte(&b, 0x23);
        putInt(&b, bits, 8);
      }
    } else if ([o isKindOfClass:[NSDate class]]) {
      double d = [o timeIntervalSinceReferenceDate];
      uint64_t bits;
      memcpy(&bits, &d, 8);
      APXBytesByte(&b, 0x33);
      putInt(&b, bits, 8);
    } else if ([o isKindOfClass:[NSData class]]) {
      putMarker(&b, 4, [o length]);
      APXBytesAdd(&b, [o bytes], [o length]);
    } else if ([o isKindOfClass:[__APXArchiverUID class]]) {
      uint32_t v = ((__APXArchiverUID *)o)->_value;
      int size = sizeFor(v);
      APXBytesByte(&b, 0x80 | (size - 1));
      putInt(&b, v, size);
    } else {
      NSData *refs = f->_refs[i];
      BOOL dict = [o isKindOfClass:[NSDictionary class]];
      NSUInteger n = refs.length / 4;
      const uint32_t *r = refs.bytes;
      putMarker(&b, dict ? 13 : 10, dict ? n / 2 : n);
      for (NSUInteger k = 0; k < n; k++) putInt(&b, r[k], refSize);
    }
  }
  uint64_t table = b.n;
  int offsetSize = sizeFor(table);
  for (NSUInteger i = 0; i < count; i++) putInt(&b, offsets[i], offsetSize);
  free(offsets);
  putInt(&b, 0, 6);
  APXBytesByte(&b, offsetSize);
  APXBytesByte(&b, refSize);
  putInt(&b, count, 8);
  putInt(&b, 0, 8);
  putInt(&b, table, 8);
  return APXBytesData(&b);
}

@implementation NSPropertyListSerialization
+ (BOOL)propertyList:(id)plist isValidForFormat:(NSPropertyListFormat)format { return plist && !typeProblem(plist, 0); }

+ (NSData *)dataWithPropertyList:(id)plist format:(NSPropertyListFormat)format options:(NSPropertyListWriteOptions)opt
                           error:(out NSError **)error {
  NSString *problem = typeProblem(plist, 0);
  if (!problem && format != NSPropertyListXMLFormat_v1_0 && format != NSPropertyListBinaryFormat_v1_0)
    problem = @"writing it is not supported";
  if (problem) {
    problem = [NSString stringWithFormat:@"Property list invalid for format: %lu (%@)", (unsigned long)format, problem];
    APXSetError(error, APXCocoaError(NSPropertyListWriteStreamError, problem));
    return nil;
  }
  if (format == NSPropertyListBinaryFormat_v1_0) return writeBinary(plist);
  APXBytes b = {0};
  APXBytesCStr(&b, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
                  "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n");
  writeXML(&b, plist, 0);
  APXBytesCStr(&b, "</plist>\n");
  return APXBytesData(&b);
}

+ (id)propertyListWithData:(NSData *)data options:(NSPropertyListReadOptions)opt format:(NSPropertyListFormat *)format
                     error:(out NSError **)error {
  if (!data.length) {
    APXSetError(error, APXCocoaError(NSPropertyListReadCorruptError, @"Cannot parse a NULL or zero-length data"));
    return nil;
  }
  const uint8_t *p = data.bytes;
  NSUInteger n = data.length;
  NSString *why = nil;
  id v;
  if (n >= 8 && !memcmp(p, "bplist0", 7)) {
    v = readBinary(data, opt, &why);
    if (format) *format = NSPropertyListBinaryFormat_v1_0;
  } else {
    if (n >= 3 && !memcmp(p, "\xef\xbb\xbf", 3)) p += 3, n -= 3;
    else if (n >= 2 && ((p[0] == 0xff && p[1] == 0xfe) || (p[0] == 0xfe && p[1] == 0xff) || !p[0] || !p[1])) {
      BOOL big = p[0] == 0xfe || !p[0];
      NSString *s = [[NSString alloc] initWithData:data encoding:p[0] >= 0xfe ? NSUTF16StringEncoding
                                                       : big ? NSUTF16BigEndianStringEncoding : NSUTF16LittleEndianStringEncoding];
      data = [s dataUsingEncoding:NSUTF8StringEncoding];
      if (!data) {  // and not an empty file, which is an empty dictionary
        APXSetError(error, APXCocoaError(NSPropertyListReadCorruptError,
                                         @"Unable to convert string to correct encoding"));
        return nil;
      }
      p = data.bytes;
      n = data.length;
    }
    Reader r = {.p = p, .end = p + n, .start = p, .opt = opt};
    while (r.p < r.end && space(*r.p)) r.p++;
    // "<0a0b>" is data in the old format; everything else that starts with < is XML.
    BOOL xml = r.p < r.end && *r.p == '<' && !(r.p + 1 < r.end && (isxdigit(r.p[1]) || r.p[1] == '>' || r.p[1] == ' ') &&
                                               !at(&r, "<dict") && !at(&r, "<array") && !at(&r, "<data") && !at(&r, "<date") && !at(&r, "<false"));
    v = xml ? readXML(&r) : readOld(&r);
    why = r.error;
    if (format) *format = xml ? NSPropertyListXMLFormat_v1_0 : NSPropertyListOpenStepFormat;
  }
  if (!v) APXSetError(error, APXCocoaError(NSPropertyListReadCorruptError, why ?: @"Unexpected EOF"));
  return v;
}
+ (NSInteger)writePropertyList:(id)plist toStream:(NSOutputStream *)stream format:(NSPropertyListFormat)format
                       options:(NSPropertyListWriteOptions)opt error:(out NSError **)error {
  NSData *d = [self dataWithPropertyList:plist format:format options:opt error:error];
  return d ? APXWriteAll(stream, d, error) : 0;
}
+ (id)propertyListWithStream:(NSInputStream *)stream options:(NSPropertyListReadOptions)opt format:(NSPropertyListFormat *)format
                       error:(out NSError **)error {
  NSData *d = APXReadAll(stream, error);
  return d ? [self propertyListWithData:d options:opt format:format error:error] : nil;
}
// Older spellings of the same.
+ (NSData *)dataFromPropertyList:(id)plist format:(NSPropertyListFormat)format errorDescription:(out NSString *__strong *)error {
  NSError *e = nil;
  NSData *d = [self dataWithPropertyList:plist format:format options:0 error:&e];
  if (error) *error = e.userInfo[NSDebugDescriptionErrorKey];
  return d;
}
+ (id)propertyListFromData:(NSData *)data mutabilityOption:(NSPropertyListMutabilityOptions)opt format:(NSPropertyListFormat *)format
          errorDescription:(out NSString *__strong *)error {
  NSError *e = nil;
  id v = [self propertyListWithData:data options:opt format:format error:&e];
  if (error) *error = e.userInfo[NSDebugDescriptionErrorKey];
  return v;
}
@end

@implementation NSString (NSExtendedStringPropertyListParsing)
- (id)propertyList {
  NSError *e = nil;
  id v = [NSPropertyListSerialization propertyListWithData:[self dataUsingEncoding:NSUTF8StringEncoding] options:0 format:NULL error:&e];
  if (!v) [NSException raise:NSParseErrorException format:@"*** -[NSString propertyList]: %@", e.userInfo[NSDebugDescriptionErrorKey]];
  return v;
}
- (NSDictionary *)propertyListFromStringsFileFormat {
  id v = [NSPropertyListSerialization propertyListWithData:[self dataUsingEncoding:NSUTF8StringEncoding] options:0 format:NULL error:NULL];
  return [v isKindOfClass:[NSDictionary class]] ? v : nil;
}
@end
