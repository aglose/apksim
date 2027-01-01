#ifndef APX_NSURLAUTHENTICATIONCHALLENGE_H
#define APX_NSURLAUTHENTICATIONCHALLENGE_H
#include <Foundation/NSArray.h>
#include <Foundation/NSData.h>
#include <Foundation/NSError.h>
@class NSURLResponse;
#include <Security/Security.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, NSURLCredentialPersistence) {
  NSURLCredentialPersistenceNone,
  NSURLCredentialPersistenceForSession,
  NSURLCredentialPersistencePermanent,
  NSURLCredentialPersistenceSynchronizable
};
@interface NSURLCredential : NSObject <NSSecureCoding, NSCopying>
+ (NSURLCredential *)credentialWithUser:(NSString *)user
                               password:(NSString *)password
                            persistence:(NSURLCredentialPersistence)persistence;
- (instancetype)initWithUser:(NSString *)user
                    password:(NSString *)password
                 persistence:(NSURLCredentialPersistence)persistence;
+ (NSURLCredential *)credentialForTrust:(SecTrustRef)trust;
- (instancetype)initWithTrust:(SecTrustRef)trust;
+ (NSURLCredential *)credentialWithIdentity:(SecIdentityRef)identity certificates:(nullable NSArray *)certArray persistence:(NSURLCredentialPersistence)persistence;
- (instancetype)initWithIdentity:(SecIdentityRef)identity certificates:(nullable NSArray *)certArray persistence:(NSURLCredentialPersistence)persistence;
@property(nullable, readonly) SecIdentityRef identity;
@property(readonly, copy) NSArray *certificates;
@property(readonly) NSURLCredentialPersistence persistence;
@property(nullable, readonly, copy) NSString *user;
@property(nullable, readonly, copy) NSString *password;
@property(readonly) BOOL hasPassword;
@end
FOUNDATION_EXPORT NSString *const NSURLAuthenticationMethodDefault, *const NSURLAuthenticationMethodHTTPBasic,
    *const NSURLAuthenticationMethodHTTPDigest, *const NSURLAuthenticationMethodServerTrust,
    *const NSURLAuthenticationMethodClientCertificate, *const NSURLAuthenticationMethodNTLM,
    *const NSURLAuthenticationMethodNegotiate, *const NSURLAuthenticationMethodHTMLForm;
FOUNDATION_EXPORT NSString *const NSURLProtectionSpaceHTTP, *const NSURLProtectionSpaceHTTPS, *const NSURLProtectionSpaceFTP,
    *const NSURLProtectionSpaceHTTPProxy, *const NSURLProtectionSpaceHTTPSProxy;
@interface NSURLProtectionSpace : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initWithHost:(NSString *)host
                        port:(NSInteger)port
                    protocol:(nullable NSString *)protocol
                       realm:(nullable NSString *)realm
        authenticationMethod:(nullable NSString *)authenticationMethod;
@property(nullable, readonly, copy) NSString *realm;
@property(readonly, copy) NSString *host;
@property(readonly) NSInteger port;
@property(nullable, readonly, copy) NSString *protocol;
@property(readonly, copy) NSString *authenticationMethod;
@property(nullable, readonly) SecTrustRef serverTrust;
@property(nullable, readonly, copy) NSArray<NSData *> *distinguishedNames;
@property(readonly) BOOL receivesCredentialSecurely;
@property(readonly) BOOL isProxy;
@property(nullable, readonly, copy) NSString *proxyType;
@end
@class NSURLAuthenticationChallenge;
@protocol NSURLAuthenticationChallengeSender <NSObject>
- (void)useCredential:(NSURLCredential *)credential forAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (void)continueWithoutCredentialForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (void)cancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
@optional
- (void)performDefaultHandlingForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge;
- (void)rejectProtectionSpaceAndContinueWithChallenge:(NSURLAuthenticationChallenge *)challenge;
@end
@interface NSURLAuthenticationChallenge : NSObject
- (instancetype)initWithProtectionSpace:(NSURLProtectionSpace *)space
                     proposedCredential:(nullable NSURLCredential *)credential
                   previousFailureCount:(NSInteger)previousFailureCount
                        failureResponse:(nullable NSURLResponse *)response
                                  error:(nullable NSError *)error
                                 sender:(nullable id<NSURLAuthenticationChallengeSender>)sender;
@property(nullable, readonly, retain) id<NSURLAuthenticationChallengeSender> sender;
@property(readonly, copy) NSURLProtectionSpace *protectionSpace;
@property(nullable, readonly, copy) NSURLCredential *proposedCredential;
@property(readonly) NSInteger previousFailureCount;
@property(nullable, readonly, copy) NSURLResponse *failureResponse;
@property(nullable, readonly, copy) NSError *error;
@end
@interface NSURLCredentialStorage : NSObject
@property(class, readonly, strong) NSURLCredentialStorage *sharedCredentialStorage;
- (void)setDefaultCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space;
- (nullable NSURLCredential *)defaultCredentialForProtectionSpace:(NSURLProtectionSpace *)space;
- (nullable NSDictionary<NSString *, NSURLCredential *> *)credentialsForProtectionSpace:(NSURLProtectionSpace *)space;
@property(readonly, copy)
    NSDictionary<NSURLProtectionSpace *, NSDictionary<NSString *, NSURLCredential *> *> *allCredentials;
- (void)setCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space;
- (void)removeCredential:(NSURLCredential *)credential forProtectionSpace:(NSURLProtectionSpace *)space;
- (void)removeCredential:(NSURLCredential *)credential
      forProtectionSpace:(NSURLProtectionSpace *)space
                 options:(nullable NSDictionary<NSString *, id> *)options;
@end
NS_ASSUME_NONNULL_END
#endif
