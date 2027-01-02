#ifndef APX_LOCALAUTHENTICATION_H
#define APX_LOCALAUTHENTICATION_H
#import <Foundation/Foundation.h>
#include <Security/SecAccessControl.h>
#include <Security/SecKey.h>
NS_ASSUME_NONNULL_BEGIN
@class UIWindow, LADomainState;
typedef UIWindow *LAPresentationContext;
FOUNDATION_EXPORT NSErrorDomain const LAErrorDomain;
#define kLAErrorDomain "com.apple.LocalAuthentication"
typedef NS_ERROR_ENUM(LAErrorDomain, LAError) {
  LAErrorAuthenticationFailed = -1,
  LAErrorUserCancel = -2,
  LAErrorUserFallback = -3,
  LAErrorSystemCancel = -4,
  LAErrorPasscodeNotSet = -5,
  LAErrorBiometryNotAvailable = -6,
  LAErrorTouchIDNotAvailable = -6,
  LAErrorBiometryNotEnrolled = -7,
  LAErrorTouchIDNotEnrolled = -7,
  LAErrorBiometryLockout = -8,
  LAErrorTouchIDLockout = -8,
  LAErrorAppCancel = -9,
  LAErrorInvalidContext = -10,
  LAErrorCompanionNotAvailable = -11,
  LAErrorNotInteractive = -1004,
};
typedef NS_ENUM(NSInteger, LAPolicy) {
  LAPolicyDeviceOwnerAuthenticationWithBiometrics = 1,
  LAPolicyDeviceOwnerAuthentication = 2,
  LAPolicyDeviceOwnerAuthenticationWithCompanion,
  LAPolicyDeviceOwnerAuthenticationWithBiometricsOrCompanion,
};
typedef NS_ENUM(NSInteger, LABiometryType) {
  LABiometryTypeNone NS_SWIFT_NAME(none) = 0,
  LABiometryNone NS_SWIFT_UNAVAILABLE("Use LABiometryType.none") = 0,
  LABiometryTypeTouchID NS_SWIFT_NAME(touchID) = 1,
  LABiometryTypeFaceID NS_SWIFT_NAME(faceID) = 2,
  LABiometryTypeOpticID NS_SWIFT_NAME(opticID) = 4,
};
typedef NS_ENUM(NSInteger, LACredentialType) {
  LACredentialTypeApplicationPassword = 0,
  LACredentialTypeSmartCardPIN,
};
typedef NS_ENUM(NSInteger, LARightState) {
  LARightStateAuthorizing,
  LARightStateAuthorized,
  LARightStateNotAuthorized,
  LARightStateUnknown,
} NS_SWIFT_NAME(LARight.State);
typedef NS_ENUM(NSInteger, LACompanionType) {
  LACompanionTypeMac,
  LACompanionTypeVision,
};
typedef NS_ENUM(NSInteger, LAAccessControlOperation) {
  LAAccessControlOperationCreateItem,
  LAAccessControlOperationUseItem,
  LAAccessControlOperationCreateKey,
  LAAccessControlOperationUseKeySign,
  LAAccessControlOperationUseKeyDecrypt,
  LAAccessControlOperationUseKeyKeyExchange,
};
FOUNDATION_EXPORT const NSTimeInterval LATouchIDAuthenticationMaximumAllowableReuseDuration;
@interface LAContext : NSObject
@property (nonatomic, nullable, copy) NSString *localizedFallbackTitle;
@property (nonatomic, nullable, copy) NSString *localizedCancelTitle;
@property (nonatomic, copy) NSString *localizedReason;
@property (nonatomic) BOOL interactionNotAllowed;
@property (nonatomic) NSTimeInterval touchIDAuthenticationAllowableReuseDuration;
@property (nonatomic, readonly) LABiometryType biometryType;
@property (nonatomic, nullable, readonly) NSData *evaluatedPolicyDomainState;
@property (nonatomic, nullable) NSNumber *maxBiometryFailures;
- (BOOL)canEvaluatePolicy:(LAPolicy)policy error:(NSError *__autoreleasing *_Nullable)error __attribute__((swift_error(none)));
- (void)evaluatePolicy:(LAPolicy)policy
       localizedReason:(NSString *)localizedReason
                 reply:(void (^)(BOOL success, NSError *_Nullable error))reply;
- (void)evaluateAccessControl:(SecAccessControlRef)accessControl
                    operation:(LAAccessControlOperation)operation
              localizedReason:(NSString *)localizedReason
                        reply:(void (^)(BOOL success, NSError *_Nullable error))reply;
- (void)invalidate;
- (BOOL)setCredential:(nullable NSData *)credential type:(LACredentialType)type;
- (BOOL)isCredentialSet:(LACredentialType)type;
@property (nonatomic, readonly) LADomainState *domainState;
@end
@interface LADomainStateBiometry : NSObject
@property (nonatomic, readonly) LABiometryType biometryType;
@property (nonatomic, readonly, nullable) NSData *stateHash;
@end
@interface LADomainStateCompanion : NSObject  // no Mac or headset is ever paired
@property (nonatomic, readonly) NSSet<NSNumber *> *availableCompanionTypes;
@property (nonatomic, readonly, nullable) NSData *stateHash;
- (nullable NSData *)stateHashForCompanionType:(LACompanionType)companionType NS_SWIFT_NAME(stateHash(for:));
@end
@interface LADomainState : NSObject
@property (nonatomic, readonly) LADomainStateBiometry *biometry;
@property (nonatomic, readonly) LADomainStateCompanion *companion;
@property (nonatomic, readonly, nullable) NSData *stateHash;
@end
@interface LABiometryFallbackRequirement : NSObject
@property (class, readonly) LABiometryFallbackRequirement *defaultRequirement NS_SWIFT_NAME(default);
@property (class, readonly) LABiometryFallbackRequirement *devicePasscodeRequirement NS_SWIFT_NAME(devicePasscode);
@end
@interface LAAuthenticationRequirement : NSObject
@property (class, readonly) LAAuthenticationRequirement *defaultRequirement NS_SWIFT_NAME(default);
@property (class, readonly) LAAuthenticationRequirement *biometryRequirement NS_SWIFT_NAME(biometry);
@property (class, readonly) LAAuthenticationRequirement *biometryCurrentSetRequirement NS_SWIFT_NAME(biometryCurrentSet);
+ (instancetype)biometryRequirementWithFallback:(LABiometryFallbackRequirement *)fallback
    NS_SWIFT_NAME(biometry(fallback:));
@end
@interface LARight : NSObject
- (instancetype)init;
- (instancetype)initWithRequirement:(LAAuthenticationRequirement *)requirement;
@property (nonatomic, readonly) LARightState state;
@property (nonatomic) NSInteger tag;
- (void)authorizeWithLocalizedReason:(NSString *)localizedReason
    completion:(void (^)(NSError *_Nullable error))handler NS_SWIFT_NAME(authorize(localizedReason:completion:));
- (void)authorizeWithLocalizedReason:(NSString *)localizedReason
    inPresentationContext:(LAPresentationContext)presentationContext
    completion:(void (^)(NSError *_Nullable error))handler NS_SWIFT_NAME(authorize(localizedReason:in:completion:));
- (void)checkCanAuthorizeWithCompletion:(void (^)(NSError *_Nullable error))handler
    NS_SWIFT_NAME(checkCanAuthorize(completion:));
- (void)deauthorizeWithCompletion:(void (^)(void))handler NS_SWIFT_NAME(deauthorize(completion:));
@end
@interface LAPublicKey : NSObject
- (void)exportBytesWithCompletion:(void (^)(NSData *_Nullable bytes, NSError *_Nullable error))handler
    NS_SWIFT_NAME(exportBytes(completion:));
- (void)encryptData:(NSData *)data
    secKeyAlgorithm:(SecKeyAlgorithm)algorithm
    completion:(void (^)(NSData *_Nullable data, NSError *_Nullable error))handler
    NS_SWIFT_NAME(encrypt(_:algorithm:completion:));
- (BOOL)canEncryptUsingSecKeyAlgorithm:(SecKeyAlgorithm)algorithm NS_SWIFT_NAME(canEncrypt(using:));
- (void)verifyData:(NSData *)signedData
    signature:(NSData *)signature
    secKeyAlgorithm:(SecKeyAlgorithm)algorithm
    completion:(void (^)(NSError *_Nullable error))handler
    NS_SWIFT_NAME(verify(_:signature:algorithm:completion:));
- (BOOL)canVerifyUsingSecKeyAlgorithm:(SecKeyAlgorithm)algorithm NS_SWIFT_NAME(canVerify(using:));
@end
@interface LAPrivateKey : NSObject
@property (nonatomic, readonly) LAPublicKey *publicKey;
- (void)signData:(NSData *)data
    secKeyAlgorithm:(SecKeyAlgorithm)algorithm
    completion:(void (^)(NSData *_Nullable data, NSError *_Nullable error))handler
    NS_SWIFT_NAME(sign(_:algorithm:completion:));
- (BOOL)canSignUsingSecKeyAlgorithm:(SecKeyAlgorithm)algorithm NS_SWIFT_NAME(canSign(using:));
- (void)decryptData:(NSData *)data
    secKeyAlgorithm:(SecKeyAlgorithm)algorithm
    completion:(void (^)(NSData *_Nullable data, NSError *_Nullable error))handler
    NS_SWIFT_NAME(decrypt(_:algorithm:completion:));
- (BOOL)canDecryptUsingSecKeyAlgorithm:(SecKeyAlgorithm)algorithm NS_SWIFT_NAME(canDecrypt(using:));
- (void)exchangeKeysWithPublicKey:(NSData *)publicKey
    secKeyAlgorithm:(SecKeyAlgorithm)algorithm
    secKeyParameters:(NSDictionary *)parameters
    completion:(void (^)(NSData *_Nullable data, NSError *_Nullable error))handler
    NS_SWIFT_NAME(exchangeKeys(publicKey:algorithm:parameters:completion:));
- (BOOL)canExchangeKeysUsingSecKeyAlgorithm:(SecKeyAlgorithm)algorithm NS_SWIFT_NAME(canExchangeKeys(using:));
@end
@interface LASecret : NSObject
- (void)loadDataWithCompletion:(void (^)(NSData *_Nullable data, NSError *_Nullable error))handler
    NS_SWIFT_NAME(loadData(completion:));
@end
@interface LAPersistedRight : LARight
@property (nonatomic, readonly) LAPrivateKey *key;
@property (nonatomic, readonly) LASecret *secret;
@end
@interface LARightStore : NSObject
@property (class, readonly) LARightStore *sharedStore NS_SWIFT_NAME(shared);
- (void)rightForIdentifier:(NSString *)identifier
    completion:(void (^)(LAPersistedRight *_Nullable right, NSError *_Nullable error))handler
    NS_SWIFT_NAME(right(forIdentifier:completion:));
- (void)saveRight:(LARight *)right
    identifier:(NSString *)identifier
    completion:(void (^)(LAPersistedRight *_Nullable right, NSError *_Nullable error))handler;
- (void)saveRight:(LARight *)right
    identifier:(NSString *)identifier
    secret:(NSData *)secret
    completion:(void (^)(LAPersistedRight *_Nullable right, NSError *_Nullable error))handler;
- (void)removeRight:(LAPersistedRight *)right completion:(void (^)(NSError *_Nullable error))handler;
- (void)removeRightForIdentifier:(NSString *)identifier
    completion:(void (^)(NSError *_Nullable error))handler NS_SWIFT_NAME(removeRight(forIdentifier:completion:));
- (void)removeAllRightsWithCompletion:(void (^)(NSError *_Nullable error))handler
    NS_SWIFT_NAME(removeAllRights(completion:));
@end
// ---- What the user could be recognised by ----
NS_SWIFT_NAME(LAEnvironment.Mechanism)
@interface LAEnvironmentMechanism : NSObject
@property (nonatomic, readonly) BOOL isUsable;
@property (nonatomic, readonly) NSString *localizedName;
@property (nonatomic, readonly) NSString *iconSystemName;
@end
NS_SWIFT_NAME(LAEnvironment.MechanismBiometry)
@interface LAEnvironmentMechanismBiometry : LAEnvironmentMechanism
@property (nonatomic, readonly) LABiometryType biometryType;
@property (nonatomic, readonly) BOOL isEnrolled;
@property (nonatomic, readonly) BOOL isLockedOut;
@property (nonatomic, readonly) NSData *stateHash;
@property (nonatomic, readonly) BOOL builtInSensorInaccessible;
@end
NS_SWIFT_NAME(LAEnvironment.MechanismCompanion)
@interface LAEnvironmentMechanismCompanion : LAEnvironmentMechanism  // none is ever paired
@property (nonatomic, readonly) LACompanionType type;
@property (nonatomic, readonly, nullable) NSData *stateHash;
@end
NS_SWIFT_NAME(LAEnvironment.MechanismUserPassword)
@interface LAEnvironmentMechanismUserPassword : LAEnvironmentMechanism
@property (nonatomic, readonly) BOOL isSet;
@end
NS_SWIFT_NAME(LAEnvironment.State)
@interface LAEnvironmentState : NSObject <NSCopying>
@property (nonatomic, readonly, nullable) LAEnvironmentMechanismBiometry *biometry;
@property (nonatomic, readonly, nullable) LAEnvironmentMechanismUserPassword *userPassword;
@property (nonatomic, readonly) NSArray<LAEnvironmentMechanismCompanion *> *companions;
@property (nonatomic, readonly) NSArray<LAEnvironmentMechanism *> *allMechanisms;
@end
@class LAEnvironment;
NS_SWIFT_NAME(LAEnvironment.Observer)
@protocol LAEnvironmentObserver <NSObject>
@optional
- (void)environment:(LAEnvironment *)environment stateDidChangeFromOldState:(LAEnvironmentState *)oldState;
@end
@interface LAEnvironment : NSObject
@property (class, nonatomic, readonly) LAEnvironment *currentUser;
@property (nonatomic, readonly) LAEnvironmentState *state;
- (void)addObserver:(id<LAEnvironmentObserver>)observer;
- (void)removeObserver:(id<LAEnvironmentObserver>)observer;
@end
NS_ASSUME_NONNULL_END
#endif
