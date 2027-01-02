#ifndef CGGRADIENT_H
#define CGGRADIENT_H
#include <CoreGraphics/CGColor.h>
typedef CF_OPTIONS(uint32_t, CGGradientDrawingOptions) {
  kCGGradientDrawsBeforeStartLocation = 1 << 0, kCGGradientDrawsAfterEndLocation = 1 << 1
};
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGGradientGetTypeID(void) CF_SWIFT_NAME(getter:CGGradient.typeID());
CG_EXTERN CGGradientRef _Nullable CGGradientCreateWithColorComponents(CGColorSpaceRef space, const CGFloat *components,
                                                            const CGFloat *_Nullable locations, size_t count);
CG_EXTERN CGGradientRef _Nullable CGGradientCreateWithColors(CGColorSpaceRef _Nullable space, CFArrayRef colors, const CGFloat *_Nullable locations) CF_SWIFT_NAME(CGGradient.init(colorsSpace:colors:locations:));
CG_EXTERN CGGradientRef _Nullable CGGradientRetain(CGGradientRef _Nullable gradient);
CG_EXTERN void CGGradientRelease(CGGradientRef _Nullable gradient);
CG_END_AUDITED
#endif
