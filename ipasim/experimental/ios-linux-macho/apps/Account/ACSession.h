#import <UIKit/UIKit.h>
#import "ACClient.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, ACSessionState) {
    ACSessionStateLoggedOut,
    ACSessionStateLocked,       // logged in, and waiting for the user's face or finger
    ACSessionStateLoggedIn,
};

@class ACSession;

@protocol ACSessionObserver <NSObject>
- (void)session:(ACSession *)session didChangeState:(ACSessionState)state;
@optional
/// Its tokens are gone; `state` changes with `-finishExpiry`.
- (void)sessionDidExpire:(ACSession *)session;
@end

/// Who is logged in. Tokens live in the keychain, everything else in the user defaults.
@interface ACSession : NSObject
@property (nonatomic, readonly) ACSessionState state;
@property (nonatomic, strong, readonly) ACClient *client;
@property (nonatomic, copy) NSString *serverAddress;
@property (nonatomic, copy, readonly, nullable) NSString *lastEmail;
@property (nonatomic, readonly) BOOL biometricsAvailable;
@property (nonatomic, copy, readonly) NSString *biometricsName;
@property (nonatomic, readonly) BOOL unlocksWithBiometrics;

- (void)addObserver:(id<ACSessionObserver>)observer; // not retained

- (void)logInWithEmail:(NSString *)email password:(NSString *)password completion:(void (^)(NSError * _Nullable error))completion;
- (void)registerName:(NSString *)name email:(NSString *)email password:(NSString *)password completion:(void (^)(NSError * _Nullable error))completion;
- (void)logOut;
/// Once the user has been told that the session has expired.
- (void)finishExpiry;

- (void)changeUnlocksWithBiometrics:(BOOL)flag completion:(void (^)(BOOL changed))completion;
- (void)unlockWithCompletion:(void (^)(NSError * _Nullable error))completion;
- (void)lock;

- (NSArray<NSString *> *)cookieNames;
@end

NS_ASSUME_NONNULL_END
