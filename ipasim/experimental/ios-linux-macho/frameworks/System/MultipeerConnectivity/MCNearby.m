// Finding peers: each one that advertises is a Bonjour service whose name is the peer's key; its display name and the app's pairs are in the TXT record.
#include <unistd.h>
#import "MC_Private.h"
#include "bonjour.h"

static NSString *const kName = @"apxname";
void ApxMCCheckType(NSString *type) {
  NSCharacterSet *others = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-"].invertedSet;
  if (![type isKindOfClass:NSString.class] || !type.length || type.length > 15 || [type rangeOfCharacterFromSet:others].length ||
      ![type rangeOfCharacterFromSet:NSCharacterSet.lowercaseLetterCharacterSet].length || [type hasPrefix:@"-"] || [type hasSuffix:@"-"] || [type containsString:@"--"])
    [NSException raise:NSInvalidArgumentException format:@"MultipeerConnectivity: \"%@\" is no service type: 1 to 15 of a-z, 0-9 and single hyphens inside, with a letter", type];
}
static void check_peer(id peer) {
  if (![peer isKindOfClass:MCPeerID.class]) [NSException raise:NSInvalidArgumentException format:@"MultipeerConnectivity: no peer ID"];
}
static NSString *service(NSString *type) { return [NSString stringWithFormat:@"_%@._tcp", type]; }
// UNDOCUMENTED: the error's domain, which is the one of the lower framework.
static NSError *refused(int code) { return [NSError errorWithDomain:NSNetServicesErrorDomain code:code userInfo:nil]; }

static NSHashTable<MCNearbyServiceAdvertiser *> *gAdvertisers;  // that run; on the queue
MCNearbyServiceAdvertiser *ApxMCAdvertiserOf(NSString *key, NSString *type) {
  for (MCNearbyServiceAdvertiser *a in gAdvertisers) if ([a.myPeerID->_key isEqual:key] && [a.serviceType isEqual:type]) return a;
  return nil;
}
@implementation MCNearbyServiceAdvertiser {
  dispatch_queue_t _queue;
  int _handle, _round;  // on the framework's queue
}
- (instancetype)init { return [self initWithPeer:(MCPeerID *_Nonnull)nil discoveryInfo:nil serviceType:@""]; }
- (instancetype)initWithPeer:(MCPeerID *)peer discoveryInfo:(NSDictionary<NSString *, NSString *> *)info serviceType:(NSString *)type {
  check_peer(peer);
  ApxMCCheckType(type);
  [info enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
    BOOL texts = [key isKindOfClass:NSString.class] && [value isKindOfClass:NSString.class];
    if (!texts || ![key length] || [key containsString:@"="] || [key lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 254)
      [NSException raise:NSInvalidArgumentException format:@"MCNearbyServiceAdvertiser: %@ cannot be in the discovery info: texts, no = in the key, 255 bytes together", key];
  }];
  if ((self = [super init])) {
    _myPeerID = peer;
    _serviceType = [type copy];
    _discoveryInfo = [info copy];
    _queue = dispatch_queue_create("MCNearbyServiceAdvertiser", DISPATCH_QUEUE_SERIAL);
  }
  return self;
}
- (void)dealloc { if (_handle > 0) apx_bonjour_unpublish(_handle); }
- (void)startAdvertisingPeer {
  dispatch_async(ApxMCQueue(), ^{
    if (self->_round & 1) return;  // it runs
    int round = ++self->_round;
    __weak MCNearbyServiceAdvertiser *weak = self;
    ApxLocalNetworkAsk(NULL, ^(int error) { dispatch_async(ApxMCQueue(), ^{ [weak _apxPublish:round error:error]; }); });
  });
}
- (void)_apxPublish:(int)round error:(int)error {
  if (round != _round) return;
  if (!error) {
    NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:_discoveryInfo ?: @{}];
    all[kName] = _myPeerID.displayName;
    for (NSString *key in all.allKeys) all[key] = [all[key] dataUsingEncoding:NSUTF8StringEncoding];
    NSData *txt = [NSNetService dataFromTXTRecordDictionary:all];
    char actual[256];
    int port = ApxMCPort();
    _handle = port ? apx_bonjour_publish(_myPeerID->_key.UTF8String, service(_serviceType).UTF8String, port, txt.bytes, txt.length, 0, actual) : -2;
    if (_handle <= 0) error = _handle == -1 ? NSNetServicesCollisionError : NSNetServicesUnknownError;
  }
  if (error) {
    _round++;
    dispatch_async(_queue, ^{
      id<MCNearbyServiceAdvertiserDelegate> d = self.delegate;
      if ([d respondsToSelector:@selector(advertiser:didNotStartAdvertisingPeer:)]) [d advertiser:self didNotStartAdvertisingPeer:refused(error)];
    });
    return;
  }
  if (!gAdvertisers) gAdvertisers = [NSHashTable weakObjectsHashTable];
  [gAdvertisers addObject:self];
}
- (void)stopAdvertisingPeer {
  dispatch_async(ApxMCQueue(), ^{
    if (self->_round & 1) self->_round++;
    if (self->_handle > 0) apx_bonjour_unpublish(self->_handle);
    self->_handle = 0;
    [gAdvertisers removeObject:self];
  });
}
- (void)_apxInvited:(ApxMCLink *)link about:(NSDictionary *)about {
  NSData *context = [about[@"context"] isKindOfClass:NSData.class] ? about[@"context"] : nil;
  __block BOOL answered = NO;
  void (^answer)(BOOL, MCSession *) = ^(BOOL yes, MCSession *session) {
    if (yes && !session) apx_log("MCNearbyServiceAdvertiser: an invitation was accepted without a session, so it is declined");
    dispatch_async(ApxMCQueue(), ^{
      if (answered) return;
      answered = YES;
      if (yes && session) return [session _apxAccept:link door:about[@"own"]];
      [link apxSend:ApxMCDecline contents:NSData.data];
      [link apxClose];
    });
  };
  dispatch_async(_queue, ^{
    id<MCNearbyServiceAdvertiserDelegate> d = self.delegate;
    if (d) [d advertiser:self didReceiveInvitationFromPeer:link->_peer withContext:context invitationHandler:answer];
    else answer(NO, nil);
  });
}
@end

@implementation MCNearbyServiceBrowser {
  dispatch_queue_t _queue;
  int _round;  // odd: it runs; these are on the framework's queue
  dispatch_source_t _source;
  NSMutableDictionary<NSString *, NSArray *> *_near;  // key: peer, TXT record, port
}
- (instancetype)init { return [self initWithPeer:(MCPeerID *_Nonnull)nil serviceType:@""]; }
- (instancetype)initWithPeer:(MCPeerID *)peer serviceType:(NSString *)type {
  check_peer(peer);
  ApxMCCheckType(type);
  if ((self = [super init])) {
    _myPeerID = peer;
    _serviceType = [type copy];
    _queue = dispatch_queue_create("MCNearbyServiceBrowser", DISPATCH_QUEUE_SERIAL);
    _near = [NSMutableDictionary dictionary];
  }
  return self;
}
- (void)dealloc { if (_source) dispatch_source_cancel(_source); }
- (void)startBrowsingForPeers {
  dispatch_async(ApxMCQueue(), ^{
    if (self->_round & 1) return;
    int round = ++self->_round;
    __weak MCNearbyServiceBrowser *weak = self;
    ApxLocalNetworkAsk(service(self->_serviceType).UTF8String, ^(int error) { dispatch_async(ApxMCQueue(), ^{ [weak _apxBrowse:round error:error]; }); });
  });
}
- (void)_apxBrowse:(int)round error:(int)error {
  if (round != _round) return;
  int fd = error ? -1 : apx_bonjour_watch();
  if (error || fd < 0) {
    _round++;
    dispatch_async(_queue, ^{
      id<MCNearbyServiceBrowserDelegate> d = self.delegate;
      if ([d respondsToSelector:@selector(browser:didNotStartBrowsingForPeers:)]) [d browser:self didNotStartBrowsingForPeers:refused(error ?: NSNetServicesUnknownError)];
    });
    return;
  }
  __weak MCNearbyServiceBrowser *weak = self;
  _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, ApxMCQueue());
  dispatch_source_set_event_handler(_source, ^{
    char bytes[4096];
    while (read(fd, bytes, sizeof bytes) > 0) {}
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), ApxMCQueue(), ^{ [weak _apxLook]; });
  });
  dispatch_source_set_cancel_handler(_source, ^{ close(fd); });
  dispatch_resume(_source);
  [self _apxLook];
}
// Of each service of the type: its name, type and TXT record in hexadecimal, and its port.
static NSArray<NSArray<NSString *> *> *services(NSString *type) {
  char *text = apx_bonjour_list(service(type).UTF8String);
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *line in [@(text ?: "") componentsSeparatedByString:@"\n"]) {
    NSArray *parts = [line componentsSeparatedByString:@"\t"];
    if (parts.count == 4) [all addObject:parts];
  }
  free(text);
  return all;
}
static NSData *unhex(NSString *s) {
  const char *p = s.UTF8String;
  NSMutableData *d = [NSMutableData data];
  for (unsigned v; p[0] && p[1] && sscanf(p, "%2x", &v) == 1; p += 2) [d appendBytes:&(uint8_t){(uint8_t)v} length:1];
  return d;
}
- (void)_apxLook {
  if (!(_round & 1)) return;
  NSMutableDictionary *now = [NSMutableDictionary dictionary];
  for (NSArray<NSString *> *parts in services(_serviceType)) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    [[NSNetService dictionaryFromTXTRecordData:unhex(parts[2])] enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSData *value, BOOL *stop) {
      info[key] = [[NSString alloc] initWithData:value encoding:NSUTF8StringEncoding];
    }];
    MCPeerID *peer = [MCPeerID _apxPeer:[[NSString alloc] initWithData:unhex(parts[0]) encoding:NSUTF8StringEncoding] name:info[kName]];
    if (!peer || [peer isEqual:_myPeerID]) continue;
    now[peer->_key] = @[ peer, parts[2], @(parts[3].integerValue) ];
    if ([_near[peer->_key] isEqual:now[peer->_key]]) continue;
    [info removeObjectForKey:kName];
    if (_near[peer->_key]) [self _apxTellLost:peer];
    dispatch_async(_queue, ^{ [self.delegate browser:self foundPeer:peer withDiscoveryInfo:info.count ? info : nil]; });
  }
  for (NSString *key in _near) if (!now[key]) [self _apxTellLost:_near[key][0]];
  _near = now;
}
- (void)_apxTellLost:(MCPeerID *)peer { dispatch_async(_queue, ^{ [self.delegate browser:self lostPeer:peer]; }); }
- (void)stopBrowsingForPeers {
  dispatch_async(ApxMCQueue(), ^{
    if (self->_round & 1) self->_round++;
    if (self->_source) dispatch_source_cancel(self->_source);
    self->_source = nil;
    [self->_near removeAllObjects];
  });
}
- (void)invitePeer:(MCPeerID *)peer toSession:(MCSession *)session withContext:(NSData *)context timeout:(NSTimeInterval)timeout {
  context = [context copy];
  dispatch_async(ApxMCQueue(), ^{
    NSInteger port = [self->_near[peer->_key][2] integerValue];
    // One that was found may be invited after the browser stopped.
    if (!port)
      for (NSArray<NSString *> *parts in services(self->_serviceType))
        if ([unhex(parts[0]) isEqual:[peer->_key dataUsingEncoding:NSUTF8StringEncoding]]) port = parts[3].integerValue;
    if (context.length > kMostHello / 2) {
      apx_log("MCNearbyServiceBrowser: the context of an invitation is over 512 KB, so the peer does not get it");
      port = -1;
    }
    [session _apxInvite:peer port:port type:self->_serviceType context:context timeout:timeout];
  });
}
@end
