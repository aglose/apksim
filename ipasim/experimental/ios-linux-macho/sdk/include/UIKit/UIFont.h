#ifndef UIFONT_H
#define UIFONT_H
#import <UIKit/UIFontDescriptor.h>
NS_ASSUME_NONNULL_BEGIN
UIKIT_EXTERN const UIFontWeight UIFontWeightUltraLight, UIFontWeightThin, UIFontWeightLight, UIFontWeightRegular,
    UIFontWeightMedium, UIFontWeightSemibold, UIFontWeightBold, UIFontWeightHeavy, UIFontWeightBlack;
UIKIT_EXTERN const UIFontWidth UIFontWidthCondensed, UIFontWidthStandard, UIFontWidthExpanded, UIFontWidthCompressed;

@interface UIFont : NSObject <NSCopying, NSSecureCoding>
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style;
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style
        compatibleWithTraitCollection:(nullable UITraitCollection *)traitCollection;
+ (nullable UIFont *)fontWithName:(NSString *)fontName size:(CGFloat)fontSize;
@property(class, nonatomic, readonly) NSArray<NSString *> *familyNames;
+ (NSArray<NSString *> *)fontNamesForFamilyName:(NSString *)familyName;
+ (UIFont *)systemFontOfSize:(CGFloat)fontSize;
+ (UIFont *)boldSystemFontOfSize:(CGFloat)fontSize;
+ (UIFont *)italicSystemFontOfSize:(CGFloat)fontSize;
+ (UIFont *)systemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight;
+ (UIFont *)systemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight width:(UIFontWidth)width;
+ (UIFont *)monospacedDigitSystemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight;
+ (UIFont *)monospacedSystemFontOfSize:(CGFloat)fontSize weight:(UIFontWeight)weight;
+ (UIFont *)fontWithDescriptor:(UIFontDescriptor *)descriptor size:(CGFloat)pointSize;
- (UIFont *)fontWithSize:(CGFloat)fontSize;
@property(nonatomic, readonly) NSString *familyName;
@property(nonatomic, readonly) NSString *fontName;
@property(nonatomic, readonly) CGFloat pointSize;
@property(nonatomic, readonly) CGFloat ascender;
@property(nonatomic, readonly) CGFloat descender;
@property(nonatomic, readonly) CGFloat capHeight;
@property(nonatomic, readonly) CGFloat xHeight;
@property(nonatomic, readonly) CGFloat lineHeight;
@property(nonatomic, readonly) CGFloat leading;
@property(nonatomic, readonly) UIFontDescriptor *fontDescriptor;
@property(class, nonatomic, readonly) CGFloat labelFontSize;
@property(class, nonatomic, readonly) CGFloat buttonFontSize;
@property(class, nonatomic, readonly) CGFloat smallSystemFontSize;
@property(class, nonatomic, readonly) CGFloat systemFontSize;
@end
NS_ASSUME_NONNULL_END
#import <UIKit/UIFontMetrics.h>
#endif
