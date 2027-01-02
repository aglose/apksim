#ifndef APX_UICONTENTCONFIGURATION_H
#define APX_UICONTENTCONFIGURATION_H
#import <UIKit/UIView.h>
#import <UIKit/UIButtonConfiguration.h>
#import <UIKit/UIFont.h>
#import <UIKit/NSText.h>
NS_ASSUME_NONNULL_BEGIN
@protocol UIContentView, UIConfigurationState;
NS_REFINED_FOR_SWIFT
@protocol UIContentConfiguration <NSObject, NSCopying>
- (__kindof UIView<UIContentView> *)makeContentView;
- (instancetype)updatedConfigurationForState:(id<UIConfigurationState>)state;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@protocol UIContentView <NSObject>
@property (nonatomic, copy) id<UIContentConfiguration> configuration NS_REFINED_FOR_SWIFT;
@end
typedef NSString *UIConfigurationStateCustomKey NS_TYPED_EXTENSIBLE_ENUM;
NS_REFINED_FOR_SWIFT
@protocol UIConfigurationState <NSObject, NSCopying>
- (instancetype)initWithTraitCollection:(UITraitCollection *)traitCollection;
@property (nonatomic, strong) UITraitCollection *traitCollection;
- (nullable id)customStateForKey:(UIConfigurationStateCustomKey)key;
- (void)setCustomState:(nullable id)customState forKey:(UIConfigurationStateCustomKey)key;
@end
// In Swift, the states are structures, which the overlay has.
NS_REFINED_FOR_SWIFT __attribute__((swift_bridge("UIKit.UIViewConfigurationState")))
@interface UIViewConfigurationState : NSObject <UIConfigurationState>
@property (nonatomic, getter=isDisabled) BOOL disabled;
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
@property (nonatomic, getter=isSelected) BOOL selected;
@property (nonatomic, getter=isFocused) BOOL focused;
@property (nonatomic, getter=isPinned) BOOL pinned;
@end
NS_REFINED_FOR_SWIFT __attribute__((swift_bridge("UIKit.UICellConfigurationState")))
@interface UICellConfigurationState : UIViewConfigurationState
@property (nonatomic, getter=isEditing) BOOL editing;
@property (nonatomic, getter=isExpanded) BOOL expanded;
@property (nonatomic, getter=isSwiped) BOOL swiped;
@property (nonatomic, getter=isReordering) BOOL reordering;
@end
typedef NS_ENUM(NSInteger, UIListContentTextAlignment) {
  UIListContentTextAlignmentNatural, UIListContentTextAlignmentCenter, UIListContentTextAlignmentJustified,
} NS_REFINED_FOR_SWIFT;
typedef NS_ENUM(NSInteger, UIListContentTextTransform) {
  UIListContentTextTransformNone, UIListContentTextTransformUppercase, UIListContentTextTransformLowercase,
  UIListContentTextTransformCapitalized,
} NS_REFINED_FOR_SWIFT;
NS_REFINED_FOR_SWIFT
@interface UIListContentTextProperties : NSObject <NSCopying>
@property (nonatomic, strong) UIFont *font;
@property (nonatomic, strong) UIColor *color;
@property(nonatomic, copy, nullable) UIConfigurationColorTransformer colorTransformer;
- (UIColor *)resolvedColor;
@property (nonatomic) BOOL allowsDefaultTighteningForTruncation;
@property (nonatomic) UIListContentTextAlignment alignment;
@property (nonatomic) NSLineBreakMode lineBreakMode;
@property (nonatomic) NSInteger numberOfLines;
@property (nonatomic) BOOL adjustsFontSizeToFitWidth;
@property (nonatomic) CGFloat minimumScaleFactor;
@property (nonatomic) BOOL adjustsFontForContentSizeCategory;
@property (nonatomic) BOOL showsExpansionTextWhenTruncated;
@property (nonatomic) UIListContentTextTransform transform;
@end
NS_REFINED_FOR_SWIFT
@interface UIListContentImageProperties : NSObject <NSCopying>
@property(nonatomic, copy, nullable) UIImageSymbolConfiguration *preferredSymbolConfiguration;
@property(nonatomic, strong, nullable) UIColor *tintColor;
@property(nonatomic, copy, nullable) UIConfigurationColorTransformer tintColorTransformer;
- (UIColor *)resolvedTintColorForTintColor:(UIColor *)tintColor;
@property (nonatomic) CGFloat cornerRadius;
@property (nonatomic) CGSize maximumSize;
@property (nonatomic) CGSize reservedLayoutSize;
@end
NS_REFINED_FOR_SWIFT
@interface UIListContentConfiguration : NSObject <UIContentConfiguration>
+ (instancetype)cellConfiguration;
+ (instancetype)subtitleCellConfiguration;
+ (instancetype)valueCellConfiguration;
+ (instancetype)plainHeaderConfiguration;
+ (instancetype)plainFooterConfiguration;
+ (instancetype)groupedHeaderConfiguration;
+ (instancetype)groupedFooterConfiguration;
+ (instancetype)sidebarCellConfiguration;
+ (instancetype)sidebarHeaderConfiguration;
@property(nonatomic, strong, nullable) UIImage *image;
@property (nonatomic, readonly) UIListContentImageProperties *imageProperties;
@property(nonatomic, copy, nullable) NSString *text;
@property(nonatomic, copy, nullable) NSString *secondaryText;
@property(nonatomic, copy, nullable) NSAttributedString *attributedText;
@property(nonatomic, copy, nullable) NSAttributedString *secondaryAttributedText;
@property (nonatomic, readonly) UIListContentTextProperties *textProperties;
@property (nonatomic, readonly) UIListContentTextProperties *secondaryTextProperties;
@property (nonatomic) NSDirectionalEdgeInsets directionalLayoutMargins;
@property (nonatomic) UIAxis axesPreservingSuperviewLayoutMargins;
@property (nonatomic) BOOL prefersSideBySideTextAndSecondaryText;
@property (nonatomic) CGFloat imageToTextPadding;
@property (nonatomic) CGFloat textToSecondaryTextHorizontalPadding;
@property (nonatomic) CGFloat textToSecondaryTextVerticalPadding;
@end
NS_SWIFT_UI_ACTOR
@interface UIListContentView : UIView <UIContentView>
- (instancetype)initWithConfiguration:(UIListContentConfiguration *)configuration NS_REFINED_FOR_SWIFT;
@property (nonatomic, copy) UIListContentConfiguration *configuration NS_REFINED_FOR_SWIFT;
@end
NS_ASSUME_NONNULL_END
#endif
