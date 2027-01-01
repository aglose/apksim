// The screens of Game Center: to sign in, the dashboard, the access point, and the two that find players. How they look is UNDOCUMENTED.
#import "GK_Private.h"

UIViewController *ApxGKPresenter(void) {
  UIWindow *w = GKAccessPoint.shared.parentWindow ?: UIApplication.sharedApplication.keyWindow;
  UIViewController *vc = w.rootViewController;
  while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
  return vc;
}

@implementation ApxGKList {
  NSMutableArray<NSString *> *_titles;
  NSMutableArray<NSMutableArray<NSArray *> *> *_rows;  // title, value, what a tap does
}
- (void)apxClear {
  _titles = [NSMutableArray array];
  _rows = [NSMutableArray array];
  [self.tableView reloadData];
}
- (void)apxSection:(NSString *)title {
  if (!_rows) [self apxClear];
  [_titles addObject:title];
  [_rows addObject:[NSMutableArray array]];
}
- (void)apxRow:(NSString *)title value:(NSString *)value tap:(void (^)(void))tap {
  if (!_rows.count) [self apxSection:@""];
  [_rows.lastObject addObject:@[ title ?: @"", value ?: @"", tap ?: ^{} , @(tap != nil) ]];
  [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return (NSInteger)_rows.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)_rows[(NSUInteger)s].count; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return _titles[(NSUInteger)s].length ? _titles[(NSUInteger)s] : nil; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)at {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"row"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"row"];
  NSArray *row = _rows[(NSUInteger)at.section][(NSUInteger)at.row];
  c.textLabel.text = row[0];
  c.detailTextLabel.text = row[1];
  c.selectionStyle = [row[3] boolValue] ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)at {
  [t deselectRowAtIndexPath:at animated:YES];
  ((void (^)(void))_rows[(NSUInteger)at.section][(NSUInteger)at.row][2])();
}
@end

// ---- To sign in ----
@interface ApxGKSignIn : UIViewController <UITextFieldDelegate>
@end
static __weak ApxGKSignIn *gSignIn;
@implementation ApxGKSignIn {
  UITextField *_name;
  BOOL _over;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak ApxGKSignIn *weak = self;
  UIView *body = [UIView new];
  _name = [UITextField new];
  _name.placeholder = @"Name";
  _name.borderStyle = UITextBorderStyleRoundedRect;
  _name.returnKeyType = UIReturnKeyGo;
  _name.delegate = self;
  UIButton *go = [UIButton buttonWithType:UIButtonTypeSystem];
  [go setTitle:@"Sign In" forState:UIControlStateNormal];
  [go addTarget:self action:@selector(sign) forControlEvents:UIControlEventTouchUpInside];
  UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ _name, go ]];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.spacing = 16;
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  [body addSubview:stack];
  [NSLayoutConstraint activateConstraints:@[
    [stack.leadingAnchor constraintEqualToAnchor:body.leadingAnchor constant:32], [stack.trailingAnchor constraintEqualToAnchor:body.trailingAnchor constant:-32],
    [stack.topAnchor constraintEqualToAnchor:body.topAnchor constant:48], [go.heightAnchor constraintEqualToConstant:44]
  ]];
  ApxPlaceholder(self, @"Game Center", @"Cancel", body, nil, ^{ [weak _apxCancel]; });
}
- (BOOL)textFieldShouldReturn:(UITextField *)f {
  [self sign];
  return NO;
}
- (void)sign {
  NSString *name = [_name.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (name.length) ApxGKSign([name substringToIndex:MIN(name.length, 64)]);
}
- (void)_apxClose {
  _over = YES;
  ApxDismiss(self);
}
- (void)_apxCancel {
  if (_over) return;
  [self _apxClose];
  void (^handler)(UIViewController *, NSError *) = GKLocalPlayer.localPlayer.authenticateHandler;
  if (handler) handler(nil, ApxGKError(GKErrorCancelled));
}
@end
UIViewController *ApxGKSignInScreen(void) {
  ApxGKSignIn *vc = [ApxGKSignIn new];
  gSignIn = vc;
  return vc;
}
void ApxGKSignInOver(void) { [gSignIn _apxClose]; }

// ---- The dashboard ----
@implementation GKGameCenterViewController {
  NSString *_set, *_award;
  GKPlayer *_player;
  GKLeaderboardPlayerScope _scope;
  BOOL _made;
 @public
  void (^_closed)(void);  // of the access point, which has no delegate
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) _leaderboardTimeScope = GKLeaderboardTimeScopeAllTime;
  return self;
}
- (instancetype)init { return [self initWithNibName:nil bundle:nil]; }
- (instancetype)initWithState:(GKGameCenterViewControllerState)state {
  if ((self = [self init])) _viewState = state;
  return self;
}
- (instancetype)initWithLeaderboardID:(NSString *)board playerScope:(GKLeaderboardPlayerScope)scope timeScope:(GKLeaderboardTimeScope)time {
  if ((self = [self initWithState:GKGameCenterViewControllerStateLeaderboards])) _leaderboardIdentifier = board, _scope = scope, _leaderboardTimeScope = time;
  return self;
}
- (instancetype)initWithLeaderboard:(GKLeaderboard *)board playerScope:(GKLeaderboardPlayerScope)scope {
  return [self initWithLeaderboardID:board.baseLeaderboardID playerScope:scope timeScope:GKLeaderboardTimeScopeAllTime];
}
- (instancetype)initWithLeaderboardSetID:(NSString *)set {
  if ((self = [self initWithState:GKGameCenterViewControllerStateLeaderboards])) _set = [set copy];
  return self;
}
- (instancetype)initWithAchievementID:(NSString *)award {
  if ((self = [self initWithState:GKGameCenterViewControllerStateAchievements])) _award = [award copy];
  return self;
}
- (instancetype)initWithPlayer:(GKPlayer *)player {
  if ((self = [self initWithState:GKGameCenterViewControllerStateLocalPlayerProfile])) _player = player;
  return self;
}
- (ApxGKList *)_apxPage:(NSString *)title {
  ApxGKList *page = [[ApxGKList alloc] initWithStyle:UITableViewStyleInsetGrouped];
  page.title = title;
  page.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_apxDone)];
  return page;
}
- (void)_apxDone {
  if (_closed) {
    ApxDismiss(self);
    _closed();
  } else if (_gameCenterDelegate) {
    [_gameCenterDelegate gameCenterViewControllerDidFinish:self];  // which dismisses it
  } else {
    ApxDismiss(self);
  }
}
- (void)viewWillAppear:(BOOL)animated {
  if (!_made) {
    _made = YES;
    [self setViewControllers:@[ [self _apxFirst] ] animated:NO];
  }
  [super viewWillAppear:animated];
}
- (UIViewController *)_apxFirst {
  if (!GKLocalPlayer.localPlayer.authenticated) {
    ApxGKList *page = [self _apxPage:@"Game Center"];
    [page apxRow:@"Nobody is signed in" value:nil tap:nil];
    return page;
  }
  switch (_viewState) {
    case GKGameCenterViewControllerStateLeaderboards: return _leaderboardIdentifier ? [self _apxBoard:_leaderboardIdentifier] : [self _apxBoards:_set];
    case GKGameCenterViewControllerStateAchievements: return [self _apxAwards];
    case GKGameCenterViewControllerStateLocalPlayerFriendsList: return [self _apxFriends];
    case GKGameCenterViewControllerStateLocalPlayerProfile: return [self _apxProfile:_player ?: GKLocalPlayer.localPlayer];
    case GKGameCenterViewControllerStateChallenges: return [self _apxChallenges];
    default: break;
  }
  ApxGKList *page = [self _apxPage:@"Game Center"];
  __weak GKGameCenterViewController *weak = self;
  [page apxSection:GKLocalPlayer.localPlayer.displayName];
  [page apxRow:@"Leaderboards" value:nil tap:^{ [weak pushViewController:[weak _apxBoards:nil] animated:YES]; }];
  [page apxRow:@"Achievements" value:nil tap:^{ [weak pushViewController:[weak _apxAwards] animated:YES]; }];
  [page apxRow:@"Challenges" value:nil tap:^{ [weak pushViewController:[weak _apxChallenges] animated:YES]; }];
  [page apxRow:@"Friends" value:nil tap:^{ [weak pushViewController:[weak _apxFriends] animated:YES]; }];
  return page;
}
- (ApxGKList *)_apxBoards:(NSString *)set {
  ApxGKList *page = [self _apxPage:@"Leaderboards"];
  __weak GKGameCenterViewController *weak = self;
  __weak ApxGKList *list = page;
  void (^fill)(NSArray<GKLeaderboard *> *, NSError *) = ^(NSArray<GKLeaderboard *> *boards, NSError *e) {
    for (GKLeaderboard *b in boards) if (!b.isHidden) [list apxRow:b.title value:nil tap:^{ [weak pushViewController:[weak _apxBoard:b.baseLeaderboardID] animated:YES]; }];
    if (!boards.count) [list apxRow:@"No leaderboards" value:nil tap:nil];
  };
  [GKLeaderboardSet loadLeaderboardSetsWithCompletionHandler:^(NSArray<GKLeaderboardSet *> *sets, NSError *e) {
    for (GKLeaderboardSet *s in sets) if ([s.identifier isEqual:set]) return [s loadLeaderboardsWithHandler:fill];
    if (set || !sets.count) return [GKLeaderboard loadLeaderboardsWithIDs:nil completionHandler:fill];
    for (GKLeaderboardSet *s in sets) [list apxRow:s.title value:nil tap:^{ [weak pushViewController:[weak _apxBoards:s.identifier] animated:YES]; }];
  }];
  return page;
}
- (ApxGKList *)_apxBoard:(NSString *)identifier {
  GKLeaderboard *board = [GKLeaderboard _apxOf:identifier];
  ApxGKList *page = [self _apxPage:board.title];
  NSArray<GKLeaderboardEntry *> *all = [board _apxEntries:_leaderboardTimeScope friends:_scope == GKLeaderboardPlayerScopeFriendsOnly];
  [all enumerateObjectsUsingBlock:^(GKLeaderboardEntry *e, NSUInteger i, BOOL *stop) {
    [page apxRow:[NSString stringWithFormat:@"%ld. %@", (long)e.rank, e.player.displayName] value:e.formattedScore tap:nil];
    *stop = i >= 99;
  }];
  if (!all.count) [page apxRow:@"No scores" value:nil tap:nil];
  return page;
}
- (ApxGKList *)_apxAwards {
  ApxGKList *page = [self _apxPage:@"Achievements"];
  NSMutableDictionary<NSString *, GKAchievement *> *got = [NSMutableDictionary dictionary];
  for (GKAchievement *a in [GKAchievement _apxAll]) got[a.identifier] = a;
  NSUInteger rows = 0;
  for (GKAchievementDescription *d in [GKAchievementDescription _apxAll]) {
    GKAchievement *a = got[d.identifier];
    if ((d.hidden && !a) || (_award && ![d.identifier isEqual:_award])) continue;
    [page apxRow:d.title value:a.completed ? @"Completed" : [NSString stringWithFormat:@"%.0f %%", a.percentComplete] tap:nil];
    rows++;
  }
  if (!rows) [page apxRow:@"No achievements" value:nil tap:nil];
  return page;
}
- (ApxGKList *)_apxChallenges {
  ApxGKList *page = [self _apxPage:@"Challenges"];
  __weak ApxGKList *list = page;
  [GKChallenge loadReceivedChallengesWithCompletionHandler:^(NSArray<GKChallenge *> *all, NSError *e) {
    for (GKChallenge *c in all) [list apxRow:c.issuingPlayer.alias value:c.message tap:^{
      ApxGKTell(@selector(player:wantsToPlayChallenge:), ^(id l) { [l player:GKLocalPlayer.localPlayer wantsToPlayChallenge:c]; });
    }];
    if (!all.count) [list apxRow:@"No challenges" value:nil tap:nil];
  }];
  return page;
}
- (ApxGKList *)_apxFriends {
  ApxGKList *page = [self _apxPage:@"Friends"];
  __weak GKGameCenterViewController *weak = self;
  NSArray *friends = ApxGKFriends();
  for (GKPlayer *p in friends) [page apxRow:p.displayName value:nil tap:^{ [weak pushViewController:[weak _apxProfile:p] animated:YES]; }];
  if (!friends.count) [page apxRow:@"No friends" value:nil tap:nil];
  return page;
}
- (ApxGKList *)_apxProfile:(GKPlayer *)p {
  ApxGKList *page = [self _apxPage:p.displayName];
  BOOL own = p == GKLocalPlayer.localPlayer;
  [page apxRow:own ? @"You" : p.isFriend ? @"Friend" : @"Player" value:nil tap:nil];
  if (!own) return page;
  NSUInteger completed = 0;
  for (GKAchievement *a in [GKAchievement _apxAll]) completed += a.completed;
  [page apxRow:@"Achievements" value:@(completed).stringValue tap:nil];
  [page apxRow:@"Friends" value:@(ApxGKFriends().count).stringValue tap:nil];
  return page;
}
@end

// ---- The access point ----
@implementation GKAccessPoint {
  UIButton *_button;
  __weak GKGameCenterViewController *_dashboard;
}
@synthesize parentWindow = _parentWindow;
- (UIWindow *)parentWindow { return _parentWindow; }
+ (GKAccessPoint *)shared {
  static GKAccessPoint *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    one = [self new];
    one->_showHighlights = YES;  // UNDOCUMENTED; they are not shown
    BOOL right = [UIView userInterfaceLayoutDirectionForSemanticContentAttribute:UISemanticContentAttributeUnspecified] == UIUserInterfaceLayoutDirectionRightToLeft;
    one->_location = right ? GKAccessPointLocationTopTrailing : GKAccessPointLocationTopLeading;
    for (NSString *name in @[ UIDeviceOrientationDidChangeNotification, UIWindowDidBecomeKeyNotification ])
      [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) { ApxGKPointUpdate(); }];
  });
  return one;
}
- (void)setActive:(BOOL)active {
  _active = active;
  ApxGKPointUpdate();
}
- (void)setLocation:(GKAccessPointLocation)location {
  _location = location;
  ApxGKPointUpdate();
}
- (void)setParentWindow:(UIWindow *)window {
  _parentWindow = window;
  ApxGKPointUpdate();
}
- (BOOL)isVisible { return _button.window != nil; }
- (BOOL)isPresentingGameCenter { return _dashboard.presentingViewController != nil; }
- (CGRect)frameInScreenCoordinates { return _button.window ? [_button.window convertRect:_button.frame toWindow:nil] : CGRectZero; }
- (void)_apxUpdate {
  GKGameCenterViewController *open = _dashboard;
  if (open && !GKLocalPlayer.localPlayer.authenticated) [open _apxDone];  // it shows somebody who is no longer signed in
  UIWindow *w = _parentWindow ?: UIApplication.sharedApplication.keyWindow;
  BOOL shows = _active && w && GKLocalPlayer.localPlayer.authenticated && !self.isPresentingGameCenter;
  if (shows == self.isVisible && (!shows || _button.window == w)) {
    if (shows) [self _apxPlace:w];
    return;
  }
  [self willChangeValueForKey:@"visible"];
  [self willChangeValueForKey:@"frameInScreenCoordinates"];
  [_button removeFromSuperview];
  if (shows) {
    if (!_button) {
      _button = [UIButton buttonWithType:UIButtonTypeCustom];
      _button.accessibilityLabel = @"Game Center";
      [_button addTarget:self action:@selector(_apxPressed) forControlEvents:UIControlEventTouchUpInside];
    }
    [_button setImage:ApxGKPicture(GKLocalPlayer.localPlayer.alias, 44) forState:UIControlStateNormal];
    [w addSubview:_button];
    [self _apxPlace:w];
  }
  [self didChangeValueForKey:@"frameInScreenCoordinates"];
  [self didChangeValueForKey:@"visible"];
}
- (void)_apxPlace:(UIWindow *)w {
  UIEdgeInsets in = w.safeAreaInsets;
  BOOL rightToLeft = w.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
  BOOL trailing = _location == GKAccessPointLocationTopTrailing || _location == GKAccessPointLocationBottomTrailing;
  BOOL bottom = _location == GKAccessPointLocationBottomLeading || _location == GKAccessPointLocationBottomTrailing, right = trailing != rightToLeft;
  CGSize s = w.bounds.size;
  _button.frame = CGRectMake(right ? s.width - in.right - 16 - 44 : in.left + 16, bottom ? s.height - in.bottom - 8 - 44 : in.top + 8, 44, 44);
  _button.autoresizingMask = (right ? UIViewAutoresizingFlexibleLeftMargin : UIViewAutoresizingFlexibleRightMargin) | (bottom ? UIViewAutoresizingFlexibleTopMargin : UIViewAutoresizingFlexibleBottomMargin);
}
- (void)_apxPressed { [self _apxShow:[[GKGameCenterViewController alloc] initWithState:GKGameCenterViewControllerStateDashboard] handler:nil]; }
- (void)_apxShow:(GKGameCenterViewController *)vc handler:(void (^)(void))handler {
  ApxOnMain(^{
    UIViewController *from = ApxGKPresenter();
    if (!from || self.isPresentingGameCenter || !GKLocalPlayer.localPlayer.authenticated) {
      if (handler) handler();
      return;
    }
    [self willChangeValueForKey:@"isPresentingGameCenter"];
    self->_dashboard = vc;
    vc->_closed = ^{
      [GKAccessPoint.shared willChangeValueForKey:@"isPresentingGameCenter"];
      GKAccessPoint.shared->_dashboard = nil;
      [GKAccessPoint.shared didChangeValueForKey:@"isPresentingGameCenter"];
      ApxGKPointUpdate();
    };
    vc.modalPresentationStyle = UIModalPresentationFullScreen;  // so that no swipe takes it away
    [from presentViewController:vc animated:YES completion:handler];
    [self didChangeValueForKey:@"isPresentingGameCenter"];
    ApxGKPointUpdate();
  });
}
#define SHOW(...) [self _apxShow:[[GKGameCenterViewController alloc] __VA_ARGS__] handler:handler]
- (void)triggerAccessPointWithHandler:(void (^)(void))handler { SHOW(initWithState:GKGameCenterViewControllerStateDashboard); }
- (void)triggerAccessPointWithState:(GKGameCenterViewControllerState)state handler:(void (^)(void))handler { SHOW(initWithState:state); }
- (void)triggerAccessPointWithAchievementID:(NSString *)award handler:(void (^)(void))handler { SHOW(initWithAchievementID:award); }
- (void)triggerAccessPointWithLeaderboardSetID:(NSString *)set handler:(void (^)(void))handler { SHOW(initWithLeaderboardSetID:set); }
- (void)triggerAccessPointWithLeaderboardID:(NSString *)board playerScope:(GKLeaderboardPlayerScope)scope timeScope:(GKLeaderboardTimeScope)time handler:(void (^)(void))handler { SHOW(initWithLeaderboardID:board playerScope:scope timeScope:time); }
- (void)triggerAccessPointWithPlayer:(GKPlayer *)player handler:(void (^)(void))handler { SHOW(initWithPlayer:player); }
- (void)triggerAccessPointWithChallengeDefinitionID:(NSString *)challenge handler:(void (^)(void))handler { SHOW(initWithState:GKGameCenterViewControllerStateChallenges); }
- (void)triggerAccessPointWithGameActivityDefinitionID:(NSString *)activity handler:(void (^)(void))handler { SHOW(initWithState:GKGameCenterViewControllerStateDashboard); }
- (void)triggerAccessPointWithGameActivity:(GKGameActivity *)activity handler:(void (^)(void))handler { SHOW(initWithState:GKGameCenterViewControllerStateDashboard); }
- (void)triggerAccessPointForPlayTogetherWithHandler:(void (^)(void))handler { SHOW(initWithState:GKGameCenterViewControllerStateLocalPlayerFriendsList); }
- (void)triggerAccessPointForChallengesWithHandler:(void (^)(void))handler { SHOW(initWithState:GKGameCenterViewControllerStateChallenges); }
- (void)triggerAccessPointForFriendingWithHandler:(void (^)(void))handler { SHOW(initWithState:GKGameCenterViewControllerStateLocalPlayerFriendsList); }
@end
void ApxGKPointUpdate(void) {
  if (NSThread.isMainThread) [GKAccessPoint.shared _apxUpdate];
  else ApxOnMain(^{ [GKAccessPoint.shared _apxUpdate]; });
}

// ---- To find players ----
@implementation GKMatchmakerViewController {
  GKInvite *_invite;
  GKMatch *_match;
  NSMutableSet<GKPlayer *> *_chosen;
  NSMutableSet<GKPlayer *> *_connected;
  BOOL _made, _over;
}
- (id)initWithMatchRequest:(GKMatchRequest *)request {
  if (ApxGKRequestError(request)) return nil;
  if ((self = [super initWithNibName:nil bundle:nil])) {
    self.modalInPresentation = YES;  // the delegate waits for one of three calls: a swipe would be none of them
    _matchRequest = request;
    _chosen = [NSMutableSet setWithArray:request.recipients ?: @[]];
    _connected = [NSMutableSet set];
  }
  return self;
}
- (id)initWithInvite:(GKInvite *)invite {
  if (!invite) return nil;
  if ((self = [super initWithNibName:nil bundle:nil])) _invite = invite, _hosted = invite.hosted, self.modalInPresentation = YES;
  return self;
}
- (void)addPlayersToMatch:(GKMatch *)match { _match = match; }
- (void)setHostedPlayer:(GKPlayer *)player didConnect:(BOOL)connected {
  if (connected && player) [_connected addObject:player];
  else if (player) [_connected removeObject:player];
}
- (void)viewWillAppear:(BOOL)animated {
  if (!_made) {
    _made = YES;
    [self setViewControllers:@[ [[ApxGKList alloc] initWithStyle:UITableViewStyleInsetGrouped] ] animated:NO];
    UIViewController *page = self.viewControllers[0];
    page.title = @"Game Center";
    page.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(_apxCancel)];
    if (_invite) [self _apxPlay];
    else [self _apxFill];
  }
  [super viewWillAppear:animated];
}
- (void)_apxFill {
  ApxGKList *page = (ApxGKList *)self.viewControllers[0];
  __weak GKMatchmakerViewController *weak = self;
  [page apxClear];
  if (_matchmakingMode != GKMatchmakingModeAutomatchOnly && !_matchRequest.restrictToAutomatch) {
    [page apxSection:@"Invite Friends"];
    for (GKPlayer *p in ApxGKFriends()) [page apxRow:p.displayName value:[_chosen containsObject:p] ? @"Invited" : @"" tap:^{ [weak _apxChoose:p]; }];
  }
  [page apxSection:@""];
  [page apxRow:@"Play Now" value:nil tap:^{ [weak _apxPlay]; }];
}
- (void)_apxChoose:(GKPlayer *)p {
  if ([_chosen containsObject:p]) [_chosen removeObject:p];
  else if (_chosen.count + 1 < _matchRequest.maxPlayers) [_chosen addObject:p];
  [self _apxFill];
}
- (void)_apxEnd:(NSError *)error match:(GKMatch *)match players:(NSArray *)players {
  if (_over) return;
  _over = YES;
  id<GKMatchmakerViewControllerDelegate> d = _matchmakerDelegate;
  if (error) [d matchmakerViewController:self didFailWithError:error];
  else if (match && [d respondsToSelector:@selector(matchmakerViewController:didFindMatch:)]) [d matchmakerViewController:self didFindMatch:match];
  else if (players && [d respondsToSelector:@selector(matchmakerViewController:didFindHostedPlayers:)]) [d matchmakerViewController:self didFindHostedPlayers:players];
}
- (void)_apxPlay {
  ApxGKList *page = (ApxGKList *)self.viewControllers[0];
  [page apxClear];
  [page apxRow:_invite ? @"Joining…" : @"Looking for players…" value:nil tap:nil];
  __weak GKMatchmakerViewController *weak = self;
  GKMatchmaker *maker = GKMatchmaker.sharedMatchmaker;
  if (_invite) return [maker matchForInvite:_invite completionHandler:^(GKMatch *m, NSError *e) { [weak _apxEnd:e match:m players:nil]; }];
  if (_chosen.count) _matchRequest.recipients = _chosen.allObjects;
  if (_match) {
    GKMatch *match = _match;
    return [maker addPlayersToMatch:match matchRequest:_matchRequest completionHandler:^(NSError *e) { [weak _apxEnd:e match:match players:nil]; }];
  }
  if (_hosted) return [maker findPlayersForHostedRequest:_matchRequest withCompletionHandler:^(NSArray *p, NSError *e) { [weak _apxEnd:e match:nil players:p]; }];
  [maker findMatchForRequest:_matchRequest withCompletionHandler:^(GKMatch *m, NSError *e) { [weak _apxEnd:e match:m players:nil]; }];
}
- (void)_apxCancel {
  if (_over) return;
  _over = YES;
  [GKMatchmaker.sharedMatchmaker cancel];
  [_matchmakerDelegate matchmakerViewControllerWasCancelled:self];
}
@end

@implementation GKTurnBasedMatchmakerViewController {
  GKMatchRequest *_request;
  BOOL _busy, _over;
}
- (id)initWithMatchRequest:(GKMatchRequest *)request {
  if ((self = [super initWithNibName:nil bundle:nil])) _request = request, _showExistingMatches = YES, self.modalInPresentation = YES;
  return self;
}
- (void)viewWillAppear:(BOOL)animated {
  if (!self.viewControllers.count) {
    ApxGKList *page = [[ApxGKList alloc] initWithStyle:UITableViewStyleInsetGrouped];
    page.title = @"Matches";
    page.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(_apxCancel)];
    __weak GKTurnBasedMatchmakerViewController *weak = self;
    [page apxSection:@"New Match"];
    [page apxRow:@"Start New Match" value:nil tap:^{ [weak _apxNew]; }];
    NSArray<GKTurnBasedMatch *> *all = _showExistingMatches && GKLocalPlayer.localPlayer.authenticated ? ApxGKTurnMatches() : @[];
    if (all.count) [page apxSection:@"Matches"];
    for (GKTurnBasedMatch *m in all) {
      NSMutableArray *names = [NSMutableArray array];
      for (GKTurnBasedParticipant *p in m.participants) if (p.player != GKLocalPlayer.localPlayer) [names addObject:p.player.displayName ?: @"Automatch"];
      BOOL own = m.currentParticipant.player == GKLocalPlayer.localPlayer;
      [page apxRow:[names componentsJoinedByString:@", "] value:m.status == GKTurnBasedMatchStatusEnded ? @"Ended" : own ? @"Your Turn" : @"Their Turn" tap:^{ [weak _apxFound:m]; }];
    }
    [self setViewControllers:@[ page ] animated:NO];
  }
  [super viewWillAppear:animated];
}
- (void)_apxFound:(GKTurnBasedMatch *)match {
  if (_over) return;
  _over = YES;
  id<GKTurnBasedMatchmakerViewControllerDelegate> d = _turnBasedMatchmakerDelegate;
  if ([d respondsToSelector:@selector(turnBasedMatchmakerViewController:didFindMatch:)]) [d turnBasedMatchmakerViewController:self didFindMatch:match];
  ApxGKTell(@selector(player:receivedTurnEventForMatch:didBecomeActive:), ^(id l) { [l player:GKLocalPlayer.localPlayer receivedTurnEventForMatch:match didBecomeActive:YES]; });  // "opens an existing match"
}
- (void)_apxNew {
  if (_busy || _over) return;
  _busy = YES;  // one match, however often the row is tapped
  [GKTurnBasedMatch findMatchForRequest:_request withCompletionHandler:^(GKTurnBasedMatch *match, NSError *error) {
    self->_busy = NO;
    if (match) [self _apxFound:match];
    else if (!self->_over) [self->_turnBasedMatchmakerDelegate turnBasedMatchmakerViewController:self didFailWithError:error];
  }];
}
- (void)_apxCancel {
  if (_over) return;
  _over = YES;
  [_turnBasedMatchmakerDelegate turnBasedMatchmakerViewControllerWasCancelled:self];
}
@end
