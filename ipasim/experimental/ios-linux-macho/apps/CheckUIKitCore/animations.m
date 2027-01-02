#import "check.h"
#include <unistd.h>

static UIView *box(void) {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
  v.backgroundColor = [UIColor redColor];
  [stage addSubview:v];
  spin(0.03);
  return v;
}
static CGFloat shownX(UIView *v) { return ((CALayer *)(v.layer.presentationLayer ?: v.layer)).position.x; }

static void blocks(void) {
  UIView *v = box();
  __block int done = -1;
  freeze();
  [UIView animateWithDuration:0.2 animations:^{ v.center = CGPointMake(250, 50); } completion:^(BOOL f) { done = f; }];
  CHECK(v.center.x == 250 && done == -1, "the model changes at once", "%g", v.center.x);
  at(0);
  NEAR(shownX(v), 50, 0.01, "it starts where it was");
  at(0.05);
  CHECK(shownX(v) > 55 && shownX(v) < 100, "easing in", "%g", shownX(v));
  at(0.1);
  NEAR(shownX(v), 150, 0.5, "half way in half the time");
  at(0.15);
  CHECK(shownX(v) > 200 && shownX(v) < 245, "easing out", "%g", shownX(v));
  CHECK(done == -1, "it has not ended", "%d", done);
  thaw();
  CHECK(spinUntil(^{ return (BOOL)(done >= 0); }) && done == 1, "completion", "%d", done);
  NEAR(shownX(v), 250, 0.01, "arrived");

  done = -1;
  [UIView animateWithDuration:0 animations:^{ v.alpha = 0.5; } completion:^(BOOL f) { done = f; }];
  spinUntil(^{ return (BOOL)(done >= 0); });
  CHECK(done == 1 && v.layer.animationKeys.count == 0, "a duration of zero", "%d", done);
  done = -1;
  [UIView animateWithDuration:0.3 animations:^{} completion:^(BOOL f) { done = f; }];
  spinUntil(^{ return (BOOL)(done >= 0); });
  CHECK(done == 1, "nothing to animate completes too", "%d", done);

  done = -1;
  [UIView animateWithDuration:200 animations:^{ v.alpha = 0; } completion:^(BOOL f) { done = f; }];
  spin(0.02);
  [v.layer removeAllAnimations];
  spinUntil(^{ return (BOOL)(done >= 0); });
  CHECK(done == 0, "removing the animations: finished is NO", "%d", done);
  v.alpha = 1;

  freeze();
  [UIView animateWithDuration:0.2 delay:0.2 options:0 animations:^{ v.center = CGPointMake(50, 50); } completion:nil];
  at(0.19);
  NEAR(shownX(v), 250, 0.01, "a delay keeps the old look");
  at(0.3);
  NEAR(shownX(v), 150, 0.5, "and then moves");
  at(0.41);
  NEAR(shownX(v), 50, 0.01, "to the end");
  thaw();

  [UIView animateWithDuration:0.2 animations:^{
    [UIView performWithoutAnimation:^{
      BOOL old = [UIView areAnimationsEnabled];
      [UIView setAnimationsEnabled:NO];
      v.center = CGPointMake(100, 100);
      [UIView setAnimationsEnabled:old];
    }];
    CHECK([UIView areAnimationsEnabled], "areAnimationsEnabled", "NO");
  }];
  CHECK(v.layer.animationKeys.count == 0, "performWithoutAnimation:", "%lu",
        (unsigned long)v.layer.animationKeys.count);
  [UIView setAnimationsEnabled:NO];
  done = -1;
  [UIView animateWithDuration:3 animations:^{ v.alpha = 0.3; } completion:^(BOOL f) { done = f; }];
  CHECK(v.layer.animationKeys.count == 0, "setAnimationsEnabled:NO", "it animates");
  [UIView setAnimationsEnabled:YES];
  spinUntil(^{ return (BOOL)(done >= 0); });
  CHECK(done == 1, "completion with animations off", "%d", done);
  v.alpha = 1;

  UIView *loose = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];  // in no window: it animates until the next turn of the loop
  done = -1;
  [UIView animateWithDuration:3 animations:^{ loose.alpha = 0.3; } completion:^(BOOL f) { done = f; }];
  CHECK(loose.layer.animationKeys.count == 1 && done == -1, "a view without a window animates", "%lu, %d", (unsigned long)loose.layer.animationKeys.count, done);
  spin(0.1);
  CHECK(loose.layer.animationKeys.count == 0 && done == 0, "and ends at once", "%lu, %d", (unsigned long)loose.layer.animationKeys.count, done);

  // Changing course: the second animation starts from where the first one is.
  freeze();
  [UIView animateWithDuration:0.4 animations:^{ v.center = CGPointMake(300, 100); }];
  at(0.2);
  CGFloat x = shownX(v);
  CHECK(x > 150 && x < 250, "on its way", "%g", x);
  [UIView animateWithDuration:0.4 animations:^{ v.center = CGPointMake(100, 100); }];
  at(0.2);
  NEAR(shownX(v), x, 0.01, "changing course does not jump");
  at(0.61);
  NEAR(shownX(v), 100, 0.01, "it ends where it was sent last");
  thaw();

  UIView *inner = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
  inner.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [v addSubview:inner];
  spin(0.03);
  [UIView animateWithDuration:0.2 animations:^{ v.bounds = CGRectMake(0, 0, 200, 100); }];
  CHECK(inner.layer.animationKeys.count > 0, "a subview resized by its parent animates too", "it does not");

  __block int order = 0, first = 0, second = 0;
  [UIView animateWithDuration:0.1 animations:^{ v.alpha = 0.5; } completion:^(BOOL f) { first = ++order; }];
  [UIView animateWithDuration:0.2 animations:^{ inner.alpha = 0.5; } completion:^(BOOL f) { second = ++order; }];
  spinUntil(^{ return (BOOL)(order == 2); });
  CHECK(first == 1 && second == 2, "completion order", "%d %d", first, second);

  // The view goes before the turn is over: there is nothing to be seen of it, but its end.
  UIView *goes = box();
  __block int ended = 0;
  __block BOOL whole = YES;
  [UIView animateWithDuration:0.1 animations:^{ goes.alpha = 0; } completion:^(BOOL f) { ended++, whole = f; }];
  [goes removeFromSuperview];
  spinUntil(^{ return (BOOL)(ended != 0); });
  CHECK(ended == 1 && !whole && !goes.layer.animationKeys.count, "completion without the view", "%d %d", ended, whole);

  // To nowhere and back: a rectangle inset by more than its size is CGRectNull, whose origin is infinite.
  UIView *null = box();
  CGRect frame = null.frame;
  spin(0.03);
  freeze();
  [UIView animateWithDuration:0.4 animations:^{ null.frame = CGRectInset(CGRectMake(0, 0, 8, 8), 5, 5); }];
  at(0.2);
  CHECK(isinf(shownX(null)), "on the way to nowhere", "%g", shownX(null));
  [UIView animateWithDuration:0.4 animations:^{ null.frame = frame; }];
  at(0.2);
  NEAR(shownX(null), CGRectGetMidX(frame), 0.01, "on the way back from nowhere");
  thaw();
  NEAR(shownX(null), CGRectGetMidX(frame), 0.01, "back from nowhere");
  [null removeFromSuperview];
}

static void springs(void) {
  UIView *v = box();
  __block BOOL done = NO;
  __block CGFloat most = 0;
  freeze();
  [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.3 initialSpringVelocity:0 options:0
                   animations:^{ v.center = CGPointMake(150, 50); } completion:^(BOOL f) { done = YES; }];
  for (int i = 0; i < 100; i++) {
    at(i * 0.005);
    most = MAX(most, shownX(v));
  }
  // The first swing beyond the end is exp(-pi z / sqrt(1 - z z)) of the way for a damping ratio of z.
  NEAR(most, 187.2, 1, "a loose spring overshoots");
  at(0.5);
  NEAR(shownX(v), 150, 1.5, "and is at rest in time");
  thaw();
  CHECK(spinUntil(^{ return done; }), "completion of a spring", "never");
  done = NO;
  most = 0;
  freeze();
  [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:1 initialSpringVelocity:0 options:0
                   animations:^{ v.center = CGPointMake(250, 50); } completion:nil];
  for (int i = 0; i < 60; i++) {
    at(i * 0.005);
    most = MAX(most, shownX(v));
  }
  CHECK(most > 249 && most <= 250.01, "a stiff one does not", "%g", most);
  thaw();
  CASpringAnimation *s = [CASpringAnimation animationWithKeyPath:@"position"];
  CHECK(s.mass == 1 && s.stiffness == 100 && s.damping == 10 && s.initialVelocity == 0, "CASpringAnimation", "wrong");
  CHECK(s.settlingDuration > 1 && s.settlingDuration < 2, "settlingDuration", "%g", s.settlingDuration);
}

static void keyframes(void) {
  UIView *v = box();
  __block int done = -1;
  freeze();
  [UIView animateKeyframesWithDuration:0.4 delay:0 options:UIViewKeyframeAnimationOptionCalculationModeLinear
      animations:^{
        [UIView addKeyframeWithRelativeStartTime:0 relativeDuration:0.5
                                      animations:^{ v.center = CGPointMake(250, 50); }];
        [UIView addKeyframeWithRelativeStartTime:0.5 relativeDuration:0.5
                                      animations:^{ v.center = CGPointMake(50, 50); }];
      } completion:^(BOOL f) { done = f; }];
  struct { double t, x; } way[] = {{0, 50}, {0.2, 250}, {0.4, 50}};
  for (int i = 0; i < 3; i++) {
    at(way[i].t);
    NEAR(shownX(v), way[i].x, 0.5, "keyframes go there and back");
  }
  at(0.1);
  CHECK(shownX(v) > 60 && shownX(v) < 240, "between the first two", "%g", shownX(v));
  thaw();
  spinUntil(^{ return (BOOL)(done >= 0); });
  CHECK(done == 1, "completion of keyframes", "%d", done);

  UIView *a = box(), *b = [[UIView alloc] initWithFrame:a.frame];
  done = -1;
  [UIView transitionFromView:a toView:b duration:0.1 options:UIViewAnimationOptionTransitionCrossDissolve
                  completion:^(BOOL f) { done = f; }];
  CHECK(b.superview == stage && !a.superview, "transitionFromView:toView:", "wrong");
  spinUntil(^{ return (BOOL)(done >= 0); });
  CHECK(done == 1, "its completion", "%d", done);
  done = -1;
  __block BOOL ran = NO;
  [UIView transitionWithView:b duration:0.1 options:UIViewAnimationOptionTransitionFlipFromLeft
      animations:^{ ran = YES; } completion:^(BOOL f) { done = f; }];
  CHECK(ran, "transitionWithView: runs its block at once", "no");
  spinUntil(^{ return (BOOL)(done >= 0); });
  CHECK(done == 1, "completion of transitionWithView:", "%d", done);
}

static void animators(void) {
  UIView *v = box();
  UIViewPropertyAnimator *a =
      [[UIViewPropertyAnimator alloc] initWithDuration:0.2 curve:UIViewAnimationCurveLinear
                                            animations:^{ v.center = CGPointMake(250, 50); }];
  __block NSInteger end = -1;
  [a addCompletion:^(UIViewAnimatingPosition p) { end = p; }];
  CHECK(a.state == UIViewAnimatingStateInactive && !a.running && v.center.x == 50, "a new animator", "wrong");
  [a startAnimation];
  CHECK(a.state == UIViewAnimatingStateActive && a.running && v.center.x == 250, "startAnimation", "%ld",
        (long)a.state);
  spinUntil(^{ return (BOOL)(end >= 0); });
  CHECK(end == UIViewAnimatingPositionEnd && a.state == UIViewAnimatingStateInactive, "it ends", "%ld %ld", (long)end,
        (long)a.state);

  a = [[UIViewPropertyAnimator alloc] initWithDuration:1 curve:UIViewAnimationCurveLinear
                                            animations:^{ v.center = CGPointMake(50, 50); }];
  a.fractionComplete = 0.5;
  CHECK(a.state == UIViewAnimatingStateActive && !a.running, "scrubbing makes it active", "%ld", (long)a.state);
  spin(0.05);
  NEAR(shownX(v), 150, 1, "half way");
  a.fractionComplete = 0.25;
  spin(0.03);
  NEAR(shownX(v), 200, 1, "a quarter of the way");
  end = -1;
  [a addCompletion:^(UIViewAnimatingPosition p) { end = p; }];
  a.reversed = YES;
  [a startAnimation];
  spinUntil(^{ return (BOOL)(end >= 0); });
  CHECK(end == UIViewAnimatingPositionStart, "reversed, it ends at the start", "%ld", (long)end);
  NEAR(v.center.x, 250, 0.01, "and the model is back");

  a = [[UIViewPropertyAnimator alloc] initWithDuration:1 dampingRatio:1
                                            animations:^{ v.center = CGPointMake(50, 50); }];
  end = -1;
  [a addCompletion:^(UIViewAnimatingPosition p) { end = p; }];
  [a startAnimation];
  spin(0.1);
  [a pauseAnimation];
  CGFloat x = shownX(v);
  spin(0.1);
  CHECK(!a.running && fabs(shownX(v) - x) < 0.5, "pauseAnimation", "%g %g", x, shownX(v));
  [a stopAnimation:NO];
  CHECK(a.state == UIViewAnimatingStateStopped, "stopAnimation:NO", "%ld", (long)a.state);
  [a finishAnimationAtPosition:UIViewAnimatingPositionCurrent];
  CHECK(end == UIViewAnimatingPositionCurrent && a.state == UIViewAnimatingStateInactive,
        "finishAnimationAtPosition:", "%ld", (long)end);
  CHECK(fabs(v.center.x - x) < 1, "it stays where it was", "%g %g", v.center.x, x);
}

#define FRAME (1.0 / 60)
@interface Ticker : NSObject
@property(nonatomic) int ticks;
@property(nonatomic) CFTimeInterval first, last, shortest, target;
@end
@implementation Ticker
- (void)tick:(CADisplayLink *)l {
  if (_ticks++) _shortest = _ticks == 2 ? l.timestamp - _last : MIN(_shortest, l.timestamp - _last);
  else _first = l.timestamp;
  _last = l.timestamp;
  _target = l.targetTimestamp - l.timestamp;
}
@end
// Ticks may be missed but never come closer together than they were asked for, or in a burst.
static void links(void) {
  Ticker *t = [Ticker new], *slow = [Ticker new];
  CADisplayLink *l = [CADisplayLink displayLinkWithTarget:t selector:@selector(tick:)];
  CADisplayLink *s = [CADisplayLink displayLinkWithTarget:slow selector:@selector(tick:)];
  s.preferredFramesPerSecond = 15;
  double began = CACurrentMediaTime();
  [l addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
  [s addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
  CHECK(spinUntil(^{ return (BOOL)(slow.ticks >= 4); }), "display links run", "%d %d", t.ticks, slow.ticks);
  CHECK(t.first > began - FRAME && t.last <= CACurrentMediaTime(), "timestamp", "%g", t.first - began);
  CHECK(t.shortest > 0.9 * FRAME && t.ticks <= (t.last - t.first) / FRAME + 1.1, "CADisplayLink", "%d ticks in %g s",
        t.ticks, t.last - t.first);
  CHECK(slow.shortest > 3.9 * FRAME && slow.ticks <= t.ticks, "preferredFramesPerSecond", "%d ticks, %g s apart",
        slow.ticks, slow.shortest);
  NEAR(t.target, FRAME, 1e-6, "targetTimestamp");
  NEAR(slow.target, 4 * FRAME, 1e-6, "targetTimestamp of a slow one");
  l.paused = YES;
  int before = t.ticks;
  spin(0.1);
  CHECK(t.ticks == before, "paused", "%d", t.ticks - before);
  [l invalidate];
  before = slow.ticks;
  [s invalidate];
  spin(0.1);
  CHECK(slow.ticks == before, "invalidated", "%d", slow.ticks - before);

  // On a thread of the app's own, as players have it, and for the main loop from another thread.
  Ticker *own = [Ticker new], *here = [Ticker new], *never = [Ticker new];
  l = [CADisplayLink displayLinkWithTarget:own selector:@selector(tick:)];
  s = [CADisplayLink displayLinkWithTarget:here selector:@selector(tick:)];
  __block BOOL ended = NO;
  [NSThread detachNewThreadWithBlock:^{
    [s addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    CADisplayLink *brief = [CADisplayLink displayLinkWithTarget:never selector:@selector(tick:)];
    [brief addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    [brief removeFromRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    [l addToRunLoop:[NSRunLoop currentRunLoop] forMode:NSDefaultRunLoopMode];
    while (own.ticks < 5) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    [l invalidate];
    ended = YES;
  }];
  CHECK(spinUntil(^{ return (BOOL)(ended && here.ticks >= 2); }), "display links and other threads", "%d %d", own.ticks,
        here.ticks);
  [s invalidate];
  CHECK(!never.ticks, "a link that another thread adds and removes", "%d ticks", never.ticks);
  CHECK(own.shortest > 0.9 * FRAME && own.ticks < 9, "a display link of a thread", "%d ticks, %g s apart", own.ticks,
        own.shortest);
}

static CGFloat shownAlpha(CALayer *l, CGFloat *red) {
  CGColorRef c = ((CALayer *)l.presentationLayer).backgroundColor;
  if (red) *red = c ? CGColorGetComponents(c)[0] : -1;
  return c ? CGColorGetAlpha(c) : -1;
}
// From and to no colour at all, which fades like a clear one without changing its hue.
static void colours(void) {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
  [stage addSubview:v];
  spin(0);
  CHECK([v.layer valueForKey:@"backgroundColor"] == nil && [v.layer valueForKeyPath:@"shadowPath"] == nil,
        "valueForKey: of no colour", "%s", [[v.layer valueForKey:@"backgroundColor"] description].UTF8String);
  CGFloat red = 0;
  for (int i = 0; i < 2; i++) {
    freeze();
    [UIView animateWithDuration:0.4 delay:0 options:UIViewAnimationOptionCurveLinear
                     animations:^{ v.backgroundColor = i ? nil : UIColor.redColor; } completion:nil];
    for (int j = 1; j < 4; j++) {
      at(j * 0.1);
      NEAR(shownAlpha(v.layer, &red), (i ? 4 - j : j) / 4.0, 0.02, i ? "a fade to no colour" : "a fade from no colour");
      NEAR(red, 1, 0.02, "its hue");
    }
    thaw();
  }
  CALayer *l = [CALayer layer];
  l.frame = CGRectMake(0, 0, 50, 50);
  [stage.layer addSublayer:l];
  spin(0);
  freeze();
  l.backgroundColor = UIColor.redColor.CGColor;
  at(0.125);
  CGFloat a = shownAlpha(l, &red);
  CHECK(a > 0.1 && a < 0.9 && fabs(red - 1) < 0.02, "an implicit fade from no colour", "%g %g", a, red);
  thaw();
  NEAR(shownAlpha(l, NULL), 1, 0, "its end");
  l = [CALayer layer];
  [stage.layer addSublayer:l];
  spin(0);
  freeze();
  CABasicAnimation *b = [CABasicAnimation animationWithKeyPath:@"backgroundColor"];
  b.toValue = (__bridge id)UIColor.redColor.CGColor;
  b.duration = 1;
  [l addAnimation:b forKey:nil];
  at(0.25);
  NEAR(shownAlpha(l, &red), 0.25, 0.02, "toValue alone, from no colour");
  thaw();
}

// A spinner: what never ends is shown at every moment.
static void endless(void) {
  UIView *v = box();
  freeze();
  CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
  k.values = @[ @0.2, @0.4, @0.6, @0.8 ];
  k.calculationMode = kCAAnimationDiscrete;
  k.duration = 0.8;
  k.repeatCount = INFINITY;
  k.removedOnCompletion = NO;
  [v.layer addAnimation:k forKey:@"spin"];
  struct { double t, opacity; } want[] = {{0.1, 0.2}, {0.3, 0.4}, {0.7, 0.8}, {0.9, 0.2}, {8000.5, 0.6}};
  for (int i = 0; i < 5; i++) {
    at(want[i].t);
    NEAR(((CALayer *)v.layer.presentationLayer).opacity, want[i].opacity, 1e-3, "an endless animation");
  }
  thaw();
  [v.layer removeAllAnimations];

  UIActivityIndicatorView *spinner =
      [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
  spinner.hidesWhenStopped = NO;
  freeze();
  [spinner startAnimating];
  [v addSubview:spinner];
  NSMutableSet *looks = [NSMutableSet set];
  for (int i = 0; i < 9; i++) {  // each of its nine values once, the last being the first again
    at((i + 0.5) * 0.8 / 9);
    CALayer *spoke = spinner.layer.sublayers.firstObject;
    [looks addObject:@(roundf(spoke.presentationLayer.opacity * 100))];
  }
  CHECK(looks.count == 8, "UIActivityIndicatorView turns", "%s", looks.description.UTF8String);
  thaw();
}

// The main thread stands still for longer than everything that was started takes.
static void stalls(void) {
  UIView *v = box();
  [Calls take];
  [UIView animateWithDuration:0.3 animations:^{ v.center = CGPointMake(250, 50); }
                   completion:^(BOOL f) { [Calls add:f ? @"third" : @"cut"]; }];
  [UIView animateWithDuration:0.1 animations:^{ v.alpha = 0.5; } completion:^(BOOL f) {
    [Calls add:f ? @"first" : @"cut"];
    [UIView animateWithDuration:0.1 animations:^{ v.alpha = 1; } completion:^(BOOL g) { [Calls add:@"next"]; }];
  }];
  [UIView animateWithDuration:0.1 delay:0.1 options:0 animations:^{ v.bounds = CGRectMake(0, 0, 50, 50); }
                   completion:^(BOOL f) { [Calls add:f ? @"second" : @"cut"]; }];
  Ticker *t = [Ticker new];
  CADisplayLink *l = [CADisplayLink displayLinkWithTarget:t selector:@selector(tick:)];
  [l addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
  __block int fired = 0, sourced = 0;
  NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *x) { fired++; }];
  dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  dispatch_source_set_timer(source, dispatch_time(DISPATCH_TIME_NOW, 0), 20 * NSEC_PER_MSEC, 0);
  dispatch_source_set_event_handler(source, ^{ sourced++; });
  dispatch_resume(source);
  usleep(150000);  // more than the difference between the first and the second
  [CATransaction flush];
  usleep(600000);
  int links = t.ticks, timers = fired, sources = sourced;
  double woke = CACurrentMediaTime();
  __block NSString *order = @"";
  spinUntil(^{
    NSString *more = [Calls take];
    if (more.length) order = order.length ? [NSString stringWithFormat:@"%@ %@", order, more] : more;
    return [order hasSuffix:@"next"];
  });
  double most = (CACurrentMediaTime() - woke) / 0.02 + 2;
  CHECK(t.ticks - links <= most * 0.02 / FRAME, "a display link does not catch up", "%d ticks", t.ticks - links);
  CHECK(fired - timers <= most && fired > timers, "a timer does not catch up", "%d, at most %g", fired - timers, most);
  CHECK(sourced - sources <= most && sourced > sources, "nor does a dispatch source", "%d, at most %g",
        sourced - sources, most);
  spin(0.1);
  SAME(order, @"first second third next", "each ends once, in the order of its time");
  SAME([Calls take], @"", "and not again");
  CHECK(!v.layer.animationKeys.count && v.alpha == 1 && ((CALayer *)v.layer.presentationLayer).opacity == 1, "at rest",
        "%lu", (unsigned long)v.layer.animationKeys.count);
  NEAR(shownX(v), 250, 0.01, "the final place");
  [l invalidate];
  [timer invalidate];
  dispatch_source_cancel(source);
}

// A block on another thread animates nothing, and what waits for its end still hears of it, on the main thread.
@interface Hears : NSObject
@end
@implementation Hears
- (void)didStop:(NSString *)name finished:(NSNumber *)finished context:(void *)context {
  [Calls add:[NSString stringWithFormat:@"%@ %@ %d %s", name, finished, [NSThread isMainThread], (char *)context]];
}
@end
static void elsewhere(void) {
  Hears *hears = [Hears new];
  UIView *all = [[UIView alloc] init], *from = [[UIView alloc] init], *to = [[UIView alloc] init];
  [all addSubview:from];
  void (^ended)(NSString *, BOOL) = ^(NSString *name, BOOL finished) {
    [Calls add:[NSString stringWithFormat:@"%@ %d %d", name, finished, [NSThread isMainThread]]];
  };
  __block NSString *inside = nil;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  UIViewAnimationOptions dissolve = UIViewAnimationOptionTransitionCrossDissolve;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    [UIView animateWithDuration:0.1 animations:^{ all.alpha = 0.5; } completion:^(BOOL f) { ended(@"block", f); }];
    [UIView transitionWithView:all duration:0.1 options:dissolve animations:^{ all.hidden = YES; }
                    completion:^(BOOL f) { ended(@"with", f); }];
    [UIView transitionFromView:from toView:to duration:0.1 options:dissolve
                    completion:^(BOOL f) { ended(@"from", f); }];
    [UIView beginAnimations:@"old" context:"way"];
    [UIView setAnimationDelegate:hears];
    [UIView setAnimationDidStopSelector:@selector(didStop:finished:context:)];
    [UIView setAnimationDuration:3];
    double outer = [UIView inheritedAnimationDuration];
    __block BOOL on = YES;
    [UIView performWithoutAnimation:^{ on = [UIView areAnimationsEnabled]; }];
    [UIView commitAnimations];
    inside = [NSString stringWithFormat:@"%g %d %g", outer, on, [UIView inheritedAnimationDuration]];
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  SAME(inside, @"3 0 0", "every thread has animation blocks of its own");
  CHECK(all.alpha == 0.5 && all.hidden && to.superview == all && !from.superview, "blocks on another thread run",
        "they do not");
  __block NSString *calls = @"";
  spinUntil(^{
    NSString *more = [Calls take];
    if (more.length) calls = calls.length ? [NSString stringWithFormat:@"%@, %@", calls, more] : more;
    return [calls hasSuffix:@"way"];
  });
  SAME([calls stringByReplacingOccurrencesOfString:@"," withString:@""],
       @"block 1 1 with 1 1 from 1 1 old 1 1 way", "completions of blocks on another thread");
}

void animations(void) {
  blocks();
  elsewhere();
  springs();
  keyframes();
  animators();
  links();
  colours();
  endless();
  stalls();
}
