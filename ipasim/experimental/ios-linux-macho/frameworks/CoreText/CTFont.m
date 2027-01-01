// CTFont is UIFont and CTFontDescriptor is UIFontDescriptor, as on iOS, where they are bridged.
#import <CoreText/CoreText.h>
#import <UIKit/NSAttributedString.h>
#import <UIKit/NSParagraphStyle.h>
#import "CoreGraphics/CGPrivate.h"
#import "UIKit/gfx/ApxTextLayout.h"
#import "UIKit/gfx/UIFont_Private.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define KEY(name, value) const CFStringRef name = CFSTR(value)
KEY(kCTFontURLAttribute, "NSCTFontFileURLAttribute");
KEY(kCTFontNameAttribute, "NSFontNameAttribute");
KEY(kCTFontDisplayNameAttribute, "NSFontVisibleNameAttribute");
KEY(kCTFontFamilyNameAttribute, "NSFontFamilyAttribute");
KEY(kCTFontStyleNameAttribute, "NSFontFaceAttribute");
KEY(kCTFontTraitsAttribute, "NSCTFontTraitsAttribute");
KEY(kCTFontSizeAttribute, "NSFontSizeAttribute");
KEY(kCTFontMatrixAttribute, "NSFontMatrixAttribute");
KEY(kCTFontFeatureSettingsAttribute, "NSCTFontFeatureSettingsAttribute");
KEY(kCTFontCascadeListAttribute, "NSCTFontCascadeListAttribute");
KEY(kCTFontSymbolicTrait, "NSCTFontSymbolicTrait");
KEY(kCTFontWeightTrait, "NSCTFontWeightTrait");
KEY(kCTFontWidthTrait, "NSCTFontProportionTrait");
KEY(kCTFontSlantTrait, "NSCTFontSlantTrait");
// GUESS: the text of these keys.
KEY(kCTFontFormatAttribute, "NSCTFontFormatAttribute");
KEY(kCTFontCharacterSetAttribute, "NSCTFontCharacterSetAttribute");
KEY(kCTFontVariationAttribute, "NSCTFontVariationAttribute");
KEY(kCTFontVariationAxesAttribute, "NSCTFontVariationAxesAttribute");
KEY(kCTFontFeatureTypeIdentifierKey, "CTFeatureTypeIdentifier");
KEY(kCTFontFeatureSelectorIdentifierKey, "CTFeatureSelectorIdentifier");
KEY(kCTFontOpenTypeFeatureTag, "CTFeatureOpenTypeTag");
KEY(kCTFontOpenTypeFeatureValue, "CTFeatureOpenTypeValue");
KEY(kCTFontVariationAxisIdentifierKey, "NSCTVariationAxisIdentifier");
KEY(kCTFontVariationAxisMinimumValueKey, "NSCTVariationAxisMinimumValue");
KEY(kCTFontVariationAxisMaximumValueKey, "NSCTVariationAxisMaximumValue");
KEY(kCTFontVariationAxisDefaultValueKey, "NSCTVariationAxisDefaultValue");
KEY(kCTFontVariationAxisNameKey, "NSCTVariationAxisName");
KEY(kCTFontVariationAxisHiddenKey, "NSCTVariationAxisHidden");
KEY(kCTFontManagerErrorDomain, "com.apple.CoreText.CTFontManagerErrorDomain");
KEY(kCTFontAttributeName, "NSFont");
KEY(kCTForegroundColorAttributeName, "CTForegroundColor");
KEY(kCTForegroundColorFromContextAttributeName, "CTForegroundColorFromContext");
KEY(kCTBackgroundColorAttributeName, "NSBackgroundColor");
KEY(kCTKernAttributeName, "NSKern");
KEY(kCTTrackingAttributeName, "CTTracking");
KEY(kCTLigatureAttributeName, "NSLigature");
KEY(kCTParagraphStyleAttributeName, "NSParagraphStyle");
KEY(kCTStrokeWidthAttributeName, "NSStrokeWidth");
KEY(kCTStrokeColorAttributeName, "NSStrokeColor");
KEY(kCTUnderlineStyleAttributeName, "NSUnderline");
KEY(kCTUnderlineColorAttributeName, "NSUnderlineColor");
KEY(kCTSuperscriptAttributeName, "NSSuperScript");
KEY(kCTBaselineOffsetAttributeName, "NSBaselineOffset");
KEY(kCTRunDelegateAttributeName, "CTRunDelegate");
KEY(kCTRubyAnnotationAttributeName, "CTRubyAnnotation");
KEY(kCTRubyAnnotationSizeFactorAttributeName, "CTRubyAnnotationSizeFactor");
KEY(kCTRubyAnnotationScaleToFitAttributeName, "CTRubyAnnotationScaleToFit");
KEY(kCTVerticalFormsAttributeName, "CTVerticalForms");
KEY(kCTHorizontalInVerticalFormsAttributeName, "CTHorizontalInVerticalForms");
KEY(kCTWritingDirectionAttributeName, "NSWritingDirection");
KEY(kCTLanguageAttributeName, "NSLanguage");
KEY(kCTGlyphInfoAttributeName, "NSGlyphInfo");
KEY(kCTCharacterShapeAttributeName, "NSCharacterShape");
KEY(kCTBaselineClassAttributeName, "CTBaselineClass");
KEY(kCTBaselineInfoAttributeName, "CTBaselineInfo");
KEY(kCTBaselineReferenceInfoAttributeName, "CTBaselineReferenceInfo");
KEY(kCTTabColumnTerminatorsAttributeName, "NSTabColumnTerminatorsAttributeName");
KEY(kCTFontCopyrightNameKey, "CTFontCopyrightName");
KEY(kCTFontFamilyNameKey, "CTFontFamilyName");
KEY(kCTFontSubFamilyNameKey, "CTFontSubFamilyName");
KEY(kCTFontStyleNameKey, "CTFontStyleName");
KEY(kCTFontUniqueNameKey, "CTFontUniqueName");
KEY(kCTFontFullNameKey, "CTFontFullName");
KEY(kCTFontVersionNameKey, "CTFontVersionName");
KEY(kCTFontPostScriptNameKey, "CTFontPostScriptName");

static UIFont *font(CTFontRef f) { return (__bridge UIFont *)f; }
static UIFontDescriptor *descriptor(CTFontDescriptorRef d) { return (__bridge UIFontDescriptor *)d; }
#define GIVE(type, object) ((__bridge_retained type)(object))

// ---- Descriptors ----

CFTypeID CTFontDescriptorGetTypeID(void) { return (CFTypeID)(__bridge void *)[UIFontDescriptor class]; }
CTFontDescriptorRef CTFontDescriptorCreateWithNameAndSize(CFStringRef name, CGFloat size) {
  return GIVE(CTFontDescriptorRef, [UIFontDescriptor fontDescriptorWithName:(__bridge NSString *)name size:size]);
}
CTFontDescriptorRef CTFontDescriptorCreateWithAttributes(CFDictionaryRef attributes) {
  return GIVE(CTFontDescriptorRef,
              [UIFontDescriptor fontDescriptorWithFontAttributes:(__bridge NSDictionary *)attributes]);
}
CTFontDescriptorRef CTFontDescriptorCreateCopyWithAttributes(CTFontDescriptorRef d, CFDictionaryRef attributes) {
  return d ? GIVE(CTFontDescriptorRef,
                  [descriptor(d) fontDescriptorByAddingAttributes:(__bridge NSDictionary *)attributes])
           : NULL;
}
CFTypeRef CTFontDescriptorCopyAttribute(CTFontDescriptorRef d, CFStringRef key) {
  return d ? GIVE(CFTypeRef, [descriptor(d) objectForKey:(__bridge NSString *)key]) : NULL;
}
CFDictionaryRef CTFontDescriptorCopyAttributes(CTFontDescriptorRef d) {
  return d ? GIVE(CFDictionaryRef, descriptor(d).fontAttributes) : NULL;
}

// The fonts that have what a descriptor says of names and family; the other attributes put the nearest first. Which
// attributes the caller calls mandatory makes no difference: names and family always are. GUESS
static NSArray<UIFontDescriptor *> *matching(UIFontDescriptor *d) {
  NSDictionary *said = d.fontAttributes;  // and not what it comes to
  NSString *family = said[(__bridge NSString *)kCTFontFamilyNameAttribute], *name = said[(__bridge NSString *)kCTFontNameAttribute];
  if (name) {
    UIFont *one = [UIFont fontWithName:name size:d.pointSize ?: 12];
    return one && (!family || [one.familyName caseInsensitiveCompare:family] == NSOrderedSame) ? @[one.fontDescriptor] : @[];
  }
  NSString *style = said[(__bridge NSString *)kCTFontStyleNameAttribute];
  NSDictionary *traits = said[(__bridge NSString *)kCTFontTraitsAttribute];
  id weight = traits[(__bridge NSString *)kCTFontWeightTrait];
  double want = [weight doubleValue];
  bool italic = [traits[(__bridge NSString *)kCTFontSymbolicTrait] unsignedIntValue] & kCTFontTraitItalic || [traits[(__bridge NSString *)kCTFontSlantTrait] doubleValue] > 0;
  bool bold = !weight && [traits[(__bridge NSString *)kCTFontSymbolicTrait] unsignedIntValue] & kCTFontTraitBold;
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *each in [UIFont familyNames]) {
    if (family && [each caseInsensitiveCompare:family] != NSOrderedSame) continue;
    for (NSString *n in [UIFont fontNamesForFamilyName:each]) {
      UIFont *f = [UIFont fontWithName:n size:d.pointSize ?: 12];
      if (f && (!style || [f._apxFace.styleName caseInsensitiveCompare:style] == NSOrderedSame)) [all addObject:f.fontDescriptor];
    }
  }
  double (^far)(UIFontDescriptor *) = ^(UIFontDescriptor *o) {
    NSDictionary *t = [o objectForKey:(__bridge NSString *)kCTFontTraitsAttribute];
    double w = [t[(__bridge NSString *)kCTFontWeightTrait] doubleValue];
    return fabs(w - (bold ? 0.4 : want)) + (!!(o.symbolicTraits & UIFontDescriptorTraitItalic) != italic ? 10 : 0);
  };
  if (traits) [all sortWithOptions:NSSortStable usingComparator:^(id a, id b) { return [@(far(a)) compare:@(far(b))]; }];
  return all;
}
CFArrayRef CTFontDescriptorCreateMatchingFontDescriptors(CTFontDescriptorRef d, CFSetRef mandatory) {
  NSArray *all = d ? matching(descriptor(d)) : nil;
  return all.count ? GIVE(CFArrayRef, all) : NULL;
}
CTFontDescriptorRef CTFontDescriptorCreateMatchingFontDescriptor(CTFontDescriptorRef d, CFSetRef mandatory) {
  UIFontDescriptor *first = d ? matching(descriptor(d)).firstObject : nil;
  return first ? GIVE(CTFontDescriptorRef, first) : NULL;
}

// ---- Collections ----

KEY(kCTFontCollectionRemoveDuplicatesOption, "CTFontCollectionRemoveDuplicatesOption");  // there are none
@interface ApxCTFontCollection : NSObject { @package NSArray<UIFontDescriptor *> *_queries; }  // nil: every font
@end
@implementation ApxCTFontCollection
- (CFTypeID)_cfTypeID { return (CFTypeID)(__bridge void *)self.class; }
@end
CFTypeID CTFontCollectionGetTypeID(void) { return (CFTypeID)(__bridge void *)[ApxCTFontCollection class]; }
CTFontCollectionRef CTFontCollectionCreateFromAvailableFonts(CFDictionaryRef options) { return GIVE(CTFontCollectionRef, [ApxCTFontCollection new]); }
CTFontCollectionRef CTFontCollectionCreateWithFontDescriptors(CFArrayRef queries, CFDictionaryRef options) {
  ApxCTFontCollection *c = [ApxCTFontCollection new];
  c->_queries = [(__bridge NSArray *)queries copy] ?: @[];
  return GIVE(CTFontCollectionRef, c);
}
CTFontCollectionRef CTFontCollectionCreateCopyWithFontDescriptors(CTFontCollectionRef old, CFArrayRef queries, CFDictionaryRef options) {
  if (!old) return NULL;
  ApxCTFontCollection *c = [ApxCTFontCollection new];
  NSArray *had = ((__bridge ApxCTFontCollection *)old)->_queries;
  c->_queries = had && queries ? [had arrayByAddingObjectsFromArray:(__bridge NSArray *)queries] : had;
  return GIVE(CTFontCollectionRef, c);
}
CFArrayRef CTFontCollectionCreateMatchingFontDescriptors(CTFontCollectionRef c) {
  if (!c) return NULL;
  NSArray *queries = ((__bridge ApxCTFontCollection *)c)->_queries;
  NSMutableOrderedSet *all = [NSMutableOrderedSet orderedSet];
  for (UIFontDescriptor *q in queries ?: @[[UIFontDescriptor fontDescriptorWithFontAttributes:@{}]]) [all addObjectsFromArray:matching(q)];
  return all.count ? GIVE(CFArrayRef, all.array) : NULL;
}

// ---- Fonts ----

CFTypeID CTFontGetTypeID(void) { return (CFTypeID)(__bridge void *)[UIFont class]; }
static CTFontRef give(UIFont *f, const CGAffineTransform *m) CF_RETURNS_RETAINED {
  return GIVE(CTFontRef, m ? [f _apxWithMatrix:*m] : f);
}
CTFontRef CTFontCreateWithName(CFStringRef name, CGFloat size, const CGAffineTransform *m) {
  if (size == 0) size = 12;
  UIFont *f = [UIFont fontWithName:(__bridge NSString *)name size:size];
  return give(f ?: [UIFont fontWithName:@"Helvetica" size:size], m);  // never NULL, as on iOS
}
CTFontRef CTFontCreateWithNameAndOptions(CFStringRef name, CGFloat size, const CGAffineTransform *m,
                                         CTFontOptions options) {
  return CTFontCreateWithName(name, size, m);
}
CTFontRef CTFontCreateWithFontDescriptor(CTFontDescriptorRef d, CGFloat size, const CGAffineTransform *m) {
  return give([UIFont fontWithDescriptor:descriptor(d) size:size], m);
}
CTFontRef CTFontCreateUIFontForLanguage(CTFontUIFontType type, CGFloat size, CFStringRef language) {
  bool bold = type == kCTFontUIFontEmphasizedSystem || type == kCTFontUIFontSmallEmphasizedSystem;
  if (size <= 0) size = type == kCTFontUIFontSmallSystem || type == kCTFontUIFontSmallEmphasizedSystem ? 11 : 13;
  if (type == kCTFontUIFontUserFixedPitch)
    return GIVE(CTFontRef, [UIFont monospacedSystemFontOfSize:size weight:UIFontWeightRegular]);
  return GIVE(CTFontRef, bold ? [UIFont boldSystemFontOfSize:size] : [UIFont systemFontOfSize:size]);
}
CTFontRef CTFontCreateCopyWithAttributes(CTFontRef f, CGFloat size, const CGAffineTransform *m, CTFontDescriptorRef d) {
  if (!f) return NULL;
  UIFontDescriptor *all = font(f).fontDescriptor;
  if (d) all = [all fontDescriptorByAddingAttributes:descriptor(d).fontAttributes];
  return give([UIFont fontWithDescriptor:all size:size > 0 ? size : font(f).pointSize], m);
}
CTFontRef CTFontCreateCopyWithSymbolicTraits(CTFontRef f, CGFloat size, const CGAffineTransform *m,
                                             CTFontSymbolicTraits value, CTFontSymbolicTraits mask) {
  if (!f) return NULL;
  UIFontDescriptor *d = font(f).fontDescriptor;
  d = [d fontDescriptorWithSymbolicTraits:(d.symbolicTraits & ~mask) | (value & mask)];
  return d ? give([UIFont fontWithDescriptor:d size:size > 0 ? size : font(f).pointSize], m) : NULL;
}
CTFontRef CTFontCreateForString(CTFontRef f, CFStringRef string, CFRange range) {
  if (!f || !string) return f ? CFRetain(f) : NULL;
  NSString *s = (__bridge NSString *)string;
  NSRange all = NSIntersectionRange(NSMakeRange(0, s.length), NSMakeRange(range.location, range.length));
  ApxFontFace *own = font(f)._apxFace, *other = [own faceForCharacters:[s substringWithRange:all]];
  return other == own ? CFRetain(f) : GIVE(CTFontRef, [UIFont _apxFontWithFace:other size:font(f).pointSize]);
}
CTFontRef CTFontCreateForStringWithLanguage(CTFontRef f, CFStringRef string, CFRange range, CFStringRef language) { return CTFontCreateForString(f, string, range); }  // one order of fonts for all
CTFontRef CTFontCreateWithGraphicsFont(CGFontRef g, CGFloat size, const CGAffineTransform *m, CTFontDescriptorRef d) {
  NSString *name = CFBridgingRelease(CGFontCopyPostScriptName(g));
  return name ? CTFontCreateWithName((__bridge CFStringRef)name, size, m) : NULL;
}
CGFontRef CTFontCopyGraphicsFont(CTFontRef f, CTFontDescriptorRef *d) {
  if (d) *d = f ? CTFontCopyFontDescriptor(f) : NULL;
  return f ? CGFontCreateWithFontName((__bridge CFStringRef)font(f).fontName) : NULL;
}
CTFontDescriptorRef CTFontCopyFontDescriptor(CTFontRef f) {
  return f ? GIVE(CTFontDescriptorRef, font(f).fontDescriptor) : NULL;
}
CFTypeRef CTFontCopyAttribute(CTFontRef f, CFStringRef key) {
  return f ? GIVE(CFTypeRef, [font(f).fontDescriptor objectForKey:(__bridge NSString *)key]) : NULL;
}
CGFloat CTFontGetSize(CTFontRef f) { return font(f).pointSize; }
CGAffineTransform CTFontGetMatrix(CTFontRef f) { return f ? font(f)._apxMatrix : CGAffineTransformIdentity; }
CTFontSymbolicTraits CTFontGetSymbolicTraits(CTFontRef f) {
  return (CTFontSymbolicTraits)font(f).fontDescriptor.symbolicTraits;
}
CFDictionaryRef CTFontCopyTraits(CTFontRef f) { return CTFontCopyAttribute(f, kCTFontTraitsAttribute); }
CFStringRef CTFontCopyPostScriptName(CTFontRef f) { return f ? GIVE(CFStringRef, font(f).fontName) : NULL; }
CFStringRef CTFontCopyFamilyName(CTFontRef f) { return f ? GIVE(CFStringRef, font(f).familyName) : NULL; }
CFStringRef CTFontCopyFullName(CTFontRef f) { return CTFontCopyAttribute(f, kCTFontDisplayNameAttribute); }
CFStringRef CTFontCopyDisplayName(CTFontRef f) { return CTFontCopyFullName(f); }
CFStringRef CTFontCopyName(CTFontRef f, CFStringRef key) {
  NSString *k = (__bridge NSString *)key;
  if (!f || !k) return NULL;
  if ([k isEqual:(__bridge id)kCTFontPostScriptNameKey]) return CTFontCopyPostScriptName(f);
  if ([k isEqual:(__bridge id)kCTFontFamilyNameKey]) return CTFontCopyFamilyName(f);
  if ([k isEqual:(__bridge id)kCTFontFullNameKey]) return CTFontCopyFullName(f);
  if ([k isEqual:(__bridge id)kCTFontStyleNameKey] || [k isEqual:(__bridge id)kCTFontSubFamilyNameKey])
    return GIVE(CFStringRef, font(f)._apxFace.styleName);
  return NULL;  // the font has none of the others
}
CFStringRef CTFontCopyLocalizedName(CTFontRef f, CFStringRef key, CFStringRef *language) {
  CFStringRef name = CTFontCopyName(f, key);
  if (language) *language = name ? CFRetain(CFSTR("en")) : NULL;
  return name;
}
// The characters of the font's cmap (formats 4 and 12). Others are drawn too, from fonts that have them, as on iOS.
CFCharacterSetRef CTFontCopyCharacterSet(CTFontRef f) {
  if (!f) return NULL;
  NSMutableCharacterSet *all = [[NSMutableCharacterSet alloc] init];
  NSData *d = CFBridgingRelease(CTFontCopyTable(f, kCTFontTableCmap, 0));
  const uint8_t *p = d.bytes;
  size_t n = d.length;
#define U16(at) ((at) + 2 <= n ? p[at] << 8 | p[(at) + 1] : 0)
#define U32(at) ((uint32_t)U16(at) << 16 | U16((at) + 2))
  for (size_t t = 0; n && t < (size_t)U16(2); t++) {
    size_t at = U32(4 + 8 * t + 4);
    int format = U16(at), count = U16(at + 6) / 2;
    if (format == 4)
      for (int i = 0; i < count; i++) {
        unsigned last = U16(at + 14 + 2 * i), first = U16(at + 16 + 2 * count + 2 * i);
        if (first <= last && last < 0xFFFF) [all addCharactersInRange:NSMakeRange(first, last - first + 1)];
      }
    if (format == 12)
      for (uint32_t i = 0; i < U32(at + 12) && at + 16 + 12 * i + 12 <= n; i++) {
        uint32_t first = U32(at + 16 + 12 * i), last = U32(at + 20 + 12 * i);
        if (first <= last && last <= 0x10FFFF) [all addCharactersInRange:NSMakeRange(first, last - first + 1)];
      }
  }
#undef U16
#undef U32
  return GIVE(CFCharacterSetRef, [all copy]);
}
CFArrayRef CTFontCopyAvailableTables(CTFontRef f, CTFontTableOptions options) {
  CGFontRef g = f ? CTFontCopyGraphicsFont(f, NULL) : NULL;
  CFArrayRef tags = g ? CGFontCopyTableTags(g) : NULL;
  CGFontRelease(g);
  return tags;
}
CFDataRef CTFontCopyTable(CTFontRef f, CTFontTableTag tag, CTFontTableOptions options) {
  size_t size = 0;
  void *bytes = f && tag ? apx_font_table(font(f)._apxFace->font, tag, &size) : NULL;
  return bytes ? GIVE(CFDataRef, [NSData dataWithBytesNoCopy:bytes length:size freeWhenDone:YES]) : NULL;
}
// The axes of the file's fvar table (OpenType).
CFArrayRef CTFontCopyVariationAxes(CTFontRef f) {
  NSData *d = f ? CFBridgingRelease(CTFontCopyTable(f, 'fvar', 0)) : nil;
  const uint8_t *p = d.bytes;
  size_t n = d.length;
#define U16(at) ((at) + 2 <= n ? (uint32_t)p[at] << 8 | p[(at) + 1] : 0)
#define FIXED(at) ((int32_t)(U16(at) << 16 | U16((at) + 2)) / 65536.0)
  NSMutableArray *all = [NSMutableArray array];
  size_t at = U16(4), each = U16(10);
  for (size_t i = 0; n && i < U16(8) && at + 20 <= n && each >= 20; i++, at += each) {
    uint32_t tag = U16(at) << 16 | U16(at + 2);
    [all addObject:@{(__bridge id)kCTFontVariationAxisIdentifierKey: @(tag), (__bridge id)kCTFontVariationAxisMinimumValueKey: @(FIXED(at + 4)),
                     (__bridge id)kCTFontVariationAxisDefaultValueKey: @(FIXED(at + 8)), (__bridge id)kCTFontVariationAxisMaximumValueKey: @(FIXED(at + 12)),
                     (__bridge id)kCTFontVariationAxisHiddenKey: @((U16(at + 16) & 1) != 0),
                     (__bridge id)kCTFontVariationAxisNameKey: [NSString stringWithFormat:@"%c%c%c%c", tag >> 24, tag >> 16 & 255, tag >> 8 & 255, tag & 255]}];
  }
#undef U16
#undef FIXED
  return all.count ? GIVE(CFArrayRef, all) : NULL;
}
CFDictionaryRef CTFontCopyVariation(CTFontRef f) { return f && font(f)._apxFace->axes ? GIVE(CFDictionaryRef, font(f)._apxFace->axes) : NULL; }  // the values that are not the default ones
CFIndex CTFontGetGlyphCount(CTFontRef f) { return f ? apx_font_glyph_count(font(f)._apxFace->font, NULL) : 0; }
CGRect CTFontGetBoundingBox(CTFontRef f) {
  CGFloat s = CTFontGetSize(f);
  return CGRectMake(-0.1 * s, -CTFontGetDescent(f), 1.3 * s, CTFontGetAscent(f) + CTFontGetDescent(f));
}
CGFloat CTFontGetAscent(CTFontRef f) { return font(f).ascender; }
CGFloat CTFontGetDescent(CTFontRef f) { return -font(f).descender; }
CGFloat CTFontGetLeading(CTFontRef f) { return font(f).leading; }
CGFloat CTFontGetCapHeight(CTFontRef f) { return font(f).capHeight; }
CGFloat CTFontGetXHeight(CTFontRef f) { return font(f).xHeight; }
CGFloat CTFontGetUnderlinePosition(CTFontRef f) { return font(f).pointSize * -0.12; }
CGFloat CTFontGetUnderlineThickness(CTFontRef f) { return font(f).pointSize * 0.05; }
CGFloat CTFontGetSlantAngle(CTFontRef f) { return CTFontGetSymbolicTraits(f) & kCTFontTraitItalic ? -9.4 : 0; }
unsigned CTFontGetUnitsPerEm(CTFontRef f) {
  int units = 0;
  if (f) apx_font_glyph_count(font(f)._apxFace->font, &units);
  return (unsigned)units;
}

// ---- Glyphs ----

// A glyph has its number in the font's file. What the file has no glyph for, and this font shows with those of other files or as one picture of
// many characters, has one of the numbers after the file's last: that plus its place in `longer`. Glyph 0 stands for what is no glyph of its own,
// such as the second half of an emoji: it has no width and draws nothing. UNLIKE a device, where it is the box for a missing character.
enum { MOST_LONGER = 0x800, LONGEST = 40 };
static NSMutableArray<NSString *> *longer;
static ApxFont *file(CTFontRef f) { return font(f)._apxFace->font; }

CGGlyph ApxCTGlyphOf(UIFont *f, NSString *text) {
  static NSMutableDictionary<NSString *, NSNumber *> *numbers;
  unichar c = [text characterAtIndex:0];
  if (text.length > LONGEST || (text.length == 1 && (c & 0xF800) == 0xD800)) return 0;
  bool pair = text.length == 2 && (c & 0xFC00) == 0xD800;
  int own = text.length == 1 ? apx_font_glyph(f._apxFace->font, c)
            : pair ? apx_font_glyph(f._apxFace->font, 0x10000 + ((c - 0xD800u) << 10) + ([text characterAtIndex:1] - 0xDC00u)) : 0;
  if (own) return (CGGlyph)own;
  @synchronized([UIFont class]) {
    if (!longer) longer = [NSMutableArray array], numbers = [NSMutableDictionary dictionary];
    NSNumber *known = numbers[text];
    NSUInteger at = known ? known.unsignedIntegerValue : longer.count, g = at + (NSUInteger)apx_font_glyph_count(f._apxFace->font, NULL);
    if ((!known && at == MOST_LONGER) || g > 0xFFFE) {
      apx_gap("Core Text: glyphs of more than 2048 characters that a font takes from others");
      return 0;
    }
    if (!known) {
      [longer addObject:[text copy]];
      numbers[text] = @(at);
    }
    return (CGGlyph)g;
  }
}
// The characters behind one of the numbers after the file's last. 0: it is a glyph of the file, or none.
size_t ApxCTGlyphText(ApxFont *f, CGGlyph g, UniChar out[LONGEST]) {
  int first = apx_font_glyph_count(f, NULL);
  if (g < first) return 0;
  @synchronized([UIFont class]) {
    NSString *text = (NSUInteger)(g - first) < longer.count ? longer[(NSUInteger)(g - first)] : nil;
    [text getCharacters:out range:NSMakeRange(0, text.length)];
    return text.length;
  }
}
static size_t characters(CTFontRef f, CGGlyph g, UniChar out[LONGEST]) { return ApxCTGlyphText(file(f), g, out); }

bool CTFontGetGlyphsForCharacters(CTFontRef f, const UniChar text[], CGGlyph glyphs[], CFIndex n) {
  bool all = f != NULL;
  for (CFIndex i = 0; i < n; i++) {
    UniChar units[2] = {text[i], i + 1 < n ? text[i + 1] : 0};
    bool pair = (units[0] & 0xFC00) == 0xD800 && (units[1] & 0xFC00) == 0xDC00;
    glyphs[i] = f ? (CGGlyph)apx_font_glyph(file(f), pair ? 0x10000 + ((units[0] - 0xD800u) << 10) + (units[1] - 0xDC00u) : units[0]) : 0;
    all &= glyphs[i] != 0;
    if (pair) glyphs[++i] = 0;
  }
  return all;
}
static double advance(CTFontRef f, CGGlyph g) {
  if (!g) return 0;
  UniChar text[LONGEST];
  size_t n = characters(f, g, text);
  CGAffineTransform m = font(f)._apxMatrix;
  return (n ? apx_text_width(file(f), font(f).pointSize, text, n, NULL) : apx_glyph_advance(file(f), font(f).pointSize, g)) * hypot(m.a, m.b);
}
double CTFontGetAdvancesForGlyphs(CTFontRef f, CTFontOrientation o, const CGGlyph glyphs[], CGSize advances[],
                                  CFIndex n) {
  if (!f || n <= 0) return 0;
  double width = 0;
  for (CFIndex i = 0; i < n; i++) {
    double w = advance(f, glyphs[i]);
    if (advances) advances[i] = CGSizeMake(w, 0);
    width += w;
  }
  return width;
}
// From the glyph's place in a line of text to the one in a column: half its width to the left, and up by the ascent.
void CTFontGetVerticalTranslationsForGlyphs(CTFontRef f, const CGGlyph glyphs[], CGSize translations[], CFIndex n) {
  CTFontGetAdvancesForGlyphs(f, kCTFontOrientationHorizontal, glyphs, translations, n);
  for (CFIndex i = 0; f && i < n; i++) translations[i] = CGSizeMake(-translations[i].width / 2, -CTFontGetAscent(f));
}
void apx_text_path(void *cr, ApxFont *font, double size, const uint16_t *text, size_t n, double x, double baseline);
CGPathRef CTFontCreatePathForGlyph(CTFontRef f, CGGlyph glyph, const CGAffineTransform *m) {
  if (!f || !glyph) return NULL;
  UniChar text[LONGEST];
  size_t n = characters(f, glyph, text);
  cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_A8, 1, 1);
  cairo_t *cr = cairo_create(s);
  CGAffineTransform up = CGAffineTransformMakeScale(1, -1);  // glyphs have y up
  up = CGAffineTransformConcat(up, font(f)._apxMatrix);
  if (m) up = CGAffineTransformConcat(up, *m);
  if (n) apx_text_path(cr, file(f), font(f).pointSize, text, n, 0, 0);
  else apx_glyph_out(cr, file(f), font(f).pointSize, glyph, 0, 0, true);
  cairo_path_t *all = cairo_copy_path(cr);
  CGMutablePathRef p = CGPathCreateMutable();
  for (int i = 0; i < all->num_data; i += all->data[i].header.length) {
    const cairo_path_data_t *d = &all->data[i];
    if (d->header.type == 0) CGPathMoveToPoint(p, &up, d[1].point.x, d[1].point.y);
    else if (d->header.type == 1) CGPathAddLineToPoint(p, &up, d[1].point.x, d[1].point.y);
    else if (d->header.type == 2)
      CGPathAddCurveToPoint(p, &up, d[1].point.x, d[1].point.y, d[2].point.x, d[2].point.y, d[3].point.x, d[3].point.y);
    else CGPathCloseSubpath(p);
  }
  cairo_path_destroy(all);
  cairo_destroy(cr);
  cairo_surface_destroy(s);
  if (CGPathIsEmpty(p)) {  // a space has none
    CGPathRelease(p);
    return NULL;
  }
  return p;
}
CGRect CTFontGetBoundingRectsForGlyphs(CTFontRef f, CTFontOrientation o, const CGGlyph glyphs[], CGRect rects[],
                                       CFIndex n) {
  CGRect all = CGRectNull;
  for (CFIndex i = 0; i < n; i++) {
    CGPathRef p = CTFontCreatePathForGlyph(f, glyphs[i], NULL);
    CGRect r = p ? CGPathGetPathBoundingBox(p) : CGRectZero;
    CGPathRelease(p);
    if (rects) rects[i] = r;
    if (!CGRectIsEmpty(r)) all = CGRectUnion(all, r);
  }
  return CGRectIsNull(all) ? CGRectZero : all;
}
void CTFontDrawGlyphs(CTFontRef f, const CGGlyph glyphs[], const CGPoint at[], size_t n, CGContextRef c) {
  if (!f || !c) return;
  CGPoint keep = CGContextGetTextPosition(c);
  for (size_t i = 0; i < n; i++) {
    if (!glyphs[i]) continue;
    CGPoint p = CGPointApplyAffineTransform(at[i], CGContextGetTextMatrix(c));
    ApxCGContextBeginText(c);
    CGAffineTransform m = CGContextGetTextMatrix(c);
    CGContextSetTextMatrix(c, CGAffineTransformConcat(font(f)._apxMatrix, m));
    CGContextSetTextPosition(c, p.x, p.y);
    ApxCGContextShowGlyph(c, file(f), font(f).pointSize, glyphs[i]);
    CGContextSetTextMatrix(c, m);
    ApxCGContextEndText(c);
  }
  CGContextSetTextPosition(c, keep.x, keep.y);
}

// ---- Fonts of files ----

static bool fail(CFErrorRef *error, CTFontManagerError code) {
  if (error)
    *error = GIVE(CFErrorRef, [NSError errorWithDomain:(__bridge NSString *)kCTFontManagerErrorDomain
                                                  code:code
                                              userInfo:nil]);
  return false;
}
CFArrayRef CTFontManagerCopyAvailableFontFamilyNames(void) { return GIVE(CFArrayRef, [UIFont familyNames]); }
CFArrayRef CTFontManagerCopyAvailablePostScriptNames(void) {
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *family in [UIFont familyNames]) [all addObjectsFromArray:[UIFont fontNamesForFamilyName:family]];
  return GIVE(CFArrayRef, all);
}
CFArrayRef CTFontManagerCreateFontDescriptorsFromURL(CFURLRef url) {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxFontFace *f in [ApxFontFace registerFile:[(__bridge NSURL *)url path]])
    [all addObject:[UIFont _apxFontWithFace:f size:12].fontDescriptor];
  return all.count ? GIVE(CFArrayRef, all) : NULL;
}
CTFontDescriptorRef CTFontManagerCreateFontDescriptorFromData(CFDataRef data) {
  CGDataProviderRef p = CGDataProviderCreateWithCFData(data);
  CGFontRef f = p ? CGFontCreateWithDataProvider(p) : NULL;
  CGDataProviderRelease(p);
  CTFontDescriptorRef d = f ? CTFontDescriptorCreateWithNameAndSize(
                                  (__bridge CFStringRef)(NSString *)CFBridgingRelease(CGFontCopyPostScriptName(f)), 0)
                            : NULL;
  CGFontRelease(f);
  return d;
}
bool CTFontManagerRegisterFontsForURL(CFURLRef url, CTFontManagerScope scope, CFErrorRef *error) {
  NSString *path = [(__bridge NSURL *)url path];
  if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return fail(error, kCTFontManagerErrorFileNotFound);
  static NSMutableSet *done;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ done = [NSMutableSet set]; });
  @synchronized(done) {
    if ([done containsObject:path]) return fail(error, kCTFontManagerErrorAlreadyRegistered);
    if (![ApxFontFace registerFile:path].count) return fail(error, kCTFontManagerErrorUnrecognizedFormat);
    [done addObject:path];
  }
  return true;
}
bool CTFontManagerUnregisterFontsForURL(CFURLRef url, CTFontManagerScope scope, CFErrorRef *error) {
  return true;
}  // the font stays: nothing asks for it any more
bool CTFontManagerRegisterGraphicsFont(CGFontRef f, CFErrorRef *error) {
  return f ? true : fail(error, kCTFontManagerErrorUnrecognizedFormat);
}
bool CTFontManagerUnregisterGraphicsFont(CGFontRef f, CFErrorRef *error) { return true; }

// ---- Paragraph styles: NSParagraphStyle ----

CFTypeID CTParagraphStyleGetTypeID(void) { return (CFTypeID)(__bridge void *)[NSParagraphStyle class]; }
#define NUMBERS(X)                                                                                                  \
  X(FirstLineHeadIndent, firstLineHeadIndent)                                                                       \
  X(HeadIndent, headIndent) X(TailIndent, tailIndent) X(DefaultTabInterval, defaultTabInterval)                     \
      X(LineHeightMultiple, lineHeightMultiple) X(MaximumLineHeight, maximumLineHeight)                             \
          X(MinimumLineHeight, minimumLineHeight) X(LineSpacing, lineSpacing) X(ParagraphSpacing, paragraphSpacing) \
              X(ParagraphSpacingBefore, paragraphSpacingBefore) X(LineSpacingAdjustment, lineSpacing)               \
                  X(MinimumLineSpacing, lineSpacing)
static const NSTextAlignment to_ns[] = {NSTextAlignmentLeft, NSTextAlignmentRight, NSTextAlignmentCenter,
                                        NSTextAlignmentJustified, NSTextAlignmentNatural};
CTParagraphStyleRef CTParagraphStyleCreate(const CTParagraphStyleSetting *s, size_t n) {
  NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
  for (size_t i = 0; i < n; i++) {
    const void *v = s[i].value;
    switch (s[i].spec) {
#define X(Name, name) \
  case kCTParagraphStyleSpecifier##Name: p.name = *(const CGFloat *)v; break;
      NUMBERS(X)
#undef X
      case kCTParagraphStyleSpecifierAlignment: p.alignment = to_ns[*(const uint8_t *)v % 5]; break;
      case kCTParagraphStyleSpecifierLineBreakMode: p.lineBreakMode = *(const uint8_t *)v; break;
      case kCTParagraphStyleSpecifierBaseWritingDirection: p.baseWritingDirection = *(const int8_t *)v; break;
      case kCTParagraphStyleSpecifierTabStops: p.tabStops = (__bridge NSArray *)*(const CFArrayRef *)v; break;
      case kCTParagraphStyleSpecifierMaximumLineSpacing: break;  // a limit that no line here reaches
      case kCTParagraphStyleSpecifierLineBoundsOptions:
        [p set_apxLineBounds:*(const CTLineBoundsOptions *)v];
        if (*(const CTLineBoundsOptions *)v & ~(CTLineBoundsOptions)(ApxLineBoundsNoLeading | ApxLineBoundsNoShifts | ApxLineBoundsHang | kCTLineBoundsUseOpticalBounds))
          apx_gap("CTParagraphStyleCreate: lines do not stand by the ink of their letters or the room other languages need");
        break;
      default: break;
    }
  }
  return GIVE(CTParagraphStyleRef, [p copy]);
}
CTParagraphStyleRef CTParagraphStyleCreateCopy(CTParagraphStyleRef p) { return p ? CFRetain(p) : NULL; }
bool CTParagraphStyleGetValueForSpecifier(CTParagraphStyleRef ref, CTParagraphStyleSpecifier spec, size_t size,
                                          void *out) {
  NSParagraphStyle *p = (__bridge NSParagraphStyle *)ref;
  if (!p || !out) return false;
  switch (spec) {
#define X(Name, name) \
  case kCTParagraphStyleSpecifier##Name: \
    if (size < sizeof(CGFloat)) return false; \
    *(CGFloat *)out = p.name; \
    return true;
    NUMBERS(X)
#undef X
    case kCTParagraphStyleSpecifierAlignment:
      for (int i = 0; i < 5; i++)
        if (to_ns[i] == p.alignment) *(uint8_t *)out = i;
      return true;
    case kCTParagraphStyleSpecifierLineBreakMode: *(uint8_t *)out = p.lineBreakMode; return true;
    case kCTParagraphStyleSpecifierBaseWritingDirection: *(int8_t *)out = p.baseWritingDirection; return true;
    case kCTParagraphStyleSpecifierLineBoundsOptions:
      if (size < sizeof(CTLineBoundsOptions)) return false;
      *(CTLineBoundsOptions *)out = p._apxLineBounds;
      return true;
    case kCTParagraphStyleSpecifierTabStops: *(CFArrayRef *)out = (__bridge CFArrayRef)p.tabStops; return true;
    default: return false;
  }
}
CTTextAlignment NSTextAlignmentToCTTextAlignment(NSTextAlignment a) {
  for (int i = 0; i < 5; i++)
    if (to_ns[i] == a) return i;
  return kCTTextAlignmentNatural;
}
NSTextAlignment NSTextAlignmentFromCTTextAlignment(CTTextAlignment a) {
  return a < 5 ? to_ns[a] : NSTextAlignmentNatural;
}

// ---- Tab stops: NSTextTab ----

static NSTextTab *tab(CTTextTabRef t) { return (__bridge NSTextTab *)t; }
CFTypeID CTTextTabGetTypeID(void) { return (CFTypeID)(__bridge void *)[NSTextTab class]; }
CTTextTabRef CTTextTabCreate(CTTextAlignment a, double location, CFDictionaryRef options) {
  return GIVE(CTTextTabRef, [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentFromCTTextAlignment(a)
                                                            location:location
                                                             options:(__bridge NSDictionary *)options ?: @{}]);
}
CTTextAlignment CTTextTabGetAlignment(CTTextTabRef t) { return NSTextAlignmentToCTTextAlignment(tab(t).alignment); }
double CTTextTabGetLocation(CTTextTabRef t) { return tab(t).location; }
CFDictionaryRef CTTextTabGetOptions(CTTextTabRef t) { return (__bridge CFDictionaryRef)tab(t).options; }
