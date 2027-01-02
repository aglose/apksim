#ifndef APX_INTENTSUI_H
#define APX_INTENTSUI_H
#import <UIKit/UIKit.h>
#import <Intents/Intents.h>
NS_ASSUME_NONNULL_BEGIN
@class INUIAddVoiceShortcutViewController, INUIEditVoiceShortcutViewController, INUIAddVoiceShortcutButton;

NS_SWIFT_UI_ACTOR
@protocol INUIAddVoiceShortcutViewControllerDelegate <NSObject>
- (void)addVoiceShortcutViewController:(INUIAddVoiceShortcutViewController *)controller
            didFinishWithVoiceShortcut:(nullable INVoiceShortcut *)voiceShortcut error:(nullable NSError *)error;
- (void)addVoiceShortcutViewControllerDidCancel:(INUIAddVoiceShortcutViewController *)controller;
@end
NS_SWIFT_UI_ACTOR
@interface INUIAddVoiceShortcutViewController : UIViewController
- (instancetype)initWithShortcut:(INShortcut *)shortcut;
@property(nonatomic, weak, nullable) id<INUIAddVoiceShortcutViewControllerDelegate> delegate;
@end

NS_SWIFT_UI_ACTOR
@protocol INUIEditVoiceShortcutViewControllerDelegate <NSObject>
- (void)editVoiceShortcutViewController:(INUIEditVoiceShortcutViewController *)controller
                 didUpdateVoiceShortcut:(nullable INVoiceShortcut *)voiceShortcut error:(nullable NSError *)error;
- (void)editVoiceShortcutViewController:(INUIEditVoiceShortcutViewController *)controller
    didDeleteVoiceShortcutWithIdentifier:(NSUUID *)deletedVoiceShortcutIdentifier;
- (void)editVoiceShortcutViewControllerDidCancel:(INUIEditVoiceShortcutViewController *)controller;
@end
NS_SWIFT_UI_ACTOR
@interface INUIEditVoiceShortcutViewController : UIViewController
- (instancetype)initWithVoiceShortcut:(INVoiceShortcut *)voiceShortcut;
@property(nonatomic, weak, nullable) id<INUIEditVoiceShortcutViewControllerDelegate> delegate;
@end

typedef NS_ENUM(NSUInteger, INUIAddVoiceShortcutButtonStyle) {
  INUIAddVoiceShortcutButtonStyleWhite, INUIAddVoiceShortcutButtonStyleWhiteOutline, INUIAddVoiceShortcutButtonStyleBlack,
  INUIAddVoiceShortcutButtonStyleBlackOutline, INUIAddVoiceShortcutButtonStyleAutomatic, INUIAddVoiceShortcutButtonStyleAutomaticOutline
};
NS_SWIFT_UI_ACTOR
@protocol INUIAddVoiceShortcutButtonDelegate <NSObject>
- (void)presentAddVoiceShortcutViewController:(INUIAddVoiceShortcutViewController *)addVoiceShortcutViewController
                  forAddVoiceShortcutButton:(INUIAddVoiceShortcutButton *)addVoiceShortcutButton
    NS_SWIFT_NAME(present(_:for:));
- (void)presentEditVoiceShortcutViewController:(INUIEditVoiceShortcutViewController *)editVoiceShortcutViewController
                   forAddVoiceShortcutButton:(INUIAddVoiceShortcutButton *)addVoiceShortcutButton
    NS_SWIFT_NAME(present(_:for:));
@end
NS_SWIFT_UI_ACTOR
@interface INUIAddVoiceShortcutButton : UIButton
- (instancetype)initWithStyle:(INUIAddVoiceShortcutButtonStyle)style;
@property(nonatomic) INUIAddVoiceShortcutButtonStyle style;
- (void)setStyle:(INUIAddVoiceShortcutButtonStyle)style;
@property(nonatomic, weak, nullable) id<INUIAddVoiceShortcutButtonDelegate> delegate;
@property(nonatomic, strong, nullable) INShortcut *shortcut;
@property(nonatomic) CGFloat cornerRadius;
@end

// Of an extension that draws a part of Siri or Maps: neither is here to show it.
typedef NS_ENUM(NSUInteger, INUIHostedViewContext) { INUIHostedViewContextSiriSnippet, INUIHostedViewContextMapsCard };
typedef NS_ENUM(NSUInteger, INUIInteractiveBehavior) {
  INUIInteractiveBehaviorNone, INUIInteractiveBehaviorNextView, INUIInteractiveBehaviorLaunch, INUIInteractiveBehaviorGenericAction
};
NS_SWIFT_UI_ACTOR
@protocol INUIHostedViewControlling <NSObject>
@optional
- (void)configureWithInteraction:(INInteraction *)interaction context:(INUIHostedViewContext)context completion:(void (^)(CGSize desiredSize))completion;
- (void)configureViewForParameters:(NSSet<INParameter *> *)parameters ofInteraction:(INInteraction *)interaction
               interactiveBehavior:(INUIInteractiveBehavior)interactiveBehavior context:(INUIHostedViewContext)context
                        completion:(void (^)(BOOL success, NSSet<INParameter *> *configuredParameters, CGSize desiredSize))completion;
@end
NS_SWIFT_UI_ACTOR
@protocol INUIHostedViewSiriProviding <NSObject>
@optional
@property(readonly, nonatomic) BOOL displaysMap, displaysMessage, displaysPaymentTransaction;
@end
NS_ASSUME_NONNULL_END
#endif
