#ifndef APX_SECIDENTITY_H
#define APX_SECIDENTITY_H
// A certificate with its private key, and files that hold such. Shared web credentials are answered with an error and a gap.
#include <Security/SecBase.h>
CF_ASSUME_NONNULL_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
CF_EXTERN_C_BEGIN
extern const CFStringRef kSecImportExportPassphrase, kSecImportItemLabel, kSecImportItemKeyID, kSecImportItemTrust, kSecImportItemCertChain, kSecImportItemIdentity,
    kSecSharedPassword;
extern const CFStringRef kSecImportToMemoryOnly;
CFTypeID SecIdentityGetTypeID(void);
SecIdentityRef _Nullable SecIdentityCreate(CFAllocatorRef _Nullable allocator, SecCertificateRef certificate, SecKeyRef privateKey);
OSStatus SecPKCS12Import(CFDataRef pkcs12_data, CFDictionaryRef options, CFArrayRef _Nullable *_Nonnull CF_RETURNS_RETAINED items);
OSStatus SecIdentityCopyCertificate(SecIdentityRef identityRef, SecCertificateRef _Nullable *_Nonnull CF_RETURNS_RETAINED certificateRef);
OSStatus SecIdentityCopyPrivateKey(SecIdentityRef identityRef, SecKeyRef _Nullable *_Nonnull CF_RETURNS_RETAINED privateKeyRef);
void SecAddSharedWebCredential(CFStringRef fqdn, CFStringRef account, CFStringRef _Nullable password, void (^completionHandler)(CFErrorRef _Nullable error));
void SecRequestSharedWebCredential(CFStringRef _Nullable fqdn, CFStringRef _Nullable account, void (^completionHandler)(CFArrayRef _Nullable credentials, CFErrorRef _Nullable error));
CFStringRef _Nullable SecCreateSharedWebCredentialPassword(void);
CF_EXTERN_C_END
CF_IMPLICIT_BRIDGING_DISABLED
CF_ASSUME_NONNULL_END
#endif
