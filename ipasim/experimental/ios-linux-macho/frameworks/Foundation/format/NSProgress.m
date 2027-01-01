// Progress trees: a parent gives each child some of its units; what the child has done counts for that share at once.
#import "Format_Private.h"
#import <pthread.h>

NSProgressKind const NSProgressKindFile = @"NSProgressKindFile";
NSProgressUserInfoKey const NSProgressEstimatedTimeRemainingKey = @"NSProgressEstimatedTimeRemainingKey",
                            NSProgressThroughputKey = @"NSProgressThroughputKey",
                            NSProgressFileOperationKindKey = @"NSProgressFileOperationKindKey",
                            NSProgressFileURLKey = @"NSProgressFileURLKey",
                            NSProgressFileTotalCountKey = @"NSProgressFileTotalCountKey",
                            NSProgressFileCompletedCountKey = @"NSProgressFileCompletedCountKey";
NSProgressFileOperationKind const NSProgressFileOperationKindDownloading = @"NSProgressFileOperationKindDownloading",
                                  NSProgressFileOperationKindUploading = @"NSProgressFileOperationKindUploading",
                                  NSProgressFileOperationKindDecompressingAfterDownloading =
                                      @"NSProgressFileOperationKindDecompressingAfterDownloading",
                                  NSProgressFileOperationKindReceiving = @"NSProgressFileOperationKindReceiving",
                                  NSProgressFileOperationKindCopying = @"NSProgressFileOperationKindCopying",
                                  NSProgressFileOperationKindDuplicating = @"NSProgressFileOperationKindDuplicating";

// One lock for all trees: every operation under it is short, and none calls out.
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
#define LOCKED(...) \
  do { \
    pthread_mutex_lock(&lock); \
    __VA_ARGS__; \
    pthread_mutex_unlock(&lock); \
  } while (0)

@implementation NSProgress {
  int64_t _total, _completed, _pending;  // _pending: the units of the parent this one stands for
  NSProgress *__weak _parent;
  NSMutableArray<NSProgress *> *_children;
  NSMutableDictionary *_info;
  NSString *_description, *_additional;
  NSProgressKind _kind;
  BOOL _cancelled, _paused, _finished;
  // Being current on a thread.
  NSProgress *_previous;
  int64_t _currentPending;
  BOOL _currentUsed;
}

static NSString *const current_key = @"APXCurrentProgress";
+ (NSProgress *)currentProgress { return NSThread.currentThread.threadDictionary[current_key]; }
+ (NSProgress *)progressWithTotalUnitCount:(int64_t)count {
  NSProgress *p = [[NSProgress alloc] initWithParent:self.currentProgress userInfo:nil];
  p.totalUnitCount = count;
  return p;
}
+ (NSProgress *)discreteProgressWithTotalUnitCount:(int64_t)count {
  NSProgress *p = [[NSProgress alloc] initWithParent:nil userInfo:nil];
  p.totalUnitCount = count;
  return p;
}
+ (NSProgress *)progressWithTotalUnitCount:(int64_t)count
                                    parent:(NSProgress *)parent
                          pendingUnitCount:(int64_t)pending {
  NSProgress *p = [self discreteProgressWithTotalUnitCount:count];
  [parent addChild:p withPendingUnitCount:pending];
  return p;
}
- (instancetype)init { return [self initWithParent:nil userInfo:nil]; }
- (instancetype)initWithParent:(NSProgress *)parent userInfo:(NSDictionary *)info {
  if (!(self = [super init])) return nil;
  _cancellable = YES;
  _info = [NSMutableDictionary dictionaryWithDictionary:info ?: @{}];
  if (parent) {
    if (parent != NSProgress.currentProgress)
      APXRaise(NSInvalidArgumentException, @"The parent of an NSProgress object must be the currentProgress.");
    // The first made while the parent is current gets the units.
    if (!parent->_currentUsed) {
      parent->_currentUsed = YES;
      [parent addChild:self withPendingUnitCount:parent->_currentPending];
    }
  }
  return self;
}

- (void)becomeCurrentWithPendingUnitCount:(int64_t)units {
  NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
  if (thread[current_key] == self)
    APXRaise(NSInvalidArgumentException, @"NSProgress was already current on this thread %@", NSThread.currentThread);
  _previous = thread[current_key];
  _currentPending = units, _currentUsed = NO;
  thread[current_key] = self;
}
- (void)resignCurrent {
  NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
  if (thread[current_key] != self)
    APXRaise(NSInvalidArgumentException, @"NSProgress was not the current progress on this thread %@",
             NSThread.currentThread);
  thread[current_key] = _previous;
  _previous = nil;
  if (!_currentUsed && _currentPending) [self _apxAddCompleted:_currentPending];
  _currentPending = 0;
}
- (void)performAsCurrentWithPendingUnitCount:(int64_t)units usingBlock:(void(NS_NOESCAPE ^)(void))work {
  [self becomeCurrentWithPendingUnitCount:units];
  work();
  [self resignCurrent];
}

- (void)addChild:(NSProgress *)child withPendingUnitCount:(int64_t)units {
  if (!child) return;
  BOOL taken;
  LOCKED(taken = child->_parent != nil; if (!taken) child->_parent = self);
  if (taken)
    APXRaise(NSInvalidArgumentException, @"NSProgress %@ was already the child of another progress %@", child,
             child->_parent);
  child->_pending = units;
  [self apx_change:^{
    if (!self->_children) self->_children = [NSMutableArray array];
    [self->_children addObject:child];
  }];
  BOOL cancelled = self.cancelled, paused = self.paused;
  if (cancelled) [child cancel];
  if (paused) [child pause];
  if (child.finished) [child apx_finish];
}

// ---- Counting ----
static double fraction(NSProgress *p) {
  if (p->_total == 0 && p->_completed == 0) return 0;
  if (p->_total <= 0) return p->_total == 0 && p->_completed > 0 ? 1 : 0;
  double done = p->_completed;
  for (NSProgress *child in p->_children) done += fraction(child) * child->_pending;
  return done / p->_total;
}
static BOOL indeterminate(NSProgress *p) {
  return p->_total < 0 || p->_completed < 0 || (p->_total == 0 && p->_completed == 0);
}

// Runs a change of the counts, telling observers of this progress and of those above it.
- (void)apx_change:(void(NS_NOESCAPE ^)(void))change {
  static NSString *const keys[] = {@"fractionCompleted", @"localizedDescription", @"localizedAdditionalDescription"};
  for (int i = 0; i < 3; i++) [self willChangeValueForKey:keys[i]];
  NSProgress *parent;
  LOCKED(parent = _parent);
  if (parent) [parent apx_change:change];
  else LOCKED(change());
  for (int i = 3; i-- > 0;) [self didChangeValueForKey:keys[i]];
}
- (void)apx_check {
  BOOL done, was;
  LOCKED(done = _total >= 0 && _completed >= _total && (_total > 0 || _completed > 0); was = _finished);
  if (done == was) return;
  [self willChangeValueForKey:@"finished"];
  LOCKED(_finished = done);
  [self didChangeValueForKey:@"finished"];
  if (done) [self apx_finish];
}
// A finished child's share becomes the parent's own completed units.
- (void)apx_finish {
  NSProgress *parent;
  LOCKED(parent = _parent; _parent = nil);
  if (!parent) return;
  int64_t units = _pending;
  [parent willChangeValueForKey:@"completedUnitCount"];
  [parent apx_change:^{
    [parent->_children removeObjectIdenticalTo:self];
    parent->_completed += units;
  }];
  [parent didChangeValueForKey:@"completedUnitCount"];
  [parent apx_check];
}

+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
  static NSSet *own;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    own = [NSSet setWithObjects:@"totalUnitCount", @"completedUnitCount", @"localizedDescription",
                                @"localizedAdditionalDescription", nil];
  });
  return ![own containsObject:key];
}
- (int64_t)totalUnitCount {
  int64_t v;
  LOCKED(v = _total);
  return v;
}
- (int64_t)completedUnitCount {
  int64_t v;
  LOCKED(v = _completed);
  return v;
}
- (void)setTotalUnitCount:(int64_t)count {
  [self willChangeValueForKey:@"totalUnitCount"];
  BOOL was = self.indeterminate,
       will = count < 0 || self.completedUnitCount < 0 || (!count && !self.completedUnitCount);
  if (was != will) [self willChangeValueForKey:@"indeterminate"];
  [self apx_change:^{ self->_total = count; }];
  if (was != will) [self didChangeValueForKey:@"indeterminate"];
  [self didChangeValueForKey:@"totalUnitCount"];
  [self apx_check];
}
- (void)setCompletedUnitCount:(int64_t)count {
  [self willChangeValueForKey:@"completedUnitCount"];
  [self apx_change:^{ self->_completed = count; }];
  [self didChangeValueForKey:@"completedUnitCount"];
  [self apx_check];
}
- (void)_apxAddCompleted:(int64_t)units {  // from any thread, several at once
  [self willChangeValueForKey:@"completedUnitCount"];
  [self apx_change:^{ self->_completed += units; }];
  [self didChangeValueForKey:@"completedUnitCount"];
  [self apx_check];
}
- (double)fractionCompleted {
  double v;
  LOCKED(v = fraction(self));
  return v;
}
- (BOOL)isIndeterminate {
  BOOL v;
  LOCKED(v = indeterminate(self));
  return v;
}
- (BOOL)isFinished {
  BOOL v;
  LOCKED(v = _finished);
  return v;
}

// ---- Cancelling and pausing ----
- (BOOL)isCancelled {
  BOOL v;
  LOCKED(v = _cancelled);
  return v;
}
- (BOOL)isPaused {
  BOOL v;
  LOCKED(v = _paused);
  return v;
}
- (NSArray<NSProgress *> *)apx_children {
  NSArray *v;
  LOCKED(v = [_children copy]);
  return v;
}
- (void)cancel {
  if (self.cancelled) return;
  [self willChangeValueForKey:@"cancelled"];
  LOCKED(_cancelled = YES);
  [self didChangeValueForKey:@"cancelled"];
  void (^handler)(void) = self.cancellationHandler;
  if (handler) handler();
  for (NSProgress *child in self.apx_children) [child cancel];
}
- (void)pause {
  if (self.paused) return;
  [self willChangeValueForKey:@"paused"];
  LOCKED(_paused = YES);
  [self didChangeValueForKey:@"paused"];
  void (^handler)(void) = self.pausingHandler;
  if (handler) handler();
  for (NSProgress *child in self.apx_children) [child pause];
}
- (void)resume {
  if (!self.paused) return;
  [self willChangeValueForKey:@"paused"];
  LOCKED(_paused = NO);
  [self didChangeValueForKey:@"paused"];
  void (^handler)(void) = self.resumingHandler;
  if (handler) handler();
  for (NSProgress *child in self.apx_children) [child resume];
}

// ---- What it says ----
- (NSDictionary *)userInfo {
  NSDictionary *v;
  LOCKED(v = [_info copy]);
  return v;
}
- (void)setUserInfoObject:(id)object forKey:(NSProgressUserInfoKey)key {
  [self willChangeValueForKey:@"userInfo"];
  LOCKED(if (object) _info[key] = object; else [_info removeObjectForKey:key]);
  [self didChangeValueForKey:@"userInfo"];
}
#define INFO(type, getter, setter, key) \
  -(type *)getter { return self.userInfo[key]; } \
  -(void)setter : (type *)value { [self setUserInfoObject:value forKey:key]; }
INFO(NSNumber, estimatedTimeRemaining, setEstimatedTimeRemaining, NSProgressEstimatedTimeRemainingKey)
INFO(NSNumber, throughput, setThroughput, NSProgressThroughputKey)
INFO(NSString, fileOperationKind, setFileOperationKind, NSProgressFileOperationKindKey)
INFO(NSURL, fileURL, setFileURL, NSProgressFileURLKey)
INFO(NSNumber, fileTotalCount, setFileTotalCount, NSProgressFileTotalCountKey)
INFO(NSNumber, fileCompletedCount, setFileCompletedCount, NSProgressFileCompletedCountKey)
- (NSProgressKind)kind { return _kind; }
- (void)setKind:(NSProgressKind)kind { _kind = [kind copy]; }

- (NSString *)localizedDescription {
  if (_description) return _description;
  if (self.indeterminate) return @"";
  NSNumberFormatter *f = [NSNumberFormatter new];
  f.numberStyle = NSNumberFormatterPercentStyle;
  f.roundingMode = NSNumberFormatterRoundDown;
  return [NSString stringWithFormat:@"%@ completed", [f stringFromNumber:@(self.fractionCompleted)]];
}
- (void)setLocalizedDescription:(NSString *)text {
  [self willChangeValueForKey:@"localizedDescription"];
  _description = [text copy];
  [self didChangeValueForKey:@"localizedDescription"];
}
- (NSString *)localizedAdditionalDescription {
  if (_additional) return _additional;
  if (self.indeterminate) return @"";
  int64_t total = self.totalUnitCount, completed = self.completedUnitCount;
  if ([_kind isEqualToString:NSProgressKindFile]) {
    NSByteCountFormatter *f = [NSByteCountFormatter new];
    return [NSString stringWithFormat:@"%@ of %@", [f stringFromByteCount:completed], [f stringFromByteCount:total]];
  }
  NSNumberFormatter *f = [NSNumberFormatter new];
  f.numberStyle = NSNumberFormatterDecimalStyle;
  return [NSString stringWithFormat:@"%@ of %@", [f stringFromNumber:@(completed)], [f stringFromNumber:@(total)]];
}
- (void)setLocalizedAdditionalDescription:(NSString *)text {
  [self willChangeValueForKey:@"localizedAdditionalDescription"];
  _additional = [text copy];
  [self didChangeValueForKey:@"localizedAdditionalDescription"];
}
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p> - Parent: %p / Fraction completed: %.4f / Completed: %lld of %lld",
                                    [self class], self, _parent, self.fractionCompleted, self.completedUnitCount,
                                    self.totalUnitCount];
}
@end
