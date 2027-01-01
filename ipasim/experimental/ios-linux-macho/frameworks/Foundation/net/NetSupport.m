#import "Net_Private.h"
#include <errno.h>
#include <math.h>
#include <stdio.h>

void APXBytesAdd(APXBytes *b, const void *bytes, size_t n) {
  if (b->n + n > b->cap) {
    b->cap = MAX(b->cap * 2, b->n + n + 64);
    b->p = realloc(b->p, b->cap);
    if (!b->p) abort();
  }
  if (n) memcpy(b->p + b->n, bytes, n);
  b->n += n;
}
void APXBytesByte(APXBytes *b, uint8_t c) { APXBytesAdd(b, &c, 1); }
void APXBytesCStr(APXBytes *b, const char *s) { APXBytesAdd(b, s, strlen(s)); }
void APXBytesString(APXBytes *b, NSString *s) {
  NSUInteger n;
  unichar *u = APXCopyChars(s, &n);
  uint8_t *out = malloc(n * 3 + 1);
  APXBytesAdd(b, out, APXToUTF8(u, n, out, NULL));
  free(out);
  free(u);
}
NSData *APXBytesData(APXBytes *b) {
  NSData *d = b->p ? [[NSData alloc] initWithBytesNoCopy:b->p length:b->n freeWhenDone:YES] : [NSData data];
  *b = (APXBytes){0};
  return d;
}
NSString *APXBytesNSString(APXBytes *b) {
  NSString *s = APXStringUTF8((const char *)b->p, b->n);
  free(b->p);
  *b = (APXBytes){0};
  return s;
}

size_t APXToUTF8(const unichar *s, size_t n, uint8_t *out, BOOL *lone) {
  uint8_t *o = out;
  for (size_t i = 0; i < n; i++) {
    uint32_t c = s[i];
    if (c < 0x80) { *o++ = c; continue; }
    if (c >= 0xd800 && c < 0xe000) {
      if (c < 0xdc00 && i + 1 < n && s[i + 1] >= 0xdc00 && s[i + 1] < 0xe000) {
        c = 0x10000 + ((c - 0xd800) << 10) + (s[++i] - 0xdc00);
        *o++ = 0xf0 | c >> 18;
        *o++ = 0x80 | (c >> 12 & 63);
        *o++ = 0x80 | (c >> 6 & 63);
        *o++ = 0x80 | (c & 63);
        continue;
      }
      c = 0xfffd;
      if (lone) *lone = YES;
    }
    if (c < 0x800) *o++ = 0xc0 | c >> 6;
    else {
      *o++ = 0xe0 | c >> 12;
      *o++ = 0x80 | (c >> 6 & 63);
    }
    *o++ = 0x80 | (c & 63);
  }
  return o - out;
}

ssize_t APXFromUTF8(const uint8_t *s, size_t n, unichar *out) {
  unichar *o = out;
  for (size_t i = 0; i < n;) {
    uint32_t c = s[i++];
    if (c < 0x80) { *o++ = c; continue; }
    int more = c >= 0xc2 && c < 0xe0 ? 1 : c >= 0xe0 && c < 0xf0 ? 2 : c >= 0xf0 && c < 0xf5 ? 3 : -1;
    if (more < 0 || i + more > n) return -1;
    c &= 0x3f >> more;
    for (int k = 0; k < more; k++, i++) {
      if ((s[i] & 0xc0) != 0x80) return -1;
      c = c << 6 | (s[i] & 63);
    }
    if ((more == 2 && (c < 0x800 || (c >= 0xd800 && c < 0xe000))) || (more == 3 && (c < 0x10000 || c > 0x10ffff))) return -1;
    if (c >= 0x10000) {
      *o++ = 0xd800 + ((c - 0x10000) >> 10);
      *o++ = 0xdc00 + ((c - 0x10000) & 0x3ff);
    } else *o++ = c;
  }
  return o - out;
}

unichar *APXCopyChars(NSString *s, NSUInteger *n) {
  *n = s.length;
  unichar *u = malloc((*n + 1) * sizeof(unichar));
  if (*n) [s getCharacters:u range:NSMakeRange(0, *n)];
  u[*n] = 0;
  return u;
}

NSError *APXFileError(NSInteger code, NSString *path, int err) {
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  if (path) info[NSFilePathErrorKey] = path;
  if (err) info[NSUnderlyingErrorKey] = [NSError errorWithDomain:NSPOSIXErrorDomain code:err userInfo:nil];
  return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
}

int APXFormatDouble(char out[40], double v) {
  if (v == 0) return snprintf(out, 40, signbit(v) ? "-0" : "0");
  for (int digits = 15; digits < 17; digits++) {
    int n = snprintf(out, 40, "%.*g", digits, v);
    if (strtod(out, NULL) == v) return n;
  }
  return snprintf(out, 40, "%.17g", v);
}
double APXDoubleOf(const char *s, size_t n) {
  char stack[64], *z = n < sizeof stack ? stack : malloc(n + 1);
  memcpy(z, s, n);
  z[n] = 0;
  double v = strtod(z, NULL);
  if (z != stack) free(z);
  return v;
}

@implementation __APXArchiverUID
+ (instancetype)uid:(uint32_t)value {
  __APXArchiverUID *u = [self new];
  u->_value = value;
  return u;
}
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[__APXArchiverUID class]] && ((__APXArchiverUID *)o)->_value == _value; }
- (NSUInteger)hash { return _value; }
- (NSString *)description { return [NSString stringWithFormat:@"<CFKeyedArchiverUID %p>{value = %u}", self, _value]; }
@end
