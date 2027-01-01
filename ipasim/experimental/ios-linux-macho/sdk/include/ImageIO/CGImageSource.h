#ifndef CGIMAGESOURCE_H
#define CGIMAGESOURCE_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
CG_BEGIN_AUDITED
typedef struct CGImageSource *CGImageSourceRef;
typedef CF_ENUM(int32_t, CGImageSourceStatus) {
  kCGImageStatusUnexpectedEOF = -5,
  kCGImageStatusInvalidData = -4,
  kCGImageStatusUnknownType = -3,
  kCGImageStatusReadingHeader = -2,
  kCGImageStatusIncomplete = -1,
  kCGImageStatusComplete = 0,
};
CG_EXTERN const CFStringRef kCGImageSourceTypeIdentifierHint;
CG_EXTERN const CFStringRef kCGImageSourceShouldCache;
CG_EXTERN const CFStringRef kCGImageSourceShouldCacheImmediately;
CG_EXTERN const CFStringRef kCGImageSourceDecodeRequest, kCGImageSourceDecodeToSDR, kCGImageSourceDecodeToHDR;
CG_EXTERN const CFStringRef kCGImageSourceShouldAllowFloat;
CG_EXTERN const CFStringRef kCGImageSourceCreateThumbnailFromImageIfAbsent;
CG_EXTERN const CFStringRef kCGImageSourceCreateThumbnailFromImageAlways;
CG_EXTERN const CFStringRef kCGImageSourceThumbnailMaxPixelSize;
CG_EXTERN const CFStringRef kCGImageSourceCreateThumbnailWithTransform;
CG_EXTERN const CFStringRef kCGImageSourceSubsampleFactor;
CG_EXTERN CFTypeID CGImageSourceGetTypeID(void);
CG_EXTERN CFArrayRef CGImageSourceCopyTypeIdentifiers(void);
CG_EXTERN CGImageSourceRef _Nullable CGImageSourceCreateWithDataProvider(CGDataProviderRef provider, CFDictionaryRef _Nullable options);
CG_EXTERN CGImageSourceRef _Nullable CGImageSourceCreateWithData(CFDataRef data, CFDictionaryRef _Nullable options);
CG_EXTERN CGImageSourceRef _Nullable CGImageSourceCreateWithURL(CFURLRef url, CFDictionaryRef _Nullable options);
CG_EXTERN CGImageSourceRef CGImageSourceCreateIncremental(CFDictionaryRef _Nullable options);
CG_EXTERN void CGImageSourceUpdateData(CGImageSourceRef isrc, CFDataRef data, bool final);
CG_EXTERN CFStringRef _Nullable CGImageSourceGetType(CGImageSourceRef isrc);
CG_EXTERN size_t CGImageSourceGetCount(CGImageSourceRef isrc);
CG_EXTERN size_t CGImageSourceGetPrimaryImageIndex(CGImageSourceRef isrc);
CG_EXTERN CGImageSourceStatus CGImageSourceGetStatus(CGImageSourceRef isrc);
CG_EXTERN CGImageSourceStatus CGImageSourceGetStatusAtIndex(CGImageSourceRef isrc, size_t index);
CG_EXTERN CFDictionaryRef _Nullable CGImageSourceCopyProperties(CGImageSourceRef isrc, CFDictionaryRef _Nullable options);
CG_EXTERN CFDictionaryRef _Nullable CGImageSourceCopyPropertiesAtIndex(CGImageSourceRef isrc, size_t index,
                                                             CFDictionaryRef _Nullable options);
CG_EXTERN CGImageRef _Nullable CGImageSourceCreateImageAtIndex(CGImageSourceRef isrc, size_t index, CFDictionaryRef _Nullable options);
CG_EXTERN CGImageRef _Nullable CGImageSourceCreateThumbnailAtIndex(CGImageSourceRef isrc, size_t index, CFDictionaryRef _Nullable options);
CG_EXTERN void CGImageSourceRemoveCacheAtIndex(CGImageSourceRef isrc, size_t index);
CG_END_AUDITED
#endif
