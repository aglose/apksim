#ifndef APX_CFERROR_H
#define APX_CFERROR_H
#include <CoreFoundation/CFDictionary.h>
typedef struct CF_BRIDGED_TYPE(NSError) __CFError *CFErrorRef;
typedef CFStringRef CFErrorDomain CF_TYPED_EXTENSIBLE_ENUM;
CF_EXTERN_C_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
extern const CFErrorDomain kCFErrorDomainPOSIX, kCFErrorDomainOSStatus, kCFErrorDomainMach, kCFErrorDomainCocoa;
extern const CFStringRef kCFErrorLocalizedDescriptionKey, kCFErrorLocalizedFailureReasonKey,
    kCFErrorLocalizedRecoverySuggestionKey, kCFErrorDescriptionKey, kCFErrorUnderlyingErrorKey, kCFErrorURLKey,
    kCFErrorFilePathKey;
CFTypeID CFErrorGetTypeID(void);
CFErrorRef CFErrorCreate(CFAllocatorRef allocator, CFErrorDomain domain, CFIndex code, CFDictionaryRef userInfo);
CFErrorDomain CFErrorGetDomain(CFErrorRef err);
CFIndex CFErrorGetCode(CFErrorRef err);
CFDictionaryRef CFErrorCopyUserInfo(CFErrorRef err);
CFStringRef CFErrorCopyDescription(CFErrorRef err);
CFStringRef CFErrorCopyFailureReason(CFErrorRef err);
CFStringRef CFErrorCopyRecoverySuggestion(CFErrorRef err);
CF_IMPLICIT_BRIDGING_DISABLED
CF_EXTERN_C_END
#endif
