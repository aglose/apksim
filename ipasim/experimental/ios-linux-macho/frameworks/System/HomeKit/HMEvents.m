// The triggers by events that an app puts together before it adds them to a home, and what sets up an accessory or shows a camera, of which
// there is none.
#import <HomeKit/HomeKit.h>
#import "ApxSystem_Private.h"

HMSignificantEvent const HMSignificantEventSunrise = @"sunrise";
HMSignificantEvent const HMSignificantEventSunset = @"sunset";

static NSError *failure(HMErrorCode code) { return [NSError errorWithDomain:HMErrorDomain code:code userInfo:nil]; }
static void tell(void (^completion)(NSError *), NSError *error) {
  if (completion) ApxOnMain(^{ completion(error); });
}
static void unowned(void (^completion)(NSError *)) { tell(completion, failure(HMErrorCodeObjectNotAssociatedToAnyHome)); }

@implementation HMNumberRange
+ (instancetype)_apxFrom:(NSNumber *)low to:(NSNumber *)high {
  HMNumberRange *r = [self new];
  r->_minValue = low, r->_maxValue = high;
  return r;
}
+ (instancetype)numberRangeWithMinValue:(NSNumber *)low maxValue:(NSNumber *)high { return [self _apxFrom:low to:high]; }
+ (instancetype)numberRangeWithMinValue:(NSNumber *)low { return [self _apxFrom:low to:nil]; }
+ (instancetype)numberRangeWithMaxValue:(NSNumber *)high { return [self _apxFrom:nil to:high]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

// ---- Events. A mutable one has setters over the same variables; a mutable copy is a new event ----
@implementation HMEvent
- (instancetype)init {
  if ((self = [super init])) _uniqueIdentifier = [NSUUID UUID];
  return self;
}
+ (BOOL)isSupportedForHome:(HMHome *)home { return home != nil; }
@end
@implementation HMTimeEvent
@end
#define COPIES(Mutable, ...)                                                          \
  -(id)copyWithZone : (NSZone *)zone { return [[[self class] alloc] __VA_ARGS__]; }   \
  -(id)mutableCopyWithZone : (NSZone *)zone { return [[Mutable alloc] __VA_ARGS__]; }

@interface HMCalendarEvent () { @package NSDateComponents *_components; }
@end
@implementation HMCalendarEvent
- (instancetype)initWithFireDateComponents:(NSDateComponents *)components {
  if ((self = [super init])) _components = [components copy];
  return self;
}
- (NSDateComponents *)fireDateComponents { return _components; }
COPIES(HMMutableCalendarEvent, initWithFireDateComponents:_components)
@end
@implementation HMMutableCalendarEvent
@dynamic fireDateComponents;
- (void)setFireDateComponents:(NSDateComponents *)components { _components = [components copy]; }
@end

@interface HMSignificantTimeEvent () { @package NSString *_event; NSDateComponents *_by; }
@end
@implementation HMSignificantTimeEvent
- (instancetype)initWithSignificantEvent:(HMSignificantEvent)event offset:(NSDateComponents *)offset {
  if ((self = [super init])) _event = [event copy], _by = [offset copy];
  return self;
}
- (HMSignificantEvent)significantEvent { return _event; }
- (NSDateComponents *)offset { return _by; }
COPIES(HMMutableSignificantTimeEvent, initWithSignificantEvent:_event offset:_by)
@end
@implementation HMMutableSignificantTimeEvent
@dynamic significantEvent, offset;
- (void)setSignificantEvent:(HMSignificantEvent)event { _event = [event copy]; }
- (void)setOffset:(NSDateComponents *)offset { _by = [offset copy]; }
@end

@interface HMDurationEvent () { @package NSTimeInterval _time; }
@end
@implementation HMDurationEvent
- (instancetype)initWithDuration:(NSTimeInterval)duration {
  if ((self = [super init])) _time = duration;
  return self;
}
- (NSTimeInterval)duration { return _time; }
COPIES(HMMutableDurationEvent, initWithDuration:_time)
@end
@implementation HMMutableDurationEvent
@dynamic duration;
- (void)setDuration:(NSTimeInterval)duration { _time = duration; }
@end

@interface HMCharacteristicEvent () { @package HMCharacteristic *_of; id _value; }
@end
@implementation HMCharacteristicEvent
- (instancetype)initWithCharacteristic:(HMCharacteristic *)characteristic triggerValue:(id<NSCopying>)value {
  if ((self = [super init])) _of = characteristic, _value = [(id)value copy];
  return self;
}
- (HMCharacteristic *)characteristic { return _of; }
- (id)triggerValue { return _value; }
- (void)updateTriggerValue:(id<NSCopying>)value completionHandler:(void (^)(NSError *))completion {
  _value = [(id)value copy];  // it is in no trigger of a home yet
  tell(completion, nil);
}
COPIES(HMMutableCharacteristicEvent, initWithCharacteristic:_of triggerValue:_value)
@end
@implementation HMMutableCharacteristicEvent
@dynamic characteristic, triggerValue;
- (void)setCharacteristic:(HMCharacteristic *)characteristic { _of = characteristic; }
- (void)setTriggerValue:(id<NSCopying>)value { _value = [(id)value copy]; }
@end

@interface HMCharacteristicThresholdRangeEvent () { @package HMCharacteristic *_of; HMNumberRange *_range; }
@end
@implementation HMCharacteristicThresholdRangeEvent
- (instancetype)initWithCharacteristic:(HMCharacteristic *)characteristic thresholdRange:(HMNumberRange *)range {
  if ((self = [super init])) _of = characteristic, _range = range;
  return self;
}
- (HMCharacteristic *)characteristic { return _of; }
- (HMNumberRange *)thresholdRange { return _range; }
COPIES(HMMutableCharacteristicThresholdRangeEvent, initWithCharacteristic:_of thresholdRange:_range)
@end
@implementation HMMutableCharacteristicThresholdRangeEvent
@dynamic characteristic, thresholdRange;
- (void)setCharacteristic:(HMCharacteristic *)characteristic { _of = characteristic; }
- (void)setThresholdRange:(HMNumberRange *)range { _range = range; }
@end

@interface HMLocationEvent () { @package CLRegion *_where; }
@end
@implementation HMLocationEvent
- (instancetype)initWithRegion:(CLRegion *)region {
  if ((self = [super init])) _where = region;
  return self;
}
- (CLRegion *)region { return _where; }
- (void)updateRegion:(CLRegion *)region completionHandler:(void (^)(NSError *))completion {
  _where = region;
  tell(completion, nil);
}
COPIES(HMMutableLocationEvent, initWithRegion:_where)
@end
@implementation HMMutableLocationEvent
@dynamic region;
- (void)setRegion:(CLRegion *)region { _where = region; }
@end

@interface HMPresenceEvent () { @package HMPresenceEventType _type; HMPresenceEventUserType _user; }
@end
@implementation HMPresenceEvent
- (instancetype)initWithPresenceEventType:(HMPresenceEventType)type presenceUserType:(HMPresenceEventUserType)user {
  if ((self = [super init])) _type = type, _user = user;
  return self;
}
- (HMPresenceEventType)presenceEventType { return _type; }
- (HMPresenceEventUserType)presenceUserType { return _user; }
COPIES(HMMutablePresenceEvent, initWithPresenceEventType:_type presenceUserType:_user)
@end
@implementation HMMutablePresenceEvent
@dynamic presenceEventType, presenceUserType;
- (void)setPresenceEventType:(HMPresenceEventType)type { _type = type; }
- (void)setPresenceUserType:(HMPresenceEventUserType)user { _user = user; }
@end

// ---- The trigger ----
@interface HMTrigger ()
@property (nonatomic, copy, readwrite) NSString *name;
@end
@implementation HMEventTrigger
- (instancetype)initWithName:(NSString *)name events:(NSArray<HMEvent *> *)events predicate:(NSPredicate *)predicate {
  return [self initWithName:name events:events endEvents:nil recurrences:nil predicate:predicate];
}
- (instancetype)initWithName:(NSString *)name events:(NSArray<HMEvent *> *)events endEvents:(NSArray<HMEvent *> *)endEvents
                 recurrences:(NSArray<NSDateComponents *> *)recurrences predicate:(NSPredicate *)predicate {
  if (!(self = [super init])) return nil;
  self.name = name;
  _events = [events copy] ?: @[], _endEvents = [endEvents copy] ?: @[], _recurrences = [recurrences copy], _predicate = [predicate copy];
  return self;
}
- (void)addEvent:(HMEvent *)event completionHandler:(void (^)(NSError *))completion { unowned(completion); }
- (void)removeEvent:(HMEvent *)event completionHandler:(void (^)(NSError *))completion { unowned(completion); }
- (void)updateEvents:(NSArray *)events completionHandler:(void (^)(NSError *))completion { unowned(completion); }
- (void)updateEndEvents:(NSArray *)events completionHandler:(void (^)(NSError *))completion { unowned(completion); }
- (void)updatePredicate:(NSPredicate *)predicate completionHandler:(void (^)(NSError *))completion { unowned(completion); }
- (void)updateRecurrences:(NSArray *)recurrences completionHandler:(void (^)(NSError *))completion { unowned(completion); }
- (void)updateExecuteOnce:(BOOL)once completionHandler:(void (^)(NSError *))completion { unowned(completion); }

// A home would evaluate these. UNDOCUMENTED: their format, which is of our own names.
static NSPredicate *compare(NSString *path, NSPredicateOperatorType type, id value) {
  return [NSComparisonPredicate predicateWithLeftExpression:[NSExpression expressionForKeyPath:path] rightExpression:[NSExpression expressionForConstantValue:value]
                                                   modifier:NSDirectPredicateModifier type:type options:0];
}
static NSPredicate *both(NSPredicate *a, NSPredicate *b) { return [NSCompoundPredicate andPredicateWithSubpredicates:@[ a, b ]]; }
static NSPredicate *byEvent(NSPredicateOperatorType type, NSString *event, NSDateComponents *offset) {
  NSPredicate *p = compare([@"apx." stringByAppendingString:event ?: @""], type, @"now");
  return offset ? both(p, compare(@"apx.offset", NSEqualToPredicateOperatorType, offset)) : p;
}
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringBeforeSignificantEvent:(HMSignificantTimeEvent *)event {
  return byEvent(NSGreaterThanPredicateOperatorType, event.significantEvent, event.offset);
}
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringAfterSignificantEvent:(HMSignificantTimeEvent *)event {
  return byEvent(NSLessThanPredicateOperatorType, event.significantEvent, event.offset);
}
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringBetweenSignificantEvent:(HMSignificantTimeEvent *)first secondSignificantEvent:(HMSignificantTimeEvent *)second {
  return both([self predicateForEvaluatingTriggerOccurringAfterSignificantEvent:first], [self predicateForEvaluatingTriggerOccurringBeforeSignificantEvent:second]);
}
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringBeforeSignificantEvent:(HMSignificantEvent)event applyingOffset:(NSDateComponents *)offset {
  return byEvent(NSGreaterThanPredicateOperatorType, event, offset);
}
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringAfterSignificantEvent:(HMSignificantEvent)event applyingOffset:(NSDateComponents *)offset {
  return byEvent(NSLessThanPredicateOperatorType, event, offset);
}
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringBeforeDateWithComponents:(NSDateComponents *)c { return compare(@"apx.time", NSLessThanPredicateOperatorType, c); }
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringOnDateWithComponents:(NSDateComponents *)c { return compare(@"apx.time", NSEqualToPredicateOperatorType, c); }
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringAfterDateWithComponents:(NSDateComponents *)c { return compare(@"apx.time", NSGreaterThanPredicateOperatorType, c); }
+ (NSPredicate *)predicateForEvaluatingTriggerOccurringBetweenDateWithComponents:(NSDateComponents *)first secondDateWithComponents:(NSDateComponents *)second {
  return both(compare(@"apx.time", NSGreaterThanPredicateOperatorType, first), compare(@"apx.time", NSLessThanPredicateOperatorType, second));
}
+ (NSPredicate *)predicateForEvaluatingTriggerWithCharacteristic:(HMCharacteristic *)characteristic relatedBy:(NSPredicateOperatorType)type toValue:(id)value {
  return both(compare(@"apx.characteristic", NSEqualToPredicateOperatorType, characteristic), compare(@"apx.value", type, value));
}
+ (NSPredicate *)predicateForEvaluatingTriggerWithPresence:(HMPresenceEvent *)event { return compare(@"apx.presence", NSEqualToPredicateOperatorType, event); }
@end

// ---- Setting up an accessory ----
@implementation HMAccessoryOwnershipToken {
  NSData *_data;
}
- (instancetype)initWithData:(NSData *)data {
  if (!data.length || !(self = [super init])) return nil;
  _data = [data copy];
  return self;
}
@end
@implementation HMAccessorySetupPayload {
  NSURL *_url;
  HMAccessoryOwnershipToken *_token;
}
- (instancetype)initWithURL:(NSURL *)url { return [self initWithURL:url ownershipToken:nil]; }
- (instancetype)initWithURL:(NSURL *)url ownershipToken:(HMAccessoryOwnershipToken *)token {
  // The published accessory specification: the setup payload is a URI of this scheme. Another one is no payload.
  if ((url && (!url.scheme || [url.scheme caseInsensitiveCompare:@"x-hm"])) || !(self = [super init])) return nil;
  _url = [url copy], _token = token;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation HMAccessorySetupRequest
- (id)copyWithZone:(NSZone *)zone {
  HMAccessorySetupRequest *r = [[self class] new];
  r.payload = _payload, r.homeUniqueIdentifier = _homeUniqueIdentifier, r.suggestedRoomUniqueIdentifier = _suggestedRoomUniqueIdentifier;
  r.suggestedAccessoryName = _suggestedAccessoryName, r.matterPayload = _matterPayload;
  return r;
}
@end
@implementation HMAccessorySetupResult
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation HMAccessorySetupManager
+ (BOOL)isSupported { return YES; }
- (void)performAccessorySetupUsingRequest:(HMAccessorySetupRequest *)request completionHandler:(void (^)(HMAccessorySetupResult *, NSError *))completion {
  apx_gap("HomeKit: no accessory can be set up, as there is no home");
  ApxOnMain(^{ completion(nil, failure(HMErrorCodeNotSignedIntoiCloud)); });
}
@end

@implementation HMAddAccessoryRequest
- (HMAccessorySetupPayload *)payloadWithOwnershipToken:(HMAccessoryOwnershipToken *)token {
  return _requiresSetupPayloadURL ? nil : [[HMAccessorySetupPayload alloc] initWithURL:nil ownershipToken:token];
}
- (HMAccessorySetupPayload *)payloadWithURL:(NSURL *)url ownershipToken:(HMAccessoryOwnershipToken *)token {
  return url ? [[HMAccessorySetupPayload alloc] initWithURL:url ownershipToken:token] : nil;
}
@end
@implementation HMHome (ApxSetup)
- (void)addAndSetupAccessoriesWithPayload:(HMAccessorySetupPayload *)payload completionHandler:(void (^)(NSArray<HMAccessory *> *, NSError *))completion {
  unowned(^(NSError *e) { completion(nil, e); });
}
@end
@implementation HMNetworkConfigurationProfile
@end

// ---- Cameras ----
@implementation HMCameraSource
@end
@implementation HMCameraSnapshot
@end
@implementation HMCameraStream
- (void)updateAudioStreamSetting:(HMCameraAudioStreamSetting)setting completionHandler:(void (^)(NSError *))completion { unowned(completion); }
@end
@implementation HMCameraControl
@end
@implementation HMCameraStreamControl
- (HMCameraStreamState)streamState { return HMCameraStreamStateNotStreaming; }
- (void)startStream {
  ApxOnMain(^{
    id<HMCameraStreamControlDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(cameraStreamControl:didStopStreamWithError:)])
      [d cameraStreamControl:self didStopStreamWithError:failure(HMErrorCodeObjectNotAssociatedToAnyHome)];
  });
}
- (void)stopStream {}
@end
@implementation HMCameraSnapshotControl
- (void)takeSnapshot {
  ApxOnMain(^{
    id<HMCameraSnapshotControlDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(cameraSnapshotControl:didTakeSnapshot:error:)])
      [d cameraSnapshotControl:self didTakeSnapshot:nil error:failure(HMErrorCodeObjectNotAssociatedToAnyHome)];
  });
}
@end
@implementation HMCameraSettingsControl
@end
@implementation HMCameraAudioControl
@end
@implementation HMCameraProfile
@end
@implementation HMCameraView
@end
@implementation HMAccessory (ApxCamera)
- (NSArray<HMCameraProfile *> *)cameraProfiles { return @[]; }
@end
