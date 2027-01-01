#import "GAZoomTransition.h"

@implementation GAZoomTransition {
  UINavigationControllerOperation _operation;
}

- (instancetype)initWithOperation:(UINavigationControllerOperation)operation {
  if ((self = [super init])) _operation = operation;
  return self;
}

- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)transitionContext {
  return 0.35;
}

- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
  UIView *container = context.containerView;
  UIViewController<GAZoomTransitionEnd> *from = [context viewControllerForKey:UITransitionContextFromViewControllerKey];
  UIViewController<GAZoomTransitionEnd> *to = [context viewControllerForKey:UITransitionContextToViewControllerKey];
  UIView *fromView = [context viewForKey:UITransitionContextFromViewKey];
  UIView *toView = [context viewForKey:UITransitionContextToViewKey];
  BOOL push = _operation == UINavigationControllerOperationPush;

  toView.frame = [context finalFrameForViewController:to];
  if (push) {
    [container addSubview:toView];
  } else {
    [container insertSubview:toView belowSubview:fromView];
  }
  [toView layoutIfNeeded];

  CGRect start = [from zoomTransitionFrameInView:container], end = [to zoomTransitionFrameInView:container];
  UIImage *image = [from zoomTransitionImage] ?: [to zoomTransitionImage];
  UIImageView *flying = nil;
  if (image && !CGRectIsNull(start) && !CGRectIsNull(end)) {
    flying = [[UIImageView alloc] initWithImage:image];
    flying.contentMode = UIViewContentModeScaleAspectFill;
    flying.clipsToBounds = YES;
    flying.frame = start;
    [container addSubview:flying];
    [from setZoomTransitionImageHidden:YES];
    [to setZoomTransitionImageHidden:YES];
  }

  UIView *fading = push ? toView : fromView;
  fading.alpha = push ? 0 : 1;
  [UIView animateWithDuration:[self transitionDuration:context]
      delay:0
      usingSpringWithDamping:0.9
      initialSpringVelocity:0
      options:0
      animations:^{
        flying.frame = end;
        fading.alpha = push ? 1 : 0;
      }
      completion:^(BOOL finished) {
        fading.alpha = 1;
        [flying removeFromSuperview];
        [from setZoomTransitionImageHidden:NO];
        [to setZoomTransitionImageHidden:NO];
        [context completeTransition:!context.transitionWasCancelled];
      }];
}

@end

@implementation GANavigationDelegate

- (id<UIViewControllerAnimatedTransitioning>)navigationController:(UINavigationController *)navigationController
                                  animationControllerForOperation:(UINavigationControllerOperation)operation
                                               fromViewController:(UIViewController *)fromVC
                                                 toViewController:(UIViewController *)toVC {
  if ([fromVC conformsToProtocol:@protocol(GAZoomTransitionEnd)] && [toVC conformsToProtocol:@protocol(GAZoomTransitionEnd)]) {
    return [[GAZoomTransition alloc] initWithOperation:operation];
  }
  return nil;
}

- (void)navigationController:(UINavigationController *)navigationController
      willShowViewController:(UIViewController *)viewController
                    animated:(BOOL)animated {
  [navigationController setToolbarHidden:viewController.toolbarItems.count == 0 animated:animated];
}

@end
