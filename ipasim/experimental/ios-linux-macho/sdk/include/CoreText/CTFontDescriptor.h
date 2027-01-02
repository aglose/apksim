#ifndef CTFONTDESCRIPTOR_H
#define CTFONTDESCRIPTOR_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
CG_BEGIN_AUDITED
typedef const struct __CTFontDescriptor *CTFontDescriptorRef;  // a UIFontDescriptor
typedef CF_OPTIONS(uint32_t, CTFontSymbolicTraits) {
  kCTFontTraitItalic = 1 << 0,
  kCTFontTraitBold = 1 << 1,
  kCTFontTraitExpanded = 1 << 5,
  kCTFontTraitCondensed = 1 << 6,
  kCTFontTraitMonoSpace = 1 << 10,
  kCTFontTraitVertical = 1 << 11,
  kCTFontTraitUIOptimized = 1 << 12,
  kCTFontTraitColorGlyphs = 1 << 13,
  // The names up to iOS 5, which older sources still use.
  kCTFontItalicTrait = kCTFontTraitItalic,
  kCTFontBoldTrait = kCTFontTraitBold,
  kCTFontExpandedTrait = kCTFontTraitExpanded,
  kCTFontCondensedTrait = kCTFontTraitCondensed,
  kCTFontMonoSpaceTrait = kCTFontTraitMonoSpace,
  kCTFontVerticalTrait = kCTFontTraitVertical,
  kCTFontUIOptimizedTrait = kCTFontTraitUIOptimized,
  kCTFontColorGlyphsTrait = kCTFontTraitColorGlyphs,
};
CG_EXTERN const CFStringRef kCTFontURLAttribute;
CG_EXTERN const CFStringRef kCTFontNameAttribute;
CG_EXTERN const CFStringRef kCTFontDisplayNameAttribute;
CG_EXTERN const CFStringRef kCTFontFamilyNameAttribute;
CG_EXTERN const CFStringRef kCTFontStyleNameAttribute;
CG_EXTERN const CFStringRef kCTFontTraitsAttribute;
CG_EXTERN const CFStringRef kCTFontSizeAttribute;
CG_EXTERN const CFStringRef kCTFontMatrixAttribute;
CG_EXTERN const CFStringRef kCTFontFeatureSettingsAttribute;
CG_EXTERN const CFStringRef kCTFontCascadeListAttribute;
CG_EXTERN const CFStringRef kCTFontSymbolicTrait;
CG_EXTERN const CFStringRef kCTFontWeightTrait;
CG_EXTERN const CFStringRef kCTFontWidthTrait;
CG_EXTERN const CFStringRef kCTFontSlantTrait;
CG_EXTERN const CFStringRef kCTFontFormatAttribute, kCTFontCharacterSetAttribute, kCTFontVariationAttribute, kCTFontVariationAxesAttribute,
    kCTFontFeatureTypeIdentifierKey, kCTFontFeatureSelectorIdentifierKey, kCTFontOpenTypeFeatureTag, kCTFontOpenTypeFeatureValue, kCTFontVariationAxisIdentifierKey, kCTFontVariationAxisMinimumValueKey,
    kCTFontVariationAxisMaximumValueKey, kCTFontVariationAxisDefaultValueKey, kCTFontVariationAxisNameKey, kCTFontVariationAxisHiddenKey;
CG_EXTERN CFTypeID CTFontDescriptorGetTypeID(void);
CG_EXTERN CTFontDescriptorRef CTFontDescriptorCreateWithNameAndSize(CFStringRef name, CGFloat size);
CG_EXTERN CTFontDescriptorRef CTFontDescriptorCreateWithAttributes(CFDictionaryRef attributes);
CG_EXTERN CTFontDescriptorRef CTFontDescriptorCreateCopyWithAttributes(CTFontDescriptorRef original,
                                                                       CFDictionaryRef attributes);
CG_EXTERN CFTypeRef _Nullable CTFontDescriptorCopyAttribute(CTFontDescriptorRef descriptor, CFStringRef attribute);
CG_EXTERN CFArrayRef _Nullable CTFontDescriptorCreateMatchingFontDescriptors(CTFontDescriptorRef descriptor, CFSetRef _Nullable mandatoryAttributes);
CG_EXTERN CTFontDescriptorRef _Nullable CTFontDescriptorCreateMatchingFontDescriptor(CTFontDescriptorRef descriptor, CFSetRef _Nullable mandatoryAttributes);
CG_EXTERN CFDictionaryRef CTFontDescriptorCopyAttributes(CTFontDescriptorRef descriptor);
CG_END_AUDITED
#endif
