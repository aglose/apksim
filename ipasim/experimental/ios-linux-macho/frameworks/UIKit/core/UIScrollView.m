// Scrolling: contentOffset is the origin of the bounds. A finger moves it directly; what follows is computed from the
// time since the finger went up (friction, then a critically damped spring at the edges) by a display link.
#import "UIKitCore_Private.h"
#import "ApxLoop.h"
#include <math.h>

const UIScrollViewDecelerationRate UIScrollViewDecelerationRateNormal = 0.998, UIScrollViewDecelerationRateFast = 0.99;

#define BAND 0.55       // how far content follows a finger past its edge
#define SPRING 10.9     // of the return from there, radians per second
#define PAGE_SPRING 13.0
#define PAN_ANIMATION 0.3
#define STOP_SPEED 10.0 // points per second at which friction ends, matching UIKit's targetContentOffset

@interface UIRefreshControl (ApxCore)
- (void)_apxScrollViewDidScroll:(UIScrollView *)scroll;
- (void)_apxScrollViewDidEndDragging:(UIScrollView *)scroll;
@end

@interface ApxScrollPan : UIPanGestureRecognizer
@end
@interface ApxScrollDriver : NSObject {  // the display link keeps this, not the scroll view
 @package
  __weak UIScrollView *_scroll;
}
@end
@interface UIScrollView () <UIGestureRecognizerDelegate>
- (void)_apxFrame;
- (void)_apxTouchDown;
- (void)_apxTouchesGone;
@end
@implementation ApxScrollDriver
- (void)frame:(CADisplayLink *)link {
  UIScrollView *s = _scroll;
  if (s) [s _apxFrame];
  else [link invalidate];
}
@end
@implementation ApxScrollPan
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [(UIScrollView *)self.view _apxTouchDown];
  [super touchesBegan:touches withEvent:event];
}
- (void)reset {
  [super reset];
  [(UIScrollView *)self.view _apxTouchesGone];
}
@end

// One axis on its way to rest.
typedef struct {
  double from, velocity;  // where it began and how fast, points and points per second
  double low, high;       // the resting range
  double target;          // where friction or a page ends
  int mode;               // 0 rests, 1 friction, 2 spring to the target
  double hit;             // friction: when it reaches the edge, and with which speed
  double hitSpeed, edge, rate;
} Axis;

static double springAt(double d, double v, double w, double t, double *speed) {
  double b = v + w * d, e = exp(-w * t);
  if (speed) *speed = (b - w * (d + b * t)) * e;
  return (d + b * t) * e;
}
static void axisStart(Axis *a, double x, double v, double low, double high, double rate, BOOL bounces, double scale) {
  *a = (Axis){
      .from = x, .velocity = v, .low = low, .high = high, .target = x, .rate = -1000 * log(rate), .hit = HUGE_VAL};
  if (x < low || x > high) {
    a->mode = 2;
    a->target = x < low ? low : high;
    if (!bounces) a->velocity = 0;
    return;
  }
  if (fabs(v) < STOP_SPEED) return;
  a->mode = 1;
  double stop = x + (v - copysign(STOP_SPEED, v)) / a->rate;
  double edge = v > 0 ? high : low;
  if (v > 0 ? stop > edge : stop < edge) {
    // x + v/k (1 - e^-kt) = edge
    a->hit = -log(fmax(1e-9, 1 - (edge - x) * a->rate / v)) / a->rate;
    a->hitSpeed = bounces ? v * exp(-a->rate * a->hit) : 0;
    a->edge = edge;
    a->target = edge;
  } else {
    double s = scale > 0 ? scale : 1;
    a->target = fmin(high, fmax(low, round(stop * s) / s));
  }
}
static double axisAt(Axis *a, double t, double spring, BOOL *done, double *speedNow) {
  double speed = 0;
  *speedNow = 0;
  if (a->mode == 0) return a->from;
  if (a->mode == 1 && t < a->hit) {
    speed = *speedNow = a->velocity * exp(-a->rate * t);
    if (fabs(speed) >= STOP_SPEED) {
      *done = NO;
      return a->from + (a->velocity - speed) / a->rate;
    }
    return a->target;
  }
  double d = a->mode == 1 ? springAt(0, a->hitSpeed, spring, t - a->hit, &speed)
                          : springAt(a->from - a->target, a->velocity, spring, t, &speed);
  *speedNow = speed;
  if (fabs(d) < 0.3 && fabs(speed) < STOP_SPEED) return a->target;
  *done = NO;
  return a->target + d;
}

@interface UIScrollEdgeEffect () {
 @public
  __weak UIScrollView *_of;
}
@end
@implementation UIScrollEdgeEffectStyle {
  NSString *_name;
}
static UIScrollEdgeEffectStyle *edge_style(NSString *name) {
  UIScrollEdgeEffectStyle *s = [UIScrollEdgeEffectStyle alloc];
  s->_name = name;
  return s;
}
#define STYLE(name)                                       \
  +(UIScrollEdgeEffectStyle *)name {                      \
    static UIScrollEdgeEffectStyle *it;                   \
    static dispatch_once_t once;                          \
    dispatch_once(&once, ^{ it = edge_style(@#name); });  \
    return it;                                            \
  }
STYLE(automaticStyle)
STYLE(softStyle)
STYLE(hardStyle)
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %@>", [self class], _name]; }
@end
// The bars look at it when they are laid out: UINavigationController, UITabBarController.
@implementation UIScrollEdgeEffect
static UIScrollEdgeEffect *edge_effect(UIScrollEdgeEffect *__strong *slot, UIScrollView *of) {
  if (!*slot) {
    UIScrollEdgeEffect *e = *slot = [UIScrollEdgeEffect alloc];
    e->_style = UIScrollEdgeEffectStyle.automaticStyle;
    e->_of = of;
  }
  return *slot;
}
- (void)_apxChanged {
  [NSNotificationCenter.defaultCenter postNotificationName:@"ApxEdgeEffectChanged" object:self];  // for UIScrollEdgeElementContainerInteraction
  for (UIView *v = _of.superview; v; v = v.superview)
    if (v._apxViewController) [v setNeedsLayout];
}
- (void)setHidden:(BOOL)hidden {
  if (hidden == _hidden) return;
  _hidden = hidden;
  [self _apxChanged];
}
- (void)setStyle:(UIScrollEdgeEffectStyle *)style {
  if (style == _style) return;
  _style = style ?: UIScrollEdgeEffectStyle.automaticStyle;
  [self _apxChanged];
}
@end

@implementation UIScrollView {
  CGSize _contentSize;
  UIEdgeInsets _inset, _adjusted, _verticalBar, _horizontalBar;
  UIScrollViewContentInsetAdjustmentBehavior _behavior;
  __weak id<UIScrollViewDelegate> _scrollDelegate;
  double _rate, _zoom, _minZoom, _maxZoom;
  ApxScrollPan *_pan;
  UIPinchGestureRecognizer *_pinch;
  UIRefreshControl *_refresh;
  __weak UIRefreshControl *_pulled;  // that one, or one an app added as a subview, as all did before iOS 10
  CADisplayLink *_link;
  double _startTime;
  Axis _x, _y;
  double _springRate;
  CGPoint _dragFrom, _dragBase, _animateFrom, _animateTo;
  int _lock;  // directional lock: 1 across, 2 down
  double _pinchZoom;
  CGPoint _pinchPoint;
  CALayer *_bars[2];  // down, across
  unsigned _bounces : 1, _bounceX : 1, _bounceY : 1, _lockable : 1, _paging : 1, _off : 1, _hideV : 1, _hideH : 1,
      _noDelay : 1, _noCancel : 1, _trackingNow : 1, _draggingNow : 1, _deceleratingNow : 1, _animatingNow : 1,
      _zoomingNow : 1, _noZoomBounce : 1, _insetting : 1, _noTop : 1, _zoomBounce : 1, _holdsLoop : 1,
      _moving : 1, _keepsAcross : 1, _keepsDown : 1, _pageContent : 1;
}
@synthesize indicatorStyle = _style, indexDisplayMode = _indexMode, keyboardDismissMode = _dismiss,
            automaticallyAdjustsScrollIndicatorInsets = _autoBars;
@synthesize topEdgeEffect = _topEdge, leftEdgeEffect = _leftEdge, bottomEdgeEffect = _bottomEdge, rightEdgeEffect = _rightEdge;
- (UIScrollEdgeEffect *)topEdgeEffect { return edge_effect(&_topEdge, self); }
- (UIScrollEdgeEffect *)leftEdgeEffect { return edge_effect(&_leftEdge, self); }
- (UIScrollEdgeEffect *)bottomEdgeEffect { return edge_effect(&_bottomEdge, self); }
- (UIScrollEdgeEffect *)rightEdgeEffect { return edge_effect(&_rightEdge, self); }
- (void)_apxStart {
  [super _apxStart];
  _bounces = 1;
  _rate = UIScrollViewDecelerationRateNormal;
  _zoom = _minZoom = _maxZoom = 1;
  _autoBars = YES;
  self.clipsToBounds = YES;
  _pan = [[ApxScrollPan alloc] initWithTarget:self action:@selector(_apxPan:)];
  _pan.delegate = self;
  [self addGestureRecognizer:_pan];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) apx_nib_decode_scroll_view(self, coder);
  return self;
}
static void hold_loop(BOOL on);
- (void)dealloc {
  _scrollDelegate = nil;  // subviews that leave it now may still move the content, and nobody is told of that
  [_link invalidate];
  if (_holdsLoop) hold_loop(NO);
}
// While any scroll view follows a finger or slows down, the main loop is in the tracking mode: default timers wait.
static void hold_loop(BOOL on) {
  static int scrolling;
  int was = scrolling;
  scrolling += on ? 1 : -1;
  if (!was != !scrolling) APXRunLoopTracking(on);
}
- (void)_apxHoldLoop {
  BOOL on = (_draggingNow || _deceleratingNow) && _window;
  if (on == _holdsLoop) return;
  _holdsLoop = on;
  hold_loop(on);
}
static void apxRound(UIScrollView *s, CGPoint *p) {
  double scale = s->_layer->_v.contentsScale;
  p->x = round(p->x * scale) / scale;
  p->y = round(p->y * scale) / scale;
}

// ---- Offset, size, insets ----
- (id<UIScrollViewDelegate>)delegate {
  return _scrollDelegate;
}
- (void)setDelegate:(id<UIScrollViewDelegate>)delegate {
  _scrollDelegate = delegate;
  [self _apxPinchNeeded];
}
- (CGPoint)contentOffset {
  return self.bounds.origin;
}
- (void)setBounds:(CGRect)b {
  CGRect old = self.bounds;
  [super setBounds:b];
  [self _apxMoved:old];
}
- (void)setFrame:(CGRect)frame {
  CGRect old = self.bounds;
  [super setFrame:frame];
  [self _apxMoved:old];
}
- (void)_apxMoved:(CGRect)old {
  CGRect b = self.bounds;
  if (!CGSizeEqualToSize(old.size, b.size)) {
    [self _apxAdjust];
    [self _apxKeepInside];
    b = self.bounds;
  }
  if (CGPointEqualToPoint(old.origin, b.origin)) return;
  [self setNeedsLayout];
  [self._apxPulled _apxScrollViewDidScroll:self];
  id<UIScrollViewDelegate> d = _scrollDelegate;
  if ([d respondsToSelector:@selector(scrollViewDidScroll:)]) [d scrollViewDidScroll:self];
  if (_draggingNow || _deceleratingNow || _animatingNow) [self _apxShowBars];
}
// Every move of the view goes through the property's setter: apps observe contentOffset to follow a finger, and
// subclasses override setContentOffset: for the same.
- (void)_apxSetOffset:(CGPoint)p {
  if (CGPointEqualToPoint(self.contentOffset, p)) return;
  _moving = 1;
  self.contentOffset = p;
  _moving = 0;
}
- (void)setContentOffset:(CGPoint)p {
  BOOL own = _moving;  // not what an app sets from its scrollViewDidScroll:
  _moving = 0;
  CGRect b = self.bounds;
  CGPoint by = CGPointMake(p.x - b.origin.x, p.y - b.origin.y);
  if (CGPointEqualToPoint(b.origin, p)) return;
  if (!own && _animatingNow) [self _apxStop];
  b.origin = p;
  self.bounds = b;
  if (!own) [self _apxFollowed:by];
}
- (void)setContentOffset:(CGPoint)p animated:(BOOL)animated {
  if (!_draggingNow) [self _apxStop];
  if (!animated || !_window || ApxAnimScale <= 0 || ![UIView areAnimationsEnabled]) {
    BOOL moved = !CGPointEqualToPoint(p, self.contentOffset);
    self.contentOffset = p;
    if (animated && moved) dispatch_async(dispatch_get_main_queue(), ^{ [self _apxAnimationOver]; });
    return;
  }
  if (CGPointEqualToPoint(p, self.contentOffset)) return;
  _animateFrom = self.contentOffset;
  _animateTo = p;
  _animatingNow = 1;
  [self _apxRun];
}
- (void)_apxAnimationOver {
  id<UIScrollViewDelegate> d = _scrollDelegate;
  if ([d respondsToSelector:@selector(scrollViewDidEndScrollingAnimation:)])
    [d scrollViewDidEndScrollingAnimation:self];
}
- (CGSize)contentSize {
  return _contentSize;
}
- (void)setContentSize:(CGSize)size {
  if (CGSizeEqualToSize(size, _contentSize)) return;
  _contentSize = size;
  apx_layout_content_size_changed(self);
  [self _apxAdjust];
  [self _apxKeepInside];
}
- (UIEdgeInsets)contentInset {
  return _inset;
}
- (void)setContentInset:(UIEdgeInsets)inset {
  if (UIEdgeInsetsEqualToEdgeInsets(inset, _inset)) return;
  UIEdgeInsets before = _adjusted;
  _inset = inset;
  [self _apxAdjust:NO];
  if (_deceleratingNow) return [self _apxFollowed:CGPointZero];  // a refresh makes room while the content springs back
  [self _apxKeepInside];
  if (_draggingNow || _animatingNow || _zoomingNow) return;
  // Room that was made at the top or on the left goes away with what the app showed in it.
  CGPoint o = self.contentOffset;
  if (_adjusted.top < before.top) o.y = fmax(o.y, 0 - _adjusted.top);
  if (_adjusted.left < before.left) o.x = fmax(o.x, 0 - _adjusted.left);
  [self _apxSetOffset:o];
}
- (UIEdgeInsets)adjustedContentInset {
  return _adjusted;
}
- (void)adjustedContentInsetDidChange {
}
- (UIScrollViewContentInsetAdjustmentBehavior)contentInsetAdjustmentBehavior {
  return _behavior;
}
- (void)setContentInsetAdjustmentBehavior:(UIScrollViewContentInsetAdjustmentBehavior)behavior {
  if (behavior == _behavior) return;
  _behavior = behavior;
  [self _apxAdjust];
  for (UIView *v in self.subviews) [v _apxSafeAreaFromParent];
}
- (BOOL)_apxLong:(BOOL)down {  // more content than fits
  CGSize s = self.bounds.size;
  UIEdgeInsets i = _inset;
  return down ? _contentSize.height + i.top + i.bottom > s.height + 0.01
              : _contentSize.width + i.left + i.right > s.width + 0.01;
}
// UIKitBridge_Private.h: from here on also short content keeps clear of the bars.
- (void)_apxBecomePageContent {
  if (_pageContent) return;
  _pageContent = 1;
  [self _apxAdjust];
  for (UIView *v in self.subviews) [v _apxSafeAreaFromParent];
}
// Rows that go down count as content that scrolls, however few they are. UNDOCUMENTED, the simulator again.
- (BOOL)_apxHasRows {
  return NO;
}
- (void)_apxAdjusts:(BOOL *)across down:(BOOL *)down {
  UIScrollViewContentInsetAdjustmentBehavior b = _behavior;
  *across = *down = b == UIScrollViewContentInsetAdjustmentAlways;
  if (b != UIScrollViewContentInsetAdjustmentAutomatic && b != UIScrollViewContentInsetAdjustmentScrollableAxes) return;
  *across = [self _apxLong:NO] || _bounceX;
  *down = [self _apxLong:YES] || _bounceY || [self _apxHasRows] ||
          (b == UIScrollViewContentInsetAdjustmentAutomatic && _pageContent);
}
- (BOOL)_apxSizesOwnContent {
  return NO;
}
- (UIEdgeInsets)_apxSafeAreaLeftForContent {
  BOOL across, down;
  UIEdgeInsets s = self.safeAreaInsets;
  [self _apxAdjusts:&across down:&down];
  if (across) s.left = s.right = 0;
  if (down) s.top = s.bottom = 0;
  return s;
}
- (void)_apxAdjust {
  [self _apxAdjust:YES];
}
// moves: what covers the edges changed, and not the inset the app sets.
- (void)_apxAdjust:(BOOL)moves {
  BOOL across, down;
  UIEdgeInsets s = self.safeAreaInsets, now = _inset, before = _adjusted;
  [self _apxAdjusts:&across down:&down];
  if (across) now.left += s.left, now.right += s.right;
  if (down) now.top += s.top, now.bottom += s.bottom;
  if (UIEdgeInsetsEqualToEdgeInsets(now, before) || _insetting) return;
  _insetting = 1;
  _adjusted = now;
  CGPoint p = self.contentOffset, was = p;
  // Content that lay against the top or left edge stays there when bars change what covers it.
  double top = now.top - before.top, left = now.left - before.left;
  if (moves && p.y <= -before.top + 0.01 && top != 0) p.y = fmin(p.y - top, -now.top);
  if (moves && p.x <= -before.left + 0.01 && left != 0) p.x = fmin(p.x - left, -now.left);
  _insetting = 0;
  // Before anyone is told: they may lay out, which changes the insets again and starts from the offset found here.
  if (!_draggingNow && !_deceleratingNow && !CGPointEqualToPoint(p, was)) [self _apxSetOffset:p];
  [self adjustedContentInsetDidChange];
  id<UIScrollViewDelegate> d = _scrollDelegate;
  if ([d respondsToSelector:@selector(scrollViewDidChangeAdjustedContentInset:)]) {
    [d scrollViewDidChangeAdjustedContentInset:self];
  }
  apx_layout_insets_changed(self);
}
- (void)safeAreaInsetsDidChange {
  [super safeAreaInsetsDidChange];
  [self _apxAdjust];
}
- (CGRect)_apxRange {  // the offsets at rest: origin and how far it can go
  CGSize s = self.bounds.size;
  double x = -_adjusted.left, y = -_adjusted.top;
  return CGRectMake(x, y, fmax(0, _contentSize.width + _adjusted.right - s.width - x),
                    fmax(0, _contentSize.height + _adjusted.bottom - s.height - y));
}
static CGPoint inside(CGPoint p, CGRect r) {
  return CGPointMake(fmin(CGRectGetMaxX(r), fmax(CGRectGetMinX(r), p.x)),
                     fmin(CGRectGetMaxY(r), fmax(CGRectGetMinY(r), p.y)));
}
// After the content or the view changed its size there may be nothing at the old offset.
- (void)_apxKeepInside {
  if (_draggingNow || _deceleratingNow || _animatingNow || _zoomingNow) return;
  CGRect r = [self _apxRange];
  CGPoint p = self.contentOffset, q = p;
  if (p.x > CGRectGetMaxX(r)) q.x = CGRectGetMaxX(r);
  if (p.y > CGRectGetMaxY(r)) q.y = CGRectGetMaxY(r);
  // An offset the app set before there was content is left alone.
  if (_contentSize.width <= 0 && _contentSize.height <= 0) return;
  [self _apxSetOffset:q];
}

// ---- Settings ----
- (BOOL)isDirectionalLockEnabled {
  return _lockable;
}
- (void)setDirectionalLockEnabled:(BOOL)on {
  _lockable = on;
}
- (BOOL)bounces {
  return _bounces;
}
- (void)setBounces:(BOOL)on {
  _bounces = on;
}
- (BOOL)alwaysBounceVertical {
  return _bounceY;
}
- (void)setAlwaysBounceVertical:(BOOL)on {
  _bounceY = on;
  [self _apxAdjust];
}
- (BOOL)alwaysBounceHorizontal {
  return _bounceX;
}
- (void)setAlwaysBounceHorizontal:(BOOL)on {
  _bounceX = on;
  [self _apxAdjust];
}
- (BOOL)isPagingEnabled {
  return _paging;
}
- (void)setPagingEnabled:(BOOL)on {
  _paging = on;
}
- (BOOL)isScrollEnabled {
  return !_off;
}
- (void)setScrollEnabled:(BOOL)on {
  _off = !on;
  _pan.enabled = on;
}
- (BOOL)showsVerticalScrollIndicator {
  return !_hideV;
}
- (void)setShowsVerticalScrollIndicator:(BOOL)on {
  _hideV = !on;
}
- (BOOL)showsHorizontalScrollIndicator {
  return !_hideH;
}
- (void)setShowsHorizontalScrollIndicator:(BOOL)on {
  _hideH = !on;
}
- (UIEdgeInsets)verticalScrollIndicatorInsets {
  return _verticalBar;
}
- (void)setVerticalScrollIndicatorInsets:(UIEdgeInsets)i {
  _verticalBar = i;
}
- (UIEdgeInsets)horizontalScrollIndicatorInsets {
  return _horizontalBar;
}
- (void)setHorizontalScrollIndicatorInsets:(UIEdgeInsets)i {
  _horizontalBar = i;
}
- (UIEdgeInsets)scrollIndicatorInsets {
  return _verticalBar;
}
- (void)setScrollIndicatorInsets:(UIEdgeInsets)i {
  _verticalBar = _horizontalBar = i;
}
- (UIScrollViewDecelerationRate)decelerationRate {
  return _rate;
}
- (void)setDecelerationRate:(UIScrollViewDecelerationRate)rate {
  _rate = fmin(0.9999, fmax(0.5, rate));
}
- (BOOL)delaysContentTouches {
  return !_noDelay;
}
- (void)setDelaysContentTouches:(BOOL)on {
  _noDelay = !on;
}
- (BOOL)canCancelContentTouches {
  return !_noCancel;
}
- (void)setCanCancelContentTouches:(BOOL)on {
  _noCancel = !on;
}
- (BOOL)scrollsToTop {
  return !_noTop;
}
- (void)setScrollsToTop:(BOOL)on {
  _noTop = !on;
}
- (BOOL)transfersHorizontalScrollingToParent {
  return !_keepsAcross;
}
- (void)setTransfersHorizontalScrollingToParent:(BOOL)on {
  _keepsAcross = !on;
}
- (BOOL)transfersVerticalScrollingToParent {
  return !_keepsDown;
}
- (void)setTransfersVerticalScrollingToParent:(BOOL)on {
  _keepsDown = !on;
}
- (BOOL)isTracking {
  return _trackingNow;
}
- (BOOL)isDragging {
  return _draggingNow;
}
- (BOOL)isDecelerating {
  return _deceleratingNow;
}
- (UIPanGestureRecognizer *)panGestureRecognizer {
  return _pan;
}
- (UIGestureRecognizer *)directionalPressGestureRecognizer {
  return nil;
}
- (UIRefreshControl *)refreshControl {
  return _refresh;
}
- (void)setRefreshControl:(UIRefreshControl *)control {
  if (control == _refresh) return;
  [(UIView *)_refresh removeFromSuperview];
  _refresh = control;
  if (control) [self insertSubview:(UIView *)control atIndex:0];
}
- (void)_apxPulls:(UIRefreshControl *)control {
  _pulled = control;
}
- (UIRefreshControl *)_apxPulled {
  UIRefreshControl *r = _pulled;
  return ((UIView *)r).superview == self ? r : nil;
}
- (BOOL)touchesShouldBegin:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event inContentView:(UIView *)view {
  return YES;
}
- (BOOL)touchesShouldCancelInContentView:(UIView *)view {
  return ![view isKindOfClass:[UIControl class]];
}

// ---- The finger ----
- (BOOL)_apxScrolls:(BOOL)down {
  CGRect r = [self _apxRange];
  if (down) return r.size.height > 0.01 || (_bounces && _bounceY);
  return r.size.width > 0.01 || (_bounces && _bounceX);
}
// At an end of its content it leaves the finger to a scroll view around it, if that can go on in this direction and the
// two do not follow the finger together.
- (BOOL)_apxLeaves:(CGPoint)d down:(BOOL)down {
  if (down ? _keepsDown : _keepsAcross) return NO;
  double by = down ? d.y : d.x;
  if ([self _apxRoom:down back:by > 0]) return NO;
  for (UIView *v = _superview; v; v = v->_superview) {
    if (![v isKindOfClass:[UIScrollView class]]) continue;
    UIScrollView *s = (UIScrollView *)v;
    if (s->_pan.enabled && [s _apxRoom:down back:by > 0]) return !ApxGoTogether(_pan, s->_pan);
  }
  return NO;
}
- (BOOL)_apxRoom:(BOOL)down back:(BOOL)back {
  CGRect r = [self _apxRange];
  CGPoint o = self.contentOffset;
  double at = down ? o.y : o.x, low = down ? r.origin.y : r.origin.x, size = down ? r.size.height : r.size.width;
  return back ? at > low + 0.5 : at < low + size - 0.5;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (g != _pan) return [super gestureRecognizerShouldBegin:g];
  if (_off || _zoomingNow) return NO;
  CGPoint d = [_pan translationInView:nil];
  BOOL across = [self _apxScrolls:NO], down = [self _apxScrolls:YES];
  if (fabs(d.x) > fabs(d.y) ? !across && !(down && fabs(d.y) > fabs(d.x) * 0.7)
                            : !down && !(across && fabs(d.x) > fabs(d.y) * 0.7)) {
    return NO;
  }
  if ([self _apxLeaves:d down:fabs(d.x) > fabs(d.y) ? !across : down]) return NO;
  // Content that is being touched keeps the finger unless it may be taken away.
  for (UITouch *t in _pan->_seen) {
    if (!t->_beganSent || t->_viewDone || t->_view == self) continue;
    if (_noCancel || ![self touchesShouldCancelInContentView:t->_view]) return NO;
  }
  return YES;
}
- (void)_apxTouchDown {
  _trackingNow = 1;
  if (!_deceleratingNow && !_animatingNow) return;
  BOOL told = _deceleratingNow;
  [self _apxStop];
  id<UIScrollViewDelegate> d = _scrollDelegate;
  if (told && [d respondsToSelector:@selector(scrollViewDidEndDecelerating:)]) [d scrollViewDidEndDecelerating:self];
}
- (void)_apxTouchesGone {
  _trackingNow = 0;
  // Caught beyond an edge and let go without a drag: back to it.
  CGPoint p = self.contentOffset, q = inside(p, [self _apxRange]);
  if (!_draggingNow && !_deceleratingNow && !_animatingNow && !_zoomingNow && _contentSize.height > 0 &&
      !CGPointEqualToPoint(p, q) && _window && ApxScrollViewWasMoved(self)) {
    [self setContentOffset:q animated:YES];
  }
}
static BOOL ApxScrollViewWasMoved(UIScrollView *s) { return s->_startTime > 0; }

static double banded(double x, double low, double high, double size, BOOL bounces) {
  double over = x < low ? low - x : x > high ? x - high : 0;
  if (over <= 0) return x;
  if (!bounces) return x < low ? low : high;
  double shown = size > 0 ? (1 - 1 / (over * BAND / size + 1)) * size : 0;
  return x < low ? low - shown : high + shown;
}
static double unbanded(double x, double low, double high, double size) {
  double shown = x < low ? low - x : x > high ? x - high : 0;
  if (shown <= 0 || size <= 0) return x;
  double over = (1 / (1 - fmin(0.99, shown / size)) - 1) * size / BAND;
  return x < low ? low - over : high + over;
}
- (void)_apxPan:(UIPanGestureRecognizer *)pan {
  id<UIScrollViewDelegate> d = _scrollDelegate;
  CGRect r = [self _apxRange];
  CGSize size = self.bounds.size;
  BOOL across = [self _apxScrolls:NO], down = [self _apxScrolls:YES];
  CGPoint moved = [pan translationInView:self];
  switch (pan.state) {
    case UIGestureRecognizerStateBegan: {
      [self _apxStop];
      _startTime = 1;
      _draggingNow = 1;
      [self _apxHoldLoop];
      _lock = _lockable && across && down ? (fabs(moved.x) > fabs(moved.y) * 1.7   ? 1
                                             : fabs(moved.y) > fabs(moved.x) * 1.7 ? 2
                                                                                   : 0)
                                          : 0;
      if ([d respondsToSelector:@selector(scrollViewWillBeginDragging:)]) [d scrollViewWillBeginDragging:self];
      if (_dismiss == UIScrollViewKeyboardDismissModeOnDrag ||
          _dismiss == UIScrollViewKeyboardDismissModeOnDragWithAccessory) {
        [ApxFirstResponder() resignFirstResponder];
      }
      CGPoint o = self.contentOffset;
      _dragBase = moved;
      _dragFrom = CGPointMake(unbanded(o.x, CGRectGetMinX(r), CGRectGetMaxX(r), size.width),
                              unbanded(o.y, CGRectGetMinY(r), CGRectGetMaxY(r), size.height));
      return;
    }
    case UIGestureRecognizerStateChanged: {
      if (_zoomingNow) return;
      CGPoint o = self.contentOffset;
      double x = _dragFrom.x - (moved.x - _dragBase.x), y = _dragFrom.y - (moved.y - _dragBase.y);
      if (across && _lock != 2)
        o.x = banded(x, CGRectGetMinX(r), CGRectGetMaxX(r), size.width, _bounces && (_bounceX || r.size.width > 0.01));
      if (down && _lock != 1)
        o.y =
            banded(y, CGRectGetMinY(r), CGRectGetMaxY(r), size.height, _bounces && (_bounceY || r.size.height > 0.01));
      apxRound(self, &o);
      [self _apxSetOffset:o];
      if ((_dismiss == UIScrollViewKeyboardDismissModeInteractive ||
           _dismiss == UIScrollViewKeyboardDismissModeInteractiveWithAccessory) &&
          pan->_lastAt.y > [UIScreen mainScreen].bounds.size.height - 260) {
        [ApxFirstResponder() resignFirstResponder];  // the finger reached the keyboard
      }
      return;
    }
    case UIGestureRecognizerStateEnded:
    case UIGestureRecognizerStateCancelled: {
      if (!_draggingNow) return;
      CGPoint v = pan.state == UIGestureRecognizerStateEnded ? [pan velocityInView:self] : CGPointZero;
      v = CGPointMake(across && _lock != 2 ? -v.x : 0, down && _lock != 1 ? -v.y : 0);
      [self _apxLetGo:v range:r];
      return;
    }
    default: return;
  }
}
- (CGPoint)_apxTargetOffset:(CGPoint)target velocity:(CGPoint)velocity {
  return target;
}
static double page(double from, double now, double v, double size, double low, double high) {
  if (size <= 0) return now;
  double at = (now - low) / size, start = round((from - low) / size), p = round(at);
  if (fabs(v) > 200) {
    p = v > 0 ? floor(at) + 1 : ceil(at) - 1;
    p = fmin(start + 1, fmax(start - 1, p));  // a flick turns one page
  }
  return fmin(high, fmax(low, low + p * size));
}
- (void)_apxLetGo:(CGPoint)v range:(CGRect)r {
  id<UIScrollViewDelegate> d = _scrollDelegate;
  CGPoint o = self.contentOffset;
  CGSize size = self.bounds.size;
  double scale = self->_layer->_v.contentsScale > 0 ? self->_layer->_v.contentsScale : 1;
  axisStart(&_x, o.x, v.x, CGRectGetMinX(r), CGRectGetMaxX(r), _rate, _bounces, scale);
  axisStart(&_y, o.y, v.y, CGRectGetMinY(r), CGRectGetMaxY(r), _rate, _bounces, scale);
  _springRate = SPRING;
  CGPoint target = CGPointMake(_x.target, _y.target);
  if (_paging) {
    if (r.size.width > 0) target.x = page(_dragFrom.x, o.x, v.x, size.width, CGRectGetMinX(r), CGRectGetMaxX(r));
    if (r.size.height > 0) target.y = page(_dragFrom.y, o.y, v.y, size.height, CGRectGetMinY(r), CGRectGetMaxY(r));
  }
  CGPoint wanted = [self _apxTargetOffset:target velocity:CGPointMake(v.x / 1000, v.y / 1000)];
  if ([d respondsToSelector:@selector(scrollViewWillEndDragging:withVelocity:targetContentOffset:)]) {
    [d scrollViewWillEndDragging:self withVelocity:CGPointMake(v.x / 1000, v.y / 1000) targetContentOffset:&wanted];
  }
  if (_paging || !CGPointEqualToPoint(wanted, target)) {
    _springRate = PAGE_SPRING;
    if (fabs(wanted.x - o.x) > 0.01 || _x.mode) {
      _x.mode = 2;
      _x.target = wanted.x;
      _x.velocity = (wanted.x - o.x) * v.x > 0 ? v.x : 0;
    }
    if (fabs(wanted.y - o.y) > 0.01 || _y.mode) {
      _y.mode = 2;
      _y.target = wanted.y;
      _y.velocity = (wanted.y - o.y) * v.y > 0 ? v.y : 0;
    }
  }
  BOOL goes = _x.mode || _y.mode;
  _draggingNow = 0;
  _trackingNow = 0;
  if ([d respondsToSelector:@selector(scrollViewDidEndDragging:willDecelerate:)]) {
    [d scrollViewDidEndDragging:self willDecelerate:goes];
  }
  [self._apxPulled _apxScrollViewDidEndDragging:self];
  if (!goes || _draggingNow || _animatingNow) {
    if (!goes) [self _apxFadeBars];
    [self _apxHoldLoop];
    return;
  }
  _deceleratingNow = 1;
  _startTime = apx_now();
  CGPoint now = self.contentOffset;  // the app may have moved it meanwhile, or changed the insets
  if (!CGPointEqualToPoint(now, o) || !CGRectEqualToRect(r, [self _apxRange]))
    [self _apxFollowed:CGPointMake(now.x - o.x, now.y - o.y)];
  if ([d respondsToSelector:@selector(scrollViewWillBeginDecelerating:)]) [d scrollViewWillBeginDecelerating:self];
  if (_deceleratingNow) [self _apxRun];
}

// ---- By itself ----
- (void)_apxRun {
  _startTime = apx_now();
  if (_link) return;
  ApxScrollDriver *driver = [ApxScrollDriver new];
  driver->_scroll = self;
  _link = [CADisplayLink displayLinkWithTarget:driver selector:@selector(frame:)];
  _link->_apxFinite = YES;
  [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}
- (void)_apxStop {
  [_link invalidate];
  _link = nil;
  if (_animatingNow || _deceleratingNow) [self _apxFadeBars];
  _animatingNow = _deceleratingNow = 0;
  [self _apxHoldLoop];
}
- (void)_apxFrame {
  id<UIScrollViewDelegate> d = _scrollDelegate;
  double t = ApxAnimScale > 0 ? (apx_now() - _startTime) / ApxAnimScale : 1e6;
  if (_animatingNow) {
    double u = fmin(1, t / PAN_ANIMATION), e = u < 0.5 ? 2 * u * u : 1 - 2 * (1 - u) * (1 - u);
    CGPoint p = CGPointMake(_animateFrom.x + (_animateTo.x - _animateFrom.x) * e,
                            _animateFrom.y + (_animateTo.y - _animateFrom.y) * e);
    apxRound(self, &p);
    BOOL there = u >= 1 || CGPointEqualToPoint(p, _animateTo);
    CADisplayLink *link = _link;
    [self _apxSetOffset:there ? _animateTo : p];
    if (!there) return;
    // It has ended, also when the app moved the view on as it got there, or began another one.
    if (_link == link) [self _apxStop];
    [self _apxAnimationOver];
    return;
  }
  if (!_deceleratingNow || !_window) {
    [self _apxStop];
    return;
  }
  BOOL done = YES;
  double speed;
  CGPoint p = CGPointMake(axisAt(&_x, t, _springRate, &done, &speed), axisAt(&_y, t, _springRate, &done, &speed));
  apxRound(self, &p);
  [self _apxSetOffset:p];
  if (!done || !_deceleratingNow) return;
  [self _apxStop];
  if ([d respondsToSelector:@selector(scrollViewDidEndDecelerating:)]) [d scrollViewDidEndDecelerating:self];
}
static void axisFollow(Axis *a, double t, double spring, double x, double by, double low, double high, BOOL bounces, double scale) {
  BOOL done;
  double speed;
  axisAt(a, t, spring, &done, &speed);
  if (a->mode == 1) {
    axisStart(a, x, speed, low, high, exp(-a->rate / 1000), bounces, scale);
  } else {
    a->from = x;
    a->velocity = speed;
    a->target = x < low ? low : x > high ? high : fmin(high, fmax(low, a->target + by));
  }
}
- (void)_apxFollow:(CGPoint)by {
  CGPoint o = self.contentOffset;
  [self _apxSetOffset:CGPointMake(o.x + by.x, o.y + by.y)];
  [self _apxFollowed:by];
}
// The view was moved by that much under a finger or on its way, and goes on from there: a view without an end jumps
// back to its middle like that.
- (void)_apxFollowed:(CGPoint)by {
  double t = ApxAnimScale > 0 ? (apx_now() - _startTime) / ApxAnimScale : 1e6;
  _dragFrom = CGPointMake(_dragFrom.x + by.x, _dragFrom.y + by.y);
  _animateFrom = CGPointMake(_animateFrom.x + by.x, _animateFrom.y + by.y);
  _animateTo = CGPointMake(_animateTo.x + by.x, _animateTo.y + by.y);
  if (!_deceleratingNow) return;
  CGRect r = [self _apxRange];
  CGPoint o = self.contentOffset;
  double scale = self->_layer->_v.contentsScale > 0 ? self->_layer->_v.contentsScale : 1;
  axisFollow(&_x, t, _springRate, o.x, by.x, CGRectGetMinX(r), CGRectGetMaxX(r), _bounces, scale);
  axisFollow(&_y, t, _springRate, o.y, by.y, CGRectGetMinY(r), CGRectGetMaxY(r), _bounces, scale);
  _startTime = apx_now();
}
- (void)didMoveToWindow {
  [super didMoveToWindow];
  if (!_window) [self _apxStop];
  [self _apxHoldLoop];
}
- (void)scrollRectToVisible:(CGRect)rect animated:(BOOL)animated {
  CGRect b = UIEdgeInsetsInsetRect(self.bounds, _adjusted), r = [self _apxRange];
  CGPoint p = self.contentOffset;
  // The nearest offset that shows it; of what is larger than the view, the beginning.
  if (CGRectGetMinX(rect) < CGRectGetMinX(b)) p.x += CGRectGetMinX(rect) - CGRectGetMinX(b);
  else if (CGRectGetMaxX(rect) > CGRectGetMaxX(b)) {
    p.x += fmin(CGRectGetMaxX(rect) - CGRectGetMaxX(b), CGRectGetMinX(rect) - CGRectGetMinX(b));
  }
  if (CGRectGetMinY(rect) < CGRectGetMinY(b)) p.y += CGRectGetMinY(rect) - CGRectGetMinY(b);
  else if (CGRectGetMaxY(rect) > CGRectGetMaxY(b)) {
    p.y += fmin(CGRectGetMaxY(rect) - CGRectGetMaxY(b), CGRectGetMinY(rect) - CGRectGetMinY(b));
  }
  p = inside(p, r);
  if (!CGPointEqualToPoint(p, self.contentOffset)) [self setContentOffset:p animated:animated];
}
- (BOOL)_apxRevealRect:(CGRect)rect {
  CGPoint before = self.contentOffset;
  if (_off) return NO;
  // A little of what is around it as well.
  [self scrollRectToVisible:CGRectInset(rect, 0, -8) animated:NO];
  return !CGPointEqualToPoint(before, self.contentOffset);
}
- (void)_apxWheel:(CGPoint)delta {
  if (_off || _draggingNow) return;
  [self _apxStop];
  CGPoint p = self.contentOffset;
  p = inside(CGPointMake(p.x + ([self _apxScrolls:NO] ? delta.x : 0), p.y + ([self _apxScrolls:YES] ? delta.y : 0)),
             [self _apxRange]);
  [self _apxSetOffset:p];
}

// ---- Scroll indicators: layers, so that an app does not find them among the subviews ----
- (void)_apxShowBars {
  CGRect b = self.bounds;
  UIEdgeInsets safe = _autoBars ? _adjusted : UIEdgeInsetsZero;
  for (int i = 0; i < 2; i++) {
    BOOL down = i == 0,
         shown = down ? !_hideV && _contentSize.height > b.size.height : !_hideH && _contentSize.width > b.size.width;
    if (!shown) {
      _bars[i].hidden = YES;
      continue;
    }
    UIEdgeInsets in = down ? _verticalBar : _horizontalBar;
    double start = (down ? in.top + safe.top : in.left + safe.left) + 3,
           end = (down ? in.bottom + safe.bottom : in.right + safe.right) + 3;
    double room = (down ? b.size.height : b.size.width) - start - end,
           full = down ? _contentSize.height : _contentSize.width;
    double seen = down ? b.size.height : b.size.width, at = down ? b.origin.y : b.origin.x;
    double length = fmax(36, room * fmin(1, seen / full)), travel = full - seen > 0 ? at / (full - seen) : 0;
    if (travel < 0 || travel > 1) length = fmax(7, length - (travel < 0 ? -at : at - (full - seen)));
    travel = fmin(1, fmax(0, travel));
    CALayer *bar = _bars[i];
    if (!bar) {
      bar = _bars[i] = [CALayer layer];
      bar.delegate = self;  // no implicit animations
      bar.zPosition = 1e6;
      bar.cornerRadius = 1.5;
      [_layer addSublayer:bar];
    }
    BOOL dark = _style == UIScrollViewIndicatorStyleWhite ||
                (_style == UIScrollViewIndicatorStyleDefault &&
                 ApxTraitsOfView(self).userInterfaceStyle == UIUserInterfaceStyleDark);
    bar.backgroundColor = [UIColor colorWithWhite:dark ? 1 : 0 alpha:0.35].CGColor;
    bar.hidden = NO;
    [bar removeAnimationForKey:@"fade"];
    bar.opacity = 1;
    double p = start + (room - length) * travel;
    bar.frame = down ? CGRectMake(CGRectGetMaxX(b) - 6 - in.right, b.origin.y + p, 3, length)
                     : CGRectMake(b.origin.x + p, CGRectGetMaxY(b) - 6 - in.bottom - safe.bottom, length, 3);
  }
}
- (void)_apxFadeBars {
  for (int i = 0; i < 2; i++) {
    CALayer *bar = _bars[i];
    if (!bar || bar.hidden || bar.opacity == 0) continue;
    bar.opacity = 0;
    if (!_window) continue;
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    a.values = @[ @1, @1, @0 ];
    a.keyTimes = @[ @0, @0.5, @1 ];
    a.duration = 0.5;
    [bar addAnimation:a forKey:@"fade"];
  }
}
- (void)flashScrollIndicators {
  [self _apxShowBars];
  [self _apxFadeBars];
}

// ---- Zooming ----
- (UIView *)_apxZoomed {
  id<UIScrollViewDelegate> d = _scrollDelegate;
  return [d respondsToSelector:@selector(viewForZoomingInScrollView:)] ? [d viewForZoomingInScrollView:self] : nil;
}
- (BOOL)_apxCanZoom {  // PencilKit's canvas always can
  return [(id)_scrollDelegate respondsToSelector:@selector(viewForZoomingInScrollView:)];
}
- (void)_apxPinchNeeded {
  BOOL needed = _maxZoom > _minZoom && [self _apxCanZoom];
  if (needed && !_pinch) {
    _pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPinch:)];
    _pinch.delegate = self;
    [self addGestureRecognizer:_pinch];
    self.multipleTouchEnabled = YES;
  }
  _pinch.enabled = needed;
}
- (UIPinchGestureRecognizer *)pinchGestureRecognizer {
  return _pinch.enabled ? _pinch : nil;
}
- (CGFloat)minimumZoomScale {
  return _minZoom;
}
- (void)setMinimumZoomScale:(CGFloat)scale {
  _minZoom = scale;
  [self _apxPinchNeeded];
}
- (CGFloat)maximumZoomScale {
  return _maxZoom;
}
- (void)setMaximumZoomScale:(CGFloat)scale {
  _maxZoom = scale;
  [self _apxPinchNeeded];
}
- (CGFloat)zoomScale {
  UIView *v = [self _apxZoomed];
  return v ? v.transform.a : 1;
}
- (BOOL)bouncesZoom {
  return !_noZoomBounce;
}
- (void)setBouncesZoom:(BOOL)on {
  _noZoomBounce = !on;
}
- (BOOL)isZooming {
  return _zoomingNow;
}
- (BOOL)isZoomBouncing {
  return _zoomBounce;
}
// Scales the content about a point of it, which stays where it is on the screen.
- (void)_apxZoomTo:(double)scale about:(CGPoint)point {
  UIView *v = [self _apxZoomed];
  if (!v) return;
  double before = v.transform.a;
  CGPoint corner = v.frame.origin, o = self.contentOffset;
  if (before <= 0 || fabs(before - scale) < 1e-6) return;
  v.transform = CGAffineTransformMakeScale(scale, scale);
  CGRect f = v.frame;
  f.origin = corner;
  v.center =
      CGPointMake(corner.x + f.size.width * v.layer.anchorPoint.x, corner.y + f.size.height * v.layer.anchorPoint.y);
  BOOL was = _insetting;
  _contentSize = f.size;
  _insetting = was;
  [self _apxAdjust];
  double k = scale / before;
  CGPoint p = CGPointMake(o.x + (point.x - corner.x) * (k - 1), o.y + (point.y - corner.y) * (k - 1));
  if (!_zoomingNow) p = inside(p, [self _apxRange]);
  [self _apxSetOffset:p];
  [self setNeedsLayout];  // also when the offset stays what it was
  id<UIScrollViewDelegate> d = _scrollDelegate;
  if ([d respondsToSelector:@selector(scrollViewDidZoom:)]) [d scrollViewDidZoom:self];
}
- (CGPoint)_apxMiddle {
  CGRect b = self.bounds;
  return CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
}
- (void)setZoomScale:(CGFloat)scale {
  [self setZoomScale:scale animated:NO];
}
- (void)setZoomScale:(CGFloat)scale animated:(BOOL)animated {
  [self _apxZoom:fmin(_maxZoom, fmax(_minZoom, scale)) about:[self _apxMiddle] animated:animated];
}
- (void)_apxZoom:(double)scale about:(CGPoint)point animated:(BOOL)animated {
  [self _apxZoom:[self _apxZoomed] animated:animated by:^{ [self _apxZoomTo:scale about:point]; }];
}
- (void)_apxZoom:(UIView *)v animated:(BOOL)animated by:(void (^)(void))go {
  id<UIScrollViewDelegate> d = _scrollDelegate;
  if (!animated || !_window) {
    go();
    return;
  }
  if ([d respondsToSelector:@selector(scrollViewWillBeginZooming:withView:)])
    [d scrollViewWillBeginZooming:self withView:v];
  [UIView animateWithDuration:0.3
      animations:go
      completion:^(BOOL finished) {
        self->_zoomBounce = 0;
        id<UIScrollViewDelegate> e = self->_scrollDelegate;
        if ([e respondsToSelector:@selector(scrollViewDidEndZooming:withView:atScale:)]) {
          [e scrollViewDidEndZooming:self withView:v atScale:self.zoomScale];
        }
      }];
}
- (void)zoomToRect:(CGRect)rect animated:(BOOL)animated {
  UIView *v = [self _apxZoomed];
  if (!v || rect.size.width <= 0 || rect.size.height <= 0) return;
  CGSize s = self.bounds.size;
  double scale = fmin(_maxZoom, fmax(_minZoom, fmin(s.width / rect.size.width, s.height / rect.size.height)));
  [self _apxZoom:v animated:animated by:^{
    [self _apxZoomTo:scale about:[self _apxMiddle]];
    CGPoint middle = CGPointMake(CGRectGetMidX(rect) * scale - s.width / 2, CGRectGetMidY(rect) * scale - s.height / 2);
    [self _apxSetOffset:inside(middle, [self _apxRange])];
  }];
}
- (void)_apxPinch:(UIPinchGestureRecognizer *)pinch {
  id<UIScrollViewDelegate> d = _scrollDelegate;
  UIView *v = [self _apxZoomed];
  if (!v) return;
  if (pinch.state == UIGestureRecognizerStateBegan) {
    [self _apxStop];
    _zoomingNow = 1;
    _pinchZoom = self.zoomScale;
    if ([d respondsToSelector:@selector(scrollViewWillBeginZooming:withView:)]) {
      [d scrollViewWillBeginZooming:self withView:v];
    }
  }
  double z = _pinchZoom * pinch.scale;
  if (z > _maxZoom) z = _noZoomBounce ? _maxZoom : _maxZoom * pow(z / _maxZoom, 0.4);
  if (z < _minZoom) z = _noZoomBounce ? _minZoom : _minZoom * pow(z / _minZoom, 0.4);
  if (pinch.state == UIGestureRecognizerStateBegan || pinch.state == UIGestureRecognizerStateChanged) {
    _pinchPoint = [pinch locationInView:self];
    [self _apxZoomTo:z about:_pinchPoint];
    return;
  }
  _zoomingNow = 0;
  double now = self.zoomScale, end = fmin(_maxZoom, fmax(_minZoom, now));
  if (fabs(end - now) > 1e-4) {
    _zoomBounce = 1;
    [UIView animateWithDuration:0.25
        animations:^{ [self _apxZoomTo:end about:self->_pinchPoint]; }
        completion:^(BOOL finished) { [self _apxZoomOver:v]; }];
    return;
  }
  CGPoint p = self.contentOffset, q = inside(p, [self _apxRange]);
  if (!CGPointEqualToPoint(p, q)) [self setContentOffset:q animated:YES];
  [self _apxZoomOver:v];
}
- (void)_apxZoomOver:(UIView *)v {
  _zoomBounce = 0;
  id<UIScrollViewDelegate> d = _scrollDelegate;
  if ([d respondsToSelector:@selector(scrollViewDidEndZooming:withView:atScale:)]) {
    [d scrollViewDidEndZooming:self withView:v atScale:self.zoomScale];
  }
}
// The pan of this view and its pinch go together.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
  return (a == _pan && b == _pinch) || (a == _pinch && b == _pan);
}
@end
