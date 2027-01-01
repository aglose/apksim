// A display link for Metal, and the metadata of pixels that are brighter than white.
#ifndef CAMETALDISPLAYLINK_H
#define CAMETALDISPLAYLINK_H
#import <QuartzCore/CADisplayLink.h>
#import <QuartzCore/CAMetalLayer.h>
NS_ASSUME_NONNULL_BEGIN
@class CAMetalDisplayLink;
NS_SWIFT_NAME(CAMetalDisplayLink.Update)
@interface CAMetalDisplayLinkUpdate : NSObject
@property(nonatomic, readonly) id<CAMetalDrawable> drawable;
@property(nonatomic, readonly) CFTimeInterval targetTimestamp;
@property(nonatomic, readonly) CFTimeInterval targetPresentationTimestamp;
@end
@protocol CAMetalDisplayLinkDelegate
- (void)metalDisplayLink:(CAMetalDisplayLink *)link needsUpdate:(CAMetalDisplayLinkUpdate *)update NS_SWIFT_NAME(metalDisplayLink(_:needsUpdate:));
@end
@interface CAMetalDisplayLink : NSObject
- (instancetype)initWithMetalLayer:(CAMetalLayer *)layer NS_SWIFT_NAME(init(metalLayer:));
- (void)addToRunLoop:(NSRunLoop *)runloop forMode:(NSRunLoopMode)mode NS_SWIFT_NAME(add(to:forMode:));
- (void)removeFromRunLoop:(NSRunLoop *)runloop forMode:(NSRunLoopMode)mode NS_SWIFT_NAME(remove(from:forMode:));
- (void)invalidate;
@property(nonatomic, weak, nullable) id<CAMetalDisplayLinkDelegate> delegate;
@property(nonatomic) float preferredFrameLatency;
@property(nonatomic) CAFrameRateRange preferredFrameRateRange;
@property(nonatomic, getter=isPaused) BOOL paused;
@end
NS_ASSUME_NONNULL_END
#endif
