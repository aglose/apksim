// Fields of forces, their regions, and items that move as one.
#import "more.h"

@interface FieldsPage : Page
@end
@implementation FieldsPage {
  UIDynamicAnimator *_animator;
  int _evaluated;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  UIRegion *disc = [[UIRegion alloc] initWithRadius:50], *box = [[UIRegion alloc] initWithSize:CGSizeMake(40, 200)];
  CHECK([disc containsPoint:CGPointMake(0, 49)] && ![disc containsPoint:CGPointMake(40, 40)], "a circle");
  CHECK([box containsPoint:CGPointMake(19, 99)] && ![box containsPoint:CGPointMake(21, 0)], "a rectangle around the middle");
  CHECK([[disc regionByUnionWithRegion:box] containsPoint:CGPointMake(0, 90)] && ![[disc regionByIntersectionWithRegion:box] containsPoint:CGPointMake(0, 90)] &&
        ![[disc regionByDifferenceFromRegion:box] containsPoint:CGPointZero] && [disc.inverseRegion containsPoint:CGPointMake(0, 90)] && [UIRegion.infiniteRegion containsPoint:CGPointMake(1e9, 0)], "put together");
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:[disc regionByDifferenceFromRegion:box] requiringSecureCoding:YES error:nil];
  UIRegion *copy = [NSKeyedUnarchiver unarchivedObjectOfClass:UIRegion.class fromData:data error:nil];
  CHECK([copy containsPoint:CGPointMake(45, 0)] && ![copy containsPoint:CGPointZero], "a region archived");

  _animator = [[UIDynamicAnimator alloc] initWithReferenceView:self.view];
  UIFieldBehavior *spring = [UIFieldBehavior springField], *away = [UIFieldBehavior electricField], *flow = [UIFieldBehavior velocityFieldWithVector:CGVectorMake(100, 0)];
  CHECK(spring.strength == 1 && spring.falloff == 0 && spring.minimumRadius > 0 && spring.direction.dx == 0 && spring.items.count == 0, "as documented at first");
  // A strong spring with drag brings its item to the middle; the item beside its region stays.
  UIView *a = [self box:CGRectMake(20, 100, 40, 40)], *b = [self box:CGRectMake(20, 300, 40, 40)];
  spring.position = CGPointMake(150, 150);
  spring.strength = 20;
  spring.region = [[UIRegion alloc] initWithRadius:140];
  UIFieldBehavior *drag = [UIFieldBehavior dragField];
  drag.strength = 2;
  for (UIView *v in @[ a, b ]) [spring addItem:v], [drag addItem:v];
  // Same charges part.
  UIView *plus = [self box:CGRectMake(200, 400, 40, 40)], *none = [self box:CGRectMake(120, 400, 40, 40)];
  away.position = CGPointMake(180, 420);
  away.strength = 5;
  [away addItem:plus];
  [away addItem:none];
  UIDynamicItemBehavior *charged = [[UIDynamicItemBehavior alloc] initWithItems:@[ plus ]];
  charged.charge = 1;
  // A flow is as fast as it says, whatever else pulls.
  UIView *leaf = [self box:CGRectMake(20, 500, 40, 40)];
  UIGravityBehavior *gravity = [[UIGravityBehavior alloc] initWithItems:@[ leaf ]];
  [flow addItem:leaf];
  UIFieldBehavior *own = [UIFieldBehavior fieldWithEvaluationBlock:^(UIFieldBehavior *f, CGPoint p, CGVector v, CGFloat mass, CGFloat charge, NSTimeInterval dt) {
    if (!self->_evaluated++) CHECK(fabs(mass - 0.16) < 0.001 && dt > 0 && dt < 0.02 && f.strength == 1, "what a block is told (%g %g)", mass, dt);
    return CGVectorMake(0, -100 * mass);
  }];
  UIView *up = [self box:CGRectMake(300, 500, 40, 40)];
  [own addItem:up];
  // Two that fall as one onto the floor, turned by nothing.
  UIView *left = [self box:CGRectMake(200, 200, 30, 30)], *right = [self box:CGRectMake(260, 200, 30, 60)];
  UIDynamicItemGroup *pair = [[UIDynamicItemGroup alloc] initWithItems:@[ left, right ]];
  CHECK(CGRectEqualToRect(pair.bounds, CGRectMake(0, 0, 90, 60)) && CGPointEqualToPoint(pair.center, CGPointMake(245, 230)), "the bounds of a group");
  UIFieldBehavior *down = [UIFieldBehavior linearGravityFieldWithVector:CGVectorMake(0, 1)];
  [down addItem:pair];
  UICollisionBehavior *floor = [[UICollisionBehavior alloc] initWithItems:@[ pair ]];
  [floor addBoundaryWithIdentifier:@"floor" fromPoint:CGPointMake(0, 380) toPoint:CGPointMake(400, 380)];
  for (UIDynamicBehavior *one in @[ spring, drag, away, charged, flow, gravity, own, down, floor ]) [_animator addBehavior:one];
  double began = _animator.elapsedTime;
  after(1.5, ^{
    double t = self->_animator.elapsedTime - began;
    CHECK(hypot(a.center.x - 150, a.center.y - 150) < 5, "a spring's middle (%g %g)", a.center.x, a.center.y);
    CHECK(b.center.y == 320, "outside the region");
    CHECK(plus.center.x > 260 && fabs(plus.center.y - 420) < 0.1 && none.center.x == 140, "only what is charged (%g)", plus.center.x);
    CHECK(fabs(leaf.center.x - 40 - 100 * t) < 5 && leaf.center.y < 522, "a flow (%g after %g)", leaf.center.x, t);
    CHECK(up.center.y < 480 && self->_evaluated > 10, "the app's own field");
    CGFloat lowest = MAX(CGRectGetMaxY(left.frame), CGRectGetMaxY(right.frame));
    CHECK(lowest > 370 && lowest < 383 && fabs(hypot(right.center.x - left.center.x, right.center.y - left.center.y) - hypot(60, 15)) < 0.5, "a group on the floor (%g)", lowest);
    [self->_animator removeAllBehaviors];
    [self turning];
  });
}
- (UIView *)box:(CGRect)frame {
  UIView *v = [[UIView alloc] initWithFrame:frame];
  v.backgroundColor = hue(0.6);
  [self.view addSubview:v];
  return v;
}
- (void)turning {  // against the clock: from the right of the middle, up first
  UIView *v = [self box:CGRectMake(280, 280, 40, 40)], *w = [self box:CGRectMake(100, 600, 40, 40)], *n = [self box:CGRectMake(300, 600, 40, 40)];
  UIFieldBehavior *vortex = [UIFieldBehavior vortexField], *magnet = [UIFieldBehavior magneticField], *noise = [UIFieldBehavior noiseFieldWithSmoothness:0.5 animationSpeed:1];
  vortex.position = CGPointMake(200, 300);
  [vortex addItem:v];
  [magnet addItem:w];
  noise.strength = 10;
  [noise addItem:n];
  UIDynamicItemBehavior *charged = [[UIDynamicItemBehavior alloc] initWithItems:@[ w ]];
  charged.charge = 1;
  [charged addLinearVelocity:CGPointMake(100, 0) forItem:w];
  for (UIDynamicBehavior *b in @[ vortex, magnet, noise, charged ]) [_animator addBehavior:b];
  after(0.25, ^{
    CGPoint speed = [charged linearVelocityForItem:w];
    CHECK(v.center.y < 300 && fabs(v.center.x - 300) < 5, "a vortex (%g %g)", v.center.x, v.center.y);
    CHECK(fabs(hypot(speed.x, speed.y) - 100) < 0.1 && speed.y < -10, "a magnet turns what moves (%g %g)", speed.x, speed.y);
    CHECK(!CGPointEqualToPoint(n.center, CGPointMake(320, 620)), "noise");
    [self->_animator removeAllBehaviors];
    say(@"done Fields");
  });
}
@end
