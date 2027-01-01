// The control command `gamecenter`: the player, the other people, and what App Store Connect would say about the game.
#import "GK_Private.h"

NSData *ApxGKBytes(NSString *word) {
  if (![word hasPrefix:@"hex:"]) return [word dataUsingEncoding:NSUTF8StringEncoding] ?: NSData.data;
  NSMutableData *d = [NSMutableData data];
  for (NSUInteger i = 4; i + 1 < word.length; i += 2) {
    uint8_t b = (uint8_t)strtoul([word substringWithRange:NSMakeRange(i, 2)].UTF8String, NULL, 16);
    [d appendBytes:&b length:1];
  }
  return d;
}
NSString *ApxGKShown(NSData *d) {
  NSString *s = [[NSString alloc] initWithData:d ?: NSData.data encoding:NSUTF8StringEncoding];
  if (s && ![s rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].length) return s;
  NSMutableString *hex = [NSMutableString stringWithString:@"hex:"];
  const uint8_t *b = d.bytes;
  for (NSUInteger i = 0; i < d.length; i++) [hex appendFormat:@"%02x", b[i]];
  return hex;
}
static BOOL plain(id v) {  // what a property list can keep
  if ([v isKindOfClass:NSDictionary.class]) {
    for (id k in v) if (!plain(v[k])) return NO;
    return YES;
  }
  if ([v isKindOfClass:NSArray.class]) {
    for (id one in v) if (!plain(one)) return NO;
    return YES;
  }
  return [v isKindOfClass:NSString.class] || [v isKindOfClass:NSNumber.class];
}
// {"leaderboards": {"ID": {"title", "best": "low", "decimals", "suffix", "time", "every", "from", …}}, "sets", "achievements", "activities", "challenges"}
static NSString *define(const char *json) {
  NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:strlen(json)] options:0 error:NULL];
  NSDictionary *kinds = @{@"leaderboards" : @"boards", @"sets" : @"sets", @"achievements" : @"awards", @"activities" : @"activities", @"challenges" : @"challenges"};
  if (![d isKindOfClass:NSDictionary.class] || !plain(d)) return @"error: gamecenter define {\"leaderboards\": {\"ID\": {\"title\": …}}, \"achievements\": …}, without null";
  for (NSString *k in d) {
    if (!kinds[k] || ![d[k] isKindOfClass:NSDictionary.class]) return [NSString stringWithFormat:@"error: %@ is none of %@, or no object", k, [kinds.allKeys componentsJoinedByString:@", "]];
    for (NSString *i in d[k]) if (![d[k][i] isKindOfClass:NSDictionary.class]) return [NSString stringWithFormat:@"error: %@ is no object", i];
  }
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
    for (NSString *k in d) {
      NSMutableDictionary *kept = ApxGKDictionary(all, kinds[k]);
      for (NSString *i in [[d[k] allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        NSMutableDictionary *one = [d[k][i] mutableCopy];
        if (!one[@"place"]) one[@"place"] = kept[i][@"place"] ?: @(kept.count);
        kept[i] = one;
      }
    }
  });
  return @"ok";
}
static NSString *run(NSArray<NSString *> *w, const char *raw) {
  static NSString *const usage = @"error: gamecenter status|signin NAME|signout|friend add|remove NAME|define JSON|score BOARD NAME SCORE [CONTEXT]|scores BOARD|achievements|saves|save NAME TEXT|"
                                   "restrict underage|multiplayer|communication on|off|challenge NAME BOARD [SCORE]|invite NAME|match …|turn …";
  NSString *verb = w.firstObject.lowercaseString ?: @"status";
  NSArray<NSString *> *more = w.count > 1 ? [w subarrayWithRange:NSMakeRange(1, w.count - 1)] : @[];
  NSString *rest = [more componentsJoinedByString:@" "];
  GKLocalPlayer *me = GKLocalPlayer.localPlayer;
  if ([verb isEqual:@"status"]) {
    NSString *key = ApxGKMe();
    if (!key) return @"signed out";
    __block NSString *name;
    ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { name = all[@"players"][key]; });
    return [NSString stringWithFormat:@"%@ (%@)%@, %lu friends", name, key, me.authenticated ? @"" : @", the app has not asked", (unsigned long)ApxGKFriends().count];
  }
  if ([verb isEqual:@"signin"] && rest.length) {
    ApxGKSign(rest);
    return @"ok";
  }
  if ([verb isEqual:@"signout"]) {
    ApxGKSign(nil);
    return @"ok";
  }
  if ([verb isEqual:@"define"]) return define(raw);
  if (!ApxGKMe()) return @"error: nobody is signed in: gamecenter signin NAME";
  if ([verb isEqual:@"turn"]) return ApxGKTurnCommand(more);
  if ([verb isEqual:@"match"]) return ApxGKMatchCommand(more);
  if ([verb isEqual:@"invite"] && rest.length) return ApxGKInviteCommand(rest);
  if ([verb isEqual:@"challenge"] && more.count >= 2) return ApxGKChallenge(more[0], more[1], more.count > 2 ? more[2] : nil, nil);
  if ([verb isEqual:@"friend"] && more.count >= 2) {
    GKPlayer *p = ApxGKNamed([[more subarrayWithRange:NSMakeRange(1, more.count - 1)] componentsJoinedByString:@" "]);
    BOOL adds = [more[0] isEqual:@"add"];
    if (p == me || (!adds && ![more[0] isEqual:@"remove"])) return usage;
    ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
      NSMutableArray *friends = ApxGKArray(mine, @"friends");
      NSString *key = p->_key;
      [friends removeObject:key];
      if (adds) [friends addObject:key];
    });
    return @"ok";
  }
  if ([verb isEqual:@"score"] && (more.count == 3 || more.count == 4)) {
    long score, context = 0;
    if (!ApxInteger(more[2], LONG_MIN, LONG_MAX, &score) || (more.count == 4 && !ApxInteger(more[3], 0, LONG_MAX, &context))) return @"error: gamecenter score BOARD NAME SCORE [CONTEXT], whole numbers";
    ApxGKNamed(more[1]);  // keeps the name; the player has no identifier yet when it is the local one and the game has not asked
    ApxGKScore(more[0], ApxGKKey(more[1]), score, (NSUInteger)context);
    return @"ok";
  }
  if ([verb isEqual:@"scores"] && more.count == 1) {
    NSMutableArray *lines = [NSMutableArray array];
    for (GKLeaderboardEntry *e in [[GKLeaderboard _apxOf:more[0]] _apxEntries:GKLeaderboardTimeScopeAllTime friends:NO])
      [lines addObject:[NSString stringWithFormat:@"%ld %@ %ld", (long)e.rank, e.player.alias, (long)e.score]];
    return lines.count ? [lines componentsJoinedByString:@"; "] : @"no scores";
  }
  if ([verb isEqual:@"achievements"]) {
    NSMutableArray *lines = [NSMutableArray array];
    for (GKAchievement *a in [GKAchievement _apxAll]) [lines addObject:[NSString stringWithFormat:@"%@ %g", a.identifier, a.percentComplete]];
    return lines.count ? [lines componentsJoinedByString:@"; "] : @"no achievements";
  }
  if ([verb isEqual:@"saves"]) {
    NSMutableArray *lines = [NSMutableArray array];
    for (GKSavedGame *s in ApxGKSaves(nil)) [lines addObject:[NSString stringWithFormat:@"%@ of %@", s.name, s.deviceName]];
    return lines.count ? [lines componentsJoinedByString:@"; "] : @"no saved games";
  }
  if ([verb isEqual:@"save"] && more.count >= 2) {
    ApxGKSaveElsewhere(more[0], ApxGKBytes([[more subarrayWithRange:NSMakeRange(1, more.count - 1)] componentsJoinedByString:@" "]));
    return @"ok";
  }
  if ([verb isEqual:@"restrict"] && more.count == 2 && [@[ @"underage", @"multiplayer", @"communication" ] containsObject:more[0]]) {
    ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) { mine[more[0]] = @([more[1] isEqual:@"on"]); });
    return @"ok";
  }
  return usage;
}
// Of `gamecenter`. `raw` is what follows the first word after it, for JSON. The caller frees the answer.
char *ApxGameCenterCommand(int argc, char **argv, const char *raw) {
  NSMutableArray *words = [NSMutableArray array];
  for (int i = 1; i < argc; i++) [words addObject:@(argv[i]) ?: @""];
  return strdup(run(words, raw).UTF8String);
}
