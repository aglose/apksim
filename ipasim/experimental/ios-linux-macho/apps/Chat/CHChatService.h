#import <UIKit/UIKit.h>

#import "CHMessage.h"

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const CHAccountDidChangeNotification;     // joined or left
extern NSNotificationName const CHRoomsDidChangeNotification;       // rooms, previews, unread counts, connection
extern NSNotificationName const CHRoomDidChangeNotification;        // object: the room whose list of messages changed
extern NSNotificationName const CHMessageDidChangeNotification;     // object: the message whose state changed
extern NSNotificationName const CHTypingNotification;               // object: the room; userInfo[@"from"]

/// The account, its rooms and everything that is on its way to the server. Main thread.
@interface CHChatService : NSObject
@property(class, nonatomic, readonly) CHChatService *sharedService;

@property(nonatomic, readonly, getter=isJoined) BOOL joined;
@property(nonatomic, readonly, nullable) NSURL *serverURL;
@property(nonatomic, readonly, nullable) NSString *userName;
@property(nonatomic, readonly, getter=isConnected) BOOL connected;
@property(nonatomic, readonly) NSArray<CHRoom *> *rooms;
@property(nonatomic, readonly) NSUInteger totalUnread;
/// The room on screen: its messages count as read when they come.
@property(nonatomic, weak, nullable) CHRoom *openRoom;

- (void)joinServer:(NSURL *)url name:(NSString *)name completion:(void (^)(NSError *_Nullable error))completion;
- (void)leave;

- (void)sendText:(NSString *)text toRoom:(CHRoom *)room;
- (void)sendImage:(UIImage *)image toRoom:(CHRoom *)room;
- (void)retryMessage:(CHMessage *)message;
- (nullable UIImage *)imageForMessage:(CHMessage *)message;

- (void)enterForeground;
- (void)enterBackground;
- (void)save;
@end

NS_ASSUME_NONNULL_END
