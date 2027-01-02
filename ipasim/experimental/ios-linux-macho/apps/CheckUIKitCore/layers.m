#import "check.h"

static CALayer *box(CGFloat x, CGFloat y, CGFloat w, CGFloat h, UIColor *c) {
  CALayer *l = [CALayer layer];
  l.frame = CGRectMake(x, y, w, h);
  l.backgroundColor = c.CGColor;
  return l;
}

static void model(void) {
  CALayer *l = [CALayer layer];
  CHECK(l.opacity == 1 && !l.hidden && !l.masksToBounds && l.cornerRadius == 0 && l.borderWidth == 0, "defaults",
        "wrong");
  POINT(l.anchorPoint, 0.5, 0.5, "anchorPoint");
  CHECK(l.shadowOpacity == 0 && l.shadowRadius == 3 && l.shadowOffset.width == 0 && l.shadowOffset.height == -3,
        "shadow", "%g %g", l.shadowRadius, l.shadowOffset.height);
  CHECK(l.backgroundColor == NULL && l.sublayers == nil && l.contents == nil && l.mask == nil, "empty", "wrong");
  SAME(l.contentsGravity, kCAGravityResize, "contentsGravity");
  l.frame = CGRectMake(10, 20, 100, 50);
  POINT(l.position, 60, 45, "position from the frame");
  l.anchorPoint = CGPointMake(0, 0);
  RECT(l.frame, 60, 45, 100, 50, "a new anchor point moves the frame");
  l.position = CGPointMake(10, 20);
  l.transform = CATransform3DMakeRotation(M_PI_2, 0, 0, 1);
  RECT(l.frame, -40, 20, 50, 100, "turned about the anchor point");

  CALayer *p = [CALayer layer], *a = [CALayer layer], *b = [CALayer layer], *c = [CALayer layer], *d = [CALayer layer];
  [p addSublayer:a];
  [p insertSublayer:b atIndex:0];
  [p insertSublayer:c above:b];
  SAME(p.sublayers, (@[ b, c, a ]), "sublayers");
  [p insertSublayer:a below:b];
  SAME(p.sublayers, (@[ a, b, c ]), "insertSublayer:below: moves");
  [p replaceSublayer:b with:d];
  SAME(p.sublayers, (@[ a, d, c ]), "replaceSublayer:with:");
  CHECK(b.superlayer == nil && d.superlayer == p, "superlayer", "wrong");
  [a removeFromSuperlayer];
  CHECK(p.sublayers.count == 2, "removeFromSuperlayer", "%lu", (unsigned long)p.sublayers.count);
}

static void values(void) {
  CALayer *l = box(0, 0, 100, 100, [UIColor redColor]);
  [l setValue:@2 forKeyPath:@"transform.scale"];
  CHECK(l.transform.m11 == 2 && l.transform.m22 == 2, "transform.scale", "%g", l.transform.m11);
  [l setValue:@(M_PI_2) forKeyPath:@"transform.rotation.z"];
  NEAR([[l valueForKeyPath:@"transform.rotation"] doubleValue], M_PI_2, 1e-6, "transform.rotation");
  NEAR([[l valueForKeyPath:@"transform.scale.x"] doubleValue], 2, 1e-6, "transform.scale.x after turning");
  [l setValue:@30 forKeyPath:@"position.x"];
  POINT(l.position, 30, 50, "position.x");
  [l setValue:@7 forKeyPath:@"bounds.size.width"];
  CHECK(l.bounds.size.width == 7 && l.bounds.size.height == 100, "bounds.size.width", "%g", l.bounds.size.width);
  [l setValue:@"mine" forKey:@"apxAnything"];
  SAME([l valueForKey:@"apxAnything"], @"mine", "a layer keeps any key");
  CHECK([l valueForKey:@"apxOther"] == nil, "an unknown key is nil", "it is not");

  CATransform3D r = CATransform3DMakeRotation(M_PI_2, 0, 0, 1), t = CATransform3DMakeTranslation(10, 20, 0);
  CHECK(CATransform3DIsAffine(r) && CATransform3DIsIdentity(CATransform3DIdentity), "CATransform3DIsAffine", "NO");
  CATransform3D m = CATransform3DConcat(r, t);
  CGPoint q = CGPointApplyAffineTransform(CGPointMake(1, 0), CATransform3DGetAffineTransform(m));
  NEAR(q.x, 10, 1e-9, "CATransform3DConcat x");
  NEAR(q.y, 21, 1e-9, "CATransform3DConcat y");
  CATransform3D i = CATransform3DConcat(m, CATransform3DInvert(m));
  CHECK(fabs(i.m11 - 1) < 1e-9 && fabs(i.m41) < 1e-9 && fabs(i.m12) < 1e-9, "CATransform3DInvert", "wrong");
  CHECK(CATransform3DEqualToTransform(CATransform3DTranslate(CATransform3DIdentity, 10, 20, 0), t),
        "CATransform3DTranslate", "wrong");
}

static void drawn(void) {
  CALayer *root = box(0, 0, 100, 100, [UIColor whiteColor]);
  CALayer *a = box(10, 10, 40, 40, [UIColor redColor]), *b = box(30, 30, 40, 40, [UIColor blueColor]);
  [root addSublayer:a];
  [root addSublayer:b];
  PIXEL(root, 5, 5, 255, 255, 255, 255, "background");
  PIXEL(root, 20, 20, 255, 0, 0, 255, "sublayer");
  PIXEL(root, 40, 40, 0, 0, 255, 255, "the later sublayer is on top");
  a.zPosition = 1;
  PIXEL(root, 40, 40, 255, 0, 0, 255, "zPosition");
  a.zPosition = 0;
  b.opacity = 0.5;
  PIXEL(root, 60, 60, 128, 128, 255, 255, "opacity");
  PIXEL(root, 40, 40, 128, 0, 128, 255, "opacity over a sublayer");
  b.hidden = YES;
  PIXEL(root, 60, 60, 255, 255, 255, 255, "hidden");
  a.cornerRadius = 20;
  PIXEL(root, 12, 12, 255, 255, 255, 255, "cornerRadius cuts the background");
  PIXEL(root, 30, 30, 255, 0, 0, 255, "the middle of a round layer");
  a.maskedCorners = kCALayerMaxXMaxYCorner;
  PIXEL(root, 12, 12, 255, 0, 0, 255, "maskedCorners keeps the others");
  PIXEL(root, 48, 48, 255, 255, 255, 255, "maskedCorners rounds this one");
  a.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
  CALayer *in = box(-10, -10, 60, 60, [UIColor greenColor]);
  [a addSublayer:in];
  PIXEL(root, 12, 12, 0, 255, 0, 255, "sublayers are not cut");
  PIXEL(root, 5, 5, 0, 255, 0, 255, "and reach outside");
  a.masksToBounds = YES;
  PIXEL(root, 12, 12, 255, 255, 255, 255, "masksToBounds cuts them round");
  PIXEL(root, 30, 30, 0, 255, 0, 255, "masksToBounds keeps the middle");
  [in removeFromSuperlayer];
  a.cornerRadius = 0;
  a.borderWidth = 4;
  a.borderColor = [UIColor blackColor].CGColor;
  PIXEL(root, 11, 30, 0, 0, 0, 255, "a border is inside the bounds");
  PIXEL(root, 15, 30, 255, 0, 0, 255, "inside the border");
  a.borderWidth = 0;
  CALayer *m = box(0, 0, 20, 40, [UIColor blackColor]);
  a.mask = m;
  PIXEL(root, 20, 20, 255, 0, 0, 255, "mask lets through");
  PIXEL(root, 40, 20, 255, 255, 255, 255, "mask hides");
  a.mask = nil;
  a.transform = CATransform3DMakeScale(0.5, 0.5, 1);
  PIXEL(root, 12, 12, 255, 255, 255, 255, "scaled about the middle");
  PIXEL(root, 25, 25, 255, 0, 0, 255, "scaled layer");

  CAShapeLayer *s = [CAShapeLayer layer];
  UIBezierPath *line = [UIBezierPath bezierPath];
  [line moveToPoint:CGPointMake(0, 80)];
  [line addLineToPoint:CGPointMake(100, 80)];
  s.path = line.CGPath;
  s.lineWidth = 10;
  s.strokeColor = [UIColor blueColor].CGColor;
  [root addSublayer:s];
  PIXEL(root, 90, 80, 0, 0, 255, 255, "CAShapeLayer strokes");
  s.strokeEnd = 0.5;
  PIXEL(root, 90, 80, 255, 255, 255, 255, "strokeEnd");
  PIXEL(root, 30, 80, 0, 0, 255, 255, "before strokeEnd");
  s.strokeStart = 0.4;
  PIXEL(root, 30, 80, 255, 255, 255, 255, "strokeStart");
  s.strokeStart = 0;
  s.strokeEnd = 1;
  s.lineDashPattern = @[ @10, @10 ];
  PIXEL(root, 25, 80, 0, 0, 255, 255, "a dash");
  PIXEL(root, 35, 80, 255, 255, 255, 255, "between dashes");
  s.path = [UIBezierPath bezierPathWithRect:CGRectMake(70, 10, 20, 20)].CGPath;
  s.strokeColor = NULL;
  PIXEL(root, 80, 20, 0, 0, 0, 255, "CAShapeLayer fills black");

  root.compositingFilter = @"multiplyBlendMode";  // changes nothing, and the log says so
  PIXEL(root, 80, 20, 0, 0, 0, 255, "compositingFilter");
  root.compositingFilter = nil;

  CAGradientLayer *g = [CAGradientLayer layer];
  g.frame = CGRectMake(0, 0, 100, 100);
  g.colors = @[ (id)[UIColor redColor].CGColor, (id)[UIColor blueColor].CGColor ];
  PIXEL(g, 50, 1, 251, 0, 4, 255, "a gradient starts at the top");
  PIXEL(g, 50, 98, 4, 0, 251, 255, "a gradient ends at the bottom");
  g.startPoint = CGPointMake(0, 0.5);
  g.endPoint = CGPointMake(1, 0.5);
  g.locations = @[ @0.5, @0.5 ];
  PIXEL(g, 40, 50, 255, 0, 0, 255, "a gradient with locations");
  PIXEL(g, 60, 50, 0, 0, 255, 255, "and after them");
  g.type = kCAGradientLayerConic;  // as a ring of progress has it, from the top round to the right
  g.locations = nil;
  g.startPoint = CGPointMake(0.5, 0.5);
  g.endPoint = CGPointMake(0.5, 0);
  PIXEL(g, 51, 2, 254, 0, 1, 255, "a conic gradient starts at its end point");
  PIXEL(g, 90, 50, 191, 0, 64, 255, "a quarter of the way round is on the right");
  PIXEL(g, 10, 50, 64, 0, 191, 255, "three quarters are on the left");
  PIXEL(g, 48, 2, 2, 0, 253, 255, "and it ends where it starts");
}

@interface Painter : NSObject <CALayerDelegate>
@property(nonatomic) BOOL displays;
@end
@implementation Painter
- (BOOL)respondsToSelector:(SEL)s { return s == @selector(displayLayer:) ? _displays : [super respondsToSelector:s]; }
- (void)displayLayer:(CALayer *)layer { [Calls add:@"display"]; }
- (void)drawLayer:(CALayer *)layer inContext:(CGContextRef)c {
  [Calls add:@"draw"];
  CGContextSetRGBFillColor(c, 0, 1, 0, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 10, 10));
}
- (void)layoutSublayersOfLayer:(CALayer *)layer { [Calls add:@"layout"]; }
- (id<CAAction>)actionForLayer:(CALayer *)layer forKey:(NSString *)key {
  return [key isEqualToString:@"opacity"] ? (id)[NSNull null] : nil;
}
@end
static void delegates(void) {
  Painter *p = [Painter new];
  CALayer *l = box(0, 0, 20, 20, nil);
  l.delegate = p;
  [l setNeedsDisplay];
  CHECK(l.needsDisplay, "needsDisplay", "NO");
  [l displayIfNeeded];
  SAME([Calls take], @"draw", "drawLayer:inContext:");
  CHECK(!l.needsDisplay && l.contents, "drawn contents", "none");
  PIXEL(l, 5, 5, 0, 255, 0, 255, "what the delegate drew, from the top left");
  PIXEL(l, 15, 15, 0, 0, 0, 0, "and did not draw");
  p.displays = YES;
  [l setNeedsDisplay];
  [l displayIfNeeded];
  SAME([Calls take], @"display", "displayLayer: comes first");
  [l setNeedsLayout];
  [l layoutIfNeeded];
  SAME([Calls take], @"layout", "layoutSublayersOfLayer:");
  CHECK([l actionForKey:@"opacity"] == nil, "NSNull from the delegate stops the search", "an action");
  l.actions = @{@"position" : [NSNull null]};
  CHECK([l actionForKey:@"position"] == nil, "the actions dictionary", "an action");
  l.delegate = nil;
}

static void implicit(void) {
  CALayer *l = box(0, 0, 50, 50, [UIColor redColor]);
  [stage.layer addSublayer:l];
  spin(0.02);
  freeze();
  l.opacity = 0;
  CABasicAnimation *a = (CABasicAnimation *)[l animationForKey:@"opacity"];
  CHECK([a isKindOfClass:[CABasicAnimation class]] && [a.keyPath isEqualToString:@"opacity"], "an implicit animation",
        "none");
  at(0.12);
  CHECK(l.opacity == 0 && l.presentationLayer.opacity > 0.1 && l.presentationLayer.opacity < 0.9, "it is on its way",
        "%g %g", l.opacity, l.presentationLayer.opacity);
  at(0.24);
  CHECK(l.presentationLayer.opacity > 0 && l.presentationLayer.opacity < 0.1, "just before 0.25 s", "%g",
        l.presentationLayer.opacity);
  thaw();
  spinUntil(^{ return (BOOL)![l animationForKey:@"opacity"]; });
  CHECK(![l animationForKey:@"opacity"] && l.presentationLayer.opacity == 0, "after 0.25 s", "%g",
        l.presentationLayer.opacity);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  l.opacity = 1;
  [CATransaction commit];
  CHECK(![l animationForKey:@"opacity"], "setDisableActions:", "it animates");
  stage.layer.opacity = 0.5;
  CHECK(![stage.layer animationForKey:@"opacity"], "a view's layer does not animate by itself", "it does");
  stage.layer.opacity = 1;

  __block BOOL done = NO;
  [CATransaction begin];
  [CATransaction setAnimationDuration:0.1];
  [CATransaction setCompletionBlock:^{ done = YES; }];
  l.position = CGPointMake(200, 200);
  [CATransaction commit];
  CHECK(!done && [[l animationForKey:@"position"] duration] == 0.1, "setAnimationDuration:", "wrong");
  CHECK(spinUntil(^{ return done; }), "a transaction's completion", "never");
  done = NO;
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{ done = YES; }];
  [CATransaction commit];
  CHECK(spinUntil(^{ return done; }), "completion without animations", "never");

  // Paths have no implicit animation: the new one is there at once.
  CAShapeLayer *shape = [CAShapeLayer layer];
  shape.path = shape.shadowPath = [UIBezierPath bezierPathWithRect:CGRectMake(0, 0, 10, 10)].CGPath;
  [stage.layer addSublayer:shape];
  spin(0.02);
  UIBezierPath *oval = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 40, 40)];
  shape.path = shape.shadowPath = oval.CGPath;
  shape.lineWidth = 3;
  SAME(shape.animationKeys, @[ @"lineWidth" ], "implicit animations of a shape");
  CAShapeLayer *seen = (CAShapeLayer *)shape.presentationLayer;
  CHECK(CGPathEqualToPath(seen.path, oval.CGPath) && CGPathEqualToPath(seen.shadowPath, oval.CGPath),
        "a new path is shown at once", "the old one is");
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 50, 50)];
  v.layer.shadowPath = [UIBezierPath bezierPathWithRect:CGRectMake(0, 0, 10, 10)].CGPath;
  [stage addSubview:v];
  spin(0.02);
  freeze();
  [UIView animateWithDuration:1
                        delay:0
                      options:UIViewAnimationOptionCurveLinear
                   animations:^{
                     v.layer.shadowPath = [UIBezierPath bezierPathWithRect:CGRectMake(0, 0, 30, 30)].CGPath;
                   }
                   completion:nil];
  at(0.5);
  NEAR(CGPathGetBoundingBox(v.layer.presentationLayer.shadowPath).size.width, 20, 0.1,
       "a shadow path in a view's block");
  thaw();
}

@interface Stops : NSObject <CAAnimationDelegate>
@end
@implementation Stops
- (void)animationDidStart:(CAAnimation *)a { [Calls add:@"start"]; }
- (void)animationDidStop:(CAAnimation *)a finished:(BOOL)f { [Calls add:f ? @"stop1" : @"stop0"]; }
@end
static void explicitly(void) {
  CALayer *l = box(0, 0, 50, 50, [UIColor redColor]);
  [stage.layer addSublayer:l];
  spin(0.03);
  Stops *d = [Stops new];
  CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"position.x"];
  a.fromValue = @100;
  a.toValue = @200;
  a.duration = 0.1;
  a.delegate = d;
  freeze();
  [l addAnimation:a forKey:@"x"];
  CHECK([l animationForKey:@"x"] != a, "a layer copies its animation", "it does not");
  SAME(l.animationKeys, @[ @"x" ], "animationKeys");
  at(0.03);
  NEAR(l.presentationLayer.position.x, 130, 0.01, "linear without a timing function");
  CHECK(l.position.x == 25, "the model does not move", "%g", l.position.x);
  thaw();
  CHECK(spinUntil(^{ return (BOOL)!l.animationKeys.count; }), "it is removed when it ends", "no");
  spin(0);
  SAME([Calls take], @"start stop1", "animationDidStart: and animationDidStop:");
  CHECK(l.presentationLayer.position.x == 25, "it jumps back", "%g", l.presentationLayer.position.x);

  a.fillMode = kCAFillModeForwards;
  a.removedOnCompletion = NO;
  freeze();
  [l addAnimation:a forKey:@"x"];
  at(0.2);
  CHECK(l.presentationLayer.position.x == 200 && [l animationForKey:@"x"], "fillMode forwards", "%g",
        l.presentationLayer.position.x);
  thaw();
  [l removeAnimationForKey:@"x"];
  a.removedOnCompletion = YES;
  a.duration = 500;
  [l addAnimation:a forKey:@"x"];
  spin(0.02);
  [Calls take];
  [l removeAllAnimations];
  spin(0.02);
  SAME([Calls take], @"stop0", "removed before it ended");

  // No transaction waits for an animation of a layer that no window has. It runs once the layer is in one.
  CALayer *apart = box(0, 0, 50, 50, nil);
  __block BOOL done = NO;
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{ done = YES; }];
  [apart addAnimation:a forKey:@"x"];
  [CATransaction commit];
  CHECK(spinUntil(^{ return done; }), "a transaction with an animation of a layer without a window", "it never ends");
  SAME(apart.animationKeys, @[ @"x" ], "the animation stays on the layer");
  SAME([Calls take], @"", "and has not started");
  [stage.layer addSublayer:apart];
  spin(0.02);
  SAME([Calls take], @"start", "it starts when the layer is in a window");
  [apart removeAllAnimations];
  spin(0.02);
  [Calls take];
  // One that gets there before the transaction is over is waited for.
  done = NO;
  a.duration = 0.05;
  apart = box(0, 0, 50, 50, nil);
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    done = YES;
    [Calls add:@"done"];
  }];
  [apart addAnimation:a forKey:@"x"];
  [CATransaction flush];
  [stage.layer addSublayer:apart];
  [CATransaction commit];
  CHECK(spinUntil(^{ return done; }), "a transaction whose layer came into a window late", "it never ends");
  SAME([Calls take], @"start stop1 done", "its animation ends first");

  // Two paths with the same box throw two shadows, also while one becomes the other.
  UIBezierPath *lower = [UIBezierPath bezierPath], *upper = [UIBezierPath bezierPath];
  [lower moveToPoint:CGPointMake(0, 0)];
  [lower addLineToPoint:CGPointMake(40, 40)];
  [lower addLineToPoint:CGPointMake(0, 40)];
  [upper moveToPoint:CGPointMake(0, 0)];
  [upper addLineToPoint:CGPointMake(40, 40)];
  [upper addLineToPoint:CGPointMake(40, 0)];
  CALayer *shade = box(0, 0, 40, 40, nil);
  shade.shadowOpacity = 1;
  shade.shadowRadius = 0;
  shade.shadowOffset = CGSizeZero;
  shade.shadowPath = lower.CGPath;
  [stage.layer addSublayer:shade];
  spin(0.02);
  CAKeyframeAnimation *turn = [CAKeyframeAnimation animationWithKeyPath:@"shadowPath"];
  turn.values = @[ (__bridge id)lower.CGPath, (__bridge id)upper.CGPath ];
  turn.calculationMode = kCAAnimationDiscrete;
  turn.duration = 1;
  freeze();
  [shade addAnimation:turn forKey:nil];
  at(0.1);
  PIXEL(shade.presentationLayer, 5, 35, 0, 0, 0, 255, "the shadow of the first path");
  at(0.9);
  PIXEL(shade.presentationLayer, 5, 35, 0, 0, 0, 0, "the shadow of the second is not in its place");
  PIXEL(shade.presentationLayer, 35, 5, 0, 0, 0, 255, "but in its own");
  thaw();
  CHECK(l.presentationLayer.position.x == 25, "removeAllAnimations", "%g", l.presentationLayer.position.x);

  // A layer that stands still, scrubbed by its time offset.
  CALayer *s = box(0, 0, 50, 50, [UIColor redColor]);
  s.speed = 0;
  [stage.layer addSublayer:s];
  CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
  k.values = @[ @0, @1, @0.5 ];
  k.keyTimes = @[ @0, @0.25, @1 ];
  k.duration = 4;
  k.removedOnCompletion = NO;
  [s addAnimation:k forKey:nil];
  spin(0.03);
  struct { double at, want; } t[] = {{0.5, 0.5}, {1, 1}, {2.5, 0.75}};
  for (int i = 0; i < 3; i++) {
    s.timeOffset = t[i].at;
    spin(0.03);
    NEAR(s.presentationLayer.opacity, t[i].want, 0.01, "keyframes at a time offset");
  }
  CABasicAnimation *b = [CABasicAnimation animationWithKeyPath:@"opacity"];
  CABasicAnimation *w = [CABasicAnimation animationWithKeyPath:@"bounds.size.width"];
  b.fromValue = @0;
  b.toValue = @1;
  b.duration = 1;
  b.autoreverses = YES;
  b.repeatCount = 2;
  w.byValue = @100;
  w.beginTime = 1;
  w.duration = 2;
  CAAnimationGroup *g = [CAAnimationGroup animation];
  g.animations = @[ b, w ];
  g.duration = 10;
  [s removeAllAnimations];
  s.timeOffset = 0;
  [s addAnimation:g forKey:nil];
  spin(0.03);
  s.timeOffset = 1.25;
  spin(0.03);
  NEAR(s.presentationLayer.opacity, 0.75, 0.01, "autoreverses in a group");
  NEAR(s.presentationLayer.bounds.size.width, 50 + 12.5, 0.5, "byValue and beginTime in a group");
  s.timeOffset = 2.5;
  spin(0.03);
  NEAR(s.presentationLayer.opacity, 0.5, 0.01, "repeatCount");
  s.timeOffset = 6;
  spin(0.03);
  NEAR(s.presentationLayer.opacity, 1, 0.01, "after the repeats");
  float c[2];
  [[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut] getControlPointAtIndex:1 values:c];
  CHECK(fabsf(c[0] - 0.42f) < 1e-6 && c[1] == 0, "ease in, ease out", "%g %g", c[0], c[1]);
}

// What a view shows on the screen, animations and all.
static Px onView(UIView *v, double x, double y) {
  UIGraphicsBeginImageContextWithOptions(v.bounds.size, YES, 1);
  [v drawViewHierarchyInRect:v.bounds afterScreenUpdates:NO];
  CGImageRef cg = UIGraphicsGetImageFromCurrentImageContext().CGImage;
  UIGraphicsEndImageContext();
  CALayer *l = box(0, 0, CGImageGetWidth(cg), CGImageGetHeight(cg), nil);
  l.contents = (__bridge id)cg;
  return pixelOf(l, x, y);
}
static Px onStage(double x, double y) { return onView(stage, x, y); }
#define SHOWN(x, y, R, G, B, name) \
  do { \
    Px p_ = onStage(x, y); \
    CHECK(like(p_, R, G, B, 255), name, "got %d,%d,%d", p_.r, p_.g, p_.b); \
  } while (0)

// Hidden and transparent are states of a layer like any other: a transition leads to them and away from them.
static void comesAndGoes(CATransition *fade) {
  UIView *paper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
  UIView *v = [[UIView alloc] initWithFrame:paper.bounds];
  UIView *inner = [[UIView alloc] initWithFrame:CGRectMake(20, 0, 20, 40)];
  v.backgroundColor = [UIColor blackColor];
  inner.backgroundColor = [UIColor redColor];
  paper.backgroundColor = [UIColor whiteColor];
  [v addSubview:inner];
  [paper addSubview:v];
  [stage addSubview:paper];
  // The grey of the black half: 255 is the paper.
  struct { BOOL hidden; double alpha; int before, half, now; const char *name; } to[] = {
      {YES, 1, 0, 128, 255, "a view that hides"},        {NO, 1, 255, 128, 0, "a view that shows again"},
      {NO, 0.4, 0, 77, 153, "a view that gets lighter"}, {NO, 0, 153, 204, 255, "a view that gets clear"},
      {NO, 1, 255, 128, 0, "a clear view that shows"}};
  static const char *const hows[] = {"changed before", "changed after", "in transitionWithView:"};
  static const char *const whens[] = {"at first", "halfway", "at last"};
  for (int how = 0; how < 3; how++) {
    for (size_t i = 0; i < sizeof to / sizeof *to; i++) {
      BOOL hidden = to[i].hidden;
      double alpha = to[i].alpha;
      void (^change)(void) = ^{
        v.hidden = hidden;
        v.alpha = alpha;
      };
      freeze();
      if (how == 1) [v.layer addAnimation:fade forKey:nil];
      if (how < 2) change();
      if (how == 0) [v.layer addAnimation:fade forKey:nil];
      if (how == 2) {
        [UIView transitionWithView:v duration:1
                           options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionCurveLinear
                        animations:change completion:nil];
      }
      int greys[] = {to[i].before, to[i].half, to[i].now};
      for (int k = 0; k < 3; k++) {
        if (k < 2) at(k * 0.5);
        else thaw();
        int grey = greys[k];
        Px black = onView(paper, 10, 10), red = onView(paper, 30, 10);
        CHECK(like(black, grey, grey, grey, 255) && like(red, 255, grey, grey, 255), to[i].name,
              "%s, %s: got %d,%d,%d and %d,%d,%d, not %d", hows[how], whens[k], black.r, black.g, black.b, red.r, red.g,
              red.b, grey);
      }
    }
  }
  [paper removeFromSuperview];
}

// A transition fades from what the last commit showed, whether the change comes before it or after it.
static void transitions(void) {
  UIColor *was = stage.backgroundColor;
  stage.backgroundColor = [UIColor whiteColor];
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 60, 60)];
  UIView *red = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 20, 60)];
  UIView *blue = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 20, 60)];
  red.backgroundColor = [UIColor redColor];
  blue.backgroundColor = [UIColor blueColor];
  CAShapeLayer *shape = [CAShapeLayer layer];
  UIBezierPath *high = [UIBezierPath bezierPathWithRect:CGRectMake(40, 0, 20, 30)];
  UIBezierPath *low = [UIBezierPath bezierPathWithRect:CGRectMake(40, 30, 20, 30)];
  shape.fillColor = [UIColor blackColor].CGColor;
  [v.layer addSublayer:shape];
  [stage addSubview:v];
  CATransition *fade = [CATransition animation];
  fade.duration = 1;
  for (int after = 0; after < 2; after++) {
    [blue removeFromSuperview];
    [v addSubview:red];
    v.backgroundColor = [UIColor greenColor];
    shape.path = high.CGPath;
    [v.layer removeAllAnimations];
    spin(0.02);
    freeze();
    [CATransaction flush];
    if (after) [v.layer addAnimation:fade forKey:nil];
    [red removeFromSuperview];
    [v addSubview:blue];
    v.backgroundColor = [UIColor whiteColor];
    shape.path = low.CGPath;
    if (!after) [v.layer addAnimation:fade forKey:nil];
    at(0);
    SHOWN(10, 10, 255, 0, 0, "at the start of a transition: the view that was removed");
    SHOWN(30, 10, 0, 255, 0, "at the start of a transition: the old background");
    SHOWN(50, 10, 0, 0, 0, "at the start of a transition: the old path");
    SHOWN(50, 50, 0, 255, 0, "at the start of a transition: not the new path");
    at(0.5);
    SHOWN(10, 10, 128, 0, 128, "halfway through a transition: both views");
    SHOWN(30, 10, 128, 255, 128, "halfway through a transition: both backgrounds");
    SHOWN(50, 50, 0, 128, 0, "halfway through a transition: the new path");
    thaw();
    SHOWN(10, 10, 0, 0, 255, "after a transition");
    CHECK(blue.superview == v && !red.superview && v.layer.sublayers.count == 2 &&
              CGPathEqualToPath(shape.path, low.CGPath),
          "after a transition: the layers", "%d sublayers", (int)v.layer.sublayers.count);
  }
  // A layer that is new has nothing to fade from.
  UIView *late = [[UIView alloc] initWithFrame:CGRectMake(70, 0, 20, 20)];
  late.backgroundColor = [UIColor blackColor];
  freeze();
  [stage addSubview:late];
  [late.layer addAnimation:fade forKey:nil];
  at(0);
  SHOWN(80, 10, 255, 255, 255, "at the start of a new layer's transition");
  at(0.5);
  SHOWN(80, 10, 128, 128, 128, "halfway through a new layer's transition");
  thaw();
  [late removeFromSuperview];
  [v removeFromSuperview];
  comesAndGoes(fade);
  stage.backgroundColor = was;
}

// Trees of layers are made and drawn on other threads while the main one commits its own.
static BOOL drawsElsewhere(int seed) {
  CALayer *all = box(0, 0, 40, 40, [UIColor whiteColor]), *deep = all;
  for (int i = 0; i < 20; i++) {
    CALayer *next = box(0, 0, 40, 40, i % 2 ? [UIColor redColor] : [UIColor blueColor]);
    [deep addSublayer:next];
    deep = i % 3 ? next : all;
  }
  CAShapeLayer *half = [CAShapeLayer layer];
  half.path = [UIBezierPath bezierPathWithRect:CGRectMake(0, 0, 40, 20)].CGPath;
  all.mask = half;
  UIView *view = [[UIView alloc] initWithFrame:CGRectMake(20, 0, 20, 40)];
  view.backgroundColor = [UIColor greenColor];
  [all addSublayer:view.layer];
  if (seed % 4 == 0) {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
    a.toValue = @0;
    [deep addAnimation:a forKey:@"fade"];
  }
  Px left = pixelOf(all, 5, 5), right = pixelOf(all, 25, 5), below = pixelOf(all, 5, 30);
  return like(left, 255, 0, 0, 255) && like(right, 0, 255, 0, 255) && like(below, 0, 0, 0, 0);
}
// Goes away together with the layer that has it. The main thread has no business with the layers of another one: if it
// is the last to let go of one, it held it, and could as well have been on its way up through parents that are gone.
@interface Mark : NSObject
@end
static int gStrayed;
@implementation Mark
- (void)dealloc {
  if ([NSThread isMainThread]) gStrayed++;
}
@end
static void movesElsewhere(void) {
  CALayer *top = [CALayer layer], *deep = top;
  for (int i = 0; i < 300; i++) {
    CALayer *next = [CALayer layer];
    [deep addSublayer:next];
    deep = next;
  }
  CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
  a.toValue = @0;
  for (int i = 0; i < 1000; i++) {
    @autoreleasepool {
      CALayer *l = i % 2 ? [CALayer layer] : [CAEmitterLayer layer], *parent = [CALayer layer];
      [l setValue:[Mark new] forKey:@"mark"];
      if (i % 2) [l addAnimation:a forKey:nil];
      else ((CAEmitterLayer *)l).emitterCells = @[ [CAEmitterCell emitterCell] ];
      [deep addSublayer:parent];
      [parent addSublayer:l];
      [parent removeFromSuperlayer];
      parent = nil;
      [deep addSublayer:l];
      [l removeFromSuperlayer];
    }
  }
}
static void elsewhere(void) {
  __block int wrong = 0;
  __block UIUserInterfaceStyle inside = 0;
  dispatch_group_t group = dispatch_group_create();
  dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
  dispatch_group_async(group, queue, ^{
    UITraitCollection *dark = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
    [dark performAsCurrentTraitCollection:^{
      inside = [UITraitCollection currentTraitCollection].userInterfaceStyle;
    }];
  });
  dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
  CHECK(inside == UIUserInterfaceStyleDark, "every thread has current traits", "%d", (int)inside);
  for (int t = 0; t < 3; t++) {
    dispatch_group_async(group, queue, ^{
      for (int i = 0; i < 150; i++) {
        @autoreleasepool {
          if (!drawsElsewhere(i)) __sync_fetch_and_add(&wrong, 1);
        }
      }
      movesElsewhere();
    });
  }
  CALayer *l = box(0, 0, 50, 50, nil);
  [stage.layer addSublayer:l];
  while (dispatch_group_wait(group, DISPATCH_TIME_NOW)) {
    @autoreleasepool {
      for (int i = 0; i < 20; i++) [l addSublayer:box(i, i, 5, 5, [UIColor redColor])];
      [CATransaction begin];
      [CATransaction setDisableActions:YES];
      l.sublayers = nil;
      [CATransaction commit];
      [CATransaction flush];
    }
  }
  spin(0);
  CHECK(!wrong, "layers drawn on other threads", "%d pictures of 450 are wrong", wrong);
  CHECK(!gStrayed, "layers that other threads let go", "%d of 3000 were in use by the main one", gStrayed);
  [l removeFromSuperlayer];

  // What another thread made runs from the commit that finds it in a window, in a mask as well.
  CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
  a.fromValue = @1;
  a.toValue = @0;
  a.duration = 1;
  CALayer *shown = box(0, 0, 40, 40, nil), *made = box(0, 0, 40, 40, nil), *deep = box(0, 0, 40, 40, nil);
  CALayer *mask = box(0, 0, 40, 40, [UIColor blackColor]);
  [stage.layer addSublayer:shown];
  freeze();
  dispatch_group_async(group, queue, ^{
    [made addSublayer:deep];
    deep.mask = mask;
    for (CALayer *each in @[ deep, mask, shown ]) [each addAnimation:a forKey:nil];
  });
  dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
  [stage.layer addSublayer:made];
  at(0);
  at(0.5);
  for (CALayer *each in @[ deep, mask, shown ])
    NEAR(each.presentationLayer.opacity, 0.5, 0.01, "an animation that another thread added");
  thaw();
  [made removeFromSuperlayer];
  [shown removeFromSuperlayer];
}

static void places(void) {
  CALayer *p = box(10, 10, 100, 100, nil), *c = box(20, 20, 50, 50, nil), *top = box(30, 30, 50, 50, nil);
  [p addSublayer:c];
  [p addSublayer:top];
  POINT([c convertPoint:CGPointMake(1, 1) toLayer:p], 21, 21, "convertPoint:toLayer:");
  POINT([c convertPoint:CGPointMake(1, 1) toLayer:top], -9, -9, "between siblings");
  CHECK([p hitTest:CGPointMake(50, 50)] == top && [p hitTest:CGPointMake(35, 35)] == c,
        "hitTest: takes the parent's point", "wrong");
  CHECK([p hitTest:CGPointMake(5, 5)] == nil && [p containsPoint:CGPointMake(5, 5)], "containsPoint: takes its own",
        "wrong");
}

@interface Asker : UIView {
 @public
  int laid;
  CGFloat heard;
}
@end
@implementation Asker
- (void)layoutSubviews {
  laid++;
  heard = [self effectiveRadiusForCorner:UIRectCornerAllCorners];
}
@end
// Corners by configuration: what is drawn, and what follows the view around.
static void corners(void) {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 60)];
  v.backgroundColor = [UIColor redColor];
  [stage addSubview:v];
  UICornerRadius *ten = [UICornerRadius fixedRadius:10], *thirty = [UICornerRadius fixedRadius:30], *follow = [UICornerRadius containerConcentricRadius];
  SAME(v.cornerConfiguration, [UICornerConfiguration configurationWithRadius:[UICornerRadius fixedRadius:0]], "square to begin with");
  v.cornerConfiguration = [UICornerConfiguration configurationWithTopLeftRadius:thirty topRightRadius:nil bottomLeftRadius:nil bottomRightRadius:ten];
  PIXEL(v.layer, 5, 5, 0, 0, 0, 0, "the largest corner is cut");
  PIXEL(v.layer, 98, 1, 255, 0, 0, 255, "a corner without a radius is square");
  PIXEL(v.layer, 99, 59, 0, 0, 0, 0, "the small corner is cut");
  PIXEL(v.layer, 94, 54, 255, 0, 0, 255, "and only a little");
  NEAR([v effectiveRadiusForCorner:UIRectCornerBottomRight], 10, 1e-6, "one corner");
  NEAR([v effectiveRadiusForCorner:UIRectCornerAllCorners], 30, 1e-6, "the largest of several");
  v.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
  NEAR(v.layer.cornerRadius, 30, 1e-6, "a capsule");
  v.frame = CGRectMake(0, 0, 100, 40);
  NEAR(v.layer.cornerRadius, 20, 1e-6, "a capsule of another height");
  v.cornerConfiguration = [UICornerConfiguration capsuleConfigurationWithMaximumRadius:15];
  NEAR([v effectiveRadiusForCorner:UIRectCornerTopLeft], 15, 1e-6, "a capsule with a maximum");
  // What follows: closer to one corner than to the others
  v.frame = CGRectMake(0, 0, 100, 100);
  v.cornerConfiguration = [UICornerConfiguration configurationWithRadius:thirty];
  Asker *in = [[Asker alloc] initWithFrame:CGRectMake(10, 5, 60, 60)];
  [v addSubview:in];
  in.cornerConfiguration = [UICornerConfiguration configurationWithRadius:follow];
  NEAR([in effectiveRadiusForCorner:UIRectCornerTopLeft], 20, 1e-6, "concentric");
  NEAR([in effectiveRadiusForCorner:UIRectCornerBottomRight], 0, 1e-6, "far from the corner");
  in.cornerConfiguration = [UICornerConfiguration configurationWithUniformRadius:follow];
  NEAR([in effectiveRadiusForCorner:UIRectCornerBottomRight], 20, 1e-6, "all alike");
  in.cornerConfiguration = [UICornerConfiguration configurationWithUniformTopRadius:follow uniformBottomRadius:ten];
  NEAR([in effectiveRadiusForCorner:UIRectCornerTopRight], 20, 1e-6, "an edge alike");
  NEAR([in effectiveRadiusForCorner:UIRectCornerBottomLeft], 10, 1e-6, "the other edge");
  in.cornerConfiguration = [UICornerConfiguration configurationWithRadius:[UICornerRadius containerConcentricRadiusWithMinimum:8]];
  NEAR([in effectiveRadiusForCorner:UIRectCornerBottomRight], 8, 1e-6, "a minimum");
  [stage layoutIfNeeded];
  int before = in->laid;
  v.cornerConfiguration = [UICornerConfiguration configurationWithRadius:[UICornerRadius fixedRadius:40]];
  [stage layoutIfNeeded];
  CHECK(in->laid == before + 1, "who asked while it was laid out is laid out again", "%d times", in->laid - before);
  NEAR(in->heard, 30, 1e-6, "and hears the new radius");
  in.frame = CGRectMake(20, 20, 60, 60);
  NEAR(in.layer.cornerRadius, 20, 1e-6, "another place");
  v.bounds = CGRectMake(5, 5, 100, 100);
  NEAR([in effectiveRadiusForCorner:UIRectCornerTopLeft], 25, 1e-6, "scrolled closer to one corner");
  NEAR([in effectiveRadiusForCorner:UIRectCornerBottomRight], 15, 1e-6, "and away from the other");
  v.bounds = CGRectMake(0, 0, 100, 100);
  [in removeFromSuperview];
  NEAR(in.layer.cornerRadius, 8, 1e-6, "in nothing");
  [v addSubview:in];
  NEAR(in.layer.cornerRadius, 20, 1e-6, "in it again");
  // The other order: configured first, deep in a view that is added then; and a container that has only its layer's radius
  UIView *held = [[UIView alloc] initWithFrame:CGRectMake(10, 10, 80, 80)], *deep = [[UIView alloc] initWithFrame:CGRectMake(5, 5, 70, 70)];
  deep.cornerConfiguration = [UICornerConfiguration configurationWithRadius:follow];
  [held addSubview:deep];
  NEAR(deep.layer.cornerRadius, 0, 1e-6, "nothing round around it yet");
  [v addSubview:held];
  NEAR(deep.layer.cornerRadius, 25, 1e-6, "configured before it was added");
  held.layer.cornerRadius = 12;
  NEAR(deep.layer.cornerRadius, 7, 1e-6, "the nearest that is round, by its layer");
  held.layer.cornerRadius = 0;
  NEAR(deep.layer.cornerRadius, 25, 1e-6, "no longer");
  [held removeFromSuperview];
  NEAR(deep.layer.cornerRadius, 0, 1e-6, "taken away with what it is in");
  [in removeFromSuperview];
  v.cornerConfiguration = [UICornerConfiguration configurationWithRadius:[UICornerRadius fixedRadius:INFINITY]];
  NEAR([v effectiveRadiusForCorner:UIRectCornerTopLeft], 50, 1e-6, "an infinite radius");
  v.cornerConfiguration = [UICornerConfiguration configurationWithTopLeftRadius:[UICornerRadius fixedRadius:INFINITY] topRightRadius:nil bottomLeftRadius:nil bottomRightRadius:ten];
  CHECK([v effectiveRadiusForCorner:UIRectCornerTopLeft] > 90 && isfinite([v effectiveRadiusForCorner:UIRectCornerBottomRight]), "one infinite corner", "%g", [v effectiveRadiusForCorner:UIRectCornerTopLeft]);
  v.cornerConfiguration = [UICornerConfiguration configurationWithTopLeftRadius:[UICornerRadius fixedRadius:90] topRightRadius:thirty bottomLeftRadius:nil bottomRightRadius:nil];
  NEAR([v effectiveRadiusForCorner:UIRectCornerTopLeft], 75, 1e-6, "two that do not fit shrink");
  [v removeFromSuperview];
}

void layers(void) {
  corners();
  model();
  values();
  drawn();
  delegates();
  places();
  implicit();
  explicitly();
  transitions();
  elsewhere();
}
