// Tokens and pushes of PushKit. There is no push server: the control command `push voip JSON` plays it.
#import <PushKit/PushKit.h>
#import "../CallKit/CallKit_Private.h"
#include "UIKitCore_Private.h"

PKPushType const PKPushTypeVoIP = @"PKPushTypeVoIP", PKPushTypeComplication = @"PKPushTypeComplication",
                 PKPushTypeFileProvider = @"PKPushTypeFileProvider";

@interface PKPushCredentials ()
- (instancetype)initApxType:(PKPushType)type token:(NSData *)token;
@end
@implementation PKPushCredentials
- (instancetype)initApxType:(PKPushType)type token:(NSData *)token {
  if ((self = [super init])) {
    _type = type;
    _token = token;
  }
  return self;
}
@end
@interface PKPushPayload ()
- (instancetype)initApxType:(PKPushType)type payload:(NSDictionary *)payload;
@end
@implementation PKPushPayload
- (instancetype)initApxType:(PKPushType)type payload:(NSDictionary *)payload {
  if ((self = [super init])) {
    _type = type;
    _dictionaryPayload = payload;
  }
  return self;
}
@end
@interface PKVoIPPushMetadata ()
- (instancetype)initApxMustReport:(BOOL)must;
@end
@implementation PKVoIPPushMetadata
- (instancetype)initApxMustReport:(BOOL)must {
  if ((self = [super init])) _mustReport = must;
  return self;
}
@end

static NSHashTable<PKPushRegistry *> *gRegistries;  // main thread
// The same token as long as the app is installed.
static NSData *token(PKPushType type) {
  static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
  os_unfair_lock_lock(&lock);
  id kept = ApxStoreRead(@"pushkit.plist");
  NSMutableDictionary *all = [kept isKindOfClass:[NSDictionary class]] ? [kept mutableCopy] : [NSMutableDictionary dictionary];
  NSData *t = all[type];
  if (![t isKindOfClass:[NSData class]]) {
    uint8_t bytes[32];
    arc4random_buf(bytes, sizeof bytes);
    t = all[type] = [NSData dataWithBytes:bytes length:sizeof bytes];
    ApxStoreWrite(@"pushkit.plist", all);
  }
  os_unfair_lock_unlock(&lock);
  return t;
}
@interface PKPushRegistry () {
 @package
  dispatch_queue_t _queue;
}
@end
@implementation PKPushRegistry {
  NSSet<NSString *> *_types;
}
- (instancetype)init { return [self initWithQueue:nil]; }
- (instancetype)initWithQueue:(dispatch_queue_t)queue {
  if ((self = [super init])) {
    _queue = queue ?: dispatch_get_main_queue();
    ApxOnMain(^{
      if (!gRegistries) gRegistries = [NSHashTable weakObjectsHashTable];
      [gRegistries addObject:self];
    });
  }
  return self;
}
- (NSSet<NSString *> *)desiredPushTypes {
  @synchronized(self) { return _types; }
}
- (void)setDesiredPushTypes:(NSSet<NSString *> *)types {
  NSSet *before;
  @synchronized(self) {
    before = _types;
    _types = [types copy];
  }
  for (NSString *type in types) {
    if ([before containsObject:type]) continue;
    if (![type isEqualToString:PKPushTypeVoIP]) {
      apx_gap([NSString stringWithFormat:@"PushKit: no pushes of type %@", type].UTF8String);
      continue;
    }
    dispatch_async(_queue, ^{
      [self.delegate pushRegistry:self didUpdatePushCredentials:[[PKPushCredentials alloc] initApxType:type token:token(type)] forType:type];
    });
  }
}
- (NSData *)pushTokenForType:(PKPushType)type {
  return [type isEqualToString:PKPushTypeVoIP] && [self.desiredPushTypes containsObject:type] ? token(type) : nil;
}
@end

// UNDOCUMENTED: how long an app has to report the call of a push that it must report.
static const double kReportWithin = 10;

char *ApxVoIPPush(const char *json) {
  NSData *data = [NSData dataWithBytes:json length:strlen(json)];
  NSDictionary *payload = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : @{};
  if (![payload isKindOfClass:[NSDictionary class]]) return strdup("error: push voip JSON, an object");
  PKPushRegistry *r = nil;
  for (PKPushRegistry *one in gRegistries) if (!r && one.delegate && [one.desiredPushTypes containsObject:PKPushTypeVoIP]) r = one;
  if (!r) return strdup("error: the app has not registered for VoIP pushes");
  ApxCallsLock();
  NSUInteger reported = ApxCallsReported();
  BOOL must = ApxAppState() != UIApplicationStateActive && !ApxCallsNow().count;
  ApxCallsUnlock();
  void (^check)(void) = ^{
    ApxCallsLock();
    BOOL silent = must && ApxCallsReported() == reported;
    ApxCallsUnlock();
    if (silent) apx_exit(1, "PushKit: the app got a VoIP push in the background and reported no call to CallKit: a phone ends it here");
  };
  id timer = must ? ApxAfter(kReportWithin, check) : nil;
  void (^done)(void) = ^{
    ApxCancel(timer);
    ApxOnMain(check);
  };
  PKPushPayload *p = [[PKPushPayload alloc] initApxType:PKPushTypeVoIP payload:payload];
  dispatch_async(r->_queue, ^{
    id<PKPushRegistryDelegate> d = r.delegate;
    if ([d respondsToSelector:@selector(pushRegistry:didReceiveIncomingVoIPPushWithPayload:metadata:withCompletionHandler:)])
      [d pushRegistry:r didReceiveIncomingVoIPPushWithPayload:p metadata:[[PKVoIPPushMetadata alloc] initApxMustReport:must] withCompletionHandler:done];
    else if ([d respondsToSelector:@selector(pushRegistry:didReceiveIncomingPushWithPayload:forType:withCompletionHandler:)])
      [d pushRegistry:r didReceiveIncomingPushWithPayload:p forType:PKPushTypeVoIP withCompletionHandler:done];
    else if ([d respondsToSelector:@selector(pushRegistry:didReceiveIncomingPushWithPayload:forType:)])
      [d pushRegistry:r didReceiveIncomingPushWithPayload:p forType:PKPushTypeVoIP];
  });
  return strdup("ok");
}
