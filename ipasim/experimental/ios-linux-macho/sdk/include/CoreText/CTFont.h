#ifndef CTFONT_H
#define CTFONT_H
#include <CoreText/CTFontDescriptor.h>
typedef const struct __CTFont *CTFontRef;  // a UIFont
typedef CF_OPTIONS(CFOptionFlags, CTFontOptions) {
  kCTFontOptionsDefault = 0,
  kCTFontOptionsPreventAutoActivation = 1 << 0,
  kCTFontOptionsPreferSystemFont = 1 << 2,
};
typedef CF_ENUM(uint32_t, CTFontUIFontType) {
  kCTFontUIFontNone = (uint32_t)-1,
  kCTFontUIFontUser = 0,
  kCTFontUIFontUserFixedPitch = 1,
  kCTFontUIFontSystem = 2,
  kCTFontUIFontEmphasizedSystem = 3,
  kCTFontUIFontSmallSystem = 4,
  kCTFontUIFontSmallEmphasizedSystem = 5,
  kCTFontUIFontLabel = 10,
};
typedef CF_ENUM(uint32_t, CTFontOrientation) {
  kCTFontOrientationDefault = 0,
  kCTFontOrientationHorizontal = 1,
  kCTFontOrientationVertical = 2,
};
CG_BEGIN_AUDITED
// Names for CTFontCopyName.
CG_EXTERN const CFStringRef kCTFontCopyrightNameKey;
CG_EXTERN const CFStringRef kCTFontFamilyNameKey;
CG_EXTERN const CFStringRef kCTFontSubFamilyNameKey;
CG_EXTERN const CFStringRef kCTFontStyleNameKey;
CG_EXTERN const CFStringRef kCTFontUniqueNameKey;
CG_EXTERN const CFStringRef kCTFontFullNameKey;
CG_EXTERN const CFStringRef kCTFontVersionNameKey;
CG_EXTERN const CFStringRef kCTFontPostScriptNameKey;
typedef CF_OPTIONS(uint32_t, CTFontTableOptions) { kCTFontTableOptionNoOptions = 0 };
typedef FourCharCode CTFontTableTag;
enum {
  kCTFontTableCFF = 'CFF ',
  kCTFontTableCmap = 'cmap',
  kCTFontTableCOLR = 'COLR',
  kCTFontTableGlyf = 'glyf',
  kCTFontTableHead = 'head',
  kCTFontTableHhea = 'hhea',
  kCTFontTableHmtx = 'hmtx',
  kCTFontTableLoca = 'loca',
  kCTFontTableMaxp = 'maxp',
  kCTFontTableName = 'name',
  kCTFontTableOS2 = 'OS/2',
  kCTFontTablePost = 'post',
  kCTFontTableSbix = 'sbix',
  kCTFontTableSVG = 'SVG ',
};
CG_EXTERN CFTypeID CTFontGetTypeID(void);
CG_EXTERN CTFontRef CTFontCreateWithName(CFStringRef name, CGFloat size, const CGAffineTransform *_Nullable matrix);
CG_EXTERN CTFontRef CTFontCreateWithNameAndOptions(CFStringRef name, CGFloat size, const CGAffineTransform *_Nullable matrix,
                                                   CTFontOptions options);
CG_EXTERN CTFontRef CTFontCreateWithFontDescriptor(CTFontDescriptorRef descriptor, CGFloat size,
                                                   const CGAffineTransform *_Nullable matrix);
CG_EXTERN CTFontRef _Nullable CTFontCreateUIFontForLanguage(CTFontUIFontType uiType, CGFloat size, CFStringRef _Nullable language);
CG_EXTERN CTFontRef CTFontCreateCopyWithAttributes(CTFontRef font, CGFloat size, const CGAffineTransform *_Nullable matrix,
                                                   CTFontDescriptorRef _Nullable attributes);
CG_EXTERN CTFontRef _Nullable CTFontCreateCopyWithSymbolicTraits(CTFontRef font, CGFloat size, const CGAffineTransform *_Nullable matrix,
                                                       CTFontSymbolicTraits symTraitValue,
                                                       CTFontSymbolicTraits symTraitMask);
CG_EXTERN CTFontRef CTFontCreateForString(CTFontRef currentFont, CFStringRef string, CFRange range);
CG_EXTERN CTFontRef CTFontCreateWithGraphicsFont(CGFontRef graphicsFont, CGFloat size, const CGAffineTransform *_Nullable matrix,
                                                 CTFontDescriptorRef _Nullable attributes);
CG_EXTERN CGFontRef CTFontCopyGraphicsFont(CTFontRef font, CTFontDescriptorRef _Nullable *_Nullable attributes);
CG_EXTERN CTFontDescriptorRef CTFontCopyFontDescriptor(CTFontRef font);
CG_EXTERN CFTypeRef _Nullable CTFontCopyAttribute(CTFontRef font, CFStringRef attribute);
CG_EXTERN CGFloat CTFontGetSize(CTFontRef font);
CG_EXTERN CGAffineTransform CTFontGetMatrix(CTFontRef font);
CG_EXTERN CTFontSymbolicTraits CTFontGetSymbolicTraits(CTFontRef font);
CG_EXTERN CTFontRef CTFontCreateForStringWithLanguage(CTFontRef currentFont, CFStringRef string, CFRange range, CFStringRef _Nullable language);
CG_EXTERN CFArrayRef _Nullable CTFontCopyVariationAxes(CTFontRef font);
CG_EXTERN CFDictionaryRef _Nullable CTFontCopyVariation(CTFontRef font);
CG_EXTERN CFDictionaryRef CTFontCopyTraits(CTFontRef font);
CG_EXTERN CFStringRef CTFontCopyPostScriptName(CTFontRef font);
CG_EXTERN CFStringRef CTFontCopyFamilyName(CTFontRef font);
CG_EXTERN CFStringRef CTFontCopyFullName(CTFontRef font);
CG_EXTERN CFStringRef CTFontCopyDisplayName(CTFontRef font);
CG_EXTERN CFStringRef _Nullable CTFontCopyName(CTFontRef font, CFStringRef nameKey);
CG_EXTERN CFStringRef _Nullable CTFontCopyLocalizedName(CTFontRef font, CFStringRef nameKey, CFStringRef _Nullable *_Nullable actualLanguage);
CG_EXTERN CFCharacterSetRef CTFontCopyCharacterSet(CTFontRef font);
CG_EXTERN CFArrayRef _Nullable CTFontCopyAvailableTables(CTFontRef font, CTFontTableOptions options);
CG_EXTERN CFDataRef _Nullable CTFontCopyTable(CTFontRef font, CTFontTableTag table, CTFontTableOptions options);
CG_EXTERN CFIndex CTFontGetGlyphCount(CTFontRef font);
CG_EXTERN CGRect CTFontGetBoundingBox(CTFontRef font);
CG_EXTERN void CTFontGetVerticalTranslationsForGlyphs(CTFontRef font, const CGGlyph glyphs[_Nonnull], CGSize translations[_Nonnull],
                                                      CFIndex count);
CG_EXTERN CGFloat CTFontGetAscent(CTFontRef font);
CG_EXTERN CGFloat CTFontGetDescent(CTFontRef font);
CG_EXTERN CGFloat CTFontGetLeading(CTFontRef font);
CG_EXTERN CGFloat CTFontGetCapHeight(CTFontRef font);
CG_EXTERN CGFloat CTFontGetXHeight(CTFontRef font);
CG_EXTERN CGFloat CTFontGetUnderlinePosition(CTFontRef font);
CG_EXTERN CGFloat CTFontGetUnderlineThickness(CTFontRef font);
CG_EXTERN CGFloat CTFontGetSlantAngle(CTFontRef font);
CG_EXTERN unsigned CTFontGetUnitsPerEm(CTFontRef font);
// Glyphs here are UTF-16 units: they come from CTFontGetGlyphsForCharacters and mean something only to these functions.
CG_EXTERN bool CTFontGetGlyphsForCharacters(CTFontRef font, const UniChar characters[_Nonnull], CGGlyph glyphs[_Nonnull],
                                            CFIndex count);
CG_EXTERN double CTFontGetAdvancesForGlyphs(CTFontRef font, CTFontOrientation orientation, const CGGlyph glyphs[_Nonnull],
                                            CGSize advances[_Nullable], CFIndex count);
CG_EXTERN CGRect CTFontGetBoundingRectsForGlyphs(CTFontRef font, CTFontOrientation orientation, const CGGlyph glyphs[_Nonnull],
                                                 CGRect boundingRects[_Nullable], CFIndex count);
CG_EXTERN CGPathRef _Nullable CTFontCreatePathForGlyph(CTFontRef font, CGGlyph glyph, const CGAffineTransform *_Nullable matrix);
CG_EXTERN void CTFontDrawGlyphs(CTFontRef font, const CGGlyph glyphs[_Nonnull], const CGPoint positions[_Nonnull], size_t count,
                                CGContextRef context);
CG_END_AUDITED
#endif
