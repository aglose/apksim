#ifndef APX_UIBUTTON_H
#define APX_UIBUTTON_H
#import <UIKit/UIControl.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIFont.h>
#import <UIKit/UIImage.h>
#import <UIKit/UIImageView.h>
#import <UIKit/UILabel.h>
#import <UIKit/UIMenu.h>
#import <UIKit/UIButtonConfiguration.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIButtonType) {
  UIButtonTypeCustom = 0, UIButtonTypeSystem, UIButtonTypeDetailDisclosure, UIButtonTypeInfoLight, UIButtonTypeInfoDark,
  UIButtonTypeContactAdd, UIButtonTypePlain, UIButtonTypeClose, UIButtonTypeRoundedRect = UIButtonTypeSystem,
} NS_SWIFT_NAME(UIButton.ButtonType);
typedef NS_ENUM(NSInteger, UIButtonRole) { UIButtonRoleNormal, UIButtonRolePrimary, UIButtonRoleCancel, UIButtonRoleDestructive } NS_SWIFT_NAME(UIButton.Role);
@class UIButton;
typedef void (^UIButtonConfigurationUpdateHandler)(__kindof UIButton *button);
NS_SWIFT_UI_ACTOR
@interface UIButton : UIControl <NSCoding>
- (instancetype)initWithFrame:(CGRect)frame;
- (instancetype)initWithFrame:(CGRect)frame primaryAction:(nullable UIAction *)primaryAction;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
+ (instancetype)systemButtonWithImage:(UIImage *)image target:(nullable id)target action:(SEL)action;
+ (instancetype)systemButtonWithPrimaryAction:(nullable UIAction *)primaryAction;
+ (instancetype)buttonWithType:(UIButtonType)buttonType;
+ (instancetype)buttonWithType:(UIButtonType)buttonType primaryAction:(nullable UIAction *)primaryAction
    NS_SWIFT_NAME(init(__type:primaryAction:));
+ (instancetype)buttonWithConfiguration:(UIButtonConfiguration *)configuration primaryAction:(nullable UIAction *)primaryAction NS_SWIFT_NAME(init(__configuration:primaryAction:));
@property(nonatomic, copy, nullable) UIButtonConfiguration *configuration NS_REFINED_FOR_SWIFT;
- (void)setNeedsUpdateConfiguration;
- (void)updateConfiguration;
@property(nonatomic, copy, nullable) UIButtonConfigurationUpdateHandler configurationUpdateHandler;
@property (nonatomic) BOOL automaticallyUpdatesConfiguration;
@property (nonatomic) UIEdgeInsets contentEdgeInsets;
@property (nonatomic) UIEdgeInsets titleEdgeInsets;
@property (nonatomic) UIEdgeInsets imageEdgeInsets;
@property (nonatomic) BOOL reversesTitleShadowWhenHighlighted;
@property (nonatomic) BOOL adjustsImageWhenHighlighted;
@property (nonatomic) BOOL adjustsImageWhenDisabled;
@property (nonatomic) BOOL showsTouchWhenHighlighted;
@property (nonatomic, strong) UIFont *font;
@property (nonatomic) NSLineBreakMode lineBreakMode;
@property (nonatomic) CGSize titleShadowOffset;
@property(nonatomic, strong, null_resettable) UIColor *tintColor;
@property (nonatomic) UIButtonRole role;
@property (nonatomic, readonly) UIButtonType buttonType;
@property(nonatomic, copy, nullable) UIMenu *menu;
@property(nonatomic) UIContextMenuConfigurationElementOrder preferredMenuElementOrder;
@property (nonatomic) BOOL showsMenuAsPrimaryAction;
@property (nonatomic) BOOL changesSelectionAsPrimaryAction;
@property (nonatomic, getter=isPointerInteractionEnabled) BOOL pointerInteractionEnabled;
@property (nonatomic, readonly, getter=isHovered) BOOL hovered;
- (void)setTitle:(nullable NSString *)title forState:(UIControlState)state;
- (void)setTitleColor:(nullable UIColor *)color forState:(UIControlState)state;
- (void)setTitleShadowColor:(nullable UIColor *)color forState:(UIControlState)state;
- (void)setImage:(nullable UIImage *)image forState:(UIControlState)state;
- (void)setBackgroundImage:(nullable UIImage *)image forState:(UIControlState)state;
- (void)setPreferredSymbolConfiguration:(nullable UIImageSymbolConfiguration *)configuration forImageInState:(UIControlState)state;
- (void)setAttributedTitle:(nullable NSAttributedString *)title forState:(UIControlState)state;
- (nullable NSString *)titleForState:(UIControlState)state;
- (nullable UIColor *)titleColorForState:(UIControlState)state;
- (nullable UIColor *)titleShadowColorForState:(UIControlState)state;
- (nullable UIImage *)imageForState:(UIControlState)state;
- (nullable UIImage *)backgroundImageForState:(UIControlState)state;
- (nullable NSAttributedString *)attributedTitleForState:(UIControlState)state;
@property(nonatomic, readonly, strong, nullable) NSString *currentTitle;
@property (nonatomic, readonly, strong) UIColor *currentTitleColor;
@property(nonatomic, readonly, strong, nullable) UIColor *currentTitleShadowColor;
@property(nonatomic, readonly, strong, nullable) UIImage *currentImage;
@property(nonatomic, readonly, strong, nullable) UIImage *currentBackgroundImage;
@property(nonatomic, readonly, strong, nullable) NSAttributedString *currentAttributedTitle;
@property(nonatomic, readonly, strong, nullable) UILabel *titleLabel;
@property(nonatomic, readonly, strong, nullable) UIImageView *imageView;
@property(nonatomic, readonly, strong, nullable) UILabel *subtitleLabel;
- (CGRect)backgroundRectForBounds:(CGRect)bounds;
- (CGRect)contentRectForBounds:(CGRect)bounds;
- (CGRect)titleRectForContentRect:(CGRect)contentRect;
- (CGRect)imageRectForContentRect:(CGRect)contentRect;
@end
NS_ASSUME_NONNULL_END
#endif
