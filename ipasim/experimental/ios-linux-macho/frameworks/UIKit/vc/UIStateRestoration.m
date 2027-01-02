// What an app says about saving and restoring its screens. Nothing is saved here, so nobody is asked to encode or decode:
// every launch is like one after the user has ended the app in the app switcher, where iOS throws the saved state away.
#import <UIKit/UIStateRestoration.h>
#import <objc/runtime.h>

NSString *const UIStateRestorationViewControllerStoryboardKey = @"UIStateRestorationViewControllerStoryboardKey",
    *const UIApplicationStateRestorationBundleVersionKey = @"UIApplicationStateRestorationBundleVersionKey",
    *const UIApplicationStateRestorationUserInterfaceIdiomKey = @"UIApplicationStateRestorationUserInterfaceIdiomKey",
    *const UIApplicationStateRestorationTimestampKey = @"UIApplicationStateRestorationTimestampKey",
    *const UIApplicationStateRestorationSystemVersionKey = @"UIApplicationStateRestorationSystemVersionKey";

@implementation UIViewController (UIStateRestoration)
- (NSString *)restorationIdentifier {
  return objc_getAssociatedObject(self, @selector(restorationIdentifier));
}
- (void)setRestorationIdentifier:(NSString *)identifier {
  objc_setAssociatedObject(self, @selector(restorationIdentifier), identifier, OBJC_ASSOCIATION_COPY_NONATOMIC);
}
- (Class<UIViewControllerRestoration>)restorationClass {
  return objc_getAssociatedObject(self, @selector(restorationClass));
}
- (void)setRestorationClass:(Class<UIViewControllerRestoration>)restorationClass {
  objc_setAssociatedObject(self, @selector(restorationClass), restorationClass, OBJC_ASSOCIATION_ASSIGN);
}
- (void)encodeRestorableStateWithCoder:(NSCoder *)coder {
}
- (void)decodeRestorableStateWithCoder:(NSCoder *)coder {
}
- (void)applicationFinishedRestoringState {
}
@end

@implementation UIApplication (UIStateRestoration)
- (void)extendStateRestoration {
}
- (void)completeStateRestoration {
}
- (void)ignoreSnapshotOnNextApplicationLaunch {
}
+ (void)registerObjectForStateRestoration:(id<UIStateRestoring>)object
                    restorationIdentifier:(NSString *)restorationIdentifier {
}
@end
