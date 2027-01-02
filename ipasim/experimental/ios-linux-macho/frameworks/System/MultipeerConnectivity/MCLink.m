// Peers' names, and the connections.
#include <arpa/inet.h>
#include <fcntl.h>
#include <poll.h>
#include <stdatomic.h>
#include <sys/socket.h>
#include <unistd.h>
#import "MC_Private.h"

NSErrorDomain const MCErrorDomain = @"MCErrorDomain";
const NSUInteger kMCSessionMaximumNumberOfPeers = 8, kMCSessionMinimumNumberOfPeers = 2;
NSError *ApxMCError(MCErrorCode code) { return [NSError errorWithDomain:MCErrorDomain code:code userInfo:nil]; }
dispatch_queue_t ApxMCQueue(void) {
  static dispatch_queue_t queue;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ queue = dispatch_queue_create("MultipeerConnectivity", DISPATCH_QUEUE_SERIAL); });
  return queue;
}
NSData *ApxMCPack(id plist) { return [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL]; }

@implementation MCPeerID
@synthesize displayName = _displayName;
+ (BOOL)supportsSecureCoding { return YES; }
+ (MCPeerID *)_apxPeer:(NSString *)key name:(NSString *)name {
  static NSCharacterSet *others;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ others = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet; });
  if (![key isKindOfClass:NSString.class] || ![name isKindOfClass:NSString.class] || key.length != 32 || [key rangeOfCharacterFromSet:others].length ||
      !name.length || [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 63)
    return nil;
  MCPeerID *p = [self alloc];
  p->_key = [key copy];
  p->_displayName = [name copy];
  return p;
}
- (instancetype)initWithDisplayName:(NSString *)name {
  MCPeerID *p = [MCPeerID _apxPeer:[NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""].lowercaseString name:name];
  if (!p) [NSException raise:NSInvalidArgumentException format:@"MCPeerID: a display name has 1 to 63 bytes: %@", name];
  return p;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [MCPeerID _apxPeer:[c decodeObjectOfClass:NSString.class forKey:@"key"] name:[c decodeObjectOfClass:NSString.class forKey:@"name"]];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_key forKey:@"key"];
  [c encodeObject:_displayName forKey:@"name"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)hash { return _key.hash; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:MCPeerID.class] && [((MCPeerID *)o)->_key isEqual:_key]; }
- (NSString *)description { return [NSString stringWithFormat:@"<MCPeerID %p> %@", self, _displayName]; }
@end

BOOL ApxMCMove(int fd, void *bytes, size_t n, BOOL out, BOOL (^stop)(void)) {
  for (char *p = bytes; n;) {
    struct pollfd f = {.fd = fd, .events = out ? POLLOUT : POLLIN};
    int r = poll(&f, 1, stop ? 500 : -1);
    if ((stop && stop()) || (r < 0 && errno != EINTR)) return NO;
    if (r <= 0) continue;
    ssize_t did = out ? send(fd, p, n, 0) : recv(fd, p, n, 0);
    if (did > 0) p += did, n -= (size_t)did;
    else if (!did || (errno != EAGAIN && errno != EINTR)) return NO;
  }
  return YES;
}
BOOL ApxMCSay(int fd, uint8_t kind, NSData *contents) {
  uint32_t n = htonl((uint32_t)contents.length);
  uint8_t head[5];
  memcpy(head, &n, 4);
  head[4] = kind;
  return ApxMCMove(fd, head, 5, YES, nil) && ApxMCMove(fd, (void *)contents.bytes, contents.length, YES, nil);
}
static NSData *hear(int fd, uint8_t *kind, uint32_t most, BOOL (^stop)(void)) {
  uint8_t head[5];
  uint32_t n;
  if (!ApxMCMove(fd, head, 5, NO, stop)) return nil;
  memcpy(&n, head, 4);
  n = ntohl(n);
  *kind = head[4];
  if (n > most) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:n];
  return d && ApxMCMove(fd, d.mutableBytes, n, NO, stop) ? d : nil;
}
static struct sockaddr_in here(NSInteger port) {
  return (struct sockaddr_in){.sin_len = sizeof(struct sockaddr_in), .sin_family = AF_INET, .sin_port = htons((uint16_t)port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
}
int ApxMCDial(NSInteger port) {
  struct sockaddr_in a = here(port);
  int fd = port > 0 && port < 65536 ? socket(AF_INET, SOCK_STREAM, 0) : -1;
  if (fd >= 0 && (connect(fd, (struct sockaddr *)&a, sizeof a) || fcntl(fd, F_SETFL, O_NONBLOCK))) {
    close(fd);
    return -1;
  }
  return fd;
}

// The first frame of a connection says what it is for.
static void received(int fd) {
  uint8_t kind = 0;
  double until = CACurrentMediaTime() + 10;
  NSData *d = hear(fd, &kind, kMostHello, ^BOOL { return CACurrentMediaTime() > until; });
  NSDictionary *about = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL] : nil;
  MCPeerID *from = [about isKindOfClass:NSDictionary.class] ? [MCPeerID _apxPeer:about[@"from"] name:about[@"called"]] : nil;
  if (!from) {
    close(fd);
    return;
  }
  if (kind == ApxMCInvite || kind == ApxMCJoin) {
    ApxMCLink *link = [[ApxMCLink alloc] initApxSocket:fd];
    link->_peer = from;
    dispatch_async(ApxMCQueue(), ^{
      if (kind == ApxMCJoin) {
        MCSession *s = ApxMCSessionOf(about[@"secret"]);
        if (s) return [s _apxJoined:link door:about[@"own"]];
      } else {
        MCNearbyServiceAdvertiser *a = ApxMCAdvertiserOf(about[@"to"], about[@"type"]);
        if (a) return [a _apxInvited:link about:about];
      }
      [link apxSend:ApxMCDecline contents:NSData.data];
      [link apxClose];
    });
    return;
  }
  __block MCSession *s;
  __block ApxMCLink *link;
  dispatch_sync(ApxMCQueue(), ^{
    s = ApxMCSessionOf(about[@"secret"]);
    link = [s _apxLinkThatOpens:from->_key];
  });
  if (link && kind == ApxMCStream) [s _apxStream:fd about:about link:link];
  else if (link && kind == ApxMCResource) [s _apxResource:fd about:about link:link];
  else close(fd);
}
int ApxMCPort(void) {
  static int port;
  static dispatch_source_t source;
  if (port) return port;
  struct sockaddr_in a = here(0);
  socklen_t n = sizeof a;
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return 0;
  if (bind(fd, (struct sockaddr *)&a, n) || listen(fd, SOMAXCONN) || getsockname(fd, (struct sockaddr *)&a, &n) || fcntl(fd, F_SETFL, O_NONBLOCK)) {
    close(fd);
    return 0;
  }
  source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_global_queue(0, 0));
  dispatch_source_set_event_handler(source, ^{
    int one = accept(fd, NULL, NULL);
    if (one < 0) return;
    fcntl(one, F_SETFL, O_NONBLOCK);
    [NSThread detachNewThreadWithBlock:^{ received(one); }];
  });
  dispatch_resume(source);
  return port = ntohs(a.sin_port);
}

@implementation ApxMCLink {
  int _fd;
  dispatch_queue_t _out;
  atomic_long _waiting;
}
- (instancetype)initApxSocket:(int)fd {
  if ((self = [super init])) {
    _fd = fd;
    _out = dispatch_queue_create("MultipeerConnectivity.send", DISPATCH_QUEUE_SERIAL);
  }
  return self;
}
- (void)dealloc { if (_fd >= 0) close(_fd); }  // the reader and what is being sent hold it
- (void)apxSend:(uint8_t)kind contents:(NSData *)contents {
  atomic_fetch_add(&_waiting, (long)contents.length);
  dispatch_async(_out, ^{
    if (!ApxMCSay(self->_fd, kind, contents)) shutdown(self->_fd, SHUT_RDWR);
    atomic_fetch_sub(&self->_waiting, (long)contents.length);
  });
}
- (BOOL)apxUp { return _ready && _heard; }
- (BOOL)apxWaits { return atomic_load(&_waiting) > 256 << 10; }
- (void)apxRead {
  [NSThread detachNewThreadWithBlock:^{
    for (;;) @autoreleasepool {
      uint8_t kind;
      NSData *d = hear(self->_fd, &kind, kMostData, nil);
      if (!d) break;
      dispatch_sync(ApxMCQueue(), ^{ [self->_session _apxGot:kind contents:d from:self]; });
    }
    dispatch_async(ApxMCQueue(), ^{ [self->_session _apxLost:self]; });
  }];
}
- (void)apxClose {
  _over = YES;
  dispatch_async(_out, ^{ shutdown(self->_fd, SHUT_RDWR); });
}
@end
