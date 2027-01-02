#ifndef APX_CFLOCALE_H
#define APX_CFLOCALE_H
#include <CoreFoundation/CFString.h>
typedef const struct CF_BRIDGED_TYPE(NSLocale) __CFLocale *CFLocaleRef;
typedef const struct CF_BRIDGED_TYPE(NSTimeZone) __CFTimeZone *CFTimeZoneRef;
typedef struct CF_BRIDGED_MUTABLE_TYPE(NSCalendar) __CFCalendar *CFCalendarRef;
CF_EXTERN_C_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
CFLocaleRef CFLocaleCopyCurrent(void);
CFLocaleRef CFLocaleGetSystem(void);
CFLocaleRef CFLocaleCreate(CFAllocatorRef allocator, CFStringRef localeIdentifier);
CFStringRef CFLocaleGetIdentifier(CFLocaleRef locale);
CFArrayRef CFLocaleCopyPreferredLanguages(void);
CFTypeRef CFLocaleGetValue(CFLocaleRef locale, CFStringRef key);
CFTimeZoneRef CFTimeZoneCopySystem(void);
CFTimeZoneRef CFTimeZoneCopyDefault(void);
CFStringRef CFTimeZoneGetName(CFTimeZoneRef tz);
CF_IMPLICIT_BRIDGING_DISABLED
CF_EXTERN_C_END
#endif
