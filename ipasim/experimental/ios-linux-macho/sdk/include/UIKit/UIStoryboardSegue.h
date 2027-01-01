#ifndef APX_UISTORYBOARDSEGUE_H
#define APX_UISTORYBOARDSEGUE_H
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface UIStoryboardSegue : NSObject
+ (instancetype)segueWithIdentifier:(nullable NSString *)identifier source:(UIViewController *)source
                        destination:(UIViewController *)destination performHandler:(void (^)(void))performHandler;
- (instancetype)initWithIdentifier:(nullable NSString *)identifier source:(UIViewController *)source
                       destination:(UIViewController *)destination;
@property(nonatomic, copy, readonly, nullable) NSString *identifier;
@property (nonatomic, readonly) __kindof UIViewController *sourceViewController;
@property (nonatomic, readonly) __kindof UIViewController *destinationViewController;
- (void)perform;
@end
// Which segue is being unwound.
NS_SWIFT_UI_ACTOR
@interface UIStoryboardUnwindSegueSource : NSObject
@property (nonatomic, readonly) UIViewController *sourceViewController;
@property (nonatomic, readonly) SEL unwindAction;
@property(nonatomic, readonly, nullable) id sender;
@end
@interface UIViewController (UIStoryboardUnwinding)
- (BOOL)canPerformUnwindSegueAction:(SEL)action fromViewController:(UIViewController *)from sender:(nullable id)sender;
- (BOOL)canPerformUnwindSegueAction:(SEL)action fromViewController:(UIViewController *)from withSender:(nullable id)sender;
- (NSArray<UIViewController *> *)allowedChildViewControllersForUnwindingFromSource:
    (UIStoryboardUnwindSegueSource *)source NS_SWIFT_NAME(allowedChildrenForUnwinding(from:));
- (nullable UIViewController *)childViewControllerContainingSegueSource:(UIStoryboardUnwindSegueSource *)source
    NS_SWIFT_NAME(childContaining(_:));
- (void)unwindForSegue:(UIStoryboardSegue *)segue towardsViewController:(UIViewController *)subsequent;
@end
NS_ASSUME_NONNULL_END
#endif
