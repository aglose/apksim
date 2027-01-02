#ifndef APX_SECPOLICY_H
#define APX_SECPOLICY_H
#include <Security/SecBase.h>
CF_ASSUME_NONNULL_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
CF_EXTERN_C_BEGIN
extern const CFStringRef kSecPolicyAppleX509Basic, kSecPolicyAppleSSL, kSecPolicyOid, kSecPolicyName;
SecPolicyRef SecPolicyCreateSSL(Boolean server, CFStringRef _Nullable hostname);
SecPolicyRef SecPolicyCreateBasicX509(void);
CF_EXTERN_C_END
CF_IMPLICIT_BRIDGING_DISABLED
CF_ASSUME_NONNULL_END
#endif
