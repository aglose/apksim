#ifndef CAEMITTERLAYER_H
#define CAEMITTERLAYER_H
#import <QuartzCore/CALayer.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *CAEmitterLayerEmitterShape NS_TYPED_ENUM;
typedef NSString *CAEmitterLayerEmitterMode NS_TYPED_ENUM;
typedef NSString *CAEmitterLayerRenderMode NS_TYPED_ENUM;
@interface CAEmitterCell : NSObject <NSSecureCoding, CAMediaTiming>
+ (instancetype)emitterCell;
@property(copy, nullable) NSString *name;
@property(getter=isEnabled) BOOL enabled;
@property float birthRate;
@property float lifetime;
@property float lifetimeRange;
@property CGFloat emissionLatitude;
@property CGFloat emissionLongitude;
@property CGFloat emissionRange;
@property CGFloat velocity;
@property CGFloat velocityRange;
@property CGFloat xAcceleration;
@property CGFloat yAcceleration;
@property CGFloat zAcceleration;
@property CGFloat scale;
@property CGFloat scaleRange;
@property CGFloat scaleSpeed;
@property CGFloat spin;
@property CGFloat spinRange;
@property(nullable)CGColorRef color;
@property float redRange;
@property float greenRange;
@property float blueRange;
@property float alphaRange;
@property float redSpeed;
@property float greenSpeed;
@property float blueSpeed;
@property float alphaSpeed;
@property(strong, nullable) id contents;
@property CGRect contentsRect;
@property CGFloat contentsScale;
@property(copy, nullable) NSArray<CAEmitterCell *> *emitterCells;
@end
@interface CAEmitterLayer : CALayer
@property(copy, nullable) NSArray<CAEmitterCell *> *emitterCells;
@property float birthRate;
@property float lifetime;
@property CGPoint emitterPosition;
@property CGFloat emitterZPosition;
@property CGSize emitterSize;
@property CGFloat emitterDepth;
@property(copy) CAEmitterLayerEmitterShape emitterShape;
@property(copy) CAEmitterLayerEmitterMode emitterMode;
@property(copy) CAEmitterLayerRenderMode renderMode;
@property BOOL preservesDepth;
@property float velocity;
@property float scale;
@property float spin;
@property unsigned int seed;
@end
CA_EXTERN CAEmitterLayerEmitterShape const kCAEmitterLayerPoint, kCAEmitterLayerLine, kCAEmitterLayerRectangle,
    kCAEmitterLayerCuboid, kCAEmitterLayerCircle, kCAEmitterLayerSphere;
CA_EXTERN CAEmitterLayerEmitterMode const kCAEmitterLayerPoints, kCAEmitterLayerOutline, kCAEmitterLayerSurface,
    kCAEmitterLayerVolume;
CA_EXTERN CAEmitterLayerRenderMode const kCAEmitterLayerUnordered, kCAEmitterLayerOldestFirst,
    kCAEmitterLayerOldestLast, kCAEmitterLayerBackToFront, kCAEmitterLayerAdditive;
NS_ASSUME_NONNULL_END
#endif
