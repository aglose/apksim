// What a transaction consists of. The provider gets copies, so an app's own objects never become complete.
#import "CallKit_Private.h"

@implementation CXHandle
- (instancetype)initWithType:(CXHandleType)type value:(NSString *)value {
  if ((self = [super init])) {
    _type = type;
    _value = [value copy] ?: @"";
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInteger:_type forKey:@"type"];
  [coder encodeObject:_value forKey:@"value"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithType:[coder decodeIntegerForKey:@"type"]
                      value:[coder decodeObjectOfClass:[NSString class] forKey:@"value"]];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqualToHandle:(CXHandle *)handle { return handle && handle.type == _type && [handle.value isEqualToString:_value]; }
- (BOOL)isEqual:(id)other { return [other isKindOfClass:[CXHandle class]] && [self isEqualToHandle:other]; }
- (NSUInteger)hash { return _value.hash ^ (NSUInteger)_type; }
- (NSString *)description { return [NSString stringWithFormat:@"<CXHandle: %p type=%ld value=%@>", self, (long)_type, _value]; }
@end

@implementation CXAction
@synthesize timeoutDate = _timeoutDate;
- (instancetype)init {
  if ((self = [super init])) _UUID = [NSUUID UUID];
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder { [self _apxEncode:coder]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) [self _apxDecode:coder];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  CXAction *copy = [[self class] alloc];
  [self _apxFill:copy];
  return copy;
}
- (void)_apxFill:(CXAction *)copy { copy->_UUID = _UUID; }
- (void)_apxEncode:(NSCoder *)coder { [coder encodeObject:_UUID forKey:@"UUID"]; }
- (void)_apxDecode:(NSCoder *)coder { _UUID = [coder decodeObjectOfClass:[NSUUID class] forKey:@"UUID"] ?: [NSUUID UUID]; }
- (void)_apxBegin:(CXProvider *)provider seconds:(double)seconds timedOut:(void (^)(void))timedOut {
  _provider = provider;
  _timeoutDate = [NSDate dateWithTimeIntervalSinceNow:seconds];
  _timer = ApxAfter(seconds, timedOut);
}
- (NSDate *)timeoutDate { return _timeoutDate ?: [NSDate distantFuture]; }  // before a provider has it nothing runs out
- (void)_apxSettle:(BOOL)fulfilled {
  @synchronized(self) {
    if (_complete) return;
    _complete = YES;
  }
  ApxCancel(_timer);
  ApxActionSettled(self, fulfilled);
}
- (void)fulfill { [self _apxSettle:YES]; }
- (void)fail { [self _apxSettle:NO]; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p UUID=%@ isComplete=%d>", self.class, self, _UUID.UUIDString, _complete];
}
@end

@implementation CXCallAction
- (instancetype)init { return [self initWithCallUUID:[NSUUID UUID]]; }
- (instancetype)initWithCallUUID:(NSUUID *)uuid {
  if ((self = [super init])) _callUUID = [uuid copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (void)_apxFill:(CXCallAction *)copy {
  [super _apxFill:copy];
  copy->_callUUID = _callUUID;
}
- (void)_apxEncode:(NSCoder *)coder {
  [super _apxEncode:coder];
  [coder encodeObject:_callUUID forKey:@"callUUID"];
}
- (void)_apxDecode:(NSCoder *)coder {
  [super _apxDecode:coder];
  _callUUID = [coder decodeObjectOfClass:[NSUUID class] forKey:@"callUUID"] ?: [NSUUID UUID];
}
@end

@implementation CXAnswerCallAction
- (void)fulfillWithDateConnected:(NSDate *)date {
  _when = date;
  [self fulfill];
}
@end
@implementation CXEndCallAction
- (void)fulfillWithDateEnded:(NSDate *)date {
  _when = date;
  [self fulfill];
}
@end
@implementation CXStartCallAction
- (instancetype)initWithCallUUID:(NSUUID *)uuid handle:(CXHandle *)handle {
  if ((self = [super initWithCallUUID:uuid])) _handle = [handle copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (void)_apxFill:(CXStartCallAction *)copy {
  [super _apxFill:copy];
  copy->_handle = _handle;
  copy->_contactIdentifier = _contactIdentifier;
  copy->_video = _video;
}
- (void)_apxEncode:(NSCoder *)coder {
  [super _apxEncode:coder];
  [coder encodeObject:_handle forKey:@"handle"];
  [coder encodeObject:_contactIdentifier forKey:@"contactIdentifier"];
  [coder encodeBool:_video forKey:@"video"];
}
- (void)_apxDecode:(NSCoder *)coder {
  [super _apxDecode:coder];
  _handle = [coder decodeObjectOfClass:[CXHandle class] forKey:@"handle"];
  _contactIdentifier = [coder decodeObjectOfClass:[NSString class] forKey:@"contactIdentifier"];
  _video = [coder decodeBoolForKey:@"video"];
}
- (void)fulfillWithDateStarted:(NSDate *)date {
  _when = date;
  [self fulfill];
}
@end
@implementation CXSetHeldCallAction
- (instancetype)initWithCallUUID:(NSUUID *)uuid onHold:(BOOL)onHold {
  if ((self = [super initWithCallUUID:uuid])) _onHold = onHold;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (void)_apxFill:(CXSetHeldCallAction *)copy {
  [super _apxFill:copy];
  copy->_onHold = _onHold;
}
- (void)_apxEncode:(NSCoder *)coder {
  [super _apxEncode:coder];
  [coder encodeBool:_onHold forKey:@"onHold"];
}
- (void)_apxDecode:(NSCoder *)coder {
  [super _apxDecode:coder];
  _onHold = [coder decodeBoolForKey:@"onHold"];
}
@end
@implementation CXSetMutedCallAction
- (instancetype)initWithCallUUID:(NSUUID *)uuid muted:(BOOL)muted {
  if ((self = [super initWithCallUUID:uuid])) _muted = muted;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (void)_apxFill:(CXSetMutedCallAction *)copy {
  [super _apxFill:copy];
  copy->_muted = _muted;
}
- (void)_apxEncode:(NSCoder *)coder {
  [super _apxEncode:coder];
  [coder encodeBool:_muted forKey:@"muted"];
}
- (void)_apxDecode:(NSCoder *)coder {
  [super _apxDecode:coder];
  _muted = [coder decodeBoolForKey:@"muted"];
}
@end
@implementation CXSetGroupCallAction
- (instancetype)initWithCallUUID:(NSUUID *)uuid callUUIDToGroupWith:(NSUUID *)other {
  if ((self = [super initWithCallUUID:uuid])) _callUUIDToGroupWith = [other copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (void)_apxFill:(CXSetGroupCallAction *)copy {
  [super _apxFill:copy];
  copy->_callUUIDToGroupWith = _callUUIDToGroupWith;
}
- (void)_apxEncode:(NSCoder *)coder {
  [super _apxEncode:coder];
  [coder encodeObject:_callUUIDToGroupWith forKey:@"callUUIDToGroupWith"];
}
- (void)_apxDecode:(NSCoder *)coder {
  [super _apxDecode:coder];
  _callUUIDToGroupWith = [coder decodeObjectOfClass:[NSUUID class] forKey:@"callUUIDToGroupWith"];
}
@end
@implementation CXPlayDTMFCallAction
- (instancetype)initWithCallUUID:(NSUUID *)uuid digits:(NSString *)digits type:(CXPlayDTMFCallActionType)type {
  if ((self = [super initWithCallUUID:uuid])) {
    _digits = [digits copy];
    _type = type;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (void)_apxFill:(CXPlayDTMFCallAction *)copy {
  [super _apxFill:copy];
  copy->_digits = _digits;
  copy->_type = _type;
}
- (void)_apxEncode:(NSCoder *)coder {
  [super _apxEncode:coder];
  [coder encodeObject:_digits forKey:@"digits"];
  [coder encodeInteger:_type forKey:@"type"];
}
- (void)_apxDecode:(NSCoder *)coder {
  [super _apxDecode:coder];
  _digits = [coder decodeObjectOfClass:[NSString class] forKey:@"digits"];
  _type = [coder decodeIntegerForKey:@"type"];
}
@end

@implementation CXTransaction {
  NSMutableArray<CXAction *> *_all;
}
- (instancetype)init { return [self initWithActions:@[]]; }
- (instancetype)initWithAction:(CXAction *)action { return [self initWithActions:action ? @[ action ] : @[]]; }
- (instancetype)initWithActions:(NSArray<CXAction *> *)actions {
  if ((self = [super init])) {
    _UUID = [NSUUID UUID];
    _all = [actions mutableCopy] ?: [NSMutableArray array];
  }
  return self;
}
- (NSArray *)actions { return [_all copy]; }
- (void)addAction:(CXAction *)action { [_all addObject:action]; }
- (BOOL)isComplete {
  for (CXAction *a in _all) if (!a.complete) return NO;
  return YES;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_UUID forKey:@"UUID"];
  [coder encodeObject:self.actions forKey:@"actions"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSSet *classes = [NSSet setWithObjects:[NSArray class], [CXAction class], nil];
  if ((self = [self initWithActions:[coder decodeObjectOfClasses:classes forKey:@"actions"]]))
    _UUID = [coder decodeObjectOfClass:[NSUUID class] forKey:@"UUID"] ?: _UUID;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  CXTransaction *copy = [[CXTransaction alloc] initWithActions:[[NSArray alloc] initWithArray:_all copyItems:YES]];
  copy->_UUID = _UUID;
  return copy;
}
@end

@implementation CXProviderConfiguration
@synthesize localizedName = _localizedName;
- (instancetype)init {
  if ((self = [super init])) {
    _maximumCallGroups = 2;
    _maximumCallsPerCallGroup = 5;
    _includesCallsInRecents = YES;
    _supportedHandleTypes = [NSSet set];
  }
  return self;
}
- (instancetype)initWithLocalizedName:(NSString *)name {
  if ((self = [self init])) _localizedName = [name copy];
  return self;
}
- (NSString *)localizedName { return _localizedName ?: ApxAppName(); }
- (id)copyWithZone:(NSZone *)zone {
  CXProviderConfiguration *copy = [[CXProviderConfiguration alloc] initWithLocalizedName:_localizedName];
  copy.ringtoneSound = _ringtoneSound;
  copy.iconTemplateImageData = _iconTemplateImageData;
  copy.maximumCallGroups = _maximumCallGroups;
  copy.maximumCallsPerCallGroup = _maximumCallsPerCallGroup;
  copy.supportsVideo = _supportsVideo;
  copy.includesCallsInRecents = _includesCallsInRecents;
  copy.supportedHandleTypes = _supportedHandleTypes;
  return copy;
}
@end

@implementation CXCallUpdate {
  int _set;  // which of the Booleans were set: an update says only what is new
}
- (instancetype)init {
  // UNDOCUMENTED: what a call can do before its provider says so.
  if ((self = [super init])) _supportsHolding = _supportsGrouping = _supportsUngrouping = _supportsDTMF = YES;
  return self;
}
#define FLAG(bit, name, setter) \
  -(void)setter : (BOOL)value { \
    name = value; \
    _set |= 1 << bit; \
  }
FLAG(0, _hasVideo, setHasVideo)
FLAG(1, _supportsGrouping, setSupportsGrouping)
FLAG(2, _supportsUngrouping, setSupportsUngrouping)
FLAG(3, _supportsHolding, setSupportsHolding)
FLAG(4, _supportsDTMF, setSupportsDTMF)
- (void)_apxMerge:(CXCallUpdate *)o {
  if (!o) return;
  if (o->_localizedCallerName) _localizedCallerName = o->_localizedCallerName;
  if (o->_remoteHandle) _remoteHandle = o->_remoteHandle;
  if (o->_set & 1) self.hasVideo = o->_hasVideo;
  if (o->_set & 2) self.supportsGrouping = o->_supportsGrouping;
  if (o->_set & 4) self.supportsUngrouping = o->_supportsUngrouping;
  if (o->_set & 8) self.supportsHolding = o->_supportsHolding;
  if (o->_set & 16) self.supportsDTMF = o->_supportsDTMF;
}
- (id)copyWithZone:(NSZone *)zone {
  CXCallUpdate *copy = [CXCallUpdate new];
  [copy _apxMerge:self];
  return copy;
}
@end
