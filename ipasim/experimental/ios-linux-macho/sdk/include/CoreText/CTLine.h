#ifndef CTLINE_H
#define CTLINE_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
typedef const struct __CTLine *CTLineRef;
typedef CF_OPTIONS(CFOptionFlags, CTLineBoundsOptions) {
  kCTLineBoundsExcludeTypographicLeading = 1 << 0,
  kCTLineBoundsExcludeTypographicShifts = 1 << 1,
  kCTLineBoundsUseHangingPunctuation = 1 << 2,
  kCTLineBoundsUseGlyphPathBounds = 1 << 3,
  kCTLineBoundsUseOpticalBounds = 1 << 4,
  kCTLineBoundsIncludeLanguageExtents = 1 << 5,
};
typedef CF_ENUM(uint32_t, CTLineTruncationType) {
  kCTLineTruncationStart = 0,
  kCTLineTruncationEnd = 1,
  kCTLineTruncationMiddle = 2,
};
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CTLineGetTypeID(void);
CG_EXTERN CTLineRef CTLineCreateWithAttributedString(CFAttributedStringRef attrString);
CG_EXTERN CTLineRef _Nullable CTLineCreateTruncatedLine(CTLineRef line, double width, CTLineTruncationType truncationType,
                                             CTLineRef _Nullable truncationToken);
CG_EXTERN CTLineRef _Nullable CTLineCreateJustifiedLine(CTLineRef line, CGFloat justificationFactor, double justificationWidth);
CG_EXTERN CFIndex CTLineGetGlyphCount(CTLineRef line);
CG_EXTERN CFArrayRef CTLineGetGlyphRuns(CTLineRef line);
CG_EXTERN CFRange CTLineGetStringRange(CTLineRef line);
CG_EXTERN double CTLineGetPenOffsetForFlush(CTLineRef line, CGFloat flushFactor, double flushWidth);
CG_EXTERN void CTLineDraw(CTLineRef line, CGContextRef context);
CG_EXTERN double CTLineGetTypographicBounds(CTLineRef line, CGFloat *_Nullable ascent, CGFloat *_Nullable descent, CGFloat *_Nullable leading);
CG_EXTERN CGRect CTLineGetBoundsWithOptions(CTLineRef line, CTLineBoundsOptions options);
CG_EXTERN double CTLineGetTrailingWhitespaceWidth(CTLineRef line);
CG_EXTERN CGRect CTLineGetImageBounds(CTLineRef line, CGContextRef _Nullable context);
CG_EXTERN CFIndex CTLineGetStringIndexForPosition(CTLineRef line, CGPoint position);
CG_EXTERN CGFloat CTLineGetOffsetForStringIndex(CTLineRef line, CFIndex charIndex, CGFloat *_Nullable secondaryOffset);
CG_EXTERN void CTLineEnumerateCaretOffsets(CTLineRef line, void (^block)(double offset, CFIndex charIndex,
                                                                         bool leadingEdge, bool *stop));
CG_END_AUDITED
#endif
