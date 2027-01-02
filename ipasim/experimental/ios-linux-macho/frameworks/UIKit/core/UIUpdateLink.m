// Update links: Core Animation tells of the steps of an update (ApxCAPhase), and those that are on the screen run their actions. Events are
// delivered as they come and not at an update, so the two phases around them follow each other. There are no events of low latency here:
// what a link wishes in that way is kept, and those phases never come.
#import <UIKit/UIKit.h>
#include "UIKitCore_Private.h"
#include <objc/message.h>
#import "../../QuartzCore/QuartzCore_Private.h"

static const double kFrame = 1.0 / 60;
static NSHashTable<UIUpdateLink *> *gLinks;
static double gModel;    // 0 outside of an update
static int gReached = -1;  // the last phase of this update

@implementation UIUpdateActionPhase {
 @package
  int _at;
}
static UIUpdateActionPhase *phase(int at) {
  static NSMutableArray *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    all = [NSMutableArray array];
    for (int i = 0; i < 12; i++) {
      UIUpdateActionPhase *p = [[UIUpdateActionPhase alloc] _apxInitAt:i];
      [all addObject:p];
    }
  });
  return all[at];
}
- (instancetype)_apxInitAt:(int)at __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _at = at;
  return self;
}
enum { Scheduled, BeforeEvents, AfterEvents, BeforeLinks, AfterLinks, BeforeCommit, AfterCommit, BeforeLowEvents, AfterLowEvents, BeforeLowCommit, AfterLowCommit, Complete };
+ (UIUpdateActionPhase *)afterUpdateScheduled { return phase(Scheduled); }
+ (UIUpdateActionPhase *)beforeEventDispatch { return phase(BeforeEvents); }
+ (UIUpdateActionPhase *)afterEventDispatch { return phase(AfterEvents); }
+ (UIUpdateActionPhase *)beforeCADisplayLinkDispatch { return phase(BeforeLinks); }
+ (UIUpdateActionPhase *)afterCADisplayLinkDispatch { return phase(AfterLinks); }
+ (UIUpdateActionPhase *)beforeCATransactionCommit { return phase(BeforeCommit); }
+ (UIUpdateActionPhase *)afterCATransactionCommit { return phase(AfterCommit); }
+ (UIUpdateActionPhase *)beforeLowLatencyEventDispatch { return phase(BeforeLowEvents); }
+ (UIUpdateActionPhase *)afterLowLatencyEventDispatch { return phase(AfterLowEvents); }
+ (UIUpdateActionPhase *)beforeLowLatencyCATransactionCommit { return phase(BeforeLowCommit); }
+ (UIUpdateActionPhase *)afterLowLatencyCATransactionCommit { return phase(AfterLowCommit); }
+ (UIUpdateActionPhase *)afterUpdateComplete { return phase(Complete); }
@end

@implementation UIUpdateInfo
static UIUpdateInfo *current(void) {
  if (!gModel) return nil;
  UIUpdateInfo *i = [[UIUpdateInfo alloc] init];
  i->_modelTime = gModel;
  // UNDOCUMENTED how far apart they are: a frame for the app, and one until it is seen.
  i->_completionDeadlineTime = gModel + kFrame;
  i->_estimatedPresentationTime = gModel + 2 * kFrame;
  return i;
}
+ (instancetype)currentUpdateInfoForWindowScene:(UIWindowScene *)scene { return scene ? current() : nil; }
+ (instancetype)currentUpdateInfoForView:(UIView *)view { return view.window ? current() : nil; }
@end

@interface ApxUpdateAction : NSObject {
 @public
  int _phase;
  void (^_handler)(UIUpdateLink *, UIUpdateInfo *);
  __weak id _target;
  SEL _selector;
}
@end
@implementation ApxUpdateAction
@end
// The display link's target, which does not keep the update link.
@interface ApxUpdatePulse : NSObject
@end
@implementation ApxUpdatePulse
- (void)pulse:(CADisplayLink *)link { ApxCAUpdate(); }
@end

@implementation UIUpdateLink {
 @package
  __weak UIView *_view;
  __weak UIWindowScene *_scene;
  NSMutableArray<ApxUpdateAction *> *_actions;
  CADisplayLink *_pulse;  // while it asks for updates all the time
}
@synthesize preferredFrameRateRange = _range;
- (instancetype)_apxInit __attribute__((objc_method_family(init))) { return [super init]; }

static void run(int from, int to);
static void step(int what) {
  if (!gLinks.count) {
    gReached = -1, gModel = 0;
    return;
  }
  switch (what) {
    case ApxPhaseFrame: run(Scheduled, BeforeLinks); break;
    case ApxPhaseLinked:
      run(AfterLinks, AfterLinks);
      ApxCAUpdate();  // an animation needs no commit, and its frames are updates too
      break;
    case ApxPhaseCommit: run(MAX(gReached + 1, 0), BeforeCommit); break;  // a change that came without a frame of its own is an update as well
    case ApxPhaseCommitted:
      run(AfterCommit, AfterCommit);
      run(Complete, Complete);
      gReached = -1, gModel = 0;
  }
}
static void run(int from, int to) {
  if (from <= gReached) return;  // a second frame before the commit
  if (!gModel) gModel = CACurrentMediaTime();
  for (int p = from; p <= to; p++) {
    gReached = p;
    for (UIUpdateLink *l in gLinks.allObjects) {
      if (l._apxRuns) [l _apxRun:p];
    }
  }
}
- (BOOL)_apxRuns {
  if (!_enabled) return NO;
  UIWindow *w = _view.window;
  return _view ? w && !w.hidden : _scene != nil;
}
- (void)_apxRun:(int)p {
  for (ApxUpdateAction *a in [_actions copy]) {
    if (a->_phase != p) continue;
    if (a->_handler) a->_handler(self, current());
    else if (a->_target) ((void (*)(id, SEL, UIUpdateLink *, UIUpdateInfo *))objc_msgSend)(a->_target, a->_selector, self, current());
  }
}
static UIUpdateLink *make(UIView *view, UIWindowScene *scene) {
  UIUpdateLink *l = [[UIUpdateLink alloc] _apxInit];
  l->_view = view, l->_scene = scene;
  l->_enabled = YES;
  l->_actions = [NSMutableArray array];
  if (!gLinks) gLinks = [NSHashTable weakObjectsHashTable];
  ApxCAPhase = step;
  [gLinks addObject:l];
  return l;
}
- (void)dealloc { [_pulse invalidate]; }
+ (UIUpdateLink *)updateLinkForWindowScene:(UIWindowScene *)scene { return make(nil, scene); }
+ (UIUpdateLink *)updateLinkForWindowScene:(UIWindowScene *)scene actionHandler:(void (^)(UIUpdateLink *, UIUpdateInfo *))handler {
  UIUpdateLink *l = make(nil, scene);
  [l addActionWithHandler:handler];
  return l;
}
+ (UIUpdateLink *)updateLinkForWindowScene:(UIWindowScene *)scene actionTarget:(id)target selector:(SEL)selector {
  UIUpdateLink *l = make(nil, scene);
  [l addActionWithTarget:target selector:selector];
  return l;
}
+ (UIUpdateLink *)updateLinkForView:(UIView *)view { return make(view, nil); }
+ (UIUpdateLink *)updateLinkForView:(UIView *)view actionHandler:(void (^)(UIUpdateLink *, UIUpdateInfo *))handler {
  UIUpdateLink *l = make(view, nil);
  [l addActionWithHandler:handler];
  return l;
}
+ (UIUpdateLink *)updateLinkForView:(UIView *)view actionTarget:(id)target selector:(SEL)selector {
  UIUpdateLink *l = make(view, nil);
  [l addActionWithTarget:target selector:selector];
  return l;
}
- (ApxUpdateAction *)_apxAdd:(UIUpdateActionPhase *)phase {
  ApxUpdateAction *a = [ApxUpdateAction new];
  a->_phase = phase->_at;
  [_actions addObject:a];
  return a;
}
- (void)addActionToPhase:(UIUpdateActionPhase *)phase handler:(void (^)(UIUpdateLink *, UIUpdateInfo *))handler {
  [self _apxAdd:phase]->_handler = [handler copy];
}
- (void)addActionToPhase:(UIUpdateActionPhase *)phase target:(id)target selector:(SEL)selector {
  ApxUpdateAction *a = [self _apxAdd:phase];
  a->_target = target;
  a->_selector = selector;
}
- (void)addActionWithHandler:(void (^)(UIUpdateLink *, UIUpdateInfo *))handler {
  [self addActionToPhase:UIUpdateActionPhase.beforeCADisplayLinkDispatch handler:handler];
}
- (void)addActionWithTarget:(id)target selector:(SEL)selector {
  [self addActionToPhase:UIUpdateActionPhase.beforeCADisplayLinkDispatch target:target selector:selector];
}
- (UIUpdateInfo *)currentUpdateInfo { return self._apxRuns ? current() : nil; }
- (void)_apxPulseNeeded {
  BOOL wanted = _enabled && _requiresContinuousUpdates;
  if (wanted && !_pulse) {
    _pulse = [CADisplayLink displayLinkWithTarget:[ApxUpdatePulse new] selector:@selector(pulse:)];
    _pulse.preferredFrameRateRange = _range;
    [_pulse addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  } else if (!wanted && _pulse) {
    [_pulse invalidate];
    _pulse = nil;
  }
}
- (void)setEnabled:(BOOL)enabled {
  _enabled = enabled;
  [self _apxPulseNeeded];
}
- (void)setRequiresContinuousUpdates:(BOOL)continuous {
  _requiresContinuousUpdates = continuous;
  [self _apxPulseNeeded];
}
- (void)setPreferredFrameRateRange:(CAFrameRateRange)range {
  _range = range;
  _pulse.preferredFrameRateRange = range;
}
@end
