#ifndef APX_CICOLOR_H
#define APX_CICOLOR_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface CIColor : NSObject <NSSecureCoding, NSCopying>
+ (instancetype)colorWithCGColor:(CGColorRef)color;
+ (instancetype)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue;
+ (instancetype)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (instancetype)colorWithString:(NSString *)representation;
- (instancetype)initWithCGColor:(CGColorRef)color;
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue;
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
@property (readonly) size_t numberOfComponents;
@property (readonly) const CGFloat *components NS_RETURNS_INNER_POINTER;
@property (readonly) CGFloat red, green, blue, alpha;
@property (readonly) CGColorSpaceRef colorSpace;
@property (readonly) NSString *stringRepresentation;
@property (class, strong, readonly) CIColor *blackColor, *whiteColor, *grayColor, *redColor, *greenColor, *blueColor, *cyanColor, *magentaColor,
    *yellowColor, *clearColor;
@end
NS_ASSUME_NONNULL_END
#endif
