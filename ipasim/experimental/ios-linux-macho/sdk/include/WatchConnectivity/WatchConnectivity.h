#ifndef APX_WATCHCONNECTIVITY_H
#define APX_WATCHCONNECTIVITY_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@class WCSession, WCSessionFile, WCSessionFileTransfer, WCSessionUserInfoTransfer;
@protocol WCSessionDelegate;
FOUNDATION_EXPORT NSString *const WCErrorDomain;
typedef NS_ENUM(NSInteger, WCSessionActivationState) {
  WCSessionActivationStateNotActivated,
  WCSessionActivationStateInactive,
  WCSessionActivationStateActivated,
};
typedef NS_ERROR_ENUM(WCErrorDomain, WCErrorCode) {
  WCErrorCodeGenericError,
  WCErrorCodeSessionNotSupported,
  WCErrorCodeSessionMissingDelegate,
  WCErrorCodeSessionNotActivated,
  WCErrorCodeDeviceNotPaired,
  WCErrorCodeWatchAppNotInstalled,
  WCErrorCodeNotReachable,
  WCErrorCodeInvalidParameter,
  WCErrorCodePayloadTooLarge,
  WCErrorCodePayloadUnsupportedTypes,
  WCErrorCodeMessageReplyFailed,
  WCErrorCodeMessageReplyTimedOut,
  WCErrorCodeFileAccessDenied,
  WCErrorCodeDeliveryFailed,
  WCErrorCodeInsufficientSpace,
  WCErrorCodeSessionInactive,
  WCErrorCodeTransferTimedOut,
  WCErrorCodeCompanionAppNotInstalled,
  WCErrorCodeWatchOnlyApp,
};
@protocol WCSessionDelegate <NSObject>
- (void)session:(WCSession *)session activationDidCompleteWithState:(WCSessionActivationState)activationState
    error:(nullable NSError *)error NS_SWIFT_NAME(session(_:activationDidCompleteWith:error:));
- (void)sessionDidBecomeInactive:(WCSession *)session;
- (void)sessionDidDeactivate:(WCSession *)session;
@optional
- (void)sessionWatchStateDidChange:(WCSession *)session;
- (void)sessionReachabilityDidChange:(WCSession *)session;
- (void)session:(WCSession *)session didReceiveApplicationContext:(NSDictionary<NSString *, id> *)applicationContext;
- (void)session:(WCSession *)session didReceiveMessage:(NSDictionary<NSString *, id> *)message;
- (void)session:(WCSession *)session didReceiveMessage:(NSDictionary<NSString *, id> *)message
    replyHandler:(void (^)(NSDictionary<NSString *, id> *replyMessage))replyHandler;
- (void)session:(WCSession *)session didReceiveMessageData:(NSData *)messageData;
- (void)session:(WCSession *)session didReceiveMessageData:(NSData *)messageData
    replyHandler:(void (^)(NSData *replyMessageData))replyHandler;
- (void)session:(WCSession *)session didReceiveUserInfo:(NSDictionary<NSString *, id> *)userInfo;
- (void)session:(WCSession *)session didFinishUserInfoTransfer:(WCSessionUserInfoTransfer *)userInfoTransfer
    error:(nullable NSError *)error NS_SWIFT_NAME(session(_:didFinish:error:));
- (void)session:(WCSession *)session didReceiveFile:(WCSessionFile *)file NS_SWIFT_NAME(session(_:didReceive:));
- (void)session:(WCSession *)session didFinishFileTransfer:(WCSessionFileTransfer *)fileTransfer
    error:(nullable NSError *)error NS_SWIFT_NAME(session(_:didFinish:error:));
@end
@interface WCSession : NSObject
+ (BOOL)isSupported;
@property (class, readonly) WCSession *defaultSession NS_SWIFT_NAME(default);
@property (nonatomic, weak, nullable) id<WCSessionDelegate> delegate;
- (void)activateSession NS_SWIFT_NAME(activate());
@property (nonatomic, readonly) WCSessionActivationState activationState;
@property (nonatomic, readonly, getter=isPaired) BOOL paired;
@property (nonatomic, readonly, getter=isWatchAppInstalled) BOOL watchAppInstalled;
@property (nonatomic, readonly, getter=isComplicationEnabled) BOOL complicationEnabled;
@property (nonatomic, readonly, nullable) NSURL *watchDirectoryURL;
@property (nonatomic, readonly, getter=isReachable) BOOL reachable;
- (BOOL)updateApplicationContext:(NSDictionary<NSString *, id> *)applicationContext error:(NSError **)error
    NS_SWIFT_NAME(updateApplicationContext(_:));
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *applicationContext;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *receivedApplicationContext;
- (void)sendMessage:(NSDictionary<NSString *, id> *)message
    replyHandler:(void (^_Nullable)(NSDictionary<NSString *, id> *replyMessage))replyHandler
    errorHandler:(void (^_Nullable)(NSError *error))errorHandler;
- (void)sendMessageData:(NSData *)data replyHandler:(void (^_Nullable)(NSData *replyMessageData))replyHandler
    errorHandler:(void (^_Nullable)(NSError *error))errorHandler;
@property (nonatomic, readonly) NSUInteger remainingComplicationUserInfoTransfers;
- (WCSessionUserInfoTransfer *)transferCurrentComplicationUserInfo:(NSDictionary<NSString *, id> *)userInfo;
- (WCSessionUserInfoTransfer *)transferUserInfo:(NSDictionary<NSString *, id> *)userInfo;
@property (nonatomic, copy, readonly) NSArray<WCSessionUserInfoTransfer *> *outstandingUserInfoTransfers;
- (WCSessionFileTransfer *)transferFile:(NSURL *)file metadata:(nullable NSDictionary<NSString *, id> *)metadata;
@property (nonatomic, copy, readonly) NSArray<WCSessionFileTransfer *> *outstandingFileTransfers;
@property (nonatomic, readonly) BOOL hasContentPending;
@end
@interface WCSessionFile : NSObject
@property (nonatomic, readonly) NSURL *fileURL;
@property (nonatomic, copy, readonly, nullable) NSDictionary<NSString *, id> *metadata;
@end
@interface WCSessionFileTransfer : NSObject
@property (nonatomic, readonly) WCSessionFile *file;
@property (nonatomic, readonly, getter=isTransferring) BOOL transferring;
@property (nonatomic, readonly) NSProgress *progress;
- (void)cancel;
@end
@interface WCSessionUserInfoTransfer : NSObject <NSSecureCoding>
@property (nonatomic, readonly, getter=isCurrentComplicationInfo) BOOL currentComplicationInfo;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *userInfo;
@property (nonatomic, readonly, getter=isTransferring) BOOL transferring;
- (void)cancel;
@end
NS_ASSUME_NONNULL_END
#endif
