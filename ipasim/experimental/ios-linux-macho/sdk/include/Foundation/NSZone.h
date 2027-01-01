#ifndef APX_NSZONE_H
#define APX_NSZONE_H
#include <Foundation/NSObjCRuntime.h>
NS_ASSUME_NONNULL_BEGIN
typedef struct _NSZone NSZone;
FOUNDATION_EXPORT NSZone *_Nullable NSDefaultMallocZone(void);
FOUNDATION_EXPORT id _Nullable NSAllocateObject(Class _Nonnull aClass, NSUInteger extraBytes, NSZone *_Nullable zone)
    NS_AUTOMATED_REFCOUNT_UNAVAILABLE;
FOUNDATION_EXPORT void NSDeallocateObject(id _Nonnull object) NS_AUTOMATED_REFCOUNT_UNAVAILABLE;
FOUNDATION_EXPORT NSUInteger NSPageSize(void);
FOUNDATION_EXPORT NSUInteger NSLogPageSize(void);
FOUNDATION_EXPORT NSUInteger NSRoundUpToMultipleOfPageSize(NSUInteger bytes);
FOUNDATION_EXPORT NSUInteger NSRoundDownToMultipleOfPageSize(NSUInteger bytes);
FOUNDATION_EXPORT void NSCopyMemoryPages(const void *source, void *dest, NSUInteger bytes);
NS_ASSUME_NONNULL_END
#endif
