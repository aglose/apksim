#ifndef APX_UITIMINGCURVEPROVIDER_H
#define APX_UITIMINGCURVEPROVIDER_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UICubicTimingParameters, UISpringTimingParameters;
typedef NS_ENUM(NSInteger, UITimingCurveType) {
  UITimingCurveTypeBuiltin, UITimingCurveTypeCubic, UITimingCurveTypeSpring, UITimingCurveTypeComposed
};
@protocol UITimingCurveProvider <NSCoding, NSCopying>
@property(nonatomic, readonly) UITimingCurveType timingCurveType;
@property(nonatomic, readonly, nullable) UICubicTimingParameters *cubicTimingParameters;
@property(nonatomic, readonly, nullable) UISpringTimingParameters *springTimingParameters;
@end
@interface UICubicTimingParameters : NSObject <UITimingCurveProvider>
@property(nonatomic, readonly) UIViewAnimationCurve animationCurve;
@property(nonatomic, readonly) CGPoint controlPoint1;
@property(nonatomic, readonly) CGPoint controlPoint2;
- (instancetype)initWithAnimationCurve:(UIViewAnimationCurve)curve;
- (instancetype)initWithControlPoint1:(CGPoint)point1 controlPoint2:(CGPoint)point2;
@end
@interface UISpringTimingParameters : NSObject <UITimingCurveProvider>
@property(nonatomic, readonly) CGVector initialVelocity;
- (instancetype)initWithDampingRatio:(CGFloat)ratio initialVelocity:(CGVector)velocity;
- (instancetype)initWithMass:(CGFloat)mass
                   stiffness:(CGFloat)stiffness
                     damping:(CGFloat)damping
             initialVelocity:(CGVector)velocity;
- (instancetype)initWithDampingRatio:(CGFloat)ratio;
- (instancetype)initWithDuration:(NSTimeInterval)duration bounce:(CGFloat)bounce initialVelocity:(CGVector)velocity;
- (instancetype)initWithDuration:(NSTimeInterval)duration bounce:(CGFloat)bounce;
@end
NS_ASSUME_NONNULL_END
#endif
