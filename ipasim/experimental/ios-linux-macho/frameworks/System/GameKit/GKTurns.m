// Turn-based matches: kept with the player's account, the others' turns are taken by `gamecenter turn`. A match is a dictionary: id, group, created, status,
// data, message, parts (who sits where: player, status, outcome, last, timeout), now (whose turn, -1 for nobody), next (who comes after when the time is up),
// and exchanges (id, from, to, data, message, sent, timeout, status, completed, replies).
#import "GK_Private.h"

NSTimeInterval GKTurnTimeoutDefault = 7 * 86400, GKTurnTimeoutNone = 0, GKExchangeTimeoutDefault = 86400, GKExchangeTimeoutNone = 0;  // UNDOCUMENTED: that none is 0
enum { kMostData = 64 << 10, kMostExchange = 1 << 10, kMostExchanges = 30 };  // UNDOCUMENTED: the three limits

@interface GKTurnBasedParticipant () {
 @public
  NSUInteger _place;
  NSString *_match;
}
@end
@interface GKTurnBasedMatch ()
+ (GKTurnBasedMatch *)_apxLoad:(NSString *)identifier data:(BOOL)data;  // nil when there is none
@end
static NSString *localized(NSString *key, NSArray *arguments) {
  NSString *s = [NSBundle.mainBundle localizedStringForKey:key ?: @"" value:nil table:nil];
  // Only %@ and %1$@ take part: anything else in a text from outside would read what is not there.
  NSMutableString *out = [NSMutableString string];
  NSUInteger next = 0;
  NSRegularExpression *r = [NSRegularExpression regularExpressionWithPattern:@"%(?:(\\d{1,2})\\$)?@|%%" options:0 error:NULL];
  __block NSUInteger at = 0;
  for (NSTextCheckingResult *m in [r matchesInString:s options:0 range:NSMakeRange(0, s.length)]) {
    [out appendString:[s substringWithRange:NSMakeRange(at, m.range.location - at)]];
    at = NSMaxRange(m.range);
    if (m.range.length == 2 && [s characterAtIndex:m.range.location + 1] == '%') {
      [out appendString:@"%"];
      continue;
    }
    NSUInteger i = [m rangeAtIndex:1].length ? (NSUInteger)[s substringWithRange:[m rangeAtIndex:1]].integerValue - 1 : next++;
    if (i < arguments.count) [out appendString:[arguments[i] description]];
  }
  [out appendString:[s substringFromIndex:at]];
  return out;
}

// ---- The kept matches. `change` gets one and its error is the call's; the match is not written when it gives one. ----
static BOOL plays(NSDictionary *part) {
  NSInteger s = [part[@"status"] integerValue];
  return s != GKTurnBasedParticipantStatusDone && s != GKTurnBasedParticipantStatusDeclined;
}
static void pass(NSMutableDictionary *m, NSArray<NSNumber *> *order, double timeout) {  // the turn goes to the first of them who is still in the match
  NSArray *parts = m[@"parts"];
  NSMutableArray *left = [order mutableCopy];
  while (left.count && !plays(parts[[left[0] unsignedIntegerValue]])) [left removeObjectAtIndex:0];
  for (NSMutableDictionary *p in parts) [p removeObjectForKey:@"timeout"];
  m[@"now"] = left.count ? left[0] : @-1;
  if (!left.count) return;
  if (timeout > 0) parts[[left[0] unsignedIntegerValue]][@"timeout"] = [NSDate dateWithTimeIntervalSinceNow:MIN(timeout, 90 * 86400)];
  m[@"each"] = @(timeout);
  [left removeObjectAtIndex:0];
  m[@"next"] = left;
}
static void finish(NSMutableDictionary *m) {
  m[@"status"] = @(GKTurnBasedMatchStatusEnded);
  m[@"now"] = @-1;
  for (NSMutableDictionary *p in m[@"parts"]) {
    p[@"status"] = @(GKTurnBasedParticipantStatusDone);
    [p removeObjectForKey:@"timeout"];
  }
}
static void slots(NSMutableDictionary *m) {  // open, or still with seats that nobody has taken
  if ([m[@"status"] integerValue] == GKTurnBasedMatchStatusEnded) return;
  BOOL empty = NO;
  for (NSDictionary *p in m[@"parts"]) empty |= [p[@"status"] integerValue] == GKTurnBasedParticipantStatusMatching;
  m[@"status"] = @(empty ? GKTurnBasedMatchStatusMatching : GKTurnBasedMatchStatusOpen);
}
static void late(NSMutableDictionary *m) {  // whose time is up loses the turn to the next, and the last one the match
  for (int guard = 0; guard < 16; guard++) {
    NSInteger now = [m[@"now"] integerValue];
    if (now < 0) return;
    NSMutableDictionary *p = m[@"parts"][(NSUInteger)now];
    if (!p[@"timeout"] || [p[@"timeout"] timeIntervalSinceNow] > 0) return;
    if ([m[@"next"] count]) {
      pass(m, m[@"next"], [m[@"each"] doubleValue]);
    } else {
      p[@"outcome"] = @(GKTurnBasedMatchOutcomeTimeExpired);
      finish(m);
    }
  }
}
static void expire(NSMutableDictionary *m) {
  late(m);
  for (NSMutableDictionary *x in m[@"exchanges"])
    if ([x[@"status"] integerValue] == GKTurnBasedExchangeStatusActive && x[@"timeout"] && [x[@"timeout"] timeIntervalSinceNow] <= 0) {
      x[@"status"] = @(GKTurnBasedExchangeStatusComplete);  // with the answers that there are
      x[@"completed"] = NSDate.date;
    }
}
static NSError *change(NSString *identifier, NSError *(^block)(NSMutableDictionary *m)) {
  __block NSError *error = ApxGKError(GKErrorTurnBasedInvalidState);  // there is no such match
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
    NSMutableArray *matches = ApxGKArray(mine, @"matches");
    for (NSUInteger i = 0; i < matches.count; i++) if ([matches[i][@"id"] isEqual:identifier]) {
      NSData *before = [NSPropertyListSerialization dataWithPropertyList:matches[i] format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
      expire(matches[i]);
      error = block(matches[i]);
      if (error) matches[i] = [NSPropertyListSerialization propertyListWithData:before options:NSPropertyListMutableContainers format:NULL error:NULL];
      else slots(matches[i]);
      return;
    }
  });
  return error;
}
static NSInteger placeOf(NSDictionary *m, NSString *player) {
  NSArray *parts = m[@"parts"];
  for (NSUInteger i = 0; i < parts.count; i++) if ([parts[i][@"player"] isEqual:player ?: @""] && [player length]) return (NSInteger)i;
  return -1;
}
static NSMutableDictionary *seat(NSString *player, GKTurnBasedParticipantStatus status) { return [@{@"player" : player ?: @"", @"status" : @(status), @"outcome" : @0} mutableCopy]; }
static NSMutableDictionary *newMatch(NSArray *parts, NSUInteger group) {
  NSMutableArray *order = [NSMutableArray array];
  for (NSUInteger i = 1; i < parts.count; i++) [order addObject:@(i)];
  NSMutableDictionary *m = [@{@"id" : NSUUID.UUID.UUIDString, @"group" : @(group), @"created" : NSDate.date, @"status" : @(GKTurnBasedMatchStatusOpen), @"data" : NSData.data,
                              @"parts" : [parts mutableCopy], @"now" : @0, @"next" : order, @"exchanges" : [NSMutableArray array]} mutableCopy];
  slots(m);
  return m;
}

// ---- What the app sees: a copy of the moment, that its own calls bring up to date ----
@implementation GKTurnBasedParticipant
@synthesize player = _player, lastTurnDate = _lastTurnDate, status = _status, timeoutDate = _timeoutDate;
- (NSString *)playerID { return _player.gamePlayerID; }
+ (GKTurnBasedParticipant *)_apxOf:(NSDictionary *)p place:(NSUInteger)place in:(NSString *)match {
  GKTurnBasedParticipant *one = [self new];
  [one _apxTake:p];
  one->_place = place;
  one->_match = match;
  return one;
}
- (void)_apxTake:(NSDictionary *)p {
  if (![_player.gamePlayerID isEqual:p[@"player"]]) _player = [p[@"player"] length] ? ApxGKPerson(p[@"player"]) : nil;
  _status = (GKTurnBasedParticipantStatus)[p[@"status"] integerValue];
  if ([p[@"outcome"] integerValue]) _matchOutcome = (GKTurnBasedMatchOutcome)[p[@"outcome"] integerValue];  // what the game has set stays until then
  _lastTurnDate = p[@"last"];
  _timeoutDate = p[@"timeout"];
}
- (BOOL)isEqual:(id)o { return [o isKindOfClass:GKTurnBasedParticipant.class] && ((GKTurnBasedParticipant *)o)->_place == _place && [((GKTurnBasedParticipant *)o)->_match isEqual:_match]; }
- (NSUInteger)hash { return _match.hash + _place; }
- (NSString *)description { return [NSString stringWithFormat:@"<GKTurnBasedParticipant %p> %@ status %ld outcome %ld", self, _player.alias, (long)_status, (long)_matchOutcome]; }
@end

@implementation GKTurnBasedExchangeReply
@synthesize recipient = _recipient, message = _message, data = _data, replyDate = _replyDate;
+ (GKTurnBasedExchangeReply *)_apxOf:(NSDictionary *)r in:(NSArray<GKTurnBasedParticipant *> *)people {
  GKTurnBasedExchangeReply *one = [self new];
  one->_recipient = people[[r[@"from"] unsignedIntegerValue]];
  one->_message = r[@"message"];
  one->_data = r[@"data"];
  one->_replyDate = r[@"date"];
  return one;
}
@end
@implementation GKTurnBasedExchange {
 @public
  NSString *_match;
}
@synthesize exchangeID = _exchangeID, sender = _sender, recipients = _recipients, status = _status, message = _message, data = _data, sendDate = _sendDate, timeoutDate = _timeoutDate,
            completionDate = _completionDate, replies = _replies;
+ (GKTurnBasedExchange *)_apxOf:(NSDictionary *)x match:(NSString *)match in:(NSArray<GKTurnBasedParticipant *> *)people {
  GKTurnBasedExchange *one = [self new];
  one->_match = match;
  one->_exchangeID = x[@"id"];
  one->_sender = people[[x[@"from"] unsignedIntegerValue]];
  NSMutableArray *to = [NSMutableArray array], *replies = [NSMutableArray array];
  for (NSNumber *i in x[@"to"]) [to addObject:people[i.unsignedIntegerValue]];
  for (NSDictionary *r in x[@"replies"]) [replies addObject:[GKTurnBasedExchangeReply _apxOf:r in:people]];
  one->_recipients = to;
  one->_replies = replies;
  one->_status = (GKTurnBasedExchangeStatus)[x[@"status"] integerValue];
  one->_message = x[@"message"];
  one->_data = x[@"data"];
  one->_sendDate = x[@"sent"];
  one->_timeoutDate = x[@"timeout"];
  one->_completionDate = x[@"completed"];
  return one;
}
static NSMutableDictionary *exchangeOf(NSDictionary *m, NSString *identifier) {
  for (NSMutableDictionary *x in m[@"exchanges"]) if ([x[@"id"] isEqual:identifier]) return x;
  return nil;
}
static NSError *reply(NSMutableDictionary *m, NSString *exchange, NSInteger from, NSString *message, NSData *data, BOOL *complete) {
  NSMutableDictionary *x = exchangeOf(m, exchange);
  if (!x || [x[@"status"] integerValue] != GKTurnBasedExchangeStatusActive) return ApxGKError(GKErrorTurnBasedInvalidState);
  if (from < 0 || ![x[@"to"] containsObject:@(from)] || [[x[@"replies"] valueForKey:@"from"] containsObject:@(from)]) return ApxGKError(GKErrorTurnBasedInvalidParticipant);
  if (data.length > kMostExchange) return ApxGKError(GKErrorTurnBasedMatchDataTooLarge);
  [x[@"replies"] addObject:[@{@"from" : @(from), @"message" : message ?: @"", @"data" : data ?: NSData.data, @"date" : NSDate.date} mutableCopy]];
  *complete = [x[@"replies"] count] == [x[@"to"] count];
  if (*complete) x[@"status"] = @(GKTurnBasedExchangeStatusComplete), x[@"completed"] = NSDate.date;
  return nil;
}
// The sender and whose turn it is hear of a complete exchange: the local player is told when they are one of the two.
static void tellComplete(NSString *match, NSString *exchange) {
  GKTurnBasedMatch *m = [GKTurnBasedMatch _apxLoad:match data:YES];
  NSString *me = ApxGKMe();
  for (GKTurnBasedExchange *x in m.exchanges) if ([x.exchangeID isEqual:exchange] && ([x.sender.player.gamePlayerID isEqual:me] || [m.currentParticipant.player.gamePlayerID isEqual:me]))
    ApxGKTell(@selector(player:receivedExchangeReplies:forCompletedExchange:forMatch:), ^(id l) { [l player:GKLocalPlayer.localPlayer receivedExchangeReplies:x.replies forCompletedExchange:x forMatch:m]; });
}
- (void)replyWithLocalizableMessageKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments data:(NSData *)data completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  NSString *me = ApxGKMe(), *text = localized(key, arguments), *match = _match, *mine = _exchangeID;
  __block BOOL complete = NO;
  NSError *e = change(match, ^NSError *(NSMutableDictionary *m) { return reply(m, mine, placeOf(m, me), text, data, &complete); });
  if (complete) tellComplete(match, mine);
  if (done) ApxOnMain(^{ done(e); });
}
- (void)cancelWithLocalizableMessageKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  NSString *me = ApxGKMe(), *mine = _exchangeID;
  NSError *e = change(_match, ^NSError *(NSMutableDictionary *m) {
    NSMutableDictionary *x = exchangeOf(m, mine);
    if (!x || [x[@"status"] integerValue] != GKTurnBasedExchangeStatusActive) return ApxGKError(GKErrorTurnBasedInvalidState);
    if ([x[@"from"] integerValue] != placeOf(m, me)) return ApxGKError(GKErrorTurnBasedInvalidParticipant);
    x[@"status"] = @(GKTurnBasedExchangeStatusCanceled);
    return nil;
  });
  if (!e) _status = GKTurnBasedExchangeStatusCanceled;
  if (done) ApxOnMain(^{ done(e); });
}
@end

@implementation GKTurnBasedMatch
@synthesize matchID = _matchID, creationDate = _creationDate, participants = _participants, status = _status, currentParticipant = _currentParticipant, matchData = _matchData, message = _message,
            exchanges = _exchanges;
- (void)_apxTake:(NSDictionary *)m data:(BOOL)data {
  _matchID = m[@"id"];
  _creationDate = m[@"created"];
  _status = (GKTurnBasedMatchStatus)[m[@"status"] integerValue];
  _message = m[@"message"];
  if (data) _matchData = m[@"data"];
  NSArray *parts = m[@"parts"];
  if (_participants.count == parts.count) {  // the same objects, as games compare them
    [_participants enumerateObjectsUsingBlock:^(GKTurnBasedParticipant *p, NSUInteger i, BOOL *stop) { [p _apxTake:parts[i]]; }];
  } else {
    NSMutableArray *people = [NSMutableArray array];
    for (NSDictionary *p in parts) [people addObject:[GKTurnBasedParticipant _apxOf:p place:people.count in:_matchID]];
    _participants = people;
  }
  NSInteger now = [m[@"now"] integerValue];
  _currentParticipant = now >= 0 ? _participants[(NSUInteger)now] : nil;
  NSMutableArray *list = [NSMutableArray array];
  for (NSDictionary *x in m[@"exchanges"]) {
    NSInteger s = [x[@"status"] integerValue];
    if (s == GKTurnBasedExchangeStatusActive || s == GKTurnBasedExchangeStatusComplete) [list addObject:[GKTurnBasedExchange _apxOf:x match:_matchID in:_participants]];
  }
  _exchanges = list;
}
static NSDictionary *copyOf(NSString *identifier) {
  __block NSDictionary *found;
  change(identifier, ^NSError *(NSMutableDictionary *m) {  // a write, as the time may have changed it
    found = [NSPropertyListSerialization propertyListWithData:[NSPropertyListSerialization dataWithPropertyList:m format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL] options:0 format:NULL error:NULL];
    return nil;
  });
  return found;
}
+ (GKTurnBasedMatch *)_apxLoad:(NSString *)identifier data:(BOOL)data {
  NSDictionary *d = copyOf(identifier);
  if (!d) return nil;
  GKTurnBasedMatch *m = [self new];
  [m _apxTake:d data:data];
  return m;
}
- (NSUInteger)matchDataMaximumSize { return kMostData; }
- (NSUInteger)exchangeDataMaximumSize { return kMostExchange; }
- (NSUInteger)exchangeMaxInitiatedExchangesPerPlayer { return kMostExchanges; }
- (NSArray<GKTurnBasedExchange *> *)activeExchanges {
  NSString *me = ApxGKMe();
  return [_exchanges filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(GKTurnBasedExchange *x, NSDictionary *b) {
    return x.status == GKTurnBasedExchangeStatusActive && [[x.recipients valueForKeyPath:@"player.gamePlayerID"] containsObject:me] &&
           ![[x.replies valueForKeyPath:@"recipient.player.gamePlayerID"] containsObject:me];
  }]];
}
- (NSArray<GKTurnBasedExchange *> *)completedExchanges {
  if (![_currentParticipant.player.gamePlayerID isEqual:ApxGKMe()]) return nil;
  return [_exchanges filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(GKTurnBasedExchange *x, NSDictionary *b) { return x.status == GKTurnBasedExchangeStatusComplete; }]];
}
- (void)setLocalizableMessageWithKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments { _message = localized(key, arguments); }

NSArray<GKTurnBasedMatch *> *ApxGKTurnMatches(void) {
  __block NSArray *keys;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { keys = [mine[@"matches"] valueForKey:@"id"]; });
  NSMutableArray *list = [NSMutableArray array];
  for (NSString *k in keys) {
    GKTurnBasedMatch *m = [GKTurnBasedMatch _apxLoad:k data:NO];
    if (m) [list addObject:m];
  }
  return list;
}
+ (void)loadMatchesWithCompletionHandler:(void (^)(NSArray<GKTurnBasedMatch *> *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  ApxOnMain(^{ done(ApxGKTurnMatches(), nil); });
}
+ (void)loadMatchWithID:(NSString *)identifier withCompletionHandler:(void (^)(GKTurnBasedMatch *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  GKTurnBasedMatch *m = [self _apxLoad:identifier data:NO];
  ApxOnMain(^{ done(m, m ? nil : ApxGKError(GKErrorInvalidParameter)); });
}
static GKTurnBasedMatch *add(NSMutableDictionary *m) {
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) { [ApxGKArray(mine, @"matches") addObject:m]; });
  return [GKTurnBasedMatch _apxLoad:m[@"id"] data:YES];
}
+ (void)findMatchForRequest:(GKMatchRequest *)request withCompletionHandler:(void (^)(GKTurnBasedMatch *, NSError *))done {
  if (ApxGKRefused(^(NSError *e) { done(nil, e); })) return;
  if (ApxGKRequestError(request)) {
    apx_log([@"GKTurnBasedMatch: " stringByAppendingString:ApxGKRequestError(request)].UTF8String);
    return ApxOnMain(^{ done(nil, ApxGKError(GKErrorMatchRequestInvalid)); });
  }
  NSString *me = ApxGKMe();
  __block NSString *joined;
  if (!request.recipients.count) ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {  // one that `gamecenter turn offer` has made and that has a seat free
    for (NSMutableDictionary *m in mine[@"matches"]) {
      NSInteger now = [m[@"now"] integerValue];
      if (joined || now < 0 || [m[@"group"] unsignedIntegerValue] != request.playerGroup || placeOf(m, me) >= 0 || [m[@"parts"] count] > request.maxPlayers) continue;
      NSMutableDictionary *p = m[@"parts"][(NSUInteger)now];
      if ([p[@"status"] integerValue] != GKTurnBasedParticipantStatusMatching) continue;
      p[@"player"] = me;
      p[@"status"] = @(GKTurnBasedParticipantStatusActive);
      slots(m);
      joined = m[@"id"];
    }
  });
  GKTurnBasedMatch *match;
  if (joined) {
    match = [self _apxLoad:joined data:YES];
  } else {
    NSMutableArray *parts = [NSMutableArray arrayWithObject:seat(me, GKTurnBasedParticipantStatusActive)];
    for (GKPlayer *p in request.recipients) if (parts.count < request.maxPlayers) [parts addObject:seat(p.gamePlayerID, GKTurnBasedParticipantStatusInvited)];
    while (parts.count < request.maxPlayers) [parts addObject:seat(nil, GKTurnBasedParticipantStatusMatching)];
    match = add(newMatch(parts, request.playerGroup));
  }
  ApxOnMain(^{ done(match, nil); });
}
- (void)rematchWithCompletionHandler:(void (^)(GKTurnBasedMatch *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil)) return;
  NSString *me = ApxGKMe();
  GKTurnBasedMatch *match;
  if (_status == GKTurnBasedMatchStatusEnded) {  // UNDOCUMENTED: that only one that has ended can be played again
    NSMutableArray *parts = [NSMutableArray arrayWithObject:seat(me, GKTurnBasedParticipantStatusActive)];
    for (GKTurnBasedParticipant *p in _participants)
      if (![p.player.gamePlayerID isEqual:me]) [parts addObject:seat(p.player.gamePlayerID, p.player ? GKTurnBasedParticipantStatusInvited : GKTurnBasedParticipantStatusMatching)];
    match = add(newMatch(parts, 0));
  }
  if (done) ApxOnMain(^{ done(match, match ? nil : ApxGKError(GKErrorTurnBasedInvalidState)); });
}
- (NSError *)_apxChange:(NSError *(^)(NSMutableDictionary *m, NSInteger me))block {
  NSString *me = ApxGKMe();
  NSError *e = change(_matchID, ^NSError *(NSMutableDictionary *m) {
    NSInteger place = placeOf(m, me);
    return place < 0 ? ApxGKError(GKErrorTurnBasedInvalidParticipant) : block(m, place);
  });
  NSDictionary *now = e ? nil : copyOf(_matchID);
  if (now) [self _apxTake:now data:_matchData != nil];
  return e;
}
- (NSError *)_apxInTurn:(NSData *)data then:(NSError *(^)(NSMutableDictionary *m, NSMutableDictionary *own))block {  // what only the current participant may do
  NSString *message = _message;
  NSData *copy = [data copy];
  return [self _apxChange:^NSError *(NSMutableDictionary *m, NSInteger me) {
    if ([m[@"status"] integerValue] == GKTurnBasedMatchStatusEnded) return ApxGKError(GKErrorTurnBasedInvalidState);
    if ([m[@"now"] integerValue] != me) return ApxGKError(GKErrorTurnBasedInvalidTurn);
    if (!copy) return ApxGKError(GKErrorInvalidParameter);
    if (copy.length > kMostData) return ApxGKError(GKErrorTurnBasedMatchDataTooLarge);
    m[@"data"] = copy;
    if (message) m[@"message"] = message;
    return block(m, m[@"parts"][(NSUInteger)me]);
  }];
}
- (NSArray<NSNumber *> *)_apxOrder:(NSArray<GKTurnBasedParticipant *> *)people {  // nil when one of them is not in this match
  NSMutableArray *order = [NSMutableArray array];
  for (GKTurnBasedParticipant *p in people) {
    if (![p isKindOfClass:GKTurnBasedParticipant.class] || ![p->_match isEqual:_matchID] || p->_place >= _participants.count) return nil;
    [order addObject:@(p->_place)];
  }
  return order.count ? order : nil;
}
static void answer(void (^done)(NSError *), NSError *e) { if (done) ApxOnMain(^{ done(e); }); }
- (void)acceptInviteWithCompletionHandler:(void (^)(GKTurnBasedMatch *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil)) return;
  NSError *e = [self _apxChange:^NSError *(NSMutableDictionary *m, NSInteger me) {
    NSMutableDictionary *p = m[@"parts"][(NSUInteger)me];
    if ([p[@"status"] integerValue] != GKTurnBasedParticipantStatusInvited) return ApxGKError(GKErrorTurnBasedInvalidState);
    p[@"status"] = @(GKTurnBasedParticipantStatusActive);
    return nil;
  }];
  if (done) ApxOnMain(^{ done(e ? nil : self, e); });
}
static NSError *decline(NSMutableDictionary *m, NSInteger who) {
  NSMutableDictionary *p = m[@"parts"][(NSUInteger)who];
  if ([p[@"status"] integerValue] != GKTurnBasedParticipantStatusInvited) return ApxGKError(GKErrorTurnBasedInvalidState);
  finish(m);  // "automatically terminating the match"
  p[@"status"] = @(GKTurnBasedParticipantStatusDeclined);
  return nil;
}
- (void)declineInviteWithCompletionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  answer(done, [self _apxChange:^NSError *(NSMutableDictionary *m, NSInteger me) { return decline(m, me); }]);
}
- (void)removeWithCompletionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  NSString *me = ApxGKMe(), *which = _matchID;
  __block NSError *e = ApxGKError(GKErrorTurnBasedInvalidState);  // UNDOCUMENTED: while the player still takes part
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
    NSMutableArray *kept = ApxGKArray(mine, @"matches");
    for (NSUInteger i = 0; i < kept.count; i++) if ([kept[i][@"id"] isEqual:which]) {
      NSInteger place = placeOf(kept[i], me);
      if (place >= 0 && plays(kept[i][@"parts"][(NSUInteger)place])) return;
      [kept removeObjectAtIndex:i];
      e = nil;
      return;
    }
  });
  answer(done, e);
}
- (void)loadMatchDataWithCompletionHandler:(void (^)(NSData *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil)) return;
  NSDictionary *now = copyOf(_matchID);
  ApxOnMain(^{
    if (now) [self _apxTake:now data:YES];
    if (done) done(now ? self->_matchData : nil, now ? nil : ApxGKError(GKErrorTurnBasedInvalidState));
  });
}
- (void)endTurnWithNextParticipants:(NSArray<GKTurnBasedParticipant *> *)next turnTimeout:(NSTimeInterval)timeout matchData:(NSData *)data completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  NSArray *order = [self _apxOrder:next];
  answer(done, [self _apxInTurn:data then:^NSError *(NSMutableDictionary *m, NSMutableDictionary *own) {
    if (!order) return ApxGKError(GKErrorTurnBasedInvalidParticipant);
    own[@"last"] = NSDate.date;
    pass(m, order, timeout);
    return [m[@"now"] integerValue] < 0 ? ApxGKError(GKErrorTurnBasedInvalidParticipant) : nil;
  }]);
}
- (void)endTurnWithNextParticipant:(GKTurnBasedParticipant *)next matchData:(NSData *)data completionHandler:(void (^)(NSError *))done {
  [self endTurnWithNextParticipants:next ? @[ next ] : @[] turnTimeout:GKTurnTimeoutNone matchData:data completionHandler:done];
}
- (void)participantQuitInTurnWithOutcome:(GKTurnBasedMatchOutcome)outcome nextParticipants:(NSArray<GKTurnBasedParticipant *> *)next turnTimeout:(NSTimeInterval)timeout matchData:(NSData *)data
                       completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  NSArray *order = [self _apxOrder:next];
  answer(done, [self _apxInTurn:data then:^NSError *(NSMutableDictionary *m, NSMutableDictionary *own) {
    if (outcome == GKTurnBasedMatchOutcomeNone) return ApxGKError(GKErrorInvalidParameter);
    own[@"outcome"] = @(outcome);
    own[@"last"] = NSDate.date;
    own[@"status"] = @(GKTurnBasedParticipantStatusDone);
    if (!order) return ApxGKError(GKErrorTurnBasedInvalidParticipant);
    pass(m, order, timeout);
    return [m[@"now"] integerValue] < 0 ? ApxGKError(GKErrorTurnBasedInvalidParticipant) : nil;
  }]);
}
- (void)participantQuitInTurnWithOutcome:(GKTurnBasedMatchOutcome)outcome nextParticipant:(GKTurnBasedParticipant *)next matchData:(NSData *)data completionHandler:(void (^)(NSError *))done {
  [self participantQuitInTurnWithOutcome:outcome nextParticipants:next ? @[ next ] : @[] turnTimeout:GKTurnTimeoutNone matchData:data completionHandler:done];
}
- (void)participantQuitOutOfTurnWithOutcome:(GKTurnBasedMatchOutcome)outcome withCompletionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  answer(done, [self _apxChange:^NSError *(NSMutableDictionary *m, NSInteger me) {
    NSMutableDictionary *p = m[@"parts"][(NSUInteger)me];
    if ([m[@"now"] integerValue] == me) return ApxGKError(GKErrorTurnBasedInvalidTurn);
    if (!plays(p)) return ApxGKError(GKErrorTurnBasedInvalidState);
    p[@"outcome"] = @(outcome);
    p[@"status"] = @(GKTurnBasedParticipantStatusDone);
    return nil;
  }]);
}
- (void)endMatchInTurnWithMatchData:(NSData *)data completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  NSArray *outcomes = [_participants valueForKey:@"matchOutcome"];
  GKTurnBasedMatch *match = self;
  NSError *e = [self _apxInTurn:data then:^NSError *(NSMutableDictionary *m, NSMutableDictionary *own) {
    if ([outcomes containsObject:@(GKTurnBasedMatchOutcomeNone)]) return ApxGKError(GKErrorTurnBasedInvalidParticipant);  // UNDOCUMENTED: which error
    own[@"last"] = NSDate.date;
    [m[@"parts"] enumerateObjectsUsingBlock:^(NSMutableDictionary *p, NSUInteger i, BOOL *stop) { p[@"outcome"] = outcomes[i]; }];
    finish(m);
    return nil;
  }];
  answer(done, e);
  if (!e) ApxGKTell(@selector(player:matchEnded:), ^(id l) { [l player:GKLocalPlayer.localPlayer matchEnded:match]; });
}
- (void)endMatchInTurnWithMatchData:(NSData *)data leaderboardScores:(NSArray<GKLeaderboardScore *> *)scores achievements:(NSArray *)achievements completionHandler:(void (^)(NSError *))done {
  [self endMatchInTurnWithMatchData:data completionHandler:^(NSError *e) {
    if (!e) [GKScore reportLeaderboardScores:scores withEligibleChallenges:@[] withCompletionHandler:nil];
    if (!e) [GKAchievement reportAchievements:achievements withCompletionHandler:nil];
    if (done) done(e);
  }];
}
- (void)endMatchInTurnWithMatchData:(NSData *)data scores:(NSArray<GKScore *> *)scores achievements:(NSArray<GKAchievement *> *)achievements completionHandler:(void (^)(NSError *))done {
  [self endMatchInTurnWithMatchData:data completionHandler:^(NSError *e) {
    if (!e) [GKScore reportScores:scores withCompletionHandler:nil];
    if (!e) [GKAchievement reportAchievements:achievements withCompletionHandler:nil];
    if (done) done(e);
  }];
}
- (void)saveCurrentTurnWithMatchData:(NSData *)data completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  answer(done, [self _apxInTurn:data then:^NSError *(NSMutableDictionary *m, NSMutableDictionary *own) { return nil; }]);
}
- (void)saveMergedMatchData:(NSData *)data withResolvedExchanges:(NSArray<GKTurnBasedExchange *> *)exchanges completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  NSArray *which = [exchanges valueForKey:@"exchangeID"] ?: @[];
  answer(done, [self _apxInTurn:data then:^NSError *(NSMutableDictionary *m, NSMutableDictionary *own) {
    for (NSString *x in which)
      if ([exchangeOf(m, x)[@"status"] integerValue] != GKTurnBasedExchangeStatusComplete) return ApxGKError(GKErrorTurnBasedInvalidState);
    NSMutableArray *left = m[@"exchanges"];
    [left filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *x, NSDictionary *b) { return ![which containsObject:x[@"id"]]; }]];
    return nil;
  }]);
}
static NSError *send(NSMutableDictionary *m, NSInteger from, NSArray<NSNumber *> *to, NSData *data, NSString *message, double timeout, NSString *identifier) {
  if ([m[@"status"] integerValue] == GKTurnBasedMatchStatusEnded) return ApxGKError(GKErrorTurnBasedInvalidState);
  NSUInteger own = 0;
  for (NSDictionary *x in m[@"exchanges"]) own += [x[@"from"] integerValue] == from;
  if (own >= kMostExchanges) return ApxGKError(GKErrorTurnBasedTooManySessions);
  if (data.length > kMostExchange) return ApxGKError(GKErrorTurnBasedMatchDataTooLarge);
  if (!to.count || [to containsObject:@(from)]) return ApxGKError(GKErrorTurnBasedInvalidParticipant);
  for (NSNumber *i in to) if (!plays(m[@"parts"][i.unsignedIntegerValue]) || ![m[@"parts"][i.unsignedIntegerValue][@"player"] length]) return ApxGKError(GKErrorTurnBasedInvalidParticipant);
  NSMutableDictionary *x = [@{@"id" : identifier, @"from" : @(from), @"to" : to, @"data" : data ?: NSData.data, @"message" : message ?: @"", @"sent" : NSDate.date,
                              @"status" : @(GKTurnBasedExchangeStatusActive), @"replies" : [NSMutableArray array]} mutableCopy];
  if (timeout > 0) x[@"timeout"] = [NSDate dateWithTimeIntervalSinceNow:MIN(timeout, 90 * 86400)];
  [ApxGKArray(m, @"exchanges") addObject:x];
  return nil;
}
- (void)sendExchangeToParticipants:(NSArray<GKTurnBasedParticipant *> *)people data:(NSData *)data localizableMessageKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments timeout:(NSTimeInterval)timeout
                 completionHandler:(void (^)(GKTurnBasedExchange *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil)) return;
  NSArray *to = [self _apxOrder:people];
  NSString *text = localized(key, arguments), *identifier = NSUUID.UUID.UUIDString;
  NSError *e = [self _apxChange:^NSError *(NSMutableDictionary *m, NSInteger me) { return send(m, me, to, [data copy], text, timeout, identifier); }];
  GKTurnBasedExchange *sent;
  for (GKTurnBasedExchange *x in _exchanges) if ([x.exchangeID isEqual:identifier]) sent = x;
  if (done) ApxOnMain(^{ done(sent, e); });
}
- (void)sendReminderToParticipants:(NSArray<GKTurnBasedParticipant *> *)people localizableMessageKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  answer(done, [self _apxOrder:people] ? nil : ApxGKError(GKErrorTurnBasedInvalidParticipant));  // the others see it nowhere, and `turn list` shows whose turn it is
}
- (NSString *)description { return [NSString stringWithFormat:@"<GKTurnBasedMatch %p> %@ status %ld, turn of %@", self, _matchID, (long)_status, _currentParticipant.player.alias]; }
@end

// ---- What the others do ----
static void turnEvent(NSString *identifier, BOOL active) {
  GKTurnBasedMatch *m = [GKTurnBasedMatch _apxLoad:identifier data:YES];
  if (!m) return;
  GKLocalPlayer *me = GKLocalPlayer.localPlayer;
  if (m.status == GKTurnBasedMatchStatusEnded) ApxGKTell(@selector(player:matchEnded:), ^(id l) { [l player:me matchEnded:m]; });
  else ApxGKTell(@selector(player:receivedTurnEventForMatch:didBecomeActive:), ^(id l) { [l player:me receivedTurnEventForMatch:m didBecomeActive:active]; });
}
static NSArray *outcomeNames(void) { return @[ @"none", @"quit", @"won", @"lost", @"tied", @"expired", @"first", @"second", @"third", @"fourth" ]; }
static NSArray *statusNames(void) { return @[ @"unknown", @"invited", @"declined", @"matching", @"active", @"done" ]; }
static NSString *named(id list, NSInteger i) { return i >= 0 && i < (NSInteger)[list count] ? list[(NSUInteger)i] : @(i).stringValue; }
static NSString *failed(NSError *e) { return e ? [NSString stringWithFormat:@"error: %@ (%ld)", e.localizedDescription, (long)e.code] : @"ok"; }
static NSInteger person(NSDictionary *m, NSString *name) { return placeOf(m, ApxGKKey(name)); }

NSString *ApxGKTurnCommand(NSArray<NSString *> *w) {
  static NSString *const usage = @"error: gamecenter turn list|invite NAME [TEXT]|offer NAME [TEXT]|play MATCH TEXT [NAME]|join MATCH NAME|save MATCH TEXT|quit MATCH NAME [OUTCOME]|end MATCH NAME=OUTCOME…|"
                                   "decline MATCH NAME|remind MATCH|open MATCH|want-quit MATCH|exchange MATCH NAME TEXT|reply MATCH NAME TEXT|cancel-exchange MATCH; MATCH is its place in the list, TEXT also hex:…";
  NSString *verb = w.firstObject.lowercaseString ?: @"list";
  NSArray<GKTurnBasedMatch *> *all = ApxGKTurnMatches();
  if ([verb isEqual:@"list"]) {
    NSMutableArray *lines = [NSMutableArray array];
    unsigned long n = 0;
    for (GKTurnBasedMatch *m in all) {
      NSDictionary *d = copyOf(m.matchID);
      NSMutableArray *people = [NSMutableArray array];
      for (GKTurnBasedParticipant *p in m.participants)
        [people addObject:[NSString stringWithFormat:@"%@%@:%@%@", p == m.currentParticipant ? @"*" : @"", p.player.alias ?: @"?", named(statusNames(), p.status), p.matchOutcome ? [@"/" stringByAppendingString:named(outcomeNames(), p.matchOutcome)] : @""]];
      [lines addObject:[NSString stringWithFormat:@"%lu %@ %@ data %@%@", ++n, named(@[ @"unknown", @"open", @"ended", @"matching" ], m.status), [people componentsJoinedByString:@" "],
                                                  ApxGKShown(d[@"data"]), [d[@"message"] length] ? [@" message " stringByAppendingString:d[@"message"]] : @""]];
      for (GKTurnBasedExchange *x in m.exchanges)
        [lines addObject:[NSString stringWithFormat:@"exchange of %@ %@ %@", x.sender.player.alias, x.status == GKTurnBasedExchangeStatusActive ? @"active" : @"complete", ApxGKShown(x.data)]];
    }
    return lines.count ? [lines componentsJoinedByString:@"; "] : @"no matches";
  }
  NSString *me = ApxGKMe();
  NSString *(^rest)(NSUInteger) = ^(NSUInteger from) { return w.count > from ? [[w subarrayWithRange:NSMakeRange(from, w.count - from)] componentsJoinedByString:@" "] : @""; };
  if (([verb isEqual:@"invite"] || [verb isEqual:@"offer"]) && w.count > 1) {  // who begins has played, and it is the local player's turn, or that of who joins
    BOOL invite = [verb isEqual:@"invite"];
    ApxGKNamed(w[1]);
    NSMutableDictionary *first = seat(ApxGKKey(w[1]), GKTurnBasedParticipantStatusActive);
    if ([first[@"player"] isEqual:me]) return @"error: that is the local player";
    first[@"last"] = NSDate.date;
    NSMutableDictionary *m = newMatch(@[ first, invite ? seat(me, GKTurnBasedParticipantStatusInvited) : seat(nil, GKTurnBasedParticipantStatusMatching) ], 0);
    m[@"data"] = ApxGKBytes(rest(2));
    pass(m, @[ @1 ], 0);
    ApxGKWrite(^(NSMutableDictionary *a, NSMutableDictionary *mine) { [ApxGKArray(mine, @"matches") addObject:m]; });
    if (invite) turnEvent(m[@"id"], NO);
    return @"ok";
  }
  long n;
  if (w.count < 2 || !ApxInteger(w[1], 1, (long)all.count, &n)) return w.count < 2 ? usage : @"error: there is no such match: gamecenter turn list";
  NSString *which = all[(NSUInteger)n - 1].matchID;
  if ([verb isEqual:@"open"] || [verb isEqual:@"remind"]) {
    turnEvent(which, [verb isEqual:@"open"]);
    return @"ok";
  }
  if ([verb isEqual:@"want-quit"]) {
    GKTurnBasedMatch *m = [GKTurnBasedMatch _apxLoad:which data:YES];
    ApxGKTell(@selector(player:wantsToQuitMatch:), ^(id l) { [l player:GKLocalPlayer.localPlayer wantsToQuitMatch:m]; });
    return @"ok";
  }
  if ([verb isEqual:@"play"] || [verb isEqual:@"save"]) {
    BOOL play = [verb isEqual:@"play"];
    NSString *next = play && w.count > 3 ? w[3] : nil;
    NSError *e = change(which, ^NSError *(NSMutableDictionary *m) {
      NSInteger now = [m[@"now"] integerValue];
      NSArray *parts = m[@"parts"];
      if (now < 0) return ApxGKError(GKErrorTurnBasedInvalidState);
      NSMutableDictionary *p = parts[(NSUInteger)now];
      if ([p[@"player"] isEqual:me] || ![p[@"player"] length]) return ApxGKError(GKErrorTurnBasedInvalidTurn);  // the app's own, or nobody's: join first
      p[@"status"] = @(GKTurnBasedParticipantStatusActive);
      m[@"data"] = ApxGKBytes(play ? (w.count > 2 ? w[2] : @"") : rest(2));
      if (!play) return nil;
      p[@"last"] = NSDate.date;
      NSMutableArray *order = [NSMutableArray array];
      if (next) {
        NSInteger to = person(m, next);
        if (to < 0) return ApxGKError(GKErrorTurnBasedInvalidParticipant);
        [order addObject:@(to)];
      } else {
        for (NSUInteger i = 1; i <= parts.count; i++) [order addObject:@(((NSUInteger)now + i) % parts.count)];
      }
      pass(m, order, 0);
      return [m[@"now"] integerValue] < 0 ? ApxGKError(GKErrorTurnBasedInvalidParticipant) : nil;  // nobody could go on
    });
    if (!e) turnEvent(which, NO);
    return failed(e);
  }
  if ([verb isEqual:@"join"] && w.count == 3) {
    NSString *key = ApxGKKey(w[2]);
    ApxGKNamed(w[2]);
    return failed(change(which, ^NSError *(NSMutableDictionary *m) {
      if (placeOf(m, key) >= 0) return ApxGKError(GKErrorTurnBasedInvalidParticipant);
      for (NSMutableDictionary *p in m[@"parts"]) if ([p[@"status"] integerValue] == GKTurnBasedParticipantStatusMatching) {
        p[@"player"] = key;
        p[@"status"] = @(GKTurnBasedParticipantStatusActive);
        return nil;
      }
      return ApxGKError(GKErrorTurnBasedInvalidState);
    }));
  }
  if (([verb isEqual:@"quit"] || [verb isEqual:@"decline"]) && w.count >= 3) {
    NSUInteger outcome = w.count > 3 ? [outcomeNames() indexOfObject:w[3].lowercaseString] : GKTurnBasedMatchOutcomeQuit;
    if (outcome == NSNotFound || !outcome) return [@"error: an outcome is one of " stringByAppendingString:[outcomeNames() componentsJoinedByString:@", "]];
    BOOL quits = [verb isEqual:@"quit"];
    NSError *e = change(which, ^NSError *(NSMutableDictionary *m) {
      NSInteger who = person(m, w[2]);
      if (who < 0 || [m[@"parts"][(NSUInteger)who][@"player"] isEqual:me] || !plays(m[@"parts"][(NSUInteger)who])) return ApxGKError(GKErrorTurnBasedInvalidParticipant);
      if (!quits) return decline(m, who);
      m[@"parts"][(NSUInteger)who][@"status"] = @(GKTurnBasedParticipantStatusDone);
      m[@"parts"][(NSUInteger)who][@"outcome"] = @(outcome);
      if ([m[@"now"] integerValue] != who) return nil;
      NSMutableArray *order = [NSMutableArray array];
      NSUInteger count = [m[@"parts"] count];
      for (NSUInteger i = 1; i < count; i++) [order addObject:@(((NSUInteger)who + i) % count)];
      pass(m, order, 0);
      if ([m[@"now"] integerValue] < 0) finish(m);
      return nil;
    });
    if (!e) turnEvent(which, NO);
    return failed(e);
  }
  if ([verb isEqual:@"end"] && w.count > 2) {
    NSError *e = change(which, ^NSError *(NSMutableDictionary *m) {
      if ([m[@"status"] integerValue] == GKTurnBasedMatchStatusEnded) return ApxGKError(GKErrorTurnBasedInvalidState);
      for (NSUInteger i = 2; i < w.count; i++) {
        NSArray<NSString *> *pair = [w[i] componentsSeparatedByString:@"="];
        NSUInteger outcome = pair.count == 2 ? [outcomeNames() indexOfObject:pair[1].lowercaseString] : NSNotFound;
        NSInteger who = person(m, pair[0]);
        if (outcome == NSNotFound || who < 0) return ApxGKError(GKErrorInvalidParameter);
        m[@"parts"][(NSUInteger)who][@"outcome"] = @(outcome);
      }
      finish(m);
      return nil;
    });
    if (!e) turnEvent(which, NO);
    return failed(e);
  }
  if ([verb isEqual:@"exchange"] && w.count > 3) {
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSError *e = change(which, ^NSError *(NSMutableDictionary *m) {
      NSInteger from = person(m, w[2]), to = placeOf(m, me);
      return from < 0 || to < 0 ? ApxGKError(GKErrorTurnBasedInvalidParticipant) : send(m, from, @[ @(to) ], ApxGKBytes(rest(3)), nil, 0, identifier);
    });
    GKTurnBasedMatch *m = e ? nil : [GKTurnBasedMatch _apxLoad:which data:YES];
    for (GKTurnBasedExchange *x in m.exchanges) if ([x.exchangeID isEqual:identifier])
      ApxGKTell(@selector(player:receivedExchangeRequest:forMatch:), ^(id l) { [l player:GKLocalPlayer.localPlayer receivedExchangeRequest:x forMatch:m]; });
    return failed(e);
  }
  if ([verb isEqual:@"reply"] && w.count > 3) {  // to the oldest one that waits for them
    __block NSString *exchange;
    __block BOOL complete = NO;
    NSError *e = change(which, ^NSError *(NSMutableDictionary *m) {
      NSInteger from = person(m, w[2]);
      for (NSDictionary *x in m[@"exchanges"])
        if (!exchange && [x[@"status"] integerValue] == GKTurnBasedExchangeStatusActive && [x[@"to"] containsObject:@(from)] && ![[x[@"replies"] valueForKey:@"from"] containsObject:@(from)]) exchange = x[@"id"];
      return reply(m, exchange, from, nil, ApxGKBytes(rest(3)), &complete);
    });
    if (complete) tellComplete(which, exchange);
    return failed(e);
  }
  if ([verb isEqual:@"cancel-exchange"]) {  // the oldest one of another person
    GKTurnBasedMatch *m = [GKTurnBasedMatch _apxLoad:which data:YES];
    for (GKTurnBasedExchange *x in m.exchanges) if (x.status == GKTurnBasedExchangeStatusActive && ![x.sender.player.gamePlayerID isEqual:me]) {
      change(which, ^NSError *(NSMutableDictionary *d) {
        exchangeOf(d, x.exchangeID)[@"status"] = @(GKTurnBasedExchangeStatusCanceled);
        return nil;
      });
      ApxGKTell(@selector(player:receivedExchangeCancellation:forMatch:), ^(id l) { [l player:GKLocalPlayer.localPlayer receivedExchangeCancellation:x forMatch:m]; });
      return @"ok";
    }
    return @"error: no exchange waits";
  }
  return usage;
}
