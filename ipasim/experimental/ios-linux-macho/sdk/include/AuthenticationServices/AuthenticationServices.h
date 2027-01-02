#pragma once
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
typedef UIWindow *ASPresentationAnchor;
FOUNDATION_EXPORT NSErrorDomain const ASWebAuthenticationSessionErrorDomain, ASAuthorizationErrorDomain;
typedef NS_ERROR_ENUM(ASWebAuthenticationSessionErrorDomain, ASWebAuthenticationSessionErrorCode) {
  ASWebAuthenticationSessionErrorCodeCanceledLogin = 1, ASWebAuthenticationSessionErrorCodePresentationContextNotProvided,
  ASWebAuthenticationSessionErrorCodePresentationContextInvalid
};
typedef NS_ERROR_ENUM(ASAuthorizationErrorDomain, ASAuthorizationError) {
  ASAuthorizationErrorUnknown = 1000, ASAuthorizationErrorCanceled, ASAuthorizationErrorInvalidResponse,
  ASAuthorizationErrorNotHandled, ASAuthorizationErrorFailed, ASAuthorizationErrorNotInteractive,
  ASAuthorizationErrorMatchedExcludedCredential
};
@class ASWebAuthenticationSession;
NS_SWIFT_NAME(ASWebAuthenticationSession.Callback)
@interface ASWebAuthenticationSessionCallback : NSObject
+ (instancetype)callbackWithCustomScheme:(NSString *)scheme;
+ (instancetype)callbackWithHTTPSHost:(NSString *)host path:(NSString *)path;
- (BOOL)matchesURL:(NSURL *)url;
@end
@protocol ASWebAuthenticationPresentationContextProviding <NSObject>
- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session;
@end
typedef void (^ASWebAuthenticationSessionCompletionHandler)(NSURL *_Nullable, NSError *_Nullable);
@interface ASWebAuthenticationSession : NSObject
- (instancetype)initWithURL:(NSURL *)URL callbackURLScheme:(nullable NSString *)scheme
          completionHandler:(ASWebAuthenticationSessionCompletionHandler)handler;
- (instancetype)initWithURL:(NSURL *)URL callback:(ASWebAuthenticationSessionCallback *)callback
          completionHandler:(ASWebAuthenticationSessionCompletionHandler)handler;
@property (nullable, weak) id<ASWebAuthenticationPresentationContextProviding> presentationContextProvider;
@property (nullable, copy) NSDictionary<NSString *, NSString *> *additionalHeaderFields;
@property BOOL prefersEphemeralWebBrowserSession;
@property (readonly) BOOL canStart;
- (BOOL)start;
- (void)cancel;
@end
@protocol ASAuthorizationCredential <NSObject>
@end
@interface ASPasswordCredential : NSObject <ASAuthorizationCredential>
@property (readonly, copy) NSString *user, *password;
- (instancetype)initWithUser:(NSString *)user password:(NSString *)password;
+ (instancetype)credentialWithUser:(NSString *)user password:(NSString *)password;
@end
@protocol ASAuthorizationProvider <NSObject>
@end
@interface ASAuthorizationRequest : NSObject @end
typedef NSString *ASAuthorizationScope NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(ASAuthorization.Scope);
typedef NSString *ASAuthorizationOpenIDOperation NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(ASAuthorization.OpenIDOperation);
FOUNDATION_EXPORT ASAuthorizationScope const ASAuthorizationScopeFullName, ASAuthorizationScopeEmail;
FOUNDATION_EXPORT ASAuthorizationOpenIDOperation const ASAuthorizationOperationImplicit, ASAuthorizationOperationLogin,
    ASAuthorizationOperationRefresh, ASAuthorizationOperationLogout;
@interface ASAuthorization : NSObject  // of passkeys and security keys: no other provider here gives a credential
@property (readonly, strong) id<ASAuthorizationProvider> provider;
@property (readonly, strong) id<ASAuthorizationCredential> credential;
@end
@interface ASAuthorizationOpenIDRequest : ASAuthorizationRequest
@property (nullable, copy) NSArray<ASAuthorizationScope> *requestedScopes;
@property (nullable, copy) NSString *state, *nonce;
@property (copy) ASAuthorizationOpenIDOperation requestedOperation;
@end
@interface ASAuthorizationAppleIDRequest : ASAuthorizationOpenIDRequest
@property (nullable, copy) NSString *user;
@end
typedef NS_ENUM(NSInteger, ASUserDetectionStatus) {
  ASUserDetectionStatusUnsupported, ASUserDetectionStatusUnknown, ASUserDetectionStatusLikelyReal
};
@interface ASAuthorizationAppleIDCredential : NSObject <ASAuthorizationCredential>  // never made
@property (readonly, copy) NSString *user;
@property (nullable, readonly, copy) NSString *state, *email;
@property (readonly, copy) NSArray<ASAuthorizationScope> *authorizedScopes;
@property (nullable, readonly, copy) NSData *authorizationCode, *identityToken;
@property (nullable, readonly, copy) NSPersonNameComponents *fullName;
@property (readonly) ASUserDetectionStatus realUserStatus;
@end
typedef NS_ENUM(NSInteger, ASAuthorizationAppleIDProviderCredentialState) {
  ASAuthorizationAppleIDProviderCredentialRevoked, ASAuthorizationAppleIDProviderCredentialAuthorized,
  ASAuthorizationAppleIDProviderCredentialNotFound, ASAuthorizationAppleIDProviderCredentialTransferred
} NS_SWIFT_NAME(ASAuthorizationAppleIDProvider.CredentialState);
FOUNDATION_EXPORT NSNotificationName const ASAuthorizationAppleIDProviderCredentialRevokedNotification;
@interface ASAuthorizationAppleIDProvider : NSObject <ASAuthorizationProvider>
- (ASAuthorizationAppleIDRequest *)createRequest;
- (void)getCredentialStateForUserID:(NSString *)userID
                         completion:(void (^)(ASAuthorizationAppleIDProviderCredentialState state, NSError *_Nullable error))completion;
@end
typedef NS_ENUM(NSInteger, ASAuthorizationAppleIDButtonType) {
  ASAuthorizationAppleIDButtonTypeSignIn, ASAuthorizationAppleIDButtonTypeContinue, ASAuthorizationAppleIDButtonTypeSignUp,
  ASAuthorizationAppleIDButtonTypeDefault = ASAuthorizationAppleIDButtonTypeSignIn
} NS_SWIFT_NAME(ASAuthorizationAppleIDButton.ButtonType);
typedef NS_ENUM(NSInteger, ASAuthorizationAppleIDButtonStyle) {
  ASAuthorizationAppleIDButtonStyleWhite, ASAuthorizationAppleIDButtonStyleWhiteOutline, ASAuthorizationAppleIDButtonStyleBlack
} NS_SWIFT_NAME(ASAuthorizationAppleIDButton.Style);
@interface ASAuthorizationAppleIDButton : UIControl
@property (nonatomic) CGFloat cornerRadius;
+ (instancetype)buttonWithType:(ASAuthorizationAppleIDButtonType)type style:(ASAuthorizationAppleIDButtonStyle)style;
- (instancetype)initWithAuthorizationButtonType:(ASAuthorizationAppleIDButtonType)type
                       authorizationButtonStyle:(ASAuthorizationAppleIDButtonStyle)style NS_DESIGNATED_INITIALIZER;
@end
@interface ASAuthorizationPasswordRequest : ASAuthorizationRequest @end
@interface ASAuthorizationPasswordProvider : NSObject <ASAuthorizationProvider>
- (ASAuthorizationPasswordRequest *)createRequest;
@end
@class ASAuthorizationController;
@protocol ASAuthorizationControllerDelegate <NSObject>
@optional
- (void)authorizationController:(ASAuthorizationController *)controller didCompleteWithAuthorization:(ASAuthorization *)authorization
    NS_SWIFT_NAME(authorizationController(controller:didCompleteWithAuthorization:));
- (void)authorizationController:(ASAuthorizationController *)controller didCompleteWithError:(NSError *)error
    NS_SWIFT_NAME(authorizationController(controller:didCompleteWithError:));
@end
typedef NS_OPTIONS(NSUInteger, ASAuthorizationControllerRequestOptions) {
  ASAuthorizationControllerRequestOptionPreferImmediatelyAvailableCredentials = 1 << 0
} NS_SWIFT_NAME(ASAuthorizationController.RequestOptions);
@protocol ASAuthorizationControllerPresentationContextProviding <NSObject>
- (ASPresentationAnchor)presentationAnchorForAuthorizationController:(ASAuthorizationController *)controller;
@end
@interface ASAuthorizationController : NSObject
@property (readonly, copy) NSArray<ASAuthorizationRequest *> *authorizationRequests;
@property (weak, nullable) id<ASAuthorizationControllerDelegate> delegate;
@property (weak, nullable) id<ASAuthorizationControllerPresentationContextProviding> presentationContextProvider;
- (instancetype)initWithAuthorizationRequests:(NSArray<ASAuthorizationRequest *> *)requests;
- (void)performRequests;
- (void)performRequestsWithOptions:(ASAuthorizationControllerRequestOptions)options;
- (void)performAutoFillAssistedRequests;
- (void)cancel;
@end
NS_ASSUME_NONNULL_END
#import <AuthenticationServices/ASPublicKeyCredential.h>
#import <AuthenticationServices/ASCredentialIdentityStore.h>
