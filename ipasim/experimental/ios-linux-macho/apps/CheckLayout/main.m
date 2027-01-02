// Auto Layout and stack views, by frames worked out by hand.
#import "check.h"
#include <stdlib.h>
int failures, checks;

@implementation Box
+ (instancetype)box:(double)w height:(double)h {
  Box *b = [[self alloc] initWithFrame:CGRectZero];
  b.content = CGSizeMake(w, h);
  return b;
}
- (CGSize)intrinsicContentSize { return _content; }
- (void)setContent:(CGSize)size {
  _content = size;
  [self invalidateIntrinsicContentSize];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  _layouts++;
}
- (void)updateConstraints {
  [super updateConstraints];
  _updates++;
}
@end
UIView *root(double w, double h) { return [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, h)]; }
Box *in(UIView *parent, double w, double h) {
  Box *b = [Box box:w height:h];
  b.translatesAutoresizingMaskIntoConstraints = NO;
  [parent addSubview:b];
  return b;
}
NSString *raised(void (^block)(void)) {
  @try {
    block();
  } @catch (NSException *e) {
    return e.name;
  }
  return nil;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    solver();
    guides();
    scrolled();
    restless();
    visual();
    stacks();
    questions();
  }
  printf("%s CheckLayout: %d checks, %d failed\n", failures ? "FAIL" : "PASS", checks, failures);
  exit(failures ? 1 : 0);
}
