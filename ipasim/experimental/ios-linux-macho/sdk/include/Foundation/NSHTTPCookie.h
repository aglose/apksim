#ifndef APX_NSHTTPCOOKIE_H
#define APX_NSHTTPCOOKIE_H
#include <Foundation/NSDate.h>
#include <Foundation/NSDictionary.h>
#include <Foundation/NSNotification.h>
#include <Foundation/NSSortDescriptor.h>
#include <Foundation/NSURL.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSHTTPCookiePropertyKey NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(HTTPCookiePropertyKey);
FOUNDATION_EXPORT NSHTTPCookiePropertyKey const NSHTTPCookieName, NSHTTPCookieValue, NSHTTPCookieOriginURL,
    NSHTTPCookieVersion, NSHTTPCookieDomain, NSHTTPCookiePath, NSHTTPCookieSecure, NSHTTPCookieExpires,
    NSHTTPCookieComment, NSHTTPCookieCommentURL, NSHTTPCookieDiscard, NSHTTPCookieMaximumAge, NSHTTPCookiePort,
    NSHTTPCookieSameSitePolicy;
typedef NSString *NSHTTPCookieStringPolicy NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(HTTPCookieStringPolicy);
FOUNDATION_EXPORT NSHTTPCookieStringPolicy const NSHTTPCookieSameSiteLax, NSHTTPCookieSameSiteStrict;
@class NSURLSessionTask;
@interface NSHTTPCookie : NSObject
- (nullable instancetype)initWithProperties:(NSDictionary<NSHTTPCookiePropertyKey, id> *)properties;
+ (nullable NSHTTPCookie *)cookieWithProperties:(NSDictionary<NSHTTPCookiePropertyKey, id> *)properties;
+ (NSDictionary<NSString *, NSString *> *)requestHeaderFieldsWithCookies:(NSArray<NSHTTPCookie *> *)cookies;
+ (NSArray<NSHTTPCookie *> *)cookiesWithResponseHeaderFields:(NSDictionary<NSString *, NSString *> *)headerFields
                                                      forURL:(NSURL *)URL;
@property(nullable, readonly, copy) NSDictionary<NSHTTPCookiePropertyKey, id> *properties;
@property(readonly) NSUInteger version;
@property(readonly, copy) NSString *name;
@property(readonly, copy) NSString *value;
@property(nullable, readonly, copy) NSDate *expiresDate;
@property(readonly, getter=isSessionOnly) BOOL sessionOnly;
@property(readonly, copy) NSString *domain;
@property(readonly, copy) NSString *path;
@property(readonly, getter=isSecure) BOOL secure;
@property(readonly, getter=isHTTPOnly) BOOL HTTPOnly;
@property(nullable, readonly, copy) NSString *comment;
@property(nullable, readonly, copy) NSURL *commentURL;
@property(nullable, readonly, copy) NSArray<NSNumber *> *portList;
@property(nullable, readonly, copy) NSHTTPCookieStringPolicy sameSitePolicy;
@end
typedef NS_ENUM(NSUInteger, NSHTTPCookieAcceptPolicy) {
  NSHTTPCookieAcceptPolicyAlways,
  NSHTTPCookieAcceptPolicyNever,
  NSHTTPCookieAcceptPolicyOnlyFromMainDocumentDomain
};
@interface NSHTTPCookieStorage : NSObject
@property(class, readonly, strong) NSHTTPCookieStorage *sharedHTTPCookieStorage;
@property(nullable, readonly, copy) NSArray<NSHTTPCookie *> *cookies;
- (void)setCookie:(NSHTTPCookie *)cookie;
- (void)deleteCookie:(NSHTTPCookie *)cookie;
- (void)removeCookiesSinceDate:(NSDate *)date;
- (nullable NSArray<NSHTTPCookie *> *)cookiesForURL:(NSURL *)URL;
- (void)setCookies:(NSArray<NSHTTPCookie *> *)cookies
             forURL:(nullable NSURL *)URL
    mainDocumentURL:(nullable NSURL *)mainDocumentURL;
@property NSHTTPCookieAcceptPolicy cookieAcceptPolicy;
+ (NSHTTPCookieStorage *)sharedCookieStorageForGroupContainerIdentifier:(NSString *)identifier;
- (NSArray<NSHTTPCookie *> *)sortedCookiesUsingDescriptors:(NSArray<NSSortDescriptor *> *)sortOrder;
- (void)storeCookies:(NSArray<NSHTTPCookie *> *)cookies forTask:(NSURLSessionTask *)task;
- (void)getCookiesForTask:(NSURLSessionTask *)task
        completionHandler:(void (^)(NSArray<NSHTTPCookie *> *_Nullable cookies))completionHandler;
@end
FOUNDATION_EXPORT NSNotificationName const NSHTTPCookieManagerAcceptPolicyChangedNotification;
FOUNDATION_EXPORT NSNotificationName const NSHTTPCookieManagerCookiesChangedNotification;
NS_ASSUME_NONNULL_END
#endif
