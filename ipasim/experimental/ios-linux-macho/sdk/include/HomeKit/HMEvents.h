// Triggers by events, cameras and the setup of accessories. HomeKit.h imports it.
// UNDOCUMENTED: the numbers of the enums, in the order of the documentation.
#ifndef APX_HMEVENTS_H
#define APX_HMEVENTS_H
#import <HomeKit/HomeKit.h>
#import <UIKit/UIKit.h>
#import <CoreLocation/CoreLocation.h>
#import <Matter/Matter.h>
NS_ASSUME_NONNULL_BEGIN
@interface HMNumberRange : NSObject
+ (instancetype)numberRangeWithMinValue:(NSNumber *)minValue maxValue:(NSNumber *)maxValue;
+ (instancetype)numberRangeWithMinValue:(NSNumber *)minValue;
+ (instancetype)numberRangeWithMaxValue:(NSNumber *)maxValue;
@property (nonatomic, readonly, nullable) NSNumber *minValue, *maxValue;
@end

@interface HMEvent : NSObject
@property (nonatomic, copy, readonly) NSUUID *uniqueIdentifier;
+ (BOOL)isSupportedForHome:(HMHome *)home;
@end
@interface HMTimeEvent : HMEvent
@end
@interface HMCalendarEvent : HMTimeEvent <NSMutableCopying>
- (instancetype)initWithFireDateComponents:(NSDateComponents *)fireDateComponents NS_SWIFT_NAME(init(fire:));
@property (nonatomic, strong, readonly) NSDateComponents *fireDateComponents;
@end
@interface HMMutableCalendarEvent : HMCalendarEvent
@property (nonatomic, strong, readwrite) NSDateComponents *fireDateComponents;
@end
typedef NSString *HMSignificantEvent NS_TYPED_ENUM;
FOUNDATION_EXPORT HMSignificantEvent const HMSignificantEventSunrise, HMSignificantEventSunset;
@interface HMSignificantTimeEvent : HMTimeEvent <NSMutableCopying>
- (instancetype)initWithSignificantEvent:(HMSignificantEvent)significantEvent offset:(nullable NSDateComponents *)offset;
@property (nonatomic, strong, readonly) HMSignificantEvent significantEvent;
@property (nonatomic, strong, readonly, nullable) NSDateComponents *offset;
@end
@interface HMMutableSignificantTimeEvent : HMSignificantTimeEvent
@property (nonatomic, strong, readwrite) HMSignificantEvent significantEvent;
@property (nonatomic, strong, readwrite, nullable) NSDateComponents *offset;
@end
@interface HMDurationEvent : HMTimeEvent <NSMutableCopying>
- (instancetype)initWithDuration:(NSTimeInterval)duration;
@property (nonatomic, readonly) NSTimeInterval duration;
@end
@interface HMMutableDurationEvent : HMDurationEvent
@property (nonatomic, readwrite) NSTimeInterval duration;
@end
@interface HMCharacteristicEvent<TriggerValueType : id<NSCopying>> : HMEvent <NSMutableCopying>
- (instancetype)initWithCharacteristic:(HMCharacteristic *)characteristic triggerValue:(nullable TriggerValueType)triggerValue;
@property (nonatomic, strong, readonly) HMCharacteristic *characteristic;
@property (nonatomic, copy, readonly, nullable) TriggerValueType triggerValue;
- (void)updateTriggerValue:(nullable TriggerValueType)triggerValue completionHandler:(void (^)(NSError *_Nullable error))completion;
@end
@interface HMMutableCharacteristicEvent<TriggerValueType : id<NSCopying>> : HMCharacteristicEvent
@property (nonatomic, strong, readwrite) HMCharacteristic *characteristic;
@property (nonatomic, copy, readwrite, nullable) TriggerValueType triggerValue;
@end
@interface HMCharacteristicThresholdRangeEvent : HMEvent <NSMutableCopying>
- (instancetype)initWithCharacteristic:(HMCharacteristic *)characteristic thresholdRange:(HMNumberRange *)thresholdRange;
@property (nonatomic, strong, readonly) HMCharacteristic *characteristic;
@property (nonatomic, copy, readonly) HMNumberRange *thresholdRange;
@end
@interface HMMutableCharacteristicThresholdRangeEvent : HMCharacteristicThresholdRangeEvent
@property (nonatomic, strong, readwrite) HMCharacteristic *characteristic;
@property (nonatomic, copy, readwrite) HMNumberRange *thresholdRange;
@end
@interface HMLocationEvent : HMEvent <NSMutableCopying>
- (instancetype)initWithRegion:(CLRegion *)region;
@property (nonatomic, strong, readonly, nullable) CLRegion *region;
- (void)updateRegion:(CLRegion *)region completionHandler:(void (^)(NSError *_Nullable error))completion;
@end
@interface HMMutableLocationEvent : HMLocationEvent
@property (nonatomic, strong, readwrite, nullable) CLRegion *region;
@end
typedef NS_ENUM(NSUInteger, HMPresenceEventType) {
  HMPresenceEventTypeEveryEntry = 1, HMPresenceEventTypeEveryExit, HMPresenceEventTypeFirstEntry, HMPresenceEventTypeLastExit,
  HMPresenceEventTypeAtHome = HMPresenceEventTypeFirstEntry, HMPresenceEventTypeNotAtHome = HMPresenceEventTypeLastExit
};
typedef NS_ENUM(NSUInteger, HMPresenceEventUserType) {
  HMPresenceEventUserTypeCurrentUser = 1, HMPresenceEventUserTypeHomeUsers, HMPresenceEventUserTypeCustomUsers
};
@interface HMPresenceEvent : HMEvent <NSMutableCopying>
- (instancetype)initWithPresenceEventType:(HMPresenceEventType)presenceEventType presenceUserType:(HMPresenceEventUserType)presenceUserType;
@property (nonatomic, readonly) HMPresenceEventType presenceEventType;
@property (nonatomic, readonly) HMPresenceEventUserType presenceUserType;
@end
@interface HMMutablePresenceEvent : HMPresenceEvent
@property (nonatomic, readwrite) HMPresenceEventType presenceEventType;
@property (nonatomic, readwrite) HMPresenceEventUserType presenceUserType;
@end

typedef NS_ENUM(NSUInteger, HMEventTriggerActivationState) {
  HMEventTriggerActivationStateDisabled, HMEventTriggerActivationStateDisabledNoHomeHub, HMEventTriggerActivationStateDisabledNoCompatibleHomeHub,
  HMEventTriggerActivationStateDisabledNoLocationServicesAuthorization, HMEventTriggerActivationStateEnabled
};
@interface HMEventTrigger : HMTrigger
- (instancetype)initWithName:(NSString *)name events:(NSArray<HMEvent *> *)events predicate:(nullable NSPredicate *)predicate;
- (instancetype)initWithName:(NSString *)name events:(NSArray<HMEvent *> *)events endEvents:(nullable NSArray<HMEvent *> *)endEvents
    recurrences:(nullable NSArray<NSDateComponents *> *)recurrences predicate:(nullable NSPredicate *)predicate;
@property (nonatomic, copy, readonly) NSArray<HMEvent *> *events, *endEvents;
@property (nonatomic, copy, readonly, nullable) NSPredicate *predicate;
@property (nonatomic, copy, readonly, nullable) NSArray<NSDateComponents *> *recurrences;
@property (nonatomic, readonly) BOOL executeOnce;
@property (nonatomic, readonly) HMEventTriggerActivationState triggerActivationState;
- (void)addEvent:(HMEvent *)event completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)removeEvent:(HMEvent *)event completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)updateEvents:(NSArray<HMEvent *> *)events completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)updateEndEvents:(NSArray<HMEvent *> *)endEvents completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)updatePredicate:(nullable NSPredicate *)predicate completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)updateRecurrences:(nullable NSArray<NSDateComponents *> *)recurrences completionHandler:(void (^)(NSError *_Nullable error))completion;
- (void)updateExecuteOnce:(BOOL)executeOnce completionHandler:(void (^)(NSError *_Nullable error))completion;
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringBeforeSignificantEvent:(HMSignificantTimeEvent *)significantEvent
    NS_SWIFT_NAME(predicateForEvaluatingTriggerOccurring(before:));
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringAfterSignificantEvent:(HMSignificantTimeEvent *)significantEvent
    NS_SWIFT_NAME(predicateForEvaluatingTriggerOccurring(after:));
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringBetweenSignificantEvent:(HMSignificantTimeEvent *)firstSignificantEvent
    secondSignificantEvent:(HMSignificantTimeEvent *)secondSignificantEvent NS_SWIFT_NAME(predicateForEvaluatingTriggerOccurringBetween(_:secondSignificantEvent:));
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringBeforeSignificantEvent:(HMSignificantEvent)significantEvent applyingOffset:(nullable NSDateComponents *)offset;
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringAfterSignificantEvent:(HMSignificantEvent)significantEvent applyingOffset:(nullable NSDateComponents *)offset;
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringBeforeDateWithComponents:(NSDateComponents *)dateComponents;
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringOnDateWithComponents:(NSDateComponents *)dateComponents;
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringAfterDateWithComponents:(NSDateComponents *)dateComponents;
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringBetweenDateWithComponents:(NSDateComponents *)firstDateComponents
    secondDateWithComponents:(NSDateComponents *)secondDateWithComponents;
+ (NSPredicate *)predicateForEvaluatingTriggerWithCharacteristic:(HMCharacteristic *)characteristic relatedBy:(NSPredicateOperatorType)operatorType toValue:(id)value;
+ (NSPredicate *)predicateForEvaluatingTriggerWithPresence:(HMPresenceEvent *)presenceEvent;
@end

// ---- Setting up an accessory ----
@interface HMAccessoryOwnershipToken : NSObject
- (nullable instancetype)initWithData:(NSData *)data;
@end
@interface HMAccessorySetupPayload : NSObject
- (nullable instancetype)initWithURL:(nullable NSURL *)setupPayloadURL;
- (nullable instancetype)initWithURL:(NSURL *)setupPayloadURL ownershipToken:(nullable HMAccessoryOwnershipToken *)ownershipToken;
@end
@interface HMAccessorySetupRequest : NSObject <NSCopying>
@property (nonatomic, copy, nullable) HMAccessorySetupPayload *payload;
@property (nonatomic, copy, nullable) NSUUID *homeUniqueIdentifier, *suggestedRoomUniqueIdentifier;
@property (nonatomic, copy, nullable) NSString *suggestedAccessoryName;
@property (nonatomic, strong, nullable) MTRSetupPayload *matterPayload;
@end
@interface HMAccessorySetupResult : NSObject <NSCopying>  // never made
@property (nonatomic, copy, readonly) NSUUID *homeUniqueIdentifier;
@property (nonatomic, copy, readonly) NSArray<NSUUID *> *accessoryUniqueIdentifiers;
@end
@interface HMAccessorySetupManager : NSObject
@property (class, nonatomic, readonly, getter=isSupported) BOOL supported;
- (void)performAccessorySetupUsingRequest:(HMAccessorySetupRequest *)request
    completionHandler:(void (^)(HMAccessorySetupResult *_Nullable result, NSError *_Nullable error))completion;
@end

// What a home asks the maker's app for: none is ever sent.
@interface HMAddAccessoryRequest : NSObject
@property (nonatomic, strong, readonly) HMHome *home;
@property (nonatomic, strong, readonly) HMAccessoryCategory *accessoryCategory;
@property (nonatomic, readonly) NSString *accessoryName;
@property (nonatomic, assign, readonly) BOOL requiresOwnershipToken, requiresSetupPayloadURL;
- (nullable HMAccessorySetupPayload *)payloadWithOwnershipToken:(HMAccessoryOwnershipToken *)ownershipToken NS_SWIFT_NAME(makePayload(ownershipToken:));
- (nullable HMAccessorySetupPayload *)payloadWithURL:(NSURL *)setupPayloadURL ownershipToken:(HMAccessoryOwnershipToken *)ownershipToken
    NS_SWIFT_NAME(makePayload(url:ownershipToken:));
@end
@interface HMHome (ApxSetup)
- (void)addAndSetupAccessoriesWithPayload:(HMAccessorySetupPayload *)payload
    completionHandler:(void (^)(NSArray<HMAccessory *> *_Nullable accessories, NSError *_Nullable error))completion
    NS_SWIFT_NAME(addAndSetupAccessories(with:completionHandler:));
@end

// Whether a router keeps an accessory from the network: of an accessory in a home, so none is ever made.
@class HMNetworkConfigurationProfile;
@protocol HMNetworkConfigurationProfileDelegate <NSObject>
@optional
- (void)profileDidUpdateNetworkAccessMode:(HMNetworkConfigurationProfile *)profile;
@end
@interface HMNetworkConfigurationProfile : HMAccessoryProfile
@property (nonatomic, assign, readonly, getter=isNetworkAccessRestricted) BOOL networkAccessRestricted;
@property (nonatomic, weak, nullable) id<HMNetworkConfigurationProfileDelegate> delegate;
@end

// ---- Cameras: of an accessory, so none is ever made; the view shows nothing ----
@interface HMCameraSource : NSObject
@property (nonatomic, readonly) double aspectRatio;
@end
@interface HMCameraSnapshot : HMCameraSource
@property (nonatomic, copy, readonly) NSDate *captureDate;
@end
typedef NS_ENUM(NSUInteger, HMCameraAudioStreamSetting) {
  HMCameraAudioStreamSettingMuted = 1, HMCameraAudioStreamSettingIncomingAudioAllowed, HMCameraAudioStreamSettingBidirectionalAudioAllowed
};
typedef NS_ENUM(NSUInteger, HMCameraStreamState) {
  HMCameraStreamStateStarting = 1, HMCameraStreamStateStreaming, HMCameraStreamStateStopping, HMCameraStreamStateNotStreaming
};
@interface HMCameraStream : HMCameraSource
@property (nonatomic, readonly) HMCameraAudioStreamSetting audioStreamSetting;
- (void)updateAudioStreamSetting:(HMCameraAudioStreamSetting)audioStreamSetting completionHandler:(void (^)(NSError *_Nullable error))completion;
@end
@interface HMCameraControl : NSObject
@end
@class HMCameraStreamControl, HMCameraSnapshotControl;
@protocol HMCameraStreamControlDelegate <NSObject>
@optional
- (void)cameraStreamControlDidStartStream:(HMCameraStreamControl *)cameraStreamControl;
- (void)cameraStreamControl:(HMCameraStreamControl *)cameraStreamControl didStopStreamWithError:(nullable NSError *)error;
@end
@interface HMCameraStreamControl : HMCameraControl
@property (nonatomic, weak, nullable) id<HMCameraStreamControlDelegate> delegate;
@property (nonatomic, readonly) HMCameraStreamState streamState;
@property (nonatomic, strong, readonly, nullable) HMCameraStream *cameraStream;
- (void)startStream;
- (void)stopStream;
@end
@protocol HMCameraSnapshotControlDelegate <NSObject>
@optional
- (void)cameraSnapshotControl:(HMCameraSnapshotControl *)cameraSnapshotControl didTakeSnapshot:(nullable HMCameraSnapshot *)snapshot error:(nullable NSError *)error;
- (void)cameraSnapshotControlDidUpdateMostRecentSnapshot:(HMCameraSnapshotControl *)cameraSnapshotControl;
@end
@interface HMCameraSnapshotControl : HMCameraControl
@property (nonatomic, weak, nullable) id<HMCameraSnapshotControlDelegate> delegate;
@property (nonatomic, strong, readonly, nullable) HMCameraSnapshot *mostRecentSnapshot;
- (void)takeSnapshot;
@end
@interface HMCameraSettingsControl : HMCameraControl
@property (nonatomic, strong, readonly, nullable) HMCharacteristic *nightVision, *currentHorizontalTilt, *targetHorizontalTilt, *currentVerticalTilt,
    *targetVerticalTilt, *opticalZoom, *digitalZoom, *imageRotation, *imageMirroring;
@end
@interface HMCameraAudioControl : HMCameraControl
@property (nonatomic, strong, readonly, nullable) HMCharacteristic *mute, *volume;
@end
@interface HMCameraProfile : HMAccessoryProfile
@property (nonatomic, strong, readonly, nullable) HMCameraStreamControl *streamControl;
@property (nonatomic, strong, readonly, nullable) HMCameraSnapshotControl *snapshotControl;
@property (nonatomic, strong, readonly, nullable) HMCameraSettingsControl *settingsControl;
@property (nonatomic, strong, readonly, nullable) HMCameraAudioControl *speakerControl, *microphoneControl;
@end
NS_SWIFT_UI_ACTOR
@interface HMCameraView : UIView
@property (nonatomic, strong, nullable) HMCameraSource *cameraSource;
@end
@interface HMAccessory (ApxCamera)
@property (nonatomic, copy, readonly, nullable) NSArray<HMCameraProfile *> *cameraProfiles;
@end
NS_ASSUME_NONNULL_END
#endif
