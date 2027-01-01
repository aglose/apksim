// Advertising of other apps. There is no store that could show one, count an install or say what one came from: each call answers so.
#import <StoreKit/StoreKit.h>
#import "ApxSystem_Private.h"

@implementation SKAdImpression
- (instancetype)initWithSourceAppStoreItemIdentifier:(NSNumber *)source advertisedAppStoreItemIdentifier:(NSNumber *)advertised
                                 adNetworkIdentifier:(NSString *)network adCampaignIdentifier:(NSNumber *)campaign
                              adImpressionIdentifier:(NSString *)impression timestamp:(NSNumber *)timestamp signature:(NSString *)signature version:(NSString *)version {
  if ((self = [super init])) {
    _sourceAppStoreItemIdentifier = source;
    _advertisedAppStoreItemIdentifier = advertised;
    _adNetworkIdentifier = network;
    _adCampaignIdentifier = campaign;
    _adImpressionIdentifier = impression;
    _timestamp = timestamp;
    _signature = signature;
    _version = version;
  }
  return self;
}
@end

@implementation SKAdNetwork
static NSString *running;  // the adImpressionIdentifier of what is shown now; main thread
static void answer(void (^completion)(NSError *), BOOL wrong, SKANError code) {
  apx_gap("StoreKit: SKAdNetwork takes values and sends none");
  NSError *error = wrong ? [NSError errorWithDomain:SKANErrorDomain code:code userInfo:nil] : nil;
  if (completion) ApxOnMain(^{ completion(error); });
}
+ (void)startImpression:(SKAdImpression *)i completionHandler:(void (^)(NSError *))completion {
  BOOL missing = !i.advertisedAppStoreItemIdentifier || !i.adNetworkIdentifier || !i.adImpressionIdentifier || !i.timestamp || !i.signature || !i.version;
  if (!missing) @synchronized(self) { running = i.adImpressionIdentifier; }
  answer(completion, missing, SKANErrorImpressionMissingRequiredValue);
}
+ (void)endImpression:(SKAdImpression *)i completionHandler:(void (^)(NSError *))completion {
  BOOL found;
  @synchronized(self) {
    found = running && [running isEqual:i.adImpressionIdentifier];
    if (found) running = nil;
  }
  answer(completion, !found, SKANErrorImpressionNotFound);
}
+ (void)updatePostbackConversionValue:(NSInteger)value completionHandler:(void (^)(NSError *))completion {
  answer(completion, value < 0 || value > 63, SKANErrorInvalidConversionValue);  // six bits, as documented
}
+ (void)updatePostbackConversionValue:(NSInteger)value coarseValue:(NSString *)coarse completionHandler:(void (^)(NSError *))completion {
  [self updatePostbackConversionValue:value completionHandler:completion];
}
+ (void)updatePostbackConversionValue:(NSInteger)value coarseValue:(NSString *)coarse lockWindow:(BOOL)lock completionHandler:(void (^)(NSError *))completion {
  [self updatePostbackConversionValue:value completionHandler:completion];
}
+ (void)registerAppForAdNetworkAttribution { answer(nil, NO, 0); }
+ (void)updateConversionValue:(NSInteger)value { answer(nil, NO, 0); }
@end

@implementation SKOverlayConfiguration
@end
@implementation SKOverlayAppConfiguration {
  NSMutableDictionary *_more;
}
- (instancetype)initWithAppIdentifier:(NSString *)identifier position:(SKOverlayPosition)position {
  if ((self = [super init])) {
    _appIdentifier = identifier;
    _position = position;
    _userDismissible = YES;
  }
  return self;
}
- (void)setAdditionalValue:(id)value forKey:(NSString *)key { (_more ?: (_more = [NSMutableDictionary new]))[key] = value; }
- (id)additionalValueForKey:(NSString *)key { return _more[key]; }
- (void)setAdImpression:(SKAdImpression *)impression {}
@end
@implementation SKOverlayAppClipConfiguration {
  NSMutableDictionary *_more;
}
- (instancetype)initWithPosition:(SKOverlayPosition)position {
  if ((self = [super init])) _position = position;
  return self;
}
- (void)setAdditionalValue:(id)value forKey:(NSString *)key { (_more ?: (_more = [NSMutableDictionary new]))[key] = value; }
- (id)additionalValueForKey:(NSString *)key { return _more[key]; }
@end
@implementation SKOverlayTransitionContext
- (void)addAnimationBlock:(void (^)(void))block { if (block) block(); }
@end
@implementation SKOverlay
- (instancetype)initWithConfiguration:(SKOverlayConfiguration *)configuration {
  if ((self = [super init])) _configuration = configuration;
  return self;
}
- (void)presentInScene:(UIWindowScene *)scene {
  apx_gap("StoreKit: an overlay for another app fails to load, as there is no store");
  ApxOnMain(^{
    if ([self.delegate respondsToSelector:@selector(storeOverlay:didFailToLoadWithError:)])
      [self.delegate storeOverlay:self didFailToLoadWithError:[NSError errorWithDomain:SKErrorDomain code:SKErrorStoreProductNotAvailable userInfo:nil]];
  });
}
+ (void)dismissOverlayInScene:(UIWindowScene *)scene {}
@end

@implementation SKArcadeService
static NSError *noArcade(void) { return [NSError errorWithDomain:SKErrorDomain code:SKErrorUnknown userInfo:nil]; }
+ (void)arcadeSubscriptionStatusWithNonce:(uint64_t)nonce resultHandler:(void (^)(NSData *, uint32_t, NSData *, uint32_t, NSError *))handler {
  if (handler) ApxOnMain(^{ handler(nil, 0, nil, 0, noArcade()); });
}
+ (void)registerArcadeAppWithRandomFromLib:(NSData *)random randomFromLibLength:(uint32_t)length
                             resultHandler:(void (^)(NSData *, uint32_t, NSData *, uint32_t, NSError *))handler {
  if (handler) ApxOnMain(^{ handler(nil, 0, nil, 0, noArcade()); });
}
+ (void)repairArcadeApp {}
@end
