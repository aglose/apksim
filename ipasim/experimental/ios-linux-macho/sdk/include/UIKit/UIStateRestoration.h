#ifndef APX_UISTATERESTORATION_H
#define APX_UISTATERESTORATION_H
#import <UIKit/UIApplication.h>
#import <UIKit/UIView.h>
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
UIKIT_EXTERN NSString *const UIStateRestorationViewControllerStoryboardKey
    NS_SWIFT_NAME(UIApplication.stateRestorationViewControllerStoryboardKey);
UIKIT_EXTERN NSString *const UIApplicationStateRestorationBundleVersionKey NS_SWIFT_NAME(UIApplication.stateRestorationBundleVersionKey);
UIKIT_EXTERN NSString *const UIApplicationStateRestorationUserInterfaceIdiomKey
    NS_SWIFT_NAME(UIApplication.stateRestorationUserInterfaceIdiomKey);
UIKIT_EXTERN NSString *const UIApplicationStateRestorationTimestampKey NS_SWIFT_NAME(UIApplication.stateRestorationTimestampKey);
UIKIT_EXTERN NSString *const UIApplicationStateRestorationSystemVersionKey NS_SWIFT_NAME(UIApplication.stateRestorationSystemVersionKey);
@protocol UIObjectRestoration;
@protocol UIStateRestoring <NSObject>
@optional
@property(nonatomic, readonly, nullable) id<UIStateRestoring> restorationParent;
@property(nonatomic, readonly, nullable) Class<UIObjectRestoration> objectRestorationClass;
- (void)encodeRestorableStateWithCoder:(NSCoder *)coder;
- (void)decodeRestorableStateWithCoder:(NSCoder *)coder;
- (void)applicationFinishedRestoringState;
@end
@protocol UIObjectRestoration
+ (nullable id<UIStateRestoring>)objectWithRestorationIdentifierPath:(NSArray<NSString *> *)identifierComponents
                                                      coder:(NSCoder *)coder;
@end
NS_SWIFT_UI_ACTOR
@protocol UIViewControllerRestoration
+ (nullable UIViewController *)viewControllerWithRestorationIdentifierPath:(NSArray<NSString *> *)identifierComponents
                                                            coder:(NSCoder *)coder;
@end
NS_SWIFT_UI_ACTOR
@protocol UIDataSourceModelAssociation
- (nullable NSString *)modelIdentifierForElementAtIndexPath:(NSIndexPath *)idx inView:(UIView *)view;
- (nullable NSIndexPath *)indexPathForElementWithModelIdentifier:(NSString *)identifier inView:(UIView *)view;
@end
@interface UIViewController (UIStateRestoration) <UIStateRestoring>
@property(nonatomic, copy, nullable) NSString *restorationIdentifier;
@property(nonatomic, strong, nullable) Class<UIViewControllerRestoration> restorationClass;
- (void)encodeRestorableStateWithCoder:(NSCoder *)coder;
- (void)decodeRestorableStateWithCoder:(NSCoder *)coder;
- (void)applicationFinishedRestoringState;
@end
@interface UIApplication (UIStateRestoration)
- (void)extendStateRestoration;
- (void)completeStateRestoration;
- (void)ignoreSnapshotOnNextApplicationLaunch;
+ (void)registerObjectForStateRestoration:(id<UIStateRestoring>)object
                    restorationIdentifier:(NSString *)restorationIdentifier;
@end
NS_ASSUME_NONNULL_END
#endif
