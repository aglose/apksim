// Layouts that never come to rest.
#import "check.h"

@interface Restless : Box
@property(nonatomic) BOOL calm;
@end
@implementation Restless
- (void)layoutSubviews {
  [super layoutSubviews];
  if (!_calm) [self.superview setNeedsLayout], [self setNeedsLayout];
}
@end
// Asks again until it had its rounds.
@interface Rounds : Box
@property(nonatomic) int left;
@end
@implementation Rounds
- (void)layoutSubviews {
  [super layoutSubviews];
  if (_left > 0 && --_left > 0) [self setNeedsLayout];
}
@end
static void rounds(void) {
  UIView *top = root(100, 100);
  Rounds *r = [Rounds box:10 height:10];
  [top addSubview:r];
  for (int often = 1; often <= 10; often += 9) {  // that it never ended, before it needs an ordinary number
    for (int i = 0; i < often; i++) {
      r.left = 1000;
      [r setNeedsLayout];
      for (int k = 0; k < 20 && r.layer.needsLayout; k++) [r layoutIfNeeded];
      CHECK(!r.layer.needsLayout, "one that never ends keeps nobody busy", "after %d", i);
    }
    int runs = 0;
    do {
      r.left = 6;
      [r setNeedsLayout];
      for (int k = 0; k < 4 && r.layer.needsLayout; k++) [r layoutIfNeeded];
    } while (r.left && ++runs < 8);
    CHECK(!r.left && runs <= (often == 1 ? 0 : 7), "six rounds, after a layout that never ended", "%d times, %d left, %d runs", often, r.left, runs);
    r.left = 60;
    [r setNeedsLayout];
    [r layoutIfNeeded];
    CHECK(!r.left, "it has all its rounds back", "%d left", r.left);
  }
}

@interface Measurer : UIView
@end
@implementation Measurer {
  Box *_cell;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  if (!_cell) _cell = [Box box:10 height:10];
  for (int i = 0; i < 300; i++) {
    [_cell setNeedsLayout];
    [_cell layoutIfNeeded];
  }
  CHECK(_cell.layouts == 300, "a cell that measures is laid out each time", "%d", _cell.layouts);
}
@end

void restless(void) {
  UIView *top = root(100, 100), *v = top;
  for (int i = 0; i < 6; i++) {  // each view on the way would multiply what is below it
    Restless *r = [Restless box:10 height:10];
    r.frame = CGRectMake(0, 0, 50, 50);
    [v addSubview:r];
    v = r;
  }
  Restless *last = (Restless *)v;
  [top layoutIfNeeded];
  int first = last.layouts;
  CHECK(first > 20 && first <= 100, "a layout that asks for itself again ends", "%d", first);
  last.layouts = 0;
  [last setNeedsLayout];
  [top layoutIfNeeded];
  CHECK(last.layouts > 0 && last.layouts <= 10, "and soon, the next time", "%d", last.layouts);
  for (Restless *r = last; [r isKindOfClass:[Restless class]]; r = (Restless *)r.superview) r.calm = YES;
  for (int i = 0; i < 2; i++) {
    last.layouts = 0;
    [last setNeedsLayout];
    [top layoutIfNeeded];
    CHECK(last.layouts == 1, "one that came to rest", "%d", last.layouts);
  }
  [[[Measurer alloc] initWithFrame:CGRectMake(0, 0, 10, 10)] layoutIfNeeded];
  rounds();
}
