// Notification content extensions: PlugIns/*.appex with a view controller for the notifications of some categories, which
// an expanded banner (UNBanner.m) shows. On a phone an extension is a process of its own; here its code is loaded into the
// app, so +[NSBundle mainBundle], the defaults and the container are the app's there.
#import "UN_Private.h"
#include "UIKitCore_Private.h"
#include <dlfcn.h>

// ---- What an extension asks of the banner ----
static void ask(NSExtensionContext *context, void (^what)(id<ApxExtensionHost> host)) {
  if (!context._apxActions) apx_gap("NSExtensionContext: a notification's extension that no banner shows");
  void (^now)(void) = ^{
    id<ApxExtensionHost> host = context._apxHost;
    if (host) what(host);
  };
  if (NSThread.isMainThread) now();
  else ApxOnMain(now);
}
@implementation NSExtensionContext (UNNotificationContentExtension)
- (NSArray<UNNotificationAction *> *)notificationActions { return self._apxActions ?: @[]; }
- (void)setNotificationActions:(NSArray<UNNotificationAction *> *)actions {
  self._apxActions = actions ?: @[];
  ask(self, ^(id<ApxExtensionHost> host) { [host _apxActionsChanged]; });
}
- (void)performNotificationDefaultAction {
  ask(self, ^(id<ApxExtensionHost> host) { [host _apxPerformDefault]; });
}
- (void)dismissNotificationContentExtension {
  ask(self, ^(id<ApxExtensionHost> host) { [host _apxDismiss]; });
}
- (void)mediaPlayingStarted {
  ask(self, ^(id<ApxExtensionHost> host) { [host _apxPlaying:YES]; });
}
- (void)mediaPlayingPaused {
  ask(self, ^(id<ApxExtensionHost> host) { [host _apxPlaying:NO]; });
}
@end

// ---- Finding and loading one ----
static id of_kind(Class kind, id value) { return [value isKindOfClass:kind] ? value : nil; }
static BOOL flag(NSDictionary *d, NSString *key) {  // a Boolean, or a text such as "YES"
  id v = d[key];
  return [v respondsToSelector:@selector(boolValue)] && [v boolValue];
}
static NSDictionary *extension_info(NSBundle *bundle) {
  return of_kind([NSDictionary class], bundle.infoDictionary[@"NSExtension"]);
}
static NSDictionary *attributes_of(NSBundle *bundle) {
  return of_kind([NSDictionary class], extension_info(bundle)[@"NSExtensionAttributes"]);
}
static NSBundle *bundle_for(NSString *category) {
  if (!category.length) return nil;
  NSString *folder = [[NSBundle mainBundle].bundlePath stringByAppendingPathComponent:@"PlugIns"];
  NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL];
  for (NSString *name in [names sortedArrayUsingSelector:@selector(compare:)]) {
    if (![name.pathExtension isEqualToString:@"appex"]) continue;
    NSBundle *bundle = [NSBundle bundleWithPath:[folder stringByAppendingPathComponent:name]];
    if (![extension_info(bundle)[@"NSExtensionPointIdentifier"]
            isEqual:@"com.apple.usernotifications.content-extension"]) continue;
    id its = attributes_of(bundle)[@"UNNotificationExtensionCategory"];
    if ([its isEqual:category] || [of_kind([NSArray class], its) containsObject:category]) return bundle;
  }
  return nil;
}
static BOOL load_code(NSBundle *bundle) {
  NSString *name = of_kind([NSString class], bundle.infoDictionary[@"CFBundleExecutable"]);
  // UNDOCUMENTED: a phone refuses an extension without a program of its own. Here its class may be in the app.
  if (!name.length) return YES;
  NSString *path = [bundle.bundlePath stringByAppendingPathComponent:name];
  if (!dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL)) {
    apx_gap([NSString stringWithFormat:@"notification content extension: %s", dlerror() ?: "not loaded"].UTF8String);
    return NO;
  }
  return [bundle load];  // it is there already: this makes the bundle say so
}

@implementation ApxContentExtension
+ (ApxContentExtension *)extensionForCategory:(NSString *)category {
  NSBundle *bundle = bundle_for(category);
  if (!bundle || !load_code(bundle)) return nil;
  NSDictionary *info = extension_info(bundle), *attributes = attributes_of(bundle);
  NSString *board = of_kind([NSString class], info[@"NSExtensionMainStoryboard"]),
           *principal = of_kind([NSString class], info[@"NSExtensionPrincipalClass"]);
  id controller = nil;
  if (board.length) controller = [[UIStoryboard storyboardWithName:board bundle:bundle] instantiateInitialViewController];
  else if (principal.length) controller = [[NSClassFromString(principal) alloc] init];
  if (![controller isKindOfClass:[UIViewController class]] ||
      ![controller respondsToSelector:@selector(didReceiveNotification:)]) {
    apx_gap([NSString stringWithFormat:@"notification content extension %@: %@ is no controller for notifications",
                                       bundle.bundlePath.lastPathComponent, board ?: principal].UTF8String);
    return nil;
  }
  ApxContentExtension *e = [ApxContentExtension new];
  e->_controller = controller;
  e->_context = [NSExtensionContext new];
  [e->_controller _apxSetExtensionContext:e->_context];  // before its view loads, which may ask for it
  id ratio = attributes[@"UNNotificationExtensionInitialContentSizeRatio"];
  double r = [ratio respondsToSelector:@selector(doubleValue)] ? [ratio doubleValue] : 1;
  // UNDOCUMENTED: what a phone makes of a ratio without sense.
  e->_ratio = r > 0 ? MIN(MAX(r, 0.1), 2) : 1;
  e->_hidesDefaultContent = flag(attributes, @"UNNotificationExtensionDefaultContentHidden");
  e->_takesTouches = flag(attributes, @"UNNotificationExtensionUserInteractionEnabled");
  e->_overridesTitle = flag(attributes, @"UNNotificationExtensionOverridesDefaultTitle");
  return e;
}
- (void)show:(UNNotification *)notification actions:(NSArray<UNNotificationAction *> *)actions {
  UNNotificationContent *c = notification.request.content;
  // UNDOCUMENTED: what the input items of such an extension hold. It gets the notification itself by its protocol.
  NSExtensionItem *item = [NSExtensionItem new];
  if (c.title.length) item.attributedTitle = [[NSAttributedString alloc] initWithString:c.title];
  if (c.body.length) item.attributedContentText = [[NSAttributedString alloc] initWithString:c.body];
  item.userInfo = c.userInfo;
  [_context _apxSetInputItems:@[ item ]];
  _context._apxActions = actions ?: @[];
}
@end
