// Drag and drop, all of it within the app, as there is no other one. A press on a view with a drag interaction asks for items
// and lifts a picture of them, which then follows the finger. The drop interaction under the finger says what it would do.
#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import "Spring_Private.h"
#include "apx.h"

@implementation UIDragItem
- (instancetype)initWithItemProvider:(NSItemProvider *)provider {
  if ((self = [super init])) _itemProvider = provider;
  return self;
}
@end
@implementation UIDropProposal
- (instancetype)initWithDropOperation:(UIDropOperation)operation {
  if ((self = [super init])) _operation = operation;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UIDropProposal *copy = [[self.class alloc] initWithDropOperation:_operation];
  copy.precise = _precise;
  copy.prefersFullSizePreview = _prefersFullSizePreview;
  return copy;
}
@end

@interface ApxDragAnimator : NSObject <UIDragAnimating>
- (void)run:(double)duration then:(void (^)(void))done;
@end
@implementation ApxDragAnimator {
  NSMutableArray *_animations, *_completions;
}
- (instancetype)init {
  if ((self = [super init])) {
    _animations = [NSMutableArray array];
    _completions = [NSMutableArray array];
  }
  return self;
}
- (void)addAnimations:(void (^)(void))animations { [_animations addObject:[animations copy]]; }
- (void)addCompletion:(void (^)(UIViewAnimatingPosition))completion { [_completions addObject:[completion copy]]; }
- (void)run:(double)duration then:(void (^)(void))done {
  [UIView animateWithDuration:duration animations:^{
    for (void (^change)(void) in self->_animations) change();
  } completion:^(BOOL finished) {
    for (void (^told)(UIViewAnimatingPosition) in self->_completions) told(UIViewAnimatingPositionEnd);
    if (done) done();
  }];
}
@end

@interface UIDragInteraction () <UIGestureRecognizerDelegate>
@end

// One for the drag and the drop side.
@interface ApxDragSession : NSObject <UIDragSession, UIDropSession>
@property (nonatomic, weak) UIDragInteraction *from;
@property (nonatomic, strong) NSArray<UIDragItem *> *items;
@property (nonatomic, weak) UIWindow *window;
@property (nonatomic) CGPoint point;  // in the window
@end
static __weak ApxDragSession *running;

@implementation ApxDragSession {
  UIView *_lifted;  // what follows the finger, in the window
  CGPoint _start, _grip;
  UITargetedDragPreview *_preview;
  UIDropInteraction *_over;
  UIDropProposal *_proposal;
  NSHashTable<UIDropInteraction *> *_entered;
  BOOL _began;
}
@synthesize localContext = _localContext, progressIndicatorStyle = _progressIndicatorStyle, progress = _progress;
- (id<UIDragSession>)localDragSession { return self; }
- (CGPoint)locationInView:(UIView *)view { return [view convertPoint:_point fromView:nil]; }
- (BOOL)allowsMoveOperation {
  id<UIDragInteractionDelegate> d = _from.delegate;
  return ![d respondsToSelector:@selector(dragInteraction:sessionAllowsMoveOperation:)] || [d dragInteraction:_from sessionAllowsMoveOperation:self];
}
- (BOOL)isRestrictedToDraggingApplication {
  id<UIDragInteractionDelegate> d = _from.delegate;
  return [d respondsToSelector:@selector(dragInteraction:sessionIsRestrictedToDraggingApplication:)] &&
         [d dragInteraction:_from sessionIsRestrictedToDraggingApplication:self];
}
- (BOOL)hasItemsConformingToTypeIdentifiers:(NSArray<NSString *> *)types {
  for (UIDragItem *item in _items) for (NSString *type in types) if ([item.itemProvider hasItemConformingToTypeIdentifier:type]) return YES;
  return NO;
}
- (BOOL)canLoadObjectsOfClass:(Class<NSItemProviderReading>)kind {
  for (UIDragItem *item in _items) if ([item.itemProvider canLoadObjectOfClass:kind]) return YES;
  return NO;
}
- (NSProgress *)loadObjectsOfClass:(Class<NSItemProviderReading>)kind completion:(void (^)(NSArray<__kindof id<NSItemProviderReading>> *))completion {
  NSMutableArray *slots = [NSMutableArray array];
  dispatch_group_t group = dispatch_group_create();
  NSProgress *all = [NSProgress progressWithTotalUnitCount:(int64_t)_items.count];
  for (UIDragItem *item in _items) {
    if (![item.itemProvider canLoadObjectOfClass:kind]) { all.completedUnitCount++; continue; }
    NSUInteger slot = slots.count;
    [slots addObject:NSNull.null];
    dispatch_group_enter(group);
    [item.itemProvider loadObjectOfClass:kind completionHandler:^(id object, NSError *error) {
      @synchronized (slots) {
        if (object) slots[slot] = object;
        all.completedUnitCount++;
      }
      dispatch_group_leave(group);
    }];
  }
  dispatch_group_notify(group, dispatch_get_main_queue(), ^{
    [slots removeObjectIdenticalTo:NSNull.null];
    completion(slots);
  });
  return all;
}

// ---- The picture ----
- (UITargetedDragPreview *)_previewOf:(UIDragItem *)item {
  id<UIDragInteractionDelegate> d = _from.delegate;
  if ([d respondsToSelector:@selector(dragInteraction:previewForLiftingItem:session:)]) return [d dragInteraction:_from previewForLiftingItem:item session:self];
  UIView *from = _from.view;
  UIDragPreview *own = item.previewProvider ? item.previewProvider() : nil;
  if (!own.view || !from.superview) return [[UITargetedDragPreview alloc] initWithView:from];
  return [[UITargetedDragPreview alloc] initWithView:own.view parameters:own.parameters ?: [UIDragPreviewParameters new]
                                              target:[[UIDragPreviewTarget alloc] initWithContainer:from.superview center:from.center]];
}
- (void)liftAt:(CGPoint)point {
  _point = _start = point;
  _entered = [NSHashTable weakObjectsHashTable];
  _progressIndicatorStyle = UIDropSessionProgressIndicatorStyleDefault;
  _progress = [NSProgress progressWithTotalUnitCount:0];
  UIDragItem *first = _items.firstObject;
  _preview = [self _previewOf:first];
  UIView *view = _preview.view;
  if (!view) return;
  CGRect shown = _preview.parameters.visiblePath ? _preview.parameters.visiblePath.bounds : view.bounds;
  UIView *copy = view.window ? [view resizableSnapshotViewFromRect:shown afterScreenUpdates:NO withCapInsets:UIEdgeInsetsZero] : view;
  _lifted = [[UIView alloc] initWithFrame:CGRectMake(0, 0, shown.size.width, shown.size.height)];
  _lifted.userInteractionEnabled = NO;
  copy.frame = _lifted.bounds;
  [_lifted addSubview:copy];
  _lifted.layer.shadowOpacity = 0.25f;
  _lifted.layer.shadowRadius = 8;
  _lifted.layer.shadowPath = [UIBezierPath bezierPathWithRect:_lifted.bounds].CGPath;
  UIPreviewTarget *target = _preview.target;
  _lifted.center = [target.container convertPoint:target.center toView:nil];
  _grip = CGPointMake(_lifted.center.x - point.x, _lifted.center.y - point.y);
  [_window addSubview:_lifted];
  if (_items.count > 1) {
    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(shown.size.width - 12, -12, 24, 24)];
    badge.text = [NSString stringWithFormat:@"%lu", (unsigned long)_items.count];
    badge.textColor = UIColor.whiteColor;
    badge.backgroundColor = UIColor.systemRedColor;
    badge.textAlignment = NSTextAlignmentCenter;
    badge.font = [UIFont systemFontOfSize:13];
    badge.layer.cornerRadius = 12;
    badge.clipsToBounds = YES;
    [_lifted addSubview:badge];
  }
  ApxDragAnimator *animator = [ApxDragAnimator new];
  UIView *lifted = _lifted;
  [animator addAnimations:^{ lifted.transform = CGAffineTransformMakeScale(1.05, 1.05); }];
  id<UIDragInteractionDelegate> d = _from.delegate;
  if ([d respondsToSelector:@selector(dragInteraction:willAnimateLiftWithAnimator:session:)]) [d dragInteraction:_from willAnimateLiftWithAnimator:animator session:self];
  [animator run:0.2 then:nil];
}

// ---- The way ----
- (UIDropInteraction *)_target {
  for (UIView *v = [_window hitTest:_point withEvent:nil]; v; v = v.superview) {
    if ([v conformsToProtocol:@protocol(UITextDroppable)]) (void)((UIView<UITextDroppable> *)v).textDropInteraction;  // now it has one
    for (id<UIInteraction> i in v.interactions.reverseObjectEnumerator) {
      if (![(id)i isKindOfClass:UIDropInteraction.class]) continue;
      UIDropInteraction *drop = (UIDropInteraction *)i;
      id<UIDropInteractionDelegate> d = drop.delegate;
      if (![d respondsToSelector:@selector(dropInteraction:canHandleSession:)] || [d dropInteraction:drop canHandleSession:self]) return drop;
    }
  }
  return nil;
}
- (void)moveTo:(CGPoint)point {
  _point = point;
  UIDragInteraction *from = _from;
  id<UIDragInteractionDelegate> d = from.delegate;
  if (!_began) {
    if (hypot(point.x - _start.x, point.y - _start.y) < 10) return;
    _began = YES;
    for (UIView *v = from.view; v; v = v.superview)  // a menu that the same press opened
      for (id<UIInteraction> i in v.interactions) if ([(id)i isKindOfClass:UIContextMenuInteraction.class]) [(UIContextMenuInteraction *)i dismissMenu];
    if ([d respondsToSelector:@selector(dragInteraction:sessionWillBegin:)]) [d dragInteraction:from sessionWillBegin:self];
  }
  _lifted.center = CGPointMake(point.x + _grip.x, point.y + _grip.y);
  if ([d respondsToSelector:@selector(dragInteraction:sessionDidMove:)]) [d dragInteraction:from sessionDidMove:self];
  apx_spring_dragged(_window, point, YES);
  UIDropInteraction *target = [self _target];
  if (target != _over) {
    id<UIDropInteractionDelegate> old = _over.delegate, new = target.delegate;
    if ([old respondsToSelector:@selector(dropInteraction:sessionDidExit:)]) [old dropInteraction:_over sessionDidExit:self];
    _over = target;
    if (target) [_entered addObject:target];
    if ([new respondsToSelector:@selector(dropInteraction:sessionDidEnter:)]) [new dropInteraction:target sessionDidEnter:self];
  }
  id<UIDropInteractionDelegate> to = target.delegate;
  _proposal = [to respondsToSelector:@selector(dropInteraction:sessionDidUpdate:)] ? [to dropInteraction:target sessionDidUpdate:self] : nil;
}
- (void)endDropping:(BOOL)drop {
  apx_spring_dragged(_window, _point, NO);
  UIDragInteraction *from = _from;
  id<UIDragInteractionDelegate> d = from.delegate;
  UIDropInteraction *target = _over;
  id<UIDropInteractionDelegate> to = target.delegate;
  // As documented, a move that the source does not allow is none.
  UIDropOperation operation = drop && target ? _proposal.operation : UIDropOperationCancel;
  if (operation == UIDropOperationMove && !self.allowsMoveOperation) operation = UIDropOperationForbidden;
  BOOL taken = operation == UIDropOperationCopy || operation == UIDropOperationMove;
  UIView *lifted = _lifted;
  NSArray *entered = _entered.allObjects;
  BOOL began = _began;
  void (^told)(void) = ^{
    [lifted removeFromSuperview];
    if (began && [d respondsToSelector:@selector(dragInteraction:session:didEndWithOperation:)]) [d dragInteraction:from session:self didEndWithOperation:operation];
    if (taken && [to respondsToSelector:@selector(dropInteraction:concludeDrop:)]) [to dropInteraction:target concludeDrop:self];
    for (UIDropInteraction *each in entered)
      if ([each.delegate respondsToSelector:@selector(dropInteraction:sessionDidEnd:)]) [each.delegate dropInteraction:each sessionDidEnd:self];
    if (taken && [d respondsToSelector:@selector(dragInteraction:sessionDidTransferItems:)]) [d dragInteraction:from sessionDidTransferItems:self];
  };
  if (began && [d respondsToSelector:@selector(dragInteraction:session:willEndWithOperation:)]) [d dragInteraction:from session:self willEndWithOperation:operation];
  ApxDragAnimator *animator = [ApxDragAnimator new];
  UITargetedDragPreview *end = _preview;
  if (taken) {
    if ([to respondsToSelector:@selector(dropInteraction:performDrop:)]) [to dropInteraction:target performDrop:self];
    else apx_log("UIDropInteraction: the delegate has no dropInteraction:performDrop:");
    end = [end retargetedPreviewWithTarget:[[UIDragPreviewTarget alloc] initWithContainer:_window center:lifted.center]];
    if ([to respondsToSelector:@selector(dropInteraction:previewForDroppingItem:withDefault:)])
      end = [to dropInteraction:target previewForDroppingItem:_items.firstObject withDefault:end];
    if ([to respondsToSelector:@selector(dropInteraction:item:willAnimateDropWithAnimator:)])
      for (UIDragItem *item in _items) [to dropInteraction:target item:item willAnimateDropWithAnimator:animator];
    [animator addAnimations:^{ lifted.alpha = 0; }];
  } else {
    if (began && [d respondsToSelector:@selector(dragInteraction:previewForCancellingItem:withDefault:)])
      end = [d dragInteraction:from previewForCancellingItem:_items.firstObject withDefault:end];
    if (began && [d respondsToSelector:@selector(dragInteraction:item:willAnimateCancelWithAnimator:)])
      for (UIDragItem *item in _items) [d dragInteraction:from item:item willAnimateCancelWithAnimator:animator];
  }
  UIPreviewTarget *place = end.target;
  [animator addAnimations:^{
    if (place.container.window) lifted.center = [place.container convertPoint:place.center toView:nil];
    lifted.transform = place ? place.transform : CGAffineTransformIdentity;
  }];
  [animator run:0.25 then:told];
}
@end

@implementation UIDragInteraction {
  UILongPressGestureRecognizer *_press;
  ApxDragSession *_session;
}
@synthesize view = _view;
// GUESS: a phone has it on since other apps can take what is dragged (iOS 15).
+ (BOOL)isEnabledByDefault { return YES; }
- (instancetype)initWithDelegate:(id<UIDragInteractionDelegate>)delegate {
  if ((self = [super init])) {
    _delegate = delegate;
    _enabled = UIDragInteraction.enabledByDefault;
  }
  return self;
}
- (void)setEnabled:(BOOL)enabled {
  _enabled = enabled;
  _press.enabled = enabled;
}
- (void)willMoveToView:(UIView *)view {
  if (_press) [_press.view removeGestureRecognizer:_press];
  _press = nil;
}
- (void)didMoveToView:(UIView *)view {
  _view = view;
  if (!view) return;
  _press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPressed:)];
  _press.delegate = self;
  _press.enabled = _enabled;
  [view addGestureRecognizer:_press];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)press shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
  return [other isKindOfClass:UILongPressGestureRecognizer.class] && !_session;  // that of a menu
}
- (void)_apxPressed:(UILongPressGestureRecognizer *)press {
  UIWindow *window = _view.window;
  CGPoint point = [press locationInView:window];
  switch (press.state) {
    case UIGestureRecognizerStateBegan: {
      if (running || !window) return;
      ApxDragSession *session = [ApxDragSession new];
      session.from = self;
      session.window = window;
      session.point = point;
      session.items = [_delegate dragInteraction:self itemsForBeginningSession:session];
      if (!session.items.count) return;
      running = _session = session;
      [session liftAt:point];
      break;
    }
    case UIGestureRecognizerStateChanged: [_session moveTo:point]; break;
    case UIGestureRecognizerStateEnded: case UIGestureRecognizerStateCancelled: case UIGestureRecognizerStateFailed: {
      ApxDragSession *session = _session;
      _session = nil;
      running = nil;
      [session endDropping:press.state == UIGestureRecognizerStateEnded];
      break;
    }
    default: break;
  }
}
@end

@implementation UIDropInteraction
@synthesize view = _view;
- (instancetype)initWithDelegate:(id<UIDropInteractionDelegate>)delegate {
  if ((self = [super init])) _delegate = delegate;
  return self;
}
- (void)willMoveToView:(UIView *)view {}
- (void)didMoveToView:(UIView *)view { _view = view; }
@end
