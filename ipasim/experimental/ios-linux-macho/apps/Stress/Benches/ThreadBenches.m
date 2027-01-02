#import "Bench.h"
#import <os/lock.h>
#import <pthread.h>
#import <stdatomic.h>

// An operation that waits for its answer without a thread, as network code is written.
@interface AsyncOperation : NSOperation
@property (nonatomic, copy) void (^work)(void (^finish)(void));
@end

@implementation AsyncOperation {
  BOOL _running, _done;
}
- (BOOL)isAsynchronous { return YES; }
- (BOOL)isExecuting { @synchronized(self) { return _running; } }
- (BOOL)isFinished { @synchronized(self) { return _done; } }
- (void)setRunning:(BOOL)running done:(BOOL)done {
  [self willChangeValueForKey:@"isExecuting"];
  [self willChangeValueForKey:@"isFinished"];
  @synchronized(self) {
    _running = running;
    _done = done;
  }
  [self didChangeValueForKey:@"isFinished"];
  [self didChangeValueForKey:@"isExecuting"];
}
- (void)start {
  if (self.isCancelled) {
    [self setRunning:NO done:YES];
    return;
  }
  [self setRunning:YES done:NO];
  self.work(^{ [self setRunning:NO done:YES]; });
}
@end

@interface OperationBench : Bench
@end

@implementation OperationBench

+ (NSString *)title { return @"Operations"; }

- (void)startWithCompletion:(void (^)(void))completion {
  NSOperationQueue *queue = [NSOperationQueue new];
  queue.name = @"dev.apksim.hammer";
  queue.maxConcurrentOperationCount = 8;
  queue.suspended = YES;
  __block _Atomic int started = 0, finished = 0, completions = 0, running = 0, most = 0;
  NSMutableArray<NSOperation *> *operations = [NSMutableArray array];
  for (int i = 0; i < 50; i++) {
    NSBlockOperation *operation = [NSBlockOperation new];
    __weak NSBlockOperation *weak = operation;
    [operation addExecutionBlock:^{
      atomic_fetch_add(&started, 1);
      int now = atomic_fetch_add(&running, 1) + 1, seen = atomic_load(&most);
      while (now > seen && !atomic_compare_exchange_weak(&most, &seen, now)) { }
      for (int step = 0; step < 10 && !weak.isCancelled; step++) usleep(500);
      atomic_fetch_sub(&running, 1);
      if (!weak.isCancelled) atomic_fetch_add(&finished, 1);
    }];
    operation.completionBlock = ^{ atomic_fetch_add(&completions, 1); };
    [operations addObject:operation];
  }
  // Every fifth is cancelled before the queue starts: it finishes without running.
  for (NSUInteger i = 0; i < operations.count; i += 5) [operations[i] cancel];

  NSMutableArray<NSString *> *order = [NSMutableArray array];
  void (^note)(NSString *) = ^(NSString *name) { @synchronized(order) { [order addObject:name]; } };
  AsyncOperation *download = [AsyncOperation new];
  download.work = ^(void (^finish)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      note(@"download");
      finish();
    });
  };
  NSOperation *parse = [NSBlockOperation blockOperationWithBlock:^{ note(@"parse"); }];
  NSOperation *store = [NSBlockOperation blockOperationWithBlock:^{ note(@"store"); }];
  [store addDependency:parse];
  [parse addDependency:download];

  CFAbsoluteTime begun = CFAbsoluteTimeGetCurrent();
  [queue addOperations:operations waitUntilFinished:NO];
  [queue addOperations:@[ store, parse, download ] waitUntilFinished:NO];
  EXPECT_EQUAL(@(queue.operationCount), @53);
  EXPECT(started == 0, @"a suspended queue ran %d", started);
  queue.suspended = NO;

  dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    [queue waitUntilAllOperationsAreFinished];
    double time = CFAbsoluteTimeGetCurrent() - begun;
    // Completion blocks may still be on their way when the queue is empty.
    for (int i = 0; i < 200 && completions < 50; i++) usleep(5000);
    dispatch_async(dispatch_get_main_queue(), ^{
      EXPECT_EQUAL(@(started), @40);
      EXPECT_EQUAL(@(finished), @40);
      EXPECT_EQUAL(@(completions), @50);
      EXPECT(most <= 8 && most > 1, @"%d at once", most);
      EXPECT([[operations valueForKey:@"isFinished"] indexOfObject:@NO] == NSNotFound);
      EXPECT_EQUAL(order, (@[ @"download", @"parse", @"store" ]));

      // cancelAllOperations while they run: each sees it and stops.
      NSOperationQueue *serial = [NSOperationQueue new];
      serial.maxConcurrentOperationCount = 1;
      __block _Atomic int late = 0;
      for (int i = 0; i < 10; i++) {
        NSBlockOperation *slow = [NSBlockOperation new];
        __weak NSBlockOperation *weak = slow;
        [slow addExecutionBlock:^{
          if (weak.isCancelled) atomic_fetch_add(&late, 1);  // one may begin while the others are being cancelled, but not after
          while (!weak.isCancelled) usleep(500);
        }];
        [serial addOperation:slow];
      }
      usleep(20000);
      [serial cancelAllOperations];
      [serial waitUntilAllOperationsAreFinished];
      EXPECT(late <= 1, @"%d ran after they were cancelled", late);
      self.numbers = [NSString stringWithFormat:@"50 operations, 10 cancelled, %d at once: %.0f ms", most, time * 1000];
      completion();
    });
  });
}

@end

@interface LockBench : Bench
@property (atomic) NSInteger atomicProperty;
@property (atomic, copy) NSString *atomicString;
@end

@implementation LockBench {
  NSLock *_lock;
  NSRecursiveLock *_recursive;
  os_unfair_lock _unfair;
  pthread_rwlock_t _readWrite;
}

+ (NSString *)title { return @"Locks"; }

- (NSInteger)recurse:(NSInteger)depth {
  [_recursive lock];
  NSInteger result = depth == 0 ? 0 : 1 + [self recurse:depth - 1];
  [_recursive unlock];
  return result;
}

- (void)run {
  const size_t threads = 8;
  const NSInteger rounds = 5000, wanted = (NSInteger)threads * rounds;
  _lock = [NSLock new];
  _recursive = [NSRecursiveLock new];
  _unfair = OS_UNFAIR_LOCK_INIT;
  pthread_rwlock_init(&_readWrite, NULL);
  dispatch_queue_t global = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
  __block NSInteger counter = 0;
  NSMutableArray<NSString *> *times = [NSMutableArray array];
  void (^measure)(NSString *, void (^)(void)) = ^(NSString *name, void (^round)(void)) {
    counter = 0;
    double time = Milliseconds(^{
      dispatch_apply(threads, global, ^(size_t thread) {
        for (NSInteger i = 0; i < rounds; i++) round();
      });
    });
    EXPECT(counter == wanted, @"%@: %ld, not %ld", name, (long)counter, (long)wanted);
    [times addObject:[NSString stringWithFormat:@"%@ %.1f", name, time]];
  };
  measure(@"NSLock", ^{
    [self->_lock lock];
    counter++;
    [self->_lock unlock];
  });
  measure(@"recursive", ^{
    [self->_recursive lock];
    [self->_recursive lock];
    counter++;
    [self->_recursive unlock];
    [self->_recursive unlock];
  });
  measure(@"synchronized", ^{
    @synchronized(self) {
      @synchronized(self) {
        counter++;
      }
    }
  });
  measure(@"unfair", ^{
    os_unfair_lock_lock(&self->_unfair);
    counter++;
    os_unfair_lock_unlock(&self->_unfair);
  });
  measure(@"rwlock", ^{
    pthread_rwlock_wrlock(&self->_readWrite);
    counter++;
    pthread_rwlock_unlock(&self->_readWrite);
  });
  dispatch_queue_t serial = dispatch_queue_create("dev.apksim.hammer.serial", DISPATCH_QUEUE_SERIAL);
  measure(@"queue", ^{ dispatch_sync(serial, ^{ counter++; }); });
  __block _Atomic NSInteger atomic = 0;
  dispatch_apply(threads, global, ^(size_t thread) {
    for (NSInteger i = 0; i < rounds; i++) atomic_fetch_add_explicit(&atomic, 1, memory_order_relaxed);
  });
  EXPECT_EQUAL(@(atomic), @(wanted));

  EXPECT_EQUAL(@([self recurse:100]), @100);
  EXPECT([_lock tryLock]);
  EXPECT(![_lock tryLock]);
  EXPECT(![_lock lockBeforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]]);
  [_lock unlock];
  EXPECT(os_unfair_lock_trylock(&_unfair));
  EXPECT(!os_unfair_lock_trylock(&_unfair));
  os_unfair_lock_unlock(&_unfair);

  // Readers and a barrier writer: a reader never sees half of a write.
  dispatch_queue_t concurrent = dispatch_queue_create("dev.apksim.hammer.barrier", DISPATCH_QUEUE_CONCURRENT);
  dispatch_group_t group = dispatch_group_create();
  __block NSInteger first = 0, second = 0;
  __block _Atomic int torn = 0;
  for (int i = 0; i < 400; i++) {
    if (i % 4 == 0) {
      dispatch_group_enter(group);
      dispatch_barrier_async(concurrent, ^{
        first++;
        sched_yield();
        second++;
        dispatch_group_leave(group);
      });
    } else {
      dispatch_group_async(group, concurrent, ^{ if (first != second) atomic_fetch_add(&torn, 1); });
    }
  }
  EXPECT(dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0);
  EXPECT(first == 100 && second == 100 && torn == 0, @"%ld %ld %d", (long)first, (long)second, torn);

  // An atomic object property under fire: neither a crash nor half a string.
  NSArray *strings = @[ [@"a" stringByPaddingToLength:40 withString:@"a" startingAtIndex:0], [@"b" stringByPaddingToLength:40 withString:@"b" startingAtIndex:0] ];
  self.atomicString = strings[0];
  __block _Atomic int strange = 0;
  dispatch_apply(threads, global, ^(size_t thread) {
    for (int i = 0; i < 2000; i++) {
      @autoreleasepool {
        if (thread % 2) self.atomicString = [NSMutableString stringWithString:strings[i % 2]];
        else if (![strings containsObject:self.atomicString]) atomic_fetch_add(&strange, 1);
      }
    }
  });
  EXPECT_EQUAL(@(strange), @0);

  // NSCondition as a queue between a producer and a consumer; a thread's own dictionary.
  NSCondition *condition = [NSCondition new];
  NSMutableArray *box = [NSMutableArray array];
  __block NSInteger sum = 0;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  NSThread *consumer = [[NSThread alloc] initWithBlock:^{
    NSThread.currentThread.threadDictionary[@"role"] = @"consumer";
    for (int i = 0; i < 1000; i++) {
      [condition lock];
      while (box.count == 0) [condition wait];
      sum += [box.firstObject integerValue];
      [box removeObjectAtIndex:0];
      [condition unlock];
    }
    dispatch_semaphore_signal(done);
  }];
  [consumer start];
  for (int i = 1; i <= 1000; i++) {
    [condition lock];
    [box addObject:@(i)];
    [condition signal];
    [condition unlock];
  }
  EXPECT(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) == 0);
  EXPECT_EQUAL(@(sum), @500500);
  EXPECT(NSThread.currentThread.threadDictionary[@"role"] == nil);
  pthread_rwlock_destroy(&_readWrite);
  self.numbers = [NSString stringWithFormat:@"%ld rounds each, ms: %@", (long)wanted, [times componentsJoinedByString:@", "]];
}

@end

@interface TimerBench : Bench
@end

@implementation TimerBench {
  NSMutableArray<NSNumber *> *_ticks, *_frames;
  NSTimer *_timer;
  CADisplayLink *_link;
  dispatch_source_t _source;
  CFTimeInterval _start;
  NSInteger _sourceTicks;
  BOOL _performed;
  void (^_completion)(void);
}

+ (NSString *)title { return @"Timers"; }

- (void)startWithCompletion:(void (^)(void))completion {
  _completion = [completion copy];
  _ticks = [NSMutableArray array];
  _frames = [NSMutableArray array];
  _start = CACurrentMediaTime();
  _timer = [NSTimer scheduledTimerWithTimeInterval:0.05 target:self selector:@selector(tick:) userInfo:@"info" repeats:YES];
  _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)];
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
  _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  dispatch_source_set_timer(_source, dispatch_time(DISPATCH_TIME_NOW, 0), 20 * NSEC_PER_MSEC, NSEC_PER_MSEC);
  __weak TimerBench *weak = self;
  dispatch_source_set_event_handler(_source, ^{
    TimerBench *strong = weak;
    if (strong) strong->_sourceTicks++;
  });
  dispatch_resume(_source);
  [self performSelector:@selector(perform:) withObject:@"kept" afterDelay:0.1];
  [self performSelector:@selector(perform:) withObject:@"cancelled" afterDelay:0.1];
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(perform:) object:@"cancelled"];
}

- (void)perform:(NSString *)argument {
  EXPECT_EQUAL(argument, @"kept");
  EXPECT(CACurrentMediaTime() - _start >= 0.099);
  _performed = YES;
}

- (void)frame:(CADisplayLink *)link { [_frames addObject:@(link.timestamp)]; }

- (void)tick:(NSTimer *)timer {
  EXPECT_EQUAL(timer.userInfo, @"info");
  [_ticks addObject:@(CACurrentMediaTime() - _start)];
  if (_ticks.count < 20) return;
  [_timer invalidate];
  [_link invalidate];
  dispatch_source_cancel(_source);
  EXPECT(!_timer.isValid && _performed);
  double worst = 0, total = _ticks.lastObject.doubleValue;
  for (NSUInteger i = 0; i < _ticks.count; i++) {
    double late = _ticks[i].doubleValue - 0.05 * (double)(i + 1);  // against the timer's grid: lateness does not add up
    EXPECT(late > -0.002, @"tick %lu came %.1f ms early", (unsigned long)i, -late * 1000);
    worst = MAX(worst, late);
  }
  double slow = MAX(1, NSProcessInfo.processInfo.environment[@"APKSIM_TEST_SLOW"].doubleValue);  // as in tests/apptest.py
  EXPECT(worst < 0.4 * slow, @"%.0f ms late", worst * 1000);
  EXPECT(_frames.count > 5, @"%lu frames in a second", (unsigned long)_frames.count);
  for (NSUInteger i = 1; i < _frames.count; i++) EXPECT(_frames[i].doubleValue > _frames[i - 1].doubleValue);
  EXPECT(_sourceTicks >= 10 && _sourceTicks <= (NSInteger)(total / 0.02) + 2, @"%ld source events in %.2f s", (long)_sourceTicks, total);
  self.numbers = [NSString stringWithFormat:@"20 ticks in %.3f s, at most %.1f ms late, %lu frames, %ld source events", total, worst * 1000,
                                            (unsigned long)_frames.count, (long)_sourceTicks];
  _completion();
}

@end
