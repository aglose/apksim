// The CF interface to the same device-local registry as NSNetService. Reuse
// its permission check, name collision policy, watch and run loop delivery.
#import <CFNetwork/CFNetwork.h>
#import <Foundation/Foundation.h>
#include <math.h>

@interface APXServiceClient : NSObject {
 @public
  CFNetServiceClientCallBack callback;
  CFNetServiceClientContext context;
}
@end
@implementation APXServiceClient
- (void)dealloc { if (context.release) context.release(context.info); }
@end

static CFStreamError serviceError(NSInteger code) {
  return (CFStreamError){code ? kCFStreamErrorDomainNetServices : 0, (SInt32)code};
}

@interface APXCFNetService : NSNetService <NSNetServiceDelegate> {
 @public
  APXServiceClient *client;
  NSRunLoop *loop;
  NSMutableSet *modes;
  BOOL active, synchronous;  // synchronous remains set until its caller has collected the result
  NSInteger result;
}
@end
@implementation APXCFNetService
- (CFTypeID)_cfTypeID { return CFNetServiceGetTypeID(); }
- (void)complete:(NSInteger)code {
  __attribute__((objc_precise_lifetime)) APXServiceClient *to = nil;
  @synchronized(self) {
    if (!active) return;
    if (code || synchronous) active = NO;
    result = code;
    if (!synchronous) to = client;
  }
  // A callback may remove itself, replace its context or cancel the service.
  if (to) {
    CFStreamError error = serviceError(code);
    to->callback((__bridge CFNetServiceRef)self, &error, to->context.info);
  }
}
- (void)netServiceDidPublish:(NSNetService *)sender {
  // A synchronous registration stays on the calling thread until cancelled.
  @synchronized(self) { if (synchronous) return; }
  [self complete:0];
}
- (void)netServiceDidResolveAddress:(NSNetService *)sender { [self complete:0]; }
- (void)netService:(NSNetService *)sender didNotPublish:(NSDictionary *)error { [self complete:[error[NSNetServicesErrorCode] integerValue]]; }
- (void)netService:(NSNetService *)sender didNotResolve:(NSDictionary *)error { [self complete:[error[NSNetServicesErrorCode] integerValue]]; }
@end

static APXCFNetService *service(CFNetServiceRef s) { return (__bridge APXCFNetService *)s; }
CFTypeID CFNetServiceGetTypeID(void) { return (CFTypeID)APXCFNetService.class; }
CFNetServiceRef CFNetServiceCreate(CFAllocatorRef a, CFStringRef domain, CFStringRef type, CFStringRef name, SInt32 port) {
  if (!domain || !type || !name) return NULL;
  APXCFNetService *s = [[APXCFNetService alloc] initWithDomain:(__bridge NSString *)domain type:(__bridge NSString *)type
                                                         name:(__bridge NSString *)name port:port];
  s.delegate = s;
  s->modes = [NSMutableSet set];
  [s removeFromRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
  return (__bridge_retained CFNetServiceRef)s;
}
CFNetServiceRef CFNetServiceCreateCopy(CFAllocatorRef a, CFNetServiceRef s) {
  CFNetServiceRef copy = CFNetServiceCreate(a, CFNetServiceGetDomain(s), CFNetServiceGetType(s), CFNetServiceGetName(s), CFNetServiceGetPortNumber(s));
  CFDataRef record = CFNetServiceGetTXTData(s);
  if (copy && record) CFNetServiceSetTXTData(copy, record);
  return copy;
}
CFStringRef CFNetServiceGetDomain(CFNetServiceRef s) { return (__bridge CFStringRef)service(s).domain; }
CFStringRef CFNetServiceGetType(CFNetServiceRef s) { return (__bridge CFStringRef)service(s).type; }
CFStringRef CFNetServiceGetName(CFNetServiceRef s) { return (__bridge CFStringRef)service(s).name; }
CFStringRef CFNetServiceGetTargetHost(CFNetServiceRef s) { return (__bridge CFStringRef)service(s).hostName; }
SInt32 CFNetServiceGetPortNumber(CFNetServiceRef s) { return (SInt32)service(s).port; }
CFArrayRef CFNetServiceGetAddressing(CFNetServiceRef s) { return (__bridge CFArrayRef)service(s).addresses; }
CFDataRef CFNetServiceGetTXTData(CFNetServiceRef s) { return (__bridge CFDataRef)service(s).TXTRecordData; }
Boolean CFNetServiceSetTXTData(CFNetServiceRef s, CFDataRef data) { return [service(s) setTXTRecordData:(__bridge NSData *)data]; }

CFDataRef CFNetServiceCreateTXTDataWithDictionary(CFAllocatorRef a, CFDictionaryRef pairs) {
  NSMutableData *out = [NSMutableData data];
  NSDictionary *values = (__bridge NSDictionary *)pairs;
  for (NSString *name in values) {
    if (![name isKindOfClass:NSString.class] || !name.length || name.length > 255) return NULL;
    for (NSUInteger i = 0; i < name.length; i++) {
      unichar c = [name characterAtIndex:i];
      if (c < 32 || c > 126 || c == '=') return NULL;
    }
    id value = values[name];
    if ([value isKindOfClass:NSString.class]) value = [value dataUsingEncoding:NSUTF8StringEncoding];
    if (![value isKindOfClass:NSData.class] || name.length + 1 + [value length] > 255) return NULL;
    uint8_t n = (uint8_t)(name.length + 1 + [value length]);
    [out appendBytes:&n length:1];
    [out appendBytes:name.UTF8String length:name.length];
    [out appendBytes:"=" length:1];
    [out appendData:value];
  }
  return CFBridgingRetain(out);
}
CFDictionaryRef CFNetServiceCreateDictionaryWithTXTData(CFAllocatorRef a, CFDataRef record) {
  NSData *data = (__bridge NSData *)record;
  const uint8_t *p = data.bytes;
  for (NSUInteger i = 0; i < data.length; ) {
    uint8_t n = p[i++];
    if (n > data.length - i) return NULL;
    i += n;
  }
  return CFBridgingRetain([NSNetService dictionaryFromTXTRecordData:data]);
}

Boolean CFNetServiceSetClient(CFNetServiceRef ref, CFNetServiceClientCallBack callback, CFNetServiceClientContext *context) {
  APXCFNetService *s = service(ref);
  APXServiceClient *next = nil;
  if (callback) {
    if (!context || context->version != 0) return false;
    next = [APXServiceClient new];
    next->callback = callback;
    next->context = *context;
    if (context->retain) next->context.info = (void *)context->retain(context->info);
  }
  __attribute__((objc_precise_lifetime)) APXServiceClient *old;
  @synchronized(s) { old = s->client; s->client = next; }
  return true;
}
void CFNetServiceScheduleWithRunLoop(CFNetServiceRef ref, CFRunLoopRef rl, CFStringRef mode) {
  APXCFNetService *s = service(ref);
  @synchronized(s) {
    NSRunLoop *loop = (__bridge NSRunLoop *)rl;
    if (loop != s->loop) [s->modes removeAllObjects];
    s->loop = loop;
    [s->modes addObject:(__bridge NSString *)mode];
    [s scheduleInRunLoop:loop forMode:(__bridge NSString *)mode];
  }
}
void CFNetServiceUnscheduleFromRunLoop(CFNetServiceRef ref, CFRunLoopRef rl, CFStringRef mode) {
  APXCFNetService *s = service(ref);
  @synchronized(s) {
    if (s->loop != (__bridge NSRunLoop *)rl) return;
    [s->modes removeObject:(__bridge NSString *)mode];
    [s removeFromRunLoop:s->loop forMode:(__bridge NSString *)mode];
  }
}
void CFNetServiceCancel(CFNetServiceRef ref) {
  APXCFNetService *s = service(ref);
  @synchronized(s) {
    if (!s->active) return;
    s->active = NO;
    s->result = kCFNetServicesErrorCancel;
    // For synchronous work the run-loop owner calls stop as it returns.
    if (!s->synchronous) [s stop];
  }
}

static Boolean begin(APXCFNetService *s, BOOL publish, CFOptionFlags options, CFTimeInterval timeout, CFStreamError *error) {
  @synchronized(s) {
    NSInteger failure = 0;
    if (s->active || s->synchronous) failure = kCFNetServicesErrorInProgress;
    else if ((s->client != nil) != (s->modes.count > 0)) failure = kCFNetServicesErrorMissingRequiredConfiguration;
    else if (!s.type.length || (publish ? s.port < 0 || s.port > 65535 : !s.name.length) ||
             !isfinite(timeout) || timeout > INT64_MAX / 1000000000) failure = kCFNetServicesErrorBadArgument;
    if (error) *error = serviceError(failure);
    if (failure) return false;
    s->active = YES;
    s->synchronous = !s->client;
    if (s->synchronous) [s scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
    if (publish) [s publishWithOptions:options & kCFNetServiceFlagNoAutoRename ? NSNetServiceNoAutoRename : 0];
    else [s resolveWithTimeout:timeout];
    if (!s->synchronous) return true;
  }
  for (;;) {
    @synchronized(s) {
      if (!s->active) {
        s->synchronous = NO;
        [s stop];
        [s removeFromRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
        if (error) *error = serviceError(s->result);
        return !s->result;
      }
    }
    @autoreleasepool { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true); }
  }
}
Boolean CFNetServiceRegisterWithOptions(CFNetServiceRef s, CFOptionFlags options, CFStreamError *error) {
  return begin(service(s), YES, options, 0, error);
}
Boolean CFNetServiceResolveWithTimeout(CFNetServiceRef s, CFTimeInterval timeout, CFStreamError *error) {
  return begin(service(s), NO, 0, timeout, error);
}
