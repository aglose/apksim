// The fonts of PDF files (ISO 32000-1, 9.5 to 9.10): which glyph a character code is, how wide, and which text. Glyphs are paths: those of the
// font inside the file (runtime/outline.c), or of the nearest font there is here, made as wide as the file says. APX_NO_ARC
#import <CoreText/CoreText.h>
#import "ApxFonts.h"
#import "CGPDFInternal.h"
#include "CGPDFNames.h"
#include <iconv.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct Outlines Outlines;
Outlines *apx_outlines_open(const void *bytes, size_t n);
void apx_outlines_close(Outlines *o);
void apx_outlines_about(Outlines *o, int out[4], double heights[2]);
int apx_outlines_named(Outlines *o, const char *name);
int apx_outlines_coded(Outlines *o, int platform, int encoding, uint32_t code);
int apx_outlines_of_cid(Outlines *o, uint32_t cid);
double apx_outlines_glyph(Outlines *o, int glyph, void (*put)(void *, int, const double *), void *to);

static int by_name(const void *key, const void *at) { return strcmp(key, *(const char *const *)at); }
// The character of a name: also `uni20AC`, `u1F600` and one with a suffix, as `a.sc`. 0 if it is none.
static uint32_t character(const char *name) {
  if (!name) return 0;
  char base[64];
  size_t n = strcspn(name, "._");
  if (n && n < sizeof base && name[n] == '.') {
    memcpy(base, name, n);
    base[n] = 0;
    name = base;
  }
  const char *const *found = bsearch(name, NAMES, sizeof NAMES / sizeof *NAMES, sizeof *NAMES, by_name);
  if (found) return NAMES[((const char *)found - (const char *)NAMES) / (ptrdiff_t)sizeof *NAMES].is;
  size_t digits = 0;
  const char *hex = !strncmp(name, "uni", 3) ? name + 3 : *name == 'u' ? name + 1 : NULL;
  if (hex && (digits = strspn(hex, "0123456789ABCDEFabcdef")) >= 4 && !hex[digits]) return (uint32_t)strtoul(hex, NULL, 16);
  return 0;
}
static int number_in(const char *name) {  // `g12`, `glyph12`, `cid12`: a glyph's own number
  size_t n = strcspn(name, "0123456789");
  return name[n] && n <= 5 && strspn(name + n, "0123456789") == strlen(name + n) ? atoi(name + n) : 0;
}
static void put_path(void *to, int op, const double *v) {
  CGMutablePathRef p = to;
  if (op == kCGPathElementMoveToPoint) CGPathMoveToPoint(p, NULL, v[0], v[1]);
  else if (op == kCGPathElementAddLineToPoint) CGPathAddLineToPoint(p, NULL, v[0], v[1]);
  else if (op == kCGPathElementAddQuadCurveToPoint) CGPathAddQuadCurveToPoint(p, NULL, v[0], v[1], v[2], v[3]);
  else if (op == kCGPathElementAddCurveToPoint) CGPathAddCurveToPoint(p, NULL, v[0], v[1], v[2], v[3], v[4], v[5]);
  else CGPathCloseSubpath(p);
}

// ---- From codes to other numbers, and to text ----
typedef struct { uint32_t low, high, cid; int bytes; NSString *text; } Range;
typedef struct { Range *at; size_t count, room; struct { uint32_t low, high; int bytes; } spaces[64]; int spaceCount; bool vertical; } Map;
static uint32_t value(const PDFString *s) {
  uint32_t v = 0;
  for (size_t i = 0; i < s->length && i < 4; i++) v = v << 8 | s->bytes[i];
  return v;
}
static NSString *utf16(const PDFString *s, uint32_t add) {
  if (s->length < 2) return s->length ? [NSString stringWithFormat:@"%C", (unichar)(s->bytes[0] + add)] : @"";
  NSMutableData *d = [NSMutableData dataWithBytes:s->bytes length:s->length & ~(size_t)1];
  uint8_t *last = (uint8_t *)[d mutableBytes] + [d length] - 2;
  uint32_t v = ((uint32_t)last[0] << 8 | last[1]) + add;
  last[0] = (uint8_t)(v >> 8);
  last[1] = (uint8_t)v;
  return [[[NSString alloc] initWithData:d encoding:NSUTF16BigEndianStringEncoding] autorelease] ?: @"";
}
static void add_range(Map *m, Range r) {
  if (m->count == m->room) m->at = realloc(m->at, (m->room = m->room * 2 + 64) * sizeof *m->at);
  [r.text retain];
  m->at[m->count++] = r;
}
static int by_low(const void *a, const void *b) {
  const Range *x = a, *y = b;
  return x->bytes != y->bytes ? x->bytes - y->bytes : x->low < y->low ? -1 : x->low > y->low;
}
static void read_map(ApxCGPDFDocument *d, PDFStream *s, Map *m, int depth) {
  NSData *data = ApxPDFData(s, NULL);
  if (![data length] || depth > 4) return;
  PDFStream *under = ApxPDFStreamOf(ApxPDFGet(s->dict, "UseCMap"));
  if (under) read_map(d, under, m, depth + 1);
  if (ApxPDFNumber(ApxPDFGet(s->dict, "WMode"), 0) == 1) m->vertical = true;
  PDFReader r = {[data bytes], (const uint8_t *)[data bytes] + [data length], d, 0, 0, true};
  PDFObject last[3] = {{0}}, o;
  enum { NONE, SPACE, CID_RANGE, CID_CHAR, TEXT_RANGE, TEXT_CHAR } in = NONE;
  int have = 0;
  while (ApxPDFRead(&r, &o)) {
    if (o.type == PDF_WORD) {
      static const struct { const char *word; int is; } begins[] = {{"begincodespacerange", SPACE}, {"begincidrange", CID_RANGE}, {"begincidchar", CID_CHAR}, {"beginbfrange", TEXT_RANGE}, {"beginbfchar", TEXT_CHAR}};
      in = NONE;
      for (int i = 0; i < 5; i++) if (!strcmp(o.name, begins[i].word)) in = begins[i].is;
      if (!strcmp(o.name, "def") && have >= 2 && last[1].type == kCGPDFObjectTypeName && !strcmp(last[1].name, "WMode")) m->vertical = ApxPDFNumber(&last[0], 0) == 1;
      have = 0;
      continue;
    }
    if (in == NONE) { last[1] = last[0]; last[0] = o; have++; continue; }
    if (have == 3) have = 0;
    last[have++] = o;
    if (last[0].type != kCGPDFObjectTypeString) { have = 0; continue; }
    uint32_t low = value(last[0].string), high = low;
    int bytes = (int)last[0].string->length;
    if (in == SPACE && have == 2) {
      if (last[1].type == kCGPDFObjectTypeString && m->spaceCount < 64) {
        m->spaces[m->spaceCount].low = low;
        m->spaces[m->spaceCount].high = value(last[1].string);
        m->spaces[m->spaceCount++].bytes = bytes;
      }
      have = 0;
    } else if ((in == CID_CHAR || in == TEXT_CHAR) && have == 2) {
      if (in == CID_CHAR) add_range(m, (Range){low, high, (uint32_t)ApxPDFNumber(&o, 0), bytes, nil});
      else if (o.type == kCGPDFObjectTypeString) add_range(m, (Range){low, high, 0, bytes, utf16(o.string, 0)});
      have = 0;
    } else if ((in == CID_RANGE || in == TEXT_RANGE) && have == 3) {
      have = 0;
      if (last[1].type != kCGPDFObjectTypeString) continue;
      high = value(last[1].string);
      if (in == CID_RANGE) add_range(m, (Range){low, high, (uint32_t)ApxPDFNumber(&o, 0), bytes, nil});
      else if (o.type == kCGPDFObjectTypeString) add_range(m, (Range){low, high, 0, bytes, utf16(o.string, 0)});
      else if (o.type == kCGPDFObjectTypeArray)
        for (uint32_t i = 0; i < o.array->count && low + i <= high; i++)
          if (o.array->at[i].type == kCGPDFObjectTypeString) add_range(m, (Range){low + i, low + i, 0, bytes, utf16(o.array->at[i].string, 0)});
    }
  }
  if (!depth) mergesort(m->at, m->count, sizeof *m->at, by_low);
}
static const Range *range_of(const Map *m, uint32_t code, int bytes) {  // bytes 0: of any length
  for (int n = bytes ? bytes : 1; n <= (bytes ? bytes : 4); n++) {
    size_t lo = 0, hi = m->count;
    while (lo < hi) {  // the last that begins at or before it
      size_t mid = (lo + hi) / 2;
      const Range *r = &m->at[mid];
      if (r->bytes < n || (r->bytes == n && r->low <= code)) lo = mid + 1;
      else hi = mid;
    }
    for (size_t back = 0; back < 8 && lo > back; back++) {
      const Range *r = &m->at[lo - 1 - back];
      if (r->bytes != n) break;
      if (r->low <= code && code <= r->high) return r;
    }
  }
  return NULL;
}
static void free_map(Map *m) {
  for (size_t i = 0; i < m->count; i++) [m->at[i].text release];
  free(m->at);
}

// ---- Fonts ----
// The character maps by name (9.7.5.2) that are an older encoding of text, which iconv knows: enough for a font that is not in the file. `plain`: the
// CID of a space in one byte, for the widths; the others of ASCII follow it.
static const struct Legacy { const char *prefix, *charset; int plain; bool isJIS; } LEGACY[] = {
    {"90ms-RKSJ", "CP932", 231, false}, {"90msp-RKSJ", "CP932", 1, false}, {"90pv-RKSJ", "CP932", 1, false}, {"83pv-RKSJ", "CP932", 1, false}, {"Add-RKSJ", "CP932", 231, false},
    {"Ext-RKSJ", "CP932", 231, false}, {"EUC-", "EUC-JP", 231, false}, {"GBK-EUC", "GBK", 814, false}, {"GBKp-EUC", "GBK", 1, false}, {"GBK2K", "GB18030", 1, false},
    {"GB-EUC", "EUC-CN", 814, false}, {"GBpc-EUC", "EUC-CN", 1, false}, {"ETen-B5", "BIG5", 13648, false}, {"ETenms-B5", "BIG5", 1, false}, {"B5pc", "BIG5", 1, false},
    {"HKscs-B5", "BIG5-HKSCS", 1, false}, {"KSCms-UHC-HW", "CP949", 8094, false}, {"KSCms-UHC", "CP949", 1, false}, {"KSC-EUC", "CP949", 8094, false}, {"KSCpc-EUC", "CP949", 1, false},
    {"H", "EUC-JP", 0, true}, {"V", "EUC-JP", 0, true}};
static NSString *legacy_text(const struct Legacy *l, uint32_t code) {
  if (l->isJIS) code |= 0x8080;
  char in[2] = {(char)(code >> 8), (char)code}, *from = code > 255 ? in : in + 1;
  unichar out[4];
  char *to = (char *)out;
  size_t left = code > 255 ? 2 : 1, room = sizeof out;
  iconv_t cd = iconv_open("UTF-16LE", l->charset);
  if (cd == (iconv_t)-1) return nil;
  bool ok = iconv(cd, &from, &left, &to, &room) != (size_t)-1;
  iconv_close(cd);
  return ok ? [NSString stringWithCharacters:out length:(sizeof out - room) / 2] : nil;
}
typedef struct { double width; CGPathRef path; PDFStream *procedure; } Known;
@implementation ApxPDFFont {
  enum { SIMPLE, BY_CID, PROCEDURES } _kind;
  ApxCGPDFDocument *_of;  // which owns it
  PDFDict *_dict, *_resources, *_procedures;
  Outlines *_outlines;
  bool _isTrueType, _hasNames, _isByCID, _isSymbolic, _hasEncoding, _hasDifferences, _isVertical, _isUnicode;
  const char *_names[256];
  const uint16_t *_signs;  // of Symbol and Zapf Dingbats
  double _widths[256], _missing, _defaultWidth, _verticalOrigin, _verticalAdvance;
  PDFArray *_w;
  Map _codes, _texts;
  NSData *_glyphOfCID;
  CTFontRef _stand;  // in for a font that is not in the file
  bool _isOwnWidth;  // the file says no widths: those of the stand-in
  int _standard;     // the column of WIDTHS that fits the stand-in; -1 for Courier
  const struct Legacy *_legacy;
  CGAffineTransform _matrix;
  double _ascent, _descent;
  NSMutableDictionary *_known;
}
@synthesize isVertical = _isVertical, matrix = _matrix, resources = _resources, ascent = _ascent, descent = _descent;

+ (ApxPDFFont *)fontFor:(PDFDict *)dict {
  if (!dict) return nil;
  NSValue *id = [NSValue valueWithPointer:dict];
  ApxPDFFont *f = [dict->of->fonts objectForKey:id];
  if (f) return f;
  PDFArena *was = ApxPDFUse(dict->of, NULL);
  f = [[[ApxPDFFont alloc] _initWith:dict] autorelease];
  ApxPDFUse(dict->of, was);
  if (dict->of->fonts) [dict->of->fonts setObject:f forKey:id];
  return f;
}
- (void)dealloc {
  for (NSValue *v in [_known allValues]) {
    Known *k = [v pointerValue];
    CGPathRelease(k->path);
    free(k);
  }
  [_known release];
  [_glyphOfCID release];
  if (_stand) CFRelease(_stand);
  apx_outlines_close(_outlines);
  free_map(&_codes);
  free_map(&_texts);
  [super dealloc];
}
- (void)_takeStandInFor:(const char *)name flags:(int)flags weight:(double)weight {
  NSString *n = name ? [NSString stringWithUTF8String:name] : nil;
  if ([n length] > 7 && [n characterAtIndex:6] == '+') n = [n substringFromIndex:7];  // a part of a font
  NSString *plain = [[n stringByReplacingOccurrencesOfString:@"," withString:@"-"] stringByReplacingOccurrencesOfString:@" " withString:@""];
  NSString *low = [plain lowercaseString] ?: @"";
#define HAS(s) ([low rangeOfString:@s].length > 0)
  bool bold = HAS("bold") || HAS("black") || HAS("heavy") || HAS("demi") || weight >= 600 || (flags & 1 << 18), slanted = HAS("italic") || HAS("oblique") || (flags & 1 << 6);
  bool italic = slanted;
  if ([low hasPrefix:@"symbol"]) _signs = SYMBOL;
  if ([low hasPrefix:@"zapfdingbats"]) _signs = DINGBATS;
  NSString *family = HAS("courier") || HAS("mono") || (flags & 1) ? @"Courier New" : HAS("times") || HAS("serif") || HAS("georgia") || HAS("roman") || HAS("garamond") || (flags & 2) ? @"Times New Roman" : @"Helvetica";
  if (HAS("sansserif") || HAS("sans-serif") || HAS("arial") || HAS("helvetica")) family = @"Helvetica";
#undef HAS
  _standard = [family isEqualToString:@"Courier New"] ? -1 : [family isEqualToString:@"Helvetica"] ? bold : 2 + bold + 2 * italic;
  ApxFontFace *face = plain ? [ApxFontFace faceNamed:plain] : nil;
  if (!face) face = [ApxFontFace faceInFamily:family weight:bold ? 700 : 400 italic:slanted] ?: [ApxFontFace systemFaceWithWeight:bold ? 700 : 400 italic:slanted design:ApxDesignDefault];
  _stand = CTFontCreateWithName((CFStringRef)[face postScriptName], 1000, NULL);
  if (!_ascent) _ascent = face->ascent;
  if (!_descent) _descent = -face->descent;
}
- (void)_readEncoding:(bool)isEmbedded {
  const PDFObject *e = ApxPDFGet(_dict, "Encoding");
  PDFDict *d = ApxPDFDictOf(e);
  const char *base = ApxPDFNameOf(d ? ApxPDFGet(d, "BaseEncoding") : e);
  const char *const *t = NULL;
  if (base) t = !strcmp(base, "WinAnsiEncoding") ? WINDOWS : !strcmp(base, "MacRomanEncoding") ? MACINTOSH : !strcmp(base, "StandardEncoding") ? STANDARD : NULL;
  _hasEncoding = t != NULL;
  if (!t && !isEmbedded && !_signs) t = STANDARD;
  if (!t && !_isSymbolic && isEmbedded && _isTrueType) t = STANDARD;
  for (int i = 0; t && i < 256; i++) _names[i] = t[i];
  PDFArray *differences = ApxPDFArrayOf(ApxPDFGet(d, "Differences"));
  int at = 0;
  for (size_t i = 0; differences && i < differences->count; i++) {
    const PDFObject *o = ApxPDFAt(differences, i);
    if (o->type == kCGPDFObjectTypeName) { if (at >= 0 && at < 256) _names[at] = o->name; at++; _hasDifferences = true; }
    else at = (int)ApxPDFNumber(o, at);
  }
}
- (id)_initWith:(PDFDict *)dict {
  if (!(self = [super init])) return nil;
  _of = dict->of;
  _dict = dict;
  _known = [[NSMutableDictionary alloc] init];
  _matrix = CGAffineTransformMakeScale(0.001, 0.001);
  const char *subtype = ApxPDFNameOf(ApxPDFGet(dict, "Subtype")) ?: "", *name = ApxPDFNameOf(ApxPDFGet(dict, "BaseFont"));
  PDFStream *texts = ApxPDFStreamOf(ApxPDFGet(dict, "ToUnicode"));
  if (texts) read_map(_of, texts, &_texts, 0);
  PDFDict *own = dict;
  if (!strcmp(subtype, "Type0")) {
    _kind = BY_CID;
    own = ApxPDFDictOf(ApxPDFAt(ApxPDFArrayOf(ApxPDFGet(dict, "DescendantFonts")), 0));
    const PDFObject *e = ApxPDFGet(dict, "Encoding");
    const char *map = ApxPDFNameOf(e);
    if (e->type == kCGPDFObjectTypeStream) {
      read_map(_of, e->stream, &_codes, 0);
      _isVertical = _codes.vertical;
    } else if (map) {
      size_t n = strlen(map);
      _isVertical = n > 2 && !strcmp(map + n - 2, "-V");
      _isUnicode = !strncmp(map, "Uni", 3) && (strstr(map, "UCS2") || strstr(map, "UTF16"));
      for (size_t i = 0; !_isUnicode && !_legacy && i < sizeof LEGACY / sizeof *LEGACY; i++) {
        size_t k = strlen(LEGACY[i].prefix);
        if (LEGACY[i].isJIS ? !strcmp(map, LEGACY[i].prefix) : !strncmp(map, LEGACY[i].prefix, k)) _legacy = &LEGACY[i];
      }
      if (!strcmp(map, "V")) _isVertical = true;
      bool isInside = ApxPDFGet(ApxPDFDictOf(ApxPDFGet(own, "FontDescriptor")), "FontFile3")->type == kCGPDFObjectTypeStream || ApxPDFGet(ApxPDFDictOf(ApxPDFGet(own, "FontDescriptor")), "FontFile2")->type == kCGPDFObjectTypeStream;
      if (strncmp(map, "Identity", 8) && ((!_isUnicode && !_legacy) || isInside)) apx_gap([[NSString stringWithFormat:@"CGPDFDocument: the character map %s", map] UTF8String]);
    }
    _defaultWidth = ApxPDFNumber(ApxPDFGet(own, "DW"), 1000) / 1000;
    _w = ApxPDFArrayOf(ApxPDFGet(own, "W"));
    double v[2] = {880, -1000};
    ApxPDFNumbers(ApxPDFArrayOf(ApxPDFGet(own, "DW2")), v, 2);
    _verticalOrigin = v[0] / 1000;
    _verticalAdvance = v[1] / 1000;
    PDFStream *glyphs = ApxPDFStreamOf(ApxPDFGet(own, "CIDToGIDMap"));
    if (glyphs) _glyphOfCID = [ApxPDFData(glyphs, NULL) copy];
  }
  PDFDict *about = ApxPDFDictOf(ApxPDFGet(own, "FontDescriptor"));
  int flags = (int)ApxPDFNumber(ApxPDFGet(about, "Flags"), 0);
  _isSymbolic = flags & 4;
  _ascent = ApxPDFNumber(ApxPDFGet(about, "Ascent"), 0) / 1000;
  _descent = ApxPDFNumber(ApxPDFGet(about, "Descent"), 0) / 1000;
  if (_descent > 0) _descent = -_descent;
  if (!strcmp(subtype, "Type3")) {
    _kind = PROCEDURES;
    _matrix = ApxPDFMatrix(ApxPDFGet(dict, "FontMatrix"));
    _procedures = ApxPDFDictOf(ApxPDFGet(dict, "CharProcs"));
    _resources = ApxPDFDictOf(ApxPDFGet(dict, "Resources"));
    [self _readEncoding:true];
  } else {
    static const char *const files[] = {"FontFile", "FontFile2", "FontFile3"};
    for (int i = 0; !_outlines && i < 3; i++) {
      PDFStream *file = ApxPDFStreamOf(ApxPDFGet(about, files[i]));
      NSData *data = file ? ApxPDFData(file, NULL) : nil;
      if ([data length]) _outlines = apx_outlines_open([data bytes], [data length]);
    }
    if (_outlines) {
      int a[4];
      double heights[2];
      apx_outlines_about(_outlines, a, heights);
      _isTrueType = a[2] == 1 || (a[2] == 2 && ApxPDFGet(about, "FontFile2")->type == kCGPDFObjectTypeStream);
      _hasNames = a[2] != 1;
      _isByCID = a[3];
      if (!_ascent) _ascent = heights[0];
      if (!_descent) _descent = heights[1];
    } else {
      [self _takeStandInFor:name flags:flags weight:ApxPDFNumber(ApxPDFGet(about, "FontWeight"), 400)];
    }
    if (_kind == SIMPLE) [self _readEncoding:_outlines != NULL];
  }
  if (_kind != BY_CID) {
    PDFArray *w = ApxPDFArrayOf(ApxPDFGet(dict, "Widths"));
    double by = _kind == PROCEDURES ? fabs(_matrix.a) > 0 ? _matrix.a : 0.001 : 0.001;
    int first = (int)ApxPDFNumber(ApxPDFGet(dict, "FirstChar"), 0);
    _missing = ApxPDFNumber(ApxPDFGet(about, "MissingWidth"), 0) * by;
    for (int i = 0; i < 256; i++) _widths[i] = i >= first && w && (size_t)(i - first) < w->count ? ApxPDFNumber(ApxPDFAt(w, (size_t)(i - first)), 0) * by : _missing;
    _isOwnWidth = !w;
    if (!w && _stand) {  // 9.6.2.2: one of the fourteen fonts of the standard, whose widths a reader has to know
      for (int i = 0; i < 256; i++) {
        if (_signs) { _widths[i] = SIGN_WIDTHS[_signs == DINGBATS][i] / 1000.0; continue; }
        const char *const *found = _names[i] ? bsearch(_names[i], WIDTHS, sizeof WIDTHS / sizeof *WIDTHS, sizeof *WIDTHS, by_name) : NULL;
        size_t at = found ? (size_t)((const char *)found - (const char *)WIDTHS) / sizeof *WIDTHS : 0;
        _widths[i] = _standard < 0 ? 0.6 : found ? WIDTHS[at].wide[_standard] / 1000.0 : 0;
      }
      _isOwnWidth = false;
    }
  }
  if (!_ascent && !_descent) _ascent = 0.75, _descent = -0.25;
  return self;
}
- (double)_widthOfCID:(uint32_t)cid {  // `c [w ...]` and `first last w`
  for (size_t i = 0; _w && i + 1 < _w->count;) {
    double first = ApxPDFNumber(ApxPDFAt(_w, i), -1);
    const PDFObject *o = ApxPDFAt(_w, i + 1);
    if (o->type == kCGPDFObjectTypeArray) {
      if (cid >= first && cid < first + (double)o->array->count) return ApxPDFNumber(ApxPDFAt(o->array, cid - (size_t)first), 0) / 1000;
      i += 2;
    } else {
      if (cid >= first && cid <= ApxPDFNumber(o, -1)) return ApxPDFNumber(ApxPDFAt(_w, i + 2), 0) / 1000;
      i += 3;
    }
  }
  return _defaultWidth;
}
- (int)_glyphOf:(uint32_t)code {
  const char *name = _names[code];
  int g = 0;
  if (!_isTrueType) {
    if (name) g = apx_outlines_named(_outlines, name) ?: number_in(name);
    return g ?: apx_outlines_coded(_outlines, -1, 0, code) ?: STANDARD[code] && !name ? apx_outlines_named(_outlines, STANDARD[code]) : g;
  }
  if (name && ((_hasEncoding && !_isSymbolic) || _hasDifferences || !_isSymbolic)) {
    uint32_t u = character(name);
    if (u) g = apx_outlines_coded(_outlines, 3, 1, u) ?: apx_outlines_coded(_outlines, 0, 3, u);
    if (!g) g = apx_outlines_coded(_outlines, 3, 0, 0xF000 + code);  // a map of its own codes is right where one of Macintosh would be a guess
    for (uint32_t i = 32; !g && i < 256; i++) if (MACINTOSH[i] && !strcmp(MACINTOSH[i], name)) g = apx_outlines_coded(_outlines, 1, 0, i);
    if (!g) g = apx_outlines_named(_outlines, name) ?: number_in(name);
  }
  return g ?: apx_outlines_coded(_outlines, 3, 0, code) ?: apx_outlines_coded(_outlines, 3, 0, 0xF000 + code) ?: apx_outlines_coded(_outlines, 1, 0, code)
           ?: apx_outlines_coded(_outlines, 3, 1, character(WINDOWS[code])) ?: apx_outlines_coded(_outlines, -1, 0, code)
           ?: apx_outlines_coded(_outlines, 0, 0, code) ?: apx_outlines_coded(_outlines, 0, 1, code) ?: apx_outlines_coded(_outlines, 0, 3, code);
}
// From the font that stands in for it: as wide as the file says that its own is.
- (void)_standInFor:(NSString *)text into:(Known *)k {
  if (![text length] || !_stand) return;
  CTFontRef font = CTFontCreateForString(_stand, (CFStringRef)text, CFRangeMake(0, (CFIndex)[text length]));
  unichar u[8] = {0};
  CGGlyph g[8] = {0};
  CFIndex n = (CFIndex)MIN([text length], 8);
  [text getCharacters:u range:NSMakeRange(0, (NSUInteger)n)];
  CTFontGetGlyphsForCharacters(font, u, g, n);
  double advance = CTFontGetAdvancesForGlyphs(font, kCTFontOrientationHorizontal, g, NULL, n) / 1000;
  if (_isOwnWidth || !k->width) k->width = advance;
  double by = k->width > 0 && advance > 0 && !_isOwnWidth && fabs(k->width / advance - 1) > 0.01 ? k->width / advance : 1, x = 0;
  if (by > 1) by = 1;  // a narrow glyph keeps its shape in a wide place
  CGMutablePathRef all = CGPathCreateMutable();
  for (CFIndex i = 0; i < n; i++) {
    CGAffineTransform m = CGAffineTransformMake(0.001 * by, 0, 0, 0.001, x * by, 0);
    CGPathRef p = g[i] ? CTFontCreatePathForGlyph(font, g[i], &m) : NULL;
    if (p) CGPathAddPath(all, NULL, p);
    CGPathRelease(p);
    x += CTFontGetAdvancesForGlyphs(font, kCTFontOrientationHorizontal, &g[i], NULL, 1) / 1000;
  }
  k->path = all;
  CFRelease(font);
}
- (Known *)_known:(uint32_t)code bytes:(int)bytes {
  NSNumber *key = [NSNumber numberWithUnsignedLongLong:(uint64_t)bytes << 32 | code];
  Known *k = [[_known objectForKey:key] pointerValue];
  if (k) return k;
  k = calloc(1, sizeof *k);
  [_known setObject:[NSValue valueWithPointer:k] forKey:key];
  int g = 0;
  if (_kind == PROCEDURES) {
    k->width = _widths[code & 255];
    k->procedure = _names[code & 255] ? ApxPDFStreamOf(ApxPDFGet(_procedures, _names[code & 255])) : NULL;
    return k;
  }
  if (_kind == SIMPLE) {
    k->width = _widths[code & 255];
    if (_outlines) g = [self _glyphOf:code & 255];
    else [self _standInFor:[self textOf:code] into:k];
  } else {
    const Range *r = _codes.count ? range_of(&_codes, code, bytes) : NULL;
    uint32_t cid = r ? r->cid + code - r->low : _codes.count ? 0 : code;
    if (_legacy) cid = bytes == 1 && code >= 32 && code < 127 ? (uint32_t)_legacy->plain + code - 32 : UINT32_MAX;  // the rest is as wide as most
    k->width = [self _widthOfCID:cid];
    if (!_outlines) [self _standInFor:[self textOf:code] into:k];
    else if (_glyphOfCID) g = cid * 2 + 1 < [_glyphOfCID length] ? ((const uint8_t *)[_glyphOfCID bytes])[cid * 2] << 8 | ((const uint8_t *)[_glyphOfCID bytes])[cid * 2 + 1] : 0;
    else g = _isByCID ? apx_outlines_of_cid(_outlines, cid) : (int)cid;
  }
  if (_outlines) {
    CGMutablePathRef p = CGPathCreateMutable();
    double advance = apx_outlines_glyph(_outlines, g, put_path, p);
    if (_isOwnWidth && advance >= 0) k->width = advance;
    k->path = p;
  }
  return k;
}
- (size_t)next:(const uint8_t *)p length:(size_t)n into:(PDFGlyph *)out {
  if (!n) return 0;
  int bytes = _kind == BY_CID ? 2 : 1;
  if (_codes.spaceCount) {
    uint32_t code = 0;
    bool found = false;
    for (int k = 1; !found && k <= 4 && (size_t)k <= n; k++) {
      code = code << 8 | p[k - 1];
      for (int i = 0; !found && i < _codes.spaceCount; i++) {
        if (_codes.spaces[i].bytes != k) continue;
        found = true;
        for (int b = 0; b < k; b++) {  // each byte in its own range
          uint32_t x = code >> (8 * b) & 255;
          found &= x >= (_codes.spaces[i].low >> (8 * b) & 255) && x <= (_codes.spaces[i].high >> (8 * b) & 255);
        }
      }
      if (found) bytes = k;
    }
    if (!found) bytes = _codes.spaces[0].bytes ?: 1;
  } else if (_legacy && !_legacy->isJIS) {
    bytes = *p < 0x81 || (!strcmp(_legacy->charset, "CP932") && *p >= 0xA0 && *p < 0xE0) || *p == 0xFF ? 1 : 2;
  }
  bytes = (int)MIN((size_t)bytes, n);
  uint32_t code = 0;
  for (int i = 0; i < bytes; i++) code = code << 8 | p[i];
  Known *k = [self _known:code bytes:bytes];
  *out = (PDFGlyph){code, bytes, k->width, k->path, k->procedure, bytes == 1 && code == 32, 0, 0};
  if (_isVertical) {
    out->vx = k->width / 2;
    out->vy = _verticalOrigin;
    out->width = _verticalAdvance;
  }
  return (size_t)bytes;
}
- (NSString *)textOf:(uint32_t)code {
  const Range *r = _texts.count ? range_of(&_texts, code, 0) : NULL;
  if (r) {
    uint32_t add = code - r->low;
    if (!add || ![r->text length]) return r->text;
    NSUInteger last = [r->text length] - 1;
    return [[r->text substringToIndex:last] stringByAppendingFormat:@"%C", (unichar)([r->text characterAtIndex:last] + add)];
  }
  if (_kind == BY_CID) {
    if (_legacy) return legacy_text(_legacy, code);
    if (_isUnicode) return [NSString stringWithFormat:@"%C", (unichar)code];
    // Glyphs of a font that is neither here nor told about: most TrueType fonts begin with ASCII in this order. UNDOCUMENTED
    return !_outlines && !_codes.count && code >= 3 && code <= 97 ? [NSString stringWithFormat:@"%C", (unichar)(code + 29)] : nil;
  }
  const char *const *sign = _signs == DINGBATS && _names[code & 255] ? bsearch(_names[code & 255], DINGBAT_NAMES, sizeof DINGBAT_NAMES / sizeof *DINGBAT_NAMES, sizeof *DINGBAT_NAMES, by_name) : NULL;
  uint32_t u = sign ? DINGBAT_NAMES[(size_t)((const char *)sign - (const char *)DINGBAT_NAMES) / sizeof *DINGBAT_NAMES].is : _names[code & 255] ? character(_names[code & 255]) : _signs ? _signs[code & 255] : character(WINDOWS[code & 255]);
  if (!u) return nil;
  if (u < 0x10000) return [NSString stringWithFormat:@"%C", (unichar)u];
  unichar pair[2] = {(unichar)(0xD7C0 + (u >> 10)), (unichar)(0xDC00 | (u & 0x3FF))};
  return [NSString stringWithCharacters:pair length:2];
}
@end
