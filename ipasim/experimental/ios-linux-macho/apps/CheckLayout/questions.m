// What the layout answers about itself: what is ambiguous, and which constraints decide a place.
#import "check.h"

#define kNone UIViewNoIntrinsicMetric
enum { H = UILayoutConstraintAxisHorizontal, V = UILayoutConstraintAxisVertical };

static NSLayoutConstraint *on(NSLayoutConstraint *k, NSString *name) {
  k.identifier = name;
  k.active = YES;
  return k;
}
static NSString *names(NSArray<NSLayoutConstraint *> *all) {
  return [[[all valueForKey:@"identifier"] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "];
}

void questions(void) {
  UIView *r = root(300, 200);
  Box *a = in(r, kNone, kNone);
  on([a.leadingAnchor constraintEqualToAnchor:r.leadingAnchor constant:20], @"left");
  on([a.topAnchor constraintEqualToAnchor:r.topAnchor constant:10], @"top");
  on([a.heightAnchor constraintEqualToConstant:30], @"height");
  CHECK(a.hasAmbiguousLayout, "a view without a width", "is not ambiguous");
  CHECK(!a.topAnchor.hasAmbiguousLayout && !a.leadingAnchor.hasAmbiguousLayout && a.widthAnchor.hasAmbiguousLayout &&
            a.trailingAnchor.hasAmbiguousLayout,
        "its anchors", "differ");
  SAME(names([a constraintsAffectingLayoutForAxis:H]), @"left", "what holds it sideways");
  SAME(names([a constraintsAffectingLayoutForAxis:V]), @"height top", "and in height");
  NSLayoutConstraint *weak = [a.widthAnchor constraintEqualToConstant:90];
  weak.priority = 50;
  on(weak, @"width");
  CHECK(!a.hasAmbiguousLayout, "a weak width is enough", "ambiguous");
  SAME(names([a constraintsAffectingLayoutForAxis:H]), @"left width", "and is listed");
  SAME(names(a.trailingAnchor.constraintsAffectingLayout), @"left width", "for the far edge");
  SAME(names(a.leadingAnchor.constraintsAffectingLayout), @"left", "but not for the near one");
  on([a.widthAnchor constraintLessThanOrEqualToConstant:200], @"most");
  SAME(names([a constraintsAffectingLayoutForAxis:H]), @"left width", "a limit that is not reached decides nothing");
  [r layoutIfNeeded];
  FRAME(a, 20, 10, 90, 30, "asking changes nothing");

  // Two that share a width, and nothing says how.
  UIView *q = root(300, 100);
  Box *b = in(q, kNone, 20), *c = in(q, kNone, 20);
  on([b.topAnchor constraintEqualToAnchor:q.topAnchor], @"b top");
  on([c.topAnchor constraintEqualToAnchor:q.topAnchor], @"c top");
  on([b.leadingAnchor constraintEqualToAnchor:q.leadingAnchor], @"b left");
  on([c.leadingAnchor constraintEqualToAnchor:b.trailingAnchor], @"between");
  on([c.trailingAnchor constraintEqualToAnchor:q.trailingAnchor], @"c right");
  CHECK(b.hasAmbiguousLayout && c.hasAmbiguousLayout, "two in a row", "are not ambiguous");
  on([b.widthAnchor constraintEqualToAnchor:c.widthAnchor], @"same");
  CHECK(!b.hasAmbiguousLayout && !c.hasAmbiguousLayout, "of the same width", "are ambiguous");
  SAME(names([b constraintsAffectingLayoutForAxis:H]), @"b left between c right same", "all four decide");

  UIView *p = root(300, 100);
  UIView *plain = [[UIView alloc] initWithFrame:CGRectMake(5, 5, 50, 50)];
  [p addSubview:plain];
  CHECK(!plain.hasAmbiguousLayout && ![plain constraintsAffectingLayoutForAxis:H].count, "a view with a frame", "no");
  Box *sized = in(p, 40, 40);
  on([sized.leadingAnchor constraintEqualToAnchor:p.leadingAnchor], @"left");
  CHECK(sized.hasAmbiguousLayout, "a view without a vertical place", "is not ambiguous");
  on([sized.topAnchor constraintEqualToAnchor:p.topAnchor], @"top");
  CHECK(!sized.hasAmbiguousLayout, "a content size counts", "ambiguous");
  UILayoutGuide *g = [[UILayoutGuide alloc] init];
  [p addLayoutGuide:g];
  on([g.topAnchor constraintEqualToAnchor:p.topAnchor], @"g top");
  on([g.leadingAnchor constraintEqualToAnchor:p.leadingAnchor], @"g left");
  on([g.widthAnchor constraintEqualToConstant:9], @"g width");
  CHECK(g.hasAmbiguousLayout, "a guide without a height", "is not ambiguous");
  on([g.heightAnchor constraintEqualToConstant:9], @"g height");
  CHECK(!g.hasAmbiguousLayout, "a guide", "is ambiguous");
  SAME(names([g constraintsAffectingLayoutForAxis:V]), @"g height g top", "what decides about a guide");

  // The keyboard is docked: near the bottom, away from the other edges.
  NSLayoutConstraint *near = [sized.widthAnchor constraintEqualToConstant:41],
                     *away = [sized.widthAnchor constraintEqualToConstant:42],
                     *sides = [sized.heightAnchor constraintEqualToConstant:43];
  UIKeyboardLayoutGuide *k = p.keyboardLayoutGuide;
  [k setConstraints:@[ near ] activeWhenNearEdge:NSDirectionalRectEdgeBottom];
  [k setConstraints:@[ away ] activeWhenAwayFromEdge:NSDirectionalRectEdgeBottom];
  [k setConstraints:@[ sides ] activeWhenAwayFromEdge:NSDirectionalRectEdgeLeading | NSDirectionalRectEdgeTrailing];
  CHECK(near.active && !away.active && sides.active, "constraints by the keyboard's place", "%d %d %d", near.active,
        away.active, sides.active);
  [k removeAllTrackedConstraints];
  CHECK(!near.active && !sides.active, "tracked no more", "%d %d", near.active, sides.active);

  UIView *t = root(300, 200);
  UILabel *one = [[UILabel alloc] init], *two = [[UILabel alloc] init];
  one.text = two.text = @"Text";
  one.font = [UIFont systemFontOfSize:30];
  for (UILabel *l in @[ one, two ]) l.translatesAutoresizingMaskIntoConstraints = NO, [t addSubview:l];
  [NSLayoutConstraint
      activateConstraints:[NSLayoutConstraint
                              constraintsWithVisualFormat:@"V:|[one]-50-[two]"
                                                  options:NSLayoutFormatAlignAllLeading |
                                                          NSLayoutFormatSpacingBaselineToBaseline
                                                  metrics:nil views:NSDictionaryOfVariableBindings(one, two)]];
  [t layoutIfNeeded];
  double from = CGRectGetMaxY(one.frame) + one.font.descender, to = two.frame.origin.y + two.font.ascender;
  NEAR(to - from, 50, 1, "from baseline to baseline");
}
