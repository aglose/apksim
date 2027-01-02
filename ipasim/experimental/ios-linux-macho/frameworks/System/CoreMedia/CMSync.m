// Clocks and timebases. There is one source of time, the host's: a phone's sound device has a clock of its own that drifts, and nothing drifts here.
#include <CoreMedia/CMSync.h>
#include <mach/mach_time.h>
#include "Buffer_Private.h"
#import "ApxLoop.h"

// GUESS: the text of these. The numbers of the errors are not documented either: they are those that lists of error codes give.
const CFStringRef kCMTimebaseNotification_EffectiveRateChanged = CFSTR("kCMTimebaseNotification_EffectiveRateChanged"),
                  kCMTimebaseNotification_TimeJumped = CFSTR("kCMTimebaseNotification_TimeJumped"),
                  kCMTimebaseNotificationKey_EventTime = CFSTR("kCMTimebaseNotificationKey_EventTime");
enum { NANO = 1000000000 };

@interface ApxSyncClock : NSObject {
 @package
  int _invalid;
}
@end
@implementation ApxSyncClock
- (CFTypeID)_cfTypeID { return CMClockGetTypeID(); }
@end
CFTypeID CMClockGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxSyncClock.class; }
CMClockRef CMClockGetHostTimeClock(void) {
  static ApxSyncClock *clock;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ clock = [ApxSyncClock new]; });
  return (__bridge CMClockRef)clock;
}
OSStatus CMAudioClockCreate(CFAllocatorRef a, CMClockRef *out) {
  if (!out) return kCMClockError_MissingRequiredParameter;
  *out = (CMClockRef)CFBridgingRetain([ApxSyncClock new]);
  return 0;
}
static ApxSyncClock *clockOf(CFTypeRef c) {
  id o = (__bridge id)c;
  return [o isKindOfClass:ApxSyncClock.class] ? o : nil;
}
static BOOL stopped(ApxSyncClock *c) { return !c || __atomic_load_n(&c->_invalid, __ATOMIC_SEQ_CST); }
CMTime CMClockGetTime(CMClockRef c) { return stopped(clockOf(c)) ? kCMTimeInvalid : CMTimeMake((int64_t)mach_absolute_time(), NANO); }
OSStatus CMClockGetAnchorTime(CMClockRef c, CMTime *time, CMTime *reference) {
  if (!c || !time || !reference) return kCMClockError_MissingRequiredParameter;
  *time = *reference = CMClockGetTime(c);
  return CMTIME_IS_VALID(*time) ? 0 : kCMClockError_InvalidParameter;
}
Boolean CMClockMightDrift(CMClockRef c, CMClockRef other) { return false; }
void CMClockInvalidate(CMClockRef c) {
  if (c && c != CMClockGetHostTimeClock()) __atomic_store_n(&clockOf(c)->_invalid, 1, __ATOMIC_SEQ_CST);
}
CMTime CMClockMakeHostTimeFromSystemUnits(uint64_t t) { return CMTimeMake((int64_t)t, NANO); }  // the runner's units are nanoseconds
uint64_t CMClockConvertHostTimeToSystemUnits(CMTime t) {
  t = CMTimeConvertScale(t, NANO, kCMTimeRoundingMethod_Default);
  return CMTIME_IS_NUMERIC(t) && t.value > 0 ? (uint64_t)t.value : 0;
}

// ---- Timebases ----
@interface ApxTimebaseTimer : NSObject {
 @package
  id _timer;
  id _loop;  // its run loop; nil: it is a dispatch source
  CMTime _at;
  BOOL _now;  // told to fire at once: that stays, whatever the timebase does
}
@end
@implementation ApxTimebaseTimer
@end
@interface ApxTimebase : NSObject {
 @package
  id _source;     // a clock or a timebase
  CMTime _time, _anchor;  // it was `_time` when its source was at `_anchor`
  double _rate;
  NSMutableArray<ApxTimebaseTimer *> *_timers;
  NSHashTable<ApxTimebase *> *_fed;  // those that run on this one
}
@end
// One lock for all, as they hang on each other. Nothing of the app runs under it.
static NSRecursiveLock *lock(void) {
  static NSRecursiveLock *l;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ l = [NSRecursiveLock new]; });
  return l;
}
static ApxTimebase *baseOf(CFTypeRef t) {
  id o = (__bridge id)t;
  return [o isKindOfClass:ApxTimebase.class] ? o : nil;
}
static CMTime move(CMTime from, double by) {
  if (!by) return from;
  CMTime t = CMTimeAdd(from, CMTimeMake(llround(by * NANO), NANO));
  t.flags &= ~kCMTimeFlags_HasBeenRounded;
  return t;
}
static CMTime now(id o) {  // locked, when it is a timebase
  if ([o isKindOfClass:ApxSyncClock.class]) return CMClockGetTime((__bridge CMClockRef)o);
  ApxTimebase *t = o;
  if (!t) return kCMTimeInvalid;
  if (!t->_rate) return t->_time;
  CMTime source = now(t->_source);
  return CMTIME_IS_NUMERIC(source) ? move(t->_time, CMTimeGetSeconds(CMTimeSubtract(source, t->_anchor)) * t->_rate) : kCMTimeInvalid;
}
static ApxSyncClock *root(id o) {
  while ([o isKindOfClass:ApxTimebase.class]) o = ((ApxTimebase *)o)->_source;
  return o;
}
static double speed(id o) {  // against its clock
  double k = 1;
  for (; [o isKindOfClass:ApxTimebase.class]; o = ((ApxTimebase *)o)->_source) k *= ((ApxTimebase *)o)->_rate;
  return k;
}
static void aim(ApxTimebase *t, ApxTimebaseTimer *one) {
  if (one->_now) return;
  double k = speed(t), wait = INFINITY;
  if (CMTIME_IS_NUMERIC(one->_at) && k) wait = CMTimeGetSeconds(CMTimeSubtract(one->_at, now(t))) / k;
  // UNDOCUMENTED: one whose time is over fires at once, as a timer of the system does; one that a jump back brings before it fires then.
  if (!(wait < kCMTimebaseVeryLongCFTimeInterval)) wait = INFINITY;
  if (one->_loop) {
    CFRunLoopTimerSetNextFireDate((__bridge CFRunLoopTimerRef)one->_timer, isinf(wait) ? kCMTimebaseFarFutureCFAbsoluteTime : CFAbsoluteTimeGetCurrent() + MAX(0, wait));
    APXTimerCountsOnly((NSTimer *)one->_timer);
    CFRunLoopWakeUp((__bridge CFRunLoopRef)one->_loop);
  } else {
    dispatch_source_set_timer(one->_timer, isinf(wait) ? DISPATCH_TIME_FOREVER : dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(MAX(0, wait), 9e9) * NANO)), DISPATCH_TIME_FOREVER, 0);
  }
}
static void changed(ApxTimebase *t, BOOL jumped, BOOL faster, NSMutableArray<dispatch_block_t> *tell) {
  for (ApxTimebaseTimer *one in [t->_timers copy]) {
    BOOL gone = one->_loop ? !CFRunLoopTimerIsValid((__bridge CFRunLoopTimerRef)one->_timer) : dispatch_source_testcancel(one->_timer) != 0;
    if (gone) [t->_timers removeObject:one];
    else aim(t, one);
  }
  NSDictionary *info = nil;
  if (jumped || faster) {  // GUESS: the time of the timebase, as a dictionary
    CMTime at = now(t);
    info = @{(__bridge id)kCMTimebaseNotificationKey_EventTime : CFBridgingRelease(CMTimeCopyAsDictionary(at, NULL))};
  }
  void (^post)(CFStringRef) = ^(CFStringRef name) {
    [tell addObject:^{ [NSNotificationCenter.defaultCenter postNotificationName:(__bridge NSString *)name object:t userInfo:info]; }];
  };
  if (jumped) post(kCMTimebaseNotification_TimeJumped);
  if (faster) post(kCMTimebaseNotification_EffectiveRateChanged);
  for (ApxTimebase *f in t->_fed.allObjects) changed(f, jumped && f->_rate, faster && f->_rate, tell);
}
@implementation ApxTimebase
- (CFTypeID)_cfTypeID { return CMTimebaseGetTypeID(); }
@end
CFTypeID CMTimebaseGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxTimebase.class; }

static OSStatus make(id source, CMTimebaseRef *out) {
  if (!out || !source) return kCMTimebaseError_MissingRequiredParameter;
  *out = NULL;
  ApxTimebase *t = [ApxTimebase new];
  t->_source = source;
  t->_time = kCMTimeZero;
  t->_timers = [NSMutableArray array];
  t->_fed = [NSHashTable weakObjectsHashTable];
  [lock() lock];
  t->_anchor = now(source);
  if ([source isKindOfClass:ApxTimebase.class]) [((ApxTimebase *)source)->_fed addObject:t];
  [lock() unlock];
  *out = (CMTimebaseRef)CFBridgingRetain(t);
  return 0;
}
OSStatus CMTimebaseCreateWithSourceClock(CFAllocatorRef a, CMClockRef c, CMTimebaseRef *out) { return make(clockOf(c), out); }
OSStatus CMTimebaseCreateWithSourceTimebase(CFAllocatorRef a, CMTimebaseRef t, CMTimebaseRef *out) { return make(baseOf(t), out); }
OSStatus CMTimebaseCreateWithMasterClock(CFAllocatorRef a, CMClockRef c, CMTimebaseRef *out) { return make(clockOf(c), out); }
OSStatus CMTimebaseCreateWithMasterTimebase(CFAllocatorRef a, CMTimebaseRef t, CMTimebaseRef *out) { return make(baseOf(t), out); }

CMClockOrTimebaseRef CMTimebaseGetMaster(CMTimebaseRef t) { return t ? (__bridge CFTypeRef)baseOf(t)->_source : NULL; }
CMClockRef CMTimebaseGetMasterClock(CMTimebaseRef t) { return (__bridge CMClockRef)clockOf(CMTimebaseGetMaster(t)); }
CMTimebaseRef CMTimebaseGetMasterTimebase(CMTimebaseRef t) { return (__bridge CMTimebaseRef)baseOf(CMTimebaseGetMaster(t)); }
CMClockRef CMTimebaseGetUltimateMasterClock(CMTimebaseRef t) { return (__bridge CMClockRef)root(baseOf(t)); }
static CFTypeRef kept(CFTypeRef o) { return o ? CFRetain(o) : NULL; }
CMClockOrTimebaseRef CMTimebaseCopySource(CMTimebaseRef t) { return kept(CMTimebaseGetMaster(t)); }
CMClockRef CMTimebaseCopySourceClock(CMTimebaseRef t) { return (CMClockRef)kept(CMTimebaseGetMasterClock(t)); }
CMTimebaseRef CMTimebaseCopySourceTimebase(CMTimebaseRef t) { return (CMTimebaseRef)kept(CMTimebaseGetMasterTimebase(t)); }
CMClockRef CMTimebaseCopyUltimateSourceClock(CMTimebaseRef t) { return (CMClockRef)kept(CMTimebaseGetUltimateMasterClock(t)); }

OSStatus CMTimebaseGetTimeAndRate(CMTimebaseRef base, CMTime *time, Float64 *rate) {
  ApxTimebase *t = baseOf(base);
  if (!t) return kCMTimebaseError_MissingRequiredParameter;
  [lock() lock];
  if (time) *time = now(t);
  if (rate) *rate = t->_rate;
  [lock() unlock];
  return 0;
}
CMTime CMTimebaseGetTime(CMTimebaseRef t) {
  CMTime time = kCMTimeInvalid;
  CMTimebaseGetTimeAndRate(t, &time, NULL);
  return time;
}
CMTime CMTimebaseGetTimeWithTimeScale(CMTimebaseRef t, CMTimeScale scale, CMTimeRoundingMethod method) { return CMTimeConvertScale(CMTimebaseGetTime(t), scale, method); }
Float64 CMTimebaseGetRate(CMTimebaseRef t) {
  Float64 rate = 0;
  CMTimebaseGetTimeAndRate(t, NULL, &rate);
  return rate;
}
Float64 CMTimebaseGetEffectiveRate(CMTimebaseRef base) {
  ApxTimebase *t = baseOf(base);
  if (!t) return 0;
  [lock() lock];
  double k = speed(t);
  [lock() unlock];
  return k;
}
// at NULL: it is no jump, and the time goes on from where it is. source NULL: now.
static OSStatus set(CMTimebaseRef base, const double *rate, const CMTime *at, const CMTime *source) {
  ApxTimebase *t = baseOf(base);
  if (!t) return kCMTimebaseError_MissingRequiredParameter;
  if ((at && !CMTIME_IS_NUMERIC(*at)) || (source && !CMTIME_IS_NUMERIC(*source)) || (rate && !isfinite(*rate))) return kCMTimebaseError_InvalidParameter;
  NSMutableArray<dispatch_block_t> *tell = [NSMutableArray array];
  [lock() lock];
  double before = speed(t);
  CMTime here = now(t), anchor = source ? *source : now(t->_source);
  t->_time = at ? *at : here;
  t->_anchor = anchor;
  if (rate) t->_rate = *rate;
  // Without a rate the time of a source does not count: it stands at the time that was given.
  changed(t, at != NULL, speed(t) != before, tell);
  [lock() unlock];
  for (dispatch_block_t one in tell) one();  // UNDOCUMENTED: on which thread
  return 0;
}
OSStatus CMTimebaseSetTime(CMTimebaseRef t, CMTime time) { return set(t, NULL, &time, NULL); }
OSStatus CMTimebaseSetAnchorTime(CMTimebaseRef t, CMTime time, CMTime source) { return set(t, NULL, &time, &source); }
OSStatus CMTimebaseSetRate(CMTimebaseRef t, Float64 rate) { return set(t, &rate, NULL, NULL); }
OSStatus CMTimebaseSetRateAndAnchorTime(CMTimebaseRef t, Float64 rate, CMTime time, CMTime source) { return set(t, &rate, &time, &source); }
OSStatus CMTimebaseNotificationBarrier(CMTimebaseRef t) { return t ? 0 : kCMTimebaseError_MissingRequiredParameter; }

// ---- Timers ----
static ApxTimebaseTimer *find(ApxTimebase *t, id timer) {
  for (ApxTimebaseTimer *one in t->_timers) if (one->_timer == timer) return one;
  return nil;
}
static OSStatus add(CMTimebaseRef base, id timer, id loop) {
  ApxTimebase *t = baseOf(base);
  if (!t || !timer) return kCMTimebaseError_MissingRequiredParameter;
  [lock() lock];
  BOOL there = find(t, timer) != nil;
  if (!there) {
    ApxTimebaseTimer *one = [ApxTimebaseTimer new];
    one->_timer = timer;
    one->_loop = loop;
    one->_at = kCMTimeInvalid;
    [t->_timers addObject:one];
    aim(t, one);
  }
  [lock() unlock];
  return there ? kCMTimebaseError_InvalidParameter : 0;
}
static OSStatus next(CMTimebaseRef base, id timer, CMTime at, BOOL immediately, BOOL gone) {
  ApxTimebase *t = baseOf(base);
  if (!t || !timer) return kCMTimebaseError_MissingRequiredParameter;
  [lock() lock];
  ApxTimebaseTimer *one = find(t, timer);
  if (gone) {
    if (one) [t->_timers removeObject:one];
  } else if (one) {
    one->_at = at;
    one->_now = NO;
    if (immediately && one->_loop) {
      CFRunLoopTimerSetNextFireDate((__bridge CFRunLoopTimerRef)timer, CFAbsoluteTimeGetCurrent());
      APXTimerCountsOnly((NSTimer *)timer);
      CFRunLoopWakeUp((__bridge CFRunLoopRef)one->_loop);
    } else if (immediately) {
      dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, DISPATCH_TIME_FOREVER, 0);
    } else {
      aim(t, one);
    }
    one->_now = immediately;
  }
  [lock() unlock];
  return one ? 0 : kCMTimebaseError_InvalidParameter;
}
OSStatus CMTimebaseAddTimer(CMTimebaseRef t, CFRunLoopTimerRef timer, CFRunLoopRef loop) {
  if (!timer || !loop) return kCMTimebaseError_MissingRequiredParameter;
  if (CFRunLoopTimerGetInterval(timer) < kCMTimebaseVeryLongCFTimeInterval) return kCMTimebaseError_TimerIntervalTooShort;
  return add(t, ns(timer), ns(loop));
}
OSStatus CMTimebaseRemoveTimer(CMTimebaseRef t, CFRunLoopTimerRef timer) { return next(t, ns(timer), kCMTimeInvalid, NO, YES); }
OSStatus CMTimebaseSetTimerNextFireTime(CMTimebaseRef t, CFRunLoopTimerRef timer, CMTime at, uint32_t flags) { return next(t, ns(timer), at, NO, NO); }
OSStatus CMTimebaseSetTimerToFireImmediately(CMTimebaseRef t, CFRunLoopTimerRef timer) { return next(t, ns(timer), kCMTimeInvalid, YES, NO); }
OSStatus CMTimebaseAddTimerDispatchSource(CMTimebaseRef t, dispatch_source_t timer) { return add(t, timer, nil); }
OSStatus CMTimebaseRemoveTimerDispatchSource(CMTimebaseRef t, dispatch_source_t timer) { return next(t, timer, kCMTimeInvalid, NO, YES); }
OSStatus CMTimebaseSetTimerDispatchSourceNextFireTime(CMTimebaseRef t, dispatch_source_t timer, CMTime at, uint32_t flags) { return next(t, timer, at, NO, NO); }
OSStatus CMTimebaseSetTimerDispatchSourceToFireImmediately(CMTimebaseRef t, dispatch_source_t timer) { return next(t, timer, kCMTimeInvalid, YES, NO); }

// ---- Between two of them ----
CMTime CMSyncGetTime(CMClockOrTimebaseRef o) {
  if (!o) return kCMTimeInvalid;
  [lock() lock];
  CMTime t = now((__bridge id)o);
  [lock() unlock];
  return t;
}
Float64 CMSyncGetRelativeRate(CMClockOrTimebaseRef of, CMClockOrTimebaseRef to) {
  [lock() lock];
  double a = speed((__bridge id)of), b = speed((__bridge id)to);
  [lock() unlock];
  return b ? a / b : NAN;
}
CMTime CMSyncConvertTime(CMTime time, CMClockOrTimebaseRef from, CMClockOrTimebaseRef to) {
  if (!from || !to || !CMTIME_IS_NUMERIC(time)) return time;
  if (from == to) return time;
  [lock() lock];
  double a = speed((__bridge id)from), b = speed((__bridge id)to);
  CMTime there = now((__bridge id)from), here = now((__bridge id)to);
  [lock() unlock];
  // UNDOCUMENTED: what comes from a timebase that stands: any time of the other one may be the right one.
  if (!CMTIME_IS_NUMERIC(there) || !CMTIME_IS_NUMERIC(here) || (!a && CMTimeCompare(time, there))) return kCMTimeInvalid;
  if (!a) return here;
  return a == b ? CMTimeAdd(here, CMTimeSubtract(time, there)) : move(here, CMTimeGetSeconds(CMTimeSubtract(time, there)) / a * b);
}
Boolean CMSyncMightDrift(CMClockOrTimebaseRef a, CMClockOrTimebaseRef b) { return false; }
