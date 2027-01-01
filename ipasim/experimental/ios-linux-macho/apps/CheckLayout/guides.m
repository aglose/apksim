#import "check.h"

#define kNone UIViewNoIntrinsicMetric

static void pin(UIView *v, UILayoutGuide *g) {
  [NSLayoutConstraint activateConstraints:@[
    [v.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [v.topAnchor constraintEqualToAnchor:g.topAnchor],
    [v.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
    [v.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
  ]];
}

void guides(void) {
  UIView *r = root(320, 200);
  UILayoutGuide *g = [[UILayoutGuide alloc] init];
  [r addLayoutGuide:g];
  CHECK(g.owningView == r && r.layoutGuides.count == 1, "a guide has its view", "no");
  Box *a = in(r, 40, 20);
  [NSLayoutConstraint activateConstraints:@[
    [g.leadingAnchor constraintEqualToAnchor:r.leadingAnchor constant:50],
    [g.trailingAnchor constraintEqualToAnchor:r.trailingAnchor],
    [g.topAnchor constraintEqualToAnchor:r.topAnchor constant:10], [g.heightAnchor constraintEqualToConstant:100],
    [a.centerXAnchor constraintEqualToAnchor:g.centerXAnchor],
    [a.centerYAnchor constraintEqualToAnchor:g.centerYAnchor],
  ]];
  [r layoutIfNeeded];
  FRAME(a, 165, 50, 40, 20, "centred in a guide");
  CGRect f = g.layoutFrame;
  CHECK(CGRectEqualToRect(f, CGRectMake(50, 10, 270, 100)), "layoutFrame", "{%g, %g, %g, %g}", f.origin.x,
        f.origin.y, f.size.width, f.size.height);

  UIView *m = root(320, 200);
  m.layoutMargins = UIEdgeInsetsMake(1, 2, 3, 4);
  Box *b = in(m, kNone, kNone);
  pin(b, m.layoutMarginsGuide);
  [m layoutIfNeeded];
  FRAME(b, 2, 1, 314, 196, "layout margins");
  m.layoutMargins = UIEdgeInsetsMake(10, 10, 10, 10);
  [m layoutIfNeeded];
  FRAME(b, 10, 10, 300, 180, "changed margins");

  // Right to left: leading is the right edge.
  UIView *rtl = root(200, 100);
  rtl.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
  Box *d = in(rtl, 30, 10);
  d.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;  // it is not inherited
  [d.leadingAnchor constraintEqualToAnchor:rtl.leadingAnchor constant:15].active = YES;
  [d.topAnchor constraintEqualToAnchor:rtl.topAnchor].active = YES;
  [rtl layoutIfNeeded];
  FRAME(d, 155, 0, 30, 10, "leading from the right");

  // The size of a scroll view's content comes from what is pinned to its content guide.
  UIScrollView *s = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 200, 100)];
  Box *tall = in(s, kNone, 700);
  pin(tall, s.contentLayoutGuide);
  [tall.widthAnchor constraintEqualToAnchor:s.frameLayoutGuide.widthAnchor].active = YES;
  [s layoutIfNeeded];
  CHECK(CGSizeEqualToSize(s.contentSize, CGSizeMake(200, 700)), "contentSize", "%g x %g", s.contentSize.width,
        s.contentSize.height);
  FRAME(tall, 0, 0, 200, 700, "as wide as the scroll view");
  UIScrollView *e = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 200, 100)];
  Box *wide = in(e, 500, 30);
  for (NSString *format in @[ @"H:|-5-[wide]-6-|", @"V:|-7-[wide]-8-|" ])
    [e addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:format options:0 metrics:nil
                                                                views:NSDictionaryOfVariableBindings(wide)]];
  [e layoutIfNeeded];
  CHECK(CGSizeEqualToSize(e.contentSize, CGSizeMake(511, 45)), "edges of a scroll view are its content's", "%g x %g",
        e.contentSize.width, e.contentSize.height);
  e.contentOffset = CGPointMake(100, 0);
  [e layoutIfNeeded];
  FRAME(wide, 5, 7, 500, 30, "scrolling does not move it");
}
