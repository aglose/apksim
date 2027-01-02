// NSNetService and its browser: services of the apps on this machine, which find each other through runtime/bonjour.c. None is told to the
// network, and none of the network's is found. What is found is reached on the loopback interface.
#import "Net_Private.h"
#import <CFNetwork/CFNetwork.h>
#include <arpa/inet.h>
#include <dispatch/dispatch.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
#include "bonjour.h"

NSString *const NSNetServicesErrorCode = @"NSNetServicesErrorCode", *const NSNetServicesErrorDomain = @"NSNetServicesErrorDomain";
static NSDictionary *failed(NSInteger code) { return @{NSNetServicesErrorCode : @(code), NSNetServicesErrorDomain : @(kCFStreamErrorDomainNetServices)}; }
void ApxLocalNetworkAsk(const char *type, void (^done)(int error));  // System/Support/LocalNetwork.m

char *ApxLocalNetworkName(void);

// ---- What is published ----
@interface APXBonjourEntry : NSObject {
 @public
  NSString *_name, *_type;
  NSData *_record;
  NSInteger _port;
}
@end
@implementation APXBonjourEntry
@end
static NSData *unhex(const char *p, size_t n) {
  NSMutableData *d = [NSMutableData dataWithLength:n / 2];
  uint8_t *out = d.mutableBytes;
  for (size_t i = 0; i < n / 2; i++) {
    unsigned v = 0;
    sscanf(p + 2 * i, "%2x", &v);
    out[i] = (uint8_t)v;
  }
  return d;
}
static NSString *bare(NSString *type) { return [type stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"."]].lowercaseString; }
static NSArray<APXBonjourEntry *> *entries(NSString *type) {
  NSMutableArray *all = [NSMutableArray array];
  char *text = apx_bonjour_list(bare(type).UTF8String), *line = text;
  for (char *end; line && (end = strchr(line, '\n')); line = end + 1) {
    char *a = strchr(line, '\t'), *b = strchr(a + 1, '\t'), *c = strchr(b + 1, '\t');
    APXBonjourEntry *e = [APXBonjourEntry new];
    e->_name = [[NSString alloc] initWithData:unhex(line, (size_t)(a - line)) encoding:NSUTF8StringEncoding];
    e->_type = [[NSString alloc] initWithData:unhex(a + 1, (size_t)(b - a - 1)) encoding:NSUTF8StringEncoding];
    e->_record = unhex(b + 1, (size_t)(c - b - 1));
    e->_port = atoi(c + 1);
    if (e->_name && e->_type) [all addObject:e];
  }
  free(text);
  return all;
}
// Calls `look` on the run loop's thread now and after each change, until it is given up.
@interface APXBonjourWatch : NSObject
@end
@implementation APXBonjourWatch {
  dispatch_source_t _source;
}
- (instancetype)initWith:(void (^)(void))look {
  if ((self = [super init])) {
    int fd = apx_bonjour_watch();
    look();
    if (fd < 0) return self;
    dispatch_queue_t queue = dispatch_queue_create("Bonjour", NULL);
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, queue);
    dispatch_source_set_event_handler(_source, ^{
      char bytes[4096];
      while (read(fd, bytes, sizeof bytes) > 0) {}
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), queue, look);
    });
    dispatch_source_set_cancel_handler(_source, ^{ close(fd); });
    dispatch_resume(_source);
  }
  return self;
}
- (void)dealloc { if (_source) dispatch_source_cancel(_source); }
@end
// The run loops and modes that an object is told in; the one it was made on when it has none left is not told.
static void on_loops(NSRunLoop *loop, NSArray *modes, void (^block)(void)) {
  if (!loop || !modes.count) return;
  CFRunLoopRef cf = loop.getCFRunLoop;
  CFRunLoopPerformBlock(cf, (__bridge CFArrayRef)modes, block);
  CFRunLoopWakeUp(cf);
}

@implementation NSNetService {
  NSData *_record;
  __weak id<NSNetServiceDelegate> _delegate;
  NSRunLoop *_loop;
  NSMutableArray *_modes;
  int _handle, _round;  // of what runs now: publishing or resolving; anything of another round is late
  BOOL _busy, _resolved;
  APXBonjourWatch *_resolving, *_monitor;
  NSData *_told;
  dispatch_source_t _listening;
}
@synthesize name = _name, port = _port, hostName = _hostName, addresses = _addresses;
- (instancetype)initWithDomain:(NSString *)domain type:(NSString *)type name:(NSString *)name port:(int)port {
  if ((self = [super init])) {
    _domain = [domain copy], _type = [type copy], _name = [name copy], _port = port;
    _loop = NSRunLoop.currentRunLoop;
    _modes = [NSMutableArray arrayWithObject:NSDefaultRunLoopMode];
  }
  return self;
}
- (instancetype)initWithDomain:(NSString *)domain type:(NSString *)type name:(NSString *)name { return [self initWithDomain:domain type:type name:name port:-1]; }
- (void)dealloc { [self _apxEnd]; }
- (id<NSNetServiceDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSNetServiceDelegate>)d { _delegate = d; }
- (NSString *)description { return [NSString stringWithFormat:@"<NSNetService %p> %@ %@ %@ %ld", self, _domain, _type, _name, (long)_port]; }
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
  if (loop != _loop) _loop = loop, [_modes removeAllObjects];
  if (![_modes containsObject:mode]) [_modes addObject:mode];
}
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode { if (loop == _loop) [_modes removeObject:mode]; }
- (void)_apxTell:(int)round with:(void (^)(NSNetService *me, id d))block {
  __weak NSNetService *weak = self;
  on_loops(_loop, _modes, ^{
    NSNetService *me = weak;
    if (me && me->_round == round) block(me, me->_delegate);
  });
}
- (void)_apxEnd {
  _round++;
  if (_handle > 0) apx_bonjour_unpublish(_handle);
  _handle = 0;
  _busy = NO;
  _resolving = nil;
  if (_listening) dispatch_source_cancel(_listening);
  _listening = nil;
}

- (void)publish { [self publishWithOptions:0]; }
- (void)publishWithOptions:(NSNetServiceOptions)options {
  void (^not)(NSNetService *, id, NSInteger) = ^(NSNetService *me, id d, NSInteger code) {
    if ([d respondsToSelector:@selector(netService:didNotPublish:)]) [d netService:me didNotPublish:failed(code)];
  };
  if (_busy) { [self _apxTell:_round with:^(NSNetService *me, id d) { not(me, d, NSNetServicesActivityInProgress); }]; return; }
  _busy = YES;
  int round = ++_round;
  [self _apxTell:round with:^(NSNetService *me, id d) { if ([d respondsToSelector:@selector(netServiceWillPublish:)]) [d netServiceWillPublish:me]; }];
  __weak NSNetService *weak = self;
  ApxLocalNetworkAsk(NULL, ^(int error) {
    [weak _apxTell:round with:^(NSNetService *me, id d) {
      NSInteger code = error;
      if (!code) code = [me _apxPublish:options];
      if (code) {
        me->_busy = NO;
        not(me, d, code);
      } else if ([d respondsToSelector:@selector(netServiceDidPublish:)]) [d netServiceDidPublish:me];
    }];
  });
}
- (NSInteger)_apxPublish:(NSNetServiceOptions)options {
  if (options & NSNetServiceListenForConnections && ![self _apxListen]) return NSNetServicesUnknownError;
  if (_port < 0 || _port > 65535) return NSNetServicesBadArgumentError;
  char actual[256];
  char *own = _name.length ? NULL : ApxLocalNetworkName();
  NSString *name = own ? @(own) : _name;
  free(own);
  _handle = apx_bonjour_publish(name.UTF8String, bare(_type).UTF8String, (int)_port, _record.bytes, _record.length, !(options & NSNetServiceNoAutoRename), actual);
  if (_handle <= 0) {
    NSInteger code = _handle == -1 ? NSNetServicesCollisionError : NSNetServicesBadArgumentError;
    if (_listening) dispatch_source_cancel(_listening), _listening = nil;
    return code;
  }
  _name = @(actual);
  return 0;
}
- (BOOL)_apxListen {
  struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons((uint16_t)MAX(_port, 0)), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  socklen_t n = sizeof a;
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return NO;
  if (bind(fd, (struct sockaddr *)&a, n) || listen(fd, SOMAXCONN) || getsockname(fd, (struct sockaddr *)&a, &n) || fcntl(fd, F_SETFL, O_NONBLOCK)) {
    close(fd);
    return NO;
  }
  _port = ntohs(a.sin_port);
  _listening = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_global_queue(0, 0));
  __weak NSNetService *weak = self;
  int round = _round;
  dispatch_source_set_event_handler(_listening, ^{
    int peer = accept(fd, NULL, NULL);
    if (peer < 0) return;
    NSNetService *me = weak;
    if (!me) { close(peer); return; }
    fcntl(peer, F_SETFL, 0);
    [me _apxTell:round with:^(NSNetService *s, id d) {
      if (![d respondsToSelector:@selector(netService:didAcceptConnectionWithInputStream:outputStream:)]) { close(peer); return; }
      NSInputStream *in;
      NSOutputStream *out;
      APXSocketStreams(nil, 0, peer, &in, &out);
      CFReadStreamSetProperty((__bridge CFReadStreamRef)in, kCFStreamPropertyShouldCloseNativeSocket, kCFBooleanTrue);
      [d netService:s didAcceptConnectionWithInputStream:in outputStream:out];
    }];
  });
  dispatch_source_set_cancel_handler(_listening, ^{ close(fd); });
  dispatch_resume(_listening);
  return YES;
}

- (APXBonjourEntry *)_apxFind {
  for (APXBonjourEntry *e in entries(_type)) if ([e->_name isEqualToString:_name]) return e;
  return nil;
}
- (void)resolveWithTimeout:(NSTimeInterval)timeout {
  void (^not)(NSNetService *, id, NSInteger) = ^(NSNetService *me, id d, NSInteger code) {
    if ([d respondsToSelector:@selector(netService:didNotResolve:)]) [d netService:me didNotResolve:failed(code)];
  };
  if (_busy) { [self _apxTell:_round with:^(NSNetService *me, id d) { not(me, d, NSNetServicesActivityInProgress); }]; return; }
  _busy = YES;
  _resolved = NO;
  int round = ++_round;
  __weak NSNetService *weak = self;
  [self _apxTell:round with:^(NSNetService *me, id d) { if ([d respondsToSelector:@selector(netServiceWillResolve:)]) [d netServiceWillResolve:me]; }];
  ApxLocalNetworkAsk(NULL, ^(int error) {
    if (error) { [weak _apxTell:round with:^(NSNetService *me, id d) { me->_busy = NO; not(me, d, error); }]; return; }
    [weak _apxTell:round with:^(NSNetService *me, id d) {
      me->_resolving = [[APXBonjourWatch alloc] initWith:^{ [weak _apxTell:round with:^(NSNetService *s, id to) { [s _apxResolve:to]; }]; }];
    }];
    if (timeout > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      [weak _apxTell:round with:^(NSNetService *me, id d) {
        [me _apxEnd];
        if (!me->_resolved) not(me, d, NSNetServicesTimeoutError);
      }];
    });
  });
}
- (void)_apxResolve:(id)d {
  APXBonjourEntry *e = _resolved ? nil : [self _apxFind];
  if (!e) return;
  struct sockaddr_in a = {.sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons((uint16_t)e->_port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  _resolved = YES;
  _port = e->_port;
  _record = e->_record;
  _hostName = @"localhost";  // a device says NAME.local., which nothing here would find
  _addresses = @[ [NSData dataWithBytes:&a length:sizeof a] ];
  if ([d respondsToSelector:@selector(netServiceDidResolveAddress:)]) [d netServiceDidResolveAddress:self];
}
- (void)stop {
  BOOL was = _busy;
  [self _apxEnd];
  if (was) [self _apxTell:_round with:^(NSNetService *me, id d) { if ([d respondsToSelector:@selector(netServiceDidStop:)]) [d netServiceDidStop:me]; }];
}
- (void)startMonitoring {
  __weak NSNetService *weak = self;
  _told = nil;
  _monitor = [[APXBonjourWatch alloc] initWith:^{
    NSNetService *me = weak;
    if (me) on_loops(me->_loop, me->_modes, ^{ [weak _apxLookAtRecord]; });
  }];
}
- (void)_apxLookAtRecord {
  APXBonjourEntry *e = _monitor ? [self _apxFind] : nil;
  if (!e || [_told isEqual:e->_record]) return;
  _told = e->_record;
  if (_handle <= 0) _record = e->_record;
  id d = _delegate;
  if ([d respondsToSelector:@selector(netService:didUpdateTXTRecordData:)]) [d netService:self didUpdateTXTRecordData:e->_record];
}
- (void)stopMonitoring { _monitor = nil; }
- (BOOL)getInputStream:(NSInputStream *__strong *)in outputStream:(NSOutputStream *__strong *)out {
  NSInteger port = _port > 0 ? _port : ({ APXBonjourEntry *e = [self _apxFind]; e ? e->_port : 0; });
  if (port <= 0) return NO;
  NSInputStream *i = nil;
  NSOutputStream *o = nil;
  APXSocketStreams(@"127.0.0.1", port, -1, in ? &i : NULL, out ? &o : NULL);
  if (in) *in = i;
  if (out) *out = o;
  return YES;
}
- (BOOL)setTXTRecordData:(NSData *)data {
  _record = [data copy];
  if (_handle > 0) apx_bonjour_set_txt(_handle, _record.bytes, _record.length);
  return YES;
}
- (NSData *)TXTRecordData { return _record; }
+ (NSData *)dataFromTXTRecordDictionary:(NSDictionary *)pairs {
  NSData *data = CFBridgingRelease(CFNetServiceCreateTXTDataWithDictionary(NULL, (__bridge CFDictionaryRef)pairs));
  if (!data) [NSException raise:NSInternalInconsistencyException format:@"an entry of a TXT record is longer than 255 bytes"];
  return data;
}
+ (NSDictionary *)dictionaryFromTXTRecordData:(NSData *)data {
  NSMutableDictionary *out = [NSMutableDictionary dictionary];
  const uint8_t *p = data.bytes, *end = p + data.length;
  for (; p < end && p + 1 + *p <= end; p += 1 + *p) {
    const uint8_t *from = p + 1, *to = from + *p, *is = memchr(from, '=', *p) ?: to;
    NSString *name = [[NSString alloc] initWithBytes:from length:(NSUInteger)(is - from) encoding:NSUTF8StringEncoding];
    if (name.length && !out[name]) out[name] = is < to ? [NSData dataWithBytes:is + 1 length:(NSUInteger)(to - is - 1)] : [NSData data];
  }
  return out;
}
@end

@implementation NSNetServiceBrowser {
  __weak id<NSNetServiceBrowserDelegate> _delegate;
  NSRunLoop *_loop;
  NSMutableArray *_modes;
  int _round;
  BOOL _busy;
  APXBonjourWatch *_watch;
  NSMutableDictionary<NSString *, NSNetService *> *_found;
}
- (instancetype)init {
  if ((self = [super init])) _loop = NSRunLoop.currentRunLoop, _modes = [NSMutableArray arrayWithObject:NSDefaultRunLoopMode];
  return self;
}
- (id<NSNetServiceBrowserDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSNetServiceBrowserDelegate>)d { _delegate = d; }
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
  if (loop != _loop) _loop = loop, [_modes removeAllObjects];
  if (![_modes containsObject:mode]) [_modes addObject:mode];
}
- (void)removeFromRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode { if (loop == _loop) [_modes removeObject:mode]; }
- (void)_apxTell:(int)round with:(void (^)(NSNetServiceBrowser *me, id d))block {
  __weak NSNetServiceBrowser *weak = self;
  on_loops(_loop, _modes, ^{
    NSNetServiceBrowser *me = weak;
    if (me && me->_round == round) block(me, me->_delegate);
  });
}
- (void)_apxSearch:(NSString *)type {  // nil: for domains
  void (^not)(NSNetServiceBrowser *, id, NSInteger) = ^(NSNetServiceBrowser *me, id d, NSInteger code) {
    if ([d respondsToSelector:@selector(netServiceBrowser:didNotSearch:)]) [d netServiceBrowser:me didNotSearch:failed(code)];
  };
  if (_busy) { [self _apxTell:_round with:^(NSNetServiceBrowser *me, id d) { not(me, d, NSNetServicesActivityInProgress); }]; return; }
  _busy = YES;
  _found = [NSMutableDictionary dictionary];
  int round = ++_round;
  __weak NSNetServiceBrowser *weak = self;
  [self _apxTell:round with:^(NSNetServiceBrowser *me, id d) {
    if ([d respondsToSelector:@selector(netServiceBrowserWillSearch:)]) [d netServiceBrowserWillSearch:me];
    if (!type && [d respondsToSelector:@selector(netServiceBrowser:didFindDomain:moreComing:)]) [d netServiceBrowser:me didFindDomain:@"local." moreComing:NO];
  }];
  if (!type) return;
  ApxLocalNetworkAsk(bare(type).UTF8String, ^(int error) {
    [weak _apxTell:round with:^(NSNetServiceBrowser *me, id d) {
      if (error) {
        me->_busy = NO;
        not(me, d, error == -65555 ? NSNetServicesMissingRequiredConfigurationError : error);
        return;
      }
      me->_watch = [[APXBonjourWatch alloc] initWith:^{ [weak _apxTell:round with:^(NSNetServiceBrowser *b, id to) { [b _apxLook:type for:to round:round]; }]; }];
    }];
  });
}
- (void)_apxLook:(NSString *)type for:(id)d round:(int)round {
  NSMutableArray<NSNetService *> *new = [NSMutableArray array], *gone = [NSMutableArray array];
  NSMutableSet *names = [NSMutableSet set];
  for (APXBonjourEntry *e in entries(type)) {
    [names addObject:e->_name];
    if (_found[e->_name]) continue;
    NSNetService *s = [[NSNetService alloc] initWithDomain:@"local." type:[e->_type stringByAppendingString:@"."] name:e->_name];
    _found[e->_name] = s;
    [new addObject:s];
  }
  for (NSString *name in _found.allKeys) if (![names containsObject:name]) [gone addObject:_found[name]], [_found removeObjectForKey:name];
  NSUInteger left = new.count + gone.count;
  for (NSNetService *s in gone) {
    left--;
    if (_round == round && [d respondsToSelector:@selector(netServiceBrowser:didRemoveService:moreComing:)]) [d netServiceBrowser:self didRemoveService:s moreComing:left > 0];
  }
  for (NSNetService *s in new) {
    left--;
    if (_round == round && [d respondsToSelector:@selector(netServiceBrowser:didFindService:moreComing:)]) [d netServiceBrowser:self didFindService:s moreComing:left > 0];
  }
}
- (void)searchForBrowsableDomains { [self _apxSearch:nil]; }
- (void)searchForRegistrationDomains { [self _apxSearch:nil]; }
- (void)searchForServicesOfType:(NSString *)type inDomain:(NSString *)domain { [self _apxSearch:type]; }
- (void)stop {
  BOOL was = _busy;
  _round++;
  _busy = NO;
  _watch = nil;
  if (was) [self _apxTell:_round with:^(NSNetServiceBrowser *me, id d) { if ([d respondsToSelector:@selector(netServiceBrowserDidStopSearch:)]) [d netServiceBrowserDidStopSearch:me]; }];
}
@end
