#ifndef APX_CFDATE_H
#define APX_CFDATE_H
#include <CoreFoundation/CFBase.h>
typedef double CFTimeInterval;
typedef CFTimeInterval CFAbsoluteTime;
typedef const struct CF_BRIDGED_TYPE(NSDate) __CFDate *CFDateRef;
CF_EXTERN_C_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
extern const CFTimeInterval kCFAbsoluteTimeIntervalSince1970, kCFAbsoluteTimeIntervalSince1904;
CFAbsoluteTime CFAbsoluteTimeGetCurrent(void);
CFTypeID CFDateGetTypeID(void);
CFDateRef CFDateCreate(CFAllocatorRef allocator, CFAbsoluteTime at);
CFAbsoluteTime CFDateGetAbsoluteTime(CFDateRef theDate);
CFTimeInterval CFDateGetTimeIntervalSinceDate(CFDateRef theDate, CFDateRef otherDate);
CFComparisonResult CFDateCompare(CFDateRef theDate, CFDateRef otherDate, void *context);
CF_IMPLICIT_BRIDGING_DISABLED
CF_EXTERN_C_END
#endif
