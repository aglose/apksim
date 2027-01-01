#ifndef APX_UIAPPLICATION_H
#define APX_UIAPPLICATION_H
#import <Foundation/Foundation.h>
#import <UIKit/UIDevice.h>
#import <UIKit/UIInterface.h>
#import <UIKit/UIResponder.h>
NS_ASSUME_NONNULL_BEGIN
@class UIWindow, UIView, UIViewController, UIApplication, UIScene, UISceneSession, UISceneConfiguration,
    UISceneConnectionOptions, UISceneActivationRequestOptions, UISceneDestructionRequestOptions, UIApplicationShortcutItem,
    UIUserNotificationSettings, UILocalNotification;
@protocol UIApplicationDelegate;
typedef NS_ENUM(NSInteger, UIApplicationState) {
  UIApplicationStateActive, UIApplicationStateInactive, UIApplicationStateBackground
} NS_SWIFT_NAME(UIApplication.State);
typedef NS_ENUM(NSInteger, UIBackgroundRefreshStatus) {
  UIBackgroundRefreshStatusRestricted, UIBackgroundRefreshStatusDenied, UIBackgroundRefreshStatusAvailable
};
typedef NS_ENUM(NSUInteger, UIBackgroundFetchResult) {
  UIBackgroundFetchResultNewData, UIBackgroundFetchResultNoData, UIBackgroundFetchResultFailed
};
typedef NSUInteger UIBackgroundTaskIdentifier NS_TYPED_ENUM;
typedef NSString *UIApplicationLaunchOptionsKey NS_TYPED_ENUM NS_SWIFT_NAME(UIApplication.LaunchOptionsKey);
typedef NSString *UIApplicationOpenURLOptionsKey NS_TYPED_ENUM NS_SWIFT_NAME(UIApplication.OpenURLOptionsKey);
typedef NSString *UIApplicationOpenExternalURLOptionsKey NS_TYPED_ENUM NS_SWIFT_NAME(UIApplication.OpenExternalURLOptionsKey);
typedef NSString *UIApplicationExtensionPointIdentifier NS_TYPED_ENUM NS_SWIFT_NAME(UIApplication.ExtensionPointIdentifier);
UIKIT_EXTERN const UIBackgroundTaskIdentifier UIBackgroundTaskInvalid;
UIKIT_EXTERN const NSTimeInterval UIMinimumKeepAliveTimeout NS_SWIFT_NAME(UIApplication.minimumKeepAliveTimeout);
UIKIT_EXTERN const NSTimeInterval UIApplicationBackgroundFetchIntervalMinimum NS_SWIFT_NAME(UIApplication.backgroundFetchIntervalMinimum);
UIKIT_EXTERN const NSTimeInterval UIApplicationBackgroundFetchIntervalNever NS_SWIFT_NAME(UIApplication.backgroundFetchIntervalNever);

@protocol UIUserActivityRestoring <NSObject>
- (void)restoreUserActivityState:(NSUserActivity *)activity;
@end
@interface UIResponder (UIUserActivityRestoring) <UIUserActivityRestoring>
@end

typedef NS_OPTIONS(NSUInteger, UIRemoteNotificationType) {
  UIRemoteNotificationTypeNone = 0, UIRemoteNotificationTypeBadge = 1 << 0, UIRemoteNotificationTypeSound = 1 << 1,
  UIRemoteNotificationTypeAlert = 1 << 2, UIRemoteNotificationTypeNewsstandContentAvailability = 1 << 3,
};
NS_SWIFT_UI_ACTOR
@interface UIApplication : UIResponder
@property(class, nonatomic, readonly) UIApplication *sharedApplication;
@property(nonatomic, assign, nullable) id<UIApplicationDelegate> delegate;
- (void)beginIgnoringInteractionEvents;
- (void)endIgnoringInteractionEvents;
@property(nonatomic, readonly, getter=isIgnoringInteractionEvents) BOOL ignoringInteractionEvents;
@property(nonatomic, getter=isIdleTimerDisabled) BOOL idleTimerDisabled;
- (BOOL)openURL:(NSURL *)url;
- (BOOL)canOpenURL:(NSURL *)url;
- (void)openURL:(NSURL *)url
              options:(NSDictionary<UIApplicationOpenExternalURLOptionsKey, id> *)options
    completionHandler:(void (^_Nullable)(BOOL success))completion;
- (void)sendEvent:(UIEvent *)event;
@property(nonatomic, readonly, nullable) UIWindow *keyWindow;
@property(nonatomic, readonly) NSArray<__kindof UIWindow *> *windows;
- (BOOL)sendAction:(SEL)action to:(nullable id)target from:(nullable id)sender forEvent:(nullable UIEvent *)event;
@property(nonatomic, getter=isNetworkActivityIndicatorVisible) BOOL networkActivityIndicatorVisible;
@property(nonatomic) UIStatusBarStyle statusBarStyle;
- (void)setStatusBarStyle:(UIStatusBarStyle)statusBarStyle animated:(BOOL)animated;
@property(nonatomic, getter=isStatusBarHidden) BOOL statusBarHidden;
- (void)setStatusBarHidden:(BOOL)hidden withAnimation:(UIStatusBarAnimation)animation;
@property(nonatomic) UIInterfaceOrientation statusBarOrientation;
- (void)setStatusBarOrientation:(UIInterfaceOrientation)interfaceOrientation animated:(BOOL)animated;
- (UIInterfaceOrientationMask)supportedInterfaceOrientationsForWindow:(nullable UIWindow *)window;
@property(nonatomic, readonly) NSTimeInterval statusBarOrientationAnimationDuration;
@property(nonatomic, readonly) CGRect statusBarFrame;
@property(nonatomic) NSInteger applicationIconBadgeNumber;
@property(nonatomic) BOOL applicationSupportsShakeToEdit;
@property(nonatomic, readonly) UIApplicationState applicationState;
@property(nonatomic, readonly) NSTimeInterval backgroundTimeRemaining;
- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithExpirationHandler:(void (^_Nullable)(void))handler;
- (UIBackgroundTaskIdentifier)beginBackgroundTaskWithName:(nullable NSString *)taskName
                                        expirationHandler:(void (^_Nullable)(void))handler;
- (void)endBackgroundTask:(UIBackgroundTaskIdentifier)identifier;
- (void)setMinimumBackgroundFetchInterval:(NSTimeInterval)minimumBackgroundFetchInterval;
@property(nonatomic, readonly) UIBackgroundRefreshStatus backgroundRefreshStatus;
@property(nonatomic, readonly, getter=isProtectedDataAvailable) BOOL protectedDataAvailable;
@property(nonatomic, readonly) UIUserInterfaceLayoutDirection userInterfaceLayoutDirection;
@property(nonatomic, readonly) NSString *preferredContentSizeCategory;
@property(nonatomic, readonly) NSSet<UIScene *> *connectedScenes;
@property(nonatomic, readonly) NSSet<UISceneSession *> *openSessions;
@property(nonatomic, readonly) BOOL supportsMultipleScenes;
- (void)requestSceneSessionActivation:(nullable UISceneSession *)sceneSession
                         userActivity:(nullable NSUserActivity *)userActivity
                              options:(nullable UISceneActivationRequestOptions *)options
                         errorHandler:(void (^_Nullable)(NSError *error))errorHandler;
- (void)requestSceneSessionDestruction:(UISceneSession *)sceneSession
                               options:(nullable UISceneDestructionRequestOptions *)options
                          errorHandler:(void (^_Nullable)(NSError *error))errorHandler;
- (void)requestSceneSessionRefresh:(UISceneSession *)sceneSession;
- (void)registerForRemoteNotifications;
- (void)unregisterForRemoteNotifications;
@property(nonatomic, readonly, getter=isRegisteredForRemoteNotifications) BOOL registeredForRemoteNotifications;
- (void)beginReceivingRemoteControlEvents;
- (void)endReceivingRemoteControlEvents;
@property(nonatomic, copy, nullable) NSArray<UIApplicationShortcutItem *> *shortcutItems;
@property(nonatomic, readonly) BOOL supportsAlternateIcons;
- (void)setAlternateIconName:(nullable NSString *)alternateIconName
           completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
@property(nonatomic, readonly, nullable) NSString *alternateIconName;
@end
@interface UIApplication (UIUserNotificationSettings)
- (void)registerUserNotificationSettings:(UIUserNotificationSettings *)notificationSettings;
@property(nonatomic, readonly, nullable) UIUserNotificationSettings *currentUserNotificationSettings;
- (void)registerForRemoteNotificationTypes:(UIRemoteNotificationType)types;
@property(nonatomic, readonly) UIRemoteNotificationType enabledRemoteNotificationTypes;
@end

NS_SWIFT_UI_ACTOR
@protocol UIApplicationDelegate <NSObject>
@optional
- (void)applicationDidFinishLaunching:(UIApplication *)application;
- (BOOL)application:(UIApplication *)application
    willFinishLaunchingWithOptions:(nullable NSDictionary<UIApplicationLaunchOptionsKey, id> *)launchOptions;
- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(nullable NSDictionary<UIApplicationLaunchOptionsKey, id> *)launchOptions;
- (void)applicationDidBecomeActive:(UIApplication *)application;
- (void)applicationWillResignActive:(UIApplication *)application;
- (BOOL)application:(UIApplication *)application handleOpenURL:(NSURL *)url;
- (BOOL)application:(UIApplication *)application
              openURL:(NSURL *)url
    sourceApplication:(nullable NSString *)sourceApplication
           annotation:(id)annotation;
- (BOOL)application:(UIApplication *)app
            openURL:(NSURL *)url
            options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options;
- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application;
- (void)applicationWillTerminate:(UIApplication *)application;
- (void)applicationSignificantTimeChange:(UIApplication *)application;
- (void)application:(UIApplication *)application
    didRegisterForRemoteNotificationsWithDeviceToken:(NSData *)deviceToken;
- (void)application:(UIApplication *)application didFailToRegisterForRemoteNotificationsWithError:(NSError *)error;
- (void)application:(UIApplication *)application
    didRegisterUserNotificationSettings:(UIUserNotificationSettings *)notificationSettings;
- (void)application:(UIApplication *)application didReceiveLocalNotification:(UILocalNotification *)notification;
- (void)application:(UIApplication *)application
    handleActionWithIdentifier:(nullable NSString *)identifier
          forLocalNotification:(UILocalNotification *)notification
             completionHandler:(void (^)(void))completionHandler;
- (void)application:(UIApplication *)application
    handleActionWithIdentifier:(nullable NSString *)identifier
          forLocalNotification:(UILocalNotification *)notification
              withResponseInfo:(NSDictionary *)responseInfo
             completionHandler:(void (^)(void))completionHandler;
- (void)application:(UIApplication *)application didReceiveRemoteNotification:(NSDictionary *)userInfo;
- (void)application:(UIApplication *)application
    didReceiveRemoteNotification:(NSDictionary *)userInfo
          fetchCompletionHandler:(void (^)(UIBackgroundFetchResult result))completionHandler;
- (void)application:(UIApplication *)application
    performFetchWithCompletionHandler:(void (^)(UIBackgroundFetchResult result))completionHandler;
- (void)application:(UIApplication *)application
    performActionForShortcutItem:(UIApplicationShortcutItem *)shortcutItem
               completionHandler:(void (^)(BOOL succeeded))completionHandler;
- (void)application:(UIApplication *)application
    handleEventsForBackgroundURLSession:(NSString *)identifier
                      completionHandler:(void (^)(void))completionHandler;
- (void)applicationDidEnterBackground:(UIApplication *)application;
- (void)applicationWillEnterForeground:(UIApplication *)application;
- (void)applicationProtectedDataWillBecomeUnavailable:(UIApplication *)application;
- (void)applicationProtectedDataDidBecomeAvailable:(UIApplication *)application;
@property(nonatomic, strong, nullable) UIWindow *window;
- (UIInterfaceOrientationMask)application:(UIApplication *)application
    supportedInterfaceOrientationsForWindow:(nullable UIWindow *)window;
- (BOOL)application:(UIApplication *)application
    shouldAllowExtensionPointIdentifier:(UIApplicationExtensionPointIdentifier)extensionPointIdentifier;
- (BOOL)application:(UIApplication *)application shouldSaveSecureApplicationState:(NSCoder *)coder;
- (BOOL)application:(UIApplication *)application shouldRestoreSecureApplicationState:(NSCoder *)coder;
- (BOOL)application:(UIApplication *)application shouldSaveApplicationState:(NSCoder *)coder;
- (BOOL)application:(UIApplication *)application shouldRestoreApplicationState:(NSCoder *)coder;
- (nullable UIViewController *)application:(UIApplication *)application
    viewControllerWithRestorationIdentifierPath:(NSArray<NSString *> *)identifierComponents
                                          coder:(NSCoder *)coder;
- (void)application:(UIApplication *)application willEncodeRestorableStateWithCoder:(NSCoder *)coder;
- (void)application:(UIApplication *)application didDecodeRestorableStateWithCoder:(NSCoder *)coder;
- (BOOL)application:(UIApplication *)application willContinueUserActivityWithType:(NSString *)userActivityType;
- (BOOL)application:(UIApplication *)application
    continueUserActivity:(NSUserActivity *)userActivity
      restorationHandler:(void (^)(NSArray<id<UIUserActivityRestoring>> *_Nullable restorableObjects))restorationHandler;
- (void)application:(UIApplication *)application
    didFailToContinueUserActivityWithType:(NSString *)userActivityType
                                    error:(NSError *)error;
- (void)application:(UIApplication *)application didUpdateUserActivity:(NSUserActivity *)userActivity;
- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                                   options:(UISceneConnectionOptions *)options;
- (void)application:(UIApplication *)application
    didDiscardSceneSessions:(NSSet<UISceneSession *> *)sceneSessions;
@end

UIKIT_EXTERN int UIApplicationMain(int argc, char *_Nullable argv[_Nonnull], NSString *_Nullable principalClassName, NSString *_Nullable delegateClassName);
UIKIT_EXTERN NSRunLoopMode const UITrackingRunLoopMode NS_SWIFT_NAME(tracking);
UIKIT_EXTERN NSNotificationName const UIApplicationDidEnterBackgroundNotification
    NS_SWIFT_NAME(UIApplication.didEnterBackgroundNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationWillEnterForegroundNotification
    NS_SWIFT_NAME(UIApplication.willEnterForegroundNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationDidFinishLaunchingNotification
    NS_SWIFT_NAME(UIApplication.didFinishLaunchingNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationDidBecomeActiveNotification NS_SWIFT_NAME(UIApplication.didBecomeActiveNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationWillResignActiveNotification NS_SWIFT_NAME(UIApplication.willResignActiveNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationDidReceiveMemoryWarningNotification
    NS_SWIFT_NAME(UIApplication.didReceiveMemoryWarningNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationWillTerminateNotification NS_SWIFT_NAME(UIApplication.willTerminateNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationSignificantTimeChangeNotification
    NS_SWIFT_NAME(UIApplication.significantTimeChangeNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationWillChangeStatusBarOrientationNotification
    NS_SWIFT_NAME(UIApplication.willChangeStatusBarOrientationNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationDidChangeStatusBarOrientationNotification
    NS_SWIFT_NAME(UIApplication.didChangeStatusBarOrientationNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationWillChangeStatusBarFrameNotification
    NS_SWIFT_NAME(UIApplication.willChangeStatusBarFrameNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationDidChangeStatusBarFrameNotification
    NS_SWIFT_NAME(UIApplication.didChangeStatusBarFrameNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationBackgroundRefreshStatusDidChangeNotification
    NS_SWIFT_NAME(UIApplication.backgroundRefreshStatusDidChangeNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationProtectedDataWillBecomeUnavailable
    NS_SWIFT_NAME(UIApplication.protectedDataWillBecomeUnavailableNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationProtectedDataDidBecomeAvailable
    NS_SWIFT_NAME(UIApplication.protectedDataDidBecomeAvailableNotification);
UIKIT_EXTERN NSNotificationName const UIApplicationUserDidTakeScreenshotNotification
    NS_SWIFT_NAME(UIApplication.userDidTakeScreenshotNotification);
UIKIT_EXTERN NSString *const UIApplicationStatusBarOrientationUserInfoKey NS_SWIFT_NAME(UIApplication.statusBarOrientationUserInfoKey);
UIKIT_EXTERN NSString *const UIApplicationStatusBarFrameUserInfoKey NS_SWIFT_NAME(UIApplication.statusBarFrameUserInfoKey);
UIKIT_EXTERN UIApplicationLaunchOptionsKey const UIApplicationLaunchOptionsURLKey NS_SWIFT_NAME(url);
UIKIT_EXTERN UIApplicationLaunchOptionsKey const UIApplicationLaunchOptionsSourceApplicationKey NS_SWIFT_NAME(sourceApplication);
UIKIT_EXTERN UIApplicationLaunchOptionsKey const UIApplicationLaunchOptionsRemoteNotificationKey NS_SWIFT_NAME(remoteNotification);
UIKIT_EXTERN UIApplicationLaunchOptionsKey const UIApplicationLaunchOptionsLocalNotificationKey NS_SWIFT_NAME(localNotification);
UIKIT_EXTERN UIApplicationLaunchOptionsKey const UIApplicationLaunchOptionsAnnotationKey NS_SWIFT_NAME(annotation);
UIKIT_EXTERN UIApplicationLaunchOptionsKey const UIApplicationLaunchOptionsLocationKey NS_SWIFT_NAME(location);
UIKIT_EXTERN UIApplicationLaunchOptionsKey const UIApplicationLaunchOptionsShortcutItemKey NS_SWIFT_NAME(shortcutItem);
UIKIT_EXTERN UIApplicationLaunchOptionsKey const UIApplicationLaunchOptionsUserActivityDictionaryKey NS_SWIFT_NAME(userActivityDictionary);
UIKIT_EXTERN UIApplicationLaunchOptionsKey const UIApplicationLaunchOptionsUserActivityTypeKey NS_SWIFT_NAME(userActivityType);
UIKIT_EXTERN NSString *const UIApplicationOpenSettingsURLString NS_SWIFT_NAME(UIApplication.openSettingsURLString);
UIKIT_EXTERN NSString *const UIApplicationOpenNotificationSettingsURLString NS_SWIFT_NAME(UIApplication.openNotificationSettingsURLString);
UIKIT_EXTERN UIApplicationOpenURLOptionsKey const UIApplicationOpenURLOptionsSourceApplicationKey NS_SWIFT_NAME(sourceApplication);
UIKIT_EXTERN UIApplicationOpenURLOptionsKey const UIApplicationOpenURLOptionsAnnotationKey NS_SWIFT_NAME(annotation);
UIKIT_EXTERN UIApplicationOpenURLOptionsKey const UIApplicationOpenURLOptionsOpenInPlaceKey NS_SWIFT_NAME(openInPlace);
UIKIT_EXTERN UIApplicationOpenExternalURLOptionsKey const UIApplicationOpenURLOptionUniversalLinksOnly NS_SWIFT_NAME(universalLinksOnly);
UIKIT_EXTERN UIApplicationExtensionPointIdentifier const UIApplicationKeyboardExtensionPointIdentifier NS_SWIFT_NAME(keyboard);

typedef NS_ENUM(NSInteger, UIApplicationShortcutIconType) {
  UIApplicationShortcutIconTypeCompose, UIApplicationShortcutIconTypePlay, UIApplicationShortcutIconTypePause,
  UIApplicationShortcutIconTypeAdd, UIApplicationShortcutIconTypeLocation, UIApplicationShortcutIconTypeSearch,
  UIApplicationShortcutIconTypeShare, UIApplicationShortcutIconTypeProhibit, UIApplicationShortcutIconTypeContact,
  UIApplicationShortcutIconTypeHome, UIApplicationShortcutIconTypeMarkLocation, UIApplicationShortcutIconTypeFavorite,
  UIApplicationShortcutIconTypeLove, UIApplicationShortcutIconTypeCloud, UIApplicationShortcutIconTypeInvitation,
  UIApplicationShortcutIconTypeConfirmation, UIApplicationShortcutIconTypeMail, UIApplicationShortcutIconTypeMessage,
  UIApplicationShortcutIconTypeDate, UIApplicationShortcutIconTypeTime, UIApplicationShortcutIconTypeCapturePhoto,
  UIApplicationShortcutIconTypeCaptureVideo, UIApplicationShortcutIconTypeTask, UIApplicationShortcutIconTypeTaskCompleted,
  UIApplicationShortcutIconTypeAlarm, UIApplicationShortcutIconTypeBookmark, UIApplicationShortcutIconTypeShuffle,
  UIApplicationShortcutIconTypeAudio, UIApplicationShortcutIconTypeUpdate
} NS_SWIFT_NAME(UIApplicationShortcutIcon.IconType);
NS_SWIFT_UI_ACTOR
@interface UIApplicationShortcutIcon : NSObject <NSCopying>
+ (instancetype)iconWithType:(UIApplicationShortcutIconType)type;
+ (instancetype)iconWithTemplateImageName:(NSString *)templateImageName;
+ (instancetype)iconWithSystemImageName:(NSString *)systemImageName;
@end
NS_SWIFT_UI_ACTOR
@interface UIApplicationShortcutItem : NSObject <NSCopying>
- (instancetype)initWithType:(NSString *)type
              localizedTitle:(NSString *)localizedTitle
           localizedSubtitle:(nullable NSString *)localizedSubtitle
                        icon:(nullable UIApplicationShortcutIcon *)icon
                    userInfo:(NSDictionary<NSString *, id<NSSecureCoding>> *_Nullable)userInfo;
- (instancetype)initWithType:(NSString *)type localizedTitle:(NSString *)localizedTitle;
@property(nonatomic, copy, readonly) NSString *type;
@property(nonatomic, copy, readonly) NSString *localizedTitle;
@property(nonatomic, copy, readonly, nullable) NSString *localizedSubtitle;
@property(nonatomic, copy, readonly, nullable) UIApplicationShortcutIcon *icon;
@property(nonatomic, copy, readonly, nullable) NSDictionary<NSString *, id<NSSecureCoding>> *userInfo;
@property(nonatomic, copy, readonly, nullable) id targetContentIdentifier;
@end
NS_SWIFT_UI_ACTOR
@interface UIMutableApplicationShortcutItem : UIApplicationShortcutItem
@property(nonatomic, copy) NSString *type;
@property(nonatomic, copy) NSString *localizedTitle;
@property(nonatomic, copy, nullable) NSString *localizedSubtitle;
@property(nonatomic, copy, nullable) UIApplicationShortcutIcon *icon;
@property(nonatomic, copy, nullable) NSDictionary<NSString *, id<NSSecureCoding>> *userInfo;
@property(nonatomic, copy, nullable) id targetContentIdentifier;
@end
NS_ASSUME_NONNULL_END
#endif
