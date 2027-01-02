#ifndef CGPATTERN_H
#define CGPATTERN_H
#include <CoreGraphics/CGAffineTransform.h>
typedef CF_ENUM(int32_t, CGPatternTiling) {
  kCGPatternTilingNoDistortion, kCGPatternTilingConstantSpacingMinimalDistortion, kCGPatternTilingConstantSpacing
};
typedef void (*CGPatternDrawPatternCallback)(void *_Nullable info, CGContextRef _Nonnull context);
typedef void (*CGPatternReleaseInfoCallback)(void *_Nullable info);
typedef struct CGPatternCallbacks {
  unsigned int version;
  CGPatternDrawPatternCallback _Nullable drawPattern;
  CGPatternReleaseInfoCallback _Nullable releaseInfo;
} CGPatternCallbacks;
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGPatternGetTypeID(void) CF_SWIFT_NAME(getter:CGPattern.typeID());
CG_EXTERN CGPatternRef _Nullable CGPatternCreate(void *_Nullable info, CGRect bounds, CGAffineTransform matrix, CGFloat xStep,
                                       CGFloat yStep, CGPatternTiling tiling, bool isColored,
                                       const CGPatternCallbacks *callbacks)
    CF_SWIFT_NAME(CGPattern.init(info:bounds:matrix:xStep:yStep:tiling:isColored:callbacks:));
CG_EXTERN CGPatternRef _Nullable CGPatternRetain(CGPatternRef _Nullable pattern);
CG_EXTERN void CGPatternRelease(CGPatternRef _Nullable pattern);
CG_END_AUDITED
#endif
