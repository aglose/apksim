#import <AVFoundation/AVBase.h>
#include "apx.h"

const CMTime kCMTimeInvalid = {0}, kCMTimeIndefinite = {0, 0, kCMTimeFlags_Valid | kCMTimeFlags_Indefinite, 0},
             kCMTimePositiveInfinity = {0, 0, kCMTimeFlags_Valid | kCMTimeFlags_PositiveInfinity, 0},
             kCMTimeNegativeInfinity = {0, 0, kCMTimeFlags_Valid | kCMTimeFlags_NegativeInfinity, 0},
             kCMTimeZero = {0, 1, kCMTimeFlags_Valid, 0};
const CMTimeRange kCMTimeRangeZero = {{0, 1, kCMTimeFlags_Valid, 0}, {0, 1, kCMTimeFlags_Valid, 0}},
                  kCMTimeRangeInvalid = {{0}, {0}};
typedef __int128 Wide;

static Wide divide(Wide a, uint32_t b, CMTimeRoundingMethod method, BOOL *rounded) {
  int sign = a < 0 ? -1 : 1;
  unsigned __int128 left = a < 0 ? -a : a, whole = 0;
  uint64_t r = 0;
  for (int shift = 96; shift >= 0; shift -= 32) {  // by hand: the compiler's own would need its runtime library
    r = r << 32 | (uint32_t)(left >> shift);
    whole |= (unsigned __int128)(r / b) << shift;
    r %= b;
  }
  Wide q = sign * (Wide)whole;
  if (!r) return q;
  *rounded = YES;
  BOOL up = NO;
  switch (method) {
    case kCMTimeRoundingMethod_RoundTowardZero: break;
    case kCMTimeRoundingMethod_RoundAwayFromZero: up = YES; break;
    case kCMTimeRoundingMethod_RoundTowardPositiveInfinity: up = sign > 0; break;
    case kCMTimeRoundingMethod_RoundTowardNegativeInfinity: up = sign < 0; break;
    default: up = r * 2 >= b;
  }
  return up ? q + sign : q;
}
static CMTime make(Wide value, int32_t scale, BOOL rounded, int64_t epoch) {
  if (value > INT64_MAX) return kCMTimePositiveInfinity;
  if (value < -(Wide)INT64_MAX) return kCMTimeNegativeInfinity;
  return (CMTime){(int64_t)value, scale, kCMTimeFlags_Valid | (rounded ? kCMTimeFlags_HasBeenRounded : 0), epoch};
}
CMTime CMTimeMake(int64_t value, int32_t timescale) { return CMTimeMakeWithEpoch(value, timescale, 0); }
CMTime CMTimeMakeWithEpoch(int64_t value, int32_t timescale, int64_t epoch) {
  if (timescale <= 0) return kCMTimeInvalid;
  return (CMTime){value, timescale, kCMTimeFlags_Valid, epoch};
}
CMTime CMTimeMakeWithSeconds(Float64 seconds, int32_t scale) {
  if (isnan(seconds) || scale <= 0) return kCMTimeInvalid;
  if (isinf(seconds)) return seconds > 0 ? kCMTimePositiveInfinity : kCMTimeNegativeInfinity;
  double v = seconds * scale;
  while (fabs(v) >= 0x1p62 && scale > 1) scale /= 2, v = seconds * scale;
  if (fabs(v) >= 0x1p62) return seconds > 0 ? kCMTimePositiveInfinity : kCMTimeNegativeInfinity;
  int64_t value = llround(v);
  return make(value, scale, (double)value != v, 0);
}
Float64 CMTimeGetSeconds(CMTime t) {
  if (CMTIME_IS_NUMERIC(t)) return (double)t.value / t.timescale;
  return CMTIME_IS_POSITIVE_INFINITY(t) ? INFINITY : CMTIME_IS_NEGATIVE_INFINITY(t) ? -INFINITY : NAN;
}
CMTime CMTimeConvertScale(CMTime t, int32_t scale, CMTimeRoundingMethod method) {
  if (!CMTIME_IS_NUMERIC(t)) return t;
  if (scale <= 0) return kCMTimeInvalid;
  BOOL rounded = CMTIME_HAS_BEEN_ROUNDED(t);
  return make(divide((Wide)t.value * scale, t.timescale, method, &rounded), scale, rounded, t.epoch);
}
static int32_t common(int32_t a, int32_t b) {
  int64_t x = a, y = b;
  while (y) { int64_t r = x % y; x = y; y = r; }
  int64_t least = a / x * (int64_t)b;
  return least > kCMTimeMaxTimescale ? kCMTimeMaxTimescale : (int32_t)least;
}
static CMTime sum(CMTime a, CMTime b, int sign) {
  if (!CMTIME_IS_VALID(a) || !CMTIME_IS_VALID(b)) return kCMTimeInvalid;
  if (CMTIME_IS_INDEFINITE(a) || CMTIME_IS_INDEFINITE(b)) return kCMTimeIndefinite;
  double x = CMTIME_IS_NUMERIC(a) ? 0 : CMTimeGetSeconds(a), y = CMTIME_IS_NUMERIC(b) ? 0 : sign * CMTimeGetSeconds(b);
  if (x || y) return x + y > 0 ? kCMTimePositiveInfinity : x + y < 0 ? kCMTimeNegativeInfinity : kCMTimeInvalid;
  int32_t scale = common(a.timescale, b.timescale);
  a = CMTimeConvertScale(a, scale, kCMTimeRoundingMethod_Default);
  b = CMTimeConvertScale(b, scale, kCMTimeRoundingMethod_Default);
  if (!CMTIME_IS_NUMERIC(a) || !CMTIME_IS_NUMERIC(b)) return sum(a, b, sign);
  return make((Wide)a.value + sign * (Wide)b.value, scale, CMTIME_HAS_BEEN_ROUNDED(a) || CMTIME_HAS_BEEN_ROUNDED(b),
              a.epoch);
}
CMTime CMTimeAdd(CMTime a, CMTime b) { return sum(a, b, 1); }
CMTime CMTimeSubtract(CMTime a, CMTime b) { return sum(a, b, -1); }
CMTime CMTimeMultiplyByRatio(CMTime t, int32_t multiplier, int32_t divisor) {
  if (!CMTIME_IS_NUMERIC(t)) return CMTimeMultiplyByFloat64(t, (double)multiplier / divisor);
  if (!divisor) return kCMTimeInvalid;
  Wide value = (Wide)t.value * multiplier * (divisor < 0 ? -1 : 1);
  uint32_t by = divisor < 0 ? -(uint32_t)divisor : divisor;
  BOOL rounded = CMTIME_HAS_BEEN_ROUNDED(t), inexact = NO;
  Wide q = divide(value, by, kCMTimeRoundingMethod_Default, &inexact);
  if (inexact && (uint64_t)t.timescale * by <= kCMTimeMaxTimescale)
    return make(value, t.timescale * (int32_t)by, rounded, t.epoch);
  return make(q, t.timescale, rounded || inexact, t.epoch);
}
CMTime CMTimeMultiply(CMTime t, int32_t multiplier) { return CMTimeMultiplyByRatio(t, multiplier, 1); }
CMTime CMTimeMultiplyByFloat64(CMTime t, Float64 multiplier) {
  if (!CMTIME_IS_VALID(t) || CMTIME_IS_INDEFINITE(t)) return t;
  int32_t scale = CMTIME_IS_NUMERIC(t) ? t.timescale : 1;
  while (scale < 65536 && CMTIME_IS_NUMERIC(t)) scale *= 2;  // room for a fraction
  return CMTimeMakeWithSeconds(CMTimeGetSeconds(t) * multiplier, scale);
}
// Invalid < negative infinity < numbers < indefinite < positive infinity.
static int rank(CMTime t) {
  return !CMTIME_IS_VALID(t)              ? 0
         : CMTIME_IS_NEGATIVE_INFINITY(t) ? 1
         : CMTIME_IS_INDEFINITE(t)        ? 3
         : CMTIME_IS_POSITIVE_INFINITY(t) ? 4
                                          : 2;
}
int32_t CMTimeCompare(CMTime a, CMTime b) {
  int x = rank(a), y = rank(b);
  if (x != y) return x < y ? -1 : 1;
  if (x != 2) return 0;
  if (a.epoch != b.epoch) return a.epoch < b.epoch ? -1 : 1;
  Wide l = (Wide)a.value * b.timescale, r = (Wide)b.value * a.timescale;
  return l < r ? -1 : l > r;
}
CMTime CMTimeMinimum(CMTime a, CMTime b) { return CMTimeCompare(a, b) <= 0 ? a : b; }
CMTime CMTimeMaximum(CMTime a, CMTime b) { return CMTimeCompare(a, b) >= 0 ? a : b; }
CMTime CMTimeAbsoluteValue(CMTime t) {
  if (CMTIME_IS_NEGATIVE_INFINITY(t)) return kCMTimePositiveInfinity;
  if (t.value < 0) t.value = -t.value;
  return t;
}
static NSString *text(CMTime t) {
  if (!CMTIME_IS_VALID(t)) return @"{INVALID}";
  if (!CMTIME_IS_NUMERIC(t))
    return CMTIME_IS_INDEFINITE(t)                   ? @"{INDEFINITE}"
           : t.flags & kCMTimeFlags_PositiveInfinity ? @"{+INFINITY}"
                                                     : @"{-INFINITY}";
  return [NSString stringWithFormat:@"{%lld/%d = %.3f%@}", (long long)t.value, t.timescale, CMTimeGetSeconds(t),
          CMTIME_HAS_BEEN_ROUNDED(t) ? @", rounded" : @""];
}
CFStringRef CMTimeCopyDescription(CFAllocatorRef allocator, CMTime t) { return (CFStringRef)CFBridgingRetain(text(t)); }
void CMTimeShow(CMTime t) { fprintf(stderr, "%s\n", text(t).UTF8String); }
CMTimeRange CMTimeRangeMake(CMTime start, CMTime duration) { return (CMTimeRange){start, duration}; }
CMTimeRange CMTimeRangeFromTimeToTime(CMTime start, CMTime end) {
  return (CMTimeRange){start, CMTimeSubtract(end, start)};
}
CMTime CMTimeRangeGetEnd(CMTimeRange r) { return CMTimeAdd(r.start, r.duration); }
Boolean CMTimeRangeContainsTime(CMTimeRange r, CMTime t) {
  return CMTIMERANGE_IS_VALID(r) && CMTimeCompare(t, r.start) >= 0 && CMTimeCompare(t, CMTimeRangeGetEnd(r)) < 0;
}
Boolean CMTimeRangeContainsTimeRange(CMTimeRange r, CMTimeRange other) {
  return CMTIMERANGE_IS_VALID(r) && CMTIMERANGE_IS_VALID(other) && CMTimeCompare(other.start, r.start) >= 0 &&
         CMTimeCompare(CMTimeRangeGetEnd(other), CMTimeRangeGetEnd(r)) <= 0;
}
CMTimeRange CMTimeRangeGetUnion(CMTimeRange a, CMTimeRange b) {
  if (!CMTIMERANGE_IS_VALID(a)) return b;
  if (!CMTIMERANGE_IS_VALID(b)) return a;
  return CMTimeRangeFromTimeToTime(CMTimeMinimum(a.start, b.start), CMTimeMaximum(CMTimeRangeGetEnd(a), CMTimeRangeGetEnd(b)));
}
CMTimeRange CMTimeRangeGetIntersection(CMTimeRange a, CMTimeRange b) {
  if (!CMTIMERANGE_IS_VALID(a) || !CMTIMERANGE_IS_VALID(b)) return kCMTimeRangeInvalid;
  CMTime start = CMTimeMaximum(a.start, b.start), end = CMTimeMinimum(CMTimeRangeGetEnd(a), CMTimeRangeGetEnd(b));
  return CMTimeCompare(start, end) < 0 ? CMTimeRangeFromTimeToTime(start, end) : kCMTimeRangeZero;
}
Boolean CMTimeRangeEqual(CMTimeRange a, CMTimeRange b) {
  return !CMTimeCompare(a.start, b.start) && !CMTimeCompare(a.duration, b.duration);
}

// ---- Mappings of one range to another ----
const CMTimeMapping kCMTimeMappingInvalid = {{{0}, {0}}, {{0}, {0}}};
CMTimeMapping CMTimeMappingMake(CMTimeRange source, CMTimeRange target) {
  return source.duration.epoch || target.duration.epoch ? kCMTimeMappingInvalid : (CMTimeMapping){source, target};
}
CMTimeMapping CMTimeMappingMakeEmpty(CMTimeRange target) { return CMTimeMappingMake(kCMTimeRangeInvalid, target); }
CMTime CMTimeMapDurationFromRangeToRange(CMTime d, CMTimeRange from, CMTimeRange to) {
  if (d.epoch || !CMTIMERANGE_IS_VALID(from) || !CMTIMERANGE_IS_VALID(to) || CMTIMERANGE_IS_EMPTY(from) || CMTIMERANGE_IS_EMPTY(to)) return kCMTimeInvalid;
  if (!CMTimeCompare(from.duration, to.duration)) return d;
  if (!CMTimeCompare(d, from.duration)) return to.duration;
  return CMTimeMultiplyByFloat64(d, CMTimeGetSeconds(to.duration) / CMTimeGetSeconds(from.duration));
}
CMTime CMTimeMapTimeFromRangeToRange(CMTime t, CMTimeRange from, CMTimeRange to) {
  if (t.epoch != from.start.epoch) return kCMTimeInvalid;
  return CMTimeAdd(to.start, CMTimeMapDurationFromRangeToRange(CMTimeSubtract(t, from.start), from, to));
}
CMTime CMTimeClampToRange(CMTime t, CMTimeRange r) {
  if (!CMTIME_IS_VALID(t) || !CMTIMERANGE_IS_VALID(r) || CMTIMERANGE_IS_EMPTY(r)) return kCMTimeInvalid;
  return CMTimeMaximum(r.start, CMTimeMinimum(t, CMTimeRangeGetEnd(r)));
}

// GUESS: the text of these.
const CFStringRef kCMTimeValueKey = CFSTR("value"), kCMTimeScaleKey = CFSTR("timescale"), kCMTimeEpochKey = CFSTR("epoch"), kCMTimeFlagsKey = CFSTR("flags");
CFDictionaryRef CMTimeCopyAsDictionary(CMTime t, CFAllocatorRef a) {
  return CFBridgingRetain(@{(__bridge id)kCMTimeValueKey : @(t.value), (__bridge id)kCMTimeScaleKey : @(t.timescale), (__bridge id)kCMTimeEpochKey : @(t.epoch),
                            (__bridge id)kCMTimeFlagsKey : @(t.flags)});
}
CMTime CMTimeMakeFromDictionary(CFDictionaryRef from) {
  NSDictionary *d = (__bridge NSDictionary *)from;
  id value = d[(__bridge id)kCMTimeValueKey], scale = d[(__bridge id)kCMTimeScaleKey], epoch = d[(__bridge id)kCMTimeEpochKey], flags = d[(__bridge id)kCMTimeFlagsKey];
  for (id n in @[ value ?: @"", scale ?: @"", epoch ?: @"", flags ?: @"" ]) if (![n isKindOfClass:NSNumber.class]) return kCMTimeInvalid;
  return (CMTime){[value longLongValue], [scale intValue], [flags unsignedIntValue], [epoch longLongValue]};
}

@implementation NSValue (NSValueAVFoundationExtensions)
+ (NSValue *)valueWithCMTime:(CMTime)time { return [NSValue valueWithBytes:&time objCType:@encode(CMTime)]; }
- (CMTime)CMTimeValue {
  CMTime t = kCMTimeInvalid;
  if (!strcmp(self.objCType, @encode(CMTime))) [self getValue:&t];
  return t;
}
+ (NSValue *)valueWithCMTimeRange:(CMTimeRange)range {
  return [NSValue valueWithBytes:&range objCType:@encode(CMTimeRange)];
}
- (CMTimeRange)CMTimeRangeValue {
  CMTimeRange r = kCMTimeRangeInvalid;
  if (!strcmp(self.objCType, @encode(CMTimeRange))) [self getValue:&r];
  return r;
}
+ (NSValue *)valueWithCMTimeMapping:(CMTimeMapping)mapping { return [NSValue valueWithBytes:&mapping objCType:@encode(CMTimeMapping)]; }
- (CMTimeMapping)CMTimeMappingValue {
  CMTimeMapping m = kCMTimeMappingInvalid;
  if (!strcmp(self.objCType, @encode(CMTimeMapping))) [self getValue:&m];
  return m;
}
@end
