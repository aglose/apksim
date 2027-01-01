// Archives: what is written with NSKeyedArchiver and read back is as it was.
#import "check.h"

static id again(id object) {
  NSError *error = nil;
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:NO error:&error];
  CHECK(d.length && !error, "write", "%s: %s", object_getClassName(object), error.description.UTF8String ?: "?");
  NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:d error:&error];
  u.requiresSecureCoding = NO;
  id back = [u decodeObjectForKey:NSKeyedArchiveRootObjectKey];
  CHECK([back isMemberOfClass:[object class]] && !u.error, "read", "%s: %s %s", object_getClassName(object), object_getClassName(back),
        u.error.description.UTF8String ?: "");
  return back;
}
// The same as an app must do it for a class with secure coding.
static id secure(id object, Class cls) {
  NSError *error = nil;
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:YES error:&error];
  id back = d ? [NSKeyedUnarchiver unarchivedObjectOfClass:cls fromData:d error:&error] : nil;
  CHECK([back isKindOfClass:cls] && !error, "secure", "%s: %s", object_getClassName(object), error.description.UTF8String ?: "nothing");
  return back;
}
static CGPathRef CF_RETURNS_RETAINED somePath(void) {
  CGMutablePathRef p = CGPathCreateMutable();
  CGPathMoveToPoint(p, NULL, 1, 2);
  CGPathAddLineToPoint(p, NULL, 30, 4.25);
  CGPathAddQuadCurveToPoint(p, NULL, 5, 6, 7, 8);
  CGPathAddCurveToPoint(p, NULL, 1, 1, 2, 2, 3, 40);
  CGPathCloseSubpath(p);
  return p;
}
static CGImageRef CF_RETURNS_RETAINED redImage(void) {
  CGContextRef c = bitmap(4, 4);
  CGContextSetRGBFillColor(c, 1, 0, 0, 1);
  CGContextFillRect(c, CGRectMake(0, 0, 4, 4));
  CGImageRef i = CGBitmapContextCreateImage(c);
  CGContextRelease(c);
  return i;
}

// ---- Core Animation ----
@interface Dial : CALayer
@property(nonatomic) CGFloat turn;
@property(nonatomic, strong) NSString *secret;
@end
@implementation Dial
@dynamic turn, secret;
- (BOOL)shouldArchiveValueForKey:(NSString *)key { return ![key isEqual:@"secret"]; }
@end

static void layers_back(void) {
  CALayer *l = [CALayer layer];
  l.name = @"one";
  l.bounds = CGRectMake(3, 4, 100.5, 50.25);
  l.position = CGPointMake(11, 12);
  l.anchorPoint = CGPointMake(0, 1);
  l.transform = CATransform3DMakeRotation(0.3, 0, 1, 1);
  l.zPosition = 7;
  l.opacity = 0.25;
  l.hidden = YES;
  l.cornerRadius = 9;
  l.maskedCorners = kCALayerMinXMinYCorner;
  l.masksToBounds = YES;
  l.backgroundColor = UIColor.orangeColor.CGColor;
  l.borderColor = NULL;
  l.borderWidth = 2;
  l.shadowOffset = CGSizeMake(5, 6);
  l.contentsGravity = kCAGravityCenter;
  l.speed = 0.5;
  CGPathRef p = somePath();
  l.shadowPath = p;
  CGImageRef red = redImage();
  l.contents = (__bridge id)red;
  l.actions = @{@"position" : [NSNull null], @"opacity" : [CABasicAnimation animationWithKeyPath:@"opacity"]};
  [l setValue:@{@"a" : @[ @1, @"two" ]} forKey:@"mine"];
  [l setValue:[NSValue valueWithCGPoint:CGPointMake(1, 2)] forKey:@"spot"];
  [l setValue:UIColor.redColor forKey:@"theme"];
  [l setValue:[NSThread currentThread] forKey:@"unread"];  // what cannot be in an archive is left out
  CALayer *a = [CALayer layer], *b = [CALayer layer], *mask = [CALayer layer];
  a.name = @"a", b.name = @"b", mask.name = @"mask";
  [l addSublayer:a];
  [l addSublayer:b];
  l.mask = mask;
  CALayer *n = secure(l, [CALayer class]);
  SAME(n.name, @"one", "layer name");
  CHECK(CGRectEqualToRect(n.bounds, l.bounds) && CGPointEqualToPoint(n.position, l.position) && CGPointEqualToPoint(n.anchorPoint, l.anchorPoint),
        "layer place", "%s", NSStringFromCGRect(n.frame).UTF8String);
  CHECK(CATransform3DEqualToTransform(n.transform, l.transform), "layer transform", "m11 %g", n.transform.m11);
  CHECK(n.zPosition == 7 && n.opacity == 0.25 && n.hidden && n.cornerRadius == 9 && n.maskedCorners == kCALayerMinXMinYCorner && n.masksToBounds &&
            n.borderWidth == 2 && n.speed == 0.5 && CGSizeEqualToSize(n.shadowOffset, CGSizeMake(5, 6)),
        "layer values", "z %g, opacity %g", n.zPosition, n.opacity);
  CHECK(CGColorEqualToColor(n.backgroundColor, l.backgroundColor), "layer colour", "another");
  CHECK(!n.borderColor && n.shadowColor, "layer without a colour", "%p %p", n.borderColor, n.shadowColor);
  CHECK(CGPathEqualToPath(n.shadowPath, p), "layer path", "another");
  CHECK(n.contents && CFGetTypeID((__bridge CFTypeRef)n.contents) == CGImageGetTypeID(), "layer contents", "none");
  PIXEL(pixel((__bridge CGImageRef)n.contents, 1, 1), 255, 0, 0, 255, 0, "layer picture");
  SAME(n.contentsGravity, kCAGravityCenter, "layer gravity");
  SAME(n.actions[@"position"], [NSNull null], "layer action null");
  SAME(((CABasicAnimation *)n.actions[@"opacity"]).keyPath, @"opacity", "layer action");
  SAME([n valueForKey:@"mine"], (@{@"a" : @[ @1, @"two" ]}), "layer's other value");
  CHECK([[n valueForKey:@"spot"] CGPointValue].y == 2, "layer's other point", "%s", [[n valueForKey:@"spot"] description].UTF8String);
  CHECK(n.sublayers.count == 2 && [n.sublayers[1].name isEqual:@"b"] && n.sublayers[1].superlayer == n, "sublayers", "%d", (int)n.sublayers.count);
  SAME(n.mask.name, @"mask", "layer mask");
  SAME([n valueForKey:@"theme"], UIColor.redColor, "layer's colour of the app");
  SAME([n valueForKey:@"unread"], nil, "layer's object of the app");
  mask.mask = l;
  CHECK(!mask.mask, "a mask that has itself in it", "it is taken");
  CGPathRelease(p);
  CGImageRelease(red);

  Dial *d = [Dial layer];
  d.turn = 1.5;
  d.secret = @"no";
  d = again(d);
  NEAR(d.turn, 1.5, 0, "a subclass's property");
  SAME(d.secret, nil, "shouldArchiveValueForKey:");

  CAShapeLayer *s = [CAShapeLayer layer];
  p = somePath();
  s.path = p;
  s.fillColor = NULL;
  s.strokeColor = UIColor.redColor.CGColor;
  s.lineDashPattern = @[ @2, @3 ];
  s.lineCap = kCALineCapRound;
  s.strokeEnd = 0.75;
  s = secure(s, [CAShapeLayer class]);
  CHECK(CGPathEqualToPath(s.path, p) && !s.fillColor && s.strokeEnd == 0.75 && [s.lineCap isEqual:kCALineCapRound], "shape layer", "end %g", s.strokeEnd);
  CHECK(CGColorEqualToColor(s.strokeColor, UIColor.redColor.CGColor), "shape colour", "another");
  SAME(s.lineDashPattern, (@[ @2, @3 ]), "shape dashes");
  CGPathRelease(p);

  CAGradientLayer *g = [CAGradientLayer layer];
  g.colors = @[ (id)UIColor.redColor.CGColor, (id)UIColor.blueColor.CGColor ];
  g.locations = @[ @0.25, @1 ];
  g.endPoint = CGPointMake(1, 0);
  g.type = kCAGradientLayerRadial;
  g = secure(g, [CAGradientLayer class]);
  CHECK(g.colors.count == 2 && CGColorEqualToColor((__bridge CGColorRef)g.colors[1], UIColor.blueColor.CGColor), "gradient colours", "%d", (int)g.colors.count);
  CHECK(g.endPoint.x == 1 && [g.type isEqual:kCAGradientLayerRadial], "gradient", "%g", g.endPoint.x);

  CATextLayer *t = [CATextLayer layer];
  t.string = @"text";
  t.font = (__bridge CFTypeRef)@"Courier";
  t.fontSize = 13;
  t.wrapped = YES;
  t.foregroundColor = UIColor.greenColor.CGColor;
  t = secure(t, [CATextLayer class]);
  CHECK([t.string isEqual:@"text"] && t.fontSize == 13 && t.wrapped && [(__bridge id)t.font isEqual:@"Courier"], "text layer", "%g", t.fontSize);

  CAReplicatorLayer *r = [CAReplicatorLayer layer];
  r.instanceCount = 5;
  r.instanceTransform = CATransform3DMakeTranslation(1, 2, 3);
  r.instanceAlphaOffset = -0.25;
  r.instanceColor = UIColor.whiteColor.CGColor;
  r = secure(r, [CAReplicatorLayer class]);
  CHECK(r.instanceCount == 5 && r.instanceTransform.m43 == 3 && r.instanceAlphaOffset == -0.25 && r.instanceColor, "replicator", "%d", (int)r.instanceCount);

  CAEmitterCell *cell = [CAEmitterCell emitterCell], *inner = [CAEmitterCell emitterCell];
  inner.name = @"inner";
  cell.name = @"spark";
  cell.birthRate = 30;
  cell.lifetime = 2;
  cell.emissionRange = 0.5;
  cell.color = UIColor.yellowColor.CGColor;
  cell.alphaSpeed = -0.5;
  cell.emitterCells = @[ inner ];
  cell.duration = 4;
  CAEmitterLayer *e = [CAEmitterLayer layer];
  e.emitterCells = @[ cell ];
  e.emitterPosition = CGPointMake(8, 9);
  e.renderMode = kCAEmitterLayerAdditive;
  e.seed = 4000000000u;
  e = secure(e, [CAEmitterLayer class]);
  cell = e.emitterCells.firstObject;
  CHECK(e.emitterPosition.y == 9 && e.seed == 4000000000u && [e.renderMode isEqual:kCAEmitterLayerAdditive], "emitter", "seed %u", e.seed);
  CHECK([cell.name isEqual:@"spark"] && cell.birthRate == 30 && cell.alphaSpeed == -0.5 && cell.duration == 4 && cell.enabled, "cell", "%g", cell.birthRate);
  CHECK(CGColorEqualToColor(cell.color, UIColor.yellowColor.CGColor), "cell colour", "another");
  SAME(cell.emitterCells.firstObject.name, @"inner", "cell in a cell");
}
static void animations_back(void) {
  CABasicAnimation *b = [CABasicAnimation animationWithKeyPath:@"position"];
  b.fromValue = [NSValue valueWithCGPoint:CGPointMake(1, 2)];
  b.toValue = [NSValue valueWithCATransform3D:CATransform3DMakeScale(2, 3, 4)];
  b.byValue = (__bridge id)UIColor.redColor.CGColor;
  b.duration = 1.5;
  b.repeatCount = HUGE_VALF;
  b.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.1:0.2:0.3:0.4];
  b.valueFunction = [CAValueFunction functionWithName:kCAValueFunctionRotateX];
  b.additive = YES;
  b.fillMode = kCAFillModeBoth;
  b.removedOnCompletion = NO;
  b.preferredFrameRateRange = CAFrameRateRangeMake(30, 120, 60);
  [b setValue:@"tag" forKey:@"mine"];
  CABasicAnimation *n = secure(b, [CABasicAnimation class]);
  float c[2] = {0};
  [n.timingFunction getControlPointAtIndex:2 values:c];
  CHECK([n.keyPath isEqual:@"position"] && [n.fromValue CGPointValue].y == 2 && [n.toValue CATransform3DValue].m33 == 4, "animation values", "%s",
        n.keyPath.UTF8String);
  CHECK(n.byValue && CGColorEqualToColor((__bridge CGColorRef)n.byValue, UIColor.redColor.CGColor), "animation colour", "another");
  CHECK(n.duration == 1.5 && n.repeatCount == HUGE_VALF && n.additive && !n.removedOnCompletion && [n.fillMode isEqual:kCAFillModeBoth] &&
            c[0] == 0.3f && [n.valueFunction.name isEqual:kCAValueFunctionRotateX] && n.preferredFrameRateRange.maximum == 120,
        "animation", "duration %g", n.duration);
  SAME([n valueForKey:@"mine"], @"tag", "animation's other value");

  CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"position"];
  CGPathRef p = somePath();
  k.path = p;
  k.keyTimes = @[ @0, @0.5, @1 ];
  k.calculationMode = kCAAnimationPaced;
  k.rotationMode = kCAAnimationRotateAuto;
  k.values = @[ @1, @2, @3 ];
  CASpringAnimation *s = [CASpringAnimation animationWithKeyPath:@"opacity"];
  s.stiffness = 77;
  s.initialVelocity = 3;
  CATransition *t = [CATransition animation];
  t.type = kCATransitionPush;
  t.subtype = kCATransitionFromTop;
  CAAnimationGroup *g = [CAAnimationGroup animation];
  g.animations = @[ k, s, t ];
  g = secure(g, [CAAnimationGroup class]);
  CHECK(g.animations.count == 3, "group", "%d", (int)g.animations.count);
  if (g.animations.count == 3) {
    k = (id)g.animations[0], s = (id)g.animations[1], t = (id)g.animations[2];
    CHECK(CGPathEqualToPath(k.path, p) && [k.values isEqual:(@[ @1, @2, @3 ])] && k.keyTimes.count == 3 && [k.calculationMode isEqual:kCAAnimationPaced],
          "keyframes", "%d", (int)k.values.count);
    CHECK(s.stiffness == 77 && s.initialVelocity == 3 && s.mass == 1, "spring", "%g", s.stiffness);
    CHECK([t.type isEqual:kCATransitionPush] && [t.subtype isEqual:kCATransitionFromTop], "transition", "%s", t.type.UTF8String);
  }
  CGPathRelease(p);
  // A value of a class that the property cannot have is left out.
  NSKeyedArchiver *a = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
  NSMutableDictionary *plist;
  [a encodeObject:b forKey:NSKeyedArchiveRootObjectKey];
  plist = [NSPropertyListSerialization propertyListWithData:a.encodedData options:NSPropertyListMutableContainers format:NULL error:NULL];
  NSMutableArray *objects = plist[@"$objects"];
  for (NSUInteger i = 0; i < objects.count; i++) {
    if ([objects[i] isEqual:@"position"]) objects[i] = @5;
    else if ([objects[i] isEqual:kCAFillModeBoth]) objects[i] = [NSData dataWithBytes:"x" length:1];
  }
  NSData *wrong = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
  n = [NSKeyedUnarchiver unarchivedObjectOfClass:[CABasicAnimation class] fromData:wrong error:NULL];
  CHECK(n && !n.keyPath && [n.fillMode isEqual:kCAFillModeRemoved], "values of the wrong class", "%s", [n.keyPath description].UTF8String);
}

// ---- UIKit ----
static void views_back(void) {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(10, 20, 200.5, 100)];
  v.backgroundColor = UIColor.systemBlueColor;
  v.tintColor = UIColor.redColor;
  v.tag = 5;
  v.alpha = 0.5;
  v.transform = CGAffineTransformMakeRotation(0.5);
  v.contentMode = UIViewContentModeCenter;
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
  v.clipsToBounds = YES;
  v.layoutMargins = UIEdgeInsetsMake(1, 2, 3, 4);
  v.restorationIdentifier = @"rest";
  UILabel *label = [UILabel new];
  label.text = @"Hello";
  label.font = [UIFont boldSystemFontOfSize:21];
  label.textColor = UIColor.brownColor;
  label.numberOfLines = 3;
  label.textAlignment = NSTextAlignmentRight;
  label.translatesAutoresizingMaskIntoConstraints = NO;
  [label setContentHuggingPriority:700 forAxis:UILayoutConstraintAxisHorizontal];
  UILabel *rich = [[UILabel alloc] initWithFrame:CGRectMake(1, 2, 30, 10)];
  rich.attributedText = [[NSAttributedString alloc] initWithString:@"rich" attributes:@{NSForegroundColorAttributeName : UIColor.greenColor, NSKernAttributeName : @2}];
  UIImageView *picture = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"star"]];
  CGImageRef red = redImage();
  picture.highlightedImage = [UIImage imageWithCGImage:red scale:2 orientation:UIImageOrientationRight];
  CGImageRelease(red);
  UILayoutGuide *guide = [UILayoutGuide new];
  guide.identifier = @"gap";
  [v addLayoutGuide:guide];
  [v addSubview:label];
  [v addSubview:rich];
  [v addSubview:picture];
  UITapGestureRecognizer *tap = [UITapGestureRecognizer new];
  tap.numberOfTapsRequired = 2;
  [v addGestureRecognizer:tap];
  NSArray<NSLayoutConstraint *> *all = @[
    [label.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:12],
    [label.topAnchor constraintEqualToAnchor:v.safeAreaLayoutGuide.topAnchor constant:7],
    [label.widthAnchor constraintGreaterThanOrEqualToAnchor:v.widthAnchor multiplier:0.5],
    [guide.leadingAnchor constraintEqualToAnchor:label.trailingAnchor],
    [label.heightAnchor constraintEqualToConstant:44],
  ];
  all[2].priority = 600;
  all[0].identifier = @"lead";
  for (NSLayoutConstraint *k in all) k.shouldBeArchived = k != all.lastObject;
  [NSLayoutConstraint activateConstraints:all];
  UIView *n = again(v);
  CHECK(CGRectEqualToRect(n.bounds, v.bounds) && CGPointEqualToPoint(n.center, v.center) && CGAffineTransformEqualToTransform(n.transform, v.transform),
        "view place", "%s", NSStringFromCGRect(n.bounds).UTF8String);
  SAME(n.backgroundColor, UIColor.systemBlueColor, "view colour");
  SAME(n.tintColor, UIColor.redColor, "view tint");
  CHECK(n.tag == 5 && n.alpha == 0.5 && n.contentMode == v.contentMode && n.autoresizingMask == v.autoresizingMask && n.clipsToBounds &&
            UIEdgeInsetsEqualToEdgeInsets(n.layoutMargins, v.layoutMargins) && [n.restorationIdentifier isEqual:@"rest"],
        "view values", "tag %d", (int)n.tag);
  CHECK(n.subviews.count == 3 && [n.subviews[0] isKindOfClass:[UILabel class]], "subviews", "%d", (int)n.subviews.count);
  if (n.subviews.count != 3) return;
  UILabel *l2 = (UILabel *)n.subviews[0], *r2 = (UILabel *)n.subviews[1];
  UIImageView *p2 = (UIImageView *)n.subviews[2];
  CHECK([l2.text isEqual:@"Hello"] && l2.numberOfLines == 3 && l2.textAlignment == NSTextAlignmentRight, "label", "%s", l2.text.UTF8String);
  SAME(l2.font, label.font, "label font");
  SAME(l2.textColor, UIColor.brownColor, "label colour");
  NEAR([l2 contentHuggingPriorityForAxis:UILayoutConstraintAxisHorizontal], 700, 0, "hugging");
  NEAR([l2 contentHuggingPriorityForAxis:UILayoutConstraintAxisVertical], [label contentHuggingPriorityForAxis:UILayoutConstraintAxisVertical], 0, "hugging down");
  SAME(r2.attributedText, rich.attributedText, "label with attributes");
  CHECK(CGRectEqualToRect(r2.frame, rich.frame), "label frame", "%s", NSStringFromCGRect(r2.frame).UTF8String);
  CHECK(p2.image.isSymbolImage && !p2.userInteractionEnabled && p2.highlightedImage.scale == 2 && p2.highlightedImage.imageOrientation == UIImageOrientationRight,
        "image view", "scale %g", p2.highlightedImage.scale);
  CHECK(n.layoutGuides.count == 1 && [n.layoutGuides[0].identifier isEqual:@"gap"], "guide", "%d", (int)n.layoutGuides.count);
  CHECK(n.gestureRecognizers.count == 1 && ((UITapGestureRecognizer *)n.gestureRecognizers[0]).numberOfTapsRequired == 2, "gesture", "%d",
        (int)n.gestureRecognizers.count);
  CHECK(!l2.translatesAutoresizingMaskIntoConstraints, "label's constraints", "not its own");
  CHECK(n.constraints.count == 4, "constraints", "%d of 4: shouldBeArchived says which", (int)n.constraints.count);
  for (NSLayoutConstraint *k in n.constraints) {
    if ([k.identifier isEqual:@"lead"]) CHECK(k.constant == 12 && k.firstItem == l2 && k.secondItem == n && k.active, "lead", "%g", k.constant);
    if (k.firstAttribute == NSLayoutAttributeTop) CHECK(k.secondItem == n.safeAreaLayoutGuide, "constraint to the safe area", "%s", object_getClassName(k.secondItem));
    if (k.firstAttribute == NSLayoutAttributeWidth)
      CHECK(k.multiplier == 0.5 && k.priority == 600 && k.relation == NSLayoutRelationGreaterThanOrEqual, "width", "%g", k.multiplier);
  }
  UIView *plain = again([[UIView alloc] initWithFrame:CGRectMake(1, 2, 3, 4)]);
  CHECK(!plain.backgroundColor && plain.userInteractionEnabled && plain.translatesAutoresizingMaskIntoConstraints && plain.opaque, "plain view", "%s",
        plain.backgroundColor.description.UTF8String ?: "-");
}
static void controls_back(void) {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.frame = CGRectMake(5, 6, 120, 40);
  [b setTitle:@"Go" forState:UIControlStateNormal];
  [b setTitle:@"Gone" forState:UIControlStateDisabled];
  [b setTitleColor:UIColor.purpleColor forState:UIControlStateNormal];
  [b setTitleShadowColor:UIColor.grayColor forState:UIControlStateHighlighted];
  [b setImage:[UIImage systemImageNamed:@"star"] forState:UIControlStateSelected];
  b.titleLabel.font = [UIFont systemFontOfSize:22];
  b.titleEdgeInsets = UIEdgeInsetsMake(1, 2, 3, 4);
  [b layoutIfNeeded];
  UIView *badge = [[UIView alloc] initWithFrame:CGRectMake(1, 1, 2, 2)];
  badge.tag = 77;
  [b addSubview:badge];
  UIButton *n = again(b);
  [n layoutIfNeeded];
  CHECK([[n titleForState:0] isEqual:@"Go"] && [[n titleForState:UIControlStateDisabled] isEqual:@"Gone"] && n.buttonType == UIButtonTypeSystem, "button", "%s",
        [n titleForState:0].UTF8String);
  SAME([n titleColorForState:0], UIColor.purpleColor, "button colour");
  SAME([n titleShadowColorForState:UIControlStateHighlighted], UIColor.grayColor, "button shadow");
  CHECK([n imageForState:UIControlStateSelected].isSymbolImage && n.titleLabel.font.pointSize == 22 && n.titleEdgeInsets.left == 2, "button's rest", "%g",
        n.titleLabel.font.pointSize);
  CHECK([n viewWithTag:77] && n.subviews.count == b.subviews.count, "button's subviews", "%d, were %d", (int)n.subviews.count, (int)b.subviews.count);
  UIButtonConfiguration *c = [UIButtonConfiguration filledButtonConfiguration];
  c.title = @"Fill";
  c.subtitle = @"below";
  c.baseBackgroundColor = UIColor.redColor;
  c.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
  c.contentInsets = NSDirectionalEdgeInsetsMake(1, 2, 3, 4);
  n = again([UIButton buttonWithConfiguration:c primaryAction:nil]);
  CHECK([n.configuration.title isEqual:@"Fill"] && [n.configuration.subtitle isEqual:@"below"] && n.configuration.contentInsets.trailing == 4 &&
            n.configuration.cornerStyle == UIButtonConfigurationCornerStyleCapsule,
        "button configuration", "%s", n.configuration.title.UTF8String);
  SAME(n.configuration.baseBackgroundColor, UIColor.redColor, "button configuration colour");
  CHECK([n.configuration isEqual:c], "button configuration look", "another");

  UISwitch *s = [UISwitch new];
  s.on = YES;
  s.enabled = NO;
  s = again(s);
  CHECK(s.on && !s.enabled && s.subviews.count == [UISwitch new].subviews.count, "switch", "%d parts", (int)s.subviews.count);
  UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 100, 34)];
  slider.maximumValue = 9, slider.minimumValue = -1, slider.value = 4;
  slider = again(slider);
  CHECK(slider.value == 4 && slider.maximumValue == 9 && slider.minimumValue == -1, "slider", "%g", slider.value);
  UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[ @"one", @"two", @"three" ]];
  seg.selectedSegmentIndex = 2;
  [seg setEnabled:NO forSegmentAtIndex:1];
  seg = again(seg);
  CHECK(seg.numberOfSegments == 3 && seg.selectedSegmentIndex == 2 && ![seg isEnabledForSegmentAtIndex:1] && [[seg titleForSegmentAtIndex:0] isEqual:@"one"],
        "segments", "%d", (int)seg.numberOfSegments);
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 90, 30)];
  f.text = @"in", f.placeholder = @"hint", f.borderStyle = UITextBorderStyleRoundedRect, f.keyboardType = UIKeyboardTypeURL;
  [f layoutIfNeeded];
  UITextField *f2 = again(f);
  CHECK([f2.text isEqual:@"in"] && [f2.placeholder isEqual:@"hint"] && f2.borderStyle == f.borderStyle && f2.keyboardType == UIKeyboardTypeURL, "text field", "%s",
        f2.text.UTF8String);
  UITextView *t = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 90, 60)];
  t.text = @"many\nlines";
  t.textColor = UIColor.redColor;
  t.editable = NO;
  [t layoutIfNeeded];
  UITextView *t2 = again(t);
  CHECK([t2.text isEqual:t.text] && !t2.editable && t2.gestureRecognizers.count == t.gestureRecognizers.count, "text view", "%s, %d gestures, were %d",
        t2.text.UTF8String, (int)t2.gestureRecognizers.count, (int)t.gestureRecognizers.count);
  SAME(t2.textColor, UIColor.redColor, "text view colour");
  UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ [UILabel new], [UISwitch new] ]];
  stack.axis = UILayoutConstraintAxisVertical, stack.spacing = 6;
  stack.frame = CGRectMake(0, 0, 100, 100);
  [stack layoutIfNeeded];
  stack = again(stack);
  CHECK(stack.arrangedSubviews.count == 2 && stack.subviews.count == 2 && stack.spacing == 6 && stack.axis == UILayoutConstraintAxisVertical, "stack", "%d",
        (int)stack.arrangedSubviews.count);
  UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 50, 50)];
  scroll.contentSize = CGSizeMake(50, 500), scroll.contentOffset = CGPointMake(0, 100), scroll.pagingEnabled = YES;
  UIView *inside = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 50, 500)];
  [scroll addSubview:inside];
  int gestures = (int)scroll.gestureRecognizers.count;
  scroll = again(scroll);
  CHECK(scroll.contentOffset.y == 100 && scroll.contentSize.height == 500 && scroll.pagingEnabled && (int)scroll.gestureRecognizers.count == gestures,
        "scroll view", "at %g, %d gestures, were %d", scroll.contentOffset.y, (int)scroll.gestureRecognizers.count, gestures);
  UITableViewCell *row = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"row"];
  row.textLabel.text = @"T", row.detailTextLabel.text = @"D", row.accessoryType = UITableViewCellAccessoryCheckmark;
  row = again(row);
  CHECK([row.textLabel.text isEqual:@"T"] && [row.detailTextLabel.text isEqual:@"D"] && row.accessoryType == UITableViewCellAccessoryCheckmark &&
            [row.reuseIdentifier isEqual:@"row"] && [row.textLabel isDescendantOfView:row.contentView],
        "cell", "%s", row.textLabel.text.UTF8String);
  UIVisualEffectView *e = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
  [e.contentView addSubview:[UISwitch new]];
  e = again(e);
  CHECK([e.effect isEqual:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]] && e.contentView.subviews.count == 1, "effect view", "%d",
        (int)e.contentView.subviews.count);
}
@interface Page : UIViewController
@end
@implementation Page
@end
static void controllers_back(void) {
  Page *p = [Page new];
  p.title = @"Page";
  p.modalPresentationStyle = UIModalPresentationFullScreen;
  UIBarButtonItem *left = [[UIBarButtonItem alloc] initWithTitle:@"L" style:UIBarButtonItemStylePlain target:p action:@selector(viewDidLoad)];
  left.tag = 3, left.enabled = NO;
  p.navigationItem.leftBarButtonItem = left;
  p.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemTrash target:nil action:NULL];
  p.navigationItem.prompt = @"Prompt";
  p.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
  p.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Tab" image:[UIImage systemImageNamed:@"star"] tag:9];
  p.tabBarItem.badgeValue = @"4";
  UIViewController *child = [UIViewController new];
  [p addChildViewController:child];
  [p.view addSubview:child.view];
  child.view.tag = 12;
  p.view.backgroundColor = UIColor.redColor;
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:p];
  nav.navigationBarHidden = YES;
  nav = again(nav);
  p = (Page *)nav.topViewController;
  CHECK([p isMemberOfClass:[Page class]] && nav.navigationBarHidden, "navigation controller", "%s", object_getClassName(p));
  if (![p isMemberOfClass:[Page class]]) return;
  left = p.navigationItem.leftBarButtonItem;
  CHECK([p.title isEqual:@"Page"] && p.modalPresentationStyle == UIModalPresentationFullScreen, "controller", "%s", p.title.UTF8String);
  CHECK([left.title isEqual:@"L"] && left.tag == 3 && !left.enabled && left.target == p && left.action == @selector(viewDidLoad), "bar item", "%s", left.title.UTF8String);
  CHECK([p.navigationItem.prompt isEqual:@"Prompt"] && p.navigationItem.rightBarButtonItem &&
            p.navigationItem.largeTitleDisplayMode == UINavigationItemLargeTitleDisplayModeNever,
        "navigation item", "%s", p.navigationItem.prompt.UTF8String);
  CHECK([p.tabBarItem.title isEqual:@"Tab"] && p.tabBarItem.tag == 9 && [p.tabBarItem.badgeValue isEqual:@"4"], "tab item", "%s", p.tabBarItem.title.UTF8String);
  SAME(p.view.backgroundColor, UIColor.redColor, "controller's view");
  CHECK(p.childViewControllers.count == 1 && p.childViewControllers[0].view.tag == 12 && p.childViewControllers[0].view.superview == p.view, "child", "%d",
        (int)p.childViewControllers.count);
}
void archives(void) {
  layers_back();
  animations_back();
  views_back();
  controls_back();
  controllers_back();
  UISpringTimingParameters *s = [[UISpringTimingParameters alloc] initWithMass:2 stiffness:30 damping:4 initialVelocity:CGVectorMake(5, 6)];
  UISpringTimingParameters *n = again(s);
  CHECK(n.initialVelocity.dy == 6, "spring timing", "%g", n.initialVelocity.dy);
  UIViewPropertyAnimator *a = [[UIViewPropertyAnimator alloc] initWithDuration:0 timingParameters:s],
                         *b = [[UIViewPropertyAnimator alloc] initWithDuration:0 timingParameters:n];
  NEAR(b.duration, a.duration, 1e-9, "spring timing's duration");
}
