// The properties that UIKit's headers declare in categories, while the methods are in the classes themselves: without an
// @implementation of the category no metadata would say so, and class_getProperty would not find -[UIView center].
#import "UIKitCore_Private.h"
#import <UIKit/UIGestureRecognizerSubclass.h>
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"

@implementation UIGestureRecognizer (UIGestureRecognizerProtected)
@end
@implementation UIResponder (UIResponderKeyCommands)
@end
@implementation UIResponder (UIResponderInputViewAdditions)
@end
@implementation UIResponder (ActivityContinuation)
@end
@implementation UIView (UIViewGeometry)
@end
@implementation UIView (UIViewHierarchy)
@end
@implementation UIView (UIViewRendering)
@end
@implementation UIView (UIViewMotionEffects)
@end
@implementation UIView (UIUserInterfaceStyle)
@end
@implementation UIView (UIContentSizeCategoryLimit)
@end
@implementation UIView (UIInteraction)
@end
@implementation UIView (UIStateRestoration)
@end
@implementation UIViewController (UIViewControllerRotation)
@end
@implementation UIViewController (UIViewControllerEditing)
@end
@implementation UIViewController (UIContainerViewControllerProtectedMethods)
@end
@implementation UIViewController (UIContainerViewControllerCallbacks)
@end
@implementation UIViewController (UILayoutSupport)
@end
@implementation UIViewController (UIViewControllerTransitioning)
@end
@implementation UIViewController (UINavigationControllerItem)
@end
@implementation UIViewController (UITabBarControllerItem)
@end
@implementation UIViewController (UISplitViewController)
@end
@implementation UIViewController (UISearchDisplayControllerSupport)
@end
