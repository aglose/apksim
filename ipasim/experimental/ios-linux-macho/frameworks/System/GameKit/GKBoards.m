// Leaderboards, achievements and challenges. What App Store Connect knows about them, a test says with `gamecenter define`; an identifier that nobody
// has defined is one all the same, with itself as its title (UNDOCUMENTED: on a device it is an error).
#import "GK_Private.h"

static NSString *text(NSDictionary *d, NSString *key) { return [d[key] isKindOfClass:NSString.class] ? d[key] : nil; }
static double number(NSDictionary *d, NSString *key) { return [d[key] isKindOfClass:NSNumber.class] ? [d[key] doubleValue] : 0; }
static NSDictionary *entry(NSString *kind, NSString *identifier) {
  __block NSDictionary *d;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { d = [all[kind][identifier ?: @""] copy]; });
  return d;
}
static NSArray<NSString *> *known(NSString *kind) {  // identifiers in the order of their definitions
  __block NSDictionary *d;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { d = [all[kind] copy]; });
  return [d keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [@(number(a, @"place")) compare:@(number(b, @"place"))]; }] ?: @[];
}
static GKReleaseState release(NSDictionary *d) { return [text(d, @"release") isEqual:@"prereleased"] ? GKReleaseStatePrereleased : GKReleaseStateReleased; }
static NSDictionary *pairs(NSDictionary *d, NSString *key) { return [d[key] isKindOfClass:NSDictionary.class] ? d[key] : @{}; }

// A number as the board shows it: `decimals` of them after the point, `suffix`, or `time` in seconds.
static NSString *formatted(NSDictionary *board, NSInteger value) {
  int decimals = (int)MIN(MAX(number(board, @"decimals"), 0), 9);
  if (number(board, @"time")) {
    unsigned long s = value < 0 ? -(unsigned long)value : (unsigned long)value;
    return s >= 3600 ? [NSString stringWithFormat:@"%s%lu:%02lu:%02lu", value < 0 ? "-" : "", s / 3600, s / 60 % 60, s % 60] : [NSString stringWithFormat:@"%s%lu:%02lu", value < 0 ? "-" : "", s / 60, s % 60];
  }
  NSNumberFormatter *f = [NSNumberFormatter new];
  f.numberStyle = NSNumberFormatterDecimalStyle;
  f.minimumFractionDigits = f.maximumFractionDigits = (NSUInteger)decimals;
  return [[f stringFromNumber:@(value / pow(10, decimals))] ?: @"" stringByAppendingString:text(board, @"suffix") ?: @""];
}

// ---- Scores ----
static double occurrence(NSDictionary *board, double when) {  // when the round began in which that moment is; 0 for a board that has none
  double every = number(board, @"every"), from = number(board, @"from");
  return every > 0 ? from + floor((when - from) / every) * every : 0;
}
static void meet(NSArray<GKChallenge *> *eligible, BOOL (^met)(NSDictionary *challenge));
static _Thread_local __unsafe_unretained NSArray<GKChallenge *> *gEligible;  // while a report says which challenges it may complete; nil: all
void ApxGKScore(NSString *board, NSString *player, NSInteger value, NSUInteger context) {
  __block BOOL lowest = NO;
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
    NSMutableDictionary *boards = ApxGKDictionary(all, @"boards");
    if (!boards[board]) boards[board] = [@{@"place" : @(boards.count)} mutableCopy];
    BOOL low = lowest = [text(boards[board], @"best") isEqual:@"low"];
    double now = NSDate.date.timeIntervalSince1970, round = occurrence(boards[board], now);
    NSMutableArray<NSDictionary *> *scores = ApxGKArray(ApxGKDictionary(all, @"scores"), board);
    // One that is older and no better can never again be a player's best, whatever the time that is asked for.
    __block BOOL first = YES;  // of those that are as good the first one stays, as it decides between equals
    [scores removeObjectsAtIndexes:[scores indexesOfObjectsPassingTest:^BOOL(NSDictionary *s, NSUInteger i, BOOL *stop) {
      long old = [s[@"value"] longValue];
      if (![s[@"player"] isEqual:player] || (low ? old < value : old > value) || occurrence(boards[board], number(s, @"date")) != round) return NO;
      BOOL stays = old == value && first;
      if (stays) first = NO;
      return !stays;
    }]];
    [scores addObject:@{@"player" : player, @"value" : @(value), @"context" : @(context), @"date" : @(now)}];
  });
  if ([player isEqual:ApxGKMe()]) meet(gEligible, ^BOOL(NSDictionary *c) {  // "an equal or better score"
    long against = [c[@"value"] longValue];
    return [c[@"board"] isEqual:board] && (lowest ? value <= against : value >= against);
  });
}

@implementation GKLeaderboardEntry
@synthesize player = _player, rank = _rank, score = _score, context = _context, date = _date;
- (NSString *)formattedScore { return formatted(entry(@"boards", _board), _score); }
static UIViewController *compose(NSString *message, NSArray<GKPlayer *> *players, GKChallengeComposeCompletionBlock done, GKChallengeComposeHandler other) {
  apx_gap("GameKit: a challenge that is sent reaches nobody: `gamecenter challenge` issues one to the player");
  UIViewController *vc = [UIViewController new];
  __weak UIViewController *weak = vc;
  ApxPlaceholder(vc, @"Challenge", @"Cancel", nil, message ?: @"", ^{
    if (done) done(weak, NO, nil);
    if (other) other(weak, NO, nil);
    if (!done && !other) ApxDismiss(weak);
  });
  return vc;
}
- (UIViewController *)challengeComposeControllerWithMessage:(NSString *)message players:(NSArray<GKPlayer *> *)players completionHandler:(GKChallengeComposeCompletionBlock)done { return compose(message, players, done, nil); }
- (UIViewController *)challengeComposeControllerWithMessage:(NSString *)message players:(NSArray<GKPlayer *> *)players completion:(GKChallengeComposeHandler)done { return compose(message, players, nil, done); }
@end
@implementation GKLeaderboardScore
@end

@implementation GKLeaderboard {
  NSDictionary *_about;
  NSDate *_when;  // a moment in the round that this is, or nil for the present one
}
@synthesize baseLeaderboardID = _baseLeaderboardID;
+ (GKLeaderboard *)_apxOf:(NSString *)identifier {
  GKLeaderboard *b = [self new];
  b->_baseLeaderboardID = [identifier copy];
  b->_about = entry(@"boards", identifier) ?: @{};
  return b;
}
- (NSString *)title { return text(_about, @"title") ?: _baseLeaderboardID; }
- (NSString *)leaderboardDescription { return text(_about, @"description") ?: @""; }
- (NSString *)groupIdentifier { return text(_about, @"group"); }
- (NSString *)activityIdentifier { return text(_about, @"activity") ?: @""; }
- (NSDictionary *)activityProperties { return pairs(_about, @"activityProperties"); }
- (GKReleaseState)releaseState { return release(_about); }
- (BOOL)isHidden { return number(_about, @"hidden") != 0; }
- (GKLeaderboardType)type { return self.duration > 0 ? GKLeaderboardTypeRecurring : GKLeaderboardTypeClassic; }
- (NSTimeInterval)duration { return number(_about, @"every"); }  // UNDOCUMENTED here: a round lasts until the next one starts
- (NSDate *)startDate { return self.duration > 0 ? [NSDate dateWithTimeIntervalSince1970:occurrence(_about, (_when ?: NSDate.date).timeIntervalSince1970)] : nil; }
- (NSDate *)nextStartDate { return [self.startDate dateByAddingTimeInterval:self.duration]; }
+ (void)loadLeaderboardsWithIDs:(NSArray<NSString *> *)identifiers completionHandler:(void (^)(NSArray<GKLeaderboard *> *, NSError *))done {
  if (ApxGKRefused(^(NSError *e) { done(nil, e); })) return;
  NSMutableArray *boards = [NSMutableArray array];
  for (NSString *i in identifiers ?: known(@"boards")) [boards addObject:[self _apxOf:i]];
  ApxOnMain(^{ done(boards, nil); });
}
+ (void)loadLeaderboardsWithCompletionHandler:(void (^)(NSArray<GKLeaderboard *> *, NSError *))done { if (done) [self loadLeaderboardsWithIDs:nil completionHandler:done]; }
- (void)loadPreviousOccurrenceWithCompletionHandler:(void (^)(GKLeaderboard *, NSError *))done {
  if (ApxGKRefused(^(NSError *e) { done(nil, e); })) return;
  GKLeaderboard *before;
  __block double last = 0;
  if (self.duration > 0) {  // the last round before this one that the player has a score in
    double start = self.startDate.timeIntervalSince1970;
    ApxGKRead(^(NSDictionary *all, NSDictionary *mine) {
      for (NSDictionary *s in all[@"scores"][self->_baseLeaderboardID])
        if ([s[@"player"] isEqual:all[@"me"]] && number(s, @"date") < start) last = MAX(last, number(s, @"date"));
    });
    if (last) {
      before = [GKLeaderboard _apxOf:_baseLeaderboardID];
      before->_when = [NSDate dateWithTimeIntervalSince1970:last];
    }
  }
  ApxOnMain(^{ done(before, nil); });
}
- (void)loadImageWithCompletionHandler:(void (^)(UIImage *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  ApxOnMain(^{ done(nil, nil); });  // none is defined
}
+ (void)submitScore:(NSInteger)score context:(NSUInteger)context player:(GKPlayer *)player leaderboardIDs:(NSArray<NSString *> *)boards completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  NSError *error = !player.gamePlayerID.length ? ApxGKError(GKErrorInvalidPlayer) : !boards.count ? ApxGKError(GKErrorInvalidParameter) : nil;
  if (!error) for (NSString *b in boards) ApxGKScore(b, player.gamePlayerID, score, context);
  if (done) ApxOnMain(^{ done(error); });
}
- (void)submitScore:(NSInteger)score context:(NSUInteger)context player:(GKPlayer *)player completionHandler:(void (^)(NSError *))done {
  [GKLeaderboard submitScore:score context:context player:player leaderboardIDs:@[ _baseLeaderboardID ] completionHandler:done];
}
- (NSArray<GKLeaderboardEntry *> *)_apxEntries:(GKLeaderboardTimeScope)time friends:(BOOL)friends {
  BOOL low = [text(_about, @"best") isEqual:@"low"];
  double now = NSDate.date.timeIntervalSince1970, from = -INFINITY, to = INFINITY;
  if (self.duration > 0) from = self.startDate.timeIntervalSince1970, to = from + self.duration;
  else if (time == GKLeaderboardTimeScopeToday) from = now - 86400;  // UNDOCUMENTED: that a day is the last 24 hours, and a week the last seven days
  else if (time == GKLeaderboardTimeScopeWeek) from = now - 7 * 86400;
  NSMutableDictionary<NSString *, NSDictionary *> *best = [NSMutableDictionary dictionary];
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) {
    for (NSDictionary *s in all[@"scores"][self->_baseLeaderboardID]) {
      NSString *p = s[@"player"];
      double when = number(s, @"date");
      if (when < from || when >= to || (friends && ![p isEqual:all[@"me"]] && ![mine[@"friends"] containsObject:p])) continue;
      long v = [s[@"value"] longValue], old = [best[p][@"value"] longValue];
      if (!best[p] || (low ? v < old : v > old)) best[p] = s;
    }
  });
  NSArray *sorted = [best.allValues sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
    NSComparisonResult r = low ? [a[@"value"] compare:b[@"value"]] : [b[@"value"] compare:a[@"value"]];
    return r ?: [a[@"date"] compare:b[@"date"]];  // who had it first is before the other
  }];
  NSMutableArray *entries = [NSMutableArray array];
  for (NSDictionary *s in sorted) {
    GKLeaderboardEntry *e = [GKLeaderboardEntry new];
    e->_player = ApxGKPerson(s[@"player"]);
    e->_score = [s[@"value"] integerValue];
    e->_context = [s[@"context"] unsignedIntegerValue];
    e->_date = [NSDate dateWithTimeIntervalSince1970:number(s, @"date")];
    e->_board = _baseLeaderboardID;
    [entries addObject:e];
    e->_rank = (NSInteger)entries.count;
  }
  return entries;
}
static GKLeaderboardEntry *own(NSArray<GKLeaderboardEntry *> *entries) {
  NSString *me = ApxGKMe();
  for (GKLeaderboardEntry *e in entries) if ([e.player.gamePlayerID isEqual:me]) return e;
  return nil;
}
- (void)loadEntriesForPlayerScope:(GKLeaderboardPlayerScope)scope timeScope:(GKLeaderboardTimeScope)time range:(NSRange)range
                completionHandler:(void (^)(GKLeaderboardEntry *, NSArray<GKLeaderboardEntry *> *, NSInteger, NSError *))done {
  if (ApxGKRefused(^(NSError *e) { done(nil, nil, 0, e); })) return;
  if (!range.location || range.length > 100 || !range.length) return ApxOnMain(^{ done(nil, nil, 0, ApxGKError(GKErrorInvalidParameter)); });
  NSArray *all = [self _apxEntries:time friends:scope == GKLeaderboardPlayerScopeFriendsOnly];
  NSRange there = NSIntersectionRange(NSMakeRange(range.location - 1, range.length), NSMakeRange(0, all.count));
  ApxOnMain(^{ done(own(all), [all subarrayWithRange:there], (NSInteger)all.count, nil); });
}
- (void)loadEntriesForPlayers:(NSArray<GKPlayer *> *)players timeScope:(GKLeaderboardTimeScope)time completionHandler:(void (^)(GKLeaderboardEntry *, NSArray<GKLeaderboardEntry *> *, NSError *))done {
  if (ApxGKRefused(^(NSError *e) { done(nil, nil, e); })) return;
  NSArray *all = [self _apxEntries:time friends:NO];
  NSSet *who = [NSSet setWithArray:[players valueForKey:@"gamePlayerID"] ?: @[]];
  NSArray *some = [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(GKLeaderboardEntry *e, NSDictionary *b) { return [who containsObject:e.player.gamePlayerID]; }]];
  ApxOnMain(^{ done(own(all), some, nil); });
}
@end

@implementation GKLeaderboardSet {
  NSArray *_boards;
}
@synthesize identifier = _identifier, title = _title, groupIdentifier = _groupIdentifier;
+ (BOOL)supportsSecureCoding { return YES; }
+ (GKLeaderboardSet *)_apxOf:(NSString *)identifier {
  NSDictionary *d = entry(@"sets", identifier);
  GKLeaderboardSet *s = [self new];
  s->_identifier = [identifier copy];
  s->_title = text(d, @"title") ?: identifier;
  s->_groupIdentifier = text(d, @"group");
  NSMutableArray *boards = [NSMutableArray array];
  if ([d[@"boards"] isKindOfClass:NSArray.class]) for (id b in d[@"boards"]) if ([b isKindOfClass:NSString.class]) [boards addObject:b];
  s->_boards = boards;
  return s;
}
- (instancetype)initWithCoder:(NSCoder *)c { return [GKLeaderboardSet _apxOf:[c decodeObjectOfClass:NSString.class forKey:@"identifier"] ?: @""]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_identifier forKey:@"identifier"]; }
+ (void)loadLeaderboardSetsWithCompletionHandler:(void (^)(NSArray<GKLeaderboardSet *> *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  NSMutableArray *sets = [NSMutableArray array];
  for (NSString *i in known(@"sets")) [sets addObject:[self _apxOf:i]];
  ApxOnMain(^{ done(sets, nil); });
}
- (void)loadLeaderboardsWithHandler:(void (^)(NSArray<GKLeaderboard *> *, NSError *))done { [GKLeaderboard loadLeaderboardsWithIDs:_boards completionHandler:done]; }
- (void)loadLeaderboardsWithCompletionHandler:(void (^)(NSArray<GKLeaderboard *> *, NSError *))done { if (done) [self loadLeaderboardsWithHandler:done]; }
- (void)loadImageWithCompletionHandler:(void (^)(UIImage *, NSError *))done { if (done) ApxOnMain(^{ done(nil, nil); }); }
@end

@implementation GKScore
@synthesize leaderboardIdentifier = _leaderboardIdentifier, player = _player, date = _date;
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithLeaderboardIdentifier:(NSString *)identifier player:(GKPlayer *)player {
  if ((self = [super init])) {
    _leaderboardIdentifier = [identifier copy];
    _player = player;
    _date = NSDate.date;
  }
  return self;
}
- (instancetype)initWithLeaderboardIdentifier:(NSString *)identifier { return [self initWithLeaderboardIdentifier:identifier player:GKLocalPlayer.localPlayer]; }
- (instancetype)initWithLeaderboardIdentifier:(NSString *)identifier forPlayer:(NSString *)key { return [self initWithLeaderboardIdentifier:identifier player:ApxGKPerson(key)]; }
- (instancetype)initWithCategory:(NSString *)category { return [self initWithLeaderboardIdentifier:category ?: @""]; }
- (instancetype)init { return [self initWithLeaderboardIdentifier:@""]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  self = [self initWithLeaderboardIdentifier:[c decodeObjectOfClass:NSString.class forKey:@"board"] ?: @"" player:ApxGKPerson([c decodeObjectOfClass:NSString.class forKey:@"player"] ?: @"")];
  _value = [c decodeInt64ForKey:@"value"];
  _context = (uint64_t)[c decodeInt64ForKey:@"context"];
  _date = [c decodeObjectOfClass:NSDate.class forKey:@"date"] ?: _date;
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_leaderboardIdentifier forKey:@"board"];
  [c encodeObject:_player.gamePlayerID forKey:@"player"];
  [c encodeInt64:_value forKey:@"value"];
  [c encodeInt64:(int64_t)_context forKey:@"context"];
  [c encodeObject:_date forKey:@"date"];
}
- (NSString *)category { return _leaderboardIdentifier; }
- (void)setCategory:(NSString *)category { self.leaderboardIdentifier = category ?: @""; }
- (NSString *)playerID { return _player.gamePlayerID; }
- (NSInteger)rank { return 0; }
- (NSString *)formattedValue { return formatted(entry(@"boards", _leaderboardIdentifier), (NSInteger)_value); }
- (void)reportScoreWithCompletionHandler:(void (^)(NSError *))done { [GKScore reportScores:@[ self ] withCompletionHandler:done]; }
+ (void)reportScores:(NSArray<GKScore *> *)scores withCompletionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  for (GKScore *s in scores) if (s.leaderboardIdentifier.length) {
    ApxGKScore(s.leaderboardIdentifier, s.player.gamePlayerID ?: @"", (NSInteger)s.value, (NSUInteger)s.context);
    if (s.shouldSetDefaultLeaderboard) [GKLocalPlayer.localPlayer setDefaultLeaderboardIdentifier:s.leaderboardIdentifier completionHandler:nil];
  }
  if (done) ApxOnMain(^{ done(nil); });
}
+ (void)reportScores:(NSArray<GKScore *> *)scores withEligibleChallenges:(NSArray<GKChallenge *> *)challenges withCompletionHandler:(void (^)(NSError *))done {
  gEligible = challenges ?: @[];
  [self reportScores:scores withCompletionHandler:done];
  gEligible = nil;
}
+ (void)reportLeaderboardScores:(NSArray<GKLeaderboardScore *> *)scores withEligibleChallenges:(NSArray<GKChallenge *> *)challenges withCompletionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  gEligible = challenges ?: @[];
  for (GKLeaderboardScore *s in scores) if (s.leaderboardID.length) ApxGKScore(s.leaderboardID, s.player.gamePlayerID ?: @"", s.value, s.context);
  gEligible = nil;
  if (done) ApxOnMain(^{ done(nil); });
}
@end

// ---- Achievements ----
@implementation GKAchievement
@synthesize identifier = _identifier, lastReportedDate = _lastReportedDate, player = _player;
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithIdentifier:(NSString *)identifier player:(GKPlayer *)player {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _player = player;
    _lastReportedDate = NSDate.date;
    _showsCompletionBanner = YES;
  }
  return self;
}
- (instancetype)initWithIdentifier:(NSString *)identifier { return [self initWithIdentifier:identifier player:GKLocalPlayer.localPlayer]; }
- (instancetype)initWithIdentifier:(NSString *)identifier forPlayer:(NSString *)key { return [self initWithIdentifier:identifier player:ApxGKPerson(key)]; }
- (instancetype)init { return [self initWithIdentifier:@""]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  self = [self initWithIdentifier:[c decodeObjectOfClass:NSString.class forKey:@"identifier"] ?: @""];
  _percentComplete = [c decodeDoubleForKey:@"percent"];
  _lastReportedDate = [c decodeObjectOfClass:NSDate.class forKey:@"date"] ?: _lastReportedDate;
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_identifier forKey:@"identifier"];
  [c encodeDouble:_percentComplete forKey:@"percent"];
  [c encodeObject:_lastReportedDate forKey:@"date"];
}
- (BOOL)isCompleted { return _percentComplete >= 100; }
+ (NSArray<GKAchievement *> *)_apxAll {
  __block NSDictionary *kept;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { kept = [mine[@"achievements"] copy]; });
  NSMutableArray *list = [NSMutableArray array];
  for (NSString *i in [kept.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    GKAchievement *a = [[self alloc] initWithIdentifier:i];
    a->_percentComplete = number(kept[i], @"percent");
    a->_lastReportedDate = kept[i][@"date"];
    [list addObject:a];
  }
  return list;
}
+ (void)loadAchievementsWithCompletionHandler:(void (^)(NSArray<GKAchievement *> *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  ApxOnMain(^{ done([self _apxAll], nil); });
}
+ (void)resetAchievementsWithCompletionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) { [mine removeObjectForKey:@"achievements"]; });
  if (done) ApxOnMain(^{ done(nil); });
}
+ (void)reportAchievements:(NSArray<GKAchievement *> *)achievements withCompletionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  NSString *me = ApxGKMe();
  BOOL right = YES;
  for (GKAchievement *a in achievements) right &= a.identifier.length && isfinite(a.percentComplete);
  if (right) for (GKAchievement *a in achievements)
    if ([a.player.gamePlayerID isEqual:me]) ApxGKAward(a.identifier, MIN(MAX(a.percentComplete, 0), 100), a.showsCompletionBanner);  // the others' are in their accounts
  if (done) ApxOnMain(^{ done(right ? nil : ApxGKError(GKErrorInvalidParameter)); });
}
+ (void)reportAchievements:(NSArray<GKAchievement *> *)a withEligibleChallenges:(NSArray<GKChallenge *> *)challenges withCompletionHandler:(void (^)(NSError *))done {
  gEligible = challenges ?: @[];
  [self reportAchievements:a withCompletionHandler:done];
  gEligible = nil;
}
- (void)reportAchievementWithCompletionHandler:(void (^)(NSError *))done { [GKAchievement reportAchievements:@[ self ] withCompletionHandler:done]; }
- (void)selectChallengeablePlayers:(NSArray<GKPlayer *> *)players withCompletionHandler:(void (^)(NSArray<GKPlayer *> *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  ApxOnMain(^{ done(players, nil); });
}
- (UIViewController *)challengeComposeControllerWithMessage:(NSString *)message players:(NSArray<GKPlayer *> *)players completionHandler:(GKChallengeComposeCompletionBlock)done { return compose(message, players, done, nil); }
- (UIViewController *)challengeComposeControllerWithMessage:(NSString *)message players:(NSArray<GKPlayer *> *)players completion:(GKChallengeComposeHandler)done { return compose(message, players, nil, done); }
@end
void ApxGKAward(NSString *identifier, double percent, BOOL banner) {
  __block BOOL completed = NO;
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
    NSMutableDictionary *kept = ApxGKDictionary(mine, @"achievements");
    double old = number(kept[identifier], @"percent");
    if (kept[identifier] && percent <= old) return;  // it only ever grows
    completed = percent >= 100 && old < 100;
    kept[identifier] = @{@"percent" : @(percent), @"date" : NSDate.date};
  });
  if (!completed) return;
  meet(gEligible, ^BOOL(NSDictionary *c) { return [c[@"award"] isEqual:identifier]; });
  if (!banner) return;
  NSString *title = text(entry(@"awards", identifier), @"title") ?: identifier;
  ApxOnMain(^{ ApxGKBanner(title, @"Achievement completed", 3, nil); });
}

@implementation GKAchievementDescription {
  NSDictionary *_about;
}
@synthesize identifier = _identifier;
+ (BOOL)supportsSecureCoding { return YES; }
+ (GKAchievementDescription *)_apxOf:(NSString *)identifier {
  GKAchievementDescription *d = [self new];
  d->_identifier = [identifier copy];
  d->_about = entry(@"awards", identifier) ?: @{};
  return d;
}
- (instancetype)initWithCoder:(NSCoder *)c { return [GKAchievementDescription _apxOf:[c decodeObjectOfClass:NSString.class forKey:@"identifier"] ?: @""]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_identifier forKey:@"identifier"]; }
+ (NSArray<GKAchievementDescription *> *)_apxAll {  // those that are defined, then those that the game has reported all the same
  NSMutableArray *list = [NSMutableArray array];
  NSArray *defined = known(@"awards");
  for (NSString *i in defined) [list addObject:[self _apxOf:i]];
  for (GKAchievement *a in [GKAchievement _apxAll]) if (![defined containsObject:a.identifier]) [list addObject:[self _apxOf:a.identifier]];
  return list;
}
+ (void)loadAchievementDescriptionsWithCompletionHandler:(void (^)(NSArray<GKAchievementDescription *> *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  ApxOnMain(^{ done([self _apxAll], nil); });
}
- (NSString *)title { return text(_about, @"title") ?: _identifier; }
- (NSString *)achievedDescription { return text(_about, @"achieved") ?: @""; }
- (NSString *)unachievedDescription { return text(_about, @"unachieved") ?: @""; }
- (NSInteger)maximumPoints { return (NSInteger)MIN(MAX(number(_about, @"points"), 0), 100); }
- (BOOL)isHidden { return number(_about, @"hidden") != 0; }
- (BOOL)isReplayable { return number(_about, @"replayable") != 0; }
- (NSString *)groupIdentifier { return text(_about, @"group"); }
- (NSString *)activityIdentifier { return text(_about, @"activity") ?: @""; }
- (NSDictionary *)activityProperties { return pairs(_about, @"activityProperties"); }
- (GKReleaseState)releaseState { return release(_about); }
static UIImage *medal(NSString *symbol, UIColor *colour) {
  return [[UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:64]] imageWithTintColor:colour renderingMode:UIImageRenderingModeAlwaysOriginal];
}
- (UIImage *)image { return [GKAchievementDescription placeholderCompletedAchievementImage]; }  // no artwork is defined
- (void)loadImageWithCompletionHandler:(void (^)(UIImage *, NSError *))done { if (done) ApxOnMain(^{ done(self.image, nil); }); }
+ (UIImage *)incompleteAchievementImage { return medal(@"questionmark.circle", UIColor.systemGrayColor); }
+ (UIImage *)placeholderCompletedAchievementImage { return medal(@"star.circle.fill", UIColor.systemOrangeColor); }
@end

// ---- Banners ----
@interface ApxGKBannerWindow : ApxSystemWindow
@end
@implementation ApxGKBannerWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { return nil; }  // the game goes on below it
@end
void ApxGKBanner(NSString *title, NSString *message, double seconds, void (^done)(void)) {
  static NSMutableArray<void (^)(void)> *waiting;  // the first one is on the screen
  if (!waiting) waiting = [NSMutableArray array];
  void (^show)(void) = ^{
    ApxGKBannerWindow *w = [[ApxGKBannerWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *vc = w.rootViewController = [UIViewController new];
    vc.view.backgroundColor = nil;
    CGFloat wide = MIN(w.bounds.size.width - 24, 400);
    UIView *plate = [[UIView alloc] initWithFrame:CGRectMake((w.bounds.size.width - wide) / 2, 54, wide, 60)];
    plate.backgroundColor = UIColor.secondarySystemBackgroundColor;
    plate.layer.cornerRadius = 20;
    [vc.view addSubview:plate];
    NSArray *texts = @[ title ?: @"", message ?: @"" ];
    for (int i = 0; i < 2; i++) {
      UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 9 + 21 * i, wide - 40, 21)];
      l.text = texts[i];
      l.font = [UIFont systemFontOfSize:i ? 13 : 15 weight:i ? UIFontWeightRegular : UIFontWeightSemibold];
      if (i) l.textColor = UIColor.secondaryLabelColor;
      [plate addSubview:l];
    }
    w.hidden = NO;
    ApxAfter(seconds, ^{
      w.hidden = YES;
      if (done) done();
      [waiting removeObjectAtIndex:0];
      if (waiting.count) waiting[0]();
    });
  };
  [waiting addObject:show];
  if (waiting.count == 1) show();
}
@implementation GKNotificationBanner
+ (void)showBannerWithTitle:(NSString *)title message:(NSString *)message completionHandler:(void (^)(void))done { [self showBannerWithTitle:title message:message duration:3 completionHandler:done]; }  // UNDOCUMENTED: how long
+ (void)showBannerWithTitle:(NSString *)title message:(NSString *)message duration:(NSTimeInterval)seconds completionHandler:(void (^)(void))done {
  double s = isfinite(seconds) ? MIN(MAX(seconds, 0), 60) : 3;
  ApxOnMain(^{ ApxGKBanner(title, message, s, done); });
}
@end

// ---- Challenges: those that `gamecenter challenge` issues to the player ----
@implementation GKChallenge {
 @public
  NSDictionary *_kept;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (GKChallenge *)_apxOf:(NSDictionary *)d {
  GKChallenge *c = [d[@"board"] ? GKScoreChallenge.class : GKAchievementChallenge.class new];
  c->_kept = [d copy];
  return c;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *plain = [NSSet setWithArray:@[ NSDictionary.class, NSString.class, NSNumber.class, NSDate.class ]];
  NSDictionary *kept = [c decodeObjectOfClasses:plain forKey:@"challenge"], *of = @{@"id" : NSString.class, @"from" : NSString.class, @"message" : NSString.class, @"board" : NSString.class,
                                                                                   @"award" : NSString.class, @"value" : NSNumber.class, @"state" : NSNumber.class, @"date" : NSDate.class, @"done" : NSDate.class};
  if (![kept isKindOfClass:NSDictionary.class]) return nil;
  for (id k in kept) if (![kept[k] isKindOfClass:of[k] ?: NSNull.class]) return nil;
  if ((self = [super init])) _kept = kept;
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_kept forKey:@"challenge"]; }
+ (void)loadReceivedChallengesWithCompletionHandler:(void (^)(NSArray<GKChallenge *> *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  NSMutableArray *list = [NSMutableArray array];
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { for (NSDictionary *d in mine[@"challenges"]) [list addObject:[self _apxOf:d]]; });
  ApxOnMain(^{ done(list, nil); });
}
- (void)decline {
  NSString *which = _kept[@"id"];
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
    NSMutableArray *kept = ApxGKArray(mine, @"challenges");
    [kept filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *d, NSDictionary *b) { return ![d[@"id"] isEqual:which]; }]];
  });
  NSMutableDictionary *d = [_kept mutableCopy];
  d[@"state"] = @(GKChallengeStateDeclined);
  _kept = d;
}
- (GKPlayer *)issuingPlayer { return ApxGKPerson(_kept[@"from"]); }
- (GKPlayer *)receivingPlayer { return GKLocalPlayer.localPlayer; }
- (NSString *)issuingPlayerID { return _kept[@"from"]; }
- (NSString *)receivingPlayerID { return ApxGKMe(); }
- (GKChallengeState)state { return (GKChallengeState)[_kept[@"state"] integerValue]; }
- (NSDate *)issueDate { return _kept[@"date"]; }
- (NSDate *)completionDate { return _kept[@"done"]; }
- (NSString *)message { return _kept[@"message"]; }
@end
@implementation GKScoreChallenge
- (GKScore *)score {
  GKScore *s = [[GKScore alloc] initWithLeaderboardIdentifier:_kept[@"board"] ?: @"" player:self.issuingPlayer];
  s.value = [_kept[@"value"] longLongValue];
  return s;
}
- (GKLeaderboardEntry *)leaderboardEntry {
  GKLeaderboardEntry *e = [GKLeaderboardEntry new];
  e->_player = self.issuingPlayer;
  e->_score = [_kept[@"value"] integerValue];
  e->_date = self.issueDate;
  e->_board = _kept[@"board"];
  return e;
}
@end
@implementation GKAchievementChallenge
- (GKAchievement *)achievement { return [[GKAchievement alloc] initWithIdentifier:_kept[@"award"] ?: @"" player:self.issuingPlayer]; }
@end
// Those that are met are complete, and gone from the list.
static void meet(NSArray<GKChallenge *> *eligible, BOOL (^met)(NSDictionary *challenge)) {
  NSMutableArray<NSDictionary *> *done = [NSMutableArray array];
  NSMutableSet *only = [NSMutableSet set];
  for (GKChallenge *c in eligible) if (c->_kept[@"id"]) [only addObject:c->_kept[@"id"]];
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
    NSMutableArray *kept = ApxGKArray(mine, @"challenges");
    for (NSDictionary *d in [kept copy]) if ((!eligible || [only containsObject:d[@"id"]]) && met(d)) {
      NSMutableDictionary *over = [d mutableCopy];
      over[@"state"] = @(GKChallengeStateCompleted);
      over[@"done"] = NSDate.date;
      [done addObject:over];
      [kept removeObject:d];
    }
  });
  for (NSDictionary *d in done) {
    GKChallenge *c = [GKChallenge _apxOf:d];
    ApxGKTell(@selector(player:didCompleteChallenge:issuedByFriend:), ^(id l) { [l player:GKLocalPlayer.localPlayer didCompleteChallenge:c issuedByFriend:c.issuingPlayer]; });
  }
}
NSString *ApxGKChallenge(NSString *from, NSString *what, NSString *value, NSString *message) {
  long v = 0;
  if (value && !ApxInteger(value, LONG_MIN, LONG_MAX, &v)) return @"error: gamecenter challenge NAME BOARD SCORE, or NAME ACHIEVEMENT";
  ApxGKNamed(from);
  NSMutableDictionary *d = [@{@"id" : NSUUID.UUID.UUIDString, @"from" : ApxGKKey(from), @"date" : NSDate.date, @"state" : @(GKChallengeStatePending), @"message" : message ?: @""} mutableCopy];
  if (value) d[@"board"] = what, d[@"value"] = @(v);
  else d[@"award"] = what;
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) { [ApxGKArray(mine, @"challenges") addObject:d]; });
  GKChallenge *c = [GKChallenge _apxOf:d];
  ApxGKTell(@selector(player:didReceiveChallenge:), ^(id l) { [l player:GKLocalPlayer.localPlayer didReceiveChallenge:c]; });
  return @"ok";
}
@implementation GKChallengeDefinition {
  NSDictionary *_about;
}
@synthesize identifier = _identifier;
+ (void)loadChallengeDefinitionsWithCompletionHandler:(void (^)(NSArray<GKChallengeDefinition *> *, NSError *))done {
  if (ApxGKRefused(^(NSError *e) { done(nil, e); })) return;
  NSMutableArray *list = [NSMutableArray array];
  for (NSString *i in known(@"challenges")) {
    GKChallengeDefinition *c = [self new];
    c->_identifier = i;
    c->_about = entry(@"challenges", i);
    [list addObject:c];
  }
  ApxOnMain(^{ done(list, nil); });
}
- (NSString *)title { return text(_about, @"title") ?: _identifier; }
- (NSString *)details { return text(_about, @"description"); }
- (NSString *)groupIdentifier { return text(_about, @"group"); }
- (BOOL)isRepeatable { return number(_about, @"repeatable") != 0; }
- (GKReleaseState)releaseState { return release(_about); }
- (GKLeaderboard *)leaderboard { return text(_about, @"board") ? [GKLeaderboard _apxOf:text(_about, @"board")] : nil; }
- (NSArray<NSDateComponents *> *)durationOptions {
  NSMutableArray *list = [NSMutableArray array];
  if ([_about[@"days"] isKindOfClass:NSArray.class]) for (NSNumber *n in _about[@"days"]) if ([n isKindOfClass:NSNumber.class]) {
    NSDateComponents *c = [NSDateComponents new];
    c.day = n.integerValue;
    [list addObject:c];
  }
  return list;
}
- (void)hasActiveChallengesWithCompletionHandler:(void (^)(BOOL, NSError *))done {
  if (ApxGKRefused(^(NSError *e) { done(NO, e); })) return;
  ApxOnMain(^{ done(NO, nil); });
}
- (void)loadImageWithCompletionHandler:(void (^)(UIImage *, NSError *))done { ApxOnMain(^{ done(nil, nil); }); }
@end

// ---- Activities ----
@implementation GKGameActivityDefinition {
  NSDictionary *_about;
}
@synthesize identifier = _identifier;
+ (GKGameActivityDefinition *)_apxOf:(NSString *)identifier {
  GKGameActivityDefinition *d = [self new];
  d->_identifier = [identifier copy];
  d->_about = entry(@"activities", identifier) ?: @{};
  return d;
}
+ (NSArray<GKGameActivityDefinition *> *)_apxAll {
  NSMutableArray *list = [NSMutableArray array];
  for (NSString *i in known(@"activities")) [list addObject:[self _apxOf:i]];
  return list;
}
+ (void)loadGameActivityDefinitionsWithIDs:(NSArray<NSString *> *)identifiers completionHandler:(void (^)(NSArray<GKGameActivityDefinition *> *, NSError *))done {
  if (ApxGKRefused(^(NSError *e) { done(nil, e); })) return;
  NSArray *some = [[self _apxAll] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(GKGameActivityDefinition *d, NSDictionary *b) { return !identifiers || [identifiers containsObject:d.identifier]; }]];
  ApxOnMain(^{ done(some, nil); });
}
+ (void)loadGameActivityDefinitionsWithCompletionHandler:(void (^)(NSArray<GKGameActivityDefinition *> *, NSError *))done { [self loadGameActivityDefinitionsWithIDs:nil completionHandler:done]; }
- (NSString *)title { return text(_about, @"title") ?: _identifier; }
- (NSString *)details { return text(_about, @"description"); }
- (NSString *)groupIdentifier { return text(_about, @"group"); }
- (NSDictionary *)defaultProperties { return pairs(_about, @"properties"); }
- (NSURL *)fallbackURL { return text(_about, @"url") ? [NSURL URLWithString:text(_about, @"url")] : nil; }
- (BOOL)supportsPartyCode { return number(_about, @"partyCode") != 0; }
- (NSNumber *)minPlayers { return number(_about, @"min") ? @(number(_about, @"min")) : nil; }
- (NSNumber *)maxPlayers { return number(_about, @"max") ? @(number(_about, @"max")) : nil; }
- (BOOL)supportsUnlimitedPlayers { return self.minPlayers && !self.maxPlayers; }
- (GKReleaseState)releaseState { return release(_about); }
- (GKGameActivityPlayStyle)playStyle {
  NSString *s = text(_about, @"style");
  return [s isEqual:@"synchronous"] ? GKGameActivityPlayStyleSynchronous : [s isEqual:@"asynchronous"] ? GKGameActivityPlayStyleAsynchronous : GKGameActivityPlayStyleUnspecified;
}
- (void)loadAchievementDescriptionsWithCompletionHandler:(void (^)(NSArray<GKAchievementDescription *> *, NSError *))done {
  [GKAchievementDescription loadAchievementDescriptionsWithCompletionHandler:^(NSArray<GKAchievementDescription *> *all, NSError *e) {
    done([all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(GKAchievementDescription *d, NSDictionary *b) { return [d.activityIdentifier isEqual:self.identifier]; }]], e);
  }];
}
- (void)loadLeaderboardsWithCompletionHandler:(void (^)(NSArray<GKLeaderboard *> *, NSError *))done {
  [GKLeaderboard loadLeaderboardsWithIDs:nil completionHandler:^(NSArray<GKLeaderboard *> *all, NSError *e) {
    done([all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(GKLeaderboard *d, NSDictionary *b) { return [d.activityIdentifier isEqual:self.identifier]; }]], e);
  }];
}
- (void)loadImageWithCompletionHandler:(void (^)(UIImage *, NSError *))done { ApxOnMain(^{ done(nil, nil); }); }
@end

@implementation GKGameActivity {
  NSMutableDictionary<NSString *, GKAchievement *> *_awards;
  NSMutableDictionary<NSString *, GKLeaderboardScore *> *_scores;
  NSTimeInterval _before;  // in the active state, until the last pause
  double _since;           // the last start or resume, in seconds of uptime: the date may stand still or be set
}
@synthesize identifier = _identifier, activityDefinition = _activityDefinition, state = _state, partyCode = _partyCode, creationDate = _creationDate, startDate = _startDate,
            lastResumeDate = _lastResumeDate, endDate = _endDate;
+ (NSArray<NSString *> *)validPartyCodeAlphabet {  // UNDOCUMENTED which: capitals that are not taken for one another or for a digit
  NSMutableArray *all = [NSMutableArray array];
  for (const char *c = "2346789BCDFGHJKLMPQRTVWXY"; *c; c++) [all addObject:[NSString stringWithFormat:@"%c", *c]];
  return all;
}
+ (BOOL)isValidPartyCode:(NSString *)code {
  NSArray<NSString *> *parts = [code componentsSeparatedByString:@"-"];
  if (parts.count != 2 || parts[0].length != parts[1].length || parts[0].length < 2 || parts[0].length > 6) return NO;
  NSString *both = [parts componentsJoinedByString:@""];
  for (NSString *set in @[ @"0123456789", [self.validPartyCodeAlphabet componentsJoinedByString:@""] ])
    if (![both rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:set].invertedSet].length) return YES;
  return NO;
}
- (instancetype)initWithDefinition:(GKGameActivityDefinition *)definition {
  if ((self = [super init])) {
    _activityDefinition = definition;
    _identifier = NSUUID.UUID.UUIDString;
    _properties = [definition.defaultProperties copy];
    _creationDate = NSDate.date;
    _awards = [NSMutableDictionary dictionary];
    _scores = [NSMutableDictionary dictionary];
    if (definition.supportsPartyCode) {
      NSArray *letters = GKGameActivity.validPartyCodeAlphabet;
      NSMutableString *code = [NSMutableString string];
      for (int i = 0; i < 8; i++) [code appendFormat:@"%@%@", i == 4 ? @"-" : @"", letters[arc4random_uniform((uint32_t)letters.count)]];
      _partyCode = code;
    }
  }
  return self;
}
+ (GKGameActivity *)startWithDefinition:(GKGameActivityDefinition *)definition partyCode:(NSString *)code error:(NSError **)error {
  NSString *upper = code.uppercaseString;
  if (!definition.supportsPartyCode || ![self isValidPartyCode:upper]) {
    if (error) *error = ApxGKError(GKErrorInvalidParameter);
    return nil;
  }
  GKGameActivity *a = [self startWithDefinition:definition error:error];
  if (a) a->_partyCode = upper;
  return a;
}
+ (GKGameActivity *)startWithDefinition:(GKGameActivityDefinition *)definition error:(NSError **)error {
  if (!GKLocalPlayer.localPlayer.authenticated || !definition) {
    if (error) *error = ApxGKError(definition ? GKErrorNotAuthenticated : GKErrorInvalidParameter);
    return nil;
  }
  GKGameActivity *a = [[self alloc] initWithDefinition:definition];
  [a start];
  return a;
}
+ (void)checkPendingGameActivityExistenceWithCompletionHandler:(void (^)(BOOL))done { ApxOnMain(^{ done(NO); }); }
- (NSURL *)partyURL {
  if (!_partyCode) return nil;
  NSURLComponents *c = [NSURLComponents componentsWithURL:_activityDefinition.fallbackURL ?: [NSURL URLWithString:@"https://games.invalid/"] resolvingAgainstBaseURL:NO];  // UNDOCUMENTED: its form
  c.queryItems = [c.queryItems ?: @[] arrayByAddingObject:[NSURLQueryItem queryItemWithName:@"code" value:_partyCode]];
  return c.URL;
}
- (void)start {
  if (_state != GKGameActivityStateInitialized) return;
  _state = GKGameActivityStateActive;
  _startDate = _lastResumeDate = NSDate.date;
  _since = apx_now();
}
- (void)pause {
  if (_state != GKGameActivityStateActive) return;
  _before = self.duration;
  _state = GKGameActivityStatePaused;
}
- (void)resume {
  if (_state != GKGameActivityStatePaused) return;
  _state = GKGameActivityStateActive;
  _lastResumeDate = NSDate.date;
  _since = apx_now();
}
- (NSTimeInterval)duration { return _state == GKGameActivityStateActive ? _before + apx_now() - _since : _before; }
- (void)end {
  if (_state == GKGameActivityStateEnded) return;
  _before = self.duration;
  _state = GKGameActivityStateEnded;
  _endDate = NSDate.date;
  if (_awards.count) [GKAchievement reportAchievements:_awards.allValues withCompletionHandler:nil];
  for (GKLeaderboardScore *s in _scores.allValues) [GKLeaderboard submitScore:s.value context:s.context player:s.player leaderboardIDs:@[ s.leaderboardID ] completionHandler:^(NSError *e) {}];
}
- (NSSet<GKAchievement *> *)achievements { return [NSSet setWithArray:_awards.allValues]; }
- (NSSet<GKLeaderboardScore *> *)leaderboardScores { return [NSSet setWithArray:_scores.allValues]; }
- (void)setScoreOnLeaderboard:(GKLeaderboard *)board toScore:(NSInteger)score { [self setScoreOnLeaderboard:board toScore:score context:0]; }
- (void)setScoreOnLeaderboard:(GKLeaderboard *)board toScore:(NSInteger)score context:(NSUInteger)context {
  if (!board.baseLeaderboardID) return;
  GKLeaderboardScore *s = [GKLeaderboardScore new];
  s.leaderboardID = board.baseLeaderboardID;
  s.player = GKLocalPlayer.localPlayer;
  s.value = score;
  s.context = context;
  _scores[s.leaderboardID] = s;
}
- (GKLeaderboardScore *)getScoreOnLeaderboard:(GKLeaderboard *)board { return _scores[board.baseLeaderboardID ?: @""]; }
- (void)removeScoresFromLeaderboards:(NSArray<GKLeaderboard *> *)boards { for (GKLeaderboard *b in boards) [_scores removeObjectForKey:b.baseLeaderboardID ?: @""]; }
- (void)setProgressOnAchievement:(GKAchievement *)a toPercentComplete:(double)percent {
  if (!a.identifier) return;
  a.percentComplete = percent;
  _awards[a.identifier] = a;
}
- (void)setAchievementCompleted:(GKAchievement *)a { [self setProgressOnAchievement:a toPercentComplete:100]; }
- (double)getProgressOnAchievement:(GKAchievement *)a { return _awards[a.identifier ?: @""].percentComplete; }
- (void)removeAchievements:(NSArray<GKAchievement *> *)list { for (GKAchievement *a in list) [_awards removeObjectForKey:a.identifier ?: @""]; }
- (GKMatchRequest *)makeMatchRequest {
  if (!_activityDefinition.minPlayers) return nil;
  GKMatchRequest *r = [GKMatchRequest new];
  r.minPlayers = MIN(MAX(_activityDefinition.minPlayers.unsignedIntegerValue, 2), 16);
  r.maxPlayers = MIN(MAX((_activityDefinition.maxPlayers ?: @16).unsignedIntegerValue, r.minPlayers), 16);
  if (_partyCode) r.queueName = [@"party " stringByAppendingString:_partyCode];  // only those with the same code meet
  return r;
}
- (void)findMatchWithCompletionHandler:(void (^)(GKMatch *, NSError *))done {
  GKMatchRequest *r = [self makeMatchRequest];
  if (r) [GKMatchmaker.sharedMatchmaker findMatchForRequest:r withCompletionHandler:done];
  else ApxOnMain(^{ done(nil, ApxGKError(GKErrorMatchRequestInvalid)); });
}
- (void)findPlayersForHostedMatchWithCompletionHandler:(void (^)(NSArray<GKPlayer *> *, NSError *))done {
  GKMatchRequest *r = [self makeMatchRequest];
  if (r) [GKMatchmaker.sharedMatchmaker findPlayersForHostedRequest:r withCompletionHandler:done];
  else ApxOnMain(^{ done(nil, ApxGKError(GKErrorMatchRequestInvalid)); });
}
@end
