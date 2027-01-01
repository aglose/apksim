#ifndef APX_UISCENE_H
#define APX_UISCENE_H
#import <UIKit/UIResponder.h>
#import <UIKit/UISceneDefinitions.h>
NS_ASSUME_NONNULL_BEGIN
@class UIScene, UISceneSession, UISceneConnectionOptions, UIOpenURLContext, UISceneActivationConditions, NSUserActivity,
    UISceneOpenExternalURLOptions, UIApplicationShortcutItem;
@protocol UISceneDelegate;
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIScene.OpenExternalURLOptions)
@interface UISceneOpenExternalURLOptions : NSObject
@property(nonatomic) BOOL universalLinksOnly;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIScene.OpenURLOptions)
@interface UISceneOpenURLOptions : NSObject
@property(nonatomic, readonly, nullable) NSString *sourceApplication;
@property(nonatomic, readonly, nullable) id annotation;
@property(nonatomic, readonly) BOOL openInPlace;
@end
NS_SWIFT_UI_ACTOR
@interface UIOpenURLContext : NSObject
@property(nonatomic, readonly, copy) NSURL *URL;
@property(nonatomic, readonly, strong) UISceneOpenURLOptions *options;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIScene.ConnectionOptions)
@interface UISceneConnectionOptions : NSObject
@property(nonatomic, readonly, copy) NSSet<UIOpenURLContext *> *URLContexts;
@property(nonatomic, readonly, nullable) NSString *sourceApplication;
@property(nonatomic, readonly, nullable) NSString *handoffUserActivityType;
@property(nonatomic, readonly, copy) NSSet<NSUserActivity *> *userActivities;
@property(nonatomic, readonly, nullable) id notificationResponse;
@property(nonatomic, readonly, nullable) UIApplicationShortcutItem *shortcutItem;
@end
NS_SWIFT_UI_ACTOR
@interface UISceneActivationConditions : NSObject
@property(nonatomic, copy) NSPredicate *canActivateForTargetContentIdentifierPredicate;
@property(nonatomic, copy) NSPredicate *prefersToActivateForTargetContentIdentifierPredicate;
@end
NS_SWIFT_UI_ACTOR
@interface UISceneDestructionCondition : NSObject
+ (instancetype)systemDisconnection;
+ (instancetype)userInitiatedDismissal;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
// Whether the system asks who the user is before it shows the app: it never does here.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIScene.SystemProtectionManager)
@interface UISceneSystemProtectionManager : NSObject
@property(nonatomic, readonly, getter=isUserAuthenticationEnabled) BOOL userAuthenticationEnabled;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UIScene : UIResponder
- (instancetype)initWithSession:(UISceneSession *)session
              connectionOptions:(UISceneConnectionOptions *)connectionOptions;
@property(nonatomic, readonly) UISceneSession *session;
@property(nonatomic, strong, nullable) id<UISceneDelegate> delegate;
@property(nonatomic, readonly) UISceneActivationState activationState;
- (void)openURL:(NSURL *)url
              options:(nullable UISceneOpenExternalURLOptions *)options
    completionHandler:(void (^_Nullable)(BOOL success))completion;
@property(nonatomic, copy, null_resettable) NSString *title;
@property(nonatomic, copy) NSString *subtitle;
@property(nonatomic, strong) UISceneActivationConditions *activationConditions;
@property(nonatomic, copy) NSSet<UISceneDestructionCondition *> *destructionConditions;
@property(nonatomic, readonly, nullable) UISceneSystemProtectionManager *systemProtectionManager;
@end
NS_SWIFT_UI_ACTOR
@protocol UISceneDelegate <NSObject>
@optional
- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)connectionOptions;
- (void)sceneDidDisconnect:(UIScene *)scene;
- (void)sceneDidBecomeActive:(UIScene *)scene;
- (void)sceneWillResignActive:(UIScene *)scene;
- (void)sceneWillEnterForeground:(UIScene *)scene;
- (void)sceneDidEnterBackground:(UIScene *)scene;
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts;
- (nullable NSUserActivity *)stateRestorationActivityForScene:(UIScene *)scene;
- (void)scene:(UIScene *)scene restoreInteractionStateWithUserActivity:(NSUserActivity *)stateRestorationActivity;
- (void)scene:(UIScene *)scene willContinueUserActivityWithType:(NSString *)userActivityType;
- (void)scene:(UIScene *)scene continueUserActivity:(NSUserActivity *)userActivity;
- (void)scene:(UIScene *)scene
    didFailToContinueUserActivityWithType:(NSString *)userActivityType
                                    error:(NSError *)error;
- (void)scene:(UIScene *)scene didUpdateUserActivity:(NSUserActivity *)userActivity;
@end
UIKIT_EXTERN NSNotificationName const UISceneWillConnectNotification NS_SWIFT_NAME(UIScene.willConnectNotification);
UIKIT_EXTERN NSNotificationName const UISceneDidDisconnectNotification NS_SWIFT_NAME(UIScene.didDisconnectNotification);
UIKIT_EXTERN NSNotificationName const UISceneDidActivateNotification NS_SWIFT_NAME(UIScene.didActivateNotification);
UIKIT_EXTERN NSNotificationName const UISceneWillDeactivateNotification NS_SWIFT_NAME(UIScene.willDeactivateNotification);
UIKIT_EXTERN NSNotificationName const UISceneWillEnterForegroundNotification NS_SWIFT_NAME(UIScene.willEnterForegroundNotification);
UIKIT_EXTERN NSNotificationName const UISceneDidEnterBackgroundNotification NS_SWIFT_NAME(UIScene.didEnterBackgroundNotification);
UIKIT_EXTERN NSNotificationName const UISceneSystemProtectionDidChangeNotification
    NS_SWIFT_NAME(UIScene.systemProtectionDidChangeNotification);
NS_ASSUME_NONNULL_END
#endif
