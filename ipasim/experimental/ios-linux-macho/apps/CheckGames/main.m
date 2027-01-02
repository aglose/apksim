// Game Center: the player, scores, achievements, saves, challenges, turn-based and real-time matches, and the screens. check.py plays the other people.
#import <GameKit/GameKit.h>
#import "Check.h"

static int passed, failed;
static void result(void) { NSLog(@"CheckGames: %d passed, %d failed", passed, failed); }
void check(BOOL ok, const char *file, int line, NSString *what) {
  if (ok) passed++;
  else failed++, NSLog(@"FAIL %s:%d: %@", file, line, what);
}
BOOL waits(BOOL (^until)(void)) {
  static BOOL vain;
  double slow = atof(getenv("APKSIM_TEST_SLOW") ?: "1") ?: 1;  // as tests/apptest.py has it: emulation, or a busy machine
  for (NSDate *end = [NSDate dateWithTimeIntervalSinceNow:(vain ? .5 : 15) * slow]; !until() && end.timeIntervalSinceNow > 0;)
    [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
  BOOL done = until();
  if (!done) vain = YES;
  return done;
}
#define TEXT(s) [(s) dataUsingEncoding:NSUTF8StringEncoding]
#define STRING(d) [[NSString alloc] initWithData:(d) ?: NSData.data encoding:NSUTF8StringEncoding]
#define LATER(...) ({ __block BOOL came = NO; __block NSError *bad; __VA_ARGS__; CHECK(waits(^{ return came; })); bad; })  // the handler sets both

@interface AppDelegate : UIResponder <UIApplicationDelegate, GKLocalPlayerListener, GKMatchDelegate, GKGameCenterControllerDelegate, GKMatchmakerViewControllerDelegate, GKTurnBasedMatchmakerViewControllerDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate {
  UIViewController *_root, *_offered;
  int _asked, _finished, _cancelled;
  NSError *_refused, *_failed;
  NSMutableArray<NSString *> *_events;
  GKTurnBasedMatch *_turn, *_picked;
  GKTurnBasedExchange *_exchange;
  NSArray<GKTurnBasedExchangeReply *> *_replies;
  NSArray<GKSavedGame *> *_conflict;
  GKChallenge *_challenge;
  GKInvite *_invite;
  GKMatch *_match, *_made;
  NSString *_heard;
}
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  _events = [NSMutableArray array];
  _root = [UIViewController new];
  self.window = [UIWindow new];
  self.window.rootViewController = _root;
  [self.window makeKeyAndVisible];
  if (getenv("CHECK_ECHO")) {
    [self echo];
    return YES;
  }
  [NSTimer scheduledTimerWithTimeInterval:.1 repeats:NO block:^(NSTimer *t) {  // no block of the main queue: checks run the loop
    [self signIn];
    if (GKLocalPlayer.localPlayer.authenticated) {
      [self scores];
      [self awards];
      [self saves];
      [self challenges];
      [self activities];
      [self turns];
      [self exchanges];
      [self matches];
      [self runners];
      [self screens];
      [self signOut];
    }
    result();
  }];
  return YES;
}
// The other runner: it looks for a match and says back what it hears.
- (void)echo {
  GKLocalPlayer.localPlayer.authenticateHandler = ^(UIViewController *vc, NSError *e) {
    if (GKLocalPlayer.localPlayer.authenticated) [self search];
  };
}
- (void)search {
  [GKMatchmaker.sharedMatchmaker findMatchForRequest:[GKMatchRequest new] withCompletionHandler:^(GKMatch *m, NSError *error) {
    NSLog(@"echo: %@", error ?: @"match");
    self->_made = m;
    m.delegate = self;
  }];
  NSLog(@"echo: searching");
}

// ---- What listeners and delegates hear ----
- (BOOL)heard:(NSString *)event {
  BOOL has = waits(^{ return [self->_events containsObject:event]; });
  [_events removeObject:event];
  return has;
}
- (void)player:(GKPlayer *)p receivedTurnEventForMatch:(GKTurnBasedMatch *)m didBecomeActive:(BOOL)active { _turn = m, [_events addObject:active ? @"open" : @"turn"]; }
- (void)player:(GKPlayer *)p matchEnded:(GKTurnBasedMatch *)m { _turn = m, [_events addObject:@"ended"]; }
- (void)player:(GKPlayer *)p receivedExchangeRequest:(GKTurnBasedExchange *)x forMatch:(GKTurnBasedMatch *)m { _turn = m, _exchange = x, [_events addObject:@"exchange"]; }
- (void)player:(GKPlayer *)p receivedExchangeCancellation:(GKTurnBasedExchange *)x forMatch:(GKTurnBasedMatch *)m { [_events addObject:@"exchange cancelled"]; }
- (void)player:(GKPlayer *)p receivedExchangeReplies:(NSArray<GKTurnBasedExchangeReply *> *)r forCompletedExchange:(GKTurnBasedExchange *)x forMatch:(GKTurnBasedMatch *)m { _turn = m, _exchange = x, _replies = r, [_events addObject:@"replies"]; }
- (void)player:(GKPlayer *)p wantsToQuitMatch:(GKTurnBasedMatch *)m { [_events addObject:@"quit"]; }
- (void)player:(GKPlayer *)p didModifySavedGame:(GKSavedGame *)s { [_events addObject:[@"saved " stringByAppendingString:s.name]]; }
- (void)player:(GKPlayer *)p hasConflictingSavedGames:(NSArray<GKSavedGame *> *)all { _conflict = all, [_events addObject:@"conflict"]; }
- (void)player:(GKPlayer *)p didReceiveChallenge:(GKChallenge *)c { _challenge = c, [_events addObject:@"challenge"]; }
- (void)player:(GKPlayer *)p didCompleteChallenge:(GKChallenge *)c issuedByFriend:(GKPlayer *)f { [_events addObject:[@"beat " stringByAppendingString:f.alias]]; }
- (void)player:(GKPlayer *)p didAcceptInvite:(GKInvite *)i { _invite = i, [_events addObject:@"invite"]; }
- (void)match:(GKMatch *)m didReceiveData:(NSData *)d fromRemotePlayer:(GKPlayer *)p {
  _heard = [NSString stringWithFormat:@"%@: %@", p.alias, STRING(d)];
  if (m != _made) return;  // the other runner
  NSLog(@"echo: %@", _heard);
  [m sendDataToAllPlayers:TEXT([@"echo " stringByAppendingString:STRING(d)]) withDataMode:GKMatchSendDataReliable error:NULL];
}
- (void)match:(GKMatch *)m player:(GKPlayer *)p didChangeConnectionState:(GKPlayerConnectionState)s {
  [_events addObject:[(s == GKPlayerStateConnected ? @"here " : @"gone ") stringByAppendingString:p.alias]];
  if (m != _made) return;
  NSLog(@"echo: %@", _events.lastObject);
  if (s == GKPlayerStateDisconnected) [m disconnect], [self search];  // and once more
}
- (void)match:(GKMatch *)m didFailWithError:(NSError *)e { [_events addObject:@"failed"]; }
- (void)gameCenterViewControllerDidFinish:(GKGameCenterViewController *)vc {
  _finished++;
  [vc dismissViewControllerAnimated:NO completion:nil];
}
- (void)matchmakerViewControllerWasCancelled:(GKMatchmakerViewController *)vc { _cancelled++; }
- (void)matchmakerViewController:(GKMatchmakerViewController *)vc didFailWithError:(NSError *)e { _failed = e; }
- (void)matchmakerViewController:(GKMatchmakerViewController *)vc didFindMatch:(GKMatch *)m { _match = m; }
- (void)turnBasedMatchmakerViewControllerWasCancelled:(GKTurnBasedMatchmakerViewController *)vc { _cancelled++; }
- (void)turnBasedMatchmakerViewController:(GKTurnBasedMatchmakerViewController *)vc didFailWithError:(NSError *)e { _failed = e; }
- (void)turnBasedMatchmakerViewController:(GKTurnBasedMatchmakerViewController *)vc didFindMatch:(GKTurnBasedMatch *)m { _picked = m; }

// ---- The checks ----
- (void)signIn {
  GKLocalPlayer *me = GKLocalPlayer.localPlayer;
  CHECK(me == GKLocalPlayer.localPlayer && !me.authenticated);
  NSError *e = LATER([GKLeaderboard loadLeaderboardsWithIDs:nil completionHandler:^(NSArray *b, NSError *x) { came = YES, bad = x; }]);
  CHECK([e.domain isEqual:GKErrorDomain] && e.code == GKErrorNotAuthenticated);
  __weak AppDelegate *weak = self;
  me.authenticateHandler = ^(UIViewController *vc, NSError *error) {
    AppDelegate *d = weak;
    d->_asked++;
    d->_offered = vc;
    d->_refused = error;
  };
  CHECK(waits(^{ return (BOOL)(self->_offered != nil); }));
  CHECK(!_refused && !me.authenticated);
  UIViewController *screen = _offered;
  if (!screen) return;
  [_root presentViewController:screen animated:NO completion:nil];
  PLEASE(@"tap-text Cancel");
  CHECK(waits(^{ return (BOOL)(self->_refused.code == GKErrorCancelled); }));
  CHECK(waits(^{ return (BOOL)!self->_root.presentedViewController; }));
  __block int changed = 0;
  id seen = [NSNotificationCenter.defaultCenter addObserverForName:GKPlayerAuthenticationDidChangeNotificationName object:nil queue:nil usingBlock:^(NSNotification *n) { changed++; }];
  PLEASE(@"gamecenter signin Ada");
  NEED(waits(^{ return me.authenticated; }));
  CHECK(waits(^{ return (BOOL)(changed == 1 && !self->_offered && !self->_refused); }));
  [NSNotificationCenter.defaultCenter removeObserver:seen];
  SAME(me.alias, @"Ada");
  CHECK(me.gamePlayerID.length && me.teamPlayerID.length && ![me.gamePlayerID isEqual:me.teamPlayerID]);
  CHECK(!me.underage && !me.multiplayerGamingRestricted);
  __block UIImage *photo;
  LATER([me loadPhotoForSize:GKPhotoSizeSmall withCompletionHandler:^(UIImage *i, NSError *x) { photo = i, came = YES; }]);
  CHECK(photo.size.width > 0);
  [me registerListener:self];

  PLEASE(@"gamecenter friend add Bo");
  PLEASE(@"tap-text Allow");
  __block NSArray<GKPlayer *> *friends;
  SAME(LATER([me loadFriends:^(NSArray *f, NSError *x) { friends = f, bad = x, came = YES; }]), nil);
  CHECK(friends.count == 1 && [friends[0].alias isEqual:@"Bo"] && friends[0].isFriend);
  __block GKFriendsAuthorizationStatus status = GKFriendsAuthorizationStatusNotDetermined;
  LATER([me loadFriendsAuthorizationStatus:^(GKFriendsAuthorizationStatus s, NSError *x) { status = s, came = YES; }]);
  CHECK(status == GKFriendsAuthorizationStatusAuthorized);
}
- (void)scores {
  PLEASE(@"gamecenter define {\"leaderboards\": {\"high\": {\"title\": \"High Scores\", \"suffix\": \" pts\"}, \"laps\": {\"title\": \"Laps\", \"best\": \"low\", \"decimals\": 2}, "
         @"\"daily\": {\"every\": 86400, \"from\": 0}}, \"sets\": {\"all\": {\"title\": \"All\", \"boards\": [\"high\", 7, \"laps\"]}}, "
         @"\"achievements\": {\"first\": {\"title\": \"First Step\", \"points\": 10}, \"ten\": {\"title\": \"Ten\"}, \"secret\": {\"hidden\": true}}, "
         @"\"activities\": {\"duel\": {\"title\": \"Duel\", \"partyCode\": true, \"min\": 2, \"max\": 2, \"properties\": {\"map\": \"sea\"}}}}");
  __block NSArray<GKLeaderboard *> *boards;
  CHECK(waits(^{
    [GKLeaderboard loadLeaderboardsWithIDs:@[ @"laps", @"high" ] completionHandler:^(NSArray *b, NSError *e) { boards = b; }];
    return (BOOL)(boards.count == 2 && [boards[0].title isEqual:@"Laps"]);
  }));
  NEED(boards.count == 2);
  GKLeaderboard *laps = boards[0], *high = boards[1];
  CHECK(high.type == GKLeaderboardTypeClassic && [high.baseLeaderboardID isEqual:@"high"]);
  PLEASE(@"gamecenter score high Bo 300");
  PLEASE(@"gamecenter score high Cleo 200 7");
  PLEASE(@"gamecenter score laps Bo 6150");
  GKLocalPlayer *me = GKLocalPlayer.localPlayer;
  for (NSNumber *n in @[ @250, @100 ]) SAME(LATER([GKLeaderboard submitScore:n.integerValue context:4 player:me leaderboardIDs:@[ @"high" ] completionHandler:^(NSError *x) { bad = x, came = YES; }]), nil);
  LATER([laps submitScore:5999 context:0 player:me completionHandler:^(NSError *x) { came = YES; }]);
  LATER([laps submitScore:7000 context:0 player:me completionHandler:^(NSError *x) { came = YES; }]);
  __block GKLeaderboardEntry *own;
  __block NSArray<GKLeaderboardEntry *> *list;
  __block NSInteger total = 0;
  CHECK(waits(^{
    [high loadEntriesForPlayerScope:GKLeaderboardPlayerScopeGlobal timeScope:GKLeaderboardTimeScopeAllTime range:NSMakeRange(1, 2) completionHandler:^(GKLeaderboardEntry *o, NSArray *l, NSInteger t, NSError *e) { own = o, list = l, total = t; }];
    return (BOOL)(total == 3);
  }));
  NEED(list.count == 2 && own);
  CHECK(own.rank == 2 && own.score == 250 && own.context == 4 && own.player == me);
  SAME(own.formattedScore, @"250 pts");
  SAME(list[0].player.alias, @"Bo");
  LATER([high loadEntriesForPlayerScope:GKLeaderboardPlayerScopeFriendsOnly timeScope:GKLeaderboardTimeScopeToday range:NSMakeRange(1, 10) completionHandler:^(GKLeaderboardEntry *o, NSArray *l, NSInteger t, NSError *e) { total = t, came = YES; }]);
  CHECK(total == 2);
  LATER([laps loadEntriesForPlayers:@[ me, list[0].player ] timeScope:GKLeaderboardTimeScopeAllTime completionHandler:^(GKLeaderboardEntry *o, NSArray *l, NSError *e) { own = o, list = l, came = YES; }]);
  CHECK(own.rank == 1 && own.score == 5999 && list.count == 2);
  CHECK([own.formattedScore hasPrefix:@"59"] && own.formattedScore.length == 5);
  LATER([GKLeaderboard loadLeaderboardsWithIDs:@[ @"daily" ] completionHandler:^(NSArray *b, NSError *e) { boards = b, came = YES; }]);
  CHECK(boards.count == 1 && boards[0].type == GKLeaderboardTypeRecurring && boards[0].duration == 86400 && boards[0].nextStartDate.timeIntervalSinceNow > 0 && boards[0].startDate.timeIntervalSinceNow <= 0);
  __block NSArray<GKLeaderboardSet *> *sets;
  LATER([GKLeaderboardSet loadLeaderboardSetsWithCompletionHandler:^(NSArray *s, NSError *e) { sets = s, came = YES; }]);
  CHECK(sets.count == 1 && [sets[0].title isEqual:@"All"]);
  LATER([sets.firstObject loadLeaderboardsWithHandler:^(NSArray *b, NSError *e) { boards = b, came = YES; }]);
  CHECK(boards.count == 2);  // the number among them is none
  GKScore *old = [[GKScore alloc] initWithLeaderboardIdentifier:@"high"];
  old.value = 260;
  LATER([GKScore reportScores:@[ old ] withCompletionHandler:^(NSError *e) { came = YES; }]);
  PLEASE(@"gamecenter scores high");  // check.py looks at the answer
}
- (void)awards {
  __block NSArray<GKAchievementDescription *> *all;
  LATER([GKAchievementDescription loadAchievementDescriptionsWithCompletionHandler:^(NSArray *d, NSError *e) { all = d, came = YES; }]);
  NEED(all.count == 3);
  SAME(all[0].identifier, @"first");
  CHECK(all[0].maximumPoints == 10 && !all[0].hidden && all[1].hidden);  // in the order of the identifiers
  GKAchievement *first = [[GKAchievement alloc] initWithIdentifier:@"first"], *ten = [[GKAchievement alloc] initWithIdentifier:@"ten"];
  first.percentComplete = 100, first.showsCompletionBanner = YES, ten.percentComplete = 40;
  CHECK(first.completed && !ten.completed);
  SAME(LATER([GKAchievement reportAchievements:@[ first, ten ] withCompletionHandler:^(NSError *e) { bad = e, came = YES; }]), nil);
  ten.percentComplete = 10;  // less than before changes nothing
  LATER([GKAchievement reportAchievements:@[ ten ] withCompletionHandler:^(NSError *e) { came = YES; }]);
  __block NSArray<GKAchievement *> *got;
  LATER([GKAchievement loadAchievementsWithCompletionHandler:^(NSArray *a, NSError *e) { got = a, came = YES; }]);
  CHECK(got.count == 2);
  for (GKAchievement *a in got) NEAR(a.percentComplete, [a.identifier isEqual:@"first"] ? 100 : 40, 0);
  GKAchievement *copy = [NSKeyedUnarchiver unarchivedObjectOfClass:GKAchievement.class fromData:[NSKeyedArchiver archivedDataWithRootObject:first requiringSecureCoding:YES error:NULL] ?: NSData.data error:NULL];
  CHECK([copy.identifier isEqual:@"first"] && copy.percentComplete == 100);
  LATER([GKAchievement resetAchievementsWithCompletionHandler:^(NSError *e) { came = YES; }]);
  LATER([GKAchievement loadAchievementsWithCompletionHandler:^(NSArray *a, NSError *e) { got = a, came = YES; }]);
  CHECK(!got.count);
}
- (void)saves {
  GKLocalPlayer *me = GKLocalPlayer.localPlayer;
  __block GKSavedGame *saved;
  SAME(LATER([me saveGameData:TEXT(@"level 1") withName:@"slot" completionHandler:^(GKSavedGame *s, NSError *e) { saved = s, bad = e, came = YES; }]), nil);
  CHECK([saved.name isEqual:@"slot"] && saved.deviceName.length && saved.modificationDate);
  LATER([me saveGameData:TEXT(@"level 2") withName:@"slot" completionHandler:^(GKSavedGame *s, NSError *e) { saved = s, came = YES; }]);
  __block NSArray<GKSavedGame *> *all;
  LATER([me fetchSavedGamesWithCompletionHandler:^(NSArray *s, NSError *e) { all = s, came = YES; }]);
  NEED(all.count == 1);
  __block NSData *data;
  LATER([all[0] loadDataWithCompletionHandler:^(NSData *d, NSError *e) { data = d, came = YES; }]);
  SAME(STRING(data), @"level 2");
  PLEASE(@"gamecenter save slot level 3");
  NEED([self heard:@"conflict"]);
  CHECK(_conflict.count == 2);
  LATER([me resolveConflictingSavedGames:_conflict withData:TEXT(@"level 3") completionHandler:^(NSArray *s, NSError *e) { all = s, came = YES; }]);
  CHECK(all.count == 1);
  LATER([all.firstObject loadDataWithCompletionHandler:^(NSData *d, NSError *e) { data = d, came = YES; }]);
  SAME(STRING(data), @"level 3");
  LATER([me deleteSavedGamesWithName:@"slot" completionHandler:^(NSError *e) { came = YES; }]);
  LATER([me fetchSavedGamesWithCompletionHandler:^(NSArray *s, NSError *e) { all = s, came = YES; }]);
  CHECK(all && !all.count);
}
- (void)challenges {
  PLEASE(@"gamecenter challenge Bo high 900");
  NEED([self heard:@"challenge"]);
  CHECK([_challenge isKindOfClass:GKScoreChallenge.class] && ((GKScoreChallenge *)_challenge).score.value == 900 && _challenge.state == GKChallengeStatePending);
  NSKeyedArchiver *odd = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
  [odd encodeObject:@{@"from" : @7} forKey:@"challenge"];
  NSKeyedUnarchiver *from = [[NSKeyedUnarchiver alloc] initForReadingFromData:odd.encodedData error:NULL];
  CHECK(![[GKChallenge alloc] initWithCoder:from]);  // a player who is a number
  LATER([GKLeaderboard submitScore:900 context:0 player:GKLocalPlayer.localPlayer leaderboardIDs:@[ @"high" ] completionHandler:^(NSError *x) { came = YES; }]);
  CHECK([self heard:@"beat Bo"]);
  PLEASE(@"gamecenter challenge Bo ten");
  NEED([self heard:@"challenge"]);
  CHECK([_challenge isKindOfClass:GKAchievementChallenge.class]);
  [_challenge decline];
  __block NSArray *left;
  LATER([GKChallenge loadReceivedChallengesWithCompletionHandler:^(NSArray *c, NSError *e) { left = c, came = YES; }]);
  CHECK(left && !left.count);
}
- (void)activities {
  __block NSArray<GKGameActivityDefinition *> *all;
  LATER([GKGameActivityDefinition loadGameActivityDefinitionsWithIDs:@[ @"duel" ] completionHandler:^(NSArray *d, NSError *e) { all = d, came = YES; }]);
  NEED(all.count == 1);
  CHECK(all[0].supportsPartyCode && [all[0].defaultProperties[@"map"] isEqual:@"sea"] && all[0].maxPlayers.intValue == 2);
  GKGameActivity *a = [GKGameActivity startWithDefinition:all[0] error:NULL];
  CHECK(a.state == GKGameActivityStateActive && [GKGameActivity isValidPartyCode:a.partyCode]);
  [a pause];
  CHECK(a.state == GKGameActivityStatePaused);
  [a resume];
  __block GKLeaderboard *board;
  LATER([GKLeaderboard loadLeaderboardsWithIDs:@[ @"high" ] completionHandler:^(NSArray *b, NSError *e) { board = b.firstObject, came = YES; }]);
  [a setScoreOnLeaderboard:board toScore:1000];
  CHECK([a getScoreOnLeaderboard:board].value == 1000);
  CHECK([a makeMatchRequest].maxPlayers == 2);
  [a end];
  CHECK(a.state == GKGameActivityStateEnded && a.endDate && ![GKGameActivity isValidPartyCode:@"?"]);
}
- (void)turns {
  GKMatchRequest *r = [GKMatchRequest new];
  r.minPlayers = 2, r.maxPlayers = 2;
  __block GKTurnBasedMatch *m;
  SAME(LATER([GKTurnBasedMatch findMatchForRequest:r withCompletionHandler:^(GKTurnBasedMatch *x, NSError *e) { m = x, bad = e, came = YES; }]), nil);
  NEED(m.participants.count == 2);
  GKLocalPlayer *me = GKLocalPlayer.localPlayer;
  CHECK(m.currentParticipant == m.participants[0] && m.currentParticipant.player == me && !m.matchData.length && m.matchDataMaximumSize >= 65536);
  CHECK(m.participants[1].status == GKTurnBasedParticipantStatusMatching && !m.participants[1].player);
  m.message = @"Your move";
  LATER([m saveCurrentTurnWithMatchData:TEXT(@"e2") completionHandler:^(NSError *e) { came = YES; }]);
  SAME(LATER([m endTurnWithNextParticipants:@[ m.participants[1] ] turnTimeout:GKTurnTimeoutDefault matchData:TEXT(@"e4") completionHandler:^(NSError *e) { bad = e, came = YES; }]), nil);
  NSError *e = LATER([m endMatchInTurnWithMatchData:NSData.data completionHandler:^(NSError *x) { bad = x, came = YES; }]);
  CHECK(e.code == GKErrorTurnBasedInvalidTurn || e.code == GKErrorInvalidParameter);
  PLEASE(@"gamecenter turn join 1 Bo");
  PLEASE(@"gamecenter turn play 1 e5");
  NEED([self heard:@"turn"]);
  CHECK([_turn.matchID isEqual:m.matchID] && _turn.currentParticipant.player == me);
  LATER([_turn loadMatchDataWithCompletionHandler:^(NSData *d, NSError *x) { came = YES; }]);
  SAME(STRING(_turn.matchData), @"e5");
  e = LATER([_turn endMatchInTurnWithMatchData:TEXT(@"mate") completionHandler:^(NSError *x) { bad = x, came = YES; }]);
  CHECK(e != nil);  // nobody has an outcome yet
  _turn.participants[0].matchOutcome = GKTurnBasedMatchOutcomeWon;
  _turn.participants[1].matchOutcome = GKTurnBasedMatchOutcomeLost;
  SAME(LATER([_turn endMatchInTurnWithMatchData:TEXT(@"mate") completionHandler:^(NSError *x) { bad = x, came = YES; }]), nil);
  CHECK(_turn.status == GKTurnBasedMatchStatusEnded);
  __block GKTurnBasedMatch *next;
  LATER([_turn rematchWithCompletionHandler:^(GKTurnBasedMatch *x, NSError *y) { next = x, came = YES; }]);
  CHECK(next.participants.count == 2 && [next.participants[1].player.alias isEqual:@"Bo"] && next.participants[1].status == GKTurnBasedParticipantStatusInvited);
  __block NSArray<GKTurnBasedMatch *> *all;
  LATER([GKTurnBasedMatch loadMatchesWithCompletionHandler:^(NSArray *x, NSError *y) { all = x, came = YES; }]);
  CHECK(all.count == 2);
  for (GKTurnBasedMatch *one in all) {
    if (one.status != GKTurnBasedMatchStatusEnded) SAME(LATER([one participantQuitInTurnWithOutcome:GKTurnBasedMatchOutcomeQuit nextParticipants:@[ one.participants[1] ] turnTimeout:0 matchData:NSData.data completionHandler:^(NSError *x) { bad = x, came = YES; }]), nil);
    SAME(LATER([one removeWithCompletionHandler:^(NSError *x) { bad = x, came = YES; }]), nil);
  }
}
- (void)exchanges {
  PLEASE(@"gamecenter turn invite Bo hello");
  NEED([self heard:@"turn"]);
  __block GKTurnBasedMatch *m;
  LATER([_turn acceptInviteWithCompletionHandler:^(GKTurnBasedMatch *x, NSError *e) { m = x, came = YES; }]);
  NEED(m.participants.count == 2);
  CHECK(m.participants[1].status == GKTurnBasedParticipantStatusActive);
  PLEASE(@"gamecenter turn exchange 1 Bo wood?");
  NEED([self heard:@"exchange"]);
  SAME(STRING(_exchange.data), @"wood?");
  SAME(_exchange.sender.player.alias, @"Bo");
  LATER([_exchange replyWithLocalizableMessageKey:@"yes" arguments:@[] data:TEXT(@"stone") completionHandler:^(NSError *e) { came = YES; }]);
  LATER([GKTurnBasedMatch loadMatchWithID:m.matchID withCompletionHandler:^(GKTurnBasedMatch *x, NSError *e) { m = x, came = YES; }]);
  CHECK(m.completedExchanges.count == 1 && [STRING(m.completedExchanges.firstObject.replies.firstObject.data) isEqual:@"stone"]);
  SAME(LATER([m saveMergedMatchData:TEXT(@"traded") withResolvedExchanges:m.completedExchanges completionHandler:^(NSError *e) { bad = e, came = YES; }]), nil);
  CHECK([self heard:@"replies"]);  // it is their turn, and the exchange is complete
  __block GKTurnBasedExchange *sent;
  LATER([m sendExchangeToParticipants:@[ m.participants[0] ] data:TEXT(@"ore?") localizableMessageKey:@"ore" arguments:@[] timeout:GKExchangeTimeoutDefault completionHandler:^(GKTurnBasedExchange *x, NSError *e) { sent = x, came = YES; }]);
  CHECK(sent.status == GKTurnBasedExchangeStatusActive);
  PLEASE(@"gamecenter turn reply 1 Bo no");
  NEED([self heard:@"replies"]);
  CHECK([STRING(_replies.firstObject.data) isEqual:@"no"] && [_exchange.exchangeID isEqual:sent.exchangeID]);
  PLEASE(@"gamecenter turn quit 1 Bo");
  CHECK([self heard:@"turn"] || [self heard:@"ended"]);

  // Who has left cannot go on.
  GKMatchRequest *r = [GKMatchRequest new];
  r.minPlayers = 2, r.maxPlayers = 2;
  LATER([GKTurnBasedMatch findMatchForRequest:r withCompletionHandler:^(GKTurnBasedMatch *x, NSError *e) { m = x, came = YES; }]);
  NEED(m.participants.count == 2);
  __block NSArray<GKTurnBasedMatch *> *all;
  LATER([GKTurnBasedMatch loadMatchesWithCompletionHandler:^(NSArray *x, NSError *y) { all = x, came = YES; }]);
  CHECK(all.count == 2 && [all[1].matchID isEqual:m.matchID]);
  PLEASE(@"gamecenter turn list");
  PLEASE(@"gamecenter turn join 2 Bo");
  CHECK(waits(^{
    [GKTurnBasedMatch loadMatchWithID:m.matchID withCompletionHandler:^(GKTurnBasedMatch *x, NSError *e) { m = x ?: m; }];
    return (BOOL)(m.participants[1].status == GKTurnBasedParticipantStatusActive);
  }));
  SAME(LATER([m participantQuitInTurnWithOutcome:GKTurnBasedMatchOutcomeQuit nextParticipants:@[ m.participants[1] ] turnTimeout:0 matchData:NSData.data completionHandler:^(NSError *x) { bad = x, came = YES; }]), nil);
  PLEASE(@"gamecenter turn play 2 alone Ada");  // check.py looks at the answer
}
- (void)matches {
  GKMatchRequest *r = [GKMatchRequest new];
  r.minPlayers = 3, r.maxPlayers = 2;
  CHECK(LATER([GKMatchmaker.sharedMatchmaker findMatchForRequest:r withCompletionHandler:^(GKMatch *x, NSError *e) { bad = e, came = YES; }]).code == GKErrorMatchRequestInvalid);
  r.minPlayers = 2, r.maxPlayers = 4;
  __block GKMatch *m;
  __block NSError *error;
  [GKMatchmaker.sharedMatchmaker findMatchForRequest:r withCompletionHandler:^(GKMatch *x, NSError *e) { error = e; }];
  __block BOOL turned = NO;
  dispatch_after(dispatch_time(0, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{ turned = YES; [GKMatchmaker.sharedMatchmaker cancel]; });
  CHECK(waits(^{ return (BOOL)(error.code == GKErrorCancelled); }) && turned);
  __block int answers = 0;
  error = nil;
  [GKMatchmaker.sharedMatchmaker findMatchForRequest:r withCompletionHandler:^(GKMatch *x, NSError *e) { answers++, error = e; }];
  [GKMatchmaker.sharedMatchmaker cancel];  // before the search has begun
  CHECK(waits(^{ return (BOOL)(answers == 1); }) && error.code == GKErrorCancelled);
  r.queueName = [@"" stringByPaddingToLength:400 withString:@"a long queue " startingAtIndex:0];
  [GKMatchmaker.sharedMatchmaker findMatchForRequest:r withCompletionHandler:^(GKMatch *x, NSError *e) {
    m = x;
    m.delegate = self;
  }];
  PLEASE(@"gamecenter match join Bo");
  NEED(waits(^{ return (BOOL)(m != nil); }));
  CHECK(answers == 1);
  CHECK([self heard:@"here Bo"] && m.expectedPlayerCount == 0 && m.players.count == 1);
  CHECK(!GKVoiceChat.isVoIPAllowed && ![m voiceChatWithName:@"all"]);  // what a game has to be ready for
  PLEASE(@"gamecenter match send Bo ready steady");
  CHECK(waits(^{ return [self->_heard isEqual:@"Bo: ready steady"]; }));
  CHECK([m sendDataToAllPlayers:TEXT(@"go") withDataMode:GKMatchSendDataUnreliable error:NULL]);
  PLEASE(@"gamecenter match received");  // check.py looks at the answer
  __block BOOL over = NO;
  GKMatch *open = m;
  [NSThread detachNewThreadWithBlock:^{  // a game may send from any thread, also while somebody leaves
    while (open.players.count) [open sendDataToAllPlayers:TEXT(@"tick") withDataMode:GKMatchSendDataUnreliable error:NULL];
    over = YES;
  }];
  PLEASE(@"gamecenter match leave Bo");
  CHECK([self heard:@"gone Bo"]);
  CHECK(waits(^{ return over; }));
  CHECK(![m sendDataToAllPlayers:TEXT(@"go") withDataMode:GKMatchSendDataReliable error:&error] && error.code == GKErrorMatchNotConnected);
  [m disconnect];
  PLEASE(@"gamecenter invite Bo");
  NEED([self heard:@"invite"]);
  LATER([GKMatchmaker.sharedMatchmaker matchForInvite:_invite completionHandler:^(GKMatch *x, NSError *e) { m = x, came = YES; }]);
  CHECK(waits(^{ return (BOOL)(m.players.count == 1); }));
  [m disconnect];
}
- (void)runners {
  __block GKMatch *m;
  __block NSInteger searching = 0;
  NSLog(@"SECOND");  // check.py starts it
  CHECK(waits(^{
    [GKMatchmaker.sharedMatchmaker queryActivityWithCompletionHandler:^(NSInteger n, NSError *e) { searching = n; }];
    return (BOOL)(searching == 1);
  }));
  [GKMatchmaker.sharedMatchmaker findMatchForRequest:[GKMatchRequest new] withCompletionHandler:^(GKMatch *x, NSError *e) { m = x; }];
  NEED(waits(^{ return (BOOL)(m != nil); }));
  CHECK(waits(^{ return (BOOL)(m.expectedPlayerCount == 0); }));
  m.delegate = self;  // late, and still hears that they came
  CHECK([self heard:@"here Cleo"]);
  NSMutableData *big = [NSMutableData dataWithLength:300000];
  memset(big.mutableBytes, 'x', big.length);
  CHECK([m sendData:big toPlayers:m.players dataMode:GKMatchSendDataReliable error:NULL]);
  CHECK(waits(^{ return (BOOL)(self->_heard.length == 300000 + 11); }));
  CHECK([m sendData:TEXT(@"over") toPlayers:m.players dataMode:GKMatchSendDataReliable error:NULL]);
  CHECK(waits(^{ return [self->_heard isEqual:@"Cleo: echo over"]; }));
  __block GKPlayer *host;
  LATER([m chooseBestHostingPlayerWithCompletionHandler:^(GKPlayer *p) { host = p, came = YES; }]);
  CHECK(host != nil);
  // Who leaves is gone once, and that is no failure.
  PLEASE(@"gamecenter match leave Cleo");
  CHECK([self heard:@"gone Cleo"]);
  NSDate *soon = [NSDate dateWithTimeIntervalSinceNow:.3];
  waits(^{ return (BOOL)(soon.timeIntervalSinceNow < 0); });
  CHECK(![_events containsObject:@"failed"]);
  [m disconnect];
  m = nil;
  [GKMatchmaker.sharedMatchmaker findMatchForRequest:[GKMatchRequest new] withCompletionHandler:^(GKMatch *x, NSError *e) { m = x, m.delegate = self; }];
  NEED(waits(^{ return (BOOL)(m != nil); }));
  CHECK([self heard:@"here Cleo"]);
  NSLog(@"SECOND ENDS");  // check.py kills it
  CHECK([self heard:@"gone Cleo"]);
  [m disconnect];
}
- (void)screens {
  GKAccessPoint *point = GKAccessPoint.shared;
  CHECK(!point.visible);
  point.location = GKAccessPointLocationTopTrailing;
  point.active = YES;
  CHECK(waits(^{ return point.visible; }));
  CGRect f = point.frameInScreenCoordinates;
  CHECK(CGRectGetMidX(f) > UIScreen.mainScreen.bounds.size.width / 2 && f.origin.y >= 0 && f.size.width > 20);
  __block BOOL shown = NO;
  [point triggerAccessPointWithState:GKGameCenterViewControllerStateAchievements handler:^{ shown = YES; }];
  CHECK(waits(^{ return shown; }) && point.isPresentingGameCenter && !point.visible);
  PLEASE(@"tap-text Done");
  CHECK(waits(^{ return (BOOL)(!point.isPresentingGameCenter && point.visible); }));
  point.active = NO;
  CHECK(!point.visible);

  GKGameCenterViewController *board = [[GKGameCenterViewController alloc] initWithLeaderboardID:@"high" playerScope:GKLeaderboardPlayerScopeGlobal timeScope:GKLeaderboardTimeScopeAllTime];
  board.gameCenterDelegate = self;
  [_root presentViewController:board animated:NO completion:nil];
  PLEASE(@"wait-text 1. Ada");
  PLEASE(@"tap-text Done");
  CHECK(waits(^{ return (BOOL)(self->_finished == 1 && !self->_root.presentedViewController); }));

  GKMatchmakerViewController *maker = [[GKMatchmakerViewController alloc] initWithMatchRequest:[GKMatchRequest new]];
  maker.matchmakerDelegate = self;
  _match = nil;
  [_root presentViewController:maker animated:NO completion:nil];
  PLEASE(@"tap-text Play Now");
  PLEASE(@"wait-text Looking for players…");
  PLEASE(@"gamecenter match join Bo");
  CHECK(waits(^{ return (BOOL)(self->_match != nil); }));
  [_match disconnect];
  [_root dismissViewControllerAnimated:NO completion:nil];
  CHECK(waits(^{ return (BOOL)!self->_root.presentedViewController; }));

  GKTurnBasedMatchmakerViewController *turns = [[GKTurnBasedMatchmakerViewController alloc] initWithMatchRequest:[GKMatchRequest new]];
  turns.turnBasedMatchmakerDelegate = self;
  [_root presentViewController:turns animated:NO completion:nil];
  PLEASE(@"tap-text Start New Match");
  CHECK(waits(^{ return (BOOL)(self->_picked.participants.count == 2); }));
  [_root dismissViewControllerAnimated:NO completion:nil];
}
- (void)signOut {
  CHECK(waits(^{ return (BOOL)!self->_root.presentedViewController; }));
  __block BOOL shown = NO;
  [GKAccessPoint.shared triggerAccessPointWithState:GKGameCenterViewControllerStateAchievements handler:^{ shown = YES; }];
  CHECK(waits(^{ return shown; }));
  __block NSError *error;
  __block GKMatch *m;
  [GKMatchmaker.sharedMatchmaker findMatchForRequest:[GKMatchRequest new] withCompletionHandler:^(GKMatch *x, NSError *e) { m = x, error = e; }];
  PLEASE(@"gamecenter signout");
  CHECK(waits(^{ return (BOOL)!GKLocalPlayer.localPlayer.authenticated; }));
  CHECK(waits(^{ return (BOOL)(error != nil); }) && !m);  // the search was the player's, and so was what the screen shows
  CHECK(waits(^{ return (BOOL)!GKAccessPoint.shared.isPresentingGameCenter; }));
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
