#import "check.h"

#define kNone UIViewNoIntrinsicMetric

static NSArray<NSLayoutConstraint *> *add(UIView *r, NSString *format, NSLayoutFormatOptions options,
                                          NSDictionary *metrics, NSDictionary *views) {
  NSArray *all = [NSLayoutConstraint constraintsWithVisualFormat:format options:options metrics:metrics views:views];
  [r addConstraints:all];
  return all;
}

void visual(void) {
  UIView *r = root(320, 200);
  Box *one = in(r, 60, 20), *two = in(r, 60, 30), *three = in(r, kNone, 20);
  NSDictionary *views = NSDictionaryOfVariableBindings(one, two, three);
  CHECK(views.count == 3 && views[@"two"] == two, "variable bindings", "differ");
  add(r, @"H:|-20-[one]-[two(==100)]-gap-[three]|", NSLayoutFormatAlignAllTop, @{@"gap" : @12}, views);
  add(r, @"V:|-(5)-[one(40)]", 0, nil, views);
  [r layoutIfNeeded];
  FRAME(one, 20, 5, 60, 40, "a height in V:");
  FRAME(two, 88, 5, 100, 30, "the standard space of 8, aligned tops");
  FRAME(three, 200, 5, 120, 20, "a metric, and the far edge");

  UIView *q = root(300, 100);
  Box *a = in(q, kNone, kNone), *b = in(q, kNone, kNone);
  views = NSDictionaryOfVariableBindings(a, b);
  add(q, @"H:|[a][b(==a)]|", NSLayoutFormatAlignAllTop | NSLayoutFormatAlignAllBottom, nil, views);
  add(q, @"V:|[a]|", 0, nil, views);
  [q layoutIfNeeded];
  FRAME(a, 0, 0, 150, 100, "equal widths, first");
  FRAME(b, 150, 0, 150, 100, "equal widths, second");

  UIView *p = root(300, 100);
  Box *s = in(p, kNone, 10);
  views = NSDictionaryOfVariableBindings(s);
  NSArray *k = add(p, @"H:|-(>=10)-[s(>=50,<=250@900,200@700)]-10-|", 0, nil, views);
  CHECK(k.count == 5, "one constraint for each predicate", "%lu", (unsigned long)k.count);
  add(p, @"V:|[s]", 0, nil, views);
  [p layoutIfNeeded];
  FRAME(s, 90, 0, 200, 10, "inequalities and priorities");

  SAME(raised(^{ add(p, @"H:|-[nope]", 0, nil, views); }), NSInvalidArgumentException, "an unknown view");
  SAME(raised(^{ add(p, @"H:|-[s", 0, nil, views); }), NSInvalidArgumentException, "a syntax error");
}
