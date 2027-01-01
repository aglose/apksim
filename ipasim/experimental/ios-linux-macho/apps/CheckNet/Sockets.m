// Sockets of the app's own: BSD calls, CFSocket, dispatch_read and the streams of a connection.
#import "Net.h"
#import <CFNetwork/CFNetwork.h>
#import <CoreFoundation/CFSocket.h>
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdatomic.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static struct sockaddr_in local4(int port) {
  return (struct sockaddr_in){.sin_len = sizeof(struct sockaddr_in), .sin_family = AF_INET, .sin_port = htons(port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
}
static NSData *bytes(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }

static void own_address_v6(int type) {
  int one = socket(AF_INET6, type, 0), two = socket(AF_INET6, type, 0), on = 1;
  struct sockaddr_in6 a = {.sin6_len = sizeof a, .sin6_family = AF_INET6, .sin6_addr = in6addr_any}, b;
  socklen_t n = sizeof b;
  char text[64];
  OK(one >= 0 && two >= 0);
  EQI(setsockopt(one, IPPROTO_IPV6, IPV6_V6ONLY, &on, sizeof on), 0);
  EQI(bind(one, (struct sockaddr *)&a, sizeof a), 0);
  EQI(getsockname(one, (struct sockaddr *)&b, &n), 0);
  EQI(b.sin6_family, AF_INET6);
  OK(b.sin6_port != 0);
  if (type == SOCK_STREAM) EQI(listen(one, 4), 0);
  a.sin6_addr = in6addr_loopback;
  a.sin6_port = b.sin6_port;
  EQI(connect(two, (struct sockaddr *)&a, sizeof a), 0);
  EQI(send(two, "six", 3, 0), 3);
  if (type == SOCK_STREAM) {
    n = sizeof b;
    int in = accept(one, (struct sockaddr *)&b, &n);
    EQI(recv(in, text, sizeof text, 0), 3);
    close(in);
  } else {
    n = sizeof b;
    EQI(recvfrom(one, text, sizeof text, 0, (struct sockaddr *)&b, &n), 3);
    EQI(sendto(one, "back", 4, 0, (struct sockaddr *)&b, n), 4);
    EQI(recv(two, text, sizeof text, 0), 4);
  }
  EQ(@(inet_ntop(AF_INET6, &b.sin6_addr, text, sizeof text)), @"::1");
  n = sizeof b;
  EQI(getpeername(two, (struct sockaddr *)&b, &n), 0);
  EQI(b.sin6_port, a.sin6_port);
  close(one);
  close(two);
}
// A server listens on one port with both, as CocoaAsyncSocket does. Each connection comes to the socket of its family.
static void one_port(void) {
  int four = socket(AF_INET, SOCK_STREAM, 0), six = socket(AF_INET6, SOCK_STREAM, 0), on = 1;
  struct sockaddr_in a = local4(0);
  a.sin_addr.s_addr = htonl(INADDR_ANY);
  socklen_t n = sizeof a;
  EQI(setsockopt(four, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on), 0);
  EQI(bind(four, (struct sockaddr *)&a, sizeof a), 0);
  EQI(listen(four, 4), 0);
  EQI(getsockname(four, (struct sockaddr *)&a, &n), 0);
  struct sockaddr_in6 b = {.sin6_len = sizeof b, .sin6_family = AF_INET6, .sin6_addr = in6addr_any, .sin6_port = a.sin_port};
  EQI(setsockopt(six, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on), 0);
  EQI(bind(six, (struct sockaddr *)&b, sizeof b), 0);
  EQI(listen(six, 4), 0);
  a = local4(ntohs(a.sin_port));
  b.sin6_addr = in6addr_loopback;
  int to_four = socket(AF_INET, SOCK_STREAM, 0), to_six = socket(AF_INET6, SOCK_STREAM, 0);
  EQI(connect(to_four, (struct sockaddr *)&a, sizeof a), 0);
  EQI(connect(to_six, (struct sockaddr *)&b, sizeof b), 0);
  struct sockaddr_storage from;
  n = sizeof from;
  int in = accept(four, (struct sockaddr *)&from, &n);
  EQI(from.ss_family, AF_INET);
  close(in);
  n = sizeof from;
  in = accept(six, (struct sockaddr *)&from, &n);
  EQI(from.ss_family, AF_INET6);
  for (NSNumber *fd in @[ @(in), @(to_four), @(to_six), @(four), @(six) ]) close(fd.intValue);
}
static int accepted;
static void on_accept(CFSocketRef s, CFSocketCallBackType type, CFDataRef address, const void *data, void *info) {
  EQI(type, kCFSocketAcceptCallBack);
  EQ((__bridge id)info, @"info");
  EQI(((const struct sockaddr *)CFDataGetBytePtr(address))->sa_family, AF_INET);
  accepted = *(const int *)data;
}
static NSMutableData *received;
static void on_data(CFSocketRef s, CFSocketCallBackType type, CFDataRef address, const void *data, void *info) {
  EQI(type, kCFSocketDataCallBack);
  [received appendData:(__bridge NSData *)data];
}
static void add_source(CFSocketRef s) {
  CFRunLoopSourceRef source = CFSocketCreateRunLoopSource(NULL, s, 0);
  CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
  CFRelease(source);
}
static NSMutableString *told;
static void on_event(CFSocketRef s, CFSocketCallBackType type, CFDataRef address, const void *data, void *info) {
  if (type == kCFSocketConnectCallBack) [told appendFormat:@"connect %d ", data ? (int)*(const SInt32 *)data : 0];
  else if (type == kCFSocketDataCallBack) [told appendFormat:@"data %ld ", (long)CFDataGetLength(data)];
  else [told appendFormat:@"%lu ", (unsigned long)type];
}
// How often the run loop turns when there is nothing to do.
static int turns_when_idle(void) {
  __block int turns = 0;
  CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeSources, YES, 0, ^(CFRunLoopObserverRef me, CFRunLoopActivity what) { turns++; });
  CFRunLoopAddObserver(CFRunLoopGetCurrent(), o, kCFRunLoopDefaultMode);
  CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.1, false);
  CFRunLoopRemoveObserver(CFRunLoopGetCurrent(), o, kCFRunLoopDefaultMode);
  CFRelease(o);
  return turns;
}
// What a socket's callbacks hear when the source is on the run loop before anything is asked of the socket.
static void source_first(void) {
  int listener = socket(AF_INET, SOCK_STREAM, 0), closed = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in there = local4(0), nowhere = local4(0);
  socklen_t n = sizeof there;
  bind(listener, (struct sockaddr *)&there, sizeof there);
  bind(closed, (struct sockaddr *)&nowhere, sizeof nowhere);  // and nobody listens
  listen(listener, 8);
  getsockname(listener, (struct sockaddr *)&there, &n);
  getsockname(closed, (struct sockaddr *)&nowhere, &n);
  NSData *good = [NSData dataWithBytes:&there length:n], *bad = [NSData dataWithBytes:&nowhere length:n];
  told = [NSMutableString string];
  // Which callbacks, whom to connect to, for how long to wait (-2: with connect()), and what is heard then
  const struct { CFOptionFlags types; BOOL good; double timeout; const char *hears; } all[] = {
      {kCFSocketConnectCallBack, YES, -1, "connect 0 "},
      {kCFSocketConnectCallBack, NO, -1, "connect 61 "},
      {kCFSocketConnectCallBack | kCFSocketDataCallBack, YES, -1, "connect 0 "},
      {kCFSocketConnectCallBack | kCFSocketDataCallBack, NO, -1, "connect 61 "},
      {kCFSocketConnectCallBack | kCFSocketWriteCallBack, YES, -1, "connect 0 8 "},
      {kCFSocketReadCallBack, YES, -1, ""},
      {kCFSocketConnectCallBack, YES, 5, ""},
      {kCFSocketConnectCallBack, NO, 5, ""},  // the caller was told
      {kCFSocketConnectCallBack | kCFSocketWriteCallBack, YES, 5, "8 "},
      {kCFSocketConnectCallBack, YES, -2, "connect 0 "}};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
    NSString *before = nil;
    CFSocketRef s = CFSocketCreate(NULL, PF_INET, SOCK_STREAM, IPPROTO_TCP, all[i].types, on_event, NULL);
    [told setString:@""];
    add_source(s);
    Wait(0.1, ^{ return NO; });
    before = [told copy];
    [told setString:@""];
    CFDataRef address = (__bridge CFDataRef)(all[i].good ? good : bad);
    if (all[i].timeout > -2) EQI(CFSocketConnectToAddress(s, address, all[i].timeout), all[i].good || all[i].timeout < 0 ? kCFSocketSuccess : kCFSocketError);
    else EQI(connect(CFSocketGetNative(s), (const struct sockaddr *)CFDataGetBytePtr(address), n), 0);
    NSString *hears = @(all[i].hears);
    if (hears.length) Wait(5, ^{ return [told hasPrefix:hears]; });
    Wait(0.1, ^{ return NO; });  // and no more
    EQ(before, @"");
    if (all[i].good || !hears.length) EQ(told, hears);
    else OK([told hasPrefix:hears]);  // whether the end of what never began is data is not documented
    int turns = turns_when_idle();
    if (turns > 20) Report("Sockets.m", __LINE__, [NSString stringWithFormat:@"%d turns", turns], @"a socket that waits for nothing");
    CFSocketInvalidate(s);
    CFRelease(s);
  }
  close(listener);
  close(closed);
}
// An empty datagram is one like any other, and not the end.
static void empty_datagram(void) {
  told = [NSMutableString string];
  CFSocketRef s = CFSocketCreate(NULL, PF_INET, SOCK_DGRAM, IPPROTO_UDP, kCFSocketDataCallBack, on_event, NULL);
  struct sockaddr_in a = local4(0);
  EQI(CFSocketSetAddress(s, (__bridge CFDataRef)[NSData dataWithBytes:&a length:sizeof a]), kCFSocketSuccess);
  NSData *address = CFBridgingRelease(CFSocketCopyAddress(s));
  add_source(s);
  int from = socket(AF_INET, SOCK_DGRAM, 0);
  for (int i = 0; i < 3; i++) {
    EQI(sendto(from, "four", i == 1 ? 4 : 0, 0, address.bytes, (socklen_t)address.length), i == 1 ? 4 : 0);
    NSUInteger had = told.length;
    Wait(5, ^{ return (BOOL)(told.length > had); });
  }
  EQ(told, @"data 0 data 4 data 0 ");
  close(from);
  CFSocketInvalidate(s);
  CFRelease(s);
}
// An invalid socket has no descriptor: what is asked of it does not reach the file that has the number now.
static void no_descriptor(void) {
  int two[2], next[2];
  char some[8];
  OK(!socketpair(AF_UNIX, SOCK_STREAM, 0, two));
  CFSocketRef s = CFSocketCreateWithNative(NULL, two[0], kCFSocketNoCallBack, on_event, NULL);
  EQI(CFSocketGetNative(s), two[0]);
  EQI(CFSocketSendData(s, NULL, (__bridge CFDataRef)bytes(@"ping"), 5), kCFSocketSuccess);
  EQI(recv(two[1], some, sizeof some, 0), 4);
  CFSocketInvalidate(s);
  OK(!socketpair(AF_UNIX, SOCK_STREAM, 0, next));
  EQI(next[0], two[0]);
  for (int timeout = 0; timeout < 2; timeout++) EQI(CFSocketSendData(s, NULL, (__bridge CFDataRef)bytes(@"stray"), timeout), kCFSocketError);
  EQI(recv(next[1], some, sizeof some, MSG_DONTWAIT), -1);
  EQI(CFSocketGetNative(s), -1);
  EQ(CFBridgingRelease(CFSocketCopyAddress(s)), nil);
  EQ(CFBridgingRelease(CFSocketCopyPeerAddress(s)), nil);
  CFRelease(s);
  close(two[1]);
  close(next[0]);
  close(next[1]);

  // Nor is that one bound or connected
  struct sockaddr_in a = local4(0), there = local4(0);
  int listener = socket(AF_INET, SOCK_STREAM, 0);
  socklen_t n = sizeof there;
  bind(listener, (struct sockaddr *)&there, sizeof there);
  listen(listener, 8);
  getsockname(listener, (struct sockaddr *)&there, &n);
  s = CFSocketCreate(NULL, PF_INET, SOCK_STREAM, IPPROTO_TCP, kCFSocketNoCallBack, on_event, NULL);
  int fd = CFSocketGetNative(s);
  CFSocketInvalidate(s);
  EQI(socket(AF_INET, SOCK_STREAM, 0), fd);
  EQI(CFSocketConnectToAddress(s, (__bridge CFDataRef)[NSData dataWithBytes:&there length:n], 5), kCFSocketError);
  EQI(getpeername(fd, (struct sockaddr *)&there, &n), -1);
  EQI(CFSocketSetAddress(s, (__bridge CFDataRef)[NSData dataWithBytes:&a length:sizeof a]), kCFSocketError);
  n = sizeof a;
  EQI(getsockname(fd, (struct sockaddr *)&a, &n), 0);
  EQI(a.sin_port, 0);
  CFRelease(s);
  close(fd);
  close(listener);
}
static __weak id kept_info;
static BOOL info_there;
static void on_last(CFSocketRef s, CFSocketCallBackType type, CFDataRef address, const void *data, void *info) {
  CFSocketInvalidate(s);
  info_there = kept_info != nil;
}
static int with_info, without_info;
static void on_any(CFSocketRef s, CFSocketCallBackType type, CFDataRef address, const void *data, void *info) { ++*(info ? &with_info : &without_info); }
// What a callback is given stays for the call, whoever invalidates the socket meanwhile.
static void invalidated(void) {
  int two[2];
  OK(!socketpair(AF_UNIX, SOCK_DGRAM, 0, two));
  CFSocketRef s;
  @autoreleasepool {
    NSMutableArray *info = [NSMutableArray array];
    kept_info = info;
    CFSocketContext context = {0, (__bridge void *)info, CFRetain, CFRelease, NULL};
    s = CFSocketCreateWithNative(NULL, two[0], kCFSocketDataCallBack, on_last, &context);
  }
  add_source(s);
  write(two[1], "x", 1);
  OK(Wait(5, ^{ return (BOOL)!CFSocketIsValid(s); }));
  OK(info_there);
  OK(!kept_info);
  CFRelease(s);
  close(two[1]);

  // By another thread: it waits for room in the socket, which there is when the run loop has taken a datagram and is about to
  // call. The callback comes with its info or not at all.
  enum { MANY = 60000 };
  const char *many = calloc(1, MANY);
  for (int round = 0; round < 200 && !without_info; round++) @autoreleasepool {
    OK(!socketpair(AF_UNIX, SOCK_DGRAM, 0, two));
    int peer = two[1], room = MANY + 1000;
    setsockopt(peer, SOL_SOCKET, SO_SNDBUF, &room, sizeof room);
    CFSocketContext context = {.info = &with_info};
    s = CFSocketCreateWithNative(NULL, two[0], kCFSocketDataCallBack, on_any, &context);
    add_source(s);
    __block atomic_bool over = false;
    atomic_bool *said = &over;
    CFSocketRef other = s;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      for (int i = 0; i < 4 + round % 3; i++) send(peer, many, MANY, 0);
      CFSocketInvalidate(other);
      atomic_store(said, true);
    });
    BOOL ended = Wait(10, ^{ return (BOOL)atomic_load(said); });
    OK(ended);
    if (!ended) break;
    CFRelease(s);
    close(peer);
  }
  OK(with_info > 0);
  EQI(without_info, 0);
  free((void *)many);
}
void CheckSockets(void) {
  own_address_v6(SOCK_STREAM);
  one_port();
  own_address_v6(SOCK_DGRAM);

  // A datagram is at most the send buffer, which is 9216 bytes at first.
  int from = socket(AF_INET, SOCK_DGRAM, 0), to = socket(AF_INET, SOCK_DGRAM, 0), size = 0;
  struct sockaddr_in a = local4(0);
  socklen_t n = sizeof a;
  bind(to, (struct sockaddr *)&a, sizeof a);
  getsockname(to, (struct sockaddr *)&a, &n);
  char big[20000] = {0};
  EQI(sendto(from, big, 9216, 0, (struct sockaddr *)&a, n), 9216);
  EQI(sendto(from, big, 9217, 0, (struct sockaddr *)&a, n), -1);
  EQI(errno, EMSGSIZE);
  n = sizeof size;
  EQI(getsockopt(from, SOL_SOCKET, SO_SNDBUF, &size, &n), 0);
  EQI(size, 9216);
  size = 20000;
  EQI(setsockopt(from, SOL_SOCKET, SO_SNDBUF, &size, sizeof size), 0);
  EQI(sendto(from, big, 20000, 0, (struct sockaddr *)&a, sizeof a), 20000);
  close(from);
  // which another descriptor of the socket does not change
  from = socket(AF_INET, SOCK_DGRAM, 0);
  int copies[] = {dup(from), fcntl(from, F_DUPFD, 0), fcntl(from, F_DUPFD_CLOEXEC, 0)};
  for (int i = 0; i < 3; i++) {
    EQI(sendto(copies[i], big, 9216, 0, (struct sockaddr *)&a, sizeof a), 9216);
    EQI(sendto(copies[i], big, 9217, 0, (struct sockaddr *)&a, sizeof a), -1);
    close(copies[i]);
  }
  close(from);
  close(to);

  // CFSocket: a listener and a client on the run loop
  CFSocketContext context = {.info = (__bridge void *)@"info"};
  CFSocketRef listener = CFSocketCreate(NULL, PF_INET, SOCK_STREAM, IPPROTO_TCP, kCFSocketAcceptCallBack, on_accept, &context);
  OK(listener && CFSocketIsValid(listener) && CFGetTypeID(listener) == CFSocketGetTypeID());
  a = local4(0);
  EQI(CFSocketSetAddress(listener, (__bridge CFDataRef)[NSData dataWithBytes:&a length:sizeof a]), kCFSocketSuccess);
  NSData *address = CFBridgingRelease(CFSocketCopyAddress(listener));
  EQI(address.length, sizeof a);
  add_source(listener);
  received = [NSMutableData data];
  CFSocketRef client = CFSocketCreate(NULL, PF_INET, SOCK_STREAM, IPPROTO_TCP, kCFSocketDataCallBack, on_data, NULL);
  EQI(CFSocketConnectToAddress(client, (__bridge CFDataRef)address, 5), kCFSocketSuccess);
  add_source(client);
  OK(Wait(5, ^{ return (BOOL)(accepted > 0); }));
  EQI(CFSocketSendData(client, NULL, (__bridge CFDataRef)bytes(@"ping"), 5), kCFSocketSuccess);
  EQI(recv(accepted, big, sizeof big, 0), 4);
  send(accepted, "pong", 4, 0);
  OK(Wait(5, ^{ return (BOOL)(received.length == 4); }));
  EQ(CFBridgingRelease(CFSocketCopyPeerAddress(client)), address);
  CFSocketInvalidate(client);
  OK(!CFSocketIsValid(client));
  EQI(recv(accepted, big, sizeof big, 0), 0);  // it closed its descriptor
  CFSocketInvalidate(listener);
  CFRelease(client);
  CFRelease(listener);
  source_first();
  empty_datagram();
  no_descriptor();
  invalidated();

  // dispatch_read and dispatch_write hand over what there is, and at the end nothing
  __block int turns = 0;
  __block NSString *text = nil;
  dispatch_queue_t queue = dispatch_get_main_queue();
  int pair[2];
  EQI(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
  dispatch_write(pair[0], dispatch_data_create("written", 7, queue, DISPATCH_DATA_DESTRUCTOR_DEFAULT), queue, ^(dispatch_data_t left, int error) {
    OK(!left && !error);
    turns++;
  });
  dispatch_read(pair[1], SIZE_MAX, queue, ^(dispatch_data_t data, int error) {
    text = [[NSString alloc] initWithData:(NSData *)data encoding:NSUTF8StringEncoding];
    EQI(error, 0);
    turns++;
  });
  OK(Wait(5, ^{ return (BOOL)(turns == 2); }));
  EQ(text, @"written");
  // The descriptor is as it was when the handler runs, which may close it: its number is soon another socket's.
  const int other = pair[1];
  __block int changed = 0;
  dispatch_semaphore_t read = dispatch_semaphore_create(0);
  for (int i = 0; i < 200; i++) {
    write(pair[0], "x", 1);
    dispatch_read(other, SIZE_MAX, dispatch_get_global_queue(0, 0), ^(dispatch_data_t data, int error) {
      if (fcntl(other, F_GETFL) & O_NONBLOCK) changed++;
      dispatch_semaphore_signal(read);
    });
    if (dispatch_semaphore_wait(read, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC))) OK(!"read");
  }
  EQI(changed, 0);
  close(pair[0]);
  dispatch_read(pair[1], SIZE_MAX, queue, ^(dispatch_data_t data, int error) {
    EQI(dispatch_data_get_size(data), 0);
    turns++;
  });
  OK(Wait(5, ^{ return (BOOL)(turns == 3); }));
  close(pair[1]);

  // A channel reads a file to its end, in parts of at most the high water mark
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"channel"];
  [[NSMutableData dataWithLength:100000] writeToFile:path atomically:NO];
  dispatch_io_t channel = dispatch_io_create_with_path(DISPATCH_IO_STREAM, path.fileSystemRepresentation, O_RDONLY, 0, queue, ^(int error) { turns++; });
  dispatch_io_set_high_water(channel, 30000);
  __block size_t all = 0, most = 0;
  dispatch_io_read(channel, 0, SIZE_MAX, queue, ^(bool done, dispatch_data_t data, int error) {
    size_t part = data ? dispatch_data_get_size(data) : 0;
    all += part;
    if (part > most) most = part;
    if (done) turns++;
  });
  dispatch_io_close(channel, 0);
  OK(Wait(5, ^{ return (BOOL)(turns == 5); }));
  EQI(all, 100000);
  OK(most <= 30000);

  // A channel made from another one: both work, and the first is not cleaned up before the second.
  EQI(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
  NSMutableString *ends = [NSMutableString string];
  dispatch_io_t second = nil;
  @autoreleasepool {
    dispatch_io_t first = dispatch_io_create(DISPATCH_IO_STREAM, pair[1], queue, ^(int error) { [ends appendString:@"first "]; });
    second = dispatch_io_create_with_io(DISPATCH_IO_STREAM, first, queue, ^(int error) { [ends appendString:@"second "]; });
  }
  __block BOOL heard = NO;
  dispatch_io_read(second, 0, 2, queue, ^(bool done, dispatch_data_t data, int error) { heard = heard || (done && [(NSData *)data isEqual:bytes(@"hi")]); });
  write(pair[0], "hi", 2);
  OK(Wait(5, ^{ return heard; }));
  EQ(ends, @"");
  dispatch_io_close(second, 0);
  second = nil;
  OK(Wait(5, ^{ return [ends isEqual:@"second first "]; }));
  close(pair[0]);
  close(pair[1]);

  // A barrier runs after what was asked before it and before what was asked after it, also when the close was asked for already.
  NSMutableString *order = [NSMutableString string];
  EQI(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
  channel = dispatch_io_create(DISPATCH_IO_STREAM, pair[1], queue, ^(int error) { [order appendFormat:@"closed %d", error]; });
  for (int i = 0; i < 2; i++) {
    dispatch_io_read(channel, 0, 2, queue, ^(bool done, dispatch_data_t data, int error) {
      if (done) [order appendFormat:@"%.*s ", (int)((NSData *)data).length, (const char *)((NSData *)data).bytes];
    });
    dispatch_io_barrier(channel, ^{
      BOOL there = dispatch_io_get_descriptor(channel) >= 0;
      dispatch_async(queue, ^{ [order appendString:there ? @"| " : @"none "]; });
    });
  }
  dispatch_io_close(channel, 0);
  Wait(0.2, ^{ return NO; });
  write(pair[0], "abcd", 4);
  OK(Wait(5, ^{ return [order hasSuffix:@"closed 0"]; }));
  EQ(order, @"ab | cd | closed 0");
  close(pair[0]);
  close(pair[1]);

  // The channel of a file that is not there: its cleanup handler hears why, and so does whoever asks something of it.
  [order setString:@""];
  channel = dispatch_io_create_with_path(DISPATCH_IO_STREAM, "/nowhere/file", O_RDONLY, 0, queue, ^(int error) { [order appendFormat:@"cleanup %d ", error]; });
  OK(channel != nil);
  if (channel) dispatch_io_read(channel, 0, SIZE_MAX, queue, ^(bool done, dispatch_data_t data, int error) { [order appendFormat:@"%d %d ", done, error]; });
  OK(Wait(5, ^{ return (BOOL)([order containsString:@"cleanup 2"] && [order containsString:@"1 2 "]); }));

  // A low water mark of SIZE_MAX asks for all in one piece, however it arrives.
  EQI(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
  channel = dispatch_io_create(DISPATCH_IO_STREAM, pair[1], queue, ^(int error) { turns++; });
  dispatch_io_set_low_water(channel, SIZE_MAX);
  __block int calls = 0;
  turns = 0;
  dispatch_io_read(channel, 0, 6, queue, ^(bool done, dispatch_data_t data, int error) {
    calls++;
    if (done) text = [[NSString alloc] initWithData:(NSData *)data encoding:NSUTF8StringEncoding];
  });
  for (int i = 0; i < 3; i++) {
    write(pair[0], &"ababab"[i * 2], 2);
    Wait(0.1, ^{ return NO; });
  }
  dispatch_io_close(channel, 0);
  OK(Wait(5, ^{ return (BOOL)(turns == 1); }));
  EQI(calls, 1);
  EQ(text, @"ababab");
  close(pair[0]);
  close(pair[1]);

  // The limit of a datagram is that of the socket, and not of the next one with its number.
  from = socket(AF_INET, SOCK_DGRAM, 0);
  close(from);
  EQI(socketpair(AF_UNIX, SOCK_STREAM, 0, pair), 0);
  EQI(pair[0], from);
  EQI(send(pair[0], big, sizeof big, 0), sizeof big);
  close(pair[0]);
  close(pair[1]);
}

// ---- CFNetwork's messages, and what CFURL takes apart ----
static CFComparisonResult larger_first(const void *a, const void *b, void *info) {
  return (intptr_t)a > (intptr_t)b ? kCFCompareLessThan : (intptr_t)a < (intptr_t)b ? kCFCompareGreaterThan : kCFCompareEqualTo;
}
void CheckCFNetwork(void) {
  NSURL *url = [NSURL URLWithString:@"http://user:secret@example.com:8080/a%20b/c?q=1#part"];
  CFURLRef u = (__bridge CFURLRef)url;
  EQ(CFBridgingRelease(CFURLCopyNetLocation(u)), @"user:secret@example.com:8080");
  EQ(CFBridgingRelease(CFURLCopyUserName(u)), @"user");
  EQ(CFBridgingRelease(CFURLCopyPassword(u)), @"secret");
  EQ(CFBridgingRelease(CFURLCopyQueryString(u, NULL)), @"q=1");
  EQ(CFBridgingRelease(CFURLCopyFragment(u, NULL)), @"part");
  EQI(CFURLGetPortNumber(u), 8080);
  EQI(CFURLGetPortNumber((__bridge CFURLRef)[NSURL URLWithString:@"http://example.com"]), -1);
  OK(CFURLCanBeDecomposed(u) && !CFURLCanBeDecomposed((__bridge CFURLRef)[NSURL URLWithString:@"mailto:a@example.com"]));
  EQ(CFBridgingRelease(CFURLCreateStringByReplacingPercentEscapes(NULL, CFSTR("a%20b%2Fc"), CFSTR("/"))), @"a b%2Fc");

  CFHTTPMessageRef m = CFHTTPMessageCreateRequest(NULL, CFSTR("GET"), (__bridge CFURLRef)[NSURL URLWithString:@"http://example.com/x?y"], kCFHTTPVersion1_1);
  CFHTTPMessageSetHeaderFieldValue(m, CFSTR("Host"), CFSTR("example.com"));
  NSString *text = [[NSString alloc] initWithData:CFBridgingRelease(CFHTTPMessageCopySerializedMessage(m)) encoding:NSUTF8StringEncoding];
  EQ(text, @"GET /x?y HTTP/1.1\r\nHost: example.com\r\n\r\n");
  OK(CFHTTPMessageIsRequest(m));
  CFRelease(m);
  m = CFHTTPMessageCreateEmpty(NULL, false);
  const char *parts[] = {"HTTP/1.1 206 Partial Con", "tent\r\nContent-Length: 3\r\nX-Two: a\r\nx-two: b\r\n", "\r\nab"};
  for (int i = 0; i < 3; i++) {
    OK(CFHTTPMessageAppendBytes(m, (const UInt8 *)parts[i], (CFIndex)strlen(parts[i])));
    EQI(CFHTTPMessageIsHeaderComplete(m), i == 2);
  }
  EQI(CFHTTPMessageGetResponseStatusCode(m), 206);
  EQ(CFBridgingRelease(CFHTTPMessageCopyResponseStatusLine(m)), @"HTTP/1.1 206 Partial Content");
  EQ(CFBridgingRelease(CFHTTPMessageCopyHeaderFieldValue(m, CFSTR("content-length"))), @"3");
  EQ(CFBridgingRelease(CFHTTPMessageCopyHeaderFieldValue(m, CFSTR("X-Two"))), @"a, b");
  EQ(CFBridgingRelease(CFHTTPMessageCopyBody(m)), bytes(@"ab"));
  CFRelease(m);

  CFBinaryHeapCallBacks numbers = {.compare = larger_first};
  CFBinaryHeapRef heap = CFBinaryHeapCreate(NULL, 0, &numbers, NULL);
  for (intptr_t i = 1; i <= 50; i++) CFBinaryHeapAddValue(heap, (void *)(i * 37 % 51));
  EQI(CFBinaryHeapGetCount(heap), 50);
  for (intptr_t i = 50; i > 0; i--) {
    EQI((intptr_t)CFBinaryHeapGetMinimum(heap), i);
    CFBinaryHeapRemoveMinimumValue(heap);
  }
  CFRelease(heap);
  UInt8 some[2] = {0xA0, 0x01}, back[2];
  CFBitVectorRef given = CFBitVectorCreate(NULL, some, 16);
  CFMutableBitVectorRef bits = CFBitVectorCreateMutableCopy(NULL, 0, given);
  CFRelease(given);
  OK(CFBitVectorGetBitAtIndex(bits, 0) && !CFBitVectorGetBitAtIndex(bits, 1) && CFBitVectorGetCountOfBit(bits, CFRangeMake(0, 16), 1) == 3);
  EQI(CFBitVectorGetLastIndexOfBit(bits, CFRangeMake(0, 15), 1), 2);
  CFBitVectorFlipBitAtIndex(bits, 1);
  CFBitVectorGetBits(bits, CFRangeMake(0, 16), back);
  OK(back[0] == 0xE0 && back[1] == 1);
  CFRelease(bits);
  CFCharacterSetRef set = CFCharacterSetGetPredefined(kCFCharacterSetDecimalDigit);
  OK(CFCharacterSetIsCharacterMember(set, '7') && !CFCharacterSetIsCharacterMember(set, 'x'));
  NSDictionary *txt = @{@"a" : bytes(@"1"), @"long" : bytes(@"value")};
  EQ([NSNetService dictionaryFromTXTRecordData:[NSNetService dataFromTXTRecordDictionary:txt]], txt);
  EQI([NSNetService dataFromTXTRecordDictionary:txt].length, 4 + 11);
}

// ---- Streams of a connection ----
@interface Talk : NSObject <NSStreamDelegate> {
 @public
  NSInputStream *_in;
  NSOutputStream *_out;
  NSMutableData *_got;
  NSMutableArray<NSNumber *> *_seen;
  NSData *_say;
}
@property BOOL ended;
@end
@implementation Talk
- (instancetype)initTo:(NSString *)host port:(NSInteger)port saying:(NSString *)what {
  if ((self = [super init])) {
    NSInputStream *in;
    NSOutputStream *out;
    [NSStream getStreamsToHostWithName:host port:port inputStream:&in outputStream:&out];
    _in = in, _out = out;
    _got = [NSMutableData data];
    _seen = [NSMutableArray array];
    _say = bytes(what);
    for (NSStream *s in @[ _in, _out ]) {
      s.delegate = self;
      [s scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
    }
  }
  return self;
}
- (void)open {
  [_in open];
  [_out open];
}
- (NSString *)text { return [[NSString alloc] initWithData:_got encoding:NSUTF8StringEncoding]; }
- (void)stream:(NSStream *)s handleEvent:(NSStreamEvent)e {
  [_seen addObject:@((s == _out ? 100 : 0) + (int)e)];
  if (e == NSStreamEventHasBytesAvailable) {
    uint8_t buffer[512];
    NSInteger n = [_in read:buffer maxLength:sizeof buffer];
    if (n > 0) [_got appendBytes:buffer length:n];
  } else if (e == NSStreamEventHasSpaceAvailable && _say.length) {
    NSInteger n = [_out write:_say.bytes maxLength:_say.length];
    _say = [_say subdataWithRange:NSMakeRange(n, _say.length - n)];
  } else if (e == NSStreamEventEndEncountered || e == NSStreamEventErrorOccurred) {
    self.ended = YES;
  }
}
- (void)dealloc {
  [_in close];
  [_out close];
}
@end
// Reads what comes, on the thread that scheduled it.
@interface Reader : NSObject <NSStreamDelegate> {
 @public
  NSInputStream *_in;
  NSThread *_mine;
  NSInteger _got, _elsewhere;
  BOOL _ended;
}
@end
@implementation Reader
- (void)stream:(NSStream *)s handleEvent:(NSStreamEvent)e {
  uint8_t some[100];
  _elsewhere += NSThread.currentThread != _mine;
  if (e == NSStreamEventHasBytesAvailable) _got += [_in read:some maxLength:sizeof some];
  if (e == NSStreamEventEndEncountered) _ended = YES;
}
@end
// A stream that is taken from its run loop and put back while data arrives loses no event.
static void reschedule(void) {
  for (int round = 0; round < 100; round++) @autoreleasepool {
    int two[2];
    CFReadStreamRef in;
    OK(!socketpair(AF_UNIX, SOCK_STREAM, 0, two));
    CFStreamCreatePairWithSocket(NULL, two[0], &in, NULL);
    Reader *r = [Reader new];
    r->_mine = NSThread.currentThread;
    r->_in = CFBridgingRelease(in);
    r->_in.delegate = r;
    [r->_in open];
    int peer = two[1];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      for (int i = 0; i < 300; i++) {
        write(peer, "0123456789", 10);
        if (i % 7 == 0) usleep(100);
      }
      close(peer);
    });
    NSRunLoop *loop = NSRunLoop.currentRunLoop;
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!r->_ended && until.timeIntervalSinceNow > 0) {
      [r->_in scheduleInRunLoop:loop forMode:NSDefaultRunLoopMode];
      [loop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
      [r->_in removeFromRunLoop:loop forMode:NSDefaultRunLoopMode];
    }
    EQI(r->_got, 3000);
    EQI(r->_elsewhere, 0);
    [r->_in close];
    close(two[0]);
    if (!r->_ended) break;  // the others would wait as long
  }
}
static NSMutableString *client_log;
static void on_read(CFReadStreamRef s, CFStreamEventType type, void *info) {
  UInt8 buffer[2048];
  [client_log appendFormat:@"%lu ", (unsigned long)type];
  if (type == kCFStreamEventHasBytesAvailable) CFReadStreamRead(s, buffer, sizeof buffer);
}
// Streams that need no connection, made with the functions of Core Foundation.
static void plain_streams(void) {
  NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"stream"]];
  UInt8 got[16] = {0};
  CFWriteStreamRef out = CFWriteStreamCreateWithFile(NULL, (__bridge CFURLRef)file);
  OK(CFWriteStreamOpen(out));
  EQI(CFWriteStreamWrite(out, (const UInt8 *)"in a file", 9), 9);
  CFWriteStreamClose(out);
  CFRelease(out);
  CFReadStreamRef in = CFReadStreamCreateWithFile(NULL, (__bridge CFURLRef)file);
  EQI(CFReadStreamGetStatus(in), kCFStreamStatusNotOpen);
  OK(CFReadStreamOpen(in));
  EQI(CFReadStreamRead(in, got, 5), 5);
  EQ(@((char *)got), @"in a ");
  CFReadStreamClose(in);
  EQI(CFReadStreamGetStatus(in), kCFStreamStatusClosed);
  CFRelease(in);

  UInt8 *own = malloc(5);
  memcpy(own, "bytes", 5);
  in = CFReadStreamCreateWithBytesNoCopy(NULL, own, 5, kCFAllocatorMalloc);  // which it frees
  OK(CFReadStreamOpen(in) && CFReadStreamHasBytesAvailable(in));
  EQI(CFReadStreamRead(in, got, sizeof got), 5);
  EQI(CFReadStreamRead(in, got, sizeof got), 0);
  EQI(CFReadStreamGetStatus(in), kCFStreamStatusAtEnd);
  CFRelease(in);

  out = CFWriteStreamCreateWithAllocatedBuffers(NULL, NULL);
  OK(CFWriteStreamOpen(out));
  EQI(CFWriteStreamWrite(out, (const UInt8 *)"kept", 4), 4);
  NSData *data = CFBridgingRelease(CFWriteStreamCopyProperty(out, kCFStreamPropertyDataWritten));
  EQ(data, bytes(@"kept"));
  CFWriteStreamClose(out);
  CFRelease(out);

  CFStreamCreateBoundPair(NULL, &in, &out, 8);
  OK(CFReadStreamOpen(in) && CFWriteStreamOpen(out));
  EQI(CFWriteStreamWrite(out, (const UInt8 *)"0123456789", 10), 8);  // as much as there is room for
  OK(!CFWriteStreamCanAcceptBytes(out));
  EQI(CFReadStreamRead(in, got, sizeof got), 8);
  CFWriteStreamClose(out);
  EQI(CFReadStreamRead(in, got, sizeof got), 0);
  CFRelease(in);
  CFRelease(out);
}
// TLS that begins on an open connection: what was written before it was asked for goes out as it is, and nothing else.
static void later_tls(void) {
  UInt32 port = (UInt32)env("CHECKNET_LATER").intValue;
  for (int round = 0; round < 20; round++) {
    CFReadStreamRef r;
    CFWriteStreamRef w;
    int own = round % 4 < 2 ? -1 : socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a = local4((int)port);
    if (own < 0) CFStreamCreatePairWithSocketToHost(NULL, CFSTR("localhost"), port, &r, &w);
    else {
      EQI(connect(own, (struct sockaddr *)&a, sizeof a), 0);
      CFStreamCreatePairWithSocket(NULL, own, &r, &w);
    }
    NSInputStream *in = CFBridgingRelease(r);
    NSOutputStream *out = CFBridgingRelease(w);
    uint8_t got[16] = {0};
    [in open];
    [out open];
    BOOL asks = round > 0;
    EQI([out write:(const uint8_t *)(asks ? "STARTTLS\n" : "nothing\n") maxLength:asks ? 9 : 8], asks ? 9 : 8);
    if (asks) {
      EQI([in read:got maxLength:sizeof got], 3);
      EQ(@((char *)got), @"go\n");
    }
    NSStream *either = round % 2 ? in : out;
    OK([either setProperty:NSStreamSocketSecurityLevelNegotiatedSSL forKey:NSStreamSocketSecurityLevelKey]);
    EQI([out write:(const uint8_t *)"secret" maxLength:6], 6);
    memset(got, 0, sizeof got);
    NSInteger n = [in read:got maxLength:sizeof got];
    EQI(n, 6);
    EQ(@((char *)got), @"secret");
    [in close];
    [out close];
    if (own >= 0) close(own);
    if (n < 0) break;
  }
}
static NSString *all_of(int fd) {  // until its end, for 5 s at most
  NSMutableData *all = [NSMutableData data];
  char some[4096];
  struct pollfd p = {fd, POLLIN, 0};
  ssize_t n;
  while (poll(&p, 1, 5000) > 0 && (n = read(fd, some, sizeof some)) > 0) [all appendBytes:some length:(NSUInteger)n];
  return [[NSString alloc] initWithData:all encoding:NSUTF8StringEncoding];
}
static int listening(struct sockaddr_in *a) {  // on a port of this machine
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  socklen_t n = sizeof *a;
  *a = local4(0);
  bind(fd, (struct sockaddr *)a, sizeof *a);
  listen(fd, 8);
  getsockname(fd, (struct sockaddr *)a, &n);
  return fd;
}
// What was written is sent, also when the app lets go of the stream at once.
static void write_and_go(void) {
  struct sockaddr_in a;
  int listener = listening(&a);
  for (int round = 0; round < 50; round++) {  // the socket's thread may look between the write and the close
    @autoreleasepool {
      NSOutputStream *out;
      [NSStream getStreamsToHostWithName:@"localhost" port:ntohs(a.sin_port) inputStream:nil outputStream:&out];
      [out open];
      EQI([out write:(const uint8_t *)"fire" maxLength:4], 4);
      if (round % 2) [out close];
    }
    struct pollfd p = {listener, POLLIN, 0};
    int in = poll(&p, 1, 5000) == 1 ? accept(listener, NULL, NULL) : -1;
    NSString *got = all_of(in);
    EQ(got, @"fire");
    close(in);
    if (!got.length) break;
  }
  close(listener);

  // More than the socket takes at once, and nobody reads until the stream has gone
  int two[2];
  OK(!socketpair(AF_UNIX, SOCK_STREAM, 0, two));
  NSUInteger wrote = 0;
  @autoreleasepool {
    CFWriteStreamRef w;
    CFStreamCreatePairWithSocket(NULL, two[0], NULL, &w);
    NSOutputStream *out = CFBridgingRelease(w);
    [out setProperty:@YES forKey:(__bridge NSString *)kCFStreamPropertyShouldCloseNativeSocket];
    [out open];
    NSMutableData *many = [NSMutableData dataWithLength:10000];
    memset(many.mutableBytes, 'x', many.length);
    while (Wait(0.5, ^{ return out.hasSpaceAvailable; }))
      wrote += (NSUInteger)[out write:many.bytes maxLength:many.length];
  }
  EQI(all_of(two[1]).length, wrote);
  close(two[1]);
}
static NSData *there(int fd) {  // what can be read of it without waiting
  NSMutableData *all = [NSMutableData data];
  char some[4096];
  struct pollfd p = {fd, POLLIN, 0};
  ssize_t n;
  while (poll(&p, 1, 0) > 0 && (n = read(fd, some, sizeof some)) > 0) [all appendBytes:some length:(NSUInteger)n];
  return all;
}
@interface Filler : NSObject <NSStreamDelegate> {
 @public
  NSOutputStream *_out;
  NSMutableData *_wrote;
}
@end
@implementation Filler
- (void)stream:(NSStream *)s handleEvent:(NSStreamEvent)e {
  uint8_t some[10000];
  if (e != NSStreamEventHasSpaceAvailable || _wrote.length >= 1000000) return;
  memset(some, (int)(_wrote.length / 1000 % 251), sizeof some);
  NSInteger n = [_out write:some maxLength:sizeof some];
  OK(n > 0);
  if (n > 0) [_wrote appendBytes:some length:(NSUInteger)n];
}
@end
// What a write took is in the socket when it returns, for the app goes on with a descriptor that it gave: it writes to it
// itself, shuts it down, or closes it, and its number is then another file's.
static void own_descriptor(void) {
  int two[2], next[2];
  for (int round = 0; round < 40; round++) {
    OK(!socketpair(AF_UNIX, SOCK_STREAM, 0, two));
    CFWriteStreamRef w;
    CFStreamCreatePairWithSocket(NULL, two[0], NULL, &w);
    OK(CFWriteStreamOpen(w));
    EQI(CFWriteStreamWrite(w, (const UInt8 *)"stream", 6), 6);
    if (round % 2) send(two[0], "+own", 4, 0);
    CFWriteStreamClose(w);
    CFRelease(w);
    if (round % 2) shutdown(two[0], SHUT_WR);
    close(two[0]);
    OK(!socketpair(AF_UNIX, SOCK_STREAM, 0, next));
    NSString *got = all_of(two[1]), *want = round % 2 ? @"stream+own" : @"stream";
    EQ(got, want);
    EQI(there(next[0]).length + there(next[1]).length, 0);
    close(two[1]);
    close(next[0]);
    close(next[1]);
    if (![got isEqual:want]) break;
  }

  // There is space when the socket has some, and an event tells so. This thread reads too: a write that waited would not end.
  OK(!socketpair(AF_UNIX, SOCK_STREAM, 0, two));
  CFWriteStreamRef w;
  CFStreamCreatePairWithSocket(NULL, two[0], NULL, &w);
  Filler *f = [Filler new];
  NSOutputStream *out = f->_out = CFBridgingRelease(w);
  f->_wrote = [NSMutableData data];
  out.delegate = f;
  [out scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];
  [out open];
  NSMutableData *got = [NSMutableData data];
  for (int i = 0; i < 100 && got.length < 1000000; i++) {
    Wait(0.1, ^{ return NO; });
    [got appendData:there(two[1])];
    if (got.length != f->_wrote.length) break;
  }
  EQI(got.length, f->_wrote.length);
  OK(got.length >= 1000000 && [got isEqual:f->_wrote]);
  [out removeFromRunLoop:NSRunLoop.currentRunLoop forMode:NSDefaultRunLoopMode];

  // A write that waits for space ends when the peer reads, and when another thread closes the stream.
  for (int closes = 0; closes < 2; closes++) {
    uint8_t some[1000] = {0};
    const uint8_t *bytes = some;
    NSUInteger filled = 0;
    while (Wait(0.2, ^{ return out.hasSpaceAvailable; }) && filled < 1000000) filled += (NSUInteger)[out write:some maxLength:sizeof some];
    __block atomic_int wrote = 0;
    atomic_int *said = &wrote;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ atomic_store(said, (int)[out write:bytes maxLength:sizeof some]); });
    Wait(0.2, ^{ return NO; });
    EQI(atomic_load(said), 0);
    if (closes) [out close];
    else EQI(there(two[1]).length >= filled, YES);
    OK(Wait(5, ^{ return (BOOL)(atomic_load(said) != 0); }));
    EQI(atomic_load(said), closes ? -1 : (int)sizeof some);
  }
  close(two[0]);
  close(two[1]);
}
// A connection that is lost is not at its end, also when it is a write that hears of it: what came may be a part only.
static void lost(void) {
  for (int whole = 0; whole < 2; whole++) {  // whole: the peer ended what it had to say, and only then is gone
    struct sockaddr_in a;
    int listener = listening(&a), own = socket(AF_INET, SOCK_STREAM, 0);
    EQI(connect(own, (struct sockaddr *)&a, sizeof a), 0);
    int peer = accept(listener, NULL, NULL);
    CFReadStreamRef r;
    CFWriteStreamRef w;
    CFStreamCreatePairWithSocket(NULL, own, &r, &w);
    NSInputStream *in = CFBridgingRelease(r);
    NSOutputStream *out = CFBridgingRelease(w);
    [in open];
    [out open];
    // The streams' thread knows that there is something, and does not look at the socket until it is asked for it.
    EQI(send(peer, "part", 4, 0), 4);
    OK(Wait(5, ^{ return in.hasBytesAvailable; }));
    if (whole) shutdown(peer, SHUT_WR);
    EQI([out write:(const uint8_t *)"unread" maxLength:6], 6);
    close(peer);  // with bytes that it has not read: a reset
    EQI([out write:(const uint8_t *)"more" maxLength:4], -1);
    EQI(out.streamStatus, NSStreamStatusError);
    uint8_t got[16] = {0};
    EQI([in read:got maxLength:sizeof got], 4);
    EQ(@((char *)got), @"part");
    EQI([in read:got maxLength:sizeof got], whole ? 0 : -1);
    EQI(in.streamStatus, whole ? NSStreamStatusAtEnd : NSStreamStatusError);
    if (!whole) EQI(in.streamError.code, ECONNRESET);
    [in close];
    [out close];
    close(own);
    close(listener);
  }
}
// A call that waits returns when another thread closes the stream.
static void closed_by_another(void) {
  int two[2];
  OK(!socketpair(AF_UNIX, SOCK_STREAM, 0, two));
  CFReadStreamRef r, bound;
  CFWriteStreamRef w;
  CFStreamCreatePairWithSocket(NULL, two[0], &r, NULL);
  CFStreamCreateBoundPair(NULL, &bound, &w, 4);
  NSInputStream *in = CFBridgingRelease(r), *other = CFBridgingRelease(bound);
  NSOutputStream *out = CFBridgingRelease(w);
  for (NSStream *s in @[ in, other, out ]) [s open];
  EQI([out write:(const uint8_t *)"full" maxLength:4], 4);
  __block NSInteger read = 1, wrote = 1;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    uint8_t c;
    read = [in read:&c maxLength:1];
  });
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ wrote = [out write:(const uint8_t *)"!" maxLength:1]; });
  Wait(0.2, ^{ return NO; });
  EQI(read + wrote, 2);
  [in close];
  [out close];
  Wait(5, ^{ return (BOOL)(read < 1 && wrote < 1); });
  EQI(read, -1);
  EQI(wrote, -1);
  EQI(in.streamStatus, NSStreamStatusClosed);
  EQI(out.streamStatus, NSStreamStatusClosed);
  close(two[0]);
  close(two[1]);
}
void CheckSocketStreams(void) {
  plain_streams();
  later_tls();
  write_and_go();
  own_descriptor();
  lost();
  closed_by_another();
  NSURL *plain = at(@"/"), *secure = [NSURL URLWithString:env("CHECKNET_TLS")], *untrusted = [NSURL URLWithString:env("CHECKNET_UNTRUSTED")];
  NSString *ask = @"GET /text HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n";
  Talk *t = [[Talk alloc] initTo:plain.host port:plain.port.intValue saying:ask];
  EQI(t->_in.streamStatus, NSStreamStatusNotOpen);
  [t open];
  OK(t->_in.streamStatus == NSStreamStatusOpening || t->_in.streamStatus == NSStreamStatusOpen);
  OK(Wait(10, ^{ return t.ended; }));
  OK([t.text hasPrefix:@"HTTP/1.1 200 OK\r\n"] && [t.text hasSuffix:@"\r\n\r\nhello"]);
  OK([t->_seen containsObject:@1] && [t->_seen containsObject:@101] && [t->_seen containsObject:@104] && [t->_seen containsObject:@16]);
  EQI(t->_in.streamStatus, NSStreamStatusAtEnd);
  EQI([t->_out propertyForKey:(__bridge NSString *)kCFStreamPropertySocketNativeHandle] != nil, YES);

  // TLS, by the level or by settings, and who is not trusted
  t = [[Talk alloc] initTo:secure.host port:secure.port.intValue saying:ask];
  OK([t->_in setProperty:NSStreamSocketSecurityLevelNegotiatedSSL forKey:NSStreamSocketSecurityLevelKey]);
  [t open];
  OK(Wait(10, ^{ return t.ended; }));
  OK([t.text hasSuffix:@"\r\n\r\nhello"]);
  t = [[Talk alloc] initTo:untrusted.host port:untrusted.port.intValue saying:ask];
  [t->_in setProperty:NSStreamSocketSecurityLevelNegotiatedSSL forKey:NSStreamSocketSecurityLevelKey];
  [t open];
  OK(Wait(10, ^{ return t.ended; }));
  EQI(t->_got.length, 0);
  EQI(t->_in.streamStatus, NSStreamStatusError);
  EQ(t->_in.streamError.domain, NSOSStatusErrorDomain);
  t = [[Talk alloc] initTo:untrusted.host port:untrusted.port.intValue saying:ask];
  [t->_in setProperty:@{(__bridge id)kCFStreamSSLValidatesCertificateChain : @NO} forKey:(__bridge NSString *)kCFStreamPropertySSLSettings];
  [t open];
  OK(Wait(10, ^{ return t.ended; }));
  OK([t.text hasSuffix:@"\r\n\r\nhello"]);

  // Nobody listens there, and nobody has that name
  int closed = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in a = local4(0);
  socklen_t n = sizeof a;
  bind(closed, (struct sockaddr *)&a, sizeof a);
  getsockname(closed, (struct sockaddr *)&a, &n);
  t = [[Talk alloc] initTo:@"127.0.0.1" port:ntohs(a.sin_port) saying:ask];
  [t open];
  OK(Wait(10, ^{ return t.ended; }));
  EQ(t->_in.streamError.domain, NSPOSIXErrorDomain);
  EQI(t->_in.streamError.code, ECONNREFUSED);
  close(closed);
  t = [[Talk alloc] initTo:@"nobody.invalid" port:80 saying:ask];
  [t open];
  OK(Wait(20, ^{ return t.ended; }));
  EQI(t->_in.streamStatus, NSStreamStatusError);
  OK(t->_in.streamError != nil);

  // The same with Core Foundation's calls, on a queue
  CFReadStreamRef in;
  CFWriteStreamRef out;
  CFStreamCreatePairWithSocketToHost(NULL, (__bridge CFStringRef)plain.host, plain.port.unsignedIntValue, &in, &out);
  client_log = [NSMutableString string];
  CFStreamClientContext context = {0};
  OK(CFReadStreamSetClient(in, kCFStreamEventOpenCompleted | kCFStreamEventHasBytesAvailable | kCFStreamEventEndEncountered, on_read, &context));
  CFReadStreamSetDispatchQueue(in, dispatch_get_main_queue());
  OK(CFReadStreamOpen(in) && CFWriteStreamOpen(out));
  EQI(CFWriteStreamWrite(out, (const UInt8 *)ask.UTF8String, (CFIndex)ask.length), ask.length);  // waits for the connection
  OK(Wait(10, ^{ return [client_log hasSuffix:@"16 "]; }));
  OK([client_log hasPrefix:@"1 2 "]);
  EQI(CFReadStreamGetStatus(in), kCFStreamStatusAtEnd);
  CFReadStreamClose(in);
  CFWriteStreamClose(out);
  CFRelease(in);
  CFRelease(out);

  // On a socket of the app's own the streams take only what they are asked for: GCDAsyncSocket opens such a pair to hear
  // of the end, and reads the socket itself.
  int two[2];
  char bytes[8] = "";
  OK(!socketpair(AF_UNIX, SOCK_STREAM, 0, two));
  CFStreamCreatePairWithSocket(NULL, two[0], &in, &out);
  OK(CFReadStreamOpen(in) && CFWriteStreamOpen(out));
  EQI(write(two[1], "abcdef", 6), 6);
  OK(Wait(5, ^BOOL { return CFReadStreamHasBytesAvailable(in); }));
  EQI(read(two[0], bytes, 2), 2);
  EQI(CFReadStreamRead(in, (UInt8 *)bytes + 2, 2), 2);
  EQI(read(two[0], bytes + 4, 4), 2);
  EQ(@(bytes), @"abcdef");
  close(two[1]);
  EQI(CFReadStreamRead(in, (UInt8 *)bytes, 1), 0);
  EQI(CFReadStreamGetStatus(in), kCFStreamStatusAtEnd);
  CFReadStreamClose(in);
  CFWriteStreamClose(out);
  CFRelease(in);
  CFRelease(out);
  close(two[0]);
  reschedule();
}
