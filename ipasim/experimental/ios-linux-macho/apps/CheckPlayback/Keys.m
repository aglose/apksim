// The keys of protected media: the app is asked, and hears that there is no FairPlay.
#import "Check.h"

@interface KeyMaster : NSObject <AVContentKeySessionDelegate>
@property NSMutableArray<AVContentKeyRequest *> *requests;
@property NSMutableArray<NSError *> *errors;
@property NSError *spc;
@property int succeeded, persistable;
@property BOOL wantsPersistable;
@end
@implementation KeyMaster
- (instancetype)init {
  if ((self = [super init])) {
    _requests = [NSMutableArray array];
    _errors = [NSMutableArray array];
  }
  return self;
}
- (void)contentKeySession:(AVContentKeySession *)s didProvideContentKeyRequest:(AVContentKeyRequest *)r {
  [_requests addObject:r];
  INT(r.status, AVContentKeyRequestStatusRequestingResponse);
  if (_wantsPersistable) return [r respondByRequestingPersistableContentKeyRequest];
  if (![s.keySystem isEqual:AVContentKeySystemFairPlayStreaming]) return;
  [r makeStreamingContentKeyRequestDataForApp:[NSData data] contentIdentifier:nil options:nil completionHandler:^(NSData *spc, NSError *error) {
    CHECK(!spc && error);
    self.spc = error;
    [r processContentKeyResponseError:error];
  }];
}
- (void)contentKeySession:(AVContentKeySession *)s didProvidePersistableContentKeyRequest:(AVPersistableContentKeyRequest *)r {
  CHECK([r isKindOfClass:AVPersistableContentKeyRequest.class] && r.canProvidePersistableContentKey);
  self.persistable++;
  NSError *error;
  SAME([r persistableContentKeyFromKeyVendorResponse:[NSData data] options:nil error:&error], nil);
  CHECK(error);
}
- (void)contentKeySession:(AVContentKeySession *)s contentKeyRequest:(AVContentKeyRequest *)r didFailWithError:(NSError *)error { [_errors addObject:error]; }
- (void)contentKeySession:(AVContentKeySession *)s contentKeyRequestDidSucceed:(AVContentKeyRequest *)r { self.succeeded++; }
@end

void check_keys(void) {
  AVContentKeySession *s = [AVContentKeySession contentKeySessionWithKeySystem:AVContentKeySystemFairPlayStreaming];
  KeyMaster *m = [KeyMaster new];
  SAME(thrown(^{ [s setDelegate:m queue:nil]; }), NSInvalidArgumentException);
  [s setDelegate:m queue:dispatch_get_global_queue(0, 0)];
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:remote(@"fair.m3u8") options:nil], *open = [AVURLAsset URLAssetWithURL:remote(@"short.m3u8") options:nil];
  [s addContentKeyRecipient:a];
  [s addContentKeyRecipient:open];
  INT(s.contentKeyRecipients.count, 2);
  WAIT(m.errors.count);
  INT(m.requests.count, 1);
  AVContentKeyRequest *r = m.requests.firstObject;
  SAME(r.identifier, @"skd://the-key");
  CHECK(r.originatingRecipient == (id)a);
  INT(r.status, AVContentKeyRequestStatusFailed);
  SAME(r.error, m.spc);
  CHECK(a.mayRequireContentKeysForMediaDataProcessing && !open.mayRequireContentKeysForMediaDataProcessing);
  AVPlayer *p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:a]];
  WAIT(p.currentItem.status);
  INT(p.currentItem.status, AVPlayerItemStatusFailed);

  SAME(thrown(^{ [s processContentKeyRequestWithIdentifier:nil initializationData:nil options:nil]; }), NSInvalidArgumentException);
  m.wantsPersistable = YES;
  [s processContentKeyRequestWithIdentifier:@"other" initializationData:nil options:nil];
  WAIT(m.persistable);
  [s expire];
  [s processContentKeyRequestWithIdentifier:@"late" initializationData:nil options:nil];
  rest(0.1);
  INT(m.requests.count, 2);

  AVContentKeySession *clear = [AVContentKeySession contentKeySessionWithKeySystem:AVContentKeySystemClearKey];
  KeyMaster *own = [KeyMaster new];
  dispatch_queue_t queue = dispatch_queue_create("keys", NULL);
  [clear setDelegate:own queue:queue];
  [clear processContentKeyRequestWithIdentifier:@"k" initializationData:nil options:nil];
  dispatch_sync(queue, ^{});
  [own.requests.firstObject processContentKeyResponse:[AVContentKeyResponse contentKeyResponseWithClearKeyData:[NSMutableData dataWithLength:16] initializationVector:nil]];
  dispatch_sync(queue, ^{});
  INT(own.succeeded, 1);
  SAME(own.requests.firstObject.contentKey.contentKeySpecifier.identifier, @"k");
  [clear processContentKeyRequestWithIdentifier:@"no" initializationData:nil options:nil];
  dispatch_sync(queue, ^{});
  AVContentKeyRequest *ended = own.requests.lastObject;
  [ended processContentKeyResponseError:[NSError errorWithDomain:@"mine" code:1 userInfo:nil]];
  [ended processContentKeyResponse:[AVContentKeyResponse contentKeyResponseWithClearKeyData:[NSMutableData dataWithLength:16] initializationVector:nil]];
  SAME(ended.contentKey, nil);  // it had its answer
}
