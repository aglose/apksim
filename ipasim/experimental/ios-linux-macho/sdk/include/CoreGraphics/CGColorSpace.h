#ifndef CGCOLORSPACE_H
#define CGCOLORSPACE_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CGBase.h>
typedef CF_ENUM(int32_t, CGColorSpaceModel) {
  kCGColorSpaceModelUnknown = -1, kCGColorSpaceModelMonochrome, kCGColorSpaceModelRGB, kCGColorSpaceModelCMYK,
  kCGColorSpaceModelLab, kCGColorSpaceModelDeviceN, kCGColorSpaceModelIndexed, kCGColorSpaceModelPattern
};
typedef CF_ENUM(int32_t, CGColorRenderingIntent) {
  kCGRenderingIntentDefault, kCGRenderingIntentAbsoluteColorimetric, kCGRenderingIntentRelativeColorimetric,
  kCGRenderingIntentPerceptual, kCGRenderingIntentSaturation
};
CG_BEGIN_AUDITED
CG_EXTERN const CFStringRef kCGColorSpaceSRGB;
CG_EXTERN const CFStringRef kCGColorSpaceDisplayP3 CF_SWIFT_NAME(CGColorSpace.displayP3);
CG_EXTERN const CFStringRef kCGColorSpaceGenericGray;
CG_EXTERN const CFStringRef kCGColorSpaceGenericRGB;
CG_EXTERN const CFStringRef kCGColorSpaceGenericCMYK CF_SWIFT_NAME(CGColorSpace.genericCMYK);
CG_EXTERN const CFStringRef kCGColorSpaceGenericRGBLinear CF_SWIFT_NAME(CGColorSpace.genericRGBLinear);
CG_EXTERN const CFStringRef kCGColorSpaceGenericGrayGamma2_2 CF_SWIFT_NAME(CGColorSpace.genericGrayGamma2_2);
CG_EXTERN const CFStringRef kCGColorSpaceExtendedSRGB CF_SWIFT_NAME(CGColorSpace.extendedSRGB);
CG_EXTERN const CFStringRef kCGColorSpaceLinearSRGB CF_SWIFT_NAME(CGColorSpace.linearSRGB);
CG_EXTERN const CFStringRef kCGColorSpaceExtendedLinearSRGB CF_SWIFT_NAME(CGColorSpace.extendedLinearSRGB);
CG_EXTERN const CFStringRef kCGColorSpaceExtendedGray CF_SWIFT_NAME(CGColorSpace.extendedGray);
CG_EXTERN const CFStringRef kCGColorSpaceLinearGray CF_SWIFT_NAME(CGColorSpace.linearGray);
CG_EXTERN const CFStringRef kCGColorSpaceAdobeRGB1998 CF_SWIFT_NAME(CGColorSpace.adobeRGB1998);
CG_EXTERN CFTypeID CGColorSpaceGetTypeID(void) CF_SWIFT_NAME(getter:CGColorSpace.typeID());
CG_EXTERN CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void);
CG_EXTERN CGColorSpaceRef CGColorSpaceCreateDeviceGray(void);
CG_EXTERN CGColorSpaceRef CGColorSpaceCreateDeviceCMYK(void);
CG_EXTERN CGColorSpaceRef _Nullable CGColorSpaceCreateWithName(CFStringRef name);
CG_EXTERN CGColorSpaceRef _Nullable CGColorSpaceCreatePattern(CGColorSpaceRef _Nullable baseSpace)
    CF_SWIFT_NAME(CGColorSpace.init(patternBaseSpace:));
CG_EXTERN CGColorSpaceRef _Nullable CGColorSpaceCreateIndexed(CGColorSpaceRef baseSpace, size_t lastIndex, const unsigned char *colorTable)
    CF_SWIFT_NAME(CGColorSpace.init(indexedBaseSpace:last:colorTable:));
CG_EXTERN CGColorSpaceRef _Nullable CGColorSpaceRetain(CGColorSpaceRef _Nullable space);
CG_EXTERN void CGColorSpaceRelease(CGColorSpaceRef _Nullable space);
CG_EXTERN CFStringRef _Nullable CGColorSpaceGetName(CGColorSpaceRef space);
CG_EXTERN CFStringRef _Nullable CGColorSpaceCopyName(CGColorSpaceRef space);
CG_EXTERN size_t CGColorSpaceGetNumberOfComponents(CGColorSpaceRef space) CF_SWIFT_NAME(getter:CGColorSpace.numberOfComponents(self:));
CG_EXTERN CGColorSpaceModel CGColorSpaceGetModel(CGColorSpaceRef space) CF_SWIFT_NAME(getter:CGColorSpace.model(self:));
CG_EXTERN CGColorSpaceRef _Nullable CGColorSpaceGetBaseColorSpace(CGColorSpaceRef space)
    CF_SWIFT_NAME(getter:CGColorSpace.baseColorSpace(self:));
CG_EXTERN size_t CGColorSpaceGetColorTableCount(CGColorSpaceRef space);
CG_EXTERN void CGColorSpaceGetColorTable(CGColorSpaceRef space, uint8_t *_Nullable table);
CG_EXTERN bool CGColorSpaceIsWideGamutRGB(CGColorSpaceRef space);
CG_EXTERN bool CGColorSpaceSupportsOutput(CGColorSpaceRef space);
CG_EXTERN bool CGColorSpaceUsesITUR_2100TF(CGColorSpaceRef space);  // PQ or HLG: none of the spaces above
CG_EXTERN bool CGColorSpaceUsesExtendedRange(CGColorSpaceRef space);
CG_EXTERN bool CGColorSpaceIsHDR(CGColorSpaceRef space) CF_SWIFT_NAME(CGColorSpace.isHDR(self:));
CG_END_AUDITED
#endif
