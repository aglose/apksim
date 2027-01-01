// The three rings of a day. It asks the summary's quantities for their values only by messages: HealthKit is a library of its own.
#import <HealthKitUI/HealthKitUI.h>

@interface HKQuantity ()
- (double)_apxBase;
@end

@implementation HKActivityRingView {
  CAShapeLayer *_tracks[3], *_rings[3];  // from the outside: move, exercise, stand
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self _apxSetUp];
  return self;
}
- (void)_apxSetUp {
  self.backgroundColor = UIColor.blackColor;  // UNDOCUMENTED: the shades of the rings
  UIColor *colors[] = {[UIColor colorWithRed:.98 green:.07 blue:.31 alpha:1], [UIColor colorWithRed:.65 green:1 blue:0 alpha:1],
                       [UIColor colorWithRed:0 green:1 blue:.96 alpha:1]};
  for (int i = 0; i < 3; i++) {
    for (int over = 0; over < 2; over++) {
      CAShapeLayer *ring = [CAShapeLayer layer];
      ring.fillColor = nil;
      ring.strokeColor = [colors[i] colorWithAlphaComponent:over ? 1 : .2].CGColor;
      ring.lineCap = kCALineCapRound;
      if (over) ring.strokeEnd = 0, ring.hidden = YES;
      [self.layer addSublayer:over ? (_rings[i] = ring) : (_tracks[i] = ring)];
    }
  }
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize s = self.bounds.size;
  CGFloat size = MIN(s.width, s.height), width = size * .115, radius = size / 2 - width / 2;
  for (int i = 0; i < 3; i++, radius -= width * 1.1) {
    CGPathRef path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(s.width / 2, s.height / 2) radius:MAX(radius, 0) startAngle:-M_PI_2
                                                  endAngle:M_PI * 1.5 clockwise:YES].CGPath;
    _tracks[i].path = _rings[i].path = path;
    _tracks[i].lineWidth = _rings[i].lineWidth = width;
  }
}
- (void)setActivitySummary:(HKActivitySummary *)summary { [self setActivitySummary:summary animated:NO]; }
- (void)setActivitySummary:(HKActivitySummary *)summary animated:(BOOL)animated {
  _activitySummary = summary;
  BOOL time = summary.activityMoveMode == HKActivityMoveModeAppleMoveTime;
  HKQuantity *done[] = {time ? summary.appleMoveTime : summary.activeEnergyBurned, summary.appleExerciseTime, summary.appleStandHours};
  HKQuantity *goal[] = {time ? summary.appleMoveTimeGoal : summary.activeEnergyBurnedGoal, summary.appleExerciseTimeGoal, summary.appleStandHoursGoal};
  [CATransaction begin];
  if (animated) [CATransaction setAnimationDuration:1];
  else [CATransaction setDisableActions:YES];
  for (int i = 0; i < 3; i++) {
    double of = [goal[i] _apxBase], part = of > 0 ? [done[i] _apxBase] / of : 0;  // a ring that is more than full stays full
    _rings[i].hidden = !(part > 0);
    _rings[i].strokeEnd = MIN(MAX(part, 0), 1);
  }
  [CATransaction commit];
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, UIViewNoIntrinsicMetric); }
@end
