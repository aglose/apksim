#ifndef APX_UIFIELDBEHAVIOR_H
#define APX_UIFIELDBEHAVIOR_H
#import <UIKit/UIDynamicBehavior.h>
#import <UIKit/UIRegion.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIFieldBehavior : UIDynamicBehavior
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)dragField;
+ (instancetype)vortexField;
+ (instancetype)radialGravityFieldWithPosition:(CGPoint)position NS_SWIFT_NAME(radialGravityField(position:));
+ (instancetype)linearGravityFieldWithVector:(CGVector)direction NS_SWIFT_NAME(linearGravityField(direction:));
+ (instancetype)velocityFieldWithVector:(CGVector)direction NS_SWIFT_NAME(velocityField(direction:));
+ (instancetype)noiseFieldWithSmoothness:(CGFloat)smoothness
                          animationSpeed:(CGFloat)speed NS_SWIFT_NAME(noiseField(smoothness:animationSpeed:));
+ (instancetype)turbulenceFieldWithSmoothness:(CGFloat)smoothness
                               animationSpeed:(CGFloat)speed
    NS_SWIFT_NAME(turbulenceField(smoothness:animationSpeed:));
+ (instancetype)springField;
+ (instancetype)electricField;
+ (instancetype)magneticField;
+ (instancetype)fieldWithEvaluationBlock:(CGVector (^)(UIFieldBehavior *field, CGPoint position, CGVector velocity,
                                                       CGFloat mass, CGFloat charge, NSTimeInterval deltaTime))block
    NS_SWIFT_NAME(field(evaluationBlock:));
- (void)addItem:(id<UIDynamicItem>)item;
- (void)removeItem:(id<UIDynamicItem>)item;
@property(nonatomic, readonly, copy) NSArray<id<UIDynamicItem>> *items;
@property(nonatomic, assign) CGPoint position;
@property(nonatomic, strong) UIRegion *region;
@property(nonatomic, assign) CGFloat strength;
@property(nonatomic, assign) CGFloat falloff;
@property(nonatomic, assign) CGFloat minimumRadius;
@property(nonatomic, assign) CGVector direction;
@property(nonatomic, assign) CGFloat smoothness;
@property(nonatomic, assign) CGFloat animationSpeed;
@end
NS_ASSUME_NONNULL_END
#endif
