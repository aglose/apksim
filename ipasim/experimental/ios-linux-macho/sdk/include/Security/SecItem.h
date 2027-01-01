#ifndef APX_SECITEM_H
#define APX_SECITEM_H
#include <Security/SecAccessControl.h>
#include <Security/SecBase.h>
CF_ASSUME_NONNULL_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
CF_EXTERN_C_BEGIN
extern const CFStringRef kSecClass, kSecClassGenericPassword, kSecClassInternetPassword, kSecClassCertificate,
    kSecClassKey, kSecClassIdentity;
extern const CFStringRef kSecAttrAccessible, kSecAttrAccessControl, kSecAttrAccessGroup, kSecAttrSynchronizable,
    kSecAttrSynchronizableAny, kSecAttrCreationDate, kSecAttrModificationDate, kSecAttrDescription, kSecAttrComment,
    kSecAttrCreator, kSecAttrType, kSecAttrLabel, kSecAttrIsInvisible, kSecAttrIsNegative, kSecAttrAccount,
    kSecAttrService, kSecAttrGeneric, kSecAttrSecurityDomain, kSecAttrServer, kSecAttrProtocol,
    kSecAttrAuthenticationType, kSecAttrPort, kSecAttrPath, kSecAttrSubject, kSecAttrIssuer, kSecAttrSerialNumber,
    kSecAttrSubjectKeyID, kSecAttrPublicKeyHash, kSecAttrCertificateType, kSecAttrCertificateEncoding, kSecAttrKeyClass,
    kSecAttrApplicationLabel, kSecAttrIsPermanent, kSecAttrIsSensitive, kSecAttrIsExtractable, kSecAttrApplicationTag,
    kSecAttrKeyType, kSecAttrKeySizeInBits, kSecAttrEffectiveKeySize, kSecAttrCanEncrypt, kSecAttrCanDecrypt,
    kSecAttrCanDerive, kSecAttrCanSign, kSecAttrCanVerify, kSecAttrCanWrap, kSecAttrCanUnwrap, kSecAttrSyncViewHint,
    kSecAttrTokenID, kSecAttrTokenIDSecureEnclave, kSecAttrPersistentReference, kSecAttrPersistantReference,
    kSecAttrAccessGroupToken;
extern const CFStringRef kSecAttrAccessibleWhenUnlocked, kSecAttrAccessibleAfterFirstUnlock, kSecAttrAccessibleAlways,
    kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, kSecAttrAccessibleAlwaysThisDeviceOnly;
extern const CFStringRef kSecAttrProtocolFTP, kSecAttrProtocolFTPAccount, kSecAttrProtocolFTPProxy, kSecAttrProtocolIRC, kSecAttrProtocolIRCS,
    kSecAttrProtocolNNTP, kSecAttrProtocolNNTPS, kSecAttrProtocolAppleTalk, kSecAttrProtocolAFP, kSecAttrProtocolIPP, kSecAttrProtocolRTSP,
    kSecAttrProtocolRTSPProxy, kSecAttrProtocolDAAP, kSecAttrProtocolEPPC,
    kSecAttrProtocolFTPS, kSecAttrProtocolHTTP, kSecAttrProtocolHTTPS,
    kSecAttrProtocolHTTPProxy, kSecAttrProtocolHTTPSProxy, kSecAttrProtocolIMAP, kSecAttrProtocolIMAPS,
    kSecAttrProtocolLDAP, kSecAttrProtocolLDAPS, kSecAttrProtocolPOP3, kSecAttrProtocolPOP3S, kSecAttrProtocolSMB,
    kSecAttrProtocolSMTP, kSecAttrProtocolSOCKS, kSecAttrProtocolSSH, kSecAttrProtocolTelnet, kSecAttrProtocolTelnetS;
extern const CFStringRef kSecAttrAuthenticationTypeNTLM, kSecAttrAuthenticationTypeMSN, kSecAttrAuthenticationTypeDPA,
    kSecAttrAuthenticationTypeRPA, kSecAttrAuthenticationTypeHTTPBasic, kSecAttrAuthenticationTypeHTTPDigest,
    kSecAttrAuthenticationTypeHTMLForm, kSecAttrAuthenticationTypeDefault;
extern const CFStringRef kSecAttrKeyClassPublic, kSecAttrKeyClassPrivate, kSecAttrKeyClassSymmetric, kSecAttrKeyTypeRSA,
    kSecAttrKeyTypeEC, kSecAttrKeyTypeECSECPrimeRandom;
extern const CFStringRef kSecMatchPolicy, kSecMatchItemList, kSecMatchSearchList, kSecMatchIssuers,
    kSecMatchEmailAddressIfPresent, kSecMatchSubjectContains, kSecMatchCaseInsensitive, kSecMatchTrustedOnly,
    kSecMatchValidOnDate, kSecMatchLimit, kSecMatchLimitOne, kSecMatchLimitAll;
extern const CFStringRef kSecReturnData, kSecReturnAttributes, kSecReturnRef, kSecReturnPersistentRef;
extern const CFStringRef kSecValueData, kSecValueRef, kSecValuePersistentRef;
extern const CFStringRef kSecUseItemList, kSecUseOperationPrompt, kSecUseNoAuthenticationUI, kSecUseAuthenticationUI,
    kSecUseAuthenticationContext, kSecUseDataProtectionKeychain, kSecUseAuthenticationUIAllow,
    kSecUseAuthenticationUIFail, kSecUseAuthenticationUISkip;
OSStatus SecItemCopyMatching(CFDictionaryRef query, CFTypeRef _Nullable *_Nullable CF_RETURNS_RETAINED result);
OSStatus SecItemAdd(CFDictionaryRef attributes, CFTypeRef _Nullable *_Nullable CF_RETURNS_RETAINED result);
OSStatus SecItemUpdate(CFDictionaryRef query, CFDictionaryRef attributesToUpdate);
OSStatus SecItemDelete(CFDictionaryRef query);
CF_EXTERN_C_END
CF_IMPLICIT_BRIDGING_DISABLED
CF_ASSUME_NONNULL_END
#endif
