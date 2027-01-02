#import "check.h"

#define kNone UIViewNoIntrinsicMetric

static UIStackView *stack(UILayoutConstraintAxis axis, double spacing, NSArray<UIView *> *views) {
  UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:views];
  s.axis = axis;
  s.spacing = spacing;
  return s;
}

static void across(void) {
  Box *a = [Box box:50 height:20], *b = [Box box:30 height:40], *c = [Box box:20 height:10];
  UIStackView *s = stack(UILayoutConstraintAxisHorizontal, 5, @[ a, b, c ]);
  s.frame = CGRectMake(0, 0, 200, 60);
  CHECK(!a.translatesAutoresizingMaskIntoConstraints, "arranged views are constrained", "not");
  [a setContentHuggingPriority:100 forAxis:UILayoutConstraintAxisHorizontal];
  [s layoutIfNeeded];
  FRAME(a, 0, 0, 140, 60, "fill: the lowest hugging takes the rest");
  FRAME(b, 145, 0, 30, 60, "fill: second");
  FRAME(c, 180, 0, 20, 60, "fill: third");
  CGSize fit = [s systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
  NEAR(fit.width, 110, 0.01, "its own width");
  NEAR(fit.height, 40, 0.01, "its own height");
  s.alignment = UIStackViewAlignmentCenter;
  [s layoutIfNeeded];
  FRAME(b, 145, 10, 30, 40, "centred across");
  FRAME(c, 180, 25, 20, 10, "centred across, smaller");
  s.alignment = UIStackViewAlignmentTop;
  [s layoutIfNeeded];
  FRAME(c, 180, 0, 20, 10, "at the top");
  s.alignment = UIStackViewAlignmentBottom;
  [s layoutIfNeeded];
  FRAME(c, 180, 50, 20, 10, "at the bottom");

  s.distribution = UIStackViewDistributionFillEqually;
  s.alignment = UIStackViewAlignmentFill;
  s.spacing = 10;
  [s layoutIfNeeded];
  FRAME(a, 0, 0, 60, 60, "equally: first");
  FRAME(b, 70, 0, 60, 60, "equally: second");
  FRAME(c, 140, 0, 60, 60, "equally: third");
  b.hidden = YES;
  [s layoutIfNeeded];
  FRAME(a, 0, 0, 95, 60, "hidden views give up their place: first");
  FRAME(c, 105, 0, 95, 60, "hidden views give up their place: third");
  b.hidden = NO;
  s.distribution = UIStackViewDistributionEqualSpacing;
  s.spacing = 0;
  [s layoutIfNeeded];
  FRAME(a, 0, 0, 50, 60, "equal spacing: first");
  FRAME(b, 100, 0, 30, 60, "equal spacing: second");
  FRAME(c, 180, 0, 20, 60, "equal spacing: third");
  s.distribution = UIStackViewDistributionEqualCentering;
  [s layoutIfNeeded];
  NEAR(CGRectGetMidX(b.frame), 107.5, 0.51, "equal centring");  // between centres at 25 and 190
  s.distribution = UIStackViewDistributionFillProportionally;
  [s layoutIfNeeded];
  FRAME(a, 0, 0, 100, 60, "proportionally: first");
  FRAME(b, 100, 0, 60, 60, "proportionally: second");
  FRAME(c, 160, 0, 40, 60, "proportionally: third");
}

static void down(void) {
  Box *x = [Box box:50 height:20], *y = [Box box:80 height:30], *z = [Box box:kNone height:10];
  UIStackView *v = stack(UILayoutConstraintAxisVertical, 4, @[ x, y, z ]);
  v.alignment = UIStackViewAlignmentLeading;
  [v setCustomSpacing:20 afterView:x];
  NEAR([v customSpacingAfterView:x], 20, 0, "custom spacing");
  UIView *r = root(200, 300);
  v.translatesAutoresizingMaskIntoConstraints = NO;
  [r addSubview:v];
  [v.leadingAnchor constraintEqualToAnchor:r.leadingAnchor constant:10].active = YES;
  [v.topAnchor constraintEqualToAnchor:r.topAnchor].active = YES;
  [z.widthAnchor constraintEqualToConstant:33].active = YES;
  [r layoutIfNeeded];
  FRAME(v, 10, 0, 80, 84, "sized by what is in it");
  FRAME(y, 0, 40, 80, 30, "after a custom space");
  FRAME(z, 0, 74, 33, 10, "after the ordinary one");
  v.layoutMargins = UIEdgeInsetsMake(1, 2, 3, 4);
  v.layoutMarginsRelativeArrangement = YES;
  [r layoutIfNeeded];
  FRAME(v, 10, 0, 86, 88, "with margins");
  FRAME(x, 2, 1, 50, 20, "inside the margins");

  [v removeArrangedSubview:y];
  CHECK(y.superview == v && v.arrangedSubviews.count == 2, "not arranged, still a subview", "no");
  [x removeFromSuperview];
  CHECK(v.arrangedSubviews.count == 1, "a removed subview is not arranged", "%lu",
        (unsigned long)v.arrangedSubviews.count);
  [v insertArrangedSubview:x atIndex:0];
  CHECK(v.arrangedSubviews[0] == x && x.superview == v, "inserted first", "no");

  Box *p = [Box box:10 height:10], *q = [Box box:10 height:10], *t = [Box box:10 height:30];
  UIStackView *inner = stack(UILayoutConstraintAxisVertical, 2, @[ p, q ]);
  UIStackView *outer = stack(UILayoutConstraintAxisHorizontal, 3, @[ inner, t ]);
  outer.alignment = UIStackViewAlignmentCenter;
  CGSize fit = [outer systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
  NEAR(fit.width, 23, 0.01, "nested width");
  NEAR(fit.height, 30, 0.01, "nested height");
  outer.frame = CGRectMake(0, 0, 23, 30);
  [outer layoutIfNeeded];
  FRAME(inner, 0, 4, 10, 22, "a stack in a stack");
  FRAME(q, 0, 12, 10, 10, "and inside it");
}

void stacks(void) {
  across();
  down();
}
