#ifndef APX_UIBUTTONCONFIGURATION_H
#define APX_UIBUTTONCONFIGURATION_H
#import <UIKit/UIGeometry.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIImage.h>
#import <UIKit/UIView.h>
#import <UIKit/NSParagraphStyle.h>
@protocol UIConfigurationState;
NS_ASSUME_NONNULL_BEGIN
@class UIButton, UIVisualEffect, UISymbolContentTransition, UIBezierPath;
typedef NS_ENUM(NSInteger, UIButtonConfigurationSize) {
  UIButtonConfigurationSizeMedium, UIButtonConfigurationSizeSmall, UIButtonConfigurationSizeMini, UIButtonConfigurationSizeLarge,
} NS_REFINED_FOR_SWIFT;
typedef NS_ENUM(NSInteger, UIButtonConfigurationTitleAlignment) {
  UIButtonConfigurationTitleAlignmentAutomatic, UIButtonConfigurationTitleAlignmentLeading,
  UIButtonConfigurationTitleAlignmentCenter, UIButtonConfigurationTitleAlignmentTrailing,
} NS_REFINED_FOR_SWIFT;
typedef NS_ENUM(NSInteger, UIButtonConfigurationCornerStyle) {
  UIButtonConfigurationCornerStyleFixed = -1, UIButtonConfigurationCornerStyleDynamic, UIButtonConfigurationCornerStyleSmall,
  UIButtonConfigurationCornerStyleMedium, UIButtonConfigurationCornerStyleLarge, UIButtonConfigurationCornerStyleCapsule,
} NS_REFINED_FOR_SWIFT;
typedef UIColor *_Nonnull (^UIConfigurationColorTransformer)(UIColor *color) NS_REFINED_FOR_SWIFT;
typedef NSDictionary<NSAttributedStringKey, id> *_Nonnull (^UIConfigurationTextAttributesTransformer)(
    NSDictionary<NSAttributedStringKey, id> *textAttributes) NS_REFINED_FOR_SWIFT;
NS_REFINED_FOR_SWIFT
@interface UIShadowProperties : NSObject <NSCopying, NSSecureCoding>
@property(nonatomic, strong) UIColor *color;
@property(nonatomic, assign) CGFloat opacity;
@property(nonatomic, assign) CGFloat radius;
@property(nonatomic, assign) CGSize offset;
@property(nonatomic, copy, nullable) UIBezierPath *path;
@end
NS_REFINED_FOR_SWIFT
@interface UIBackgroundConfiguration : NSObject <NSCopying>
+ (instancetype)clearConfiguration;
+ (instancetype)listPlainCellConfiguration;
+ (instancetype)listGroupedCellConfiguration;
+ (instancetype)listPlainHeaderFooterConfiguration;
+ (instancetype)listGroupedHeaderFooterConfiguration;
- (instancetype)updatedConfigurationForState:(id<UIConfigurationState>)state;
@property(nonatomic, strong, nullable) UIView *customView;
@property (nonatomic) CGFloat cornerRadius;
@property (nonatomic) NSDirectionalEdgeInsets backgroundInsets;
@property(nonatomic, strong, nullable) UIColor *backgroundColor;
@property(nonatomic, copy, nullable) UIConfigurationColorTransformer backgroundColorTransformer;
@property(nonatomic, copy, nullable) UIVisualEffect *visualEffect;
@property(nonatomic, strong, nullable) UIImage *image;
@property (nonatomic) UIViewContentMode imageContentMode;
@property(nonatomic, strong, nullable) UIColor *strokeColor;
@property (nonatomic) CGFloat strokeWidth;
@property (nonatomic) CGFloat strokeOutset;
@property(nonatomic, readonly) UIShadowProperties *shadowProperties NS_REFINED_FOR_SWIFT;
@end
NS_REFINED_FOR_SWIFT
@interface UIButtonConfiguration : NSObject <NSCopying>
+ (instancetype)plainButtonConfiguration;
+ (instancetype)tintedButtonConfiguration;
+ (instancetype)grayButtonConfiguration;
+ (instancetype)filledButtonConfiguration;
+ (instancetype)borderlessButtonConfiguration;
+ (instancetype)borderedButtonConfiguration;
+ (instancetype)borderedTintedButtonConfiguration;
+ (instancetype)borderedProminentButtonConfiguration;
- (instancetype)updatedConfigurationForButton:(UIButton *)button;
@property (nonatomic, strong) UIBackgroundConfiguration *background;
@property (nonatomic) UIButtonConfigurationCornerStyle cornerStyle;
@property (nonatomic) UIButtonConfigurationSize buttonSize;
@property(nonatomic, strong, nullable) UISymbolContentTransition *symbolContentTransition;
@property(nonatomic, strong, nullable) UIColor *baseForegroundColor;
@property(nonatomic, strong, nullable) UIColor *baseBackgroundColor;
@property(nonatomic, strong, nullable) UIImage *image;
@property(nonatomic, copy, nullable) UIConfigurationColorTransformer imageColorTransformer;
@property(nonatomic, copy, nullable) UIImageSymbolConfiguration *preferredSymbolConfigurationForImage;
@property (nonatomic) BOOL showsActivityIndicator;
@property(nonatomic, copy, nullable) NSString *title;
@property(nonatomic, copy, nullable) NSString *subtitle;
@property(nonatomic, copy, nullable) NSAttributedString *attributedTitle;
@property(nonatomic, copy, nullable) NSAttributedString *attributedSubtitle;
@property(nonatomic, copy, nullable) UIConfigurationTextAttributesTransformer titleTextAttributesTransformer;
@property(nonatomic, copy, nullable) UIConfigurationTextAttributesTransformer subtitleTextAttributesTransformer;
@property (nonatomic) NSLineBreakMode titleLineBreakMode;
@property (nonatomic) NSLineBreakMode subtitleLineBreakMode;
@property (nonatomic) NSDirectionalEdgeInsets contentInsets;
- (void)setDefaultContentInsets;
@property (nonatomic) NSDirectionalRectEdge imagePlacement;
@property (nonatomic) CGFloat imagePadding;
@property (nonatomic) CGFloat titlePadding;
@property (nonatomic) UIButtonConfigurationTitleAlignment titleAlignment;
@property (nonatomic) BOOL automaticallyUpdateForSelection;
@end
NS_ASSUME_NONNULL_END
#endif
