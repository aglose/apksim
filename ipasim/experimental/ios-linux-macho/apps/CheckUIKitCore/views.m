#import "check.h"

@interface Loud : UIView
@property(copy, nonatomic) NSString *name;
@property(nonatomic) int layouts, draws;
@property(nonatomic) BOOL insists;  // asks for the next drawing in each one
@property(nonatomic) CGFloat slop;
@end
@implementation Loud
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) _name = @"v";
  return self;
}
- (void)say:(NSString *)what on:(id)other {
  [Calls add:[NSString stringWithFormat:@"%@.%@%s", _name, what, other ? "" : "(nil)"]];
}
- (void)willMoveToSuperview:(UIView *)v { [self say:@"willSuper" on:v]; }
- (void)didMoveToSuperview { [self say:@"didSuper" on:self.superview]; }
- (void)willMoveToWindow:(UIWindow *)w { [self say:@"willWindow" on:w]; }
- (void)didMoveToWindow { [self say:@"didWindow" on:self.window]; }
- (void)didAddSubview:(UIView *)v { [self say:@"didAdd" on:v]; }
- (void)willRemoveSubview:(UIView *)v { [self say:@"willRemove" on:v]; }
- (void)tintColorDidChange { [Calls add:[_name stringByAppendingString:@".tint"]]; }
- (void)layoutSubviews {
  [super layoutSubviews];
  _layouts++;
}
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
  return CGRectContainsPoint(CGRectInset(self.bounds, -_slop, -_slop), p);
}
@end
@interface Drawn : Loud
@end
@implementation Drawn
- (void)drawRect:(CGRect)rect {
  self.draws++;
  if (self.insists) [self setNeedsDisplay];
  [[UIColor redColor] setFill];
  UIRectFill(CGRectMake(0, 0, self.bounds.size.width / 2, self.bounds.size.height));
}
@end

static Loud *loud(NSString *name, CGRect frame) {
  Loud *v = [[Loud alloc] initWithFrame:frame];
  v.name = name;
  return v;
}
static UIView *plain(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
  return [[UIView alloc] initWithFrame:CGRectMake(x, y, w, h)];
}

static void defaults(void) {
  UIView *v = [UIView new];
  RECT(v.frame, 0, 0, 0, 0, "frame of a new view");
  CHECK(v.alpha == 1 && !v.hidden && v.opaque && !v.clipsToBounds && v.userInteractionEnabled, "defaults", "wrong");
  CHECK(!v.multipleTouchEnabled && !v.exclusiveTouch && v.autoresizesSubviews && v.autoresizingMask == 0,
        "more defaults", "wrong");
  CHECK(v.contentMode == UIViewContentModeScaleToFill && v.tag == 0 && v.backgroundColor == nil, "content defaults",
        "wrong");
  CHECK(v.layer.delegate == (id)v && [UIView layerClass] == [CALayer class], "the layer's delegate is the view", "no");
  CHECK(v.subviews && v.subviews.count == 0, "subviews of a new view", "nil");
  CHECK(!v.canBecomeFirstResponder && v.nextResponder == nil, "a new view as a responder", "wrong");
  UIEdgeInsets m = v.layoutMargins;
  CHECK(m.top == 8 && m.left == 8 && m.bottom == 8 && m.right == 8, "default margins", "%g %g", m.top, m.left);
  UIView *parent = plain(0, 0, 400, 470), *child = plain(0, 0, 400, 470);
  parent.layoutMargins = UIEdgeInsetsMake(15, 16, 20, 18);
  child.preservesSuperviewLayoutMargins = YES;
  [parent addSubview:child];
  parent.frame = CGRectMake(0, 0, 300, 180);
  m = child.layoutMargins;
  CHECK(m.bottom == 20 && m.right == 18, "fitting after shrink", "%g %g", m.bottom, m.right);
  child.frame = CGRectMake(4, 3, 290, 170);
  m = child.layoutMargins;
  CHECK(m.top == 12 && m.left == 12 && m.right == 12 && m.bottom == 13, "inset margins", "%g %g", m.top, m.bottom);
}

static NSString *sorted(NSString *calls) {
  NSArray *all = [[calls componentsSeparatedByString:@" "] sortedArrayUsingSelector:@selector(compare:)];
  return [all componentsJoinedByString:@" "];
}
static void hierarchy(void) {
  Loud *p = loud(@"p", CGRectMake(0, 0, 100, 100)), *c = loud(@"c", CGRectMake(0, 0, 10, 10));
  [stage addSubview:p];
  // Which of the two will-calls comes first is not written down anywhere, so it is not checked.
  SAME(sorted([Calls take]), @"p.didSuper p.didWindow p.willSuper p.willWindow", "a view enters a window");
  [p addSubview:c];
  NSString *calls = [Calls take];
  CHECK([calls hasSuffix:@"p.didAdd"] && [calls hasPrefix:@"c.will"], "addSubview:", "%s", calls.UTF8String);
  [c removeFromSuperview];
  calls = [Calls take];
  CHECK([calls hasPrefix:@"p.willRemove c.will"], "removeFromSuperview", "%s", calls.UTF8String);
  SAME(sorted(calls), @"c.didSuper(nil) c.didWindow(nil) c.willSuper(nil) c.willWindow(nil) p.willRemove", "its calls");
  [p removeFromSuperview];
  [Calls take];
  [p addSubview:c];
  SAME([Calls take], @"c.willSuper c.didSuper p.didAdd", "addSubview: outside a window");
  [stage addSubview:p];
  CHECK([[Calls take] containsString:@"c.didWindow"] && c.window == window, "the whole tree enters", "no");
  [p removeFromSuperview];
  [Calls take];
  @autoreleasepool {
    UIView *going = [UIView new];
    [going addSubview:c];
    [Calls take];
  }
  CHECK([[Calls take] hasPrefix:@"c.willSuper(nil)"] && !c.superview, "the end of a superview", "nobody was told");

  UIView *a = plain(0, 0, 1, 1), *b = plain(0, 0, 1, 1), *d = plain(0, 0, 1, 1), *e = plain(0, 0, 1, 1);
  UIView *q = plain(0, 0, 10, 10);
  [q addSubview:a];
  [q addSubview:b];
  [q insertSubview:d atIndex:0];
  SAME(q.subviews, (@[ d, a, b ]), "insertSubview:atIndex:");
  [q insertSubview:e aboveSubview:a];
  SAME(q.subviews, (@[ d, a, e, b ]), "insertSubview:aboveSubview:");
  [q insertSubview:b belowSubview:d];
  SAME(q.subviews, (@[ b, d, a, e ]), "insertSubview:belowSubview: moves");
  [q exchangeSubviewAtIndex:0 withSubviewAtIndex:3];
  SAME(q.subviews, (@[ e, d, a, b ]), "exchangeSubviewAtIndex:");
  [q bringSubviewToFront:d];
  [q sendSubviewToBack:b];
  SAME(q.subviews, (@[ b, e, a, d ]), "bringSubviewToFront: and sendSubviewToBack:");
  [q addSubview:b];
  SAME(q.subviews, (@[ e, a, d, b ]), "addSubview: of a subview moves it to the front");
  CHECK(q.layer.sublayers.count == 4 && q.layer.sublayers[0] == e.layer && q.layer.sublayers[3] == b.layer,
        "layers follow the views", "%lu", (unsigned long)q.layer.sublayers.count);
  [stage addSubview:a];
  CHECK(a.superview == stage && q.subviews.count == 3, "a view has one superview", "%lu",
        (unsigned long)q.subviews.count);
  a.tag = 7;
  CHECK([stage viewWithTag:7] == a && ![stage viewWithTag:8], "viewWithTag:", "wrong");
  CHECK([a isDescendantOfView:window] && [a isDescendantOfView:a] && ![stage isDescendantOfView:a],
        "isDescendantOfView:", "wrong");
  __weak UIView *gone;
  @autoreleasepool {
    UIView *t = plain(0, 0, 1, 1);
    gone = t;
    [stage addSubview:t];
    CHECK(gone.window == window, "window", "nil");
    [t removeFromSuperview];
    t = nil;
  }
  spin(0.03);
  CHECK(!gone, "a removed view is freed", "it is not");
}

static void geometry(void) {
  UIView *v = plain(10, 20, 100, 50);
  POINT(v.center, 60, 45, "center");
  v.bounds = CGRectMake(5, 5, 40, 30);
  RECT(v.frame, 40, 30, 40, 30, "frame after bounds: the center stays");
  v.frame = CGRectMake(0, 0, 100, 50);
  RECT(v.bounds, 5, 5, 100, 50, "bounds after frame: the origin stays");
  v.bounds = CGRectMake(0, 0, 100, 50);
  v.center = CGPointMake(100, 100);
  v.transform = CGAffineTransformMakeRotation(M_PI_2);
  RECT(v.frame, 75, 50, 50, 100, "frame of a turned view is its box");
  v.transform = CGAffineTransformMakeScale(2, 2);
  RECT(v.frame, 0, 50, 200, 100, "frame of a scaled view");
  RECT(v.bounds, 0, 0, 100, 50, "bounds of a scaled view");
  v.frame = CGRectMake(0, 0, 100, 100);
  RECT(v.bounds, 0, 0, 50, 50, "setting the frame of a scaled view");
  CHECK(CGAffineTransformEqualToTransform(v.transform, CGAffineTransformMakeScale(2, 2)), "transform", "changed");

  UIView *outer = plain(10, 10, 200, 200), *inner = plain(20, 30, 50, 50);
  [stage addSubview:outer];
  [outer addSubview:inner];
  POINT([inner convertPoint:CGPointMake(1, 2) toView:outer], 21, 32, "convertPoint:toView:");
  POINT([inner convertPoint:CGPointMake(1, 2) toView:nil], 31, 42, "convertPoint:toView:nil is the window");
  POINT([outer convertPoint:CGPointMake(21, 32) toView:inner], 1, 2, "convertPoint:toView: inwards");
  RECT([inner convertRect:inner.bounds toView:stage], 30, 40, 50, 50, "convertRect:toView:");
  RECT([inner convertRect:CGRectMake(30, 40, 5, 5) fromView:nil], 0, 0, 5, 5, "convertRect:fromView:nil");
  outer.bounds = CGRectMake(0, 100, 200, 200);
  POINT([inner convertPoint:CGPointZero toView:nil], 30, -60, "a bounds origin moves what is inside");
  outer.bounds = CGRectMake(0, 0, 200, 200);
  outer.transform = CGAffineTransformMakeRotation(M_PI_2);
  POINT([outer convertPoint:CGPointZero toView:stage], 210, 10, "converting out of a turned view");
  POINT([stage convertPoint:CGPointMake(210, 10) toView:outer], 0, 0, "converting into a turned view");
}

static void autoresizing(void) {
  struct { UIViewAutoresizing mask; double x, w; const char *name;
  } t[] = {
      {0, 10, 50, "no mask"},
      {UIViewAutoresizingFlexibleWidth, 10, 150, "flexible width"},
      {UIViewAutoresizingFlexibleLeftMargin, 110, 50, "flexible left margin"},
      {UIViewAutoresizingFlexibleRightMargin, 10, 50, "flexible right margin"},
      {UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin, 30, 50, "both margins"},
      {UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleRightMargin,
       20, 100, "everything"},
  };
  for (size_t i = 0; i < sizeof t / sizeof *t; i++) {
    UIView *p = plain(0, 0, 100, 100), *c = plain(10, 5, 50, 20);
    c.autoresizingMask = t[i].mask;
    [p addSubview:c];
    p.frame = CGRectMake(0, 0, 200, 100);
    RECT(c.frame, t[i].x, 5, t[i].w, 20, t[i].name);
    p.frame = CGRectMake(50, 0, 100, 100);
    RECT(c.frame, 10, 5, 50, 20, "back to the first size");
  }
  UIView *p = plain(0, 0, 100, 100), *c = plain(0, 0, 100, 100);
  c.autoresizingMask = UIViewAutoresizingFlexibleHeight;
  p.autoresizesSubviews = NO;
  [p addSubview:c];
  p.frame = CGRectMake(0, 0, 50, 50);
  RECT(c.frame, 0, 0, 100, 100, "autoresizesSubviews = NO");

  // The layers a view adds to its own, often with itself as their delegate to have no animations, are not its size.
  p = plain(0, 0, 100, 100), c = plain(0, 0, 100, 100);
  c.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [p addSubview:c];
  CALayer *extra = [CALayer layer];
  extra.delegate = (id)p;
  [p.layer addSublayer:extra];
  extra.frame = CGRectMake(0, 0, 10, 10);
  extra.frame = CGRectMake(0, 0, 60, 10);
  RECT(c.frame, 0, 0, 100, 100, "a change of another layer");
  extra.delegate = nil;
  UIScrollView *s = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
  s.contentSize = CGSizeMake(100, 400);
  c = plain(0, 0, 100, 100);
  c.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [s addSubview:c];
  [s flashScrollIndicators];
  RECT(c.frame, 0, 0, 100, 100, "in a scroll view with its indicators");
}

@interface Ordered : UIView
@end
@implementation Ordered
- (void)layoutSubviews {
  [super layoutSubviews];
  [Calls add:[NSString stringWithFormat:@"%d", (int)self.tag]];
}
@end
static UIView *ordered(int tag, UIView *in) {
  UIView *v = [[Ordered alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
  v.tag = tag;
  [in addSubview:v];
  return v;
}

static void layout(void) {
  Loud *v = loud(@"v", CGRectMake(0, 200, 100, 100));  // away from the safe area, whose changes ask for layout
  [stage addSubview:v];
  [v layoutIfNeeded];
  CHECK(v.layouts == 1, "laid out once in the window", "%d", v.layouts);
  [v layoutIfNeeded];
  CHECK(v.layouts == 1, "layoutIfNeeded without a need", "%d", v.layouts);
  [v setNeedsLayout];
  [v setNeedsLayout];
  CHECK(v.layouts == 1, "setNeedsLayout waits", "%d", v.layouts);
  spin(0.05);
  CHECK(v.layouts == 2, "setNeedsLayout is done once in the next turn", "%d", v.layouts);
  v.center = CGPointMake(200, 300);
  [v layoutIfNeeded];
  CHECK(v.layouts == 2, "moving needs no layout", "%d", v.layouts);
  v.bounds = CGRectMake(0, 0, 120, 100);
  [v layoutIfNeeded];
  CHECK(v.layouts == 3, "a new size does", "%d", v.layouts);
  UIView *sub = plain(0, 0, 10, 10);
  [v addSubview:sub];
  [v layoutIfNeeded];
  CHECK(v.layouts == 4, "a new subview does", "%d", v.layouts);
  [stage setNeedsLayout];
  [stage layoutIfNeeded];
  CHECK(v.layouts == 4, "the superview's layout is not the subview's", "%d", v.layouts);

  UIView *all = ordered(1, stage), *first = ordered(2, all), *second = ordered(3, all);
  ordered(4, first), ordered(5, second);
  [Calls take];
  [all layoutIfNeeded];
  SAME([Calls take], @"1 2 3 4 5", "a view, its subviews, then what is in those");
  [all removeFromSuperview];
  CGSize s = [v sizeThatFits:CGSizeMake(10, 10)];
  CHECK(s.width == 120 && s.height == 100, "sizeThatFits: is the size it has", "%g %g", s.width, s.height);
}

static void safeArea(void) {
  UIEdgeInsets i = stage.safeAreaInsets;
  CHECK(i.top == 59 && i.bottom == 34 && i.left == 0 && i.right == 0, "safe area of the screen", "%g %g %g %g", i.top,
        i.left, i.bottom, i.right);
  UIView *v = plain(0, 20, 393, 300);
  [stage addSubview:v];
  i = v.safeAreaInsets;
  CHECK(i.top == 39 && i.bottom == 0, "safe area of a view partly below the bar", "%g %g", i.top, i.bottom);
  v.frame = CGRectMake(0, 100, 393, 300);
  [stage layoutIfNeeded];
  i = v.safeAreaInsets;
  CHECK(i.top == 0 && i.bottom == 0, "safe area of a view in the middle", "%g %g", i.top, i.bottom);
  v.frame = CGRectMake(0, 852, 393, 783);  // a sheet that has yet to come up
  CHECK(v.safeAreaInsets.bottom == 34, "safe area of a view below the screen", "%g", v.safeAreaInsets.bottom);
  v.frame = CGRectMake(-30, 700, 453, 300);
  i = v.safeAreaInsets;
  CHECK(i.top == 0 && i.bottom == 34 && i.left == 0, "safe area of a view that reaches past the screen", "%g %g %g",
        i.top, i.bottom, i.left);
  // Its height is that of what stands in its safe area, and that depends on how far down it reaches.
  v.frame = CGRectMake(0, 732, 393, 120);
  UIView *grows = plain(0, 0, 0, 0), *text = plain(0, 0, 0, 0);
  grows.translatesAutoresizingMaskIntoConstraints = text.translatesAutoresizingMaskIntoConstraints = NO;
  [v addSubview:grows];
  [grows addSubview:text];
  [NSLayoutConstraint activateConstraints:@[
    [grows.topAnchor constraintEqualToAnchor:v.topAnchor], [text.topAnchor constraintEqualToAnchor:grows.topAnchor],
    [grows.widthAnchor constraintEqualToConstant:50], [text.heightAnchor constraintEqualToConstant:120],
    [text.bottomAnchor constraintEqualToAnchor:grows.safeAreaLayoutGuide.bottomAnchor],
  ]];
  [stage layoutIfNeeded];
  RECT(grows.frame, 0, 0, 50, 154, "a view that grows with its safe area comes to rest");
  UIView *loose = plain(0, 0, 10, 10);
  CHECK(UIEdgeInsetsEqualToEdgeInsets(loose.safeAreaInsets, UIEdgeInsetsZero), "safe area outside a window",
        "not zero");
  UILayoutGuide *g = stage.safeAreaLayoutGuide;
  RECT(g.layoutFrame, 0, 59, 393, 852 - 59 - 34, "safeAreaLayoutGuide");
}

static void tint(void) {
  Loud *p = loud(@"p", CGRectZero), *c = loud(@"c", CGRectZero);
  [p addSubview:c];
  [stage addSubview:p];
  SAME(c.tintColor, window.tintColor, "the tint colour is inherited");
  [Calls take];
  p.tintColor = [UIColor redColor];
  SAME([Calls take], @"p.tint c.tint", "tintColorDidChange");
  SAME(c.tintColor, [UIColor redColor], "the parent's tint colour");
  c.tintColor = [UIColor greenColor];
  [Calls take];
  p.tintColor = [UIColor blueColor];
  SAME([Calls take], @"p.tint", "a view with its own tint is not told");
  c.tintColor = nil;
  SAME(c.tintColor, [UIColor blueColor], "nil inherits again");
  p.tintAdjustmentMode = UIViewTintAdjustmentModeDimmed;
  CHECK(c.tintAdjustmentMode == UIViewTintAdjustmentModeDimmed && ![c.tintColor isEqual:[UIColor blueColor]],
        "dimmed tint", "not dimmed");
}

static void hits(void) {
  UIView *box = plain(0, 100, 200, 200), *low = plain(0, 0, 100, 100);
  Loud *top = loud(@"t", CGRectMake(50, 50, 100, 100));
  [stage addSubview:box];
  [box addSubview:low];
  [box addSubview:top];
  CHECK([box hitTest:CGPointMake(60, 60) withEvent:nil] == top, "the topmost view is hit", "no");
  CHECK([box hitTest:CGPointMake(10, 10) withEvent:nil] == low, "the lower view is hit", "no");
  CHECK([box hitTest:CGPointMake(190, 10) withEvent:nil] == box, "the view itself is hit", "no");
  CHECK(![box hitTest:CGPointMake(200, 10) withEvent:nil], "the right edge is outside", "it is inside");
  top.hidden = YES;
  CHECK([box hitTest:CGPointMake(60, 60) withEvent:nil] == low, "a hidden view is not hit", "it is");
  top.hidden = NO;
  top.alpha = 0.009;
  CHECK([box hitTest:CGPointMake(60, 60) withEvent:nil] == low, "a transparent view is not hit", "it is");
  top.alpha = 0.02;
  CHECK([box hitTest:CGPointMake(60, 60) withEvent:nil] == top, "a faint view is hit", "it is not");
  top.userInteractionEnabled = NO;
  CHECK([box hitTest:CGPointMake(60, 60) withEvent:nil] == low, "a view without interaction lets through", "no");
  top.userInteractionEnabled = YES;
  top.slop = 20;
  CHECK([box hitTest:CGPointMake(160, 60) withEvent:nil] == top, "pointInside: may be larger", "no");
  top.frame = CGRectMake(150, 150, 100, 100);
  CHECK(![box hitTest:CGPointMake(220, 220) withEvent:nil], "outside the superview nothing is hit", "it is");
  top.frame = CGRectMake(50, 50, 100, 100);
  top.slop = 0;
  top.transform = CGAffineTransformMakeRotation(M_PI_4);
  CHECK([box hitTest:CGPointMake(52, 52) withEvent:nil] == low, "the corner of a turned view", "it is hit");
}

static void drawing(void) {
  Drawn *v = [[Drawn alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
  v.backgroundColor = [UIColor blueColor];
  [stage addSubview:v];
  spin(0.05);
  CHECK(v.draws == 1, "drawRect: once", "%d", v.draws);
  PIXEL(v.layer, 10, 10, 255, 0, 0, 255, "what drawRect: drew");
  PIXEL(v.layer, 30, 10, 0, 0, 255, 255, "the background around it");
  v.center = CGPointMake(100, 100);
  v.alpha = 0.5;
  spin(0.05);
  CHECK(v.draws == 1, "moving and fading draw nothing again", "%d", v.draws);
  [v setNeedsDisplay];
  [v setNeedsDisplay];
  spin(0.05);
  CHECK(v.draws == 2, "setNeedsDisplay draws once", "%d", v.draws);
  v.insists = YES;
  [v setNeedsDisplay];
  spin(0.1);
  CHECK(v.draws == 3, "setNeedsDisplay in drawRect: does not draw forever", "%d", v.draws);
  v.insists = NO;
  v.draws = 2;
  v.frame = CGRectMake(0, 0, 80, 40);
  spin(0.05);
  CHECK(v.draws == 2, "scale to fill does not draw on a new size", "%d", v.draws);
  v.contentMode = UIViewContentModeRedraw;
  v.frame = CGRectMake(0, 0, 60, 40);
  spin(0.05);
  CHECK(v.draws == 3, "redraw does", "%d", v.draws);
  UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(60, 40)];
  v.alpha = 1;
  UIImage *shot = [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [v drawViewHierarchyInRect:v.bounds afterScreenUpdates:YES];
  }];
  UIImageView *shown = [[UIImageView alloc] initWithImage:shot];
  PIXEL(shown.layer, 10, 10, 255, 0, 0, 255, "drawViewHierarchyInRect:");
  UIView *copy = [v snapshotViewAfterScreenUpdates:YES];
  RECT(copy.frame, 0, 0, 60, 40, "size of a snapshot");
  UIView *mask = [[UIView alloc] initWithFrame:CGRectMake(20, 0, 40, 40)];
  mask.backgroundColor = [UIColor whiteColor];
  v.maskView = nil;  // none before either
  v.maskView = mask;
  CHECK(v.maskView == mask && v.layer.mask == mask.layer, "maskView", "not the layer's mask");
  PIXEL(v.layer, 10, 10, 0, 0, 0, 0, "outside the mask");
  v.maskView = nil;
  CHECK(!v.maskView && !v.layer.mask, "no maskView any more", "there is one");
  PIXEL(v.layer, 10, 10, 255, 0, 0, 255, "without the mask");
}

@interface Styled : UIView
@end
@implementation Styled
- (void)traitCollectionDidChange:(UITraitCollection *)old {
  [super traitCollectionDidChange:old];
  if (old && old.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
    [Calls add:self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? @"dark" : @"light"];
  }
}
@end
static void traits(void) {
  UITraitCollection *t = stage.traitCollection;
  CHECK(t.horizontalSizeClass == UIUserInterfaceSizeClassCompact &&
            t.verticalSizeClass == UIUserInterfaceSizeClassRegular,
        "size classes", "%ld %ld", (long)t.horizontalSizeClass, (long)t.verticalSizeClass);
  CHECK(t.displayScale == 2 && t.userInterfaceIdiom == UIUserInterfaceIdiomPhone, "scale and idiom", "wrong");
  CHECK(t.userInterfaceStyle == UIUserInterfaceStyleLight, "starts light", "%ld", (long)t.userInterfaceStyle);
  UIView *p = plain(0, 0, 10, 10);
  Styled *c = [[Styled alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
  [p addSubview:c];
  [stage addSubview:p];
  spin(0.05);
  c.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
    return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor greenColor] : [UIColor redColor];
  }];
  PIXEL(c.layer, 5, 5, 255, 0, 0, 255, "a dynamic colour in the light");
  [Calls take];
  p.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  spin(0.05);
  SAME([Calls take], @"dark", "overrideUserInterfaceStyle tells the subviews");
  CHECK(c.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark, "the subview's traits", "light");
  PIXEL(c.layer, 5, 5, 0, 255, 0, 255, "a dynamic colour in the dark");
  UITraitCollection *mix = [UITraitCollection traitCollectionWithTraitsFromCollections:@[
    [UITraitCollection traitCollectionWithDisplayScale:3],
    [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark]
  ]];
  CHECK(mix.displayScale == 3 && mix.userInterfaceStyle == UIUserInterfaceStyleDark &&
            mix.verticalSizeClass == UIUserInterfaceSizeClassUnspecified,
        "traitCollectionWithTraitsFromCollections:", "wrong");
  CHECK([mix containsTraitsInCollection:[UITraitCollection traitCollectionWithDisplayScale:3]] &&
            ![mix containsTraitsInCollection:[UITraitCollection traitCollectionWithDisplayScale:2]],
        "containsTraitsInCollection:", "wrong");
}

void views(void) {
  defaults();
  hierarchy();
  geometry();
  autoresizing();
  layout();
  safeArea();
  tint();
  hits();
  drawing();
  traits();
}
