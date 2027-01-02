#ifndef APX_NSERROR_H
#define APX_NSERROR_H
#include <Foundation/NSDictionary.h>
#include <Foundation/NSString.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSErrorDomain;
typedef NSString *NSErrorUserInfoKey;
FOUNDATION_EXPORT NSErrorDomain const NSCocoaErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain, NSMachErrorDomain;
FOUNDATION_EXPORT NSErrorUserInfoKey const NSUnderlyingErrorKey, NSMultipleUnderlyingErrorsKey,
    NSLocalizedDescriptionKey, NSLocalizedFailureReasonErrorKey, NSLocalizedRecoverySuggestionErrorKey,
    NSLocalizedRecoveryOptionsErrorKey, NSRecoveryAttempterErrorKey, NSHelpAnchorErrorKey, NSDebugDescriptionErrorKey,
    NSLocalizedFailureErrorKey, NSStringEncodingErrorKey, NSURLErrorKey, NSFilePathErrorKey;
@interface NSError : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithDomain:(NSErrorDomain)domain
                          code:(NSInteger)code
                      userInfo:(nullable NSDictionary<NSErrorUserInfoKey, id> *)dict NS_DESIGNATED_INITIALIZER;
+ (instancetype)errorWithDomain:(NSErrorDomain)domain
                           code:(NSInteger)code
                       userInfo:(nullable NSDictionary<NSErrorUserInfoKey, id> *)dict;
@property(readonly, copy) NSErrorDomain domain;
@property(readonly) NSInteger code;
@property(readonly, copy) NSDictionary<NSErrorUserInfoKey, id> *userInfo;
@property(readonly, copy) NSString *localizedDescription;
@property(nullable, readonly, copy) NSString *localizedFailureReason;
@property(nullable, readonly, copy) NSString *localizedRecoverySuggestion;
@property(nullable, readonly, copy) NSArray<NSString *> *localizedRecoveryOptions;
@property(nullable, readonly, strong) id recoveryAttempter;
@property(nullable, readonly, copy) NSString *helpAnchor;
@property(readonly, copy) NSArray<NSError *> *underlyingErrors;
+ (void)setUserInfoValueProviderForDomain:(NSErrorDomain)errorDomain
                                 provider:
                                     (id _Nullable (^_Nullable)(NSError *err, NSErrorUserInfoKey userInfoKey))provider;
+ (id _Nullable (^_Nullable)(NSError *err,
                             NSErrorUserInfoKey userInfoKey))userInfoValueProviderForDomain:(NSErrorDomain)d;
@end
NS_ASSUME_NONNULL_END
#endif
