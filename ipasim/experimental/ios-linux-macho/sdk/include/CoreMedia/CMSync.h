// Clocks, which nobody can set, and timebases, which run on one of them or on another timebase at a rate of the app's.
#ifndef APX_CMSYNC_H
#define APX_CMSYNC_H
#include <CoreFoundation/CoreFoundation.h>
#include <CoreMedia/CMTime.h>
#include <dispatch/dispatch.h>
typedef struct CF_BRIDGED_TYPE(id) OpaqueCMClock *CMClockRef;
typedef struct CF_BRIDGED_TYPE(id) OpaqueCMTimebase *CMTimebaseRef;
typedef CFTypeRef CMClockOrTimebaseRef;
enum {
  kCMClockError_MissingRequiredParameter = -12745, kCMClockError_InvalidParameter = -12746, kCMClockError_AllocationFailed = -12747,
  kCMClockError_UnsupportedOperation = -12756,
};
enum {
  kCMTimebaseError_MissingRequiredParameter = -12748, kCMTimebaseError_InvalidParameter = -12749, kCMTimebaseError_AllocationFailed = -12750,
  kCMTimebaseError_TimerIntervalTooShort = -12751, kCMTimebaseError_ReadOnly = -12757,
};
enum {
  kCMSyncError_MissingRequiredParameter = -12752, kCMSyncError_InvalidParameter = -12753, kCMSyncError_AllocationFailed = -12754,
  kCMSyncError_RateMustBeNonZero = -12755,
};
#define kCMTimebaseVeryLongCFTimeInterval ((CFTimeInterval)(256.0 * 365.0 * 24.0 * 60.0 * 60.0))
#define kCMTimebaseFarFutureCFAbsoluteTime ((CFAbsoluteTime)(256.0 * 365.0 * 24.0 * 60.0 * 60.0))
CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN
extern const CFStringRef kCMTimebaseNotification_EffectiveRateChanged, kCMTimebaseNotification_TimeJumped, kCMTimebaseNotificationKey_EventTime;

CFTypeID CMClockGetTypeID(void);
CMClockRef CMClockGetHostTimeClock(void) CF_RETURNS_NOT_RETAINED;
OSStatus CMAudioClockCreate(CFAllocatorRef _Nullable allocator, CMClockRef CF_RETURNS_RETAINED _Nullable *_Nonnull clockOut) CF_SWIFT_NAME(CMAudioClockCreate(allocator:clockOut:));
CMTime CMClockGetTime(CMClockRef clock);
OSStatus CMClockGetAnchorTime(CMClockRef clock, CMTime *clockTimeOut, CMTime *referenceClockTimeOut) CF_SWIFT_NAME(CMClockGetAnchorTime(_:clockTimeOut:referenceClockTimeOut:));
Boolean CMClockMightDrift(CMClockRef clock, CMClockRef otherClock) CF_SWIFT_NAME(CMClockMightDrift(_:otherClock:));
void CMClockInvalidate(CMClockRef clock);
CMTime CMClockMakeHostTimeFromSystemUnits(uint64_t hostTime);
uint64_t CMClockConvertHostTimeToSystemUnits(CMTime hostTime);

CFTypeID CMTimebaseGetTypeID(void);
OSStatus CMTimebaseCreateWithSourceClock(CFAllocatorRef _Nullable allocator, CMClockRef sourceClock, CMTimebaseRef CF_RETURNS_RETAINED _Nullable *_Nonnull timebaseOut)
    CF_SWIFT_NAME(CMTimebaseCreateWithSourceClock(allocator:sourceClock:timebaseOut:));
OSStatus CMTimebaseCreateWithSourceTimebase(CFAllocatorRef _Nullable allocator, CMTimebaseRef sourceTimebase, CMTimebaseRef CF_RETURNS_RETAINED _Nullable *_Nonnull timebaseOut)
    CF_SWIFT_NAME(CMTimebaseCreateWithSourceTimebase(allocator:sourceTimebase:timebaseOut:));
OSStatus CMTimebaseCreateWithMasterClock(CFAllocatorRef _Nullable allocator, CMClockRef masterClock, CMTimebaseRef CF_RETURNS_RETAINED _Nullable *_Nonnull timebaseOut)
    CF_SWIFT_NAME(CMTimebaseCreateWithMasterClock(allocator:masterClock:timebaseOut:));
OSStatus CMTimebaseCreateWithMasterTimebase(CFAllocatorRef _Nullable allocator, CMTimebaseRef masterTimebase, CMTimebaseRef CF_RETURNS_RETAINED _Nullable *_Nonnull timebaseOut)
    CF_SWIFT_NAME(CMTimebaseCreateWithMasterTimebase(allocator:masterTimebase:timebaseOut:));
CMClockRef _Nullable CMTimebaseCopySourceClock(CMTimebaseRef timebase) CF_RETURNS_RETAINED;
CMTimebaseRef _Nullable CMTimebaseCopySourceTimebase(CMTimebaseRef timebase) CF_RETURNS_RETAINED;
CMClockOrTimebaseRef CMTimebaseCopySource(CMTimebaseRef timebase) CF_RETURNS_RETAINED;
CMClockRef CMTimebaseCopyUltimateSourceClock(CMTimebaseRef timebase) CF_RETURNS_RETAINED;
CMClockRef _Nullable CMTimebaseGetMasterClock(CMTimebaseRef timebase) CF_RETURNS_NOT_RETAINED;
CMTimebaseRef _Nullable CMTimebaseGetMasterTimebase(CMTimebaseRef timebase) CF_RETURNS_NOT_RETAINED;
CMClockOrTimebaseRef _Nullable CMTimebaseGetMaster(CMTimebaseRef timebase) CF_RETURNS_NOT_RETAINED;
CMClockRef _Nullable CMTimebaseGetUltimateMasterClock(CMTimebaseRef timebase) CF_RETURNS_NOT_RETAINED;
CMTime CMTimebaseGetTime(CMTimebaseRef timebase);
CMTime CMTimebaseGetTimeWithTimeScale(CMTimebaseRef timebase, CMTimeScale timescale, CMTimeRoundingMethod method) CF_SWIFT_NAME(CMTimebaseGetTimeWithTimeScale(_:timescale:method:));
OSStatus CMTimebaseSetTime(CMTimebaseRef timebase, CMTime time) CF_SWIFT_NAME(CMTimebaseSetTime(_:time:));
OSStatus CMTimebaseSetAnchorTime(CMTimebaseRef timebase, CMTime timebaseTime, CMTime immediateSourceTime)
    CF_SWIFT_NAME(CMTimebaseSetAnchorTime(_:timebaseTime:immediateSourceTime:));
Float64 CMTimebaseGetRate(CMTimebaseRef timebase);
OSStatus CMTimebaseGetTimeAndRate(CMTimebaseRef timebase, CMTime *_Nullable timeOut, Float64 *_Nullable rateOut) CF_SWIFT_NAME(CMTimebaseGetTimeAndRate(_:timeOut:rateOut:));
OSStatus CMTimebaseSetRate(CMTimebaseRef timebase, Float64 rate) CF_SWIFT_NAME(CMTimebaseSetRate(_:rate:));
OSStatus CMTimebaseSetRateAndAnchorTime(CMTimebaseRef timebase, Float64 rate, CMTime timebaseTime, CMTime immediateSourceTime)
    CF_SWIFT_NAME(CMTimebaseSetRateAndAnchorTime(_:rate:anchorTime:immediateSourceTime:));
Float64 CMTimebaseGetEffectiveRate(CMTimebaseRef timebase);
OSStatus CMTimebaseAddTimer(CMTimebaseRef timebase, CFRunLoopTimerRef timer, CFRunLoopRef runloop) CF_SWIFT_NAME(CMTimebaseAddTimer(_:timer:runloop:));
OSStatus CMTimebaseRemoveTimer(CMTimebaseRef timebase, CFRunLoopTimerRef timer) CF_SWIFT_NAME(CMTimebaseRemoveTimer(_:timer:));
OSStatus CMTimebaseSetTimerNextFireTime(CMTimebaseRef timebase, CFRunLoopTimerRef timer, CMTime fireTime, uint32_t flags)
    CF_SWIFT_NAME(CMTimebaseSetTimerNextFireTime(_:timer:fireTime:flags:));
OSStatus CMTimebaseSetTimerToFireImmediately(CMTimebaseRef timebase, CFRunLoopTimerRef timer) CF_SWIFT_NAME(CMTimebaseSetTimerToFireImmediately(_:timer:));
OSStatus CMTimebaseAddTimerDispatchSource(CMTimebaseRef timebase, dispatch_source_t timerSource) CF_SWIFT_NAME(CMTimebaseAddTimerDispatchSource(_:timerSource:));
OSStatus CMTimebaseRemoveTimerDispatchSource(CMTimebaseRef timebase, dispatch_source_t timerSource) CF_SWIFT_NAME(CMTimebaseRemoveTimerDispatchSource(_:timerSource:));
OSStatus CMTimebaseSetTimerDispatchSourceNextFireTime(CMTimebaseRef timebase, dispatch_source_t timerSource, CMTime fireTime, uint32_t flags)
    CF_SWIFT_NAME(CMTimebaseSetTimerDispatchSourceNextFireTime(_:timerSource:fireTime:flags:));
OSStatus CMTimebaseSetTimerDispatchSourceToFireImmediately(CMTimebaseRef timebase, dispatch_source_t timerSource)
    CF_SWIFT_NAME(CMTimebaseSetTimerDispatchSourceToFireImmediately(_:timerSource:));
OSStatus CMTimebaseNotificationBarrier(CMTimebaseRef timebase);

Float64 CMSyncGetRelativeRate(CMClockOrTimebaseRef ofClockOrTimebase, CMClockOrTimebaseRef relativeToClockOrTimebase) CF_SWIFT_NAME(CMSyncGetRelativeRate(_:relativeTo:));
CMTime CMSyncConvertTime(CMTime time, CMClockOrTimebaseRef fromClockOrTimebase, CMClockOrTimebaseRef toClockOrTimebase) CF_SWIFT_NAME(CMSyncConvertTime(_:from:to:));
Boolean CMSyncMightDrift(CMClockOrTimebaseRef clockOrTimebase1, CMClockOrTimebaseRef clockOrTimebase2);
CMTime CMSyncGetTime(CMClockOrTimebaseRef clockOrTimebase);
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#endif
