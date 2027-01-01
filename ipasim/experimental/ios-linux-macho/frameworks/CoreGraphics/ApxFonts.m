#import "ApxFonts.h"
#include <math.h>
#include <string.h>

typedef struct {
  const char *family;
  const char *host;  // NULL: the system font
  double ascent, descent, leading, cap, x;
  const char *faces;  // PostScriptName:weight[i]
} Known;

// The families iOS has that apps ask for by name, with their real vertical metrics. The glyphs are the nearest host
// font's.
static const Known known[] = {
    {"Helvetica", NULL, .92, .23, 0, .7202, .5229,
     "Helvetica:400 Helvetica-Bold:700 Helvetica-Oblique:400i Helvetica-BoldOblique:700i Helvetica-Light:300 "
     "Helvetica-LightOblique:300i"},
    {"Helvetica Neue", NULL, .952, .213, .028, .714, .517,
     "HelveticaNeue:400 HelveticaNeue-UltraLight:100 HelveticaNeue-Thin:200 HelveticaNeue-Light:300 "
     "HelveticaNeue-Medium:500 "
     "HelveticaNeue-Bold:700 HelveticaNeue-CondensedBold:700 HelveticaNeue-CondensedBlack:900 "
     "HelveticaNeue-Italic:400i "
     "HelveticaNeue-UltraLightItalic:100i HelveticaNeue-ThinItalic:200i HelveticaNeue-LightItalic:300i "
     "HelveticaNeue-MediumItalic:500i "
     "HelveticaNeue-BoldItalic:700i"},
    {"Arial", NULL, .9052734, .2119141, .0327148, .7163, .5186,
     "ArialMT:400 Arial-BoldMT:700 Arial-ItalicMT:400i Arial-BoldItalicMT:700i"},
    {"Avenir", NULL, 1, .366, 0, .708, .468,
     "Avenir-Book:400 Avenir-Roman:400 Avenir-Light:300 Avenir-Medium:500 Avenir-Heavy:700 Avenir-Black:900 "
     "Avenir-BookOblique:400i "
     "Avenir-Oblique:400i Avenir-LightOblique:300i Avenir-MediumOblique:500i Avenir-HeavyOblique:700i "
     "Avenir-BlackOblique:900i"},
    {"Avenir Next", NULL, 1, .366, 0, .708, .468,
     "AvenirNext-Regular:400 AvenirNext-UltraLight:200 AvenirNext-Medium:500 AvenirNext-DemiBold:600 "
     "AvenirNext-Bold:700 AvenirNext-Heavy:900 "
     "AvenirNext-Italic:400i AvenirNext-UltraLightItalic:200i AvenirNext-MediumItalic:500i "
     "AvenirNext-DemiBoldItalic:600i "
     "AvenirNext-BoldItalic:700i AvenirNext-HeavyItalic:900i"},
    {"Avenir Next Condensed", NULL, 1, .366, 0, .708, .468,
     "AvenirNextCondensed-Regular:400 AvenirNextCondensed-Medium:500 AvenirNextCondensed-DemiBold:600 "
     "AvenirNextCondensed-Bold:700"},
    {"Georgia", "DejaVu Serif", .9169922, .2192383, 0, .6924, .4814,
     "Georgia:400 Georgia-Bold:700 Georgia-Italic:400i Georgia-BoldItalic:700i"},
    {"Times New Roman", "DejaVu Serif", .8911133, .2163086, .0424805, .6621, .4473,
     "TimesNewRomanPSMT:400 TimesNewRomanPS-BoldMT:700 TimesNewRomanPS-ItalicMT:400i "
     "TimesNewRomanPS-BoldItalicMT:700i"},
    {"Palatino", "DejaVu Serif", 1.0498047, .2827148, 0, .7168, .4692,
     "Palatino-Roman:400 Palatino-Bold:700 Palatino-Italic:400i Palatino-BoldItalic:700i"},
    {"Baskerville", "DejaVu Serif", .8972168, .2460938, 0, .6719, .3984,
     "Baskerville:400 Baskerville-SemiBold:600 Baskerville-Bold:700 Baskerville-Italic:400i "
     "Baskerville-BoldItalic:700i"},
    {"Didot", "DejaVu Serif", .9399414, .3090820, .0239258, .7070, .4350, "Didot:400 Didot-Bold:700 Didot-Italic:400i"},
    {"Hoefler Text", "DejaVu Serif", .7200928, .2797852, 0, .6680, .4297,
     "HoeflerText-Regular:400 HoeflerText-Black:900 HoeflerText-Italic:400i HoeflerText-BlackItalic:900i"},
    {"Cochin", "DejaVu Serif", .8969727, .25, 0, .6460, .3770,
     "Cochin:400 Cochin-Bold:700 Cochin-Italic:400i Cochin-BoldItalic:700i"},
    {"American Typewriter", "DejaVu Serif", .9150391, .2368164, 0, .7290, .5080,
     "AmericanTypewriter:400 AmericanTypewriter-Light:300 AmericanTypewriter-Semibold:600 AmericanTypewriter-Bold:700"},
    {"Courier", "Courier", .7539063, .2460938, 0, .5811, .4341,
     "Courier:400 Courier-Bold:700 Courier-Oblique:400i Courier-BoldOblique:700i"},
    {"Courier New", "Courier", .8325195, .3002930, 0, .5713, .4229,
     "CourierNewPSMT:400 CourierNewPS-BoldMT:700 CourierNewPS-ItalicMT:400i CourierNewPS-BoldItalicMT:700i"},
    {"Menlo", "DejaVu Sans Mono", .9282227, .2358398, 0, .7290, .5469,
     "Menlo-Regular:400 Menlo-Bold:700 Menlo-Italic:400i Menlo-BoldItalic:700i"},
    {"Verdana", "DejaVu Sans", 1.0053711, .2099609, 0, .7271, .5454,
     "Verdana:400 Verdana-Bold:700 Verdana-Italic:400i Verdana-BoldItalic:700i"},
    {"Trebuchet MS", NULL, .9389648, .2221680, 0, .7158, .5229,
     "TrebuchetMS:400 TrebuchetMS-Bold:700 TrebuchetMS-Italic:400i Trebuchet-BoldItalic:700i"},
    {"Futura", NULL, 1.0390625, .2597656, .0297852, .7560, .4320,
     "Futura-Medium:500 Futura-Bold:700 Futura-MediumItalic:500i Futura-CondensedMedium:500 "
     "Futura-CondensedExtraBold:900"},
    {"Gill Sans", NULL, .9179688, .2304688, .0117188, .6820, .4490,
     "GillSans:400 GillSans-Light:300 GillSans-SemiBold:600 GillSans-Bold:700 GillSans-Italic:400i "
     "GillSans-BoldItalic:700i GillSans-UltraBold:900"},
    {"Optima", NULL, .9189453, .2675781, .0, .6890, .4590,
     "Optima-Regular:400 Optima-Bold:700 Optima-ExtraBlack:900 Optima-Italic:400i Optima-BoldItalic:700i"},
    {"Marker Felt", NULL, .8984375, .25, 0, .7, .5, "MarkerFelt-Thin:500 MarkerFelt-Wide:800"},
    {"Noteworthy", NULL, 1.2900391, .32, 0, .7, .5, "Noteworthy-Light:400 Noteworthy-Bold:700"},
    {"Chalkboard SE", NULL, 1.1137695, .2915039, 0, .7, .5,
     "ChalkboardSE-Regular:400 ChalkboardSE-Light:300 ChalkboardSE-Bold:700"},
    {"Chalkduster", NULL, .9799805, .2759766, 0, .7, .5, "Chalkduster:700"},
    {"Copperplate", "DejaVu Serif", .7629395, .2480469, 0, .57, .47,
     "Copperplate:400 Copperplate-Light:300 Copperplate-Bold:700"},
    {"Snell Roundhand", "DejaVu Serif", .9421387, .3190918, 0, .7, .4,
     "SnellRoundhand:400 SnellRoundhand-Bold:700 SnellRoundhand-Black:900"},
    {"PingFang SC", NULL, 1.06, .34, 0, .86, .6,
     "PingFangSC-Regular:400 PingFangSC-Ultralight:100 PingFangSC-Thin:200 PingFangSC-Light:300 PingFangSC-Medium:500 "
     "PingFangSC-Semibold:600"},
    {"PingFang TC", NULL, 1.06, .34, 0, .86, .6,
     "PingFangTC-Regular:400 PingFangTC-Ultralight:100 PingFangTC-Thin:200 PingFangTC-Light:300 PingFangTC-Medium:500 "
     "PingFangTC-Semibold:600"},
    {"PingFang HK", NULL, 1.06, .34, 0, .86, .6,
     "PingFangHK-Regular:400 PingFangHK-Ultralight:100 PingFangHK-Thin:200 PingFangHK-Light:300 PingFangHK-Medium:500 "
     "PingFangHK-Semibold:600"},
    {"Hiragino Sans", NULL, .88, .12, .5, .777, .537, "HiraginoSans-W3:300 HiraginoSans-W6:600"},
    {"Hiragino Mincho ProN", NULL, .88, .12, .5, .777, .537, "HiraMinProN-W3:300 HiraMinProN-W6:600"},
    {"Hiragino Maru Gothic ProN", NULL, .88, .12, .5, .777, .537, "HiraMaruProN-W4:400"},
    {"Apple SD Gothic Neo", NULL, .9, .3, 0, .7, .5,
     "AppleSDGothicNeo-Regular:400 AppleSDGothicNeo-Thin:100 AppleSDGothicNeo-UltraLight:200 "
     "AppleSDGothicNeo-Light:300 "
     "AppleSDGothicNeo-Medium:500 AppleSDGothicNeo-SemiBold:600 AppleSDGothicNeo-Bold:700"},
    {"Apple Color Emoji", NULL, 1, .3125, 0, .7, .5, "AppleColorEmoji:400"},
};
// Names of fonts that were in iOS before, which find the ones that took their place.
static const char *const formerly[][2] = {
    {"Heiti SC", "PingFangSC-Regular"},
    {"STHeitiSC-Light", "PingFangSC-Light"},
    {"STHeitiSC-Medium", "PingFangSC-Medium"},
    {"Heiti TC", "PingFangTC-Regular"},
    {"STHeitiTC-Light", "PingFangTC-Light"},
    {"STHeitiTC-Medium", "PingFangTC-Medium"},
    {"Hiragino Kaku Gothic ProN", "HiraginoSans-W3"},
    {"HiraKakuProN-W3", "HiraginoSans-W3"},
    {"HiraKakuProN-W6", "HiraginoSans-W6"},
};

@interface ApxFontFace ()
- (instancetype)initWithName:(NSString *)name family:(NSString *)family;
- (NSArray<NSDictionary *> *)axes_;
@end

@implementation ApxFontFace {
  const Known *_known;
  NSString *_host;       // what apx_font calls it, nil: the system font
  ApxFontFace *_plain;   // of a face with a width, features or axes: the one without
  NSString *_features;
}
@synthesize postScriptName = _postScriptName, familyName = _familyName, styleName = _styleName;

static NSMutableDictionary<NSString *, ApxFontFace *> *byName;      // lower-case PostScript, full and family names
static NSMutableDictionary<NSString *, NSMutableArray<ApxFontFace *> *> *byFamily;
static NSMutableDictionary<NSString *, ApxFontFace *> *systemFaces;
static NSMutableArray<NSString *> *families;

- (instancetype)initWithName:(NSString *)name family:(NSString *)family {
  if ((self = [super init])) {
    _postScriptName = [name copy];
    _familyName = [family copy];
  }
  return self;
}

- (void)setStyle {
  static const char *const names[] = {"Ultralight", "Thin", "Light", "Regular", "Medium",
                                      "Semibold",   "Bold", "Heavy", "Black"};
  int i = (weight + 50) / 100 - 1;
  NSString *w = [NSString stringWithUTF8String:names[i < 0 ? 0 : i > 8 ? 8 : i]];
  _styleName = !italic ? w : [w isEqualToString:@"Regular"] ? @"Italic" : [w stringByAppendingString:@" Italic"];
}

static void add(ApxFontFace *face, NSString *full) {
  NSString *family = face.familyName;
  NSMutableArray *list = byFamily[family.lowercaseString];
  if (!list) {
    list = byFamily[family.lowercaseString] = [NSMutableArray array];
    [families addObject:family];
  }
  for (ApxFontFace *f in list)
    if ([f.postScriptName isEqualToString:face.postScriptName]) return;
  [list addObject:face];
  byName[face.postScriptName.lowercaseString] = face;
  if (full && !byName[full.lowercaseString]) byName[full.lowercaseString] = face;
}

+ (void)load_ {
  static BOOL done;
  if (done) return;
  done = YES;
  byName = [NSMutableDictionary dictionary];
  byFamily = [NSMutableDictionary dictionary];
  systemFaces = [NSMutableDictionary dictionary];
  families = [NSMutableArray array];
  for (size_t i = 0; i < sizeof known / sizeof *known; i++) {
    const Known *k = &known[i];
    NSString *family = [NSString stringWithUTF8String:k->family];
    for (NSString *entry in [[NSString stringWithUTF8String:k->faces] componentsSeparatedByString:@" "]) {
      NSArray<NSString *> *parts = [entry componentsSeparatedByString:@":"];
      ApxFontFace *f = [[ApxFontFace alloc] initWithName:parts[0] family:family];
      f->weight = parts[1].intValue;
      f->italic = [parts[1] hasSuffix:@"i"];
      f->_known = k;
      f->ascent = k->ascent, f->descent = k->descent, f->leading = k->leading, f->capHeight = k->cap, f->xHeight = k->x;
      [f setStyle];
      add(f, nil);
    }
  }
  for (size_t i = 0; i < sizeof formerly / sizeof *formerly; i++)
    byName[[NSString stringWithUTF8String:formerly[i][0]].lowercaseString] =
        byName[[NSString stringWithUTF8String:formerly[i][1]].lowercaseString];
  // The app's own fonts, which may bring families of the same names.
  NSBundle *bundle = [NSBundle mainBundle];
  for (id file in [bundle objectForInfoDictionaryKey:@"UIAppFonts"]) {
    if (![file isKindOfClass:[NSString class]]) continue;
    NSString *path = [bundle.bundlePath stringByAppendingPathComponent:file];
    if (![self registerFile:path].count)
      apx_log([NSString stringWithFormat:@"UIAppFonts: cannot use %@", file].UTF8String);
  }
}

- (ApxFont *)font_ {
  // Made when first used: hundreds of faces are known, a few are drawn.
  if (!font && _known) font = apx_font(_known->host, weight, italic);
  return font;
}

+ (ApxFontFace *)systemFaceWithWeight:(int)w italic:(BOOL)it design:(ApxFontDesign)d {
  w = w < 100 ? 100 : w > 900 ? 900 : (w + 50) / 100 * 100;
  @synchronized([ApxFontFace class]) {
    [self load_];
    NSString *key = [NSString stringWithFormat:@"%d %d %d", w, it, d];
    ApxFontFace *f = systemFaces[key];
    if (f) return f;
    static const char *const weights[] = {"Ultralight", "Thin", "Light", "Regular", "Medium",
                                          "Semibold",   "Bold", "Heavy", "Black"};
    static const char *const prefixes[] = {".SFUI", ".SFUIMono", ".NewYork", ".SFUIRounded", ".SFUI"};
    static const char *const groups[] = {".AppleSystemUIFont", ".AppleSystemUIFontMonospaced",
                                         ".AppleSystemUIFontSerif", ".AppleSystemUIFontRounded", ".AppleSystemUIFont"};
    static const char *const hosts[] = {NULL, "monospace", "DejaVu Serif", NULL, "system-tabular"};
    f = [[ApxFontFace alloc]
        initWithName:[NSString stringWithFormat:@"%s-%s%s", prefixes[d], weights[w / 100 - 1], it ? "Italic" : ""]
              family:[NSString stringWithUTF8String:groups[d]]];
    f->weight = w;
    f->italic = it;
    f->system = YES;
    f->design = d;
    f->font = apx_font(hosts[d], w, it);
    if (hosts[d]) f->_host = [NSString stringWithUTF8String:hosts[d]];
    // San Francisco's (New York's differ by less than half a point at text sizes).
    f->ascent = .9521484375, f->descent = .2412109375, f->capHeight = .70458984375, f->xHeight = .5263671875;
    [f setStyle];
    return systemFaces[key] = f;
  }
}

+ (ApxFontFace *)faceNamed:(NSString *)name {
  if (!name.length) return nil;
  if ([name hasPrefix:@".SF"] || [name hasPrefix:@".AppleSystemUIFont"] || [name hasPrefix:@".NewYork"]) {
    static const char *const weights[] = {"Ultralight", "Thin", "Light", "Regular", "Medium",
                                          "Semibold",   "Bold", "Heavy", "Black"};
    int w = 400;
    for (int i = 0; i < 9; i++)
      if ([name rangeOfString:[NSString stringWithUTF8String:weights[i]] options:NSCaseInsensitiveSearch].length)
        w = 100 * (i + 1);
    ApxFontDesign d = [name rangeOfString:@"Mono"].length                                    ? ApxDesignMonospaced
                      : [name rangeOfString:@"Rounded"].length                               ? ApxDesignRounded
                      : [name rangeOfString:@"Serif"].length || [name hasPrefix:@".NewYork"] ? ApxDesignSerif
                                                                                             : ApxDesignDefault;
    return [self systemFaceWithWeight:w italic:[name rangeOfString:@"Italic"].length > 0 design:d];
  }
  @synchronized([ApxFontFace class]) {
    [self load_];
    NSString *key = name.lowercaseString;
    ApxFontFace *f = byName[key] ?: byFamily[key].count ? [self faceInFamily:name weight:400 italic:NO] : nil;
    [f font_];
    return f;
  }
}

static ApxFontFace *nearest(NSArray<ApxFontFace *> *faces, int weight, BOOL italic) {
  ApxFontFace *best = nil;
  int least = 1 << 30;
  for (ApxFontFace *f in faces) {
    int score =
        abs(f->weight - weight) + (f->italic != italic ? 10000 : 0) +
        ([f.postScriptName rangeOfString:@"Condensed"].length && ![f.familyName hasSuffix:@"Condensed"] ? 100000 : 0);
    if (score < least) best = f, least = score;
  }
  return best;
}

+ (ApxFontFace *)faceInFamily:(NSString *)family weight:(int)w italic:(BOOL)it {
  if (!family) return nil;
  if ([family hasPrefix:@"."]) return [[self faceNamed:family] faceWithWeight:w italic:it];
  @synchronized([ApxFontFace class]) {
    [self load_];
    ApxFontFace *f = nearest(byFamily[family.lowercaseString], w, it);
    [f font_];
    return f;
  }
}

- (ApxFontFace *)faceWithWeight:(int)w italic:(BOOL)it {
  ApxFontFace *f = system ? [ApxFontFace systemFaceWithWeight:w italic:it design:design] : [ApxFontFace faceInFamily:_familyName weight:w italic:it];
  if (!f || f == _plain) return self;
  return _plain ? [f faceWithWidth:width settings:settings features:_features axes:axes] : f;
}
- (ApxFontFace *)faceWithWidth:(double)w settings:(NSArray *)own features:(NSString *)features axes:(NSDictionary<NSNumber *, NSNumber *> *)want {
  ApxFontFace *f = _plain ?: self;
  if (!f->system || !isfinite(w)) w = 0;
  NSMutableDictionary *set = [NSMutableDictionary dictionary];
  NSMutableString *key = [NSMutableString string];
  // UNDOCUMENTED: how much narrower or wider the letters are. There is no such cut of the system font here: they are drawn that much narrower.
  if (w) [key appendFormat:@" stretch=%.2f", fmin(fmax(1 + 0.8 * w, 0.5), 1.5)];
  NSMutableString *vary = [NSMutableString string];
  for (NSDictionary *axis in want.count ? f.axes_ : nil) {
    NSNumber *tag = axis[@"tag"], *value = want[tag];
    double least = [axis[@"least"] doubleValue], most = [axis[@"most"] doubleValue], usual = [axis[@"usual"] doubleValue];
    if (![value isKindOfClass:[NSNumber class]] || !isfinite(value.doubleValue) || most <= least) continue;
    double v = fmin(fmax(value.doubleValue, least), most);
    if (v == usual) continue;
    set[tag] = @(v);
    uint32_t t = tag.unsignedIntValue;
    // Every set of values is a font that the host keeps, so there are 128 of them along an axis, whatever an animation asks for.
    [vary appendFormat:@"%s%c%c%c%c=%g", vary.length ? "," : "", t >> 24, t >> 16 & 255, t >> 8 & 255, t & 255, least + round((v - least) / (most - least) * 128) / 128 * (most - least)];
  }
  if (vary.length) [key appendFormat:@" vary=%@", vary];
  for (NSString *each in [features componentsSeparatedByString:@" "])
    if (each.length) [key appendFormat:@" feature=%@", each];
  if (!key.length && !own.count) return f;
  static NSMutableDictionary<NSString *, ApxFontFace *> *made;
  static NSMutableSet<NSString *> *drawn;  // the fonts that the host has made for these
  @synchronized([ApxFontFace class]) {
    if (!made) made = [NSMutableDictionary dictionary], drawn = [NSMutableSet set];
    // The settings are told again as they came, and the values of the axes to the last digit.
    NSString *name = [NSString stringWithFormat:@"%p%@ %g %@ %@", (__bridge void *)f, key, w, set, own];
    ApxFontFace *o = made[name];
    if (o) return o;
    NSString *look = [NSString stringWithFormat:@"%p%@", (__bridge void *)f, key];
    if (key.length && ![drawn containsObject:look]) {
      if (drawn.count >= 1000) {
        apx_gap("fonts: more than 1000 combinations of widths, features and axes in one run of an app");
        return f;
      }
      [drawn addObject:look];
    }
    if (made.count >= 1000) [made removeAllObjects];  // they are made again from the same fonts of the host
    [f font_];
    o = [[ApxFontFace alloc] initWithName:f.postScriptName family:f.familyName];
    o->_plain = f;
    o->_features = [features copy];
    o->_known = f->_known;
    o->_host = f->_host;
    o->_styleName = f->_styleName;
    o->weight = f->weight, o->italic = f->italic, o->system = f->system, o->design = f->design;
    o->ascent = f->ascent, o->descent = f->descent, o->leading = f->leading, o->capHeight = f->capHeight, o->xHeight = f->xHeight;
    o->width = w;
    o->settings = [own copy];
    o->axes = set.count ? [set copy] : nil;
    const char *host = f->_known ? f->_known->host : f->_host.UTF8String;
    // A font of a file is the one the file has, and italic only as that is.
    o->font = key.length ? apx_font([NSString stringWithFormat:@"%s\n%@", host ?: "system", [key substringFromIndex:1]].UTF8String, f->weight, f->italic && !(host && *host == '/')) : f->font;
    return made[name] = o;
  }
}

+ (NSArray<NSString *> *)familyNames {
  @synchronized([ApxFontFace class]) {
    [self load_];
    return [families sortedArrayUsingSelector:@selector(compare:)];
  }
}
+ (NSArray<NSString *> *)namesInFamily:(NSString *)family {
  @synchronized([ApxFontFace class]) {
    [self load_];
    NSMutableArray *names = [NSMutableArray array];
    for (ApxFontFace *f in byFamily[family.lowercaseString]) [names addObject:f.postScriptName];
    return names;
  }
}

// ---- Font files: the names in a TrueType or OpenType file ----

typedef struct { const uint8_t *p; size_t n; } Bytes;
static unsigned u16(Bytes b, size_t at) { return at + 2 <= b.n ? b.p[at] << 8 | b.p[at + 1] : 0; }
static uint32_t u32(Bytes b, size_t at) { return (uint32_t)u16(b, at) << 16 | u16(b, at + 2); }

static Bytes table(Bytes file, size_t font, const char *tag) {
  unsigned count = u16(file, font + 4);
  for (unsigned i = 0; i < count; i++) {
    size_t e = font + 12 + 16 * (size_t)i;
    if (e + 16 > file.n || memcmp(file.p + e, tag, 4)) continue;
    size_t at = u32(file, e + 8), len = u32(file, e + 12);
    if (at > file.n || len > file.n - at) return (Bytes){0};
    return (Bytes){file.p + at, len};
  }
  return (Bytes){0};
}

static NSString *name_of(Bytes t, unsigned id) {
  unsigned count = u16(t, 2);
  size_t strings = u16(t, 4);
  NSString *found = nil;
  for (unsigned i = 0; i < count; i++) {
    size_t r = 6 + 12 * (size_t)i;
    if (r + 12 > t.n) break;
    if (u16(t, r + 6) != id) continue;
    unsigned platform = u16(t, r), language = u16(t, r + 4);
    size_t len = u16(t, r + 8), at = strings + u16(t, r + 10);
    if (at > t.n || len > t.n - at || !len) continue;
    bool unicode = platform == 3 || platform == 0;
    if (found && !(platform == 3 && language == 0x409)) continue;
    NSString *s = [[NSString alloc] initWithBytes:t.p + at
                                           length:len
                                         encoding:unicode ? NSUTF16BigEndianStringEncoding : NSASCIIStringEncoding];
    if (s.length) found = s;
  }
  return found;
}

static unsigned faces_in(Bytes file) {
  uint32_t kind = u32(file, 0);
  return kind == 'ttcf' ? u32(file, 8) : kind == 0x00010000 || kind == 'OTTO' || kind == 'true' ? 1 : 0;
}
static ApxFontFace *face_in(Bytes file, NSString *path, unsigned i, NSString **fullName) {
  size_t at = u32(file, 0) == 'ttcf' ? u32(file, 12 + 4 * (size_t)i) : 0;
  if (at >= file.n) return nil;
  Bytes names = table(file, at, "name"), os2 = table(file, at, "OS/2"), head = table(file, at, "head");
  NSString *post = name_of(names, 6), *full = name_of(names, 4), *family = name_of(names, 16) ?: name_of(names, 1);
  if (!post) post = full ?: path.lastPathComponent.stringByDeletingPathExtension;
  if (!family) family = post;
  ApxFontFace *f = [[ApxFontFace alloc] initWithName:post family:family];
  int w = u16(os2, 4), mac = u16(head, 44);
  f->weight = w >= 100 && w <= 1000 ? w : mac & 1 ? 700 : 400;
  f->italic = (u16(os2, 62) & 1) || (mac & 2);
  f->_host = [NSString stringWithFormat:@"%@#%u", path, i];
  f->font = apx_font(f->_host.UTF8String, f->weight, 0);
  double m[5];
  apx_font_metrics(f->font, 1, m);
  f->ascent = m[0], f->descent = m[1], f->leading = m[2], f->capHeight = m[3], f->xHeight = m[4];
  [f setStyle];
  if (name_of(names, 17)) f->_styleName = name_of(names, 17);
  *fullName = full;
  return f;
}

// The axes of the file's fvar table (OpenType).
- (NSArray<NSDictionary *> *)axes_ {
  size_t n = 0;
  uint8_t *p = apx_font_table(self.font_, 'fvar', &n);
  Bytes t = {p, p ? n : 0};
  NSMutableArray *all = [NSMutableArray array];
  size_t at = u16(t, 4), each = u16(t, 10);
  for (unsigned i = 0; i < u16(t, 8) && i < 16 && each >= 20 && at + 20 <= t.n; i++, at += each)
    [all addObject:@{@"tag" : @(u32(t, at)), @"least" : @((int32_t)u32(t, at + 4) / 65536.0), @"usual" : @((int32_t)u32(t, at + 8) / 65536.0),
                     @"most" : @((int32_t)u32(t, at + 12) / 65536.0)}];
  free(p);
  return all;
}

int apx_font_fallback(ApxFont *font, const uint16_t *text, size_t n, char *name, size_t room);
- (ApxFontFace *)faceForCharacters:(NSString *)text {
  NSUInteger n = text.length;
  uint16_t *all = malloc(n * sizeof *all + 1);
  [text getCharacters:all range:NSMakeRange(0, n)];
  char name[4096];
  int found = apx_font_fallback(self.font_, all, n, name, sizeof name);
  free(all);
  if (!found) return self;
  static NSMutableDictionary<NSString *, ApxFontFace *> *others;
  @synchronized([ApxFontFace class]) {
    if (!others) others = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithUTF8String:name], *full;
    ApxFontFace *f = others[key];
    if (f) return f;
    NSUInteger hash = [key rangeOfString:@"#" options:NSBackwardsSearch].location;
    NSString *path = [key substringToIndex:hash];
    NSData *data = [NSData dataWithContentsOfFile:path];
    Bytes file = {data.bytes, data.length};
    f = file.n < 12 ? nil : face_in(file, path, (unsigned)[key substringFromIndex:hash + 1].intValue, &full);
    if (!f) return self;
    // A copy of the font that is made from its name finds it too.
    ApxFontFace *known = byName[f.postScriptName.lowercaseString];
    if (known && known->font == f->font) f = known;
    else if (!known) byName[f.postScriptName.lowercaseString] = f;
    return others[key] = f;
  }
}

+ (NSArray<ApxFontFace *> *)registerFile:(NSString *)path {
  NSData *data = [NSData dataWithContentsOfFile:path];
  Bytes file = {data.bytes, data.length};
  if (file.n < 12) return @[];
  NSMutableArray *added = [NSMutableArray array];
  unsigned faces = faces_in(file);
  @synchronized([ApxFontFace class]) {
    [self load_];
    for (unsigned i = 0; i < faces && i < 64; i++) {
      NSString *full;
      ApxFontFace *f = face_in(file, path, i, &full);
      if (!f) break;
      add(f, full);
      byName[f.postScriptName.lowercaseString] = f;
      [added addObject:f];
    }
  }
  return added;
}
@end
