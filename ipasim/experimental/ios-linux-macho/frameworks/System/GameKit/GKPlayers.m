// The store, players, the local player and saved games.
#import <CommonCrypto/CommonDigest.h>
#import "GK_Private.h"

NSErrorDomain const GKErrorDomain = @"GKErrorDomain";
NSNotificationName const GKPlayerAuthenticationDidChangeNotificationName = @"GKPlayerAuthenticationDidChangeNotificationName";
NSNotificationName const GKPlayerDidChangeNotificationName = @"GKPlayerDidChangeNotificationName";
NSString *const GKPlayerIDNoLongerAvailable = @"GKPlayerIDNoLongerAvailable";

NSError *ApxGKError(GKErrorCode code) {
  NSString *text = @{@(GKErrorNotAuthenticated) : @"The requested operation could not be completed because local player has not been authenticated.",
                     @(GKErrorCancelled) : @"The requested operation has been canceled or disabled by the user.",
                     @(GKErrorInvalidParameter) : @"The requested operation could not be completed because one or more parameters are invalid.",
                     @(GKErrorMatchRequestInvalid) : @"The requested operation could not be completed because the match request is invalid."}[@(code)] ?: @"The requested operation could not be completed.";
  return [NSError errorWithDomain:GKErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : text}];
}

// ---- The store ----
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary *gAll;
static BOOL gReady;  // authenticateHandler was set and has been told, so the game may ask for things
static void load(void) {
  id kept = ApxStoreRead(@"gamecenter");
  gAll = [kept isKindOfClass:NSMutableDictionary.class] ? kept : [NSMutableDictionary dictionary];
}
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&gLock, load); }
NSMutableDictionary *ApxGKDictionary(NSMutableDictionary *in, NSString *key) {
  id d = in[key];
  if (![d isKindOfClass:NSMutableDictionary.class]) in[key] = d = [NSMutableDictionary dictionary];
  return d;
}
NSMutableArray *ApxGKArray(NSMutableDictionary *in, NSString *key) {
  id a = in[key];
  if (![a isKindOfClass:NSMutableArray.class]) in[key] = a = [NSMutableArray array];
  return a;
}
static NSMutableDictionary *mine(void) {  // with the lock held
  NSString *me = gAll[@"me"];
  return me ? ApxGKDictionary(ApxGKDictionary(gAll, @"accounts"), me) : nil;
}
static void with(BOOL write, void (^block)(NSMutableDictionary *, NSMutableDictionary *)) {
  os_unfair_lock_lock(&gLock);
  if (!gAll) load();
  block(gAll, mine());
  if (write) ApxStoreWrite(@"gamecenter", gAll);
  os_unfair_lock_unlock(&gLock);
}
void ApxGKRead(void (^block)(NSDictionary *, NSDictionary *)) { with(NO, (id)block); }
void ApxGKWrite(void (^block)(NSMutableDictionary *, NSMutableDictionary *)) { with(YES, block); }
BOOL ApxGKRefused(void (^done)(NSError *)) {
  if (GKLocalPlayer.localPlayer.authenticated) return NO;
  if (done) ApxOnMain(^{ done(ApxGKError(GKErrorNotAuthenticated)); });
  return YES;
}

// ---- Players ----
NSString *ApxGKKey(NSString *name) {
  uint8_t d[CC_SHA256_DIGEST_LENGTH];
  NSData *n = [name dataUsingEncoding:NSUTF8StringEncoding];
  CC_SHA256(n.bytes, (CC_LONG)n.length, d);
  uint64_t v = 0;
  memcpy(&v, d, 8);
  return [NSString stringWithFormat:@"G:%llu", (unsigned long long)(v % 10000000000ull)];
}
NSString *ApxGKMe(void) {
  __block NSString *me;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { me = all[@"me"]; });
  return me;
}
static NSString *nameOf(NSString *key) {
  __block NSString *name;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { name = all[@"players"][key ?: @""]; });
  return name;
}
GKPlayer *ApxGKPerson(NSString *key) {
  if ([key isEqual:ApxGKMe()]) return GKLocalPlayer.localPlayer;
  GKPlayer *p = [GKPlayer new];
  p->_key = [key copy] ?: @"";
  p->_name = nameOf(key) ?: @"";
  return p;
}
GKPlayer *ApxGKNamed(NSString *name) {
  NSString *key = ApxGKKey(name);
  if (![nameOf(key) isEqual:name]) ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) { ApxGKDictionary(all, @"players")[key] = name; });
  return ApxGKPerson(key);
}
NSArray<GKPlayer *> *ApxGKFriends(void) {
  __block NSArray *keys;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { keys = [mine[@"friends"] copy]; });
  NSMutableArray *people = [NSMutableArray array];
  for (NSString *key in keys) [people addObject:ApxGKPerson(key)];
  return people;
}
UIImage *ApxGKPicture(NSString *name, CGFloat side) {
  uint32_t hue = 0;
  for (NSUInteger i = 0; i < name.length; i++) hue = hue * 31 + [name characterAtIndex:i];
  NSString *letter = name.length ? [name substringWithRange:[name rangeOfComposedCharacterSequenceAtIndex:0]].uppercaseString : @"?";
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [[UIColor colorWithHue:hue % 360 / 360.0 saturation:.55 brightness:.75 alpha:1] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, side, side)] fill];
    NSDictionary *look = @{NSFontAttributeName : [UIFont systemFontOfSize:side * .5 weight:UIFontWeightSemibold], NSForegroundColorAttributeName : UIColor.whiteColor};
    CGSize s = [letter sizeWithAttributes:look];
    [letter drawAtPoint:CGPointMake((side - s.width) / 2, (side - s.height) / 2) withAttributes:look];
  }];
}

@implementation GKBasePlayer
- (NSString *)playerID { return nil; }
- (NSString *)displayName { return nil; }
@end
@implementation GKPlayer
@dynamic displayName, playerID;
+ (instancetype)anonymousGuestPlayerWithIdentifier:(NSString *)identifier {
  GKPlayer *p = [self new];
  p->_guest = YES;
  p->_name = [identifier copy];
  p->_key = [NSString stringWithFormat:@"%@/guest/%@", ApxGKMe() ?: @"", identifier];
  return p;
}
+ (void)loadPlayersForIdentifiers:(NSArray<NSString *> *)identifiers withCompletionHandler:(void (^)(NSArray<GKPlayer *> *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  NSMutableArray *people = [NSMutableArray array];
  for (NSString *key in identifiers) if (nameOf(key)) [people addObject:ApxGKPerson(key)];
  ApxOnMain(^{ done(people, people.count == identifiers.count ? nil : ApxGKError(GKErrorInvalidPlayer)); });
}
- (NSString *)gamePlayerID { return _key ?: @""; }
- (NSString *)teamPlayerID { return _key ? [@"T" stringByAppendingString:[self.gamePlayerID substringFromIndex:MIN(1, _key.length)]] : @""; }
- (NSString *)playerID { return self.gamePlayerID; }
- (NSString *)alias { return _name ?: @""; }
- (NSString *)displayName { return self.alias; }
- (NSString *)guestIdentifier { return _guest ? _name : nil; }
- (BOOL)scopedIDsArePersistent { return !_guest; }
- (BOOL)isFriend {
  __block BOOL yes = NO;
  NSString *key = self.gamePlayerID;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { yes = [mine[@"friends"] containsObject:key]; });
  return yes;
}
- (BOOL)isInvitable { return self.isFriend; }
- (void)loadPhotoForSize:(GKPhotoSize)size withCompletionHandler:(void (^)(UIImage *, NSError *))done {
  if (!done) return;
  if (!_key.length) return ApxOnMain(^{ done(nil, ApxGKError(GKErrorPlayerPhotoFailure)); });
  NSString *name = self.alias;
  ApxOnMain(^{ done(ApxGKPicture(name, size == GKPhotoSizeSmall ? 64 : 128), nil); });  // UNDOCUMENTED: the sizes
}
- (id)copyWithZone:(NSZone *)zone { return self; }  // apps have players as keys
- (NSUInteger)hash { return self.gamePlayerID.hash; }
- (BOOL)isEqual:(id)o { return self == o || ([o isKindOfClass:GKPlayer.class] && [((GKPlayer *)o).gamePlayerID isEqual:self.gamePlayerID]); }
- (NSString *)description { return [NSString stringWithFormat:@"<%@ %p> %@ (%@)", self.class, self, self.alias, self.gamePlayerID]; }
@end

// ---- The local player ----
@implementation GKLocalPlayer {
  NSHashTable *_listeners;
}
@synthesize authenticateHandler = _authenticateHandler;
+ (GKLocalPlayer *)localPlayer {
  static GKLocalPlayer *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    one = [super new];
    one->_listeners = [NSHashTable weakObjectsHashTable];
  });
  return one;
}
- (NSString *)gamePlayerID { return (gReady ? ApxGKMe() : nil) ?: @""; }
- (NSString *)teamPlayerID {
  NSString *key = self.gamePlayerID;
  return key.length ? [@"T" stringByAppendingString:[key substringFromIndex:1]] : @"";
}
- (NSString *)alias { return self.authenticated ? nameOf(ApxGKMe()) ?: @"" : @""; }
- (BOOL)isAuthenticated { return gReady && ApxGKMe(); }
- (void)loadPhotoForSize:(GKPhotoSize)size withCompletionHandler:(void (^)(UIImage *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  NSString *name = self.alias;
  ApxOnMain(^{ done(ApxGKPicture(name, size == GKPhotoSizeSmall ? 64 : 128), nil); });
}
static BOOL flag(NSString *key) {
  __block BOOL yes;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { yes = [mine[key] boolValue]; });
  return yes;
}
- (BOOL)isUnderage { return flag(@"underage"); }
- (BOOL)isMultiplayerGamingRestricted { return flag(@"multiplayer"); }
- (BOOL)isPersonalizedCommunicationRestricted { return flag(@"communication"); }
- (void)setAuthenticateHandler:(void (^)(UIViewController *, NSError *))handler {
  @synchronized(self) { _authenticateHandler = [handler copy]; }
  if (handler) ApxOnMain(^{ [self _apxBegin]; });
}
- (void (^)(UIViewController *, NSError *))authenticateHandler {
  @synchronized(self) { return _authenticateHandler; }
}
- (void)_apxBegin {
  if (ApxGKMe()) {
    gReady = YES;
    if (self.authenticateHandler) self.authenticateHandler(nil, nil);
    [self _apxChanged];
  } else if (self.authenticateHandler) {
    self.authenticateHandler(ApxGKSignInScreen(), nil);
  }
}
- (void)_apxChanged {
  ApxGKPointUpdate();
  [NSNotificationCenter.defaultCenter postNotificationName:GKPlayerAuthenticationDidChangeNotificationName object:self];
}
- (void)authenticateWithCompletionHandler:(void (^)(NSError *))done {  // the form of iOS 4 and 5, which showed the question itself
  self.authenticateHandler = ^(UIViewController *vc, NSError *error) {
    if (vc) [ApxGKPresenter() presentViewController:vc animated:YES completion:nil];
    else if (done) done(error);
  };
}
- (void)fetchItemsForIdentityVerificationSignature:(void (^)(NSURL *, NSData *, NSData *, uint64_t, NSError *))done {
  apx_gap("GameKit: nobody can sign who the player is, as only Apple's servers have the key");
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, nil, nil, 0, e); } : nil) || !done) return;
  ApxOnMain(^{ done(nil, nil, nil, 0, ApxGKError(GKErrorCommunicationsFailure)); });
}

// Friends. Whether the game may see them is a question of its own, kept with the account.
static NSString *const kFriendsUsage = @"NSGKFriendListUsageDescription";
- (void)loadFriendsAuthorizationStatus:(void (^)(GKFriendsAuthorizationStatus, NSError *))done {
  if (ApxGKRefused(^(NSError *e) { done(GKFriendsAuthorizationStatusNotDetermined, e); })) return;
  __block NSInteger answer;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { answer = [mine[@"friendsAnswer"] integerValue]; });
  NSError *e = ApxUsage(kFriendsUsage).length ? nil : ApxGKError(GKErrorFriendListDescriptionMissing);
  ApxOnMain(^{ done(e ? GKFriendsAuthorizationStatusNotDetermined : (GKFriendsAuthorizationStatus)answer, e); });
}
- (void)loadFriends:(void (^)(NSArray<GKPlayer *> *, NSError *))done {
  NSString *asked = ApxGKMe();
  [self loadFriendsAuthorizationStatus:^(GKFriendsAuthorizationStatus status, NSError *e) {
    if (e) return done(nil, e);
    if (status == GKFriendsAuthorizationStatusAuthorized) return done(ApxGKFriends(), nil);
    if (status == GKFriendsAuthorizationStatusRestricted) return done(nil, ApxGKError(GKErrorFriendListRestricted));
    if (status == GKFriendsAuthorizationStatusDenied) return done(nil, ApxGKError(GKErrorFriendListDenied));
    ApxSystemAlert([NSString stringWithFormat:@"“%@” Would Like to Access Your Game Center Friends", ApxAppName()], ApxUsage(kFriendsUsage), @[ @"Don’t Allow", @"Allow" ], ^(NSInteger i) {
      if (![asked isEqual:ApxGKMe()]) return done(nil, ApxGKError(GKErrorNotAuthenticated));  // the answer is not of who is signed in now
      ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
        mine[@"friendsAnswer"] = @(i ? GKFriendsAuthorizationStatusAuthorized : GKFriendsAuthorizationStatusDenied);
      });
      if (i) done(ApxGKFriends(), nil);
      else done(nil, ApxGKError(GKErrorFriendListDenied));
    });
  }];
}
- (void)loadFriendsWithIdentifiers:(NSArray<NSString *> *)identifiers completionHandler:(void (^)(NSArray<GKPlayer *> *, NSError *))done {
  [self loadFriends:^(NSArray<GKPlayer *> *friends, NSError *error) {
    done([friends filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(GKPlayer *p, NSDictionary *b) { return [identifiers containsObject:p.gamePlayerID]; }]], error);
  }];
}
- (void)loadChallengableFriendsWithCompletionHandler:(void (^)(NSArray<GKPlayer *> *, NSError *))done { [self loadRecentPlayersWithCompletionHandler:done]; }
- (void)loadRecentPlayersWithCompletionHandler:(void (^)(NSArray<GKPlayer *> *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  ApxOnMain(^{ done(ApxGKFriends(), nil); });
}
- (BOOL)isPresentingFriendRequestViewController { return NO; }
- (BOOL)presentFriendRequestCreatorFromViewController:(UIViewController *)vc error:(NSError **)error {
  apx_gap("GameKit: a friend request goes out as a message, and there is nobody to get it: `gamecenter friend add NAME`");
  if (error) *error = ApxGKError(self.authenticated ? GKErrorFriendRequestNotAvailable : GKErrorNotAuthenticated);
  return NO;
}
- (void)loadDefaultLeaderboardIdentifierWithCompletionHandler:(void (^)(NSString *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  __block NSString *board;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) { board = mine[@"defaultBoard"]; });
  ApxOnMain(^{ done(board, nil); });
}
- (void)setDefaultLeaderboardIdentifier:(NSString *)board completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) { mine[@"defaultBoard"] = [board copy]; });
  if (done) ApxOnMain(^{ done(nil); });
}

- (void)registerListener:(id<GKLocalPlayerListener>)listener {
  @synchronized(_listeners) { if (listener) [_listeners addObject:listener]; }
}
- (void)unregisterListener:(id<GKLocalPlayerListener>)listener {
  @synchronized(_listeners) { [_listeners removeObject:listener]; }
}
- (void)unregisterAllListeners {
  @synchronized(_listeners) { [_listeners removeAllObjects]; }
}
- (NSArray *)_apxListeners {
  @synchronized(_listeners) { return _listeners.allObjects; }
}

// ---- Saved games ----
- (void)fetchSavedGamesWithCompletionHandler:(void (^)(NSArray<GKSavedGame *> *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil) || !done) return;
  ApxOnMain(^{ done(ApxGKSaves(nil), nil); });
}
static NSString *const kOwnDevice = @"";  // what is kept for this device's name, which `device` may change
static void put(NSString *name, NSData *data, NSString *device) {
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
    [ApxGKArray(mine, @"saves") addObject:[@{@"id" : NSUUID.UUID.UUIDString, @"name" : name, @"data" : data, @"date" : NSDate.date, @"device" : device} mutableCopy]];
  });
}
static void drop(BOOL (^which)(NSDictionary *save)) {
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
    NSMutableArray *saves = ApxGKArray(mine, @"saves");
    [saves removeObjectsAtIndexes:[saves indexesOfObjectsPassingTest:^BOOL(NSDictionary *s, NSUInteger i, BOOL *stop) { return which(s); }]];
  });
}
- (void)saveGameData:(NSData *)data withName:(NSString *)name completionHandler:(void (^)(GKSavedGame *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil)) return;
  if (!data || !name.length) {
    if (done) ApxOnMain(^{ done(nil, ApxGKError(GKErrorInvalidParameter)); });
    return;
  }
  NSData *copy = [data copy];
  NSString *named = [name copy];
  drop(^BOOL(NSDictionary *s) { return [s[@"name"] isEqual:named] && [s[@"device"] isEqual:kOwnDevice]; });  // a conflict stays until it is resolved
  put(named, copy, kOwnDevice);
  GKSavedGame *saved = ApxGKSaves(named).lastObject;
  if (done) ApxOnMain(^{ done(saved, nil); });
}
- (void)deleteSavedGamesWithName:(NSString *)name completionHandler:(void (^)(NSError *))done {
  if (ApxGKRefused(done)) return;
  drop(^BOOL(NSDictionary *s) { return [s[@"name"] isEqual:name]; });
  if (done) ApxOnMain(^{ done(nil); });
}
- (void)resolveConflictingSavedGames:(NSArray<GKSavedGame *> *)games withData:(NSData *)data completionHandler:(void (^)(NSArray<GKSavedGame *> *, NSError *))done {
  if (ApxGKRefused(done ? ^(NSError *e) { done(nil, e); } : nil)) return;
  NSSet *names = [NSSet setWithArray:[games valueForKey:@"name"] ?: @[]], *which = [NSSet setWithArray:[games valueForKey:@"_apxID"] ?: @[]];
  if (names.count != 1 || !data) {
    if (done) ApxOnMain(^{ done(nil, ApxGKError(GKErrorInvalidParameter)); });
    return;
  }
  drop(^BOOL(NSDictionary *s) { return [which containsObject:s[@"id"]]; });
  put(names.anyObject, [data copy], kOwnDevice);
  NSArray *left = ApxGKSaves(names.anyObject);  // also those that were in conflict and not in the list
  if (done) ApxOnMain(^{ done(left, nil); });
}
@end

@implementation GKSavedGame {
  NSString *_id;
}
@synthesize name = _name, deviceName = _deviceName, modificationDate = _modificationDate;
- (NSString *)_apxID { return _id; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)loadDataWithCompletionHandler:(void (^)(NSData *, NSError *))done {
  if (!done) return;
  __block NSData *data;
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) {
    for (NSDictionary *s in mine[@"saves"]) if ([s[@"id"] isEqual:self->_id]) data = s[@"data"];
  });
  ApxOnMain(^{ done(data, data ? nil : ApxGKError(GKErrorUnknown)); });  // UNDOCUMENTED: the error for one that was deleted
}
+ (GKSavedGame *)_apxOf:(NSDictionary *)s device:(NSString *)device {
  GKSavedGame *g = [self new];
  g->_id = s[@"id"];
  g->_name = s[@"name"];
  g->_modificationDate = s[@"date"];
  g->_deviceName = [s[@"device"] length] ? s[@"device"] : device;
  return g;
}
@end
NSArray<GKSavedGame *> *ApxGKSaves(NSString *name) {
  NSString *device = UIDevice.currentDevice.name;
  NSMutableArray *found = [NSMutableArray array];
  ApxGKRead(^(NSDictionary *all, NSDictionary *mine) {
    for (NSDictionary *s in mine[@"saves"]) if (!name || [s[@"name"] isEqual:name]) [found addObject:[GKSavedGame _apxOf:s device:device]];
  });
  return found;
}
void ApxGKSaveElsewhere(NSString *name, NSData *data) {
  NSString *other = @"Other iPhone";
  drop(^BOOL(NSDictionary *s) { return [s[@"name"] isEqual:name] && [s[@"device"] isEqual:other]; });
  put(name, data, other);
  NSArray<GKSavedGame *> *all = ApxGKSaves(name);
  GKLocalPlayer *me = GKLocalPlayer.localPlayer;
  if (all.count > 1) ApxGKTell(@selector(player:hasConflictingSavedGames:), ^(id l) { [l player:me hasConflictingSavedGames:all]; });
  else ApxGKTell(@selector(player:didModifySavedGame:), ^(id l) { [l player:me didModifySavedGame:all.firstObject]; });
}

void ApxGKTell(SEL selector, void (^call)(id)) {
  ApxOnMain(^{
    for (id l in [GKLocalPlayer.localPlayer _apxListeners]) if ([l respondsToSelector:selector]) call(l);
  });
}
void ApxGKSign(NSString *name) {
  NSString *key = name ? ApxGKKey(name) : nil;
  if (key == ApxGKMe() || [key isEqual:ApxGKMe()]) return;
  BOOL was = GKLocalPlayer.localPlayer.authenticated;
  ApxGKMatchesOver();
  ApxGKWrite(^(NSMutableDictionary *all, NSMutableDictionary *mine) {
    if (key) ApxGKDictionary(all, @"players")[key] = name;
    all[@"me"] = key;
  });
  GKLocalPlayer *me = GKLocalPlayer.localPlayer;
  ApxGKSignInOver();
  if (key && me.authenticateHandler) return [me _apxBegin];
  // Signed out: the game hears of it with the notification, and its handler gets the screen to sign in again.
  if (was) [me _apxChanged];
  if (!key && me.authenticateHandler) me.authenticateHandler(ApxGKSignInScreen(), nil);
}
