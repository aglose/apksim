#ifndef APX_SECACCESSCONTROL_H
#define APX_SECACCESSCONTROL_H
#include <Security/SecBase.h>
CF_ASSUME_NONNULL_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
typedef CFOptionFlags SecAccessControlCreateFlags;
enum {
  kSecAccessControlUserPresence = 1u << 0,
  kSecAccessControlBiometryAny = 1u << 1,
  kSecAccessControlTouchIDAny = 1u << 1,
  kSecAccessControlBiometryCurrentSet = 1u << 3,
  kSecAccessControlTouchIDCurrentSet = 1u << 3,
  kSecAccessControlDevicePasscode = 1u << 4,
  kSecAccessControlOr = 1u << 14,
  kSecAccessControlAnd = 1u << 15,
  kSecAccessControlPrivateKeyUsage = 1u << 30,
  kSecAccessControlApplicationPassword = 1u << 31,
};
CF_EXTERN_C_BEGIN
CFTypeID SecAccessControlGetTypeID(void);
SecAccessControlRef _Nullable SecAccessControlCreateWithFlags(CFAllocatorRef _Nullable allocator, CFTypeRef protection,
                                                    SecAccessControlCreateFlags flags, CFErrorRef *error);
CF_EXTERN_C_END
CF_IMPLICIT_BRIDGING_DISABLED
CF_ASSUME_NONNULL_END
#endif
