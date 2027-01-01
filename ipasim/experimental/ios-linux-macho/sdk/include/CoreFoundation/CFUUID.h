#ifndef APX_CFUUID_H
#define APX_CFUUID_H
#include <CoreFoundation/CFBase.h>
typedef const struct CF_BRIDGED_TYPE(id) __CFUUID *CFUUIDRef;
typedef struct {
  UInt8 byte0, byte1, byte2, byte3, byte4, byte5, byte6, byte7, byte8, byte9, byte10, byte11, byte12, byte13, byte14,
      byte15;
} CFUUIDBytes;
CF_EXTERN_C_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
CFTypeID CFUUIDGetTypeID(void);
CFUUIDRef CFUUIDCreate(CFAllocatorRef alloc);
CFUUIDRef CFUUIDCreateFromString(CFAllocatorRef alloc, CFStringRef uuidStr);
CFStringRef CFUUIDCreateString(CFAllocatorRef alloc, CFUUIDRef uuid);
CFUUIDRef CFUUIDCreateFromUUIDBytes(CFAllocatorRef alloc, CFUUIDBytes bytes);
CFUUIDBytes CFUUIDGetUUIDBytes(CFUUIDRef uuid);
CF_IMPLICIT_BRIDGING_DISABLED
CF_EXTERN_C_END
#endif
