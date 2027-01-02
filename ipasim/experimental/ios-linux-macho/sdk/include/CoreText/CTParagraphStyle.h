#ifndef CTPARAGRAPHSTYLE_H
#define CTPARAGRAPHSTYLE_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
typedef const struct __CTParagraphStyle *CTParagraphStyleRef;  // an NSParagraphStyle
typedef CF_ENUM(uint8_t, CTTextAlignment) {
  kCTTextAlignmentLeft CF_SWIFT_NAME(left) = 0,
  kCTTextAlignmentRight CF_SWIFT_NAME(right) = 1,
  kCTTextAlignmentCenter CF_SWIFT_NAME(center) = 2,
  kCTTextAlignmentJustified CF_SWIFT_NAME(justified) = 3,
  kCTTextAlignmentNatural CF_SWIFT_NAME(natural) = 4,
  kCTLeftTextAlignment CF_SWIFT_UNAVAILABLE("Use CTTextAlignment.left") = kCTTextAlignmentLeft,
  kCTRightTextAlignment CF_SWIFT_UNAVAILABLE("Use CTTextAlignment.right") = kCTTextAlignmentRight,
  kCTCenterTextAlignment CF_SWIFT_UNAVAILABLE("Use CTTextAlignment.center") = kCTTextAlignmentCenter,
  kCTJustifiedTextAlignment CF_SWIFT_UNAVAILABLE("Use CTTextAlignment.justified") = kCTTextAlignmentJustified,
  kCTNaturalTextAlignment CF_SWIFT_UNAVAILABLE("Use CTTextAlignment.natural") = kCTTextAlignmentNatural,
};
typedef CF_ENUM(uint8_t, CTLineBreakMode) {
  kCTLineBreakByWordWrapping = 0,
  kCTLineBreakByCharWrapping = 1,
  kCTLineBreakByClipping = 2,
  kCTLineBreakByTruncatingHead = 3,
  kCTLineBreakByTruncatingTail = 4,
  kCTLineBreakByTruncatingMiddle = 5,
};
typedef CF_ENUM(int8_t, CTWritingDirection) {
  kCTWritingDirectionNatural = -1,
  kCTWritingDirectionLeftToRight = 0,
  kCTWritingDirectionRightToLeft = 1,
};
typedef CF_ENUM(uint32_t, CTParagraphStyleSpecifier) {
  kCTParagraphStyleSpecifierAlignment = 0,
  kCTParagraphStyleSpecifierFirstLineHeadIndent = 1,
  kCTParagraphStyleSpecifierHeadIndent = 2,
  kCTParagraphStyleSpecifierTailIndent = 3,
  kCTParagraphStyleSpecifierTabStops = 4,
  kCTParagraphStyleSpecifierDefaultTabInterval = 5,
  kCTParagraphStyleSpecifierLineBreakMode = 6,
  kCTParagraphStyleSpecifierLineHeightMultiple = 7,
  kCTParagraphStyleSpecifierMaximumLineHeight = 8,
  kCTParagraphStyleSpecifierMinimumLineHeight = 9,
  kCTParagraphStyleSpecifierLineSpacing = 10,
  kCTParagraphStyleSpecifierParagraphSpacing = 11,
  kCTParagraphStyleSpecifierParagraphSpacingBefore = 12,
  kCTParagraphStyleSpecifierBaseWritingDirection = 13,
  kCTParagraphStyleSpecifierMaximumLineSpacing = 14,
  kCTParagraphStyleSpecifierMinimumLineSpacing = 15,
  kCTParagraphStyleSpecifierLineSpacingAdjustment = 16,
  kCTParagraphStyleSpecifierLineBoundsOptions = 17,
  kCTParagraphStyleSpecifierCount,
};
typedef struct CTParagraphStyleSetting {
  CTParagraphStyleSpecifier spec;
  size_t valueSize;
  const void *_Nonnull value;
} CTParagraphStyleSetting;
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CTParagraphStyleGetTypeID(void);
CG_EXTERN CTParagraphStyleRef CTParagraphStyleCreate(const CTParagraphStyleSetting *_Nullable settings, size_t settingCount);
CG_EXTERN CTParagraphStyleRef CTParagraphStyleCreateCopy(CTParagraphStyleRef paragraphStyle);
CG_EXTERN bool CTParagraphStyleGetValueForSpecifier(CTParagraphStyleRef paragraphStyle, CTParagraphStyleSpecifier spec,
                                                    size_t valueBufferSize, void *valueBuffer);
CG_END_AUDITED
#endif
