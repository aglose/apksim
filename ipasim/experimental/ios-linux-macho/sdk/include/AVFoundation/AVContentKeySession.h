#ifndef APX_AVCONTENTKEYSESSION_H
#define APX_AVCONTENTKEYSESSION_H
#import <AVFoundation/AVAsset.h>
#import <AVFoundation/AVConstants.h>
NS_ASSUME_NONNULL_BEGIN
@class AVContentKey, AVContentKeyRequest, AVContentKeyResponse, AVContentKeySession, AVPersistableContentKeyRequest;
// Keys of protected media. There is no FairPlay here: the delegate is asked for the key of a locked stream as on a phone, but the data that a key server
// needs cannot be made, and the request ends with an error. Streams that are locked by AES-128 with a key of their own need none of this.
typedef NSString *AVContentKeyRequestRetryReason NS_TYPED_ENUM NS_SWIFT_NAME(AVContentKeyRequest.RetryReason);
FOUNDATION_EXPORT AVContentKeyRequestRetryReason const AVContentKeyRequestRetryReasonTimedOut, AVContentKeyRequestRetryReasonReceivedResponseWithExpiredLease,
    AVContentKeyRequestRetryReasonReceivedObsoleteContentKey;
FOUNDATION_EXPORT NSString *const AVContentKeyRequestProtocolVersionsKey;
// UNDOCUMENTED: the numbers.
typedef NS_ENUM(NSInteger, AVContentKeyRequestStatus) {
  AVContentKeyRequestStatusRequestingResponse,
  AVContentKeyRequestStatusReceivedResponse,
  AVContentKeyRequestStatusRenewed,
  AVContentKeyRequestStatusRetried,
  AVContentKeyRequestStatusCancelled,
  AVContentKeyRequestStatusFailed,
} NS_SWIFT_NAME(AVContentKeyRequest.Status);
typedef NS_ENUM(NSInteger, AVExternalContentProtectionStatus) {
  AVExternalContentProtectionStatusPending,
  AVExternalContentProtectionStatusSufficient,
  AVExternalContentProtectionStatusInsufficient,
};

@protocol AVContentKeyRecipient
@required
@property (nonatomic, readonly) BOOL mayRequireContentKeysForMediaDataProcessing;
@optional
- (void)contentKeySession:(AVContentKeySession *)contentKeySession didProvideContentKey:(AVContentKey *)contentKey;
@end
@interface AVURLAsset (AVAssetContentKeyRecipient) <AVContentKeyRecipient>
@end

@protocol AVContentKeySessionDelegate <NSObject>
@required
- (void)contentKeySession:(AVContentKeySession *)session didProvideContentKeyRequest:(AVContentKeyRequest *)keyRequest;
@optional
- (void)contentKeySession:(AVContentKeySession *)session didProvideRenewingContentKeyRequest:(AVContentKeyRequest *)keyRequest;
- (void)contentKeySession:(AVContentKeySession *)session didProvidePersistableContentKeyRequest:(AVPersistableContentKeyRequest *)keyRequest;
- (void)contentKeySession:(AVContentKeySession *)session
    didProvideContentKeyRequests:(NSArray<AVContentKeyRequest *> *)keyRequests
           forInitializationData:(nullable NSData *)initializationData;
- (void)contentKeySession:(AVContentKeySession *)session
    didUpdatePersistableContentKey:(NSData *)persistableContentKey
           forContentKeyIdentifier:(id)keyIdentifier;
- (BOOL)contentKeySession:(AVContentKeySession *)session
    shouldRetryContentKeyRequest:(AVContentKeyRequest *)keyRequest
                          reason:(AVContentKeyRequestRetryReason)retryReason;
- (void)contentKeySession:(AVContentKeySession *)session contentKeyRequestDidSucceed:(AVContentKeyRequest *)keyRequest;
- (void)contentKeySession:(AVContentKeySession *)session contentKeyRequest:(AVContentKeyRequest *)keyRequest didFailWithError:(NSError *)err;
- (void)contentKeySession:(AVContentKeySession *)session externalProtectionStatusDidChangeForContentKey:(AVContentKey *)contentKey;
- (void)contentKeySessionContentProtectionSessionIdentifierDidChange:(AVContentKeySession *)session;
- (void)contentKeySessionDidGenerateExpiredSessionReport:(AVContentKeySession *)session;
@end

@interface AVContentKeySession : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
+ (instancetype)contentKeySessionWithKeySystem:(AVContentKeySystem)keySystem;
+ (instancetype)contentKeySessionWithKeySystem:(AVContentKeySystem)keySystem storageDirectoryAtURL:(NSURL *)storageURL;
- (void)setDelegate:(nullable id<AVContentKeySessionDelegate>)delegate queue:(nullable dispatch_queue_t)delegateQueue;
@property (readonly, weak, nullable) id<AVContentKeySessionDelegate> delegate;
@property (readonly, nullable) dispatch_queue_t delegateQueue;
@property (readonly) AVContentKeySystem keySystem;
@property (readonly, nullable) NSURL *storageURL;
@property (readonly, nullable) NSData *contentProtectionSessionIdentifier;  // nil: no server has begun one
@property (readonly) NSArray<id<AVContentKeyRecipient>> *contentKeyRecipients;
- (void)addContentKeyRecipient:(id<AVContentKeyRecipient>)recipient;
- (void)removeContentKeyRecipient:(id<AVContentKeyRecipient>)recipient;
- (void)processContentKeyRequestWithIdentifier:(nullable id)identifier
                            initializationData:(nullable NSData *)initializationData
                                       options:(nullable NSDictionary<NSString *, id> *)options;
- (void)renewExpiringResponseDataForContentKeyRequest:(AVContentKeyRequest *)contentKeyRequest;
- (void)expire;
- (void)makeSecureTokenForExpirationDateOfPersistableContentKey:(NSData *)persistableContentKeyData
                                              completionHandler:(void (^)(NSData *_Nullable secureTokenData, NSError *_Nullable error))handler;
- (void)invalidatePersistableContentKey:(NSData *)persistableContentKeyData
                                options:(nullable NSDictionary<NSString *, id> *)options
                      completionHandler:(void (^)(NSData *_Nullable secureTokenData, NSError *_Nullable error))handler;
- (void)invalidateAllPersistableContentKeysForApp:(NSData *)appIdentifier
                                          options:(nullable NSDictionary<NSString *, id> *)options
                                completionHandler:(void (^)(NSData *_Nullable secureTokenData, NSError *_Nullable error))handler;
+ (NSArray<NSData *> *)pendingExpiredSessionReportsWithAppIdentifier:(NSData *)appIdentifier storageDirectoryAtURL:(NSURL *)storageURL;
+ (void)removePendingExpiredSessionReports:(NSArray<NSData *> *)expiredSessionReports
                         withAppIdentifier:(NSData *)appIdentifier
                     storageDirectoryAtURL:(NSURL *)storageURL;
@end

@interface AVContentKeySpecifier : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
+ (instancetype)contentKeySpecifierForKeySystem:(AVContentKeySystem)keySystem
                                     identifier:(id)contentKeyIdentifier
                                        options:(NSDictionary<NSString *, id> *)options;
- (instancetype)initForKeySystem:(AVContentKeySystem)keySystem identifier:(id)contentKeyIdentifier options:(NSDictionary<NSString *, id> *)options;
@property (readonly) AVContentKeySystem keySystem;
@property (readonly) id identifier;
@property (readonly) NSDictionary<NSString *, id> *options;
@end
@interface AVContentKey : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (readonly) AVContentKeySpecifier *contentKeySpecifier;
@property (readonly) AVExternalContentProtectionStatus externalContentProtectionStatus;
- (void)revoke;
@end
@interface AVContentKeyResponse : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
+ (instancetype)contentKeyResponseWithFairPlayStreamingKeyResponseData:(NSData *)keyResponseData;
+ (instancetype)contentKeyResponseWithClearKeyData:(NSData *)keyData
                              initializationVector:(nullable NSData *)initializationVector NS_SWIFT_NAME(init(clearKeyData:initializationVector:));
+ (instancetype)contentKeyResponseWithAuthorizationTokenData:(NSData *)authorizationTokenData
    NS_SWIFT_NAME(init(authorizationTokenData:));
@end
@interface AVContentKeyRequest : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (readonly) AVContentKeyRequestStatus status;
@property (readonly, nullable) NSError *error;
@property (readonly, nullable) id identifier;  // of a stream: the URI of the key as the playlist has it
@property (nonatomic, readonly, nullable) NSData *initializationData;
@property (readonly, copy) NSDictionary<NSString *, id> *options;
@property (readonly) BOOL canProvidePersistableContentKey;
@property (readonly) BOOL renewsExpiringResponseData;
@property (readonly) AVContentKeySpecifier *contentKeySpecifier;
@property (readonly, nullable) AVContentKey *contentKey;
@property (readonly, weak, nullable) id<AVContentKeyRecipient> originatingRecipient;
- (void)makeStreamingContentKeyRequestDataForApp:(NSData *)appIdentifier
                               contentIdentifier:(nullable NSData *)contentIdentifier
                                         options:(nullable NSDictionary<NSString *, id> *)options
                               completionHandler:(void (^)(NSData *_Nullable contentKeyRequestData, NSError *_Nullable error))handler;
- (void)processContentKeyResponse:(AVContentKeyResponse *)keyResponse;
- (void)processContentKeyResponseError:(NSError *)error;
- (void)respondByRequestingPersistableContentKeyRequest;
- (BOOL)respondByRequestingPersistableContentKeyRequestAndReturnError:(NSError **)outError;
@end
@interface AVPersistableContentKeyRequest : AVContentKeyRequest
- (nullable NSData *)persistableContentKeyFromKeyVendorResponse:(NSData *)keyVendorResponse
                                                        options:(nullable NSDictionary<NSString *, id> *)options
                                                          error:(NSError **)outError;
@end
NS_ASSUME_NONNULL_END
#endif
