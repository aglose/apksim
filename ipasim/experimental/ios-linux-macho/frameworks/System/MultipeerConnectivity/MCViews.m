// The framework's own questions: who to invite, and whether to accept.
#import "MC_Private.h"

@interface MCAdvertiserAssistant () <MCNearbyServiceAdvertiserDelegate>
@end
@implementation MCAdvertiserAssistant {
  MCNearbyServiceAdvertiser *_advertiser;
}
- (instancetype)init { return [self initWithServiceType:@"" discoveryInfo:nil session:(MCSession *_Nonnull)nil]; }
- (instancetype)initWithServiceType:(NSString *)type discoveryInfo:(NSDictionary<NSString *, NSString *> *)info session:(MCSession *)session {
  if ((self = [super init])) {
    _session = session;
    _advertiser = [[MCNearbyServiceAdvertiser alloc] initWithPeer:session.myPeerID discoveryInfo:info serviceType:type];
    _advertiser.delegate = self;
  }
  return self;
}
- (NSDictionary<NSString *, NSString *> *)discoveryInfo { return _advertiser.discoveryInfo; }
- (NSString *)serviceType { return _advertiser.serviceType; }
- (void)start { [_advertiser startAdvertisingPeer]; }
- (void)stop { [_advertiser stopAdvertisingPeer]; }
- (void)advertiser:(MCNearbyServiceAdvertiser *)a didNotStartAdvertisingPeer:(NSError *)e {
  apx_log([NSString stringWithFormat:@"MCAdvertiserAssistant: it could not start: %@", e].UTF8String);
}
- (void)advertiser:(MCNearbyServiceAdvertiser *)a didReceiveInvitationFromPeer:(MCPeerID *)peer withContext:(NSData *)context
    invitationHandler:(void (^)(BOOL, MCSession *))answer {
  ApxOnMain(^{
    id<MCAdvertiserAssistantDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(advertiserAssistantWillPresentInvitation:)]) [d advertiserAssistantWillPresentInvitation:self];
    // UNDOCUMENTED: the words.
    ApxSystemAlert([NSString stringWithFormat:@"“%@” Wants to Connect", peer.displayName], nil, @[ @"Decline", @"Accept" ], ^(NSInteger i) {
      answer(i == 1, self.session);
      if ([d respondsToSelector:@selector(advertiserAssistantDidDismissInvitation:)]) [d advertiserAssistantDidDismissInvitation:self];
    });
  });
}
@end

@interface MCBrowserViewController () <UITableViewDataSource, UITableViewDelegate>
@end
@implementation MCBrowserViewController {
  UITableView *_table;
  UIBarButtonItem *_done;
  NSMutableArray<MCPeerID *> *_peers;
}
- (instancetype)initWithServiceType:(NSString *)type session:(MCSession *)session {
  return [self initWithBrowser:[[MCNearbyServiceBrowser alloc] initWithPeer:session.myPeerID serviceType:type] session:session];
}
- (instancetype)initWithBrowser:(MCNearbyServiceBrowser *)browser session:(MCSession *)session {
  if (![browser isKindOfClass:MCNearbyServiceBrowser.class] || ![session isKindOfClass:MCSession.class])
    [NSException raise:NSInvalidArgumentException format:@"MCBrowserViewController: no browser or no session"];
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _browser = browser;
    _session = session;
    _maximumNumberOfPeers = kMCSessionMaximumNumberOfPeers;
    _minimumNumberOfPeers = kMCSessionMinimumNumberOfPeers;
    _peers = [NSMutableArray array];
  }
  return self;
}
- (void)setMaximumNumberOfPeers:(NSUInteger)n { _maximumNumberOfPeers = MIN(MAX(n, kMCSessionMinimumNumberOfPeers), kMCSessionMaximumNumberOfPeers); }
- (void)setMinimumNumberOfPeers:(NSUInteger)n { _minimumNumberOfPeers = MIN(MAX(n, kMCSessionMinimumNumberOfPeers), kMCSessionMaximumNumberOfPeers); }
- (void)viewDidLoad {
  [super viewDidLoad];
  _table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStyleGrouped];
  _table.dataSource = self;
  _table.delegate = self;
  __weak MCBrowserViewController *weak = self;
  UINavigationItem *bar = ApxPlaceholder(self, @"Nearby Devices", @"Cancel", _table, nil, ^{
    MCBrowserViewController *me = weak;
    [me.delegate browserViewControllerWasCancelled:me];
  });
  _done = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_apxDone)];
  bar.rightBarButtonItem = _done;
  [self _apxChanged];
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (_browser.delegate && _browser.delegate != self) return;  // the app runs it
  _session->_watcher = self;
  _browser.delegate = self;
  [_browser startBrowsingForPeers];
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (_browser.delegate != self) return;
  [_browser stopBrowsingForPeers];
  _browser.delegate = nil;
}
- (void)_apxDone { [_delegate browserViewControllerDidFinish:self]; }
- (void)_apxChanged {
  _done.enabled = _session.connectedPeers.count + 1 >= _minimumNumberOfPeers;
  [_table reloadData];
}
- (void)browser:(MCNearbyServiceBrowser *)browser didNotStartBrowsingForPeers:(NSError *)e {
  apx_log([NSString stringWithFormat:@"MCBrowserViewController: it cannot look for peers: %@", e].UTF8String);
}
- (void)browser:(MCNearbyServiceBrowser *)browser foundPeer:(MCPeerID *)peer withDiscoveryInfo:(NSDictionary<NSString *, NSString *> *)info {
  ApxOnMain(^{
    id<MCBrowserViewControllerDelegate> d = self.delegate;
    if ([self->_peers containsObject:peer]) return;
    if ([d respondsToSelector:@selector(browserViewController:shouldPresentNearbyPeer:withDiscoveryInfo:)] &&
        ![d browserViewController:self shouldPresentNearbyPeer:peer withDiscoveryInfo:info])
      return;
    [self->_peers addObject:peer];
    [self _apxChanged];
  });
}
- (void)browser:(MCNearbyServiceBrowser *)browser lostPeer:(MCPeerID *)peer {
  ApxOnMain(^{
    [self->_peers removeObject:peer];
    [self _apxChanged];
  });
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)_peers.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)at {
  UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"peer"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"peer"];
  MCPeerID *peer = _peers[(NSUInteger)at.row];
  cell.textLabel.text = peer.displayName;
  cell.detailTextLabel.text = @[ @"", @"Connecting…", @"Connected" ][(NSUInteger)[_session _apxStateOf:peer]];
  return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)at {
  [table deselectRowAtIndexPath:at animated:YES];
  MCPeerID *peer = _peers[(NSUInteger)at.row];
  if (_session.connectedPeers.count + 1 >= _maximumNumberOfPeers || [_session _apxStateOf:peer] != MCSessionStateNotConnected) return;
  [_browser invitePeer:peer toSession:_session withContext:nil timeout:0];
  // The row says so once the invitation is out.
  dispatch_async(ApxMCQueue(), ^{ ApxOnMain(^{ [self _apxChanged]; }); });
}
@end
