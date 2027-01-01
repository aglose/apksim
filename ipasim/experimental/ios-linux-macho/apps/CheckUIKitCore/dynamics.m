// UIKit Dynamics: what the documentation says of magnitudes and densities, where things come to rest, and who is told.
#import "check.h"

@interface Dynamics : NSObject <UICollisionBehaviorDelegate, UIDynamicAnimatorDelegate>
@property(nonatomic) int resumed, paused;
@property(nonatomic) NSMutableArray<NSString *> *hits;
@end
@implementation Dynamics
- (void)dynamicAnimatorWillResume:(UIDynamicAnimator *)a { _resumed++; }
- (void)dynamicAnimatorDidPause:(UIDynamicAnimator *)a { _paused++; }
- (void)collisionBehavior:(UICollisionBehavior *)b
      beganContactForItem:(id<UIDynamicItem>)item
   withBoundaryIdentifier:(id<NSCopying>)name
                  atPoint:(CGPoint)p {
  [_hits addObject:[NSString stringWithFormat:@"+%@ at %.0f", name, p.y]];
}
- (void)collisionBehavior:(UICollisionBehavior *)b
      endedContactForItem:(id<UIDynamicItem>)item
   withBoundaryIdentifier:(id<NSCopying>)name {
  [_hits addObject:[NSString stringWithFormat:@"-%@", name]];
}
- (void)collisionBehavior:(UICollisionBehavior *)b
      beganContactForItem:(id<UIDynamicItem>)item
                 withItem:(id<UIDynamicItem>)other
                  atPoint:(CGPoint)p {
  [_hits addObject:[NSString stringWithFormat:@"%ld on %ld", (long)[(UIView *)item tag], (long)[(UIView *)other tag]]];
}
@end

static UIView *box(UIView *in, int tag, CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(x, y, w, h)];
  v.tag = tag;
  [in addSubview:v];
  return v;
}
static BOOL rests(UIDynamicAnimator *a) { return spinUntil(^{ return (BOOL)!a.running; }); }
static double turned(UIView *v) { return atan2(v.transform.b, v.transform.a); }

static void falling(void) {
  UIView *room = box(stage, 0, 0, 0, 300, 400), *v = box(room, 1, 100, 0, 100, 50),
         *w = box(room, 2, 100, -80, 100, 50);
  Dynamics *told = [Dynamics new];
  told.hits = [NSMutableArray array];
  UIDynamicAnimator *a = [[UIDynamicAnimator alloc] initWithReferenceView:room];
  a.delegate = told;
  CHECK(!a.running && a.elapsedTime == 0 && a.referenceView == room, "a new animator", "%d", a.running);
  UIGravityBehavior *g = [[UIGravityBehavior alloc] initWithItems:@[ v ]];
  CHECK(g.magnitude == 1 && fabs(g.angle - M_PI_2) < 1e-6, "gravity", "%g to %g", g.magnitude, g.angle);
  __block double time = 0, way = 0;
  __weak UIDynamicAnimator *weak = a;
  g.action = ^{
    if (weak.elapsedTime < 0.6) time = weak.elapsedTime, way = v.center.y - 25;
  };
  [a addBehavior:g];
  CHECK(a.running && told.resumed == 1 && g.dynamicAnimator == a, "it runs", "%d", told.resumed);
  CHECK(spinUntil(^{ return (BOOL)(a.elapsedTime > 0.3); }) && way > 0, "it falls", "%g", way);
  CHECK(fabs(way - 500 * time * time) < 0.02 * way + 1, "1000 points a second, every second", "%g in %g", way, time);

  // The floor, one on the other, and a ledge that has a name.
  [a removeAllBehaviors];
  CHECK(rests(a) && told.paused == 1 && !a.behaviors.count, "it ends with its behaviors", "%d", told.paused);
  v.center = CGPointMake(150, 25);
  UIView *third = box(room, 3, 10, 0, 40, 40);
  UICollisionBehavior *c = [[UICollisionBehavior alloc] initWithItems:@[ v, w, third ]];
  c.collisionDelegate = told;
  c.translatesReferenceBoundsIntoBoundary = NO;
  [c addBoundaryWithIdentifier:@"floor" fromPoint:CGPointMake(-500, 400) toPoint:CGPointMake(900, 400)];
  [c addBoundaryWithIdentifier:@"ledge" fromPoint:CGPointMake(0, 200) toPoint:CGPointMake(60, 200)];
  SAME(c.boundaryIdentifiers, (@[ @"floor", @"ledge" ]), "boundaryIdentifiers");
  [g addItem:w];
  [g addItem:third];
  UIDynamicBehavior *both = [UIDynamicBehavior new];
  [both addChildBehavior:g];
  [both addChildBehavior:c];
  [a addBehavior:both];
  CHECK(c.dynamicAnimator == a && a.behaviors.count == 1, "the children of a behavior", "%d", (int)a.behaviors.count);
  CHECK(rests(a) && told.paused == 2, "everything lies still", "%d", told.paused);
  NEAR(v.center.y, 375, 0.6, "on the floor");
  NEAR(w.center.y, 325, 1.2, "on the other");
  NEAR(third.center.y, 180, 0.6, "on the ledge");
  NEAR(turned(v) + turned(w), 0, 0.02, "none has turned");
  CHECK([told.hits containsObject:@"+floor at 400"] && [told.hits containsObject:@"+ledge at 200"] &&
            [told.hits containsObject:@"1 on 2"],
        "who touched what", "%s", told.hits.description.UTF8String);
  [c removeBoundaryWithIdentifier:@"ledge"];
  CHECK(a.running && rests(a), "without the ledge", "it does not run");
  NEAR(third.center.y, 380, 0.6, "it falls to the floor");
  CHECK([told.hits containsObject:@"-ledge"], "it left the ledge", "%s", told.hits.description.UTF8String);
  NSArray *low = [a itemsInRect:CGRectMake(0, 351, 300, 100)];
  CHECK(low.count == 2 && [low containsObject:v], "itemsInRect:", "%s", low.description.UTF8String);
  [room removeFromSuperview];
}

static void pulling(void) {
  UIView *room = box(stage, 0, 0, 0, 300, 400);
  UIDynamicAnimator *a = [[UIDynamicAnimator alloc] initWithReferenceView:room],
                    *b = [[UIDynamicAnimator alloc] initWithReferenceView:room],
                    *c = [[UIDynamicAnimator alloc] initWithReferenceView:room],
                    *d = [[UIDynamicAnimator alloc] initWithReferenceView:room];
  // To a point, and upright again.
  UIView *v = box(room, 1, 10, 10, 80, 60);
  v.transform = CGAffineTransformMakeRotation(0.7);
  UISnapBehavior *snap = [[UISnapBehavior alloc] initWithItem:v snapToPoint:CGPointMake(200, 300)];
  CHECK(snap.damping == 0.5, "damping", "%g", snap.damping);
  [a addBehavior:snap];
  // On a stick, and on a spring.
  UIView *w = box(room, 2, 230, 80, 40, 40), *x = box(room, 3, 20, 200, 40, 40);
  UIAttachmentBehavior *stick = [[UIAttachmentBehavior alloc] initWithItem:w attachedToAnchor:CGPointMake(150, 100)];
  NEAR(stick.length, 100, 1e-6, "the length is what it was");
  __block double least = 1e9, most = 0, lowest = 0;
  stick.action = ^{
    double far = hypot(w.center.x - 150, w.center.y - 100);
    least = fmin(least, far), most = fmax(most, far), lowest = fmax(lowest, w.center.y);
  };
  UIDynamicItemBehavior *air = [[UIDynamicItemBehavior alloc] initWithItems:@[ w ]];
  CHECK(air.density == 1 && air.allowsRotation && !air.anchored, "an item", "%g", air.density);
  air.resistance = 2;
  [b addBehavior:stick];
  [b addBehavior:air];
  [b addBehavior:[[UIGravityBehavior alloc] initWithItems:@[ w ]]];
  UIAttachmentBehavior *spring = [[UIAttachmentBehavior alloc] initWithItem:x attachedToAnchor:CGPointMake(40, 220)];
  spring.frequency = 2;
  spring.damping = 0.6;
  spring.length = 0;
  spring.anchorPoint = CGPointMake(140, 320);
  [c addBehavior:spring];
  // Pushed: 100 by 100 points by 1 get 100 points a second faster every second, half of them twice that.
  UIView *y = box(room, 4, 0, 0, 100, 100), *z = box(room, 5, 0, 200, 100, 50);
  UIPushBehavior *push = [[UIPushBehavior alloc] initWithItems:@[ y, z ] mode:UIPushBehaviorModeContinuous];
  push.pushDirection = CGVectorMake(1, 0);
  UIDynamicItemBehavior *items = [[UIDynamicItemBehavior alloc] initWithItems:@[ y, z ]];
  [items addLinearVelocity:CGPointMake(0, 30) forItem:y];
  [d addBehavior:items];
  [d addBehavior:push];
  __weak UIDynamicAnimator *weak = d;
  __block double time = 0;
  __block CGPoint slow, fast;
  items.action = ^{
    time = weak.elapsedTime;
    slow = [items linearVelocityForItem:y], fast = [items linearVelocityForItem:z];
    if (time > 0.4) push.active = NO;
  };
  CHECK(spinUntil(^{ return (BOOL)(!push.active); }), "a push", "%g", time);
  NEAR(slow.x, 100 * time, 1, "the speed of a push");
  NEAR(fast.x, 200 * time, 2, "of what weighs half as much");
  NEAR(slow.y, 30, 1e-6, "addLinearVelocity:");
  [d removeAllBehaviors];

  CHECK(rests(a), "a snap ends", "it does not");
  CHECK(hypot(v.center.x - 200, v.center.y - 300) < 0.2, "at its point", "%g,%g", v.center.x, v.center.y);
  NEAR(turned(v), 0, 0.01, "upright");
  CHECK(rests(b), "a pendulum ends", "it does not");
  CHECK(least > 98 && most < 102 && lowest > 198, "the stick is stiff", "%g to %g, down to %g", least, most, lowest);
  CHECK(fabs(w.center.x - 150) < 2, "it hangs down", "%g", w.center.x);
  CHECK(rests(c) && hypot(x.center.x - 140, x.center.y - 320) < 0.5, "a spring", "%g,%g", x.center.x, x.center.y);
  // Moved by the app, and told so.
  v.center = CGPointMake(20, 20);
  [a updateItemUsingCurrentState:v];
  CHECK(a.running && rests(a) && fabs(v.center.x - 200) < 0.2, "updateItemUsingCurrentState:", "%g", v.center.x);
  [room removeFromSuperview];
}

// Snapped, dragged away by the app, and snapped again, as cards that are thrown are: it starts where the app left it.
static void again(void) {
  UIView *room = box(stage, 0, 0, 0, 300, 400);
  UIDynamicAnimator *a = [[UIDynamicAnimator alloc] initWithReferenceView:room];
  __weak UIView *gone;
  @autoreleasepool {
    UIView *v = box(room, 1, 100, 100, 40, 40);
    gone = v;
    UIDynamicBehavior *both = [UIDynamicBehavior new];
    UISnapBehavior *snap;
    for (int i = 0; i < 4; i++) {
      snap = [[UISnapBehavior alloc] initWithItem:v snapToPoint:CGPointMake(200, 300)];
      UIGravityBehavior *g = [[UIGravityBehavior alloc] initWithItems:@[ v ]];
      g.magnitude = 0;
      [both addChildBehavior:snap];
      if (!i) [a addBehavior:both];
      CHECK([a itemsInRect:CGRectMake(0, 0, 150, 150)].count == 1, "it starts where it is", "%d", i);
      CHECK(rests(a) && fabs(v.center.x - 200) < 0.2, "and snaps", "%d: %g", i, v.center.x);
      if (i == 1) [a addBehavior:g];
      [both removeChildBehavior:snap];
      if (i == 1) [g removeItem:v], [a removeBehavior:g];
      if (i == 2) [a removeAllBehaviors], [a addBehavior:both];
      v.center = CGPointMake(20 + i, 20);
    }
    [v removeFromSuperview];
  }
  CHECK(!gone, "an item is not kept", "it is");
  [room removeFromSuperview];
}

// Two items: a rope, a hinge, and glued.
static void tied(void) {
  UIView *room = box(stage, 0, 0, 0, 300, 400);
  UIView *top[3], *low[3];
  UIDynamicAnimator *a = [[UIDynamicAnimator alloc] initWithReferenceView:room];
  UIDynamicItemBehavior *nailed = [UIDynamicItemBehavior new], *air = [UIDynamicItemBehavior new];
  UIGravityBehavior *g = [UIGravityBehavior new];
  nailed.anchored = YES;
  air.resistance = air.angularResistance = 3;
  for (int i = 0; i < 3; i++) {
    top[i] = box(room, 0, 100 * i, 100, 40, 40);
    low[i] = box(room, 0, 100 * i + 40, 100, 40, 40);
    [nailed addItem:top[i]];
    [g addItem:top[i]];
    [g addItem:low[i]];
    [air addItem:low[i]];
  }
  UIAttachmentBehavior *rope = [UIAttachmentBehavior limitAttachmentWithItem:top[0] offsetFromCenter:UIOffsetZero
                                                              attachedToItem:low[0] offsetFromCenter:UIOffsetZero];
  rope.length = 90;
  CHECK(rope.attachedBehaviorType == UIAttachmentBehaviorTypeItems && rope.items.count == 2, "a rope", "%g",
        rope.length);
  UIDynamicBehavior *all[] = {nailed, air, g, rope,
                              [UIAttachmentBehavior pinAttachmentWithItem:top[1] attachedToItem:low[1]
                                                         attachmentAnchor:CGPointMake(120, 140)],
                              [UIAttachmentBehavior fixedAttachmentWithItem:top[2] attachedToItem:low[2]
                                                           attachmentAnchor:CGPointMake(240, 120)]};
  for (int i = 0; i < 6; i++) [a addBehavior:all[i]];
  CHECK(rests(a), "what is tied ends", "it does not");
  for (int i = 0; i < 3; i++)
    CHECK(top[i].center.x == 100 * i + 20 && top[i].center.y == 120, "anchored", "%d moved", i);
  CHECK(fabs(low[0].center.x - 20) < 2 && fabs(low[0].center.y - 210) < 1.5, "the rope is tight", "%g,%g",
        low[0].center.x, low[0].center.y);
  CGPoint pin = [low[1] convertPoint:CGPointMake(-20, 40) toView:room];
  CHECK(hypot(pin.x - 120, pin.y - 140) < 1.5, "the hinge holds", "%g,%g", pin.x, pin.y);
  CHECK(fabs(low[1].center.x - 120) < 2 && low[1].center.y > 160, "and turns", "%g,%g", low[1].center.x,
        low[1].center.y);
  CHECK(fabs(low[2].center.x - 260) < 1 && fabs(low[2].center.y - 120) < 1.5 && fabs(turned(low[2])) < 0.03,
        "glued is glued", "%g,%g %g", low[2].center.x, low[2].center.y, turned(low[2]));
  [room removeFromSuperview];
}

// Balls that bounce off the walls, and a push beside the middle, which turns.
@interface Ball : UIView
@end
@implementation Ball
- (UIDynamicItemCollisionBoundsType)collisionBoundsType { return UIDynamicItemCollisionBoundsTypeEllipse; }
@end
static void bouncing(void) {
  UIView *room = box(stage, 0, 0, 0, 300, 300);
  UIView *v = [[Ball alloc] initWithFrame:CGRectMake(100, 50, 40, 40)], *w = box(room, 2, 200, 100, 60, 60);
  [room addSubview:v];
  UIDynamicAnimator *a = [[UIDynamicAnimator alloc] initWithReferenceView:room];
  UICollisionBehavior *walls = [[UICollisionBehavior alloc] initWithItems:@[ v ]];
  walls.translatesReferenceBoundsIntoBoundary = YES;
  UIDynamicItemBehavior *rubber = [[UIDynamicItemBehavior alloc] initWithItems:@[ v ]];
  rubber.elasticity = 1;
  __block double low = 0, high = 1e9;
  rubber.action = ^{
    low = fmax(low, v.center.y);
    if (low > 270 && v.center.y < low - 20) high = fmin(high, v.center.y);  // on its way up again
  };
  [a addBehavior:rubber];
  [a addBehavior:walls];
  [a addBehavior:[[UIGravityBehavior alloc] initWithItems:@[ v ]]];
  UIPushBehavior *flick = [[UIPushBehavior alloc] initWithItems:@[ w ] mode:UIPushBehaviorModeInstantaneous];
  [flick setAngle:-M_PI_2 magnitude:0.2];
  [flick setTargetOffsetFromCenter:UIOffsetMake(20, 0) forItem:w];
  [a addBehavior:flick];
  CHECK(spinUntil(^{ return (BOOL)(high < 1e9 && v.center.y > high + 5); }), "it bounces", "down to %g", low);
  CHECK(high < 110 && high > 60 && low < 281, "nearly as high as it was", "%g to %g", low, high);
  CHECK(!flick.active && w.center.y < 130 && turned(w) < -0.05, "a push turns", "%g", turned(w));
  [room removeFromSuperview];
}

void dynamics(void) {
  falling();
  pulling();
  again();
  tied();
  bouncing();
}
