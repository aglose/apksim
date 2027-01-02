#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class CHEventStream;

@protocol CHEventStreamDelegate <NSObject>
- (void)eventStream:(CHEventStream *)stream didReceiveEvent:(NSDictionary *)event;
- (void)eventStream:(CHEventStream *)stream didChangeConnected:(BOOL)connected;
@end

/// The server answers this request a line of JSON at a time, whenever something happens, and ends it now and then.
/// The stream asks again from the last event it has seen. Main thread.
@interface CHEventStream : NSObject
@property(nonatomic, weak) id<CHEventStreamDelegate> delegate;
@property(nonatomic) long long lastSequence;
@property(nonatomic, readonly, getter=isConnected) BOOL connected;

- (instancetype)initWithBaseURL:(NSURL *)baseURL token:(NSString *)token;
- (void)start;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
