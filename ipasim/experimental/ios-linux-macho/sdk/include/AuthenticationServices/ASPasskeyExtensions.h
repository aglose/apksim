#pragma once
// WebAuthn's extensions "prf" (keys that come from a passkey) and "largeBlob" (data that is kept with one). ASPublicKeyCredential.h imports it.
// UNDOCUMENTED: the numbers of the enums, in the order of the documentation.
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// ---- Large blobs ----
typedef NS_ENUM(NSInteger, ASAuthorizationPublicKeyCredentialLargeBlobSupportRequirement) {
  ASAuthorizationPublicKeyCredentialLargeBlobSupportRequirementRequired, ASAuthorizationPublicKeyCredentialLargeBlobSupportRequirementPreferred
};
typedef NS_ENUM(NSInteger, ASAuthorizationPublicKeyCredentialLargeBlobAssertionOperation) {
  ASAuthorizationPublicKeyCredentialLargeBlobAssertionOperationRead, ASAuthorizationPublicKeyCredentialLargeBlobAssertionOperationWrite
};
@interface ASAuthorizationPublicKeyCredentialLargeBlobRegistrationInput : NSObject
@property (nonatomic) ASAuthorizationPublicKeyCredentialLargeBlobSupportRequirement supportRequirement;
- (instancetype)initWithSupportRequirement:(ASAuthorizationPublicKeyCredentialLargeBlobSupportRequirement)requirement;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) BOOL isSupported;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPublicKeyCredentialLargeBlobAssertionInput : NSObject
@property (nonatomic, readonly) ASAuthorizationPublicKeyCredentialLargeBlobAssertionOperation operation;
@property (nonatomic, copy, nullable) NSData *dataToWrite;
- (instancetype)initWithOperation:(ASAuthorizationPublicKeyCredentialLargeBlobAssertionOperation)operation;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) BOOL didWrite;
@property (nonatomic, readonly, nullable) NSData *readData;
- (instancetype)init NS_UNAVAILABLE;
@end

// ---- Keys from a passkey ----
@interface ASAuthorizationPublicKeyCredentialPRFAssertionInputValues : NSObject
@property (nonatomic, readonly) NSData *saltInput1;
@property (nonatomic, readonly, nullable) NSData *saltInput2;
- (instancetype)initWithSaltInput1:(NSData *)saltInput1 saltInput2:(nullable NSData *)saltInput2;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPublicKeyCredentialPRFRegistrationInput : NSObject
+ (instancetype)checkForSupport;
- (instancetype)initWithInputValues:(nullable ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *)inputValues;
@property (nonatomic, readonly) BOOL shouldCheckForSupport;
@property (nonatomic, readonly, nullable) ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *inputValues;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPublicKeyCredentialPRFRegistrationOutput : NSObject
@property (nonatomic, readonly) BOOL isSupported;
@property (nonatomic, readonly, nullable) NSData *first, *second;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPublicKeyCredentialPRFAssertionInput : NSObject
- (instancetype)initWithInputValues:(nullable ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *)inputValues
    perCredentialInputValues:(nullable NSDictionary<NSData *, ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *> *)perCredentialInputValues;
@property (nonatomic, readonly, nullable) ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *inputValues;
@property (nonatomic, readonly, nullable) NSDictionary<NSData *, ASAuthorizationPublicKeyCredentialPRFAssertionInputValues *> *perCredentialInputValues;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASAuthorizationPublicKeyCredentialPRFAssertionOutput : NSObject
@property (nonatomic, readonly) NSData *first;
@property (nonatomic, readonly, nullable) NSData *second;
- (instancetype)init NS_UNAVAILABLE;
@end

// ---- The same for a password manager's extension ----
@interface ASPasskeyRegistrationCredentialExtensionInput : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, nullable) ASAuthorizationPublicKeyCredentialLargeBlobRegistrationInput *largeBlob;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASPasskeyAssertionCredentialExtensionInput : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, nullable) ASAuthorizationPublicKeyCredentialLargeBlobAssertionInput *largeBlob;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASPasskeyRegistrationCredentialExtensionOutput : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithLargeBlobOutput:(ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput *)largeBlob;
@property (nonatomic, copy, readonly, nullable) ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput *largeBlobRegistrationOutput;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASPasskeyAssertionCredentialExtensionOutput : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithLargeBlobOutput:(ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput *)largeBlob;
@property (nonatomic, copy, readonly, nullable) ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput *largeBlobAssertionOutput;
- (instancetype)init NS_UNAVAILABLE;
@end
NS_ASSUME_NONNULL_END
