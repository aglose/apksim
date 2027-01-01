#ifndef APX_UICONTENTUNAVAILABLECONFIGURATION_H
#define APX_UICONTENTUNAVAILABLECONFIGURATION_H
#import <UIKit/UIContentConfiguration.h>
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
@class UIAction, UIMenu;
typedef NS_ENUM(NSInteger, UIContentUnavailableAlignment) {
  UIContentUnavailableAlignmentCenter, UIContentUnavailableAlignmentNatural,
} NS_REFINED_FOR_SWIFT;
NS_REFINED_FOR_SWIFT
@interface UIContentUnavailableTextProperties : NSObject <NSCopying>
@property (nonatomic, strong) UIFont *font;
@property (nonatomic, strong) UIColor *color;
@property (nonatomic) NSLineBreakMode lineBreakMode;
@property (nonatomic) NSInteger numberOfLines;
@property (nonatomic) BOOL adjustsFontSizeToFitWidth;
@property (nonatomic) CGFloat minimumScaleFactor;
@property (nonatomic) BOOL allowsDefaultTighteningForTruncation;
@end
NS_REFINED_FOR_SWIFT
@interface UIContentUnavailableImageProperties : NSObject <NSCopying>
@property(nonatomic, copy, nullable) UIImageSymbolConfiguration *preferredSymbolConfiguration;
@property(nonatomic, strong, nullable) UIColor *tintColor;
@property (nonatomic) CGFloat cornerRadius;
@property (nonatomic) CGSize maximumSize;
@property (nonatomic) BOOL accessibilityIgnoresInvertColors;
@end
NS_REFINED_FOR_SWIFT
@interface UIContentUnavailableButtonProperties : NSObject <NSCopying>
@property(nonatomic, copy, nullable) UIAction *primaryAction;
@property(nonatomic, copy, nullable) UIMenu *menu;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@end
NS_REFINED_FOR_SWIFT __attribute__((swift_bridge("UIKit.UIContentUnavailableConfigurationState")))
@interface UIContentUnavailableConfigurationState : NSObject <UIConfigurationState>
@property(nonatomic, copy, nullable) NSString *searchText;
@end
NS_REFINED_FOR_SWIFT
@interface UIContentUnavailableConfiguration : NSObject <UIContentConfiguration>
+ (instancetype)emptyConfiguration;
+ (instancetype)loadingConfiguration;
+ (instancetype)searchConfiguration;
@property(nonatomic, strong, nullable) UIImage *image;
@property (nonatomic, readonly) UIContentUnavailableImageProperties *imageProperties;
@property(nonatomic, copy, nullable) NSString *text;
@property(nonatomic, copy, nullable) NSAttributedString *attributedText;
@property (nonatomic, readonly) UIContentUnavailableTextProperties *textProperties;
@property(nonatomic, copy, nullable) NSString *secondaryText;
@property(nonatomic, copy, nullable) NSAttributedString *secondaryAttributedText;
@property (nonatomic, readonly) UIContentUnavailableTextProperties *secondaryTextProperties;
@property (nonatomic, copy) UIButtonConfiguration *button;
@property (nonatomic, readonly) UIContentUnavailableButtonProperties *buttonProperties;
@property (nonatomic, copy) UIButtonConfiguration *secondaryButton;
@property (nonatomic, readonly) UIContentUnavailableButtonProperties *secondaryButtonProperties;
@property (nonatomic) UIContentUnavailableAlignment alignment;
@property (nonatomic) UIAxis axesPreservingSuperviewLayoutMargins;
@property (nonatomic) NSDirectionalEdgeInsets directionalLayoutMargins;
@property (nonatomic) CGFloat imageToTextPadding;
@property (nonatomic) CGFloat textToSecondaryTextPadding;
@property (nonatomic) CGFloat textToButtonPadding;
@property (nonatomic) CGFloat buttonToSecondaryButtonPadding;
@property (nonatomic, copy) UIBackgroundConfiguration *background;
@end
NS_SWIFT_UI_ACTOR
@interface UIContentUnavailableView : UIView <UIContentView>
- (instancetype)initWithConfiguration:(UIContentUnavailableConfiguration *)configuration NS_REFINED_FOR_SWIFT;
@property (nonatomic, copy) UIContentUnavailableConfiguration *configuration NS_REFINED_FOR_SWIFT;
@property (nonatomic, getter=isScrollEnabled) BOOL scrollEnabled;
@end
@interface UIViewController (UIContentUnavailableConfiguration)
@property(nonatomic, copy, nullable) id<UIContentConfiguration> contentUnavailableConfiguration NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) UIContentUnavailableConfigurationState *contentUnavailableConfigurationState;
- (void)setNeedsUpdateContentUnavailableConfiguration;
- (void)updateContentUnavailableConfigurationUsingState:(UIContentUnavailableConfigurationState *)state
    NS_SWIFT_NAME(updateContentUnavailableConfiguration(using:));
@end
NS_ASSUME_NONNULL_END
#endif
