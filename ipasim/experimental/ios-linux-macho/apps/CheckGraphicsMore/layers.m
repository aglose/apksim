// Replicas with colours of their own, values in nibs, and views that move where the constraints leave a choice.
#import "check.h"

static CGContextRef shown(CALayer *l, int w, int h) CF_RETURNS_RETAINED {
  CGContextRef c = bitmap((size_t)w, (size_t)h);
  CGContextTranslateCTM(c, 0, h);
  CGContextScaleCTM(c, 1, -1);
  [l renderInContext:c];
  return c;
}
static CGColorRef color(CGFloat r, CGFloat g, CGFloat b, CGFloat a) { return [UIColor colorWithRed:r green:g blue:b alpha:a].CGColor; }

static void replicas(void) {
  CAReplicatorLayer *r = [CAReplicatorLayer layer];
  r.bounds = CGRectMake(0, 0, 80, 20);
  r.anchorPoint = CGPointZero;
  CALayer *dot = [CALayer layer];
  dot.frame = CGRectMake(5, 5, 10, 10);
  dot.backgroundColor = color(1, 1, 1, 1);
  CALayer *half = [CALayer layer];
  half.frame = CGRectMake(5, 0, 5, 5);
  half.backgroundColor = color(1, .5, 0, .5);
  [dot addSublayer:half];
  [r addSublayer:dot];
  r.instanceCount = 4;
  r.instanceTransform = CATransform3DMakeTranslation(20, 0, 0);
  r.instanceColor = color(1, .5, .25, 1);
  r.instanceRedOffset = -.5;
  r.instanceBlueOffset = .25;
  r.instanceAlphaOffset = -.25;
  CGContextRef c = shown(r, 80, 20);
  PIXEL(at(c, 7, 12), 255, 128, 64, 255, 2, "the first of the replicas");
  PIXEL(at(c, 27, 12), 128, 128, 128, 191, 2, "the second");
  PIXEL(at(c, 47, 12), 0, 128, 191, 128, 2, "the third");
  PIXEL(at(c, 67, 12), 0, 128, 255, 64, 3, "the fourth, whose red stays at nothing");
  PIXEL(at(c, 12, 7), 255, 96, 32, 255, 2, "what mixes is mixed before it is coloured");
  CHECK(at(c, 2, 2).a == 0 && at(c, 22, 10).a == 0, "between them", "%d", at(c, 22, 10).a);
  CGContextRelease(c);
  CAReplicatorLayer *copy = [[CAReplicatorLayer alloc] initWithLayer:r];
  NEAR(copy.instanceRedOffset, -.5, 0, "a copy's offset");
  // Beside its bounds, and turned
  dot.shadowOpacity = 1, dot.shadowRadius = 0, dot.shadowOffset = CGSizeMake(0, 10), dot.shadowColor = color(1, 1, 1, 1);
  r.instanceCount = 1;
  c = shown(r, 80, 40);
  PIXEL(at(c, 7, 22), 255, 128, 64, 255, 2, "a shadow is coloured too");
  CGContextRelease(c);
}

static void choices(void) {
  UIView *r = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 300, 200)], *a = [UIView new], *b = [UIView new];
  for (UIView *v in @[ a, b ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [r addSubview:v];
  }
  [NSLayoutConstraint activateConstraints:@[
    [a.topAnchor constraintEqualToAnchor:r.topAnchor constant:10], [a.heightAnchor constraintEqualToConstant:30], [a.widthAnchor constraintEqualToConstant:40],
    [a.leadingAnchor constraintGreaterThanOrEqualToAnchor:r.leadingAnchor constant:20], [a.trailingAnchor constraintLessThanOrEqualToAnchor:r.trailingAnchor],
    [b.topAnchor constraintEqualToAnchor:a.bottomAnchor], [b.leadingAnchor constraintEqualToAnchor:a.leadingAnchor], [b.widthAnchor constraintEqualToConstant:5], [b.heightAnchor constraintEqualToConstant:5]
  ]];
  [r layoutIfNeeded];
  CGRect was = a.frame;
  int moved = 0;
  BOOL valid = YES;
  for (int i = 0; i < 20; i++) {
    [a exerciseAmbiguityInLayout];
    [r layoutIfNeeded];
    CGRect f = a.frame;
    moved += !CGRectEqualToRect(f, was);
    valid &= f.origin.y == 10 && f.size.height == 30 && f.size.width == 40 && f.origin.x >= 20 && f.origin.x <= 260 && b.frame.origin.x == f.origin.x && b.frame.origin.y == 40;
    was = f;
  }
  CHECK(moved > 10, "a view that may be anywhere", "moved %d times of 20", moved);
  CHECK(valid, "where the constraints let it be", "%s", NSStringFromCGRect(was).UTF8String);
  [a.leadingAnchor constraintEqualToAnchor:r.leadingAnchor constant:50].active = YES;
  [r layoutIfNeeded];
  [a exerciseAmbiguityInLayout];
  [r layoutIfNeeded];
  CHECK(CGRectEqualToRect(a.frame, CGRectMake(50, 10, 40, 30)), "without a choice it stays", "%s", NSStringFromCGRect(a.frame).UTF8String);
}
void layers(void) {
  replicas();
  choices();
}

void nibs(void) {
  UIView *v = [[UINib nibWithNibName:@"Values" bundle:nil] instantiateWithOwner:nil options:nil].firstObject;
  CALayer *l = v.layer;
  SAME([l valueForKey:@"point"], [NSValue valueWithCGPoint:CGPointMake(1, 2)], "a nib's point");
  SAME([l valueForKey:@"edges"], [NSValue valueWithUIEdgeInsets:UIEdgeInsetsMake(1, 2, 3, 4)], "a nib's insets");
  SAME([l valueForKey:@"range"], [NSValue valueWithRange:NSMakeRange(5, 6)], "a nib's range");
  SAME([l valueForKey:@"turn"], [NSValue valueWithCGAffineTransform:CGAffineTransformMake(0, 1, -1, 0, 7, 8)], "a nib's transform");
  SAME([l valueForKey:@"offset"], [NSValue valueWithUIOffset:UIOffsetMake(3, -4)], "a nib's offset");
}
