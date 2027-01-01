#pragma once
// Passkeys: WebAuthn's public key credentials. AuthenticationServices.h imports it.
#import <AuthenticationServices/AuthenticationServices.h>
#import <AuthenticationServices/ASPasskeyExtensions.h>
NS_ASSUME_NONNULL_BEGIN
@class ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor;
typedef NSString *ASAuthorizationPublicKeyCredentialUserVerificationPreference NS_TYPED_EXTENSIBLE_ENUM;
typedef NSString *ASAuthorizationPublicKeyCredentialAttestationKind NS_TYPED_EXTENSIBLE_ENUM;
typedef NSString *ASAuthorizationPublicKeyCredentialResidentKeyPreference NS_TYPED_EXTENSIBLE_ENUM;
typedef NSString *ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransport NS_TYPED_EXTENSIBLE_ENUM
    NS_SWIFT_NAME(ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport);
FOUNDATION_EXPORT ASAuthorizationPublicKeyCredentialUserVerificationPreference const ASAuthorizationPublicKeyCredentialUserVerificationPreferencePreferred,
    ASAuthorizationPublicKeyCredentialUserVerificationPreferenceRequired, ASAuthorizationPublicKeyCredentialUserVerificationPreferenceDiscouraged;
FOUNDATION_EXPORT ASAuthorizationPublicKeyCredentialAttestationKind const ASAuthorizationPublicKeyCredentialAttestationKindNone,
    ASAuthorizationPublicKeyCredentialAttestationKindDirect, ASAuthorizationPublicKeyCredentialAttestationKindIndirect,
    ASAuthorizationPublicKeyCredentialAttestationKindEnterprise;
FOUNDATION_EXPORT ASAuthorizationPublicKeyCredentialResidentKeyPreference const ASAuthorizationPublicKeyCredentialResidentKeyPreferenceDiscouraged,
    ASAuthorizationPublicKeyCredentialResidentKeyPreferencePreferred, ASAuthorizationPublicKeyCredentialResidentKeyPreferenceRequired;
FOUNDATION_EXPORT ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransport const ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransportUSB NS_SWIFT_NAME(usb);
FOUNDATION_EXPORT ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransport const ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransportNFC NS_SWIFT_NAME(nfc);
FOUNDATION_EXPORT ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransport const ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransportBluetooth;
FOUNDATION_EXPORT NSArray<ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransport> *ASAuthorizationAllSupportedPublicKeyCredentialDescriptorTransports(void);
typedef NSInteger ASCOSEAlgorithmIdentifier NS_TYPED_EXTENSIBLE_ENUM;
typedef NSInteger ASCOSEEllipticCurveIdentifier NS_TYPED_EXTENSIBLE_ENUM;
static ASCOSEAlgorithmIdentifier const ASCOSEAlgorithmIdentifierES256 = -7;
static ASCOSEEllipticCurveIdentifier const ASCOSEEllipticCurveIdentifierP256 = 1;
typedef NS_ENUM(NSInteger, ASAuthorizationPublicKeyCredentialAttachment) {
  ASAuthorizationPublicKeyCredentialAttachmentPlatform, ASAuthorizationPublicKeyCredentialAttachmentCrossPlatform
};

@protocol ASPublicKeyCredential <ASAuthorizationCredential>
@property (nonatomic, readonly, copy) NSData *rawClientDataJSON, *credentialID;
@end
@protocol ASAuthorizationPublicKeyCredentialRegistration <ASPublicKeyCredential>
@property (nonatomic, readonly, copy, nullable) NSData *rawAttestationObject;
@end
@protocol ASAuthorizationPublicKeyCredentialAssertion <ASPublicKeyCredential>
@property (nonatomic, readonly, copy) NSData *rawAuthenticatorData, *userID, *signature;
@end
@protocol ASAuthorizationPublicKeyCredentialDescriptor <NSObject>
@property (nonatomic, copy) NSData *credentialID;
@end
@protocol ASAuthorizationPublicKeyCredentialRegistrationRequest <NSObject>
@property (nonatomic, readonly, copy) NSString *relyingPartyIdentifier;
@property (nonatomic, copy) NSData *challenge, *userID;
@property (nonatomic, copy, nullable) NSString *displayName;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) ASAuthorizationPublicKeyCredentialUserVerificationPreference userVerificationPreference;
@property (nonatomic, copy) ASAuthorizationPublicKeyCredentialAttestationKind attestationPreference;
@end
@protocol ASAuthorizationPublicKeyCredentialAssertionRequest <NSObject>
@property (nonatomic, copy) NSData *challenge;
@property (nonatomic, copy) NSString *relyingPartyIdentifier;
@property (nonatomic, copy) NSArray<id<ASAuthorizationPublicKeyCredentialDescriptor>> *allowedCredentials;
@property (nonatomic, copy) ASAuthorizationPublicKeyCredentialUserVerificationPreference userVerificationPreference;
@end

// ---- Of the device ----
@interface ASAuthorizationPlatformPublicKeyCredentialDescriptor : NSObject <ASAuthorizationPublicKeyCredentialDescriptor>
- (instancetype)initWithCredentialID:(NSData *)credentialID;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPlatformPublicKeyCredentialRegistration : NSObject <ASAuthorizationPublicKeyCredentialRegistration>
@property (nonatomic, readonly) ASAuthorizationPublicKeyCredentialAttachment attachment;
@property (nonatomic, readonly, nullable) ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput *largeBlob;
@property (nonatomic, readonly, nullable) ASAuthorizationPublicKeyCredentialPRFRegistrationOutput *prf;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPlatformPublicKeyCredentialAssertion : NSObject <ASAuthorizationPublicKeyCredentialAssertion>
@property (nonatomic, readonly) ASAuthorizationPublicKeyCredentialAttachment attachment;
@property (nonatomic, readonly, nullable) ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput *largeBlob;
@property (nonatomic, readonly, nullable) ASAuthorizationPublicKeyCredentialPRFAssertionOutput *prf;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest : ASAuthorizationRequest <ASAuthorizationPublicKeyCredentialRegistrationRequest>
@property (nonatomic, copy, nullable) NSArray<ASAuthorizationPlatformPublicKeyCredentialDescriptor *> *excludedCredentials;
@property (nonatomic, strong, nullable) ASAuthorizationPublicKeyCredentialLargeBlobRegistrationInput *largeBlob;
@property (nonatomic, strong, nullable) ASAuthorizationPublicKeyCredentialPRFRegistrationInput *prf;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPlatformPublicKeyCredentialAssertionRequest : ASAuthorizationRequest <ASAuthorizationPublicKeyCredentialAssertionRequest>
@property (nonatomic, copy) NSArray<ASAuthorizationPlatformPublicKeyCredentialDescriptor *> *allowedCredentials;
@property (nonatomic) BOOL shouldShowHybridTransport;
@property (nonatomic, strong, nullable) ASAuthorizationPublicKeyCredentialLargeBlobAssertionInput *largeBlob;
@property (nonatomic, strong, nullable) ASAuthorizationPublicKeyCredentialPRFAssertionInput *prf;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPlatformPublicKeyCredentialProvider : NSObject <ASAuthorizationProvider>
@property (nonatomic, readonly, copy) NSString *relyingPartyIdentifier;
- (instancetype)initWithRelyingPartyIdentifier:(NSString *)relyingPartyIdentifier;
- (instancetype)init NS_UNAVAILABLE;
- (ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest *)createCredentialRegistrationRequestWithChallenge:(NSData *)challenge name:(NSString *)name userID:(NSData *)userID NS_SWIFT_NAME(createCredentialRegistrationRequest(challenge:name:userID:));
- (ASAuthorizationPlatformPublicKeyCredentialAssertionRequest *)createCredentialAssertionRequestWithChallenge:(NSData *)challenge NS_SWIFT_NAME(createCredentialAssertionRequest(challenge:));
@end

// ---- Of a security key ----
@interface ASAuthorizationPublicKeyCredentialParameters : NSObject
@property (nonatomic, readonly) ASCOSEAlgorithmIdentifier algorithm;
- (instancetype)initWithAlgorithm:(ASCOSEAlgorithmIdentifier)algorithm;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor : NSObject <ASAuthorizationPublicKeyCredentialDescriptor>
@property (nonatomic, copy) NSArray<ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransport> *transports;
- (instancetype)initWithCredentialID:(NSData *)credentialID transports:(NSArray<ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransport> *)allowedTransports;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationSecurityKeyPublicKeyCredentialRegistration : NSObject <ASAuthorizationPublicKeyCredentialRegistration>
@property (nonatomic, readonly) NSArray<ASAuthorizationSecurityKeyPublicKeyCredentialDescriptorTransport> *transports;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationSecurityKeyPublicKeyCredentialAssertion : NSObject <ASAuthorizationPublicKeyCredentialAssertion>
@property (nonatomic, readonly) BOOL appID;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest : ASAuthorizationRequest <ASAuthorizationPublicKeyCredentialRegistrationRequest>
@property (nonatomic, copy) NSArray<ASAuthorizationPublicKeyCredentialParameters *> *credentialParameters;
@property (nonatomic, copy) NSArray<ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor *> *excludedCredentials;
@property (nonatomic, copy) ASAuthorizationPublicKeyCredentialResidentKeyPreference residentKeyPreference;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationSecurityKeyPublicKeyCredentialAssertionRequest : ASAuthorizationRequest <ASAuthorizationPublicKeyCredentialAssertionRequest>
@property (nonatomic, copy) NSArray<ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor *> *allowedCredentials;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationSecurityKeyPublicKeyCredentialProvider : NSObject <ASAuthorizationProvider>
@property (nonatomic, readonly, copy) NSString *relyingPartyIdentifier;
- (instancetype)initWithRelyingPartyIdentifier:(NSString *)relyingPartyIdentifier;
- (instancetype)init NS_UNAVAILABLE;
- (ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest *)createCredentialRegistrationRequestWithChallenge:(NSData *)challenge
    displayName:(NSString *)displayName name:(NSString *)name userID:(NSData *)userID
    NS_SWIFT_NAME(createCredentialRegistrationRequest(challenge:displayName:name:userID:));
- (ASAuthorizationSecurityKeyPublicKeyCredentialAssertionRequest *)createCredentialAssertionRequestWithChallenge:(NSData *)challenge NS_SWIFT_NAME(createCredentialAssertionRequest(challenge:));
@end
NS_ASSUME_NONNULL_END
#import <AuthenticationServices/ASCredentialProvider.h>  // here, as it needs what is above
