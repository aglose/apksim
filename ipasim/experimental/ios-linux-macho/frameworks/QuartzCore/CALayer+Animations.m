#import "QuartzCore_Private.h"
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

double ApxAnimScale = 1;

@implementation ApxAnimRecord
@end

@implementation ApxClock
- (double)now {
  double t = _rate == 0 ? _time : _time + (apx_now() - _since) * _rate;
  return fmin(_length, fmax(0, t));
}
@end

// Animations that have not ended, in the order they were added; a layer's own list also has those kept after their end,
// and those of other threads that are not met yet.
static NSMutableArray<ApxAnimRecord *> *gRecords;
// For them and the calls below: other threads also let layers with animations go.
static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static void keep(ApxAnimRecord *r) {
  pthread_mutex_lock(&gLock);
  if (!gRecords) gRecords = [NSMutableArray array];
  [gRecords addObject:r];
  pthread_mutex_unlock(&gLock);
}
static void drop(ApxAnimRecord *r) {
  if (r->_unmet) {
    r->_unmet = NO;
    ApxCACountUnmet(-1);
    return;
  }
  pthread_mutex_lock(&gLock);
  [gRecords removeObjectIdenticalTo:r];
  pthread_mutex_unlock(&gLock);
}
static NSArray<ApxAnimRecord *> *records(void) {
  pthread_mutex_lock(&gLock);
  NSArray *all = gRecords.count ? [gRecords copy] : nil;
  pthread_mutex_unlock(&gLock);
  return all;
}

// ---- Callbacks, on a later turn of the main loop ----
static NSMutableArray<void (^)(void)> *gCalls;
static void runCalls(void *unused) {
  pthread_mutex_lock(&gLock);
  NSArray *calls = gCalls;
  gCalls = nil;
  pthread_mutex_unlock(&gLock);
  for (void (^call)(void) in calls) call();
}
static void later(void (^call)(void)) {
  pthread_mutex_lock(&gLock);
  if (!gCalls) {
    gCalls = [NSMutableArray array];
    apx_main_async(runCalls, NULL);
  }
  [gCalls addObject:[call copy]];
  pthread_mutex_unlock(&gLock);
}
static void tellStarted(ApxAnimRecord *r) {
  id<CAAnimationDelegate> d = r->_anim->_delegate;
  CAAnimation *a = r->_anim;
  if ([d respondsToSelector:@selector(animationDidStart:)]) later(^{ [d animationDidStart:a]; });
}
static void tellEnded(ApxAnimRecord *r, BOOL finished) {
  if (r->_told) return;
  r->_told = YES;
  CAAnimation *a = r->_anim;
  id<CAAnimationDelegate> d = a->_delegate;
  void (^done)(BOOL) = a->_apxDone;
  NSArray *transactions = r->_transactions;
  BOOL hears = [d respondsToSelector:@selector(animationDidStop:finished:)];
  if (!hears && !done && !transactions) return;
  later(^{
    if (hears) [d animationDidStop:a finished:finished];
    if (done) done(finished);
    ApxTransactionAnimationEnded(transactions);
  });
}

// ---- Time ----
static double cycle(CAAnimation *a, double dur) { return a->_autoreverses ? 2 * dur : dur; }
static double totalLength(CAAnimation *a, double dur) {
  double d = a->_repeatDuration > 0 ? a->_repeatDuration : cycle(a, dur) * (a->_repeatCount > 0 ? a->_repeatCount : 1);
  return d > 1e7 ? HUGE_VAL : d;
}
// Where `s`, the animation's own time, falls in one run of `dur`. NO when nothing is to be shown.
static BOOL within(CAAnimation *a, double s, double dur, double *out, int *run) {
  double total = totalLength(a, dur);
  NSString *fill = a->_fillMode;
  BOOL both = [fill isEqualToString:kCAFillModeBoth];
  if (s == HUGE_VAL && total == HUGE_VAL) return NO;
  if (s < 0) {
    if (!both && ![fill isEqualToString:kCAFillModeBackwards]) return NO;
    s = 0;
  } else if (s >= total) {
    if (!both && ![fill isEqualToString:kCAFillModeForwards]) return NO;
    s = total;
  }
  *run = 0;
  *out = 0;
  if (dur <= 0) return YES;
  double k = floor(s / dur), r = s - k * dur;
  if (s == total && s > 0 && r < 1e-9) {  // the end of the last run, not the start of one more
    k--;
    r = dur;
  }
  if (a->_autoreverses) {
    if ((long)k & 1) r = dur - r;
    k = floor(k / 2);
  }
  *out = r;
  *run = (int)k;
  return YES;
}
_Thread_local BOOL ApxDrawingFilm;
static double ownTime(ApxAnimRecord *r, double layerTime) {
  CAAnimation *a = r->_anim;
  // In a film an animation begins when its beginTime says, whether the layer is on a screen or not. Without one it begins at the media time of now, which
  // is long after the film.
  if (ApxDrawingFilm) return a->_beginTime == 0 ? -1 : (layerTime - a->_beginTime) * a->_speed + a->_timeOffset;
  if (a->_apxClock) return [a->_apxClock now] - a->_beginTime;
  if (!r->_started) return a->_beginTime == 0 ? a->_timeOffset : -1;
  if (r->_scale <= 0) return HUGE_VAL;
  return (layerTime - r->_begin) / r->_scale * a->_speed + a->_timeOffset;
}

// ---- Values ----
static id viaFunction(CAValueFunction *f, id v) {
  if (!f) return v;
  NSString *n = f.name;
  double x = 0, y = 0, z = 0;
  if ([v isKindOfClass:[NSArray class]]) {
    x = [v count] > 0 ? [v[0] doubleValue] : 0;
    y = [v count] > 1 ? [v[1] doubleValue] : 0;
    z = [v count] > 2 ? [v[2] doubleValue] : 0;
  } else {
    x = [v doubleValue];
  }
  CATransform3D t;
  if ([n isEqualToString:kCAValueFunctionRotateX]) t = CATransform3DMakeRotation(x, 1, 0, 0);
  else if ([n isEqualToString:kCAValueFunctionRotateY]) t = CATransform3DMakeRotation(x, 0, 1, 0);
  else if ([n isEqualToString:kCAValueFunctionRotateZ]) t = CATransform3DMakeRotation(x, 0, 0, 1);
  else if ([n isEqualToString:kCAValueFunctionScale]) t = CATransform3DMakeScale(x, y, z);
  else if ([n isEqualToString:kCAValueFunctionScaleX]) t = CATransform3DMakeScale(x, 1, 1);
  else if ([n isEqualToString:kCAValueFunctionScaleY]) t = CATransform3DMakeScale(1, x, 1);
  else if ([n isEqualToString:kCAValueFunctionScaleZ]) t = CATransform3DMakeScale(1, 1, x);
  else if ([n isEqualToString:kCAValueFunctionTranslate]) t = CATransform3DMakeTranslation(x, y, z);
  else if ([n isEqualToString:kCAValueFunctionTranslateX]) t = CATransform3DMakeTranslation(x, 0, 0);
  else if ([n isEqualToString:kCAValueFunctionTranslateY]) t = CATransform3DMakeTranslation(0, x, 0);
  else t = CATransform3DMakeTranslation(0, 0, x);
  return [NSValue valueWithCATransform3D:t];
}

// A path as the points to go through, with the index of the drawing step each belongs to.
typedef struct { CGPoint *p; int *step; int n, cap, steps; CGPoint last, start; } Trail;
static void trailAdd(Trail *t, CGPoint p, int step) {
  if (t->n == t->cap) {
    t->cap = t->cap ? t->cap * 2 : 64;
    t->p = realloc(t->p, t->cap * sizeof(CGPoint));
    t->step = realloc(t->step, t->cap * sizeof(int));
  }
  t->p[t->n] = p;
  t->step[t->n++] = step;
  t->last = p;
}
static void trailWalk(void *info, const CGPathElement *e) {
  Trail *t = info;
  CGPoint a = t->last, b, c, d;
  switch (e->type) {
    case kCGPathElementMoveToPoint:
      t->start = e->points[0];
      if (t->n) t->steps++;
      trailAdd(t, e->points[0], t->steps);
      return;
    case kCGPathElementAddLineToPoint: d = b = c = e->points[0]; break;
    case kCGPathElementCloseSubpath: d = b = c = t->start; break;
    case kCGPathElementAddQuadCurveToPoint:
      d = e->points[1];
      b = CGPointMake(a.x + (e->points[0].x - a.x) * 2 / 3, a.y + (e->points[0].y - a.y) * 2 / 3);
      c = CGPointMake(d.x + (e->points[0].x - d.x) * 2 / 3, d.y + (e->points[0].y - d.y) * 2 / 3);
      break;
    default:
      b = e->points[0];
      c = e->points[1];
      d = e->points[2];
  }
  t->steps++;
  int pieces = e->type == kCGPathElementAddCurveToPoint || e->type == kCGPathElementAddQuadCurveToPoint ? 24 : 1;
  for (int i = 1; i <= pieces; i++) {
    double s = (double)i / pieces, u = 1 - s;
    CGPoint q = CGPointMake(u * u * u * a.x + 3 * u * u * s * b.x + 3 * u * s * s * c.x + s * s * s * d.x,
                            u * u * u * a.y + 3 * u * u * s * b.y + 3 * u * s * s * c.y + s * s * s * d.y);
    trailAdd(t, pieces == 1 ? d : q, t->steps);
  }
}

// Which of `n` frames `p` is in, and how far to the next.
static NSUInteger frameAt(CAKeyframeAnimation *a, NSUInteger n, double p, double *frac) {
  NSArray<NSNumber *> *times = a.keyTimes;
  NSUInteger i = 0;
  double f;
  if (times.count == n && n > 1) {
    while (i + 2 < n && p >= times[i + 1].doubleValue) i++;
    double x = times[i].doubleValue, y = times[i + 1].doubleValue;
    f = y > x ? (p - x) / (y - x) : 1;
  } else {
    double at = p * (n - 1);
    i = MIN((NSUInteger)at, n - 2);
    f = at - i;
  }
  f = fmin(1, fmax(0, f));
  if (i < a.timingFunctions.count) f = [a.timingFunctions[i] _apxSolve:f];
  *frac = f;
  return i;
}
static double span(CGPoint a, CGPoint b) { return hypot(b.x - a.x, b.y - a.y); }
static double distance(id a, id b) {
  id d = ApxValueSubtract(b, a);
  if ([d isKindOfClass:[NSNumber class]]) return fabs([d doubleValue]);
  if ([d isKindOfClass:[NSValue class]] && strcmp([d objCType], @encode(CGPoint)) == 0) {
    return span(CGPointZero, [d CGPointValue]);
  }
  return 1;
}
static id pathValue(CAKeyframeAnimation *a, double p, BOOL paced, BOOL discrete, double *angle) {
  Trail t = {0};
  CGPathApply(a.path, &t, trailWalk);
  if (!t.n) return nil;
  CGPoint at = t.p[0];
  if (t.n > 1) {
    double f = p;
    int from = 0, to = t.n - 1;
    if (!paced) {  // each step of the path takes the same time, or what keyTimes say
      int i = (int)frameAt(a, t.steps + 1, p, &f);
      if (discrete) f = p >= 1 ? 1 : 0;
      while (from < t.n - 1 && t.step[from + 1] <= i) from++;
      to = from;
      while (to < t.n - 1 && t.step[to + 1] == i + 1) to++;
    }
    double want = 0;
    for (int i = from; i < to; i++) want += span(t.p[i], t.p[i + 1]) * f;
    at = t.p[to];
    int seg = MAX(from, to - 1);
    for (int i = from; i < to; i++) {
      double d = span(t.p[i], t.p[i + 1]);
      if (want <= d) {
        double k = d > 0 ? want / d : 0;
        at = CGPointMake(t.p[i].x + (t.p[i + 1].x - t.p[i].x) * k, t.p[i].y + (t.p[i + 1].y - t.p[i].y) * k);
        seg = i;
        break;
      }
      want -= d;
    }
    if (seg + 1 < t.n) *angle = atan2(t.p[seg + 1].y - t.p[seg].y, t.p[seg + 1].x - t.p[seg].x);
  }
  free(t.p);
  free(t.step);
  return [NSValue valueWithCGPoint:at];
}
static id keyframeValue(CAKeyframeAnimation *a, double p, double *angle) {
  NSString *mode = a.calculationMode ?: kCAAnimationLinear;
  BOOL paced = [mode isEqualToString:kCAAnimationPaced] || [mode isEqualToString:kCAAnimationCubicPaced];
  BOOL discrete = [mode isEqualToString:kCAAnimationDiscrete];
  *angle = 0;
  if (a.path) return pathValue(a, p, paced, discrete, angle);
  NSArray *v = a.values;
  NSUInteger n = v.count, i;
  if (n < 2) return v.firstObject;
  if (discrete) {
    NSArray<NSNumber *> *times = a.keyTimes;
    if (times.count < n) return v[MIN((NSUInteger)(p * n), n - 1)];
    for (i = 0; i + 1 < n && p >= times[i + 1].doubleValue;) i++;
    return v[i];
  }
  double f;
  if (paced) {
    double want = 0;
    for (i = 0; i + 1 < n; i++) want += distance(v[i], v[i + 1]) * p;
    for (i = 0; i + 2 < n; i++) {
      double d = distance(v[i], v[i + 1]);
      if (want <= d) break;
      want -= d;
    }
    double d = distance(v[i], v[i + 1]);
    f = d > 0 ? fmin(1, want / d) : 1;
  } else {
    i = frameAt(a, n, p, &f);
  }
  if (![mode isEqualToString:kCAAnimationCubic] && ![mode isEqualToString:kCAAnimationCubicPaced]) {
    return ApxInterpolate(v[i], v[i + 1], f);
  }
  id plain = ApxCurveThrough(i > 0 ? v[i - 1] : v[i], v[i], v[i + 1], i + 2 < n ? v[i + 2] : v[i + 1], f);
  if (plain) return plain;
  // The same curve as a Bezier built by repeated interpolation.
  id a0 = v[i], b0 = v[i + 1], zero = ApxValueSubtract(a0, a0);
  id ta = ApxValueSubtract(b0, i > 0 ? v[i - 1] : a0), tb = ApxValueSubtract(i + 2 < n ? v[i + 2] : b0, a0);
  id c1 = ApxValueAdd(a0, ApxInterpolate(zero, ta, 1.0 / 6)),
     c2 = ApxValueSubtract(b0, ApxInterpolate(zero, tb, 1.0 / 6));
  id x = ApxInterpolate(a0, c1, f), y = ApxInterpolate(c1, c2, f), z = ApxInterpolate(c2, b0, f);
  return ApxInterpolate(ApxInterpolate(x, y, f), ApxInterpolate(y, z, f), f);
}

static void apply(CALayer *__strong *p, CALayer *l, CAAnimation *a, double s, double dur, BOOL *redraw) {
  double at;
  int run;
  if (!within(a, s, dur, &at, &run)) return;
  double u = dur > 0 ? at / dur : 1;
  if ([a isKindOfClass:[CAAnimationGroup class]]) {
    double t = a->_timingFunction ? [a->_timingFunction _apxSolve:u] * dur : at;
    for (CAAnimation *c in ((CAAnimationGroup *)a).animations) {
      apply(p, l, c, (t - c->_beginTime) * c->_speed + c->_timeOffset, c->_duration > 0 ? c->_duration : dur, redraw);
    }
    return;
  }
  if (![a isKindOfClass:[CAPropertyAnimation class]]) return;
  CAPropertyAnimation *prop = (CAPropertyAnimation *)a;
  NSString *path = prop.keyPath;
  if (!path) return;
  if (!*p) {
    *p = [[[l class] alloc] initWithLayer:l];
    (*p)->_model = l;
  }
  id base = ApxLayerValueToAnimate(*p, path), value = nil, step = nil;
  if ([a isKindOfClass:[CASpringAnimation class]]) u = [(CASpringAnimation *)a _apxValueAt:at];
  else if (a->_timingFunction) u = [a->_timingFunction _apxSolve:u];
  if ([a isKindOfClass:[CABasicAnimation class]]) {
    CABasicAnimation *b = (CABasicAnimation *)a;
    id from = b.fromValue, to = b.toValue, by = b.byValue;
    if (from && !to) to = by ? ApxValueAdd(from, by) : base;
    else if (!from && to) from = by ? ApxValueSubtract(to, by) : base;
    else if (!from && !to && by) from = base, to = ApxValueAdd(base, by);
    if (!from) return;
    value = u == 1 ? to : u == 0 ? from : ApxInterpolate(from, to, u);
    if (run && prop.cumulative) step = ApxValueSubtract(to, from);
  } else if ([a isKindOfClass:[CAKeyframeAnimation class]]) {
    CAKeyframeAnimation *k = (CAKeyframeAnimation *)a;
    double angle;
    value = keyframeValue(k, u, &angle);
    if (k.path && k.rotationMode) {
      if ([k.rotationMode isEqualToString:kCAAnimationRotateAutoReverse]) angle += M_PI;
      (*p).transform = CATransform3DRotate((*p)->_v.transform, angle, 0, 0, 1);
    }
    if (run && prop.cumulative) step = ApxValueSubtract(k.values.lastObject, k.values.firstObject);
  }
  if (!value) return;
  for (int i = 0; step && i < run && i < 10000; i++) value = ApxValueAdd(value, step);
  value = viaFunction(prop.valueFunction, value);
  if (prop.additive) value = ApxValueAdd(value, base);
  // UNDOCUMENTED: what is drawn on the way to or from CGRectNull, whose origin is infinite, as CGRectInset has it for a view that is too small.
  // There is no way there, so the layer is where it belongs.
  if (!ApxValueIsFinite(value)) return;
  ApxLayerSetPresentationValue(*p, path, value);
  if (!*redraw) {
    NSRange dot = [path rangeOfString:@"."];
    *redraw = [[l class] needsDisplayForKey:dot.location == NSNotFound ? path : [path substringToIndex:dot.location]];
  }
}

CALayer *ApxLayerForRender(CALayer *l, double now) {
  if (!l->_anims.count) return l;
  CALayer *p = nil;
  BOOL redraw = NO;
  double t = ApxLayerTime(l, now);
  for (ApxAnimRecord *r in l->_anims) {
    if (ApxDrawingBefore && !r->_started) continue;
    double s = ownTime(r, t);
    if (s == HUGE_VAL && r->_anim->_removedOnCompletion) continue;
    apply(&p, l, r->_anim, s, r->_anim->_duration, &redraw);
  }
  if (redraw) [p display];
  return p ?: l;
}

CATransition *ApxLayerTransition(CALayer *l, double now, double *progress) {
  for (ApxAnimRecord *r in l->_anims) {
    if (![r->_anim isKindOfClass:[CATransition class]] || (ApxDrawingBefore && !r->_started)) continue;
    CATransition *a = (CATransition *)r->_anim;
    double s = ownTime(r, ApxLayerTime(l, now)), at;
    int run;
    if (s == HUGE_VAL || !within(a, s, a->_duration, &at, &run)) continue;
    double u = a->_duration > 0 ? at / a->_duration : 1;
    if (a->_timingFunction) u = [a->_timingFunction _apxSolve:u];
    *progress = a.startProgress + (a.endProgress - a.startProgress) * u;
    return a;
  }
  return nil;
}

// ---- Begin and end ----
static BOOL inTree(CALayer *l) { return ApxLayerRoot(l)->_isRoot; }
static void end(ApxAnimRecord *r, BOOL finished) {
  r->_over = YES;
  drop(r);
  CALayer *l = r->_layer;
  if (l && (!finished || r->_anim->_removedOnCompletion)) [l->_anims removeObjectIdenticalTo:r];
  tellEnded(r, finished);
  ApxCANeedsRender();
}
// An animation of a layer that no window has does not run, so no transaction waits for it; it starts when the layer
// gets into a tree. A transaction that is still open may do that yet.
static void release(ApxAnimRecord *r) {
  for (ApxTransaction *t in r->_transactions) {
    if (!t->_committed && !t->_implicit) return;
  }
  NSArray *list = r->_transactions;
  r->_transactions = nil;
  ApxTransactionAnimationEnded(list);
}
void ApxAnimationsCommit(double now) {
  for (ApxAnimRecord *r in records()) {
    CALayer *l = r->_layer;
    if (!l) continue;
    BOOL shown = inTree(l);
    if (r->_started) {
      if (!shown) end(r, NO);
      continue;
    }
    if (!shown) {
      // That of a UIView block was made in a window: the view has gone since, and what comes after the block does not
      // wait for it to come back.
      if (r->_anim->_apxDone && !r->_anim->_apxClock) end(r, NO);
      else release(r);
      continue;
    }
    CAAnimation *a = r->_anim;
    r->_added = ApxLayerTime(l, now);
    double wait = a->_apxDelay > 0 ? a->_apxDelay : a->_beginTime == 0 ? 0 : a->_beginTime - r->_added;
    r->_begin = r->_added + wait * r->_scale;
    r->_started = YES;
    tellStarted(r);
  }
}
void ApxAnimationsStep(double now) {
  // After a frame that came late several may be over: they end in the order they would have ended in.
  NSMutableArray<ApxAnimRecord *> *over = nil;
  for (ApxAnimRecord *r in records()) {
    CAAnimation *a = r->_anim;
    CALayer *l = r->_layer;
    if (!l || !r->_started || r->_over || a->_apxClock) continue;
    double total = totalLength(a, a->_duration);
    if (total == HUGE_VAL) continue;
    double since = ownTime(r, ApxLayerTime(l, now)) - total;
    if (since < -1e-6) continue;
    r->_since = since * (r->_scale > 0 ? r->_scale : 1) / (a->_speed > 0 ? a->_speed : 1);
    if (!over) over = [NSMutableArray array];
    [over addObject:r];
  }
  if (over.count > 1) {
    [over sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(ApxAnimRecord *a, ApxAnimRecord *b) {
      if (fabs(a->_since - b->_since) < 1e-6 || a->_since == b->_since) return NSOrderedSame;
      return a->_since > b->_since ? NSOrderedAscending : NSOrderedDescending;
    }];
  }
  for (ApxAnimRecord *r in over) {
    if (!r->_over) end(r, YES);
  }
}
int ApxAnimationsState(void) {
  int state = 0;
  for (ApxAnimRecord *r in records()) {
    if (!r->_started) continue;
    CAAnimation *a = r->_anim;
    BOOL ends = a->_apxClock ? a->_apxClock->_rate != 0 : totalLength(a, a->_duration) != HUGE_VAL;
    for (CALayer *l = r->_layer; l && ends; l = l->_superlayer) ends = l->_v.speed != 0;
    if (ends) return 2;
    if (r->_scale > 0) state = 1;
  }
  return state;
}
void ApxLayerEndAll(CALayer *l) {
  NSArray *list = l->_anims;
  l->_anims = nil;
  for (ApxAnimRecord *r in list) {
    drop(r);
    r->_over = YES;
    tellEnded(r, NO);
  }
  if (list.count) ApxCANeedsRender();
}

@implementation CALayer (Animations)
- (void)addAnimation:(CAAnimation *)anim forKey:(NSString *)key {
  if (!anim || _model) return;
  BOOL transition = [anim isKindOfClass:[CATransition class]];
  if (transition) key = kCATransition;
  if (key) [self removeAnimationForKey:key];
  ApxAnimRecord *r = [ApxAnimRecord new];
  r->_anim = [anim copy];
  if (r->_anim->_duration <= 0) r->_anim->_duration = [CATransaction animationDuration];
  r->_key = [key copy];
  r->_layer = self;
  r->_scale = ApxAnimScale;
  r->_added = r->_begin = NAN;
  r->_transactions = ApxTransactionsOpen();
  if (transition) {
    CATransition *t = (CATransition *)r->_anim;
    if (!t->_apxFrom) t->_apxFrom = (__bridge_transfer id)ApxLayerPictureBefore(self);
  }
  if (!_anims) _anims = [NSMutableArray array];
  [_anims addObject:r];
  if (apx_is_main_thread()) {
    keep(r);
  } else {
    r->_unmet = YES;
    ApxCACountUnmet(1);
  }
  ApxCASetDirty();
}
- (void)_apxMet {
  for (ApxAnimRecord *r in _anims) {
    if (!r->_unmet) continue;
    r->_unmet = NO;
    ApxCACountUnmet(-1);
    keep(r);
  }
}
- (void)removeAnimationForKey:(NSString *)key {
  if (!key) return;
  for (ApxAnimRecord *r in _anims) {
    if (![r->_key isEqualToString:key]) continue;
    end(r, NO);
    return;
  }
}
- (void)removeAllAnimations {
  ApxLayerEndAll(self);
}
- (NSArray<NSString *> *)animationKeys {
  NSMutableArray *keys = nil;
  for (ApxAnimRecord *r in _anims) {
    if (!r->_key) continue;
    if (!keys) keys = [NSMutableArray array];
    [keys addObject:r->_key];
  }
  return keys;
}
- (CAAnimation *)animationForKey:(NSString *)key {
  for (ApxAnimRecord *r in _anims) {
    if (key && [r->_key isEqualToString:key]) return r->_anim;
  }
  return nil;
}
@end
