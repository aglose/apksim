#import "QuartzCore_Private.h"

NSString *const kCATransactionAnimationDuration = @"animationDuration";
NSString *const kCATransactionDisableActions = @"disableActions";
NSString *const kCATransactionAnimationTimingFunction = @"animationTimingFunction";
NSString *const kCATransactionCompletionBlock = @"completionBlock";

@implementation ApxTransaction
@end

// The bottom one is the implicit transaction of this turn of the main loop.
static NSMutableArray<ApxTransaction *> *gStack;
static BOOL gDisabled;  // kept, because every change of a layer asks for it
static NSMutableArray *gFinished;

static ApxTransaction *top(void) {
  if (!gStack) gStack = [NSMutableArray array];
  if (!gStack.count) {
    ApxTransaction *t = [ApxTransaction new];
    t->_implicit = YES;
    [gStack addObject:t];
    ApxCASetDirty();
  }
  return gStack.lastObject;
}
// The stack is the main thread's: begin does nothing elsewhere, and a change made elsewhere is in none of these.
static id lookUp(NSString *key) {
  if (!apx_is_main_thread()) return nil;
  for (NSUInteger i = gStack.count; i-- > 0;) {
    id v = gStack[i]->_values[key];
    if (v) return v;
  }
  return nil;
}
static void refresh(void) { gDisabled = gStack.count && [lookUp(kCATransactionDisableActions) boolValue]; }

static void runFinished(void *unused) {
  NSArray *list = gFinished;
  gFinished = nil;
  for (void (^block)(void) in list) block();
}
static void finishIfDone(ApxTransaction *t) {
  if (!t->_committed || t->_animations > 0) return;
  id block = t->_values[kCATransactionCompletionBlock];
  t->_values = nil;
  if (!block) return;
  if (!gFinished) {
    gFinished = [NSMutableArray array];
    apx_main_async(runFinished, NULL);
  }
  [gFinished addObject:block];
}

NSArray<ApxTransaction *> *ApxTransactionsOpen(void) {
  if (!apx_is_main_thread()) return nil;
  NSMutableArray *out = nil;
  for (ApxTransaction *t in gStack) {
    if (!t->_values[kCATransactionCompletionBlock]) continue;
    if (!out) out = [NSMutableArray array];
    t->_animations++;
    [out addObject:t];
  }
  return out;
}
void ApxTransactionAnimationEnded(NSArray<ApxTransaction *> *list) {
  for (ApxTransaction *t in list) {
    t->_animations--;
    finishIfDone(t);
  }
}
void ApxTransactionFlushImplicit(void) {
  if (gStack.count != 1 || !gStack[0]->_implicit) return;
  ApxTransaction *t = gStack[0];
  [gStack removeAllObjects];
  refresh();
  t->_committed = YES;
  finishIfDone(t);
}

@implementation CATransaction
+ (void)begin {
  if (!apx_is_main_thread()) return;
  top();
  [gStack addObject:[ApxTransaction new]];
}
+ (void)commit {
  if (!apx_is_main_thread() || !gStack.count) return;
  ApxTransaction *t = gStack.lastObject;
  if (t->_implicit) {
    [self flush];
    return;
  }
  [gStack removeLastObject];
  refresh();
  t->_committed = YES;
  finishIfDone(t);
}
+ (void)flush {
  if (apx_is_main_thread()) ApxCACommit();
}
+ (void)lock {
}
+ (void)unlock {
}
+ (CFTimeInterval)animationDuration {
  NSNumber *n = lookUp(kCATransactionAnimationDuration);
  return n ? n.doubleValue : 0.25;
}
+ (void)setAnimationDuration:(CFTimeInterval)d {
  [self setValue:@(d) forKey:kCATransactionAnimationDuration];
}
+ (CAMediaTimingFunction *)animationTimingFunction {
  return lookUp(kCATransactionAnimationTimingFunction);
}
+ (void)setAnimationTimingFunction:(CAMediaTimingFunction *)f {
  [self setValue:f forKey:kCATransactionAnimationTimingFunction];
}
+ (BOOL)disableActions {
  return gDisabled && apx_is_main_thread();
}
+ (void)setDisableActions:(BOOL)flag {
  [self setValue:@(flag) forKey:kCATransactionDisableActions];
}
+ (void (^)(void))completionBlock {
  return lookUp(kCATransactionCompletionBlock);
}
+ (void)setCompletionBlock:(void (^)(void))block {
  [self setValue:[block copy] forKey:kCATransactionCompletionBlock];
}
+ (id)valueForKey:(NSString *)key {
  id v = lookUp(key);
  return v || ![key isEqualToString:kCATransactionAnimationDuration] ? v : @0.25;
}
+ (void)setValue:(id)value forKey:(NSString *)key {
  if (!apx_is_main_thread()) return;
  ApxTransaction *t = top();
  if (!t->_values) t->_values = [NSMutableDictionary dictionary];
  t->_values[key] = value;
  refresh();
}
@end
