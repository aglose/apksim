#ifndef APX_PUSHKIT_H
#define APX_PUSHKIT_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@class PKPushRegistry, PKPushCredentials, PKPushPayload, PKVoIPPushMetadata;
@protocol PKPushRegistryDelegate;
typedef NSString * PKPushType NS_TYPED_EXTENSIBLE_ENUM;
FOUNDATION_EXPORT PKPushType const PKPushTypeComplication;
FOUNDATION_EXPORT PKPushType const PKPushTypeFileProvider;
FOUNDATION_EXPORT PKPushType const PKPushTypeVoIP;
@protocol PKPushRegistryDelegate <NSObject>
- (void)pushRegistry:(PKPushRegistry *)registry didUpdatePushCredentials:(PKPushCredentials *)pushCredentials
    forType:(PKPushType)type NS_SWIFT_NAME(pushRegistry(_:didUpdate:for:));
@optional
- (void)pushRegistry:(PKPushRegistry *)registry didInvalidatePushTokenForType:(PKPushType)type
    NS_SWIFT_NAME(pushRegistry(_:didInvalidatePushTokenFor:));
- (void)pushRegistry:(PKPushRegistry *)registry didReceiveIncomingPushWithPayload:(PKPushPayload *)payload
    forType:(PKPushType)type withCompletionHandler:(void (^)(void))completion
    NS_SWIFT_NAME(pushRegistry(_:didReceiveIncomingPushWith:for:completion:));
- (void)pushRegistry:(PKPushRegistry *)registry didReceiveIncomingPushWithPayload:(PKPushPayload *)payload
    forType:(PKPushType)type NS_SWIFT_NAME(pushRegistry(_:didReceiveIncomingPushWith:for:));
- (void)pushRegistry:(PKPushRegistry *)registry didReceiveIncomingVoIPPushWithPayload:(PKPushPayload *)payload
    metadata:(PKVoIPPushMetadata *)metadata withCompletionHandler:(void (^)(void))completion
    NS_SWIFT_NAME(pushRegistry(_:didReceiveIncomingVoIPPushWith:metadata:withCompletionHandler:));
@end
@interface PKPushRegistry : NSObject
- (instancetype)initWithQueue:(nullable dispatch_queue_t)queue;
@property (weak, nullable) id<PKPushRegistryDelegate> delegate;
@property (copy, nullable) NSSet<NSString *> *desiredPushTypes;
- (nullable NSData *)pushTokenForType:(PKPushType)type NS_SWIFT_NAME(pushToken(for:));
@end
@interface PKPushCredentials : NSObject
@property (copy, readonly) NSData *token;
@property (copy, readonly) PKPushType type;
@end
@interface PKPushPayload : NSObject
@property (copy, readonly) NSDictionary *dictionaryPayload;
@property (copy, readonly) PKPushType type;
@end
@interface PKVoIPPushMetadata : NSObject
@property (readonly) BOOL mustReport;
@end
NS_ASSUME_NONNULL_END
#endif
