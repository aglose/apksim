#import "Controls_Private.h"

static const double kLongDot = 26;  // UNDOCUMENTED: how long the indicator is that fills

@interface UIPageControlProgress () {
 @public
  __weak UIPageControl *_of;
}
- (void)_apxShow:(BOOL)shows;
- (void)_apxPageChanged;
- (void)_apxLeft;
@end
@interface UIPageControl ()
- (void)_apxAdvance:(NSInteger)page;
@end
@implementation UIPageControlProgress
- (void)setCurrentProgress:(float)progress {
  progress = isnan(progress) ? 0 : MAX(0, MIN(1, progress));
  if (progress == _currentProgress) return;
  _currentProgress = progress;
  [_of setNeedsLayout];
}
- (void)_apxShow:(BOOL)shows {
  if (shows == _progressVisible) return;
  _progressVisible = shows;
  [_of setNeedsLayout];
  if ([_delegate respondsToSelector:@selector(pageControlProgressVisibilityDidChange:)]) [_delegate pageControlProgressVisibilityDidChange:self];
}
- (void)_apxPageChanged {
  self.currentProgress = [_delegate respondsToSelector:@selector(pageControlProgress:initialProgressForPage:)]
                             ? [_delegate pageControlProgress:self initialProgressForPage:_of.currentPage] : 0;
}
- (void)_apxLeft {}
@end
@interface UIPageControlTimerProgress ()
- (void)_apxTick:(CADisplayLink *)link;
@end
// A display link holds its target: this one lets the progress go, and ends the link after it.
@interface ApxPageTicker : NSObject {
 @public
  __weak UIPageControlTimerProgress *_progress;
}
@end
@implementation ApxPageTicker
- (void)_apxTick:(CADisplayLink *)link {
  UIPageControlTimerProgress *p = _progress;
  if (p) [p _apxTick:link];
  else [link invalidate];
}
@end
@implementation UIPageControlTimerProgress {
  CADisplayLink *_link;
  double _last;
  NSMutableDictionary<NSNumber *, NSNumber *> *_durations;
}
@dynamic delegate;
- (instancetype)initWithPreferredDuration:(NSTimeInterval)duration {
  if ((self = [super init])) self.preferredDuration = duration;
  return self;
}
- (void)setPreferredDuration:(NSTimeInterval)duration {
  if (!(duration > 0)) [NSException raise:NSInvalidArgumentException format:@"The preferred duration must be greater than 0."];
  _preferredDuration = duration;
}
- (void)setDuration:(NSTimeInterval)duration forPage:(NSInteger)page {
  if (!_durations) _durations = [NSMutableDictionary dictionary];
  _durations[@(page)] = duration > 0 ? @(duration) : nil;
}
- (NSTimeInterval)durationForPage:(NSInteger)page { return _durations[@(page)] ? _durations[@(page)].doubleValue : _preferredDuration; }
- (BOOL)isRunning { return _link != nil; }
- (void)resumeTimer {
  if (_link) return;
  _last = 0;
  ApxPageTicker *ticker = [ApxPageTicker new];
  ticker->_progress = self;
  _link = [CADisplayLink displayLinkWithTarget:ticker selector:@selector(_apxTick:)];
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)pauseTimer { [_link invalidate], _link = nil; }
- (void)dealloc { [_link invalidate]; }
- (void)_apxLeft { [self pauseTimer]; }
// While the user holds the control, and while it is in no window, time stands still.
- (void)_apxTick:(CADisplayLink *)link {
  double now = link.timestamp, passed = _last > 0 ? MIN(now - _last, 1) : 0;
  _last = now;
  UIPageControl *c = _of;
  if (!c.window || !self.progressVisible || c.numberOfPages < 1) return;
  id<UIPageControlTimerProgressDelegate> d = self.delegate;
  self.currentProgress += passed / [self durationForPage:c.currentPage];
  if ([d respondsToSelector:@selector(pageControlTimerProgressDidChange:)]) [d pageControlTimerProgressDidChange:self];
  if (self.currentProgress < 1) return;
  NSInteger next = c.currentPage + 1;
  if (next >= c.numberOfPages) {
    if (!_resetsToInitialPageAfterEnd) return [self pauseTimer];
    next = 0;
  }
  if ([d respondsToSelector:@selector(pageControlTimerProgress:shouldAdvanceToPage:)] && ![d pageControlTimerProgress:self shouldAdvanceToPage:next])
    return [self pauseTimer];
  [c _apxAdvance:next];
}
@end

@implementation UIPageControl {
  UIView *_bar;  // the filled part of the current indicator
  NSMutableDictionary<NSNumber *, UIImage *> *_currentImages;
  NSMutableArray<UIImageView *> *_dots;
  NSMutableDictionary<NSNumber *, UIImage *> *_images;
  UIImage *_pageImage, *_currentPageImage;  // only key-value coding sets these two: it was the way before iOS 14
}
- (BOOL)_apxActsOnTap { return YES; }
- (void)dealloc {
  if (_progress && !_progress->_of) [_progress _apxLeft];  // the app may keep it, but no other control has it
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _dots = [NSMutableArray array];
    _allowsContinuousInteraction = YES;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _dots = [NSMutableArray array];
    _allowsContinuousInteraction = YES;
    self.numberOfPages = [c decodeIntegerForKey:@"UINumberOfPages"];
    self.currentPage = [c decodeIntegerForKey:@"UICurrentPage"];
    _hidesForSinglePage = [c decodeBoolForKey:@"UIHidesForSinglePage"];
  }
  return self;
}
- (void)setNumberOfPages:(NSInteger)count {
  _numberOfPages = MAX(0, count);
  if (_currentPage >= _numberOfPages) _currentPage = MAX(0, _numberOfPages - 1);
  while ((NSInteger)_dots.count > _numberOfPages) {
    [_dots.lastObject removeFromSuperview];
    [_dots removeLastObject];
  }
  while ((NSInteger)_dots.count < _numberOfPages) {
    UIImageView *d = [[UIImageView alloc] initWithFrame:CGRectZero];
    d.contentMode = UIViewContentModeCenter;
    [self addSubview:d];
    [_dots addObject:d];
  }
  apx_invalidate_content(self);
  [self setNeedsLayout];
}
- (void)setCurrentPage:(NSInteger)page {
  NSInteger was = _currentPage;
  _currentPage = MAX(0, MIN(page, _numberOfPages - 1));
  if (_currentPage != was) [_progress _apxPageChanged];
  [self setNeedsLayout];
}
- (void)_apxAdvance:(NSInteger)page {
  if (page == _currentPage) [_progress _apxPageChanged];  // the only page starts again
  self.currentPage = page;
  apx_send_value_changed(self);
}
- (void)setProgress:(UIPageControlProgress *)progress {
  if (progress == _progress) return;
  [_progress _apxShow:NO];
  [_progress _apxLeft];
  if (_progress) _progress->_of = nil;
  _progress = progress;
  if (progress) progress->_of = self;
  [progress _apxShow:!self.tracking];
  apx_invalidate_content(self);
  [self setNeedsLayout];
}
- (void)setDirection:(UIPageControlDirection)direction {
  _direction = direction;
  apx_invalidate_content(self);
  [self setNeedsLayout];
}
- (BOOL)_apxVertical { return _direction == UIPageControlDirectionTopToBottom || _direction == UIPageControlDirectionBottomToTop; }
- (BOOL)_apxBackwards {
  if (_direction == UIPageControlDirectionNatural) return apx_right_to_left(self);
  return _direction == UIPageControlDirectionRightToLeft || _direction == UIPageControlDirectionBottomToTop;
}
- (void)setPreferredCurrentPageIndicatorImage:(UIImage *)image {
  _preferredCurrentPageIndicatorImage = image;
  [self setNeedsLayout];
}
- (UIImage *)currentPageIndicatorImageForPage:(NSInteger)page { return _currentImages[@(page)]; }
- (void)setCurrentPageIndicatorImage:(UIImage *)image forPage:(NSInteger)page {
  if (!_currentImages) _currentImages = [NSMutableDictionary dictionary];
  _currentImages[@(page)] = image;
  [self setNeedsLayout];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  [_progress _apxShow:NO];
  return [super beginTrackingWithTouch:touch withEvent:event];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
  [super cancelTrackingWithEvent:event];
  [_progress _apxShow:YES];
}
#define LOOK(type, setter, ivar) \
  -(void)setter : (type)value {  \
    ivar = value;                \
    [self setNeedsLayout];       \
  }
LOOK(UIColor *, setPageIndicatorTintColor, _pageIndicatorTintColor)
LOOK(UIColor *, setCurrentPageIndicatorTintColor, _currentPageIndicatorTintColor)
LOOK(UIImage *, setPreferredIndicatorImage, _preferredIndicatorImage)
LOOK(BOOL, setHidesForSinglePage, _hidesForSinglePage)
- (void)updateCurrentPageDisplay { [self setNeedsLayout]; }
- (CGSize)sizeForNumberOfPages:(NSInteger)count {
  if (count <= 0) return CGSizeZero;
  double length = count * 8 + (count - 1) * 9 + 32 + (_progress ? kLongDot - 8 : 0);
  return [self _apxVertical] ? CGSizeMake(26, length) : CGSizeMake(length, 26);
}
- (CGSize)intrinsicContentSize {
  return _numberOfPages < 1 || (_hidesForSinglePage && _numberOfPages < 2) ? CGSizeZero
                                                                           : [self sizeForNumberOfPages:_numberOfPages];
}
- (CGSize)sizeThatFits:(CGSize)size { return self.intrinsicContentSize; }
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  BOOL down = [self _apxVertical], back = [self _apxBackwards], hide = _hidesForSinglePage && _numberOfPages < 2;
  BOOL fills = _progress.progressVisible;
  double length = down ? b.size.height : b.size.width, y = (down ? b.size.width : b.size.height) / 2, pitch = 17, more = fills ? kLongDot - 8 : 0;
  double x = (length - (_numberOfPages * pitch - 9 + more)) / 2;
  for (NSInteger i = 0; i < _numberOfPages; i++) {
    UIImageView *d = _dots[(NSUInteger)i];
    BOOL on = i == _currentPage;
    double size = 8 + (on ? more : 0), at = x + i * pitch + (i > _currentPage ? more : 0);
    if (back) at = length - at - size;
    UIColor *color = on ? (_currentPageIndicatorTintColor ?: UIColor.whiteColor)
                        : (_pageIndicatorTintColor ?: [UIColor colorWithWhite:1 alpha:0.3]);
    if (!_currentPageIndicatorTintColor && !_pageIndicatorTintColor &&
        _backgroundStyle == UIPageControlBackgroundStyleProminent)
      color = on ? UIColor.labelColor : UIColor.tertiaryLabelColor;
    d.hidden = hide;
    d.frame = down ? CGRectMake(y - 4, at, 8, size) : CGRectMake(at, y - 4, size, 8);
    UIImage *own = on ? _currentPageImage ?: _currentImages[@(i)] ?: _preferredCurrentPageIndicatorImage : _pageImage;
    d.image = own ?: _images[@(i)] ?: _preferredIndicatorImage;
    d.tintColor = color;
    d.backgroundColor = d.image ? nil : color;
    d.layer.cornerRadius = d.image ? 0 : 4;
    if (!on || !fills) continue;
    // The bar has the colour of the other indicators, and what of it is over that of the current one.
    if (!_bar) [self addSubview:_bar = [[UIView alloc] initWithFrame:CGRectZero]], _bar.userInteractionEnabled = NO;
    d.backgroundColor = _dots.count > 1 && _dots[i ? 0 : 1].backgroundColor ? _dots[i ? 0 : 1].backgroundColor : [color colorWithAlphaComponent:0.3];
    double done = 8 + _progress.currentProgress * more, start = back ? at + size - done : at;
    _bar.frame = down ? CGRectMake(y - 4, start, 8, done) : CGRectMake(start, y - 4, done, 8);
    _bar.backgroundColor = color;
    _bar.layer.cornerRadius = 4;
    [self bringSubviewToFront:_bar];
  }
  _bar.hidden = !fills || hide || !_numberOfPages;
}
// A tap right of the current dot goes on, left of it back.
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  [_progress _apxShow:YES];
  if (!touch || !CGRectContainsPoint(CGRectInset(self.bounds, -10, -10), [touch locationInView:self]) || !_dots.count)
    return;
  CGPoint p = [touch locationInView:self], c = _dots[(NSUInteger)_currentPage].center;
  if (_dots.count == 1) return;
  BOOL on = ([self _apxVertical] ? p.y > c.y : p.x > c.x) != [self _apxBackwards];
  NSInteger to = MAX(0, MIN(_numberOfPages - 1, _currentPage + (on ? 1 : -1)));
  if (to == _currentPage) return;
  _currentPage = to;
  [_progress _apxPageChanged];
  _interactionState = UIPageControlInteractionStateDiscrete;
  if (!_defersCurrentPageDisplay) [self setNeedsLayout];
  apx_send_value_changed(self);
  _interactionState = UIPageControlInteractionStateNone;
}
- (BOOL)isAccessibilityElement { return YES; }
- (UIAccessibilityTraits)accessibilityTraits { return [super accessibilityTraits] | UIAccessibilityTraitAdjustable; }
- (NSString *)accessibilityValue {
  return [NSString stringWithFormat:@"page %ld of %ld", (long)_currentPage + 1, (long)_numberOfPages];
}
- (void)accessibilityIncrement {
  self.currentPage++;
  apx_send_value_changed(self);
}
- (void)accessibilityDecrement {
  self.currentPage--;
  apx_send_value_changed(self);
}
- (void)setIndicatorImage:(UIImage *)image forPage:(NSInteger)page {
  if (!_images) _images = [NSMutableDictionary dictionary];
  if (image) _images[@(page)] = image;
  else [_images removeObjectForKey:@(page)];
  [self setNeedsLayout];
}
- (UIImage *)indicatorImageForPage:(NSInteger)page { return _images[@(page)]; }
@end
