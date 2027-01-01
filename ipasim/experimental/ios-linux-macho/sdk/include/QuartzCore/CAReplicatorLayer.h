#ifndef CAREPLICATORLAYER_H
#define CAREPLICATORLAYER_H
#import <QuartzCore/CALayer.h>
NS_ASSUME_NONNULL_BEGIN
@interface CAReplicatorLayer : CALayer
@property NSInteger instanceCount;
@property BOOL preservesDepth;
@property CFTimeInterval instanceDelay;
@property CATransform3D instanceTransform;
@property(nullable)CGColorRef instanceColor;
@property float instanceRedOffset;
@property float instanceGreenOffset;
@property float instanceBlueOffset;
@property float instanceAlphaOffset;
@end
NS_ASSUME_NONNULL_END
#endif
