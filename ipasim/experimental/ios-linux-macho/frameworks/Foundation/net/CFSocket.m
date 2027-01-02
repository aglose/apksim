// CFSocket: a BSD socket whose events come to a run loop.
#import "Net_Private.h"
#import <CoreFoundation/CFSocket.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdatomic.h>
#include <sys/socket.h>
#include <unistd.h>

enum { READS = 3 };  // reading, accepting or data: one of them

@interface __APXSocket : NSObject {
 @package
  int _fd;  // @synchronized(self); -1 once invalid, for its number may be another file's then
  CFOptionFlags _types, _flags, _enabled;
  CFSocketCallBack _callback;
  CFSocketContext _context;
  BOOL _valid, _connected;  // _connected: the app knows how the connection went
  dispatch_source_t _watch[2];  // to read, to write: made when first wanted, and paused from an event until the callback was called
  BOOL _paused[2];
  atomic_uint _ready;  // CFSocketCallBackType, of what has happened
  CFRunLoopSourceRef _source;
  NSHashTable *_loops;
}
- (void)look;
@end
static __APXSocket *K(CFSocketRef s) { return (__bridge __APXSocket *)s; }
static void let_go(CFSocketContext c) {
  if (c.release && c.info) c.release(c.info);
}

@implementation __APXSocket
- (CFTypeID)_cfTypeID { return CFSocketGetTypeID(); }
- (NSString *)description { return [NSString stringWithFormat:@"<CFSocket %p>{valid = %s, socket = %d}", self, _valid ? "Yes" : "No", _fd]; }
- (void)dealloc { let_go([self invalidate]); }
- (CFSocketContext)invalidate {  // returns what is to be let go of, which runs code of the app: not under the lock
  if (!_valid) return (CFSocketContext){0};
  _valid = NO;
  for (int i = 0; i < 2; i++) {
    if (!_watch[i]) continue;
    dispatch_source_cancel(_watch[i]);
    if (_paused[i]) dispatch_resume(_watch[i]);
    _watch[i] = nil;
  }
  if (_source) {
    CFRunLoopSourceInvalidate(_source);
    CFRelease(_source);
    _source = NULL;
  }
  if (_flags & kCFSocketCloseOnInvalidate) close(_fd);
  _fd = -1;
  CFSocketContext was = _context;
  _context.info = NULL;
  return was;
}
// Waits for what the enabled callbacks need.
- (void)look {
  if (!_valid || !_source) return;
  CFOptionFlags wanted[2] = {_enabled & _types & READS, _enabled & _types & kCFSocketWriteCallBack};
  if (!_connected) wanted[1] |= _types & kCFSocketConnectCallBack;  // once: what is connected can always be written to
  for (int i = 0; i < 2; i++) {
    if (!wanted[i]) continue;
    if (!_watch[i]) {
      __weak __APXSocket *me = self;
      dispatch_source_t w = dispatch_source_create(i ? DISPATCH_SOURCE_TYPE_WRITE : DISPATCH_SOURCE_TYPE_READ, (uintptr_t)_fd, 0, dispatch_get_global_queue(0, 0));
      dispatch_source_set_event_handler(w, ^{ [me ready:i]; });
      _watch[i] = w;
      dispatch_resume(w);
    } else if (_paused[i]) {
      _paused[i] = NO;
      dispatch_resume(_watch[i]);
    }
  }
}
- (void)ready:(int)i {
  @synchronized(self) {
    if (!_valid || _paused[i]) return;
    _paused[i] = YES;
    dispatch_suspend(_watch[i]);
    atomic_fetch_or(&_ready, 1u << i);
    if (_source) CFRunLoopSourceSignal(_source);
    for (NSRunLoop *loop in _loops) CFRunLoopWakeUp(loop.getCFRunLoop);
  }
}
// Another thread may invalidate the socket at any time, and let go of the info: the call has its own hold on it, or is not
// made, which is NO.
- (BOOL)call:(CFSocketCallBackType)type address:(NSData *)address data:(const void *)data {
  CFSocketContext c;
  @synchronized(self) {
    if (!_valid || !_callback) return NO;
    c = _context;
    if (c.retain && c.info) c.info = (void *)c.retain(c.info);
  }
  _callback((__bridge CFSocketRef)self, type, (__bridge CFDataRef)address, data, c.info);
  if (c.retain) let_go(c);
  return YES;
}
static NSData *address_of(int (*get)(int, struct sockaddr *, socklen_t *), int fd) {
  struct sockaddr_storage a;
  socklen_t n = sizeof a;
  return get(fd, (struct sockaddr *)&a, &n) ? nil : [NSData dataWithBytes:&a length:n];
}
static int type_of(int fd) {
  int type = 0;
  socklen_t n = sizeof type;
  getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &n);
  return type;
}
// What is done with the descriptor is done under the lock. A call that may wait cannot keep that, and uses (and closes) another
// descriptor of the same socket; -1 when the socket is invalid.
static int another(__APXSocket *s) {
  @synchronized(s) { return fcntl(s->_fd, F_DUPFD_CLOEXEC, 0); }
}
- (BOOL)connected:(SInt32 *)error {  // YES: just now, or it failed
  @synchronized(self) {
    if (!_valid || _connected || !(_types & kCFSocketConnectCallBack)) return NO;
    socklen_t n = sizeof *error;
    getsockopt(_fd, SOL_SOCKET, SO_ERROR, error, &n);
    return _connected = YES;
  }
}
- (void)read {
  CFSocketCallBackType type = _types & READS;
  CFSocketNativeHandle fd = -1;
  NSData *address = nil, *data = nil;
  @synchronized(self) {
    if (!_valid || !(_enabled & type)) return;
    struct pollfd p = {_fd, POLLIN, 0};
    if (type != kCFSocketReadCallBack && poll(&p, 1, 0) <= 0) return;  // the app has taken it itself
    if (!(_flags & type)) _enabled &= ~type;  // not enabled again by itself
    struct sockaddr_storage a;
    socklen_t n = sizeof a;
    if (type == kCFSocketAcceptCallBack) {
      if ((fd = accept(_fd, (struct sockaddr *)&a, &n)) < 0) return;
      address = [NSData dataWithBytes:&a length:n];
    } else if (type == kCFSocketDataCallBack) {
      uint8_t bytes[65536];
      ssize_t got = recvfrom(_fd, bytes, sizeof bytes, 0, (struct sockaddr *)&a, &n);
      if (!got && type_of(_fd) == SOCK_STREAM) _enabled &= ~type;  // the end is an empty piece of data, once
      if (got < 0) return;
      address = n ? [NSData dataWithBytes:&a length:n] : address_of(getpeername, _fd);
      data = [NSData dataWithBytes:bytes length:got];
    }
  }
  BOOL called = [self call:type address:address data:fd >= 0 ? (const void *)&fd : (__bridge const void *)data];
  if (!called && fd >= 0) close(fd);
}
- (void)perform {
  unsigned ready = atomic_exchange(&_ready, 0);
  // First how a connection went: a read would take the error from the socket.
  unsigned tells = (_types & READS) == kCFSocketAcceptCallBack ? 2 : 3;
  SInt32 error = 0;
  if (ready & tells && [self connected:&error]) {
    ready &= ~2u;
    [self call:kCFSocketConnectCallBack address:nil data:error ? &error : NULL];
  }
  if (ready & 1) [self read];
  if (ready & 2) {
    BOOL writes;
    @synchronized(self) {
      writes = _enabled & _types & kCFSocketWriteCallBack;
      if (!(_flags & kCFSocketAutomaticallyReenableWriteCallBack)) _enabled &= ~kCFSocketWriteCallBack;
    }
    if (writes) [self call:kCFSocketWriteCallBack address:nil data:NULL];
  }
  @synchronized(self) { [self look]; }
}
@end

CFTypeID CFSocketGetTypeID(void) { return (CFTypeID)(__bridge void *)__APXSocket.class; }
CFSocketRef CFSocketCreateWithNative(CFAllocatorRef a, CFSocketNativeHandle fd, CFOptionFlags types, CFSocketCallBack callback, const CFSocketContext *context) {
  if (fd < 0) return NULL;
  __APXSocket *s = [__APXSocket new];
  s->_fd = fd, s->_types = s->_enabled = types, s->_callback = callback, s->_valid = YES;
  s->_flags = kCFSocketCloseOnInvalidate | READS;
  s->_loops = [NSHashTable weakObjectsHashTable];
  if (context) s->_context = *context;
  if (s->_context.retain && s->_context.info) s->_context.info = (void *)s->_context.retain(s->_context.info);
  return (CFSocketRef)CFBridgingRetain(s);
}
CFSocketRef CFSocketCreate(CFAllocatorRef a, SInt32 family, SInt32 type, SInt32 protocol, CFOptionFlags types, CFSocketCallBack callback, const CFSocketContext *context) {
  if (family <= 0) family = PF_INET;
  if (family == PF_INET || family == PF_INET6) {
    if (type <= 0) type = SOCK_STREAM;
    if (protocol <= 0) protocol = type == SOCK_STREAM ? IPPROTO_TCP : type == SOCK_DGRAM ? IPPROTO_UDP : protocol;
  }
  return CFSocketCreateWithNative(a, socket(family, type, protocol), types, callback, context);
}
CFSocketError CFSocketSetAddress(CFSocketRef ref, CFDataRef address) {
  __APXSocket *s = K(ref);
  @synchronized(s) {
    if (!address || bind(s->_fd, (const struct sockaddr *)CFDataGetBytePtr(address), (socklen_t)CFDataGetLength(address))) return kCFSocketError;
    return type_of(s->_fd) == SOCK_STREAM && listen(s->_fd, 256) ? kCFSocketError : kCFSocketSuccess;
  }
}
CFSocketError CFSocketConnectToAddress(CFSocketRef ref, CFDataRef address, CFTimeInterval timeout) {
  __APXSocket *s = K(ref);
  int fd = address ? another(s) : -1;
  if (fd < 0) return kCFSocketError;
  int flags = fcntl(fd, F_GETFL);
  fcntl(fd, F_SETFL, flags | O_NONBLOCK);
  int r = connect(fd, (const struct sockaddr *)CFDataGetBytePtr(address), (socklen_t)CFDataGetLength(address)), error = r ? errno : 0;
  if (timeout < 0) {  // in the background: the connect callback says how it went, and the socket stays as it is
    fcntl(fd, F_SETFL, flags);
    close(fd);
    if (error == EINPROGRESS) @synchronized(s) {
      s->_connected = NO;  // another attempt may have failed before
      [s look];
    }
    return r && error != EINPROGRESS ? kCFSocketError : kCFSocketSuccess;
  }
  if (error == EINPROGRESS) {
    struct pollfd p = {fd, POLLOUT, 0};
    if (poll(&p, 1, (int)MIN(timeout * 1000, 1e9)) <= 0) error = ETIMEDOUT;
    else {
      socklen_t n = sizeof error;
      getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &n);
    }
  }
  fcntl(fd, F_SETFL, flags);
  close(fd);
  if (error != ETIMEDOUT) s->_connected = YES;  // what the caller is told here, no callback says again
  return !error ? kCFSocketSuccess : error == ETIMEDOUT ? kCFSocketTimeout : kCFSocketError;
}
void CFSocketInvalidate(CFSocketRef s) {
  CFSocketContext c;
  @synchronized(K(s)) { c = [K(s) invalidate]; }
  let_go(c);
}
Boolean CFSocketIsValid(CFSocketRef s) { return K(s)->_valid; }
CFDataRef CFSocketCopyAddress(CFSocketRef s) {
  @synchronized(K(s)) { return (CFDataRef)CFBridgingRetain(address_of(getsockname, K(s)->_fd)); }
}
CFDataRef CFSocketCopyPeerAddress(CFSocketRef s) {
  @synchronized(K(s)) { return (CFDataRef)CFBridgingRetain(address_of(getpeername, K(s)->_fd)); }
}
void CFSocketGetContext(CFSocketRef s, CFSocketContext *context) { @synchronized(K(s)) { *context = K(s)->_context; } }
CFSocketNativeHandle CFSocketGetNative(CFSocketRef s) { return K(s)->_fd; }
CFOptionFlags CFSocketGetSocketFlags(CFSocketRef s) { return K(s)->_flags; }
void CFSocketSetSocketFlags(CFSocketRef s, CFOptionFlags flags) { K(s)->_flags = flags; }
void CFSocketDisableCallBacks(CFSocketRef s, CFOptionFlags types) { @synchronized(K(s)) { K(s)->_enabled &= ~types; } }
void CFSocketEnableCallBacks(CFSocketRef s, CFOptionFlags types) {
  @synchronized(K(s)) {
    K(s)->_enabled |= types & K(s)->_types;
    [K(s) look];
  }
}
CFSocketError CFSocketSendData(CFSocketRef s, CFDataRef address, CFDataRef data, CFTimeInterval timeout) {
  int fd = another(K(s));
  if (fd < 0) return kCFSocketError;
  struct pollfd p = {fd, POLLOUT, 0};
  if (timeout > 0 && poll(&p, 1, (int)MIN(timeout * 1000, 1e9)) <= 0) {
    close(fd);
    return kCFSocketTimeout;
  }
  const struct sockaddr *to = address ? (const struct sockaddr *)CFDataGetBytePtr(address) : NULL;
  ssize_t n = sendto(fd, CFDataGetBytePtr(data), (size_t)CFDataGetLength(data), 0, to, address ? (socklen_t)CFDataGetLength(address) : 0);
  close(fd);
  return n < 0 ? kCFSocketError : kCFSocketSuccess;
}

static const void *keep(const void *info) { return CFRetain(info); }
static void drop(const void *info) { CFRelease(info); }
static void scheduled(void *info, CFRunLoopRef loop, CFRunLoopMode mode) {
  __APXSocket *s = K(info);
  @synchronized(s) {
    [s->_loops addObject:(__bridge NSRunLoop *)loop];
    [s look];
  }
}
static void perform(void *info) { [K(info) perform]; }  // the run loop keeps the source for it, and that the socket
CFRunLoopSourceRef CFSocketCreateRunLoopSource(CFAllocatorRef a, CFSocketRef ref, CFIndex order) {
  __APXSocket *s = K(ref);
  if (!s->_valid) return NULL;
  if (!s->_source) {
    CFRunLoopSourceContext context = {.info = (void *)ref, .retain = keep, .release = drop, .schedule = scheduled, .perform = perform};
    s->_source = CFRunLoopSourceCreate(a, order, &context);
  }
  return (CFRunLoopSourceRef)CFRetain(s->_source);
}
