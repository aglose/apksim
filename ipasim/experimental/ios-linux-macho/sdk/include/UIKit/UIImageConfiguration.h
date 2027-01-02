#ifndef UIIMAGECONFIGURATION_H
#define UIIMAGECONFIGURATION_H
#import <UIKit/UIColor.h>
#import <UIKit/UIFont.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIImageSymbolScale) {
  UIImageSymbolScaleDefault = -1,
  UIImageSymbolScaleUnspecified = 0,
  UIImageSymbolScaleSmall = 1,
  UIImageSymbolScaleMedium,
  UIImageSymbolScaleLarge,
} NS_SWIFT_NAME(UIImage.SymbolScale);
typedef NS_ENUM(NSInteger, UIImageSymbolWeight) {
  UIImageSymbolWeightUnspecified = 0,
  UIImageSymbolWeightUltraLight = 1,
  UIImageSymbolWeightThin,
  UIImageSymbolWeightLight,
  UIImageSymbolWeightRegular,
  UIImageSymbolWeightMedium,
  UIImageSymbolWeightSemibold,
  UIImageSymbolWeightBold,
  UIImageSymbolWeightHeavy,
  UIImageSymbolWeightBlack,
} NS_SWIFT_NAME(UIImage.SymbolWeight);
UIKIT_EXTERN UIFontWeight UIFontWeightForImageSymbolWeight(UIImageSymbolWeight symbolWeight)
    NS_SWIFT_NAME(UIImageSymbolWeight.fontWeight(self:));
UIKIT_EXTERN UIImageSymbolWeight UIImageSymbolWeightForFontWeight(UIFontWeight fontWeight);

NS_SWIFT_NAME(UIImage.Configuration)
@interface UIImageConfiguration : NSObject <NSCopying, NSSecureCoding>
@property(nonatomic, readonly, nullable) UITraitCollection *traitCollection;
+ (instancetype)configurationWithTraitCollection:(nullable UITraitCollection *)traitCollection NS_SWIFT_NAME(init(traitCollection:));
+ (instancetype)configurationWithLocale:(nullable NSLocale *)locale NS_SWIFT_NAME(init(locale:));
@property(nonatomic, readonly, nullable) NSLocale *locale;  // of a symbol's letters; the drawings here have none
- (instancetype)configurationWithLocale:(nullable NSLocale *)locale;
- (instancetype)configurationWithTraitCollection:(nullable UITraitCollection *)traitCollection;
- (instancetype)configurationByApplyingConfiguration:(nullable UIImageConfiguration *)otherConfiguration;
@end

NS_SWIFT_NAME(UIImage.SymbolConfiguration)
@interface UIImageSymbolConfiguration : UIImageConfiguration
@property(class, nonatomic, readonly) UIImageSymbolConfiguration *unspecifiedConfiguration;
+ (instancetype)configurationWithScale:(UIImageSymbolScale)scale;
+ (instancetype)configurationWithPointSize:(CGFloat)pointSize;
+ (instancetype)configurationWithWeight:(UIImageSymbolWeight)weight;
+ (instancetype)configurationWithPointSize:(CGFloat)pointSize weight:(UIImageSymbolWeight)weight;
+ (instancetype)configurationWithPointSize:(CGFloat)pointSize
                                    weight:(UIImageSymbolWeight)weight
                                     scale:(UIImageSymbolScale)scale;
+ (instancetype)configurationWithTextStyle:(UIFontTextStyle)textStyle;
+ (instancetype)configurationWithTextStyle:(UIFontTextStyle)textStyle scale:(UIImageSymbolScale)scale;
+ (instancetype)configurationWithFont:(UIFont *)font;
+ (instancetype)configurationWithFont:(UIFont *)font scale:(UIImageSymbolScale)scale;
+ (instancetype)configurationWithHierarchicalColor:(UIColor *)hierarchicalColor;
+ (instancetype)configurationWithPaletteColors:(NSArray<UIColor *> *)paletteColors;
+ (instancetype)configurationPreferringMulticolor;
+ (instancetype)configurationPreferringMonochrome;
- (instancetype)configurationWithoutTextStyle;
- (instancetype)configurationWithoutScale;
- (instancetype)configurationWithoutWeight;
- (instancetype)configurationWithoutPointSizeAndWeight;
- (BOOL)isEqualToConfiguration:(nullable UIImageSymbolConfiguration *)otherConfiguration;
@end
NS_ASSUME_NONNULL_END
#endif
