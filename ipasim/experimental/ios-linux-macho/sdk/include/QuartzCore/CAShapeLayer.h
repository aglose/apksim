#ifndef CASHAPELAYER_H
#define CASHAPELAYER_H
#import <QuartzCore/CALayer.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *CAShapeLayerFillRule NS_TYPED_ENUM;
typedef NSString *CAShapeLayerLineJoin NS_TYPED_ENUM;
typedef NSString *CAShapeLayerLineCap NS_TYPED_ENUM;
@interface CAShapeLayer : CALayer
@property(nullable)CGPathRef path;
@property(nullable)CGColorRef fillColor;
@property(copy) CAShapeLayerFillRule fillRule;
@property(nullable)CGColorRef strokeColor;
@property CGFloat strokeStart;
@property CGFloat strokeEnd;
@property CGFloat lineWidth;
@property CGFloat miterLimit;
@property(copy) CAShapeLayerLineCap lineCap;
@property(copy) CAShapeLayerLineJoin lineJoin;
@property CGFloat lineDashPhase;
@property(copy, nullable) NSArray<NSNumber *> *lineDashPattern;
@end
CA_EXTERN CAShapeLayerFillRule const kCAFillRuleNonZero NS_SWIFT_NAME(nonZero);
CA_EXTERN CAShapeLayerFillRule const kCAFillRuleEvenOdd NS_SWIFT_NAME(evenOdd);
CA_EXTERN CAShapeLayerLineJoin const kCALineJoinMiter NS_SWIFT_NAME(miter);
CA_EXTERN CAShapeLayerLineJoin const kCALineJoinRound NS_SWIFT_NAME(round);
CA_EXTERN CAShapeLayerLineJoin const kCALineJoinBevel NS_SWIFT_NAME(bevel);
CA_EXTERN CAShapeLayerLineCap const kCALineCapButt NS_SWIFT_NAME(butt);
CA_EXTERN CAShapeLayerLineCap const kCALineCapRound NS_SWIFT_NAME(round);
CA_EXTERN CAShapeLayerLineCap const kCALineCapSquare NS_SWIFT_NAME(square);
NS_ASSUME_NONNULL_END
#endif
