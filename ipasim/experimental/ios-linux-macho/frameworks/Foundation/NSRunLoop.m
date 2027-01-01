// NSRunLoop, NSTimer, delayed performing and CFRunLoop. The main thread's loop is the host's (runtime/dispatch.c);
// other threads have a small one of their own. A mode is a bit; what is due in another mode than the running one waits
// for its own, except that GCD's main queue runs in every mode of the main loop. APX_NO_ARC
#import "Foundation_Private.h"
#import "ApxLoop.h"
#include <objc/message.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>

NSRunLoopMode const NSDefaultRunLoopMode = @"kCFRunLoopDefaultMode", NSRunLoopCommonModes = @"kCFRunLoopCommonModes";
const CFRunLoopMode kCFRunLoopDefaultMode = (CFStringRef)@"kCFRunLoopDefaultMode",
                    kCFRunLoopCommonModes = (CFStringRef)@"kCFRunLoopCommonModes";

@interface NSTimer () {
  @package
  id _target, _info;
  SEL _selector;
  NSInvocation *_invocation;
  void (^_block)(NSTimer *);
  CFRunLoopTimerCallBack _callout;
  CFRunLoopTimerContext _context;
  NSTimeInterval _interval;  // 0: once
  double _at;                // on apx_now()'s clock
  CFAbsoluteTime _date;      // the same as a date, which a clock that is set may reach sooner; INFINITY: none
  unsigned _changes;         // how many changes of the clock it knows of
  double _back;              // and how far it has been set back in all
  BOOL _jumped;              // its date came before its time
  ApxTimer *_host;
  NSRunLoop *_loop;          // that has it; not retained
  NSTimeInterval _tolerance;
  uint32_t _modes;
  atomic_int _uses;         // see use()
  _Atomic BOOL _invalid;
  BOOL _held;               // it was due while the main loop ran in another mode
}
- (void)apxFire;
- (nullable instancetype)initWithFireDate:(NSDate *)date interval:(NSTimeInterval)ti target:(nullable id)t
                                selector:(nullable SEL)s userInfo:(nullable id)ui repeats:(BOOL)rep;
@end
@interface __CFRunLoopSource : NSObject {
  @package
  CFRunLoopSourceContext _context;
  NSRunLoop *_loop;
  CFIndex _order;
  uint32_t _modes;
  BOOL _invalid, _signalled;
}
@end
@interface __CFRunLoopObserver : NSObject {
  @package
  CFRunLoopObserverCallBack _callout;
  CFRunLoopObserverContext _context;
  void (^_block)(CFRunLoopObserverRef, CFRunLoopActivity);
  CFOptionFlags _activities;
  CFIndex _order;
  uint32_t _modes;
  NSRunLoop *_loop;  // not retained
  atomic_int _uses;  // see use()
  _Atomic BOOL _invalid;
  BOOL _repeats;
}
@end
@interface _APXLoopBlock : NSObject {
  @package
  void (^_block)(void);
  NSRunLoop *_loop;  // not retained
  uint32_t _modes;
  unsigned long _order;  // the first has 1
  BOOL _source;  // a run that ends after a source ends after this one: performSelector:onThread:
}
@end
@implementation _APXLoopBlock
- (void)dealloc { [_block release]; [super dealloc]; }
@end

// ---- Modes ----
enum { DEFAULT = 1, COMMON = 2, TRACKING = 4 };
static uint32_t mode_bit(NSString *mode) {
  static NSMutableArray *names;
  if (!mode || mode == NSDefaultRunLoopMode) return DEFAULT;
  @synchronized([NSRunLoop class]) {
    if (!names)
      names = [[NSMutableArray alloc]
          initWithObjects:NSDefaultRunLoopMode, NSRunLoopCommonModes, @"UITrackingRunLoopMode", nil];
    NSUInteger i = [names indexOfObject:mode];
    if (i == NSNotFound) { i = [names count]; [names addObject:[[mode copy] autorelease]]; }
    if (i > 31) APXRaise(NSInternalInconsistencyException, @"*** more than 32 run loop modes");
    return 1u << i;
  }
}
static uint32_t mode_bits(NSArray *modes) {
  uint32_t bits = 0;
  for (NSString *m in modes) bits |= mode_bit(m);
  return bits;
}

@implementation NSRunLoop {
  @package
  BOOL _main;
  pthread_mutex_t _lock;
  pthread_cond_t _cond;
  NSMutableArray *_timers, *_blocks, *_sources, *_observers;
  unsigned _stops, _wakes, _ports, _changes;
  unsigned long _performed;  // how many blocks it was given
  uint32_t _common, _running;  // the common modes; the mode of the innermost run, 0 outside any
  BOOL _over;  // its thread has ended
  BOOL _waiting, _told, _served;  // told: of this turn's timers and sources; served: a source, in this turn
  NSString *_mode;
}
static BOOL in_mode(NSRunLoop *l, uint32_t modes, uint32_t mode) {
  return modes & mode || (modes & COMMON && l->_common & mode);
}
static BOOL active(NSRunLoop *l, uint32_t modes) { return in_mode(l, modes, l->_running ?: DEFAULT); }
static void drop_performs(NSRunLoop *l);
// ---- A clock that is set ----
// A timer counts on uptime, so that it fires on a phone whose date nobody touches, and also while the date is frozen. It has a date too, and is due
// when the clock is set to that or past it. UNDOCUMENTED: Apple says of neither what it does to a timer. When the clock is set back it goes on as it
// was, and its date goes back with the clock.
static pthread_mutex_t all_lock = PTHREAD_MUTEX_INITIALIZER;
static CFMutableArrayRef all;                // the loops, not retained
static _Atomic unsigned changes;
static _Atomic double back;                  // 0 or less
static BOOL retime(NSTimer *t) {  // YES: it is due sooner now. On the thread that fires it
  unsigned now = atomic_load(&changes);
  if (t->_changes == now) return NO;
  t->_changes = now;
  double total = atomic_load(&back);
  t->_date += total - t->_back;
  t->_back = total;
  double left = t->_date - CFAbsoluteTimeGetCurrent(), at = apx_now() + MAX(left, 0);
  if (left > 0 && (apx_clock_stands() || at >= t->_at)) return NO;
  if (left <= 0 && t->_at > at) t->_jumped = YES;
  t->_at = MIN(t->_at, at);
  return YES;
}
void APXTimerCountsOnly(NSTimer *t) { t->_date = INFINITY; }
void APXRunLoopsClockChanged(double by) {
  if (by < 0) atomic_store(&back, atomic_load(&back) + by);
  atomic_fetch_add(&changes, 1);
  NSRunLoop *main = [NSRunLoop mainRunLoop];
  pthread_mutex_lock(&main->_lock);
  NSArray *timers = [main->_timers copy];
  pthread_mutex_unlock(&main->_lock);
  // One that is due already and waits for its mode only learns its new date: otherwise the next change would take it for one that is long over.
  for (NSTimer *t in timers) if (t->_loop == main && retime(t) && !t->_held) [main _apxMoved:t];
  [timers release];
  pthread_mutex_lock(&all_lock);
  for (CFIndex i = 0; all && i < CFArrayGetCount(all); i++) {
    NSRunLoop *l = (NSRunLoop *)CFArrayGetValueAtIndex(all, i);
    if (l != main) [l _apxWake];  // it looks at its own timers
  }
  pthread_mutex_unlock(&all_lock);
}
- (id)init {
  if ((self = [super init])) {
    pthread_mutex_init(&_lock, NULL);
    pthread_cond_init(&_cond, NULL);
    _timers = [[NSMutableArray alloc] init];
    _blocks = [[NSMutableArray alloc] init];
    _sources = [[NSMutableArray alloc] init];
    _observers = [[NSMutableArray alloc] init];
    _common = DEFAULT;
    pthread_mutex_lock(&all_lock);
    if (!all) all = CFArrayCreateMutable(NULL, 0, NULL);
    CFArrayAppendValue(all, self);
    pthread_mutex_unlock(&all_lock);
  }
  return self;
}
- (void)dealloc {
  pthread_mutex_lock(&all_lock);
  CFIndex at = CFArrayGetFirstIndexOfValue(all, CFRangeMake(0, CFArrayGetCount(all)), self);
  if (at >= 0) CFArrayRemoveValueAtIndex(all, at);
  pthread_mutex_unlock(&all_lock);
  drop_performs(self);
  for (NSTimer *t in _timers) t->_loop = nil;
  for (__CFRunLoopSource *s in _sources) s->_loop = nil;
  for (__CFRunLoopObserver *o in _observers) o->_loop = nil;
  [_timers release];
  [_blocks release];
  [_sources release];
  [_observers release];
  pthread_mutex_destroy(&_lock);
  pthread_cond_destroy(&_cond);
  [super dealloc];
}
+ (NSRunLoop *)mainRunLoop {
  static NSRunLoop *loop;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ loop = [[self alloc] init]; loop->_main = YES; loop->_common |= TRACKING; });
  return loop;
}
NSRunLoop *APXRunLoopOfThread(NSThread *t) {
  if ([t isMainThread]) return [NSRunLoop mainRunLoop];
  @synchronized(t) {  // the end of the thread takes the dictionary away
    NSMutableDictionary *d = [t threadDictionary];
    NSRunLoop *loop = [d objectForKey:@"kNSRunLoop"];
    if (!loop) {
      loop = [[[NSRunLoop alloc] init] autorelease];
      loop->_over = !t || [t isFinished];
      [d setObject:loop forKey:@"kNSRunLoop"];
    }
    return loop;
  }
}
+ (NSRunLoop *)currentRunLoop {
  return apx_is_main_thread() ? [self mainRunLoop] : APXRunLoopOfThread([NSThread currentThread]);
}
- (CFRunLoopRef)getCFRunLoop { return (CFRunLoopRef)self; }
- (NSRunLoopMode)currentMode { return _mode ?: _main ? NSDefaultRunLoopMode : nil; }

- (void)_apxWake {
  if (_main) { apx_run_loop_wake(); return; }
  pthread_mutex_lock(&_lock);
  _wakes++;
  pthread_cond_signal(&_cond);
  pthread_mutex_unlock(&_lock);
}
static void fire_from_host(void *p) {
  NSTimer *t = p;
  NSRunLoop *l = t->_loop;
  if (!l) return;
  if (active(l, t->_modes)) [t apxFire];
  else t->_held = YES;
}
static void release_later(void *t) { [(id)t release]; }
- (void)addTimer:(NSTimer *)t forMode:(NSRunLoopMode)mode {
  if (!t || t->_invalid || (t->_loop && t->_loop != self)) return;
  t->_modes |= mode_bit(mode);
  if (t->_loop) return;
  retime(t);  // the clock may have been set since it was made
  t->_loop = self;
  pthread_mutex_lock(&_lock);
  [_timers addObject:t];
  _wakes++;
  pthread_cond_signal(&_cond);
  pthread_mutex_unlock(&_lock);
  if (_main) t->_host = apx_timer_start(t->_at, t->_interval, fire_from_host, t);
}
- (void)_apxDrop:(NSTimer *)t {
  if (t->_loop != self) return;
  t->_loop = nil;
  t->_modes = 0;
  if (_main) {
    apx_timer_stop(t->_host);
    t->_host = NULL;
  }
  [t retain];
  pthread_mutex_lock(&_lock);
  [_timers removeObjectIdenticalTo:t];
  pthread_mutex_unlock(&_lock);
  if (_main && !apx_is_main_thread()) apx_main_async(release_later, t);  // the main thread may be about to fire it
  else [t autorelease];
}
- (void)_apxMoved:(NSTimer *)t {  // its time changed
  t->_held = NO;
  if (!_main) { [self _apxWake]; return; }
  apx_timer_stop(t->_host);
  t->_host = apx_timer_start(t->_at, t->_interval, fire_from_host, t);
}
- (void)addPort:(NSPort *)port forMode:(NSRunLoopMode)mode { _ports++; }
- (void)removePort:(NSPort *)port forMode:(NSRunLoopMode)mode { if (_ports) _ports--; [self _apxWake]; }
- (NSDate *)limitDateForMode:(NSRunLoopMode)mode {
  if (is_empty(self, mode_bit(mode))) return nil;
  double next = INFINITY;
  pthread_mutex_lock(&_lock);
  for (NSTimer *t in _timers) if (in_mode(self, t->_modes, mode_bit(mode))) next = MIN(next, t->_at);
  pthread_mutex_unlock(&_lock);
  return next == INFINITY ? [NSDate distantFuture] : [NSDate dateWithTimeIntervalSinceNow:next - apx_now()];
}

// Invalidating a timer or an observer lets go of what it has for its callout: the target or the info of the context often
// has the timer, and nothing else ends that cycle. A callout that is under way keeps it until it returns or raises.
// uses: 1 while it is valid and 1 for each callout; who takes the last one lets go.
static BOOL use(atomic_int *uses) {  // NO: it has gone
  int n = atomic_load(uses);
  while (n && !atomic_compare_exchange_weak(uses, &n, n + 1)) {}
  return n != 0;
}
static BOOL unuse(atomic_int *uses) { return atomic_fetch_sub(uses, 1) == 1; }  // YES: let go

// ---- Observers ----
static void observer_let_go(__CFRunLoopObserver *o) {
  void *info = o->_context.info;
  o->_context.info = NULL;
  [o->_block release];
  if (o->_context.release && info) o->_context.release(info);
}
static void observer_used(__CFRunLoopObserver **o) { if (unuse(&(*o)->_uses)) observer_let_go(*o); }
static void tell(NSRunLoop *loop, CFRunLoopActivity what) {
  if (![loop->_observers count]) return;
  for (__CFRunLoopObserver *o in [[loop->_observers copy] autorelease]) {
    if (o->_invalid || !(o->_activities & what) || !active(loop, o->_modes) || !use(&o->_uses)) continue;
    __CFRunLoopObserver *used __attribute__((cleanup(observer_used), unused)) = o;
    if (!o->_repeats) CFRunLoopObserverInvalidate((CFRunLoopObserverRef)o);
    if (o->_block) o->_block((CFRunLoopObserverRef)o, what);
    else if (o->_callout) o->_callout((CFRunLoopObserverRef)o, what, o->_context.info);
  }
}
static void tell_turn(NSRunLoop *loop) {
  tell(loop, kCFRunLoopBeforeTimers);
  tell(loop, kCFRunLoopBeforeSources);
}
static void main_loop_waits(int waiting) {
  NSRunLoop *loop = [NSRunLoop mainRunLoop];
  if (waiting && !loop->_told) tell_turn(loop);
  loop->_told = NO;
  loop->_waiting = waiting != 0;
  tell(loop, waiting ? kCFRunLoopBeforeWaiting : kCFRunLoopAfterWaiting);
}

// ---- Blocks and sources ----
static void block_ran(_APXLoopBlock **it) {
  _APXLoopBlock *b = *it;
  if (!b) return;
  NSRunLoop *l = b->_loop;
  [b retain];
  pthread_mutex_lock(&l->_lock);
  [l->_blocks removeObjectIdenticalTo:b];
  pthread_mutex_unlock(&l->_lock);
  [b release];
}
// While it runs a block stays with the loop, of no mode, so that no other run finds it: a block that ends the thread does
// not return here, and APXRunLoopEnd lets go of it.
static BOOL run_block(NSRunLoop *l, unsigned long last) {  // the first of this mode, unless it came after `last`
  _APXLoopBlock *found __attribute__((cleanup(block_ran))) = nil;
  pthread_mutex_lock(&l->_lock);
  for (_APXLoopBlock *b in l->_blocks) if (b->_order <= last && active(l, b->_modes)) { found = b; b->_modes = 0; break; }
  pthread_mutex_unlock(&l->_lock);
  if (!found) return NO;
  if (found->_source) l->_served = YES;
  found->_block();
  return YES;
}
static void run_blocks(NSRunLoop *l) {  // those that are there now: one that a block adds waits for the next time
  pthread_mutex_lock(&l->_lock);
  unsigned long last = l->_performed;
  pthread_mutex_unlock(&l->_lock);
  while (run_block(l, last)) {}
}
static BOOL run_sources(NSRunLoop *l, BOOL one) {
  BOOL did = NO;
  pthread_mutex_lock(&l->_lock);
  NSArray *all = nil;
  for (__CFRunLoopSource *s in l->_sources) if (s->_signalled) { all = [l->_sources copy]; break; }
  pthread_mutex_unlock(&l->_lock);
  for (__CFRunLoopSource *s in all) {
    if (!s->_signalled || s->_invalid || s->_loop != l || !active(l, s->_modes)) continue;
    s->_signalled = NO;
    did = l->_served = YES;
    if (s->_context.perform) s->_context.perform(s->_context.info);
    if (one) break;
  }
  [all release];
  return did;
}
static void main_block(void *unused) { run_block([NSRunLoop mainRunLoop], ULONG_MAX); }
static void main_sources(void *unused) { run_sources([NSRunLoop mainRunLoop], NO); }
static void fire_held(void *p) {
  NSTimer *t = p;
  if (t->_held && !t->_invalid) { t->_held = NO; fire_from_host(t); }
  [t release];
}
// The main loop goes on in another mode: what waited for it gets its turn.
static void main_mode_changed(NSRunLoop *l) {
  BOOL sources = NO;
  pthread_mutex_lock(&l->_lock);
  for (NSTimer *t in l->_timers) if (t->_held && active(l, t->_modes)) apx_main_async(fire_held, [t retain]);
  for (_APXLoopBlock *b in l->_blocks) if (active(l, b->_modes)) apx_main_async(main_block, NULL);
  for (__CFRunLoopSource *s in l->_sources) sources |= s->_signalled && active(l, s->_modes);
  pthread_mutex_unlock(&l->_lock);
  if (sources) apx_main_async(main_sources, NULL);
}
void APXRunLoopTracking(BOOL on) {
  NSRunLoop *l = [NSRunLoop mainRunLoop];
  if (l->_running && l->_running != DEFAULT && l->_running != TRACKING) return;  // the app runs a mode of its own
  l->_running = on ? TRACKING : 0;
  l->_mode = on ? @"UITrackingRunLoopMode" : nil;
  main_mode_changed(l);
}
void APXRunLoopPerform(NSRunLoop *l, NSArray *modes, BOOL source, void (^block)(void)) {
  _APXLoopBlock *b = [[_APXLoopBlock alloc] init];
  b->_block = [block copy];
  b->_loop = l;
  b->_modes = mode_bits(modes);
  b->_source = source;
  pthread_mutex_lock(&l->_lock);
  b->_order = ++l->_performed;
  if (!l->_over) [l->_blocks addObject:b];
  l->_wakes++;
  pthread_cond_signal(&l->_cond);
  pthread_mutex_unlock(&l->_lock);
  [b release];
  if (l->_main) apx_main_async(main_block, NULL);
}
void APXRunLoopEnd(NSThread *t) {
  NSRunLoop *l;
  @synchronized(t) { l = [[t threadDictionary] objectForKey:@"kNSRunLoop"]; }  // one made from now on is over
  if (!l) return;
  pthread_mutex_lock(&l->_lock);
  NSArray *rest = l->_blocks;
  l->_blocks = [[NSMutableArray alloc] init];
  l->_over = YES;
  pthread_mutex_unlock(&l->_lock);
  [rest release];
}

// ---- Running ----
static BOOL is_empty(NSRunLoop *l, uint32_t mode) {  // observers do not count
  if (l->_main && in_mode(l, COMMON, mode)) return NO;  // GCD's main queue is there
  if (l->_ports) return NO;
  BOOL some = NO;
  pthread_mutex_lock(&l->_lock);
  for (NSTimer *t in l->_timers) if (in_mode(l, t->_modes, mode)) { some = YES; break; }
  for (__CFRunLoopSource *s in l->_sources) if (in_mode(l, s->_modes, mode)) { some = YES; break; }
  for (_APXLoopBlock *b in l->_blocks) if (in_mode(l, b->_modes, mode)) { some = YES; break; }
  pthread_mutex_unlock(&l->_lock);
  return !some;
}
static BOOL fire_due(NSRunLoop *l, double *next) {  // next: when the next timer is due
  NSTimer *due = nil;
  double now = apx_now();
  pthread_mutex_lock(&l->_lock);
  if (l->_changes != atomic_load(&changes)) {
    l->_changes = atomic_load(&changes);
    for (NSTimer *t in l->_timers) retime(t);
    now = apx_now();
  }
  for (NSTimer *t in l->_timers) {
    if (!active(l, t->_modes)) continue;
    if (t->_at <= now) { if (!due || t->_at < due->_at) due = t; }
    else *next = MIN(*next, t->_at);
  }
  [due retain];
  pthread_mutex_unlock(&l->_lock);
  [due apxFire];
  [due release];
  return due != nil;
}
static unsigned wakes_of(NSRunLoop *l) {
  if (l->_main) return apx_run_loop_wakes();
  pthread_mutex_lock(&l->_lock);
  unsigned n = l->_wakes;
  pthread_mutex_unlock(&l->_lock);
  return n;
}
// One turn; YES when a source was handled. It does not wait when the loop was woken since it had `wakes`.
static BOOL turn(NSRunLoop *l, double limit, BOOL one, unsigned wakes) {
  tell_turn(l);
  if (l->_main) {
    // A turn runs the blocks that wait, whatever else ends it: code may run the loop once for a block it just gave it, and
    // then wait for what the block does. Their items in the host's queue find nothing later.
    l->_served = NO;
    run_blocks(l);
    if (run_sources(l, one)) { run_blocks(l); l->_served = YES; }
    if (l->_served) { apx_run_loop_pass(); return YES; }  // timers get their turn too
    l->_told = YES;
    unsigned blocks = apx_loop_main_blocks();  // GCD's main queue is a source too
    // Woken or stopped, by one of the blocks perhaps, it gives timers and the main queue their turn, and does not wait.
    if (!apx_run_loop_pass() && apx_run_loop_since(wakes, limit, 1)) apx_run_loop_pass();
    l->_told = l->_waiting = NO;
    return l->_served || blocks != apx_loop_main_blocks();
  }
  l->_served = NO;
  run_blocks(l);
  run_sources(l, one);
  if (l->_served) { run_blocks(l); return YES; }
  double next = limit;
  if (fire_due(l, &next) || apx_now() >= limit) return NO;
  tell(l, kCFRunLoopBeforeWaiting);
  l->_waiting = YES;
  pthread_mutex_lock(&l->_lock);
  if (wakes == l->_wakes) {
    extern int pthread_cond_timedwait_relative_np(pthread_cond_t *, pthread_mutex_t *, const struct timespec *);
    double wait = MIN(MAX(next - apx_now(), 0), 1e8);
    struct timespec ts = {.tv_sec = (time_t)wait, .tv_nsec = (long)((wait - floor(wait)) * 1e9)};
    pthread_cond_timedwait_relative_np(&l->_cond, &l->_lock, &ts);
  }
  pthread_mutex_unlock(&l->_lock);
  l->_waiting = NO;
  tell(l, kCFRunLoopAfterWaiting);
  fire_due(l, &next);
  return NO;
}
static double clock_of(NSDate *date) { return apx_now() + MIN([date timeIntervalSinceNow], 1e9); }
typedef struct { NSRunLoop *loop; NSString *mode; uint32_t before, bit; unsigned stops; } Run;
static void run_over(Run *r) {  // also when an exception leaves it, of a timer or an observer
  NSRunLoop *l = r->loop;
  l->_stops = r->stops;  // a stop ends the innermost run only
  l->_running = r->before;
  l->_mode = r->mode;
  if (l->_main && (r->before ?: DEFAULT) != r->bit) main_mode_changed(l);
}
static CFRunLoopRunResult run(NSRunLoop *l, NSString *mode, double limit, BOOL one) {
  uint32_t bit = mode_bit(mode), before = l->_running;
  if (is_empty(l, bit)) return kCFRunLoopRunFinished;
  unsigned stops = l->_stops;
  Run this __attribute__((cleanup(run_over), unused)) = {l, l->_mode, before, bit, stops};
  l->_running = bit;
  l->_mode = mode;
  if (l->_main && (before ?: DEFAULT) != bit) main_mode_changed(l);
  tell(l, kCFRunLoopEntry);
  CFRunLoopRunResult r = 0;
  while (!r) {
    unsigned wakes = wakes_of(l);  // before the look at `_stops`, and turn's at the sources
    if (l->_stops != stops) { r = kCFRunLoopRunStopped; break; }
    void *pool = objc_autoreleasePoolPush();
    BOOL source = turn(l, limit, one, wakes);
    objc_autoreleasePoolPop(pool);
    if (source && one) r = kCFRunLoopRunHandledSource;
    else if (l->_stops != stops) r = kCFRunLoopRunStopped;
    else if (apx_now() >= limit) r = kCFRunLoopRunTimedOut;
    else if (is_empty(l, bit)) r = kCFRunLoopRunFinished;
  }
  tell(l, kCFRunLoopExit);
  return r;
}
- (void)run { while (run(self, NSDefaultRunLoopMode, INFINITY, NO) != kCFRunLoopRunFinished) {} }
- (void)runUntilDate:(NSDate *)limit {
  double end = clock_of(limit);
  while (run(self, NSDefaultRunLoopMode, end, NO) == kCFRunLoopRunStopped) {}
}
- (BOOL)runMode:(NSRunLoopMode)mode beforeDate:(NSDate *)limit {
  if (is_empty(self, mode_bit(mode))) return NO;
  run(self, mode, clock_of(limit), YES);
  return YES;
}
- (void)acceptInputForMode:(NSRunLoopMode)mode beforeDate:(NSDate *)limit { [self runMode:mode beforeDate:limit]; }
- (void)performBlock:(void (^)(void))block { APXRunLoopPerform(self, @[ NSRunLoopCommonModes ], NO, block); }
- (void)performInModes:(NSArray *)modes block:(void (^)(void))block { APXRunLoopPerform(self, modes, NO, block); }

- (void)performSelector:(SEL)sel target:(id)target argument:(id)arg order:(NSUInteger)order modes:(NSArray *)modes {
  [target performSelector:sel withObject:arg afterDelay:0 inModes:modes];
}
- (void)cancelPerformSelector:(SEL)sel target:(id)target argument:(id)arg {
  [NSObject cancelPreviousPerformRequestsWithTarget:target selector:sel object:arg];
}
- (void)cancelPerformSelectorsWithTarget:(id)target { [NSObject cancelPreviousPerformRequestsWithTarget:target]; }
@end

@implementation NSPort { BOOL _invalid; }
+ (NSPort *)port { return [[[self alloc] init] autorelease]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)invalidate { _invalid = YES; }
- (BOOL)isValid { return !_invalid; }
@end
@implementation NSMachPort
@end

// ---- NSTimer ----
@implementation NSTimer
- (id)initWithFireDate:(NSDate *)date
              interval:(NSTimeInterval)ti
                target:(id)t
              selector:(SEL)s
              userInfo:(id)ui
               repeats:(BOOL)rep {
  if (!date) APXRaise(NSInvalidArgumentException, @"*** %@: date cannot be nil", APXMethodName(self, _cmd));
  if ((self = [super init])) {
    _uses = 1;
    _at = apx_now() + [date timeIntervalSinceNow];
    _date = [date timeIntervalSinceReferenceDate];
    _changes = atomic_load(&changes);
    _back = atomic_load(&back);
    _interval = rep ? MAX(ti, 0.0001) : 0;
    _target = [t retain];
    _selector = s;
    _info = [ui retain];
  }
  return self;
}
- (id)initWithFireDate:(NSDate *)date interval:(NSTimeInterval)ti repeats:(BOOL)rep block:(void (^)(NSTimer *))block {
  if (!block) APXRaise(NSInvalidArgumentException, @"*** %@: block cannot be nil", APXMethodName(self, _cmd));
  if ((self = [self initWithFireDate:date interval:ti target:(id _Nonnull)nil selector:(SEL _Nonnull)NULL userInfo:nil
                             repeats:rep]))
    _block = [block copy];
  return self;
}
static NSTimer *make_timer(NSTimeInterval ti, id target, SEL sel, id info, void (^block)(NSTimer *), NSInvocation *inv,
                           BOOL rep) {
  NSDate *date = [NSDate dateWithTimeIntervalSinceNow:MAX(ti, 0.0001)];
  NSTimer *t = [[NSTimer alloc] initWithFireDate:date interval:ti target:target selector:sel userInfo:info repeats:rep];
  t->_block = [block copy];
  t->_invocation = [inv retain];
  if (inv) [inv retainArguments];
  return [t autorelease];
}
static NSTimer *schedule(NSTimer *t) { [[NSRunLoop currentRunLoop] addTimer:t forMode:NSDefaultRunLoopMode]; return t; }
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)ti invocation:(NSInvocation *)i repeats:(BOOL)r {
  return make_timer(ti, nil, NULL, nil, nil, i, r);
}
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)ti invocation:(NSInvocation *)i repeats:(BOOL)r {
  return schedule(make_timer(ti, nil, NULL, nil, nil, i, r));
}
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)ti target:(id)t selector:(SEL)s userInfo:(id)ui repeats:(BOOL)r {
  return make_timer(ti, t, s, ui, nil, nil, r);
}
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)ti
                                     target:(id)t
                                   selector:(SEL)s
                                   userInfo:(id)ui
                                    repeats:(BOOL)r {
  return schedule(make_timer(ti, t, s, ui, nil, nil, r));
}
+ (NSTimer *)timerWithTimeInterval:(NSTimeInterval)ti repeats:(BOOL)r block:(void (^)(NSTimer *))block {
  return make_timer(ti, nil, NULL, nil, block, nil, r);
}
+ (NSTimer *)scheduledTimerWithTimeInterval:(NSTimeInterval)ti repeats:(BOOL)r block:(void (^)(NSTimer *))block {
  return schedule(make_timer(ti, nil, NULL, nil, block, nil, r));
}
static void timer_let_go(NSTimer *t) {
  void *info = t->_context.info;
  t->_context.info = NULL;
  [t->_target release];
  [t->_info release];
  [t->_invocation release];
  [t->_block release];
  if (t->_context.release && info) t->_context.release(info);
}
static void timer_used(NSTimer **t) { if (unuse(&(*t)->_uses)) timer_let_go(*t); }
- (void)dealloc { if (_uses) timer_let_go(self); [super dealloc]; }
- (void)fire {
  if (_invalid || !use(&_uses)) return;
  [[self retain] autorelease];
  NSTimer *used __attribute__((cleanup(timer_used), unused)) = self;
  if (_block) _block(self);
  else if (_callout) _callout((CFRunLoopTimerRef)self, _context.info);
  else if (_invocation) [_invocation invoke];
  else if (_target) ((void (*)(id, SEL, id))objc_msgSend)(_target, _selector, self);
  if (!_interval) [self invalidate];
}
- (void)apxFire {
  if (_interval) {  // missed firings are dropped, and the rhythm stays
    double now = apx_now(), late = MAX(now - _at, 0), wall = CFAbsoluteTimeGetCurrent();
    if (_date <= wall) _date += _interval * (floor((wall - _date) / _interval) + 1);
    _at += _interval * (floor(late / _interval) + 1);
    if (_jumped) {
      _jumped = NO;
      _at = now + (_date - wall);
      if (_loop->_main) [_loop _apxMoved:self];
    } else if (!apx_clock_stands() && _date != INFINITY) _date = wall + (_at - now);
  }
  [self fire];
}
- (void)invalidate {
  if (atomic_exchange(&_invalid, YES)) return;
  [[self retain] autorelease];
  [_loop _apxDrop:self];
  timer_used(&self);
}
- (BOOL)isValid { return !_invalid; }
- (id)userInfo { return _invalid ? nil : _info; }
- (NSTimeInterval)timeInterval { return _interval; }
- (NSTimeInterval)tolerance { return _tolerance; }
- (void)setTolerance:(NSTimeInterval)t { _tolerance = t; }
- (NSDate *)fireDate {
  if (apx_clock_stands() && _date != INFINITY) return [NSDate dateWithTimeIntervalSinceReferenceDate:_date];
  return [NSDate dateWithTimeIntervalSinceNow:_at - apx_now()];
}
- (void)setFireDate:(NSDate *)date {
  _at = apx_now() + MIN([date timeIntervalSinceNow], 1e10);
  _date = [date timeIntervalSinceReferenceDate];
  _changes = atomic_load(&changes);
  _back = atomic_load(&back);
  _jumped = NO;
  if (!_invalid) [_loop _apxMoved:self];
}
@end

// ---- performSelector:withObject:afterDelay: ----
@interface _APXDelayedPerform : NSObject {
  @package
  id _target, _arg;
  SEL _selector;
  NSTimer *_timer;   // which keeps this until it fires or is invalidated
  NSRunLoop *_loop;  // not retained: when it goes, so do its requests
}
@end
static NSMutableArray *delayed;  // under its class's lock
@implementation _APXDelayedPerform
- (void)dealloc { [_target release]; [_arg release]; [_timer release]; [super dealloc]; }
- (void)go:(NSTimer *)t {
  @synchronized([_APXDelayedPerform class]) { [delayed removeObjectIdenticalTo:self]; }
  ((void (*)(id, SEL, id))objc_msgSend)(_target, _selector, _arg);
}
@end
@implementation NSObject (NSDelayedPerforming)
- (void)performSelector:(SEL)sel withObject:(id)arg afterDelay:(NSTimeInterval)delay {
  [self performSelector:sel withObject:arg afterDelay:delay inModes:@[ NSDefaultRunLoopMode ]];
}
- (void)performSelector:(SEL)sel withObject:(id)arg afterDelay:(NSTimeInterval)delay inModes:(NSArray *)modes {
  if (![modes count]) return;
  _APXDelayedPerform *p = [[_APXDelayedPerform alloc] init];
  p->_target = [self retain];
  p->_arg = [arg retain];
  p->_selector = sel;
  p->_loop = [NSRunLoop currentRunLoop];
  p->_timer = [[NSTimer alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:MAX(delay, 0)] interval:0 target:p
                                       selector:@selector(go:) userInfo:nil repeats:NO];
  @synchronized([_APXDelayedPerform class]) {
    if (!delayed) delayed = [[NSMutableArray alloc] init];
    [delayed addObject:p];
  }
  for (NSString *mode in modes) [p->_loop addTimer:p->_timer forMode:mode];
  [p release];
}
// Only the requests of this run loop: each one is cancelled on the thread that made it.
static void cancel(NSRunLoop *loop, id target, SEL sel, id arg) {  // target nil: all of them
  NSMutableArray *found = nil;
  @synchronized([_APXDelayedPerform class]) {
    for (NSUInteger i = [delayed count]; i--;) {
      _APXDelayedPerform *p = [delayed objectAtIndex:i];
      if (p->_loop != loop || (target && p->_target != target)) continue;
      if (sel && (p->_selector != sel || (p->_arg != arg && ![p->_arg isEqual:arg]))) continue;
      if (!found) found = [NSMutableArray array];
      [found addObject:p];
      [delayed removeObjectAtIndex:i];
    }
  }
  for (_APXDelayedPerform *p in found) [p->_timer invalidate];
}
static void drop_performs(NSRunLoop *l) { cancel(l, nil, NULL, nil); }
+ (void)cancelPreviousPerformRequestsWithTarget:(id)target selector:(SEL)sel object:(id)arg {
  if (target) cancel([NSRunLoop currentRunLoop], target, sel, arg);
}
+ (void)cancelPreviousPerformRequestsWithTarget:(id)target {
  if (target) cancel([NSRunLoop currentRunLoop], target, NULL, nil);
}
@end

// ---- CFRunLoop ----
@implementation __CFRunLoopSource
- (void)dealloc { if (_context.release && _context.info) _context.release(_context.info); [super dealloc]; }
@end
@implementation __CFRunLoopObserver
- (void)dealloc { if (_uses) observer_let_go(self); [super dealloc]; }
@end
CFRunLoopRef CFRunLoopGetCurrent(void) { return (CFRunLoopRef)[NSRunLoop currentRunLoop]; }
CFRunLoopRef CFRunLoopGetMain(void) { return (CFRunLoopRef)[NSRunLoop mainRunLoop]; }
CFRunLoopMode CFRunLoopCopyCurrentMode(CFRunLoopRef rl) { return (CFStringRef)[[(NSRunLoop *)rl currentMode] copy]; }
void CFRunLoopRun(void) {
  CFRunLoopRunResult r;
  do r = run([NSRunLoop currentRunLoop], NSDefaultRunLoopMode, INFINITY, NO);
  while (r != kCFRunLoopRunStopped && r != kCFRunLoopRunFinished);
}
CFRunLoopRunResult CFRunLoopRunInMode(CFRunLoopMode mode, CFTimeInterval seconds, Boolean once) {
  return run([NSRunLoop currentRunLoop], (NSString *)mode, seconds > 0 ? apx_now() + MIN(seconds, 1e9) : 0, once);
}
Boolean CFRunLoopIsWaiting(CFRunLoopRef rl) { return ((NSRunLoop *)rl)->_waiting; }
void CFRunLoopWakeUp(CFRunLoopRef rl) { [(NSRunLoop *)rl _apxWake]; }
void CFRunLoopStop(CFRunLoopRef rl) {
  ((NSRunLoop *)rl)->_stops++;
  [(NSRunLoop *)rl _apxWake];
}
static NSArray *modes_of(CFTypeRef mode) {  // a mode or an array of them
  return !mode ? nil : [(id)mode isKindOfClass:[NSArray class]] ? (NSArray *)mode : @[ (NSString *)mode ];
}
void CFRunLoopPerformBlock(CFRunLoopRef rl, CFTypeRef mode, void (^block)(void)) {
  APXRunLoopPerform((NSRunLoop *)rl, modes_of(mode), NO, block);
}
void CFRunLoopAddCommonMode(CFRunLoopRef rl, CFRunLoopMode mode) {
  ((NSRunLoop *)rl)->_common |= mode_bit((NSString *)mode);
}

static CFRunLoopObserverRef make_observer(CFOptionFlags what, Boolean repeats, CFIndex order,
                                          CFRunLoopObserverCallBack fn, CFRunLoopObserverContext *ctx, id block) {
  __CFRunLoopObserver *o = [[__CFRunLoopObserver alloc] init];
  o->_uses = 1;
  o->_activities = what;
  o->_repeats = repeats;
  o->_order = order;
  o->_callout = fn;
  o->_block = [block copy];
  if (ctx) { o->_context = *ctx; if (ctx->retain && ctx->info) o->_context.info = (void *)ctx->retain(ctx->info); }
  return (CFRunLoopObserverRef)o;
}
CFRunLoopObserverRef CFRunLoopObserverCreateWithHandler(CFAllocatorRef a, CFOptionFlags what, Boolean repeats,
                                                        CFIndex order,
                                                        void (^block)(CFRunLoopObserverRef, CFRunLoopActivity)) {
  return make_observer(what, repeats, order, NULL, NULL, block);
}
CFRunLoopObserverRef CFRunLoopObserverCreate(CFAllocatorRef a, CFOptionFlags what, Boolean repeats, CFIndex order,
                                             CFRunLoopObserverCallBack fn, CFRunLoopObserverContext *ctx) {
  return make_observer(what, repeats, order, fn, ctx, nil);
}
void CFRunLoopAddObserver(CFRunLoopRef rl, CFRunLoopObserverRef ref, CFRunLoopMode mode) {
  NSRunLoop *loop = (NSRunLoop *)rl;
  __CFRunLoopObserver *o = (__CFRunLoopObserver *)ref;
  if (o->_invalid || (o->_loop && o->_loop != loop)) return;
  o->_modes |= mode_bit((NSString *)mode);
  if (o->_loop) return;
  NSUInteger i = 0;
  for (__CFRunLoopObserver *p in loop->_observers) { if (p->_order > o->_order) break; i++; }
  [loop->_observers insertObject:o atIndex:i];
  o->_loop = loop;
  if (loop->_main) apx_loop_observe(main_loop_waits);
}
static uint32_t without(uint32_t modes, CFRunLoopMode mode) { return modes & ~mode_bit((NSString *)mode); }
void CFRunLoopRemoveObserver(CFRunLoopRef rl, CFRunLoopObserverRef ref, CFRunLoopMode mode) {
  __CFRunLoopObserver *o = (__CFRunLoopObserver *)ref;
  if (o->_loop != (NSRunLoop *)rl || (o->_modes = without(o->_modes, mode))) return;
  o->_loop = nil;
  [((NSRunLoop *)rl)->_observers removeObjectIdenticalTo:o];
}
Boolean CFRunLoopContainsObserver(CFRunLoopRef rl, CFRunLoopObserverRef o, CFRunLoopMode mode) {
  NSRunLoop *l = (NSRunLoop *)rl;
  return [l->_observers indexOfObjectIdenticalTo:(id)o] != NSNotFound &&
         in_mode(l, ((__CFRunLoopObserver *)o)->_modes, mode_bit((NSString *)mode));
}
CFOptionFlags CFRunLoopObserverGetActivities(CFRunLoopObserverRef o) { return ((__CFRunLoopObserver *)o)->_activities; }
CFIndex CFRunLoopObserverGetOrder(CFRunLoopObserverRef o) { return ((__CFRunLoopObserver *)o)->_order; }
Boolean CFRunLoopObserverDoesRepeat(CFRunLoopObserverRef o) { return ((__CFRunLoopObserver *)o)->_repeats; }
void CFRunLoopObserverInvalidate(CFRunLoopObserverRef ref) {
  __CFRunLoopObserver *o = (__CFRunLoopObserver *)ref;
  if (atomic_exchange(&o->_invalid, YES)) return;
  [o retain];
  NSRunLoop *loop = o->_loop;
  o->_loop = nil;
  if (loop) [loop->_observers removeObjectIdenticalTo:o];
  observer_used(&o);
  [o release];
}
Boolean CFRunLoopObserverIsValid(CFRunLoopObserverRef o) { return !((__CFRunLoopObserver *)o)->_invalid; }

CFRunLoopSourceRef CFRunLoopSourceCreate(CFAllocatorRef a, CFIndex order, CFRunLoopSourceContext *ctx) {
  __CFRunLoopSource *s = [[__CFRunLoopSource alloc] init];
  s->_order = order;
  if (ctx) { s->_context = *ctx; if (ctx->retain && ctx->info) s->_context.info = (void *)ctx->retain(ctx->info); }
  return (CFRunLoopSourceRef)s;
}
void CFRunLoopAddSource(CFRunLoopRef rl, CFRunLoopSourceRef source, CFRunLoopMode mode) {
  __CFRunLoopSource *s = (__CFRunLoopSource *)source;
  NSRunLoop *loop = (NSRunLoop *)rl;
  if (s->_invalid || (s->_loop && s->_loop != loop)) return;
  s->_modes |= mode_bit((NSString *)mode);
  if (s->_loop) return;
  s->_loop = loop;
  pthread_mutex_lock(&loop->_lock);
  NSUInteger i = 0;
  for (__CFRunLoopSource *p in loop->_sources) { if (p->_order > s->_order) break; i++; }
  [loop->_sources insertObject:s atIndex:i];
  pthread_mutex_unlock(&loop->_lock);
  if (s->_context.schedule) s->_context.schedule(s->_context.info, rl, mode);
  if (s->_signalled) CFRunLoopSourceSignal(source);
}
void CFRunLoopRemoveSource(CFRunLoopRef rl, CFRunLoopSourceRef source, CFRunLoopMode mode) {
  __CFRunLoopSource *s = [[(__CFRunLoopSource *)source retain] autorelease];
  NSRunLoop *loop = (NSRunLoop *)rl;
  if (s->_loop != loop || (s->_modes = s->_invalid ? 0 : without(s->_modes, mode))) return;
  s->_loop = nil;
  pthread_mutex_lock(&loop->_lock);
  [loop->_sources removeObjectIdenticalTo:s];
  pthread_mutex_unlock(&loop->_lock);
  if (s->_context.cancel) s->_context.cancel(s->_context.info, rl, mode);
}
Boolean CFRunLoopContainsSource(CFRunLoopRef rl, CFRunLoopSourceRef source, CFRunLoopMode mode) {
  __CFRunLoopSource *s = (__CFRunLoopSource *)source;
  return s->_loop == (NSRunLoop *)rl && in_mode(s->_loop, s->_modes, mode_bit((NSString *)mode));
}
void CFRunLoopSourceSignal(
    CFRunLoopSourceRef source) {  // the loop looks at it on its next turn; CFRunLoopWakeUp brings that
  __CFRunLoopSource *s = (__CFRunLoopSource *)source;
  if (s->_invalid) return;
  s->_signalled = YES;
  if (s->_loop && s->_loop->_main) apx_main_async(main_sources, NULL);
}
CFIndex CFRunLoopSourceGetOrder(CFRunLoopSourceRef s) { return ((__CFRunLoopSource *)s)->_order; }
void CFRunLoopSourceGetContext(CFRunLoopSourceRef s, CFRunLoopSourceContext *out) {
  *out = ((__CFRunLoopSource *)s)->_context;
}
void CFRunLoopSourceInvalidate(CFRunLoopSourceRef source) {
  __CFRunLoopSource *s = (__CFRunLoopSource *)source;
  if (s->_invalid) return;
  s->_invalid = YES;
  if (s->_loop) CFRunLoopRemoveSource((CFRunLoopRef)s->_loop, source, kCFRunLoopCommonModes);
}
Boolean CFRunLoopSourceIsValid(CFRunLoopSourceRef s) { return !((__CFRunLoopSource *)s)->_invalid; }

static NSTimer *cf_timer(CFAbsoluteTime at, CFTimeInterval interval) {
  return [[NSTimer alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceReferenceDate:at] interval:interval
                                    target:(id _Nonnull)nil
                                  selector:(SEL _Nonnull)NULL
                                  userInfo:nil
                                   repeats:interval > 0];
}
CFRunLoopTimerRef CFRunLoopTimerCreateWithHandler(CFAllocatorRef a, CFAbsoluteTime at, CFTimeInterval interval,
                                                  CFOptionFlags f, CFIndex order, void (^block)(CFRunLoopTimerRef)) {
  NSTimer *t = cf_timer(at, interval);
  t->_block = (id)[block copy];
  return (CFRunLoopTimerRef)t;
}
CFRunLoopTimerRef CFRunLoopTimerCreate(CFAllocatorRef a, CFAbsoluteTime at, CFTimeInterval interval, CFOptionFlags f,
                                       CFIndex order, CFRunLoopTimerCallBack fn, CFRunLoopTimerContext *ctx) {
  NSTimer *t = cf_timer(at, interval);
  t->_callout = fn;
  if (ctx) { t->_context = *ctx; if (ctx->retain && ctx->info) t->_context.info = (void *)ctx->retain(ctx->info); }
  return (CFRunLoopTimerRef)t;
}
void CFRunLoopAddTimer(CFRunLoopRef rl, CFRunLoopTimerRef t, CFRunLoopMode mode) {
  [(NSRunLoop *)rl addTimer:(NSTimer *)t forMode:(NSString *)mode];
}
void CFRunLoopRemoveTimer(CFRunLoopRef rl, CFRunLoopTimerRef ref, CFRunLoopMode mode) {
  NSTimer *t = (NSTimer *)ref;
  if (t->_loop == (NSRunLoop *)rl && !(t->_modes = without(t->_modes, mode))) [(NSRunLoop *)rl _apxDrop:t];
}
Boolean CFRunLoopContainsTimer(CFRunLoopRef rl, CFRunLoopTimerRef ref, CFRunLoopMode mode) {
  NSTimer *t = (NSTimer *)ref;
  return t->_loop && t->_loop == (NSRunLoop *)rl && in_mode(t->_loop, t->_modes, mode_bit((NSString *)mode));
}
CFTimeInterval CFRunLoopTimerGetInterval(CFRunLoopTimerRef t) { return ((NSTimer *)t)->_interval; }
Boolean CFRunLoopTimerDoesRepeat(CFRunLoopTimerRef t) { return ((NSTimer *)t)->_interval > 0; }
CFTimeInterval CFRunLoopTimerGetTolerance(CFRunLoopTimerRef t) { return ((NSTimer *)t)->_tolerance; }
void CFRunLoopTimerSetTolerance(CFRunLoopTimerRef t, CFTimeInterval v) { ((NSTimer *)t)->_tolerance = v; }
void CFRunLoopTimerGetContext(CFRunLoopTimerRef t, CFRunLoopTimerContext *out) { *out = ((NSTimer *)t)->_context; }
void CFRunLoopTimerInvalidate(CFRunLoopTimerRef t) { [(NSTimer *)t invalidate]; }
Boolean CFRunLoopTimerIsValid(CFRunLoopTimerRef t) { return [(NSTimer *)t isValid]; }
void CFRunLoopTimerSetNextFireDate(CFRunLoopTimerRef t, CFAbsoluteTime at) {
  [(NSTimer *)t setFireDate:[NSDate dateWithTimeIntervalSinceReferenceDate:at]];
}
CFAbsoluteTime CFRunLoopTimerGetNextFireDate(CFRunLoopTimerRef t) {
  return [[(NSTimer *)t fireDate] timeIntervalSinceReferenceDate];
}
