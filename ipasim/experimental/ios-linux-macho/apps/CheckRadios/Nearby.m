// Peers: this app in two or three runners at once.
#import <MultipeerConnectivity/MultipeerConnectivity.h>
#import "Radios.h"

@interface Party : NSObject <MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate, MCBrowserViewControllerDelegate, NSStreamDelegate>
@end
@implementation Party {
 @public
  MCSession *_session;
  MCNearbyServiceAdvertiser *_shop;
  MCNearbyServiceBrowser *_looks;
  MCAdvertiserAssistant *_assistant;
  NSMutableDictionary<NSString *, MCPeerID *> *_found;
  NSOutputStream *_out;
  NSInputStream *_in;
  NSProgress *_sends;
  void (^_later)(BOOL, MCSession *);
  BOOL _eager;
}
- (instancetype)initWithName:(NSString *)name {
  if ((self = [super init])) {
    MCPeerID *me = [[MCPeerID alloc] initWithDisplayName:name];
    NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:me requiringSecureCoding:YES error:NULL];
    MCPeerID *again = [NSKeyedUnarchiver unarchivedObjectOfClass:MCPeerID.class fromData:kept error:NULL];
    say(@"peer %@ %d %d", again.displayName, [again isEqual:me], [me isEqual:[[MCPeerID alloc] initWithDisplayName:name]]);
    _session = [[MCSession alloc] initWithPeer:again];
    _session.delegate = self;
    _found = [NSMutableDictionary dictionary];
  }
  return self;
}
- (NSArray *)others { return _session.connectedPeers; }
- (void)session:(MCSession *)s peer:(MCPeerID *)p didChangeState:(MCSessionState)state {
  say(state == MCSessionStateConnected ? @"%@ is %ld of %lu" : @"%@ is %ld", p.displayName, (long)state, (unsigned long)s.connectedPeers.count);
  if (state != MCSessionStateConnected || !_eager) return;
  _eager = NO;
  NSOutputStream *out = [s startStreamWithName:@"early" toPeer:p error:NULL];
  [out open];
  [out write:(const uint8_t *)"now" maxLength:3];
  [out close];
}
- (void)session:(MCSession *)s didReceiveData:(NSData *)d fromPeer:(MCPeerID *)p { say(@"%@ says %@", p.displayName, d.length > 99 ? @(d.length) : text(d)); }
- (void)session:(MCSession *)s didReceiveStream:(NSInputStream *)in withName:(NSString *)name fromPeer:(MCPeerID *)p {
  say(@"%@ streams %@", p.displayName, name);
  dispatch_async(dispatch_get_main_queue(), ^{
    self->_in = in;
    in.delegate = self;
    [in scheduleInRunLoop:NSRunLoop.mainRunLoop forMode:NSDefaultRunLoopMode];
    [in open];
  });
}
- (void)stream:(NSStream *)s handleEvent:(NSStreamEvent)e {
  uint8_t b[64];
  if (e == NSStreamEventHasBytesAvailable) {
    NSInteger n = [(NSInputStream *)s read:b maxLength:sizeof b];
    if (n > 0) say(@"stream has %@", text([NSData dataWithBytes:b length:(NSUInteger)n]));
  } else if (e == NSStreamEventEndEncountered) say(@"stream ends");
}
- (void)session:(MCSession *)s didStartReceivingResourceWithName:(NSString *)name fromPeer:(MCPeerID *)p withProgress:(NSProgress *)progress {
  say(@"gets %@ of %lld", name, progress.totalUnitCount);
  if ([name isEqual:@"unwanted"]) [progress cancel];
}
- (void)session:(MCSession *)s didFinishReceivingResourceWithName:(NSString *)name fromPeer:(MCPeerID *)p atURL:(NSURL *)url withError:(NSError *)e {
  say(@"got %@ %@ %lu", why(e), url.lastPathComponent, (unsigned long)[NSData dataWithContentsOfURL:url ?: [NSURL fileURLWithPath:@"/none"]].length);
}
- (void)advertiser:(MCNearbyServiceAdvertiser *)a didReceiveInvitationFromPeer:(MCPeerID *)p withContext:(NSData *)context invitationHandler:(void (^)(BOOL, MCSession *))answer {
  say(@"%@ invites with %@", p.displayName, text(context));
  if ([text(context) isEqual:@"wait"]) _later = answer;
  else answer(![text(context) isEqual:@"no"], _session);
}
- (void)advertiser:(MCNearbyServiceAdvertiser *)a didNotStartAdvertisingPeer:(NSError *)e { say(@"no shop %@", why(e)); }
- (void)browser:(MCNearbyServiceBrowser *)b foundPeer:(MCPeerID *)p withDiscoveryInfo:(NSDictionary *)info {
  say(@"found %@ %@", p.displayName, info[@"sells"]);
  dispatch_async(dispatch_get_main_queue(), ^{ self->_found[p.displayName] = p; });
}
- (void)browser:(MCNearbyServiceBrowser *)b lostPeer:(MCPeerID *)p { say(@"lost %@", p.displayName); }
- (void)browser:(MCNearbyServiceBrowser *)b didNotStartBrowsingForPeers:(NSError *)e { say(@"no search %@", why(e)); }
- (void)browserViewControllerDidFinish:(MCBrowserViewController *)vc {
  say(@"picked %lu", (unsigned long)_session.connectedPeers.count);
  [vc dismissViewControllerAnimated:NO completion:nil];
}
- (void)browserViewControllerWasCancelled:(MCBrowserViewController *)vc {
  say(@"picked none");
  [vc dismissViewControllerAnimated:NO completion:nil];
}
@end

void nearby(UIWindow *window) {
  static Party *me;
  on(@"party", ^(NSString *name) {
    int threw = 0;
    for (NSString *type in @[ @"", @"a--b", @"-a", @"1234", @"Big", @"sixteen-letters-" ])
      @try { (void)[[MCNearbyServiceBrowser alloc] initWithPeer:[[MCPeerID alloc] initWithDisplayName:@"x"] serviceType:type]; } @catch (NSException *e) { threw++; }
    me = [[Party alloc] initWithName:name];
    say(@"threw %d", threw);
  });
  on(@"advertise", ^(NSString *sells) {
    [me->_shop stopAdvertisingPeer];
    me->_shop = [[MCNearbyServiceAdvertiser alloc] initWithPeer:me->_session.myPeerID discoveryInfo:sells.length ? @{@"sells" : sells} : nil serviceType:@"check-party"];
    me->_shop.delegate = me;
    [me->_shop startAdvertisingPeer];
  });
  on(@"unadvertise", ^(NSString *a) { [me->_shop stopAdvertisingPeer]; });
  on(@"assist", ^(NSString *a) {
    me->_assistant = [[MCAdvertiserAssistant alloc] initWithServiceType:@"check-party" discoveryInfo:nil session:me->_session];
    [me->_assistant start];
  });
  on(@"browse", ^(NSString *type) {
    [me->_looks stopBrowsingForPeers];
    me->_looks = [[MCNearbyServiceBrowser alloc] initWithPeer:me->_session.myPeerID serviceType:type.length ? type : @"check-party"];
    me->_looks.delegate = me;
    [me->_looks startBrowsingForPeers];
  });
  on(@"pick", ^(NSString *a) {
    MCBrowserViewController *vc = [[MCBrowserViewController alloc] initWithServiceType:@"check-party" session:me->_session];
    vc.delegate = me;
    [window.rootViewController presentViewController:vc animated:NO completion:nil];
  });
  on(@"invite", ^(NSString *to) {  // NAME/CONTEXT
    NSArray *parts = [to componentsSeparatedByString:@"/"];
    [me->_looks invitePeer:me->_found[parts[0]] toSession:me->_session withContext:[parts[1] dataUsingEncoding:4] timeout:[parts[1] isEqual:@"wait"] ? 0.5 : 0];
  });
  on(@"accept", ^(NSString *a) { me->_later(YES, me->_session); });
  on(@"say", ^(NSString *what) {
    NSError *e = nil;
    BOOL ok = [me->_session sendData:[what isEqual:@"much"] ? [NSMutableData dataWithLength:3000000] : [what dataUsingEncoding:4] toPeers:me.others
                            withMode:MCSessionSendDataReliable error:&e];
    say(@"said %d %@", ok, why(e));
  });
  on(@"alone", ^(NSString *a) {
    NSError *e = nil;
    [me->_session sendData:[NSData data] toPeers:@[ [[MCPeerID alloc] initWithDisplayName:@"nobody"] ] withMode:MCSessionSendDataUnreliable error:&e];
    say(@"alone %@", why(e));
  });
  on(@"stream", ^(NSString *what) {
    me->_out = [me->_session startStreamWithName:@"tune" toPeer:me.others[0] error:NULL];
    [me->_out open];
    say(@"wrote %ld", (long)[me->_out write:(const uint8_t *)what.UTF8String maxLength:what.length]);
  });
  on(@"endstream", ^(NSString *a) { [me->_out close]; });
  on(@"file", ^(NSString *name) {
    NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"big"]];
    [[NSMutableData dataWithLength:5000000] writeToURL:u atomically:YES];
    if ([name isEqual:@"none"]) u = [NSURL fileURLWithPath:@"/none"];
    if ([name isEqual:@"ftp"]) u = [NSURL URLWithString:@"ftp://example.com/x"];
    me->_sends = [me->_session sendResourceAtURL:u withName:name toPeer:me.others[0] withCompletionHandler:^(NSError *e) {
      say(@"file %@ %g", why(e), me->_sends.fractionCompleted);
    }];
  });
  on(@"eager", ^(NSString *a) { me->_eager = YES; });
  on(@"web", ^(NSString *at) {  // PORT/PATH
    [me->_session sendResourceAtURL:[NSURL URLWithString:[@"http://127.0.0.1:" stringByAppendingString:at]] withName:@"page" toPeer:me.others[0]
              withCompletionHandler:^(NSError *e) { say(@"web %@", why(e)); }];
  });
  on(@"leave", ^(NSString *a) { [me->_session disconnect]; });
  on(@"room", ^(NSString *a) {  // two sessions of one process, which the app itself introduces to each other
    static Party *left, *right;
    left = [[Party alloc] initWithName:@"Left"], right = [[Party alloc] initWithName:@"Right"];
    MCSession *l = left->_session, *r = right->_session;
    [l nearbyConnectionDataForPeer:r.myPeerID withCompletionHandler:^(NSData *ld, NSError *e) {
      [r nearbyConnectionDataForPeer:l.myPeerID withCompletionHandler:^(NSData *rd, NSError *e) {
        [l connectPeer:r.myPeerID withNearbyConnectionData:rd];
        [r connectPeer:l.myPeerID withNearbyConnectionData:ld];
      }];
    }];
  });
}
