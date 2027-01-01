#ifndef APX_UIMENU_H
#define APX_UIMENU_H
#import <UIKit/UIResponder.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class UIImage, UIAction, UIMenu, UIViewController, UIMenuElement, UIView, UIPopoverPresentationController;
typedef NS_ENUM(NSInteger, UIMenuElementState) { UIMenuElementStateOff, UIMenuElementStateOn, UIMenuElementStateMixed }
    NS_SWIFT_NAME(UIMenuElement.State);
typedef NS_OPTIONS(NSUInteger, UIMenuElementAttributes) {
  UIMenuElementAttributesDisabled = 1 << 0, UIMenuElementAttributesDestructive = 1 << 1, UIMenuElementAttributesHidden = 1 << 2,
  UIMenuElementAttributesKeepsMenuPresented = 1 << 3,
} NS_SWIFT_NAME(UIMenuElement.Attributes);
NS_SWIFT_UI_ACTOR
@interface UIMenuElement : NSObject <NSCopying>
@property (nonatomic, readonly) NSString *title;
@property(nonatomic, copy, nullable) NSString *subtitle;
@property(nonatomic, readonly, nullable) UIImage *image;
@end
typedef NSString *UIActionIdentifier NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(UIAction.Identifier);
UIKIT_EXTERN UIActionIdentifier const UIActionPasteAndMatchStyle;
typedef void (^UIActionHandler)(__kindof UIAction *action);
NS_SWIFT_UI_ACTOR
@interface UIAction : UIMenuElement
@property (nonatomic, copy) NSString *title;
@property(nonatomic, copy, nullable) UIImage *image;
@property(nonatomic, copy, nullable) UIImage *_apxSelectedImage;  // of Swift's initializer
@property(nonatomic, copy, nullable) NSString *discoverabilityTitle;
@property (nonatomic, readonly) UIActionIdentifier identifier;
@property (nonatomic) UIMenuElementAttributes attributes;
@property (nonatomic) UIMenuElementState state;
@property(nonatomic, readonly, nullable) id sender;
+ (instancetype)actionWithHandler:(UIActionHandler)handler;
+ (instancetype)actionWithTitle:(NSString *)title image:(nullable UIImage *)image identifier:(nullable UIActionIdentifier)identifier
                        handler:(UIActionHandler)handler NS_SWIFT_NAME(init(__title:image:identifier:handler:));
@end
typedef NSString *UIMenuIdentifier NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(UIMenu.Identifier);
typedef NS_OPTIONS(NSUInteger, UIMenuOptions) {
  UIMenuOptionsDisplayInline = 1 << 0, UIMenuOptionsDestructive = 1 << 1, UIMenuOptionsSingleSelection = 1 << 5,
  UIMenuOptionsDisplayAsPalette = 1 << 7,
} NS_SWIFT_NAME(UIMenu.Options);
typedef NS_ENUM(NSInteger, UIMenuElementSize) {
  UIMenuElementSizeSmall, UIMenuElementSizeMedium, UIMenuElementSizeLarge, UIMenuElementSizeAutomatic = -1,
} NS_SWIFT_NAME(UIMenu.ElementSize);
NS_SWIFT_UI_ACTOR
@interface UIMenuDisplayPreferences : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic) NSInteger maximumNumberOfTitleLines;
@end
NS_SWIFT_UI_ACTOR
@interface UIMenu : UIMenuElement
@property (nonatomic, copy, nullable) UIMenuDisplayPreferences *displayPreferences;
@property (nonatomic, readonly) UIMenuIdentifier identifier;
@property (nonatomic, readonly) UIMenuOptions options;
@property (nonatomic) UIMenuElementSize preferredElementSize;
@property (nonatomic, readonly) NSArray<UIMenuElement *> *children;
@property (nonatomic, readonly) NSArray<UIMenuElement *> *selectedElements;
+ (UIMenu *)menuWithChildren:(NSArray<UIMenuElement *> *)children;
+ (UIMenu *)menuWithTitle:(NSString *)title children:(NSArray<UIMenuElement *> *)children;
+ (instancetype)menuWithTitle:(NSString *)title image:(nullable UIImage *)image identifier:(nullable UIMenuIdentifier)identifier
                  options:(UIMenuOptions)options children:(NSArray<UIMenuElement *> *)children
    NS_SWIFT_NAME(init(__title:image:identifier:options:children:));
- (UIMenu *)menuByReplacingChildren:(NSArray<UIMenuElement *> *)newChildren;
@end
typedef NSString *UIDeferredMenuElementIdentifier NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(UIDeferredMenuElement.Identifier);
NS_SWIFT_UI_ACTOR
@interface UIDeferredMenuElement : UIMenuElement
+ (instancetype)elementWithProvider:(void (^)(void (^completion)(NSArray<UIMenuElement *> *elements)))elementProvider
    NS_SWIFT_NAME(init(_:));
+ (instancetype)elementWithUncachedProvider:(void (^)(void (^completion)(NSArray<UIMenuElement *> *elements)))elementProvider NS_SWIFT_NAME(uncached(_:));
+ (instancetype)elementUsingFocusWithIdentifier:(UIDeferredMenuElementIdentifier)identifier shouldCacheItems:(BOOL)shouldCacheItems NS_SWIFT_NAME(usingFocus(identifier:shouldCacheItems:));
@property (nonatomic, copy, readonly) UIDeferredMenuElementIdentifier identifier;
@end
// What a responder gives for an element that asks the responders, from the first one on.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIDeferredMenuElement.Provider)
@interface UIDeferredMenuElementProvider : NSObject
+ (instancetype)providerWithElementProvider:(void (^)(void (^completion)(NSArray<UIMenuElement *> *elements)))elementProvider NS_SWIFT_NAME(init(_:));
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
@interface UIResponder (UIDeferredMenuElement)
- (nullable UIDeferredMenuElementProvider *)providerForDeferredMenuElement:(UIDeferredMenuElement *)deferredElement NS_SWIFT_NAME(provider(for:));
@end
// UNDOCUMENTED: the numbers, which are those of the order in which the pages are listed.
typedef NS_ENUM(NSInteger, UIContextMenuConfigurationElementOrder) {
  UIContextMenuConfigurationElementOrderAutomatic, UIContextMenuConfigurationElementOrderPriority, UIContextMenuConfigurationElementOrderFixed,
} NS_SWIFT_NAME(UIContextMenuConfiguration.ElementOrder);
NS_SWIFT_UI_ACTOR
@interface UIContextMenuConfiguration : NSObject
@property (nonatomic, readonly) id<NSCopying> identifier;
@property (nonatomic) UIContextMenuConfigurationElementOrder preferredMenuElementOrder;
+ (instancetype)configurationWithIdentifier:(nullable id<NSCopying>)identifier previewProvider:(UIViewController *_Nullable (^_Nullable)(void))previewProvider
                             actionProvider:(UIMenu *_Nullable (^_Nullable)(NSArray<UIMenuElement *> *suggestedActions))actionProvider NS_SWIFT_NAME(init(identifier:previewProvider:actionProvider:));
@end
typedef NS_ENUM(NSInteger, UIContextMenuInteractionCommitStyle) { UIContextMenuInteractionCommitStyleDismiss, UIContextMenuInteractionCommitStylePop };
NS_SWIFT_UI_ACTOR
@protocol UIContextMenuInteractionAnimating <NSObject>
@property (nonatomic, readonly, nullable) UIViewController *previewViewController;
- (void)addAnimations:(void (^)(void))animations;
- (void)addCompletion:(void (^)(void))completion;
@end
NS_SWIFT_UI_ACTOR
@protocol UIContextMenuInteractionCommitAnimating <UIContextMenuInteractionAnimating>
@property (nonatomic) UIContextMenuInteractionCommitStyle preferredCommitStyle;
@end
NS_ASSUME_NONNULL_END
#endif
