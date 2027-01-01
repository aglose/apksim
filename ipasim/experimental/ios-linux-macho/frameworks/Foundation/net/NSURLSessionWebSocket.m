// NSURLSessionWebSocketTask: the handshake is a request like any other, with its cookies, proxy, certificates and redirections, made by
// NSURLSessionTask.m; the connection that comes of it is served here, on the task's thread. runtime/websocket.c knows the frames.
// UNDOCUMENTED: that a redirection is followed.
#import "URLSession_Private.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>
#include "../../../runtime/apx.h"
#include "../../../runtime/websocket.h"

@implementation NSURLSessionWebSocketMessage
- (instancetype)init { return [self initWithData:[NSData data]]; }
- (instancetype)initWithData:(NSData *)data {
  if ((self = [super init])) _data = [data copy];
  return self;
}
- (instancetype)initWithString:(NSString *)string {
  if ((self = [super init])) _string = [string copy], _type = NSURLSessionWebSocketMessageTypeString;
  return self;
}
@end

@interface __APXFrame : NSObject {
 @public
  NSData *_bytes;
  void (^_sent)(NSError *);
  BOOL _pong;
}
@end
@implementation __APXFrame
@end

typedef void (^Receiver)(NSURLSessionWebSocketMessage *, NSError *);
typedef void (^Pong)(NSError *);
static NSError *posix(int code) { return [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil]; }
static void frame(NSMutableArray *to, int opcode, NSData *data, void (^sent)(NSError *)) {
  NSMutableData *bytes = [NSMutableData dataWithLength:data.length + 14];
  bytes.length = apx_ws_frame(opcode, 1, 1, data.bytes, data.length, bytes.mutableBytes);
  __APXFrame *f = [__APXFrame new];
  f->_bytes = bytes;
  f->_sent = [sent copy];
  [to addObject:f];
}
// RFC 6455, 5.5.3: a server that does not take the answers to its pings gets that to the last one only.
static void pongFrame(NSMutableArray<__APXFrame *> *to, NSData *data) {
  if (to.count > 64 && to.lastObject->_pong) [to removeLastObject];
  frame(to, APX_WS_PONG, data, nil);
  to.lastObject->_pong = YES;
}
static void closeFrame(NSMutableArray *to, int code, NSData *reason) {
  uint8_t bytes[140];
  __APXFrame *f = [__APXFrame new];
  f->_bytes = [NSData dataWithBytes:bytes length:apx_ws_close_frame(code, 1, reason.bytes, reason.length, bytes)];
  [to addObject:f];
}

static NSUInteger weight(NSURLSessionWebSocketMessage *m) { return 64 + m.data.length + m.string.length; }  // empty ones pile up too

@implementation NSURLSessionWebSocketTask {
  // Guarded by the object's lock
  NSMutableArray<__APXFrame *> *_frames;
  NSMutableArray<NSURLSessionWebSocketMessage *> *_messages;
  NSMutableArray<Receiver> *_receivers;
  NSMutableArray<Pong> *_pongs;
  NSUInteger _held;  // the weight of _messages
  NSError *_end;     // why nothing more is sent or received
  BOOL _closed;      // by the server, as it should be: no error of the task's
  int _wake[2];
}
- (instancetype)_initApxWithSession:(NSURLSession *)session request:(NSURLRequest *)request handler:(id)handler {
  if (!(self = [super _initApxWithSession:session request:request handler:handler])) return nil;
  _maximumMessageSize = 1 << 20;
  _frames = [NSMutableArray array];
  _messages = [NSMutableArray array];
  _receivers = [NSMutableArray array];
  _pongs = [NSMutableArray array];
  if (apx_pipe(_wake)) _wake[0] = _wake[1] = -1;
  else for (int i = 0; i < 2; i++) fcntl(_wake[i], F_SETFL, O_NONBLOCK);
  return self;
}
- (void)dealloc {
  for (int i = 0; i < 2; i++) if (_wake[i] >= 0) close(_wake[i]);
}
- (NSString *)description { return [NSString stringWithFormat:@"LocalWebSocketTask <%p>.<%lu>", (void *)self, (unsigned long)self.taskIdentifier]; }
- (NSURLSession *)_apxSession { return _session; }
- (void)_apxWake { if (write(_wake[1], "", 1) < 0) {} }  // a full pipe wakes as well

- (void)sendMessage:(NSURLSessionWebSocketMessage *)m completionHandler:(void (^)(NSError *))handler {
  BOOL text = m.type == NSURLSessionWebSocketMessageTypeString;
  NSData *data = text ? [m.string dataUsingEncoding:NSUTF8StringEncoding] : m.data;
  NSError *end;
  @synchronized(self) {
    if (!(end = _end)) frame(_frames, text ? APX_WS_TEXT : APX_WS_BINARY, data, handler);
  }
  if (end) [self _apxEnqueue:^{ handler(end); }];
  else [self _apxWake];
}
- (void)receiveMessageWithCompletionHandler:(Receiver)handler {
  NSURLSessionWebSocketMessage *m;
  NSError *end;
  @synchronized(self) {
    if ((m = _messages.firstObject)) {
      [_messages removeObjectAtIndex:0];
      _held -= weight(m);
    } else if (!(end = _end)) [_receivers addObject:[handler copy]];
  }
  if (m || end) [self _apxEnqueue:^{ handler(m, m ? nil : end); }];
  if (m) [self _apxWake];
}
- (void)sendPingWithPongReceiveHandler:(Pong)handler {
  NSError *end;
  @synchronized(self) {
    if (!(end = _end)) {
      frame(_frames, APX_WS_PING, nil, nil);
      [_pongs addObject:[handler copy]];
    }
  }
  if (end) [self _apxEnqueue:^{ handler(end); }];
  else [self _apxWake];
}
- (void)cancelWithCloseCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason {
  @synchronized(self) {
    if (!_end && !_closeCode) _closeCode = code, _closeReason = [reason copy];
  }
  [self cancel];
}
- (void)cancel {
  [super cancel];
  [self _apxWake];
}

/// Everybody who waits hears of the end, and everybody who asks afterwards. What has arrived can still be received.
- (void)_apxEnd:(NSError *)error {
  NSArray *receivers, *pongs, *frames;
  @synchronized(self) {
    if (_end) return;
    _end = error;
    receivers = [_receivers copy];
    pongs = [_pongs copy];
    frames = [_frames copy];
    [_receivers removeAllObjects];
    [_pongs removeAllObjects];
    [_frames removeAllObjects];
  }
  [self _apxEnqueue:^{
    for (__APXFrame *f in frames) if (f->_sent) f->_sent(error);
    for (Pong p in pongs) p(error);
    for (Receiver r in receivers) r(nil, error);
  }];
}
- (void)_apxFinish:(NSError *)error {
  if ([self _apxWasCancelled]) error = APXURLError(NSURLErrorCancelled, self.currentRequest.URL);
  [self _apxEnd:error ?: posix(ENOTCONN)];
  [super _apxFinish:error];
}
- (NSError *)_apxErrorFor:(NSError *)error resumeData:(NSData *)resume {
  // A close that both sides agreed on is no error, also when this one began it.  UNDOCUMENTED: the latter.
  return _closed ? nil : error && _end ? _end : error;
}
- (void)_apxTell:(NSData *)reason code:(NSURLSessionWebSocketCloseCode)code {
  @synchronized(self) {
    if (!_closeCode) _closeCode = code, _closeReason = reason;
    code = _closeCode;
    reason = _closeReason;
  }
  _closed = YES;
  id d = [self _apxDelegateFor:@selector(URLSession:webSocketTask:didCloseWithCode:reason:)];
  if (d) [self _apxEnqueue:^{ [d URLSession:self->_session webSocketTask:self didCloseWithCode:code reason:reason]; }];
}

- (void)_apxGot:(NSURLSessionWebSocketMessage *)m {
  Receiver r;
  @synchronized(self) {
    if ((r = _receivers.firstObject)) [_receivers removeObjectAtIndex:0];
    else if (!_end) [_messages addObject:m], _held += weight(m);
  }
  if (r) [self _apxEnqueue:^{ r(m, nil); }];
}

- (BOOL)_apxFull {  // the app reads slower than the server sends
  @synchronized(self) { return _held > (NSUInteger)MAX(_maximumMessageSize, 1 << 20); }
}
// One piece, as a server that never pauses would keep the app's messages and its cancel waiting.
// 0: nothing more for now. 1: the end, which _closed or _end describes. 2: there may be more.
- (int)_apxRead:(ApxTls *)tls frames:(ApxWs *)ws into:(NSMutableArray *)answers buffer:(uint8_t *)buffer size:(size_t)size {
  if ([self _apxFull]) return 0;
  long n = apx_tls_recv(tls, buffer, size);
  if (n == -1) return 0;
  if (n <= 0) {
    @synchronized(self) { if (!_closeCode) _closeCode = NSURLSessionWebSocketCloseCodeAbnormalClosure; }
    [self _apxEnd:APXURLError(NSURLErrorNetworkConnectionLost, self.currentRequest.URL)];  // UNDOCUMENTED: which error
    return 1;
  }
  apx_ws_limit(ws, MAX(0, _maximumMessageSize));
  if (apx_ws_feed(ws, buffer, n)) return 1;
  ApxWsEvent e;
  int r;
  while ((r = apx_ws_next(ws, &e)) > 0) {
    @autoreleasepool {
      NSData *data = [NSData dataWithBytes:e.data length:e.len];
      Pong pong = nil;
      switch (e.opcode) {
        case APX_WS_TEXT:
          [self _apxGot:[[NSURLSessionWebSocketMessage alloc] initWithString:[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @""]];
          break;
        case APX_WS_BINARY: [self _apxGot:[[NSURLSessionWebSocketMessage alloc] initWithData:data]]; break;
        case APX_WS_PING: pongFrame(answers, data); break;
        case APX_WS_PONG:
          @synchronized(self) {
            if ((pong = _pongs.firstObject)) [_pongs removeObjectAtIndex:0];
          }
          if (pong) [self _apxEnqueue:^{ pong(nil); }];
          break;
        case APX_WS_CLOSE:
          if (![self _apxWasCancelled]) closeFrame(answers, e.code == 1005 ? 0 : e.code, nil);
          // First the code: who hears of the end looks at it at once.
          @synchronized(self) { if (!_closeCode) _closeCode = e.code, _closeReason = data; }
          [self _apxEnd:posix(ENOTCONN)];
          [self _apxTell:data code:e.code];
          return 1;
      }
    }
  }
  if (r < 0) {
    closeFrame(answers, -r, nil);
    [self _apxEnd:posix(r == -1009 ? EMSGSIZE : EPROTO)];  // UNDOCUMENTED: the latter
    return 1;
  }
  return 2;
}

- (int)_apxTransfer:(const ApxHttpRequest *)q stream:(const ApxHttpStream *)s cancelled:(volatile int *)cancelled text:(char *)text capacity:(size_t)cap {
  int error = 0;
  ApxTls *tls = apx_ws_open(q, s, cancelled, text, cap, &error);
  if (!tls) return error;
  NSString *offered = [self.currentRequest valueForHTTPHeaderField:@"Sec-WebSocket-Protocol"];
  NSString *chosen = [(NSHTTPURLResponse *)self.response valueForHTTPHeaderField:@"Sec-WebSocket-Protocol"];
  BOOL known = !chosen.length;
  for (NSString *p in [offered componentsSeparatedByString:@","])
    known |= [[p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] isEqualToString:chosen];
  if (!known) {
    apx_tls_close(tls);
    return NSURLErrorBadServerResponse;
  }
  [_session _apxConnectionFreed:self];  // it does not count among those that requests wait for
  id d = [self _apxDelegateFor:@selector(URLSession:webSocketTask:didOpenWithProtocol:)];
  if (d) [self _apxEnqueue:^{ [d URLSession:self->_session webSocketTask:self didOpenWithProtocol:chosen.length ? chosen : nil]; }];

  enum { Chunk = 1 << 16 };
  ApxWs *ws = apx_ws_new(0, MAX(0, _maximumMessageSize));
  uint8_t *buffer = malloc(Chunk);
  NSMutableArray<__APXFrame *> *out = [NSMutableArray array];
  size_t at = 0;
  double until = 0;  // when the server's answer to our close is not waited for any longer
  int fd = apx_tls_socket(tls), end = 0;
  for (;;) @autoreleasepool {
    if (*cancelled && !until) {
      until = apx_now() + 2;
      [self _apxEnd:APXURLError(NSURLErrorCancelled, self.currentRequest.URL)];
      closeFrame(out, (int)_closeCode, _closeReason);  // -cancel says no code
    }
    @synchronized(self) {
      if (_frames.count) [out addObjectsFromArray:_frames];
      [_frames removeAllObjects];
    }
    int heard = end ? 0 : [self _apxRead:tls frames:ws into:out buffer:buffer size:Chunk];
    if (heard == 1) end = 1;
    BOOL lost = NO;
    while (out.count && !lost) {
      __APXFrame *f = out[0];
      long n = apx_tls_send(tls, (const uint8_t *)f->_bytes.bytes + at, f->_bytes.length - at);
      if (n == -1) break;
      if (n < 0) lost = YES;
      else if ((at += n) == f->_bytes.length) {
        at = 0;
        [out removeObjectAtIndex:0];
        if (f->_sent) [self _apxEnqueue:^{ f->_sent(nil); }];
      }
    }
    if (lost || (end && (!out.count || !until))) {
      if (end && !lost && out.count) {  // what the other side is still to hear, for a moment
        until = apx_now() + 2;
        continue;
      }
      break;
    }
    const char *offline = apx_param("noNetwork");
    if ((until && apx_now() > until) || (offline && *offline == '1')) break;
    struct pollfd p[2] = {{fd, ([self _apxFull] || end ? 0 : POLLIN) | (out.count ? POLLOUT : 0), 0}, {_wake[0], POLLIN, 0}};
    poll(p, 2, heard == 2 ? 0 : until || end ? 100 : 1000);
    char sink[64];
    while (read(_wake[0], sink, sizeof sink) > 0) {}
  }
  NSError *unsent = _end ?: APXURLError(NSURLErrorNetworkConnectionLost, self.currentRequest.URL);
  for (__APXFrame *f in out) if (f->_sent) [self _apxEnqueue:^{ f->_sent(unsent); }];
  free(buffer);
  apx_ws_free(ws);
  apx_tls_close(tls);
  return *cancelled ? NSURLErrorCancelled : _closed ? 0 : NSURLErrorNetworkConnectionLost;
}
@end
