#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CHMessageState) {
  CHMessageStateReceived = 0,
  CHMessageStateUploading,
  CHMessageStateSending,
  CHMessageStateRetrying,
  CHMessageStateFailed,
  CHMessageStateSent,
  CHMessageStateDelivered,
  CHMessageStateRead,
};

@interface CHMessage : NSObject
/// Made by whoever wrote the message, so that a sender knows its own when it comes back.
@property(nonatomic, copy) NSString *clientID;
@property(nonatomic, copy) NSString *roomID;
@property(nonatomic, copy, nullable) NSString *sender;  // nil: this user
@property(nonatomic, copy) NSString *text;
@property(nonatomic, copy, nullable) NSString *attachment;  // the server's name for an uploaded picture
@property(nonatomic, copy, nullable) NSString *localImage;  // file name in the pictures folder
@property(nonatomic, strong) NSDate *date;
@property(nonatomic) CHMessageState state;
@property(nonatomic) float uploadProgress;
@property(nonatomic, readonly, getter=isOutgoing) BOOL outgoing;
@property(nonatomic, readonly, getter=isPending) BOOL pending;  // not with the server yet, but on its way

- (nullable instancetype)initWithJSON:(NSDictionary *)json;
- (NSDictionary *)JSON;
@end

@interface CHRoom : NSObject
@property(nonatomic, copy) NSString *roomID;
@property(nonatomic, copy) NSString *title;
@property(nonatomic) NSUInteger unread;
@property(nonatomic, copy) NSString *draft;
@property(nonatomic, readonly) NSMutableArray<CHMessage *> *messages;

- (nullable instancetype)initWithJSON:(NSDictionary *)json;
- (NSDictionary *)JSON;
- (nullable CHMessage *)messageWithClientID:(NSString *)clientID;
@end

NS_ASSUME_NONNULL_END
