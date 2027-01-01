// https://developer.apple.com/documentation/homekit
// A device without an iCloud account: once the user has allowed it the manager answers that there is no home, one cannot be added
// (HMError.notSignedIntoiCloud), and a search for accessories finds none. So no object of a home or of what is in one is ever made, and
// their classes are for the code that would read them.
#import <HomeKit/HomeKit.h>
#import "ApxSystem_Private.h"
#import "apx.h"

static NSError *failure(HMErrorCode code) {
  return [NSError errorWithDomain:HMErrorDomain code:code userInfo:nil];
}

// To change something that is in no home.
static void unowned(void (^completion)(NSError *)) {
  ApxOnMain(^{
    completion(failure(HMErrorCodeObjectNotAssociatedToAnyHome));
  });
}

@implementation HMHomeManager

- (instancetype)init {
  if (!(self = [super init])) return nil;
  __weak HMHomeManager *weak = self;
  // The user is asked when the first manager is made. The homes are "updated" once after that, whatever the answer.
  ApxPermissionAskSimple(@"home", @"NSHomeKitUsageDescription", @"Access Your Home Data", ^(NSInteger answer) {
    HMHomeManager *manager = weak;
    if (!manager) return;
    id<HMHomeManagerDelegate> delegate = manager.delegate;
    if ([delegate respondsToSelector:@selector(homeManager:didUpdateAuthorizationStatus:)])
      [delegate homeManager:manager didUpdateAuthorizationStatus:manager.authorizationStatus];
    if ([delegate respondsToSelector:@selector(homeManagerDidUpdateHomes:)]) [delegate homeManagerDidUpdateHomes:manager];
  });
  return self;
}

- (HMHomeManagerAuthorizationStatus)authorizationStatus {
  NSInteger answer = ApxPermission(@"home");
  return answer > 0   ? HMHomeManagerAuthorizationStatusDetermined | HMHomeManagerAuthorizationStatusAuthorized
         : answer < 0 ? HMHomeManagerAuthorizationStatusDetermined
                      : 0;
}

- (NSArray *)homes {
  return @[];
}

- (HMHome *)primaryHome {
  return nil;
}

static NSError *refused(void) {
  apx_gap("HomeKit: there is no iCloud account, so there are no homes and none can be added");
  return failure(ApxPermission(@"home") > 0 ? HMErrorCodeNotSignedIntoiCloud : HMErrorCodeHomeAccessNotAuthorized);
}

- (void)addHomeWithName:(NSString *)name completionHandler:(void (^)(HMHome *, NSError *))completion {
  NSError *error = refused();
  ApxOnMain(^{
    completion(nil, error);
  });
}

- (void)removeHome:(HMHome *)home completionHandler:(void (^)(NSError *))completion {
  NSError *error = refused();
  ApxOnMain(^{
    completion(error);
  });
}

- (void)updatePrimaryHome:(HMHome *)home completionHandler:(void (^)(NSError *))completion {
  [self removeHome:home completionHandler:completion];
}

- (void)findVendorAccessoryWithHAPPublicKey:(NSData *)key completionHandler:(void (^)(HMAccessory *, NSError *))completion {
  ApxOnMain(^{
    completion(nil, failure(HMErrorCodeNotFound));
  });
}
@end

@implementation HMAccessoryBrowser
- (NSArray *)discoveredAccessories {
  return @[];
}

- (void)startSearchingForNewAccessories {
  apx_gap("HomeKit: a search for accessories finds none");
}

- (void)stopSearchingForNewAccessories {
}
@end

// What an app makes itself, to add it to a home later.
@implementation HMAction
- (instancetype)init {
  if ((self = [super init])) _uniqueIdentifier = [NSUUID UUID];
  return self;
}
@end

@implementation HMCharacteristicWriteAction
- (instancetype)initWithCharacteristic:(HMCharacteristic *)characteristic targetValue:(id<NSCopying>)value {
  if (!(self = [super init])) return nil;
  _characteristic = characteristic;
  _targetValue = [(id)value copy];
  return self;
}

- (void)updateTargetValue:(id<NSCopying>)value completionHandler:(void (^)(NSError *))completion {
  _targetValue = [(id)value copy];
  ApxOnMain(^{
    completion(nil);
  });
}
@end

@interface HMTrigger ()
@property(nonatomic, copy, readwrite) NSString *name;
@end

@implementation HMTrigger
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _uniqueIdentifier = [NSUUID UUID];
  _actionSets = @[];
  return self;
}

- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *))completion {
  unowned(completion);
}

- (void)enable:(BOOL)enable completionHandler:(void (^)(NSError *))completion {
  unowned(completion);
}

- (void)addActionSet:(HMActionSet *)set completionHandler:(void (^)(NSError *))completion {
  unowned(completion);
}

- (void)removeActionSet:(HMActionSet *)set completionHandler:(void (^)(NSError *))completion {
  unowned(completion);
}
@end

@implementation HMTimerTrigger
- (instancetype)initWithName:(NSString *)name fireDate:(NSDate *)date recurrence:(NSDateComponents *)recurrence {
  if (!(self = [super init])) return nil;
  self.name = name;
  _fireDate = [date copy];
  _recurrence = [recurrence copy];
  return self;
}

- (instancetype)initWithName:(NSString *)name fireDate:(NSDate *)date timeZone:(NSTimeZone *)zone
                  recurrence:(NSDateComponents *)recurrence recurrenceCalendar:(NSCalendar *)calendar {
  if (!(self = [self initWithName:name fireDate:date recurrence:recurrence])) return nil;
  _timeZone = zone;
  _recurrenceCalendar = calendar;
  return self;
}

- (void)updateFireDate:(NSDate *)date completionHandler:(void (^)(NSError *))completion {
  unowned(completion);
}

- (void)updateTimeZone:(NSTimeZone *)zone completionHandler:(void (^)(NSError *))completion {
  unowned(completion);
}

- (void)updateRecurrence:(NSDateComponents *)recurrence completionHandler:(void (^)(NSError *))completion {
  unowned(completion);
}
@end

// ---- Never made ----

@implementation HMHome
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (HMRoom *)roomForEntireHome {
  return nil;
}

- (void)addRoomWithName:(NSString *)roomName completionHandler:(void (^)(HMRoom *room, NSError *error))completion {
  unowned(^(NSError *e) {
    completion(nil, e);
  });
}

- (void)removeRoom:(HMRoom *)room completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)addZoneWithName:(NSString *)zoneName completionHandler:(void (^)(HMZone *zone, NSError *error))completion {
  unowned(^(NSError *e) {
    completion(nil, e);
  });
}

- (void)removeZone:(HMZone *)zone completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)addAndSetupAccessoriesWithCompletionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)addAccessory:(HMAccessory *)accessory completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)assignAccessory:(HMAccessory *)accessory toRoom:(HMRoom *)room completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)removeAccessory:(HMAccessory *)accessory completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)unblockAccessory:(HMAccessory *)accessory completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (NSArray<HMService *> *)servicesWithTypes:(NSArray<NSString *> *)serviceTypes {
  return nil;
}

- (void)addServiceGroupWithName:(NSString *)serviceGroupName completionHandler:(void (^)(HMServiceGroup *group, NSError *error))completion {
  unowned(^(NSError *e) {
    completion(nil, e);
  });
}

- (void)removeServiceGroup:(HMServiceGroup *)group completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)addActionSetWithName:(NSString *)actionSetName completionHandler:(void (^)(HMActionSet *actionSet, NSError *error))completion {
  unowned(^(NSError *e) {
    completion(nil, e);
  });
}

- (void)removeActionSet:(HMActionSet *)actionSet completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)executeActionSet:(HMActionSet *)actionSet completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (HMActionSet *)builtinActionSetOfType:(NSString *)actionSetType {
  return nil;
}

- (void)addTrigger:(HMTrigger *)trigger completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)removeTrigger:(HMTrigger *)trigger completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)manageUsersWithCompletionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (HMHomeAccessControl *)homeAccessControlForUser:(HMUser *)user {
  return nil;
}

- (void)addUserWithCompletionHandler:(void (^)(HMUser *user, NSError *error))completion {
  unowned(^(NSError *e) {
    completion(nil, e);
  });
}

- (void)removeUser:(HMUser *)user completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}
@end

@implementation HMRoom
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}
@end

@implementation HMZone
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)addRoom:(HMRoom *)room completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)removeRoom:(HMRoom *)room completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}
@end

@implementation HMAccessory
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)identifyWithCompletionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}
@end

@implementation HMAccessoryCategory
@end

@implementation HMAccessoryProfile
@end

@implementation HMService
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)updateAssociatedServiceType:(nullable NSString *)serviceType completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}
@end

@implementation HMCharacteristic
- (void)readValueWithCompletionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)writeValue:(nullable id)value completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)updateAuthorizationData:(nullable NSData *)data completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)enableNotification:(BOOL)enable completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}
@end

@implementation HMCharacteristicMetadata
@end

@implementation HMServiceGroup
- (void)updateName:(NSString *)name completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)addService:(HMService *)service completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}

- (void)removeService:(HMService *)service completionHandler:(void (^)(NSError *error))completion {
  unowned(completion);
}
@end

@implementation HMActionSet
- (void)updateName:(NSString *)name completionHandler:(HMErrorBlock)completion {
  unowned(completion);
}

- (void)addAction:(HMAction *)action completionHandler:(HMErrorBlock)completion {
  unowned(completion);
}

- (void)removeAction:(HMAction *)action completionHandler:(HMErrorBlock)completion {
  unowned(completion);
}
@end

@implementation HMUser
@end

@implementation HMAccessControl
@end

@implementation HMHomeAccessControl
@end
