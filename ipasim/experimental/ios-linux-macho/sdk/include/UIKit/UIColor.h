#ifndef UICOLOR_H
#define UICOLOR_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
#import <CoreImage/CIColor.h>
NS_ASSUME_NONNULL_BEGIN
@class UIImage, UITraitCollection;

@interface UIColor : NSObject <NSSecureCoding, NSCopying>
+ (UIColor *)colorWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
+ (UIColor *)colorWithHue:(CGFloat)hue saturation:(CGFloat)saturation brightness:(CGFloat)brightness alpha:(CGFloat)alpha;
+ (UIColor *)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (UIColor *)colorWithDisplayP3Red:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
+ (UIColor *)colorWithCGColor:(CGColorRef)cgColor;
+ (UIColor *)colorWithCIColor:(CIColor *)ciColor;
+ (UIColor *)colorWithPatternImage:(UIImage *)image;
+ (UIColor *)colorWithDynamicProvider:(UIColor * (^)(UITraitCollection *traitCollection))dynamicProvider;
+ (nullable UIColor *)colorNamed:(NSString *)name;
+ (nullable UIColor *)colorNamed:(NSString *)name
                inBundle:(nullable NSBundle *)bundle
    compatibleWithTraitCollection:(nullable UITraitCollection *)traitCollection;
- (UIColor *)initWithWhite:(CGFloat)white alpha:(CGFloat)alpha;
- (UIColor *)initWithHue:(CGFloat)hue saturation:(CGFloat)saturation brightness:(CGFloat)brightness alpha:(CGFloat)alpha;
- (UIColor *)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
- (UIColor *)initWithDisplayP3Red:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
- (UIColor *)initWithCGColor:(CGColorRef)cgColor;
- (UIColor *)initWithCIColor:(CIColor *)ciColor;
- (UIColor *)initWithPatternImage:(UIImage *)image;
- (UIColor *)initWithDynamicProvider:(UIColor * (^)(UITraitCollection *traitCollection))dynamicProvider;

@property(class, nonatomic, readonly) UIColor *blackColor;
@property(class, nonatomic, readonly) UIColor *darkGrayColor;
@property(class, nonatomic, readonly) UIColor *lightGrayColor;
@property(class, nonatomic, readonly) UIColor *whiteColor;
@property(class, nonatomic, readonly) UIColor *grayColor;
@property(class, nonatomic, readonly) UIColor *redColor;
@property(class, nonatomic, readonly) UIColor *greenColor;
@property(class, nonatomic, readonly) UIColor *blueColor;
@property(class, nonatomic, readonly) UIColor *cyanColor;
@property(class, nonatomic, readonly) UIColor *yellowColor;
@property(class, nonatomic, readonly) UIColor *magentaColor;
@property(class, nonatomic, readonly) UIColor *orangeColor;
@property(class, nonatomic, readonly) UIColor *purpleColor;
@property(class, nonatomic, readonly) UIColor *brownColor;
@property(class, nonatomic, readonly) UIColor *clearColor;

- (void)set;
- (void)setFill;
- (void)setStroke;
- (BOOL)getWhite:(nullable CGFloat *)white alpha:(nullable CGFloat *)alpha;
- (BOOL)getHue:(nullable CGFloat *)hue saturation:(nullable CGFloat *)saturation brightness:(nullable CGFloat *)brightness alpha:(nullable CGFloat *)alpha;
- (BOOL)getRed:(nullable CGFloat *)red green:(nullable CGFloat *)green blue:(nullable CGFloat *)blue alpha:(nullable CGFloat *)alpha;
- (UIColor *)colorWithAlphaComponent:(CGFloat)alpha;
- (UIColor *)resolvedColorWithTraitCollection:(UITraitCollection *)traitCollection;
@property(nonatomic, readonly) CGColorRef CGColor;
@property(nonatomic, readonly) CIColor *CIColor;  // raises for a color that was not made from one
- (CGColorRef)CGColor NS_RETURNS_INNER_POINTER CF_RETURNS_NOT_RETAINED;  // ARC keeps the owner alive while it is used
@end

@interface UIColor (UIColorSystemColors)
@property(class, nonatomic, readonly) UIColor *systemRedColor;
@property(class, nonatomic, readonly) UIColor *systemGreenColor;
@property(class, nonatomic, readonly) UIColor *systemBlueColor;
@property(class, nonatomic, readonly) UIColor *systemOrangeColor;
@property(class, nonatomic, readonly) UIColor *systemYellowColor;
@property(class, nonatomic, readonly) UIColor *systemPinkColor;
@property(class, nonatomic, readonly) UIColor *systemPurpleColor;
@property(class, nonatomic, readonly) UIColor *systemTealColor;
@property(class, nonatomic, readonly) UIColor *systemIndigoColor;
@property(class, nonatomic, readonly) UIColor *systemBrownColor;
@property(class, nonatomic, readonly) UIColor *systemMintColor;
@property(class, nonatomic, readonly) UIColor *systemCyanColor;
@property(class, nonatomic, readonly) UIColor *systemGrayColor;
@property(class, nonatomic, readonly) UIColor *systemGray2Color;
@property(class, nonatomic, readonly) UIColor *systemGray3Color;
@property(class, nonatomic, readonly) UIColor *systemGray4Color;
@property(class, nonatomic, readonly) UIColor *systemGray5Color;
@property(class, nonatomic, readonly) UIColor *systemGray6Color;
@property(class, nonatomic, readonly) UIColor *tintColor NS_SWIFT_NAME(tintColor);
@property(class, nonatomic, readonly) UIColor *labelColor;
@property(class, nonatomic, readonly) UIColor *secondaryLabelColor;
@property(class, nonatomic, readonly) UIColor *tertiaryLabelColor;
@property(class, nonatomic, readonly) UIColor *quaternaryLabelColor;
@property(class, nonatomic, readonly) UIColor *linkColor;
@property(class, nonatomic, readonly) UIColor *placeholderTextColor;
@property(class, nonatomic, readonly) UIColor *separatorColor;
@property(class, nonatomic, readonly) UIColor *opaqueSeparatorColor;
@property(class, nonatomic, readonly) UIColor *systemBackgroundColor;
@property(class, nonatomic, readonly) UIColor *secondarySystemBackgroundColor;
@property(class, nonatomic, readonly) UIColor *tertiarySystemBackgroundColor;
@property(class, nonatomic, readonly) UIColor *systemGroupedBackgroundColor;
@property(class, nonatomic, readonly) UIColor *secondarySystemGroupedBackgroundColor;
@property(class, nonatomic, readonly) UIColor *tertiarySystemGroupedBackgroundColor;
@property(class, nonatomic, readonly) UIColor *systemFillColor;
@property(class, nonatomic, readonly) UIColor *secondarySystemFillColor;
@property(class, nonatomic, readonly) UIColor *tertiarySystemFillColor;
@property(class, nonatomic, readonly) UIColor *quaternarySystemFillColor;
@property(class, nonatomic, readonly) UIColor *lightTextColor;
@property(class, nonatomic, readonly) UIColor *darkTextColor;
@property(class, nonatomic, readonly) UIColor *groupTableViewBackgroundColor;
@property(class, nonatomic, readonly) UIColor *viewFlipsideBackgroundColor;
@property(class, nonatomic, readonly) UIColor *scrollViewTexturedBackgroundColor;
@property(class, nonatomic, readonly) UIColor *underPageBackgroundColor;
@end
@interface CIColor (UIKitAdditions)
- (instancetype)initWithColor:(UIColor *)color;
@end
@interface UIColor (NSItemProvider) <NSItemProviderReading, NSItemProviderWriting>
@end
NS_ASSUME_NONNULL_END
#endif
