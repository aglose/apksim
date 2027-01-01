#ifndef APX_UIWINDOWSCENEACTIVATION_H
#define APX_UIWINDOWSCENEACTIVATION_H
// What an app says about the window scenes it wants, and about the one that it has. An app has one scene here, as on
// an iPhone: a request for another one is answered with an error.
#import <UIKit/UIInteraction.h>
#import <UIKit/UIMenu.h>
#import <UIKit/UISceneSession.h>
#import <UIKit/UIViewController.h>
#import <UIKit/UIWindowScene.h>
NS_ASSUME_NONNULL_BEGIN
@class UITargetedPreview, UIGestureRecognizer, UIAlertAction, UISceneAccessoryRegistration;

UIKIT_EXTERN NSErrorDomain const UISceneErrorDomain;
typedef NS_ERROR_ENUM(UISceneErrorDomain, UISceneErrorCode) {
  UISceneErrorCodeMultipleScenesNotSupported,
  UISceneErrorCodeRequestDenied,
  UISceneErrorCodeGeometryRequestUnsupported = 100,
  UISceneErrorCodeGeometryRequestDenied
} NS_SWIFT_NAME(UISceneError);

// ---- Requests ----
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UISceneSessionActivationRequest : NSObject <NSCopying>
+ (instancetype)request;
+ (instancetype)requestWithRole:(UISceneSessionRole)role;
+ (instancetype)requestWithSession:(UISceneSession *)session;
@property(nonatomic, readonly) UISceneSessionRole role;
@property(nonatomic, readonly, nullable) UISceneSession *session;
@property(nonatomic, strong, nullable) NSUserActivity *userActivity;
@property(nonatomic, copy, nullable) UISceneActivationRequestOptions *options;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
@interface UIApplication (UISceneSessionActivationRequest)
- (void)activateSceneSessionForRequest:(UISceneSessionActivationRequest *)request
                          errorHandler:(void (^_Nullable)(NSError *error))errorHandler NS_REFINED_FOR_SWIFT;
@end
NS_SWIFT_UI_ACTOR
@interface UISceneDestructionRequestOptions : NSObject
@end
typedef NS_ENUM(NSInteger, UIWindowSceneDismissalAnimation) {
  UIWindowSceneDismissalAnimationStandard = 1,
  UIWindowSceneDismissalAnimationCommit,
  UIWindowSceneDismissalAnimationDecline
} NS_SWIFT_NAME(UIWindowScene.DismissalAnimation);
NS_SWIFT_UI_ACTOR
@interface UIWindowSceneDestructionRequestOptions : UISceneDestructionRequestOptions
@property(nonatomic) UIWindowSceneDismissalAnimation windowDismissalAnimation;
@end

NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIWindowScenePlacement : NSObject <NSCopying>
@property(nonatomic, readonly, nullable) UISceneSession *_apxSession;  // the one it is over, or takes the place of
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIWindowSceneStandardPlacement : UIWindowScenePlacement
+ (instancetype)standardPlacement NS_SWIFT_NAME(standard());
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIWindowSceneProminentPlacement : UIWindowScenePlacement
+ (instancetype)prominentPlacement NS_SWIFT_NAME(prominent());
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIWindowScenePushPlacement : UIWindowScenePlacement
+ (instancetype)placementTargetingSceneSession:(UISceneSession *)sceneSession;
@end
NS_SWIFT_UI_ACTOR NS_REFINED_FOR_SWIFT
@interface UIWindowSceneReplacePlacement : UIWindowScenePlacement
+ (instancetype)placementToReplaceSceneSession:(UISceneSession *)sceneSession;
@end
typedef NS_ENUM(NSUInteger, UIWindowScenePresentationStyle) {
  UIWindowScenePresentationStyleAutomatic,
  UIWindowScenePresentationStyleStandard,
  UIWindowScenePresentationStyleProminent
} NS_SWIFT_NAME(UIWindowScene.PresentationStyle);
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWindowScene.ActivationRequestOptions)
@interface UIWindowSceneActivationRequestOptions : UISceneActivationRequestOptions
@property(nonatomic) UIWindowScenePresentationStyle preferredPresentationStyle;
@property(nonatomic, copy, nullable) UIWindowScenePlacement *placement NS_REFINED_FOR_SWIFT;
@end

NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWindowScene.ActivationConfiguration)
@interface UIWindowSceneActivationConfiguration : NSObject
- (instancetype)initWithUserActivity:(NSUserActivity *)userActivity NS_DESIGNATED_INITIALIZER NS_REFINED_FOR_SWIFT;
@property(nonatomic, strong, readonly) NSUserActivity *userActivity;
@property(nonatomic, strong, nullable) UIWindowSceneActivationRequestOptions *options;
@property(nonatomic, strong, nullable) UITargetedPreview *preview;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
@class UIWindowSceneActivationAction, UIWindowSceneActivationInteraction;
typedef UIWindowSceneActivationConfiguration *_Nullable (^UIWindowSceneActivationActionConfigurationProvider)(
    __kindof UIWindowSceneActivationAction *action) NS_SWIFT_NAME(UIWindowSceneActivationAction.ConfigurationProvider);
// In a menu its alternate action takes its place, for there is one window; without one it is not shown.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWindowScene.ActivationAction)
@interface UIWindowSceneActivationAction : UIAction
+ (instancetype)actionWithIdentifier:(nullable UIActionIdentifier)identifier
                     alternateAction:(nullable UIAction *)alternateAction
               configurationProvider:(UIWindowSceneActivationActionConfigurationProvider)configurationProvider
    NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy, null_resettable) NSString *title;
@end
typedef UIWindowSceneActivationConfiguration *_Nullable (^UIWindowSceneActivationInteractionConfigurationProvider)(
    UIWindowSceneActivationInteraction *interaction, CGPoint location)
    NS_SWIFT_NAME(UIWindowSceneActivationInteraction.ConfigurationProvider);
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIWindowScene.ActivationInteraction)
@interface UIWindowSceneActivationInteraction : NSObject <UIInteraction>
- (instancetype)initWithConfigurationProvider:
                    (UIWindowSceneActivationInteractionConfigurationProvider)configurationProvider
                                 errorHandler:(void (^)(NSError *error))errorHandler NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
// For windows that move: nothing begins here.
NS_SWIFT_UI_ACTOR
@interface UIWindowSceneDragInteraction : NSObject <UIInteraction>
@property(nonatomic, readonly) UIGestureRecognizer *gestureForFailureRelationships;
@end

// ---- Accessories: scenes on another display, of which there is none ----
NS_SWIFT_UI_ACTOR
@interface UISceneAccessory : NSObject
+ (instancetype)cameraCaptureSceneAccessoryWithConfiguration:(UISceneConfiguration *)sceneConfiguration
    NS_SWIFT_NAME(cameraCapture(sceneConfiguration:));
+ (instancetype)cameraCaptureSceneAccessoryWithConfiguration:(UISceneConfiguration *)sceneConfiguration
                                                    userInfo:(nullable id)userInfo
    NS_SWIFT_NAME(cameraCapture(sceneConfiguration:userInfo:));
+ (instancetype)externalNonInteractiveSceneAccessoryWithConfiguration:(UISceneConfiguration *)sceneConfiguration
    NS_SWIFT_NAME(externalNonInteractive(sceneConfiguration:));
+ (instancetype)externalNonInteractiveSceneAccessoryWithConfiguration:(UISceneConfiguration *)sceneConfiguration
                                                             userInfo:(nullable id)userInfo
    NS_SWIFT_NAME(externalNonInteractive(sceneConfiguration:userInfo:));
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UISceneAccessoryRegistration : NSObject
@property(nonatomic, readonly, getter=isAvailable) BOOL available;
@property(nonatomic, getter=isEnabled) BOOL enabled;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
@interface UIViewController (UISceneAccessory)
- (UISceneAccessoryRegistration *)registerSceneAccessory:(UISceneAccessory *)accessory;
- (void)unregisterSceneAccessory:(UISceneAccessoryRegistration *)registration;
@end
NS_ASSUME_NONNULL_END
#endif
