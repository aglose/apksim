// Keys of protected media: who asks, who answers, and that FairPlay is not here.
#import "AVPlayer_Private.h"
#import "Stream.h"
#include "../../../runtime/apx.h"

AVContentKeyRequestRetryReason const AVContentKeyRequestRetryReasonTimedOut = @"AVContentKeyRequestRetryReasonTimedOut",
                                     AVContentKeyRequestRetryReasonReceivedResponseWithExpiredLease = @"AVContentKeyRequestRetryReasonReceivedResponseWithExpiredLease",
                                     AVContentKeyRequestRetryReasonReceivedObsoleteContentKey = @"AVContentKeyRequestRetryReasonReceivedObsoleteContentKey";
NSString *const AVContentKeyRequestProtocolVersionsKey = @"AVContentKeyRequestProtocolVersionsKey";

static NSError *noFairPlay(void) {  // UNDOCUMENTED: which error a device without it gives
  apx_gap("AVFoundation: FairPlay (its key requests end with an error)");
  return ApxMediaError(AVErrorContentIsProtected, @"Cannot Open", @"FairPlay is not available on this device.");
}

@implementation AVContentKeySpecifier
+ (instancetype)contentKeySpecifierForKeySystem:(AVContentKeySystem)system identifier:(id)identifier options:(NSDictionary *)options {
  return [[self alloc] initForKeySystem:system identifier:identifier options:options];
}
- (instancetype)initForKeySystem:(AVContentKeySystem)system identifier:(id)identifier options:(NSDictionary *)options {
  if ((self = [super init])) {
    _keySystem = [system copy];
    _identifier = identifier;
    _options = [options copy] ?: @{};
  }
  return self;
}
@end
@implementation AVContentKey {
 @package
  AVContentKeySpecifier *_specifier;
}
- (AVContentKeySpecifier *)contentKeySpecifier { return _specifier; }
- (AVExternalContentProtectionStatus)externalContentProtectionStatus { return AVExternalContentProtectionStatusSufficient; }  // there is no other display
- (void)revoke {}
@end
@implementation AVContentKeyResponse {
 @package
  BOOL _clear;
}
+ (instancetype)_apxClear:(BOOL)clear {
  AVContentKeyResponse *r = [[self alloc] _initApx];
  r->_clear = clear;
  return r;
}
- (instancetype)_initApx { return [super init]; }
+ (instancetype)contentKeyResponseWithFairPlayStreamingKeyResponseData:(NSData *)data { return [self _apxClear:NO]; }
+ (instancetype)contentKeyResponseWithClearKeyData:(NSData *)key initializationVector:(NSData *)iv { return [self _apxClear:YES]; }
+ (instancetype)contentKeyResponseWithAuthorizationTokenData:(NSData *)token { return [self _apxClear:NO]; }
@end

@interface AVContentKeyRequest () {
 @package
  __weak AVContentKeySession *_session;
  AVContentKeySpecifier *_specifier;
  NSData *_initializationData;
  __weak id<AVContentKeyRecipient> _recipient;
  BOOL _renews, _persistable;
  AVContentKeyRequestStatus _status;  // the rest under @synchronized(self)
  NSError *_error;
  AVContentKey *_key;
}
@end
@interface AVContentKeySession ()
- (void)_apxTell:(void (^)(id<AVContentKeySessionDelegate>))block;
- (void)_apxAsk:(id)identifier data:(NSData *)data options:(NSDictionary *)options for:(id<AVContentKeyRecipient>)recipient like:(AVContentKeyRequest *)old persistable:(BOOL)persistable;
- (void)_apxProvide:(AVContentKey *)key to:(id<AVContentKeyRecipient>)recipient;
@end
@implementation AVContentKeyRequest
- (instancetype)_initApx { return [super init]; }
- (AVContentKeyRequestStatus)status { @synchronized(self) { return _status; } }
- (NSError *)error { @synchronized(self) { return _error; } }
- (AVContentKey *)contentKey { @synchronized(self) { return _key; } }
- (id)identifier { return _specifier.identifier; }
- (NSData *)initializationData { return _initializationData; }
- (NSDictionary *)options { return _specifier.options; }
- (AVContentKeySpecifier *)contentKeySpecifier { return _specifier; }
- (BOOL)renewsExpiringResponseData { return _renews; }
- (BOOL)canProvidePersistableContentKey { return _persistable; }
- (id<AVContentKeyRecipient>)originatingRecipient { return _recipient; }
- (BOOL)_apxEnd:(AVContentKeyRequestStatus)status error:(NSError *)error { return [self _apxEnd:status error:error key:nil]; }
- (BOOL)_apxEnd:(AVContentKeyRequestStatus)status error:(NSError *)error key:(AVContentKey *)key {  // NO: it had ended before
  @synchronized(self) {
    if (_status != AVContentKeyRequestStatusRequestingResponse) return NO;
    _status = status;
    _error = error;
    _key = key;
  }
  return YES;
}
- (void)_apxFail:(NSError *)error {
  if (![self _apxEnd:AVContentKeyRequestStatusFailed error:error]) return;
  AVContentKeySession *s = _session;
  [s _apxTell:^(id<AVContentKeySessionDelegate> d) {
    if ([d respondsToSelector:@selector(contentKeySession:contentKeyRequest:didFailWithError:)]) [d contentKeySession:s contentKeyRequest:self didFailWithError:error];
  }];
}
- (void)makeStreamingContentKeyRequestDataForApp:(NSData *)app contentIdentifier:(NSData *)content options:(NSDictionary *)options completionHandler:(void (^)(NSData *, NSError *))handler {
  NSError *error = noFairPlay();
  AVContentKeySession *s = _session;
  dispatch_async(s.delegateQueue ?: dispatch_get_global_queue(0, 0), ^{ handler(nil, error); });
}
- (void)processContentKeyResponse:(AVContentKeyResponse *)response {
  AVContentKeySession *s = _session;
  if (!response) return;
  if (!response->_clear || ![_specifier.keySystem isEqual:AVContentKeySystemClearKey]) return [self _apxFail:noFairPlay()];
  AVContentKey *key = [AVContentKey alloc];
  key->_specifier = _specifier;
  if (![self _apxEnd:AVContentKeyRequestStatusReceivedResponse error:nil key:key]) return;
  apx_gap("AVFoundation: a key that an app hands to a content key session (nothing is unlocked with it)");
  id<AVContentKeyRecipient> to = _recipient;
  [s _apxTell:^(id<AVContentKeySessionDelegate> d) {
    if ([d respondsToSelector:@selector(contentKeySession:contentKeyRequestDidSucceed:)]) [d contentKeySession:s contentKeyRequestDidSucceed:self];
  }];
  if (to) [s _apxProvide:key to:to];
}
- (void)processContentKeyResponseError:(NSError *)error { [self _apxFail:error ?: ApxMediaError(AVErrorUnknown, @"Cannot Open", @"The app has no key.")]; }
- (BOOL)respondByRequestingPersistableContentKeyRequestAndReturnError:(NSError **)out {
  AVContentKeySession *s = _session;
  if (![s.delegate respondsToSelector:@selector(contentKeySession:didProvidePersistableContentKeyRequest:)])
    [NSException raise:NSInternalInconsistencyException format:@"The delegate has no contentKeySession:didProvidePersistableContentKeyRequest:"];
  if ([self _apxEnd:AVContentKeyRequestStatusCancelled error:nil])
    [s _apxAsk:_specifier.identifier data:_initializationData options:_specifier.options for:_recipient like:nil persistable:YES];
  return YES;
}
- (void)respondByRequestingPersistableContentKeyRequest { [self respondByRequestingPersistableContentKeyRequestAndReturnError:NULL]; }
@end
@implementation AVPersistableContentKeyRequest
- (NSData *)persistableContentKeyFromKeyVendorResponse:(NSData *)response options:(NSDictionary *)options error:(NSError **)out {
  if (out) *out = noFairPlay();
  return nil;
}
@end

@implementation AVContentKeySession {
  NSHashTable *_recipients;  // weak, as an asset may go; with what follows under @synchronized(self)
  NSMutableArray<AVContentKeyRequest *> *_open;
  BOOL _expired;
  __weak id<AVContentKeySessionDelegate> _delegate;
  dispatch_queue_t _queue;
}
+ (instancetype)contentKeySessionWithKeySystem:(AVContentKeySystem)system { return [[self alloc] _initApx:system storage:nil]; }
+ (instancetype)contentKeySessionWithKeySystem:(AVContentKeySystem)system storageDirectoryAtURL:(NSURL *)storage {
  return [[self alloc] _initApx:system storage:storage];
}
- (instancetype)_initApx:(AVContentKeySystem)system storage:(NSURL *)storage {
  if ((self = [super init])) {
    _keySystem = [system copy];
    _storageURL = storage;
    _recipients = [NSHashTable weakObjectsHashTable];
    _open = [NSMutableArray array];
  }
  return self;
}
- (NSData *)contentProtectionSessionIdentifier { return nil; }
- (void)setDelegate:(id<AVContentKeySessionDelegate>)delegate queue:(dispatch_queue_t)queue {
  if (delegate && !queue) [NSException raise:NSInvalidArgumentException format:@"A content key session's delegate needs a queue"];
  @synchronized(self) {
    _delegate = delegate;
    _queue = queue;
  }
}
- (id<AVContentKeySessionDelegate>)delegate { @synchronized(self) { return _delegate; } }
- (dispatch_queue_t)delegateQueue { @synchronized(self) { return _queue; } }
- (void)_apxTell:(void (^)(id<AVContentKeySessionDelegate>))block {
  dispatch_queue_t queue = self.delegateQueue;
  if (!queue) return;
  dispatch_async(queue, ^{
    id<AVContentKeySessionDelegate> d = self.delegate;
    if (d) block(d);
  });
}
- (NSArray *)contentKeyRecipients { @synchronized(self) { return _recipients.allObjects; } }
- (void)addContentKeyRecipient:(id<AVContentKeyRecipient>)recipient {
  if (!recipient) return;
  @synchronized(self) {
    if (_expired || [_recipients containsObject:recipient]) return;
    [_recipients addObject:recipient];
  }
  if (![(id)recipient isKindOfClass:AVURLAsset.class]) return;
  // Only the playlist says whether there is a key, and which.
  __weak AVURLAsset *weak = (AVURLAsset *)recipient;
  __weak AVContentKeySession *me = self;
  [(AVURLAsset *)recipient _apxLoad:^{
    AVURLAsset *a = weak;
    NSString *key = a._apxStream ? a._apxStream->_lockedBy : nil;
    if (key && [me.contentKeyRecipients containsObject:a]) [me _apxAsk:key data:nil options:nil for:a like:nil persistable:NO];
  }];
}
- (void)removeContentKeyRecipient:(id<AVContentKeyRecipient>)recipient {
  @synchronized(self) { [_recipients removeObject:recipient]; }
}
- (void)_apxAsk:(id)identifier data:(NSData *)data options:(NSDictionary *)options for:(id<AVContentKeyRecipient>)recipient like:(AVContentKeyRequest *)old persistable:(BOOL)persistable {
  AVContentKeyRequest *r = [[persistable ? AVPersistableContentKeyRequest.class : AVContentKeyRequest.class alloc] _initApx];
  r->_session = self;
  r->_specifier = [AVContentKeySpecifier contentKeySpecifierForKeySystem:_keySystem identifier:identifier ?: data options:options];
  r->_initializationData = [data copy];
  r->_recipient = recipient;
  r->_renews = old != nil;
  r->_persistable = persistable;
  @synchronized(self) {
    if (_expired) return;
    [_open filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(AVContentKeyRequest *o, id names) { return o.status == AVContentKeyRequestStatusRequestingResponse; }]];
    [_open addObject:r];
  }
  [self _apxTell:^(id<AVContentKeySessionDelegate> d) {
    if (persistable) return [d contentKeySession:self didProvidePersistableContentKeyRequest:(AVPersistableContentKeyRequest *)r];
    if (old && [d respondsToSelector:@selector(contentKeySession:didProvideRenewingContentKeyRequest:)])
      return [d contentKeySession:self didProvideRenewingContentKeyRequest:r];
    if (!old && [d respondsToSelector:@selector(contentKeySession:didProvideContentKeyRequests:forInitializationData:)])
      return [d contentKeySession:self didProvideContentKeyRequests:@[ r ] forInitializationData:r.initializationData];
    [d contentKeySession:self didProvideContentKeyRequest:r];
  }];
}
- (void)_apxProvide:(AVContentKey *)key to:(id<AVContentKeyRecipient>)recipient {
  dispatch_queue_t queue = self.delegateQueue;
  if (queue && [(id)recipient respondsToSelector:@selector(contentKeySession:didProvideContentKey:)])
    dispatch_async(queue, ^{ [recipient contentKeySession:self didProvideContentKey:key]; });
}
- (void)processContentKeyRequestWithIdentifier:(id)identifier initializationData:(NSData *)data options:(NSDictionary *)options {
  if (!identifier && !data) [NSException raise:NSInvalidArgumentException format:@"A key request needs an identifier or initialization data"];
  [self _apxAsk:identifier data:data options:options for:nil like:nil persistable:NO];
}
- (void)renewExpiringResponseDataForContentKeyRequest:(AVContentKeyRequest *)r {
  if (r) [self _apxAsk:r.identifier data:r.initializationData options:r.options for:r.originatingRecipient like:r persistable:NO];
}
- (void)expire {
  NSArray<AVContentKeyRequest *> *open;
  @synchronized(self) {
    if (_expired) return;
    _expired = YES;
    open = [_open copy];
    [_open removeAllObjects];
    [_recipients removeAllObjects];
  }
  for (AVContentKeyRequest *r in open) [r _apxEnd:AVContentKeyRequestStatusCancelled error:nil];
}
- (void)_apxNone:(void (^)(NSData *, NSError *))handler {
  NSError *error = noFairPlay();
  dispatch_async(self.delegateQueue ?: dispatch_get_global_queue(0, 0), ^{ handler(nil, error); });
}
- (void)makeSecureTokenForExpirationDateOfPersistableContentKey:(NSData *)key completionHandler:(void (^)(NSData *, NSError *))handler { [self _apxNone:handler]; }
- (void)invalidatePersistableContentKey:(NSData *)key options:(NSDictionary *)options completionHandler:(void (^)(NSData *, NSError *))handler { [self _apxNone:handler]; }
- (void)invalidateAllPersistableContentKeysForApp:(NSData *)app options:(NSDictionary *)options completionHandler:(void (^)(NSData *, NSError *))handler { [self _apxNone:handler]; }
+ (NSArray *)pendingExpiredSessionReportsWithAppIdentifier:(NSData *)app storageDirectoryAtURL:(NSURL *)storage { return @[]; }
+ (void)removePendingExpiredSessionReports:(NSArray *)reports withAppIdentifier:(NSData *)app storageDirectoryAtURL:(NSURL *)storage {}
@end
@implementation AVURLAsset (AVAssetContentKeyRecipient)
- (BOOL)mayRequireContentKeysForMediaDataProcessing { return self.hasProtectedContent; }
@end
