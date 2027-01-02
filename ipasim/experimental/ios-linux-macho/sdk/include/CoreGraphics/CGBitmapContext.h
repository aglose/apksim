#ifndef CGBITMAPCONTEXT_H
#define CGBITMAPCONTEXT_H
#include <CoreGraphics/CGContext.h>
typedef void (*CGBitmapContextReleaseDataCallback)(void *_Nullable releaseInfo, void *_Nullable data);
CG_BEGIN_AUDITED
CG_EXTERN CGContextRef _Nullable CGBitmapContextCreate(void *_Nullable data, size_t width, size_t height, size_t bitsPerComponent,
                                             size_t bytesPerRow, CGColorSpaceRef space, uint32_t bitmapInfo);
CG_EXTERN CGContextRef _Nullable CGBitmapContextCreateWithData(void *_Nullable data, size_t width, size_t height, size_t bitsPerComponent,
                                                     size_t bytesPerRow, CGColorSpaceRef space, uint32_t bitmapInfo,
                                                     CGBitmapContextReleaseDataCallback _Nullable releaseCallback,
                                                     void *_Nullable releaseInfo);
CG_EXTERN CGImageRef _Nullable CGBitmapContextCreateImage(CGContextRef context);
CG_EXTERN void *_Nullable CGBitmapContextGetData(CGContextRef context);
CG_EXTERN size_t CGBitmapContextGetWidth(CGContextRef context);
CG_EXTERN size_t CGBitmapContextGetHeight(CGContextRef context);
CG_EXTERN size_t CGBitmapContextGetBitsPerComponent(CGContextRef context);
CG_EXTERN size_t CGBitmapContextGetBitsPerPixel(CGContextRef context);
CG_EXTERN size_t CGBitmapContextGetBytesPerRow(CGContextRef context);
CG_EXTERN CGColorSpaceRef _Nullable CGBitmapContextGetColorSpace(CGContextRef context);
CG_EXTERN CGImageAlphaInfo CGBitmapContextGetAlphaInfo(CGContextRef context);
CG_EXTERN CGBitmapInfo CGBitmapContextGetBitmapInfo(CGContextRef context) CF_SWIFT_NAME(getter:CGContext.bitmapInfo(self:));
CG_END_AUDITED
#endif
