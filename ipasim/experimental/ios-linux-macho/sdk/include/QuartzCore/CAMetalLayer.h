// The layer that Metal draws into.
#ifndef CAMETALLAYER_H
#define CAMETALLAYER_H
#import <Metal/Metal.h>
#import <QuartzCore/CALayer.h>
NS_ASSUME_NONNULL_BEGIN
@class CAMetalLayer;
@protocol CAMetalDrawable <MTLDrawable>
@property(readonly) id<MTLTexture> texture;
@property(readonly) CAMetalLayer *layer;
@end
@interface CAEDRMetadata : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
+ (CAEDRMetadata *)HDR10MetadataWithDisplayInfo:(nullable NSData *)displayData contentInfo:(nullable NSData *)contentData opticalOutputScale:(float)scale
    NS_SWIFT_NAME(hdr10(displayInfo:contentInfo:opticalOutputScale:));
+ (CAEDRMetadata *)HDR10MetadataWithMinLuminance:(float)minNits maxLuminance:(float)maxNits opticalOutputScale:(float)scale
    NS_SWIFT_NAME(hdr10(minLuminance:maxLuminance:opticalOutputScale:));
+ (CAEDRMetadata *)HLGMetadataWithAmbientViewingEnvironment:(NSData *)data NS_SWIFT_NAME(hlg(ambientViewingEnvironment:));
@property(class, strong, readonly) CAEDRMetadata *HLGMetadata NS_SWIFT_NAME(hlg);
@property(class, readonly, getter=isAvailable) BOOL available;
@end
@interface CAMetalLayer : CALayer
@property(strong, nullable) id<MTLDevice> device;
@property(readonly, nullable) id<MTLDevice> preferredDevice;
@property MTLPixelFormat pixelFormat;
@property BOOL framebufferOnly;
@property CGSize drawableSize;
@property NSUInteger maximumDrawableCount;
@property BOOL presentsWithTransaction;
@property(nullable) CGColorSpaceRef colorspace;
@property BOOL allowsNextDrawableTimeout;
@property BOOL wantsExtendedDynamicRangeContent;
@property(strong, nullable) CAEDRMetadata *EDRMetadata NS_SWIFT_NAME(edrMetadata);
@property(copy, nullable) NSDictionary *developerHUDProperties;
- (nullable id<CAMetalDrawable>)nextDrawable;
@end
NS_ASSUME_NONNULL_END
#endif
