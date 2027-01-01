// NSThread, the locks, performing selectors on threads. APX_NO_ARC
#import "Foundation_Private.h"
#import "ApxLoop.h"
#include <objc/message.h>
#include <pthread.h>
#include <time.h>
#include <unistd.h>
#include <errno.h>

NSNotificationName const NSWillBecomeMultiThreadedNotification = @"NSWillBecomeMultiThreadedNotification",
    NSDidBecomeSingleThreadedNotification = @"NSDidBecomeSingleThreadedNotification",
    NSThreadWillExitNotification = @"NSThreadWillExitNotification";

extern void pthread_exit(void *) __attribute__((noreturn));

NSArray *APXCallSymbols(NSArray *addresses) {  // "0   App   0x0000000104c3a1b0 -[Foo bar] + 24"
  NSMutableArray *a = [NSMutableArray array];
  for (NSNumber *n in addresses) {
    char text[512] = "";
    apx_symbolize((const void *)[n unsignedLongValue], text, sizeof text);
    char *tick = strchr(text, '`');
    if (tick) *tick = 0;
    [a addObject:[NSString stringWithFormat:@"%-4lu%-35s 0x%016lx %s", (unsigned long)[a count], tick ? text : "???",
                                            [n unsignedLongValue], tick ? tick + 1 : text]];
  }
  return a;
}
@implementation NSThread {
  id _target, _argument;
  SEL _selector;
  void (^_block)(void);
  NSMutableDictionary *_dictionary;
  NSString *_name;
  NSUInteger _stack;
  double _priority;
  NSQualityOfService _qos;
  BOOL _main;
  volatile int _state;  // 0 new, 1 running, 2 done
  volatile int _cancelled;
}
static pthread_key_t key;
static NSThread *main_thread;
static BOOL several;
static void thread_gone(void *t) {
  NSThread *thread = t;
  pthread_setspecific(key, thread);  // -dealloc of what it holds may ask for the current thread
  void *pool = objc_autoreleasePoolPush();
  thread->_state = 2;
  APXRunLoopEnd(thread);  // first: the app's code below may wait for somebody who waits for this thread
  [[NSNotificationCenter defaultCenter] postNotificationName:NSThreadWillExitNotification object:thread];
  // What it was given goes now and not with the NSThread, which is often in an ivar of its target.
  id target = thread->_target, argument = thread->_argument, block = (id)thread->_block;
  thread->_target = thread->_argument = nil;
  thread->_block = nil;
  [target release];
  [argument release];
  [block release];
  NSMutableDictionary *dictionary;
  @synchronized(thread) {
    dictionary = thread->_dictionary;
    thread->_dictionary = nil;
  }
  [dictionary release];
  objc_autoreleasePoolPop(pool);
  pthread_setspecific(key, NULL);
  [thread release];
}
static void prepare(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    pthread_key_create(&key, thread_gone);
    main_thread = [[NSThread alloc] init];
    main_thread->_main = YES;
    main_thread->_state = 1;
  });
}
- (id)init {
  if ((self = [super init])) { _priority = 0.5; _stack = 512 * 1024; _qos = NSQualityOfServiceDefault; }
  return self;
}
- (id)initWithTarget:(id)target selector:(SEL)sel object:(id)argument {
  if ((self = [self init])) {
    _target = [target retain];
    _selector = sel;
    _argument = [argument retain];
  }
  return self;
}
- (id)initWithBlock:(void (^)(void))block {
  if ((self = [self init])) _block = [block copy];
  return self;
}
- (void)dealloc {
  [_target release];
  [_argument release];
  [_block release];
  [_dictionary release];
  [_name release];
  [super dealloc];
}
+ (NSThread *)currentThread {
  prepare();
  if (apx_is_main_thread()) return main_thread;
  NSThread *t = pthread_getspecific(key);
  if (!t) {  // a thread that dispatch or the app made
    t = [[NSThread alloc] init];
    t->_state = 1;
    pthread_setspecific(key, t);
  }
  return t;
}
+ (NSThread *)mainThread { prepare(); return main_thread; }
+ (BOOL)isMainThread { return apx_is_main_thread() != 0; }
- (BOOL)isMainThread { return _main; }
+ (BOOL)isMultiThreaded { return several; }
static void *run_thread(void *t) {
  NSThread *thread = t;
  pthread_setspecific(key, thread);
  void *pool = objc_autoreleasePoolPush();
  if (thread->_name) pthread_setname_np([thread->_name UTF8String]);
  if (!thread->_cancelled) [thread main];
  objc_autoreleasePoolPop(pool);
  return NULL;
}
- (void)start {
  prepare();
  if (_state || _main)
    APXRaise(NSInvalidArgumentException, @"*** %@: attempt to start the thread again", APXMethodName(self, _cmd));
  _state = 1;
  several = YES;
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  pthread_attr_setdetachstate(&attr, 2);
  pthread_attr_setstacksize(&attr, MAX(_stack, 512 * 1024));
  pthread_t p;
  int err = pthread_create(&p, &attr, run_thread, [self retain]);
  pthread_attr_destroy(&attr);
  if (err)
    APXRaise(NSInvalidArgumentException, @"*** %@: Thread creation failed with error %d", APXMethodName(self, _cmd),
             err);
}
- (void)main {
  if (_block) _block();
  else if (_target) ((void (*)(id, SEL, id))objc_msgSend)(_target, _selector, _argument);
}
- (void)cancel { _cancelled = 1; }
- (BOOL)isCancelled { return _cancelled != 0; }
- (BOOL)isExecuting { return _state == 1; }
- (BOOL)isFinished { return _state == 2; }
+ (void)exit {
  if (apx_is_main_thread()) apx_exit(0, "+[NSThread exit] on the main thread");
  pthread_exit(NULL);
}
+ (void)detachNewThreadWithBlock:(void (^)(void))block { [[[[self alloc] initWithBlock:block] autorelease] start]; }
+ (void)detachNewThreadSelector:(SEL)sel toTarget:(id)target withObject:(id)argument {
  [[[[self alloc] initWithTarget:target selector:sel object:argument] autorelease] start];
}
- (NSMutableDictionary *)threadDictionary {
  @synchronized(self) { if (!_dictionary) _dictionary = [[NSMutableDictionary alloc] init]; }
  return _dictionary;
}
+ (void)sleepUntilDate:(NSDate *)date { [self sleepForTimeInterval:[date timeIntervalSinceNow]]; }
+ (void)sleepForTimeInterval:(NSTimeInterval)s {
  if (!(s > 0)) return;
  struct timespec t = {.tv_sec = (time_t)s, .tv_nsec = (long)((s - floor(s)) * 1e9)};
  while (nanosleep(&t, &t) && errno == EINTR) {}
}
+ (double)threadPriority { return [[self currentThread] threadPriority]; }
+ (BOOL)setThreadPriority:(double)p { [[self currentThread] setThreadPriority:p]; return YES; }
- (double)threadPriority { return _priority; }
- (void)setThreadPriority:(double)p { _priority = p; }  // the container's threads all have the same priority
- (NSQualityOfService)qualityOfService { return _qos; }
- (void)setQualityOfService:(NSQualityOfService)q { _qos = q; }
- (NSUInteger)stackSize { return _stack; }
- (void)setStackSize:(NSUInteger)n { _stack = n; }
- (NSString *)name {
  @synchronized(self) { return [[_name retain] autorelease] ?: _main ? @"main" : @""; }
}
- (void)setName:(NSString *)name {
  @synchronized(self) {
    [_name autorelease];
    _name = [name copy];
  }
  if (!_main && name && [NSThread currentThread] == self) pthread_setname_np([name UTF8String]);
}
// Return addresses from the chain of frame records, which arm64 code always keeps.
+ (NSArray *)callStackReturnAddresses {
  NSMutableArray *a = [NSMutableArray array];
  uintptr_t *fp = __builtin_frame_address(0), start = (uintptr_t)fp;
  for (int i = 0; i < 64 && fp && !((uintptr_t)fp & 7) && (uintptr_t)fp >= start && (uintptr_t)fp < start + (512 << 10);
       i++) {
    if (!fp[1]) break;
    [a addObject:@(fp[1])];
    if (fp[0] <= (uintptr_t)fp) break;
    fp = (uintptr_t *)fp[0];
  }
  return a;
}
+ (NSArray *)callStackSymbols {  // from the caller on: apps read the caller's own caller at index 1
  NSArray *all = [self callStackReturnAddresses];
  return APXCallSymbols([all subarrayWithRange:NSMakeRange(1, all.count - 1)]);
}
- (NSString *)description {
  return [NSString
      stringWithFormat:@"<%@: %p>{number = %d, name = %@}", [self class], self, _main ? 1 : 2, _main ? @"main" : _name];
}
@end

// What somebody waits for in performSelector:onThread:. Only the block in the run loop has it, so that it goes when the
// method has returned or raised, or when the thread ends before that. The caller is woken last: it may be in the -dealloc
// of what this retains.
@interface _APXWaitedPerform : NSObject {
  @package
  id _target, _argument;
  dispatch_semaphore_t _gone;
}
@end
@implementation _APXWaitedPerform
- (void)dealloc {
  [_target release];
  [_argument release];
  dispatch_semaphore_signal(_gone);
  [(id)_gone release];
  [super dealloc];
}
@end

@implementation NSObject (NSThreadPerformAdditions)
- (void)performSelectorOnMainThread:(SEL)sel withObject:(id)arg waitUntilDone:(BOOL)wait {
  [self performSelector:sel onThread:[NSThread mainThread] withObject:arg waitUntilDone:wait];
}
- (void)performSelectorOnMainThread:(SEL)sel withObject:(id)arg waitUntilDone:(BOOL)wait modes:(NSArray *)modes {
  [self performSelector:sel onThread:[NSThread mainThread] withObject:arg waitUntilDone:wait modes:modes];
}
- (void)performSelector:(SEL)sel onThread:(NSThread *)thread withObject:(id)arg waitUntilDone:(BOOL)wait {
  [self performSelector:sel onThread:thread withObject:arg waitUntilDone:wait modes:@[ NSRunLoopCommonModes ]];
}
- (void)performSelector:(SEL)sel
               onThread:(NSThread *)thread
             withObject:(id)arg
          waitUntilDone:(BOOL)wait
                  modes:(NSArray *)modes {
  if (wait && thread == [NSThread currentThread]) { ((void (*)(id, SEL, id))objc_msgSend)(self, sel, arg); return; }
  if (![modes count]) return;
  NSRunLoop *loop;
  @synchronized(thread) { loop = [APXRunLoopOfThread(thread) retain]; }
  if (!wait) {
    APXRunLoopPerform(loop, modes, YES, ^{ ((void (*)(id, SEL, id))objc_msgSend)(self, sel, arg); });
    [loop release];
    return;
  }
  __block BOOL begun = NO;
  NSString *name = APXMethodName(self, _cmd);  // now: self may be gone after the wait
  dispatch_semaphore_t gone = dispatch_semaphore_create(0);
  _APXWaitedPerform *p = [[_APXWaitedPerform alloc] init];
  p->_target = [self retain];
  p->_argument = [arg retain];
  p->_gone = (dispatch_semaphore_t)[(id)gone retain];
  APXRunLoopPerform(loop, modes, YES, ^{
    begun = YES;
    ((void (*)(id, SEL, id))objc_msgSend)(p->_target, sel, p->_argument);
  });
  [p release];
  [loop release];
  dispatch_semaphore_wait(gone, DISPATCH_TIME_FOREVER);
  [(id)gone release];
  if (!begun)
    APXRaise(NSDestinationInvalidException, @"*** %@: target thread exited while waiting for the perform", name);
}
- (void)performSelectorInBackground:(SEL)sel withObject:(id)arg {
  [NSThread detachNewThreadSelector:sel toTarget:self withObject:arg];
}
@end

// ---- Locks ----
static struct timespec deadline(NSDate *date) {  // what pthread_cond_timedwait_relative_np takes
  NSTimeInterval s = MIN(MAX([date timeIntervalSinceNow], 0), 1e8);
  return (struct timespec){.tv_sec = (time_t)s, .tv_nsec = (long)((s - floor(s)) * 1e9)};
}
extern int pthread_cond_timedwait_relative_np(pthread_cond_t *, pthread_mutex_t *, const struct timespec *);
static BOOL lock_before(pthread_mutex_t *m, NSDate *limit) {
  double end = apx_now() + [limit timeIntervalSinceNow];  // the date may stand still
  while (pthread_mutex_trylock(m)) {
    if (apx_now() >= end) return NO;
    usleep(1000);
  }
  return YES;
}
#define NAMED \
  - (NSString *)name { return _name; } \
  - (void)setName:(NSString *)name { [_name autorelease]; _name = [name copy]; }

@implementation NSLock {
  pthread_mutex_t _mutex;
  NSString *_name;
}
- (id)init { if ((self = [super init])) pthread_mutex_init(&_mutex, NULL); return self; }
- (void)dealloc { pthread_mutex_destroy(&_mutex); [_name release]; [super dealloc]; }
- (void)lock { pthread_mutex_lock(&_mutex); }
- (void)unlock { pthread_mutex_unlock(&_mutex); }
- (BOOL)tryLock { return pthread_mutex_trylock(&_mutex) == 0; }
- (BOOL)lockBeforeDate:(NSDate *)limit { return lock_before(&_mutex, limit); }
NAMED
@end
@implementation NSRecursiveLock {
  pthread_mutex_t _mutex;
  NSString *_name;
}
- (id)init {
  if ((self = [super init])) {
    pthread_mutexattr_t recursive;
    pthread_mutexattr_init(&recursive);
    pthread_mutexattr_settype(&recursive, 2);
    pthread_mutex_init(&_mutex, &recursive);
    pthread_mutexattr_destroy(&recursive);
  }
  return self;
}
- (void)dealloc { pthread_mutex_destroy(&_mutex); [_name release]; [super dealloc]; }
- (void)lock { pthread_mutex_lock(&_mutex); }
- (void)unlock { pthread_mutex_unlock(&_mutex); }
- (BOOL)tryLock { return pthread_mutex_trylock(&_mutex) == 0; }
- (BOOL)lockBeforeDate:(NSDate *)limit { return lock_before(&_mutex, limit); }
NAMED
@end
@implementation NSCondition {
  pthread_mutex_t _mutex;
  pthread_cond_t _cond;
  NSString *_name;
}
- (id)init {
  if ((self = [super init])) { pthread_mutex_init(&_mutex, NULL); pthread_cond_init(&_cond, NULL); }
  return self;
}
- (void)dealloc { pthread_mutex_destroy(&_mutex); pthread_cond_destroy(&_cond); [_name release]; [super dealloc]; }
- (void)lock { pthread_mutex_lock(&_mutex); }
- (void)unlock { pthread_mutex_unlock(&_mutex); }
- (void)wait { pthread_cond_wait(&_cond, &_mutex); }
- (BOOL)waitUntilDate:(NSDate *)limit {
  struct timespec t = deadline(limit);
  return pthread_cond_timedwait_relative_np(&_cond, &_mutex, &t) == 0;
}
- (void)signal { pthread_cond_signal(&_cond); }
- (void)broadcast { pthread_cond_broadcast(&_cond); }
NAMED
@end
@implementation NSConditionLock {
  NSCondition *_cond;
  NSInteger _value;
  BOOL _held;
  NSString *_name;
}
- (id)init { return [self initWithCondition:0]; }
- (id)initWithCondition:(NSInteger)c {
  if ((self = [super init])) { _cond = [[NSCondition alloc] init]; _value = c; }
  return self;
}
- (void)dealloc { [_cond release]; [_name release]; [super dealloc]; }
- (NSInteger)condition { return _value; }
- (BOOL)_apxTake:(BOOL)any condition:(NSInteger)c until:(NSDate *)limit {
  [_cond lock];
  BOOL ok;
  double end = apx_now() + [limit timeIntervalSinceNow];  // the date may stand still
  while (!(ok = !_held && (any || _value == c)) && apx_now() < end && [_cond waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:end - apx_now()]]) {}
  if (!ok) ok = !_held && (any || _value == c);
  if (ok) _held = YES;
  [_cond unlock];
  return ok;
}
- (void)lock { [self _apxTake:YES condition:0 until:[NSDate distantFuture]]; }
- (void)lockWhenCondition:(NSInteger)c { [self _apxTake:NO condition:c until:[NSDate distantFuture]]; }
- (BOOL)tryLock { return [self _apxTake:YES condition:0 until:[NSDate distantPast]]; }
- (BOOL)tryLockWhenCondition:(NSInteger)c { return [self _apxTake:NO condition:c until:[NSDate distantPast]]; }
- (BOOL)lockBeforeDate:(NSDate *)limit { return [self _apxTake:YES condition:0 until:limit]; }
- (BOOL)lockWhenCondition:(NSInteger)c beforeDate:(NSDate *)limit { return [self _apxTake:NO condition:c until:limit]; }
- (void)unlock { [self unlockWithCondition:_value]; }
- (void)unlockWithCondition:(NSInteger)c {
  [_cond lock];
  _held = NO;
  _value = c;
  [_cond broadcast];
  [_cond unlock];
}
NAMED
@end
