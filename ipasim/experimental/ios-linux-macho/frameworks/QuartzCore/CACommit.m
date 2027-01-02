// When things happen: changes are committed (layout, display, start of animations) at the end of a turn of the main
// loop, and a frame timer runs only while something moves. Nothing here waits for the host to draw.
#import "QuartzCore_Private.h"
#include <math.h>
#include <objc/message.h>

#define FRAME (1.0 / 60)

NSArray<CALayer *> *(*ApxCARoots)(void);
void (*ApxCAPrepareLayout)(CALayer *root);
void (*ApxCADidCommit)(void);
void (*ApxCAPhase)(int);

int ApxCAUnmet;

static int gScheduled, gCommitting, gNeedsRender;
static int gOnlyEndless;  // a spinner or a caret moved: worth a frame, but the screen counts as settled
static int gEndless;      // more than 0: what changes now is a frame of something that never ends
static int gWaited;       // of the changes that the next commit takes in, one was not
static int gTouched;      // since the last commit something was changed: updates that came to nothing leave the picture as it is
static ApxTimer *gTimer;
static NSMutableArray<CADisplayLink *> *gLinks;

static void runCommit(void *unused) {
  __atomic_store_n(&gScheduled, 0, __ATOMIC_SEQ_CST);
  @autoreleasepool {
    ApxCACommit();
  }
}
static void changed(void) {
  __atomic_store_n(&gTouched, 1, __ATOMIC_SEQ_CST);
  if (gEndless && apx_is_main_thread()) {
    gOnlyEndless = 1;
  } else {
    gNeedsRender = 1;
    __atomic_store_n(&gWaited, 1, __ATOMIC_SEQ_CST);
  }
}
// SwiftUI's animations that repeat for ever, and its clocks: `settle` does not wait for what is changed between 1 and -1, nor for the
// commit that takes in nothing else. Main thread.
void ApxCAEndless(int by) { gEndless += by; }
static int gActing;  // actions of an update run, and its commit comes right after them
static void schedule(void) {
  if (gActing && apx_is_main_thread()) return;
  // Another thread that makes a tree of layers comes here as well.
  if (__atomic_exchange_n(&gScheduled, 1, __ATOMIC_SEQ_CST)) return;
  apx_main_async(runCommit, NULL);
}
void ApxCASetDirty(void) {
  changed();
  schedule();
}
void ApxCAUpdate(void) { schedule(); }
// SwiftUI's updates: `f` runs at the beginning of the next commit, so that what it changes is in it, a touch that comes first finds
// it done, and `settle` waits for it. Main thread. What a commit's layout adds is for the commit after it.
typedef struct Before { struct Before *next; apx_fn f; void *context; } Before;
static Before *gBefore, **gBeforeEnd = &gBefore;
void ApxCABeforeCommit(apx_fn f, void *context) {
  Before *b = malloc(sizeof *b);
  *b = (Before){.f = f, .context = context};
  *gBeforeEnd = b;
  gBeforeEnd = &b->next;
  if (!gEndless) __atomic_store_n(&gWaited, 1, __ATOMIC_SEQ_CST);
  schedule();
}
static void runBefore(void) {
  Before *list = gBefore;
  gBefore = NULL;
  gBeforeEnd = &gBefore;
  while (list) {
    Before *b = list;
    list = b->next;
    b->f(b->context);
    free(b);
  }
}
void ApxCACommitPending(void) {
  if (__atomic_load_n(&gScheduled, __ATOMIC_SEQ_CST)) ApxCACommit();
}
void ApxCANeedsRender(void) { changed(); }
int ApxCANeedsRenderFlag(void) { return gNeedsRender ? 1 : gOnlyEndless ? 2 : 0; }
static unsigned gRenders;
void ApxCADidRender(void) {
  gNeedsRender = gOnlyEndless = 0;
  gRenders++;
}
int ApxCALate(void) { return ApxFilmsLate(); }

@interface CADisplayLink (Apx)
- (void)_apxFire:(double)shown;
- (BOOL)_apxRuns;
@end

static void updateTimer(void);
static int movement(void) { return MAX(ApxAnimationsState(), ApxEmittersState()); }
static void frame(void *unused) {
  @autoreleasepool {
    ApxCAFrameNow();
  }
}
static void updateTimer(void) {
  BOOL runs = movement() != 0 || ApxFilmsState(gRenders) != 0;
  for (CADisplayLink *l in gLinks) runs |= [l _apxRuns];
  if (runs && !gTimer) {
    gTimer = apx_timer_start((floor(apx_now() / FRAME) + 1) * FRAME, FRAME, frame, NULL);
  } else if (!runs && gTimer) {
    apx_timer_stop(gTimer);
    gTimer = NULL;
  }
}
void ApxCAFrameNow(void) {
  double now = apx_now();
  // Display links count in multiples of a frame, so one that is called late is on time again for the next.
  double shown = fmin(now, floor(now / FRAME + 1e-3) * FRAME);
  if (ApxCAPhase) ApxCAPhase(ApxPhaseFrame);
  for (CADisplayLink *l in [gLinks copy]) [l _apxFire:shown];
  if (ApxCAPhase) ApxCAPhase(ApxPhaseLinked);
  int state = movement();
  if (state == 1 || (!state && ApxFilmsState(gRenders) == 2)) gOnlyEndless = 1;
  else if (state) gNeedsRender = 1;
  ApxAnimationsStep(now);
  updateTimer();
}

void ApxCACountUnmet(int by) { __atomic_add_fetch(&ApxCAUnmet, by, __ATOMIC_SEQ_CST); }
static void meet(CALayer *l) {
  [l _apxMet];
  for (CALayer *s in l->_sublayers) meet(s);
  if (l->_mask) meet(l->_mask);
}

void ApxCACommit(void) {
  if (gCommitting) return;
  int endless = !__atomic_exchange_n(&gWaited, 0, __ATOMIC_SEQ_CST);
  gEndless += endless;
  if (ApxCAPhase) {
    gActing++;
    ApxCAPhase(ApxPhaseCommit);
    gActing--;
  }
  if (gBefore) runBefore();
  gCommitting = 1;
  apx_count(APX_COUNT_commits);
  NSArray<CALayer *> *roots = ApxCARoots ? ApxCARoots() : nil;
  // Drawing may ask for layout and layout for drawing; what is left after a few rounds waits for the next turn.
  for (int round = 0; round < 4; round++) {
    BOOL again = NO;
    for (CALayer *r in roots) {
      if (ApxCAPrepareLayout) ApxCAPrepareLayout(r);
      if (r->_needsLayout || r->_subNeedsLayout) ApxCALayoutTree(r);
    }
    for (CALayer *r in roots) {
      if (r->_needsDisplay || r->_subNeedsDisplay) ApxCADisplayTree(r);
    }
    for (CALayer *r in roots) again |= r->_needsLayout || r->_subNeedsLayout;
    if (!again) break;
  }
  ApxLayersCommitted();
  if (__atomic_load_n(&ApxCAUnmet, __ATOMIC_SEQ_CST)) {
    for (CALayer *r in roots) meet(r);
  }
  ApxAnimationsCommit(apx_now());
  ApxTransactionFlushImplicit();
  updateTimer();
  if (__atomic_exchange_n(&gTouched, 0, __ATOMIC_SEQ_CST)) {
    if (endless) gOnlyEndless = 1;
    else gNeedsRender = 1;
  }
  gEndless -= endless;
  gCommitting = 0;
  if (ApxCADidCommit) ApxCADidCommit();
  if (ApxCAPhase) ApxCAPhase(ApxPhaseCommitted);
}
int ApxCABusy(void) {
  // An update of SwiftUI's waits, and nothing else: only when it is done is it known whether it changes the picture. It may ask for one more.
  for (int i = 0; i < 4 && gScheduled && gWaited && !gTouched && !gCommitting; i++) {
    ApxCACommit();
    if (gNeedsRender) return 1;
  }
  if ((gScheduled && gWaited) || movement() == 2 || ApxFilmsWork()) return 1;
  for (CADisplayLink *l in gLinks) {
    if (l->_apxFinite && [l _apxRuns]) return 1;
  }
  return 0;
}

@implementation CADisplayLink {
  id _target;
  SEL _sel;
  BOOL _onLoop, _paused;
  NSTimer *_timer;  // for the run loop of another thread
  double _timestamp, _next;
  NSInteger _fps, _interval;
  CAFrameRateRange _range;
}
@synthesize preferredFrameRateRange = _range, frameInterval = _interval, preferredFramesPerSecond = _fps;
+ (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)sel {
  CADisplayLink *l = [[self alloc] init];
  l->_target = target;
  l->_sel = sel;
  l->_interval = 1;
  return l;
}
static NSDate *nextFrame(void) {
  double now = apx_now();
  return [NSDate dateWithTimeIntervalSinceNow:(floor(now / FRAME) + 1) * FRAME - now];
}
- (void)_apxTick:(NSTimer *)t {
  [self _apxFire:floor(apx_now() / FRAME + 1e-3) * FRAME];
}
- (void)addToRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
  if (!_target || !loop) return;
  if (loop != [NSRunLoop mainRunLoop]) {
    if (_onLoop) return;
    if (!_timer)
      _timer = [[NSTimer alloc] initWithFireDate:_paused ? NSDate.distantFuture : nextFrame()
                                        interval:FRAME
                                          target:self
                                        selector:@selector(_apxTick:)
                                        userInfo:nil
                                         repeats:YES];
    [loop addTimer:_timer forMode:mode];
    return;
  }
  if (!apx_is_main_thread()) {
    dispatch_async(dispatch_get_main_queue(), ^{ [self addToRunLoop:loop forMode:mode]; });
    return;
  }
  if (_onLoop) return;
  _onLoop = YES;
  if (!gLinks) gLinks = [NSMutableArray array];
  [gLinks addObject:self];
  updateTimer();
}
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
  if (_timer) {
    [_timer invalidate];
    _timer = nil;
    return;
  }
  if (!apx_is_main_thread()) {  // after what was asked for before from there
    dispatch_async(dispatch_get_main_queue(), ^{ [self removeFromRunLoop:loop forMode:mode]; });
    return;
  }
  if (!_onLoop) return;
  _onLoop = NO;
  [gLinks removeObjectIdenticalTo:self];
}
- (void)invalidate {
  CADisplayLink *keep = self;
  [self removeFromRunLoop:nil forMode:nil];
  keep->_target = nil;
}
- (BOOL)_apxRuns {
  return _onLoop && !_paused;
}
- (double)_apxStep {
  double fps = _range.preferred > 0 ? _range.preferred : _range.maximum > 0 ? _range.maximum : _fps;
  if (fps > 0 && fps < 60) return round(60 / fps) * FRAME;
  return MAX(1, _interval) * FRAME;
}
- (void)_apxFire:(double)shown {
  if ((!_onLoop && !_timer) || _paused || !_target || shown < _next - FRAME / 4) return;
  _next = shown + [self _apxStep];
  _timestamp = shown;
  id target = _target;
  ((void (*)(id, SEL, CADisplayLink *))objc_msgSend)(target, _sel, self);
}
- (BOOL)isPaused {
  return _paused;
}
- (void)setPaused:(BOOL)paused {
  if (_paused == paused) return;
  _paused = paused;
  if (_timer) _timer.fireDate = paused ? NSDate.distantFuture : nextFrame();
  else if (apx_is_main_thread()) updateTimer();
  else dispatch_async(dispatch_get_main_queue(), ^{ updateTimer(); });
}
- (CFTimeInterval)timestamp {
  return _timestamp;
}
- (CFTimeInterval)targetTimestamp {
  return _timestamp + [self _apxStep];
}
- (CFTimeInterval)duration {
  return FRAME;
}
@end
