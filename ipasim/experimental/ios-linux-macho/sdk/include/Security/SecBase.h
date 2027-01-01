#ifndef APX_SECBASE_H
#define APX_SECBASE_H
#include <CoreFoundation/CoreFoundation.h>
CF_ASSUME_NONNULL_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
typedef struct CF_BRIDGED_TYPE(id) __SecCertificate *SecCertificateRef;
typedef struct CF_BRIDGED_TYPE(id) __SecIdentity *SecIdentityRef;
typedef struct CF_BRIDGED_TYPE(id) __SecKey *SecKeyRef;
typedef const struct CF_BRIDGED_TYPE(id) __SecPolicy *SecPolicyRef;
typedef struct CF_BRIDGED_TYPE(id) __SecAccessControl *SecAccessControlRef;
typedef struct CF_BRIDGED_TYPE(id) __SecTrust *SecTrustRef;
enum {
  errSecSuccess = 0,
  errSecUnimplemented = -4,
  errSecDiskFull = -34,
  errSecIO = -36,
  errSecOpWr = -49,
  errSecParam = -50,
  errSecWrPerm = -61,
  errSecAllocate = -108,
  errSecUserCanceled = -128,
  errSecBadReq = -909,
  errSecInternalComponent = -2070,
  errSecNotAvailable = -25291,
  errSecReadOnly = -25292,
  errSecAuthFailed = -25293,
  errSecNoSuchKeychain = -25294,
  errSecInvalidKeychain = -25295,
  errSecDuplicateKeychain = -25296,
  errSecDuplicateItem = -25299,
  errSecItemNotFound = -25300,
  errSecBufferTooSmall = -25301,
  errSecDataTooLarge = -25302,
  errSecNoSuchAttr = -25303,
  errSecInvalidItemRef = -25304,
  errSecNoSuchClass = -25306,
  errSecNoDefaultKeychain = -25307,
  errSecInteractionNotAllowed = -25308,
  errSecReadOnlyAttr = -25309,
  errSecInteractionRequired = -25315,
  errSecDataNotAvailable = -25316,
  errSecDataNotModifiable = -25317,
  errSecDecode = -26275,
  errSecInternalError = -26276,
  errSecMissingEntitlement = -34018,
  errSecCertificateExpired = -67818,
  errSecCertificateNotValidYet = -67819,
  errSecNotTrusted = -67843,
  errSecHostNameMismatch = -67602,
  errSecCertificateValidityPeriodTooLong = -67901,
};
CF_EXTERN_C_BEGIN
CFStringRef _Nullable SecCopyErrorMessageString(OSStatus status, void *_Nullable reserved);
CF_EXTERN_C_END
CF_IMPLICIT_BRIDGING_DISABLED
CF_ASSUME_NONNULL_END
#endif
