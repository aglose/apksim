#import "UIKitCore_Private.h"
#import "UITraits_Private.h"
#import <objc/runtime.h>
#include <math.h>
#include <objc/message.h>
#include <pthread.h>

// ---- What a class draws itself ----
BOOL ApxViewClassDraws(Class c) {
  static CFMutableDictionaryRef known;
  static IMP plainRect, plainLayer;
  static Class base;
  static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;  // views are also drawn on other threads
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    base = [UIView class];
    known = CFDictionaryCreateMutable(NULL, 0, NULL, NULL);
    plainRect = class_getMethodImplementation(base, @selector(drawRect:));
    plainLayer = class_getMethodImplementation(base, @selector(drawLayer:inContext:));
  });
  if (c == base) return NO;
  const void *key = (__bridge const void *)c;
  pthread_mutex_lock(&lock);
  const void *v = CFDictionaryGetValue(known, key);
  pthread_mutex_unlock(&lock);
  if (!v) {
    BOOL draws = class_getMethodImplementation(c, @selector(drawRect:)) != plainRect ||
                 class_getMethodImplementation(c, @selector(drawLayer:inContext:)) != plainLayer ||
                 class_respondsToSelector(c, @selector(displayLayer:));
    v = draws ? (void *)2 : (void *)1;
    pthread_mutex_lock(&lock);
    CFDictionarySetValue(known, key, v);
    pthread_mutex_unlock(&lock);
  }
  return v == (void *)2;
}
UIView *ApxViewOfLayer(CALayer *layer) { return layer ? layer->_view : nil; }

// ---- Traits ----
UITraitCollection *ApxTraitsWithStyle(UIUserInterfaceStyle style) {
  static UITraitCollection *from, *made[3];
  UITraitCollection *main = ApxMainTraits();
  if (style == UIUserInterfaceStyleUnspecified || style == main.userInterfaceStyle) return main;
  if (from != main) {
    from = main;
    made[1] = made[2] = nil;
  }
  if (!made[style]) {
    made[style] = [main traitCollectionByModifyingTraits:^(id<UIMutableTraits> t) { t.userInterfaceStyle = style; }];
  }
  return made[style];
}
static BOOL gDirections;  // some view has a direction of its own
static UITraitCollection *withDirection(UITraitCollection *t, UITraitEnvironmentLayoutDirection d) {
  if (d == UITraitEnvironmentLayoutDirectionUnspecified || d == t.layoutDirection) return t;
  static UITraitCollection *from[4], *made[4];  // the last ones: light and dark, from the left and from the right
  int i = (t.userInterfaceStyle == UIUserInterfaceStyleDark) * 2 + (d == UITraitEnvironmentLayoutDirectionRightToLeft);
  if (from[i] != t) {
    from[i] = t;
    made[i] = [t traitCollectionByModifyingTraits:^(id<UIMutableTraits> m) { m.layoutDirection = d; }];
  }
  return made[i];
}
static BOOL gElevated;  // some view was elevated
static UITraitCollection *elevated(UITraitCollection *t) {
  static UITraitCollection *from[4], *made[4];  // as above
  int i = (t.userInterfaceStyle == UIUserInterfaceStyleDark) * 2 + (t.layoutDirection == UITraitEnvironmentLayoutDirectionRightToLeft);
  if (from[i] != t) {
    from[i] = t;
    made[i] = [t traitCollectionByModifyingTraits:^(id<UIMutableTraits> m) { m.userInterfaceLevel = UIUserInterfaceLevelElevated; }];
  }
  return made[i];
}
void ApxViewElevate(UIView *view) { view->_elevated = gElevated = YES; }
BOOL ApxStylesVary;

// ---- Automatic trait tracking (iOS 18): layoutSubviews, updateConstraints, drawRect: ----
enum { kTrackLayout = 0, kTrackConstraints = 1, kTrackDraw = 2 };
enum { kTrackAny = 1 << 14 };
static NSString *trackKey(int pass) {
  static NSString *const keys[3] = {@"track0", @"track1", @"track2"};
  return keys[pass];
}
typedef struct ApxTraitTracker {
  __unsafe_unretained UIView *view;
  int pass;
  BOOL active, sawCollection, sawSpecific;
  __unsafe_unretained UITraitCollection *last1, *last2;
  struct ApxTraitTracker *prev;
} ApxTraitTracker;
static ApxTraitTracker *gTracker;

static void trackBegin(ApxTraitTracker *t, UIView *view, int pass) {
  t->active = apx_is_main_thread();
  if (!t->active) return;
  t->view = view;
  t->pass = pass;
  t->sawCollection = t->sawSpecific = NO;
  t->last1 = t->last2 = nil;
  view->_traitMask[pass] = 0;
  if (view->_rare) [view->_rare removeObjectForKey:trackKey(pass)];
  t->prev = gTracker;
  gTracker = t;
}
static void trackEnd(ApxTraitTracker *t) {
  if (!t->active) return;
  gTracker = t->prev;
  if (t->sawCollection && !t->sawSpecific) t->view->_traitMask[t->pass] |= kTrackAny;
}
void ApxTraitsReadCollection(UITraitCollection *traits) {
  if (!gTracker || !traits || !apx_is_main_thread()) return;
  gTracker->sawCollection = YES;
  if (gTracker->last1 != traits && gTracker->last2 != traits) {
    gTracker->last2 = gTracker->last1;
    gTracker->last1 = traits;
  }
}
void ApxTraitDidReadBit(UITraitCollection *traits, int bit) {
  ApxTraitTracker *t = gTracker;
  if (!t || !t->sawCollection || (traits != t->last1 && traits != t->last2) || !apx_is_main_thread()) return;
  t->sawSpecific = YES;
  if (bit >= 0 && bit < 14) t->view->_traitMask[t->pass] |= (uint16_t)(1u << bit);
}
void ApxTraitDidReadIdentifier(UITraitCollection *traits, NSString *identifier) {
  ApxTraitTracker *t = gTracker;
  if (!t || !t->sawCollection || !identifier || (traits != t->last1 && traits != t->last2) || !apx_is_main_thread()) return;
  int bit = ApxTraitBitForIdentifier(identifier);
  if (bit >= 0) {
    ApxTraitDidReadBit(traits, bit);
    return;
  }
  t->sawSpecific = YES;
  UIView *v = t->view;
  NSString *key = trackKey(t->pass);
  NSMutableSet *set = v->_rare[key];
  if (!set) {
    if (!v->_rare) v->_rare = [NSMutableDictionary dictionary];
    v->_rare[key] = set = [NSMutableSet set];
  }
  [set addObject:identifier];
}
static BOOL trackedChanged(UIView *v, int pass, UITraitCollection *before, UITraitCollection *now) {
  uint16_t mask = v->_traitMask[pass];
  if (mask & kTrackAny) return YES;
  for (int b = 0; b < 14; b++) {
    if (!(mask & (1u << b))) continue;
    NSString *ident = ApxTraitIdentifierForBit(b);
    if (ident && [now _apxDiffers:before in:ident]) return YES;
  }
  NSSet<NSString *> *custom = v->_rare ? v->_rare[trackKey(pass)] : nil;
  for (NSString *ident in custom)
    if ([now _apxDiffers:before in:ident]) return YES;
  return NO;
}
@interface ApxConstraintTrack : NSObject {
 @package
  ApxTraitTracker tracker;
  UITraitCollection *savedTraits;
}
@end
@implementation ApxConstraintTrack
@end
void *apx_track_constraints_begin(UIView *view) {
  if (!apx_is_main_thread()) return NULL;
  ApxConstraintTrack *tok = [ApxConstraintTrack new];
  tok->savedTraits = ApxSwapTraits(ApxTraitsOfView(view));
  trackBegin(&tok->tracker, view, kTrackConstraints);
  return (__bridge_retained void *)tok;
}
void apx_track_constraints_end(void *token) {
  if (!token) return;
  ApxConstraintTrack *tok = (__bridge_transfer ApxConstraintTrack *)token;
  trackEnd(&tok->tracker);
  ApxSwapTraits(tok->savedTraits);
}
static UITraitCollection *overridesAt(UIView *v, BOOL own) {
  UITraitCollection *t = v->_controller ? apx_vc_override_traits(v->_controller) : nil;
  if ([v isKindOfClass:[UIWindow class]]) t = ApxMergedTraits(ApxOverridesOf([(UIWindow *)v windowScene]), t);
  return v->_rare && own ? ApxMergedTraits(t, ApxOverridesOf(v)) : t;
}
static UITraitCollection *traitsFrom(UIView *view, BOOL own) {
  BOOL above = NO;
  UIUserInterfaceStyle style = UIUserInterfaceStyleUnspecified;
  UITraitEnvironmentLayoutDirection direction = UITraitEnvironmentLayoutDirectionUnspecified;
  UITraitCollection *more = nil;  // the overrides; the innermost wins
  for (UIView *v = view; v; v = v->_superview) {
    if (!style) style = (own || v != view ? v->_overrideStyle : 0) ?: v->_controller ? v->_controller.overrideUserInterfaceStyle : 0;
    if (v->_direction && direction == UITraitEnvironmentLayoutDirectionUnspecified) direction = v->_direction - 1;
    above = above || v->_elevated;
    if (style && !apx_vc_overrides_traits && (above || !gElevated) && (!gDirections || direction != UITraitEnvironmentLayoutDirectionUnspecified))
      break;
    UITraitCollection *t = apx_vc_overrides_traits ? overridesAt(v, own || v != view) : nil;
    if (!t) continue;
    if (!style) style = t.userInterfaceStyle;
    if (direction == UITraitEnvironmentLayoutDirectionUnspecified) direction = t.layoutDirection;
    more = more ? [UITraitCollection traitCollectionWithTraitsFromCollections:@[ t, more ]] : t;
  }
  UITraitCollection *base = ApxTraitsWithStyle(style);
  if (!more) return above ? elevated(withDirection(base, direction)) : withDirection(base, direction);
  static UITraitCollection *from, *with, *made;  // the last one, for the many views of one controller
  if (from != base || (with != more && ![with isEqual:more])) {
    from = base, with = more;
    made = [[UITraitCollection traitCollectionWithTraitsFromCollections:@[ base, more ]]
        traitCollectionByModifyingTraits:^(id<UIMutableTraits> m) { m.userInterfaceStyle = base.userInterfaceStyle; }];
  }
  UITraitCollection *all = withDirection(made, direction);
  return above && more.userInterfaceLevel == UIUserInterfaceLevelUnspecified ? elevated(all) : all;
}
UITraitCollection *ApxTraitsOfView(UIView *view) { return traitsFrom(view, YES); }
// The direction stays: SwiftUI gives a controller's view the one that the controller is to have.
UITraitCollection *ApxTraitsAround(UIView *view) { return traitsFrom(view, NO); }
void ApxViewSetDirection(UIView *v, UITraitEnvironmentLayoutDirection d) {
  if (v->_direction == d + 1) return;
  BOOL same = v.traitCollection.layoutDirection == d;
  v->_direction = (char)(d + 1);
  gDirections = YES;
  if (!same) [v _apxTraitsChanged:ApxMainTraits()];
}

// ---- Autoresizing, one axis: what is flexible shares the change in proportion to its size ----
static void resizeAxis(double *origin, double *size, double before, double after, BOOL low, BOOL middle, BOOL high) {
  double change = after - before, a = *origin, b = *size, c = before - a - b;
  int n = low + middle + high;
  if (!n || change == 0) return;
  double total = (low ? a : 0) + (middle ? b : 0) + (high ? c : 0);
  if (n == 1 || total <= 0) {
    if (low) *origin += change / n;
    if (middle) *size += change / n;
  } else {
    if (low) *origin += change * a / total;
    if (middle) *size += change * b / total;
  }
  if (*size < 0) *size = 0;
}
void ApxAutoresize(UIView *v, CGSize before, CGSize after) {
  UIViewAutoresizing m = v->_autoresizing;
  if (!m || !v.translatesAutoresizingMaskIntoConstraints) return;
  CALayer *l = v->_layer;
  CGRect b = l->_v.bounds;
  CGPoint p = l->_v.position, a = l->_v.anchorPoint;
  CGRect f = CGRectMake(p.x - a.x * b.size.width, p.y - a.y * b.size.height, b.size.width, b.size.height), g = f;
  resizeAxis(&g.origin.x, &g.size.width, before.width, after.width, (m & UIViewAutoresizingFlexibleLeftMargin) != 0,
             (m & UIViewAutoresizingFlexibleWidth) != 0, (m & UIViewAutoresizingFlexibleRightMargin) != 0);
  resizeAxis(&g.origin.y, &g.size.height, before.height, after.height, (m & UIViewAutoresizingFlexibleTopMargin) != 0,
             (m & UIViewAutoresizingFlexibleHeight) != 0, (m & UIViewAutoresizingFlexibleBottomMargin) != 0);
  if (CGRectEqualToRect(f, g)) return;
  if (!l->_v.hasTransform) {
    v.frame = g;
    return;
  }
  v.bounds = CGRectMake(b.origin.x, b.origin.y, g.size.width, g.size.height);
  v.center = CGPointMake(g.origin.x + a.x * g.size.width, g.origin.y + a.y * g.size.height);
}

static BOOL noInsets(UIEdgeInsets i) { return i.top == 0 && i.left == 0 && i.bottom == 0 && i.right == 0; }
// The view whose safe area counts for what is in `up`: not that of one which SwiftUI only put around a view (ApxViewPassSafeArea).
static UIView *safeAreaSource(UIView *up) {
  while (up->_safeAreaPasses && up->_superview) up = up->_superview;
  return up;
}
static BOOL hasSafeArea(UIView *v, UIView *up) {
  return v->_controller || !noInsets(v->_safeArea) || !noInsets(safeAreaSource(up)->_safeArea);
}
void ApxViewPassSafeArea(UIView *v) { v->_safeAreaPasses = 1; }

// Any change of a view's bounds, position or transform, however it was made.
void ApxViewLayerGeometryChanged(id object, CALayer *layer, CGRect old, BOOL boundsChanged) {
  UIView *v = object;
  if (v->_layer != layer) return;  // a layer of its own making, whose delegate it is
  CGSize now = v->_layer->_v.bounds.size;
  BOOL resized = boundsChanged && !CGSizeEqualToSize(old.size, now);
  if (resized && v->_resizesSubviews && v->_subviews.count) {
    for (UIView *s in [v->_subviews copy]) ApxAutoresize(s, old.size, now);
  }
  apx_layout_geometry_changed(v);
  ApxCornersMoved(v, resized);
  UIView *up = v->_superview;
  if (!up) return;
  if (hasSafeArea(v, up)) [v _apxSafeAreaFromParent];
  if (resized && !noInsets(v->_safeArea) && !v->_safeAreaPasses) {
    for (UIView *s in [v->_subviews copy]) [s _apxSafeAreaFromParent];
  }
}

void ApxViewLayerRounded(id object, CALayer *layer) {
  if (((UIView *)object)->_layer == layer) ApxCornersOfLayer(object);
}

const CGFloat UIViewNoIntrinsicMetric = -1;
@implementation UIView
+ (Class)layerClass {
  return [CALayer class];
}
- (instancetype)init {
  return [self initWithFrame:CGRectZero];
}
- (void)_apxStart {
  _interaction = _resizesSubviews = _clearsContext = 1;
  _told = ApxMainTraits();
  _margins = UIEdgeInsetsMake(8, 8, 8, 8);
  _layer = [[[[self class] layerClass] alloc] init];
  _layer->_v.contentsScale = _layer->_v.rasterizationScale = [UIScreen mainScreen].scale;
  _layer->_v.opaque = 1;
  _layer.delegate = self;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super init])) {
    [self _apxStart];
    if (!CGRectEqualToRect(frame, CGRectZero)) _layer.frame = frame;
    if (ApxViewClassDraws([self class])) [_layer setNeedsDisplay];
  }
  return self;
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) {
    [self _apxStart];
    apx_nib_decode_view(self, coder);
    if (ApxViewClassDraws([self class])) [_layer setNeedsDisplay];
  }
  return self;
}
#pragma clang diagnostic pop
- (void)encodeWithCoder:(NSCoder *)coder { apx_encode_view(self, coder); }
- (void)dealloc {
  for (UIView *s in [_subviews copy]) {
    // Views that watch the one they are in, or have a timer, end that here: it still is their superview.
    if (s->_superview == self) [s willMoveToSuperview:nil];
    if (s->_superview != self) continue;
    s->_superview = nil;
    if (s->_window) [s _apxSetWindow:nil];
  }
  for (UIGestureRecognizer *g in _gestureRecognizers) g->_view = nil;
  _layer.delegate = nil;
}
- (UIResponder *)nextResponder {
  return _controller ?: _superview;
}
- (CALayer *)layer {
  return _layer;
}
- (BOOL)_apxDrawsLayer {
  return ApxViewClassDraws(object_getClass(self));
}

// ---- Geometry ----
- (CGRect)frame {
  return _layer.frame;
}
- (void)setFrame:(CGRect)f {
  _layer.frame = f;
}
- (CGRect)bounds {
  return _layer->_v.bounds;
}
- (void)setBounds:(CGRect)b {
  _layer.bounds = b;
}
- (CGPoint)center {
  return _layer->_v.position;
}
- (void)setCenter:(CGPoint)c {
  _layer.position = c;
}
- (CGAffineTransform)transform {
  return _layer.affineTransform;
}
- (void)setTransform:(CGAffineTransform)t {
  _layer.affineTransform = t;
}
- (CATransform3D)transform3D {
  return _layer.transform;
}
- (void)setTransform3D:(CATransform3D)t {
  _layer.transform = t;
}
- (CGPoint)anchorPoint {
  return _layer.anchorPoint;
}
- (void)setAnchorPoint:(CGPoint)p {
  _layer.anchorPoint = p;
}
- (CGFloat)contentScaleFactor {
  return _layer.contentsScale;
}
- (void)setContentScaleFactor:(CGFloat)scale {
  _layer.contentsScale = scale;
}
- (BOOL)isMultipleTouchEnabled {
  return _multiTouch;
}
- (void)setMultipleTouchEnabled:(BOOL)on {
  _multiTouch = on;
}
- (BOOL)isExclusiveTouch {
  return _exclusive;
}
- (void)setExclusiveTouch:(BOOL)on {
  _exclusive = on;
}
- (BOOL)isUserInteractionEnabled {
  return _interaction;
}
- (void)setUserInteractionEnabled:(BOOL)on {
  _interaction = on;
}
- (NSInteger)tag {
  return _tag;
}
- (void)setTag:(NSInteger)tag {
  _tag = tag;
}
- (BOOL)autoresizesSubviews {
  return _resizesSubviews;
}
- (void)setAutoresizesSubviews:(BOOL)on {
  _resizesSubviews = on;
}
- (UIViewAutoresizing)autoresizingMask {
  return _autoresizing;
}
- (void)setAutoresizingMask:(UIViewAutoresizing)mask {
  if (_autoresizing == mask) return;
  _autoresizing = mask;
  apx_layout_geometry_changed(self);
}
- (CGSize)sizeThatFits:(CGSize)size {
  return _layer->_v.bounds.size;
}
- (void)sizeToFit {
  CGSize now = _layer->_v.bounds.size, s = [self sizeThatFits:now];
  if (CGSizeEqualToSize(now, s)) return;
  // The top left corner stays.
  CGPoint a = _layer->_v.anchorPoint, c = self.center;
  self.bounds = (CGRect){self.bounds.origin, s};
  self.center = CGPointMake(c.x + (s.width - now.width) * a.x, c.y + (s.height - now.height) * a.y);
}
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
  return CGRectContainsPoint(_layer->_v.bounds, p);
}
// A view that a block animation moves takes no touches, unless the animation allows it.
static BOOL animationBlocksTouches(CALayer *l) {
  for (ApxAnimRecord *r in l->_anims) {
    if (r->_anim->_apxDone && !r->_anim->_apxTouchThrough && !r->_over) return YES;
  }
  return NO;
}
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
  if (!_interaction || _layer->_v.hidden || _layer->_v.opacity < 0.01) return nil;
  if (_layer->_anims.count && animationBlocksTouches(_layer)) return nil;
  if (![self pointInside:p withEvent:event]) return nil;
  if (_subviews.count) {
    for (UIView *s in [[_subviews copy] reverseObjectEnumerator]) {
      UIView *hit = [s hitTest:[s convertPoint:p fromView:self] withEvent:event];
      if (hit) return hit;
    }
  }
  return self;
}

static CALayer *spaceLayer(UIView *self, UIView *other) {
  if (other) return other->_layer;
  return self->_window ? ((UIView *)self->_window)->_layer : ApxLayerRoot(self->_layer);
}
- (CGPoint)convertPoint:(CGPoint)p toView:(UIView *)view {
  return [_layer convertPoint:p toLayer:spaceLayer(self, view)];
}
- (CGPoint)convertPoint:(CGPoint)p fromView:(UIView *)view {
  return [_layer convertPoint:p fromLayer:spaceLayer(self, view)];
}
- (CGRect)convertRect:(CGRect)r toView:(UIView *)view {
  return [_layer convertRect:r toLayer:spaceLayer(self, view)];
}
- (CGRect)convertRect:(CGRect)r fromView:(UIView *)view {
  return [_layer convertRect:r fromLayer:spaceLayer(self, view)];
}
static BOOL isScreen(id space) { return space == [UIScreen mainScreen].coordinateSpace; }
// Views without a window have no place on the screen: their root counts as it.
static CGRect screenRect(UIView *v, CGRect r) {
  UIView *w = v->_window ?: nil;
  r = [v convertRect:r toView:nil];
  return w ? CGRectOffset(r, w.frame.origin.x - w.bounds.origin.x, w.frame.origin.y - w.bounds.origin.y) : r;
}
static CGRect fromScreen(UIView *v, CGRect r) {
  UIView *w = v->_window ?: nil;
  if (w) r = CGRectOffset(r, w.bounds.origin.x - w.frame.origin.x, w.bounds.origin.y - w.frame.origin.y);
  return [v convertRect:r fromView:nil];
}
- (CGRect)convertRect:(CGRect)r toCoordinateSpace:(id<UICoordinateSpace>)space {
  if ([(id)space isKindOfClass:[UIView class]]) return [self convertRect:r toView:(UIView *)space];
  if (isScreen(space) || !space) return screenRect(self, r);
  return [space convertRect:r fromCoordinateSpace:self];
}
- (CGRect)convertRect:(CGRect)r fromCoordinateSpace:(id<UICoordinateSpace>)space {
  if ([(id)space isKindOfClass:[UIView class]]) return [self convertRect:r fromView:(UIView *)space];
  if (isScreen(space) || !space) return fromScreen(self, r);
  return [space convertRect:r toCoordinateSpace:self];
}
- (CGPoint)convertPoint:(CGPoint)p toCoordinateSpace:(id<UICoordinateSpace>)space {
  return [self convertRect:(CGRect){p, CGSizeZero} toCoordinateSpace:space].origin;
}
- (CGPoint)convertPoint:(CGPoint)p fromCoordinateSpace:(id<UICoordinateSpace>)space {
  return [self convertRect:(CGRect){p, CGSizeZero} fromCoordinateSpace:space].origin;
}

// ---- Tree ----
- (UIView *)superview {
  return _superview;
}
- (NSArray<UIView *> *)subviews {
  return _subviews ? [_subviews copy] : @[];
}
- (UIWindow *)window {
  return _window;
}
- (void)didAddSubview:(UIView *)view {
}
- (void)willRemoveSubview:(UIView *)view {
}
- (void)willMoveToSuperview:(UIView *)view {
}
- (void)didMoveToSuperview {
}
- (void)willMoveToWindow:(UIWindow *)window {
}
- (void)didMoveToWindow {
}
static void willMoveTree(UIView *v, UIWindow *w) {
  apx_view_will_move_to_window(v, w);
  [v willMoveToWindow:w];
  for (UIView *s in [v->_subviews copy]) {
    if (s->_superview == v) willMoveTree(s, w);
  }
}
static void assignWindow(UIView *v, UIWindow *w) {
  v->_window = w;
  for (UIView *s in v->_subviews) assignWindow(s, w);
}
static BOOL traitsVary(void) { return apx_vc_overrides_traits || ApxStylesVary || gDirections || gElevated; }
static void didMoveTree(UIView *v, UIWindow *w) {
  if (v->_window != w) return;
  if (w) {
    UITraitCollection *now = ApxTraitsOfView(v);
    if (now != v->_told || (v->_shownStyle && now.userInterfaceStyle != v->_shownStyle) || (v->_controller && traitsVary()))
      [v _apxOwnTraitsChanged:v->_told];
  }
  apx_view_did_move_to_window(v);
  [v didMoveToWindow];
  for (UIView *s in [v->_subviews copy]) {
    if (s->_superview == v) didMoveTree(s, w);
  }
}
// The view of a tree that has just come into a window and was the last to ask for becoming first responder before. What
// they asked is answered with that: when the tree leaves and comes again, nobody has asked.
static void lastToAsk(UIView *v, UIView **last, NSUInteger *when) {
  if (v->_askedForFirst > *when) *last = v, *when = v->_askedForFirst;
  v->_askedForFirst = 0;
  for (UIView *s in v->_subviews) lastToAsk(s, last, when);
}
- (void)_apxSetWindow:(UIWindow *)w {  // a window's own subtree
  assignWindow(self, w);
}
static UIWindow *windowFor(UIView *v) { return [v isKindOfClass:[UIWindow class]] ? (UIWindow *)v : v->_window; }

// The keyboard goes with the view that has it, with the view of a controller that has it, and with that of a controller
// whose accessory view has it.
static void releaseFirstResponder(UIView *v) {
  UIWindow *w = v->_window;
  UIResponder *r = w ? w->_firstResponder : nil;
  for (UIResponder *x = apx_accessory_owner(r) ?: r; x; x = x.nextResponder) {
    if (x != v && (!v->_controller || x != v->_controller)) continue;
    [r resignFirstResponder];
    if (w->_firstResponder == r) {
      w->_firstResponder = nil;
      apx_first_responder_changed(r, nil);
    }
    return;
  }
}

- (void)_apxInsert:(UIView *)view at:(NSUInteger)index {
  if (!view) return;
  if (view == self) {
    [NSException raise:NSInvalidArgumentException format:@"Can't add self as subview"];
  }
  for (UIView *p = _superview; p; p = p->_superview) {
    if (p == view) {
      [NSException raise:NSInvalidArgumentException format:@"Can't add %@ below its own subview %@", view, self];
    }
  }
  UIView *old = view->_superview;
  if (!_subviews) _subviews = [NSMutableArray array];
  if (old == self) {
    NSUInteger now = [_subviews indexOfObjectIdenticalTo:view];
    if (now < index) index--;
    index = MIN(index, _subviews.count - 1);
    if (now == index) return;
    [_subviews removeObjectAtIndex:now];
    [_subviews insertObject:view atIndex:index];
    [self _apxPlaceLayerOf:view at:index];
    return;
  }
  UIWindow *from = view->_window, *to = windowFor(self);
  UIColor *tint = view->_tintColor ? nil : view.tintColor;
  if (from != to && from) releaseFirstResponder(view);
  if (old) [old willRemoveSubview:view];
  if (from != to) willMoveTree(view, to);
  [view willMoveToSuperview:self];
  old = view->_superview;  // the app may have moved it meanwhile
  if (old) {
    apx_layout_will_remove(view);
    [old->_subviews removeObjectIdenticalTo:view];
  }
  index = MIN(index, _subviews.count);
  [_subviews insertObject:view atIndex:index];
  view->_superview = self;
  if (from != to) assignWindow(view, to);
  [self _apxPlaceLayerOf:view at:index];
  apx_layout_did_add(view);
  ApxCornersMoved(view, NO);
  if (hasSafeArea(view, self)) [view _apxSafeAreaFromParent];
  if (view->_preservesMargins) apx_layout_insets_changed(view);
  if (tint && ![tint isEqual:view.tintColor]) [view _apxTintChanged];
  if (from != to) didMoveTree(view, to);
  else if (to) {
    if (traitsVary()) [view _apxTraitsMoved];
    if (view->_window == to && view->_controller) apx_view_did_move_in_window(view);
  }
  [view didMoveToSuperview];
  if (view->_superview == self) [self didAddSubview:view];
  if (from != to && to && view->_window == to) {
    UIView *asked = nil;
    NSUInteger when = 0;
    lastToAsk(view, &asked, &when);
    [asked becomeFirstResponder];
  }
}
- (void)_apxPlaceLayerOf:(UIView *)view at:(NSUInteger)index {
  if (index + 1 < _subviews.count) [_layer insertSublayer:view->_layer below:_subviews[index + 1]->_layer];
  else [_layer addSublayer:view->_layer];
}
- (void)removeFromSuperview {
  UIView *up = _superview, *keep = self;
  if (!up) return;
  UIWindow *from = _window;
  if (from) releaseFirstResponder(self);
  [up willRemoveSubview:self];
  if (from) willMoveTree(self, nil);
  [self willMoveToSuperview:nil];
  up = _superview;
  if (!up) return;
  apx_layout_will_remove(self);
  [up->_subviews removeObjectIdenticalTo:keep];
  _superview = nil;
  if (from) assignWindow(self, nil);
  [_layer removeFromSuperlayer];
  ApxCornersMoved(self, NO);
  if (from) didMoveTree(self, nil);
  [keep didMoveToSuperview];
}
- (void)addSubview:(UIView *)view {
  [self _apxInsert:view at:_subviews.count];
}
- (void)insertSubview:(UIView *)view atIndex:(NSInteger)index {
  [self _apxInsert:view at:index < 0 ? 0 : (NSUInteger)index];
}
- (void)insertSubview:(UIView *)view belowSubview:(UIView *)sibling {
  if (view == sibling) return;
  NSUInteger i = sibling && _subviews ? [_subviews indexOfObjectIdenticalTo:sibling] : NSNotFound;
  [self _apxInsert:view at:i == NSNotFound ? _subviews.count : i];
}
- (void)insertSubview:(UIView *)view aboveSubview:(UIView *)sibling {
  if (view == sibling) return;
  NSUInteger i = sibling && _subviews ? [_subviews indexOfObjectIdenticalTo:sibling] : NSNotFound;
  [self _apxInsert:view at:i == NSNotFound ? _subviews.count : i + 1];
}
- (void)exchangeSubviewAtIndex:(NSInteger)a withSubviewAtIndex:(NSInteger)b {
  NSInteger n = _subviews.count;
  if (a == b || a < 0 || b < 0 || a >= n || b >= n) return;
  NSInteger low = MIN(a, b), high = MAX(a, b);
  UIView *x = _subviews[low], *y = _subviews[high];
  [self _apxInsert:y at:low];
  [self _apxInsert:x at:high + 1];
}
- (void)bringSubviewToFront:(UIView *)view {
  if (view && view->_superview == self) [self _apxInsert:view at:_subviews.count];
}
- (void)sendSubviewToBack:(UIView *)view {
  if (!view || view->_superview != self) return;
  [self _apxInsert:view at:0];
}
- (BOOL)isDescendantOfView:(UIView *)view {
  for (UIView *v = self; v; v = v->_superview) {
    if (v == view) return YES;
  }
  return NO;
}
- (UIView *)viewWithTag:(NSInteger)tag {
  if (_tag == tag) return self;
  for (UIView *s in _subviews) {
    UIView *v = [s viewWithTag:tag];
    if (v) return v;
  }
  return nil;
}

// ---- Layout ----
- (void)setNeedsLayout {
  [_layer setNeedsLayout];
}
- (void)layoutIfNeeded {
  apx_layout_prepare(self);
  [_layer layoutIfNeeded];
}
- (void)layoutSubviews {
  apx_layout_subviews(self);
}
- (void)layoutSublayersOfLayer:(CALayer *)layer {
  if (layer != _layer) return;
  UIViewController *vc = _controller;
  UITraitCollection *before = ApxSwapTraits(ApxTraitsOfView(self));
  ApxTraitTracker track;
  trackBegin(&track, self, kTrackLayout);
  @try {
    [vc viewWillLayoutSubviews];
    [self layoutSubviews];
    [vc viewDidLayoutSubviews];
  } @finally {
    trackEnd(&track);
    ApxSwapTraits(before);
  }
}

// ---- Safe area and margins ----
- (UIEdgeInsets)safeAreaInsets {
  return _safeArea;
}
- (void)safeAreaInsetsDidChange {
}
- (UIEdgeInsets)_apxInheritedSafeArea {
  if (!_superview) return UIEdgeInsetsZero;
  UIView *up = safeAreaSource(_superview);
  UIEdgeInsets s =
      [up isKindOfClass:[UIScrollView class]] ? [(UIScrollView *)up _apxSafeAreaLeftForContent] : up->_safeArea;
  if (noInsets(s)) return s;
  CGRect f = self.frame, b = up->_layer->_v.bounds;
  for (UIView *v = _superview; v != up; v = v->_superview) {
    CGPoint at = v.frame.origin, zero = v->_layer->_v.bounds.origin;
    f.origin.x += at.x - zero.x, f.origin.y += at.y - zero.y;
  }
  // A view that is wholly outside may be on its way in, as a sheet that begins below the screen: it has what covers it
  // where it comes in, and not all of the way there.
  if (CGRectGetMinY(f) >= CGRectGetMaxY(b)) f.origin.y = CGRectGetMaxY(b) - f.size.height;
  else if (CGRectGetMaxY(f) <= CGRectGetMinY(b)) f.origin.y = CGRectGetMinY(b);
  if (CGRectGetMinX(f) >= CGRectGetMaxX(b)) f.origin.x = CGRectGetMaxX(b) - f.size.width;
  else if (CGRectGetMaxX(f) <= CGRectGetMinX(b)) f.origin.x = CGRectGetMinX(b);
  // Only what is covered counts, and what covers the superview ends at its edge: a view that reaches past it has no more
  // than the superview. One that is sized by what is in its safe area would grow for ever otherwise.
  return UIEdgeInsetsMake(fmax(0, s.top - fmax(0, CGRectGetMinY(f) - CGRectGetMinY(b))),
                          fmax(0, s.left - fmax(0, CGRectGetMinX(f) - CGRectGetMinX(b))),
                          fmax(0, s.bottom - fmax(0, CGRectGetMaxY(b) - CGRectGetMaxY(f))),
                          fmax(0, s.right - fmax(0, CGRectGetMaxX(b) - CGRectGetMaxX(f))));
}
- (void)_apxSafeAreaFromParent {
  UIEdgeInsets now = [self _apxInheritedSafeArea];
  if (_controller) now = apx_vc_safe_area(_controller, now);
  if (UIEdgeInsetsEqualToEdgeInsets(now, _safeArea)) {
    // It can stay as it is while what is in it reaches further.
    if (_safeAreaPasses) {
      for (UIView *s in [_subviews copy]) [s _apxSafeAreaFromParent];
    }
    return;
  }
  _safeArea = now;
  [self safeAreaInsetsDidChange];
  [_controller viewSafeAreaInsetsDidChange];
  if (_controller && !noInsets(now)) apx_vc_find_content(_controller);
  if (!_ignoreSafeAreaInMargins) [self layoutMarginsDidChange];
  apx_layout_insets_changed(self);
  [self setNeedsLayout];
  for (UIView *s in [_subviews copy]) [s _apxSafeAreaFromParent];
}
- (void)_apxInvalidateSafeArea {
  [self _apxSafeAreaFromParent];
  for (UIView *s in [_subviews copy]) [s _apxSafeAreaFromParent];
}
- (BOOL)_apxRightToLeft {
  return self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}
- (UIEdgeInsets)layoutMargins {
  UIEdgeInsets m = _margins;
  if (_controller && !_marginsSet) {  // a controller's view has the system's minimum margins
    double side = [UIScreen mainScreen].bounds.size.width >= 414 ? 20 : 16;
    m = UIEdgeInsetsMake(0, side, 0, side);
  } else if (_marginsAreDirectional && [self _apxRightToLeft]) {
    m = UIEdgeInsetsMake(m.top, m.right, m.bottom, m.left);
  }
  if (!_ignoreSafeAreaInMargins) {
    m.top += _safeArea.top;
    m.left += _safeArea.left;
    m.bottom += _safeArea.bottom;
    m.right += _safeArea.right;
  }
  if (_preservesMargins && _superview) {
    UIEdgeInsets s = _superview.layoutMargins;
    CGRect f = self.frame, b = _superview.bounds;
    // A constrained child can still have its old frame while the parent is being
    // fitted. Overhang is not a margin: feeding it back into the next fit makes
    // the child demand the old size again and can collapse a nested stack.
    m.top = fmax(m.top, s.top - fmax(0, CGRectGetMinY(f) - CGRectGetMinY(b)));
    m.left = fmax(m.left, s.left - fmax(0, CGRectGetMinX(f) - CGRectGetMinX(b)));
    m.bottom = fmax(m.bottom, s.bottom - fmax(0, CGRectGetMaxY(b) - CGRectGetMaxY(f)));
    m.right = fmax(m.right, s.right - fmax(0, CGRectGetMaxX(b) - CGRectGetMaxX(f)));
  }
  return m;
}
- (void)_apxMarginsChanged {
  [self layoutMarginsDidChange];
  apx_layout_insets_changed(self);
  [self setNeedsLayout];
  for (UIView *s in [_subviews copy]) {
    if (s->_preservesMargins) [s _apxMarginsChanged];
  }
}
- (void)setLayoutMargins:(UIEdgeInsets)m {
  if (_marginsSet && !_marginsAreDirectional && UIEdgeInsetsEqualToEdgeInsets(m, _margins)) return;
  _margins = m;
  _marginsSet = 1;
  _marginsAreDirectional = 0;
  [self _apxMarginsChanged];
}
- (NSDirectionalEdgeInsets)directionalLayoutMargins {
  UIEdgeInsets m = self.layoutMargins;
  BOOL rtl = [self _apxRightToLeft];
  return NSDirectionalEdgeInsetsMake(m.top, rtl ? m.right : m.left, m.bottom, rtl ? m.left : m.right);
}
- (void)setDirectionalLayoutMargins:(NSDirectionalEdgeInsets)m {
  _margins = UIEdgeInsetsMake(m.top, m.leading, m.bottom, m.trailing);
  _marginsSet = _marginsAreDirectional = 1;
  [self _apxMarginsChanged];
}
- (void)_apxChangeMargins:(NSDirectionalEdgeInsets)old to:(NSDirectionalEdgeInsets)m {
  UIEdgeInsets was = UIEdgeInsetsMake(old.top, old.leading, old.bottom, old.trailing);
  if (_marginsSet && !(_marginsAreDirectional && UIEdgeInsetsEqualToEdgeInsets(_margins, was))) return;
  if (!_marginsSet || !NSDirectionalEdgeInsetsEqualToDirectionalEdgeInsets(old, m)) self.directionalLayoutMargins = m;
}
- (BOOL)preservesSuperviewLayoutMargins {
  return _preservesMargins;
}
- (void)setPreservesSuperviewLayoutMargins:(BOOL)on {
  if (_preservesMargins == on) return;
  _preservesMargins = on;
  [self _apxMarginsChanged];
}
- (BOOL)insetsLayoutMarginsFromSafeArea {
  return !_ignoreSafeAreaInMargins;
}
- (void)setInsetsLayoutMarginsFromSafeArea:(BOOL)on {
  if (_ignoreSafeAreaInMargins == !on) return;
  _ignoreSafeAreaInMargins = !on;
  [self _apxMarginsChanged];
}
- (void)layoutMarginsDidChange {
}
- (id)_apxLayout {
  return _apxLayoutState;
}
- (void)set_apxLayout:(id)state {
  _apxLayoutState = state;
}
- (UIViewController *)_apxViewController {
  return _controller;
}
- (void)set_apxViewController:(UIViewController *)vc {
  _controller = vc;
}

// ---- Appearance ----
- (void)drawRect:(CGRect)rect {
}
- (void)drawLayer:(CALayer *)layer inContext:(CGContextRef)ctx {
  if (layer != _layer) return;
  UIGraphicsPushContext(ctx);
  UITraitCollection *before = ApxSwapTraits(ApxTraitsOfView(self));
  ApxTraitTracker track;
  trackBegin(&track, self, kTrackDraw);
  @try {
    [self drawRect:_layer->_v.bounds];
  } @finally {
    trackEnd(&track);
    ApxSwapTraits(before);
    UIGraphicsPopContext();
  }
}
- (void)setNeedsDisplay {
  if (ApxLayerHasDrawing(_layer)) [_layer setNeedsDisplay];
}
- (void)setNeedsDisplayInRect:(CGRect)rect {
  [self setNeedsDisplay];
}
- (BOOL)clipsToBounds {
  return _layer->_v.masksToBounds;
}
- (void)setClipsToBounds:(BOOL)on {
  _layer.masksToBounds = on;
}
- (void)_apxResolveColors {
  UITraitCollection *t = ApxTraitsOfView(self);
  _shownStyle = t.userInterfaceStyle;
  if (_backgroundColor) _layer.backgroundColor = [_backgroundColor resolvedColorWithTraitCollection:t].CGColor;
}
- (UIColor *)backgroundColor {
  CGColorRef shown = _layer->_backgroundColor;
  if (_backgroundColor) {
    CGColorRef own = [_backgroundColor resolvedColorWithTraitCollection:ApxTraitsOfView(self)].CGColor;
    if (shown == own || (shown && own && CGColorEqualToColor(shown, own))) return _backgroundColor;
  }
  return shown ? [UIColor colorWithCGColor:shown] : nil;  // set on the layer
}
- (void)setBackgroundColor:(UIColor *)color {
  _backgroundColor = [color copy];
  if (color) [self _apxResolveColors];
  else _layer.backgroundColor = NULL;
}
- (CGFloat)alpha {
  return _layer->_v.opacity;
}
- (void)setAlpha:(CGFloat)a {
  _layer.opacity = fmin(1, fmax(0, a));
}
- (BOOL)isOpaque {
  return _layer->_v.opaque;
}
- (void)setOpaque:(BOOL)on {
  _layer.opaque = on;
}
- (BOOL)clearsContextBeforeDrawing {
  return _clearsContext;
}
- (void)setClearsContextBeforeDrawing:(BOOL)on {
  _clearsContext = on;
}
- (BOOL)isHidden {
  return _layer->_v.hidden;
}
- (void)setHidden:(BOOL)hidden {
  if (_layer->_v.hidden == hidden) return;
  _layer.hidden = hidden;
  apx_layout_hidden_changed(self);
}
- (UIViewContentMode)contentMode {
  return _contentMode;
}
- (void)setContentMode:(UIViewContentMode)mode {
  if (mode == _contentMode || mode < 0 || mode > UIViewContentModeBottomRight) return;
  _contentMode = mode;
  // Core Animation names the edges with y up.
  NSString *const gravity[] = {kCAGravityResize, kCAGravityResizeAspect, kCAGravityResizeAspectFill, kCAGravityResize,
                               kCAGravityCenter, kCAGravityBottom, kCAGravityTop, kCAGravityLeft, kCAGravityRight,
                               kCAGravityBottomLeft, kCAGravityBottomRight, kCAGravityTopLeft, kCAGravityTopRight};
  _layer.contentsGravity = gravity[mode];
  _layer.needsDisplayOnBoundsChange = mode == UIViewContentModeRedraw;
}
- (CGRect)contentStretch {
  return _layer.contentsCenter;
}
- (void)setContentStretch:(CGRect)r {
  _layer.contentsCenter = r;
}

// Things few views have.
- (id)_apxRare:(NSString *)key {
  return _rare[key];
}
- (void)_apxSetRare:(id)value for:(NSString *)key {
  if (!_rare) {
    if (!value) return;
    _rare = [NSMutableDictionary dictionary];
  }
  _rare[key] = value;
}
- (UIView *)maskView {
  return [self _apxRare:@"mask"];
}
- (void)setMaskView:(UIView *)mask {
  [self _apxSetRare:mask for:@"mask"];
  if (!mask) {
    _layer.mask = nil;
    return;
  }
  if (mask->_superview) [mask removeFromSuperview];
  _layer.mask = mask->_layer;
}
- (UIColor *)tintColor {
  UIColor *c = nil;
  for (UIView *v = self; v && !c; v = v->_superview) c = v->_tintColor;
  if (!c) c = [UIColor systemBlueColor];
  if (self.tintAdjustmentMode != UIViewTintAdjustmentModeDimmed) return c;
  CGFloat w = 0.5, r, g, b, a = 1;
  if ([c getRed:&r green:&g blue:&b alpha:&a]) w = 0.299 * r + 0.587 * g + 0.114 * b;
  return [UIColor colorWithWhite:w alpha:a * 0.8];
}
- (void)setTintColor:(UIColor *)color {
  if (color == _tintColor || [color isEqual:_tintColor]) return;
  _tintColor = color;
  [self _apxTintChanged];
}
- (void)_apxTintChanged {
  [self tintColorDidChange];
  for (UIView *s in [_subviews copy]) {
    if (!s->_tintColor) [s _apxTintChanged];
  }
}
- (void)tintColorDidChange {
}
- (UIViewTintAdjustmentMode)tintAdjustmentMode {
  for (UIView *v = self; v; v = v->_superview) {
    if (v->_tintMode != UIViewTintAdjustmentModeAutomatic) return v->_tintMode;
  }
  return UIViewTintAdjustmentModeNormal;
}
- (void)setTintAdjustmentMode:(UIViewTintAdjustmentMode)mode {
  if (mode == _tintMode) return;
  UIViewTintAdjustmentMode before = self.tintAdjustmentMode;
  _tintMode = mode;
  if (self.tintAdjustmentMode != before) [self _apxTintChanged];
}
- (UISemanticContentAttribute)semanticContentAttribute {
  return _semantic;
}
- (void)setSemanticContentAttribute:(UISemanticContentAttribute)attribute {
  if (attribute == _semantic) return;
  _semantic = attribute;
  apx_layout_direction_changed(self);  // its constraints are worked out from the other side
  [self setNeedsLayout];
}
+ (UIUserInterfaceLayoutDirection)userInterfaceLayoutDirectionForSemanticContentAttribute:
    (UISemanticContentAttribute)a {
  UIUserInterfaceLayoutDirection d = ApxMainTraits().layoutDirection == UITraitEnvironmentLayoutDirectionRightToLeft
                                         ? UIUserInterfaceLayoutDirectionRightToLeft
                                         : UIUserInterfaceLayoutDirectionLeftToRight;
  return [self userInterfaceLayoutDirectionForSemanticContentAttribute:a relativeToLayoutDirection:d];
}
+ (UIUserInterfaceLayoutDirection)
    userInterfaceLayoutDirectionForSemanticContentAttribute:(UISemanticContentAttribute)a
                                  relativeToLayoutDirection:(UIUserInterfaceLayoutDirection)direction {
  if (a == UISemanticContentAttributeUnspecified) return direction;
  return a == UISemanticContentAttributeForceRightToLeft ? UIUserInterfaceLayoutDirectionRightToLeft
                                                         : UIUserInterfaceLayoutDirectionLeftToRight;
}
- (UIUserInterfaceLayoutDirection)effectiveUserInterfaceLayoutDirection {
  if (_semantic != UISemanticContentAttributeUnspecified || !(gDirections || apx_vc_overrides_traits))
    return [UIView userInterfaceLayoutDirectionForSemanticContentAttribute:_semantic];
  return ApxTraitsOfView(self).layoutDirection == UITraitEnvironmentLayoutDirectionRightToLeft
             ? UIUserInterfaceLayoutDirectionRightToLeft
             : UIUserInterfaceLayoutDirectionLeftToRight;
}

// ---- Traits ----
- (UITraitCollection *)traitCollection {
  UITraitCollection *t = ApxTraitsOfView(self);
  ApxTraitsReadCollection(t);
  return t;
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
}
- (UIUserInterfaceStyle)overrideUserInterfaceStyle {
  return _overrideStyle;
}
- (void)setOverrideUserInterfaceStyle:(UIUserInterfaceStyle)style {
  if (style == _overrideStyle) return;
  _overrideStyle = style;
  ApxStylesVary = YES;
  [self _apxTraitsChanged:ApxMainTraits()];
  ApxCASetDirty();
}
// From outside to inside, each from what it was told last. A callback may set overrides, which are told at once: what comes after it looks
// at the traits anew.
- (void)_apxOwnTraitsChanged:(UITraitCollection *)previous {
  UITraitCollection *before = previous = _told ?: previous;
  if (_shownStyle && _shownStyle != previous.userInterfaceStyle) {
    UIUserInterfaceStyle style = _shownStyle;
    before = [previous traitCollectionByModifyingTraits:^(id<UIMutableTraits> t) { t.userInterfaceStyle = style; }];
  }
  UIViewController *vc = _controller;
  if (vc) {
    UIPresentationController *shown = apx_vc_shown_by(vc);
    if (shown) apx_presentation_tell_traits(shown, before);
    if (apx_vc_tell_traits(vc, before)) {
      UITraitCollection *vcNow = ApxTraitsAround(self);
      if (trackedChanged(self, kTrackLayout, before, vcNow)) [self setNeedsLayout];
      if (trackedChanged(self, kTrackConstraints, before, vcNow)) [self setNeedsUpdateConstraints];
    }
    if (_told != previous && _told) return;  // of all this by a callback's change
  }
  UITraitCollection *now = ApxTraitsOfView(self);
  _told = now;
  if (before == now || [before isEqual:now]) return;
  UITraitCollection *current = ApxSwapTraits(now);
  [self _apxResolveColors];
  BOOL colorDiff = [before hasDifferentColorAppearanceComparedToTraitCollection:now];
  if (colorDiff || trackedChanged(self, kTrackDraw, before, now) || !(_traitMask[kTrackDraw] || (_rare && _rare[trackKey(kTrackDraw)])))
    [self setNeedsDisplay];
  if (before.layoutDirection != now.layoutDirection) {
    apx_layout_direction_changed(self);
    [self setNeedsLayout];
  } else if (trackedChanged(self, kTrackLayout, before, now)) {
    [self setNeedsLayout];
  }
  if (trackedChanged(self, kTrackConstraints, before, now)) [self setNeedsUpdateConstraints];
  if (colorDiff) [self tintColorDidChange];
  [self traitCollectionDidChange:before];
  if (_rare && _told == now) ApxTellTraits(self, before, now, ^{ return (BOOL)(self->_told != now); });
  ApxSwapTraits(current);
}
- (void)_apxTraitsChanged:(UITraitCollection *)previous {
  [self _apxOwnTraitsChanged:previous];
  for (UIView *s in [_subviews copy])
    if (s->_superview == self) [s _apxTraitsChanged:previous];
}
// To another place in its window. What is in it has the same as before if it has itself.
- (void)_apxTraitsMoved {
  UITraitCollection *before = _told;
  [self _apxOwnTraitsChanged:before];
  if (before == _told || [before isEqual:_told]) return;
  for (UIView *s in [_subviews copy])
    if (s->_superview == self) [s _apxTraitsChanged:before];
}
- (void)_apxCatchUpWithTraits {
  UITraitCollection *before = _told, *now = ApxTraitsOfView(self);
  if (before != now && ![before isEqual:now]) [self _apxTraitsChanged:before];
}
- (UIContentSizeCategory)minimumContentSizeCategory {
  return [self _apxRare:@"minText"];
}
- (void)setMinimumContentSizeCategory:(UIContentSizeCategory)category {
  [self _apxSetRare:[category copy] for:@"minText"];
}
- (UIContentSizeCategory)maximumContentSizeCategory {
  return [self _apxRare:@"maxText"];
}
- (void)setMaximumContentSizeCategory:(UIContentSizeCategory)category {
  [self _apxSetRare:[category copy] for:@"maxText"];
}

// ---- Interactions, motion effects, restoration ----
- (void)addInteraction:(id<UIInteraction>)interaction {
  if (!interaction) return;
  UIView *old = interaction.view;
  if (old) [old removeInteraction:interaction];
  NSMutableArray *all = [self _apxRare:@"interactions"];
  if (!all) [self _apxSetRare:all = [NSMutableArray array] for:@"interactions"];
  [interaction willMoveToView:self];
  [all addObject:interaction];
  [interaction didMoveToView:self];
}
- (void)removeInteraction:(id<UIInteraction>)interaction {
  NSMutableArray *all = [self _apxRare:@"interactions"];
  if (!interaction || ![all containsObject:interaction]) return;
  [interaction willMoveToView:nil];
  [all removeObjectIdenticalTo:interaction];
  [interaction didMoveToView:nil];
}
- (NSArray<id<UIInteraction>> *)interactions {
  return [[self _apxRare:@"interactions"] copy] ?: @[];
}
- (void)setInteractions:(NSArray<id<UIInteraction>> *)interactions {
  for (id<UIInteraction> i in self.interactions) [self removeInteraction:i];
  for (id<UIInteraction> i in interactions) [self addInteraction:i];
}
- (NSArray<UIMotionEffect *> *)motionEffects {
  return [self _apxRare:@"motion"] ?: @[];
}
- (void)setMotionEffects:(NSArray<UIMotionEffect *> *)effects {
  [self _apxSetRare:[effects copy] for:@"motion"];
}
- (void)addMotionEffect:(UIMotionEffect *)effect {
  if (effect) self.motionEffects = [self.motionEffects arrayByAddingObject:effect];
}
- (void)removeMotionEffect:(UIMotionEffect *)effect {
  NSMutableArray *left = [self.motionEffects mutableCopy];
  if (effect) [left removeObject:effect];
  self.motionEffects = left;
}
- (NSString *)restorationIdentifier {
  return [self _apxRare:@"restoration"];
}
- (void)setRestorationIdentifier:(NSString *)identifier {
  [self _apxSetRare:[identifier copy] for:@"restoration"];
}
- (void)encodeRestorableStateWithCoder:(NSCoder *)coder {
}
- (void)decodeRestorableStateWithCoder:(NSCoder *)coder {
}

// ---- Snapshots ----
- (UIView *)resizableSnapshotViewFromRect:(CGRect)rect
                       afterScreenUpdates:(BOOL)afterUpdates
                            withCapInsets:(UIEdgeInsets)caps {
  if (afterUpdates) [self layoutIfNeeded];
  ApxCADisplayTree(_layer);
  double scale = [UIScreen mainScreen].scale;
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, rect.size.width, rect.size.height)];
  v->_layer.contents = (__bridge_transfer id)ApxCASnapshot(_layer, rect, scale, !afterUpdates);
  if (!noInsets(caps) && rect.size.width > 0 && rect.size.height > 0) {
    v->_layer.contentsCenter =
        CGRectMake(caps.left / rect.size.width, caps.top / rect.size.height,
                   (rect.size.width - caps.left - caps.right) / rect.size.width,
                   (rect.size.height - caps.top - caps.bottom) / rect.size.height);
  }
  return v;
}
- (UIView *)snapshotViewAfterScreenUpdates:(BOOL)afterUpdates {
  UIView *v = [self resizableSnapshotViewFromRect:self.bounds afterScreenUpdates:afterUpdates
                                    withCapInsets:UIEdgeInsetsZero];
  return v;
}
- (BOOL)drawViewHierarchyInRect:(CGRect)rect afterScreenUpdates:(BOOL)afterUpdates {
  CGContextRef ctx = UIGraphicsGetCurrentContext();
  CGSize size = _layer->_v.bounds.size;
  if (!ctx || size.width <= 0 || size.height <= 0) return NO;
  if (afterUpdates) [self layoutIfNeeded];
  ApxCADisplayTree(_layer);
  CGContextSaveGState(ctx);
  CGContextTranslateCTM(ctx, rect.origin.x, rect.origin.y);
  CGContextScaleCTM(ctx, rect.size.width / size.width, rect.size.height / size.height);
  CGContextTranslateCTM(ctx, -_layer->_v.bounds.origin.x, -_layer->_v.bounds.origin.y);
  cairo_t *cr = ApxCGContextGetCairo(ctx);
  cairo_save(cr);
  ApxCARenderLayer(_layer, cr, !afterUpdates, YES);
  cairo_restore(cr);
  CGContextRestoreGState(ctx);
  return YES;
}

- (NSString *)description {
  CGRect f = self.frame;
  NSMutableString *s = [NSMutableString stringWithFormat:@"<%@: %p; frame = (%g %g; %g %g)", [self class], self,
                                                         f.origin.x, f.origin.y, f.size.width, f.size.height];
  if (_layer->_v.masksToBounds) [s appendString:@"; clipsToBounds = YES"];
  if (_layer->_v.opacity < 1) [s appendFormat:@"; alpha = %g", _layer->_v.opacity];
  if (_layer->_v.hidden) [s appendString:@"; hidden = YES"];
  if (!_interaction) [s appendString:@"; userInteractionEnabled = NO"];
  if (_tag) [s appendFormat:@"; tag = %ld", (long)_tag];
  [s appendFormat:@"; layer = %@>", _layer];
  return s;
}
@end
