#ifndef CALAYER_H
#define CALAYER_H
#import <Foundation/Foundation.h>
#include <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/CAMediaTiming.h>
#import <QuartzCore/CATransform3D.h>
NS_ASSUME_NONNULL_BEGIN
@class CALayer, CAAnimation;
@protocol CAAction, CALayerDelegate, CALayoutManager;
typedef NSString *CALayerContentsGravity NS_TYPED_ENUM;
typedef NSString *CALayerContentsFormat NS_TYPED_ENUM;
typedef NSString *CALayerContentsFilter NS_TYPED_ENUM;
typedef NSString *CALayerCornerCurve NS_TYPED_ENUM;
typedef NS_OPTIONS(unsigned int, CAEdgeAntialiasingMask) {
  kCALayerLeftEdge = 1U << 0, kCALayerRightEdge = 1U << 1, kCALayerBottomEdge = 1U << 2, kCALayerTopEdge = 1U << 3,
};
typedef NS_OPTIONS(NSUInteger, CACornerMask) {
  kCALayerMinXMinYCorner = 1U << 0, kCALayerMaxXMinYCorner = 1U << 1,
  kCALayerMinXMaxYCorner = 1U << 2, kCALayerMaxXMaxYCorner = 1U << 3,
};

@interface CALayer : NSObject <NSSecureCoding, CAMediaTiming>
+ (instancetype)layer;
- (instancetype)init;
- (instancetype)initWithLayer:(id)layer;
- (nullable instancetype)presentationLayer;
- (instancetype)modelLayer;
+ (nullable id)defaultValueForKey:(NSString *)key;
+ (BOOL)needsDisplayForKey:(NSString *)key;
- (BOOL)shouldArchiveValueForKey:(NSString *)key;

@property CGRect bounds;
@property CGPoint position;
@property CGFloat zPosition;
@property CGPoint anchorPoint;
@property CGFloat anchorPointZ;
@property CATransform3D transform;
- (CGAffineTransform)affineTransform;
- (void)setAffineTransform:(CGAffineTransform)m;
@property CGRect frame;
@property(getter=isHidden) BOOL hidden;
@property(getter=isDoubleSided) BOOL doubleSided;
@property(getter=isGeometryFlipped) BOOL geometryFlipped;
- (BOOL)contentsAreFlipped;

@property(readonly, nullable) CALayer *superlayer;
- (void)removeFromSuperlayer;
@property(copy, nullable) NSArray<__kindof CALayer *> *sublayers;
- (void)addSublayer:(CALayer *)layer;
- (void)insertSublayer:(CALayer *)layer atIndex:(unsigned)idx;
- (void)insertSublayer:(CALayer *)layer below:(nullable CALayer *)sibling;
- (void)insertSublayer:(CALayer *)layer above:(nullable CALayer *)sibling;
- (void)replaceSublayer:(CALayer *)oldLayer with:(CALayer *)newLayer;
@property CATransform3D sublayerTransform;
@property(strong, nullable) __kindof CALayer *mask;
@property BOOL masksToBounds;

- (CGPoint)convertPoint:(CGPoint)p fromLayer:(nullable CALayer *)l;
- (CGPoint)convertPoint:(CGPoint)p toLayer:(nullable CALayer *)l;
- (CGRect)convertRect:(CGRect)r fromLayer:(nullable CALayer *)l;
- (CGRect)convertRect:(CGRect)r toLayer:(nullable CALayer *)l;
- (CFTimeInterval)convertTime:(CFTimeInterval)t fromLayer:(nullable CALayer *)l;
- (CFTimeInterval)convertTime:(CFTimeInterval)t toLayer:(nullable CALayer *)l;
- (nullable __kindof CALayer *)hitTest:(CGPoint)p;
- (BOOL)containsPoint:(CGPoint)p;

@property(strong, nullable) id contents;
@property CGRect contentsRect;
@property(copy) CALayerContentsGravity contentsGravity;
@property CGFloat contentsScale;
@property CGRect contentsCenter;
@property(copy) CALayerContentsFormat contentsFormat;
@property(copy) CALayerContentsFilter minificationFilter;
@property(copy) CALayerContentsFilter magnificationFilter;
@property float minificationFilterBias;
@property(getter=isOpaque) BOOL opaque;
- (void)display;
- (void)setNeedsDisplay;
- (void)setNeedsDisplayInRect:(CGRect)r;
- (BOOL)needsDisplay;
- (void)displayIfNeeded;
@property BOOL needsDisplayOnBoundsChange;
@property BOOL drawsAsynchronously;
- (void)drawInContext:(CGContextRef)ctx;
- (void)renderInContext:(CGContextRef)ctx;
@property CAEdgeAntialiasingMask edgeAntialiasingMask;
@property BOOL allowsEdgeAntialiasing;

@property(nullable)CGColorRef backgroundColor;
@property CGFloat cornerRadius;
@property CACornerMask maskedCorners;
@property(copy) CALayerCornerCurve cornerCurve;
+ (CGFloat)cornerCurveExpansionFactor:(CALayerCornerCurve)curve;
@property CGFloat borderWidth;
@property(nullable)CGColorRef borderColor;
@property float opacity;
@property BOOL allowsGroupOpacity;
@property(strong, nullable) id compositingFilter;
@property(copy, nullable) NSArray *filters;
@property(copy, nullable) NSArray *backgroundFilters;
@property BOOL shouldRasterize;
@property CGFloat rasterizationScale;
@property(nullable)CGColorRef shadowColor;
@property float shadowOpacity;
@property CGSize shadowOffset;
@property CGFloat shadowRadius;
@property(nullable)CGPathRef shadowPath;

- (CGSize)preferredFrameSize;
- (void)setNeedsLayout;
- (BOOL)needsLayout;
- (void)layoutIfNeeded;
- (void)layoutSublayers;

+ (nullable id<CAAction>)defaultActionForKey:(NSString *)event;
- (nullable id<CAAction>)actionForKey:(NSString *)event;
@property(copy, nullable) NSDictionary<NSString *, id<CAAction>> *actions;

@property(copy, nullable) NSString *name;
@property(weak, nullable) id<CALayerDelegate> delegate;
@property(copy, nullable) NSDictionary *style;

- (void)scrollPoint:(CGPoint)p;
- (void)scrollRectToVisible:(CGRect)r;
@property(readonly) CGRect visibleRect;
@end
@interface CALayer (Animations)
- (void)addAnimation:(CAAnimation *)anim forKey:(nullable NSString *)key;
- (void)removeAllAnimations;
- (void)removeAnimationForKey:(NSString *)key;
- (NSArray<NSString *> *_Nullable)animationKeys;
- (nullable __kindof CAAnimation *)animationForKey:(NSString *)key;
@end

@protocol CAAction
- (void)runActionForKey:(NSString *)event object:(id)anObject arguments:(nullable NSDictionary *)dict;
@end
@interface NSNull (CALayerActionAdditions) <CAAction>
@end
@protocol CALayerDelegate <NSObject>
@optional
- (void)displayLayer:(CALayer *)layer;
- (void)drawLayer:(CALayer *)layer inContext:(CGContextRef)ctx;
- (void)layerWillDraw:(CALayer *)layer;
- (void)layoutSublayersOfLayer:(CALayer *)layer;
- (nullable id<CAAction>)actionForLayer:(CALayer *)layer forKey:(NSString *)event;
@end

CA_EXTERN CALayerContentsGravity const kCAGravityCenter NS_SWIFT_NAME(center);
CA_EXTERN CALayerContentsGravity const kCAGravityTop NS_SWIFT_NAME(top);
CA_EXTERN CALayerContentsGravity const kCAGravityBottom NS_SWIFT_NAME(bottom);
CA_EXTERN CALayerContentsGravity const kCAGravityLeft NS_SWIFT_NAME(left);
CA_EXTERN CALayerContentsGravity const kCAGravityRight NS_SWIFT_NAME(right);
CA_EXTERN CALayerContentsGravity const kCAGravityTopLeft NS_SWIFT_NAME(topLeft);
CA_EXTERN CALayerContentsGravity const kCAGravityTopRight NS_SWIFT_NAME(topRight);
CA_EXTERN CALayerContentsGravity const kCAGravityBottomLeft NS_SWIFT_NAME(bottomLeft);
CA_EXTERN CALayerContentsGravity const kCAGravityBottomRight NS_SWIFT_NAME(bottomRight);
CA_EXTERN CALayerContentsGravity const kCAGravityResize NS_SWIFT_NAME(resize);
CA_EXTERN CALayerContentsGravity const kCAGravityResizeAspect NS_SWIFT_NAME(resizeAspect);
CA_EXTERN CALayerContentsGravity const kCAGravityResizeAspectFill NS_SWIFT_NAME(resizeAspectFill);
CA_EXTERN CALayerContentsFormat const kCAContentsFormatRGBA8Uint NS_SWIFT_NAME(RGBA8Uint);
CA_EXTERN CALayerContentsFormat const kCAContentsFormatRGBA16Float NS_SWIFT_NAME(RGBA16Float);
CA_EXTERN CALayerContentsFormat const kCAContentsFormatGray8Uint NS_SWIFT_NAME(gray8Uint);
CA_EXTERN CALayerContentsFilter const kCAFilterNearest NS_SWIFT_NAME(nearest);
CA_EXTERN CALayerContentsFilter const kCAFilterLinear NS_SWIFT_NAME(linear);
CA_EXTERN CALayerContentsFilter const kCAFilterTrilinear NS_SWIFT_NAME(trilinear);
CA_EXTERN CALayerCornerCurve const kCACornerCurveCircular NS_SWIFT_NAME(circular);
CA_EXTERN CALayerCornerCurve const kCACornerCurveContinuous NS_SWIFT_NAME(continuous);
CA_EXTERN NSString *const kCAOnOrderIn, *const kCAOnOrderOut, *const kCATransition;
NS_ASSUME_NONNULL_END
#endif
