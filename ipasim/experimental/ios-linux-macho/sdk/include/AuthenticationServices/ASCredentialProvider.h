// What a password manager's extension implements and answers with, single sign-on, and what a browser asks. ASPublicKeyCredential.h imports it.
// No keyboard here starts such an extension. UNDOCUMENTED: the numbers of the enums, in the order of the documentation.
#ifndef APX_AS_CREDENTIAL_PROVIDER_H
#define APX_AS_CREDENTIAL_PROVIDER_H
#import <AuthenticationServices/ASPublicKeyCredential.h>
#import <AuthenticationServices/ASCredentialIdentityStore.h>
#import <Foundation/NSExtension.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const ASExtensionErrorDomain;
typedef NS_ERROR_ENUM(ASExtensionErrorDomain, ASExtensionErrorCode) {
  ASExtensionErrorCodeFailed, ASExtensionErrorCodeUserCanceled, ASExtensionErrorCodeUserInteractionRequired = 100,
  ASExtensionErrorCodeCredentialIdentityNotFound, ASExtensionErrorCodeMatchedExcludedCredential
};

// ---- Requests ----
typedef NS_ENUM(NSInteger, ASCredentialRequestType) {
  ASCredentialRequestTypePassword, ASCredentialRequestTypePasskeyAssertion, ASCredentialRequestTypePasskeyRegistration, ASCredentialRequestTypeOneTimeCode
};
@protocol ASCredentialRequest <NSObject, NSSecureCoding, NSCopying>
@property (nonatomic, readonly) ASCredentialRequestType type;
@property (nonatomic, readonly) id<ASCredentialIdentity> credentialIdentity;
@end
@interface ASPasswordCredentialRequest : NSObject <ASCredentialRequest>
- (instancetype)initWithCredentialIdentity:(ASPasswordCredentialIdentity *)credentialIdentity;
@end
@interface ASOneTimeCodeCredentialRequest : NSObject <ASCredentialRequest>
- (instancetype)initWithCredentialIdentity:(ASOneTimeCodeCredentialIdentity *)credentialIdentity;
@end
@interface ASPasskeyCredentialRequest : NSObject <ASCredentialRequest>
+ (instancetype)requestWithCredentialIdentity:(ASPasskeyCredentialIdentity *)credentialIdentity clientDataHash:(NSData *)clientDataHash
    userVerificationPreference:(ASAuthorizationPublicKeyCredentialUserVerificationPreference)userVerificationPreference
    supportedAlgorithms:(NSArray<NSNumber *> *)supportedAlgorithms;
- (instancetype)initWithCredentialIdentity:(ASPasskeyCredentialIdentity *)credentialIdentity clientDataHash:(NSData *)clientDataHash
    userVerificationPreference:(ASAuthorizationPublicKeyCredentialUserVerificationPreference)userVerificationPreference
    supportedAlgorithms:(NSArray<NSNumber *> *)supportedAlgorithms;
- (instancetype)initWithCredentialIdentity:(ASPasskeyCredentialIdentity *)credentialIdentity clientDataHash:(NSData *)clientDataHash
    userVerificationPreference:(ASAuthorizationPublicKeyCredentialUserVerificationPreference)userVerificationPreference
    supportedAlgorithms:(NSArray<NSNumber *> *)supportedAlgorithms assertionExtensionInput:(nullable ASPasskeyAssertionCredentialExtensionInput *)assertionExtensionInput;
- (instancetype)initWithCredentialIdentity:(ASPasskeyCredentialIdentity *)credentialIdentity clientDataHash:(NSData *)clientDataHash
    userVerificationPreference:(ASAuthorizationPublicKeyCredentialUserVerificationPreference)userVerificationPreference
    supportedAlgorithms:(NSArray<NSNumber *> *)supportedAlgorithms registrationExtensionInput:(nullable ASPasskeyRegistrationCredentialExtensionInput *)registrationExtensionInput;
@property (nonatomic, readonly, nullable) ASPasskeyAssertionCredentialExtensionInput *assertionExtensionInput;
@property (nonatomic, readonly, nullable) ASPasskeyRegistrationCredentialExtensionInput *registrationExtensionInput;
@property (nonatomic, readonly) NSData *clientDataHash;
@property (nonatomic, copy) ASAuthorizationPublicKeyCredentialUserVerificationPreference userVerificationPreference;
@property (nonatomic, readonly) NSArray<NSNumber *> *supportedAlgorithms;
@property (nonatomic, readonly, nullable) NSArray<ASAuthorizationPlatformPublicKeyCredentialDescriptor *> *excludedCredentials;
@end
@interface ASPasskeyCredentialRequestParameters : NSObject <NSCopying>  // never made
@property (nonatomic, copy, readonly) NSString *relyingPartyIdentifier;
@property (nonatomic, copy, readonly) NSData *clientDataHash;
@property (nonatomic, copy, readonly) ASAuthorizationPublicKeyCredentialUserVerificationPreference userVerificationPreference;
@property (nonatomic, copy, readonly) NSArray<NSData *> *allowedCredentials;
@property (nonatomic, readonly, nullable) ASPasskeyAssertionCredentialExtensionInput *extensionInput;
@end

// ---- Passwords: made for a form, and to be kept ----
typedef NSString *ASGeneratedPasswordKind NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(ASGeneratedPassword.Kind);
FOUNDATION_EXPORT ASGeneratedPasswordKind const ASGeneratedPasswordKindAlphanumeric, ASGeneratedPasswordKindPassphrase, ASGeneratedPasswordKindStrong;
@interface ASGeneratedPassword : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithKind:(ASGeneratedPasswordKind)kind value:(NSString *)value;
@property (nonatomic, readonly) ASGeneratedPasswordKind kind;
@property (nonatomic, readonly) NSString *localizedName, *value;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ASGeneratePasswordsRequest : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)serviceIdentifier passwordFieldPasswordRules:(nullable NSString *)passwordFieldPasswordRules
    confirmPasswordFieldPasswordRules:(nullable NSString *)confirmPasswordFieldPasswordRules passwordRulesFromQuirks:(nullable NSString *)passwordRulesFromQuirks;
@property (nonatomic, readonly) ASCredentialServiceIdentifier *serviceIdentifier;
@property (nonatomic, readonly, nullable) NSString *passwordFieldPasswordRules, *confirmPasswordFieldPasswordRules, *passwordRulesFromQuirks;
- (instancetype)init NS_UNAVAILABLE;
@end
typedef NS_ENUM(NSInteger, ASSavePasswordRequestEvent) {
  ASSavePasswordRequestEventUserInitiated, ASSavePasswordRequestEventFormDidDisappear, ASSavePasswordRequestEventGeneratedPasswordFilled
} NS_SWIFT_NAME(ASSavePasswordRequest.Event);
@interface ASSavePasswordRequest : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)serviceIdentifier credential:(ASPasswordCredential *)credential
    sessionID:(NSString *)sessionID event:(ASSavePasswordRequestEvent)event;
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)serviceIdentifier credential:(ASPasswordCredential *)credential
    sessionID:(NSString *)sessionID event:(ASSavePasswordRequestEvent)event passwordKind:(nullable ASGeneratedPasswordKind)passwordKind;
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)serviceIdentifier credential:(ASPasswordCredential *)credential
    title:(nullable NSString *)title sessionID:(NSString *)sessionID event:(ASSavePasswordRequestEvent)event;
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)serviceIdentifier credential:(ASPasswordCredential *)credential
    title:(nullable NSString *)title sessionID:(NSString *)sessionID event:(ASSavePasswordRequestEvent)event passwordKind:(nullable ASGeneratedPasswordKind)passwordKind;
@property (nonatomic, readonly) ASCredentialServiceIdentifier *serviceIdentifier;
@property (nonatomic, readonly) ASPasswordCredential *credential;
@property (nonatomic, readonly, nullable) NSString *title;
@property (nonatomic, readonly) NSString *sessionID;
@property (nonatomic, readonly) ASSavePasswordRequestEvent event;
@property (nonatomic, readonly, nullable) ASGeneratedPasswordKind passwordKind;
- (instancetype)init NS_UNAVAILABLE;
@end

// ---- Answers ----
@interface ASPasskeyAssertionCredential : NSObject <ASAuthorizationCredential>
- (instancetype)initWithUserHandle:(NSData *)userHandle relyingParty:(NSString *)relyingParty signature:(NSData *)signature
    clientDataHash:(NSData *)clientDataHash authenticatorData:(NSData *)authenticatorData credentialID:(NSData *)credentialID;
- (instancetype)initWithUserHandle:(NSData *)userHandle relyingParty:(NSString *)relyingParty signature:(NSData *)signature
    clientDataHash:(NSData *)clientDataHash authenticatorData:(NSData *)authenticatorData credentialID:(NSData *)credentialID
    extensionOutput:(nullable ASPasskeyAssertionCredentialExtensionOutput *)extensionOutput;
+ (instancetype)credentialWithUserHandle:(NSData *)userHandle relyingParty:(NSString *)relyingParty signature:(NSData *)signature
    clientDataHash:(NSData *)clientDataHash authenticatorData:(NSData *)authenticatorData credentialID:(NSData *)credentialID;
@property (nonatomic, copy, nullable) ASPasskeyAssertionCredentialExtensionOutput *extensionOutput;
@property (nonatomic, copy, readonly) NSData *userHandle, *signature, *clientDataHash, *authenticatorData, *credentialID;
@property (nonatomic, copy, readonly) NSString *relyingParty;
@end
@interface ASPasskeyRegistrationCredential : NSObject <ASAuthorizationCredential>
- (instancetype)initWithRelyingParty:(NSString *)relyingParty clientDataHash:(NSData *)clientDataHash credentialID:(NSData *)credentialID
    attestationObject:(NSData *)attestationObject;
- (instancetype)initWithRelyingParty:(NSString *)relyingParty clientDataHash:(NSData *)clientDataHash credentialID:(NSData *)credentialID
    attestationObject:(NSData *)attestationObject extensionOutput:(nullable ASPasskeyRegistrationCredentialExtensionOutput *)extensionOutput;
+ (instancetype)credentialWithRelyingParty:(NSString *)relyingParty clientDataHash:(NSData *)clientDataHash credentialID:(NSData *)credentialID
    attestationObject:(NSData *)attestationObject;
@property (nonatomic, copy, nullable) ASPasskeyRegistrationCredentialExtensionOutput *extensionOutput;
@property (nonatomic, copy, readonly) NSData *clientDataHash, *credentialID, *attestationObject;
@property (nonatomic, copy, readonly) NSString *relyingParty;
@end
@interface ASOneTimeCodeCredential : NSObject <ASAuthorizationCredential>
- (instancetype)initWithCode:(NSString *)code;
@property (nonatomic, copy, readonly) NSString *code;
@end

// ---- The extension ----
@interface ASCredentialProviderExtensionContext : NSExtensionContext
- (void)completeRequestWithSelectedCredential:(ASPasswordCredential *)credential completionHandler:(nullable void (^)(BOOL expired))completionHandler;
- (void)completeAssertionRequestWithSelectedPasskeyCredential:(ASPasskeyAssertionCredential *)credential
    completionHandler:(nullable void (^)(BOOL expired))completionHandler NS_SWIFT_NAME(completeAssertionRequest(using:completionHandler:));
- (void)completeRegistrationRequestWithSelectedPasskeyCredential:(ASPasskeyRegistrationCredential *)credential
    completionHandler:(nullable void (^)(BOOL expired))completionHandler NS_SWIFT_NAME(completeRegistrationRequest(using:completionHandler:));
- (void)completeOneTimeCodeRequestWithSelectedCredential:(ASOneTimeCodeCredential *)credential
    completionHandler:(nullable void (^)(BOOL expired))completionHandler NS_SWIFT_NAME(completeOneTimeCodeRequest(using:completionHandler:));
- (void)completeRequestWithTextToInsert:(NSString *)text completionHandler:(nullable void (^)(BOOL expired))completionHandler;
- (void)completeGeneratePasswordRequestWithResults:(NSArray<ASGeneratedPassword *> *)results completionHandler:(nullable void (^)(BOOL expired))completionHandler
    NS_SWIFT_NAME(completeGeneratePasswordRequest(results:completionHandler:));
- (void)completeSavePasswordRequestWithCompletionHandler:(nullable void (^)(BOOL expired))completionHandler NS_SWIFT_NAME(completeSavePasswordRequest(completionHandler:));
- (void)completeExtensionConfigurationRequest;
- (void)cancelRequestWithError:(NSError *)error;
@end
NS_SWIFT_UI_ACTOR
@interface ASCredentialProviderViewController : UIViewController
@property (nonatomic, readonly, strong) ASCredentialProviderExtensionContext *extensionContext;
- (void)prepareCredentialListForServiceIdentifiers:(NSArray<ASCredentialServiceIdentifier *> *)serviceIdentifiers NS_SWIFT_NAME(prepareCredentialList(for:));
- (void)prepareCredentialListForServiceIdentifiers:(NSArray<ASCredentialServiceIdentifier *> *)serviceIdentifiers
    requestParameters:(ASPasskeyCredentialRequestParameters *)requestParameters NS_SWIFT_NAME(prepareCredentialList(for:requestParameters:));
- (void)prepareOneTimeCodeCredentialListForServiceIdentifiers:(NSArray<ASCredentialServiceIdentifier *> *)serviceIdentifiers
    NS_SWIFT_NAME(prepareOneTimeCodeCredentialList(for:));
- (void)provideCredentialWithoutUserInteractionForIdentity:(ASPasswordCredentialIdentity *)credentialIdentity
    NS_SWIFT_NAME(provideCredentialWithoutUserInteraction(for:));
- (void)provideCredentialWithoutUserInteractionForRequest:(id<ASCredentialRequest>)credentialRequest NS_SWIFT_NAME(provideCredentialWithoutUserInteraction(for:));
- (void)prepareInterfaceToProvideCredentialForIdentity:(ASPasswordCredentialIdentity *)credentialIdentity NS_SWIFT_NAME(prepareInterfaceToProvideCredential(for:));
- (void)prepareInterfaceToProvideCredentialForRequest:(id<ASCredentialRequest>)credentialRequest NS_SWIFT_NAME(prepareInterfaceToProvideCredential(for:));
- (void)prepareInterfaceForExtensionConfiguration;
- (void)prepareInterfaceForPasskeyRegistration:(id<ASCredentialRequest>)registrationRequest NS_SWIFT_NAME(prepareInterface(forPasskeyRegistration:));
- (void)performPasskeyRegistrationWithoutUserInteractionIfPossible:(ASPasskeyCredentialRequest *)registrationRequest;
- (void)prepareInterfaceForUserChoosingTextToInsert;
- (void)performGeneratePasswordsRequestWithoutUserInteraction:(ASGeneratePasswordsRequest *)generatePasswordsRequest
    NS_SWIFT_NAME(performWithoutUserInteraction(generatePasswordsRequest:));
- (void)performSavePasswordRequestWithoutUserInteractionIfPossible:(ASSavePasswordRequest *)savePasswordRequest
    NS_SWIFT_NAME(performWithoutUserInteractionIfPossible(savePasswordRequest:));
- (void)prepareInterfaceForGeneratePasswordsRequest:(ASGeneratePasswordsRequest *)generatePasswordsRequest NS_SWIFT_NAME(prepareInterface(for:));
- (void)prepareInterfaceForSavePasswordRequest:(ASSavePasswordRequest *)savePasswordRequest NS_SWIFT_NAME(prepareInterface(for:));
- (void)reportUnknownPublicKeyCredentialForRelyingParty:(NSString *)relyingParty credentialID:(NSData *)credentialID;
- (void)reportPublicKeyCredentialUpdateForRelyingParty:(NSString *)relyingParty userHandle:(NSData *)userHandle newName:(NSString *)newName;
- (void)reportAllAcceptedPublicKeyCredentialsForRelyingParty:(NSString *)relyingParty userHandle:(NSData *)userHandle
    acceptedCredentialIDs:(NSArray<NSData *> *)acceptedCredentialIDs;
- (void)reportUnusedPasswordCredentialForDomain:(NSString *)domain userName:(NSString *)userName;
@end

// ---- Single sign-on: a company's extension would do it, and there is none ----
@interface ASAuthorizationSingleSignOnRequest : ASAuthorizationOpenIDRequest
@property (nonatomic, copy) NSArray<NSURLQueryItem *> *authorizationOptions;
@property (nonatomic, getter=isUserInterfaceEnabled) BOOL userInterfaceEnabled;
@end
@interface ASAuthorizationSingleSignOnProvider : NSObject <ASAuthorizationProvider>
+ (instancetype)authorizationProviderWithIdentityProviderURL:(NSURL *)url NS_SWIFT_NAME(init(identityProvider:));
- (ASAuthorizationSingleSignOnRequest *)createRequest;
@property (nonatomic, readonly) NSURL *url;
@property (nonatomic, readonly) BOOL canPerformAuthorization;
@end
@interface ASAuthorizationSingleSignOnCredential : NSObject <ASAuthorizationCredential>  // never made
@property (nonatomic, copy, readonly, nullable) NSString *state;
@property (nonatomic, copy, readonly, nullable) NSData *accessToken, *identityToken;
@property (nonatomic, copy, readonly) NSArray<ASAuthorizationScope> *authorizedScopes;
@property (nonatomic, copy, readonly, nullable) NSHTTPURLResponse *authenticatedResponse;
@end

// ---- For a browser ----
typedef NS_ENUM(NSInteger, ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState) {
  ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateAuthorized, ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateDenied,
  ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateNotDetermined
} NS_SWIFT_NAME(ASAuthorizationWebBrowserPublicKeyCredentialManager.AuthorizationState);
@interface ASAuthorizationWebBrowserPublicKeyCredentialManager : NSObject
@property (nonatomic, readonly) ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState authorizationStateForPlatformCredentials;
- (void)requestAuthorizationForPublicKeyCredentials:(void (^)(ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState authorizationState))completionHandler
    NS_SWIFT_ASYNC_NAME(requestAuthorizationForPublicKeyCredentials());
@property (class, nonatomic, readonly) BOOL isDeviceConfiguredForPasskeys;
@end
@class ASWebAuthenticationSessionRequest;
@protocol ASWebAuthenticationSessionRequestDelegate <NSObject>
@optional
- (void)authenticationSessionRequest:(ASWebAuthenticationSessionRequest *)authenticationSessionRequest didCompleteWithCallbackURL:(NSURL *)callbackURL;
- (void)authenticationSessionRequest:(ASWebAuthenticationSessionRequest *)authenticationSessionRequest didCancelWithError:(NSError *)error;
@end
@interface ASWebAuthenticationSessionRequest : NSObject  // never made: sessions show their page themselves
@property (nonatomic, readonly) NSUUID *UUID;
@property (nonatomic, readonly) NSURL *URL;
@property (nonatomic, readonly, nullable) ASWebAuthenticationSessionCallback *callback;
@property (nonatomic, readonly, copy, nullable) NSString *callbackURLScheme;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, NSString *> *additionalHeaderFields;
@property (nonatomic, readonly) BOOL shouldUseEphemeralSession;
@property (nonatomic, weak, nullable) id<ASWebAuthenticationSessionRequestDelegate> delegate;
- (void)cancelWithError:(NSError *)error;
- (void)completeWithCallbackURL:(NSURL *)url;
@end
@protocol ASWebAuthenticationSessionWebBrowserSessionHandling <NSObject>
- (void)beginHandlingWebAuthenticationSessionRequest:(ASWebAuthenticationSessionRequest *)request NS_SWIFT_NAME(begin(_:));
- (void)cancelWebAuthenticationSessionRequest:(ASWebAuthenticationSessionRequest *)request NS_SWIFT_NAME(cancel(_:));
@end
@interface ASWebAuthenticationSessionWebBrowserSessionManager : NSObject
@property (class, nonatomic, readonly) ASWebAuthenticationSessionWebBrowserSessionManager *sharedManager NS_SWIFT_NAME(shared);
@property (nonatomic, strong) id<ASWebAuthenticationSessionWebBrowserSessionHandling> sessionHandler;
@property (nonatomic, readonly) BOOL wasLaunchedByAuthenticationServices;
@end
NS_ASSUME_NONNULL_END
#endif
