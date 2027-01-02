// From the public documentation (frameworks/System/GameKit). Numbers of the enumerations are UNDOCUMENTED: they are in the order of the pages.
#ifndef GAMEKIT_H
#define GAMEKIT_H
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class GKPlayer, GKLocalPlayer, GKLeaderboard, GKLeaderboardEntry, GKLeaderboardScore, GKAchievement, GKChallenge, GKScore, GKSavedGame, GKMatch, GKMatchRequest,
    GKInvite, GKVoiceChat, GKTurnBasedMatch, GKTurnBasedParticipant, GKTurnBasedExchange, GKTurnBasedExchangeReply, GKGameActivity, GKGameActivityDefinition;
@protocol GKLocalPlayerListener, GKMatchDelegate, GKGameCenterControllerDelegate, GKMatchmakerViewControllerDelegate, GKTurnBasedMatchmakerViewControllerDelegate;

FOUNDATION_EXPORT NSErrorDomain const GKErrorDomain;
typedef NS_ERROR_ENUM(GKErrorDomain, GKErrorCode) {
  GKErrorGameUnrecognized = 1, GKErrorNotSupported, GKErrorAppUnlisted, GKErrorUnknown, GKErrorCancelled, GKErrorCommunicationsFailure, GKErrorInvalidPlayer,
  GKErrorInvalidParameter, GKErrorGameSessionRequestInvalid, GKErrorAPINotAvailable, GKErrorConnectionTimeout, GKErrorAPIObsolete, GKErrorUserDenied,
  GKErrorInvalidCredentials, GKErrorNotAuthenticated, GKErrorAuthenticationInProgress, GKErrorParentalControlsBlocked, GKErrorPlayerStatusExceedsMaximumLength,
  GKErrorPlayerStatusInvalid, GKErrorUnderage, GKErrorPlayerPhotoFailure, GKErrorUbiquityContainerUnavailable, GKErrorNotAuthorized, GKErrorICloudUnavailable,
  GKErrorLockdownMode, GKErrorFriendListDescriptionMissing, GKErrorFriendListRestricted, GKErrorFriendListDenied, GKErrorFriendRequestNotAvailable,
  GKErrorMatchRequestInvalid, GKErrorUnexpectedConnection, GKErrorInvitationsDisabled, GKErrorMatchNotConnected, GKErrorRestrictedToAutomatch,
  GKErrorTurnBasedMatchDataTooLarge, GKErrorTurnBasedTooManySessions, GKErrorTurnBasedInvalidParticipant, GKErrorTurnBasedInvalidTurn, GKErrorTurnBasedInvalidState,
  GKErrorScoreNotSet, GKErrorChallengeInvalid, GKErrorDebugMode
};

// ---- Players ----
FOUNDATION_EXPORT NSNotificationName const GKPlayerAuthenticationDidChangeNotificationName;
FOUNDATION_EXPORT NSNotificationName const GKPlayerDidChangeNotificationName;
FOUNDATION_EXPORT NSString *const GKPlayerIDNoLongerAvailable;
typedef NS_ENUM(NSInteger, GKPhotoSize) { GKPhotoSizeSmall = 0, GKPhotoSizeNormal } NS_SWIFT_NAME(GKPlayer.PhotoSize);
typedef NS_ENUM(NSInteger, GKFriendsAuthorizationStatus) {
  GKFriendsAuthorizationStatusNotDetermined = 0, GKFriendsAuthorizationStatusRestricted, GKFriendsAuthorizationStatusDenied, GKFriendsAuthorizationStatusAuthorized
};
@interface GKBasePlayer : NSObject
@property (readonly, nullable, nonatomic) NSString *playerID;
@property (nullable, readonly) NSString *displayName;
@end
@interface GKPlayer : GKBasePlayer
@property (readonly, retain, nonatomic) NSString *gamePlayerID;
@property (readonly, retain, nonatomic) NSString *teamPlayerID;
@property (readonly, copy, nonatomic) NSString *alias;
@property (readonly) NSString *displayName;
@property (readonly, retain, nonatomic) NSString *playerID;
@property (readonly, nonatomic) BOOL isInvitable;
@property (readonly, nonatomic) BOOL isFriend;
@property (readonly, nullable) NSString *guestIdentifier;
- (BOOL)scopedIDsArePersistent;
- (void)loadPhotoForSize:(GKPhotoSize)size withCompletionHandler:(void (^_Nullable)(UIImage *_Nullable photo, NSError *_Nullable error))completionHandler;
+ (instancetype)anonymousGuestPlayerWithIdentifier:(NSString *)guestIdentifier;
+ (void)loadPlayersForIdentifiers:(NSArray<NSString *> *)identifiers withCompletionHandler:(void (^_Nullable)(NSArray<GKPlayer *> *_Nullable players, NSError *_Nullable error))completionHandler;
@end

@interface GKLocalPlayer : GKPlayer
@property (class, readonly, nonnull, nonatomic) GKLocalPlayer *localPlayer NS_SWIFT_NAME(local);
@property (copy, nullable, nonatomic) void (^authenticateHandler)(UIViewController *_Nullable viewController, NSError *_Nullable error);
@property (readonly, getter=isAuthenticated, nonatomic) BOOL authenticated;
@property (readonly, getter=isUnderage, nonatomic) BOOL underage;
@property (readonly, getter=isMultiplayerGamingRestricted, nonatomic) BOOL multiplayerGamingRestricted;
@property (readonly, getter=isPersonalizedCommunicationRestricted, nonatomic) BOOL personalizedCommunicationRestricted;
@property (readonly, nonatomic) BOOL isPresentingFriendRequestViewController;
- (void)authenticateWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)fetchItemsForIdentityVerificationSignature:(void (^_Nullable)(NSURL *_Nullable publicKeyURL, NSData *_Nullable signature, NSData *_Nullable salt, uint64_t timestamp, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(fetchItems(forIdentityVerificationSignature:));
- (void)loadFriendsAuthorizationStatus:(void (^)(GKFriendsAuthorizationStatus authorizationStatus, NSError *_Nullable error))completionHandler;
- (void)loadFriends:(void (^)(NSArray<GKPlayer *> *_Nullable friends, NSError *_Nullable error))completionHandler;
- (void)loadFriendsWithIdentifiers:(NSArray<NSString *> *)identifiers completionHandler:(void (^)(NSArray<GKPlayer *> *_Nullable friends, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(loadFriends(identifiedBy:completionHandler:));
- (void)loadChallengableFriendsWithCompletionHandler:(void (^_Nullable)(NSArray<GKPlayer *> *_Nullable challengableFriends, NSError *_Nullable error))completionHandler;
- (void)loadRecentPlayersWithCompletionHandler:(void (^_Nullable)(NSArray<GKPlayer *> *_Nullable recentPlayers, NSError *_Nullable error))completionHandler;
- (BOOL)presentFriendRequestCreatorFromViewController:(UIViewController *)viewController error:(NSError **)error NS_SWIFT_NAME(presentFriendRequestCreator(from:));
- (void)loadDefaultLeaderboardIdentifierWithCompletionHandler:(void (^_Nullable)(NSString *_Nullable leaderboardIdentifier, NSError *_Nullable error))completionHandler;
- (void)setDefaultLeaderboardIdentifier:(NSString *)leaderboardIdentifier completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)registerListener:(id<GKLocalPlayerListener>)listener NS_SWIFT_NAME(register(_:));
- (void)unregisterListener:(id<GKLocalPlayerListener>)listener;
- (void)unregisterAllListeners;
- (void)fetchSavedGamesWithCompletionHandler:(void (^_Nullable)(NSArray<GKSavedGame *> *_Nullable savedGames, NSError *_Nullable error))handler;
- (void)saveGameData:(NSData *)data withName:(NSString *)name completionHandler:(void (^_Nullable)(GKSavedGame *_Nullable savedGame, NSError *_Nullable error))handler;
- (void)deleteSavedGamesWithName:(NSString *)name completionHandler:(void (^_Nullable)(NSError *_Nullable error))handler;
- (void)resolveConflictingSavedGames:(NSArray<GKSavedGame *> *)conflictingSavedGames withData:(NSData *)data
                   completionHandler:(void (^_Nullable)(NSArray<GKSavedGame *> *_Nullable savedGames, NSError *_Nullable error))handler;
@end

@interface GKSavedGame : NSObject <NSCopying>
@property (readonly, nullable) NSString *name;
@property (readonly, nullable) NSString *deviceName;
@property (readonly, nullable) NSDate *modificationDate;
- (void)loadDataWithCompletionHandler:(void (^_Nullable)(NSData *_Nullable data, NSError *_Nullable error))handler;
@end

// ---- Leaderboards ----
typedef NS_ENUM(NSInteger, GKLeaderboardTimeScope) { GKLeaderboardTimeScopeToday = 0, GKLeaderboardTimeScopeWeek, GKLeaderboardTimeScopeAllTime } NS_SWIFT_NAME(GKLeaderboard.TimeScope);
typedef NS_ENUM(NSInteger, GKLeaderboardPlayerScope) { GKLeaderboardPlayerScopeGlobal = 0, GKLeaderboardPlayerScopeFriendsOnly } NS_SWIFT_NAME(GKLeaderboard.PlayerScope);
typedef NS_ENUM(NSInteger, GKLeaderboardType) { GKLeaderboardTypeClassic = 0, GKLeaderboardTypeRecurring } NS_SWIFT_NAME(GKLeaderboard.LeaderboardType);
typedef NS_ENUM(NSUInteger, GKReleaseState) { GKReleaseStateUnknown = 0, GKReleaseStatePrereleased, GKReleaseStateReleased };
typedef void (^GKChallengeComposeCompletionBlock)(UIViewController *composeController, BOOL didIssueChallenge, NSArray<NSString *> *_Nullable sentPlayerIDs);
typedef void (^GKChallengeComposeHandler)(UIViewController *composeController, BOOL didIssueChallenge, NSArray<GKPlayer *> *_Nullable sentPlayers);
@interface GKLeaderboard : NSObject
@property (readonly, nullable, copy, nonatomic) NSString *title;
@property (readonly, nullable, nonatomic) NSString *groupIdentifier;
@property (readonly, nonatomic) NSString *baseLeaderboardID;
@property (readonly, nonatomic) GKLeaderboardType type;
@property (readonly, nullable, nonatomic) NSDate *startDate;
@property (readonly, nullable, nonatomic) NSDate *nextStartDate;
@property (readonly, nonatomic) NSTimeInterval duration;
@property (readonly, copy, nonatomic) NSString *leaderboardDescription;
@property (readonly, nonatomic) GKReleaseState releaseState;
@property (readonly, copy, nonatomic) NSString *activityIdentifier;
@property (readonly, nonatomic) NSDictionary<NSString *, NSString *> *activityProperties;
@property (readonly, nonatomic) BOOL isHidden;
+ (void)loadLeaderboardsWithIDs:(nullable NSArray<NSString *> *)leaderboardIDs completionHandler:(void (^)(NSArray<GKLeaderboard *> *_Nullable leaderboards, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(loadLeaderboards(IDs:completionHandler:));
- (void)loadPreviousOccurrenceWithCompletionHandler:(void (^)(GKLeaderboard *_Nullable leaderboard, NSError *_Nullable error))completionHandler;
- (void)loadImageWithCompletionHandler:(void (^_Nullable)(UIImage *_Nullable image, NSError *_Nullable error))completionHandler;
+ (void)submitScore:(NSInteger)score context:(NSUInteger)context player:(GKPlayer *)player leaderboardIDs:(NSArray<NSString *> *)leaderboardIDs completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)submitScore:(NSInteger)score context:(NSUInteger)context player:(GKPlayer *)player completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)loadEntriesForPlayerScope:(GKLeaderboardPlayerScope)playerScope timeScope:(GKLeaderboardTimeScope)timeScope range:(NSRange)range
                completionHandler:(void (^)(GKLeaderboardEntry *_Nullable localPlayerEntry, NSArray<GKLeaderboardEntry *> *_Nullable entries, NSInteger totalPlayerCount, NSError *_Nullable error))completionHandler;
- (void)loadEntriesForPlayers:(NSArray<GKPlayer *> *)players timeScope:(GKLeaderboardTimeScope)timeScope
            completionHandler:(void (^)(GKLeaderboardEntry *_Nullable localPlayerEntry, NSArray<GKLeaderboardEntry *> *_Nullable entries, NSError *_Nullable error))completionHandler;
@end
NS_SWIFT_NAME(GKLeaderboard.Entry)
@interface GKLeaderboardEntry : NSObject
@property (strong, readonly, nonatomic) GKPlayer *player;
@property (readonly, nonatomic) NSInteger rank;
@property (readonly, nonatomic) NSInteger score;
@property (strong, readonly, nonatomic) NSString *formattedScore;
@property (readonly, nonatomic) NSUInteger context;
@property (strong, readonly, nonatomic) NSDate *date;
- (UIViewController *)challengeComposeControllerWithMessage:(nullable NSString *)message players:(nullable NSArray<GKPlayer *> *)players completionHandler:(nullable GKChallengeComposeCompletionBlock)completionHandler;
- (UIViewController *)challengeComposeControllerWithMessage:(nullable NSString *)message players:(nullable NSArray<GKPlayer *> *)players completion:(nullable GKChallengeComposeHandler)completionHandler;
@end
@interface GKLeaderboardScore : NSObject
@property (strong, nonatomic) GKPlayer *player;
@property (nonatomic) NSInteger value;
@property (nonatomic) NSUInteger context;
@property (strong, nonatomic) NSString *leaderboardID;
@end
@interface GKLeaderboardSet : NSObject <NSCoding, NSSecureCoding>
@property (copy, readonly, nonatomic) NSString *title;
@property (readonly, nullable, nonatomic) NSString *groupIdentifier;
@property (copy, nullable, nonatomic) NSString *identifier;
+ (void)loadLeaderboardSetsWithCompletionHandler:(void (^_Nullable)(NSArray<GKLeaderboardSet *> *_Nullable leaderboardSets, NSError *_Nullable error))completionHandler;
- (void)loadLeaderboardsWithHandler:(void (^)(NSArray<GKLeaderboard *> *_Nullable leaderboards, NSError *_Nullable error))handler;
- (void)loadLeaderboardsWithCompletionHandler:(void (^_Nullable)(NSArray<GKLeaderboard *> *_Nullable leaderboards, NSError *_Nullable error))completionHandler;
- (void)loadImageWithCompletionHandler:(void (^_Nullable)(UIImage *_Nullable image, NSError *_Nullable error))completionHandler;
@end
@interface GKScore : NSObject <NSCoding, NSSecureCoding>
@property (nonatomic) int64_t value;
@property (readonly, copy, nullable, nonatomic) NSString *formattedValue;
@property (copy, nonatomic) NSString *leaderboardIdentifier;
@property (copy, nullable, nonatomic) NSString *category;
@property (nonatomic) uint64_t context;
@property (readonly, retain, nonatomic) NSDate *date;
@property (readonly, retain, nullable, nonatomic) GKPlayer *player;
@property (readonly, retain, nullable, nonatomic) NSString *playerID;
@property (readonly, nonatomic) NSInteger rank;
@property (nonatomic) BOOL shouldSetDefaultLeaderboard;
- (instancetype)initWithLeaderboardIdentifier:(NSString *)identifier;
- (instancetype)initWithLeaderboardIdentifier:(NSString *)identifier player:(GKPlayer *)player;
- (instancetype)initWithCategory:(nullable NSString *)category;
- (void)reportScoreWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(report(completionHandler:));
+ (void)reportScores:(NSArray<GKScore *> *)scores withCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
+ (void)reportScores:(NSArray<GKScore *> *)scores withEligibleChallenges:(NSArray<GKChallenge *> *)challenges withCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
+ (void)reportLeaderboardScores:(NSArray<GKLeaderboardScore *> *)scores withEligibleChallenges:(NSArray<GKChallenge *> *)challenges withCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(report(_:withEligibleChallenges:withCompletionHandler:));
@end

// ---- Achievements ----
@interface GKAchievement : NSObject <NSCoding, NSSecureCoding>
@property (copy, nonatomic) NSString *identifier;
@property (nonatomic) double percentComplete;
@property (readonly, getter=isCompleted, nonatomic) BOOL completed;
@property (copy, readonly, nonatomic) NSDate *lastReportedDate;
@property (nonatomic) BOOL showsCompletionBanner;
@property (readonly, retain, nonatomic) GKPlayer *player;
+ (void)loadAchievementsWithCompletionHandler:(void (^_Nullable)(NSArray<GKAchievement *> *_Nullable achievements, NSError *_Nullable error))completionHandler;
+ (void)resetAchievementsWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (instancetype)initWithIdentifier:(NSString *)identifier;
- (instancetype)initWithIdentifier:(NSString *)identifier player:(GKPlayer *)player;
+ (void)reportAchievements:(NSArray<GKAchievement *> *)achievements withCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
+ (void)reportAchievements:(NSArray<GKAchievement *> *)achievements withEligibleChallenges:(NSArray<GKChallenge *> *)challenges withCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)reportAchievementWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(report(completionHandler:));
- (void)selectChallengeablePlayers:(NSArray<GKPlayer *> *)players withCompletionHandler:(void (^_Nullable)(NSArray<GKPlayer *> *_Nullable challengeablePlayers, NSError *_Nullable error))completionHandler;
- (UIViewController *)challengeComposeControllerWithMessage:(nullable NSString *)message players:(NSArray<GKPlayer *> *)players completionHandler:(nullable GKChallengeComposeCompletionBlock)completionHandler;
- (UIViewController *)challengeComposeControllerWithMessage:(nullable NSString *)message players:(NSArray<GKPlayer *> *)players completion:(nullable GKChallengeComposeHandler)completionHandler;
@end
@interface GKAchievementDescription : NSObject <NSCoding, NSSecureCoding>
@property (readonly, copy, nonatomic) NSString *identifier;
@property (readonly, copy, nonatomic) NSString *title;
@property (readonly, copy, nonatomic) NSString *achievedDescription;
@property (readonly, copy, nonatomic) NSString *unachievedDescription;
@property (readonly, nonatomic) NSInteger maximumPoints;
@property (readonly, getter=isHidden, nonatomic) BOOL hidden;
@property (readonly, getter=isReplayable, nonatomic) BOOL replayable;
@property (readonly, retain, nullable, nonatomic) NSString *groupIdentifier;
@property (readonly, retain, nullable, nonatomic) UIImage *image;
@property (readonly, copy, nonatomic) NSString *activityIdentifier;
@property (readonly, nonatomic) NSDictionary<NSString *, NSString *> *activityProperties;
@property (readonly, nonatomic) GKReleaseState releaseState;
+ (void)loadAchievementDescriptionsWithCompletionHandler:(void (^_Nullable)(NSArray<GKAchievementDescription *> *_Nullable descriptions, NSError *_Nullable error))completionHandler;
- (void)loadImageWithCompletionHandler:(void (^_Nullable)(UIImage *_Nullable image, NSError *_Nullable error))completionHandler;
+ (UIImage *)incompleteAchievementImage;
+ (UIImage *)placeholderCompletedAchievementImage;
@end
@interface GKNotificationBanner : NSObject
+ (void)showBannerWithTitle:(nullable NSString *)title message:(nullable NSString *)message completionHandler:(void (^_Nullable)(void))completionHandler;
+ (void)showBannerWithTitle:(nullable NSString *)title message:(nullable NSString *)message duration:(NSTimeInterval)duration completionHandler:(void (^_Nullable)(void))completionHandler;
@end

// ---- Challenges ----
typedef NS_ENUM(NSInteger, GKChallengeState) { GKChallengeStateInvalid = 0, GKChallengeStatePending, GKChallengeStateCompleted, GKChallengeStateDeclined };
@interface GKChallenge : NSObject <NSCoding, NSSecureCoding>
+ (void)loadReceivedChallengesWithCompletionHandler:(void (^_Nullable)(NSArray<GKChallenge *> *_Nullable challenges, NSError *_Nullable error))completionHandler;
- (void)decline;
@property (nonatomic, readonly, nullable, copy) GKPlayer *issuingPlayer;
@property (nonatomic, readonly, nullable, copy) GKPlayer *receivingPlayer;
@property (nonatomic, readonly, nullable, copy) NSString *issuingPlayerID;
@property (nonatomic, readonly, nullable, copy) NSString *receivingPlayerID;
@property (nonatomic, readonly) GKChallengeState state;
@property (nonatomic, readonly, retain) NSDate *issueDate;
@property (nonatomic, readonly, retain, nullable) NSDate *completionDate;
@property (nonatomic, readonly, copy, nullable) NSString *message;
@end
@interface GKScoreChallenge : GKChallenge
@property (nonatomic, readonly, retain, nullable) GKScore *score;
@property (nonatomic, readonly, retain, nullable) GKLeaderboardEntry *leaderboardEntry;
@end
@interface GKAchievementChallenge : GKChallenge
@property (nonatomic, readonly, retain, nullable) GKAchievement *achievement;
@end
@interface GKChallengeDefinition : NSObject
@property (readonly, copy, nonatomic) NSString *identifier;
@property (readonly, copy, nonatomic, nullable) NSString *groupIdentifier;
@property (readonly, copy, nonatomic) NSString *title;
@property (readonly, copy, nonatomic, nullable) NSString *details;
@property (readonly, copy, nonatomic) NSArray<NSDateComponents *> *durationOptions;
@property (readonly, nonatomic) BOOL isRepeatable;
@property (readonly, nonatomic, nullable) GKLeaderboard *leaderboard;
@property (readonly, nonatomic) GKReleaseState releaseState;
+ (void)loadChallengeDefinitionsWithCompletionHandler:(void (^)(NSArray<GKChallengeDefinition *> *_Nullable challengeDefinitions, NSError *_Nullable error))completionHandler;
- (void)hasActiveChallengesWithCompletionHandler:(void (^)(BOOL hasActiveChallenges, NSError *_Nullable error))completionHandler;
- (void)loadImageWithCompletionHandler:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completionHandler;
@end

// ---- The dashboard and the access point ----
typedef NS_ENUM(NSInteger, GKGameCenterViewControllerState) {
  GKGameCenterViewControllerStateDefault = 0, GKGameCenterViewControllerStateLeaderboards, GKGameCenterViewControllerStateAchievements, GKGameCenterViewControllerStateChallenges,
  GKGameCenterViewControllerStateLocalPlayerProfile, GKGameCenterViewControllerStateDashboard, GKGameCenterViewControllerStateLocalPlayerFriendsList
};
@interface GKGameCenterViewController : UINavigationController
@property (nonatomic, weak, nullable) id<GKGameCenterControllerDelegate> gameCenterDelegate;
@property (nonatomic) GKGameCenterViewControllerState viewState;
@property (nonatomic, strong, nullable) NSString *leaderboardIdentifier;
@property (nonatomic) GKLeaderboardTimeScope leaderboardTimeScope;
- (instancetype)initWithState:(GKGameCenterViewControllerState)state;
- (instancetype)initWithLeaderboardID:(NSString *)leaderboardID playerScope:(GKLeaderboardPlayerScope)playerScope timeScope:(GKLeaderboardTimeScope)timeScope;
- (instancetype)initWithLeaderboard:(GKLeaderboard *)leaderboard playerScope:(GKLeaderboardPlayerScope)playerScope;
- (instancetype)initWithLeaderboardSetID:(NSString *)leaderboardSetID;
- (instancetype)initWithAchievementID:(NSString *)achievementID;
- (instancetype)initWithPlayer:(GKPlayer *)player;
@end
@protocol GKGameCenterControllerDelegate <NSObject>
- (void)gameCenterViewControllerDidFinish:(GKGameCenterViewController *)gameCenterViewController;
@end
typedef NS_ENUM(NSInteger, GKAccessPointLocation) {
  GKAccessPointLocationTopLeading = 0, GKAccessPointLocationTopTrailing, GKAccessPointLocationBottomLeading, GKAccessPointLocationBottomTrailing
} NS_SWIFT_NAME(GKAccessPoint.Location);
@interface GKAccessPoint : NSObject
@property (class, readonly, nonatomic) GKAccessPoint *shared;
@property (getter=isActive, nonatomic) BOOL active;
@property (getter=isFocused, nonatomic) BOOL focused;
@property (readonly, getter=isVisible) BOOL visible;
@property (readonly) BOOL isPresentingGameCenter;
@property (nonatomic) BOOL showHighlights;
@property (nonatomic) GKAccessPointLocation location;
@property (readonly) CGRect frameInScreenCoordinates;
@property (weak, nullable) UIWindow *parentWindow;
- (void)triggerAccessPointWithHandler:(void (^)(void))handler NS_SWIFT_NAME(trigger(handler:));
- (void)triggerAccessPointWithState:(GKGameCenterViewControllerState)state handler:(void (^)(void))handler NS_SWIFT_NAME(trigger(state:handler:));
- (void)triggerAccessPointWithAchievementID:(NSString *)achievementID handler:(void (^_Nullable)(void))handler NS_SWIFT_NAME(trigger(achievementID:handler:));
- (void)triggerAccessPointWithLeaderboardSetID:(NSString *)leaderboardSetID handler:(void (^_Nullable)(void))handler NS_SWIFT_NAME(trigger(leaderboardSetID:handler:));
- (void)triggerAccessPointWithLeaderboardID:(NSString *)leaderboardID playerScope:(GKLeaderboardPlayerScope)playerScope timeScope:(GKLeaderboardTimeScope)timeScope handler:(void (^_Nullable)(void))handler
    NS_SWIFT_NAME(trigger(leaderboardID:playerScope:timeScope:handler:));
- (void)triggerAccessPointWithPlayer:(GKPlayer *)player handler:(void (^_Nullable)(void))handler NS_SWIFT_NAME(trigger(player:handler:));
- (void)triggerAccessPointWithChallengeDefinitionID:(NSString *)challengeDefinitionID handler:(void (^_Nullable)(void))handler NS_SWIFT_NAME(trigger(challengeDefinitionID:handler:));
- (void)triggerAccessPointWithGameActivityDefinitionID:(NSString *)gameActivityDefinitionID handler:(void (^_Nullable)(void))handler NS_SWIFT_NAME(trigger(gameActivityDefinitionID:handler:));
- (void)triggerAccessPointWithGameActivity:(GKGameActivity *)gameActivity handler:(void (^_Nullable)(void))handler NS_SWIFT_NAME(trigger(gameActivity:handler:));
- (void)triggerAccessPointForPlayTogetherWithHandler:(void (^_Nullable)(void))handler NS_SWIFT_NAME(triggerForPlayTogether(handler:));
- (void)triggerAccessPointForChallengesWithHandler:(void (^_Nullable)(void))handler NS_SWIFT_NAME(triggerForChallenges(handler:));
- (void)triggerAccessPointForFriendingWithHandler:(void (^_Nullable)(void))handler NS_SWIFT_NAME(triggerForFriending(handler:));
@end

// ---- Real-time matches ----
typedef NSDictionary<NSString *, id> GKMatchProperties;
typedef NS_ENUM(NSUInteger, GKMatchType) { GKMatchTypePeerToPeer = 0, GKMatchTypeHosted, GKMatchTypeTurnBased };
typedef NS_ENUM(NSInteger, GKInviteRecipientResponse) {
  GKInviteRecipientResponseAccepted = 0, GKInviteRecipientResponseDeclined, GKInviteRecipientResponseFailed, GKInviteRecipientResponseIncompatible,
  GKInviteRecipientResponseUnableToConnect, GKInviteRecipientResponseNoAnswer,
  GKInviteeResponseAccepted = GKInviteRecipientResponseAccepted, GKInviteeResponseDeclined = GKInviteRecipientResponseDeclined, GKInviteeResponseFailed = GKInviteRecipientResponseFailed,
  GKInviteeResponseIncompatible = GKInviteRecipientResponseIncompatible, GKInviteeResponseUnableToConnect = GKInviteRecipientResponseUnableToConnect,
  GKInviteeResponseNoAnswer = GKInviteRecipientResponseNoAnswer
};
typedef GKInviteRecipientResponse GKInviteeResponse;
@interface GKMatchRequest : NSObject
@property (nonatomic) NSUInteger minPlayers;
@property (nonatomic) NSUInteger maxPlayers;
@property (nonatomic) NSUInteger playerGroup;
@property (nonatomic) uint32_t playerAttributes;
@property (nonatomic, retain, nullable) NSArray<GKPlayer *> *recipients;
@property (nonatomic, copy, nullable) NSString *inviteMessage;
@property (nonatomic) NSUInteger defaultNumberOfPlayers;
@property (nonatomic) BOOL restrictToAutomatch;
@property (nonatomic, copy, nullable) void (^recipientResponseHandler)(GKPlayer *player, GKInviteRecipientResponse response);
@property (nonatomic, copy, nullable) NSString *queueName;
@property (nonatomic, copy, nullable) GKMatchProperties *properties;
@property (nonatomic, copy, nullable) NSDictionary<GKPlayer *, GKMatchProperties *> *recipientProperties;
+ (NSUInteger)maxPlayersAllowedForMatchOfType:(GKMatchType)matchType NS_SWIFT_NAME(maxPlayersAllowedForMatch(of:));
@end
@interface GKInvite : NSObject
@property (readonly, retain, nonatomic) GKPlayer *sender;
@property (readonly, getter=isHosted, nonatomic) BOOL hosted;
@property (readonly, nonatomic) NSUInteger playerGroup;
@property (readonly, nonatomic) uint32_t playerAttributes;
@end
@interface GKMatchedPlayers : NSObject
@property (nonatomic, readonly, nullable) GKMatchProperties *properties;
@property (nonatomic, readonly) NSArray<GKPlayer *> *players;
@property (nonatomic, readonly, nullable) NSDictionary<GKPlayer *, GKMatchProperties *> *playerProperties;
@end
@interface GKMatchmaker : NSObject
+ (GKMatchmaker *)sharedMatchmaker NS_SWIFT_NAME(shared());
- (void)matchForInvite:(GKInvite *)invite completionHandler:(void (^_Nullable)(GKMatch *_Nullable match, NSError *_Nullable error))completionHandler;
- (void)findMatchForRequest:(GKMatchRequest *)request withCompletionHandler:(void (^_Nullable)(GKMatch *_Nullable match, NSError *_Nullable error))completionHandler;
- (void)findPlayersForHostedRequest:(GKMatchRequest *)request withCompletionHandler:(void (^_Nullable)(NSArray<GKPlayer *> *_Nullable players, NSError *_Nullable error))completionHandler;
- (void)findMatchedPlayers:(GKMatchRequest *)request withCompletionHandler:(void (^)(GKMatchedPlayers *_Nullable matchedPlayers, NSError *_Nullable error))completionHandler;
- (void)addPlayersToMatch:(GKMatch *)match matchRequest:(GKMatchRequest *)matchRequest completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)cancel;
- (void)cancelPendingInviteToPlayer:(GKPlayer *)player;
- (void)finishMatchmakingForMatch:(GKMatch *)match;
- (void)queryPlayerGroupActivity:(NSUInteger)playerGroup withCompletionHandler:(void (^_Nullable)(NSInteger activity, NSError *_Nullable error))completionHandler;
- (void)queryActivityWithCompletionHandler:(void (^_Nullable)(NSInteger activity, NSError *_Nullable error))completionHandler;
- (void)queryQueueActivity:(NSString *)queueName withCompletionHandler:(void (^_Nullable)(NSInteger activity, NSError *_Nullable error))completionHandler;
- (void)startBrowsingForNearbyPlayersWithHandler:(void (^_Nullable)(GKPlayer *player, BOOL reachable))reachableHandler;
- (void)stopBrowsingForNearbyPlayers;
- (void)startGroupActivityWithPlayerHandler:(void (^)(GKPlayer *player))handler;
- (void)stopGroupActivity;
@end
typedef NS_ENUM(NSInteger, GKMatchSendDataMode) { GKMatchSendDataReliable = 0, GKMatchSendDataUnreliable } NS_SWIFT_NAME(GKMatch.SendDataMode);
typedef NS_ENUM(NSInteger, GKPlayerConnectionState) { GKPlayerStateUnknown = 0, GKPlayerStateConnected, GKPlayerStateDisconnected };
@interface GKMatch : NSObject
@property (nonatomic, readonly) NSArray<GKPlayer *> *players;
@property (nonatomic, weak, nullable) id<GKMatchDelegate> delegate;
@property (nonatomic, readonly) NSUInteger expectedPlayerCount;
@property (nonatomic, readonly, nullable) GKMatchProperties *properties;
@property (nonatomic, readonly, nullable) NSDictionary<GKPlayer *, GKMatchProperties *> *playerProperties;
- (BOOL)sendData:(NSData *)data toPlayers:(NSArray<GKPlayer *> *)players dataMode:(GKMatchSendDataMode)mode error:(NSError **)error;
- (BOOL)sendDataToAllPlayers:(NSData *)data withDataMode:(GKMatchSendDataMode)mode error:(NSError **)error;
- (void)disconnect;
- (nullable GKVoiceChat *)voiceChatWithName:(NSString *)name;
- (void)chooseBestHostingPlayerWithCompletionHandler:(void (^)(GKPlayer *_Nullable player))completionHandler;
- (void)rematchWithCompletionHandler:(void (^_Nullable)(GKMatch *_Nullable match, NSError *_Nullable error))completionHandler;
@end
@protocol GKMatchDelegate <NSObject>
@optional
- (void)match:(GKMatch *)match didReceiveData:(NSData *)data forRecipient:(GKPlayer *)recipient fromRemotePlayer:(GKPlayer *)player;
- (void)match:(GKMatch *)match didReceiveData:(NSData *)data fromRemotePlayer:(GKPlayer *)player;
- (void)match:(GKMatch *)match player:(GKPlayer *)player didChangeConnectionState:(GKPlayerConnectionState)state NS_SWIFT_NAME(match(_:player:didChange:));
- (void)match:(GKMatch *)match didFailWithError:(nullable NSError *)error;
- (BOOL)match:(GKMatch *)match shouldReinviteDisconnectedPlayer:(GKPlayer *)player;
@end
typedef NS_ENUM(NSInteger, GKVoiceChatPlayerState) {
  GKVoiceChatPlayerConnected = 0, GKVoiceChatPlayerDisconnected, GKVoiceChatPlayerSpeaking, GKVoiceChatPlayerSilent, GKVoiceChatPlayerConnecting
} NS_SWIFT_NAME(GKVoiceChat.PlayerState);
@interface GKVoiceChat : NSObject
+ (BOOL)isVoIPAllowed;
- (void)start;
- (void)stop;
- (void)setPlayer:(GKPlayer *)player muted:(BOOL)isMuted;
- (void)setMute:(BOOL)isMuted forPlayer:(NSString *)playerID;
@property (readonly, copy, nonatomic) NSString *name;
@property (getter=isActive, nonatomic) BOOL active;
@property (nonatomic) float volume;
@property (readonly, nonatomic) NSArray<GKPlayer *> *players;
@property (readonly, nonatomic, nullable) NSArray<NSString *> *playerIDs;
@property (copy, nonatomic) void (^playerStateUpdateHandler)(NSString *playerID, GKVoiceChatPlayerState state);
@property (copy, nonatomic) void (^playerVoiceChatStateDidChangeHandler)(GKPlayer *player, GKVoiceChatPlayerState state);
@end
typedef NS_ENUM(NSInteger, GKMatchmakingMode) { GKMatchmakingModeDefault = 0, GKMatchmakingModeNearbyOnly, GKMatchmakingModeAutomatchOnly, GKMatchmakingModeInviteOnly };
@interface GKMatchmakerViewController : UINavigationController
@property (nonatomic, weak, nullable) id<GKMatchmakerViewControllerDelegate> matchmakerDelegate;
@property (readonly, strong, nonatomic) GKMatchRequest *matchRequest;
@property (getter=isHosted, nonatomic) BOOL hosted;
@property (nonatomic) GKMatchmakingMode matchmakingMode;
@property (nonatomic) BOOL canStartWithMinimumPlayers;
- (nullable id)initWithMatchRequest:(GKMatchRequest *)request;
- (nullable id)initWithInvite:(GKInvite *)invite;
- (void)addPlayersToMatch:(GKMatch *)match;
- (void)setHostedPlayer:(GKPlayer *)player didConnect:(BOOL)connected;
@end
@protocol GKMatchmakerViewControllerDelegate <NSObject>
- (void)matchmakerViewControllerWasCancelled:(GKMatchmakerViewController *)viewController;
- (void)matchmakerViewController:(GKMatchmakerViewController *)viewController didFailWithError:(NSError *)error;
@optional
- (void)matchmakerViewController:(GKMatchmakerViewController *)viewController didFindMatch:(GKMatch *)match;
- (void)matchmakerViewController:(GKMatchmakerViewController *)viewController didFindHostedPlayers:(NSArray<GKPlayer *> *)players;
- (void)matchmakerViewController:(GKMatchmakerViewController *)viewController hostedPlayerDidAccept:(GKPlayer *)player;
- (void)matchmakerViewController:(GKMatchmakerViewController *)viewController getMatchPropertiesForRecipient:(GKPlayer *)recipient withCompletionHandler:(void (^)(GKMatchProperties *recipientProperties))completionHandler;
@end

// ---- Turn-based matches ----
FOUNDATION_EXPORT NSTimeInterval GKTurnTimeoutDefault;
FOUNDATION_EXPORT NSTimeInterval GKTurnTimeoutNone;
FOUNDATION_EXPORT NSTimeInterval GKExchangeTimeoutDefault;
FOUNDATION_EXPORT NSTimeInterval GKExchangeTimeoutNone;
typedef NS_ENUM(NSInteger, GKTurnBasedMatchStatus) {
  GKTurnBasedMatchStatusUnknown = 0, GKTurnBasedMatchStatusOpen, GKTurnBasedMatchStatusEnded, GKTurnBasedMatchStatusMatching
} NS_SWIFT_NAME(GKTurnBasedMatch.Status);
typedef NS_ENUM(NSInteger, GKTurnBasedParticipantStatus) {
  GKTurnBasedParticipantStatusUnknown = 0, GKTurnBasedParticipantStatusInvited, GKTurnBasedParticipantStatusDeclined, GKTurnBasedParticipantStatusMatching,
  GKTurnBasedParticipantStatusActive, GKTurnBasedParticipantStatusDone
} NS_SWIFT_NAME(GKTurnBasedParticipant.Status);
typedef NS_ENUM(NSInteger, GKTurnBasedMatchOutcome) {
  GKTurnBasedMatchOutcomeNone = 0, GKTurnBasedMatchOutcomeQuit, GKTurnBasedMatchOutcomeWon, GKTurnBasedMatchOutcomeLost, GKTurnBasedMatchOutcomeTied, GKTurnBasedMatchOutcomeTimeExpired,
  GKTurnBasedMatchOutcomeFirst, GKTurnBasedMatchOutcomeSecond, GKTurnBasedMatchOutcomeThird, GKTurnBasedMatchOutcomeFourth, GKTurnBasedMatchOutcomeCustomRange
} NS_SWIFT_NAME(GKTurnBasedMatch.Outcome);
typedef NS_ENUM(int8_t, GKTurnBasedExchangeStatus) {
  GKTurnBasedExchangeStatusUnknown = 0, GKTurnBasedExchangeStatusActive, GKTurnBasedExchangeStatusComplete, GKTurnBasedExchangeStatusResolved, GKTurnBasedExchangeStatusCanceled
};
@interface GKTurnBasedParticipant : NSObject
@property (readonly, retain, nullable, nonatomic) GKPlayer *player;
@property (readonly, copy, nullable) NSDate *lastTurnDate;
@property (readonly, nonatomic) GKTurnBasedParticipantStatus status;
@property (nonatomic) GKTurnBasedMatchOutcome matchOutcome;
@property (readonly, copy, nullable, nonatomic) NSDate *timeoutDate;
@end
@interface GKTurnBasedMatch : NSObject
@property (readonly, retain, nonatomic) NSString *matchID;
@property (readonly, retain, nonatomic) NSDate *creationDate;
@property (readonly, retain, nonatomic) NSArray<GKTurnBasedParticipant *> *participants;
@property (readonly, nonatomic) GKTurnBasedMatchStatus status;
@property (readonly, retain, nullable, nonatomic) GKTurnBasedParticipant *currentParticipant;
@property (readonly, retain, nullable, nonatomic) NSData *matchData;
@property (copy, nullable, nonatomic) NSString *message;
@property (readonly, nonatomic) NSUInteger matchDataMaximumSize;
@property (readonly, retain, nullable, nonatomic) NSArray<GKTurnBasedExchange *> *exchanges;
@property (readonly, retain, nullable, nonatomic) NSArray<GKTurnBasedExchange *> *activeExchanges;
@property (readonly, retain, nullable, nonatomic) NSArray<GKTurnBasedExchange *> *completedExchanges;
@property (readonly, nonatomic) NSUInteger exchangeDataMaximumSize;
@property (readonly, nonatomic) NSUInteger exchangeMaxInitiatedExchangesPerPlayer;
- (void)setLocalizableMessageWithKey:(NSString *)key arguments:(nullable NSArray<NSString *> *)arguments NS_SWIFT_NAME(setLocalizableMessageWithKey(_:arguments:));
+ (void)findMatchForRequest:(GKMatchRequest *)request withCompletionHandler:(void (^)(GKTurnBasedMatch *_Nullable match, NSError *_Nullable error))completionHandler NS_SWIFT_NAME(find(for:withCompletionHandler:));
+ (void)loadMatchesWithCompletionHandler:(void (^_Nullable)(NSArray<GKTurnBasedMatch *> *_Nullable matches, NSError *_Nullable error))completionHandler NS_SWIFT_NAME(loadMatches(completionHandler:));
+ (void)loadMatchWithID:(NSString *)matchID withCompletionHandler:(void (^_Nullable)(GKTurnBasedMatch *_Nullable match, NSError *_Nullable error))completionHandler NS_SWIFT_NAME(load(withID:withCompletionHandler:));
- (void)rematchWithCompletionHandler:(void (^_Nullable)(GKTurnBasedMatch *_Nullable match, NSError *_Nullable error))completionHandler;
- (void)acceptInviteWithCompletionHandler:(void (^_Nullable)(GKTurnBasedMatch *_Nullable match, NSError *_Nullable error))completionHandler;
- (void)declineInviteWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)removeWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)loadMatchDataWithCompletionHandler:(void (^_Nullable)(NSData *_Nullable matchData, NSError *_Nullable error))completionHandler;
- (void)endTurnWithNextParticipants:(NSArray<GKTurnBasedParticipant *> *)nextParticipants turnTimeout:(NSTimeInterval)timeout matchData:(NSData *)matchData completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(endTurn(withNextParticipants:turnTimeout:match:completionHandler:));
- (void)endTurnWithNextParticipant:(GKTurnBasedParticipant *)nextParticipant matchData:(NSData *)matchData completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(endTurn(withNextParticipant:match:completionHandler:));
- (void)participantQuitInTurnWithOutcome:(GKTurnBasedMatchOutcome)matchOutcome nextParticipants:(NSArray<GKTurnBasedParticipant *> *)nextParticipants turnTimeout:(NSTimeInterval)timeout matchData:(NSData *)matchData
                       completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(participantQuitInTurn(with:nextParticipants:turnTimeout:match:completionHandler:));
- (void)participantQuitOutOfTurnWithOutcome:(GKTurnBasedMatchOutcome)matchOutcome withCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)endMatchInTurnWithMatchData:(NSData *)matchData completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(endMatchInTurn(withMatch:completionHandler:));
- (void)endMatchInTurnWithMatchData:(NSData *)matchData leaderboardScores:(NSArray<GKLeaderboardScore *> *)scores achievements:(NSArray *)achievements completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(endMatchInTurn(withMatch:leaderboardScores:achievements:completionHandler:));
- (void)saveCurrentTurnWithMatchData:(NSData *)matchData completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler NS_SWIFT_NAME(saveCurrentTurn(withMatch:completionHandler:));
- (void)saveMergedMatchData:(NSData *)matchData withResolvedExchanges:(NSArray<GKTurnBasedExchange *> *)exchanges completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(saveMergedMatch(_:withResolvedExchanges:completionHandler:));
- (void)sendExchangeToParticipants:(NSArray<GKTurnBasedParticipant *> *)participants data:(NSData *)data localizableMessageKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments timeout:(NSTimeInterval)timeout
                 completionHandler:(void (^_Nullable)(GKTurnBasedExchange *_Nullable exchange, NSError *_Nullable error))completionHandler;
- (void)sendReminderToParticipants:(NSArray<GKTurnBasedParticipant *> *)participants localizableMessageKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
@end
@interface GKTurnBasedExchange : NSObject
@property (readonly, nullable, nonatomic) NSString *exchangeID;
@property (readonly, nullable, nonatomic) GKTurnBasedParticipant *sender;
@property (readonly, nullable, nonatomic) NSArray<GKTurnBasedParticipant *> *recipients;
@property (readonly, nonatomic) GKTurnBasedExchangeStatus status;
@property (readonly, nullable, nonatomic) NSString *message;
@property (readonly, nullable, nonatomic) NSData *data;
@property (readonly, nullable, nonatomic) NSDate *sendDate;
@property (readonly, nullable, nonatomic) NSDate *timeoutDate;
@property (readonly, nullable, nonatomic) NSDate *completionDate;
@property (readonly, nullable, nonatomic) NSArray<GKTurnBasedExchangeReply *> *replies;
- (void)cancelWithLocalizableMessageKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)replyWithLocalizableMessageKey:(NSString *)key arguments:(NSArray<NSString *> *)arguments data:(NSData *)data completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
@end
@interface GKTurnBasedExchangeReply : NSObject
@property (readonly, nullable, nonatomic) GKTurnBasedParticipant *recipient;
@property (readonly, nullable, nonatomic) NSString *message;
@property (readonly, nullable, nonatomic) NSData *data;
@property (readonly, nullable, nonatomic) NSDate *replyDate;
@end
@interface GKTurnBasedMatchmakerViewController : UINavigationController
@property (nonatomic, weak, nullable) id<GKTurnBasedMatchmakerViewControllerDelegate> turnBasedMatchmakerDelegate;
@property (nonatomic) BOOL showExistingMatches;
@property (nonatomic) GKMatchmakingMode matchmakingMode;
- (id)initWithMatchRequest:(GKMatchRequest *)request;
@end
@protocol GKTurnBasedMatchmakerViewControllerDelegate <NSObject>
- (void)turnBasedMatchmakerViewControllerWasCancelled:(GKTurnBasedMatchmakerViewController *)viewController;
- (void)turnBasedMatchmakerViewController:(GKTurnBasedMatchmakerViewController *)viewController didFailWithError:(NSError *)error;
@optional
- (void)turnBasedMatchmakerViewController:(GKTurnBasedMatchmakerViewController *)viewController didFindMatch:(GKTurnBasedMatch *)match;
- (void)turnBasedMatchmakerViewController:(GKTurnBasedMatchmakerViewController *)viewController playerQuitForMatch:(GKTurnBasedMatch *)match;
@end

// ---- Activities ----
typedef NS_ENUM(NSInteger, GKGameActivityPlayStyle) { GKGameActivityPlayStyleUnspecified = 0, GKGameActivityPlayStyleSynchronous, GKGameActivityPlayStyleAsynchronous };
typedef NS_ENUM(NSUInteger, GKGameActivityState) { GKGameActivityStateInitialized = 0, GKGameActivityStateActive, GKGameActivityStatePaused, GKGameActivityStateEnded } NS_SWIFT_NAME(GKGameActivity.State);
@interface GKGameActivityDefinition : NSObject
@property (readonly, copy, nonatomic) NSString *identifier;
@property (readonly, copy, nonatomic, nullable) NSString *groupIdentifier;
@property (readonly, copy, nonatomic) NSString *title;
@property (readonly, copy, nonatomic, nullable) NSString *details;
@property (readonly, copy, nonatomic) NSDictionary<NSString *, NSString *> *defaultProperties;
@property (readonly, nonatomic, nullable) NSURL *fallbackURL;
@property (readonly, nonatomic) BOOL supportsPartyCode;
@property (readonly, nonatomic, nullable) NSNumber *maxPlayers NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic, nullable) NSNumber *minPlayers NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic) BOOL supportsUnlimitedPlayers;
@property (readonly, nonatomic) GKGameActivityPlayStyle playStyle;
@property (readonly, nonatomic) GKReleaseState releaseState;
+ (void)loadGameActivityDefinitionsWithCompletionHandler:(void (^)(NSArray<GKGameActivityDefinition *> *_Nullable activityDefinitions, NSError *_Nullable error))completionHandler;
+ (void)loadGameActivityDefinitionsWithIDs:(nullable NSArray<NSString *> *)activityDefinitionIDs completionHandler:(void (^)(NSArray<GKGameActivityDefinition *> *_Nullable activityDefinitions, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(loadGameActivityDefinitions(IDs:completionHandler:));
- (void)loadAchievementDescriptionsWithCompletionHandler:(void (^)(NSArray<GKAchievementDescription *> *_Nullable achievementDescriptions, NSError *_Nullable error))completionHandler;
- (void)loadLeaderboardsWithCompletionHandler:(void (^)(NSArray<GKLeaderboard *> *_Nullable leaderboards, NSError *_Nullable error))completionHandler;
- (void)loadImageWithCompletionHandler:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completionHandler;
@end
@interface GKGameActivity : NSObject
@property (readonly, copy, nonatomic) NSString *identifier;
@property (readonly, nonatomic) GKGameActivityDefinition *activityDefinition;
@property (copy, nonatomic) NSDictionary<NSString *, NSString *> *properties;
@property (readonly, nonatomic) GKGameActivityState state;
@property (readonly, copy, nonatomic, nullable) NSString *partyCode;
@property (readonly, nonatomic, nullable) NSURL *partyURL;
@property (readonly, nonatomic) NSDate *creationDate;
@property (readonly, nonatomic, nullable) NSDate *startDate;
@property (readonly, nonatomic, nullable) NSDate *lastResumeDate;
@property (readonly, nonatomic, nullable) NSDate *endDate;
@property (readonly, nonatomic) NSTimeInterval duration;
@property (readonly, copy, nonatomic) NSSet<GKAchievement *> *achievements;
@property (readonly, copy, nonatomic) NSSet<GKLeaderboardScore *> *leaderboardScores;
@property (class, readonly, copy, nonatomic) NSArray<NSString *> *validPartyCodeAlphabet;
+ (nullable GKGameActivity *)startWithDefinition:(GKGameActivityDefinition *)activityDefinition partyCode:(NSString *)partyCode error:(NSError **)error NS_SWIFT_NAME(start(definition:partyCode:));
+ (nullable GKGameActivity *)startWithDefinition:(GKGameActivityDefinition *)activityDefinition error:(NSError **)error NS_SWIFT_NAME(start(definition:));
+ (BOOL)isValidPartyCode:(NSString *)partyCode;
+ (void)checkPendingGameActivityExistenceWithCompletionHandler:(void (^)(BOOL hasPending))completionHandler;
- (instancetype)initWithDefinition:(GKGameActivityDefinition *)activityDefinition;
- (void)start;
- (void)pause;
- (void)resume;
- (void)end;
- (void)setScoreOnLeaderboard:(GKLeaderboard *)leaderboard toScore:(NSInteger)score context:(NSUInteger)context NS_SWIFT_NAME(setScore(on:to:context:));
- (void)setScoreOnLeaderboard:(GKLeaderboard *)leaderboard toScore:(NSInteger)score NS_SWIFT_NAME(setScore(on:to:));
- (nullable GKLeaderboardScore *)getScoreOnLeaderboard:(GKLeaderboard *)leaderboard NS_SWIFT_NAME(score(on:));
- (void)removeScoresFromLeaderboards:(NSArray<GKLeaderboard *> *)leaderboards NS_SWIFT_NAME(removeScores(from:));
- (void)setProgressOnAchievement:(GKAchievement *)achievement toPercentComplete:(double)percentComplete NS_SWIFT_NAME(setProgress(on:to:));
- (void)setAchievementCompleted:(GKAchievement *)achievement;
- (double)getProgressOnAchievement:(GKAchievement *)achievement NS_SWIFT_NAME(progress(on:));
- (void)removeAchievements:(NSArray<GKAchievement *> *)achievements;
- (nullable GKMatchRequest *)makeMatchRequest;
- (void)findMatchWithCompletionHandler:(void (^)(GKMatch *_Nullable match, NSError *_Nullable error))completionHandler;
- (void)findPlayersForHostedMatchWithCompletionHandler:(void (^)(NSArray<GKPlayer *> *_Nullable players, NSError *_Nullable error))completionHandler;
@end

// ---- Listeners ----
@protocol GKChallengeListener <NSObject>
@optional
- (void)player:(GKPlayer *)player wantsToPlayChallenge:(GKChallenge *)challenge;
- (void)player:(GKPlayer *)player didReceiveChallenge:(GKChallenge *)challenge;
- (void)player:(GKPlayer *)player didCompleteChallenge:(GKChallenge *)challenge issuedByFriend:(GKPlayer *)friendPlayer;
- (void)player:(GKPlayer *)player issuedChallengeWasCompleted:(GKChallenge *)challenge byFriend:(GKPlayer *)friendPlayer;
@end
@protocol GKInviteEventListener
@optional
- (void)player:(GKPlayer *)player didAcceptInvite:(GKInvite *)invite NS_SWIFT_NAME(player(_:didAccept:));
- (void)player:(GKPlayer *)player didRequestMatchWithRecipients:(NSArray<GKPlayer *> *)recipientPlayers;
@end
@protocol GKTurnBasedEventListener
@optional
- (void)player:(GKPlayer *)player didRequestMatchWithOtherPlayers:(NSArray<GKPlayer *> *)playersToInvite;
- (void)player:(GKPlayer *)player receivedTurnEventForMatch:(GKTurnBasedMatch *)match didBecomeActive:(BOOL)didBecomeActive;
- (void)player:(GKPlayer *)player matchEnded:(GKTurnBasedMatch *)match;
- (void)player:(GKPlayer *)player receivedExchangeRequest:(GKTurnBasedExchange *)exchange forMatch:(GKTurnBasedMatch *)match;
- (void)player:(GKPlayer *)player receivedExchangeCancellation:(GKTurnBasedExchange *)exchange forMatch:(GKTurnBasedMatch *)match;
- (void)player:(GKPlayer *)player receivedExchangeReplies:(NSArray<GKTurnBasedExchangeReply *> *)replies forCompletedExchange:(GKTurnBasedExchange *)exchange forMatch:(GKTurnBasedMatch *)match;
- (void)player:(GKPlayer *)player wantsToQuitMatch:(GKTurnBasedMatch *)match;
@end
@protocol GKSavedGameListener <NSObject>
@optional
- (void)player:(GKPlayer *)player didModifySavedGame:(GKSavedGame *)savedGame;
- (void)player:(GKPlayer *)player hasConflictingSavedGames:(NSArray<GKSavedGame *> *)savedGames;
@end
@protocol GKGameActivityListener
@optional
- (void)player:(GKPlayer *)player wantsToPlayGameActivity:(GKGameActivity *)activity completionHandler:(void (^)(BOOL handled))completionHandler;
@end
@protocol GKLocalPlayerListener <GKChallengeListener, GKInviteEventListener, GKTurnBasedEventListener, GKSavedGameListener, GKGameActivityListener>
@end
// ---- Names of earlier versions, by the players' identifiers ----
@interface GKScore (ApxEarlier)
- (instancetype)initWithLeaderboardIdentifier:(NSString *)identifier forPlayer:(NSString *)playerID;
@end
@interface GKAchievement (ApxEarlier)
- (instancetype)initWithIdentifier:(nullable NSString *)identifier forPlayer:(NSString *)playerID;
@end
@interface GKInvite (ApxEarlier)
- (NSString *)inviter;
@end
@interface GKMatch (ApxEarlier)
- (NSArray<NSString *> *)playerIDs;
- (BOOL)sendData:(NSData *)data toPlayers:(NSArray<NSString *> *)playerIDs withDataMode:(GKMatchSendDataMode)mode error:(NSError **)error;
- (void)chooseBestHostPlayerWithCompletionHandler:(void (^)(NSString *_Nullable playerID))completionHandler;
@end
@interface GKTurnBasedMatch (ApxEarlier)
- (void)participantQuitInTurnWithOutcome:(GKTurnBasedMatchOutcome)matchOutcome nextParticipant:(GKTurnBasedParticipant *)nextParticipant
                               matchData:(NSData *)matchData completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
- (void)endMatchInTurnWithMatchData:(NSData *)matchData scores:(nullable NSArray<GKScore *> *)scores achievements:(nullable NSArray<GKAchievement *> *)achievements
                  completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler;
@end
NS_ASSUME_NONNULL_END
#endif
