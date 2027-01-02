#ifndef APX_DEVICECHECK_H
#define APX_DEVICECHECK_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@class DCDevice, DCAppAttestService;
FOUNDATION_EXPORT NSErrorDomain const DCErrorDomain;
typedef NS_ERROR_ENUM(DCErrorDomain, DCError) {
  DCErrorFeatureUnsupported,
  DCErrorInvalidInput,
  DCErrorInvalidKey,
  DCErrorServerUnavailable,
  DCErrorUnknownSystemFailure,
};
@interface DCDevice : NSObject
@property (class, readonly) DCDevice *currentDevice NS_SWIFT_NAME(current);
@property (readonly, getter=isSupported) BOOL supported;
- (void)generateTokenWithCompletionHandler:(void (^)(NSData *_Nullable token, NSError *_Nullable error))completion
    NS_SWIFT_NAME(generateToken(completionHandler:));
@end
@interface DCAppAttestService : NSObject
@property (class, readonly) DCAppAttestService *sharedService NS_SWIFT_NAME(shared);
@property (readonly, getter=isSupported) BOOL supported;
- (void)generateKeyWithCompletionHandler:(void (^)(NSString *_Nullable keyId, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(generateKey(completionHandler:));
- (void)attestKey:(NSString *)keyId clientDataHash:(NSData *)clientDataHash
    completionHandler:(void (^)(NSData *_Nullable attestationObject, NSError *_Nullable error))completionHandler;
- (void)generateAssertion:(NSString *)keyId clientDataHash:(NSData *)clientDataHash
    completionHandler:(void (^)(NSData *_Nullable assertionObject, NSError *_Nullable error))completionHandler;
@end
NS_ASSUME_NONNULL_END
#endif
