// A transition that is under way is taken hold of, moved, and goes on or back.
#import "more.h"

@interface Slide : NSObject <UIViewControllerAnimatedTransitioning, UIViewControllerTransitioningDelegate>
@property (nonatomic) BOOL property;  // with an animator that can be interrupted
@property (nonatomic, strong) UIPercentDrivenInteractiveTransition *hand;
@property (nonatomic, strong) UIViewPropertyAnimator *animator;
@end
@implementation Slide
- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)c { return 0.6; }
- (void)place:(id<UIViewControllerContextTransitioning>)c {
  UIView *to = [c viewForKey:UITransitionContextToViewKey];
  to.frame = CGRectOffset(c.containerView.bounds, 300, 0);
  [c.containerView addSubview:to];
}
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)c {
  [self place:c];
  if (_property) return [[self interruptibleAnimatorForTransition:c] startAnimation];
  UIView *to = [c viewForKey:UITransitionContextToViewKey];
  [UIView animateWithDuration:0.6 delay:0 options:UIViewAnimationOptionCurveLinear animations:^{ to.frame = c.containerView.bounds; }
                   completion:^(BOOL finished) { [c completeTransition:!c.transitionWasCancelled]; }];
}
- (id<UIViewImplicitlyAnimating>)interruptibleAnimatorForTransition:(id<UIViewControllerContextTransitioning>)c {
  if (_animator) return _animator;
  UIView *to = [c viewForKey:UITransitionContextToViewKey];
  _animator = [[UIViewPropertyAnimator alloc] initWithDuration:0.6 curve:UIViewAnimationCurveLinear animations:^{ to.frame = c.containerView.bounds; }];
  [_animator addCompletion:^(UIViewAnimatingPosition at) { [c completeTransition:!c.transitionWasCancelled]; }];
  return _animator;
}
- (BOOL)respondsToSelector:(SEL)s { return s == @selector(interruptibleAnimatorForTransition:) ? _property : [super respondsToSelector:s]; }
- (id<UIViewControllerAnimatedTransitioning>)animationControllerForPresentedController:(UIViewController *)a
                                                                  presentingController:(UIViewController *)b
                                                                      sourceController:(UIViewController *)c { return self; }
- (id<UIViewControllerInteractiveTransitioning>)interactionControllerForPresentation:(id)animator { return _hand; }
@end

// Give the next frame a chance to present both layers. On a missed update report their positions and carry on.
static void whenShown(UIView *card, UIView *side, double progress, NSDate *end, void (^then)(void)) {
  double x = shownX(card), alongside = shownX(side);
  BOOL moved = fabs(x - 300 * (1 - progress)) < 10, together = fabs(alongside - 200 * progress) < 40;
  if ((!moved || !together) && end.timeIntervalSinceNow > 0)
    return after(0.01, ^{ whenShown(card, side, progress, end, then); });
  CHECK(moved, "at %.2f: card is moved to %.0f", progress, x);
  CHECK(together, "at %.2f: with what goes alongside: %.0f", progress, alongside);
  then();
}

// The original pause can already be halfway. Move away first so a stale frame cannot pass for an update.
static void moveHalfway(UIPercentDrivenInteractiveTransition *hand, UIView *card, UIView *side, void (^then)(void)) {
  [hand updateInteractiveTransition:0.25];
  whenShown(card, side, 0.25, [NSDate dateWithTimeIntervalSinceNow:1], ^{
    [hand updateInteractiveTransition:0.5];
    whenShown(card, side, 0.5, [NSDate dateWithTimeIntervalSinceNow:1], ^{
      // An animation that plays on goes by here too; 50 points further by then.
      after(0.1, ^{ CHECK(fabs(shownX(card) - 150) < 10, "stays where it was moved: %.0f", shownX(card)); then(); });
    });
  });
}

@interface TakePage : Page
@end
@implementation TakePage {
  Slide *_slide;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (!_slide) [self run:0];
}
// The app dismisses what is still held half way: nothing is left of it.
- (void)leave {
  Slide *s = _slide = [Slide new];
  s.property = YES;
  UIPercentDrivenInteractiveTransition *hand = s.hand = [UIPercentDrivenInteractiveTransition new];
  UIViewController *card = [UIViewController new];
  card.modalPresentationStyle = UIModalPresentationCustom;
  card.transitioningDelegate = s;
  [self presentViewController:card animated:YES completion:nil];
  after(0.1, ^{
    [hand updateInteractiveTransition:0.4];
    CHECK(card.view.superview && fabs(shownX(card.view) - 180) < 3, "held from the start at %.0f", shownX(card.view));
    [self dismissViewControllerAnimated:NO completion:nil];
    after(0.3, ^{
      CHECK(!card.presentingViewController && !self.presentedViewController, "it is gone");
      CHECK(s.animator.state == UIViewAnimatingStateInactive, "and its animator is over: %ld", (long)s.animator.state);
      [self decide];
    });
  });
}
// The context is told, not the one who holds it.
- (void)decide {
  Slide *s = _slide = [Slide new];
  UIPercentDrivenInteractiveTransition *hand = s.hand = [UIPercentDrivenInteractiveTransition new];
  UIViewController *card = [UIViewController new];
  card.modalPresentationStyle = UIModalPresentationCustom;
  card.transitioningDelegate = s;
  __block BOOL whole = NO;
  [self presentViewController:card animated:YES completion:^{ whole = YES; }];
  id<UIViewControllerContextTransitioning> c = (id)card.transitionCoordinator;
  after(0.1, ^{
    [hand updateInteractiveTransition:0.4];
    [c finishInteractiveTransition];
    after(0.8, ^{
      CHECK(whole, "the context finishes it");
      [self dismissViewControllerAnimated:NO completion:^{ say(@"done Take"); }];
    });
  });
}
- (void)run:(int)way {
  if (way == 4) return [self leave];
  BOOL property = way & 1, stays = way & 2;
  const char *name = property ? "an animator" : "animations";
  Slide *s = _slide = [Slide new];
  s.property = property;
  UIPercentDrivenInteractiveTransition *hand = s.hand = [UIPercentDrivenInteractiveTransition new];
  hand.wantsInteractiveStart = NO;
  UIViewController *card = [UIViewController new];
  card.view.backgroundColor = UIColor.systemTealColor;
  card.modalPresentationStyle = UIModalPresentationCustom;
  card.transitioningDelegate = s;
  UIView *side = [[UIView alloc] initWithFrame:CGRectMake(0, 100, 20, 20)], *v = card.view;
  side.backgroundColor = UIColor.redColor;
  __block BOOL whole = NO;
  __block int changes = 0;
  [self presentViewController:card animated:YES completion:^{ whole = YES; }];
  id<UIViewControllerTransitionCoordinator> c = card.transitionCoordinator;
  [c.containerView addSubview:side];
  [c animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> x) { side.frame = CGRectMake(200, 100, 20, 20); }
                     completion:^(id<UIViewControllerTransitionCoordinatorContext> x) {
    CHECK(x.isCancelled == !stays, "%s: ends %s", name, stays ? "whole" : "cancelled");
  }];
  [c notifyWhenInteractionChangesUsingBlock:^(id<UIViewControllerTransitionCoordinatorContext> x) { changes++; }];
  CHECK(!c.initiallyInteractive && !c.interactive && c.isInterruptible == property, "%s: starts by itself", name);
  after(0.3, ^{
    [hand pauseInteractiveTransition];
    double part = hand.percentComplete, x = shownX(v);
    CHECK(c.interactive && part > 0.2 && part < 0.95, "%s: is held at %.2f", name, part);
    CHECK(fabs(x - 300 * (1 - part)) < 15, "%s: at %.0f", name, x);
    after(0.2, ^{
      CHECK(fabs(shownX(v) - x) < 1, "%s: and stays there: %.0f %.0f", name, x, shownX(v));
      moveHalfway(hand, v, side, ^{
        [hand cancelInteractiveTransition];
        CHECK(!c.interactive && c.isCancelled, "%s: is let go", name);
        after(0.1, ^{
          double back = shownX(v);
          CHECK(back > 155 && back < 290, "%s: goes back: %.0f", name, back);
          if (!stays) return;
          [hand pauseInteractiveTransition];  // taken again on its way
          [hand finishInteractiveTransition];
          CHECK(!c.isCancelled, "%s: is let go again", name);
          after(0.1, ^{ CHECK(shownX(v) < back, "%s: goes on: %.0f", name, shownX(v)); });
        });
        after(0.9, ^{
          CHECK(whole == stays && (card.presentingViewController != nil) == stays, "%s: %s in the end", name, stays ? "there" : "gone");
          CHECK(changes == (stays ? 4 : 2), "%s: %d changes", name, changes);
          CHECK(fabs(side.frame.origin.x - (stays ? 200 : 0)) < 1, "%s: the side at %.0f", name, side.frame.origin.x);
          if (stays) [self dismissViewControllerAnimated:NO completion:^{ [self run:way + 1]; }];
          else [self run:way + 1];
        });
      });
    });
  });
}
@end

// The ways between keyframes, measured against what they are documented to do.
@interface FramesPage : Page
@end
@implementation FramesPage
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  NSArray *modes = @[ @(UIViewKeyframeAnimationOptionCalculationModeLinear), @(UIViewKeyframeAnimationOptionCalculationModeCubic),
                      @(UIViewKeyframeAnimationOptionCalculationModePaced), @(UIViewKeyframeAnimationOptionCalculationModeCubicPaced) ];
  NSMutableArray<UIView *> *views = [NSMutableArray array];
  __block int over = 0;
  for (NSNumber *mode in modes) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 100 + 60 * views.count, 40, 40)];
    v.backgroundColor = hue(views.count * 0.25);
    [self.view addSubview:v];
    [views addObject:v];
    [UIView animateKeyframesWithDuration:2 delay:0 options:mode.unsignedIntegerValue | UIViewAnimationOptionCurveLinear animations:^{
      [UIView addKeyframeWithRelativeStartTime:0 relativeDuration:0.5 animations:^{ v.frame = CGRectOffset(v.frame, 40, 0); }];
      [UIView addKeyframeWithRelativeStartTime:0.5 relativeDuration:0.5 animations:^{ v.frame = CGRectOffset(v.frame, 280, 0); }];
    } completion:^(BOOL finished) { over += finished; }];
  }
  UIView *paint = [[UIView alloc] initWithFrame:CGRectMake(0, 400, 40, 40)];
  paint.backgroundColor = [UIColor colorWithRed:1 green:0 blue:0 alpha:1];
  [self.view addSubview:paint];
  [UIView animateKeyframesWithDuration:2 delay:0 options:UIViewKeyframeAnimationOptionCalculationModeCubic | UIViewAnimationOptionCurveLinear animations:^{
    [UIView addKeyframeWithRelativeStartTime:0 relativeDuration:1 animations:^{ paint.backgroundColor = [UIColor colorWithRed:0 green:0 blue:1 alpha:1]; }];
  } completion:nil];
  double began = CACurrentMediaTime();
  after(0.5, ^{
    double u = (CACurrentMediaTime() - began) / 2;  // of the whole, about a quarter
    double linear = shownX(views[0]), cubic = shownX(views[1]), paced = shownX(views[2]), both = shownX(views[3]);
    CHECK(fabs(linear - 80 * u) < 6, "linear %.0f at %.2f", linear, u);
    CHECK(cubic < linear - 5, "cubic swings back before the far one: %.0f", cubic);
    CHECK(fabs(paced - 320 * u) < 12, "paced goes evenly: %.0f", paced);
    CHECK(fabs(both - paced) < 40, "cubic and paced: %.0f", both);
    CGFloat r = 0, b = 0;
    [[UIColor colorWithCGColor:((CALayer *)paint.layer.presentationLayer).backgroundColor] getRed:&r green:NULL blue:&b alpha:NULL];
    CHECK(fabs(r + b - 1) < 0.02 && fabs(b - u) < 0.12, "cubic from red to blue: %.2f %.2f", r, b);
  });
  after(1, ^{
    CHECK(fabs(shownX(views[1]) - 40) < 12, "cubic goes through the keyframe: %.0f", shownX(views[1]));
  });
  after(2.4, ^{
    CHECK(over == 4, "%d are over", over);
    for (UIView *v in views) CHECK(shownX(v) == 320 && !v.layer.animationKeys.count, "at the end: %.0f", shownX(v));
    say(@"done Frames");
  });
}
@end
