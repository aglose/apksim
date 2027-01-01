// The CFReadStream and CFWriteStream functions, over NSInputStream and NSOutputStream.
#import "Stream_Private.h"
#include <objc/runtime.h>

#define IN(ref) ((__bridge NSInputStream *)(ref))
#define OUT(ref) ((__bridge NSOutputStream *)(ref))
#define S(ref) ((__bridge NSString *)(ref))

const CFStringRef kCFStreamPropertyDataWritten = CFSTR("kCFStreamPropertyDataWritten"), kCFStreamPropertyFileCurrentOffset = CFSTR("kCFStreamPropertyFileCurrentOffset");
const CFStringRef kCFStreamPropertySocketRemoteHostName = CFSTR("kCFStreamPropertySocketRemoteHostName");
const CFStringRef kCFStreamPropertySocketRemotePortNumber = CFSTR("kCFStreamPropertySocketRemotePortNumber");

// Who hears of a stream's events: a C function, with a context that is kept as long as it is set.
@interface __APXStreamClient : NSObject <NSStreamDelegate> {
 @public
  CFOptionFlags _events;
  void (*_callback)(CFTypeRef, CFStreamEventType, void *);
  CFStreamClientContext _context;
}
@end
@implementation __APXStreamClient
- (void)stream:(NSStream *)stream handleEvent:(NSStreamEvent)event {
  if (_events & event) _callback((__bridge CFTypeRef)stream, (CFStreamEventType)event, _context.info);
}
- (void)dealloc {
  if (_context.release && _context.info) _context.release(_context.info);
}
@end
static Boolean set_client(NSStream *stream, CFOptionFlags events, void *callback, const CFStreamClientContext *context) {
  static const char key;
  __APXStreamClient *c = nil;
  if (events && callback) {
    c = [__APXStreamClient new];
    c->_events = events;
    c->_callback = (void (*)(CFTypeRef, CFStreamEventType, void *))callback;
    if (context) c->_context = *context;
    if (c->_context.retain && c->_context.info) c->_context.info = c->_context.retain(c->_context.info);
  }
  stream.delegate = c;
  objc_setAssociatedObject(stream, &key, c, OBJC_ASSOCIATION_RETAIN);
  return true;
}
static CFStreamError error_of(NSStream *stream) {
  NSError *e = stream.streamError;
  if (!e) return (CFStreamError){0, 0};
  return (CFStreamError){[e.domain isEqualToString:NSPOSIXErrorDomain] ? kCFStreamErrorDomainPOSIX : kCFStreamErrorDomainCustom, (SInt32)e.code};
}

CFTypeID CFReadStreamGetTypeID(void) { return (CFTypeID)(__bridge void *)NSInputStream.class; }
CFTypeID CFWriteStreamGetTypeID(void) { return (CFTypeID)(__bridge void *)NSOutputStream.class; }
@implementation NSInputStream (CFType)
- (CFTypeID)_cfTypeID { return CFReadStreamGetTypeID(); }
@end
@implementation NSOutputStream (CFType)
- (CFTypeID)_cfTypeID { return CFWriteStreamGetTypeID(); }
@end

CFReadStreamRef CFReadStreamCreateWithBytesNoCopy(CFAllocatorRef a, const UInt8 *bytes, CFIndex n, CFAllocatorRef deallocator) {
  NSData *data = CFBridgingRelease(CFDataCreateWithBytesNoCopy(a, bytes, n, deallocator));
  return (CFReadStreamRef)CFBridgingRetain([[NSInputStream alloc] initWithData:data]);
}
CFReadStreamRef CFReadStreamCreateWithFile(CFAllocatorRef a, CFURLRef url) { return (CFReadStreamRef)CFBridgingRetain([[NSInputStream alloc] initWithURL:(__bridge NSURL *)url]); }
CFWriteStreamRef CFWriteStreamCreateWithFile(CFAllocatorRef a, CFURLRef url) {
  return (CFWriteStreamRef)CFBridgingRetain([[NSOutputStream alloc] initWithURL:(__bridge NSURL *)url append:NO]);
}
CFWriteStreamRef CFWriteStreamCreateWithAllocatedBuffers(CFAllocatorRef a, CFAllocatorRef buffers) { return (CFWriteStreamRef)CFBridgingRetain([[NSOutputStream alloc] initToMemory]); }
static void hand_out(NSInputStream *in, NSOutputStream *out, CFReadStreamRef *read, CFWriteStreamRef *write) {
  if (read) *read = (CFReadStreamRef)CFBridgingRetain(in);
  if (write) *write = (CFWriteStreamRef)CFBridgingRetain(out);
}
void CFStreamCreateBoundPair(CFAllocatorRef a, CFReadStreamRef *read, CFWriteStreamRef *write, CFIndex size) {
  NSInputStream *in;
  NSOutputStream *out;
  [NSStream getBoundStreamsWithBufferSize:size inputStream:&in outputStream:&out];
  hand_out(in, out, read, write);
}
void CFStreamCreatePairWithSocket(CFAllocatorRef a, CFSocketNativeHandle fd, CFReadStreamRef *read, CFWriteStreamRef *write) {
  NSInputStream *in = nil;
  NSOutputStream *out = nil;
  APXSocketStreams(nil, 0, fd, read ? &in : NULL, write ? &out : NULL);
  hand_out(in, out, read, write);
}
void CFStreamCreatePairWithSocketToHost(CFAllocatorRef a, CFStringRef host, UInt32 port, CFReadStreamRef *read, CFWriteStreamRef *write) {
  NSInputStream *in = nil;
  NSOutputStream *out = nil;
  APXSocketStreams(S(host), port, -1, read ? &in : NULL, write ? &out : NULL);
  hand_out(in, out, read, write);
}
CFStreamStatus CFReadStreamGetStatus(CFReadStreamRef s) { return (CFStreamStatus)IN(s).streamStatus; }
CFStreamStatus CFWriteStreamGetStatus(CFWriteStreamRef s) { return (CFStreamStatus)OUT(s).streamStatus; }
CFErrorRef CFReadStreamCopyError(CFReadStreamRef s) { return (CFErrorRef)CFBridgingRetain(IN(s).streamError); }
CFErrorRef CFWriteStreamCopyError(CFWriteStreamRef s) { return (CFErrorRef)CFBridgingRetain(OUT(s).streamError); }
CFStreamError CFReadStreamGetError(CFReadStreamRef s) { return error_of(IN(s)); }
CFStreamError CFWriteStreamGetError(CFWriteStreamRef s) { return error_of(OUT(s)); }
static Boolean open_it(NSStream *s) {
  if (s.streamStatus != NSStreamStatusNotOpen) return false;
  [s open];
  return s.streamStatus != NSStreamStatusError;
}
Boolean CFReadStreamOpen(CFReadStreamRef s) { return open_it(IN(s)); }
Boolean CFWriteStreamOpen(CFWriteStreamRef s) { return open_it(OUT(s)); }
void CFReadStreamClose(CFReadStreamRef s) { [IN(s) close]; }
void CFWriteStreamClose(CFWriteStreamRef s) { [OUT(s) close]; }
Boolean CFReadStreamHasBytesAvailable(CFReadStreamRef s) { return IN(s).hasBytesAvailable; }
Boolean CFWriteStreamCanAcceptBytes(CFWriteStreamRef s) { return OUT(s).hasSpaceAvailable; }
CFIndex CFReadStreamRead(CFReadStreamRef s, UInt8 *buffer, CFIndex n) { return [IN(s) read:buffer maxLength:n]; }
CFIndex CFWriteStreamWrite(CFWriteStreamRef s, const UInt8 *buffer, CFIndex n) { return [OUT(s) write:buffer maxLength:n]; }
CFTypeRef CFReadStreamCopyProperty(CFReadStreamRef s, CFStreamPropertyKey key) { return CFBridgingRetain([IN(s) propertyForKey:S(key)]); }
CFTypeRef CFWriteStreamCopyProperty(CFWriteStreamRef s, CFStreamPropertyKey key) { return CFBridgingRetain([OUT(s) propertyForKey:S(key)]); }
Boolean CFReadStreamSetProperty(CFReadStreamRef s, CFStreamPropertyKey key, CFTypeRef value) { return [IN(s) setProperty:(__bridge id)value forKey:S(key)]; }
Boolean CFWriteStreamSetProperty(CFWriteStreamRef s, CFStreamPropertyKey key, CFTypeRef value) { return [OUT(s) setProperty:(__bridge id)value forKey:S(key)]; }
Boolean CFReadStreamSetClient(CFReadStreamRef s, CFOptionFlags events, CFReadStreamClientCallBack callback, CFStreamClientContext *context) {
  return set_client(IN(s), events, callback, context);
}
Boolean CFWriteStreamSetClient(CFWriteStreamRef s, CFOptionFlags events, CFWriteStreamClientCallBack callback, CFStreamClientContext *context) {
  return set_client(OUT(s), events, callback, context);
}
void CFReadStreamScheduleWithRunLoop(CFReadStreamRef s, CFRunLoopRef loop, CFRunLoopMode mode) { [IN(s) scheduleInRunLoop:(__bridge NSRunLoop *)loop forMode:S(mode)]; }
void CFWriteStreamScheduleWithRunLoop(CFWriteStreamRef s, CFRunLoopRef loop, CFRunLoopMode mode) { [OUT(s) scheduleInRunLoop:(__bridge NSRunLoop *)loop forMode:S(mode)]; }
void CFReadStreamUnscheduleFromRunLoop(CFReadStreamRef s, CFRunLoopRef loop, CFRunLoopMode mode) { [IN(s) removeFromRunLoop:(__bridge NSRunLoop *)loop forMode:S(mode)]; }
void CFWriteStreamUnscheduleFromRunLoop(CFWriteStreamRef s, CFRunLoopRef loop, CFRunLoopMode mode) { [OUT(s) removeFromRunLoop:(__bridge NSRunLoop *)loop forMode:S(mode)]; }
void CFReadStreamSetDispatchQueue(CFReadStreamRef s, dispatch_queue_t q) { [IN(s) _apxSetQueue:q]; }
void CFWriteStreamSetDispatchQueue(CFWriteStreamRef s, dispatch_queue_t q) { [OUT(s) _apxSetQueue:q]; }
dispatch_queue_t CFReadStreamCopyDispatchQueue(CFReadStreamRef s) { return IN(s)._apxQueue; }
dispatch_queue_t CFWriteStreamCopyDispatchQueue(CFWriteStreamRef s) { return OUT(s)._apxQueue; }
