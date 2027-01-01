// Pixel buffers as Metal's textures, from Apple's documentation.
#ifndef CVMETALTEXTURE_H
#define CVMETALTEXTURE_H
#include <CoreVideo/CoreVideo.h>
#ifdef __OBJC__
#import <Metal/Metal.h>
CF_ASSUME_NONNULL_BEGIN
typedef CVImageBufferRef CVMetalTextureRef;
typedef struct CF_BRIDGED_TYPE(id) __CVMetalTextureCache *CVMetalTextureCacheRef;
CF_EXPORT const CFStringRef kCVMetalTextureCacheMaximumTextureAgeKey, kCVMetalTextureUsage, kCVMetalTextureStorageMode;
CF_EXPORT CFTypeID CVMetalTextureGetTypeID(void);
CF_EXPORT CFTypeID CVMetalTextureCacheGetTypeID(void);
CF_EXPORT CVReturn CVMetalTextureCacheCreate(CFAllocatorRef _Nullable allocator, CFDictionaryRef _Nullable cacheAttributes, id<MTLDevice> metalDevice, CFDictionaryRef _Nullable textureAttributes,
                                             CF_RETURNS_RETAINED CVMetalTextureCacheRef _Nullable *_Nonnull cacheOut);
CF_EXPORT CVReturn CVMetalTextureCacheCreateTextureFromImage(CFAllocatorRef _Nullable allocator, CVMetalTextureCacheRef textureCache, CVImageBufferRef sourceImage, CFDictionaryRef _Nullable textureAttributes,
                                                             MTLPixelFormat pixelFormat, size_t width, size_t height, size_t planeIndex, CF_RETURNS_RETAINED CVMetalTextureRef _Nullable *_Nonnull textureOut);
CF_EXPORT void CVMetalTextureCacheFlush(CVMetalTextureCacheRef textureCache, CVOptionFlags options);
CF_EXPORT id<MTLTexture> _Nullable CVMetalTextureGetTexture(CVMetalTextureRef image);
CF_EXPORT Boolean CVMetalTextureIsFlipped(CVMetalTextureRef image);
CF_EXPORT void CVMetalTextureGetCleanTexCoords(CVMetalTextureRef image, float lowerLeft[_Nonnull 2], float lowerRight[_Nonnull 2], float upperRight[_Nonnull 2], float upperLeft[_Nonnull 2]);
CF_ASSUME_NONNULL_END
#endif
#endif
