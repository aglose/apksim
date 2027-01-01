// NSOperation and NSOperationQueue. One lock guards all operations and queues: they are few, and what happens under it
// is short. An operation tells of its progress by key-value change notices, which subclasses with a life of their own
// post too: -didChangeValueForKey: is where the queue hears of them. APX_NO_ARC
#import "Foundation_Private.h"
#include <objc/message.h>
#include <pthread.h>

static pthread_mutex_t op_lock;
static pthread_cond_t op_done;
static pthread_key_t current_queue;
static void prepare(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    pthread_mutexattr_t recursive;
    pthread_mutexattr_init(&recursive);
    pthread_mutexattr_settype(&recursive, 2);
    pthread_mutex_init(&op_lock, &recursive);
    pthread_cond_init(&op_done, NULL);
    pthread_key_create(&current_queue, NULL);
  });
}
#define LOCK pthread_mutex_lock(&op_lock)
#define UNLOCK pthread_mutex_unlock(&op_lock)

@interface NSOperationQueue () {
  @package
  NSMutableArray *_waiting, *_running;
  NSInteger _max;
  BOOL _suspended, _isMain;
  NSString *_name;
  NSQualityOfService _qos;
  dispatch_queue_t _under, _own;
  NSProgress *_progress;
  NSOperation *_barrier;  // the last one: what is added after it waits for it
}
- (void)apxNext;
- (void)_apxCount;
@end
@interface NSProgress (NSOperationQueue)
- (void)_apxAddCompleted:(int64_t)units;
@end

@implementation NSOperation {
  @package
  NSMutableArray *_dependencies;
  NSHashTable *_dependents;
  NSOperationQueue *_queue;  // not retained: the queue retains itself while it has operations
  void (^_completion)(void);
  NSOperationQueuePriority _priority;
  NSQualityOfService _qos;
  double _threadPriority;
  NSString *_name;
  BOOL _cancelled, _executing, _finished, _ending, _ended, _started, _isBarrier;
}
+ (void)initialize { prepare(); }
- (id)init {
  if ((self = [super init])) { _qos = NSQualityOfServiceDefault; _threadPriority = 0.5; }
  return self;
}
- (void)dealloc {
  [_dependencies release];
  [_dependents release];
  [_completion release];
  [_name release];
  [super dealloc];
}
// The end of an operation, whoever noticed: once. It is gone from its queue when those who wait for it go on.
static void ended(NSOperation *op) {
  LOCK;
  if (op->_ending) { UNLOCK; return; }
  op->_ending = YES;
  [op retain];
  NSOperationQueue *queue = [op->_queue retain];
  UNLOCK;
  [queue willChangeValueForKey:@"operationCount"];
  [queue willChangeValueForKey:@"operations"];
  LOCK;
  op->_ended = YES;
  NSArray *after = [[op->_dependents allObjects] retain];
  void (^completion)(void) = op->_completion;
  op->_completion = nil;
  BOOL empty = NO;
  if (queue) {
    [queue->_running removeObjectIdenticalTo:op];
    [queue->_waiting removeObjectIdenticalTo:op];
    empty = ![queue->_running count] && ![queue->_waiting count];
  }
  pthread_cond_broadcast(&op_done);
  UNLOCK;
  [queue didChangeValueForKey:@"operations"];
  [queue didChangeValueForKey:@"operationCount"];
  for (NSOperation *o in after) {
    [o willChangeValueForKey:@"isReady"];
    [o didChangeValueForKey:@"isReady"];
  }
  [queue apxNext];
  if (empty) [queue release];  // addOperations' retain
  if (completion) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ completion(); });
    [completion release];
  }
  [after release];
  [queue release];
  [op release];
}
- (void)didChangeValueForKey:(NSString *)key {
  BOOL finish = [key isEqualToString:@"isFinished"] || [key isEqualToString:@"finished"];
  if (finish && [self isFinished]) ended(self);  // first: an observer may wait for the operation
  [super didChangeValueForKey:key];
  // An operation that has ended no longer keeps its queue alive.
  if (!_ended && ([key isEqualToString:@"isReady"] || [key isEqualToString:@"ready"])) [_queue apxNext];
}
- (void)start {
  LOCK;
  if (_finished || (_cancelled && _ended)) { UNLOCK; return; }
  if (_executing) {
    UNLOCK;
    APXRaise(NSInvalidArgumentException, @"*** %@: something is trying to start the operation again",
             APXMethodName(self, _cmd));
  }
  _started = YES;
  UNLOCK;
  if (![self isReady])
    APXRaise(NSInvalidArgumentException, @"*** %@: receiver is not yet ready to execute", APXMethodName(self, _cmd));
  BOOL run = ![self isCancelled];
  if (run) {
    [self willChangeValueForKey:@"isExecuting"];
    _executing = YES;
    [self didChangeValueForKey:@"isExecuting"];
    void *pool = objc_autoreleasePoolPush();
    [self main];
    objc_autoreleasePoolPop(pool);
  }
  if (!_isBarrier) {  // before those who wait for the operation go on
    LOCK;
    NSOperationQueue *queue = _ended ? nil : [_queue retain];
    UNLOCK;
    [queue _apxCount];
    [queue release];
  }
  if (run) [self willChangeValueForKey:@"isExecuting"];
  [self willChangeValueForKey:@"isFinished"];
  _executing = NO;
  _finished = YES;
  if (run) [self didChangeValueForKey:@"isExecuting"];
  [self didChangeValueForKey:@"isFinished"];
}
- (void)main {}
- (BOOL)isCancelled { return _cancelled; }
- (void)cancel {
  if (_cancelled || [self isFinished]) return;
  [self willChangeValueForKey:@"isCancelled"];
  _cancelled = YES;
  [self didChangeValueForKey:@"isCancelled"];
  [self willChangeValueForKey:@"isReady"];  // its dependencies do not matter any more
  [self didChangeValueForKey:@"isReady"];
}
- (BOOL)isExecuting { return _executing; }
- (BOOL)isFinished { return _finished; }
- (BOOL)isConcurrent { return NO; }
- (BOOL)isAsynchronous { return [self isConcurrent]; }
- (BOOL)isReady {
  if (_cancelled) return YES;
  LOCK;
  BOOL ready = YES;
  for (NSOperation *o in _dependencies) if (!o->_ended && ![o isFinished]) { ready = NO; break; }
  UNLOCK;
  return ready;
}
- (void)addDependency:(NSOperation *)op {
  if (!op) APXRaise(NSInvalidArgumentException, @"*** %@: operation is nil", APXMethodName(self, _cmd));
  [self willChangeValueForKey:@"isReady"];
  LOCK;
  if (!_dependencies) _dependencies = [[NSMutableArray alloc] init];
  if ([_dependencies indexOfObjectIdenticalTo:op] == NSNotFound) [_dependencies addObject:op];
  if (!op->_dependents) op->_dependents = [[NSHashTable weakObjectsHashTable] retain];
  [op->_dependents addObject:self];
  UNLOCK;
  [self didChangeValueForKey:@"isReady"];
}
- (void)removeDependency:(NSOperation *)op {
  [self willChangeValueForKey:@"isReady"];
  LOCK;
  [op->_dependents removeObject:self];
  [_dependencies removeObjectIdenticalTo:op];
  UNLOCK;
  [self didChangeValueForKey:@"isReady"];
}
- (NSArray *)dependencies {
  LOCK;
  NSArray *a = [[_dependencies copy] autorelease] ?: [NSArray array];
  UNLOCK;
  return a;
}
- (void)waitUntilFinished {
  LOCK;
  while (!_ended && (_queue || ![self isFinished])) pthread_cond_wait(&op_done, &op_lock);
  UNLOCK;
}
- (NSOperationQueuePriority)queuePriority { return _priority; }
- (void)setQueuePriority:(NSOperationQueuePriority)p { _priority = p; }
- (void (^)(void))completionBlock { LOCK; id block = [[_completion retain] autorelease]; UNLOCK; return block; }
- (void)setCompletionBlock:(void (^)(void))block {
  LOCK;
  [_completion autorelease];
  _completion = [block copy];
  UNLOCK;
}
- (double)threadPriority { return _threadPriority; }
- (void)setThreadPriority:(double)p { _threadPriority = p; }
- (NSQualityOfService)qualityOfService { return _qos; }
- (void)setQualityOfService:(NSQualityOfService)q { _qos = q; }
- (NSString *)name { LOCK; NSString *name = [[_name retain] autorelease]; UNLOCK; return name; }
- (void)setName:(NSString *)name { LOCK; [_name autorelease]; _name = [name copy]; UNLOCK; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p; state = %s>", [self class], self, [self isCancelled] ? "cancelled"
          : [self isFinished] ? "finished" : [self isExecuting] ? "executing" : [self isReady] ? "ready" : "waiting"];
}
@end

@implementation NSBlockOperation { NSMutableArray *_blocks; }
+ (id)blockOperationWithBlock:(void (^)(void))block {
  NSBlockOperation *op = [[[self alloc] init] autorelease];
  [op addExecutionBlock:block];
  return op;
}
- (void)dealloc { [_blocks release]; [super dealloc]; }
- (void)addExecutionBlock:(void (^)(void))block {
  if (!block) APXRaise(NSInvalidArgumentException, @"*** %@: block is NULL", APXMethodName(self, _cmd));
  if ([self isExecuting] || [self isFinished])
    APXRaise(NSInvalidArgumentException,
             @"*** %@: blocks cannot be added after the operation has started executing or finished",
             APXMethodName(self, _cmd));
  if (!_blocks) _blocks = [[NSMutableArray alloc] init];
  block = [block copy];
  [_blocks addObject:block];
  [block release];
}
- (NSArray *)executionBlocks { return [[_blocks copy] autorelease] ?: [NSArray array]; }
- (void)main {
  NSArray *all = _blocks;
  if ([all count] < 2) { for (void (^block)(void) in all) block();
  } else
    dispatch_apply([all count], dispatch_get_global_queue(0, 0),
                   ^(size_t i) { ((void (^)(void))[all objectAtIndex:i])(); });
  NSMutableArray *done = _blocks;  // what they captured goes now, not with the operation
  _blocks = nil;
  [done release];
}
@end
@implementation NSInvocationOperation {
  NSInvocation *_invocation;
  id _target, _argument, _result;
  SEL _selector;
}
- (id)initWithTarget:(id)target selector:(SEL)sel object:(id)arg {
  if ((self = [super init])) { _target = [target retain]; _argument = [arg retain]; _selector = sel; }
  return self;
}
- (id)initWithInvocation:(NSInvocation *)inv {
  if ((self = [super init])) { _invocation = [inv retain]; [inv retainArguments]; }
  return self;
}
- (void)dealloc { [_invocation release]; [_target release]; [_argument release]; [_result release]; [super dealloc]; }
- (void)main {
  if (_invocation) {
    [_invocation invoke];
    if (*[[_invocation methodSignature] methodReturnType] == '@') {
      [_invocation getReturnValue:&_result];
      [_result retain];
    }
    return;
  }
  char type[4];
  Method m = class_getInstanceMethod(object_getClass(_target), _selector);
  char *returns = m ? method_copyReturnType(m) : NULL;
  type[0] = returns ? *returns : '@';
  free(returns);
  id r = ((id(*)(id, SEL, id))objc_msgSend)(_target, _selector, _argument);
  if (type[0] == '@') _result = [r retain];
}
- (NSInvocation *)invocation { return _invocation; }
- (id)result { return _result; }
@end

@implementation NSOperationQueue
+ (void)initialize { prepare(); }
- (id)init {
  if ((self = [super init])) {
    _waiting = [[NSMutableArray alloc] init];
    _running = [[NSMutableArray alloc] init];
    _max = NSOperationQueueDefaultMaxConcurrentOperationCount;
    _qos = NSQualityOfServiceDefault;
  }
  return self;
}
- (void)dealloc {
  [_waiting release];
  [_running release];
  [_name release];
  [_progress release];
  [_barrier release];
  [(id)_own release];
  [super dealloc];
}
+ (NSOperationQueue *)mainQueue {
  static NSOperationQueue *queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    queue = [[self alloc] init];
    queue->_isMain = YES;
    queue->_max = 1;
    queue->_under = dispatch_get_main_queue();
    queue->_name = @"NSOperationQueue Main Queue";
  });
  return queue;
}
+ (NSOperationQueue *)currentQueue {
  prepare();
  NSOperationQueue *q = pthread_getspecific(current_queue);
  return q ?: apx_is_main_thread() ? [self mainQueue] : nil;
}
static void run_operation(NSOperationQueue *queue, NSOperation *op) {
  void *outer = pthread_getspecific(current_queue);
  pthread_setspecific(current_queue, queue);
  void *pool = objc_autoreleasePoolPush();
  [op start];
  if ([op isFinished]) ended(op);  // a subclass's -start that posts no change notices
  objc_autoreleasePoolPop(pool);
  pthread_setspecific(current_queue, outer);
}
- (void)apxNext {
  for (;;) {
    LOCK;
    if (_suspended || (_max >= 0 && [_running count] >= (NSUInteger)_max)) { UNLOCK; return; }
    NSArray *waiting = [_waiting count] ? [[_waiting copy] autorelease] : nil;
    UNLOCK;
    if (!waiting) return;
    NSOperation *best = nil;
    for (NSOperation *o in waiting) if ((!best || o->_priority > best->_priority) && [o isReady]) best = o;
    if (!best) return;
    LOCK;
    NSUInteger i = [_waiting indexOfObjectIdenticalTo:best];
    BOOL mine = i != NSNotFound && !(_max >= 0 && [_running count] >= (NSUInteger)_max);
    if (mine) {
      [_running addObject:best];
      [_waiting removeObjectAtIndex:i];
    }
    UNLOCK;
    if (!mine) continue;
    NSOperation *op = best;
    dispatch_async(_under
                       ?: _isMain ? dispatch_get_main_queue()
                                  : dispatch_get_global_queue(0, 0),
                   ^{ run_operation(self, op); });
  }
}
- (void)addOperation:(NSOperation *)op { [self addOperations:op ? @[op] : @[] waitUntilFinished:NO]; }
- (void)addOperations:(NSArray *)ops waitUntilFinished:(BOOL)wait {
  if (![ops count]) return;
  [self willChangeValueForKey:@"operationCount"];
  [self willChangeValueForKey:@"operations"];
  LOCK;
  for (NSOperation *op in ops) {
    if (op->_queue || op->_started || op->_finished) {
      BOOL queued = op->_queue != nil;
      UNLOCK;
      APXRaise(NSInvalidArgumentException, @"*** %@: operation is %s and cannot be enqueued", APXMethodName(self, _cmd),
               queued && !op->_ended         ? "already enqueued on a queue"
               : op->_ended || op->_finished ? "finished"
                                             : "executing");
    }
    if (![_waiting count] && ![_running count]) [self retain];  // until it is empty again
    op->_queue = self;
    if (_barrier && !_barrier->_ended) [op addDependency:_barrier];
    [_waiting addObject:op];
  }
  UNLOCK;
  [self didChangeValueForKey:@"operations"];
  [self didChangeValueForKey:@"operationCount"];
  [self apxNext];
  if (wait) for (NSOperation *op in ops) [op waitUntilFinished];
}
- (void)addOperationWithBlock:(void (^)(void))block {
  [self addOperation:[NSBlockOperation blockOperationWithBlock:block]];
}
- (void)addBarrierBlock:(void (^)(void))block {
  NSOperation *op = [NSBlockOperation blockOperationWithBlock:block];
  op->_isBarrier = YES;
  for (NSOperation *o in [self operations]) [op addDependency:o];
  [self addOperation:op];
  LOCK;
  [_barrier release];
  _barrier = [op retain];
  UNLOCK;
}
- (NSArray *)operations {
  LOCK;
  NSArray *a = [_running arrayByAddingObjectsFromArray:_waiting];
  UNLOCK;
  return a;
}
- (NSUInteger)operationCount {
  LOCK;
  NSUInteger n = [_running count] + [_waiting count];
  UNLOCK;
  return n;
}
- (NSInteger)maxConcurrentOperationCount { return _max; }
- (void)setMaxConcurrentOperationCount:(NSInteger)n {
  if (n < -1)
    APXRaise(NSInvalidArgumentException, @"*** %@: count (%ld) cannot be negative", APXMethodName(self, _cmd), (long)n);
  if (!_isMain) _max = n;
  [self apxNext];
}
- (BOOL)isSuspended { return _suspended; }
- (void)setSuspended:(BOOL)s {
  [self willChangeValueForKey:@"suspended"];
  _suspended = s;
  [self didChangeValueForKey:@"suspended"];
  if (!s) [self apxNext];
}
- (NSString *)name {
  LOCK;
  NSString *name = [[_name retain] autorelease];
  UNLOCK;
  return name ?: [NSString stringWithFormat:@"NSOperationQueue %p", self];
}
- (void)setName:(NSString *)name { LOCK; [_name autorelease]; _name = [name copy]; UNLOCK; }
- (NSQualityOfService)qualityOfService { return _isMain ? NSQualityOfServiceUserInteractive : _qos; }
- (void)setQualityOfService:(NSQualityOfService)q { _qos = q; }
- (dispatch_queue_t)underlyingQueue { return _under; }
- (void)setUnderlyingQueue:(dispatch_queue_t)q {
  if (q == dispatch_get_main_queue())
    APXRaise(NSInvalidArgumentException, @"*** %@: the main queue cannot be the underlying queue",
             APXMethodName(self, _cmd));
  [(id)q retain];
  [(id)_own release];
  _own = _under = q;
}
- (NSProgress *)progress {
  @synchronized(self) { if (!_progress) _progress = [[NSProgress discreteProgressWithTotalUnitCount:0] retain]; }
  return _progress;
}
// An operation came to the end of -start, cancelled or not: a unit, once the app has said how many there are. A -start
// of its own that does not call super gives none, nor does a barrier, in which an app sets the number.
- (void)_apxCount {
  NSProgress *p;
  @synchronized(self) { p = _progress; }
  if ([p totalUnitCount] > 0) [p _apxAddCompleted:1];
}
- (void)cancelAllOperations { for (NSOperation *op in [self operations]) [op cancel]; }
- (void)waitUntilAllOperationsAreFinished {
  LOCK;
  while ([_running count] || [_waiting count]) pthread_cond_wait(&op_done, &op_lock);
  UNLOCK;
}
@end
