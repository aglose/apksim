#import "Format_Private.h"
#include <objc/message.h>

NSNotificationName const NSUndoManagerCheckpointNotification = @"NSUndoManagerCheckpointNotification",
                         NSUndoManagerWillUndoChangeNotification = @"NSUndoManagerWillUndoChangeNotification",
                         NSUndoManagerWillRedoChangeNotification = @"NSUndoManagerWillRedoChangeNotification",
                         NSUndoManagerDidUndoChangeNotification = @"NSUndoManagerDidUndoChangeNotification",
                         NSUndoManagerDidRedoChangeNotification = @"NSUndoManagerDidRedoChangeNotification",
                         NSUndoManagerDidOpenUndoGroupNotification = @"NSUndoManagerDidOpenUndoGroupNotification",
                         NSUndoManagerWillCloseUndoGroupNotification = @"NSUndoManagerWillCloseUndoGroupNotification",
                         NSUndoManagerDidCloseUndoGroupNotification = @"NSUndoManagerDidCloseUndoGroupNotification";
NSString *const NSUndoManagerGroupIsDiscardableKey = @"NSUndoManagerGroupIsDiscardableKey";

// One thing to undo. The target is not kept alive.
@interface APXUndoAction : NSObject {
 @package
  __weak id _target;
  void (^_run)(id target);
}
@end
@implementation APXUndoAction
@end

@interface APXUndoGroup : NSObject {
 @package
  APXUndoGroup *_parent;    // while open
  NSMutableArray *_items;   // actions and closed groups
  NSString *_name;
  BOOL _discardable;
}
@end
@implementation APXUndoGroup
- (instancetype)init {
  if ((self = [super init])) _items = [NSMutableArray array];
  return self;
}
- (void)run {
  for (id item in _items.reverseObjectEnumerator) {
    if ([item isKindOfClass:[APXUndoGroup class]]) {
      [item run];
      continue;
    }
    APXUndoAction *action = item;
    id target = action->_target;
    if (target) action->_run(target);
  }
}
- (void)removeTarget:(id)target {
  for (NSUInteger i = _items.count; i-- > 0;) {
    id item = _items[i];
    if ([item isKindOfClass:[APXUndoGroup class]]) {
      [item removeTarget:target];
      if (!((APXUndoGroup *)item)->_items.count) [_items removeObjectAtIndex:i];
    } else if (((APXUndoAction *)item)->_target == target) {
      [_items removeObjectAtIndex:i];
    }
  }
}
@end

// Stands in for the target: the message it gets is what undoing sends.
@interface APXUndoRecorder : NSProxy {
 @package
  NSUndoManager *_manager;
  id _target;
}
@end

@interface NSUndoManager ()
- (void)apx_register:(id)target run:(void (^)(id target))run;
@end

@implementation APXUndoRecorder
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
  return [_target methodSignatureForSelector:selector];
}
- (BOOL)respondsToSelector:(SEL)selector { return [_target respondsToSelector:selector]; }
- (void)forwardInvocation:(NSInvocation *)invocation {
  id target = _target;
  invocation.target = nil;  // not retained with the arguments
  [invocation retainArguments];
  [_manager apx_register:target run:^(id t) {
    [invocation invokeWithTarget:t];
    invocation.target = nil;
  }];
}
@end

@implementation NSUndoManager {
  NSMutableArray<APXUndoGroup *> *_undo, *_redo;
  APXUndoGroup *_open;
  NSInteger _level, _disabled;
  NSUInteger _levels;
  BOOL _byEvent, _undoing, _redoing, _scheduled;
  NSArray<NSRunLoopMode> *_modes;
}
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _undo = [NSMutableArray array], _redo = [NSMutableArray array];
  _byEvent = YES;
  _modes = @[NSDefaultRunLoopMode];
  return self;
}
- (void)dealloc { [NSRunLoop.currentRunLoop cancelPerformSelectorsWithTarget:self]; }

static void post(NSUndoManager *self, NSNotificationName name, NSDictionary *info) {
  [NSNotificationCenter.defaultCenter postNotificationName:name object:self userInfo:info];
}

// ---- Groups ----
- (NSInteger)groupingLevel { return _level; }
- (BOOL)groupsByEvent { return _byEvent; }
- (void)setGroupsByEvent:(BOOL)by { _byEvent = by; }
- (NSArray<NSRunLoopMode> *)runLoopModes { return _modes; }
- (void)setRunLoopModes:(NSArray<NSRunLoopMode> *)modes { _modes = [modes copy]; }
- (NSUInteger)levelsOfUndo { return _levels; }
- (void)setLevelsOfUndo:(NSUInteger)levels {
  _levels = levels;
  [self apx_trim];
}
- (void)apx_trim {
  if (!_levels) return;
  if (_undo.count > _levels) [_undo removeObjectsInRange:NSMakeRange(0, _undo.count - _levels)];
  if (_redo.count > _levels) [_redo removeObjectsInRange:NSMakeRange(0, _redo.count - _levels)];
}

- (void)apx_begin {
  APXUndoGroup *group = [APXUndoGroup new];
  group->_parent = _open;
  _open = group;
  _level++;
  post(self, NSUndoManagerDidOpenUndoGroupNotification, nil);
}
- (void)beginUndoGrouping {
  // A group of the app's own is inside the event's.
  if (!_level && _byEvent && !_undoing && !_redoing) [self apx_beginEvent];
  if (_level) post(self, NSUndoManagerCheckpointNotification, nil);
  [self apx_begin];
}
- (void)apx_beginEvent {
  [self apx_begin];
  if (_scheduled) return;
  _scheduled = YES;
  [NSRunLoop.currentRunLoop performSelector:@selector(apx_endEvent)
                                     target:self
                                   argument:nil
                                      order:NSUndoCloseGroupingRunLoopOrdering
                                      modes:_modes];
}
- (void)apx_endEvent {
  _scheduled = NO;
  if (_level == 1) [self endUndoGrouping];
}
- (void)endUndoGrouping {
  if (!_open) APXRaise(NSInternalInconsistencyException, @"endUndoGrouping called with no matching begin");
  post(self, NSUndoManagerCheckpointNotification, nil);
  APXUndoGroup *group = _open;
  post(self, NSUndoManagerWillCloseUndoGroupNotification,
       group->_discardable ? @{NSUndoManagerGroupIsDiscardableKey: @YES} : nil);
  _open = group->_parent;
  group->_parent = nil;
  _level--;
  if (_open) {
    [_open->_items addObject:group];
    if (!_open->_name) _open->_name = group->_name;
  } else {
    [_undoing ? _redo : _undo addObject:group];
    [self apx_trim];
  }
  post(self, NSUndoManagerDidCloseUndoGroupNotification, nil);
}

- (void)disableUndoRegistration { _disabled++; }
- (void)enableUndoRegistration {
  if (!_disabled) APXRaise(NSInternalInconsistencyException, @"enableUndoRegistration called with no matching disable");
  _disabled--;
}
- (BOOL)isUndoRegistrationEnabled { return _disabled == 0; }

// ---- Registering ----
- (void)apx_register:(id)target run:(void (^)(id target))run {
  if (_disabled) return;
  if (!target)
    APXRaise(NSInvalidArgumentException, @"*** %@: nil target",
             APXMethodName(self, @selector(registerUndoWithTarget:handler:)));
  if (!_level) {
    if (!_byEvent) APXRaise(NSInternalInconsistencyException, @"must begin a group before registering undo");
    [self apx_beginEvent];
  }
  APXUndoAction *action = [APXUndoAction new];
  action->_target = target;
  action->_run = [run copy];
  [_open->_items addObject:action];
  if (!_undoing && !_redoing) [_redo removeAllObjects];
}
- (void)registerUndoWithTarget:(id)target selector:(SEL)selector object:(id)object {
  [self apx_register:target
                 run:^(id t) { ((void (*)(id, SEL, id))objc_msgSend)(t, selector, object); }];
}
- (void)registerUndoWithTarget:(id)target handler:(void (^)(id target))handler {
  [self apx_register:target run:handler];
}
- (id)prepareWithInvocationTarget:(id)target {
  APXUndoRecorder *recorder = [APXUndoRecorder alloc];
  recorder->_manager = self;
  recorder->_target = target;
  return recorder;
}

- (void)removeAllActions {
  [_undo removeAllObjects];
  [_redo removeAllObjects];
  _open = nil;
  _level = _disabled = 0;
}
- (void)removeAllActionsWithTarget:(id)target {
  for (NSMutableArray<APXUndoGroup *> *stack in @[_undo, _redo]) {
    for (NSUInteger i = stack.count; i-- > 0;) {
      [stack[i] removeTarget:target];
      if (!stack[i]->_items.count) [stack removeObjectAtIndex:i];
    }
  }
  for (APXUndoGroup *g = _open; g; g = g->_parent) [g removeTarget:target];
}

// ---- Undoing ----
- (BOOL)isUndoing { return _undoing; }
- (BOOL)isRedoing { return _redoing; }
- (BOOL)canUndo { return _undo.count || (!_undoing && _open && _open->_items.count); }
- (BOOL)canRedo {
  post(self, NSUndoManagerCheckpointNotification, nil);
  return _redo.count > 0;
}
// Runs a group; what that registers becomes one group on the other stack, under the same name.
- (void)apx_play:(APXUndoGroup *)group redo:(BOOL)redo {
  post(self, redo ? NSUndoManagerWillRedoChangeNotification : NSUndoManagerWillUndoChangeNotification, nil);
  _undoing = !redo, _redoing = redo;
  APXUndoGroup *outer = _open;
  NSInteger level = _level;
  _open = nil, _level = 0;
  @try {
    [self apx_begin];
    _open->_name = group->_name;
    _open->_discardable = group->_discardable;
    [group run];
    while (_level > 1) [self endUndoGrouping];
    if (_level) [self endUndoGrouping];
  } @finally {
    // If a handler throws, discard its unfinished inverse group. The next
    // undo or redo must still be able to run in the caller's original group.
    _undoing = _redoing = NO;
    _open = outer, _level = level;
  }
  post(self, redo ? NSUndoManagerDidRedoChangeNotification : NSUndoManagerDidUndoChangeNotification, nil);
}
- (void)undo {
  if (_level == 1) [self endUndoGrouping];
  if (_level) APXRaise(NSInternalInconsistencyException, @"undo was called with too many nested undo groups");
  [self undoNestedGroup];
}
- (void)undoNestedGroup {
  if (_undoing || _redoing) return;
  post(self, NSUndoManagerCheckpointNotification, nil);
  NSMutableArray *from = _open ? _open->_items : _undo;
  APXUndoGroup *group = from.lastObject;
  if (![group isKindOfClass:[APXUndoGroup class]]) return;
  [from removeLastObject];
  [self apx_play:group redo:NO];
}
- (void)redo {
  if (_undoing) APXRaise(NSInternalInconsistencyException, @"redo was called during an undo");  // documented
  if (_redoing || !_redo.count) return;  // "if there are any": a change of this event, whose group is still open, leaves none
  if (_level == 1 && !_open->_items.count) [self endUndoGrouping], [_undo removeLastObject];
  if (_level) APXRaise(NSInternalInconsistencyException, @"redo was called while an undo group is open");
  post(self, NSUndoManagerCheckpointNotification, nil);
  APXUndoGroup *group = _redo.lastObject;
  if (!group) return;
  [_redo removeLastObject];
  [self apx_play:group redo:YES];
}

// ---- Names ----
static APXUndoGroup *outermost(APXUndoGroup *group) {
  while (group && group->_parent) group = group->_parent;
  return group;
}
- (void)setActionName:(NSString *)name {
  APXUndoGroup *group = outermost(_open) ?: _undo.lastObject;
  if (group) group->_name = [name copy];
}
- (NSString *)undoActionName {
  APXUndoGroup *group = (_undoing ? nil : outermost(_open)) ?: _undo.lastObject;
  return (group ? group->_name : nil) ?: @"";
}
- (NSString *)redoActionName {
  APXUndoGroup *group = _redo.lastObject;
  return (group ? group->_name : nil) ?: @"";
}
- (void)setActionIsDiscardable:(BOOL)discardable {
  APXUndoGroup *group = _open ?: _undo.lastObject;
  if (group) group->_discardable = discardable;
}
- (BOOL)undoActionIsDiscardable {
  APXUndoGroup *group = _undo.lastObject;
  return group && group->_discardable;
}
- (BOOL)redoActionIsDiscardable {
  APXUndoGroup *group = _redo.lastObject;
  return group && group->_discardable;
}
- (NSString *)undoMenuTitleForUndoActionName:(NSString *)name {
  return name.length ? [NSString stringWithFormat:@"Undo %@", name] : @"Undo";
}
- (NSString *)redoMenuTitleForUndoActionName:(NSString *)name {
  return name.length ? [NSString stringWithFormat:@"Redo %@", name] : @"Redo";
}
- (NSString *)undoMenuItemTitle { return [self undoMenuTitleForUndoActionName:self.undoActionName]; }
- (NSString *)redoMenuItemTitle { return [self redoMenuTitleForUndoActionName:self.redoActionName]; }
@end
