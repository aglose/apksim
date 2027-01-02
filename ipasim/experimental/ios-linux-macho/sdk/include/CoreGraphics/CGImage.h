#ifndef CGIMAGE_H
#define CGIMAGE_H
#include <CoreGraphics/CGColorSpace.h>
#include <CoreGraphics/CGDataProvider.h>
#include <CoreGraphics/CGGeometry.h>
typedef CF_ENUM(uint32_t, CGImageAlphaInfo) {
  kCGImageAlphaNone, kCGImageAlphaPremultipliedLast, kCGImageAlphaPremultipliedFirst, kCGImageAlphaLast,
  kCGImageAlphaFirst, kCGImageAlphaNoneSkipLast, kCGImageAlphaNoneSkipFirst, kCGImageAlphaOnly
};
typedef CF_ENUM(uint32_t, CGImageByteOrderInfo) {
  kCGImageByteOrderMask = 0x7000, kCGImageByteOrderDefault = 0, kCGImageByteOrder16Little = 1 << 12,
  kCGImageByteOrder32Little = 2 << 12, kCGImageByteOrder16Big = 3 << 12, kCGImageByteOrder32Big = 4 << 12
};
typedef CF_OPTIONS(uint32_t, CGBitmapInfo) {
  kCGBitmapAlphaInfoMask = 0x1F, kCGBitmapFloatInfoMask = 0xF00, kCGBitmapFloatComponents = 1 << 8,
  kCGBitmapByteOrderMask = 0x7000, kCGBitmapByteOrderDefault = 0, kCGBitmapByteOrder16Little = 1 << 12,
  kCGBitmapByteOrder32Little = 2 << 12, kCGBitmapByteOrder16Big = 3 << 12, kCGBitmapByteOrder32Big = 4 << 12
};
#define kCGBitmapByteOrder16Host kCGBitmapByteOrder16Little
#define kCGBitmapByteOrder32Host kCGBitmapByteOrder32Little
typedef CF_ENUM(int32_t, CGInterpolationQuality) {
  kCGInterpolationDefault = 0, kCGInterpolationNone = 1, kCGInterpolationLow = 2, kCGInterpolationMedium = 4,
  kCGInterpolationHigh = 3
};
typedef CF_ENUM(uint32_t, CGImagePixelFormatInfo) {
  kCGImagePixelFormatMask = 0xF0000, kCGImagePixelFormatPacked = 0, kCGImagePixelFormatRGB555 = 1 << 16, kCGImagePixelFormatRGB565 = 2 << 16,
  kCGImagePixelFormatRGB101010 = 3 << 16, kCGImagePixelFormatRGBCIF10 = 4 << 16,
};
CG_BEGIN_AUDITED
CG_EXTERN CFTypeID CGImageGetTypeID(void) CF_SWIFT_NAME(getter:CGImage.typeID());
CG_EXTERN CGImageRef _Nullable CGImageCreate(size_t width, size_t height, size_t bitsPerComponent, size_t bitsPerPixel,
                                   size_t bytesPerRow, CGColorSpaceRef space, CGBitmapInfo bitmapInfo,
                                   CGDataProviderRef provider, const CGFloat *_Nullable decode, bool shouldInterpolate,
                                   CGColorRenderingIntent intent)
    CF_SWIFT_NAME(CGImage.init(width:height:bitsPerComponent:bitsPerPixel:bytesPerRow:space:bitmapInfo:provider:decode:shouldInterpolate:intent:));
CG_EXTERN CGImageRef _Nullable CGImageMaskCreate(size_t width, size_t height, size_t bitsPerComponent, size_t bitsPerPixel,
                                       size_t bytesPerRow, CGDataProviderRef provider, const CGFloat *_Nullable decode,
                                       bool shouldInterpolate)
    CF_SWIFT_NAME(CGImage.init(maskWidth:height:bitsPerComponent:bitsPerPixel:bytesPerRow:provider:decode:shouldInterpolate:));
CG_EXTERN CGImageRef _Nullable CGImageCreateCopy(CGImageRef _Nullable image);
CG_EXTERN CGImageRef _Nullable CGImageCreateCopyWithColorSpace(CGImageRef _Nullable image, CGColorSpaceRef space);
CG_EXTERN CGImageRef _Nullable CGImageCreateWithJPEGDataProvider(CGDataProviderRef source, const CGFloat *_Nullable decode,
                                                       bool shouldInterpolate, CGColorRenderingIntent intent)
    CF_SWIFT_NAME(CGImage.init(jpegDataProviderSource:decode:shouldInterpolate:intent:));
CG_EXTERN CGImageRef _Nullable CGImageCreateWithPNGDataProvider(CGDataProviderRef source, const CGFloat *_Nullable decode,
                                                      bool shouldInterpolate, CGColorRenderingIntent intent)
    CF_SWIFT_NAME(CGImage.init(pngDataProviderSource:decode:shouldInterpolate:intent:));
CG_EXTERN CGImageRef _Nullable CGImageCreateWithImageInRect(CGImageRef image, CGRect rect);
CG_EXTERN CGImageRef _Nullable CGImageCreateWithMask(CGImageRef image, CGImageRef mask);
CG_EXTERN CGImageRef _Nullable CGImageCreateWithMaskingColors(CGImageRef image, const CGFloat *components);
CG_EXTERN CGImageRef _Nullable CGImageRetain(CGImageRef _Nullable image);
CG_EXTERN void CGImageRelease(CGImageRef _Nullable image);
CG_EXTERN bool CGImageIsMask(CGImageRef image);
CG_EXTERN size_t CGImageGetWidth(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.width(self:));
CG_EXTERN size_t CGImageGetHeight(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.height(self:));
CG_EXTERN size_t CGImageGetBitsPerComponent(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.bitsPerComponent(self:));
CG_EXTERN size_t CGImageGetBitsPerPixel(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.bitsPerPixel(self:));
CG_EXTERN size_t CGImageGetBytesPerRow(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.bytesPerRow(self:));
CG_EXTERN CGColorSpaceRef _Nullable CGImageGetColorSpace(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.colorSpace(self:));
CG_EXTERN CGImageAlphaInfo CGImageGetAlphaInfo(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.alphaInfo(self:));
CG_EXTERN CGBitmapInfo CGImageGetBitmapInfo(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.bitmapInfo(self:));
CG_EXTERN CGImagePixelFormatInfo CGImageGetPixelFormatInfo(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.pixelFormatInfo(self:));
CG_EXTERN CGImageByteOrderInfo CGImageGetByteOrderInfo(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.byteOrderInfo(self:));
CG_EXTERN CGDataProviderRef _Nullable CGImageGetDataProvider(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.dataProvider(self:));
CG_EXTERN const CGFloat *_Nullable CGImageGetDecode(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.decode(self:));
CG_EXTERN bool CGImageGetShouldInterpolate(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.shouldInterpolate(self:));
CG_EXTERN CGColorRenderingIntent CGImageGetRenderingIntent(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.renderingIntent(self:));
CG_EXTERN CFStringRef _Nullable CGImageGetUTType(CGImageRef image) CF_SWIFT_NAME(getter:CGImage.utType(self:));
CG_END_AUDITED
#endif
