#ifndef APX_CMTIME_H
#define APX_CMTIME_H
#include <CoreFoundation/CoreFoundation.h>
CF_ASSUME_NONNULL_BEGIN
#pragma pack(push, 4)
typedef int64_t CMTimeValue;
typedef int32_t CMTimeScale;
typedef int64_t CMTimeEpoch;
typedef CF_OPTIONS(uint32_t, CMTimeFlags) {
  kCMTimeFlags_Valid = 1UL << 0,
  kCMTimeFlags_HasBeenRounded = 1UL << 1,
  kCMTimeFlags_PositiveInfinity = 1UL << 2,
  kCMTimeFlags_NegativeInfinity = 1UL << 3,
  kCMTimeFlags_Indefinite = 1UL << 4,
  kCMTimeFlags_ImpliedValueFlagsMask =
      kCMTimeFlags_PositiveInfinity | kCMTimeFlags_NegativeInfinity | kCMTimeFlags_Indefinite,
};
typedef struct {
  CMTimeValue value;
  CMTimeScale timescale;
  CMTimeFlags flags;
  CMTimeEpoch epoch;
} CMTime;
typedef struct { CMTime start, duration; } CMTimeRange;
typedef struct { CMTimeRange source, target; } CMTimeMapping;  // the two sides of an edit: what of the media, and when it is shown
#pragma pack(pop)
enum { kCMTimeMaxTimescale = 0x7fffffffL };
typedef CF_ENUM(uint32_t, CMTimeRoundingMethod) {
  kCMTimeRoundingMethod_RoundHalfAwayFromZero = 1,
  kCMTimeRoundingMethod_RoundTowardZero = 2,
  kCMTimeRoundingMethod_RoundAwayFromZero = 3,
  kCMTimeRoundingMethod_QuickTime = 4,
  kCMTimeRoundingMethod_RoundTowardPositiveInfinity = 5,
  kCMTimeRoundingMethod_RoundTowardNegativeInfinity = 6,
  kCMTimeRoundingMethod_Default = kCMTimeRoundingMethod_RoundHalfAwayFromZero,
};
#define CMTIME_IS_VALID(t) ((Boolean)(((t).flags & kCMTimeFlags_Valid) != 0))
#define CMTIME_IS_INVALID(t) (!CMTIME_IS_VALID(t))
#define CMTIME_IS_POSITIVE_INFINITY(t) \
  ((Boolean)(CMTIME_IS_VALID(t) && ((t).flags & kCMTimeFlags_PositiveInfinity) != 0))
#define CMTIME_IS_NEGATIVE_INFINITY(t) \
  ((Boolean)(CMTIME_IS_VALID(t) && ((t).flags & kCMTimeFlags_NegativeInfinity) != 0))
#define CMTIME_IS_INDEFINITE(t) ((Boolean)(CMTIME_IS_VALID(t) && ((t).flags & kCMTimeFlags_Indefinite) != 0))
#define CMTIME_IS_NUMERIC(t) \
  ((Boolean)(((t).flags & (kCMTimeFlags_Valid | kCMTimeFlags_ImpliedValueFlagsMask)) == kCMTimeFlags_Valid))
#define CMTIME_HAS_BEEN_ROUNDED(t) ((Boolean)(CMTIME_IS_NUMERIC(t) && ((t).flags & kCMTimeFlags_HasBeenRounded) != 0))
#define CMTIME_COMPARE_INLINE(a, comparator, b) ((Boolean)(CMTimeCompare(a, b) comparator 0))
#define CMTIMERANGE_IS_VALID(r) \
  ((Boolean)(CMTIME_IS_VALID((r).start) && CMTIME_IS_VALID((r).duration) && (r).duration.epoch == 0 && \
             (r).duration.value >= 0))
#define CMTIMERANGE_IS_EMPTY(r) \
  ((Boolean)(CMTIMERANGE_IS_VALID(r) && CMTIME_COMPARE_INLINE((r).duration, ==, kCMTimeZero)))
CF_EXTERN_C_BEGIN
extern const CMTime kCMTimeInvalid CF_SWIFT_NAME(CMTime.invalid);
extern const CMTime kCMTimeIndefinite CF_SWIFT_NAME(CMTime.indefinite);
extern const CMTime kCMTimePositiveInfinity CF_SWIFT_NAME(CMTime.positiveInfinity);
extern const CMTime kCMTimeNegativeInfinity CF_SWIFT_NAME(CMTime.negativeInfinity);
extern const CMTime kCMTimeZero CF_SWIFT_NAME(CMTime.zero);
extern const CMTimeRange kCMTimeRangeZero CF_SWIFT_NAME(CMTimeRange.zero);
extern const CMTimeRange kCMTimeRangeInvalid CF_SWIFT_NAME(CMTimeRange.invalid);
CMTime CMTimeMake(int64_t value, int32_t timescale) CF_SWIFT_NAME(CMTimeMake(value:timescale:));
CMTime CMTimeMakeWithEpoch(int64_t value, int32_t timescale, int64_t epoch)
    CF_SWIFT_NAME(CMTimeMakeWithEpoch(value:timescale:epoch:));
CMTime CMTimeMakeWithSeconds(Float64 seconds, int32_t preferredTimescale)
    CF_SWIFT_NAME(CMTimeMakeWithSeconds(_:preferredTimescale:));
Float64 CMTimeGetSeconds(CMTime time);
CMTime CMTimeConvertScale(CMTime time, int32_t newTimescale, CMTimeRoundingMethod method)
    CF_SWIFT_NAME(CMTimeConvertScale(_:timescale:method:));
CMTime CMTimeAdd(CMTime a, CMTime b);
CMTime CMTimeSubtract(CMTime a, CMTime b);
CMTime CMTimeMultiply(CMTime time, int32_t multiplier) CF_SWIFT_NAME(CMTimeMultiply(_:multiplier:));
CMTime CMTimeMultiplyByFloat64(CMTime time, Float64 multiplier) CF_SWIFT_NAME(CMTimeMultiplyByFloat64(_:multiplier:));
CMTime CMTimeMultiplyByRatio(CMTime time, int32_t multiplier, int32_t divisor)
    CF_SWIFT_NAME(CMTimeMultiplyByRatio(_:multiplier:divisor:));
int32_t CMTimeCompare(CMTime a, CMTime b);
CMTime CMTimeMinimum(CMTime a, CMTime b);
CMTime CMTimeMaximum(CMTime a, CMTime b);
CMTime CMTimeAbsoluteValue(CMTime time);
CFStringRef _Nullable CMTimeCopyDescription(CFAllocatorRef _Nullable allocator, CMTime time) CF_RETURNS_RETAINED
    CF_SWIFT_NAME(CMTimeCopyDescription(allocator:time:));
CFDictionaryRef _Nullable CMTimeCopyAsDictionary(CMTime time, CFAllocatorRef _Nullable allocator) CF_RETURNS_RETAINED CF_SWIFT_NAME(CMTimeCopyAsDictionary(_:allocator:));
CMTime CMTimeMakeFromDictionary(CFDictionaryRef _Nullable dictionaryRepresentation);
extern const CFStringRef kCMTimeValueKey, kCMTimeScaleKey, kCMTimeEpochKey, kCMTimeFlagsKey;
void CMTimeShow(CMTime time);
CMTimeRange CMTimeRangeMake(CMTime start, CMTime duration) CF_SWIFT_NAME(CMTimeRangeMake(start:duration:));
CMTimeRange CMTimeRangeFromTimeToTime(CMTime start, CMTime end) CF_SWIFT_NAME(CMTimeRangeFromTimeToTime(start:end:));
CMTime CMTimeRangeGetEnd(CMTimeRange range);
Boolean CMTimeRangeContainsTime(CMTimeRange range, CMTime time) CF_SWIFT_NAME(CMTimeRangeContainsTime(_:time:));
Boolean CMTimeRangeContainsTimeRange(CMTimeRange range, CMTimeRange otherRange) CF_SWIFT_NAME(CMTimeRangeContainsTimeRange(_:otherRange:));
CMTimeRange CMTimeRangeGetUnion(CMTimeRange range, CMTimeRange otherRange) CF_SWIFT_NAME(CMTimeRangeGetUnion(_:otherRange:));
CMTimeRange CMTimeRangeGetIntersection(CMTimeRange range, CMTimeRange otherRange)
    CF_SWIFT_NAME(CMTimeRangeGetIntersection(_:otherRange:));
Boolean CMTimeRangeEqual(CMTimeRange a, CMTimeRange b);
extern const CMTimeMapping kCMTimeMappingInvalid;
CMTimeMapping CMTimeMappingMake(CMTimeRange source, CMTimeRange target) CF_SWIFT_NAME(CMTimeMappingMake(source:target:));
CMTimeMapping CMTimeMappingMakeEmpty(CMTimeRange target) CF_SWIFT_NAME(CMTimeMappingMakeEmpty(target:));
CMTime CMTimeMapTimeFromRangeToRange(CMTime t, CMTimeRange fromRange, CMTimeRange toRange) CF_SWIFT_NAME(CMTimeMapTimeFromRangeToRange(_:fromRange:toRange:));
CMTime CMTimeMapDurationFromRangeToRange(CMTime dur, CMTimeRange fromRange, CMTimeRange toRange)
    CF_SWIFT_NAME(CMTimeMapDurationFromRangeToRange(_:fromRange:toRange:));
CMTime CMTimeClampToRange(CMTime time, CMTimeRange range) CF_SWIFT_NAME(CMTimeClampToRange(_:range:));
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#endif
