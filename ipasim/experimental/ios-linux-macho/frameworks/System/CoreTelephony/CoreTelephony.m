#import <CoreTelephony/CoreTelephony.h>
#import "../CallKit/CallKit_Private.h"
#define T(name) NSString *const CTRadioAccessTechnology##name = @"CTRadioAccessTechnology" #name;
T(GPRS)
T(Edge) T(WCDMA) T(HSDPA) T(HSUPA) T(CDMA1x) T(LTE) T(NR) T(NRNSA) NSNotificationName const
    CTServiceRadioAccessTechnologyDidChangeNotification = @"CTServiceRadioAccessTechnologyDidChangeNotification";
NSString *const CTRadioAccessTechnologyCDMAEVDORev0 = @"CTRadioAccessTechnologyCDMAEVDORev0",
                *const CTRadioAccessTechnologyCDMAEVDORevA = @"CTRadioAccessTechnologyCDMAEVDORevA",
                *const CTRadioAccessTechnologyCDMAEVDORevB = @"CTRadioAccessTechnologyCDMAEVDORevB",
                *const CTRadioAccessTechnologyeHRPD = @"CTRadioAccessTechnologyeHRPD";
NSString *const CTCallStateDialing = @"CTCallStateDialing", *const CTCallStateIncoming = @"CTCallStateIncoming",
                *const CTCallStateConnected = @"CTCallStateConnected",
                *const CTCallStateDisconnected = @"CTCallStateDisconnected";
NSString *const CTRadioAccessTechnologyDidChangeNotification = @"CTRadioAccessTechnologyDidChangeNotification",
                *const CTSubscriberTokenRefreshed = @"CTSubscriberTokenRefreshed";
@implementation CTCarrier
@end
@implementation CTTelephonyNetworkInfo
- (NSDictionary *)serviceSubscriberCellularProviders { return nil; }
- (CTCarrier *)subscriberCellularProvider { return nil; }
- (NSDictionary *)serviceCurrentRadioAccessTechnology { return nil; }
- (NSString *)currentRadioAccessTechnology { return nil; }
- (NSString *)dataServiceIdentifier { return nil; }
@end

// ---- No SIM card, and no way to add a plan ----
@implementation CTCellularPlanProvisioningRequest
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) _address = @"";
  return self;
}
static NSArray<NSString *> *fields(void) { return @[ @"address", @"matchingID", @"OID", @"confirmationCode", @"ICCID", @"EID" ]; }
- (void)encodeWithCoder:(NSCoder *)coder {
  for (NSString *k in fields()) [coder encodeObject:[self valueForKey:k] forKey:k];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) for (NSString *k in fields()) {
    NSString *v = [coder decodeObjectOfClass:[NSString class] forKey:k];
    if (v) [self setValue:v forKey:k];
  }
  return self;
}
@end
// UNDOCUMENTED: this error of all that a phone without a SIM card cannot do.
static NSError *none(void) { return [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOTSUP userInfo:@{NSLocalizedDescriptionKey : @"This device has no cellular plan"}]; }
@implementation CTCellularPlanProvisioning
- (BOOL)supportsCellularPlan { return NO; }
- (BOOL)supportsEmbeddedSIM { return NO; }
- (void)addPlanWith:(CTCellularPlanProvisioningRequest *)request
    completionHandler:(void (^)(CTCellularPlanProvisioningAddPlanResult))completion {
  ApxOnMain(^{ completion(CTCellularPlanProvisioningAddPlanResultFail); });
}
- (void)addPlanWithRequest:(CTCellularPlanProvisioningRequest *)request properties:(CTCellularPlanProperties *)properties completionHandler:(void (^)(CTCellularPlanProvisioningAddPlanResult))completion {
  [self addPlanWith:request completionHandler:completion];
}
- (void)updateCellularPlanProperties:(CTCellularPlanProperties *)properties completionHandler:(void (^)(NSError *))completion { ApxOnMain(^{ completion(none()); }); }
@end
@implementation CTCellularPlanLifecycleProperties
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) _expirationDate = [NSDateComponents new];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_expirationDate forKey:@"expirationDate"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) _expirationDate = [c decodeObjectOfClass:NSDateComponents.class forKey:@"expirationDate"] ?: _expirationDate;
  return self;
}
@end
@implementation CTCellularPlanProperties
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) _supportedRegionCodes = @[];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_associatedIccid forKey:@"associatedIccid"], [c encodeInteger:_simCapability forKey:@"simCapability"];
  [c encodeObject:_supportedRegionCodes forKey:@"supportedRegionCodes"], [c encodeObject:_lifecycleProperties forKey:@"lifecycleProperties"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [self init])) return nil;
  _associatedIccid = [c decodeObjectOfClass:NSString.class forKey:@"associatedIccid"], _simCapability = [c decodeIntegerForKey:@"simCapability"];
  _supportedRegionCodes = [c decodeArrayOfObjectsOfClass:NSString.class forKey:@"supportedRegionCodes"] ?: @[];
  _lifecycleProperties = [c decodeObjectOfClass:CTCellularPlanLifecycleProperties.class forKey:@"lifecycleProperties"];
  return self;
}
@end
// UNDOCUMENTED: that the answer without any plan is "restricted", which stands for a feature that a phone number does not have.
@implementation CTCellularPlanStatus
+ (void)getTokenWithCompletion:(void (^)(NSString *, NSError *))completion { ApxOnMain(^{ completion(nil, none()); }); }
+ (void)checkValidityOfToken:(NSString *)token completionHandler:(void (^)(BOOL, NSError *))completion { ApxOnMain(^{ completion(NO, none()); }); }
+ (void)requestAuthorizationForPhoneNumber:(NSString *)number completion:(void (^)(CTCellularPlanStatusAuthorization, NSError *))completion { [self getAuthorizationStatusForPhoneNumber:number completion:completion]; }
+ (void)getAuthorizationStatusForPhoneNumber:(NSString *)number completion:(void (^)(CTCellularPlanStatusAuthorization, NSError *))completion {
  ApxOnMain(^{ completion(CTCellularPlanStatusAuthorizationRestricted, nil); });
}
+ (void)getStatusHintForPhoneNumber:(NSString *)number completion:(void (^)(CTCellularPlanStatusAvailability, CTCellularPlanStatusAvailabilityConfidence, NSError *))completion {
  ApxOnMain(^{ completion(CTCellularPlanStatusAvailabilityUnavailable, CTCellularPlanStatusAvailabilityConfidenceLow, none()); });
}
@end
@implementation CTQuickSwitchManager
- (void)getDeviceState:(void (^)(CTQuickSwitchState, NSError *))completion { ApxOnMain(^{ completion(CTQuickSwitchStateNotEnrolled, nil); }); }
- (void)getPhoneNumberStateForSuffix:(NSString *)suffix completion:(void (^)(CTQuickSwitchState, NSError *))completion { [self getDeviceState:completion]; }
+ (void)registerForLaunchOnQuickSwitchStateEvents:(void (^)(NSError *))completion { ApxOnMain(^{ completion(none()); }); }
+ (void)unregisterForLaunchOnQuickSwitchStateEvents:(void (^)(NSError *))completion { ApxOnMain(^{ completion(nil); }); }
@end
@implementation CTSubscriber
- (NSString *)identifier { return @""; }
- (NSData *)carrierToken { return nil; }
- (BOOL)refreshCarrierToken { return NO; }
- (BOOL)isSIMInserted { return NO; }
@end
@implementation CTSubscriberInfo
+ (NSArray<CTSubscriber *> *)subscribers { return @[]; }
+ (CTSubscriber *)subscriber { return [CTSubscriber new]; }
@end
@implementation CTCellularData
@synthesize cellularDataRestrictionDidUpdateNotifier = _notifier;
- (CellularDataRestrictionDidUpdateNotifier)cellularDataRestrictionDidUpdateNotifier {
  @synchronized(self) { return _notifier; }
}
// UNDOCUMENTED: what a phone without a SIM card says. Here nobody has restricted the app.
- (CTCellularDataRestrictedState)restrictedState { return kCTCellularDataNotRestricted; }
- (void)setCellularDataRestrictionDidUpdateNotifier:(CellularDataRestrictionDidUpdateNotifier)notifier {
  @synchronized(self) { _notifier = [notifier copy]; }
  if (notifier) dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ notifier(kCTCellularDataNotRestricted); });
}
@end

// ---- Calls: those of CallKit ----
@interface CTCall ()
- (instancetype)initApxCall:(ApxCall *)call;
@end
@implementation CTCall
- (instancetype)initApxCall:(ApxCall *)call {
  if ((self = [super init])) {
    _callID = call->_uuid.UUIDString;
    _callState = call->_ended ? CTCallStateDisconnected : call->_connected ? CTCallStateConnected
                 : call->_outgoing ? CTCallStateDialing : CTCallStateIncoming;
  }
  return self;
}
- (BOOL)isEqual:(id)other { return [other isKindOfClass:[CTCall class]] && [[other callID] isEqualToString:_callID]; }
- (NSUInteger)hash { return _callID.hash; }
@end
@implementation CTCallCenter {
  id _observer;
}
- (instancetype)init {
  if ((self = [super init])) {
    __weak CTCallCenter *weak = self;
    _observer = [[NSNotificationCenter defaultCenter] addObserverForName:ApxCallsChanged object:nil queue:nil
                                                              usingBlock:^(NSNotification *n) {
      void (^handler)(CTCall *) = weak.callEventHandler;
      ApxCallsLock();
      CTCall *call = [[CTCall alloc] initApxCall:n.object];
      ApxCallsUnlock();
      if (handler) dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ handler(call); });
    }];
  }
  return self;
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:_observer]; }
- (NSSet<CTCall *> *)currentCalls {
  NSMutableSet *all = [NSMutableSet set];
  ApxCallsLock();
  for (ApxCall *c in ApxCallsNow()) [all addObject:[[CTCall alloc] initApxCall:c]];
  ApxCallsUnlock();
  return all.count ? all : nil;
}
@end
