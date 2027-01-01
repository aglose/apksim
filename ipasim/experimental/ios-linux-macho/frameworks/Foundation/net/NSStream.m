// Streams over files, memory, each other and sockets.
#import "Stream_Private.h"
#include <errno.h>
#include <fcntl.h>
#include <os/lock.h>
#include <unistd.h>

NSStreamPropertyKey const NSStreamDataWrittenToMemoryStreamKey = @"kCFStreamPropertyDataWritten";
NSStreamPropertyKey const NSStreamFileCurrentOffsetKey = @"kCFStreamPropertyFileCurrentOffset";
NSStreamPropertyKey const NSStreamSocketSecurityLevelKey = @"kCFStreamPropertySocketSecurityLevel";
NSStreamPropertyKey const NSStreamNetworkServiceType = @"kCFStreamNetworkServiceType";

static __APXSocketStreams *socket_of(__APXStreamPipe *p) { return p ? p->_socket : nil; }

@implementation __APXStreamPipe
- (instancetype)initWithCapacity:(NSUInteger)capacity {
  if ((self = [super init])) {
    _lock = [NSCondition new];
    _bytes = [NSMutableData data];
    _capacity = MAX(capacity, 1);
    _plain = NSNotFound;
  }
  return self;
}
// Whoever waits for this end, in a call or in a run loop, need not any more.
- (void)leave:(BOOL)writer {
  [_lock lock];
  if (writer) _writerClosed = YES;
  else _readerClosed = YES;
  [_lock broadcast];
  [_lock unlock];
  [writer ? _input : _output _apxWake];
  if (writer) [_socket keep:self];
  [_socket moved];
}
- (BOOL)hasRoom { return _socket.direct ? !_full && !_bytes.length : _bytes.length < _capacity; }
- (NSInteger)put:(const uint8_t *)bytes length:(NSUInteger)n {
  if (n && _socket.direct) return [_socket write:bytes length:n to:self];
  n = MIN(n, _capacity - MIN(_bytes.length, _capacity));
  [_bytes appendBytes:bytes length:n];
  [_socket moved];
  return n;
}
@end
@implementation NSStream {
 @protected
  NSStreamStatus _status;
  NSError *_error;
  __weak id<NSStreamDelegate> _delegate;  // an event that is on its way keeps the stream, but not whom it is for
  NSMutableDictionary *_properties;
  os_unfair_lock _where;  // for what follows: the thread of a socket posts events while the app schedules the stream
  NSRunLoop *_loop;
  NSArray<NSString *> *_modes;
  dispatch_queue_t _queue;
  BOOL _posted;
  NSUInteger _turn;  // another one with each change of where events go to: what was posted to the old place is void
}
- (void)open { APXGap(self, _cmd, "an abstract stream"); }
- (void)close { _status = NSStreamStatusClosed; }
- (id<NSStreamDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSStreamDelegate>)d { _delegate = d; }
- (id)propertyForKey:(NSStreamPropertyKey)key { return _properties[key]; }
- (BOOL)setProperty:(id)p forKey:(NSStreamPropertyKey)key {
  if (!_properties) _properties = [NSMutableDictionary dictionary];
  _properties[key] = p;
  return YES;
}
- (void)_apxLook {}  // what has become of a socket meanwhile
- (NSStreamStatus)streamStatus {
  [self _apxLook];
  return _status;
}
- (NSError *)streamError {
  [self _apxLook];
  return _error;
}
- (void)_apxMoved:(void (^)(void))change {
  os_unfair_lock_lock(&_where);
  change();
  _posted = NO;
  _turn++;
  os_unfair_lock_unlock(&_where);
  if (_status != NSStreamStatusNotOpen) [self _apxWake];
}
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
  [self _apxMoved:^{
    self->_loop = loop;
    if (![self->_modes containsObject:mode]) self->_modes = [self->_modes ?: @[] arrayByAddingObject:mode];
  }];
}
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
  [self _apxMoved:^{
    NSMutableArray *others = [self->_modes mutableCopy];
    [others removeObject:mode];
    self->_modes = others;
    if (!others.count) self->_loop = nil;
  }];
}
- (NSStreamEvent)_apxPendingEvent { return NSStreamEventNone; }
// The next event, on the scheduled run loop. One at a time: the next one waits for a read or a write.
- (void)_apxWake {
  if (!_delegate) return;
  os_unfair_lock_lock(&_where);
  if ((_loop || _queue) && !_posted) {
    _posted = YES;
    NSUInteger turn = _turn;
    void (^tell)(void) = ^{ [self _apxTell:turn]; };
    if (_queue) dispatch_async(_queue, tell);
    else [_loop performInModes:_modes block:tell];
  }
  os_unfair_lock_unlock(&_where);
}
- (void)_apxTell:(NSUInteger)turn {
  os_unfair_lock_lock(&_where);
  BOOL valid = turn == _turn;
  if (valid) _posted = NO;
  os_unfair_lock_unlock(&_where);
  NSStreamEvent e = valid ? [self _apxPendingEvent] : NSStreamEventNone;
  if (e != NSStreamEventNone) [self _apxPost:e];
}
- (dispatch_queue_t)_apxQueue { return _queue; }
- (void)_apxSetQueue:(dispatch_queue_t)queue { [self _apxMoved:^{ self->_queue = queue; }]; }
- (void)_apxPost:(NSStreamEvent)event {
  id<NSStreamDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(stream:handleEvent:)]) [d stream:self handleEvent:event];
}
- (void)_apxFailWith:(int)err {
  _status = NSStreamStatusError;
  _error = [NSError errorWithDomain:NSPOSIXErrorDomain code:err userInfo:nil];
}
- (void)_apxLookAt:(__APXStreamPipe *)p {
  if (!p->_socket || (_status != NSStreamStatusOpening && _status != NSStreamStatusOpen)) return;
  [p->_lock lock];
  BOOL output = p->_output == self, closed = output ? p->_writerClosed : p->_readerClosed;  // by another thread
  if (!p->_connecting && !closed) _status = NSStreamStatusOpen;
  if (p->_failure && !closed && (output || !p->_bytes.length)) {  // what came before it can still be read
    _status = NSStreamStatusError;
    _error = p->_failure;
  }
  [p->_lock unlock];
}
+ (void)getBoundStreamsWithBufferSize:(NSUInteger)size inputStream:(NSInputStream **)in outputStream:(NSOutputStream **)out {
  __APXStreamPipe *p = [[__APXStreamPipe alloc] initWithCapacity:size];
  NSInputStream *i = [[NSInputStream alloc] _initApxWithPipe:p];
  NSOutputStream *o = [[NSOutputStream alloc] _initApxWithPipe:p];
  p->_input = i;
  p->_output = o;
  if (in) *in = i;
  if (out) *out = o;
}
@end

@implementation NSInputStream {
  NSData *_data;
  NSUInteger _offset;
  NSString *_path;
  int _fd;
  BOOL _opened, _toldOpen, _toldEnd;
  __APXStreamPipe *_pipe;
}
- (instancetype)init {
  if ((self = [super init])) _fd = -1;
  return self;
}
- (instancetype)initWithData:(NSData *)d {
  if ((self = [self init])) _data = [d copy] ?: [NSData data];
  return self;
}
- (instancetype)initWithFileAtPath:(NSString *)path {
  if (!path || !(self = [self init])) return nil;
  _path = [path copy];
  return self;
}
- (instancetype)initWithURL:(NSURL *)url { return url.isFileURL ? [self initWithFileAtPath:url.path] : nil; }
- (instancetype)_initApxWithPipe:(__APXStreamPipe *)p {
  if ((self = [self init])) _pipe = p;
  return self;
}
- (void)_apxUnread:(NSData *)bytes {
  if (!_pipe || !bytes.length) return;
  [_pipe->_lock lock];
  [_pipe->_bytes replaceBytesInRange:NSMakeRange(0, 0) withBytes:bytes.bytes length:bytes.length];
  [_pipe->_lock unlock];
}
+ (instancetype)inputStreamWithData:(NSData *)d { return [[self alloc] initWithData:d]; }
+ (instancetype)inputStreamWithFileAtPath:(NSString *)p { return [[self alloc] initWithFileAtPath:p]; }
+ (instancetype)inputStreamWithURL:(NSURL *)u { return [[self alloc] initWithURL:u]; }
- (void)dealloc {  // without close, which a subclass may have replaced
  if (_fd >= 0) close(_fd);
  [_pipe leave:NO];
}

- (void)_apxLook {
  if (_pipe) [self _apxLookAt:_pipe];
}
- (void)open {
  if (_status != NSStreamStatusNotOpen) return;
  _status = socket_of(_pipe) ? NSStreamStatusOpening : NSStreamStatusOpen;
  [socket_of(_pipe) open];
  if (_path) {
    _fd = open(_path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (_fd < 0) [self _apxFailWith:errno];
    else if (_offset) lseek(_fd, _offset, SEEK_SET);
  }
  _opened = YES;
  [self _apxWake];
}
- (void)close {
  if (_fd >= 0) close(_fd);
  _fd = -1;
  [_pipe leave:NO];
  _status = NSStreamStatusClosed;
}
- (NSInteger)read:(uint8_t *)buffer maxLength:(NSUInteger)max {
  [self _apxLook];
  if (_status == NSStreamStatusAtEnd) return 0;
  if (_status != NSStreamStatusOpen && _status != NSStreamStatusOpening) return -1;
  NSInteger n = 0;
  if (_data) {
    n = MIN(max, _data.length - _offset);
    memcpy(buffer, (const uint8_t *)_data.bytes + _offset, n);
    _offset += n;
  } else if (_pipe) {
    __APXStreamPipe *p = _pipe;
    [p->_lock lock];
    if (!p->_bytes.length && !p->_writerClosed && !p->_failure) {
      p->_asked = max;
      p->_there = NO;
      [p->_socket moved];
    }
    while (!p->_bytes.length && !p->_writerClosed && !p->_readerClosed && !p->_failure) [p->_lock wait];
    if (p->_readerClosed) n = -1;  // by another thread
    else n = p->_bytes.length || !p->_failure ? MIN(max, p->_bytes.length) : -1;
    if (n > 0) {
      memcpy(buffer, p->_bytes.bytes, n);
      [p->_bytes replaceBytesInRange:NSMakeRange(0, n) withBytes:NULL length:0];
    }
    [p->_lock broadcast];
    [p->_lock unlock];
    if (n > 0) {
      [p->_output _apxWake];
      [p->_socket moved];
    }
    [self _apxLook];
  } else {
    do n = read(_fd, buffer, max); while (n < 0 && errno == EINTR);
    if (n < 0) [self _apxFailWith:errno];
    else _offset += n;
  }
  if (n == 0 && max) _status = NSStreamStatusAtEnd;
  [self _apxWake];
  return n;
}
- (BOOL)getBuffer:(uint8_t **)buffer length:(NSUInteger *)len {
  if (!_data || _status != NSStreamStatusOpen) return NO;
  *buffer = (uint8_t *)_data.bytes + _offset;
  *len = _data.length - _offset;
  return YES;
}
- (BOOL)hasBytesAvailable {
  [self _apxLook];
  if (_status != NSStreamStatusOpen) return NO;
  if (_data) return _offset < _data.length;
  if (_pipe) {
    [_pipe->_lock lock];
    BOOL any = _pipe->_bytes.length > 0 || _pipe->_there;
    [_pipe->_lock unlock];
    return any;
  }
  return YES;  // a file: only a read tells
}
- (NSStreamEvent)_apxPendingEvent {
  [self _apxLook];
  if (!_opened || _status == NSStreamStatusOpening) return NSStreamEventNone;
  if (_status == NSStreamStatusError) return _toldEnd ? NSStreamEventNone : (_toldEnd = YES, NSStreamEventErrorOccurred);
  if (_status == NSStreamStatusClosed) return NSStreamEventNone;
  if (!_toldOpen) {
    _toldOpen = YES;
    [self _apxWake];
    return NSStreamEventOpenCompleted;
  }
  BOOL end = _status == NSStreamStatusAtEnd || (_data && _offset >= _data.length);
  if (_pipe && !end) {
    [_pipe->_lock lock];
    BOOL empty = !_pipe->_bytes.length && !_pipe->_there;
    end = empty && _pipe->_writerClosed;
    [_pipe->_lock unlock];
    if (empty && !end) return NSStreamEventNone;
  }
  if (!end && _path) {
    uint8_t c;
    end = pread(_fd, &c, 1, _offset) == 0;
  }
  if (!end) return NSStreamEventHasBytesAvailable;
  _status = NSStreamStatusAtEnd;
  return _toldEnd ? NSStreamEventNone : (_toldEnd = YES, NSStreamEventEndEncountered);
}
- (id)propertyForKey:(NSStreamPropertyKey)key {
  if ([key isEqualToString:NSStreamFileCurrentOffsetKey] && !_pipe) return @(_offset);
  return socket_of(_pipe) ? [socket_of(_pipe) propertyForKey:key] : [super propertyForKey:key];
}
- (BOOL)setProperty:(id)p forKey:(NSStreamPropertyKey)key {
  if (socket_of(_pipe)) return [socket_of(_pipe) setProperty:p forKey:key];
  if (![key isEqualToString:NSStreamFileCurrentOffsetKey] || _pipe) return [super setProperty:p forKey:key];
  NSUInteger to = [p unsignedIntegerValue];
  if (_data && to > _data.length) return NO;
  _offset = to;
  if (_fd >= 0) lseek(_fd, to, SEEK_SET);
  return YES;
}
@end

@implementation NSOutputStream {
  NSMutableData *_memory;
  uint8_t *_buffer;
  NSUInteger _capacity, _written;
  NSString *_path;
  BOOL _append, _opened, _toldOpen, _toldEnd;
  int _fd;
  __APXStreamPipe *_pipe;
}
- (instancetype)init { return [self initToMemory]; }
- (instancetype)initToMemory {
  if ((self = [super init])) {
    _fd = -1;
    _memory = [NSMutableData data];
  }
  return self;
}
- (instancetype)initToBuffer:(uint8_t *)buffer capacity:(NSUInteger)capacity {
  if ((self = [super init])) {
    _fd = -1;
    _buffer = buffer;
    _capacity = capacity;
  }
  return self;
}
- (instancetype)initToFileAtPath:(NSString *)path append:(BOOL)append {
  if (!path || !(self = [super init])) return nil;
  _fd = -1;
  _path = [path copy];
  _append = append;
  return self;
}
- (instancetype)initWithURL:(NSURL *)url append:(BOOL)append {
  return url.isFileURL ? [self initToFileAtPath:url.path append:append] : nil;
}
- (instancetype)_initApxWithPipe:(__APXStreamPipe *)p {
  if ((self = [super init])) {
    _fd = -1;
    _pipe = p;
  }
  return self;
}
+ (instancetype)outputStreamToMemory { return [[self alloc] initToMemory]; }
+ (instancetype)outputStreamToBuffer:(uint8_t *)b capacity:(NSUInteger)c { return [[self alloc] initToBuffer:b capacity:c]; }
+ (instancetype)outputStreamToFileAtPath:(NSString *)p append:(BOOL)a { return [[self alloc] initToFileAtPath:p append:a]; }
+ (instancetype)outputStreamWithURL:(NSURL *)u append:(BOOL)a { return [[self alloc] initWithURL:u append:a]; }
- (void)dealloc {  // without close, which a subclass may have replaced
  if (_fd >= 0) close(_fd);
  [_pipe leave:YES];
}

- (void)_apxLook {
  if (_pipe) [self _apxLookAt:_pipe];
}
- (void)open {
  if (_status != NSStreamStatusNotOpen) return;
  _status = socket_of(_pipe) ? NSStreamStatusOpening : NSStreamStatusOpen;
  [socket_of(_pipe) open];
  if (_path) {
    _fd = open(_path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_CLOEXEC | (_append ? O_APPEND : O_TRUNC), 0644);
    if (_fd < 0) [self _apxFailWith:errno];
  }
  _opened = YES;
  [self _apxWake];
}
- (void)close {
  if (_fd >= 0) close(_fd);
  _fd = -1;
  [_pipe leave:YES];
  _status = NSStreamStatusClosed;
}
- (NSInteger)write:(const uint8_t *)bytes maxLength:(NSUInteger)n {
  [self _apxLook];
  if (_status != NSStreamStatusOpen && _status != NSStreamStatusOpening) return _status == NSStreamStatusAtEnd ? 0 : -1;
  NSInteger done = n;
  if (_memory) [_memory appendBytes:bytes length:n];
  else if (_buffer) {
    done = MIN(n, _capacity - _written);
    memcpy(_buffer + _written, bytes, done);
    if (_written + done == _capacity) _status = NSStreamStatusAtEnd;
  } else if (_pipe) {
    __APXStreamPipe *p = _pipe;
    BOOL closed, broken;
    [p->_lock lock];
    do {
      // Also for the connection, as on iOS: when that is not made, nothing was written.
      while ((p->_connecting || !p.hasRoom) && !p->_writerClosed && !p->_readerClosed && !p->_failure) [p->_lock wait];
      closed = p->_writerClosed, broken = closed || p->_readerClosed || p->_failure;  // closed: by another thread
      done = broken ? -1 : [p put:bytes length:n];
    } while (done < 0 && !broken);
    [p->_lock broadcast];
    [p->_lock unlock];
    if (broken) {
      if (!closed && !p->_failure) [self _apxFailWith:EPIPE];
      [self _apxLook];
    } else [p->_input _apxWake];
  } else {
    do done = write(_fd, bytes, n); while (done < 0 && errno == EINTR);
    if (done < 0) [self _apxFailWith:errno];
  }
  if (done > 0) _written += done;
  [self _apxWake];
  return done;
}
- (BOOL)hasSpaceAvailable {
  [self _apxLook];
  if (_status != NSStreamStatusOpen) return NO;
  if (!_pipe) return !_buffer || _written < _capacity;
  [_pipe->_lock lock];
  BOOL space = _pipe.hasRoom || _pipe->_readerClosed;  // for the write that says so
  [_pipe->_lock unlock];
  return space;
}
- (NSStreamEvent)_apxPendingEvent {
  [self _apxLook];
  if (!_opened || _status == NSStreamStatusOpening) return NSStreamEventNone;
  if (_status == NSStreamStatusError) return _toldEnd ? NSStreamEventNone : (_toldEnd = YES, NSStreamEventErrorOccurred);
  if (_status == NSStreamStatusClosed) return NSStreamEventNone;
  if (!_toldOpen) {
    _toldOpen = YES;
    [self _apxWake];
    return NSStreamEventOpenCompleted;
  }
  if (_status == NSStreamStatusAtEnd) return _toldEnd ? NSStreamEventNone : (_toldEnd = YES, NSStreamEventEndEncountered);
  return self.hasSpaceAvailable ? NSStreamEventHasSpaceAvailable : NSStreamEventNone;
}
- (id)propertyForKey:(NSStreamPropertyKey)key {
  if ([key isEqualToString:NSStreamDataWrittenToMemoryStreamKey]) return [_memory copy];
  if ([key isEqualToString:NSStreamFileCurrentOffsetKey]) return @(_written);
  return socket_of(_pipe) ? [socket_of(_pipe) propertyForKey:key] : [super propertyForKey:key];
}
- (BOOL)setProperty:(id)p forKey:(NSStreamPropertyKey)key {
  return socket_of(_pipe) ? [socket_of(_pipe) setProperty:p forKey:key] : [super setProperty:p forKey:key];
}
@end

NSData *APXReadAll(NSInputStream *stream, NSError **error) {
  if (stream.streamStatus == NSStreamStatusNotOpen) [stream open];
  NSMutableData *all = [NSMutableData data];
  uint8_t *chunk = malloc(65536);
  NSInteger n;
  while ((n = [stream read:chunk maxLength:65536]) > 0) [all appendBytes:chunk length:n];
  free(chunk);
  if (n < 0) {
    APXSetError(error, stream.streamError ?: APXCocoaError(NSPropertyListReadStreamError, @"The stream is not open"));
    return nil;
  }
  return all;
}
NSInteger APXWriteAll(NSOutputStream *stream, NSData *data, NSError **error) {
  const uint8_t *p = data.bytes;
  NSUInteger done = 0;
  while (done < data.length) {
    NSInteger n = [stream write:p + done maxLength:data.length - done];
    if (n <= 0) {
      APXSetError(error, stream.streamError ?: APXCocoaError(NSPropertyListWriteStreamError, @"The stream has no room"));
      return 0;
    }
    done += n;
  }
  return done;
}
