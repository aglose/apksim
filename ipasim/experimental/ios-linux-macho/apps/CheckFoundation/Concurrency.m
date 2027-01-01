// Run loops, timers, threads, locks, operations.
#import "Check.h"
@interface Doer : NSObject { @public int done, main; NSMutableArray *order; NSThread *on; }
@end
@implementation Doer
- (instancetype)init { if ((self = [super init])) order = [NSMutableArray array]; return self; }
- (void)tick:(NSTimer *)t { done++; if (t.userInfo) [order addObject:t.userInfo]; }
- (void)take:(id)x {
  done++;
  on = NSThread.currentThread;
  if (NSThread.isMainThread) main++;
  if (x) [order addObject:x];
}
- (void)loop {
  @autoreleasepool {
    [NSRunLoop.currentRunLoop addPort:[NSPort port] forMode:NSDefaultRunLoopMode];
    while (!NSThread.currentThread.cancelled)
      [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantFuture];
    done = 100;
  }
}
- (void)quit { [NSThread.currentThread cancel]; }
@end
static void spin(double seconds) {
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
// However slow the machine is: a minute is only for what never comes.
static void until(BOOL (^done)(void)) {
  for (double end = NSProcessInfo.processInfo.systemUptime + 60;
       !done() && NSProcessInfo.processInfo.systemUptime < end;)
    spin(0.002);
}
static int infoKept, infoLet, performed, scheduled, cancelled, fired;
static const void *info_retain(const void *p) { infoKept++; return p; }
static void info_release(const void *p) { infoLet++; }
static void source_scheduled(void *p, CFRunLoopRef l, CFRunLoopMode m) { scheduled++; }
static void source_cancelled(void *p, CFRunLoopRef l, CFRunLoopMode m) { cancelled++; }
static void source_perform(void *p) { performed++; if (p) *(int *)p += 1; }
static void timer_fired(CFRunLoopTimerRef t, void *info) { fired++; *(int *)info += 10; }
static void stop_loop(CFRunLoopTimerRef t, void *info) { CFRunLoopStop(CFRunLoopGetCurrent()); }

// Invalidating a timer or an observer lets go of what it has for its callout, which often has the timer: at once, or
// after the callout that does it.
static int alive;  // references to the info of these
static const void *alive_retain(const void *p) { alive++; return p; }
static void alive_release(const void *p) { alive--; }
static void timer_ends(CFRunLoopTimerRef t, void *info) { CFRunLoopTimerInvalidate(t); *(int *)info = alive; }
static void observer_ends(CFRunLoopObserverRef o, CFRunLoopActivity a, void *info) {
  CFRunLoopObserverInvalidate(o);
  *(int *)info = alive;
}
static void nothing(CFRunLoopTimerRef t, void *info) {}
static void nothing_seen(CFRunLoopObserverRef o, CFRunLoopActivity a, void *info) {}
@interface Ender : NSObject { @public BOOL kept; }
@end
@implementation Ender
- (void)tick:(NSTimer *)t {
  __weak id info = t.userInfo;
  [t invalidate];
  kept = info != nil;
}
- (void)run {}
@end
static void check_invalidation(void) {
  CFRunLoopRef loop = CFRunLoopGetCurrent();
  int seen = 0;
  CFRunLoopTimerContext tc = {0, &seen, alive_retain, alive_release, NULL};
  CFRunLoopObserverContext oc = {0, &seen, alive_retain, alive_release, NULL};
  CFRunLoopTimerRef t = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + 1000, 1, 0, 0, nothing, &tc);
  CFRunLoopAddTimer(loop, t, kCFRunLoopDefaultMode);
  INT(alive, 1);
  CFRunLoopTimerInvalidate(t);
  INT(alive, 0);
  CFRunLoopTimerInvalidate(t);
  CFRelease(t);
  INT(alive, 0);
  t = CFRunLoopTimerCreate(NULL, 0, 0, 0, 0, nothing, &tc);  // never in a loop, never invalidated
  CFRelease(t);
  INT(alive, 0);
  for (int repeats = 0; repeats < 2; repeats++) {
    seen = 0;
    t = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent(), repeats, 0, 0, timer_ends, &tc);
    CFRunLoopAddTimer(loop, t, kCFRunLoopDefaultMode);
    until(^BOOL { return !CFRunLoopTimerIsValid(t); });
    CHECK(seen > 0 && alive == 0);
    CFRelease(t);
  }
  t = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent(), 0, 0, 0, nothing, &tc);
  CFRunLoopAddTimer(loop, t, kCFRunLoopDefaultMode);
  until(^BOOL { return !CFRunLoopTimerIsValid(t); });
  INT(alive, 0);  // a timer that fires once is over then
  CFRelease(t);
  CFRunLoopObserverRef o = CFRunLoopObserverCreate(NULL, kCFRunLoopEntry, true, 0, nothing_seen, &oc);
  CFRunLoopAddObserver(loop, o, kCFRunLoopDefaultMode);
  INT(alive, 1);
  __block CFRunLoopRef other = NULL;
  [NSThread detachNewThreadWithBlock:^{ other = (CFRunLoopRef)CFRetain(CFRunLoopGetCurrent()); }];
  until(^BOOL { return other != NULL; });
  CFRunLoopAddObserver(other, o, kCFRunLoopDefaultMode);  // it is in one loop only
  CHECK(!CFRunLoopContainsObserver(other, o, kCFRunLoopDefaultMode));
  CFRunLoopRemoveObserver(other, o, kCFRunLoopDefaultMode);
  CHECK(CFRunLoopContainsObserver(loop, o, kCFRunLoopDefaultMode));
  CFRelease(other);
  CFRunLoopObserverInvalidate(o);
  INT(alive, 0);
  CFRunLoopObserverInvalidate(o);
  CFRelease(o);
  INT(alive, 0);
  for (int repeats = 0; repeats < 2; repeats++) {
    seen = 0;
    o = CFRunLoopObserverCreate(NULL, kCFRunLoopEntry, repeats, 0, observer_ends, &oc);
    CFRunLoopAddObserver(loop, o, kCFRunLoopDefaultMode);
    spin(0.002);
    CHECK(seen > 0 && alive == 0 && !CFRunLoopObserverIsValid(o));
    CFRelease(o);
  }
  __weak NSObject *weak;
  @autoreleasepool {
    NSObject *held = [NSObject new];
    weak = held;
    o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopEntry, true, 0,
                                           ^(CFRunLoopObserverRef x, CFRunLoopActivity a) { (void)held.hash; });
  }
  CHECK(weak != nil);
  @autoreleasepool { CFRunLoopObserverInvalidate(o); }
  CHECK(weak == nil);
  CFRelease(o);
  NSTimer *timer;
  @autoreleasepool {
    Ender *held = [Ender new];
    weak = held;
    NSInvocation *call = [NSInvocation invocationWithMethodSignature:[held methodSignatureForSelector:@selector(run)]];
    call.target = held;
    call.selector = @selector(run);
    timer = [NSTimer scheduledTimerWithTimeInterval:1000 invocation:call repeats:YES];
  }
  CHECK(weak != nil);
  @autoreleasepool { [timer invalidate]; }
  CHECK(weak == nil);
  Ender *ender = [Ender new];
  @autoreleasepool {
    timer = [NSTimer scheduledTimerWithTimeInterval:0.001 target:ender selector:@selector(tick:) userInfo:[NSObject new]
                                            repeats:YES];
  }
  until(^BOOL { return !timer.valid; });
  CHECK(ender->kept);
}

// A stop or a source of another thread is noticed at once, whatever the loop is doing at that moment.
static void loop_woken(BOOL stop) {
  static _Atomic int entered;  // the round that has begun
  __block int round = 0;
  entered = 0;
  CFRunLoopRef loop = CFRunLoopGetCurrent();
  CFStringRef mode = CFSTR("dev.apksim.woken");
  __block int hits = 0;
  CFRunLoopSourceContext sc = {.info = &hits, .perform = source_perform};
  CFRunLoopSourceRef s = CFRunLoopSourceCreate(NULL, 0, &sc);
  CFRunLoopAddSource(loop, s, mode);
  CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(
      NULL, kCFRunLoopEntry, true, 0, ^(CFRunLoopObserverRef x, CFRunLoopActivity a) { entered = round; });
  CFRunLoopAddObserver(loop, o, mode);
  enum { ROUNDS = 5000 };
  int late = 0, wrong = 0;
  dispatch_group_t g = dispatch_group_create();
  dispatch_group_async(g, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    for (int i = 0; i < ROUNDS; i++) {
      while (entered <= i) {}
      for (CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + i % 200 * 1e-7; CFAbsoluteTimeGetCurrent() < end;) {}
      if (!stop) CFRunLoopSourceSignal(s);
      if (stop) CFRunLoopStop(loop); else CFRunLoopWakeUp(loop);
    }
  });
  for (int i = 0; i < ROUNDS; i++) {
    round = i + 1;
    CFAbsoluteTime t = CFAbsoluteTimeGetCurrent();
    CFRunLoopRunResult r = CFRunLoopRunInMode(mode, late ? 0.2 : 3, true);
    late += CFAbsoluteTimeGetCurrent() - t > (late ? 0.15 : 2.5);
    wrong += r != (stop ? kCFRunLoopRunStopped : kCFRunLoopRunHandledSource);
    if (late > 5) { report(NO, __FILE__, __LINE__, "woken", F(@"late in round %d", i)); entered = ROUNDS; break; }
  }
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  INT(late, 0);
  if (!late) INT(wrong, 0);
  CFRunLoopObserverInvalidate(o);
  CFRelease(o);
  // An observer that stops the run it is told of ends it before it waits.
  o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopEntry, true, 0,
                                         ^(CFRunLoopObserverRef x, CFRunLoopActivity a) { CFRunLoopStop(loop); });
  CFRunLoopAddObserver(loop, o, mode);
  CFAbsoluteTime t = CFAbsoluteTimeGetCurrent();
  INT(CFRunLoopRunInMode(mode, 2, false), kCFRunLoopRunStopped);
  CHECK(CFAbsoluteTimeGetCurrent() - t < 1);
  CFRunLoopObserverInvalidate(o);
  CFRelease(o);
  CFRunLoopSourceInvalidate(s);
  CFRelease(s);
}

void check_loop(void) {
  Doer *d = [Doer new];
  double start = NSProcessInfo.processInfo.systemUptime;
  spin(0.05);
  double took = NSProcessInfo.processInfo.systemUptime - start;
  CHECK(took >= 0.049);
  NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:0.02 target:d selector:@selector(tick:) userInfo:@"x"
                                               repeats:YES];
  CHECK(t.valid && t.timeInterval == 0.02 && [t.userInfo isEqual:@"x"]);
  while (d->done < 3) spin(0.01);
  [t invalidate];
  int seen = d->done;
  spin(0.05);
  CHECK(d->done == seen && !t.valid);
  t = [NSTimer scheduledTimerWithTimeInterval:0.001 target:d selector:@selector(tick:) userInfo:nil repeats:NO];
  spin(0.03);
  CHECK(d->done == seen + 1 && !t.valid && t.timeInterval == 0);
  [d->order removeAllObjects];
  for (NSNumber *delay in @[ @0.03, @0.01, @0.02 ])
    [NSRunLoop.mainRunLoop addTimer:[NSTimer timerWithTimeInterval:delay.doubleValue target:d selector:@selector(tick:)
                                                          userInfo:delay
                                                           repeats:NO]
                            forMode:NSRunLoopCommonModes];
  spin(0.1);
  SAME(d->order, (@[ @0.01, @0.02, @0.03 ]));
  // A busy machine: when the loop runs at last its time is over, and the host's frame timer is due too.
  __block int ready = 0;
  for (int i = 0; i < 2; i++)
    [NSTimer scheduledTimerWithTimeInterval:0.001 repeats:NO block:^(NSTimer *x) { ready++; }];
  [NSRunLoop.mainRunLoop performBlock:^{ ready++; }];
  usleep(60000);
  [NSRunLoop.mainRunLoop runUntilDate:NSDate.date];
  INT(ready, 3);
  // One turn runs the blocks that wait, also when a source ends it: Compose runs the loop once for its block and then waits
  // for that. Within a block too, and one that a block adds is for a later turn.
  __block int sourced = 0;
  CFRunLoopSourceContext ending = {.info = &sourced, .perform = source_perform};
  CFRunLoopSourceRef ender = CFRunLoopSourceCreate(NULL, 0, &ending);
  CFRunLoopAddSource(CFRunLoopGetMain(), ender, kCFRunLoopCommonModes);
  for (int k = 0; k < 20; k++) {
    __block int blocks = 0;
    __block BOOL inner = NO;
    [NSRunLoop.mainRunLoop performBlock:^{
      blocks++;
      CFRunLoopSourceSignal(ender);
      [NSRunLoop.mainRunLoop performBlock:^{ inner = YES; }];
      [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.date];
      CHECK(inner);
      [NSRunLoop.mainRunLoop performBlock:^{ blocks += 10; }];
      INT(blocks, 1);
    }];
    CFRunLoopSourceSignal(ender);
    [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.date];
    CHECK(inner && blocks % 10 == 1);
    [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.date];
    INT(blocks, 11);
  }
  CHECK(sourced >= 20);
  CFRunLoopSourceInvalidate(ender);
  CFRelease(ender);
  // A block that always asks for another does not keep a turn from ending.
  __block int again = 0;
  __block __weak void (^ask)(void);
  void (^asking)(void) = ^{ if (++again < 100000) [NSRunLoop.mainRunLoop performBlock:ask]; };
  ask = asking;
  [NSRunLoop.mainRunLoop performBlock:asking];
  [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.date];
  CHECK(again >= 1 && again < 100);
  again = 100000;
  spin(0.01);
  // Nor one that wakes the loop as well: timers and the main queue have their turn all the same.
  __block int rounds = 0, others = 0;
  __block __weak void (^wake)(void);
  void (^waking)(void) = ^{
    if (++rounds >= 100000 || others >= 2) return;
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, wake);
    CFRunLoopWakeUp(CFRunLoopGetMain());
  };
  wake = waking;
  [NSRunLoop.mainRunLoop performBlock:waking];
  dispatch_async(dispatch_get_main_queue(), ^{ others++; });
  [NSTimer scheduledTimerWithTimeInterval:0.001 repeats:NO block:^(NSTimer *x) { others++; }];
  [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
  CHECK(others == 2 && rounds < 100000);
  rounds = 100000;
  spin(0.01);
  // Nor one that signals a source each time.
  rounds = others = 0;
  CFRunLoopSourceContext quiet = {.perform = source_perform};
  CFRunLoopSourceRef each = CFRunLoopSourceCreate(NULL, 0, &quiet);
  CFRunLoopAddSource(CFRunLoopGetMain(), each, kCFRunLoopDefaultMode);
  __block __weak void (^signal)(void);
  void (^signalling)(void) = ^{
    if (++rounds >= 100000 || others >= 2) return;
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, signal);
    CFRunLoopSourceSignal(each);
  };
  signal = signalling;
  [NSRunLoop.mainRunLoop performBlock:signalling];
  dispatch_async(dispatch_get_main_queue(), ^{ others++; });
  [NSTimer scheduledTimerWithTimeInterval:0.001 repeats:NO block:^(NSTimer *x) { others++; }];
  [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
  CHECK(others == 2 && rounds < 100000);
  rounds = 100000;
  CFRunLoopSourceInvalidate(each);
  CFRelease(each);
  spin(0.01);
  __weak Doer *weak;
  @autoreleasepool {
    Doer *held = [Doer new];
    weak = held;
    t = [NSTimer scheduledTimerWithTimeInterval:100 target:held selector:@selector(tick:) userInfo:nil repeats:YES];
    held = nil;
  }
  CHECK(weak != nil);  // a timer keeps its target
  @autoreleasepool { [t invalidate]; }
  CHECK(weak == nil);
  // Delayed performing
  d->done = 0;
  [d->order removeAllObjects];
  [d performSelector:@selector(take:) withObject:@"kept" afterDelay:0];
  [d performSelector:@selector(take:) withObject:@"dropped" afterDelay:0];
  [NSObject cancelPreviousPerformRequestsWithTarget:d selector:@selector(take:) object:@"dropped"];
  INT(d->done, 0);
  spin(0.02);
  SAME(d->order, @[ @"kept" ]);
  [d performSelector:@selector(take:) withObject:nil afterDelay:0.001];
  [NSObject cancelPreviousPerformRequestsWithTarget:d];
  spin(0.02);
  INT(d->done, 1);
  // A thread that ends without running its loop takes its requests along, and what they hold.
  __weak Doer *left;
  @autoreleasepool {
    Doer *asked = [Doer new];
    left = asked;
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
      for (int i = 0; i < 50; i++) [asked performSelector:@selector(take:) withObject:@(i) afterDelay:0];
      [d performSelector:@selector(take:) withObject:@"never" afterDelay:0];
    }];
    [thread start];
    until(^{ return thread.finished; });
  }
  until(^BOOL { return left == nil; });
  CHECK(left == nil);
  // Another thread's requests are not this one's to cancel.
  [d performSelector:@selector(take:) withObject:@"mine" afterDelay:0];
  __block BOOL over = NO;
  [NSThread detachNewThreadWithBlock:^{
    [NSObject cancelPreviousPerformRequestsWithTarget:d];
    over = YES;
  }];
  until(^{ return over; });
  spin(0.02);
  SAME(d->order.lastObject, @"mine");
  [NSObject cancelPreviousPerformRequestsWithTarget:d];
  INT(d->done, 2);
  // Modes
  NSRunLoopMode mine = @"dev.apksim.mode";
  CHECK(![NSRunLoop.mainRunLoop runMode:mine beforeDate:NSDate.distantFuture]);  // nothing in it
  INT(CFRunLoopRunInMode((__bridge CFStringRef)mine, 1, false), kCFRunLoopRunFinished);
  INT(CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, false), kCFRunLoopRunTimedOut);
  d->done = 0;
  [NSTimer scheduledTimerWithTimeInterval:0.01 target:d selector:@selector(tick:) userInfo:nil repeats:NO];
  __block int inMine = 0;
  __block NSString *mode = nil;
  NSTimer *own = [NSTimer timerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *x) {
    inMine++;
    mode = NSRunLoop.currentRunLoop.currentMode;
  }];
  [NSRunLoop.mainRunLoop addTimer:own forMode:mine];
  INT(CFRunLoopRunInMode((__bridge CFStringRef)mine, 0.05, false), kCFRunLoopRunTimedOut);
  CHECK(inMine >= 1 && d->done == 0);
  SAME(mode, mine);
  seen = inMine;
  spin(0.04);
  CHECK(inMine == seen && d->done == 1);  // and now the other way round
  [own invalidate];
  // Observers see a run's stages in order.
  NSMutableArray *stages = [NSMutableArray array];
  CFRunLoopObserverRef o =
      CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopAllActivities, true, 0,
                                         ^(CFRunLoopObserverRef x, CFRunLoopActivity a) { [stages addObject:@(a)]; });
  CFRunLoopAddObserver(CFRunLoopGetCurrent(), o, (__bridge CFStringRef)mine);
  NSTimer *far = [NSTimer timerWithTimeInterval:1000 repeats:NO block:^(NSTimer *x) {}];
  [NSRunLoop.mainRunLoop addTimer:far forMode:mine];
  for (int i = 0; i < 1000 && ![stages containsObject:@(kCFRunLoopAfterWaiting)]; i++)
    CFRunLoopRunInMode((__bridge CFStringRef)mine, 0.02, false);
  CHECK([[stages componentsJoinedByString:@" "] containsString:@"2 4 32 64"]);
  [far invalidate];
  [stages removeAllObjects];
  int info = 0;
  CFRunLoopTimerContext tc = {0, &info, info_retain, info_release, NULL};
  CFRunLoopTimerRef ct = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + 0.02, 0, 0, 0, timer_fired, &tc);
  CFRunLoopAddTimer(CFRunLoopGetCurrent(), ct, (__bridge CFStringRef)mine);
  CHECK(CFRunLoopContainsTimer(CFRunLoopGetCurrent(), ct, (__bridge CFStringRef)mine) &&
        !CFRunLoopContainsTimer(CFRunLoopGetCurrent(), ct, kCFRunLoopDefaultMode));
  INT(CFRunLoopRunInMode((__bridge CFStringRef)mine, 1, false), kCFRunLoopRunFinished);  // the only timer is over
  INT(info, 10);
  CHECK(!CFRunLoopTimerIsValid(ct));
  CFRelease(ct);
  CHECK(infoKept == 1 && infoLet == 1);
  // The host's frames make more turns, and one that finds a timer due does not wait.
  NSString *text = [stages componentsJoinedByString:@" "];
  for (NSString *turn in @[ @" 32 64", @" 2 4" ])
    text = [text stringByReplacingOccurrencesOfString:turn withString:@""];
  SAME(text, @"1 128");
  CFRunLoopObserverInvalidate(o);
  CHECK(!CFRunLoopContainsObserver(CFRunLoopGetCurrent(), o, (__bridge CFStringRef)mine));
  CFRelease(o);
  // Sources
  int hits = 0;
  CFRunLoopSourceContext sc = {.info = &hits,
                               .retain = info_retain,
                               .release = info_release,
                               .schedule = source_scheduled,
                               .cancel = source_cancelled,
                               .perform = source_perform};
  CFRunLoopSourceRef s = CFRunLoopSourceCreate(NULL, 0, &sc);
  CFRunLoopAddSource(CFRunLoopGetCurrent(), s, kCFRunLoopDefaultMode);
  INT(scheduled, 1);
  CFRunLoopSourceSignal(s);
  CFRunLoopSourceSignal(s);
  INT(CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, true), kCFRunLoopRunHandledSource);
  INT(hits, 1);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20000000), dispatch_get_global_queue(0, 0), ^{
    CFRunLoopSourceSignal(s);
    CFRunLoopWakeUp(CFRunLoopGetMain());
  });
  INT(CFRunLoopRunInMode(kCFRunLoopDefaultMode, 5, true), kCFRunLoopRunHandledSource);
  INT(hits, 2);
  CFRunLoopSourceInvalidate(s);
  CHECK(cancelled == 1 && !CFRunLoopSourceIsValid(s) &&
        !CFRunLoopContainsSource(CFRunLoopGetCurrent(), s, kCFRunLoopDefaultMode));
  CFRelease(s);
  ct = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + 0.01, 0, 0, 0, stop_loop, NULL);
  CFRunLoopAddTimer(CFRunLoopGetCurrent(), ct, kCFRunLoopCommonModes);
  INT(CFRunLoopRunInMode(kCFRunLoopDefaultMode, 5, false), kCFRunLoopRunStopped);
  CFRelease(ct);
  loop_woken(NO);
  loop_woken(YES);
  NSThread *other = [[NSThread alloc] initWithBlock:^{ loop_woken(NO); loop_woken(YES); d->done = -1; }];
  [other start];
  until(^{ return (BOOL)(d->done == -1); });
  INT(d->done, -1);
  __block BOOL blockRan = NO;
  CFRunLoopPerformBlock(CFRunLoopGetCurrent(), kCFRunLoopDefaultMode, ^{ blockRan = YES; });
  CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, false);
  CHECK(blockRan);
  // A loop inside a block of the main queue leaves the queue's other blocks, but serves timers.
  __block int queued = 0, timed = 0;
  dispatch_async(dispatch_get_main_queue(), ^{
    dispatch_async(dispatch_get_main_queue(), ^{ queued++; });
    [NSTimer scheduledTimerWithTimeInterval:0.001 repeats:NO block:^(NSTimer *x) { timed++; }];
    spin(0.03);
    CHECK(queued == 0 && timed == 1);
  });
  spin(0.08);
  INT(queued, 1);
  check_invalidation();
}

// Its owner lets go of it, and of what it was given, while it is at work.
@interface Job : NSObject { @public Job *_job, *_with; }
@end
static Job *owner;
static _Atomic int jobsGone;
static int goneEarly;
@implementation Job
- (void)start:(NSThread *)t {
  _job = [Job new];
  _with = [Job new];
  jobsGone = 0;
  goneEarly = -1;
  [_job performSelector:@selector(finish:) onThread:t withObject:_with waitUntilDone:YES];
}
- (void)finish:(id)with {
  owner->_job = owner->_with = nil;
  goneEarly = jobsGone;
}
- (void)dealloc { jobsGone++; }
@end
// Runs in a thread that it has itself.
@interface Holder : NSObject { @public NSThread *thread; NSRunLoop *loop; dispatch_semaphore_t go; int caught; }
@end
@implementation Holder
- (instancetype)init {
  if ((self = [super init])) {
    thread = [[NSThread alloc] initWithTarget:self selector:@selector(wait) object:nil];
    go = dispatch_semaphore_create(0);
  }
  return self;
}
- (void)wait { loop = NSRunLoop.currentRunLoop; dispatch_semaphore_wait(go, DISPATCH_TIME_FOREVER); }
- (void)loop {
  [NSRunLoop.currentRunLoop addPort:[NSPort port] forMode:NSDefaultRunLoopMode];
  while (!caught) {
    @try { [NSRunLoop.currentRunLoop run]; } @catch (NSException *e) { caught++; }
  }
}
- (void)raise { [NSException raise:@"Mine" format:@"raised"]; }
- (void)leave { [NSThread exit]; }
@end
// What becomes of a wait for the thread: 1 it goes on, -1 it is told that the thread has ended, 0 nothing, for ever.
static int waited(id target, SEL sel, NSThread *t) {
  __block _Atomic int what = 0;
  [NSThread detachNewThreadWithBlock:^{
    @try {
      [target performSelector:sel onThread:t withObject:nil waitUntilDone:YES];
      what = 1;
    } @catch (NSException *e) { what = [e.name isEqual:NSDestinationInvalidException] ? -1 : -2; }
  }];
  until(^BOOL { return what != 0; });
  return what;
}
static void check_thread_ends(void) {
  Doer *d = [Doer new];
  Holder *h = [Holder new];
  [h->thread start];
  dispatch_semaphore_signal(h->go);
  until(^{ return h->thread.finished; });
  INT(waited(d, @selector(take:), h->thread), -1);
  __weak id weak;
  @autoreleasepool {
    Doer *late = [Doer new];
    weak = late;
    [late performSelector:@selector(take:) onThread:h->thread withObject:nil waitUntilDone:NO];
  }
  CHECK(weak == nil);  // what never comes is not kept
  @autoreleasepool {
    Holder *held = [Holder new];
    weak = held;
    [held->thread start];
    dispatch_semaphore_signal(held->go);
  }
  until(^BOOL { return weak == nil; });
  CHECK(weak == nil);  // it has the thread, and the end of that lets go of it
  // The thread ends with the call still waiting, just before it or just after; somebody has its run loop.
  for (int i = 0; i < 60; i++) {
    h = [Holder new];
    [h->thread start];
    dispatch_semaphore_t go = h->go;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, i % 20 * 100000), dispatch_get_global_queue(0, 0),
                   ^{ dispatch_semaphore_signal(go); });
    int what = waited(d, @selector(take:), h->thread);
    if (what != -1) { INT(what, -1); break; }
  }
  INT(d->done, 0);
  // Its owner lets go of what was to be called meanwhile: the exception names it all the same.
  h = [Holder new];
  [h->thread start];
  Job *has = [Job new];
  has->_job = [Job new];
  CFTypeRef job = (__bridge CFTypeRef)has->_job;
  long count = CFGetRetainCount(job);
  NSThread *ends = h->thread;
  __block NSString *reason;
  __block _Atomic BOOL told = NO;
  jobsGone = 0;
  [NSThread detachNewThreadWithBlock:^{
    @try {
      [has->_job performSelector:@selector(finish:) onThread:ends withObject:nil waitUntilDone:YES];
    } @catch (NSException *e) { reason = e.reason; }
    told = YES;
  }];
  until(^BOOL { return CFGetRetainCount(job) > count; });
  has->_job = nil;
  dispatch_semaphore_signal(h->go);
  until(^BOOL { return told; });
  INT(jobsGone, 1);
  SAME(reason, @"*** -[Job performSelector:onThread:withObject:waitUntilDone:modes:]: "
                "target thread exited while waiting for the perform");
  // Whoever waits goes on when the method raises, or ends the thread.
  h = [Holder new];
  h->thread = [[NSThread alloc] initWithTarget:h selector:@selector(loop) object:nil];
  [h->thread start];
  INT(waited(h, @selector(raise), h->thread), 1);
  until(^{ return h->thread.finished; });
  INT(h->caught, 1);
  h->caught = 0;
  h->thread = [[NSThread alloc] initWithTarget:h selector:@selector(loop) object:nil];
  [h->thread start];
  CHECK(waited(h, @selector(leave), h->thread) != 0);
}

void check_threads(void) {
  CHECK(NSThread.isMainThread && NSThread.currentThread == NSThread.mainThread);
  Doer *d = [Doer new];
  NSThread *t = [[NSThread alloc] initWithTarget:d selector:@selector(loop) object:nil];
  t.name = @"worker";
  CHECK(!t.executing);
  [t start];
  [d performSelector:@selector(take:) onThread:t withObject:@"a" waitUntilDone:YES];
  CHECK(d->done == 1 && d->main == 0 && d->on == t && [d->on.name isEqual:@"worker"]);
  // Who has waited finds nothing held any more: GCDAsyncSocket waits like this in its -dealloc.
  NSObject *one = [NSObject new];
  long count = CFGetRetainCount((__bridge CFTypeRef)one), held = 0;
  for (int i = 0; i < 2000; i++) {
    [one performSelector:@selector(isEqual:) onThread:t withObject:one waitUntilDone:YES];
    held += CFGetRetainCount((__bridge CFTypeRef)one) != count;
  }
  INT(held, 0);
  owner = [Job new];
  [owner start:t];
  CHECK(goneEarly == 0 && jobsGone == 2);
  [d performSelector:@selector(quit) onThread:t withObject:nil waitUntilDone:NO];
  until(^{ return t.finished; });
  CHECK(t.finished && d->done == 100);
  [NSThread detachNewThreadWithBlock:^{
    [d performSelectorOnMainThread:@selector(take:) withObject:@"main" waitUntilDone:YES];
    d->done = 7;
  }];
  until(^BOOL { return d->done == 7; });
  CHECK(d->main == 1 && d->done == 7);
  __block int total = 0;
  NSLock *lock = [NSLock new];
  NSObject *token = [NSObject new];
  dispatch_group_t g = dispatch_group_create();
  for (int i = 0; i < 4; i++)
    dispatch_group_async(g, dispatch_get_global_queue(0, 0), ^{
      for (int k = 0; k < 500; k++) {
        if (k % 2) {
          [lock lock];
          @synchronized(token) {
            total++;
          }
          [lock unlock];
        } else {
          [lock lock];
          total++;
          [lock unlock];
        }
      }
    });
  dispatch_group_wait(g, DISPATCH_TIME_FOREVER);
  INT(total, 2000);
  CHECK([lock tryLock] && ![lock tryLock]);
  CHECK(![lock lockBeforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]]);
  [lock unlock];
  NSRecursiveLock *r = [NSRecursiveLock new];
  [r lock];
  CHECK([r tryLock]);
  [r unlock];
  [r unlock];
  NSCondition *c = [NSCondition new];
  __block BOOL ready = NO;
  [NSThread detachNewThreadWithBlock:^{ [c lock]; ready = YES; [c signal]; [c unlock]; }];
  [c lock];
  while (!ready) [c wait];
  CHECK(![c waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]]);
  [c unlock];
  NSConditionLock *cl = [[NSConditionLock alloc] initWithCondition:0];
  [NSThread detachNewThreadWithBlock:^{ [cl lockWhenCondition:0]; [cl unlockWithCondition:5]; }];
  [cl lockWhenCondition:5];
  INT(cl.condition, 5);
  [cl unlock];
  NSThread.currentThread.threadDictionary[@"k"] = @1;
  SAME(NSThread.currentThread.threadDictionary[@"k"], @1);
  CHECK([[NSThread callStackSymbols].firstObject containsString:@"CheckFoundation "]);  // the caller, not the method itself
  check_thread_ends();
}

@interface Slow : NSOperation { BOOL _on, _over; }
@end
@implementation Slow
- (BOOL)isAsynchronous { return YES; }
- (BOOL)isExecuting { return _on; }
- (BOOL)isFinished { return _over; }
- (void)start {
  [self willChangeValueForKey:@"isExecuting"]; _on = YES; [self didChangeValueForKey:@"isExecuting"];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10000000), dispatch_get_global_queue(0, 0), ^{
    [self willChangeValueForKey:@"isExecuting"]; [self willChangeValueForKey:@"isFinished"];
    self->_on = NO; self->_over = YES;
    [self didChangeValueForKey:@"isFinished"]; [self didChangeValueForKey:@"isExecuting"];
  });
}
@end
static void check_queue_progress(void) {
  NSOperationQueue *q = [NSOperationQueue new];
  NSProgress *p = q.progress;
  [q addOperationWithBlock:^{}];
  [q waitUntilAllOperationsAreFinished];
  CHECK(p == q.progress && p.totalUnitCount == 0 && p.completedUnitCount == 0);  // nobody has said how many
  p.totalUnitCount = 400;
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < 197; i++) [all addObject:[NSBlockOperation blockOperationWithBlock:^{ usleep(100); }]];
  [q addOperations:all waitUntilFinished:YES];
  INT(p.completedUnitCount, 197);
  q.suspended = YES;
  NSOperation *cancelled = [NSBlockOperation blockOperationWithBlock:^{}];
  [q addOperation:cancelled];
  [cancelled cancel];
  Slow *own = [Slow new];  // with a -start of its own
  [q addOperation:own];
  __block int64_t before = 0;
  [q addBarrierBlock:^{
    before = p.completedUnitCount;
    p.totalUnitCount = 200;
  }];
  q.suspended = NO;
  [q waitUntilAllOperationsAreFinished];
  CHECK(own.finished && before == 198 && p.completedUnitCount == 198 && !p.finished);
  for (int i = 0; i < 2; i++) [q addOperationWithBlock:^{}];
  [q waitUntilAllOperationsAreFinished];
  CHECK(p.completedUnitCount == 200 && p.finished && p.fractionCompleted == 1);
}
void check_operations(void) {
  NSOperationQueue *q = [NSOperationQueue new];
  NSMutableArray *order = [NSMutableArray array];
  void (^note)(id) = ^(id x) { @synchronized(order) { [order addObject:x]; } };
  NSOperation *a = [NSBlockOperation blockOperationWithBlock:^{ usleep(20000); note(@"a"); }];
  NSOperation *b = [NSBlockOperation blockOperationWithBlock:^{ note(@"b"); }];
  NSOperation *c = [NSBlockOperation blockOperationWithBlock:^{ note(@"c"); }];
  Slow *s = [Slow new];
  [b addDependency:a];
  [s addDependency:b];
  [c addDependency:s];
  CHECK(!b.ready && a.ready);
  __block BOOL completed = NO;
  c.completionBlock = ^{ completed = YES; };
  [q addOperations:@[ c, s, b, a ] waitUntilFinished:YES];
  SAME(order, (@[ @"a", @"b", @"c" ]));
  CHECK(a.finished && s.finished && c.finished && !c.executing);
  until(^{ return completed; });
  CHECK(completed);
  int counted = 0;  // who has waited for an operation finds it gone from the queue
  for (int i = 0; i < 300; i++) {
    NSOperation *quick = [NSBlockOperation blockOperationWithBlock:^{}];
    [q addOperation:quick];
    [quick waitUntilFinished];
    counted += q.operationCount != 0 || !quick.finished;
  }
  INT(counted, 0);
  [order removeAllObjects];
  q.maxConcurrentOperationCount = 1;
  q.suspended = YES;
  NSOperation *low = [NSBlockOperation blockOperationWithBlock:^{ note(@"low"); }],
              *high = [NSBlockOperation blockOperationWithBlock:^{ note(@"high"); }];
  low.queuePriority = NSOperationQueuePriorityLow;
  high.queuePriority = NSOperationQueuePriorityVeryHigh;
  [q addOperation:low];
  [q addOperationWithBlock:^{ note(@"mid"); }];
  [q addOperation:high];
  usleep(10000);
  INT(order.count, 0);
  INT(q.operationCount, 3);
  q.suspended = NO;
  [q waitUntilAllOperationsAreFinished];
  SAME(order, (@[ @"high", @"mid", @"low" ]));
  [order removeAllObjects];
  q.suspended = YES;
  NSOperation *gone = [NSBlockOperation blockOperationWithBlock:^{ note(@"cancelled ran"); }];
  [q addOperation:gone];
  [q cancelAllOperations];
  q.suspended = NO;
  [q waitUntilAllOperationsAreFinished];
  CHECK(gone.cancelled && gone.finished && order.count == 0);
  NSBlockOperation *many = [NSBlockOperation blockOperationWithBlock:^{ note(@1); }];
  [many addExecutionBlock:^{ note(@2); }];
  [many start];
  INT(order.count, 2);
  __block int on = 0;
  [NSOperationQueue.mainQueue addOperationWithBlock:^{
    on = NSThread.isMainThread && NSOperationQueue.currentQueue == NSOperationQueue.mainQueue ? 1 : 2;
  }];
  until(^BOOL { return on != 0; });
  INT(on, 1);
  THROWS(NSInvalidArgumentException, [q addOperation:many]);
  NSInvocationOperation *io = [[NSInvocationOperation alloc] initWithTarget:@"abc" selector:@selector(uppercaseString)
                                                                     object:nil];
  [io start];
  SAME(io.result, @"ABC");
  check_queue_progress();
}
