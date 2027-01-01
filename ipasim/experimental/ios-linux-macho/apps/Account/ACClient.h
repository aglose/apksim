#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class ACClient;

extern NSErrorDomain const ACErrorDomain;
extern NSString * const ACErrorFieldKey; // which field of a form the server objects to
typedef NS_ERROR_ENUM(ACErrorDomain, ACError) {
    ACErrorServer = 1,
    ACErrorRefused,         // wrong password, or a value the server does not want
    ACErrorSessionExpired,
    ACErrorMoved,           // a redirect to somebody else's site
};

@interface ACTokens : NSObject <NSCopying>
@property (nonatomic, copy, readonly) NSString *access;
@property (nonatomic, copy, readonly) NSString *refresh;
- (nullable instancetype)initWithJSON:(nullable NSDictionary *)json;
- (NSDictionary *)JSON;
@end

/// Everything here is called on the main queue.
@protocol ACClientDelegate <NSObject>
- (void)client:(ACClient *)client didRenewTokens:(ACTokens *)tokens;
/// The refresh token is not good any more: only the password helps.
- (void)clientSessionDidExpire:(ACClient *)client;
/// A page wants a PIN. Answer nil to give up.
- (void)client:(ACClient *)client needsPINForRealm:(NSString *)realm failures:(NSInteger)failures completion:(void (^)(NSString * _Nullable user, NSString * _Nullable PIN))completion;
@end

typedef void (^ACJSONCompletion)(NSDictionary * _Nullable json, NSError * _Nullable error);

@interface ACClient : NSObject
@property (nonatomic, weak, nullable) id<ACClientDelegate> delegate;
@property (nonatomic, strong, readonly) NSURL *baseURL;
@property (nonatomic, copy, nullable) ACTokens *tokens;

- (instancetype)initWithBaseURL:(NSURL *)baseURL deviceID:(NSString *)deviceID;
/// Without a session.
- (void)post:(NSString *)path JSON:(NSDictionary *)json completion:(ACJSONCompletion)completion;
/// With the access token, which is renewed once when the server answers 401.
- (void)get:(NSString *)path completion:(ACJSONCompletion)completion;
/// A page of text. Follows redirects on the same site only.
- (void)loadPage:(NSString *)path completion:(void (^)(NSString * _Nullable text, NSError * _Nullable error))completion;
/// Forgets cookies, credentials and cached answers.
- (void)resetWithCompletion:(void (^)(void))completion;
/// Before letting go of a client.
- (void)invalidate;
@end

NS_ASSUME_NONNULL_END
