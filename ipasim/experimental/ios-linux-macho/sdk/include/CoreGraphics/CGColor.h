#ifndef CGCOLOR_H
#define CGCOLOR_H
#include <CoreGraphics/CGColorSpace.h>
#include <CoreGraphics/CGPattern.h>
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGColorGetTypeID(void) CF_SWIFT_NAME(getter:CGColor.typeID());
CG_EXTERN CGColorRef _Nullable CGColorCreate(CGColorSpaceRef space, const CGFloat *components);
CG_EXTERN CGColorRef CGColorCreateGenericGray(CGFloat gray, CGFloat alpha);
CG_EXTERN CGColorRef CGColorCreateGenericRGB(CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha);
CG_EXTERN CGColorRef CGColorCreateGenericCMYK(CGFloat cyan, CGFloat magenta, CGFloat yellow, CGFloat black,
                                              CGFloat alpha) CF_SWIFT_NAME(CGColor.init(genericCMYKCyan:magenta:yellow:black:alpha:));
CG_EXTERN CGColorRef CGColorCreateGenericGrayGamma2_2(CGFloat gray, CGFloat alpha)
    CF_SWIFT_NAME(CGColor.init(genericGrayGamma2_2Gray:alpha:));
CG_EXTERN CGColorRef CGColorCreateSRGB(CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha)
    CF_SWIFT_NAME(CGColor.init(srgbRed:green:blue:alpha:));
CG_EXTERN CGColorRef _Nullable CGColorCreateWithPattern(CGColorSpaceRef space, CGPatternRef pattern, const CGFloat *components);
CG_EXTERN CGColorRef _Nullable CGColorCreateCopy(CGColorRef _Nullable color);
CG_EXTERN CGColorRef _Nullable CGColorCreateCopyWithAlpha(CGColorRef _Nullable color, CGFloat alpha);
CG_EXTERN CGColorRef _Nullable CGColorCreateCopyByMatchingToColorSpace(CGColorSpaceRef space, CGColorRenderingIntent intent,
                                                             CGColorRef _Nullable color, CFDictionaryRef _Nullable options);
CG_EXTERN CGColorRef _Nullable CGColorRetain(CGColorRef _Nullable color);
CG_EXTERN void CGColorRelease(CGColorRef _Nullable color);
CG_EXTERN bool CGColorEqualToColor(CGColorRef _Nullable color1, CGColorRef _Nullable color2);
CG_EXTERN size_t CGColorGetNumberOfComponents(CGColorRef color) CF_SWIFT_NAME(getter:CGColor.numberOfComponents(self:));
CG_EXTERN const CGFloat *_Nullable CGColorGetComponents(CGColorRef color);
CG_EXTERN CGFloat CGColorGetAlpha(CGColorRef color) CF_SWIFT_NAME(getter:CGColor.alpha(self:));
CG_EXTERN CGColorSpaceRef _Nullable CGColorGetColorSpace(CGColorRef color) CF_SWIFT_NAME(getter:CGColor.colorSpace(self:));
CG_EXTERN CGPatternRef _Nullable CGColorGetPattern(CGColorRef color) CF_SWIFT_NAME(getter:CGColor.pattern(self:));
CG_END_AUDITED
#endif
