// Game Center without its servers: who is signed in, friends, scores, achievements, saved games and turn-based matches are in the app's own container
// (Library/.apksim/gamecenter.plist). The control command `gamecenter` signs in and plays the other people.
#ifndef APX_GK_PRIVATE_H
#define APX_GK_PRIVATE_H
#import <GameKit/GameKit.h>
#import "ApxSystem_Private.h"
#import "apx.h"

NSError *ApxGKError(GKErrorCode code);

// ---- The store ----
// `all`: boards, sets, awards, activities and challenges (what `gamecenter define` says, by identifier), players (names by identifier), scores, and
// `accounts`, one for each name that has signed in. `mine`: the account of who is signed in, or nil. Neither block may call out of this framework.
void ApxGKRead(void (^block)(NSDictionary *all, NSDictionary *mine));
void ApxGKWrite(void (^block)(NSMutableDictionary *all, NSMutableDictionary *mine));
NSMutableDictionary *ApxGKDictionary(NSMutableDictionary *in, NSString *key);  // made when it is not there
NSMutableArray *ApxGKArray(NSMutableDictionary *in, NSString *key);
// The error of a call that needs a player, or nil. With one, `done` is called with it later.
BOOL ApxGKRefused(void (^done)(NSError *));

// ---- Players ----
@interface GKPlayer () {
 @public
  NSString *_key, *_name;
  BOOL _guest;
}
@end
NSString *ApxGKKey(NSString *name);  // the identifier that a name has everywhere, so the same person is known in every runner
GKPlayer *ApxGKPerson(NSString *key);  // the local player for its own key; never nil
GKPlayer *ApxGKNamed(NSString *name);  // and keeps the name
NSString *ApxGKMe(void);  // the local player's identifier, or nil
NSArray<GKPlayer *> *ApxGKFriends(void);
UIImage *ApxGKPicture(NSString *name, CGFloat side);  // the first letter on a colour
void ApxGKSign(NSString *name);  // in, or with nil out; on the main thread
void ApxGKMatchesOver(void);     // ends the search and the matches of who was signed in; on the main thread
void ApxGKTell(SEL selector, void (^call)(id listener));  // to those listeners that have the method; on the main thread
NSArray<GKSavedGame *> *ApxGKSaves(NSString *name);  // nil: all
void ApxGKSaveElsewhere(NSString *name, NSData *data);  // on another device of the player's

// ---- Scores and achievements ----
@interface GKLeaderboardEntry () {
 @public
  GKPlayer *_player;
  NSInteger _rank, _score;
  NSUInteger _context;
  NSDate *_date;
  NSString *_board;
}
@end
@interface GKLeaderboard ()
+ (GKLeaderboard *)_apxOf:(NSString *)identifier;
- (NSArray<GKLeaderboardEntry *> *)_apxEntries:(GKLeaderboardTimeScope)time friends:(BOOL)friends;  // all, the best one first
@end
void ApxGKScore(NSString *board, NSString *player, NSInteger value, NSUInteger context);
void ApxGKAward(NSString *identifier, double percent, BOOL banner);
void ApxGKBanner(NSString *title, NSString *message, double seconds, void (^done)(void));
@interface GKAchievementDescription ()
+ (NSArray<GKAchievementDescription *> *)_apxAll;
@end
@interface GKAchievement ()
+ (NSArray<GKAchievement *> *)_apxAll;
@end
@interface GKGameActivityDefinition ()
+ (NSArray<GKGameActivityDefinition *> *)_apxAll;
@end
NSString *ApxGKChallenge(NSString *from, NSString *what, NSString *value, NSString *message);  // the reply of the command

// ---- Matches ----
NSString *ApxGKRequestError(GKMatchRequest *r);  // nil: it is a proper one
NSArray<GKTurnBasedMatch *> *ApxGKTurnMatches(void);
NSString *ApxGKTurnCommand(NSArray<NSString *> *words);
NSString *ApxGKMatchCommand(NSArray<NSString *> *words);
NSString *ApxGKInviteCommand(NSString *name);
NSData *ApxGKBytes(NSString *word);  // hex:0011 or a text
NSString *ApxGKShown(NSData *d);     // the same the other way

// ---- Screens ----
UIViewController *ApxGKSignInScreen(void);
void ApxGKSignInOver(void);
void ApxGKPointUpdate(void);
UIViewController *ApxGKPresenter(void);  // the topmost controller of the app
@interface ApxGKList : UITableViewController  // rows of a title, a text on the right and what a tap does
- (void)apxSection:(NSString *)title;
- (void)apxRow:(NSString *)title value:(NSString *)value tap:(void (^)(void))tap;
- (void)apxClear;
@end
#endif
