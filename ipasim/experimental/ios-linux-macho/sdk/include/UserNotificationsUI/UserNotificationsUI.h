#ifndef APX_USERNOTIFICATIONSUI_H
#define APX_USERNOTIFICATIONSUI_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, UNNotificationContentExtensionMediaPlayPauseButtonType) {
  UNNotificationContentExtensionMediaPlayPauseButtonTypeNone,
  UNNotificationContentExtensionMediaPlayPauseButtonTypeDefault,
  UNNotificationContentExtensionMediaPlayPauseButtonTypeOverlay,
};
typedef NS_ENUM(NSUInteger, UNNotificationContentExtensionResponseOption) {
  UNNotificationContentExtensionResponseOptionDoNotDismiss,
  UNNotificationContentExtensionResponseOptionDismiss,
  UNNotificationContentExtensionResponseOptionDismissAndForwardAction,
};
// What the view controller of a notification content extension conforms to.
@protocol UNNotificationContentExtension <NSObject>
- (void)didReceiveNotification:(UNNotification *)notification;
@optional
- (void)didReceiveNotificationResponse:(UNNotificationResponse *)response
                     completionHandler:(void (^)(UNNotificationContentExtensionResponseOption option))completion;
@property (nonatomic, readonly, assign) UNNotificationContentExtensionMediaPlayPauseButtonType mediaPlayPauseButtonType;
@property (nonatomic, readonly, assign) CGRect mediaPlayPauseButtonFrame;  // in the controller's view
@property (nonatomic, readonly, copy) UIColor *mediaPlayPauseButtonTintColor;
- (void)mediaPlay;
- (void)mediaPause;
@end
@interface NSExtensionContext (UNNotificationContentExtension)
@property (nonatomic, copy) NSArray<UNNotificationAction *> *notificationActions;
- (void)performNotificationDefaultAction;
- (void)dismissNotificationContentExtension;
- (void)mediaPlayingStarted;
- (void)mediaPlayingPaused;
@end
NS_ASSUME_NONNULL_END
#endif
