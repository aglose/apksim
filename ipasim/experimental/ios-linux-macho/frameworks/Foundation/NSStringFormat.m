// printf with objects: +stringWithFormat:, -appendFormat:, NSLog. APX_NO_ARC
#import "Foundation_Private.h"
#import "format/Format_Private.h"

enum { INT32, INT64, DOUBLE, POINTER };
typedef union { int64_t i; double d; void *p; } Arg;
typedef struct {
  NSUInteger next;      // index after the conversion
  int value, width, precision;  // argument numbers, -1 = none
  int fixed_width, fixed_precision;  // -1 = none
  char flags[8], type;
  int size;             // 8, 16, 32 or 64 bits for integers
  BOOL group;
} Spec;

static NSUInteger number_at(const APXStr *f, NSUInteger i, int *out) {
  NSUInteger start = i;
  long v = 0;
  for (; i < f->n && APXAt(f, i) >= '0' && APXAt(f, i) <= '9'; i++) if (v < 100000000) v = v * 10 + (APXAt(f, i) - '0');
  if (i > start) *out = (int)v;
  return i;
}
// Reads the conversion after a "%" at i. arg: the number of the next argument without an explicit one.
static BOOL parse(const APXStr *f, NSUInteger i, int *arg, Spec *s) {
  *s = (Spec){.value = -1, .width = -1, .precision = -1, .fixed_width = -1, .fixed_precision = -1, .size = 32};
  int position = 0, v = 0, nf = 0;
  NSUInteger j = number_at(f, i, &v);
  if (j > i && j < f->n && APXAt(f, j) == '$' && v > 0) { position = v; i = j + 1; }
  for (; i < f->n; i++) {
    unichar c = APXAt(f, i);
    if (c == '\'') { s->group = YES; continue; }
    if (c != '-' && c != '+' && c != ' ' && c != '#' && c != '0') break;
    if (!strchr(s->flags, c) && nf < 6) s->flags[nf++] = (char)c;
  }
  for (int which = 0; which < 2; which++) {
    int *from = which ? &s->precision : &s->width, *fixed = which ? &s->fixed_precision : &s->fixed_width;
    if (which) { if (i >= f->n || APXAt(f, i) != '.') break; i++; *fixed = 0; }
    if (i < f->n && APXAt(f, i) == '*') {
      j = number_at(f, i + 1, &v);
      if (j > i + 1 && j < f->n && APXAt(f, j) == '$') { *from = v - 1; i = j + 1; }
      else { *from = (*arg)++; i++; }
    } else {
      i = number_at(f, i, fixed);
    }
  }
  for (; i < f->n; i++) {
    unichar c = APXAt(f, i);
    if (c == 'h') s->size = s->size == 16 ? 8 : 16;
    else if (c == 'l' || c == 'q' || c == 'z' || c == 't' || c == 'j') s->size = 64;
    else if (c != 'L') break;
  }
  if (i >= f->n || APXAt(f, i) >= 128) return NO;
  s->type = (char)APXAt(f, i);
  s->next = i + 1;
  if (s->type != '%') s->value = position ? position - 1 : (*arg)++;
  return s->type != 0 && strchr("%@diDuUoOxXcCsSpPfFeEgGaAn", s->type) != NULL;
}
static int kind_of(const Spec *s) {
  if (strchr("fFeEgGaA", s->type)) return DOUBLE;
  if (strchr("@sSpPn", s->type)) return POINTER;
  return s->size == 64 || strchr("DUO", s->type) ? INT64 : INT32;
}

static void pad(APXBuf *b, NSInteger n, char with) {
  char run[32];
  memset(run, with, sizeof run);
  for (; n > 0; n -= 32) APXBufAscii(b, run, (NSUInteger)MIN(n, 32));
}
static void put_text(APXBuf *b, const Spec *s, NSString *text, int width, int precision) {
  APXStr v = APXStrOpen(text);
  NSUInteger n = v.n;
  if (precision >= 0 && (NSUInteger)precision < n) {
    n = (NSUInteger)precision;
    if (n && v.w && v.w[n - 1] >= 0xD800 && v.w[n - 1] < 0xDC00) n--;  // not half of a pair
  }
  BOOL left = strchr(s->flags, '-') != NULL;
  if (!left) pad(b, width - (NSInteger)n, strchr(s->flags, '0') ? '0' : ' ');
  if (v.w) APXBufUTF16(b, v.w, n);
  else if (n) APXBufAscii(b, (const char *)v.a, n);
  if (left) pad(b, width - (NSInteger)n, ' ');
  APXStrClose(&v);
}
// Puts the locale's separators and digits into a printed number.
static NSString *localize(const char *text, BOOL group, id locale) {
  if (![locale isKindOfClass:[NSLocale class]]) return APXStringASCII(text, strlen(text));
  NSString *point = [(NSLocale *)locale objectForKey:NSLocaleDecimalSeparator] ?: @".";
  NSString *sep = [(NSLocale *)locale objectForKey:NSLocaleGroupingSeparator] ?: @",";
  const char *p = text;
  APXBuf b = {0};
  while (*p && !(*p >= '0' && *p <= '9')) p++;
  APXBufAscii(&b, text, (NSUInteger)(p - text));
  size_t digits = strspn(p, "0123456789");
  BOOL hex = p[0] == '0' && (p[1] | 32) == 'x';
  if (hex) group = NO;
  for (size_t i = 0; i < digits; i++) {
    if (group && i && (digits - i) % 3 == 0) APXBufStr(&b, sep);
    APXBufAscii(&b, p + i, 1);
  }
  p += digits;
  if (*p == '.') { APXBufStr(&b, point); p++; }
  APXBufAscii(&b, p, strlen(p));
  return hex ? APXBufString(&b) : APXLocalDigits(APXLocaleIndex(locale), APXBufString(&b));
}
static void put_number(APXBuf *b, const Spec *s, Arg a, int width, int precision, id locale) {
  char spec[32], small[128], *text = small;
  int k = 0;
  spec[k++] = '%';
  BOOL decimal = strchr("diuDUfFgG", s->type) != NULL, regroup = locale != nil && (decimal || kind_of(s) == DOUBLE);
  for (const char *p = s->flags; *p; p++) spec[k++] = *p;
  if (width >= 0 && !regroup) k += snprintf(spec + k, 12, "%d", width);
  if (precision >= 0) k += snprintf(spec + k, 13, ".%d", precision);
  char type = s->type;
  int n;
  size_t cap = sizeof small;
  if (kind_of(s) == DOUBLE) {
    spec[k++] = type;
    spec[k] = 0;
    n = snprintf(text, cap, spec, a.d);
    if ((size_t)n >= cap) { text = malloc(cap = (size_t)n + 1); snprintf(text, cap, spec, a.d); }
  } else {
    if (type == 'D' || type == 'U' || type == 'O') type |= 32;
    long long v = a.i;
    BOOL is_signed = type == 'd' || type == 'i';
    if (kind_of(s) == INT32) v = is_signed ? (int32_t)v : (long long)(uint32_t)v;
    if (s->size == 16) v = is_signed ? (int16_t)v : (long long)(uint16_t)v;
    if (s->size == 8) v = is_signed ? (int8_t)v : (long long)(uint8_t)v;
    spec[k++] = 'l';
    spec[k++] = 'l';
    spec[k++] = type;
    spec[k] = 0;
    n = snprintf(text, cap, spec, v);
    if ((size_t)n >= cap) { text = malloc(cap = (size_t)n + 1); snprintf(text, cap, spec, v); }
  }
  if (regroup) {
    NSString *t = localize(text, decimal && !strchr(text, 'e'), locale);
    if (strchr(s->flags, '0') && !strchr(s->flags, '-') && [locale isKindOfClass:[NSLocale class]]) {
      NSString *zero = APXLocalDigits(APXLocaleIndex(locale), @"0");
      for (int have = (int)t.length; have < width; have++) t = [zero stringByAppendingString:t];
    }
    put_text(b, s, t, width, -1);
  }
  else APXBufAscii(b, text, strlen(text));
  if (text != small) free(text);
}

extern NSString *APXLocalizedFormat(NSString *format, const void *args);  // NSBundle.m
void APXBufFormat(APXBuf *b, NSString *format, id locale, va_list args) {
  if (!format) return;
  format = APXLocalizedFormat(format, args);
  APXStr f = APXStrOpen(format);
  // First the types of all arguments: with positions ("%2$@") they are not in the order of the text.
  int next = 0, count = 0, kinds[64];
  memset(kinds, 0, sizeof kinds);
  for (NSUInteger i = 0; i < f.n; i++) {
    if (APXAt(&f, i) != '%') continue;
    Spec s;
    if (!parse(&f, i + 1, &next, &s)) continue;
    int used[3] = {s.width, s.precision, s.value};
    for (int j = 0; j < 3; j++) {
      if (used[j] < 0 || used[j] >= 64) continue;
      kinds[used[j]] = j == 2 ? kind_of(&s) : INT32;
      count = MAX(count, used[j] + 1);
    }
    i = s.next - 1;
  }
  Arg a[64];
  for (int i = 0; i < count; i++) {
    switch (kinds[i]) {
      case INT32: a[i].i = va_arg(args, int); break;
      case INT64: a[i].i = va_arg(args, long long); break;
      case DOUBLE: a[i].d = va_arg(args, double); break;
      default: a[i].p = va_arg(args, void *);
    }
  }
  next = 0;
  NSUInteger plain = 0;
  for (NSUInteger i = 0; i <= f.n; i++) {
    if (i < f.n && APXAt(&f, i) != '%') continue;
    if (i > plain) {
      if (f.w) APXBufUTF16(b, f.w + plain, i - plain);
      else APXBufAscii(b, (const char *)f.a + plain, i - plain);
    }
    if (i == f.n) break;
    Spec s;
    if (!parse(&f, i + 1, &next, &s)) { plain = i + 1; continue; }  // drops the "%", as Core Foundation does
    i = s.next - 1;
    plain = s.next;
    if (s.type == '%') { APXBufAscii(b, "%", 1); continue; }
    if (s.value >= 64) continue;
    int width = s.width >= 0 && s.width < 64 ? (int)a[s.width].i : s.fixed_width;
    int precision = s.precision >= 0 && s.precision < 64 ? (int)a[s.precision].i : s.fixed_precision;
    if (s.width >= 0 && width < 0) { width = -width; if (!strchr(s.flags, '-')) s.flags[strlen(s.flags)] = '-'; }
    Arg v = a[s.value];
    switch (s.type) {
      case '@': {
        id o = v.p;
        NSString *text = o == nil ? @"(null)" : [o isKindOfClass:[NSString class]] ? o
                         : locale && [o respondsToSelector:@selector(descriptionWithLocale:)]
                             ? [o descriptionWithLocale:locale] : [o description];
        if (width < 0 && precision < 0) APXBufStr(b, text ?: @"(null)");
        else put_text(b, &s, text ?: @"(null)", width, precision);
        break;
      }
      case 's': {
        const char *t = v.p;
        if (!t) { put_text(b, &s, @"(null)", width, precision); break; }
        NSUInteger n = precision >= 0 ? strnlen(t, (size_t)precision) : strlen(t);
        // Core Foundation reads C strings in the system encoding, which is Mac Roman on iOS too.
        NSString *text = [[NSString alloc] initWithBytes:t length:n encoding:NSMacOSRomanStringEncoding];
        put_text(b, &s, text, width, -1);
        [text release];
        break;
      }
      case 'S': {
        const uint16_t *t = v.p;
        NSUInteger n = 0;
        while (t && (precision < 0 || n < (NSUInteger)precision) && t[n]) n++;
        put_text(b, &s, t ? APXStringUTF16(t, n) : @"(null)", width, -1);
        break;
      }
      case 'c': case 'C': {
        uint16_t c = s.type == 'C' || s.size == 64 ? (uint16_t)v.i : 0;
        uint8_t byte = (uint8_t)v.i;
        if (!c && byte) {
          NSString *text = [[NSString alloc] initWithBytes:&byte length:1 encoding:NSMacOSRomanStringEncoding];
          put_text(b, &s, text, width, -1);
          [text release];
        } else {
          put_text(b, &s, APXStringUTF16(&c, 1), width, -1);
        }
        break;
      }
      case 'p': case 'P': {
        char text[24];
        snprintf(text, sizeof text, "0x%llx", (unsigned long long)v.p);
        put_text(b, &s, APXStringASCII(text, strlen(text)), width, -1);
        break;
      }
      case 'n': break;  // writing through a format string is refused
      default: put_number(b, &s, v, width, precision, locale);
    }
  }
  APXStrClose(&f);
}

void NSLogv(NSString *format, va_list args) {
  void *pool = objc_autoreleasePoolPush();
  APXBuf b = {0};
  APXBufFormat(&b, format, nil, args);
  apx_log([APXBufString(&b) UTF8String]);
  objc_autoreleasePoolPop(pool);
}
void NSLog(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSLogv(format, args);
  va_end(args);
}
