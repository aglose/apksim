// What the system says when the date changes: because a day ends, or because a test set the clock (runtime/clock.c).
#import "format/Format_Private.h"
#import "ApxLoop.h"
#include "apx.h"

NSNotificationName const APXClockDidChange = @"_ApxClockDidChange";
extern void ApxSignificantTimeChange(void);  // UIKit's UIApplication.m

static long gDay = LONG_MIN;  // the calendar day that the app was told of last, or that was when it started
static ApxTimer *gWatch;      // for the end of the day
static BOOL gEnds;             // it has come, and the app has not heard of it yet
static long day_at(CFAbsoluteTime t) { return APXFieldsAt(t, NSTimeZone.defaultTimeZone).days; }
static void watch(void);
// Main thread. Documented: one notification for all the days that went by meanwhile.
static void day_may_have_changed(BOOL significant) {
  long now = day_at(CFAbsoluteTimeGetCurrent());
  BOOL changed = now != gDay;
  gDay = now;
  gEnds = NO;
  if (changed) [NSNotificationCenter.defaultCenter postNotificationName:NSCalendarDayChangedNotification object:nil];
  if (changed || significant) ApxSignificantTimeChange();
  watch();
}
static void in_common_modes(void (^block)(void)) { APXRunLoopPerform([NSRunLoop mainRunLoop], @[ NSRunLoopCommonModes ], NO, block); }
static void day_ends(void *unused) {
  gWatch = NULL;
  gEnds = YES;
  in_common_modes(^{ if (gEnds) day_may_have_changed(YES); });  // unless the clock was set before it came to this, which told of the new day
}
// For the end of the day, or the change to or from daylight saving time when that is before.
static void watch(void) {
  NSTimeZone *zone = NSTimeZone.defaultTimeZone;
  CFAbsoluteTime now = CFAbsoluteTimeGetCurrent(), next = APXReferenceFromLocal((double)(day_at(now) + 1) * 86400, zone, NO);
  NSDate *shift = [zone nextDaylightSavingTimeTransitionAfterDate:[NSDate dateWithTimeIntervalSinceReferenceDate:now]];
  if (shift && shift.timeIntervalSinceReferenceDate > now) next = MIN(next, shift.timeIntervalSinceReferenceDate);
  if (!(next > now)) next = now + 3600;
  // A timer of the loop and no block of the main queue, which another block that runs the loop would hold back.
  if (gWatch) apx_timer_stop(gWatch);
  gWatch = apx_timer_start_at_date(((int64_t)ceil(next) + UNIX_TO_REFERENCE) * 1000000000, day_ends, NULL);
}
void APXTimeZoneChanged(void) {  // the command `timezone`: it may be another day there
  if (gDay == LONG_MIN) gDay = day_at(CFAbsoluteTimeGetCurrent());
  day_may_have_changed(YES);
}
static void clock_changed(double by) {
  if (gDay == LONG_MIN) gDay = day_at(CFAbsoluteTimeGetCurrent() - by);
  APXRunLoopsClockChanged(by);
  [NSNotificationCenter.defaultCenter postNotificationName:APXClockDidChange object:nil userInfo:@{@"by" : @(by)}];
  if (!by) return;  // it stands, or goes on: nobody set it
  [NSNotificationCenter.defaultCenter postNotificationName:NSSystemClockDidChangeNotification object:nil];
  // UNDOCUMENTED: what else than a new day, a carrier's time and daylight saving time is significant. Here every date that is set.
  day_may_have_changed(YES);
}
static void begin(void *unused) {
  if (gDay == LONG_MIN) gDay = day_at(CFAbsoluteTimeGetCurrent());
  if (!gWatch) watch();
}
__attribute__((constructor)) static void start(void) {
  apx_clock_observe(clock_changed);
  apx_timer_start(apx_now() + 1, 0, begin, NULL);  // not while the app starts
}
