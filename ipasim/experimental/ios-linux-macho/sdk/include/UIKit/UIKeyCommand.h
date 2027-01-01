#ifndef APX_UIKEYCOMMAND_H
#define APX_UIKEYCOMMAND_H
#import <UIKit/UICommand.h>
#import <UIKit/UIEvent.h>
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIKeyCommand : UICommand
@property(nonatomic, readonly, nullable) NSString *input;
@property(nonatomic, readonly) UIKeyModifierFlags modifierFlags;
@property(nonatomic) BOOL wantsPriorityOverSystemBehavior;
@property(nonatomic) BOOL allowsAutomaticLocalization;
@property(nonatomic) BOOL allowsAutomaticMirroring;
+ (instancetype)commandWithTitle:(NSString *)title image:(nullable UIImage *)image action:(SEL)action input:(NSString *)input
                   modifierFlags:(UIKeyModifierFlags)modifierFlags propertyList:(nullable id)propertyList NS_REFINED_FOR_SWIFT;
+ (instancetype)commandWithTitle:(NSString *)title image:(nullable UIImage *)image action:(SEL)action input:(NSString *)input
                   modifierFlags:(UIKeyModifierFlags)modifierFlags propertyList:(nullable id)propertyList
                      alternates:(NSArray<UICommandAlternate *> *)alternates NS_REFINED_FOR_SWIFT;
+ (instancetype)keyCommandWithInput:(NSString *)input
                      modifierFlags:(UIKeyModifierFlags)modifierFlags
                             action:(SEL)action;
+ (instancetype)keyCommandWithInput:(NSString *)input modifierFlags:(UIKeyModifierFlags)modifierFlags action:(SEL)action
               discoverabilityTitle:(NSString *)discoverabilityTitle;
@end
@interface UIViewController (UIKeyCommand)
@property(nonatomic, readonly) BOOL performsActionsWhilePresentingModally;
- (void)addKeyCommand:(UIKeyCommand *)keyCommand;
- (void)removeKeyCommand:(UIKeyCommand *)keyCommand;
@end
NS_ASSUME_NONNULL_END
#endif
