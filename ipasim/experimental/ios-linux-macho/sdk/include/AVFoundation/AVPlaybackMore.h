// What goes with a player: other films in between, players that keep together, and what is chosen by itself.
#ifndef APX_AVPLAYBACKMORE_H
#define APX_AVPLAYBACKMORE_H
#import <AVFoundation/AVFoundation.h>
NS_ASSUME_NONNULL_BEGIN

// ---- Interstitials ----
typedef NS_OPTIONS(NSUInteger, AVPlayerInterstitialEventRestrictions) {  // UNDOCUMENTED: the numbers
  AVPlayerInterstitialEventRestrictionNone = 0,
  AVPlayerInterstitialEventRestrictionConstrainsSeekingForwardInPrimaryContent = 1 << 0,
  AVPlayerInterstitialEventRestrictionRequiresPlaybackAtPreferredRateForAdvancement = 1 << 1,
} NS_SWIFT_NAME(AVPlayerInterstitialEvent.Restrictions);
typedef NS_ENUM(NSInteger, AVPlayerInterstitialEventTimelineOccupancy) {
  AVPlayerInterstitialEventTimelineOccupancySinglePoint,
  AVPlayerInterstitialEventTimelineOccupancyFill,
} NS_SWIFT_NAME(AVPlayerInterstitialEvent.TimelineOccupancy);
typedef NS_ENUM(NSInteger, AVPlayerInterstitialEventAssetListResponseStatus) {
  AVPlayerInterstitialEventAssetListResponseStatusAvailable,
  AVPlayerInterstitialEventAssetListResponseStatusCleared,
  AVPlayerInterstitialEventAssetListResponseStatusUnavailable,
} NS_SWIFT_NAME(AVPlayerInterstitialEvent.AssetListResponseStatus);
typedef NSString *AVPlayerInterstitialEventCue NS_TYPED_ENUM NS_SWIFT_NAME(AVPlayerInterstitialEvent.Cue);
FOUNDATION_EXPORT AVPlayerInterstitialEventCue const AVPlayerInterstitialEventNoCue, AVPlayerInterstitialEventJoinCue, AVPlayerInterstitialEventLeaveCue;
@interface AVPlayerInterstitialEvent : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)interstitialEventWithPrimaryItem:(AVPlayerItem *)primaryItem time:(CMTime)time;
+ (instancetype)interstitialEventWithPrimaryItem:(AVPlayerItem *)primaryItem date:(NSDate *)date;
+ (instancetype)interstitialEventWithPrimaryItem:(AVPlayerItem *)primaryItem identifier:(nullable NSString *)identifier time:(CMTime)time
                                   templateItems:(NSArray<AVPlayerItem *> *)templateItems restrictions:(AVPlayerInterstitialEventRestrictions)restrictions
                                resumptionOffset:(CMTime)resumptionOffset playoutLimit:(CMTime)playoutLimit userDefinedAttributes:(nullable NSDictionary *)userDefinedAttributes NS_REFINED_FOR_SWIFT;
+ (instancetype)interstitialEventWithPrimaryItem:(AVPlayerItem *)primaryItem identifier:(nullable NSString *)identifier date:(NSDate *)date
                                   templateItems:(NSArray<AVPlayerItem *> *)templateItems restrictions:(AVPlayerInterstitialEventRestrictions)restrictions
                                resumptionOffset:(CMTime)resumptionOffset playoutLimit:(CMTime)playoutLimit userDefinedAttributes:(nullable NSDictionary *)userDefinedAttributes NS_REFINED_FOR_SWIFT;
@property (nonatomic, weak, readonly, nullable) AVPlayerItem *primaryItem;
@property (nonatomic, readonly, nullable) NSDictionary *assetListResponse;
// Those of a schedule raise when they are changed; a copy can be.
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic) CMTime time;
@property (nonatomic, copy, nullable) NSDate *date;
@property (nonatomic, copy) NSArray<AVPlayerItem *> *templateItems;
@property (nonatomic) AVPlayerInterstitialEventRestrictions restrictions;
@property (nonatomic) CMTime resumptionOffset, playoutLimit, plannedDuration;
@property (nonatomic) BOOL alignsStartWithPrimarySegmentBoundary, alignsResumptionWithPrimarySegmentBoundary, willPlayOnce, supplementsPrimaryContent, contentMayVary;
@property (nonatomic, copy) AVPlayerInterstitialEventCue cue;
@property (nonatomic, copy, null_resettable) NSDictionary *userDefinedAttributes;
@property (nonatomic) AVPlayerInterstitialEventTimelineOccupancy timelineOccupancy;
@end
@interface AVPlayerInterstitialEventMonitor : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)interstitialEventMonitorWithPrimaryPlayer:(AVPlayer *)primaryPlayer;
- (instancetype)initWithPrimaryPlayer:(AVPlayer *)primaryPlayer;
@property (nonatomic, weak, readonly, nullable) AVPlayer *primaryPlayer;
@property (nonatomic, readonly) AVQueuePlayer *interstitialPlayer;
@property (readonly, copy) NSArray<AVPlayerInterstitialEvent *> *events;
@property (readonly, nullable) AVPlayerInterstitialEvent *currentEvent;
@end
@interface AVPlayerInterstitialEventController : AVPlayerInterstitialEventMonitor
+ (instancetype)interstitialEventControllerWithPrimaryPlayer:(AVPlayer *)primaryPlayer;
@property (copy, null_resettable) NSArray<AVPlayerInterstitialEvent *> *events;
- (void)cancelCurrentEventWithResumptionOffset:(CMTime)resumptionOffset;
- (void)skipCurrentEvent;
@end
FOUNDATION_EXPORT NSNotificationName const AVPlayerInterstitialEventMonitorEventsDidChangeNotification NS_SWIFT_NAME(AVPlayerInterstitialEventMonitor.eventsDidChangeNotification);
FOUNDATION_EXPORT NSNotificationName const AVPlayerInterstitialEventMonitorCurrentEventDidChangeNotification NS_SWIFT_NAME(AVPlayerInterstitialEventMonitor.currentEventDidChangeNotification);
FOUNDATION_EXPORT NSNotificationName const AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeNotification
    NS_SWIFT_NAME(AVPlayerInterstitialEventMonitor.assetListResponseStatusDidChangeNotification);
FOUNDATION_EXPORT NSString *const AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeEventKey NS_SWIFT_NAME(AVPlayerInterstitialEventMonitor.assetListResponseStatusDidChangeEventKey);
FOUNDATION_EXPORT NSString *const AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeStatusKey NS_SWIFT_NAME(AVPlayerInterstitialEventMonitor.assetListResponseStatusDidChangeStatusKey);
FOUNDATION_EXPORT NSString *const AVPlayerInterstitialEventMonitorAssetListResponseStatusDidChangeErrorKey NS_SWIFT_NAME(AVPlayerInterstitialEventMonitor.assetListResponseStatusDidChangeErrorKey);
FOUNDATION_EXPORT NSNotificationName const AVPlayerInterstitialEventMonitorInterstitialEventDidFinishNotification
    NS_SWIFT_NAME(AVPlayerInterstitialEventMonitor.interstitialEventDidFinishNotification);
FOUNDATION_EXPORT NSString *const AVPlayerInterstitialEventMonitorInterstitialEventDidFinishEventKey NS_SWIFT_NAME(AVPlayerInterstitialEventMonitor.interstitialEventDidFinishEventKey);
FOUNDATION_EXPORT NSString *const AVPlayerInterstitialEventMonitorInterstitialEventDidFinishPlayoutTimeKey NS_SWIFT_NAME(AVPlayerInterstitialEventMonitor.interstitialEventDidFinishPlayoutTimeKey);
FOUNDATION_EXPORT NSString *const AVPlayerInterstitialEventMonitorInterstitialEventDidFinishDidPlayEntireEventKey
    NS_SWIFT_NAME(AVPlayerInterstitialEventMonitor.interstitialEventDidFinishDidPlayEntireEventKey);
@interface AVPlayerItem (ApxInterstitials)
@property (nonatomic) BOOL automaticallyHandlesInterstitialEvents;  // those that a stream's playlist asks for
@property (nonatomic, readonly, nullable) AVPlayerItem *templatePlayerItem;
@end

// ---- Playing together ----
typedef NSString *AVCoordinatedPlaybackSuspensionReason NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(AVCoordinatedPlaybackSuspension.Reason);
FOUNDATION_EXPORT AVCoordinatedPlaybackSuspensionReason const AVCoordinatedPlaybackSuspensionReasonAudioSessionInterrupted,
    AVCoordinatedPlaybackSuspensionReasonStallRecovery, AVCoordinatedPlaybackSuspensionReasonPlayingInterstitial, AVCoordinatedPlaybackSuspensionReasonCoordinatedPlaybackNotPossible,
    AVCoordinatedPlaybackSuspensionReasonUserActionRequired, AVCoordinatedPlaybackSuspensionReasonUserIsChangingCurrentTime;
@interface AVCoordinatedPlaybackSuspension : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) AVCoordinatedPlaybackSuspensionReason reason;
@property (nonatomic, readonly) NSDate *beginDate;
- (void)end;
- (void)endProposingNewTime:(CMTime)time NS_SWIFT_NAME(end(proposingNewTime:));
@end
@interface AVCoordinatedPlaybackParticipant : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) NSArray<AVCoordinatedPlaybackSuspensionReason> *suspensionReasons;
@property (nonatomic, readonly, getter=isReadyToPlay) BOOL readyToPlay;
@property (nonatomic, readonly) NSUUID *identifier;
@end
// Nobody is on a call with this phone, so there are no other participants, and a player is alone unless a medium of the app itself joins it to others.
@interface AVPlaybackCoordinator : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) NSArray<AVCoordinatedPlaybackParticipant *> *otherParticipants;
@property (nonatomic, readonly) NSArray<AVCoordinatedPlaybackSuspensionReason> *suspensionReasons;
@property (nonatomic, copy) NSArray<AVCoordinatedPlaybackSuspensionReason> *suspensionReasonsThatTriggerWaiting;
@property (nonatomic) BOOL pauseSnapsToMediaTimeOfOriginator;
- (AVCoordinatedPlaybackSuspension *)beginSuspensionForReason:(AVCoordinatedPlaybackSuspensionReason)suspensionReason;
- (CMTime)expectedItemTimeAtHostTime:(CMTime)hostClockTime;
- (void)setParticipantLimit:(NSInteger)participantLimit forWaitingOutSuspensionsWithReason:(AVCoordinatedPlaybackSuspensionReason)reason;
- (NSInteger)participantLimitForWaitingOutSuspensionsWithReason:(AVCoordinatedPlaybackSuspensionReason)reason;
@end
FOUNDATION_EXPORT NSNotificationName const AVPlaybackCoordinatorOtherParticipantsDidChangeNotification NS_SWIFT_NAME(AVPlaybackCoordinator.otherParticipantsDidChangeNotification);
FOUNDATION_EXPORT NSNotificationName const AVPlaybackCoordinatorSuspensionReasonsDidChangeNotification NS_SWIFT_NAME(AVPlaybackCoordinator.suspensionReasonsDidChangeNotification);
@class AVPlayerPlaybackCoordinator;
@protocol AVPlayerPlaybackCoordinatorDelegate <NSObject>
@optional
- (NSString *)playbackCoordinator:(AVPlayerPlaybackCoordinator *)coordinator identifierForPlayerItem:(AVPlayerItem *)playerItem NS_SWIFT_NAME(playbackCoordinator(_:identifierFor:));
- (NSArray<NSValue *> *)playbackCoordinator:(AVPlayerPlaybackCoordinator *)coordinator interstitialTimeRangesForPlayerItem:(AVPlayerItem *)playerItem
    NS_SWIFT_NAME(playbackCoordinator(_:interstitialTimeRangesFor:));
@end
@interface AVPlaybackCoordinationMedium : NSObject
@property (nonatomic, readonly) NSArray<AVPlayerPlaybackCoordinator *> *connectedPlaybackCoordinators;
@end
@interface AVPlayerPlaybackCoordinator : AVPlaybackCoordinator
@property (nonatomic, weak, readonly, nullable) AVPlayer *player;
@property (weak, nullable) id<AVPlayerPlaybackCoordinatorDelegate> delegate;
- (BOOL)coordinateUsingCoordinationMedium:(nullable AVPlaybackCoordinationMedium *)coordinationMedium error:(NSError **)error NS_SWIFT_NAME(coordinate(using:));
@property (nonatomic, readonly, nullable) AVPlaybackCoordinationMedium *playbackCoordinationMedium;
@end
@interface AVPlayer (ApxTogether)
@property (strong, readonly) AVPlayerPlaybackCoordinator *playbackCoordinator;
@end

// ---- What is chosen by itself ----
@interface AVPlayerMediaSelectionCriteria : NSObject
- (instancetype)initWithPreferredLanguages:(nullable NSArray<NSString *> *)preferredLanguages preferredMediaCharacteristics:(nullable NSArray<AVMediaCharacteristic> *)preferredMediaCharacteristics;
- (instancetype)initWithPrincipalMediaCharacteristics:(nullable NSArray<AVMediaCharacteristic> *)principalMediaCharacteristics preferredLanguages:(nullable NSArray<NSString *> *)preferredLanguages
                        preferredMediaCharacteristics:(nullable NSArray<AVMediaCharacteristic> *)preferredMediaCharacteristics;
@property (nonatomic, readonly, nullable) NSArray<NSString *> *preferredLanguages;
@property (nonatomic, readonly, nullable) NSArray<AVMediaCharacteristic> *preferredMediaCharacteristics, *principalMediaCharacteristics;
@end
@interface AVPlayer (ApxCriteria)
- (void)setMediaSelectionCriteria:(nullable AVPlayerMediaSelectionCriteria *)criteria forMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
- (nullable AVPlayerMediaSelectionCriteria *)mediaSelectionCriteriaForMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
@end

// Whether there is anything else to play on. There never is.
@interface AVRouteDetector : NSObject
@property (nonatomic, getter=isRouteDetectionEnabled) BOOL routeDetectionEnabled;
@property (nonatomic, readonly) BOOL multipleRoutesDetected;
@property (nonatomic) BOOL detectsCustomRoutes;
@end
NS_ASSUME_NONNULL_END
#endif
