#import "Controls_Private.h"

@implementation UIProgressView {
  UIImageView *_track, *_fill;
}
- (void)_apxSetUp {
  _track = [[UIImageView alloc] initWithFrame:CGRectZero];
  _fill = [[UIImageView alloc] initWithFrame:CGRectZero];
  [self addSubview:_track];
  [self addSubview:_fill];
}
- (instancetype)initWithProgressViewStyle:(UIProgressViewStyle)style {
  if ((self = [self initWithFrame:CGRectMake(0, 0, 150, style == UIProgressViewStyleBar ? 2.5 : 4)]))
    _progressViewStyle = style;
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    self.progress = [c decodeFloatForKey:@"UIProgress"];
    _progressViewStyle = [c decodeIntegerForKey:@"UIProgressViewStyle"];
    self.progressTintColor = [c decodeObjectForKey:@"UIProgressProgressTintColor"];
    self.trackTintColor = [c decodeObjectForKey:@"UIProgressTrackTintColor"];
  }
  return self;
}
- (void)dealloc { self.observedProgress = nil; }
- (CGSize)intrinsicContentSize {
  return CGSizeMake(UIViewNoIntrinsicMetric, _progressViewStyle == UIProgressViewStyleBar ? 2.5 : 4);
}
- (UILayoutPriority)_apxDefaultHugging:(UILayoutConstraintAxis)axis {
  return axis == UILayoutConstraintAxisVertical ? UILayoutPriorityDefaultHigh : UILayoutPriorityDefaultLow;
}
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeMake(size.width, self.intrinsicContentSize.height); }
- (void)setProgress:(float)progress { [self setProgress:progress animated:NO]; }
- (void)setProgress:(float)progress animated:(BOOL)animated {
  _progress = MIN(1, MAX(0, progress));
  [self setNeedsLayout];
  if (animated && self.window) [UIView animateWithDuration:0.25 animations:^{ [self layoutIfNeeded]; }];
}
#define LOOK(type, setter, ivar) \
  -(void)setter : (type)value {  \
    ivar = value;                \
    [self setNeedsLayout];       \
  }
LOOK(UIColor *, setProgressTintColor, _progressTintColor)
LOOK(UIColor *, setTrackTintColor, _trackTintColor)
LOOK(UIImage *, setProgressImage, _progressImage)
LOOK(UIImage *, setTrackImage, _trackImage)
LOOK(UIProgressViewStyle, setProgressViewStyle, _progressViewStyle)
- (void)tintColorDidChange {
  [super tintColorDidChange];
  [self setNeedsLayout];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  double w = b.size.width * _progress, r = _progressViewStyle == UIProgressViewStyleBar ? 0 : MIN(2, b.size.height / 2);
  _track.frame = b;
  _fill.frame = CGRectMake(apx_right_to_left(self) ? b.size.width - w : 0, 0, w, b.size.height);
  _track.layer.cornerRadius = _fill.layer.cornerRadius = r;
  _track.image = _trackImage, _fill.image = _progressImage;
  _track.backgroundColor = _trackImage ? nil : (_trackTintColor ?: UIColor.systemFillColor);
  _fill.backgroundColor = _progressImage ? nil : (_progressTintColor ?: self.tintColor);
}
- (void)setObservedProgress:(NSProgress *)progress {
  if (progress == _observedProgress) return;
  [_observedProgress removeObserver:self forKeyPath:@"fractionCompleted"];
  _observedProgress = progress;
  [progress addObserver:self forKeyPath:@"fractionCompleted" options:NSKeyValueObservingOptionInitial context:NULL];
}
- (void)observeValueForKeyPath:(NSString *)path
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
  float value = (float)((NSProgress *)object).fractionCompleted;
  if (apx_is_main_thread()) self.progress = value;
  else dispatch_async(dispatch_get_main_queue(), ^{ self.progress = value; });
}
- (BOOL)isAccessibilityElement { return YES; }
- (UIAccessibilityTraits)accessibilityTraits {
  return [super accessibilityTraits] | UIAccessibilityTraitUpdatesFrequently;
}
- (NSString *)accessibilityValue { return apx_percent(_progress); }
@end
