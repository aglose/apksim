#ifndef CGERROR_H
#define CGERROR_H
#include <CoreFoundation/CFBase.h>
#include <stdint.h>
typedef CF_ENUM(int32_t, CGError) { kCGErrorSuccess = 0, kCGErrorFailure = 1000, kCGErrorIllegalArgument = 1001 };
#endif
