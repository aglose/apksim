#ifndef CTRUBYANNOTATION_H
#define CTRUBYANNOTATION_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
typedef const struct __CTRubyAnnotation *CTRubyAnnotationRef;
typedef CF_ENUM(uint8_t, CTRubyAlignment) {
  kCTRubyAlignmentInvalid = (uint8_t)-1,
  kCTRubyAlignmentAuto = 0,
  kCTRubyAlignmentStart = 1,
  kCTRubyAlignmentCenter = 2,
  kCTRubyAlignmentEnd = 3,
  kCTRubyAlignmentDistributeLetter = 4,
  kCTRubyAlignmentDistributeSpace = 5,
  kCTRubyAlignmentLineEdge = 6,
};
typedef CF_ENUM(uint8_t, CTRubyOverhang) {
  kCTRubyOverhangInvalid = (uint8_t)-1,
  kCTRubyOverhangAuto = 0,
  kCTRubyOverhangStart = 1,
  kCTRubyOverhangEnd = 2,
  kCTRubyOverhangNone = 3,
};
typedef CF_ENUM(uint8_t, CTRubyPosition) {
  kCTRubyPositionBefore = 0,
  kCTRubyPositionAfter = 1,
  kCTRubyPositionInterCharacter = 2,
  kCTRubyPositionInline = 3,
  kCTRubyPositionCount,
};
CG_BEGIN_AUDITED
CG_EXTERN const CFStringRef kCTRubyAnnotationSizeFactorAttributeName;
CG_EXTERN const CFStringRef kCTRubyAnnotationScaleToFitAttributeName;
CG_EXTERN CFTypeID CTRubyAnnotationGetTypeID(void);
CG_EXTERN CTRubyAnnotationRef CTRubyAnnotationCreate(CTRubyAlignment alignment, CTRubyOverhang overhang,
                                                     CGFloat sizeFactor, CFStringRef _Nullable text[_Nonnull kCTRubyPositionCount]);
CG_EXTERN CTRubyAnnotationRef CTRubyAnnotationCreateWithAttributes(CTRubyAlignment alignment, CTRubyOverhang overhang,
                                                                   CTRubyPosition position, CFStringRef string,
                                                                   CFDictionaryRef _Nullable attributes);
CG_EXTERN CTRubyAnnotationRef CTRubyAnnotationCreateCopy(CTRubyAnnotationRef rubyAnnotation);
CG_EXTERN CTRubyAlignment CTRubyAnnotationGetAlignment(CTRubyAnnotationRef rubyAnnotation);
CG_EXTERN CTRubyOverhang CTRubyAnnotationGetOverhang(CTRubyAnnotationRef rubyAnnotation);
CG_EXTERN CGFloat CTRubyAnnotationGetSizeFactor(CTRubyAnnotationRef rubyAnnotation);
CG_EXTERN CFStringRef _Nullable CTRubyAnnotationGetTextForPosition(CTRubyAnnotationRef rubyAnnotation, CTRubyPosition position);
CG_END_AUDITED
#endif
