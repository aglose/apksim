// The same move as UIImageView's setSymbolImage in overlays/UIKit/SymbolEffects.swift.
#import "Bars_Private.h"

@implementation UISymbolContentTransition {
  double _start, _speed;
}
- (instancetype)initWith_apxStart:(double)start speed:(double)speed effect:(id)effect {
  if ((self = [super init])) _start = start, _speed = speed, __apxEffect = effect;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)_apxPlayOn:(UIView *)view {
  if (!view.window || !UIView.areAnimationsEnabled) return;
  CABasicAnimation *grow = [CABasicAnimation animationWithKeyPath:@"transform.scale"], *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
  grow.fromValue = @(_start), grow.toValue = @1;
  fade.fromValue = @0, fade.toValue = @1;
  CAAnimationGroup *both = [CAAnimationGroup animation];
  both.animations = @[ grow, fade ];
  both.duration = .35 / MAX(.01, _speed);
  [view.layer addAnimation:both forKey:@"symbolContent"];
}
@end
