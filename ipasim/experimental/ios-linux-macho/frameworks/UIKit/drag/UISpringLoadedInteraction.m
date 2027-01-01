// A drag that rests on a spring-loaded view opens it, as a tap would. UNDOCUMENTED: how long it takes, and the standard
// look: dimmed while it is possible, flashing before it opens.
#import "Spring_Private.h"
#import "../collection/Collection_Private.h"
#import <objc/runtime.h>
#include "apx.h"

static const double kRest = 0.6, kFlash = 0.4;

@interface ApxSpringContext : NSObject <UISpringLoadedInteractionContext> {
 @package
  __weak UIWindow *_window;
  CGPoint _point;
}
@property (nonatomic) UISpringLoadedInteractionEffectState state;
@property (nonatomic, strong) UIView *targetView;
@property (nonatomic, strong) id targetItem;
@end
@implementation ApxSpringContext
- (CGPoint)locationInView:(UIView *)view { return view ? [view convertPoint:_point fromView:nil] : _point; }
@end

@interface ApxSpringBehavior : NSObject <UISpringLoadedInteractionBehavior>
@end
@implementation ApxSpringBehavior
- (BOOL)shouldAllowInteraction:(UISpringLoadedInteraction *)i withContext:(id<UISpringLoadedInteractionContext>)context { return YES; }
@end
@interface ApxSpringEffect : NSObject <UISpringLoadedInteractionEffect>
@end
@implementation ApxSpringEffect {
  __weak UIView *_dimmed;
  CGFloat _alpha;
}
- (void)interaction:(UISpringLoadedInteraction *)i didChangeWithContext:(id<UISpringLoadedInteractionContext>)context {
  UIView *old = _dimmed, *now = context.state == UISpringLoadedInteractionEffectStateInactive ? nil : context.targetView;
  if (old != now) {
    old.alpha = _alpha;
    _dimmed = now;
    _alpha = now.alpha;
  }
  CGFloat alpha = _alpha;
  if (context.state == UISpringLoadedInteractionEffectStatePossible) now.alpha = alpha * 0.7;
  else if (context.state == UISpringLoadedInteractionEffectStateActivated) now.alpha = alpha;
  else if (now)
    [UIView animateKeyframesWithDuration:kFlash delay:0 options:0 animations:^{
      for (int k = 0; k < 4; k++)
        [UIView addKeyframeWithRelativeStartTime:k / 4.0 relativeDuration:0.25 animations:^{ now.alpha = k % 2 ? alpha * 0.7 : alpha; }];
    } completion:nil];
}
@end

@implementation UISpringLoadedInteraction {
 @package
  void (^_handler)(UISpringLoadedInteraction *, id<UISpringLoadedInteractionContext>);
  ApxSpringContext *_context;  // while a drag is over the view and wanted there
  int _turn;                   // timers of before are void
  BOOL _opened;
}
@synthesize view = _view;
- (instancetype)initWithInteractionBehavior:(id<UISpringLoadedInteractionBehavior>)behavior interactionEffect:(id<UISpringLoadedInteractionEffect>)effect
                          activationHandler:(void (^)(UISpringLoadedInteraction *, id<UISpringLoadedInteractionContext>))handler {
  if ((self = [super init])) {
    _interactionBehavior = behavior ?: [ApxSpringBehavior new];
    _interactionEffect = effect ?: [ApxSpringEffect new];
    _handler = [handler copy];
  }
  return self;
}
- (instancetype)initWithActivationHandler:(void (^)(UISpringLoadedInteraction *, id<UISpringLoadedInteractionContext>))handler {
  return [self initWithInteractionBehavior:nil interactionEffect:nil activationHandler:handler];
}
- (void)willMoveToView:(UIView *)view { [self _apxStop]; }
- (void)didMoveToView:(UIView *)view { _view = view; }
- (void)_apxBe:(UISpringLoadedInteractionEffectState)state {
  _context.state = state;
  [_interactionEffect interaction:self didChangeWithContext:_context];
}
- (void)_apxStop {
  if (!_context) return;
  _turn++;
  [self _apxBe:UISpringLoadedInteractionEffectStateInactive];
  _context = nil;
  if ([_interactionBehavior respondsToSelector:@selector(interactionDidFinish:)]) [_interactionBehavior interactionDidFinish:self];
}
- (void)_apxAfter:(double)seconds do:(void (^)(UISpringLoadedInteraction *))block {
  int turn = _turn;
  __weak UISpringLoadedInteraction *weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    UISpringLoadedInteraction *me = weak;
    if (me && me->_turn == turn && me->_context) block(me);
  });
}
- (void)_apxDragged:(UIWindow *)window to:(CGPoint)point {
  ApxSpringContext *c = _context ?: [ApxSpringContext new];
  id item = c.targetItem;
  UIView *view = c.targetView;
  c->_window = window;
  c->_point = point;
  if (!_context) c.targetView = _view;
  BOOL wanted = [_interactionBehavior shouldAllowInteraction:self withContext:c];
  if (_context && (!wanted || (item && ![item isEqual:c.targetItem]))) {
    id new = c.targetItem;
    UIView *over = c.targetView;
    c.targetItem = item, c.targetView = view;
    [self _apxStop];
    c = [ApxSpringContext new];
    c->_window = window, c->_point = point;
    c.targetItem = new, c.targetView = over;
  }
  if (!wanted || _context) return;
  _context = c;
  [self _apxBe:UISpringLoadedInteractionEffectStatePossible];
  [self _apxAfter:kRest do:^(UISpringLoadedInteraction *me) {
    [me _apxBe:UISpringLoadedInteractionEffectStateActivating];
    [me _apxAfter:kFlash do:^(UISpringLoadedInteraction *i) {
      ApxSpringContext *now = i->_context;
      [i _apxBe:UISpringLoadedInteractionEffectStateActivated];
      if (i->_handler) i->_handler(i, now);
      if (i->_context != now) return;
      i->_context = nil;
      i->_turn++;
      i->_opened = YES;
      if ([i->_interactionBehavior respondsToSelector:@selector(interactionDidFinish:)]) [i->_interactionBehavior interactionDidFinish:i];
    }];
  }];
}
@end

void apx_spring_dragged(UIWindow *window, CGPoint point, BOOL on) {
  static __weak UISpringLoadedInteraction *over;
  UISpringLoadedInteraction *now = nil;
  for (UIView *v = on ? [window hitTest:point withEvent:nil] : nil; v && !now; v = v.superview)
    for (id<UIInteraction> i in v.interactions)
      if ([(id)i isKindOfClass:UISpringLoadedInteraction.class]) now = (UISpringLoadedInteraction *)i;
  UISpringLoadedInteraction *was = over;
  if (was && was != now) {
    [was _apxStop];
    was->_opened = NO;
  }
  over = now;
  // Once opened, it is only opened again after the drag has been elsewhere.
  if (now && !now->_opened) [now _apxDragged:window to:point];
}

// ---- The kit's own ----
@interface ApxSpringRows : NSObject <UISpringLoadedInteractionBehavior>
@end
@implementation ApxSpringRows
- (BOOL)shouldAllowInteraction:(UISpringLoadedInteraction *)i withContext:(id<UISpringLoadedInteractionContext>)context {
  UIView *list = i.view;
  CGPoint p = [context locationInView:list];
  if ([list isKindOfClass:UITableView.class]) {
    UITableView *t = (UITableView *)list;
    NSIndexPath *path = [t indexPathForRowAtPoint:p];
    if (!path) return NO;
    if (![path isEqual:context.targetItem]) context.targetItem = path, context.targetView = [t cellForRowAtIndexPath:path];
    id<UITableViewDelegate> d = t.delegate;
    return ![d respondsToSelector:@selector(tableView:shouldSpringLoadRowAtIndexPath:withContext:)] ||
           [d tableView:t shouldSpringLoadRowAtIndexPath:path withContext:context];
  }
  UICollectionView *c = (UICollectionView *)list;
  NSIndexPath *path = [c indexPathForItemAtPoint:p];
  if (!path) return NO;
  if (![path isEqual:context.targetItem]) context.targetItem = path, context.targetView = [c cellForItemAtIndexPath:path];
  id<UICollectionViewDelegate> d = c.delegate;
  return ![d respondsToSelector:@selector(collectionView:shouldSpringLoadItemAtIndexPath:withContext:)] ||
         [d collectionView:c shouldSpringLoadItemAtIndexPath:path withContext:context];
}
@end
@interface UITableView (ApxSpring)
- (void)_apxUserSelects:(NSIndexPath *)path;
@end
@interface UISegmentedControl (ApxSpring)
- (NSInteger)_apxSegmentAt:(CGPoint)p;
@end

static const char kSpring;
static BOOL springs(UIView *view) { return objc_getAssociatedObject(view, &kSpring) != nil; }
static void set_springs(UIView *view, BOOL on, id<UISpringLoadedInteractionBehavior> behavior, void (^open)(id view, id<UISpringLoadedInteractionContext>)) {
  UISpringLoadedInteraction *old = objc_getAssociatedObject(view, &kSpring);
  if (on == (old != nil)) return;
  if (old) [view removeInteraction:old];
  UISpringLoadedInteraction *new = !on ? nil : [[UISpringLoadedInteraction alloc] initWithInteractionBehavior:behavior interactionEffect:nil
      activationHandler:^(UISpringLoadedInteraction *i, id<UISpringLoadedInteractionContext> context) { if (i.view) open(i.view, context); }];
  if (new) [view addInteraction:new];
  objc_setAssociatedObject(view, &kSpring, new, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
@implementation UIButton (UISpringLoadedInteraction)
- (BOOL)isSpringLoaded { return springs(self); }
- (void)setSpringLoaded:(BOOL)on {
  set_springs(self, on, nil, ^(UIButton *b, id<UISpringLoadedInteractionContext> c) { if (b.enabled) [b sendActionsForControlEvents:UIControlEventTouchUpInside | UIControlEventPrimaryActionTriggered]; });
}
@end
@implementation UISegmentedControl (UISpringLoadedInteraction)
- (BOOL)isSpringLoaded { return springs(self); }
- (void)setSpringLoaded:(BOOL)on {
  set_springs(self, on, nil, ^(UISegmentedControl *s, id<UISpringLoadedInteractionContext> c) {
    NSInteger at = [s _apxSegmentAt:[c locationInView:s]];
    if (at == UISegmentedControlNoSegment || at == s.selectedSegmentIndex || ![s isEnabledForSegmentAtIndex:(NSUInteger)at]) return;
    s.selectedSegmentIndex = at;
    [s sendActionsForControlEvents:UIControlEventValueChanged];
  });
}
@end
@implementation UITabBar (UISpringLoadedInteraction)
- (BOOL)isSpringLoaded { return springs(self); }
- (void)setSpringLoaded:(BOOL)on {
  set_springs(self, on, nil, ^(UITabBar *bar, id<UISpringLoadedInteractionContext> c) {
    for (UIView *v = [bar hitTest:[c locationInView:bar] withEvent:nil]; v && v != bar; v = v.superview)
      if ([v isKindOfClass:UIControl.class]) return [(UIControl *)v sendActionsForControlEvents:UIControlEventTouchUpInside];
  });
}
@end
@implementation UITableView (UISpringLoadedInteraction)
- (BOOL)isSpringLoaded { return springs(self); }
- (void)setSpringLoaded:(BOOL)on {
  set_springs(self, on, [ApxSpringRows new], ^(UITableView *t, id<UISpringLoadedInteractionContext> c) { [t _apxUserSelects:c.targetItem]; });
}
@end
@implementation UICollectionView (UISpringLoadedInteraction)
- (BOOL)isSpringLoaded { return springs(self); }
- (void)setSpringLoaded:(BOOL)on {
  set_springs(self, on, [ApxSpringRows new], ^(UICollectionView *v, id<UISpringLoadedInteractionContext> c) { [v _apxTapped:c.targetItem]; });
}
@end
