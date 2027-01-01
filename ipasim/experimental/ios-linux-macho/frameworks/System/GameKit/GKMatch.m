// Real-time matches. Players are runners with the same --state whose games search at the same time, and people that `gamecenter match` plays.
// A game that searches publishes a service (runtime/bonjour.h) with what it looks for. Of those that fit, the one with the smallest identifier leads: it
// proposes a match to the others, and when all have said yes each opens a connection to those before it. Frames: 4 bytes of length, big-endian, 1 of kind, contents.
#include <arpa/inet.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
#import "GK_Private.h"
#include "bonjour.h"

enum { ApxGKPropose = 1, ApxGKYes, ApxGKNo, ApxGKGo, ApxGKHello, ApxGKData, ApxGKSearch, ApxGKFound };
enum { kMostFrame = 1 << 20 };  // UNDOCUMENTED: that data has a limit, and which

NSString *ApxGKRequestError(GKMatchRequest *r) {
  if (![r isKindOfClass:GKMatchRequest.class]) return @"no request";
  if (r.minPlayers < 2 || r.maxPlayers < r.minPlayers || r.maxPlayers > [GKMatchRequest maxPlayersAllowedForMatchOfType:GKMatchTypePeerToPeer])
    return @"a match has 2 to 16 players, and no fewer at most than at least";
  if (r.recipients.count >= r.maxPlayers) return @"more players are invited than there is room for";
  return nil;
}
@implementation GKMatchRequest
- (instancetype)init {
  if ((self = [super init])) _playerAttributes = 0xFFFFFFFF, _minPlayers = 2, _maxPlayers = 2;  // UNDOCUMENTED: 2 of 2 without matchmaking rules
  return self;
}
+ (NSUInteger)maxPlayersAllowedForMatchOfType:(GKMatchType)type { return 16; }
- (NSUInteger)defaultNumberOfPlayers { return _defaultNumberOfPlayers ?: _maxPlayers; }
@end
@implementation GKInvite
@synthesize sender = _sender, hosted = _hosted, playerGroup = _playerGroup, playerAttributes = _playerAttributes;
+ (GKInvite *)_apxFrom:(GKPlayer *)sender {
  GKInvite *i = [self new];
  i->_sender = sender;
  return i;
}
- (NSString *)inviter { return _sender.gamePlayerID; }
@end
@implementation GKMatchedPlayers
@synthesize properties = _properties, players = _players, playerProperties = _playerProperties;
+ (GKMatchedPlayers *)_apxOf:(NSArray *)players properties:(GKMatchProperties *)properties {
  GKMatchedPlayers *m = [self new];
  m->_players = players;
  m->_properties = properties;
  return m;
}
@end
@implementation GKVoiceChat  // none is ever made: see -[GKMatch voiceChatWithName:]. As in a country that does not allow it
+ (BOOL)isVoIPAllowed { return NO; }
- (void)start {}
- (void)stop {}
- (void)setPlayer:(GKPlayer *)player muted:(BOOL)muted {}
- (void)setMute:(BOOL)muted forPlayer:(NSString *)player {}
- (NSArray<NSString *> *)playerIDs { return [_players valueForKey:@"gamePlayerID"]; }
@end

// ---- Sockets ----
static BOOL move(int fd, void *bytes, size_t n, BOOL out, double until) {  // until 0: as long as it takes
  for (char *p = bytes; n;) {
    int left = until ? (int)((until - CACurrentMediaTime()) * 1000) : -1;
    if (until && left <= 0) return NO;
    struct pollfd f = {.fd = fd, .events = out ? POLLOUT : POLLIN};
    int r = poll(&f, 1, left);
    if (r < 0 && errno != EINTR) return NO;
    if (r <= 0) continue;
    ssize_t did = out ? send(fd, p, n, 0) : recv(fd, p, n, 0);
    if (did > 0) p += did, n -= (size_t)did;
    else if (!did || (errno != EAGAIN && errno != EINTR)) return NO;
  }
  return YES;
}
static BOOL say(int fd, uint8_t kind, NSData *d) {
  uint32_t n = htonl((uint32_t)d.length);
  uint8_t head[5];
  memcpy(head, &n, 4);
  head[4] = kind;
  double until = CACurrentMediaTime() + 20;
  return move(fd, head, 5, YES, until) && move(fd, (void *)d.bytes, d.length, YES, until);
}
static NSData *hear(int fd, uint8_t *kind, double until) {
  uint8_t head[5];
  uint32_t n;
  if (!move(fd, head, 5, NO, until)) return nil;
  memcpy(&n, head, 4);
  n = ntohl(n);
  *kind = head[4];
  NSMutableData *d = n <= kMostFrame ? [NSMutableData dataWithLength:n] : nil;
  return d && move(fd, d.mutableBytes, n, NO, until) ? d : nil;
}
static struct sockaddr_in here(NSInteger port) {
  return (struct sockaddr_in){.sin_len = sizeof(struct sockaddr_in), .sin_family = AF_INET, .sin_port = htons((uint16_t)port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
}
static int dial(NSInteger port) {
  struct sockaddr_in a = here(port);
  int fd = port > 0 && port < 65536 ? socket(AF_INET, SOCK_STREAM, 0) : -1;
  if (fd >= 0 && (connect(fd, (struct sockaddr *)&a, sizeof a) || fcntl(fd, F_SETFL, O_NONBLOCK))) {
    close(fd);
    return -1;
  }
  return fd;
}
static NSData *pack(id plist) { return [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL] ?: NSData.data; }
static NSDictionary *unpack(NSData *d) {
  id p = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL] : nil;
  return [p isKindOfClass:NSDictionary.class] ? p : nil;
}
static NSString *word(NSDictionary *d, NSString *key) { return [d[key] isKindOfClass:NSString.class] ? d[key] : nil; }

// ---- A match. The main thread changes it and a game may ask and send from any, so who is there is read and changed with the match locked, and nobody is
// called with it locked. Each connection has a thread that reads and a queue that writes. ----
@interface ApxGKWire : NSObject {
 @public
  int _fd;
  dispatch_queue_t _out;
}
@end
@implementation ApxGKWire
- (instancetype)initApxSocket:(int)fd {
  if ((self = [super init])) _fd = fd, _out = dispatch_queue_create("GameKit.send", DISPATCH_QUEUE_SERIAL);
  return self;
}
- (void)dealloc { close(_fd); }
- (void)apxSay:(uint8_t)kind contents:(NSData *)d {
  dispatch_async(_out, ^{ if (!say(self->_fd, kind, d)) shutdown(self->_fd, SHUT_RDWR); });
}
- (void)apxClose { dispatch_async(_out, ^{ shutdown(self->_fd, SHUT_RDWR); }); }  // after what was sent
@end

static NSMapTable<NSString *, GKMatch *> *gMatches;  // by their secret; on the main thread
static GKMatch *gLast;                               // what `gamecenter match` acts on
@interface GKMatch ()
- (void)_apxWire:(int)fd to:(NSString *)player;
@end
@implementation GKMatch {
  NSString *_secret;
  NSMutableArray<GKPlayer *> *_there;   // connected
  NSMutableSet<NSString *> *_expected;  // identifiers of those who are not yet
  NSMutableDictionary<NSString *, ApxGKWire *> *_wires;
  NSMutableArray *_early;  // calls for a delegate that is not set yet, and those that come while these are given to one
  GKMatchRequest *_request;
  BOOL _over;
  NSMutableArray<NSString *> *_sent;  // for `gamecenter match received`
}
@synthesize delegate = _delegate, properties = _properties;
+ (GKMatch *)_apxSecret:(NSString *)secret players:(NSArray<NSString *> *)players request:(GKMatchRequest *)request {
  GKMatch *m = [self new];
  m->_secret = secret;
  m->_there = [NSMutableArray array];
  m->_expected = [NSMutableSet setWithArray:players];
  m->_wires = [NSMutableDictionary dictionary];
  m->_early = [NSMutableArray array];
  m->_sent = [NSMutableArray array];
  m->_request = request;
  m->_properties = request.properties;
  if (!gMatches) gMatches = [NSMapTable strongToWeakObjectsMapTable];
  [gMatches setObject:m forKey:secret];
  return gLast = m;
}
- (NSArray<GKPlayer *> *)players {
  @synchronized(self) { return [_there copy]; }
}
- (NSArray<NSString *> *)playerIDs { return [self.players valueForKey:@"gamePlayerID"]; }
- (NSUInteger)expectedPlayerCount {
  @synchronized(self) { return _expected.count; }
}
- (NSString *)_apxReceived {  // what `gamecenter match received` says
  @synchronized(self) {
    NSString *all = [_sent componentsJoinedByString:@"; "];
    [_sent removeAllObjects];
    return all.length ? all : @"nothing";
  }
}
- (NSDictionary *)playerProperties { return nil; }
- (void)setDelegate:(id<GKMatchDelegate>)delegate {
  _delegate = delegate;
  if (delegate) ApxOnMain(^{ [self _apxCatchUp]; });
}
- (void)_apxCatchUp {
  for (;;) {
    id<GKMatchDelegate> d = _delegate;
    void (^one)(id);
    @synchronized(self) {
      if (!d || !(one = _early.firstObject)) return;
      [_early removeObjectAtIndex:0];
    }
    one(d);
  }
}
- (void)_apxTell:(void (^)(id<GKMatchDelegate> d))call {  // on the main thread; a game sets its delegate a moment after it got the match
  @synchronized(self) {
    if (!_delegate || _early.count) {  // behind those that wait, or the order of what a player has sent is lost
      if (_early.count < 1000) [_early addObject:[call copy]];
      call = nil;
    }
  }
  if (call) call(_delegate);
}
- (GKPlayer *)_apxPlayer:(NSString *)key {
  for (GKPlayer *p in self.players) if ([p.gamePlayerID isEqual:key]) return p;
  return nil;
}
- (void)_apxJoin:(NSString *)key {
  if (_over || [self _apxPlayer:key]) return;
  GKPlayer *p = ApxGKPerson(key);
  @synchronized(self) {
    [_expected removeObject:key];
    [_there addObject:p];
  }
  [self _apxTell:^(id<GKMatchDelegate> d) {
    if ([d respondsToSelector:@selector(match:player:didChangeConnectionState:)]) [d match:self player:p didChangeConnectionState:GKPlayerStateConnected];
  }];
}
- (void)_apxLeave:(NSString *)key {
  GKPlayer *p = [self _apxPlayer:key];
  ApxGKWire *wire;
  BOOL alone, waited;
  @synchronized(self) {
    waited = [_expected containsObject:key];
    wire = _wires[key];
    [_wires removeObjectForKey:key];
    [_expected removeObject:key];
    if (p) [_there removeObject:p];
    alone = !_there.count && !_expected.count;
  }
  [wire apxClose];  // or the other side would go on sending
  if (_over) return;
  if (!p) {  // never came, or has left before
    if (waited && alone) [self _apxTell:^(id<GKMatchDelegate> d) { if ([d respondsToSelector:@selector(match:didFailWithError:)]) [d match:self didFailWithError:ApxGKError(GKErrorConnectionTimeout)]; }];
    return;
  }
  [self _apxTell:^(id<GKMatchDelegate> d) {
    if ([d respondsToSelector:@selector(match:player:didChangeConnectionState:)]) [d match:self player:p didChangeConnectionState:GKPlayerStateDisconnected];
    if (!self.players.count && [d respondsToSelector:@selector(match:shouldReinviteDisconnectedPlayer:)]) (void)[d match:self shouldReinviteDisconnectedPlayer:p];  // nobody can be called back
  }];
}
- (void)_apxGot:(NSData *)data from:(NSString *)key {
  GKPlayer *p = [self _apxPlayer:key];
  if (!p || _over) return;
  [self _apxTell:^(id<GKMatchDelegate> d) {
    if ([d respondsToSelector:@selector(match:didReceiveData:forRecipient:fromRemotePlayer:)]) [d match:self didReceiveData:data forRecipient:GKLocalPlayer.localPlayer fromRemotePlayer:p];
    else if ([d respondsToSelector:@selector(match:didReceiveData:fromRemotePlayer:)]) [d match:self didReceiveData:data fromRemotePlayer:p];
  }];
}
- (void)_apxWire:(int)fd to:(NSString *)key {
  ApxGKWire *wire = [[ApxGKWire alloc] initApxSocket:fd];
  @synchronized(self) {
    if (_over || _wires[key] || ![_expected containsObject:key]) return;  // it is closed with the object
    _wires[key] = wire;
  }
  [self _apxJoin:key];
  __weak GKMatch *weak = self;
  [NSThread detachNewThreadWithBlock:^{
    for (;;) @autoreleasepool {
      uint8_t kind = 0;
      NSData *d = hear(wire->_fd, &kind, 0);
      if (!d || kind != ApxGKData) break;
      ApxOnMain(^{ [weak _apxGot:d from:key]; });
    }
    ApxOnMain(^{ [weak _apxLeave:key]; });
  }];
}
- (BOOL)sendData:(NSData *)data toPlayers:(NSArray<GKPlayer *> *)players dataMode:(GKMatchSendDataMode)mode error:(NSError **)error {
  GKErrorCode wrong = 0;
  if (_over || !self.players.count) wrong = GKErrorMatchNotConnected;
  else if (!data || data.length > kMostFrame || !players.count) wrong = GKErrorInvalidParameter;
  else for (GKPlayer *p in players) if (![self _apxPlayer:p.gamePlayerID]) wrong = GKErrorInvalidPlayer;
  if (wrong) {
    if (error) *error = ApxGKError(wrong);
    return NO;
  }
  NSData *copy = [data copy];
  @synchronized(self) { for (GKPlayer *p in players) {
    ApxGKWire *w = _wires[p.gamePlayerID];
    if (w) [w apxSay:ApxGKData contents:copy];
    else if (_sent.count < 1000) [_sent addObject:[NSString stringWithFormat:@"%@ %@", p.alias, ApxGKShown(copy)]];
  } }
  return YES;
}
- (BOOL)sendDataToAllPlayers:(NSData *)data withDataMode:(GKMatchSendDataMode)mode error:(NSError **)error { return [self sendData:data toPlayers:self.players dataMode:mode error:error]; }
- (BOOL)sendData:(NSData *)data toPlayers:(NSArray<NSString *> *)keys withDataMode:(GKMatchSendDataMode)mode error:(NSError **)error {
  NSMutableArray *people = [NSMutableArray array];
  for (NSString *k in keys) [people addObject:ApxGKPerson(k)];
  return [self sendData:data toPlayers:people dataMode:mode error:error];
}
- (void)disconnect {
  @synchronized(self) {
    if (_over) return;
    _over = YES;
    for (ApxGKWire *w in _wires.allValues) [w apxClose];
    [_wires removeAllObjects];
    [_there removeAllObjects];
    [_expected removeAllObjects];
    [_early removeAllObjects];  // they hold the match
  }
  void (^forget)(void) = ^{
    [gMatches removeObjectForKey:self->_secret];
    if (gLast == self) gLast = nil;
  };
  if (NSThread.isMainThread) forget();
  else ApxOnMain(forget);
}
- (void)_apxSignedOut {  // everybody is gone for the game, and it is told
  for (GKPlayer *p in self.players) [self _apxLeave:p.gamePlayerID];
  NSArray *still;
  @synchronized(self) { still = _expected.allObjects; }
  for (NSString *k in still) [self _apxLeave:k];
  @synchronized(self) { if (_early.count) return; }  // no delegate yet: it hears of it when it comes
  [self disconnect];
}
- (void)dealloc { for (ApxGKWire *w in _wires.allValues) [w apxClose]; }
- (GKVoiceChat *)voiceChatWithName:(NSString *)name {
  apx_gap("GameKit: a match has no voice chat");
  return nil;  // as documented when the player may not have one
}
- (void)chooseBestHostingPlayerWithCompletionHandler:(void (^)(GKPlayer *))done {
  // All connections are alike here, so every game gives the same answer: whose identifier comes first.
  NSArray *there = self.players, *all = [[there arrayByAddingObject:GKLocalPlayer.localPlayer] sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"gamePlayerID" ascending:YES] ]];
  GKPlayer *best = _over || !there.count ? nil : all.firstObject;
  ApxOnMain(^{ done(best); });
}
- (void)chooseBestHostPlayerWithCompletionHandler:(void (^)(NSString *))done { [self chooseBestHostingPlayerWithCompletionHandler:^(GKPlayer *p) { done(p.gamePlayerID); }]; }
- (void)rematchWithCompletionHandler:(void (^)(GKMatch *, NSError *))done {
  GKMatchRequest *r = [GKMatchRequest new];
  r.minPlayers = _request.minPlayers ?: 2;
  r.maxPlayers = _request.maxPlayers ?: 2;
  r.queueName = [@"again " stringByAppendingString:_secret ?: @""];  // only the same players meet
  [GKMatchmaker.sharedMatchmaker findMatchForRequest:r withCompletionHandler:done];
}
@end

// ---- The search. All of it is on the main thread but the talks with other runners, which have threads. ----
@interface ApxGKHunt : NSObject {  // one request that waits for players
 @public
  GKMatchRequest *_request;
  GKMatch *_match;  // that gets more players, or nil
  void (^_done)(NSString *secret, NSArray<NSString *> *players, NSDictionary *ports, NSError *error);
  NSMutableArray<NSString *> *_joined;  // by command
  NSString *_name;                      // of its service
  int _service, _watch;
  dispatch_source_t _source;
  BOOL _busy;  // it proposes, or has said yes to a proposal
  int _round;
}
@end
@implementation ApxGKHunt
@end
static ApxGKHunt *gHunt;
static _Atomic unsigned gCancels;  // how often the game has cancelled: a search asked for before that does not begin
static NSString *const kType = @"_apxgames._tcp";
static void look(ApxGKHunt *h);

static int doorPort(void);
static void stop(ApxGKHunt *h) {
  if (h->_service > 0) apx_bonjour_unpublish(h->_service);
  h->_service = 0;
  if (h->_source) dispatch_source_cancel(h->_source);
  h->_source = nil;
  if (gHunt == h) gHunt = nil;
}
static void found(ApxGKHunt *h, NSString *secret, NSArray<NSString *> *players, NSDictionary *ports) {
  if (gHunt != h) return;
  stop(h);
  h->_done(secret, players, ports, nil);
}
static NSString *own(ApxGKHunt *h) {  // what only those that may meet have in common; a digest, as a game chooses the length of a queue's name
  return ApxGKKey([NSString stringWithFormat:@"%@|%lu|%@", NSBundle.mainBundle.bundleIdentifier, (unsigned long)h->_request.playerGroup, h->_request.queueName ?: @""]);
}
static NSString *brief(NSString *name) {  // what goes into an entry of 255 bytes, and what is kept of another runner's name
  NSUInteger n = MIN(name.length, 60);
  return n < name.length ? [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:n].location] : name;
}
// The others that search and fit, by the identifiers: port, name, least, most, role.
static NSDictionary<NSString *, NSDictionary *> *others(ApxGKHunt *h) {
  NSMutableDictionary *out = [NSMutableDictionary dictionary];
  char *list = apx_bonjour_list(kType.UTF8String);
  for (NSString *line in [@(list ?: "") componentsSeparatedByString:@"\n"]) {
    NSArray<NSString *> *f = [line componentsSeparatedByString:@"\t"];
    if (f.count < 4) continue;
    NSString *hex = f[2];
    NSMutableData *txt = [NSMutableData data];
    for (NSUInteger i = 0; i + 1 < hex.length; i += 2) {
      uint8_t b = (uint8_t)strtoul([hex substringWithRange:NSMakeRange(i, 2)].UTF8String, NULL, 16);
      [txt appendBytes:&b length:1];
    }
    NSDictionary *raw = [NSNetService dictionaryFromTXTRecordData:txt];
    NSString *(^of)(NSString *) = ^(NSString *k) { return [[NSString alloc] initWithData:raw[k] ?: NSData.data encoding:NSUTF8StringEncoding] ?: @""; };
    NSString *player = of(@"player");
    if (!player.length || [player isEqual:ApxGKMe()] || ![of(@"for") isEqual:own(h)]) continue;
    out[player] = @{@"port" : @(f[3].integerValue), @"name" : of(@"name"), @"least" : @(of(@"least").integerValue), @"most" : @(of(@"most").integerValue), @"role" : @(strtoul(of(@"role").UTF8String, NULL, 10))};
  }
  free(list);
  return out;
}
static void propose(ApxGKHunt *h, NSArray<NSString *> *players, NSDictionary<NSString *, NSDictionary *> *all) {
  h->_busy = YES;
  NSString *secret = NSUUID.UUID.UUIDString, *me = ApxGKMe();
  NSMutableDictionary *people = [NSMutableDictionary dictionaryWithObject:@{@"port" : @(doorPort()), @"name" : brief(GKLocalPlayer.localPlayer.alias)} forKey:me];
  for (NSString *p in players) people[p] = @{@"port" : all[p][@"port"], @"name" : all[p][@"name"]};
  NSData *offer = pack(@{@"secret" : secret, @"players" : people});
  [NSThread detachNewThreadWithBlock:^{
    double until = CACurrentMediaTime() + 3;
    BOOL yes = YES;
    NSMutableArray<NSNumber *> *sockets = [NSMutableArray array];
    for (NSString *p in players) {
      int fd = yes ? dial([all[p][@"port"] integerValue]) : -1;
      if (fd < 0) yes = NO;
      else [sockets addObject:@(fd)];
      if (fd >= 0 && !say(fd, ApxGKPropose, offer)) yes = NO;
    }
    for (NSNumber *fd in sockets) {
      uint8_t kind = 0;
      if (yes && (!hear(fd.intValue, &kind, until) || kind != ApxGKYes)) yes = NO;
    }
    for (NSNumber *fd in sockets) {
      say(fd.intValue, yes ? ApxGKGo : ApxGKNo, NSData.data);
      close(fd.intValue);
    }
    ApxOnMain(^{
      h->_busy = NO;
      if (yes) return found(h, secret, players, people);
      if (gHunt == h) ApxAfter(.2 + arc4random_uniform(200) / 1000.0, ^{ look(h); });
    });
  }];
}
static void look(ApxGKHunt *h) {
  if (!h || gHunt != h || h->_busy) return;
  if (!ApxGKMe()) return [GKMatchmaker.sharedMatchmaker cancel];
  NSUInteger room = h->_request.maxPlayers - 1 - h->_match.players.count, least = MAX((NSInteger)h->_request.minPlayers - 1 - (NSInteger)h->_match.players.count, 1);
  if (h->_joined.count) {  // people of the command come first, and then no other runner is asked
    if (h->_joined.count >= least) found(h, NSUUID.UUID.UUIDString, h->_joined, @{});
    return;
  }
  if (h->_match) return;
  NSDictionary<NSString *, NSDictionary *> *all = others(h);
  NSArray<NSString *> *keys = [all.allKeys sortedArrayUsingSelector:@selector(compare:)];
  if (!keys.count || [keys.firstObject compare:ApxGKMe()] == NSOrderedAscending) return;  // that one leads
  NSMutableArray *chosen = [NSMutableArray array];
  // Roles: masks that have nothing in common, until together they are all ones. One of all ones takes any.
  uint32_t roles = h->_request.playerAttributes == 0xFFFFFFFF ? 0 : h->_request.playerAttributes;
  BOOL played = roles != 0;
  for (NSString *k in keys) {
    uint32_t role = [all[k][@"role"] unsignedIntValue];
    BOOL plays = role && role != 0xFFFFFFFF;
    if (chosen.count >= room || plays != played || (plays && (roles & role))) continue;
    if ((NSInteger)chosen.count + 2 > [all[k][@"most"] integerValue]) continue;
    roles |= role;
    [chosen addObject:k];
  }
  for (NSString *k in chosen) least = MAX(least, (NSUInteger)MAX([all[k][@"least"] integerValue] - 1, 1));
  if (chosen.count < least || (played && roles != 0xFFFFFFFF)) return;
  int round = ++h->_round;
  if (chosen.count == room) return propose(h, chosen, all);
  ApxAfter(1, ^{ if (gHunt == h && h->_round == round && !h->_busy) propose(h, chosen, all); });  // UNDOCUMENTED: how long it waits for more
}

// The door: proposals, and the connections of a match.
static void answered(int fd, NSDictionary *offer) {
  __block ApxGKHunt *h;
  dispatch_sync(dispatch_get_main_queue(), ^{
    if (gHunt && !gHunt->_busy && !gHunt->_joined.count && !gHunt->_match) h = gHunt, h->_busy = YES;
  });
  uint8_t kind = 0;
  BOOL go = h && say(fd, ApxGKYes, NSData.data) && hear(fd, &kind, CACurrentMediaTime() + 5) && kind == ApxGKGo;
  if (!h) say(fd, ApxGKNo, NSData.data);
  close(fd);
  if (!h) return;
  NSDictionary *people = offer[@"players"];
  ApxOnMain(^{
    h->_busy = NO;
    NSMutableArray *players = [people.allKeys mutableCopy];
    [players removeObject:ApxGKMe() ?: @""];
    if (go && players.count && ApxGKMe()) found(h, offer[@"secret"], players, people);
    else look(h);
  });
}
static BOOL proper(NSDictionary *offer) {
  NSDictionary *people = offer[@"players"];
  if (!word(offer, @"secret") || ![people isKindOfClass:NSDictionary.class] || people.count > 16) return NO;
  for (id k in people) if (![k isKindOfClass:NSString.class] || ![people[k] isKindOfClass:NSDictionary.class] || !word(people[k], @"name") || ![people[k][@"port"] isKindOfClass:NSNumber.class]) return NO;
  return YES;
}
static void received(int fd) {
  uint8_t kind = 0;
  NSDictionary *d = unpack(hear(fd, &kind, CACurrentMediaTime() + 10));
  if (kind == ApxGKPropose && proper(d)) return answered(fd, d);
  NSString *secret = word(d, @"secret"), *from = word(d, @"from");
  if (kind != ApxGKHello || !secret || !from) {
    close(fd);
    return;
  }
  // The match may be made a moment after this: the others heard of it earlier.
  __block int tries = 0;
  __block __weak void (^weak)(void);
  void (^enter)(void) = ^{
    GKMatch *m = [gMatches objectForKey:secret];
    void (^again)(void) = weak;
    if (m) [m _apxWire:fd to:from];
    else if (again && tries++ < 50) ApxAfter(.1, again);
    else close(fd);
  };
  weak = enter;
  ApxOnMain(enter);
}
static int doorPort(void) {  // on the main thread
  static int port;
  static dispatch_source_t source;
  if (port) return port;
  struct sockaddr_in a = here(0);
  socklen_t n = sizeof a;
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return 0;
  if (bind(fd, (struct sockaddr *)&a, n) || listen(fd, SOMAXCONN) || getsockname(fd, (struct sockaddr *)&a, &n) || fcntl(fd, F_SETFL, O_NONBLOCK)) {
    close(fd);
    return 0;
  }
  source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_global_queue(0, 0));
  dispatch_source_set_event_handler(source, ^{
    int one = accept(fd, NULL, NULL);
    if (one < 0) return;
    fcntl(one, F_SETFL, O_NONBLOCK);
    [NSThread detachNewThreadWithBlock:^{ received(one); }];
  });
  dispatch_resume(source);
  return port = ntohs(a.sin_port);
}
static void begin(ApxGKHunt *h) {
  gHunt = h;
  h->_joined = [NSMutableArray array];
  apx_gap("GameKit: a match waits for another runner with the same --state that searches too, or for `gamecenter match join NAME`");
  int port = h->_match ? 0 : doorPort();
  if (port) {
    NSDictionary *say = @{@"player" : ApxGKMe() ?: @"", @"name" : brief(GKLocalPlayer.localPlayer.alias), @"for" : own(h), @"least" : @(h->_request.minPlayers).stringValue, @"most" : @(h->_request.maxPlayers).stringValue,
                          @"role" : @(h->_request.playerAttributes).stringValue};
    NSMutableDictionary *txt = [NSMutableDictionary dictionary];
    for (NSString *k in say) txt[k] = [say[k] dataUsingEncoding:NSUTF8StringEncoding];
    NSData *d = [NSNetService dataFromTXTRecordDictionary:txt];
    char actual[256];
    h->_watch = apx_bonjour_watch();
    h->_service = apx_bonjour_publish(NSUUID.UUID.UUIDString.UTF8String, kType.UTF8String, port, d.bytes, d.length, 0, actual);
    if (h->_watch >= 0) {
      int fd = h->_watch;
      fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
      h->_source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_main_queue());
      dispatch_source_set_event_handler(h->_source, ^{
        char drain[4096];
        while (read(fd, drain, sizeof drain) > 0) {}
        ApxAfter(.1, ^{ look(h); });
      });
      dispatch_source_set_cancel_handler(h->_source, ^{ close(fd); });
      dispatch_resume(h->_source);
    }
  }
  look(h);
}

@implementation GKMatchmaker {
  void (^_nearby)(GKPlayer *, BOOL);
}
+ (GKMatchmaker *)sharedMatchmaker {
  static GKMatchmaker *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [self new]; });
  return one;
}
static GKMatch *enter(NSString *secret, NSArray<NSString *> *players, NSDictionary *ports, GKMatchRequest *request) {
  if (ports.count) ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {  // their names
    for (NSString *p in ports) ApxGKDictionary(all, @"players")[p] = brief(ports[p][@"name"]);
  });
  GKMatch *m = [GKMatch _apxSecret:secret players:players request:request];
  NSString *me = ApxGKMe() ?: @"";
  __weak GKMatch *weak = m;
  if (ports.count) ApxAfter(20, ^{ for (NSString *p in players) if (weak && ![weak _apxPlayer:p]) [weak _apxLeave:p]; });  // UNDOCUMENTED: how long one is expected
  for (NSString *p in players) {
    if (!ports[p]) {
      ApxOnMain(^{ [m _apxJoin:p]; });  // after the game has the match
      continue;
    }
    if ([p compare:me] != NSOrderedAscending) continue;  // that one calls
    NSInteger port = [ports[p][@"port"] integerValue];
    [NSThread detachNewThreadWithBlock:^{
      int fd = dial(port);
      if (fd >= 0 && !say(fd, ApxGKHello, pack(@{@"secret" : secret, @"from" : me}))) {
        close(fd);
        fd = -1;
      }
      ApxOnMain(^{
        if (fd >= 0) [m _apxWire:fd to:p];
        else [m _apxLeave:p];
      });
    }];
  }
  return m;
}
- (void)_apxHunt:(GKMatchRequest *)request match:(GKMatch *)match done:(void (^)(NSString *secret, NSArray<NSString *> *players, NSDictionary *ports, NSError *error))done {
  if (ApxGKRefused(^(NSError *e) { done(nil, nil, nil, e); })) return;
  NSString *wrong = ApxGKRequestError(request);
  if (wrong) apx_log([@"GKMatchmaker: " stringByAppendingString:wrong].UTF8String);
  unsigned cancels = gCancels;
  ApxOnMain(^{
    if (gCancels != cancels) return done(nil, nil, nil, ApxGKError(GKErrorCancelled));
    if (!ApxGKMe()) return done(nil, nil, nil, ApxGKError(GKErrorNotAuthenticated));
    if (wrong) return done(nil, nil, nil, ApxGKError(GKErrorMatchRequestInvalid));
    if (GKLocalPlayer.localPlayer.multiplayerGamingRestricted) return done(nil, nil, nil, ApxGKError(GKErrorParentalControlsBlocked));
    [self _apxStop];  // UNDOCUMENTED: a second search ends the first
    ApxGKHunt *h = [ApxGKHunt new];
    h->_request = request;
    h->_match = match;
    h->_done = done;
    begin(h);
  });
}
- (void)findMatchForRequest:(GKMatchRequest *)request withCompletionHandler:(void (^)(GKMatch *, NSError *))done {
  [self _apxHunt:request match:nil done:^(NSString *secret, NSArray *players, NSDictionary *ports, NSError *error) {
    GKMatch *m = error ? nil : enter(secret, players, ports, request);
    if (done) done(m, error);
  }];
}
- (void)findPlayersForHostedRequest:(GKMatchRequest *)request withCompletionHandler:(void (^)(NSArray<GKPlayer *> *, NSError *))done {
  [self findMatchedPlayers:request withCompletionHandler:^(GKMatchedPlayers *m, NSError *error) { if (done) done(m.players, error); }];
}
- (void)findMatchedPlayers:(GKMatchRequest *)request withCompletionHandler:(void (^)(GKMatchedPlayers *, NSError *))done {
  [self _apxHunt:request match:nil done:^(NSString *secret, NSArray *players, NSDictionary *ports, NSError *error) {
    if (error) return done(nil, error);
    ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) { for (NSString *p in ports) ApxGKDictionary(all, @"players")[p] = brief(ports[p][@"name"]); });
    NSMutableArray *people = [NSMutableArray array];
    for (NSString *p in players) [people addObject:ApxGKPerson(p)];
    done([GKMatchedPlayers _apxOf:people properties:request.properties], nil);
  }];
}
- (void)addPlayersToMatch:(GKMatch *)match matchRequest:(GKMatchRequest *)request completionHandler:(void (^)(NSError *))done {
  [self _apxHunt:request match:match done:^(NSString *secret, NSArray *players, NSDictionary *ports, NSError *error) {
    if (!error) for (NSString *p in players) [match _apxJoin:p];
    if (done) done(error);
  }];
}
- (void)matchForInvite:(GKInvite *)invite completionHandler:(void (^)(GKMatch *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil)) return;
  ApxOnMain(^{
    GKMatch *m = invite.sender ? enter(NSUUID.UUID.UUIDString, @[ invite.sender.gamePlayerID ], @{}, nil) : nil;
    if (done) done(m, m ? nil : ApxGKError(GKErrorInvalidParameter));
  });
}
- (void)_apxStop {
  ApxGKHunt *h = gHunt;
  if (!h) return;
  stop(h);
  h->_done(nil, nil, nil, ApxGKError(GKErrorCancelled));
}
- (void)cancel {
  gCancels++;
  if (NSThread.isMainThread) [self _apxStop];
  else ApxOnMain(^{ [self _apxStop]; });
}
- (void)_apxSignedOut {  // or another player came: what was theirs ends
  [self cancel];
  for (GKMatch *m in gMatches.objectEnumerator.allObjects) [m _apxSignedOut];
  _nearby = nil;
}
- (void)cancelPendingInviteToPlayer:(GKPlayer *)player {}  // none is out: who is invited joins by the command or not at all
- (void)finishMatchmakingForMatch:(GKMatch *)match {}
- (void)queryActivityWithCompletionHandler:(void (^)(NSInteger, NSError *))done { [self queryPlayerGroupActivity:0 withCompletionHandler:done]; }
- (void)queryQueueActivity:(NSString *)queue withCompletionHandler:(void (^)(NSInteger, NSError *))done { [self queryPlayerGroupActivity:0 withCompletionHandler:done]; }
- (void)queryPlayerGroupActivity:(NSUInteger)group withCompletionHandler:(void (^)(NSInteger, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(0, e); } : nil) || !done) return;
  char *list = apx_bonjour_list(kType.UTF8String);  // who searches just now, whatever for
  NSInteger n = 0;
  for (const char *p = list; p && *p; p++) n += *p == '\n';
  if (list && *list && list[strlen(list) - 1] != '\n') n++;
  free(list);
  ApxOnMain(^{ done(n, nil); });
}
- (void)startBrowsingForNearbyPlayersWithHandler:(void (^)(GKPlayer *, BOOL))handler {
  _nearby = [handler copy];
  apx_gap("GameKit: nearby players are those of `gamecenter match nearby NAME`");
}
- (void)stopBrowsingForNearbyPlayers { _nearby = nil; }
- (void)startGroupActivityWithPlayerHandler:(void (^)(GKPlayer *))handler { apx_gap("GameKit: there is no FaceTime call to play in"); }
- (void)stopGroupActivity {}
- (BOOL)_apxNear:(GKPlayer *)p there:(BOOL)there {
  if (_nearby) _nearby(p, there);
  return _nearby != nil;
}
@end

void ApxGKMatchesOver(void) { [GKMatchmaker.sharedMatchmaker _apxSignedOut]; }

// ---- gamecenter match, gamecenter invite ----
NSString *ApxGKInviteCommand(NSString *name) {
  GKInvite *i = [GKInvite _apxFrom:ApxGKNamed(name)];
  ApxGKTell(@selector(player:didAcceptInvite:), ^(id l) { [l player:GKLocalPlayer.localPlayer didAcceptInvite:i]; });
  return @"ok";
}
NSString *ApxGKMatchCommand(NSArray<NSString *> *w) {
  NSString *verb = w.firstObject.lowercaseString ?: @"status";
  GKMatch *m = gLast;
  if ([verb isEqual:@"status"]) {
    if (gHunt) return [NSString stringWithFormat:@"searching for %lu to %lu players", (unsigned long)gHunt->_request.minPlayers, (unsigned long)gHunt->_request.maxPlayers];
    return m ? [@"playing with " stringByAppendingString:m.players.count ? [[m.players valueForKey:@"alias"] componentsJoinedByString:@", "] : @"nobody"] : @"no match";
  }
  if ([verb isEqual:@"received"]) {
    return m ? [m _apxReceived] : @"no match";
  }
  if (w.count < 2) return @"error: gamecenter match status|join NAME|leave NAME|send NAME TEXT|received|nearby NAME|gone NAME";
  GKPlayer *p = ApxGKNamed(w[1]);
  if (p == GKLocalPlayer.localPlayer) return @"error: that is the local player";
  if ([verb isEqual:@"nearby"] || [verb isEqual:@"gone"]) return [GKMatchmaker.sharedMatchmaker _apxNear:p there:[verb isEqual:@"nearby"]] ? @"ok" : @"error: the app does not browse for nearby players";
  if ([verb isEqual:@"join"]) {
    ApxGKHunt *h = gHunt;  // the game may cancel it when it hears of the answer
    if (!h) return @"error: the app searches for no match";
    if (![h->_joined containsObject:p.gamePlayerID]) [h->_joined addObject:p.gamePlayerID];
    if (h->_request.recipientResponseHandler && [h->_request.recipients containsObject:p]) h->_request.recipientResponseHandler(p, GKInviteRecipientResponseAccepted);
    look(h);
    return @"ok";
  }
  if (![m _apxPlayer:p.gamePlayerID]) return @"error: the player is in no match with the app";
  if ([verb isEqual:@"leave"]) {
    [m _apxLeave:p.gamePlayerID];
    return @"ok";
  }
  if ([verb isEqual:@"send"] && w.count > 2) {
    [m _apxGot:ApxGKBytes([[w subarrayWithRange:NSMakeRange(2, w.count - 2)] componentsJoinedByString:@" "]) from:p.gamePlayerID];
    return @"ok";
  }
  return @"error: gamecenter match status|join NAME|leave NAME|send NAME TEXT|received|nearby NAME|gone NAME";
}
