#import "ProductPresentation.h"

@interface CardPresentationController : UIPresentationController
@end

@implementation CardPresentationController {
  UIView *_dimming;
}

- (CGRect)frameOfPresentedViewInContainerView {
  CGRect bounds = self.containerView.bounds;
  CGFloat top = self.containerView.safeAreaInsets.top + 20;
  return CGRectMake(0, top, bounds.size.width, bounds.size.height - top);
}

- (BOOL)shouldRemovePresentersView { return NO; }

- (void)presentationTransitionWillBegin {
  [super presentationTransitionWillBegin];
  _dimming = [[UIView alloc] initWithFrame:self.containerView.bounds];
  _dimming.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _dimming.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
  _dimming.alpha = 0;
  _dimming.accessibilityLabel = @"Dismiss";
  [_dimming addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dimmingTapped)]];
  [self.containerView insertSubview:_dimming atIndex:0];
  [self.presentedViewController.transitionCoordinator
      animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) { self->_dimming.alpha = 1; }
                      completion:nil];
}

- (void)presentationTransitionDidEnd:(BOOL)completed {
  if (!completed) [_dimming removeFromSuperview];
}

- (void)dismissalTransitionWillBegin {
  [self.presentedViewController.transitionCoordinator
      animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) { self->_dimming.alpha = 0; }
                      completion:nil];
}

- (void)dismissalTransitionDidEnd:(BOOL)completed {
  if (completed) [_dimming removeFromSuperview];
}

- (void)containerViewWillLayoutSubviews {
  [super containerViewWillLayoutSubviews];
  if (!self.presentedViewController.isBeingDismissed) self.presentedView.frame = self.frameOfPresentedViewInContainerView;
}

- (void)dimmingTapped { [self.presentingViewController dismissViewControllerAnimated:YES completion:nil]; }

@end

@interface CardAnimator : NSObject <UIViewControllerAnimatedTransitioning>
@property (nonatomic) BOOL presenting;
@property (nonatomic, weak) UIView *source;
@end

@implementation CardAnimator

- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)context { return 0.35; }

- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
  UIView *container = context.containerView;
  NSString *key = self.presenting ? UITransitionContextToViewControllerKey : UITransitionContextFromViewControllerKey;
  UIViewController *card = [context viewControllerForKey:key];
  UIView *view = card.view;
  if (self.presenting) {
    view.frame = [context finalFrameForViewController:card];
    [container addSubview:view];
    [view layoutIfNeeded];
    CGRect start = self.source ? [self.source convertRect:self.source.bounds toView:container] : CGRectZero;
    if (!CGRectIsEmpty(start)) {
      view.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(start.size.width / view.bounds.size.width, start.size.height / view.bounds.size.height),
                                               CGAffineTransformMakeTranslation(CGRectGetMidX(start) - view.center.x, CGRectGetMidY(start) - view.center.y));
      view.alpha = 0.2;
    }
    [UIView animateWithDuration:[self transitionDuration:context]
        delay:0
        usingSpringWithDamping:0.9
        initialSpringVelocity:0
        options:0
        animations:^{
          view.transform = CGAffineTransformIdentity;
          view.alpha = 1;
        }
        completion:^(BOOL finished) { [context completeTransition:!context.transitionWasCancelled]; }];
    return;
  }
  [UIView animateWithDuration:[self transitionDuration:context]
      delay:0
      options:context.isInteractive ? UIViewAnimationOptionCurveLinear : UIViewAnimationOptionCurveEaseIn
      animations:^{ view.transform = CGAffineTransformMakeTranslation(0, container.bounds.size.height - CGRectGetMinY(view.frame)); }
      completion:^(BOOL finished) {
        BOOL cancelled = context.transitionWasCancelled;
        if (cancelled) view.transform = CGAffineTransformIdentity;
        else [view removeFromSuperview];
        [context completeTransition:!cancelled];
      }];
}

@end

@implementation ProductPresentation {
  __weak UIView *_source;
  __weak UIViewController *_controller;
  UIPercentDrivenInteractiveTransition *_interaction;
}

- (instancetype)initWithSource:(UIView *)source {
  if ((self = [super init])) _source = source;
  return self;
}

- (void)attachTo:(UIViewController *)controller {
  _controller = controller;
  [controller.view addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]];
}

- (void)pan:(UIPanGestureRecognizer *)pan {
  UIView *reference = pan.view.window;  // the view itself moves under the finger
  CGFloat progress = MAX(0, MIN(1, [pan translationInView:reference].y / MAX(pan.view.bounds.size.height, 1)));
  switch (pan.state) {
    case UIGestureRecognizerStateBegan:
      if ([pan velocityInView:reference].y <= 0) return;
      _interaction = [UIPercentDrivenInteractiveTransition new];
      [_controller dismissViewControllerAnimated:YES completion:nil];
      break;
    case UIGestureRecognizerStateChanged:
      [_interaction updateInteractiveTransition:progress];
      break;
    case UIGestureRecognizerStateEnded:
      if (progress > 0.35 || [pan velocityInView:reference].y > 1200) [_interaction finishInteractiveTransition];
      else [_interaction cancelInteractiveTransition];
      _interaction = nil;
      break;
    default:
      [_interaction cancelInteractiveTransition];
      _interaction = nil;
      break;
  }
}

- (UIPresentationController *)presentationControllerForPresentedViewController:(UIViewController *)presented
                                                      presentingViewController:(UIViewController *)presenting
                                                          sourceViewController:(UIViewController *)source {
  return [[CardPresentationController alloc] initWithPresentedViewController:presented presentingViewController:presenting];
}

- (id<UIViewControllerAnimatedTransitioning>)animationControllerForPresentedController:(UIViewController *)presented
                                                                  presentingController:(UIViewController *)presenting
                                                                      sourceController:(UIViewController *)source {
  CardAnimator *animator = [CardAnimator new];
  animator.presenting = YES;
  animator.source = _source;
  return animator;
}

- (id<UIViewControllerAnimatedTransitioning>)animationControllerForDismissedController:(UIViewController *)dismissed { return [CardAnimator new]; }

- (id<UIViewControllerInteractiveTransitioning>)interactionControllerForDismissal:(id<UIViewControllerAnimatedTransitioning>)animator {
  return _interaction;
}

@end
