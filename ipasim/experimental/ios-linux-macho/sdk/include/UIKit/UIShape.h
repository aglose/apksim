#ifndef APX_UISHAPE_H
#define APX_UISHAPE_H
#import <UIKit/UIBezierPath.h>
#import <UIKit/UIGeometry.h>
NS_ASSUME_NONNULL_BEGIN
@class UIShape, UIShapeResolutionContext;
typedef NS_ENUM(NSInteger, UICornerCurve) { UICornerCurveAutomatic, UICornerCurveCircular, UICornerCurveContinuous };
NS_REFINED_FOR_SWIFT
@interface UIResolvedShape : NSObject <NSCopying>
@property (nonatomic, readonly) UIShape *shape;
@property (nonatomic, readonly) CGRect boundingRect;
@property (nonatomic, readonly) UIBezierPath *path;
- (UIResolvedShape *)shapeByApplyingInsets:(UIEdgeInsets)insets;
- (UIResolvedShape *)shapeByApplyingInset:(CGFloat)inset;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
NS_REFINED_FOR_SWIFT
@protocol UIShapeProvider <NSObject>
- (UIResolvedShape *)resolvedShapeInContext:(UIShapeResolutionContext *)context;
@end
NS_REFINED_FOR_SWIFT
@interface UIShapeResolutionContext : NSObject
@property (nonatomic, readonly) UIResolvedShape *contentShape;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
NS_REFINED_FOR_SWIFT
@interface UIShape : NSObject <NSCopying, UIShapeProvider>
@property (class, nonatomic, readonly) UIShape *rectShape, *capsuleShape, *circleShape;
+ (instancetype)rectShapeWithCornerRadius:(CGFloat)cornerRadius;
+ (instancetype)rectShapeWithCornerRadius:(CGFloat)cornerRadius cornerCurve:(UICornerCurve)cornerCurve;
+ (instancetype)rectShapeWithCornerRadius:(CGFloat)cornerRadius cornerCurve:(UICornerCurve)cornerCurve maskedCorners:(UIRectCorner)maskedCorners NS_SWIFT_NAME(make(cornerRadius:cornerCurve:maskedCorners:));
+ (instancetype)fixedRectShapeWithRect:(CGRect)rect;
+ (instancetype)fixedRectShapeWithRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius;
+ (instancetype)fixedRectShapeWithRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius cornerCurve:(UICornerCurve)cornerCurve maskedCorners:(UIRectCorner)maskedCorners
    NS_SWIFT_NAME(make(fixed:cornerRadius:cornerCurve:maskedCorners:));
+ (instancetype)shapeWithBezierPath:(UIBezierPath *)path;
+ (instancetype)shapeWithProvider:(id<UIShapeProvider>)provider;
- (UIShape *)shapeByApplyingInsets:(UIEdgeInsets)insets;
- (UIShape *)shapeByApplyingInset:(CGFloat)inset;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
NS_ASSUME_NONNULL_END
#endif
