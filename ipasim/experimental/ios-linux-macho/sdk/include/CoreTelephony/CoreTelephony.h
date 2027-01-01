#ifndef APX_CORETELEPHONY_H
#define APX_CORETELEPHONY_H
#import <Foundation/Foundation.h>
// A phone without a SIM card.
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString *const CTRadioAccessTechnologyGPRS,
    *const CTRadioAccessTechnologyEdge, *const CTRadioAccessTechnologyWCDMA,
                                            *const CTRadioAccessTechnologyHSDPA,
                                                *const CTRadioAccessTechnologyHSUPA,
                                                    *const CTRadioAccessTechnologyCDMA1x,
                                                        *const CTRadioAccessTechnologyLTE,
                                                            *const CTRadioAccessTechnologyNR,
                                                                *const CTRadioAccessTechnologyNRNSA;
FOUNDATION_EXPORT NSNotificationName const CTServiceRadioAccessTechnologyDidChangeNotification;
FOUNDATION_EXPORT NSString *const CTRadioAccessTechnologyCDMAEVDORev0, *const CTRadioAccessTechnologyCDMAEVDORevA,
    *const CTRadioAccessTechnologyCDMAEVDORevB, *const CTRadioAccessTechnologyeHRPD;
FOUNDATION_EXPORT NSString *const CTCallStateDialing, *const CTCallStateIncoming, *const CTCallStateConnected,
    *const CTCallStateDisconnected;
FOUNDATION_EXPORT NSNotificationName const CTRadioAccessTechnologyDidChangeNotification, CTSubscriberTokenRefreshed;
typedef NS_ENUM(NSUInteger, CTCellularPlanProvisioningAddPlanResult) {
  CTCellularPlanProvisioningAddPlanResultFail,
  CTCellularPlanProvisioningAddPlanResultSuccess,
  CTCellularPlanProvisioningAddPlanResultUnknown,
  CTCellularPlanProvisioningAddPlanResultCancel,
};
typedef NS_ENUM(NSUInteger, CTCellularDataRestrictedState) {
  kCTCellularDataNotRestricted NS_SWIFT_NAME(notRestricted),
  kCTCellularDataRestricted NS_SWIFT_NAME(restricted),
  kCTCellularDataRestrictedStateUnknown NS_SWIFT_NAME(restrictedStateUnknown),
};
typedef void (^CellularDataRestrictionDidUpdateNotifier)(CTCellularDataRestrictedState state);
@class CTSubscriber, CTTelephonyNetworkInfo;
@protocol CTTelephonyNetworkInfoDelegate <NSObject>
@optional
- (void)dataServiceIdentifierDidChange:(NSString *)identifier;
@end
@protocol CTSubscriberDelegate <NSObject>
- (void)subscriberTokenRefreshed:(CTSubscriber *)subscriber;
@end
@interface CTCarrier : NSObject
@property (nonatomic, readonly, nullable) NSString *carrierName;
@property (nonatomic, readonly, nullable) NSString *mobileCountryCode;
@property (nonatomic, readonly, nullable) NSString *mobileNetworkCode;
@property (nonatomic, readonly, nullable) NSString *isoCountryCode;
@property (nonatomic, readonly) BOOL allowsVOIP;
@end
@interface CTTelephonyNetworkInfo : NSObject
@property (readonly, nullable) NSDictionary<NSString *, CTCarrier *> *serviceSubscriberCellularProviders;
@property (readonly, nullable) CTCarrier *subscriberCellularProvider;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, NSString *> *serviceCurrentRadioAccessTechnology;
@property (nonatomic, readonly, nullable) NSString *currentRadioAccessTechnology;
@property (nonatomic, readonly, nullable) NSString *dataServiceIdentifier;
@property (weak, nullable) id<CTTelephonyNetworkInfoDelegate> delegate;
@property (nonatomic, copy, nullable) void (^subscriberCellularProviderDidUpdateNotifier)(CTCarrier *carrier);
@property (nonatomic, copy, nullable) void (^serviceSubscriberCellularProvidersDidUpdateNotifier)(NSString *service);
@end
@interface CTCellularPlanProvisioningRequest : NSObject <NSSecureCoding>
@property (nonatomic, copy) NSString *address;
@property (nonatomic, copy, nullable) NSString *matchingID;
@property (nonatomic, copy, nullable) NSString *OID NS_SWIFT_NAME(oid);
@property (nonatomic, copy, nullable) NSString *confirmationCode;
@property (nonatomic, copy, nullable) NSString *ICCID NS_SWIFT_NAME(iccid);
@property (nonatomic, copy, nullable) NSString *EID NS_SWIFT_NAME(eid);
@end
typedef NS_ENUM(NSInteger, CTCellularPlanCapability) { CTCellularPlanCapabilityDataAndVoice, CTCellularPlanCapabilityDataOnly };
NS_SWIFT_NAME(CTCellularPlanProperties.lifecycle)
@interface CTCellularPlanLifecycleProperties : NSObject <NSSecureCoding>
@property (nonatomic, strong) NSDateComponents *expirationDate;
@end
@interface CTCellularPlanProperties : NSObject <NSSecureCoding>
@property (nonatomic, copy, nullable) NSString *associatedIccid;
@property (nonatomic) CTCellularPlanCapability simCapability;
@property (nonatomic, copy) NSArray<NSString *> *supportedRegionCodes NS_REFINED_FOR_SWIFT;
@property (nonatomic, strong, nullable) CTCellularPlanLifecycleProperties *lifecycleProperties;
@end
@interface CTCellularPlanProvisioning : NSObject
- (BOOL)supportsCellularPlan;
@property (nonatomic, readonly) BOOL supportsEmbeddedSIM;
- (void)addPlanWith:(CTCellularPlanProvisioningRequest *)request
    completionHandler:(void (^)(CTCellularPlanProvisioningAddPlanResult result))completionHandler
    NS_SWIFT_NAME(addPlan(with:completionHandler:));
- (void)addPlanWithRequest:(CTCellularPlanProvisioningRequest *)request properties:(nullable CTCellularPlanProperties *)properties
    completionHandler:(void (^)(CTCellularPlanProvisioningAddPlanResult result))completionHandler NS_SWIFT_NAME(addPlan(request:properties:completionHandler:));
- (void)updateCellularPlanProperties:(CTCellularPlanProperties *)properties completionHandler:(void (^)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(update(_:completionHandler:));
@end
typedef NS_ENUM(NSInteger, CTCellularPlanStatusAuthorization) {
  CTCellularPlanStatusAuthorizationAuthorized, CTCellularPlanStatusAuthorizationNotAuthorized, CTCellularPlanStatusAuthorizationNotSupported, CTCellularPlanStatusAuthorizationRestricted
};
typedef NS_ENUM(NSInteger, CTCellularPlanStatusAvailability) { CTCellularPlanStatusAvailabilityAvailable, CTCellularPlanStatusAvailabilityUnavailable };
typedef NS_ENUM(NSInteger, CTCellularPlanStatusAvailabilityConfidence) { CTCellularPlanStatusAvailabilityConfidenceHigh, CTCellularPlanStatusAvailabilityConfidenceLow };
@interface CTCellularPlanStatus : NSObject
+ (void)getTokenWithCompletion:(void (^)(NSString *_Nullable token, NSError *_Nullable error))completionHandler;
+ (void)checkValidityOfToken:(NSString *)token completionHandler:(void (^)(BOOL isValid, NSError *_Nullable error))completionHandler NS_SWIFT_NAME(checkValidity(ofToken:completionHandler:));
+ (void)requestAuthorizationForPhoneNumber:(NSString *)phoneNumber completion:(void (^)(CTCellularPlanStatusAuthorization status, NSError *_Nullable error))completionHandler;
+ (void)getAuthorizationStatusForPhoneNumber:(NSString *)phoneNumber completion:(void (^)(CTCellularPlanStatusAuthorization status, NSError *_Nullable error))completionHandler;
+ (void)getStatusHintForPhoneNumber:(NSString *)phoneNumber
    completion:(void (^)(CTCellularPlanStatusAvailability availability, CTCellularPlanStatusAvailabilityConfidence confidence, NSError *_Nullable error))completionHandler NS_SWIFT_NAME(getHintForPhoneNumber(_:completion:));
@end
typedef NS_ENUM(NSInteger, CTQuickSwitchState) { CTQuickSwitchStateActive, CTQuickSwitchStateFailed, CTQuickSwitchStateNotEnrolled, CTQuickSwitchStatePassive };
@class CTQuickSwitchManager;
NS_SWIFT_NAME(CTQuickSwitchManager.Delegate)
@protocol CTQuickSwitchManagerDelegate <NSObject>
- (void)quickSwitchManager:(CTQuickSwitchManager *)quickSwitchManager didChangeToState:(CTQuickSwitchState)state;
@end
@interface CTQuickSwitchManager : NSObject
@property (nonatomic, weak, nullable) id<CTQuickSwitchManagerDelegate> delegate;
- (void)getDeviceState:(void (^)(CTQuickSwitchState state, NSError *_Nullable error))completionHandler;
- (void)getPhoneNumberStateForSuffix:(NSString *)phoneNumberSuffix completion:(void (^)(CTQuickSwitchState state, NSError *_Nullable error))completionHandler NS_SWIFT_NAME(getPhoneNumberState(forSuffix:completion:));
+ (void)registerForLaunchOnQuickSwitchStateEvents:(void (^)(NSError *_Nullable error))completionHandler;
+ (void)unregisterForLaunchOnQuickSwitchStateEvents:(void (^)(NSError *_Nullable error))completionHandler;
@end
@interface CTSubscriber : NSObject
@property (nonatomic, readonly) NSString *identifier;
@property (nonatomic, readonly, nullable) NSData *carrierToken;
@property (nonatomic, weak, nullable) id<CTSubscriberDelegate> delegate;
- (BOOL)refreshCarrierToken;
@property (readonly, getter=isSIMInserted) BOOL SIMInserted;
@end
@interface CTSubscriberInfo : NSObject
+ (NSArray<CTSubscriber *> *)subscribers;
+ (CTSubscriber *)subscriber;
@end
@interface CTCellularData : NSObject
@property (nonatomic, readonly) CTCellularDataRestrictedState restrictedState;
@property (copy, nullable) CellularDataRestrictionDidUpdateNotifier cellularDataRestrictionDidUpdateNotifier;
@end
// The calls of the phone and of apps with CallKit
@interface CTCall : NSObject
@property (nonatomic, copy, readonly) NSString *callState;
@property (nonatomic, copy, readonly) NSString *callID;
@end
@interface CTCallCenter : NSObject
@property (nonatomic, copy, nullable) void (^callEventHandler)(CTCall *call);
@property (readonly, copy, nullable) NSSet<CTCall *> *currentCalls;
@end
NS_ASSUME_NONNULL_END
#endif
