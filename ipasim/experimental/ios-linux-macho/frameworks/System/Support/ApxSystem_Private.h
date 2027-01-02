// What the smaller frameworks share: permission answers, files in the app's container, alerts of the system.
#ifndef APX_SYSTEM_PRIVATE_H
#define APX_SYSTEM_PRIVATE_H
#import <UIKit/UIKit.h>
#include <os/lock.h>
#include "apx.h"
#include "Foundation_Private.h"

NSString *ApxAppName(void);  // as the system's alerts call the app
NSString *ApxUsage(NSString *key);  // an Info.plist text such as NSCameraUsageDescription, or nil
void ApxOnMain(void (^block)(void));  // always later, never at once

// The numbers of a command: NO unless the whole word is one (and it is finite, or within low...high).
BOOL ApxNumber(NSString *word, double *to);
BOOL ApxInteger(NSString *word, long low, long high, long *to);

// Runs the block on the main thread after that time, unless the token is given to ApxCancel first.
id ApxAfter(double seconds, void (^block)(void));
void ApxCancel(id token);  // any thread, any number of times, nil too

// ---- Files ----
// A property list in <container>/Library/.apksim, which goes away with the app's data.
id ApxStoreRead(NSString *name);
BOOL ApxStoreWrite(NSString *name, id plist);  // nil removes it; NO: what was there still is
// For who keeps a store in memory, from a constructor: import-data puts other files there while it holds the lock, and
// then calls `load`, still under the lock, to read them again.
void ApxStoreKeep(os_unfair_lock *lock, void (*load)(void));
// The files of a ZIP archive by their paths, or nil if it is damaged or too large (1,000 files, 64 MB).
NSDictionary<NSString *, NSData *> *ApxUnzip(NSData *data);

// ---- Permissions ----
// Services: location, camera, microphone, notifications, photos, contacts, calendar, reminders, tracking, motion,
// speech, local-network, health, home, bluetooth; photos-add and calendar-add for the right to add only. One with several questions calls them
// "health/read/TYPE" and so on, and an answer for "health" is one for all of them. The answer: 0 not asked yet, -1 no, 1 yes, others as
// the service defines them. The last of --permissions, a `permission` command and the user's choice in an alert counts.
enum { ApxPermissionThisTime = 3 };  // yes, and the next launch asks again
NSInteger ApxPermission(NSString *service);
void ApxPermissionSet(NSString *service, NSInteger answer);
void ApxPermissionSetAll(NSDictionary<NSString *, NSNumber *> *answers);
void ApxPermissionApply(void);  // takes in what the parameter says, before another command replaces it
// Asks if there is no answer yet. `done` runs on the main thread, later. Info.plist needs a text under usageKey (nil:
// needs none); without it the app ends, as on a device.
void ApxPermissionAsk(NSString *service, NSString *usageKey, NSString *title, NSString *message,
                      NSArray<NSString *> *buttons, NSArray<NSNumber *> *answers, void (^done)(NSInteger answer));
// The usual two buttons.
void ApxPermissionAskSimple(NSString *service, NSString *usageKey, NSString *what, void (^done)(NSInteger answer));

// ---- System windows ----
// Above the app's own windows and never the key window. The app is inactive while a system alert is up.
@interface ApxSystemWindow : UIWindow
@end
void ApxSystemAlert(NSString *title, NSString *message, NSArray<NSString *> *buttons, void (^done)(NSInteger index));

// Fills the view of a controller that stands for a part of the system: a bar with a title and a button on the left, and
// below it `content`, or a text in the middle. Gives what is in the bar.
UINavigationItem *ApxPlaceholder(UIViewController *vc, NSString *title, NSString *button, UIView *content,
                                 NSString *text, void (^press)(void));
@class WKWebView;
// A page as Safari shows it to an app (WebKit/WebEngine.m): the app's own web views and Safari know nothing of each other's cookies. `alone`: nor the last such page.
WKWebView *ApxBrowserView(CGRect frame, BOOL alone);
// Dismisses it if it is presented.
void ApxDismiss(UIViewController *vc);

// App extensions run inside the app here (PassKit/PKProvisioning.m); both for the main thread. The principal object of the first extension whose class
// passes `fits`, kept under `key`, or nil. And: runs the loop until `done` was called, 20 s at most.
id ApxExtensionPrincipal(NSString *key, BOOL (^fits)(Class));
NSBundle *ApxExtensionBundle(NSString *key);  // where that one is from
BOOL ApxExtensionAnswered(void (^ask)(dispatch_block_t done));

char *ApxSpotlightCommand(const char *arguments);  // of `spotlight` (CoreSpotlight/IndexExtensions.m)
char *ApxHealthCommand(const char *arguments);  // the reply of the control command `health` (HealthKit/HKStore.m)
char *ApxBackgroundCommand(int argc, char **argv);  // of `background`, or NULL (BackgroundTasks/BackgroundTasks.m)
char *ApxMediaCommand(int argc, char **argv);    // of `media` (AVFoundation/AVPlayer.m)
char *ApxAudioCommand(int argc, char **argv);    // of `audio` (AVFAudio/Session.m)
char *ApxCallCommand(int argc, char **argv);     // of `call` (CallKit/CXProvider.m)
char *ApxWalletCommand(int argc, char **argv);   // of `wallet` (PassKit/PKProvisioning.m)
char *ApxWatchCommand(int argc, char **argv, const char *raw);  // of `watch` (WatchConnectivity/WatchConnectivity.m)
char *ApxVoIPPush(const char *json);             // of `push voip` (PushKit/PushKit.m)
char *ApxMapCommand(const char *arguments);  // of `map` (MapKit/Places.m)
@class CLPlacemark, CLRegion, CLLocation;
NSArray<CLPlacemark *> *ApxMapPlacemarks(NSString *text, CLLocation *near, CLRegion *region);  // nil: no service
char *ApxMotionCommand(const char *arguments);  // of `motion` (CoreMotion/CoreMotion.m)
void ApxHealthBegin(void);  // does what --health says, once; before anything that the option could change is looked at

// Calls `changed` on the main thread when a launch parameter gets another value through a control command.
void ApxParameterObserve(NSString *key, void (^changed)(void));
#endif
