#ifndef IOSURFACE_IOSURFACEREF_H
#define IOSURFACE_IOSURFACEREF_H
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>
CF_EXTERN_C_BEGIN
CF_ASSUME_NONNULL_BEGIN
typedef struct CF_BRIDGED_TYPE(id) __IOSurface *IOSurfaceRef;
typedef uint32_t IOSurfaceID;
#define kIOSurfaceSuccess 0
// GUESS: the numbers of these two enumerations. The documentation gives names only.
typedef CF_OPTIONS(uint32_t, IOSurfaceLockOptions) { kIOSurfaceLockReadOnly = 1, kIOSurfaceLockAvoidSync = 2 };
typedef CF_OPTIONS(uint32_t, IOSurfacePurgeabilityState) {
  kIOSurfacePurgeableNonVolatile = 0, kIOSurfacePurgeableVolatile = 1, kIOSurfacePurgeableEmpty = 2, kIOSurfacePurgeableKeepCurrent = 3
};
extern const CFStringRef kIOSurfaceAllocSize, kIOSurfaceWidth, kIOSurfaceHeight, kIOSurfaceBytesPerRow, kIOSurfaceBytesPerElement, kIOSurfaceElementWidth,
    kIOSurfaceElementHeight, kIOSurfaceOffset, kIOSurfacePixelFormat, kIOSurfaceCacheMode, kIOSurfaceName, kIOSurfaceColorSpace, kIOSurfaceICCProfile,
    kIOSurfaceIsGlobal, kIOSurfacePixelSizeCastingAllowed, kIOSurfaceSubsampling, kIOSurfaceContentHeadroom;
extern const CFStringRef kIOSurfacePlaneInfo, kIOSurfacePlaneWidth, kIOSurfacePlaneHeight, kIOSurfacePlaneBytesPerRow, kIOSurfacePlaneOffset, kIOSurfacePlaneSize,
    kIOSurfacePlaneBase, kIOSurfacePlaneBytesPerElement, kIOSurfacePlaneBitsPerElement, kIOSurfacePlaneElementWidth, kIOSurfacePlaneElementHeight,
    kIOSurfacePlaneComponentBitDepths, kIOSurfacePlaneComponentBitOffsets, kIOSurfacePlaneComponentNames, kIOSurfacePlaneComponentTypes, kIOSurfacePlaneComponentRanges;

CFTypeID IOSurfaceGetTypeID(void);
IOSurfaceRef _Nullable IOSurfaceCreate(CFDictionaryRef properties) CF_RETURNS_RETAINED;
IOSurfaceRef _Nullable IOSurfaceLookup(IOSurfaceID csid) CF_RETURNS_RETAINED;
IOSurfaceID IOSurfaceGetID(IOSurfaceRef buffer);
kern_return_t IOSurfaceLock(IOSurfaceRef buffer, IOSurfaceLockOptions options, uint32_t *_Nullable seed);
kern_return_t IOSurfaceUnlock(IOSurfaceRef buffer, IOSurfaceLockOptions options, uint32_t *_Nullable seed);
size_t IOSurfaceGetAllocSize(IOSurfaceRef buffer);
size_t IOSurfaceGetWidth(IOSurfaceRef buffer);
size_t IOSurfaceGetHeight(IOSurfaceRef buffer);
size_t IOSurfaceGetBytesPerElement(IOSurfaceRef buffer);
size_t IOSurfaceGetBytesPerRow(IOSurfaceRef buffer);
void *IOSurfaceGetBaseAddress(IOSurfaceRef buffer);
size_t IOSurfaceGetElementWidth(IOSurfaceRef buffer);
size_t IOSurfaceGetElementHeight(IOSurfaceRef buffer);
OSType IOSurfaceGetPixelFormat(IOSurfaceRef buffer);
uint32_t IOSurfaceGetSeed(IOSurfaceRef buffer);
size_t IOSurfaceGetPlaneCount(IOSurfaceRef buffer);
size_t IOSurfaceGetWidthOfPlane(IOSurfaceRef buffer, size_t planeIndex);
size_t IOSurfaceGetHeightOfPlane(IOSurfaceRef buffer, size_t planeIndex);
size_t IOSurfaceGetBytesPerElementOfPlane(IOSurfaceRef buffer, size_t planeIndex);
size_t IOSurfaceGetBytesPerRowOfPlane(IOSurfaceRef buffer, size_t planeIndex);
void *IOSurfaceGetBaseAddressOfPlane(IOSurfaceRef buffer, size_t planeIndex);
size_t IOSurfaceGetElementWidthOfPlane(IOSurfaceRef buffer, size_t planeIndex);
size_t IOSurfaceGetElementHeightOfPlane(IOSurfaceRef buffer, size_t planeIndex);
void IOSurfaceSetValue(IOSurfaceRef buffer, CFStringRef key, CFTypeRef value);
CFTypeRef _Nullable IOSurfaceCopyValue(IOSurfaceRef buffer, CFStringRef key) CF_RETURNS_RETAINED;
void IOSurfaceRemoveValue(IOSurfaceRef buffer, CFStringRef key);
void IOSurfaceSetValues(IOSurfaceRef buffer, CFDictionaryRef keysAndValues);
CFDictionaryRef _Nullable IOSurfaceCopyAllValues(IOSurfaceRef buffer) CF_RETURNS_RETAINED;
void IOSurfaceRemoveAllValues(IOSurfaceRef buffer);
size_t IOSurfaceGetPropertyMaximum(CFStringRef property);
size_t IOSurfaceGetPropertyAlignment(CFStringRef property);
size_t IOSurfaceAlignProperty(CFStringRef property, size_t value);
void IOSurfaceIncrementUseCount(IOSurfaceRef buffer);
void IOSurfaceDecrementUseCount(IOSurfaceRef buffer);
int32_t IOSurfaceGetUseCount(IOSurfaceRef buffer);
Boolean IOSurfaceIsInUse(IOSurfaceRef buffer);
Boolean IOSurfaceAllowsPixelSizeCasting(IOSurfaceRef buffer);
kern_return_t IOSurfaceSetPurgeable(IOSurfaceRef buffer, uint32_t newState, uint32_t *_Nullable oldState);
CF_ASSUME_NONNULL_END
CF_EXTERN_C_END
#endif
