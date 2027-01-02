#ifndef APX_UISTORYBOARD_H
#define APX_UISTORYBOARD_H
#import <UIKit/UIViewController.h>
#import <UIKit/UIStoryboardSegue.h>
NS_ASSUME_NONNULL_BEGIN
typedef __kindof UIViewController *_Nullable (^UIStoryboardViewControllerCreator)(NSCoder *coder);
NS_SWIFT_UI_ACTOR
@interface UIStoryboard : NSObject
+ (UIStoryboard *)storyboardWithName:(NSString *)name bundle:(nullable NSBundle *)storyboardBundleOrNil;
- (nullable __kindof UIViewController *)instantiateInitialViewController;
- (nullable __kindof UIViewController *)instantiateInitialViewControllerWithCreator:(nullable UIStoryboardViewControllerCreator)block
    NS_REFINED_FOR_SWIFT;
- (__kindof UIViewController *)instantiateViewControllerWithIdentifier:(NSString *)identifier;
- (__kindof UIViewController *)instantiateViewControllerWithIdentifier:(NSString *)identifier
                                                               creator:(nullable UIStoryboardViewControllerCreator)block
    NS_REFINED_FOR_SWIFT;
@end
NS_ASSUME_NONNULL_END
#endif
