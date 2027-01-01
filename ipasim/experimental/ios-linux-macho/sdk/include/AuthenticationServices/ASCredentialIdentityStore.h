// What a password manager tells the system about the accounts it knows. The store keeps it; no keyboard here offers it.
#ifndef APX_AS_CREDENTIAL_IDENTITY_STORE_H
#define APX_AS_CREDENTIAL_IDENTITY_STORE_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const ASCredentialIdentityStoreErrorDomain;
typedef NS_ERROR_ENUM(ASCredentialIdentityStoreErrorDomain, ASCredentialIdentityStoreErrorCode) {
  ASCredentialIdentityStoreErrorCodeInternalError, ASCredentialIdentityStoreErrorCodeStoreDisabled, ASCredentialIdentityStoreErrorCodeStoreBusy
};
typedef NS_ENUM(NSInteger, ASCredentialServiceIdentifierType) {
  ASCredentialServiceIdentifierTypeDomain, ASCredentialServiceIdentifierTypeURL, ASCredentialServiceIdentifierTypeApp
} NS_SWIFT_NAME(ASCredentialServiceIdentifier.IdentifierType);
typedef NS_OPTIONS(NSUInteger, ASCredentialIdentityTypes) {
  ASCredentialIdentityTypesAll = 0, ASCredentialIdentityTypesPassword = 1 << 0, ASCredentialIdentityTypesPasskey = 1 << 1,
  ASCredentialIdentityTypesOneTimeCode = 1 << 2
};
@interface ASCredentialServiceIdentifier : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithIdentifier:(NSString *)identifier type:(ASCredentialServiceIdentifierType)type;
- (instancetype)initWithIdentifier:(NSString *)identifier type:(ASCredentialServiceIdentifierType)type displayName:(NSString *)displayName;
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly, nullable) NSString *displayName;
@property (nonatomic, readonly) ASCredentialServiceIdentifierType type;
@end
@protocol ASCredentialIdentity <NSObject>
@property (nonatomic, strong, readonly) ASCredentialServiceIdentifier *serviceIdentifier;
@property (nonatomic, copy, readonly) NSString *user;
@property (nonatomic, copy, readonly, nullable) NSString *recordIdentifier;
@property (nonatomic) NSInteger rank;
@end
@interface ASPasswordCredentialIdentity : NSObject <NSCopying, NSSecureCoding, ASCredentialIdentity>
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)serviceIdentifier user:(NSString *)user
                         recordIdentifier:(nullable NSString *)recordIdentifier;
+ (instancetype)identityWithServiceIdentifier:(ASCredentialServiceIdentifier *)serviceIdentifier user:(NSString *)user
                             recordIdentifier:(nullable NSString *)recordIdentifier;
@end
@interface ASPasskeyCredentialIdentity : NSObject <NSCopying, NSSecureCoding, ASCredentialIdentity>
- (instancetype)initWithRelyingPartyIdentifier:(NSString *)relyingPartyIdentifier userName:(NSString *)userName credentialID:(NSData *)credentialID
                                    userHandle:(NSData *)userHandle recordIdentifier:(nullable NSString *)recordIdentifier;
+ (instancetype)identityWithRelyingPartyIdentifier:(NSString *)relyingPartyIdentifier userName:(NSString *)userName credentialID:(NSData *)credentialID
                                        userHandle:(NSData *)userHandle recordIdentifier:(nullable NSString *)recordIdentifier;
@property (nonatomic, copy, readonly) NSString *relyingPartyIdentifier, *userName;
@property (nonatomic, copy, readonly) NSData *credentialID, *userHandle;
@end
@interface ASOneTimeCodeCredentialIdentity : NSObject <NSCopying, NSSecureCoding, ASCredentialIdentity>
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)serviceIdentifier label:(NSString *)label
                         recordIdentifier:(nullable NSString *)recordIdentifier;
@property (nonatomic, copy, readonly) NSString *label;
@end
@interface ASCredentialIdentityStoreState : NSObject
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly) BOOL supportsIncrementalUpdates;
@end
@interface ASCredentialIdentityStore : NSObject
@property (class, nonatomic, readonly) ASCredentialIdentityStore *sharedStore NS_SWIFT_NAME(shared);
- (void)getCredentialIdentityStoreStateWithCompletion:(void (^)(ASCredentialIdentityStoreState *state))completion;
- (void)getCredentialIdentitiesForService:(nullable ASCredentialServiceIdentifier *)serviceIdentifier
                  credentialIdentityTypes:(ASCredentialIdentityTypes)credentialIdentityTypes
                        completionHandler:(void (^)(NSArray<id<ASCredentialIdentity>> *))completion;
- (void)saveCredentialIdentities:(NSArray<ASPasswordCredentialIdentity *> *)identities
                      completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion;
- (void)removeCredentialIdentities:(NSArray<ASPasswordCredentialIdentity *> *)identities
                        completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion;
- (void)replaceCredentialIdentitiesWithIdentities:(NSArray<ASPasswordCredentialIdentity *> *)identities
                                       completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion;
- (void)saveCredentialIdentityEntries:(NSArray<id<ASCredentialIdentity>> *)identities
                           completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion;
- (void)removeCredentialIdentityEntries:(NSArray<id<ASCredentialIdentity>> *)identities
                             completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion;
- (void)replaceCredentialIdentityEntries:(NSArray<id<ASCredentialIdentity>> *)identities
                              completion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion;
- (void)removeAllCredentialIdentitiesWithCompletion:(nullable void (^)(BOOL success, NSError *_Nullable error))completion;
@end
@interface ASSettingsHelper : NSObject
+ (void)openCredentialProviderAppSettingsWithCompletionHandler:(nullable void (^)(NSError *_Nullable error))completion;
+ (void)openVerificationCodeAppSettingsWithCompletionHandler:(nullable void (^)(NSError *_Nullable error))completion;
+ (void)requestToTurnOnCredentialProviderExtensionWithCompletionHandler:(void (^)(BOOL appWasEnabledForAutoFill))completion;
@end
NS_ASSUME_NONNULL_END
#endif
