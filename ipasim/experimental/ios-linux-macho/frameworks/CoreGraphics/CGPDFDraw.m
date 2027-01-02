// The contents of a PDF page (ISO 32000-1, 8 and 9), drawn with Core Graphics itself, and the scanner that gives an app its operators.
// Not there: overprinting (nothing here has separate inks), transfer functions, and the
// colours of ICC profiles, which are taken for the device's own. APX_NO_ARC
#import "CGPDFInternal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

enum { MOST_COLORS = 64, DEEPEST_FORM = 24, MOST_OPERANDS = 512, MOST_TILES = 20000 };
#define MOST_DOTS ((size_t)1 << 28)
#define MOST_POINTS ((size_t)1 << 25)  // of a JPEG picture: a larger one is read smaller

// ---- Functions (7.10) ----
typedef struct Function { int type, inputs, outputs; double domain[64], range[2 * MOST_COLORS], *numbers; size_t count; int size[8]; double encode[16], decode[2 * MOST_COLORS], n; struct Function **parts; int partCount; char **words; } Function;
static size_t numbers_at(PDFDict *d, const char *key, double *out, size_t most) { return ApxPDFNumbers(ApxPDFArrayOf(ApxPDFGet(d, key)), out, most); }
static Function *function_of(ApxCGPDFDocument *d, const PDFObject *o, int depth);
static Function *new_function(ApxCGPDFDocument *d, const PDFObject *o, PDFDict *dict, int depth) {
  Function *f = ApxPDFMake(d, sizeof *f);
  f->type = (int)ApxPDFNumber(ApxPDFGet(dict, "FunctionType"), -1);
  f->inputs = (int)(numbers_at(dict, "Domain", f->domain, 64) / 2);
  f->outputs = (int)(numbers_at(dict, "Range", f->range, 2 * MOST_COLORS) / 2);
  if (!f->inputs) return NULL;
  if (f->type == 0) {
    PDFStream *s = ApxPDFStreamOf(o);
    double size[8], bits = ApxPDFNumber(ApxPDFGet(dict, "BitsPerSample"), 8);
    if (!s || !f->outputs || f->inputs > 4 || (int)numbers_at(dict, "Size", size, 8) < f->inputs || bits < 1 || bits > 32) return NULL;
    size_t all = (size_t)f->outputs;
    for (int i = 0; i < f->inputs; i++) {
      if (!(size[i] >= 1 && size[i] <= (double)((1 << 24) / all))) return NULL;
      all *= (size_t)size[i];
      f->size[i] = (int)size[i];
      f->encode[i * 2] = 0, f->encode[i * 2 + 1] = size[i] - 1;
    }
    numbers_at(dict, "Encode", f->encode, 16);
    if (numbers_at(dict, "Decode", f->decode, 2 * MOST_COLORS) < (size_t)f->outputs * 2) memcpy(f->decode, f->range, sizeof f->decode);
    NSData *data = ApxPDFData(s, NULL);
    const uint8_t *p = [data bytes];
    size_t n = [data length], at = 0;
    f->numbers = ApxPDFMake(d, all * sizeof(double));
    f->count = all;
    double top = pow(2, bits) - 1;
    for (size_t i = 0; i < all; i++) {
      uint64_t v = 0;
      for (int b = 0; b < (int)bits; b++, at++) v = v << 1 | (at / 8 < n ? p[at / 8] >> (7 - at % 8) & 1u : 0);
      f->numbers[i] = (double)v / top;
    }
  } else if (f->type == 2) {
    double c[2][32] = {{0}, {1}};
    size_t a = numbers_at(dict, "C0", c[0], 32), b = numbers_at(dict, "C1", c[1], 32);
    if (f->inputs != 1) return NULL;
    f->outputs = (int)MAX(MAX(a, b), 1);
    f->numbers = ApxPDFMake(d, 64 * sizeof(double));
    memcpy(f->numbers, c, sizeof c);
    f->n = ApxPDFNumber(ApxPDFGet(dict, "N"), 1);
  } else if (f->type == 3) {
    PDFArray *a = ApxPDFArrayOf(ApxPDFGet(dict, "Functions"));
    if (!a || !a->count || a->count > 512 || f->inputs != 1) return NULL;
    f->partCount = (int)a->count;
    f->parts = ApxPDFMake(d, a->count * sizeof *f->parts);
    f->numbers = ApxPDFMake(d, a->count * 3 * sizeof(double));  // bounds, and then how each is encoded
    numbers_at(dict, "Bounds", f->numbers, a->count - 1);
    numbers_at(dict, "Encode", f->numbers + a->count, a->count * 2);
    for (size_t i = 0; i < a->count; i++) {
      f->parts[i] = function_of(d, ApxPDFAt(a, i), depth + 1);
      if (!f->parts[i] || f->parts[i]->inputs != 1 || f->parts[i]->outputs != f->parts[0]->outputs) return NULL;
    }
    f->outputs = f->parts[0]->outputs;
  } else if (f->type == 4) {
    PDFStream *s = ApxPDFStreamOf(o);
    NSData *data = s ? ApxPDFData(s, NULL) : nil;
    PDFReader r = {[data bytes], (const uint8_t *)[data bytes] + [data length], d, 0, 0, true};
    size_t room = [data length] + 1;
    if (!s || !f->outputs || room > 1 << 20) return NULL;
    f->words = ApxPDFMake(d, room * sizeof *f->words);
    f->numbers = ApxPDFMake(d, room * sizeof *f->numbers);
    PDFObject w;
    while (f->count < room && ApxPDFRead(&r, &w)) {  // a word, or NULL for a number
      if (w.type == PDF_WORD) f->words[f->count++] = (char *)w.name;
      else if (w.type == kCGPDFObjectTypeBoolean) f->numbers[f->count++] = w.b;
      else f->numbers[f->count++] = ApxPDFNumber(&w, 0);
    }
  } else {
    return NULL;
  }
  return f->outputs > MOST_COLORS ? NULL : f;
}
static Function *function_of(ApxCGPDFDocument *d, const PDFObject *o, int depth) {
  static Function none;
  static const char what[] = "function";
  PDFDict *dict = ApxPDFDictOf(o);
  if (!dict || depth > 8) return NULL;
  Function *f = ApxPDFKnown(d, dict, what);
  if (!f) {
    ApxPDFKeep(d, dict, what, &none);  // also for one that has itself as a part
    if ((f = new_function(d, o, dict, depth))) ApxPDFKeep(d, dict, what, f);
  }
  return f == &none ? NULL : f;
}
static size_t end_of(const Function *f, size_t at) {  // of the braces that begin there
  int depth = 0;
  for (; at < f->count; at++) {
    if (!f->words[at]) continue;
    if (*f->words[at] == '{') depth++;
    if (*f->words[at] == '}' && !--depth) return at;
  }
  return at;
}
static void calculate(const Function *f, size_t from, size_t to, double *s, int *top, int depth) {
  enum { MOST = 100 };
  int n = *top;
  size_t block[2] = {0}, blocks = 0;
#define NEED(k) if (n < (k)) { *top = n; return; }
#define ONE(name, e) else if (!strcmp(w, name)) { NEED(1) double a = s[n - 1]; s[n - 1] = (e); }
#define TWO(name, e) else if (!strcmp(w, name)) { NEED(2) double a = s[n - 2], b = s[n - 1]; n--; s[n - 1] = (e); }
  for (size_t i = from; i < to; i++) {
    const char *w = f->words[i];
    if (!w) { if (n < MOST) s[n++] = f->numbers[i]; continue; }
    if (*w == '{') { block[0] = block[1]; block[1] = i; blocks++; i = end_of(f, i); }
    else if (!strcmp(w, "if") || !strcmp(w, "ifelse")) {
      bool two = w[2];
      NEED(1)
      bool yes = s[--n] != 0;
      size_t at = two && yes ? block[0] : block[1];
      if (blocks < (two ? 2u : 1u) || depth > 32) break;
      if (yes || two) calculate(f, at + 1, end_of(f, at), s, &n, depth + 1);
      blocks = 0;
    }
    ONE("abs", fabs(a)) ONE("neg", -a) ONE("ceiling", ceil(a)) ONE("floor", floor(a)) ONE("round", floor(a + 0.5)) ONE("truncate", trunc(a)) ONE("cvi", trunc(a)) ONE("cvr", a)
    ONE("sqrt", sqrt(fmax(a, 0))) ONE("sin", sin(a * M_PI / 180)) ONE("cos", cos(a * M_PI / 180)) ONE("ln", log(a)) ONE("log", log10(a)) ONE("not", a == 0 || a == 1 ? !a : (double)~(int)a)
    TWO("add", a + b) TWO("sub", a - b) TWO("mul", a * b) TWO("div", b ? a / b : 0) TWO("idiv", (int)b ? (int)a / (int)b : 0) TWO("mod", (int)b ? (int)a % (int)b : 0) TWO("exp", pow(a, b))
    TWO("atan", (b = atan2(a, b) * 180 / M_PI) < 0 ? b + 360 : b) TWO("eq", a == b) TWO("ne", a != b) TWO("gt", a > b) TWO("ge", a >= b) TWO("lt", a < b) TWO("le", a <= b)
    TWO("and", (int)a & (int)b) TWO("or", (int)a | (int)b) TWO("xor", (int)a ^ (int)b) TWO("bitshift", b >= 0 ? (int)((unsigned)(int)a << ((int)b & 31)) : (int)a >> (-(int)b & 31))
    else if (!strcmp(w, "pop")) { NEED(1) n--; }
    else if (!strcmp(w, "dup")) { NEED(1) if (n < MOST) { s[n] = s[n - 1]; n++; } }
    else if (!strcmp(w, "exch")) { NEED(2) double a = s[n - 1]; s[n - 1] = s[n - 2]; s[n - 2] = a; }
    else if (!strcmp(w, "copy")) { NEED(1) int k = (int)s[--n]; if (k > 0 && k <= n && n + k <= MOST) { memcpy(s + n, s + n - k, (size_t)k * sizeof *s); n += k; } }
    else if (!strcmp(w, "index")) { NEED(1) int k = (int)s[n - 1]; if (k >= 0 && k < n - 1) s[n - 1] = s[n - 2 - k]; }
    else if (!strcmp(w, "roll")) {
      NEED(2)
      int j = (int)s[n - 1], k = (int)s[n - 2];
      n -= 2;
      if (k > 0 && k <= n) {
        double t[MOST];
        j = (j % k + k) % k;
        for (int q = 0; q < k; q++) t[(q + j) % k] = s[n - k + q];
        memcpy(s + n - k, t, (size_t)k * sizeof *s);
      }
    }
  }
#undef NEED
#undef ONE
#undef TWO
  *top = n;
}
static double inside(double v, double low, double high) { return v < low ? low : v > high ? high : v; }
static double between(double v, double a, double b, double c, double d) { return b == a ? c : c + (v - a) * (d - c) / (b - a); }
static void evaluate(const Function *f, const double *in, double *out) {
  double x[32] = {0};
  for (int i = 0; i < f->inputs; i++) x[i] = inside(in[i], f->domain[i * 2], f->domain[i * 2 + 1]);
  if (f->type == 0) {
    int low[4] = {0};
    double part[4] = {0};
    for (int i = 0; i < f->inputs; i++) {
      double e = inside(between(x[i], f->domain[i * 2], f->domain[i * 2 + 1], f->encode[i * 2], f->encode[i * 2 + 1]), 0, f->size[i] - 1);
      low[i] = (int)MIN(floor(e), MAX(f->size[i] - 2, 0));
      part[i] = e - low[i];
    }
    for (int j = 0; j < f->outputs; j++) {
      double sum = 0;
      for (int corner = 0; corner < 1 << f->inputs; corner++) {
        double weight = 1;
        size_t at = 0, step = 1;
        for (int i = 0; i < f->inputs; i++) {
          int up = corner >> i & 1;
          weight *= up ? part[i] : 1 - part[i];
          at += (size_t)MIN(low[i] + up, f->size[i] - 1) * step;
          step *= (size_t)f->size[i];
        }
        if (weight) sum += weight * f->numbers[at * (size_t)f->outputs + (size_t)j];
      }
      out[j] = f->decode[j * 2] + sum * (f->decode[j * 2 + 1] - f->decode[j * 2]);
    }
  } else if (f->type == 2) {
    double p = f->n == 1 ? x[0] : pow(x[0], f->n);
    for (int j = 0; j < f->outputs; j++) out[j] = f->numbers[j] + p * (f->numbers[32 + j] - f->numbers[j]);
  } else if (f->type == 3) {
    int k = 0;
    while (k < f->partCount - 1 && x[0] >= f->numbers[k]) k++;
    double low = k ? f->numbers[k - 1] : f->domain[0], high = k < f->partCount - 1 ? f->numbers[k] : f->domain[1];
    const double *e = f->numbers + f->partCount + k * 2;
    double v = between(x[0], low, high, e[0], e[1]);
    evaluate(f->parts[k], &v, out);
  } else {
    double s[101] = {0};
    int top = f->inputs;
    memcpy(s, x, (size_t)top * sizeof *s);
    calculate(f, 1, end_of(f, 0), s, &top, 0);
    for (int j = 0; j < f->outputs; j++) out[j] = top - f->outputs + j >= 0 ? s[top - f->outputs + j] : 0;
  }
  int n = f->range[0] == 0 && f->range[1] == 0 ? 0 : f->outputs;
  for (int j = 0; j < n; j++) out[j] = inside(out[j], f->range[j * 2], f->range[j * 2 + 1]);
}

// ---- Colours (8.6) ----
typedef struct Space { enum { GRAY = 1, RGB = 3, CMYK = 4, LAB = 5, CALIBRATED, INDEXED, TINT, PATTERN } kind; int n; struct Space *base; const uint8_t *table; size_t length; int high; Function *tint[32]; int tints; double white[3], range[4], gamma[3], matrix[9]; bool isNone; } Space;
static Space GRAYS = {.kind = GRAY, .n = 1}, RGBS = {.kind = RGB, .n = 3}, CMYKS = {.kind = CMYK, .n = 4}, PATTERNS = {.kind = PATTERN};
static Space *space_of(ApxCGPDFDocument *d, PDFDict *resources, const PDFObject *o, int depth) {
  const char *name = ApxPDFNameOf(o);
  if (depth > 8) return &GRAYS;
  if (name) {
    if (!strcmp(name, "DeviceGray") || !strcmp(name, "G") ) return &GRAYS;
    if (!strcmp(name, "DeviceRGB") || !strcmp(name, "RGB") ) return &RGBS;
    if (!strcmp(name, "DeviceCMYK") || !strcmp(name, "CMYK")) return &CMYKS;
    if (!strcmp(name, "Pattern")) return &PATTERNS;
    const PDFObject *own = ApxPDFGet(ApxPDFDictOf(ApxPDFGet(resources, "ColorSpace")), name);
    return own->type == kCGPDFObjectTypeNull ? &GRAYS : space_of(d, NULL, own, depth + 1);
  }
  PDFArray *a = ApxPDFArrayOf(o);
  const char *kind = ApxPDFNameOf(ApxPDFAt(a, 0));
  if (!kind) return &GRAYS;
  const PDFObject *second = ApxPDFAt(a, 1);
  if (!strcmp(kind, "ICCBased")) {
    PDFDict *profile = ApxPDFDictOf(second);
    int n = (int)ApxPDFNumber(ApxPDFGet(profile, "N"), 3);
    const PDFObject *other = ApxPDFGet(profile, "Alternate");
    if (other->type == kCGPDFObjectTypeArray) { Space *s = space_of(d, resources, other, depth + 1); if (s->n == n && s->kind == LAB) return s; }
    return n == 1 ? &GRAYS : n == 4 ? &CMYKS : &RGBS;
  }
  if (a->count == 1) return space_of(d, resources, ApxPDFAt(a, 0), depth + 1);
  Space *s = ApxPDFKnown(d, a, resources);
  if (s) return s;
  ApxPDFKeep(d, a, resources, &GRAYS);
  s = ApxPDFMake(d, sizeof *s);
  if (!strcmp(kind, "Lab")) {
    s->kind = LAB, s->n = 3;
    s->range[0] = s->range[2] = -100, s->range[1] = s->range[3] = 100;
    if (numbers_at(ApxPDFDictOf(second), "WhitePoint", s->white, 3) != 3) s->white[0] = 0.9505, s->white[1] = 1, s->white[2] = 1.089;
    numbers_at(ApxPDFDictOf(second), "Range", s->range, 4);
  } else if (!strcmp(kind, "CalGray") || !strcmp(kind, "CalRGB")) {
    PDFDict *how = ApxPDFDictOf(second);
    s->kind = CALIBRATED, s->n = kind[3] == 'G' ? 1 : 3;
    if (numbers_at(how, "WhitePoint", s->white, 3) != 3 || s->white[0] <= 0 || s->white[1] <= 0 || s->white[2] <= 0) { ApxPDFKeep(d, a, resources, s = s->n == 1 ? &GRAYS : &RGBS); return s; }
    s->gamma[0] = ApxPDFNumber(ApxPDFGet(how, "Gamma"), 1);
    if (s->n == 3 && numbers_at(how, "Gamma", s->gamma, 3) != 3) s->gamma[0] = s->gamma[1] = s->gamma[2] = 1;
    if (numbers_at(how, "Matrix", s->matrix, 9) != 9) memcpy(s->matrix, (double[9]){1, 0, 0, 0, 1, 0, 0, 0, 1}, sizeof s->matrix);
  } else if (!strcmp(kind, "Indexed") || !strcmp(kind, "I")) {
    s->kind = INDEXED, s->n = 1;
    s->base = space_of(d, resources, second, depth + 1);
    s->high = (int)inside(ApxPDFNumber(ApxPDFAt(a, 2), 0), 0, 255);
    const PDFObject *t = ApxPDFAt(a, 3);
    NSData *table = t->type == kCGPDFObjectTypeStream ? ApxPDFData(t->stream, NULL) : t->type == kCGPDFObjectTypeString ? [NSData dataWithBytes:t->string->bytes length:t->string->length] : nil;
    uint8_t *kept = ApxPDFMake(d, [table length] + 1);
    if ([table length]) memcpy(kept, [table bytes], [table length]);
    s->table = kept, s->length = [table length];
  } else if (!strcmp(kind, "Separation") || !strcmp(kind, "DeviceN")) {
    PDFArray *names = ApxPDFArrayOf(second);
    s->kind = TINT, s->n = names ? (int)MIN(names->count, 32) : 1;
    s->isNone = ApxPDFNameOf(second) && !strcmp(ApxPDFNameOf(second), "None");
    s->base = space_of(d, resources, ApxPDFAt(a, 2), depth + 1);
    s->tint[0] = function_of(d, ApxPDFAt(a, 3), 0);
    if (!s->tint[0] || s->tint[0]->inputs < s->n) s->tint[0] = NULL;
  } else if (!strcmp(kind, "Pattern")) {
    s->kind = PATTERN;
    s->base = space_of(d, resources, second, depth + 1);
    s->n = s->base->n;
  } else {
    return &GRAYS;
  }
  ApxPDFKeep(d, a, resources, s);
  return s;
}
static void first_color(const Space *s, double c[32]) {
  for (int i = 0; i < 32; i++) c[i] = s->kind == TINT;
  if (s->kind == CMYK) c[3] = 1;
}
// From XYZ with each number as a part of the white point's, which is the screen's white then, to sRGB.
static void from_white(const double v[3], double out[3]) {
  double x = v[0] * 0.9505, y = v[1], z = v[2] * 1.089;
  double l[3] = {3.2406 * x - 1.5372 * y - 0.4986 * z, -0.9689 * x + 1.8758 * y + 0.0415 * z, 0.0557 * x - 0.2040 * y + 1.0570 * z};
  for (int i = 0; i < 3; i++) out[i] = inside(l[i] <= 0.0031308 ? 12.92 * l[i] : 1.055 * pow(l[i], 1 / 2.4) - 0.055, 0, 1);
}
static void rgb_of(const Space *s, const double *c, double out[3]) {
  switch (s->kind) {
    case GRAY: out[0] = out[1] = out[2] = inside(c[0], 0, 1); break;
    case RGB: for (int i = 0; i < 3; i++) out[i] = inside(c[i], 0, 1); break;
    case CMYK: for (int i = 0; i < 3; i++) out[i] = (1 - inside(c[i], 0, 1)) * (1 - inside(c[3], 0, 1)); break;
    case LAB: {
      double m = (c[0] + 16) / 116, v[3] = {m + inside(c[1], s->range[0], s->range[1]) / 500, m, m - inside(c[2], s->range[2], s->range[3]) / 200};
      for (int i = 0; i < 3; i++) v[i] = v[i] >= 6.0 / 29 ? v[i] * v[i] * v[i] : 108.0 / 841 * (v[i] - 4.0 / 29);
      from_white(v, out);
      break;
    }
    case CALIBRATED: {
      double v[3], x[3] = {0};
      for (int i = 0; i < s->n; i++) v[i] = s->gamma[i] == 1 ? inside(c[i], 0, 1) : pow(inside(c[i], 0, 1), s->gamma[i]);
      for (int i = 0; i < 3; i++) x[i] = s->n == 1 ? v[0] : (v[0] * s->matrix[i] + v[1] * s->matrix[3 + i] + v[2] * s->matrix[6 + i]) / s->white[i];
      from_white(x, out);
      break;
    }
    case INDEXED: {
      double v[32] = {0};
      size_t at = (size_t)inside(floor(c[0] + 0.5), 0, s->high) * (size_t)s->base->n;
      const uint8_t *t = s->table;
      for (int i = 0; i < s->base->n && at + (size_t)i < s->length; i++) v[i] = t[at + (size_t)i] / 255.0;
      if (s->base->kind == LAB) v[0] *= 100, v[1] = s->base->range[0] + v[1] * (s->base->range[1] - s->base->range[0]), v[2] = s->base->range[2] + v[2] * (s->base->range[3] - s->base->range[2]);
      rgb_of(s->base, v, out);
      break;
    }
    case TINT: {
      double v[MOST_COLORS] = {0};
      if (s->tint[0]) { evaluate(s->tint[0], c, v); rgb_of(s->base, v, out); }
      else out[0] = out[1] = out[2] = 1 - inside(c[0], 0, 1);
      break;
    }
    default: out[0] = out[1] = out[2] = 0;
  }
}

// ---- The state (8.4) ----
typedef struct { Space *space; double c[32]; const PDFObject *pattern; } Paint;
typedef struct State {
  struct State *under;
  Paint fill, stroke;
  double fillAlpha, strokeAlpha, width;
  CGBlendMode blend;
  ApxPDFFont *font;  // the document's
  double size, spacing, wordSpacing, scale, leading, rise;
  int mode;
  CGImageRef mask;  // a soft one, over that part of the bitmap
  CGRect masked;
} State;
// What all of one drawing may take, for a few forms that show one another make millions; and the masks that were made last.
typedef struct {
  int runs;
  int64_t steps;
  struct { PDFDict *of, *resources; CGAffineTransform m; CGRect area; CGImageRef image; } masks[4];
  int next;
  struct { PDFStream *of; PDFDict *resources; bool asMask, smooth; CGImageRef image; size_t size; } pictures[8];  // as many forms show one again
  int nextPicture;
  size_t pictureBytes;
} Work;
#define WORK {.runs = 1 << 18, .steps = 1 << 25}
typedef struct Sheet {
  Work *work;
  ApxCGPDFDocument *of;
  CGContextRef c;
  PDFDict *resources;
  State *s;
  CGAffineTransform base;  // of the page or form that patterns are laid on
  CGAffineTransform text, line;
  CGMutablePathRef path, clip;  // clip: of text
  int clipRule, depth, hidden, marks;  // clipRule: 1 nonzero, 2 even-odd at the next painting; hidden: how many marks around are not shown
  bool shown[64];
  bool isUncolored;  // a pattern or glyph without colours of its own
  ApxPDFTextBlock each;
} Sheet;
static void run(Sheet *t, NSData *content);
static void show_form(Sheet *t, PDFStream *form);

static void set_color(Sheet *t, Paint *p, bool stroke) {
  double rgb[3] = {0};
  rgb_of(p->space->kind == PATTERN && p->space->base ? p->space->base : p->space, p->c, rgb);
  double a = p->space->isNone ? 0 : stroke ? t->s->strokeAlpha : t->s->fillAlpha;
  (stroke ? CGContextSetRGBStrokeColor : CGContextSetRGBFillColor)(t->c, rgb[0], rgb[1], rgb[2], a);
}
static void set_mask(State *s, CGImageRef mask) {
  CGImageRetain(mask);
  CGImageRelease(s->mask);
  s->mask = mask;
}
static State copy_of(const State *s) {  // whose mask is to be set to NULL in the end
  State own = *s;
  own.under = NULL;
  CGImageRetain(own.mask);
  return own;
}
static void push(Sheet *t) {
  State *s = malloc(sizeof *s);
  *s = copy_of(t->s);
  s->under = t->s;
  t->s = s;
  CGContextSaveGState(t->c);
}
static void pop(Sheet *t) {
  State *s = t->s;
  if (!s->under) return;
  t->s = s->under;
  set_mask(s, NULL);
  free(s);
  CGContextRestoreGState(t->c);
}

// ---- Shadings (8.7.4.5) ----
typedef struct { Space *space; Function *f[32]; int count; } Tones;
static void tone(const Tones *t, const double *in, double rgb[3]) {
  double c[2 * MOST_COLORS] = {0};
  if (t->count == 1) evaluate(t->f[0], in, c);
  else for (int i = 0; i < t->count; i++) evaluate(t->f[i], in, c + i);
  rgb_of(t->space, t->count ? c : in, rgb);
}
static void tone_of(void *info, const CGFloat *in, CGFloat *out) {
  double x = in[0], rgb[3];
  tone(info, &x, rgb);
  out[0] = rgb[0], out[1] = rgb[1], out[2] = rgb[2], out[3] = 1;
}
typedef struct { const uint8_t *p; size_t n, at; } Bits;
static double bits(Bits *b, int count) {
  uint64_t v = 0;
  for (int i = 0; i < count; i++, b->at++) v = v << 1 | (b->at / 8 < b->n ? b->p[b->at / 8] >> (7 - b->at % 8) & 1u : 0);
  return (double)v / (pow(2, count) - 1);
}
typedef struct { CGPoint p[16]; double c[4][32]; } Patch;  // p: around the edge from the first corner, then the four inside
static void draw_patch(cairo_t *cr, bool swapped, const Tones *t, const Patch *q, double alpha, int depth) {
  // Colours between the corners are the function's: where there is one a patch is cut until each part is nearly of one step
  if (t->count && depth < 4) {
    double most = 0;
    for (int i = 0; i < 4; i++) most = fmax(most, fabs(q->c[i][0] - q->c[(i + 1) % 4][0]));
    if (most > (t->f[0]->domain[1] - t->f[0]->domain[0]) / 12) {
      Patch two[2];
      for (int half = 0; half < 2; half++) {
        // Along the side from corner 0 to corner 3 or 0 to 1, by turns: de Casteljau on the four curves across
        static const int across[2][4][4] = {{{0, 1, 2, 3}, {11, 12, 13, 4}, {10, 15, 14, 5}, {9, 8, 7, 6}}, {{0, 11, 10, 9}, {1, 12, 15, 8}, {2, 13, 14, 7}, {3, 4, 5, 6}}};
        two[half] = *q;
        for (int k = 0; k < 4; k++) {
          const int *a = across[depth & 1][k];
          CGPoint v[4], w[4];
          for (int i = 0; i < 4; i++) v[i] = q->p[a[i]];
#define MID(a, b) CGPointMake(((a).x + (b).x) / 2, ((a).y + (b).y) / 2)
          CGPoint ab = MID(v[0], v[1]), bc = MID(v[1], v[2]), cd = MID(v[2], v[3]), abc = MID(ab, bc), bcd = MID(bc, cd), m = MID(abc, bcd);
#undef MID
          if (half) w[0] = m, w[1] = bcd, w[2] = cd, w[3] = v[3];
          else w[0] = v[0], w[1] = ab, w[2] = abc, w[3] = m;
          for (int i = 0; i < 4; i++) two[half].p[a[i]] = w[i];
        }
        static const int pairs[2][2][2] = {{{0, 1}, {3, 2}}, {{0, 3}, {1, 2}}};
        for (int k = 0; k < 2; k++) {
          int a = pairs[depth & 1][k][0], b = pairs[depth & 1][k][1];
          two[half].c[half ? a : b][0] = (q->c[a][0] + q->c[b][0]) / 2;
        }
      }
      draw_patch(cr, swapped, t, &two[0], alpha, depth + 1);
      draw_patch(cr, swapped, t, &two[1], alpha, depth + 1);
      return;
    }
  }
  cairo_pattern_t *m = cairo_pattern_create_mesh();
  cairo_mesh_pattern_begin_patch(m);
  const CGPoint *p = q->p;
  cairo_mesh_pattern_move_to(m, p[0].x, p[0].y);
  for (int i = 0; i < 4; i++) cairo_mesh_pattern_curve_to(m, p[i * 3 + 1].x, p[i * 3 + 1].y, p[i * 3 + 2].x, p[i * 3 + 2].y, p[(i * 3 + 3) % 12].x, p[(i * 3 + 3) % 12].y);
  for (unsigned i = 0; i < 4; i++) {
    double rgb[3];
    tone(t, q->c[i], rgb);
    cairo_mesh_pattern_set_corner_color_rgba(m, i, rgb[swapped ? 2 : 0], rgb[1], rgb[swapped ? 0 : 2], alpha);
  }
  cairo_mesh_pattern_end_patch(m);
  cairo_set_source(cr, m);
  cairo_paint(cr);
  cairo_pattern_destroy(m);
}
static CGPoint point_at(CGPoint a, CGPoint b, double t) { return CGPointMake(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t); }
static Patch flat_patch(const CGPoint v[4], const double *c[4], int n) {
  Patch q = {0};
  for (int i = 0; i < 4; i++) {
    q.p[i * 3] = v[i];
    q.p[i * 3 + 1] = point_at(v[i], v[(i + 1) % 4], 1.0 / 3);
    q.p[i * 3 + 2] = point_at(v[i], v[(i + 1) % 4], 2.0 / 3);
    memcpy(q.c[i], c[i], (size_t)n * sizeof(double));
  }
  static const int at[4][2] = {{1, 1}, {1, 2}, {2, 2}, {2, 1}};  // 12 to 15: how far towards corner 3 and towards corner 1
  for (int i = 0; i < 4; i++) q.p[12 + i] = point_at(point_at(v[0], v[1], at[i][1] / 3.0), point_at(v[3], v[2], at[i][1] / 3.0), at[i][0] / 3.0);
  return q;
}
static void draw_mesh(Sheet *t, PDFStream *s, int type, const Tones *tones) {
  NSData *data = ApxPDFData(s, NULL);
  Bits b = {[data bytes], [data length], 0};
  double decode[68] = {0};
  int n = tones->count ? 1 : tones->space->n, place = (int)ApxPDFNumber(ApxPDFGet(s->dict, "BitsPerCoordinate"), 0), color = (int)ApxPDFNumber(ApxPDFGet(s->dict, "BitsPerComponent"), 0);
  int flag = (int)ApxPDFNumber(ApxPDFGet(s->dict, "BitsPerFlag"), 0), row = (int)ApxPDFNumber(ApxPDFGet(s->dict, "VerticesPerRow"), 0);
  if (place < 1 || place > 32 || color < 1 || color > 16 || flag < 0 || flag > 32 || (!flag && type != 5) || n > 32 || (int)numbers_at(s->dict, "Decode", decode, 68) < 4 + 2 * n) return;
  cairo_t *cr = ApxCGContextGetCairo(t->c);
  bool swapped = ((ApxCGContext *)t->c)->swapped, copies = ((ApxCGContext *)t->c)->copies;
  double alpha = t->s->fillAlpha;
  if (copies) ApxBitmapLoad((ApxCGContext *)t->c, NULL);
#define POINT() ({ double x = bits(&b, place), y = bits(&b, place); CGPointMake(decode[0] + x * (decode[1] - decode[0]), decode[2] + y * (decode[3] - decode[2])); })
#define COLOR(to) for (int k_ = 0; k_ < n; k_++) (to)[k_] = decode[4 + k_ * 2] + bits(&b, color) * (decode[5 + k_ * 2] - decode[4 + k_ * 2])
  cairo_save(cr);
  if (type == 4 || type == 5) {
    typedef struct { CGPoint p; double c[32]; } Corner;
    size_t each = (size_t)(type == 4 ? flag : 0) + 2 * (size_t)place + (size_t)(n * color), most = b.n * 8 / MAX((each + 7) / 8 * 8, 1);
    most = MIN(most, 1 << 21);
    Corner *v = type == 5 ? calloc(most + 3, sizeof *v) : NULL;
    size_t count = 0;
    Corner tri[3] = {{{0}}};
    int have = 0;
    while (count < most) {
      int f = type == 4 ? (int)(bits(&b, flag) * (pow(2, flag) - 1) + 0.5) & 3 : 0;
      Corner k = {0};
      k.p = POINT();
      COLOR(k.c);
      b.at = (b.at + 7) & ~(size_t)7;
      count++;
      if (type == 5) { v[count - 1] = k; continue; }
      if (have == 3 && f) { if (f == 1) tri[0] = tri[1]; tri[1] = tri[2]; tri[2] = k; }
      else { if (have == 3) have = 0; tri[have++] = k; }
      if (have < 3) continue;
      const double *c[4] = {tri[0].c, tri[1].c, tri[2].c, tri[2].c};
      Patch q = flat_patch((CGPoint[]){tri[0].p, tri[1].p, tri[2].p, tri[2].p}, c, n);
      draw_patch(cr, swapped, tones, &q, alpha, 0);
    }
    for (size_t i = 0; type == 5 && row > 1 && i + (size_t)row < count; i++) {
      if (i % (size_t)row == (size_t)row - 1) continue;
      Corner *a = &v[i], *d = &v[i + (size_t)row];
      if (d + 1 >= v + count) break;
      const double *c[4] = {a->c, a[1].c, d[1].c, d->c};
      Patch q = flat_patch((CGPoint[]){a->p, a[1].p, d[1].p, d->p}, c, n);
      draw_patch(cr, swapped, tones, &q, alpha, 0);
    }
    free(v);
  } else {
    Patch q = {0};
    int total = type == 6 ? 12 : 16;
    for (bool first = true; b.at / 8 < b.n; first = false) {
      int f = (int)(bits(&b, flag) * (pow(2, flag) - 1) + 0.5) & 3;
      Patch was = q;
      int from = 0, colors = 0;
      if (f && !first) {  // a side of the one before is the first of this
        for (int i = 0; i < 4; i++) q.p[i] = was.p[(f * 3 + i) % 12];
        memcpy(q.c[0], was.c[f], sizeof q.c[0]);
        memcpy(q.c[1], was.c[(f + 1) % 4], sizeof q.c[1]);
        from = 4, colors = 2;
      }
      for (int i = from; i < total; i++) q.p[i] = POINT();
      for (int i = colors; i < 4; i++) COLOR(q.c[i]);
      b.at = (b.at + 7) & ~(size_t)7;
      if (b.at / 8 > b.n) break;
      if (type == 6) {  // 8.7.4.5.7: the points inside that a Coons patch has
        const CGPoint *p = q.p;
#define IN(k, a, b1, b2, c1, c2, d1, d2, e)                                                                                                 \
  q.p[k].x = (-4 * p[a].x + 6 * (p[b1].x + p[b2].x) - 2 * (p[c1].x + p[c2].x) + 3 * (p[d1].x + p[d2].x) - p[e].x) / 9;                          \
  q.p[k].y = (-4 * p[a].y + 6 * (p[b1].y + p[b2].y) - 2 * (p[c1].y + p[c2].y) + 3 * (p[d1].y + p[d2].y) - p[e].y) / 9
        IN(12, 0, 1, 11, 3, 9, 8, 4, 6);
        IN(13, 3, 2, 4, 0, 6, 7, 11, 9);
        IN(14, 6, 5, 7, 9, 3, 2, 10, 0);
        IN(15, 9, 10, 8, 6, 0, 1, 5, 3);
#undef IN
      }
      draw_patch(cr, swapped, tones, &q, alpha, 0);
    }
  }
#undef POINT
#undef COLOR
  cairo_restore(cr);
  if (copies) ApxBitmapStore((ApxCGContext *)t->c, NULL);
}
// Over all of the clip, in the current space.
static void draw_shading(Sheet *t, const PDFObject *o, bool isPattern) {
  PDFDict *d = ApxPDFDictOf(o);
  if (!d) return;
  int type = (int)ApxPDFNumber(ApxPDFGet(d, "ShadingType"), 0);
  Tones tones = {.space = space_of(t->of, t->resources, ApxPDFGet(d, "ColorSpace"), 0)};
  const PDFObject *f = ApxPDFGet(d, "Function");
  PDFArray *all = ApxPDFArrayOf(f);
  for (size_t i = 0; i < (all ? MIN(all->count, 32) : f->type != kCGPDFObjectTypeNull); i++) {
    Function *one = function_of(t->of, all ? ApxPDFAt(all, i) : f, 0);
    if (!one || one->inputs != (type == 1 ? 2 : 1)) return;
    tones.f[tones.count++] = one;
  }
  CGContextSaveGState(t->c);
  double background[32], rgb[3];
  if (isPattern && numbers_at(d, "Background", background, 32)) {
    rgb_of(tones.space, background, rgb);
    CGContextSetRGBFillColor(t->c, rgb[0], rgb[1], rgb[2], t->s->fillAlpha);
    CGContextFillRect(t->c, CGContextGetClipBoundingBox(t->c));
  }
  CGRect box = ApxPDFRect(ApxPDFGet(d, "BBox"));
  if (!CGRectIsNull(box)) CGContextClipToRect(t->c, box);
  if (type == 2 || type == 3) {
    double at[6], domain[2] = {0, 1};
    numbers_at(d, "Domain", domain, 2);
    if (tones.count && numbers_at(d, "Coords", at, 6) == (type == 2 ? 4u : 6u)) {
      const PDFObject *e = ApxPDFGet(d, "Extend");
      const PDFObject *before = ApxPDFAt(ApxPDFArrayOf(e), 0), *after = ApxPDFAt(ApxPDFArrayOf(e), 1);
      bool b = before->type == kCGPDFObjectTypeBoolean && before->b, a = after->type == kCGPDFObjectTypeBoolean && after->b;
      CGFunctionCallbacks calls = {0, tone_of, NULL};
      CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
      CGFunctionRef g = CGFunctionCreate(&tones, 1, (CGFloat[]){domain[0], domain[1]}, 4, (CGFloat[]){0, 1, 0, 1, 0, 1, 0, 1}, &calls);
      CGShadingRef s = type == 2 ? CGShadingCreateAxial(space, CGPointMake(at[0], at[1]), CGPointMake(at[2], at[3]), g, b, a)
                                 : CGShadingCreateRadial(space, CGPointMake(at[0], at[1]), at[2], CGPointMake(at[3], at[4]), at[5], g, b, a);
      CGContextSetAlpha(t->c, t->s->fillAlpha);
      CGContextDrawShading(t->c, s);
      CGShadingRelease(s);
      CGFunctionRelease(g);
      CGColorSpaceRelease(space);
    }
  } else if (type >= 4 && type <= 7 && o->type == kCGPDFObjectTypeStream) {
    draw_mesh(t, o->stream, type, &tones);
  } else if (type == 1 && tones.count) {
    double domain[4] = {0, 1, 0, 1};
    numbers_at(d, "Domain", domain, 4);
    enum { N = 128 };
    uint8_t *px = malloc(N * N * 4);
    for (int y = 0; y < N; y++)
      for (int x = 0; x < N; x++) {
        double in[2] = {domain[0] + (x + 0.5) / N * (domain[1] - domain[0]), domain[3] - (y + 0.5) / N * (domain[3] - domain[2])};
        tone(&tones, in, rgb);
        for (int i = 0; i < 3; i++) px[(y * N + x) * 4 + i] = (uint8_t)lround(rgb[i] * 255);
        px[(y * N + x) * 4 + 3] = 255;
      }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CFDataRef data = (CFDataRef)[NSData dataWithBytesNoCopy:px length:N * N * 4 freeWhenDone:YES];
    CGDataProviderRef p = CGDataProviderCreateWithCFData(data);
    CGImageRef i = CGImageCreate(N, N, 8, 32, N * 4, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast, p, NULL, true, kCGRenderingIntentDefault);
    CGContextConcatCTM(t->c, ApxPDFMatrix(ApxPDFGet(d, "Matrix")));
    CGContextSetAlpha(t->c, t->s->fillAlpha);
    CGContextDrawImage(t->c, CGRectMake(domain[0], domain[2], domain[1] - domain[0], domain[3] - domain[2]), i);
    CGImageRelease(i);
    CGDataProviderRelease(p);
    CGColorSpaceRelease(space);
  }
  CGContextRestoreGState(t->c);
}

// ---- Patterns (8.7) ----
static void draw_tiles(Sheet *t, PDFStream *s, const Paint *paint) {
  double x = ApxPDFNumber(ApxPDFGet(s->dict, "XStep"), 0), y = ApxPDFNumber(ApxPDFGet(s->dict, "YStep"), 0);
  CGRect box = ApxPDFRect(ApxPDFGet(s->dict, "BBox"));
  if (CGRectIsNull(box) || CGRectIsEmpty(box) || t->depth > DEEPEST_FORM) return;
  x = fabs(x) ?: box.size.width, y = fabs(y) ?: box.size.height;
  CGRect area = CGContextGetClipBoundingBox(t->c);
  double x0 = floor((CGRectGetMinX(area) - CGRectGetMaxX(box)) / x), x1 = ceil((CGRectGetMaxX(area) - CGRectGetMinX(box)) / x);
  double y0 = floor((CGRectGetMinY(area) - CGRectGetMaxY(box)) / y), y1 = ceil((CGRectGetMaxY(area) - CGRectGetMinY(box)) / y);
  if (!((x1 - x0 + 1) * (y1 - y0 + 1) <= MOST_TILES && fabs(x0) < 1e9 && fabs(y0) < 1e9)) { apx_gap("CGPDFDocument: a pattern with more than 20000 tiles"); return; }
  NSData *content = ApxPDFData(s, NULL);
  bool own = ApxPDFNumber(ApxPDFGet(s->dict, "PaintType"), 1) == 1;
  State state = {.fill = {.space = &GRAYS}, .stroke = {.space = &GRAYS}, .fillAlpha = own ? t->s->fillAlpha : t->s->fillAlpha, .strokeAlpha = t->s->fillAlpha, .width = 1, .scale = 1};
  if (!own && paint->space->base) {
    state.fill.space = state.stroke.space = paint->space->base;
    memcpy(state.fill.c, paint->c, sizeof paint->c);
    memcpy(state.stroke.c, paint->c, sizeof paint->c);
  }
  for (int j = (int)y0; j <= (int)y1; j++)
    for (int i = (int)x0; i <= (int)x1; i++) {
      if (!CGRectIntersectsRect(CGRectOffset(box, i * x, j * y), area)) continue;
      CGContextSaveGState(t->c);
      CGContextTranslateCTM(t->c, i * x, j * y);
      CGContextClipToRect(t->c, box);
      State first = state;
      Sheet tile = {.work = t->work, .of = t->of, .c = t->c, .resources = ApxPDFDictOf(ApxPDFGet(s->dict, "Resources")) ?: t->resources, .s = &first, .depth = t->depth + 1, .isUncolored = !own};
      tile.base = CGContextGetCTM(t->c);
      set_color(&tile, &first.fill, false);
      set_color(&tile, &first.stroke, true);
      CGContextSetLineWidth(t->c, 1);
      run(&tile, content);
      set_mask(&first, NULL);
      CGContextRestoreGState(t->c);
    }
}
// The clip is what is to be painted.
static void draw_pattern(Sheet *t, const Paint *paint) {
  PDFDict *d = paint->pattern ? ApxPDFDictOf(paint->pattern) : NULL;
  if (!d) return;
  CGContextConcatCTM(t->c, CGAffineTransformInvert(CGContextGetCTM(t->c)));
  CGContextConcatCTM(t->c, t->base);
  CGContextConcatCTM(t->c, ApxPDFMatrix(ApxPDFGet(d, "Matrix")));
  if (ApxPDFNumber(ApxPDFGet(d, "PatternType"), 0) == 2) draw_shading(t, ApxPDFGet(d, "Shading"), true);
  else if (paint->pattern->type == kCGPDFObjectTypeStream) draw_tiles(t, paint->pattern->stream, paint);
}

// ---- Painting ----
// Between the two what is drawn goes through the soft mask. It is no part of the clip, for a page can take it off.
static bool begin_mask(Sheet *t) {
  if (!t->s->mask) return false;
  CGAffineTransform m = CGContextGetCTM(t->c);
  CGContextSaveGState(t->c);
  CGContextConcatCTM(t->c, CGAffineTransformInvert(m));
  CGContextClipToMask(t->c, t->s->masked, t->s->mask);
  CGContextConcatCTM(t->c, m);
  return true;
}
static void end_mask(Sheet *t, bool begun) { if (begun) CGContextRestoreGState(t->c); }
static void fill_plain(Sheet *t, CGPathRef p, bool evenOdd) {
  if (CGPathIsEmpty(p)) return;
  if (t->s->fill.space->kind != PATTERN) {
    CGContextAddPath(t->c, p);
    CGContextDrawPath(t->c, evenOdd ? kCGPathEOFill : kCGPathFill);
    return;
  }
  CGContextSaveGState(t->c);
  CGContextAddPath(t->c, p);
  if (evenOdd) CGContextEOClip(t->c); else CGContextClip(t->c);
  draw_pattern(t, &t->s->fill);
  CGContextRestoreGState(t->c);
}
static void stroke_plain(Sheet *t, CGPathRef p) {
  if (CGPathIsEmpty(p)) return;
  if (!t->s->width) {  // 8.4.3.2: the thinnest line there is
    CGAffineTransform m = CGContextGetCTM(t->c);
    CGContextSetLineWidth(t->c, 1 / fmax(sqrt(fabs(m.a * m.d - m.b * m.c)), 1e-6));
  }
  if (t->s->stroke.space->kind != PATTERN) {
    CGContextAddPath(t->c, p);
    CGContextStrokePath(t->c);
    return;
  }
  CGContextSaveGState(t->c);
  CGContextAddPath(t->c, p);
  CGContextReplacePathWithStrokedPath(t->c);
  CGContextClip(t->c);
  double was = t->s->fillAlpha;
  t->s->fillAlpha = t->s->strokeAlpha;
  draw_pattern(t, &t->s->stroke);
  t->s->fillAlpha = was;
  CGContextRestoreGState(t->c);
}
static void fill_path(Sheet *t, CGPathRef p, bool evenOdd) {
  bool masked = begin_mask(t);
  fill_plain(t, p, evenOdd);
  end_mask(t, masked);
}
static void stroke_path(Sheet *t, CGPathRef p) {
  bool masked = begin_mask(t);
  stroke_plain(t, p);
  end_mask(t, masked);
}
static void paint(Sheet *t, int fill, bool stroke) {  // fill: 1 nonzero, 2 even-odd
  if (!t->hidden) {
    if (fill) fill_path(t, t->path, fill == 2);
    if (stroke) stroke_path(t, t->path);
  }
  if (t->clipRule) {
    if (CGPathIsEmpty(t->path)) {
      CGContextClipToRect(t->c, CGRectZero);
    } else {
      CGContextAddPath(t->c, t->path);
      if (t->clipRule == 2) CGContextEOClip(t->c); else CGContextClip(t->c);
    }
  }
  t->clipRule = 0;
  CGPathRelease(t->path);
  t->path = CGPathCreateMutable();
}

// ---- Pictures (8.9) ----
static bool is_true(const PDFObject *o) { return o->type == kCGPDFObjectTypeBoolean && o->b; }
// `smooth`: also where the file does not ask for it
// Colours that were mixed with one of the image's own before, by how opaque they are (11.6.5.3); `m` 0 to 255
static void unmix(uint8_t *px, uint8_t alpha, const double m[3]) {
  for (int j = 0; j < 3; j++) px[j] = alpha ? (uint8_t)lround(MIN(MAX(m[j] + (px[j] - m[j]) * 255 / alpha, 0), 255)) : 0;
}
static bool matte_of(Space *space, PDFDict *d, double rgb[3]) {
  double c[32];
  if ((int)ApxPDFNumbers(ApxPDFArrayOf(ApxPDFGet(d, "Matte")), c, 32) < space->n || space->n < 1) return false;
  rgb_of(space, c, rgb);
  for (int j = 0; j < 3; j++) rgb[j] *= 255;
  return true;
}
static CGImageRef new_image(Sheet *t, PDFStream *s, bool asMask, bool smooth) {
  PDFDict *d = s->dict;
  smooth |= is_true(ApxPDFGetEither(d, "Interpolate", "I"));
  double w = ApxPDFNumber(ApxPDFGetEither(d, "Width", "W"), 0), h = ApxPDFNumber(ApxPDFGetEither(d, "Height", "H"), 0);
  CGPDFDataFormat format;
  NSData *data = ApxPDFData(s, &format);
  double decode[64];
  size_t decodes = ApxPDFNumbers(ApxPDFArrayOf(ApxPDFGetEither(d, "Decode", "D")), decode, 64);
  bool isMask = is_true(ApxPDFGetEither(d, "ImageMask", "IM"));
  const PDFObject *named = ApxPDFGetEither(d, "ColorSpace", "CS");
  Space *space = isMask ? &GRAYS : space_of(t->of, t->resources, named, 0);
  if (!data) return NULL;
  size_t width = (size_t)w, height = (size_t)h, bpc = isMask ? 1 : (size_t)ApxPDFNumber(ApxPDFGetEither(d, "BitsPerComponent", "BPC"), 8), n = (size_t)space->n;
  int bits = 0;  // those that count, where they are fewer than a number has room for
  uint8_t *alpha = NULL;
  const uint8_t *apart = NULL;  // the same of a mask beside it, only for its colours
  if (format == CGPDFDataFormatJPEG2000) {
    int size[2], each = named->type == kCGPDFObjectTypeNull ? 0 : (int)n;
    uint8_t *all = apx_jp2_numbers([data bytes], [data length], MOST_POINTS, each && space->kind == INDEXED, size, &each, &bits, &alpha);
    if (!all) return NULL;
    if (alpha) [NSData dataWithBytesNoCopy:alpha length:(size_t)size[0] * (size_t)size[1] freeWhenDone:YES];
    if (ApxPDFNumber(ApxPDFGet(d, "SMaskInData"), 0) < 1 || asMask) alpha = NULL;
    width = (size_t)size[0], height = (size_t)size[1], bpc = 8;
    data = [NSData dataWithBytesNoCopy:all length:width * height * (size_t)each freeWhenDone:YES];
    if (named->type == kCGPDFObjectTypeNull || (size_t)each != n) space = each == 1 ? &GRAYS : each == 4 ? &CMYKS : &RGBS, n = (size_t)each, decodes = 0;
  }
  if (format == CGPDFDataFormatJPEGEncoded) {
    int size[2], each;
    uint8_t *all = apx_jpeg_numbers([data bytes], [data length], MOST_POINTS, size, &each);
    if (!all) return NULL;
    width = (size_t)size[0], height = (size_t)size[1], bpc = 8;
    data = [NSData dataWithBytesNoCopy:all length:width * height * (size_t)each freeWhenDone:YES];
    if ((size_t)each != n) space = each == 1 ? &GRAYS : each == 4 ? &CMYKS : &RGBS, n = (size_t)each, decodes = 0;  // the file itself is right
  }
  if (w < 1 || h < 1 || !width || !height || width > 1 << 20 || height > 1 << 20 || width * height > MOST_DOTS || (bpc != 1 && bpc != 2 && bpc != 4 && bpc != 8 && bpc != 16) || !n) return NULL;
  size_t row = (width * n * bpc + 7) / 8;
  if (row > MOST_DOTS * 2 / height) return NULL;
  t->work->steps -= (int64_t)(width * height / 64);
  if ([data length] < row * height) {  // cut off: the rest is white or 0
    NSMutableData *more = [NSMutableData dataWithData:data];
    [more setLength:row * height];
    data = more;
  }
  const uint8_t *in = [data bytes];
  if (isMask) {
    CGDataProviderRef p = CGDataProviderCreateWithCFData((CFDataRef)[NSData dataWithBytes:in length:row * height]);
    CGImageRef i = CGImageMaskCreate(width, height, 1, 1, row, p, decodes >= 2 && decode[0] > decode[1] ? (CGFloat[]){1, 0} : NULL, smooth);
    CGDataProviderRelease(p);
    return i;
  }
  double top = (double)((1u << (bits ? bits : (int)bpc)) - 1), low[32], by[32];
  for (size_t j = 0; j < n; j++) {
    double a = 0, b = space->kind == INDEXED ? top : 1;
    if (space->kind == LAB) a = j ? space->range[(j - 1) * 2] : 0, b = j ? space->range[(j - 1) * 2 + 1] : 100;
    if (decodes >= n * 2) a = decode[j * 2], b = decode[j * 2 + 1];
    low[j] = a;
    by[j] = (b - a) / top;
  }
  PDFArray *keys = ApxPDFArrayOf(ApxPDFGet(d, "Mask"));
  double key[64], matte[3] = {0};
  bool mixed = alpha && ApxPDFNumber(ApxPDFGet(d, "SMaskInData"), 0) == 2;
  if (mixed) matte_of(space, d, matte);
  PDFStream *soft = asMask ? NULL : ApxPDFStreamOf(ApxPDFGet(d, "SMask"));
  if (soft && !alpha && matte_of(space, soft->dict, matte)) {  // the mask has one for each pixel then
    CGPDFDataFormat f;
    NSData *a = ApxPDFData(soft, &f);
    if (f == CGPDFDataFormatRaw && ApxPDFNumber(ApxPDFGet(soft->dict, "BitsPerComponent"), 8) == 8 && ApxPDFNumber(ApxPDFGet(soft->dict, "Width"), 0) == width && [a length] >= width * height)
      apart = [a bytes];
  }
  bool hasKeys = keys && !asMask && ApxPDFNumbers(keys, key, 64) >= n * 2;
  uint8_t *px = malloc(width * height * 4), known[256][3];
  if (!px) return NULL;
  bool one = n == 1 && bpc <= 8;
  for (int v = 0; one && v <= (int)top; v++) {
    double c = low[0] + v * by[0], rgb[3];
    rgb_of(space, &c, rgb);
    for (int i = 0; i < 3; i++) known[v][i] = (uint8_t)lround(rgb[i] * 255);
  }
  bool straight = space->kind == RGB && bpc == 8 && !decodes && (!bits || bits == 8);
  for (size_t y = 0; y < height; y++) {
    const uint8_t *line = in + y * row;
    uint32_t was[32] = {0};
    uint8_t last[4] = {0};
    bool have = false;
    for (size_t x = 0; x < width; x++) {
      uint32_t v[32];
      uint8_t *to = px + (y * width + x) * 4;
      for (size_t j = 0; j < n; j++) {
        size_t k = x * n + j;
        v[j] = bpc == 8 ? line[k] : bpc == 16 ? (uint32_t)line[k * 2] << 8 | line[k * 2 + 1] : line[k * bpc / 8] >> (8 - bpc - k * bpc % 8) & ((1u << bpc) - 1);
      }
      if (straight) to[0] = (uint8_t)v[0], to[1] = (uint8_t)v[1], to[2] = (uint8_t)v[2];
      else if (one) memcpy(to, known[v[0]], 3);
      else {
        if (!have || memcmp(v, was, n * sizeof *v)) {
          double c[32], rgb[3];
          for (size_t j = 0; j < n; j++) c[j] = low[j] + v[j] * by[j];
          rgb_of(space, c, rgb);
          for (int i = 0; i < 3; i++) last[i] = (uint8_t)lround(rgb[i] * 255);
          memcpy(was, v, n * sizeof *v);
          have = true;
        }
        memcpy(to, last, 3);
      }
      to[3] = 255;
      bool masked = hasKeys;
      for (size_t j = 0; masked && j < n; j++) masked = v[j] >= key[j * 2] && v[j] <= key[j * 2 + 1];
      if (masked) memset(to, 0, 4);
      else if (apart) unmix(to, apart[y * width + x], matte);
      else if (mixed) unmix(to, alpha[y * width + x], matte);
      if (!masked && alpha && (to[3] = alpha[y * width + x]) != 255) for (int j = 0; j < 3; j++) to[j] = (uint8_t)((to[j] * to[3] + 127) / 255);
    }
  }
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGDataProviderRef p = CGDataProviderCreateWithCFData((CFDataRef)[NSData dataWithBytesNoCopy:px length:width * height * 4 freeWhenDone:YES]);
  CGImageRef i = CGImageCreate(width, height, 8, 32, width * 4, rgb, (CGBitmapInfo)(hasKeys || alpha ? kCGImageAlphaPremultipliedLast : kCGImageAlphaNoneSkipLast), p, NULL,
                               smooth, kCGRenderingIntentDefault);
  CGDataProviderRelease(p);
  CGColorSpaceRelease(rgb);
  return i;
}
CGImageRef ApxPDFPicture(ApxCGPDFDocument *of, PDFStream *s) {
  Work work = WORK;
  Sheet t = {.work = &work, .of = of};
  return new_image(&t, s, false, true);
}
static void forget_picture(Work *w, int k) {
  CGImageRelease(w->pictures[k].image);
  w->pictureBytes -= w->pictures[k].size;
  memset(&w->pictures[k], 0, sizeof w->pictures[k]);
}
static CGImageRef image_of(Sheet *t, PDFStream *s, bool asMask, bool smooth) {
  Work *w = t->work;
  for (int k = 0; k < 8; k++)
    if (w->pictures[k].of == s && w->pictures[k].resources == t->resources && w->pictures[k].asMask == asMask && w->pictures[k].smooth == smooth) return CGImageRetain(w->pictures[k].image);
  // What it will take is let go of first
  double size = ApxPDFNumber(ApxPDFGetEither(s->dict, "Width", "W"), 0) * ApxPDFNumber(ApxPDFGetEither(s->dict, "Height", "H"), 0) * 4;
  const size_t most = (size_t)640 << 20;
  bool kept = size > 0 && size <= (double)most;
  for (int i = 0; kept && i < 8 && w->pictureBytes + (size_t)size > most; i++) forget_picture(w, (w->nextPicture + i) & 7);
  CGImageRef i = new_image(t, s, asMask, smooth);
  if (!i || !kept) return i;
  int k = w->nextPicture++ & 7;
  forget_picture(w, k);
  w->pictures[k].of = s, w->pictures[k].resources = t->resources, w->pictures[k].asMask = asMask, w->pictures[k].smooth = smooth;
  w->pictures[k].image = CGImageRetain(i);
  w->pictureBytes += w->pictures[k].size = (size_t)size;
  return i;
}
static void show_image(Sheet *t, PDFStream *s) {
  if (t->hidden || t->each) return;
  // 8.9.5.3: pixels larger than those of the page stay squares; smaller ones are always blended
  CGAffineTransform ctm = CGContextGetCTM(t->c);
  double w = hypot(ctm.a, ctm.b), h = hypot(ctm.c, ctm.d);
#define BLENDED(s) (ApxPDFNumber(ApxPDFGetEither((s)->dict, "Width", "W"), 1) > w || ApxPDFNumber(ApxPDFGetEither((s)->dict, "Height", "H"), 1) > h)
  CGImageRef i = image_of(t, s, false, BLENDED(s));
  if (!i) return;
  const CGRect unit = CGRectMake(0, 0, 1, 1);
  PDFStream *soft = ApxPDFStreamOf(ApxPDFGet(s->dict, "SMask")), *hard = ApxPDFStreamOf(ApxPDFGet(s->dict, "Mask"));
  bool masked = !soft && begin_mask(t);  // table 89: its own mask is instead of that of the page
  CGContextSaveGState(t->c);
  if (!CGImageGetShouldInterpolate(i)) CGContextSetInterpolationQuality(t->c, kCGInterpolationNone);
  CGImageRef m = soft ? image_of(t, soft, true, BLENDED(soft)) : hard ? image_of(t, hard, true, BLENDED(hard)) : NULL;
  if (m) CGContextClipToMask(t->c, unit, m);
  CGImageRelease(m);
  if (CGImageIsMask(i) && t->s->fill.space->kind == PATTERN) {
    CGContextClipToMask(t->c, unit, i);
    draw_pattern(t, &t->s->fill);
  } else {
    if (!CGImageIsMask(i)) CGContextSetAlpha(t->c, t->s->fillAlpha);
    CGContextDrawImage(t->c, unit, i);
  }
  CGContextRestoreGState(t->c);
  end_mask(t, masked);
  CGImageRelease(i);
}

// ---- Forms (8.10) and groups (11.6.6) ----
static CGBlendMode blend_of(const PDFObject *o) {
  static const char *const names[] = {"Normal", "Multiply", "Screen", "Overlay", "Darken", "Lighten", "ColorDodge", "ColorBurn", "SoftLight", "HardLight", "Difference", "Exclusion", "Hue", "Saturation", "Color", "Luminosity"};
  PDFArray *a = ApxPDFArrayOf(o);
  const char *n = ApxPDFNameOf(a ? ApxPDFAt(a, 0) : o);
  for (int i = 0; n && i < 16; i++) if (!strcmp(n, names[i])) return (CGBlendMode)i;
  return kCGBlendModeNormal;
}
// Whether something in there is mixed with what is under it
static bool blends(PDFDict *resources, int depth) {
  if (!resources) return false;
  if (resources->blends) return resources->blends == BLENDS;
  resources->blends = BLENDS_NOT;  // also for forms that lead back here. Many forms share the same ones, so each is looked through once.
  PDFDict *states = ApxPDFDictOf(ApxPDFGet(resources, "ExtGState"));
  for (size_t i = 0; states && i < states->count; i++) {
    PDFDict *s = ApxPDFDictOf(ApxPDFFollow(states->of, &states->at[i]));
    if (s && blend_of(ApxPDFGet(s, "BM")) != kCGBlendModeNormal) return resources->blends = BLENDS, true;
  }
  PDFDict *forms = depth < DEEPEST_FORM ? ApxPDFDictOf(ApxPDFGet(resources, "XObject")) : NULL;
  for (size_t i = 0; forms && i < forms->count; i++) {
    PDFDict *form = ApxPDFDictOf(ApxPDFFollow(forms->of, &forms->at[i])), *own = ApxPDFDictOf(ApxPDFGet(form, "Resources"));
    if (blends(own, depth + 1)) return resources->blends = BLENDS, true;
  }
  return false;
}
static void show_form(Sheet *t, PDFStream *form) {
  if (t->depth > DEEPEST_FORM || t->hidden) return;
  PDFDict *group = ApxPDFDictOf(ApxPDFGet(form->dict, "Group"));
  push(t);
  bool masked = begin_mask(t);
  set_mask(t->s, NULL);
  CGContextConcatCTM(t->c, ApxPDFMatrix(ApxPDFGet(form->dict, "Matrix")));
  CGRect box = ApxPDFRect(ApxPDFGet(form->dict, "BBox"));
  if (!CGRectIsNull(box)) CGContextClipToRect(t->c, box);
  // A group is drawn by itself first where that shows. UNDOCUMENTED: one that is not isolated and translucent is taken for an isolated one
  bool layer = group && !t->each && (t->s->fillAlpha < 1 || t->s->blend != kCGBlendModeNormal || (is_true(ApxPDFGet(group, "I")) && blends(ApxPDFDictOf(ApxPDFGet(form->dict, "Resources")), 0)));
  if (layer) {
    CGContextSetAlpha(t->c, t->s->fillAlpha);
    CGContextBeginTransparencyLayer(t->c, NULL);
    CGContextSetAlpha(t->c, 1);
    CGContextSetBlendMode(t->c, kCGBlendModeNormal);
    t->s->fillAlpha = t->s->strokeAlpha = 1;
    t->s->blend = kCGBlendModeNormal;
    set_color(t, &t->s->fill, false);
    set_color(t, &t->s->stroke, true);
  }
  Sheet inner = {.work = t->work, .of = t->of, .c = t->c, .resources = ApxPDFDictOf(ApxPDFGet(form->dict, "Resources")) ?: t->resources, .depth = t->depth + 1, .isUncolored = t->isUncolored, .each = t->each};
  State own = copy_of(t->s);
  inner.s = &own;
  inner.base = CGContextGetCTM(t->c);
  CGContextSaveGState(t->c);
  static const char what[] = "form";
  NSData *content = ApxPDFData(form, NULL);
  if (!ApxPDFKnown(t->of, form, what)) ApxPDFKeep(t->of, form, what, form), t->work->steps += (int64_t)[content length];
  run(&inner, content);
  set_mask(&own, NULL);
  CGContextRestoreGState(t->c);
  if (layer) CGContextEndTransparencyLayer(t->c);
  end_mask(t, masked);
  pop(t);
}
// A soft mask (11.6.5.3): what the group is, as bright or as opaque as it is in each place.
static void use_mask(Sheet *t, PDFDict *mask) {
  PDFStream *form = ApxPDFStreamOf(ApxPDFGet(mask, "G"));
  set_mask(t->s, NULL);
  if (!form || t->depth > DEEPEST_FORM) return;
  CGAffineTransform m = CGContextGetCTM(t->c);
  CGRect clip = CGContextGetClipBoundingBox(t->c), area = CGRectIntegral(CGRectApplyAffineTransform(clip, m));
  double most = 4096;
  if (CGRectIsEmpty(area) || CGRectIsInfinite(area)) return;
  Work *work = t->work;
  for (int k = 0; k < 4; k++) {
    if (work->masks[k].of != mask || work->masks[k].resources != t->resources || !CGAffineTransformEqualToTransform(work->masks[k].m, m) || !CGRectEqualToRect(work->masks[k].area, area)) continue;
    set_mask(t->s, work->masks[k].image);
    t->s->masked = area;
    return;
  }
  double by = fmin(1, fmin(most / area.size.width, most / area.size.height));
  size_t w = (size_t)ceil(area.size.width * by), h = (size_t)ceil(area.size.height * by);
  work->steps -= (int64_t)(w * h / 64);
  NSMutableData *px = [NSMutableData dataWithLength:w * h * 4];
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(), gray = CGColorSpaceCreateDeviceGray();
  CGContextRef c = CGBitmapContextCreate([px mutableBytes], w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  const char *kind = ApxPDFNameOf(ApxPDFGet(mask, "S"));
  bool bright = kind && !strcmp(kind, "Luminosity");
  if (bright) {
    double back[32], v[3] = {0};
    PDFDict *group = ApxPDFDictOf(ApxPDFGet(form->dict, "Group"));
    if (numbers_at(mask, "BC", back, 32)) rgb_of(space_of(t->of, ApxPDFDictOf(ApxPDFGet(form->dict, "Resources")), ApxPDFGet(group, "CS"), 0), back, v);
    CGContextSetRGBFillColor(c, v[0], v[1], v[2], 1);
    CGContextFillRect(c, CGRectMake(0, 0, w, h));
  }
  CGContextScaleCTM(c, by, by);
  CGContextTranslateCTM(c, -area.origin.x, -area.origin.y);
  CGContextConcatCTM(c, m);
  State first = {.fill = {.space = &GRAYS}, .stroke = {.space = &GRAYS}, .fillAlpha = 1, .strokeAlpha = 1, .width = 1, .scale = 1};
  Sheet inner = {.work = work, .of = t->of, .c = c, .resources = t->resources, .s = &first, .depth = t->depth + 1};
  inner.base = CGContextGetCTM(c);
  show_form(&inner, form);
  set_mask(&first, NULL);
  CGContextRelease(c);
  const PDFObject *transfer = ApxPDFGet(mask, "TR");
  Function *f = transfer->type == kCGPDFObjectTypeName ? NULL : function_of(t->of, transfer, 0);
  uint8_t *p = [px mutableBytes], turn[256];
  for (int i = 0; i < 256; i++) {
    double x = i / 255.0, y[MOST_COLORS] = {x};
    if (f && f->inputs == 1) evaluate(f, &x, y);
    turn[i] = (uint8_t)lround(inside(y[0], 0, 1) * 255);
  }
  for (size_t i = 0; i < w * h; i++) p[i] = turn[bright ? (p[i * 4] * 77 + p[i * 4 + 1] * 151 + p[i * 4 + 2] * 28) >> 8 : p[i * 4 + 3]];
  CGDataProviderRef d = CGDataProviderCreateWithCFData((CFDataRef)px);
  CGImageRef i = CGImageCreate(w, h, 8, 8, w, gray, (CGBitmapInfo)kCGImageAlphaNone, d, NULL, true, kCGRenderingIntentDefault);
  set_mask(t->s, i);
  t->s->masked = area;
  int k = work->next++ & 3;
  CGImageRelease(work->masks[k].image);
  work->masks[k].of = mask, work->masks[k].resources = t->resources, work->masks[k].m = m, work->masks[k].area = area, work->masks[k].image = i;  // which has it now
  CGDataProviderRelease(d);
  CGColorSpaceRelease(rgb);
  CGColorSpaceRelease(gray);
}
static void set_dash(Sheet *t, const PDFObject *array, double phase) {
  double d[32];
  CGFloat v[32], sum = 0;
  size_t n = ApxPDFNumbers(ApxPDFArrayOf(array), d, 32);
  for (size_t i = 0; i < n; i++) sum += v[i] = fmax(d[i], 0);
  CGContextSetLineDash(t->c, phase, sum > 0 ? v : NULL, sum > 0 ? n : 0);
}
static void use_state(Sheet *t, PDFDict *d) {
  for (size_t i = 0; d && i < d->count; i++) {
    const char *k = d->keys[i];
    const PDFObject *o = ApxPDFFollow(d->of, &d->at[i]);
    if (!strcmp(k, "LW")) CGContextSetLineWidth(t->c, t->s->width = fabs(ApxPDFNumber(o, 1)));
    else if (!strcmp(k, "LC")) CGContextSetLineCap(t->c, (CGLineCap)ApxPDFNumber(o, 0));
    else if (!strcmp(k, "LJ")) CGContextSetLineJoin(t->c, (CGLineJoin)ApxPDFNumber(o, 0));
    else if (!strcmp(k, "ML")) CGContextSetMiterLimit(t->c, ApxPDFNumber(o, 10));
    else if (!strcmp(k, "D")) set_dash(t, ApxPDFAt(ApxPDFArrayOf(o), 0), ApxPDFNumber(ApxPDFAt(ApxPDFArrayOf(o), 1), 0));
    else if (!strcmp(k, "Font")) { t->s->font = [ApxPDFFont fontFor:ApxPDFDictOf(ApxPDFAt(ApxPDFArrayOf(o), 0))]; t->s->size = ApxPDFNumber(ApxPDFAt(ApxPDFArrayOf(o), 1), 1); }
    else if (!strcmp(k, "ca")) { t->s->fillAlpha = inside(ApxPDFNumber(o, 1), 0, 1); set_color(t, &t->s->fill, false); }
    else if (!strcmp(k, "CA")) { t->s->strokeAlpha = inside(ApxPDFNumber(o, 1), 0, 1); set_color(t, &t->s->stroke, true); }
    else if (!strcmp(k, "BM")) CGContextSetBlendMode(t->c, t->s->blend = blend_of(o));
    else if (!strcmp(k, "SMask") && !t->each) {
      set_mask(t->s, NULL);
      if (o->type == kCGPDFObjectTypeDictionary) @autoreleasepool { use_mask(t, o->dict); }
    }
  }
}

// ---- Text (9.4) ----
static void show_text(Sheet *t, const PDFString *s) {
  State *g = t->s;
  if (!g->font) return;
  bool procedures = false, vertical = g->font.isVertical;
  CGMutablePathRef all = CGPathCreateMutable();
  PDFGlyph q;
  for (size_t at = 0, n; (n = [g->font next:s->bytes + at length:s->length - at into:&q]); at += n) {
    CGAffineTransform m = CGAffineTransformConcat(CGAffineTransformMake(g->size * g->scale, 0, 0, g->size, 0, g->rise), t->text);
    if (vertical) m = CGAffineTransformTranslate(m, -q.vx, -q.vy);
    if (t->each) {
      NSString *text = [g->font textOf:q.code];
      if (text) t->each(text, CGAffineTransformConcat(m, CGAffineTransformConcat(CGContextGetCTM(t->c), CGAffineTransformInvert(t->base))), fabs(vertical ? 1 : q.width), g->font.ascent, g->font.descent);
    } else if (q.procedure) {
      if (t->hidden || g->mode == 3 || t->depth > DEEPEST_FORM) goto next;
      procedures = true;
      CGContextSaveGState(t->c);
      CGContextConcatCTM(t->c, m);
      CGContextConcatCTM(t->c, g->font.matrix);
      Sheet inner = {.work = t->work, .of = t->of, .c = t->c, .resources = g->font.resources ?: t->resources, .depth = t->depth + 1};
      State own = copy_of(g);
      own.stroke = own.fill;
      own.strokeAlpha = own.fillAlpha;
      inner.s = &own;
      inner.base = CGContextGetCTM(t->c);
      set_color(&inner, &own.stroke, true);
      @autoreleasepool { run(&inner, ApxPDFData(q.procedure, NULL)); }
      set_mask(&own, NULL);
      CGContextRestoreGState(t->c);
    } else if (q.path) {
      CGPathAddPath(all, &m, q.path);
    }
  next:;
    double by = q.width * g->size + g->spacing + (q.isSpace ? g->wordSpacing : 0);
    t->text = vertical ? CGAffineTransformTranslate(t->text, 0, by) : CGAffineTransformTranslate(t->text, by * g->scale, 0);
  }
  if (!procedures && !t->hidden && !t->each) {
    int mode = g->mode & 3;
    if (mode == 0 || mode == 2) fill_path(t, all, false);
    if (mode == 1 || mode == 2) stroke_path(t, all);
  }
  if (g->mode >= 4 && !procedures) {  // the mode is not for Type 3 fonts
    if (!t->clip) t->clip = CGPathCreateMutable();
    CGPathAddPath(t->clip, NULL, all);
  }
  CGPathRelease(all);
}

// ---- What is shown of layers (8.11) ----
static bool is_off_in(Sheet *t, const PDFObject *o, int depth, int *left);
static bool is_said(Sheet *t, PDFArray *a, int depth, int *left) {  // `[/And ...]`, `[/Or ...]` and `[/Not x]` of layers and such
  const char *how = ApxPDFNameOf(ApxPDFAt(a, 0)) ?: "";
  bool both = !strcmp(how, "And"), not = !strcmp(how, "Not"), all = true, any = false;
  for (size_t i = 1; i < a->count && depth < 32 && --*left > 0; i++) {
    const PDFObject *o = ApxPDFAt(a, i);
    bool is = o->type == kCGPDFObjectTypeArray ? is_said(t, o->array, depth + 1, left) : !is_off_in(t, o, depth + 1, left);
    all &= is;
    any |= is;
  }
  return not ? !any : both ? all : any;
}
static bool is_off_in(Sheet *t, const PDFObject *o, int depth, int *left) {
  PDFDict *d = ApxPDFDictOf(o);
  const char *type = ApxPDFNameOf(ApxPDFGet(d, "Type"));
  if (!type || depth > 32) return false;
  if (!strcmp(type, "OCMD")) {
    PDFArray *said = ApxPDFArrayOf(ApxPDFGet(d, "VE"));
    if (said) return !is_said(t, said, depth + 1, left);
    const PDFObject *all = ApxPDFGet(d, "OCGs");
    PDFArray *a = ApxPDFArrayOf(all);
    const char *when = ApxPDFNameOf(ApxPDFGet(d, "P")) ?: "AnyOn";
    size_t off = 0, n = a ? a->count : all->type == kCGPDFObjectTypeDictionary;
    for (size_t i = 0; i < n && --*left > 0; i++) off += is_off_in(t, a ? ApxPDFAt(a, i) : all, depth + 1, left);
    if (!n) return false;
    return !strcmp(when, "AllOn") ? off > 0 : !strcmp(when, "AnyOff") ? off == 0 : !strcmp(when, "AllOff") ? off < n : off == n;
  }
  PDFDict *root = ApxPDFDictOf(ApxPDFGet(t->of->trailer, "Root")), *how = ApxPDFDictOf(ApxPDFGet(ApxPDFDictOf(ApxPDFGet(root, "OCProperties")), "D"));
  const char *base = ApxPDFNameOf(ApxPDFGet(how, "BaseState"));
  bool off = base && !strcmp(base, "OFF");
  PDFArray *list = ApxPDFArrayOf(ApxPDFGet(how, off ? "ON" : "OFF"));
  for (size_t i = 0; list && i < list->count; i++) if (ApxPDFDictOf(ApxPDFAt(list, i)) == d) return !off;
  return off;
}
static bool is_off(Sheet *t, const PDFObject *o) {
  static const char what[] = "layer", ON[] = "on", OFF[] = "off";
  PDFDict *d = ApxPDFDictOf(o);
  if (!d) return false;
  const char *known = ApxPDFKnown(t->of, d, what);
  int left = 10000;  // what is said of layers can lead back to itself
  if (!known) ApxPDFKeep(t->of, d, what, (void *)(known = is_off_in(t, o, 0, &left) ? OFF : ON));
  return known == OFF;
}

// ---- The operators ----
static const PDFObject *resource(PDFDict *r, const char *kind, const char *name) { return ApxPDFGet(ApxPDFDictOf(ApxPDFGet(r, kind)), name); }
static void set_space(Sheet *t, Paint *p, Space *s, bool stroke) {
  if (t->isUncolored) return;
  p->space = s;
  p->pattern = NULL;
  first_color(s, p->c);
  set_color(t, p, stroke);
}
static void set_numbers(Sheet *t, Paint *p, const PDFObject *a, int n, bool stroke) {
  if (t->isUncolored) return;
  if (n && a[n - 1].type == kCGPDFObjectTypeName) {
    p->pattern = resource(t->resources, "Pattern", a[--n].name);
    if (p->space->kind != PATTERN) p->space = &PATTERNS;
  }
  for (int i = 0; i < n && i < 32; i++) p->c[i] = ApxPDFNumber(&a[i], 0);
  set_color(t, p, stroke);
}
static void next_line(Sheet *t, double x, double y) { t->line = t->text = CGAffineTransformTranslate(t->line, x, y); }
static void show_all(Sheet *t, const PDFObject *o) { if (o->type == kCGPDFObjectTypeString) show_text(t, o->string); }

// BI ... ID ... EI: the bytes end where `EI` stands alone and what follows can be a page's.
static PDFStream *inline_image(PDFReader *r, ApxCGPDFDocument *d, PDFDict *resources, PDFDict *dict) {
  if (r->p < r->end && ApxPDFIsSpace(*r->p)) r->p++;
  const uint8_t *from = r->p, *end = r->end;
  size_t known = 0;
  const PDFObject *filter = ApxPDFGetEither(dict, "Filter", "F");
  if (filter->type == kCGPDFObjectTypeNull) {
    double w = ApxPDFNumber(ApxPDFGetEither(dict, "Width", "W"), 0), h = ApxPDFNumber(ApxPDFGetEither(dict, "Height", "H"), 0), b = ApxPDFNumber(ApxPDFGetEither(dict, "BitsPerComponent", "BPC"), 8);
    bool mask = is_true(ApxPDFGetEither(dict, "ImageMask", "IM"));
    int n = mask ? 1 : space_of(d, resources, ApxPDFGetEither(dict, "ColorSpace", "CS"), 0)->n;
    if (w > 0 && h > 0 && w < 1e6 && h < 1e6) known = (size_t)(ceil(w * n * (mask ? 1 : b) / 8) * h);
    if (known > (size_t)(end - from)) known = 0;
  }
  for (const uint8_t *p = from + known; p + 1 < end; p++) {
    if (p[0] != 'E' || p[1] != 'I' || (p > from && !ApxPDFIsSpace(p[-1]) && p != from + known) || (p + 2 < end && !ApxPDFIsSpace(p[2]))) continue;
    bool text = true;
    for (const uint8_t *q = p + 2; text && q < end && q < p + 12; q++) text = ApxPDFIsSpace(*q) || (*q >= 32 && *q < 127);
    if (!text) continue;
    PDFStream *s = ApxPDFMake(d, sizeof *s);
    size_t n = known ?: (size_t)(p - from);
    uint8_t *kept = ApxPDFMake(d, n + 1);
    memcpy(kept, from, n);
    s->dict = dict;
    s->raw = kept;
    s->length = n;
    s->isPlain = true;
    r->p = p + 2;
    return s;
  }
  r->p = end;
  return NULL;
}
static PDFDict *inline_dict(PDFReader *r, ApxCGPDFDocument *d) {  // up to ID
  PDFDict *dict = ApxPDFMake(d, sizeof *dict);
  dict->of = d;
  dict->room = 64;
  dict->keys = ApxPDFMake(d, 64 * sizeof *dict->keys);
  dict->at = ApxPDFMake(d, 64 * sizeof *dict->at);
  PDFObject k, v;
  while (ApxPDFRead(r, &k) && k.type != PDF_WORD) {
    if (k.type != kCGPDFObjectTypeName) continue;
    if (!ApxPDFRead(r, &v) || v.type == PDF_WORD) break;
    if (dict->count < 64) { dict->keys[dict->count] = k.name; dict->at[dict->count++] = v; }
  }
  return dict;
}
#define CODE(a, b, c) ((a) | (b) << 8 | (c) << 16)
static void run(Sheet *t, NSData *content) {
  if (--t->work->runs < 0) t->work->steps = 0;
  PDFReader r = {[content bytes], (const uint8_t *)[content bytes] + [content length], t->of, 0, 0, true};
  PDFObject a[MOST_OPERANDS], o;
  State *bottom = t->s;
  int n = 0;
  t->path = CGPathCreateMutable();
  t->text = t->line = CGAffineTransformIdentity;
#define N(i) ((i) < n ? ApxPDFNumber(&a[i], 0) : 0)
  while (t->work->steps-- > 0 && ApxPDFRead(&r, &o)) {
    if (o.type != PDF_WORD) {
      if (n == MOST_OPERANDS) memmove(a, a + 1, sizeof a - sizeof *a), n--;
      a[n++] = o;
      continue;
    }
    const char *w = o.name;
    size_t length = strlen(w);
    CGPoint p;
    State *s = t->s;
    if (length > 3) { n = 0; continue; }
    switch (CODE(w[0], length > 1 ? w[1] : 0, length > 2 ? w[2] : 0)) {
      case 'q': push(t); break;
      case 'Q': if (t->s != bottom) pop(t); break;
      case CODE('c', 'm', 0): if (n >= 6) CGContextConcatCTM(t->c, CGAffineTransformMake(N(0), N(1), N(2), N(3), N(4), N(5))); break;
      case 'w': CGContextSetLineWidth(t->c, s->width = fabs(N(0))); break;
      case 'J': CGContextSetLineCap(t->c, (CGLineCap)inside(N(0), 0, 2)); break;
      case 'j': CGContextSetLineJoin(t->c, (CGLineJoin)inside(N(0), 0, 2)); break;
      case 'M': CGContextSetMiterLimit(t->c, N(0)); break;
      case 'd': if (n >= 1) set_dash(t, &a[0], N(1)); break;
      case CODE('g', 's', 0): if (n && a[0].type == kCGPDFObjectTypeName) use_state(t, ApxPDFDictOf(resource(t->resources, "ExtGState", a[0].name))); break;
      // Paths
      case 'm': CGPathMoveToPoint(t->path, NULL, N(0), N(1)); break;
      case 'l': (CGPathIsEmpty(t->path) ? CGPathMoveToPoint : CGPathAddLineToPoint)(t->path, NULL, N(0), N(1)); break;
      case 'c': case 'v': case 'y':
        if (CGPathIsEmpty(t->path)) CGPathMoveToPoint(t->path, NULL, N(0), N(1));
        p = CGPathGetCurrentPoint(t->path);
        if (*w == 'c') CGPathAddCurveToPoint(t->path, NULL, N(0), N(1), N(2), N(3), N(4), N(5));
        else if (*w == 'v') CGPathAddCurveToPoint(t->path, NULL, p.x, p.y, N(0), N(1), N(2), N(3));
        else CGPathAddCurveToPoint(t->path, NULL, N(0), N(1), N(2), N(3), N(2), N(3));
        break;
      case 'h': if (!CGPathIsEmpty(t->path)) CGPathCloseSubpath(t->path); break;
      case CODE('r', 'e', 0):
        CGPathMoveToPoint(t->path, NULL, N(0), N(1));
        CGPathAddLineToPoint(t->path, NULL, N(0) + N(2), N(1));
        CGPathAddLineToPoint(t->path, NULL, N(0) + N(2), N(1) + N(3));
        CGPathAddLineToPoint(t->path, NULL, N(0), N(1) + N(3));
        CGPathCloseSubpath(t->path);
        break;
      case 'S': paint(t, 0, true); break;
      case 's': if (!CGPathIsEmpty(t->path)) CGPathCloseSubpath(t->path); paint(t, 0, true); break;
      case 'f': case 'F': paint(t, 1, false); break;
      case CODE('f', '*', 0): paint(t, 2, false); break;
      case 'B': paint(t, 1, true); break;
      case CODE('B', '*', 0): paint(t, 2, true); break;
      case 'b': case CODE('b', '*', 0): if (!CGPathIsEmpty(t->path)) CGPathCloseSubpath(t->path); paint(t, w[1] ? 2 : 1, true); break;
      case 'n': paint(t, 0, false); break;
      case 'W': t->clipRule = 1; break;
      case CODE('W', '*', 0): t->clipRule = 2; break;
      // Colours
      case CODE('c', 's', 0): if (n) set_space(t, &s->fill, space_of(t->of, t->resources, &a[0], 0), false); break;
      case CODE('C', 'S', 0): if (n) set_space(t, &s->stroke, space_of(t->of, t->resources, &a[0], 0), true); break;
      case CODE('s', 'c', 0): case CODE('s', 'c', 'n'): set_numbers(t, &s->fill, a, n, false); break;
      case CODE('S', 'C', 0): case CODE('S', 'C', 'N'): set_numbers(t, &s->stroke, a, n, true); break;
      case 'g': set_space(t, &s->fill, &GRAYS, false); set_numbers(t, &s->fill, a, n, false); break;
      case 'G': set_space(t, &s->stroke, &GRAYS, true); set_numbers(t, &s->stroke, a, n, true); break;
      case CODE('r', 'g', 0): set_space(t, &s->fill, &RGBS, false); set_numbers(t, &s->fill, a, n, false); break;
      case CODE('R', 'G', 0): set_space(t, &s->stroke, &RGBS, true); set_numbers(t, &s->stroke, a, n, true); break;
      case 'k': set_space(t, &s->fill, &CMYKS, false); set_numbers(t, &s->fill, a, n, false); break;
      case 'K': set_space(t, &s->stroke, &CMYKS, true); set_numbers(t, &s->stroke, a, n, true); break;
      case CODE('s', 'h', 0): if (n && a[0].type == kCGPDFObjectTypeName && !t->hidden && !t->each) { bool masked = begin_mask(t); draw_shading(t, resource(t->resources, "Shading", a[0].name), false); end_mask(t, masked); } break;
      // Pictures and forms
      case CODE('D', 'o', 0): {
        PDFStream *x = n && a[0].type == kCGPDFObjectTypeName ? ApxPDFStreamOf(resource(t->resources, "XObject", a[0].name)) : NULL;
        const char *kind = x ? ApxPDFNameOf(ApxPDFGet(x->dict, "Subtype")) : NULL;
        if (!kind || is_off(t, ApxPDFGet(x->dict, "OC"))) break;
        @autoreleasepool { if (!strcmp(kind, "Image")) show_image(t, x); else if (!strcmp(kind, "Form")) show_form(t, x); }
        break;
      }
      case CODE('B', 'I', 0): {
        PDFDict *d = inline_dict(&r, t->of);
        PDFStream *x = inline_image(&r, t->of, t->resources, d);
        if (x) @autoreleasepool { show_image(t, x); }
        break;
      }
      // Text
      case CODE('B', 'T', 0): t->text = t->line = CGAffineTransformIdentity; break;
      case CODE('E', 'T', 0):
        if (t->clip) {
          if (CGPathIsEmpty(t->clip)) CGContextClipToRect(t->c, CGRectZero);
          else { CGContextAddPath(t->c, t->clip); CGContextClip(t->c); }
          CGPathRelease(t->clip);
          t->clip = NULL;
        }
        break;
      case CODE('T', 'c', 0): s->spacing = N(0); break;
      case CODE('T', 'w', 0): s->wordSpacing = N(0); break;
      case CODE('T', 'z', 0): s->scale = N(0) / 100; break;
      case CODE('T', 'L', 0): s->leading = N(0); break;
      case CODE('T', 'r', 0): s->mode = (int)inside(N(0), 0, 7); break;
      case CODE('T', 's', 0): s->rise = N(0); break;
      case CODE('T', 'f', 0): if (n >= 2 && a[0].type == kCGPDFObjectTypeName) { s->font = [ApxPDFFont fontFor:ApxPDFDictOf(resource(t->resources, "Font", a[0].name))]; s->size = N(1); } break;
      case CODE('T', 'd', 0): next_line(t, N(0), N(1)); break;
      case CODE('T', 'D', 0): s->leading = -N(1); next_line(t, N(0), N(1)); break;
      case CODE('T', 'm', 0): t->line = t->text = CGAffineTransformMake(N(0), N(1), N(2), N(3), N(4), N(5)); break;
      case CODE('T', '*', 0): next_line(t, 0, -s->leading); break;
      case CODE('T', 'j', 0): if (n) show_all(t, &a[n - 1]); break;
      case '\'': next_line(t, 0, -s->leading); if (n) show_all(t, &a[n - 1]); break;
      case '"': if (n >= 3) { s->wordSpacing = N(0); s->spacing = N(1); next_line(t, 0, -s->leading); show_all(t, &a[2]); } break;
      case CODE('T', 'J', 0): {
        PDFArray *parts = n ? ApxPDFArrayOf(&a[n - 1]) : NULL;
        for (size_t i = 0; parts && i < parts->count; i++) {
          const PDFObject *x = ApxPDFAt(parts, i);
          if (x->type == kCGPDFObjectTypeString) { show_text(t, x->string); continue; }
          double by = -ApxPDFNumber(x, 0) / 1000 * s->size;
          t->text = s->font.isVertical ? CGAffineTransformTranslate(t->text, 0, by) : CGAffineTransformTranslate(t->text, by * s->scale, 0);
        }
        break;
      }
      case CODE('d', '1', 0): t->isUncolored = true; break;
      // Marks
      case CODE('B', 'M', 'C'): case CODE('B', 'D', 'C'): {
        bool off = false;
        if (w[1] == 'D' && n >= 2 && a[0].type == kCGPDFObjectTypeName && !strcmp(a[0].name, "OC") && a[1].type == kCGPDFObjectTypeName) off = is_off(t, resource(t->resources, "Properties", a[1].name));
        if (t->marks < 64) t->shown[t->marks] = !off;
        t->marks++;
        t->hidden += off && t->marks <= 64;
        break;
      }
      case CODE('E', 'M', 'C'):
        if (t->marks) { t->marks--; if (t->marks < 64 && !t->shown[t->marks]) t->hidden--; }
        break;
      default: break;  // documented: what a reader does not know it leaves out
    }
    n = 0;
  }
#undef N
  while (t->s != bottom) pop(t);
  CGPathRelease(t->path);
  CGPathRelease(t->clip);
  t->path = t->clip = NULL;
}
static NSData *contents(const PDFObject *o) {
  PDFArray *a = ApxPDFArrayOf(o);
  if (!a) return ApxPDFStreamOf(o) ? ApxPDFData(o->stream, NULL) : nil;
  NSMutableData *all = [NSMutableData data];
  for (size_t i = 0; i < a->count; i++) {
    PDFStream *s = ApxPDFStreamOf(ApxPDFAt(a, i));
    NSData *d = s ? ApxPDFData(s, NULL) : nil;
    if (d) [all appendData:d];
    [all appendBytes:"\n" length:1];
  }
  return all;
}
static void begin(CGContextRef c) {  // the state of a new page
  CGContextSetLineWidth(c, 1);
  CGContextSetLineCap(c, kCGLineCapButt);
  CGContextSetLineJoin(c, kCGLineJoinMiter);
  CGContextSetMiterLimit(c, 10);
  CGContextSetLineDash(c, 0, NULL, 0);
  CGContextSetRGBFillColor(c, 0, 0, 0, 1);
  CGContextSetRGBStrokeColor(c, 0, 0, 0, 1);
}
static void begin_work(ApxCGPDFDocument *d, PDFArena *own, PDFArena **was) {
  pthread_mutex_lock(&d->lock);
  *was = ApxPDFUse(d, own);
}
static void end_work(ApxCGPDFDocument *d, PDFArena *own, PDFArena *was, Work *work) {
  if (work->steps <= 0) apx_gap("CGPDFDocument: a page with too much on it, which is not drawn to its end");
  for (int i = 0; i < 4; i++) CGImageRelease(work->masks[i].image);
  for (int i = 0; i < 8; i++) forget_picture(work, i);
  ApxPDFUse(d, was);
  ApxPDFArenaFree(own);
  pthread_mutex_unlock(&d->lock);
}
static void draw_page(CGContextRef c, ApxCGPDFPage *page, ApxPDFTextBlock each) {
  Work work = WORK;
  PDFArena own = {0}, *was;
  begin_work(page->of, &own, &was);
  State first = {.fill = {.space = &GRAYS}, .stroke = {.space = &GRAYS}, .fillAlpha = 1, .strokeAlpha = 1, .width = 1, .scale = 1};
  Sheet t = {.work = &work, .of = page->of, .c = c, .resources = ApxPDFDictOf(ApxPDFInherited(page, "Resources")), .s = &first, .each = each};
  CGContextSaveGState(c);
  t.base = CGContextGetCTM(c);
  begin(c);
  // 11.4.7: a page is a group by itself, so its colours are not mixed with the paper's
  bool layer = !each && ApxPDFDictOf(ApxPDFGet(page->dict, "Group")) && blends(t.resources, 0);
  if (layer) CGContextBeginTransparencyLayer(c, NULL);
  NSData *content = contents(ApxPDFGet(page->dict, "Contents"));
  work.steps += (int64_t)[content length];  // a page that is long by itself is drawn whole; only what is there again and again is not
  run(&t, content);
  if (layer) CGContextEndTransparencyLayer(c);
  set_mask(&first, NULL);
  CGContextRestoreGState(c);
  end_work(page->of, &own, was, &work);
}
// Annotations are not drawn, as Core Graphics does not: PDFKit draws them. UNDOCUMENTED: nothing is drawn beyond the crop box.
void ApxPDFDraw(CGContextRef c, ApxCGPDFPage *page) {
  CGContextSaveGState(c);
  CGContextClipToRect(c, CGPDFPageGetBoxRect((CGPDFPageRef)page, kCGPDFCropBox));
  draw_page(c, page, nil);
  CGContextRestoreGState(c);
}
void ApxPDFDrawWhole(CGContextRef c, ApxCGPDFPage *page) { draw_page(c, page, nil); }
static void draw_form(CGContextRef c, ApxCGPDFDocument *d, PDFStream *form, CGRect into, Work *work) {
  // 12.5.5: the box, turned by the matrix, is laid over the rectangle
  CGRect box = CGRectApplyAffineTransform(ApxPDFRect(ApxPDFGet(form->dict, "BBox")), ApxPDFMatrix(ApxPDFGet(form->dict, "Matrix")));
  if (CGRectIsNull(box) || CGRectIsEmpty(box) || CGRectIsEmpty(into)) return;
  State first = {.fill = {.space = &GRAYS}, .stroke = {.space = &GRAYS}, .fillAlpha = 1, .strokeAlpha = 1, .width = 1, .scale = 1};
  Sheet t = {.work = work, .of = d, .c = c, .s = &first};
  CGContextSaveGState(c);
  CGContextTranslateCTM(c, into.origin.x, into.origin.y);
  CGContextScaleCTM(c, into.size.width / box.size.width, into.size.height / box.size.height);
  CGContextTranslateCTM(c, -box.origin.x, -box.origin.y);
  t.base = CGContextGetCTM(c);
  begin(c);
  show_form(&t, form);
  CGContextRestoreGState(c);
}
void ApxPDFDrawForm(CGContextRef c, ApxCGPDFDocument *d, PDFStream *form, CGRect into) {
  Work work = WORK;
  PDFArena own = {0}, *was;
  begin_work(d, &own, &was);
  @autoreleasepool { draw_form(c, d, form, into, &work); }
  end_work(d, &own, was, &work);
}
void ApxPDFText(ApxCGPDFPage *page, ApxPDFTextBlock each) {
  CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
  CGContextRef c = CGBitmapContextCreate(NULL, 1, 1, 8, 0, gray, (CGBitmapInfo)kCGImageAlphaNone);  // only for its matrix
  CGColorSpaceRelease(gray);
  if (!c) return;
  draw_page(c, page, each);
  CGContextRelease(c);
}

// ---- The scanner for apps ----
@interface ApxCGPDFContent : NSObject {
 @public
  ApxCGPDFDocument *of;
  PDFDict *resources;
  ApxCGPDFContent *parent;
  NSArray *streams;  // of pointers
}
@end
@implementation ApxCGPDFContent
- (void)dealloc { [of release]; [parent release]; [streams release]; [super dealloc]; }
@end
@interface ApxCGPDFOperators : NSObject { @public NSMutableDictionary *calls; }
@end
@implementation ApxCGPDFOperators
- (void)dealloc { [calls release]; [super dealloc]; }
@end
@interface ApxCGPDFScanner : NSObject {
 @public
  ApxCGPDFContent *content;
  ApxCGPDFOperators *table;
  void *info;
  PDFObject operands[MOST_OPERANDS];
  int count;
  bool stopped;
  PDFArena own;  // what the operators have: there as long as the scanner
}
@end
@implementation ApxCGPDFScanner
- (void)dealloc { ApxPDFArenaFree(&own); [content release]; [table release]; [super dealloc]; }
@end
static CGPDFContentStreamRef content_of(ApxCGPDFDocument *d, const PDFObject *o, PDFDict *resources, ApxCGPDFContent *parent) {
  ApxCGPDFContent *c = [[ApxCGPDFContent alloc] init];
  c->of = [d retain];
  c->resources = resources;
  c->parent = [parent retain];
  NSMutableArray *all = [[NSMutableArray alloc] init];
  PDFArray *a = ApxPDFArrayOf(o);
  for (size_t i = 0; i < (a ? a->count : 1); i++) {
    PDFStream *s = ApxPDFStreamOf(a ? ApxPDFAt(a, i) : o);
    if (s) [all addObject:[NSValue valueWithPointer:s]];
  }
  c->streams = all;
  return (CGPDFContentStreamRef)c;
}
CGPDFContentStreamRef CGPDFContentStreamCreateWithPage(CGPDFPageRef ref) {
  ApxCGPDFPage *p = (ApxCGPDFPage *)ref;
  if (!p) return NULL;
  pthread_mutex_lock(&p->of->lock);
  CGPDFContentStreamRef c = content_of(p->of, ApxPDFGet(p->dict, "Contents"), ApxPDFDictOf(ApxPDFInherited(p, "Resources")), nil);
  pthread_mutex_unlock(&p->of->lock);
  return c;
}
CGPDFContentStreamRef CGPDFContentStreamCreateWithStream(CGPDFStreamRef s, CGPDFDictionaryRef resources, CGPDFContentStreamRef parent) {
  PDFObject o = {.type = kCGPDFObjectTypeStream, .stream = s};
  return s ? content_of(s->dict->of, &o, resources, (ApxCGPDFContent *)parent) : NULL;
}
CGPDFContentStreamRef CGPDFContentStreamRetain(CGPDFContentStreamRef c) { return (CGPDFContentStreamRef)[(id)c retain]; }
void CGPDFContentStreamRelease(CGPDFContentStreamRef c) { [(id)c release]; }
CFArrayRef CGPDFContentStreamGetStreams(CGPDFContentStreamRef c) {  // of CGPDFStreamRef, which are no objects
  if (!c) return NULL;
  NSArray *streams = ((ApxCGPDFContent *)c)->streams;
  CFMutableArrayRef all = CFArrayCreateMutable(NULL, (CFIndex)[streams count], NULL);
  for (NSValue *v in streams) CFArrayAppendValue(all, [v pointerValue]);
  return (CFArrayRef)[(id)all autorelease];
}
CGPDFObjectRef CGPDFContentStreamGetResource(CGPDFContentStreamRef ref, const char *category, const char *name) {
  for (ApxCGPDFContent *c = (ApxCGPDFContent *)ref; c; c = c->parent) {
    pthread_mutex_lock(&c->of->lock);
    const PDFObject *o = resource(c->resources, category, name);
    pthread_mutex_unlock(&c->of->lock);
    if (o->type != kCGPDFObjectTypeNull) return (CGPDFObjectRef)o;
  }
  return NULL;
}
CGPDFOperatorTableRef CGPDFOperatorTableCreate(void) {
  ApxCGPDFOperators *t = [[ApxCGPDFOperators alloc] init];
  t->calls = [[NSMutableDictionary alloc] init];
  return (CGPDFOperatorTableRef)t;
}
CGPDFOperatorTableRef CGPDFOperatorTableRetain(CGPDFOperatorTableRef t) { return (CGPDFOperatorTableRef)[(id)t retain]; }
void CGPDFOperatorTableRelease(CGPDFOperatorTableRef t) { [(id)t release]; }
void CGPDFOperatorTableSetCallback(CGPDFOperatorTableRef t, const char *name, CGPDFOperatorCallback f) {
  if (t && name) [((ApxCGPDFOperators *)t)->calls setObject:[NSValue valueWithPointer:(void *)f] forKey:[NSString stringWithUTF8String:name]];
}
CGPDFScannerRef CGPDFScannerCreate(CGPDFContentStreamRef c, CGPDFOperatorTableRef t, void *info) {
  ApxCGPDFScanner *s = [[ApxCGPDFScanner alloc] init];
  s->content = [(id)c retain];
  s->table = [(id)t retain];
  s->info = info;
  return (CGPDFScannerRef)s;
}
CGPDFScannerRef CGPDFScannerRetain(CGPDFScannerRef s) { return (CGPDFScannerRef)[(id)s retain]; }
void CGPDFScannerRelease(CGPDFScannerRef s) { [(id)s release]; }
CGPDFContentStreamRef CGPDFScannerGetContentStream(CGPDFScannerRef s) { return s ? (CGPDFContentStreamRef)((ApxCGPDFScanner *)s)->content : NULL; }
void CGPDFScannerStop(CGPDFScannerRef s) { if (s) ((ApxCGPDFScanner *)s)->stopped = true; }
bool CGPDFScannerScan(CGPDFScannerRef ref) {
  ApxCGPDFScanner *s = [[(id)ref retain] autorelease];
  if (!s || !s->content) return false;
  ApxCGPDFDocument *d = s->content->of;
  s->stopped = false;
  s->count = 0;
  pthread_mutex_lock(&d->lock);
  PDFArena *was = ApxPDFUse(d, &s->own);
  @autoreleasepool {
    NSMutableData *all = [NSMutableData data];
    for (NSValue *v in s->content->streams) {
      NSData *part = ApxPDFData([v pointerValue], NULL);
      if (part) [all appendData:part];
      [all appendBytes:"\n" length:1];
    }
    PDFReader r = {[all bytes], (const uint8_t *)[all bytes] + [all length], d, 0, 0, true};
    PDFObject o;
    while (!s->stopped && ApxPDFRead(&r, &o)) {
      if (o.type != PDF_WORD) { if (s->count < MOST_OPERANDS) s->operands[s->count++] = o; continue; }
      const char *name = o.name;
      if (!strcmp(name, "BI")) {  // documented: the operator is EI, and its operand the picture
        PDFStream *x = inline_image(&r, d, s->content->resources, inline_dict(&r, d));
        s->count = 0;
        if (x) s->operands[s->count++] = (PDFObject){.type = kCGPDFObjectTypeStream, .stream = x};
        name = "EI";
      }
      CGPDFOperatorCallback f = [[s->table->calls objectForKey:[NSString stringWithUTF8String:name] ?: @""] pointerValue];
      if (f) f((CGPDFScannerRef)s, s->info);
      s->count = 0;
    }
  }
  ApxPDFUse(d, was);
  pthread_mutex_unlock(&d->lock);
  return !s->stopped;
}
bool CGPDFScannerPopObject(CGPDFScannerRef ref, CGPDFObjectRef *v) {
  ApxCGPDFScanner *s = (ApxCGPDFScanner *)ref;
  if (!s || !s->count) return false;
  s->count--;
  if (v) *v = (CGPDFObjectRef)&s->operands[s->count];
  return true;
}
static bool pop_value(CGPDFScannerRef ref, CGPDFObjectType type, void *v) {  // one of another kind stays
  ApxCGPDFScanner *s = (ApxCGPDFScanner *)ref;
  if (!s || !s->count || !CGPDFObjectGetValue(&s->operands[s->count - 1], type, v)) return false;
  s->count--;
  return true;
}
bool CGPDFScannerPopBoolean(CGPDFScannerRef s, CGPDFBoolean *v) { return pop_value(s, kCGPDFObjectTypeBoolean, v); }
bool CGPDFScannerPopInteger(CGPDFScannerRef s, CGPDFInteger *v) { return pop_value(s, kCGPDFObjectTypeInteger, v); }
bool CGPDFScannerPopNumber(CGPDFScannerRef s, CGPDFReal *v) { return pop_value(s, kCGPDFObjectTypeReal, v); }
bool CGPDFScannerPopName(CGPDFScannerRef s, const char **v) { return pop_value(s, kCGPDFObjectTypeName, v); }
bool CGPDFScannerPopString(CGPDFScannerRef s, CGPDFStringRef *v) { return pop_value(s, kCGPDFObjectTypeString, v); }
bool CGPDFScannerPopArray(CGPDFScannerRef s, CGPDFArrayRef *v) { return pop_value(s, kCGPDFObjectTypeArray, v); }
bool CGPDFScannerPopDictionary(CGPDFScannerRef s, CGPDFDictionaryRef *v) { return pop_value(s, kCGPDFObjectTypeDictionary, v); }
bool CGPDFScannerPopStream(CGPDFScannerRef s, CGPDFStreamRef *v) { return pop_value(s, kCGPDFObjectTypeStream, v); }
