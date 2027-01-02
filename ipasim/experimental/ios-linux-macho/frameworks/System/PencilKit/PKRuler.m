// The ruler: a band over the canvas that one finger moves and two turn. It stands on the screen, whatever the canvas scrolls. The look is ours.
#import "PencilKit_Private.h"

enum { HALF = 40, REACH = 20 };

@implementation _ApxRuler {
  UILabel *_degrees;
  double _angle;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.opaque = NO;
    self.alpha = 0.85;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"Ruler";
    _degrees = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 70, 24)];
    _degrees.textAlignment = NSTextAlignmentCenter;
    _degrees.font = [UIFont systemFontOfSize:17];
    [self addSubview:_degrees];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPan:)];
    pan.maximumNumberOfTouches = 2;
    UIRotationGestureRecognizer *turn = [[UIRotationGestureRecognizer alloc] initWithTarget:self action:@selector(_apxTurn:)];
    for (UIGestureRecognizer *r in @[ pan, turn ]) {
      r.allowedTouchTypes = @[ @(UITouchTypeDirect) ];  // the pencil draws along it
      r.delegate = (id<UIGestureRecognizerDelegate>)self;
      [self addGestureRecognizer:r];
    }
    [self _apxTell];
  }
  return self;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)r shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other { return other.view == self; }
- (void)_apxTell {
  int d = (int)lround(_angle * 180 / M_PI) % 180;  // a ruler has no ends
  _degrees.text = self.accessibilityValue = [NSString stringWithFormat:@"%d°", (d + 180) % 180];
}
- (void)_apxFit:(CGSize)room {
  double length = fmin(4000, 2 * hypot(room.width, room.height));
  if (length == self.bounds.size.width) return;
  if (!self.bounds.size.width) _middle = CGPointMake(room.width / 2, room.height / 2);
  self.bounds = CGRectMake(0, 0, length, 2 * HALF);
  _degrees.center = CGPointMake(length / 2, HALF);
  [self setNeedsDisplay];
}
- (void)_apxPan:(UIPanGestureRecognizer *)r {
  CGPoint d = [r translationInView:self.superview];
  [r setTranslation:CGPointZero inView:self.superview];
  CGSize room = self.superview.bounds.size;
  _middle = CGPointMake(fmin(room.width, fmax(0, _middle.x + d.x)), fmin(room.height, fmax(0, _middle.y + d.y)));
  [self.superview setNeedsLayout];
}
- (void)_apxTurn:(UIRotationGestureRecognizer *)r {
  _angle = remainder(_angle + r.rotation, 2 * M_PI);
  r.rotation = 0;
  self.transform = CGAffineTransformMakeRotation(_angle);
  _degrees.transform = CGAffineTransformMakeRotation(-_angle);
  [self _apxTell];
}
- (void)drawRect:(CGRect)rect {
  CGSize s = self.bounds.size;
  [UIColor.systemGray5Color setFill];
  UIRectFill(self.bounds);
  [UIColor.labelColor setFill];
  double middle = s.width / 2;
  for (double x = 0; x <= middle; x += 10) {
    double l = fmod(x, 100) == 0 ? 16 : fmod(x, 50) == 0 ? 12 : 7;
    for (int way = -1; way <= 1; way += 2) {
      UIRectFill(CGRectMake(middle + way * x - 0.25, 0, 0.5, l));
      UIRectFill(CGRectMake(middle + way * x - 0.25, s.height - l, 0.5, l));
    }
  }
}
// UNDOCUMENTED, so ours: ink that comes within 20 points of an edge lies on it, and never comes under the ruler. `side` is where the stroke
// began, 0 before it did.
- (CGPoint)_apxGuide:(CGPoint)p width:(double)width side:(int *)side {
  CGPoint at = self.center;
  double c = cos(_angle), s = sin(_angle), x = p.x - at.x, y = p.y - at.y, along = x * c + y * s, off = y * c - x * s;
  if (!*side) *side = off < 0 ? -1 : 1;
  if (*side * off - HALF > REACH + width / 2) return p;
  off = *side * (HALF + width / 2);
  return CGPointMake(at.x + along * c - off * s, at.y + along * s + off * c);
}
@end
