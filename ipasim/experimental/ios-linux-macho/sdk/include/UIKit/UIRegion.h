#ifndef APX_UIREGION_H
#define APX_UIREGION_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIRegion : NSObject <NSCopying, NSSecureCoding>
@property(class, nonatomic, readonly) UIRegion *infiniteRegion NS_SWIFT_NAME(infinite);
- (instancetype)initWithRadius:(CGFloat)radius;
- (instancetype)initWithSize:(CGSize)size;
- (instancetype)inverseRegion;
- (instancetype)regionByUnionWithRegion:(UIRegion *)region;
- (instancetype)regionByDifferenceFromRegion:(UIRegion *)region;
- (instancetype)regionByIntersectionWithRegion:(UIRegion *)region;
- (BOOL)containsPoint:(CGPoint)point;
@end
NS_ASSUME_NONNULL_END
#endif
