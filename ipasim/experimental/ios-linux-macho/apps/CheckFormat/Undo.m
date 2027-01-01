#import "Check.h"

@interface Counter : NSObject
@property(nonatomic) NSInteger value;
@property(nonatomic) NSUndoManager *undo;
- (void)add:(NSNumber *)n;
- (void)setValue:(NSInteger)value named:(NSString *)name;
@end
@implementation Counter
- (void)add:(NSNumber *)n {
  [_undo registerUndoWithTarget:self selector:@selector(add:) object:@(-n.integerValue)];
  _value += n.integerValue;
}
- (void)setValue:(NSInteger)value named:(NSString *)name {
  [[_undo prepareWithInvocationTarget:self] setValue:_value named:name];
  [_undo setActionName:name];
  _value = value;
}
@end

static void Turn(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]]; }

void CheckUndo(void) {
  Counter *c = [Counter new];
  NSUndoManager *u = c.undo = [NSUndoManager new];
  OK(!u.canUndo && !u.canRedo && u.groupsByEvent && u.undoRegistrationEnabled);
  EQ(u.undoMenuItemTitle, @"Undo");
  NSMutableArray *posted = [NSMutableArray array];
  id token =
      [NSNotificationCenter.defaultCenter addObserverForName:nil object:u queue:nil usingBlock:^(NSNotification *n) {
        if (![n.name isEqualToString:NSUndoManagerCheckpointNotification])
          [posted addObject:[[n.name stringByReplacingOccurrencesOfString:@"NSUndoManager" withString:@""]
                                stringByReplacingOccurrencesOfString:@"Notification"
                                                          withString:@""]];
      }];
  // Everything of one turn of the run loop is undone at once.
  [c add:@1];
  [c add:@2];
  EQN(u.groupingLevel, 1);
  [u setActionName:@"Adding"];
  Turn();
  EQN(u.groupingLevel, 0);
  EQ(posted, @[@"DidOpenUndoGroup", @"WillCloseUndoGroup", @"DidCloseUndoGroup"]);
  [c setValue:10 named:@"Typing"];
  Turn();
  EQ(u.undoActionName, @"Typing");
  EQ(u.undoMenuItemTitle, @"Undo Typing");
  EQ([u redoMenuTitleForUndoActionName:@"Cut"], @"Redo Cut");
  [posted removeAllObjects];
  [u undo];
  EQN(c.value, 3);
  EQ(posted.firstObject, @"WillUndoChange");
  EQ(posted.lastObject, @"DidUndoChange");
  EQ(u.undoActionName, @"Adding");
  EQ(u.redoMenuItemTitle, @"Redo Typing");
  [u undo];
  EQN(c.value, 0);
  OK(!u.canUndo && u.canRedo);
  [u undo];
  [u redo];
  EQN(c.value, 3);
  EQ(u.undoActionName, @"Adding");
  [u redo];
  EQN(c.value, 10);
  [u undo];
  EQN(c.value, 3);
  [c add:@5];  // a new change drops what could be redone
  OK(!u.canRedo);
  [u redo];    // so there is nothing to redo, and the open group is let be
  [u undo];    // without waiting for the end of the turn
  EQN(c.value, 3);
  EQN(u.groupingLevel, 0);
  Turn();

  [u removeAllActions];
  u.groupsByEvent = NO;
  EQ(Raises(^{ [c add:@1]; }), NSInternalInconsistencyException);
  EQ(Raises(^{ [u endUndoGrouping]; }), NSInternalInconsistencyException);
  c.value = 0;
  u.levelsOfUndo = 2;
  for (int i = 1; i <= 3; i++) {
    [u beginUndoGrouping];
    [c add:@(i)];
    [u endUndoGrouping];
  }
  while (u.canUndo) [u undo];
  EQN(c.value, 1);
  [u removeAllActions];
  __block NSInteger ran = 0;
  [u beginUndoGrouping];
  [u registerUndoWithTarget:c handler:^(Counter *t) { ran = t == c; }];
  [u disableUndoRegistration];
  [c add:@100];
  [u enableUndoRegistration];
  [u endUndoGrouping];
  [u undo];
  EQN(ran, 1);
  EQN(c.value, 101);
  [u beginUndoGrouping];
  [c add:@1];
  [u endUndoGrouping];
  [u removeAllActionsWithTarget:c];
  OK(!u.canUndo);
  @autoreleasepool {
    Counter *gone = [Counter new];
    gone.undo = u;
    [u beginUndoGrouping];
    [gone add:@1];
    [u endUndoGrouping];
  }
  __block NSString *raised = nil;
  [u beginUndoGrouping];
  [u registerUndoWithTarget:c handler:^(id target) {
    @try { [u redo]; } @catch (NSException *e) { raised = e.name; }
  }];
  [u endUndoGrouping];
  [u undo];
  EQ(raised, NSInternalInconsistencyException);
  [u undo];  // the target is not kept
  [NSNotificationCenter.defaultCenter removeObserver:token];

  [u removeAllActions];
  [u beginUndoGrouping];
  [c add:@5];
  [u endUndoGrouping];
  [u beginUndoGrouping];
  [u registerUndoWithTarget:c handler:^(Counter *target) {
    [target.undo beginUndoGrouping];
    [NSException raise:NSInvalidArgumentException format:@"failed undo"];
  }];
  [u endUndoGrouping];
  EQ(Raises(^{ [u undo]; }), NSInvalidArgumentException);
  OK(!u.undoing && !u.redoing && !u.canRedo && u.groupingLevel == 0);
  [u undo];
  EQN(c.value, 102);
  [u redo];
  EQN(c.value, 107);
}

void CheckProgress(void) {
  NSProgress *p = [NSProgress progressWithTotalUnitCount:10];
  NSMutableArray *seen = [NSMutableArray array];
  OK(p.fractionCompleted == 0 && !p.finished && !p.indeterminate && p.cancellable && !p.pausable);
  p.completedUnitCount = 4;
  NEAR(p.fractionCompleted, 0.4);
  EQ(p.localizedDescription, @"40% completed");
  EQ(p.localizedAdditionalDescription, @"4 of 10");
  NSProgress *child = [NSProgress progressWithTotalUnitCount:4 parent:p pendingUnitCount:5];
  child.completedUnitCount = 2;
  NEAR(p.fractionCompleted, 0.65);
  EQN(p.completedUnitCount, 4);
  child.completedUnitCount = 4;
  EQN(p.completedUnitCount, 9);
  NEAR(p.fractionCompleted, 0.9);
  OK(child.finished && !p.finished);
  // One made while the parent is current takes its units.
  [p becomeCurrentWithPendingUnitCount:1];
  EQ(NSProgress.currentProgress, p);
  NSProgress *implicit = [NSProgress progressWithTotalUnitCount:2];
  [p resignCurrent];
  OK(NSProgress.currentProgress == nil);
  implicit.completedUnitCount = 1;
  NEAR(p.fractionCompleted, 0.95);
  p.cancellationHandler = ^{ [seen addObject:@"parent"]; };
  implicit.cancellationHandler = ^{ [seen addObject:@"child"]; };
  [p cancel];
  [p cancel];
  OK(p.cancelled && implicit.cancelled && !child.cancelled);
  EQ(seen, @[@"parent", @"child"]);
  implicit.completedUnitCount = 2;
  OK(p.finished);
  NSProgress *current = [NSProgress progressWithTotalUnitCount:3];
  [current performAsCurrentWithPendingUnitCount:2 usingBlock:^{}];
  EQN(current.completedUnitCount, 2);
  EQ(current.localizedDescription, @"66% completed");
  NSProgress *unknown = [NSProgress progressWithTotalUnitCount:-1];
  OK(unknown.indeterminate && unknown.fractionCompleted == 0);
  EQ(unknown.localizedDescription, @"");
  [unknown setUserInfoObject:@5 forKey:NSProgressThroughputKey];
  EQ(unknown.throughput, @5);
}
