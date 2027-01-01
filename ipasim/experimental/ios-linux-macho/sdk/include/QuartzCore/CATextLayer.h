#ifndef CATEXTLAYER_H
#define CATEXTLAYER_H
#import <QuartzCore/CALayer.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *CATextLayerTruncationMode NS_TYPED_ENUM;
typedef NSString *CATextLayerAlignmentMode NS_TYPED_ENUM;
@interface CATextLayer : CALayer
@property(copy, nullable) id string;
@property(nullable)CFTypeRef font;
@property CGFloat fontSize;
@property(nullable)CGColorRef foregroundColor;
@property(getter=isWrapped) BOOL wrapped;
@property(copy) CATextLayerTruncationMode truncationMode;
@property(copy) CATextLayerAlignmentMode alignmentMode;
@property BOOL allowsFontSubpixelQuantization;
@end
CA_EXTERN CATextLayerTruncationMode const kCATruncationNone NS_SWIFT_NAME(none);
CA_EXTERN CATextLayerTruncationMode const kCATruncationStart NS_SWIFT_NAME(start);
CA_EXTERN CATextLayerTruncationMode const kCATruncationEnd NS_SWIFT_NAME(end);
CA_EXTERN CATextLayerTruncationMode const kCATruncationMiddle NS_SWIFT_NAME(middle);
CA_EXTERN CATextLayerAlignmentMode const kCAAlignmentNatural NS_SWIFT_NAME(natural);
CA_EXTERN CATextLayerAlignmentMode const kCAAlignmentLeft NS_SWIFT_NAME(left);
CA_EXTERN CATextLayerAlignmentMode const kCAAlignmentRight NS_SWIFT_NAME(right);
CA_EXTERN CATextLayerAlignmentMode const kCAAlignmentCenter NS_SWIFT_NAME(center);
CA_EXTERN CATextLayerAlignmentMode const kCAAlignmentJustified NS_SWIFT_NAME(justified);
NS_ASSUME_NONNULL_END
#endif
