// The stream classes' view of each other.
#ifndef APX_STREAM_PRIVATE_H
#define APX_STREAM_PRIVATE_H
#import "Net_Private.h"
@class __APXSocketStreams;

// What a bound pair shares: a bounded queue of bytes. Each stream of a socket has one, with the socket at its other end.
@interface __APXStreamPipe : NSObject {
 @public
  NSCondition *_lock;
  NSMutableData *_bytes;
  NSUInteger _capacity;
  BOOL _writerClosed, _readerClosed;
  __weak NSStream *_input;
  __weak NSStream *_output;  // a line of its own: __weak is for the first name only
  __APXSocketStreams *_socket;
  BOOL _connecting;   // the socket is not open yet
  NSError *_failure;  // of the socket
  BOOL _there;        // a socket of the app has something to read, and it is still in the socket
  NSUInteger _asked;  // what a call of read:maxLength: waits for, of such a socket
  BOOL _full;         // the socket had no space after a direct write; its thread says when it has
  NSUInteger _plain;  // how many of the bytes were written before TLS was asked for; NSNotFound: it is not awaited
}
- (instancetype)initWithCapacity:(NSUInteger)capacity;
- (void)leave:(BOOL)writer;
// Both with _lock held. The second returns how many it took; -1: none now, or the socket failed
- (BOOL)hasRoom;
- (NSInteger)put:(const uint8_t *)bytes length:(NSUInteger)n;
@end
@interface NSStream ()
- (void)_apxPost:(NSStreamEvent)event;
- (NSStreamEvent)_apxPendingEvent;
- (void)_apxWake;
- (void)_apxSetQueue:(dispatch_queue_t)queue;  // where events go to, in place of a run loop
@property(readonly) dispatch_queue_t _apxQueue;
@end
@interface NSInputStream ()
- (instancetype)_initApxWithPipe:(__APXStreamPipe *)p;
- (void)_apxUnread:(NSData *)bytes;  // the next read of a pipe gets them first
@end
@interface NSOutputStream ()
- (instancetype)_initApxWithPipe:(__APXStreamPipe *)p;
@end

// A TCP connection behind an input and an output stream (SocketStream.m).
@interface __APXSocketStreams : NSObject
- (void)open;
- (void)moved;  // the app read, wrote or closed
- (BOOL)direct;  // what the app writes goes into the socket at once, and not by way of the pipe and the thread
- (NSInteger)write:(const uint8_t *)bytes length:(NSUInteger)n to:(__APXStreamPipe *)p;  // does that, as put:length:
- (void)keep:(__APXStreamPipe *)p;  // the app closed this one, and may let go of it before what is in it was sent
- (id)propertyForKey:(NSString *)key;
- (BOOL)setProperty:(id)value forKey:(NSString *)key;
@end
#endif
