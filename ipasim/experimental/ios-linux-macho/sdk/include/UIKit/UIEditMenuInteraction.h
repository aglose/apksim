#ifndef APX_UIEDITMENUINTERACTION_H
#define APX_UIEDITMENUINTERACTION_H
#import <CoreGraphics/CoreGraphics.h>
#import <UIKit/UIMenu.h>
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
@class UIEditMenuInteraction;
typedef NS_ENUM(NSInteger, UIEditMenuArrowDirection) {
  UIEditMenuArrowDirectionAutomatic, UIEditMenuArrowDirectionUp, UIEditMenuArrowDirectionDown,
  UIEditMenuArrowDirectionLeft, UIEditMenuArrowDirectionRight,
};
NS_SWIFT_UI_ACTOR
@protocol UIEditMenuInteractionAnimating <NSObject>
- (void)addAnimations:(void (^)(void))animations;
- (void)addCompletion:(void (^)(void))completion;
@end
NS_SWIFT_UI_ACTOR
@interface UIEditMenuConfiguration : NSObject
@property (nonatomic, readonly, copy) id<NSCopying> identifier;
@property (nonatomic, readonly) CGPoint sourcePoint;
@property (nonatomic) UIEditMenuArrowDirection preferredArrowDirection;
+ (instancetype)configurationWithIdentifier:(nullable id<NSCopying>)identifier sourcePoint:(CGPoint)sourcePoint
    NS_SWIFT_NAME(init(identifier:sourcePoint:));
@end
NS_SWIFT_UI_ACTOR
@protocol UIEditMenuInteractionDelegate <NSObject>
@optional
- (nullable UIMenu *)editMenuInteraction:(UIEditMenuInteraction *)interaction
           menuForConfiguration:(UIEditMenuConfiguration *)configuration
               suggestedActions:(NSArray<UIMenuElement *> *)suggestedActions;
- (CGRect)editMenuInteraction:(UIEditMenuInteraction *)interaction
   targetRectForConfiguration:(UIEditMenuConfiguration *)configuration;
- (void)editMenuInteraction:(UIEditMenuInteraction *)interaction
    willPresentMenuForConfiguration:(UIEditMenuConfiguration *)configuration
                           animator:(id<UIEditMenuInteractionAnimating>)animator;
- (void)editMenuInteraction:(UIEditMenuInteraction *)interaction
    willDismissMenuForConfiguration:(UIEditMenuConfiguration *)configuration
                           animator:(id<UIEditMenuInteractionAnimating>)animator;
@end
NS_SWIFT_UI_ACTOR
@interface UIEditMenuInteraction : NSObject <UIInteraction>
@property (nonatomic, weak, readonly, nullable) id<UIEditMenuInteractionDelegate> delegate;
- (instancetype)initWithDelegate:(nullable id<UIEditMenuInteractionDelegate>)delegate;
- (void)presentEditMenuWithConfiguration:(UIEditMenuConfiguration *)configuration;
- (void)dismissMenu;
- (void)reloadVisibleMenu;
- (void)updateVisibleMenuPositionAnimated:(BOOL)animated;
- (CGPoint)locationInView:(nullable UIView *)view;
@end
NS_ASSUME_NONNULL_END
#endif
