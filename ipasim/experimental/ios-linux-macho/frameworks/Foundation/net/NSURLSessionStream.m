// NSURLSessionStreamTask: a pair of socket streams, whose events arrive on a queue of the task's own. What the app asked for waits in two lists,
// as reads and writes do not wait for each other; closing and starting TLS take their place in them.
#import "Stream_Private.h"
#import "URLSession_Private.h"

void APXSocketStreams(NSString *host, NSInteger port, int fd, NSInputStream **in, NSOutputStream **out);

@interface __APXStreamStep : NSObject {
 @public
  NSUInteger _min, _max, _at;
  NSMutableData *_got;
  NSData *_data;
  void (^_read)(NSData *, BOOL, NSError *);
  void (^_wrote)(NSError *);
  dispatch_block_t _other;  // closes, secures, hands over
  BOOL _done;
}
@end
@implementation __APXStreamStep
@end

@interface NSURLSessionStreamTask () <NSStreamDelegate>
@end
@implementation NSURLSessionStreamTask {
  NSString *_host;
  NSInteger _port;
  dispatch_queue_t _queue;  // guards all that follows
  NSInputStream *_in;
  NSOutputStream *_out;
  NSMutableArray<__APXStreamStep *> *_reads, *_writes;
  NSError *_end;
  BOOL _open, _readClosed, _writeClosed, _handedOver;
}
- (void)_apxSetHost:(NSString *)host port:(NSInteger)port {
  _host = [host copy];
  _port = port;
  _queue = dispatch_queue_create("com.apple.NSURLSession-stream", DISPATCH_QUEUE_SERIAL);
  _reads = [NSMutableArray array];
  _writes = [NSMutableArray array];
}
- (NSString *)description { return [NSString stringWithFormat:@"LocalStreamTask <%p>.<%lu>", (void *)self, (unsigned long)self.taskIdentifier]; }

- (void)_apxRun {
  dispatch_async(_queue, ^{
    if (self->_in || self->_end) return;
    NSInputStream *in;
    NSOutputStream *out;
    APXSocketStreams(self->_host, self->_port, -1, &in, &out);
    self->_in = in, self->_out = out;
    in.delegate = out.delegate = self;
    [in _apxSetQueue:self->_queue];
    [out _apxSetQueue:self->_queue];
    [self _apxStep];  // TLS asked for before the first resume begins with the connection
    [in open];
    [out open];
  });
}
- (void)_apxResume {
  [super _apxResume];
  dispatch_async(_queue, ^{ [self _apxStep]; });
}
- (void)stream:(NSStream *)stream handleEvent:(NSStreamEvent)event {
  if (_handedOver || _end) return;
  if (event == NSStreamEventOpenCompleted) _open = YES;
  if (event == NSStreamEventErrorOccurred) {
    NSError *why = stream.streamError;
    BOOL secure = [why.domain isEqualToString:NSOSStatusErrorDomain] || [why.domain isEqualToString:NSStreamSocketSSLErrorDomain];
    // UNDOCUMENTED: which errors. These are the ones that a request to the host would end with.
    NSInteger code = secure ? NSURLErrorSecureConnectionFailed : _open ? NSURLErrorNetworkConnectionLost
                     : [why.domain isEqualToString:NSPOSIXErrorDomain] ? NSURLErrorCannotConnectToHost : NSURLErrorCannotFindHost;
    NSMutableDictionary *info = [@{NSLocalizedDescriptionKey : why.localizedDescription ?: @""} mutableCopy];
    info[NSUnderlyingErrorKey] = why;
    return [self _apxFinish:[NSError errorWithDomain:NSURLErrorDomain code:code userInfo:info]];
  }
  [self _apxStep];
}

- (void)_apxAdd:(__APXStreamStep *)step to:(NSMutableArray *)list timeout:(NSTimeInterval)timeout {
  dispatch_async(_queue, ^{
    if (self->_end || self->_handedOver) return [self _apxFail:step with:self->_end ?: [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOTCONN userInfo:nil]];
    [list addObject:step];
    if (timeout > 0 && timeout < 1e8)
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)), self->_queue, ^{
        if (step->_done || ![list containsObject:step]) return;
        [list removeObjectIdenticalTo:step];
        [self->_in _apxUnread:step->_got];  // too few for this read; the next one, or who takes over the streams, gets them
        [self _apxFail:step with:APXURLError(NSURLErrorTimedOut, nil)];
        [self _apxStep];
      });
    [self _apxStep];
  });
}
- (void)_apxFail:(__APXStreamStep *)step with:(NSError *)error {
  step->_done = YES;
  if (step->_read) [self _apxEnqueue:^{ step->_read(nil, NO, error); }];
  if (step->_wrote) [self _apxEnqueue:^{ step->_wrote(error); }];
}
// Does what can be done now, on the queue. The streams tell when more can.
- (void)_apxStep {
  if (_end || _handedOver || !_in || self.state == NSURLSessionTaskStateSuspended) return;
  uint8_t buffer[16384];
  while (_reads.count && !_handedOver) {
    __APXStreamStep *s = _reads[0];
    if (s->_other) {
      [_reads removeObjectAtIndex:0];
      s->_other();
      continue;
    }
    BOOL end = _readClosed || _in.streamStatus == NSStreamStatusAtEnd;
    while (!end && s->_got.length < s->_max && _in.hasBytesAvailable) {
      NSInteger n = [_in read:buffer maxLength:MIN(sizeof buffer, s->_max - s->_got.length)];
      if (n > 0) [s->_got appendBytes:buffer length:(NSUInteger)n];
      else end = YES;
    }
    if (!end && _in.streamStatus == NSStreamStatusAtEnd) end = YES;
    if (!end && s->_got.length < MAX(1u, s->_min)) break;
    [_reads removeObjectAtIndex:0];
    s->_done = YES;
    NSData *data = [s->_got copy];
    [self _apxEnqueue:^{ s->_read(data, end, nil); }];
  }
  while (_writes.count && !_handedOver) {
    __APXStreamStep *s = _writes[0];
    if (s->_other) {
      [_writes removeObjectAtIndex:0];
      s->_other();
      continue;
    }
    if (_writeClosed) {
      [_writes removeObjectAtIndex:0];
      [self _apxFail:s with:[NSError errorWithDomain:NSPOSIXErrorDomain code:EPIPE userInfo:nil]];
      continue;
    }
    while (s->_at < s->_data.length && _out.hasSpaceAvailable) {
      NSInteger n = [_out write:(const uint8_t *)s->_data.bytes + s->_at maxLength:s->_data.length - s->_at];
      if (n <= 0) break;
      s->_at += (NSUInteger)n;
    }
    if (s->_at < s->_data.length) break;
    [_writes removeObjectAtIndex:0];
    s->_done = YES;
    [self _apxEnqueue:^{ s->_wrote(nil); }];
  }
}

- (void)readDataOfMinLength:(NSUInteger)min maxLength:(NSUInteger)max timeout:(NSTimeInterval)timeout
          completionHandler:(void (^)(NSData *, BOOL, NSError *))handler {
  __APXStreamStep *s = [__APXStreamStep new];
  s->_max = max ?: 1;
  s->_min = MIN(min, s->_max);
  s->_got = [NSMutableData data];
  s->_read = [handler copy];
  [self _apxAdd:s to:_reads timeout:timeout];
}
- (void)writeData:(NSData *)data timeout:(NSTimeInterval)timeout completionHandler:(void (^)(NSError *))handler {
  __APXStreamStep *s = [__APXStreamStep new];
  s->_data = [data copy];
  s->_wrote = [handler copy];
  [self _apxAdd:s to:_writes timeout:timeout];
}
- (void)_apxThen:(dispatch_block_t)block in:(NSMutableArray *)list {
  __APXStreamStep *s = [__APXStreamStep new];
  s->_other = block;
  [self _apxAdd:s to:list timeout:0];
}
- (void)_apxTell:(SEL)method then:(void (^)(id delegate))call {
  id d = [self _apxDelegateFor:method];
  if (d) [self _apxEnqueue:^{ call(d); }];
}
- (void)closeRead {
  [self _apxThen:^{
    if (self->_readClosed) return;
    self->_readClosed = YES;
    [self->_in close];
    [self _apxTell:@selector(URLSession:readClosedForStreamTask:) then:^(id d) { [d URLSession:self->_session readClosedForStreamTask:self]; }];
    if (self->_writeClosed) [self _apxFinish:nil];
  } in:_reads];
}
- (void)closeWrite {
  [self _apxThen:^{
    if (self->_writeClosed) return;
    self->_writeClosed = YES;
    [self->_out setProperty:@YES forKey:@"apx.halfClose"];
    [self->_out close];
    [self _apxTell:@selector(URLSession:writeClosedForStreamTask:) then:^(id d) { [d URLSession:self->_session writeClosedForStreamTask:self]; }];
    if (self->_readClosed) [self _apxFinish:nil];
  } in:_writes];
}
// Once both lists have come to it. The streams keep the connection, and the task is over.
- (void)captureStreams {
  [self _apxThen:^{
    [self _apxThen:^{
      if (self->_handedOver) return;
      self->_handedOver = YES;
      NSInputStream *in = self->_in;
      NSOutputStream *out = self->_out;
      in.delegate = out.delegate = nil;
      [in _apxSetQueue:NULL];
      [out _apxSetQueue:NULL];
      self->_in = nil, self->_out = nil;
      [self _apxTell:@selector(URLSession:streamTask:didBecomeInputStream:outputStream:) then:^(id d) {
        [d URLSession:self->_session streamTask:self didBecomeInputStream:in outputStream:out];
      }];
      [self _apxFinish:nil];
    } in:self->_writes];
  } in:_reads];
}
- (void)startSecureConnection {
  [self _apxThen:^{
    [self->_out setProperty:NSStreamSocketSecurityLevelNegotiatedSSL forKey:NSStreamSocketSecurityLevelKey];
  } in:_writes];
}
- (void)stopSecureConnection { APXGap(self, _cmd, "going back from TLS to a plain connection"); }

// Everybody who waits hears why.
- (void)_apxFinish:(NSError *)error {
  if ([self _apxWasCancelled]) error = APXURLError(NSURLErrorCancelled, nil);
  dispatch_async(_queue, ^{
    if (self->_end) return;
    self->_end = error ?: [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOTCONN userInfo:nil];
    for (__APXStreamStep *s in [self->_reads arrayByAddingObjectsFromArray:self->_writes]) [self _apxFail:s with:self->_end];
    [self->_reads removeAllObjects];
    [self->_writes removeAllObjects];
    self->_in.delegate = self->_out.delegate = nil;
    [self->_in close];
    [self->_out close];
    self->_in = nil, self->_out = nil;
    [super _apxFinish:error];
  });
}
@end
