#ifndef CAGRADIENTLAYER_H
#define CAGRADIENTLAYER_H
#import <QuartzCore/CALayer.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *CAGradientLayerType NS_TYPED_ENUM;
@interface CAGradientLayer : CALayer
@property(copy, nullable) NSArray *colors;
@property(copy, nullable) NSArray<NSNumber *> *locations;
@property CGPoint startPoint;
@property CGPoint endPoint;
@property(copy) CAGradientLayerType type;
@end
CA_EXTERN CAGradientLayerType const kCAGradientLayerAxial, kCAGradientLayerRadial, kCAGradientLayerConic;
NS_ASSUME_NONNULL_END
#endif
