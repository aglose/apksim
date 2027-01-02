#import "NibDecoder_Private.h"
#import "apx.h"
#import <objc/runtime.h>
#include <stdlib.h>
#include <string.h>

enum { DEEPEST = 256 };  // objects within objects; a nib of real views stays far below

@implementation ApxNibFile
- (void)dealloc { if (_nib) apx_nib_close(_nib); }
+ (ApxNibFile *)fileWithData:(NSData *)data {
  ApxNib *nib = data.length ? apx_nib_open(data.bytes, data.length) : NULL;
  if (!nib) return nil;
  ApxNibFile *f = [[ApxNibFile alloc] init];
  f->_bytes = data;
  f->_nib = nib;
  uint32_t n = apx_nib_key_count(nib);
  NSMutableDictionary *keys = [NSMutableDictionary dictionaryWithCapacity:n];
  for (uint32_t i = 0; i < n; i++) {
    NSString *key = [NSString stringWithUTF8String:apx_nib_key(nib, i)];
    if (key) keys[key] = @(i);
  }
  f->_keys = keys;
  return f;
}
@end

// The numbers of a CGRect, CGPoint...: a byte that says float (6) or double (7), then the numbers.
static BOOL numbers(const ApxNibValue *v, double *out, int count) {
  if (v->type != APX_NIB_DATA || !v->size) return NO;
  size_t each = v->data[0] == 6 ? 4 : v->data[0] == 7 ? 8 : 0;
  if (!each || v->size != 1 + each * count) return NO;
  for (int i = 0; i < count; i++) {
    const uint8_t *p = v->data + 1 + each * i;
    float f;
    if (each == 8) {
      memcpy(&out[i], p, 8);
    } else {
      memcpy(&f, p, 4);
      out[i] = f;
    }
  }
  return YES;
}

@implementation ApxNibDecoder {
  id __strong *_objects;
  uint8_t *_state;  // 1: being decoded, or done
  uint32_t _total, _first, _count, _current;
  int _depth;
}
- (instancetype)initWithFile:(ApxNibFile *)file bundle:(NSBundle *)bundle table:(NSString *)table {
  if (!(self = [super init])) return nil;
  _file = file;
  _bundle = bundle;
  _table = table;
  _creatorObject = UINT32_MAX;
  _total = apx_nib_object_count(file->_nib);
  _objects = (id __strong *)calloc(_total + 1, sizeof(id));
  _state = calloc(_total + 1, 1);
  if (_total && _objects && _state) apx_nib_object(file->_nib, 0, &_first, &_count);
  else _total = 0;
  return self;
}
- (void)dealloc {
  for (uint32_t i = 0; i < _total; i++) _objects[i] = nil;
  free(_objects);
  free(_state);
}

// ---- Values of the current object ----
- (BOOL)find:(NSString *)key value:(ApxNibValue *)v {
  NSNumber *k = key ? _file->_keys[key] : nil;
  if (!k) return NO;
  uint32_t want = k.unsignedIntValue;
  for (uint32_t i = _first; i < _first + _count; i++)
    if (apx_nib_value(_file->_nib, i, v) && v->key == want) return YES;
  return NO;
}
- (BOOL)allowsKeyedCoding { return YES; }
- (BOOL)containsValueForKey:(NSString *)key {
  ApxNibValue v;
  return [self find:key value:&v];
}
- (id)decodeObjectForKey:(NSString *)key {
  ApxNibValue v;
  if (![self find:key value:&v]) return nil;
  if (v.type == APX_NIB_OBJECT) return [self objectAt:v.object];
  return v.type == APX_NIB_DATA ? [NSData dataWithBytes:v.data length:v.size] : nil;
}
- (id)decodeObjectOfClasses:(NSSet *)classes forKey:(NSString *)key {
  id o = [self decodeObjectForKey:key];
  if (!o || !classes) return o;
  for (Class c in classes) if ([o isKindOfClass:c]) return o;
  return nil;
}
- (id)decodeObjectOfClass:(Class)c forKey:(NSString *)key {
  id o = [self decodeObjectForKey:key];
  return !c || [o isKindOfClass:c] ? o : nil;
}
- (id)decodePropertyListForKey:(NSString *)key { return [self decodeObjectForKey:key]; }
- (BOOL)decodeBoolForKey:(NSString *)key {
  ApxNibValue v;
  return [self find:key value:&v] && (v.integer != 0 || v.real != 0);
}
- (int64_t)decodeInt64ForKey:(NSString *)key {
  ApxNibValue v;
  if (![self find:key value:&v] || v.type > APX_NIB_DOUBLE) return 0;
  if (v.type < APX_NIB_FLOAT) return v.integer;
  return v.real > -9e18 && v.real < 9e18 ? (int64_t)v.real : 0;
}
- (int32_t)decodeInt32ForKey:(NSString *)key { return (int32_t)[self decodeInt64ForKey:key]; }
- (int)decodeIntForKey:(NSString *)key { return (int)[self decodeInt64ForKey:key]; }
- (NSInteger)decodeIntegerForKey:(NSString *)key { return [self decodeInt64ForKey:key]; }
- (double)decodeDoubleForKey:(NSString *)key {
  ApxNibValue v;
  return [self find:key value:&v] && v.type <= APX_NIB_DOUBLE ? v.real : 0;
}
- (float)decodeFloatForKey:(NSString *)key { return (float)[self decodeDoubleForKey:key]; }
- (const uint8_t *)decodeBytesForKey:(NSString *)key returnedLength:(NSUInteger *)length {
  ApxNibValue v;
  BOOL found = [self find:key value:&v] && v.type == APX_NIB_DATA;
  if (length) *length = found ? v.size : 0;
  return found ? v.data : NULL;
}
- (void)decode:(double *)out count:(int)count key:(NSString *)key {
  ApxNibValue v;
  memset(out, 0, count * sizeof *out);
  if ([self find:key value:&v]) numbers(&v, out, count);
}
- (CGPoint)decodeCGPointForKey:(NSString *)key {
  double n[2];
  [self decode:n count:2 key:key];
  return CGPointMake(n[0], n[1]);
}
- (CGSize)decodeCGSizeForKey:(NSString *)key {
  double n[2];
  [self decode:n count:2 key:key];
  return CGSizeMake(n[0], n[1]);
}
- (CGRect)decodeCGRectForKey:(NSString *)key {
  double n[4];
  [self decode:n count:4 key:key];
  return CGRectMake(n[0], n[1], n[2], n[3]);
}
- (UIEdgeInsets)decodeUIEdgeInsetsForKey:(NSString *)key {
  double n[4];
  [self decode:n count:4 key:key];
  return UIEdgeInsetsMake(n[0], n[1], n[2], n[3]);
}
- (CGAffineTransform)decodeCGAffineTransformForKey:(NSString *)key {
  double n[6];
  ApxNibValue v;
  if (![self find:key value:&v] || !numbers(&v, n, 6)) return CGAffineTransformIdentity;
  return CGAffineTransformMake(n[0], n[1], n[2], n[3], n[4], n[5]);
}
- (void)eachObject:(void (^)(NSString *, id))block {
  for (uint32_t i = _first, end = _first + _count; i < end; i++) {
    ApxNibValue v;
    if (!apx_nib_value(_file->_nib, i, &v) || v.type != APX_NIB_OBJECT) continue;
    id o = [self objectAt:v.object];
    if (o) block([NSString stringWithUTF8String:apx_nib_key(_file->_nib, v.key)] ?: @"", o);
  }
}
- (uint32_t)destinationOfOutlet:(NSString *)label {
  NSNumber *name = _file->_keys[@"UILabel"], *to = _file->_keys[@"UIDestination"];
  if (!name || !to) return UINT32_MAX;
  for (uint32_t i = 0; i < _total; i++) {
    uint32_t first, count, found = UINT32_MAX;
    if (strcmp(apx_nib_object(_file->_nib, i, &first, &count), "UIRuntimeOutletConnection")) continue;
    BOOL same = NO;
    for (uint32_t k = first; k < first + count; k++) {
      ApxNibValue v;
      if (!apx_nib_value(_file->_nib, k, &v) || v.type != APX_NIB_OBJECT) continue;
      if (v.key == to.unsignedIntValue) found = v.object;
      if (v.key == name.unsignedIntValue) same = [[self objectAt:v.object] isEqual:label];
    }
    if (same) return found;
  }
  return UINT32_MAX;
}

- (void)currentObjectIs:(id)object {
  if (!_objects[_current]) _objects[_current] = object;
}
- (NSArray *)rootObjectsForKey:(NSString *)key {
  NSMutableArray *all = [NSMutableArray array];
  uint32_t first, count;
  ApxNibValue v;
  if (_depth || ![self find:key value:&v] || v.type != APX_NIB_OBJECT) return all;
  apx_nib_object(_file->_nib, v.object, &first, &count);
  for (uint32_t i = first; i < first + count; i++) {
    uint32_t a, b;
    if (!apx_nib_value(_file->_nib, i, &v) || v.type != APX_NIB_OBJECT) continue;
    const char *name = apx_nib_object(_file->_nib, v.object, &a, &b);
    if (!name || !strcmp(name, "UIProxyObject")) continue;
    id o = [self objectAt:v.object];
    if (o) [all addObject:o];
  }
  return all;
}

// ---- Objects that are made here rather than by their class ----
static NSString *text(ApxNibDecoder *d) {
  NSUInteger n = 0;
  const uint8_t *p = [d decodeBytesForKey:@"NS.bytes" returnedLength:&n];
  if (!p) return @"";
  return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding]
             ?: [[NSString alloc] initWithBytes:p length:n encoding:NSISOLatin1StringEncoding] ?: @"";
}
static id makeString(ApxNibDecoder *d) { return text(d); }
static id makeMutableString(ApxNibDecoder *d) { return [text(d) mutableCopy]; }
static id makeLocalized(ApxNibDecoder *d) {
  NSString *plain = text(d), *key = [d decodeObjectForKey:@"NSKey"];
  if (!key || !d->_table) return plain;
  NSString *found = [d->_bundle localizedStringForKey:key value:@"\x01" table:d->_table];
  return !found || [found isEqualToString:@"\x01"] ? plain : found;
}
static id makeNumber(ApxNibDecoder *d) {
  if ([d containsValueForKey:@"NS.dblval"]) return @([d decodeDoubleForKey:@"NS.dblval"]);
  if ([d containsValueForKey:@"NS.boolval"]) return @([d decodeBoolForKey:@"NS.boolval"]);
  return @([d decodeInt64ForKey:@"NS.intval"]);
}
static id makeValue(ApxNibDecoder *d) {
  NSString *s;
  if ((s = [d decodeObjectForKey:@"NS.pointval"])) return [NSValue valueWithCGPoint:CGPointFromString(s)];
  if ((s = [d decodeObjectForKey:@"NS.sizeval"])) return [NSValue valueWithCGSize:CGSizeFromString(s)];
  if ((s = [d decodeObjectForKey:@"NS.rectval"])) return [NSValue valueWithCGRect:CGRectFromString(s)];
  // The keys of keyed archives; the last two are those that ours have.
  if ([d containsValueForKey:@"NS.edgeval.top"])
    return [NSValue valueWithUIEdgeInsets:UIEdgeInsetsMake([d decodeDoubleForKey:@"NS.edgeval.top"], [d decodeDoubleForKey:@"NS.edgeval.left"],
                                                           [d decodeDoubleForKey:@"NS.edgeval.bottom"], [d decodeDoubleForKey:@"NS.edgeval.right"])];
  if ([d containsValueForKey:@"NS.rangeval.location"]) {
    id at = [d decodeObjectForKey:@"NS.rangeval.location"], n = [d decodeObjectForKey:@"NS.rangeval.length"];
    if ([at isKindOfClass:[NSNumber class]] && [n isKindOfClass:[NSNumber class]]) return [NSValue valueWithRange:NSMakeRange([at unsignedLongValue], [n unsignedLongValue])];
  }
  if ((s = [d decodeObjectForKey:@"NS.atval"])) return [NSValue valueWithCGAffineTransform:CGAffineTransformFromString(s)];
  if ((s = [d decodeObjectForKey:@"NS.offsetval"])) return [NSValue valueWithUIOffset:UIOffsetFromString(s)];
  apx_gap("nib: an NSValue of a kind that is not known here");
  return nil;
}
static NSMutableArray *elements(ApxNibDecoder *d) {
  NSMutableArray *a = [NSMutableArray array];
  [d eachObject:^(NSString *key, id o) {
    if ([key isEqualToString:@"UINibEncoderEmptyKey"] || [key hasPrefix:@"NS.object."]) [a addObject:o];
  }];
  return a;
}
static id makeArray(ApxNibDecoder *d) { return [elements(d) copy]; }
static id makeMutableArray(ApxNibDecoder *d) { return elements(d); }
static id makeSet(ApxNibDecoder *d) { return [NSSet setWithArray:elements(d)]; }
static id makeMutableSet(ApxNibDecoder *d) { return [NSMutableSet setWithArray:elements(d)]; }
static id makeOrderedSet(ApxNibDecoder *d) { return [NSOrderedSet orderedSetWithArray:elements(d)]; }
static id makeMutableDictionary(ApxNibDecoder *d) {
  // Keys and values take turns. An object that could not be made leaves out its pair.
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  NSNumber *k = d->_file->_keys[@"UINibEncoderEmptyKey"];
  if (!k) return all;
  id key = nil;
  BOOL second = NO;
  for (uint32_t i = d->_first; i < d->_first + d->_count; i++) {
    ApxNibValue v;
    if (!apx_nib_value(d->_file->_nib, i, &v) || v.key != k.unsignedIntValue) continue;
    id o = v.type == APX_NIB_OBJECT ? [d objectAt:v.object] : nil;
    if (second && key && o) all[key] = o;
    key = second ? nil : o;
    second = !second;
  }
  return all;
}
static id makeDictionary(ApxNibDecoder *d) { return [makeMutableDictionary(d) copy]; }
static id makeNull(ApxNibDecoder *d) { return [NSNull null]; }
static id makeData(ApxNibDecoder *d) {
  NSUInteger n = 0;
  const uint8_t *p = [d decodeBytesForKey:@"NS.bytes" returnedLength:&n];
  return p ? [NSData dataWithBytes:p length:n] : [NSData data];
}
static id makeProxy(ApxNibDecoder *d) {
  NSString *name = [d decodeObjectForKey:@"UIProxiedObjectIdentifier"];
  if ([name isEqualToString:@"IBFilesOwner"]) return d->_owner;
  if (!name || [name isEqualToString:@"IBFirstResponder"]) return nil;
  return d->_externals[name];
}
static id makeCustom(ApxNibDecoder *d) {
  NSString *name = [d decodeObjectForKey:@"UIClassName"];
  Class c = name ? NSClassFromString(name) : Nil;
  if (!c) apx_gap([NSString stringWithFormat:@"nib: there is no class %@", name].UTF8String);
  return [[c alloc] init];
}
static double channel(ApxNibDecoder *d, NSString *key) {
  NSString *exact = [key stringByAppendingString:@"-Double"];
  return [d decodeDoubleForKey:[d containsValueForKey:exact] ? exact : key];
}
static id makeColor(ApxNibDecoder *d) {
  for (NSString *key in @[ @"UISystemColorName", @"UIPatternSelector" ]) {
    NSString *name = [d decodeObjectForKey:key];
    SEL getter = name ? NSSelectorFromString(name) : NULL;
    if (getter && [name hasSuffix:@"Color"] && [UIColor respondsToSelector:getter])
      return ((UIColor * (*)(id, SEL))[UIColor methodForSelector:getter])([UIColor class], getter);
  }
  for (NSString *key in @[ @"UIColorName", @"UICatalogName", @"UIResourceName" ]) {
    NSString *name = [d decodeObjectForKey:key];
    UIColor *c = name ? apx_catalog_color(name, d->_bundle, nil) : nil;
    if (c) return c;
  }
  double alpha = [d containsValueForKey:@"UIAlpha"] ? channel(d, @"UIAlpha") : 1;
  if ([d containsValueForKey:@"UIWhite"]) return [UIColor colorWithWhite:channel(d, @"UIWhite") alpha:alpha];
  return [UIColor colorWithRed:channel(d, @"UIRed")
                         green:channel(d, @"UIGreen")
                          blue:channel(d, @"UIBlue")
                         alpha:alpha];
}
static id makeFontDescriptor(ApxNibDecoder *d) {
  return
      [UIFontDescriptor fontDescriptorWithFontAttributes:[d decodeObjectForKey:@"UIFontDescriptorAttributes"] ?: @{}];
}
static UIFont *systemFont(NSString *name, NSString *usage, double size, NSInteger traits) {
  static const struct { const char *usage, *name; double weight;
  } kinds[] = {
      {"CTFontUltraLightUsage", "-Ultralight", -0.8}, {"CTFontThinUsage", "-Thin", -0.6},
      {"CTFontLightUsage", "-Light", -0.4},           {"CTFontMediumUsage", "-Medium", 0.23},
      {"CTFontDemiUsage", "-Semibold", 0.3},          {"CTFontBoldUsage", "-Bold", 0.4},
      {"CTFontHeavyUsage", "-Heavy", 0.56},           {"CTFontBlackUsage", "-Black", 0.62},
  };
  if ([usage isEqualToString:@"CTFontObliqueUsage"] || (traits & 1)) return [UIFont italicSystemFontOfSize:size];
  if ([usage isEqualToString:@"CTFontEmphasizedUsage"]) return [UIFont boldSystemFontOfSize:size];
  for (size_t i = 0; i < sizeof kinds / sizeof *kinds; i++) {
    if (usage ? !strcmp(usage.UTF8String, kinds[i].usage)
              : [name hasSuffix:[NSString stringWithUTF8String:kinds[i].name]])
      return [UIFont systemFontOfSize:size weight:kinds[i].weight];
  }
  return !usage && (traits & 2) ? [UIFont boldSystemFontOfSize:size] : [UIFont systemFontOfSize:size];
}
static id makeFont(ApxNibDecoder *d) {
  NSString *name = [d decodeObjectForKey:@"UIFontName"], *style = [d decodeObjectForKey:@"UIIBTextStyle"];
  double size = [d decodeDoubleForKey:@"UIFontPointSize"];
  NSInteger traits = [d decodeIntegerForKey:@"UIFontTraits"];
  __block NSString *usage = nil;
  if ([d containsValueForKey:@"UIFontDescriptor"]) {
    UIFontDescriptor *f = [d decodeObjectForKey:@"UIFontDescriptor"];
    id u = f.fontAttributes[@"NSCTFontUIUsageAttribute"];
    if ([u isKindOfClass:[NSString class]]) usage = u;
  }
  if ([usage hasPrefix:@"UICTFontTextStyle"]) style = usage;
  if (style) return [UIFont preferredFontForTextStyle:style];
  if (!(size > 0)) size = [d decodeDoubleForKey:@"NSSize"] ?: 17;
  UIFont *font = nil;
  if (![d decodeBoolForKey:@"UISystemFont"] && name && ![name hasPrefix:@"."])
    font = [UIFont fontWithName:name size:size];
  if (!font) font = systemFont(name, usage, size, traits);
  NSString *scaled = [d decodeObjectForKey:@"UIFontTextStyleForScaling"];
  if (scaled) {
    double base = [d decodeDoubleForKey:@"UIFontPointSizeForScaling"],
           most = [d decodeDoubleForKey:@"UIFontMaximumPointSizeAfterScaling"];
    if (base > 0 && base != size) font = [font fontWithSize:base];
    UIFontMetrics *m = [UIFontMetrics metricsForTextStyle:scaled];
    font = most > 0 ? [m scaledFontForFont:font maximumPointSize:most] : [m scaledFontForFont:font];
  }
  return font;
}
static id makeTraits(ApxNibDecoder *d) {
#define TRAIT(name) @"UITraitCollectionBuiltinTrait-_UITraitName" name
  return [UITraitCollection traitCollectionWithTraits:^(id<UIMutableTraits> t) {
    if ([d containsValueForKey:TRAIT("HorizontalSizeClass")])
      t.horizontalSizeClass = [d decodeIntegerForKey:TRAIT("HorizontalSizeClass")];
    if ([d containsValueForKey:TRAIT("VerticalSizeClass")])
      t.verticalSizeClass = [d decodeIntegerForKey:TRAIT("VerticalSizeClass")];
    if ([d containsValueForKey:TRAIT("UserInterfaceIdiom")])
      t.userInterfaceIdiom = [d decodeIntegerForKey:TRAIT("UserInterfaceIdiom")];
    if ([d containsValueForKey:TRAIT("UserInterfaceStyle")])
      t.userInterfaceStyle = [d decodeIntegerForKey:TRAIT("UserInterfaceStyle")];
    if ([d containsValueForKey:TRAIT("DisplayScale")]) t.displayScale = [d decodeDoubleForKey:TRAIT("DisplayScale")];
  }];
}
static id makeImage(ApxNibDecoder *d) {
  NSString *symbol = [d decodeObjectForKey:@"UISystemSymbolResourceName"],
           *name = [d decodeObjectForKey:@"UIResourceName"];
  UIImageSymbolConfiguration *how = [d decodeObjectForKey:@"UISymbolImageConfiguration"]
                                        ?: [d decodeObjectForKey:@"UIImageSymbolConfiguration"];
  NSBundle *bundle = d->_bundle;
  NSString *other = [d decodeObjectForKey:@"UIResourceCatalogName"];
  if (other.length) apx_gap([NSString stringWithFormat:@"nib: image \"%@\" of the catalog %@", name, other].UTF8String);
  UIImage *image = symbol ? [UIImage systemImageNamed:symbol withConfiguration:how]
                          : [UIImage imageNamed:name inBundle:bundle compatibleWithTraitCollection:nil];
  if (!image && !symbol && name.length && ![name isEqualToString:@" "])
    apx_log([NSString stringWithFormat:
                          @"Could not load the \"%@\" image referenced from a nib in the bundle with identifier \"%@\"",
                          name, bundle.bundleIdentifier]
                .UTF8String);
  NSInteger mode = [d decodeIntegerForKey:@"UIRenderingMode"];
  return image && mode ? [image imageWithRenderingMode:mode] : image;
}
// An image inside another object, such as a button's configuration, is archived as itself.
static id makeArchivedImage(ApxNibDecoder *d) {
  NSString *name = [d decodeObjectForKey:@"UIImageName"];
  if (!name) return [[UIImage alloc] initWithCoder:d];
  UIImage *image = [d decodeBoolForKey:@"UIIsSystemImage"]
                       ? [UIImage systemImageNamed:name
                                 withConfiguration:[d decodeObjectForKey:@"UIImageSymbolConfiguration"]]
                       : [UIImage imageNamed:name inBundle:d->_bundle compatibleWithTraitCollection:nil];
  NSInteger mode = [d decodeIntegerForKey:@"UIRenderingMode"];
  return image && mode ? [image imageWithRenderingMode:mode] : image;
}
static id makeSymbolConfiguration(ApxNibDecoder *d) {
  NSInteger scale = [d decodeIntegerForKey:@"UISymbolScale"], weight = [d decodeIntegerForKey:@"UISymbolWeight"];
  double size = [d decodeDoubleForKey:@"UIPointSize"];
  NSString *style = [d decodeObjectForKey:@"UITextStyle"];
  if (style) return [UIImageSymbolConfiguration configurationWithTextStyle:style scale:scale];
  if (size > 0) return [UIImageSymbolConfiguration configurationWithPointSize:size weight:weight scale:scale];
  return [UIImageSymbolConfiguration configurationWithScale:scale];
}
UILayoutGuide *apx_system_guide(UIView *owner, NSString *name) {
  if (![owner isKindOfClass:[UIView class]] || ![name isKindOfClass:[NSString class]]) return nil;
  if ([name isEqualToString:@"UIViewSafeAreaLayoutGuide"]) return owner.safeAreaLayoutGuide;
  if ([name isEqualToString:@"UIViewLayoutMarginsGuide"]) return owner.layoutMarginsGuide;
  if ([name isEqualToString:@"UIViewReadableContentGuide"]) return owner.readableContentGuide;
  if ([name isEqualToString:@"UIViewKeyboardLayoutGuide"]) return owner.keyboardLayoutGuide;
  if (![owner isKindOfClass:[UIScrollView class]]) return nil;
  if ([name isEqualToString:@"UIScrollView-contentLayoutGuide"]) return ((UIScrollView *)owner).contentLayoutGuide;
  return [name isEqualToString:@"UIScrollView-frameLayoutGuide"] ? ((UIScrollView *)owner).frameLayoutGuide : nil;
}
static id makeGuide(ApxNibDecoder *d) {
  UIView *owner = [d decodeObjectForKey:@"UILayoutGuideOwningView"];
  NSString *name = [d decodeObjectForKey:@"UILayoutGuideIdentifier"];
  UILayoutGuide *guide = apx_system_guide(owner, name);
  if (guide) return guide;
  guide = [[UILayoutGuide alloc] init];
  if (name) guide.identifier = name;
  if (owner) [owner addLayoutGuide:guide];
  return guide;
}
static id makeConstant(ApxNibDecoder *d) { return @([d decodeDoubleForKey:@"UINumericConstant"]); }
static id makeNothing(ApxNibDecoder *d) { return nil; }

typedef id (*Maker)(ApxNibDecoder *);
static Maker makerFor(const char *name) {
  static const struct { const char *name; Maker make; } makers[] = {
    {"NSString", makeString}, {"NSArray", makeArray}, {"NSMutableArray", makeMutableArray}, {"NSNumber", makeNumber},
    {"NSDictionary", makeDictionary}, {"NSMutableDictionary", makeMutableDictionary}, {"UIColor", makeColor},
    {"UIFont", makeFont}, {"UIFontDescriptor", makeFontDescriptor}, {"UIImageNibPlaceholder", makeImage},
    {"UIImage", makeArchivedImage},
    {"UIProxyObject", makeProxy}, {"UILayoutGuide", makeGuide}, {"_UIScrollViewLayoutGuide", makeGuide},
    {"NSLocalizableString", makeLocalized}, {"NSMutableString", makeMutableString}, {"NSValue", makeValue},
    {"NSSet", makeSet}, {"NSMutableSet", makeMutableSet}, {"NSOrderedSet", makeOrderedSet}, {"NSNull", makeNull},
    {"NSData", makeData}, {"NSMutableData", makeData}, {"UICustomObject", makeCustom}, {"NSCustomObject", makeCustom},
    {"UITraitCollection", makeTraits}, {"UIImageSymbolConfiguration", makeSymbolConfiguration},
    {"_NSLayoutConstraintConstant", makeConstant}, {"_UILayoutSupportConstraint", makeNothing},
    // Cells and buttons make these themselves.
    {"_UITableViewCellSeparatorView", makeNothing}, {"_UISystemBackgroundView", makeNothing},
  };
  for (size_t i = 0; i < sizeof makers / sizeof *makers; i++) if (!strcmp(name, makers[i].name)) return makers[i].make;
  return NULL;
}

// ---- Objects ----
// Classes of UIKit's own that apps cannot name, and what does their work here.
static Class privateClass(const char *name) {
  static const struct { const char *name, *here;
  } known[] = {
      {"_UIVisualEffectContentView", "UIView"},
  };
  for (size_t i = 0; i < sizeof known / sizeof *known; i++)
    if (!strcmp(name, known[i].name)) return objc_getClass(known[i].here);
  return Nil;
}
- (Class)classOf:(uint32_t)index name:(const char *)name {
  NSString *plain = [NSString stringWithUTF8String:name] ?: @"?";
  Class c = NSClassFromString(plain);
  if (!strcmp(name, "UIClassSwapper")) {
    plain = [self decodeObjectForKey:@"UIClassName"];
    if ((c = plain ? NSClassFromString(plain) : Nil)) return c;
    apx_log([NSString stringWithFormat:@"Unknown class %@ in Interface Builder file.", plain].UTF8String);
    plain = [self decodeObjectForKey:@"UIOriginalClassName"];
    c = plain ? NSClassFromString(plain) : Nil;
  }
  if (!c) c = privateClass(plain.UTF8String);
  const char *other;
  for (uint32_t i = 0; !c && (other = apx_nib_fallback(_file->_nib, index, i)); i++) c = objc_getClass(other);
  if (c) return c;
  apx_gap([NSString stringWithFormat:@"nib: there is no class %@", plain].UTF8String);
  // Something in its place keeps the rest of the layout together.
  return [self containsValueForKey:@"UIBounds"] ? [UIView class] : Nil;
}
- (id)objectAt:(uint32_t)index {
  if (index >= _total) return nil;
  if (_state[index]) return _objects[index];
  if (_depth >= DEEPEST) {
    apx_gap("nib: objects nested too deep");
    return nil;
  }
  _state[index] = 1;
  uint32_t first = _first, count = _count, current = _current;
  _current = index;
  const char *name = apx_nib_object(_file->_nib, index, &_first, &_count);
  _depth++;
  Maker make = makerFor(name);
  id o = nil;
  if (make) {
    o = make(self);
    if (!_objects[index]) _objects[index] = o;
  } else if (index == _creatorObject && _creator && (o = _creator(self))) {
    _objects[index] = o;
  } else {
    Class c = [self classOf:index name:name];
    if (c && ![c instancesRespondToSelector:@selector(initWithCoder:)]) {
      apx_gap([NSString stringWithFormat:@"nib: -[%@ initWithCoder:]", c].UTF8String);
      _objects[index] = o = [[c alloc] init];
    } else if (c) {
      // What it refers to may refer back to it, so it is known before it is ready.
      o = [c alloc];
      _objects[index] = o;
      o = [o initWithCoder:self];
      _objects[index] = o;
    }
  }
  _depth--;
  _current = current;
  _first = first;
  _count = count;
  return o;
}
@end
