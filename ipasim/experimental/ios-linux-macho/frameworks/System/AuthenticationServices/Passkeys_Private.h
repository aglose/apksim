#pragma once
#import <AuthenticationServices/AuthenticationServices.h>
// Whether one of the requests is for a passkey or a security key. If so it is answered on the main thread: a credential, or an error of
// ASAuthorizationErrorDomain. `silent`: no sheet when there is nothing to choose from. The block that comes back ends it without an answer.
BOOL ApxPasskeyWanted(NSArray<ASAuthorizationRequest *> *requests);
void (^ApxPasskeyPerform(NSArray<ASAuthorizationRequest *> *requests, BOOL silent, void (^done)(id<ASAuthorizationProvider>, id<ASAuthorizationCredential>, NSError *)))(void);
// What a request asks of WebAuthn's extensions, done with a credential of the store. They answer whether the credential has changed.
BOOL ApxPasskeyExtendNew(NSMutableDictionary *credential, ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest *r,
                         ASAuthorizationPublicKeyCredentialLargeBlobRegistrationOutput *__strong *blob, ASAuthorizationPublicKeyCredentialPRFRegistrationOutput *__strong *prf);
BOOL ApxPasskeyExtend(NSMutableDictionary *credential, ASAuthorizationPlatformPublicKeyCredentialAssertionRequest *r,
                      ASAuthorizationPublicKeyCredentialLargeBlobAssertionOutput *__strong *blob, ASAuthorizationPublicKeyCredentialPRFAssertionOutput *__strong *prf);
