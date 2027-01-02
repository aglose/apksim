// UIViewController.preferredTransition: a page that grows out of a view, and goes back into it, also under a finger.
// UNDOCUMENTED, so chosen: the times and curves, how round the page is on its way, the place where a drag lets go of it. Not there: taking hold of a
// transition that already runs.
#import <UIKit/UIViewControllerTransition.h>
#import <objc/runtime.h>
#import "../controls/Bars_Private.h"
#import "UIKitCore_Private.h"
#import "VC_Private.h"

#define INIT __attribute__((objc_method_family(init)))
@interface UIZoomTransitionAlignmentRectContext ()
- (instancetype)_apxInitWithView:(UIView *)view of:(UIViewController *)vc INIT;
@end
@interface UIZoomTransitionInteractionContext ()
- (instancetype)_apxInitAt:(CGPoint)at velocity:(CGPoint)v will:(BOOL)will INIT;
@end
@interface UIZoomTransitionSourceViewProviderContext ()
- (instancetype)_apxInitFrom:(UIViewController *)source zoomed:(UIViewController *)zoomed INIT;
@end
@interface UIViewControllerTransition ()
- (instancetype)_apxInitWithStyle:(UIModalTransitionStyle)style INIT;
@end

@implementation UIZoomTransitionAlignmentRectContext
- (instancetype)_apxInitWithView:(UIView *)view of:(UIViewController *)vc {
  if ((self = [super init])) _sourceView = view, _zoomedViewController = vc;
  return self;
}
@end
@implementation UIZoomTransitionInteractionContext
- (instancetype)_apxInitAt:(CGPoint)at velocity:(CGPoint)v will:(BOOL)will {
  if ((self = [super init])) _location = at, _velocity = CGVectorMake(v.x, v.y), _willBegin = will;
  return self;
}
@end
@implementation UIZoomTransitionSourceViewProviderContext
- (instancetype)_apxInitFrom:(UIViewController *)source zoomed:(UIViewController *)zoomed {
  if ((self = [super init])) _sourceViewController = source, _zoomedViewController = zoomed;
  return self;
}
@end
@implementation UIZoomTransitionOptions
- (id)copyWithZone:(NSZone *)zone {
  UIZoomTransitionOptions *o = [[self.class alloc] init];
  o.interactiveDismissShouldBegin = _interactiveDismissShouldBegin;
  o.alignmentRectProvider = _alignmentRectProvider;
  o.dimmingColor = _dimmingColor;
  o.dimmingVisualEffect = _dimmingVisualEffect;
  return o;
}
@end

@implementation UIViewControllerTransition {
 @public
  UIZoomTransitionOptions *_options;
  UIView * (^_source)(UIZoomTransitionSourceViewProviderContext *);
  UIModalTransitionStyle _style;
}
- (instancetype)_apxInitWithStyle:(UIModalTransitionStyle)style {
  if ((self = [super init])) _style = style;
  return self;
}
+ (instancetype)zoomWithOptions:(UIZoomTransitionOptions *)options sourceViewProvider:(UIView * (^)(UIZoomTransitionSourceViewProviderContext *))provider {
  UIViewControllerTransition *t = [[self alloc] _apxInitWithStyle:UIModalTransitionStyleCoverVertical];
  t->_options = [options copy];
  t->_source = [provider copy];
  return t;
}
+ (instancetype)zoomWithOptions:(UIZoomTransitionOptions *)options sourceBarButtonItemProvider:(UIBarButtonItem * (^)(UIZoomTransitionSourceViewProviderContext *))provider {
  return [self zoomWithOptions:options sourceViewProvider:^UIView *(UIZoomTransitionSourceViewProviderContext *c) { return provider(c).view; }];
}
+ (instancetype)coverVerticalTransition { return [[self alloc] _apxInitWithStyle:UIModalTransitionStyleCoverVertical]; }
+ (instancetype)flipHorizontalTransition { return [[self alloc] _apxInitWithStyle:UIModalTransitionStyleFlipHorizontal]; }
+ (instancetype)crossDissolveTransition { return [[self alloc] _apxInitWithStyle:UIModalTransitionStyleCrossDissolve]; }
+ (instancetype)partialCurlTransition { return [[self alloc] _apxInitWithStyle:UIModalTransitionStylePartialCurl]; }
@end

// ---- The way there and back ----

@interface ApxZoomAnimator : NSObject <UIViewControllerAnimatedTransitioning> {
 @public
  UIViewController *zoomed;
  UIView *source;
  UIZoomTransitionOptions *options;
  BOOL comes, dissolves;
}
@end
@implementation ApxZoomAnimator
- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)c { return dissolves ? .3 : .4; }
- (CGRect)_apxSourceIn:(UIView *)room {
  CGRect r = source.bounds;
  if (options.alignmentRectProvider) {  // the part of the page that lies on the source: the page is as much larger or smaller
    CGRect part = options.alignmentRectProvider([[UIZoomTransitionAlignmentRectContext alloc] _apxInitWithView:source of:zoomed]);
    CGSize page = zoomed.view.bounds.size;
    if (!CGRectIsNull(part) && part.size.width > 0 && part.size.height > 0) {
      double k = r.size.width / part.size.width;
      r = CGRectMake(r.origin.x - part.origin.x * k, r.origin.y - part.origin.y * k, page.width * k, page.height * k);
    }
  }
  return [source convertRect:r toView:room];
}
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)c {
  UIView *room = c.containerView, *page = zoomed.view, *under = [c viewForKey:comes ? UITransitionContextFromViewKey : UITransitionContextToViewKey];
  CGRect whole = comes ? [c finalFrameForViewController:zoomed] : page.frame;
  if (CGRectIsEmpty(whole)) whole = room.bounds;
  if (!comes && under) {
    under.frame = [c finalFrameForViewController:[c viewControllerForKey:UITransitionContextToViewControllerKey]];
    [room insertSubview:under atIndex:0];
    [under layoutIfNeeded];
  }
  if (dissolves) {
    if (comes) page.frame = whole, [room addSubview:page], page.alpha = 0;
    [UIView animateWithDuration:[self transitionDuration:c] animations:^{ page.alpha = self->comes ? 1 : 0; } completion:^(BOOL done) {
      BOOL off = c.transitionWasCancelled;
      page.alpha = 1;
      if (self->comes == off) [page removeFromSuperview];
      [c completeTransition:!off];
    }];
    return;
  }
  page.frame = whole;
  UIView *dim = [[UIView alloc] initWithFrame:room.bounds];
  dim.backgroundColor = options.dimmingColor ?: [UIColor.blackColor colorWithAlphaComponent:.3];
  dim.userInteractionEnabled = NO;
  if (options.dimmingVisualEffect) {
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:options.dimmingVisualEffect];
    blur.frame = dim.bounds;
    [dim insertSubview:blur atIndex:0];
  }
  [room addSubview:dim];
  // The page is as wide as the box around it, or as high where that is more, and the box cuts off the rest.
  UIView *box = [[UIView alloc] initWithFrame:whole];
  box.clipsToBounds = YES;
  [room addSubview:box];
  [box addSubview:page];
  page.layer.anchorPoint = CGPointZero;
  CGRect small = [self _apxSourceIn:room];
  double k = MAX(small.size.width / whole.size.width, small.size.height / whole.size.height), round = source.layer.cornerRadius;
  void (^away)(void) = ^{
    box.frame = small;
    box.layer.cornerRadius = round;
    page.transform = CGAffineTransformMakeScale(k, k);
    page.center = CGPointMake((small.size.width - whole.size.width * k) / 2, 0);
    dim.alpha = 0;
  };
  void (^there)(void) = ^{
    box.frame = whole;
    box.layer.cornerRadius = 0;
    page.transform = CGAffineTransformIdentity;
    page.center = CGPointZero;
    dim.alpha = 1;
  };
  double seen = source.alpha;
  source.alpha = 0;
  if (comes) [page layoutIfNeeded], away();
  else there();
  UIView *from = source;
  [UIView animateWithDuration:[self transitionDuration:c] delay:0 options:c.interactive ? UIViewAnimationOptionCurveLinear : UIViewAnimationOptionCurveEaseInOut animations:comes ? there : away
                   completion:^(BOOL done) {
    BOOL off = c.transitionWasCancelled, stays = self->comes != off;
    from.alpha = seen;
    page.transform = CGAffineTransformIdentity;
    page.layer.anchorPoint = CGPointMake(.5, .5);
    if (stays) page.frame = whole, [room addSubview:page];
    else [page removeFromSuperview], page.frame = whole;
    [box removeFromSuperview];
    [dim removeFromSuperview];
    if (off && !self->comes) [under removeFromSuperview];
    [c completeTransition:!off];
  }];
}
@end

// ---- A finger that takes it back ----

@interface ApxZoomHand : NSObject <UIGestureRecognizerDelegate> {
 @public
  __weak UIViewController *vc;
  UIPanGestureRecognizer *pan;
  UIPercentDrivenInteractiveTransition *way;
}
@end
@implementation ApxZoomHand
- (UIViewController *)_apxPushed {  // the one on its navigation controller's stack, which may be around ours
  return vc.navigationController.viewControllers.count > 1 && vc.navigationController.topViewController == vc ? vc : nil;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  UIViewController *c = vc;
  UIView *view = c.viewIfLoaded;
  UIViewControllerTransition *t = c.preferredTransition;
  if (!t || !t->_source) return NO;  // the app has taken it away since the page came
  CGPoint v = [pan velocityInView:view], d = [pan translationInView:view], at = [pan locationInView:view];
  if (!v.x && !v.y) v = d;  // after a rest its first move has no speed yet, but a direction
  if (!view.window || c.presentedViewController || (![self _apxPushed] && !c.presentingViewController)) return NO;
  // A sheet that a drag makes smaller first is not on its way out yet.
  if (![self _apxPushed] && [c.presentationController isKindOfClass:[UISheetPresentationController class]] && ![(UISheetPresentationController *)c.presentationController _apxIsSmallest]) return NO;
  BOOL will = v.y > 0 && v.y > fabs(v.x);
  // Content that has something above scrolls first.
  for (UIView *i = [view hitTest:at withEvent:nil]; i && i != view.superview; i = i.superview)
    if ([i isKindOfClass:[UIScrollView class]] && ((UIScrollView *)i).scrollEnabled && ((UIScrollView *)i).contentOffset.y > .5 - ((UIScrollView *)i).adjustedContentInset.top) will = NO;
  BOOL (^asks)(UIZoomTransitionInteractionContext *) = t->_options.interactiveDismissShouldBegin;
  // UNDOCUMENTED: the app may say yes where the system would not; a sideways drag is none in any case.
  return asks ? asks([[UIZoomTransitionInteractionContext alloc] _apxInitAt:at velocity:v will:will]) && v.y > fabs(v.x) : will;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
  return [other isKindOfClass:[UIPanGestureRecognizer class]] && [other.view isKindOfClass:[UIScrollView class]] && [other.view isDescendantOfView:g.view];
}
- (void)_apxPanned:(UIPanGestureRecognizer *)g {
  UIView *room = g.view.window;
  double part = MAX(0, MIN(1, [g translationInView:room].y / MAX(1, room.bounds.size.height * .6)));
  if (g.state == UIGestureRecognizerStateBegan) {
    way = [[UIPercentDrivenInteractiveTransition alloc] init];
    UIViewController *pushed = [self _apxPushed];
    if (pushed) [pushed.navigationController popViewControllerAnimated:YES];
    else if (![vc.presentationController _apxDismissByHand]) way = nil;  // the app or its delegate says no
  } else if (g.state == UIGestureRecognizerStateChanged) {
    [way updateInteractiveTransition:part];
  } else if (g.state != UIGestureRecognizerStatePossible) {
    BOOL goes = g.state == UIGestureRecognizerStateEnded && (part > .3 || [g velocityInView:room].y > 600) && [g velocityInView:room].y >= 0;
    if (goes) [way finishInteractiveTransition];
    else [way cancelInteractiveTransition];
    way = nil;
  }
}
@end

static char kTransition, kHand;
@implementation UIViewController (UIViewControllerTransition)
- (UIViewControllerTransition *)preferredTransition { return objc_getAssociatedObject(self, &kTransition); }
- (void)setPreferredTransition:(UIViewControllerTransition *)t { objc_setAssociatedObject(self, &kTransition, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
@end

BOOL apx_vc_zooms(UIViewController *vc) {
  UIViewControllerTransition *t = vc.preferredTransition;
  return t && t->_source;
}
id<UIViewControllerAnimatedTransitioning> apx_vc_preferred_animator(UIViewController *vc, UIViewController *other, BOOL comes) {
  UIViewControllerTransition *t = vc.preferredTransition;
  if (!t) return nil;
  if (!t->_source && t->_style != UIModalTransitionStyleCrossDissolve) return nil;
  ApxZoomAnimator *a = [[ApxZoomAnimator alloc] init];
  a->zoomed = vc;
  a->comes = comes;
  a->options = t->_options;
  a->dissolves = !t->_source;
  if (t->_source) {
    [other.viewIfLoaded layoutIfNeeded];
    a->source = t->_source([[UIZoomTransitionSourceViewProviderContext alloc] _apxInitFrom:other zoomed:vc]);
    // UNDOCUMENTED: without a view to come from it is a dissolve.
    UIView *top = a->source;
    while (top.superview) top = top.superview;
    if (!a->source || CGRectIsEmpty(a->source.bounds) || (![top isKindOfClass:[UIWindow class]] && comes)) a->dissolves = YES;
    ApxZoomHand *hand = objc_getAssociatedObject(vc, &kHand);
    if (!hand && comes) {
      hand = [[ApxZoomHand alloc] init];
      hand->vc = vc;
      hand->pan = [[UIPanGestureRecognizer alloc] initWithTarget:hand action:@selector(_apxPanned:)];
      hand->pan.delegate = hand;
      [vc.view addGestureRecognizer:hand->pan];
      objc_setAssociatedObject(vc, &kHand, hand, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
  }
  return a;
}
id<UIViewControllerInteractiveTransitioning> apx_vc_preferred_hand(UIViewController *vc) {
  ApxZoomHand *hand = objc_getAssociatedObject(vc, &kHand);
  return hand ? hand->way : nil;  // one that no finger moves back
}
