#ifndef IOSURFACE_IOSURFACEOBJC_H
#define IOSURFACE_IOSURFACEOBJC_H
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurfaceRef.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *IOSurfacePropertyKey NS_TYPED_ENUM;
extern const IOSurfacePropertyKey IOSurfacePropertyKeyAllocSize, IOSurfacePropertyAllocSizeKey, IOSurfacePropertyKeyWidth, IOSurfacePropertyKeyHeight,
    IOSurfacePropertyKeyBytesPerRow, IOSurfacePropertyKeyBytesPerElement, IOSurfacePropertyKeyElementWidth, IOSurfacePropertyKeyElementHeight,
    IOSurfacePropertyKeyOffset, IOSurfacePropertyKeyPlaneInfo, IOSurfacePropertyKeyPlaneWidth, IOSurfacePropertyKeyPlaneHeight,
    IOSurfacePropertyKeyPlaneBytesPerRow, IOSurfacePropertyKeyPlaneOffset, IOSurfacePropertyKeyPlaneSize, IOSurfacePropertyKeyPlaneBase,
    IOSurfacePropertyKeyPlaneBytesPerElement, IOSurfacePropertyKeyPlaneElementWidth, IOSurfacePropertyKeyPlaneElementHeight, IOSurfacePropertyKeyCacheMode,
    IOSurfacePropertyKeyPixelFormat, IOSurfacePropertyKeyPixelSizeCastingAllowed, IOSurfacePropertyKeyName;
// An IOSurfaceRef is one of these, and the other way round.
@interface IOSurface : NSObject <NSSecureCoding>
- (nullable instancetype)initWithProperties:(NSDictionary<IOSurfacePropertyKey, id> *)properties;
- (kern_return_t)lockWithOptions:(IOSurfaceLockOptions)options seed:(nullable uint32_t *)seed;
- (kern_return_t)unlockWithOptions:(IOSurfaceLockOptions)options seed:(nullable uint32_t *)seed;
@property(readonly) NSInteger allocationSize, width, height, bytesPerRow, bytesPerElement, elementWidth, elementHeight;
@property(readonly) void *baseAddress NS_RETURNS_INNER_POINTER;
@property(readonly) OSType pixelFormat;
@property(readonly) uint32_t seed, surfaceID;
@property(readonly) NSUInteger planeCount;
- (NSInteger)widthOfPlaneAtIndex:(NSUInteger)planeIndex;
- (NSInteger)heightOfPlaneAtIndex:(NSUInteger)planeIndex;
- (NSInteger)bytesPerRowOfPlaneAtIndex:(NSUInteger)planeIndex;
- (NSInteger)bytesPerElementOfPlaneAtIndex:(NSUInteger)planeIndex;
- (NSInteger)elementWidthOfPlaneAtIndex:(NSUInteger)planeIndex;
- (NSInteger)elementHeightOfPlaneAtIndex:(NSUInteger)planeIndex;
- (void *)baseAddressOfPlaneAtIndex:(NSUInteger)planeIndex NS_RETURNS_INNER_POINTER;
- (void)setAttachment:(id)anObject forKey:(NSString *)key;
- (nullable id)attachmentForKey:(NSString *)key;
- (void)removeAttachmentForKey:(NSString *)key;
- (void)setAllAttachments:(NSDictionary<NSString *, id> *)dict;
- (nullable NSDictionary<NSString *, id> *)allAttachments;
- (void)removeAllAttachments;
@property(readonly, getter=isInUse) BOOL inUse;
- (void)incrementUseCount;
- (void)decrementUseCount;
@property(readonly) int32_t localUseCount;
@property(readonly) BOOL allowsPixelSizeCasting;
- (kern_return_t)setPurgeable:(IOSurfacePurgeabilityState)newState oldState:(nullable IOSurfacePurgeabilityState *)oldState;
@end
NS_ASSUME_NONNULL_END
#endif
