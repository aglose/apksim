#ifndef APX_AVAILABILITYMACROS_H
#define APX_AVAILABILITYMACROS_H
#include <AvailabilityVersions.h>
#define WEAK_IMPORT_ATTRIBUTE __attribute__((weak_import))
#define DEPRECATED_ATTRIBUTE __attribute__((deprecated))
#define DEPRECATED_MSG_ATTRIBUTE(s) __attribute__((deprecated(s)))
#define UNAVAILABLE_ATTRIBUTE __attribute__((unavailable))
#endif
