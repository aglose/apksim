// The values of a password manager's extension, single sign-on without anybody who would do it, and a browser's questions.
#import <AuthenticationServices/AuthenticationServices.h>
#import "ApxSystem_Private.h"

NSErrorDomain const ASExtensionErrorDomain = @"ASExtensionErrorDomain";

// ---- Requests ----
#define REQUEST(Class, Identity, kind)                                                                              \
  @implementation Class {                                                                                          \
    Identity *_identity;                                                                                           \
  }                                                                                                                \
  +(BOOL)supportsSecureCoding { return YES; }                                                                      \
  -(instancetype)initWithCredentialIdentity : (Identity *)identity {                                               \
    if ((self = [super init])) _identity = [identity copy];                                                        \
    return self;                                                                                                   \
  }                                                                                                                \
  -(instancetype)initWithCoder : (NSCoder *)c { return [self initWithCredentialIdentity:[c decodeObjectOfClass:[Identity class] forKey:@"identity"]]; } \
  -(void)encodeWithCoder : (NSCoder *)c { [c encodeObject:_identity forKey:@"identity"]; }                         \
  -(id)copyWithZone : (NSZone *)zone { return self; }                                                              \
  -(ASCredentialRequestType)type { return kind; }                                                                  \
  -(id<ASCredentialIdentity>)credentialIdentity { return (id)_identity; }                                          \
  @end
REQUEST(ASPasswordCredentialRequest, ASPasswordCredentialIdentity, ASCredentialRequestTypePassword)
REQUEST(ASOneTimeCodeCredentialRequest, ASOneTimeCodeCredentialIdentity, ASCredentialRequestTypeOneTimeCode)
@implementation ASPasskeyCredentialRequest {
  ASPasskeyCredentialIdentity *_identity;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)requestWithCredentialIdentity:(ASPasskeyCredentialIdentity *)identity clientDataHash:(NSData *)hash
                   userVerificationPreference:(NSString *)preference supportedAlgorithms:(NSArray<NSNumber *> *)algorithms {
  return [[self alloc] initWithCredentialIdentity:identity clientDataHash:hash userVerificationPreference:preference supportedAlgorithms:algorithms];
}
- (instancetype)initWithCredentialIdentity:(ASPasskeyCredentialIdentity *)identity clientDataHash:(NSData *)hash userVerificationPreference:(NSString *)preference
                       supportedAlgorithms:(NSArray<NSNumber *> *)algorithms {
  if (!(self = [super init])) return nil;
  _identity = [identity copy], _clientDataHash = [hash copy], _supportedAlgorithms = [algorithms copy], _userVerificationPreference = [preference copy];
  return self;
}
- (instancetype)initWithCredentialIdentity:(ASPasskeyCredentialIdentity *)identity clientDataHash:(NSData *)hash userVerificationPreference:(NSString *)preference
                       supportedAlgorithms:(NSArray<NSNumber *> *)algorithms assertionExtensionInput:(ASPasskeyAssertionCredentialExtensionInput *)input {
  if ((self = [self initWithCredentialIdentity:identity clientDataHash:hash userVerificationPreference:preference supportedAlgorithms:algorithms])) _assertionExtensionInput = [input copy];
  return self;
}
- (instancetype)initWithCredentialIdentity:(ASPasskeyCredentialIdentity *)identity clientDataHash:(NSData *)hash userVerificationPreference:(NSString *)preference
                       supportedAlgorithms:(NSArray<NSNumber *> *)algorithms registrationExtensionInput:(ASPasskeyRegistrationCredentialExtensionInput *)input {
  if ((self = [self initWithCredentialIdentity:identity clientDataHash:hash userVerificationPreference:preference supportedAlgorithms:algorithms])) _registrationExtensionInput = [input copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  id algorithms = [c decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSNumber class], nil] forKey:@"algorithms"];
  self = [self initWithCredentialIdentity:[c decodeObjectOfClass:[ASPasskeyCredentialIdentity class] forKey:@"identity"]
                           clientDataHash:[c decodeObjectOfClass:[NSData class] forKey:@"hash"]
               userVerificationPreference:[c decodeObjectOfClass:[NSString class] forKey:@"preference"]
                      supportedAlgorithms:[algorithms isKindOfClass:[NSArray class]] ? algorithms : @[]];
  if (!self) return nil;
  _assertionExtensionInput = [c decodeObjectOfClass:[ASPasskeyAssertionCredentialExtensionInput class] forKey:@"assertion"];
  _registrationExtensionInput = [c decodeObjectOfClass:[ASPasskeyRegistrationCredentialExtensionInput class] forKey:@"registration"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_identity forKey:@"identity"];
  [c encodeObject:_clientDataHash forKey:@"hash"];
  [c encodeObject:_userVerificationPreference forKey:@"preference"];
  [c encodeObject:_supportedAlgorithms forKey:@"algorithms"];
  [c encodeObject:_assertionExtensionInput forKey:@"assertion"];
  [c encodeObject:_registrationExtensionInput forKey:@"registration"];
}
- (id)copyWithZone:(NSZone *)zone {
  ASPasskeyCredentialRequest *r = [ASPasskeyCredentialRequest requestWithCredentialIdentity:_identity clientDataHash:_clientDataHash
                                                                 userVerificationPreference:_userVerificationPreference supportedAlgorithms:_supportedAlgorithms];
  r->_assertionExtensionInput = _assertionExtensionInput, r->_registrationExtensionInput = _registrationExtensionInput;
  return r;
}
// UNDOCUMENTED: how one that an extension makes itself tells the two apart. An account to be made has no credential yet.
- (ASCredentialRequestType)type {
  if (_registrationExtensionInput) return ASCredentialRequestTypePasskeyRegistration;
  return _identity.credentialID.length || _assertionExtensionInput ? ASCredentialRequestTypePasskeyAssertion : ASCredentialRequestTypePasskeyRegistration;
}
- (id<ASCredentialIdentity>)credentialIdentity { return (id)_identity; }
@end
@implementation ASPasskeyCredentialRequestParameters
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

// ---- Passwords ----
static NSString *text(NSCoder *c, NSString *key) { return [c decodeObjectOfClass:[NSString class] forKey:key]; }
ASGeneratedPasswordKind const ASGeneratedPasswordKindAlphanumeric = @"alphanumeric", ASGeneratedPasswordKindPassphrase = @"passphrase", ASGeneratedPasswordKindStrong = @"strong";  // UNDOCUMENTED: the strings
@implementation ASGeneratedPassword
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithKind:(ASGeneratedPasswordKind)kind value:(NSString *)value {
  if ((self = [super init])) _kind = [kind copy], _value = [value copy];
  return self;
}
- (NSString *)localizedName {  // UNDOCUMENTED: the words
  return [_kind isEqual:ASGeneratedPasswordKindStrong] ? @"Strong Password" : [_kind isEqual:ASGeneratedPasswordKindAlphanumeric] ? @"Without Special Characters"
         : [_kind isEqual:ASGeneratedPasswordKindPassphrase] ? @"Passphrase" : @"Password";
}
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithKind:text(c, @"kind") ?: @"" value:text(c, @"value") ?: @""]; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_kind forKey:@"kind"];
  [c encodeObject:_value forKey:@"value"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)hash { return _value.hash; }
- (BOOL)isEqual:(ASGeneratedPassword *)o { return [o isKindOfClass:[ASGeneratedPassword class]] && [o.kind isEqual:_kind] && [o.value isEqual:_value]; }
@end
@implementation ASGeneratePasswordsRequest
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)service passwordFieldPasswordRules:(NSString *)rules confirmPasswordFieldPasswordRules:(NSString *)confirm
                  passwordRulesFromQuirks:(NSString *)quirks {
  if ((self = [super init])) _serviceIdentifier = [service copy], _passwordFieldPasswordRules = [rules copy], _confirmPasswordFieldPasswordRules = [confirm copy], _passwordRulesFromQuirks = [quirks copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithServiceIdentifier:[c decodeObjectOfClass:[ASCredentialServiceIdentifier class] forKey:@"service"] passwordFieldPasswordRules:text(c, @"rules")
       confirmPasswordFieldPasswordRules:text(c, @"confirm") passwordRulesFromQuirks:text(c, @"quirks")];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_serviceIdentifier forKey:@"service"];
  [c encodeObject:_passwordFieldPasswordRules forKey:@"rules"];
  [c encodeObject:_confirmPasswordFieldPasswordRules forKey:@"confirm"];
  [c encodeObject:_passwordRulesFromQuirks forKey:@"quirks"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation ASSavePasswordRequest
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)service credential:(ASPasswordCredential *)credential title:(NSString *)title sessionID:(NSString *)session
                                    event:(ASSavePasswordRequestEvent)event passwordKind:(ASGeneratedPasswordKind)kind {
  if (!(self = [super init])) return nil;
  _serviceIdentifier = [service copy], _credential = credential, _title = [title copy], _sessionID = [session copy], _event = event, _passwordKind = [kind copy];
  return self;
}
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)service credential:(ASPasswordCredential *)credential title:(NSString *)title sessionID:(NSString *)session
                                    event:(ASSavePasswordRequestEvent)event {
  return [self initWithServiceIdentifier:service credential:credential title:title sessionID:session event:event passwordKind:nil];
}
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)service credential:(ASPasswordCredential *)credential sessionID:(NSString *)session
                                    event:(ASSavePasswordRequestEvent)event passwordKind:(ASGeneratedPasswordKind)kind {
  return [self initWithServiceIdentifier:service credential:credential title:nil sessionID:session event:event passwordKind:kind];
}
- (instancetype)initWithServiceIdentifier:(ASCredentialServiceIdentifier *)service credential:(ASPasswordCredential *)credential sessionID:(NSString *)session event:(ASSavePasswordRequestEvent)event {
  return [self initWithServiceIdentifier:service credential:credential title:nil sessionID:session event:event passwordKind:nil];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithServiceIdentifier:[c decodeObjectOfClass:[ASCredentialServiceIdentifier class] forKey:@"service"]
                              credential:[ASPasswordCredential credentialWithUser:text(c, @"user") ?: @"" password:text(c, @"password") ?: @""]
                                   title:text(c, @"title") sessionID:text(c, @"session") ?: @"" event:[c decodeIntegerForKey:@"event"] passwordKind:text(c, @"kind")];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_serviceIdentifier forKey:@"service"];
  [c encodeObject:_credential.user forKey:@"user"];
  [c encodeObject:_credential.password forKey:@"password"];
  [c encodeObject:_title forKey:@"title"];
  [c encodeObject:_sessionID forKey:@"session"];
  [c encodeInteger:_event forKey:@"event"];
  [c encodeObject:_passwordKind forKey:@"kind"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

// ---- Answers ----
@implementation ASPasskeyAssertionCredential
- (instancetype)initWithUserHandle:(NSData *)user relyingParty:(NSString *)party signature:(NSData *)signature clientDataHash:(NSData *)hash
                 authenticatorData:(NSData *)data credentialID:(NSData *)credential {
  if (!(self = [super init])) return nil;
  _userHandle = [user copy], _relyingParty = [party copy], _signature = [signature copy], _clientDataHash = [hash copy];
  _authenticatorData = [data copy], _credentialID = [credential copy];
  return self;
}
- (instancetype)initWithUserHandle:(NSData *)user relyingParty:(NSString *)party signature:(NSData *)signature clientDataHash:(NSData *)hash
                 authenticatorData:(NSData *)data credentialID:(NSData *)credential extensionOutput:(ASPasskeyAssertionCredentialExtensionOutput *)output {
  if ((self = [self initWithUserHandle:user relyingParty:party signature:signature clientDataHash:hash authenticatorData:data credentialID:credential])) _extensionOutput = [output copy];
  return self;
}
+ (instancetype)credentialWithUserHandle:(NSData *)user relyingParty:(NSString *)party signature:(NSData *)signature clientDataHash:(NSData *)hash
                       authenticatorData:(NSData *)data credentialID:(NSData *)credential {
  return [[self alloc] initWithUserHandle:user relyingParty:party signature:signature clientDataHash:hash authenticatorData:data credentialID:credential];
}
@end
@implementation ASPasskeyRegistrationCredential
- (instancetype)initWithRelyingParty:(NSString *)party clientDataHash:(NSData *)hash credentialID:(NSData *)credential attestationObject:(NSData *)attestation {
  if ((self = [super init])) _relyingParty = [party copy], _clientDataHash = [hash copy], _credentialID = [credential copy], _attestationObject = [attestation copy];
  return self;
}
- (instancetype)initWithRelyingParty:(NSString *)party clientDataHash:(NSData *)hash credentialID:(NSData *)credential attestationObject:(NSData *)attestation
                     extensionOutput:(ASPasskeyRegistrationCredentialExtensionOutput *)output {
  if ((self = [self initWithRelyingParty:party clientDataHash:hash credentialID:credential attestationObject:attestation])) _extensionOutput = [output copy];
  return self;
}
+ (instancetype)credentialWithRelyingParty:(NSString *)party clientDataHash:(NSData *)hash credentialID:(NSData *)credential attestationObject:(NSData *)attestation {
  return [[self alloc] initWithRelyingParty:party clientDataHash:hash credentialID:credential attestationObject:attestation];
}
@end
@implementation ASOneTimeCodeCredential
- (instancetype)initWithCode:(NSString *)code {
  if ((self = [super init])) _code = [code copy];
  return self;
}
@end

// ---- The extension ----
@implementation ASCredentialProviderExtensionContext
- (void)_apxAnswer:(void (^)(BOOL))completion {
  apx_gap("AuthenticationServices: the answer of a credential provider goes nowhere, as no keyboard asked");
  if (completion) ApxOnMain(^{ completion(YES); });  // "expired": nobody took it
}
- (void)completeRequestWithSelectedCredential:(ASPasswordCredential *)c completionHandler:(void (^)(BOOL))done { [self _apxAnswer:done]; }
- (void)completeAssertionRequestWithSelectedPasskeyCredential:(ASPasskeyAssertionCredential *)c completionHandler:(void (^)(BOOL))done { [self _apxAnswer:done]; }
- (void)completeRegistrationRequestWithSelectedPasskeyCredential:(ASPasskeyRegistrationCredential *)c completionHandler:(void (^)(BOOL))done { [self _apxAnswer:done]; }
- (void)completeOneTimeCodeRequestWithSelectedCredential:(ASOneTimeCodeCredential *)c completionHandler:(void (^)(BOOL))done { [self _apxAnswer:done]; }
- (void)completeRequestWithTextToInsert:(NSString *)text completionHandler:(void (^)(BOOL))done { [self _apxAnswer:done]; }
- (void)completeGeneratePasswordRequestWithResults:(NSArray<ASGeneratedPassword *> *)results completionHandler:(void (^)(BOOL))done { [self _apxAnswer:done]; }
- (void)completeSavePasswordRequestWithCompletionHandler:(void (^)(BOOL))done { [self _apxAnswer:done]; }
- (void)completeExtensionConfigurationRequest { [self _apxAnswer:nil]; }
- (void)cancelRequestWithError:(NSError *)error { [self _apxAnswer:nil]; }
@end
// Each method is for a subclass to take over: those that must answer without showing anything say that they need the user, the rest do nothing.
@implementation ASCredentialProviderViewController {
  ASCredentialProviderExtensionContext *_context;
}
- (ASCredentialProviderExtensionContext *)extensionContext { return _context ?: (_context = [ASCredentialProviderExtensionContext new]); }
- (void)_apxNeedsUser {
  [self.extensionContext cancelRequestWithError:[NSError errorWithDomain:ASExtensionErrorDomain code:ASExtensionErrorCodeUserInteractionRequired userInfo:nil]];
}
- (void)prepareCredentialListForServiceIdentifiers:(NSArray *)services {}
- (void)prepareCredentialListForServiceIdentifiers:(NSArray *)services requestParameters:(ASPasskeyCredentialRequestParameters *)parameters {}
- (void)prepareOneTimeCodeCredentialListForServiceIdentifiers:(NSArray *)services {}
- (void)provideCredentialWithoutUserInteractionForIdentity:(ASPasswordCredentialIdentity *)identity { [self _apxNeedsUser]; }
- (void)provideCredentialWithoutUserInteractionForRequest:(id<ASCredentialRequest>)request {
  if (request.type == ASCredentialRequestTypePassword) [self provideCredentialWithoutUserInteractionForIdentity:(id)request.credentialIdentity];  // as it was before there were requests
  else [self _apxNeedsUser];
}
- (void)prepareInterfaceToProvideCredentialForIdentity:(ASPasswordCredentialIdentity *)identity {}
- (void)prepareInterfaceToProvideCredentialForRequest:(id<ASCredentialRequest>)request {
  if (request.type == ASCredentialRequestTypePassword) [self prepareInterfaceToProvideCredentialForIdentity:(id)request.credentialIdentity];
}
- (void)prepareInterfaceForExtensionConfiguration {}
- (void)prepareInterfaceForPasskeyRegistration:(id<ASCredentialRequest>)request {}
- (void)performPasskeyRegistrationWithoutUserInteractionIfPossible:(ASPasskeyCredentialRequest *)request { [self _apxNeedsUser]; }
- (void)prepareInterfaceForUserChoosingTextToInsert {}
- (void)performGeneratePasswordsRequestWithoutUserInteraction:(ASGeneratePasswordsRequest *)request { [self _apxNeedsUser]; }
- (void)performSavePasswordRequestWithoutUserInteractionIfPossible:(ASSavePasswordRequest *)request { [self _apxNeedsUser]; }
- (void)prepareInterfaceForGeneratePasswordsRequest:(ASGeneratePasswordsRequest *)request {}
- (void)prepareInterfaceForSavePasswordRequest:(ASSavePasswordRequest *)request {}
- (void)reportUnknownPublicKeyCredentialForRelyingParty:(NSString *)party credentialID:(NSData *)credential {}
- (void)reportPublicKeyCredentialUpdateForRelyingParty:(NSString *)party userHandle:(NSData *)user newName:(NSString *)name {}
- (void)reportAllAcceptedPublicKeyCredentialsForRelyingParty:(NSString *)party userHandle:(NSData *)user acceptedCredentialIDs:(NSArray *)credentials {}
- (void)reportUnusedPasswordCredentialForDomain:(NSString *)domain userName:(NSString *)user {}
@end

// ---- Single sign-on ----
@implementation ASAuthorizationSingleSignOnRequest
- (instancetype)init {
  if ((self = [super init])) _authorizationOptions = @[], _userInterfaceEnabled = YES;
  return self;
}
@end
@implementation ASAuthorizationSingleSignOnProvider
+ (instancetype)authorizationProviderWithIdentityProviderURL:(NSURL *)url {
  ASAuthorizationSingleSignOnProvider *p = [self new];
  p->_url = [url copy];
  return p;
}
- (ASAuthorizationSingleSignOnRequest *)createRequest { return [ASAuthorizationSingleSignOnRequest new]; }
- (BOOL)canPerformAuthorization { return NO; }  // nobody manages this device
@end
@implementation ASAuthorizationSingleSignOnCredential
@end

// ---- For a browser ----
@implementation ASAuthorizationWebBrowserPublicKeyCredentialManager
+ (BOOL)isDeviceConfiguredForPasskeys { return YES; }
- (ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState)authorizationStateForPlatformCredentials {
  NSInteger a = ApxPermission(@"passkeys");
  return a > 0 ? ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateAuthorized
         : a   ? ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateDenied
               : ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateNotDetermined;
}
- (void)requestAuthorizationForPublicKeyCredentials:(void (^)(ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState))completion {
  ApxPermissionAskSimple(@"passkeys", nil, @"Use Your Passkeys", ^(NSInteger answer) { completion(self.authorizationStateForPlatformCredentials); });
}
@end
@implementation ASWebAuthenticationSessionRequest
- (void)cancelWithError:(NSError *)error {
  id<ASWebAuthenticationSessionRequestDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(authenticationSessionRequest:didCancelWithError:)]) [d authenticationSessionRequest:self didCancelWithError:error];
}
- (void)completeWithCallbackURL:(NSURL *)url {
  id<ASWebAuthenticationSessionRequestDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(authenticationSessionRequest:didCompleteWithCallbackURL:)]) [d authenticationSessionRequest:self didCompleteWithCallbackURL:url];
}
@end
@implementation ASWebAuthenticationSessionWebBrowserSessionManager
+ (ASWebAuthenticationSessionWebBrowserSessionManager *)sharedManager {
  static ASWebAuthenticationSessionWebBrowserSessionManager *manager;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ manager = [self new]; });
  return manager;
}
- (BOOL)wasLaunchedByAuthenticationServices { return NO; }
@end
