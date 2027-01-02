#ifndef APX_AVAILABILITY_H
#define APX_AVAILABILITY_H
#include <AvailabilityInternal.h>
#define API_AVAILABLE(...)
#define API_UNAVAILABLE(...)
#define API_DEPRECATED(...)
#define API_DEPRECATED_WITH_REPLACEMENT(...)
#define __IOS_AVAILABLE(...)
#define __OSX_AVAILABLE_STARTING(...)
#define __OSX_AVAILABLE_BUT_DEPRECATED(...)
#define __OSX_AVAILABLE_BUT_DEPRECATED_MSG(...)
#define __IOS_DEPRECATED(...)
#define __IOS_PROHIBITED
#define __OSX_AVAILABLE(...)
#define __OSX_DEPRECATED(...)
#define __TVOS_AVAILABLE(...)
#define __TVOS_DEPRECATED(...)
#define __WATCHOS_AVAILABLE(...)
#define __WATCHOS_DEPRECATED(...)
#define __IOS_UNAVAILABLE __attribute__((unavailable))
#define __OSX_UNAVAILABLE
#define __TVOS_UNAVAILABLE
#define __TVOS_PROHIBITED
#define __WATCHOS_UNAVAILABLE
#define __WATCHOS_PROHIBITED
#endif
