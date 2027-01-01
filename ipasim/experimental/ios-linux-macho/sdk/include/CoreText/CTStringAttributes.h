#ifndef CTSTRINGATTRIBUTES_H
#define CTSTRINGATTRIBUTES_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
typedef CF_OPTIONS(int32_t, CTUnderlineStyle) {
  kCTUnderlineStyleNone = 0,
  kCTUnderlineStyleSingle = 1,
  kCTUnderlineStyleThick = 2,
  kCTUnderlineStyleDouble = 9,
};
CG_BEGIN_AUDITED
CG_EXTERN const CFStringRef kCTFontAttributeName;
CG_EXTERN const CFStringRef kCTForegroundColorAttributeName;  // a CGColor
CG_EXTERN const CFStringRef kCTForegroundColorFromContextAttributeName;
CG_EXTERN const CFStringRef kCTBackgroundColorAttributeName;
CG_EXTERN const CFStringRef kCTKernAttributeName;
CG_EXTERN const CFStringRef kCTTrackingAttributeName;
CG_EXTERN const CFStringRef kCTLigatureAttributeName;
CG_EXTERN const CFStringRef kCTParagraphStyleAttributeName;
CG_EXTERN const CFStringRef kCTStrokeWidthAttributeName;
CG_EXTERN const CFStringRef kCTStrokeColorAttributeName;
CG_EXTERN const CFStringRef kCTUnderlineStyleAttributeName;
CG_EXTERN const CFStringRef kCTUnderlineColorAttributeName;
CG_EXTERN const CFStringRef kCTSuperscriptAttributeName;
CG_EXTERN const CFStringRef kCTBaselineOffsetAttributeName;
typedef const struct __CTGlyphInfo *CTGlyphInfoRef;
CG_EXTERN const CFStringRef kCTRunDelegateAttributeName;
CG_EXTERN const CFStringRef kCTRubyAnnotationAttributeName;
CG_EXTERN const CFStringRef kCTVerticalFormsAttributeName;
CG_EXTERN const CFStringRef kCTHorizontalInVerticalFormsAttributeName;
CG_EXTERN const CFStringRef kCTWritingDirectionAttributeName;
CG_EXTERN const CFStringRef kCTLanguageAttributeName;
CG_EXTERN const CFStringRef kCTGlyphInfoAttributeName;
CG_EXTERN const CFStringRef kCTCharacterShapeAttributeName;
CG_EXTERN const CFStringRef kCTBaselineClassAttributeName;
CG_EXTERN const CFStringRef kCTBaselineInfoAttributeName;
CG_EXTERN const CFStringRef kCTBaselineReferenceInfoAttributeName;
typedef CF_OPTIONS(int32_t, CTUnderlineStyleModifiers) {
  kCTUnderlinePatternSolid = 0x0000,
  kCTUnderlinePatternDot = 0x0100,
  kCTUnderlinePatternDash = 0x0200,
  kCTUnderlinePatternDashDot = 0x0300,
  kCTUnderlinePatternDashDotDot = 0x0400,
};
CG_END_AUDITED
#endif
