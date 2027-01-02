#ifndef APX_CALLKIT_H
#define APX_CALLKIT_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@class AVAudioSession, CXProvider, CXProviderConfiguration, CXCallUpdate, CXAnswerCallAction, CXCallController,
    CXTransaction, CXStartCallAction, CXAction, CXCallAction, CXEndCallAction, CXPlayDTMFCallAction,
    CXSetGroupCallAction, CXSetHeldCallAction, CXSetMutedCallAction, CXCall, CXCallObserver, CXHandle,
    CXCallDirectoryProvider, CXCallDirectoryExtensionContext, CXCallDirectoryManager;
@protocol CXProviderDelegate, CXCallObserverDelegate, CXCallDirectoryExtensionContextDelegate;
typedef int64_t CXCallDirectoryPhoneNumber;
static const CXCallDirectoryPhoneNumber CXCallDirectoryPhoneNumberMax = INT64_MAX;
FOUNDATION_EXPORT NSErrorDomain const CXErrorDomain;
FOUNDATION_EXPORT NSErrorDomain const CXErrorDomainIncomingCall;
FOUNDATION_EXPORT NSErrorDomain const CXErrorDomainRequestTransaction;
FOUNDATION_EXPORT NSErrorDomain const CXErrorDomainCallDirectoryManager;
FOUNDATION_EXPORT NSErrorDomain const CXErrorDomainNotificationServiceExtension;
typedef NS_ENUM(NSInteger, CXCallEndedReason) {
  CXCallEndedReasonFailed,
  CXCallEndedReasonRemoteEnded,
  CXCallEndedReasonUnanswered,
  CXCallEndedReasonAnsweredElsewhere,
  CXCallEndedReasonDeclinedElsewhere,
};
typedef NS_ERROR_ENUM(CXErrorDomain, CXErrorCode) {
  CXErrorCodeInvalidArgument,
  CXErrorCodeUnentitled,
  CXErrorCodeUnknownError,
  CXErrorCodeMissingVoIPBackgroundMode,
};
typedef NS_ERROR_ENUM(CXErrorDomainIncomingCall, CXErrorCodeIncomingCallError) {
  CXErrorCodeIncomingCallErrorUnknown,
  CXErrorCodeIncomingCallErrorUnentitled,
  CXErrorCodeIncomingCallErrorCallUUIDAlreadyExists,
  CXErrorCodeIncomingCallErrorFilteredByDoNotDisturb,
  CXErrorCodeIncomingCallErrorFilteredByBlockList,
  CXErrorCodeIncomingCallErrorFilteredDuringRestrictedSharingMode,
  CXErrorCodeIncomingCallErrorCallIsProtected,
  CXErrorCodeIncomingCallErrorFilteredBySensitiveParticipants,
};
typedef NS_ERROR_ENUM(CXErrorDomainNotificationServiceExtension, CXErrorCodeNotificationServiceExtensionError) {
  CXErrorCodeNotificationServiceExtensionErrorInvalidClientProcess,
  CXErrorCodeNotificationServiceExtensionErrorMissingNotificationFilteringEntitlement,
  CXErrorCodeNotificationServiceExtensionErrorUnknown,
};
typedef NS_ERROR_ENUM(CXErrorDomainRequestTransaction, CXErrorCodeRequestTransactionError) {
  CXErrorCodeRequestTransactionErrorUnknown,
  CXErrorCodeRequestTransactionErrorUnentitled,
  CXErrorCodeRequestTransactionErrorUnknownCallProvider,
  CXErrorCodeRequestTransactionErrorEmptyTransaction,
  CXErrorCodeRequestTransactionErrorUnknownCallUUID,
  CXErrorCodeRequestTransactionErrorCallUUIDAlreadyExists,
  CXErrorCodeRequestTransactionErrorInvalidAction,
  CXErrorCodeRequestTransactionErrorMaximumCallGroupsReached,
  CXErrorCodeRequestTransactionErrorCallIsProtected,
};
typedef NS_ENUM(NSInteger, CXPlayDTMFCallActionType) {
  CXPlayDTMFCallActionTypeSingleTone,
  CXPlayDTMFCallActionTypeSoftPause,
  CXPlayDTMFCallActionTypeHardPause,
} NS_SWIFT_NAME(CXPlayDTMFCallAction.ActionType);
typedef NS_ENUM(NSInteger, CXHandleType) {
  CXHandleTypeGeneric,
  CXHandleTypePhoneNumber,
  CXHandleTypeEmailAddress,
} NS_SWIFT_NAME(CXHandle.HandleType);
typedef NS_ENUM(NSInteger, CXCallDirectoryEnabledStatus) {
  CXCallDirectoryEnabledStatusUnknown,
  CXCallDirectoryEnabledStatusDisabled,
  CXCallDirectoryEnabledStatusEnabled,
} NS_SWIFT_NAME(CXCallDirectoryManager.EnabledStatus);
typedef NS_ERROR_ENUM(CXErrorDomainCallDirectoryManager, CXErrorCodeCallDirectoryManagerError) {
  CXErrorCodeCallDirectoryManagerErrorUnknown,
  CXErrorCodeCallDirectoryManagerErrorNoExtensionFound,
  CXErrorCodeCallDirectoryManagerErrorCurrentlyLoading,
  CXErrorCodeCallDirectoryManagerErrorLoadingInterrupted,
  CXErrorCodeCallDirectoryManagerErrorEntriesOutOfOrder,
  CXErrorCodeCallDirectoryManagerErrorDuplicateEntries,
  CXErrorCodeCallDirectoryManagerErrorMaximumEntriesExceeded,
  CXErrorCodeCallDirectoryManagerErrorExtensionDisabled,
  CXErrorCodeCallDirectoryManagerErrorUnexpectedIncrementalRemoval,
};
@protocol CXProviderDelegate <NSObject>
@optional
- (void)providerDidBegin:(CXProvider *)provider;
@required
- (void)providerDidReset:(CXProvider *)provider;
@optional
- (BOOL)provider:(CXProvider *)provider executeTransaction:(CXTransaction *)transaction
    NS_SWIFT_NAME(provider(_:execute:));
- (void)provider:(CXProvider *)provider performStartCallAction:(CXStartCallAction *)action
    NS_SWIFT_NAME(provider(_:perform:));
- (void)provider:(CXProvider *)provider performAnswerCallAction:(CXAnswerCallAction *)action
    NS_SWIFT_NAME(provider(_:perform:));
- (void)provider:(CXProvider *)provider performEndCallAction:(CXEndCallAction *)action
    NS_SWIFT_NAME(provider(_:perform:));
- (void)provider:(CXProvider *)provider performSetHeldCallAction:(CXSetHeldCallAction *)action
    NS_SWIFT_NAME(provider(_:perform:));
- (void)provider:(CXProvider *)provider performSetMutedCallAction:(CXSetMutedCallAction *)action
    NS_SWIFT_NAME(provider(_:perform:));
- (void)provider:(CXProvider *)provider performSetGroupCallAction:(CXSetGroupCallAction *)action
    NS_SWIFT_NAME(provider(_:perform:));
- (void)provider:(CXProvider *)provider performPlayDTMFCallAction:(CXPlayDTMFCallAction *)action
    NS_SWIFT_NAME(provider(_:perform:));
- (void)provider:(CXProvider *)provider timedOutPerformingAction:(CXAction *)action
    NS_SWIFT_NAME(provider(_:timedOutPerforming:));
- (void)provider:(CXProvider *)provider didActivateAudioSession:(AVAudioSession *)audioSession
    NS_SWIFT_NAME(provider(_:didActivate:));
- (void)provider:(CXProvider *)provider didDeactivateAudioSession:(AVAudioSession *)audioSession
    NS_SWIFT_NAME(provider(_:didDeactivate:));
@end
@protocol CXCallObserverDelegate <NSObject>
- (void)callObserver:(CXCallObserver *)callObserver callChanged:(CXCall *)call;
@end
@protocol CXCallDirectoryExtensionContextDelegate <NSObject>
- (void)requestFailedForExtensionContext:(CXCallDirectoryExtensionContext *)extensionContext
    withError:(NSError *)error NS_SWIFT_NAME(requestFailed(for:withError:));
@end
@interface CXProvider : NSObject
- (instancetype)initWithConfiguration:(CXProviderConfiguration *)configuration;
- (void)setDelegate:(nullable id<CXProviderDelegate>)delegate queue:(nullable dispatch_queue_t)queue;
@property (nonatomic, copy) CXProviderConfiguration *configuration;
@property (nonatomic, copy, readonly) NSArray<CXTransaction *> *pendingTransactions;
- (NSArray<__kindof CXCallAction *> *)pendingCallActionsOfClass:(Class)callActionClass withCallUUID:(NSUUID *)callUUID
    NS_SWIFT_NAME(pendingCallActions(of:withCall:));
- (void)reportNewIncomingCallWithUUID:(NSUUID *)UUID update:(CXCallUpdate *)update
    completion:(void (^)(NSError *_Nullable error))completion
    NS_SWIFT_NAME(reportNewIncomingCall(with:update:completion:));
+ (void)reportNewIncomingVoIPPushPayload:(NSDictionary *)dictionaryPayload
    completion:(void (^_Nullable)(NSError *_Nullable))completion;
- (void)reportOutgoingCallWithUUID:(NSUUID *)UUID startedConnectingAtDate:(nullable NSDate *)dateStartedConnecting
    NS_SWIFT_NAME(reportOutgoingCall(with:startedConnectingAt:));
- (void)reportOutgoingCallWithUUID:(NSUUID *)UUID connectedAtDate:(nullable NSDate *)dateConnected
    NS_SWIFT_NAME(reportOutgoingCall(with:connectedAt:));
- (void)reportCallWithUUID:(NSUUID *)UUID updated:(CXCallUpdate *)update NS_SWIFT_NAME(reportCall(with:updated:));
- (void)reportCallWithUUID:(NSUUID *)UUID endedAtDate:(nullable NSDate *)dateEnded
    reason:(CXCallEndedReason)endedReason NS_SWIFT_NAME(reportCall(with:endedAt:reason:));
- (void)invalidate;
@end
@interface CXProviderConfiguration : NSObject <NSCopying>
- (instancetype)init;
- (instancetype)initWithLocalizedName:(NSString *)localizedName;
@property (nonatomic, copy, readonly, nullable) NSString *localizedName;
@property (nonatomic, nullable) NSString *ringtoneSound;
@property (nonatomic, copy, nullable) NSData *iconTemplateImageData;
@property (nonatomic) NSUInteger maximumCallGroups;
@property (nonatomic) NSUInteger maximumCallsPerCallGroup;
@property (nonatomic) BOOL supportsVideo;
@property (nonatomic) BOOL includesCallsInRecents;
@property (nonatomic, copy) NSSet<NSNumber *> *supportedHandleTypes;
@end
@interface CXCallUpdate : NSObject <NSCopying>
@property (nonatomic, copy, nullable) NSString *localizedCallerName;
@property (nonatomic, copy, nullable) CXHandle *remoteHandle;
@property (nonatomic) BOOL hasVideo;
@property (nonatomic) BOOL supportsGrouping;
@property (nonatomic) BOOL supportsUngrouping;
@property (nonatomic) BOOL supportsHolding;
@property (nonatomic) BOOL supportsDTMF;
@end
@interface CXAction : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init;
- (instancetype)initWithCoder:(NSCoder *)aDecoder;
@property (nonatomic, copy, readonly) NSUUID *UUID NS_SWIFT_NAME(uuid);
@property (nonatomic, readonly, getter=isComplete) BOOL complete;
@property (nonatomic, readonly) NSDate *timeoutDate;
- (void)fulfill;
- (void)fail;
@end
@interface CXCallAction : CXAction <NSCopying, NSSecureCoding>
- (instancetype)initWithCallUUID:(NSUUID *)callUUID NS_SWIFT_NAME(init(call:));
- (instancetype)initWithCoder:(NSCoder *)aDecoder;
@property (nonatomic, copy, readonly) NSUUID *callUUID;
@end
@interface CXAnswerCallAction : CXCallAction <NSCopying, NSSecureCoding>
- (void)fulfillWithDateConnected:(NSDate *)dateConnected NS_SWIFT_NAME(fulfill(withDateConnected:));
@end
@interface CXCallController : NSObject
- (instancetype)init;
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
@property (nonatomic, readonly) CXCallObserver *callObserver;
- (void)requestTransaction:(CXTransaction *)transaction completion:(void (^)(NSError *_Nullable error))completion
    NS_SWIFT_NAME(request(_:completion:));
- (void)requestTransactionWithAction:(CXAction *)action completion:(void (^)(NSError *_Nullable error))completion
    NS_SWIFT_NAME(requestTransaction(with:completion:));
- (void)requestTransactionWithActions:(NSArray<CXAction *> *)actions
    completion:(void (^)(NSError *_Nullable error))completion NS_SWIFT_NAME(requestTransaction(with:completion:));
@end
@interface CXTransaction : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithAction:(CXAction *)action;
- (instancetype)initWithActions:(NSArray<CXAction *> *)actions;
@property (nonatomic, copy, readonly) NSUUID *UUID NS_SWIFT_NAME(uuid);
@property (nonatomic, readonly, getter=isComplete) BOOL complete;
@property (nonatomic, copy, readonly) NSArray<__kindof CXAction *> *actions;
- (void)addAction:(CXAction *)action;
@end
@interface CXStartCallAction : CXCallAction <NSCopying, NSSecureCoding>
- (instancetype)initWithCallUUID:(NSUUID *)callUUID handle:(CXHandle *)handle NS_SWIFT_NAME(init(call:handle:));
- (instancetype)initWithCoder:(NSCoder *)aDecoder;
@property (nonatomic, getter=isVideo) BOOL video;
@property (nonatomic, copy, nullable) NSString *contactIdentifier;
@property (nonatomic, copy) CXHandle *handle;
- (void)fulfillWithDateStarted:(NSDate *)dateStarted NS_SWIFT_NAME(fulfill(withDateStarted:));
@end
@interface CXEndCallAction : CXCallAction <NSCopying, NSSecureCoding>
- (void)fulfillWithDateEnded:(NSDate *)dateEnded NS_SWIFT_NAME(fulfill(withDateEnded:));
@end
@interface CXPlayDTMFCallAction : CXCallAction <NSCopying, NSSecureCoding>
- (instancetype)initWithCallUUID:(NSUUID *)callUUID digits:(NSString *)digits type:(CXPlayDTMFCallActionType)type
    NS_SWIFT_NAME(init(call:digits:type:));
- (instancetype)initWithCoder:(NSCoder *)aDecoder;
@property (nonatomic, copy) NSString *digits;
@property (nonatomic) CXPlayDTMFCallActionType type;
@end
@interface CXSetGroupCallAction : CXCallAction <NSCopying, NSSecureCoding>
- (instancetype)initWithCallUUID:(NSUUID *)callUUID callUUIDToGroupWith:(nullable NSUUID *)callUUIDToGroupWith
    NS_SWIFT_NAME(init(call:callUUIDToGroupWith:));
- (instancetype)initWithCoder:(NSCoder *)aDecoder;
@property (nonatomic, copy, nullable) NSUUID *callUUIDToGroupWith;
@end
@interface CXSetHeldCallAction : CXCallAction <NSCopying, NSSecureCoding>
- (instancetype)initWithCallUUID:(NSUUID *)callUUID onHold:(BOOL)onHold NS_SWIFT_NAME(init(call:onHold:));
- (instancetype)initWithCoder:(NSCoder *)aDecoder;
@property (nonatomic, getter=isOnHold) BOOL onHold;
@end
@interface CXSetMutedCallAction : CXCallAction <NSCopying, NSSecureCoding>
- (instancetype)initWithCallUUID:(NSUUID *)callUUID muted:(BOOL)muted NS_SWIFT_NAME(init(call:muted:));
- (instancetype)initWithCoder:(NSCoder *)aDecoder;
@property (nonatomic, getter=isMuted) BOOL muted;
@end
@interface CXCall : NSObject
@property (nonatomic, copy, readonly) NSUUID *UUID NS_SWIFT_NAME(uuid);
@property (nonatomic, readonly, getter=isOutgoing) BOOL outgoing;
@property (nonatomic, readonly) BOOL hasConnected;
@property (nonatomic, readonly) BOOL hasEnded;
@property (nonatomic, readonly, getter=isOnHold) BOOL onHold;
- (BOOL)isEqualToCall:(CXCall *)call;
@end
@interface CXCallObserver : NSObject
- (void)setDelegate:(nullable id<CXCallObserverDelegate>)delegate queue:(nullable dispatch_queue_t)queue;
@property (nonatomic, copy, readonly) NSArray<CXCall *> *calls;
@end
@interface CXHandle : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithType:(CXHandleType)type value:(NSString *)value;
@property (nonatomic, readonly) CXHandleType type;
@property (nonatomic, copy, readonly) NSString *value;
- (BOOL)isEqualToHandle:(CXHandle *)handle;
@end
@interface CXCallDirectoryProvider : NSObject
- (void)beginRequestWithExtensionContext:(CXCallDirectoryExtensionContext *)context NS_SWIFT_NAME(beginRequest(with:));
@end
@interface CXCallDirectoryExtensionContext : NSExtensionContext
@property (nonatomic, weak, nullable) id<CXCallDirectoryExtensionContextDelegate> delegate;
- (void)addIdentificationEntryWithNextSequentialPhoneNumber:(CXCallDirectoryPhoneNumber)phoneNumber
    label:(NSString *)label NS_SWIFT_NAME(addIdentificationEntry(withNextSequentialPhoneNumber:label:));
- (void)addBlockingEntryWithNextSequentialPhoneNumber:(CXCallDirectoryPhoneNumber)phoneNumber
    NS_SWIFT_NAME(addBlockingEntry(withNextSequentialPhoneNumber:));
- (void)removeAllBlockingEntries;
- (void)removeAllIdentificationEntries;
- (void)removeBlockingEntryWithPhoneNumber:(CXCallDirectoryPhoneNumber)phoneNumber
    NS_SWIFT_NAME(removeBlockingEntry(withPhoneNumber:));
- (void)removeIdentificationEntryWithPhoneNumber:(CXCallDirectoryPhoneNumber)phoneNumber
    NS_SWIFT_NAME(removeIdentificationEntry(withPhoneNumber:));
@property (nonatomic, readonly, getter=isIncremental) BOOL incremental;
- (void)completeRequestWithCompletionHandler:(void (^_Nullable)(BOOL expired))completion
    NS_SWIFT_NAME(completeRequest(completionHandler:));
@end
@interface CXCallDirectoryManager : NSObject
@property (class, readonly) CXCallDirectoryManager *sharedInstance;
- (void)getEnabledStatusForExtensionWithIdentifier:(NSString *)identifier
    completionHandler:(void (^)(CXCallDirectoryEnabledStatus enabledStatus, NSError *_Nullable error))completion
    NS_SWIFT_NAME(getEnabledStatusForExtension(withIdentifier:completionHandler:));
- (void)reloadExtensionWithIdentifier:(NSString *)identifier
    completionHandler:(void (^_Nullable)(NSError *_Nullable error))completion
    NS_SWIFT_NAME(reloadExtension(withIdentifier:completionHandler:));
- (void)openSettingsWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completion
    NS_SWIFT_NAME(openSettings(completionHandler:));
@end
NS_ASSUME_NONNULL_END
#endif
