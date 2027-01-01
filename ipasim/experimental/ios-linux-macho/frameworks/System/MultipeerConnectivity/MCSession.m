#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>
#import "MC_Private.h"
#import "Net_Private.h"

static NSHashTable<MCSession *> *gSessions;  // on the queue
MCSession *ApxMCSessionOf(NSString *secret) {
  for (MCSession *s in gSessions) if ([s->_secret isEqual:secret]) return s;
  return nil;
}
// The stream's end is told although the app at the other end still has it.
static void cut(NSStream *stream) {
  NSData *d = [stream propertyForKey:(__bridge NSString *)kCFStreamPropertySocketNativeHandle];
  int fd;
  if (d.length != sizeof fd) return;
  memcpy(&fd, d.bytes, sizeof fd);
  shutdown(fd, SHUT_RDWR);
}

@implementation MCSession {
  __weak id<MCSessionDelegate> _delegate;
  dispatch_queue_t _queue;  // the delegate's
  NSMutableArray<ApxMCLink *> *_links;
  NSArray<MCPeerID *> *_connected;  // @synchronized(self)
  NSHashTable<NSStream *> *_streams;  // @synchronized(self)
}
- (instancetype)init { return [self initWithPeer:(MCPeerID *_Nonnull)nil]; }
- (instancetype)initWithPeer:(MCPeerID *)peer { return [self initWithPeer:peer securityIdentity:nil encryptionPreference:MCEncryptionRequired]; }
- (instancetype)initWithPeer:(MCPeerID *)peer securityIdentity:(NSArray *)identity encryptionPreference:(MCEncryptionPreference)preference {
  if (![peer isKindOfClass:MCPeerID.class]) [NSException raise:NSInvalidArgumentException format:@"MCSession: no peer ID"];
  if (identity.count) apx_gap("MCSession: peers do not get the certificate of the security identity");
  if ((self = [super init])) {
    _myPeerID = peer;
    _securityIdentity = [identity copy];
    _encryptionPreference = preference;
    _queue = dispatch_queue_create("MCSession", DISPATCH_QUEUE_SERIAL);
    _links = [NSMutableArray array];
    _connected = @[];
    _streams = [NSHashTable weakObjectsHashTable];
    _secret = NSUUID.UUID.UUIDString;
    dispatch_sync(ApxMCQueue(), ^{
      if (!gSessions) gSessions = [NSHashTable weakObjectsHashTable];
      [gSessions addObject:self];
    });
  }
  return self;
}
- (void)dealloc {
  for (ApxMCLink *l in _links) [l apxClose];
}
- (NSArray<MCPeerID *> *)connectedPeers {
  @synchronized(self) { return _connected; }
}
- (NSDictionary *)_apxDoor { return @{@"port" : @(ApxMCPort()), @"secret" : _secret, @"encryption" : @(_encryptionPreference)}; }
- (ApxMCLink *)_apxLinkOf:(NSString *)key {
  for (ApxMCLink *l in _links) if ([l->_peer->_key isEqual:key]) return l;
  return nil;
}
// The peer does that only once both are ready, but its own word of it, on the other connection, may still be on its way.
- (ApxMCLink *)_apxLinkThatOpens:(NSString *)key {
  ApxMCLink *l = [self _apxLinkOf:key];
  if (!l || !l->_ready) return nil;
  if (!l->_heard) {
    l->_heard = YES;
    [self _apxBegin:l];
  }
  return l;
}
- (MCSessionState)_apxStateOf:(MCPeerID *)peer {
  __block MCSessionState state;
  dispatch_sync(ApxMCQueue(), ^{
    ApxMCLink *l = [self _apxLinkOf:peer->_key];
    state = !l ? MCSessionStateNotConnected : l.apxUp ? MCSessionStateConnected : MCSessionStateConnecting;
  });
  return state;
}
- (void)_apxTell:(MCPeerID *)peer state:(MCSessionState)state {
  dispatch_async(_queue, ^{ [self->_delegate session:self peer:peer didChangeState:state]; });
  MCBrowserViewController *watcher = _watcher;
  if (watcher) ApxOnMain(^{ [watcher _apxChanged]; });
}

// ---- Getting connected; all on the framework's queue ----
- (void)_apxAdd:(ApxMCLink *)link timeout:(NSTimeInterval)timeout {
  link->_session = self;
  [_links addObject:link];
  __weak ApxMCLink *weak = link;
  __weak MCSession *me = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(timeout > 0 ? timeout : 30, 1e6) * NSEC_PER_SEC)), ApxMCQueue(), ^{
    ApxMCLink *l = weak;
    if (l && !l.apxUp) [me _apxLost:l];
  });
}
// A connection to a peer that nobody has yet, or nil after its delegate heard that there is none.
- (ApxMCLink *)_apxDial:(MCPeerID *)peer port:(NSInteger)port timeout:(NSTimeInterval)timeout {
  if ([peer isEqual:_myPeerID] || [self _apxLinkOf:peer->_key]) return nil;
  int fd = -1;
  if (_links.count + 1 >= kMCSessionMaximumNumberOfPeers) apx_log("MCSession: it has 8 peers, which is the most, so another one is not connected");
  else fd = ApxMCDial(port);
  if (fd < 0) {
    [self _apxTell:peer state:MCSessionStateNotConnected];
    return nil;
  }
  ApxMCLink *link = [[ApxMCLink alloc] initApxSocket:fd];
  link->_peer = peer;
  [self _apxAdd:link timeout:timeout];
  [link apxRead];
  return link;
}
- (void)_apxInvite:(MCPeerID *)peer port:(NSInteger)port type:(NSString *)type context:(NSData *)context timeout:(NSTimeInterval)timeout {
  NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:@{@"from" : _myPeerID->_key, @"called" : _myPeerID.displayName, @"to" : peer->_key, @"type" : type, @"own" : [self _apxDoor]}];
  if (context) d[@"context"] = context;
  [[self _apxDial:peer port:port timeout:timeout] apxSend:ApxMCInvite contents:ApxMCPack(d)];
}
- (void)_apxJoin:(MCPeerID *)peer door:(NSDictionary *)door {
  NSNumber *port = door[@"port"];
  NSString *secret = door[@"secret"];
  BOOL fits = [port isKindOfClass:NSNumber.class] && [secret isKindOfClass:NSString.class];
  ApxMCLink *link = [self _apxDial:peer port:fits ? port.integerValue : -1 timeout:0];
  if (!link) return;
  link->_joins = YES;
  [link apxSend:ApxMCJoin contents:ApxMCPack(@{@"from" : _myPeerID->_key, @"called" : _myPeerID.displayName, @"secret" : secret ?: @"", @"own" : [self _apxDoor]})];
}
- (void)_apxJoined:(ApxMCLink *)link door:(NSDictionary *)door {
  ApxMCLink *old = [self _apxLinkOf:link->_peer->_key];
  // Two that call each other: the call of the one with the smaller key counts.
  if (old && (old->_taken || !old->_joins || [link->_peer->_key compare:_myPeerID->_key] > 0)) {
    [link apxSend:ApxMCBusy contents:NSData.data];
    [link apxClose];
    return;
  }
  if (old) {
    [_links removeObject:old];
    [old apxClose];
  }
  [self _apxAccept:link door:door];
}
- (BOOL)_apxFits:(NSDictionary *)door {
  if (![door isKindOfClass:NSDictionary.class] || ![door[@"port"] isKindOfClass:NSNumber.class] || ![door[@"secret"] isKindOfClass:NSString.class] ||
      ![door[@"encryption"] isKindOfClass:NSNumber.class])
    return NO;
  NSInteger theirs = [door[@"encryption"] integerValue], none = MCEncryptionNone, must = MCEncryptionRequired;
  return !(theirs == none && _encryptionPreference == must) && !(theirs == must && _encryptionPreference == none);
}
- (void)_apxAccept:(ApxMCLink *)link door:(NSDictionary *)door {
  if (![self _apxFits:door] || _links.count + 1 >= kMCSessionMaximumNumberOfPeers || [self _apxLinkOf:link->_peer->_key]) {
    [link apxSend:ApxMCDecline contents:NSData.data];
    [link apxClose];
    return;
  }
  [self _apxAdd:link timeout:0];
  [link apxSend:ApxMCAccept contents:ApxMCPack([self _apxDoor])];
  [link apxRead];
  [self _apxTake:link door:door];
}
- (void)_apxTake:(ApxMCLink *)link door:(NSDictionary *)door {
  link->_taken = YES;
  link->_door = door;
  [self _apxTell:link->_peer state:MCSessionStateConnecting];
  void (^answer)(BOOL) = ^(BOOL yes) {
    dispatch_async(ApxMCQueue(), ^{
      if (link->_over || link->_ready) return;
      if (!yes) return [self _apxLost:link];
      link->_ready = YES;
      [link apxSend:ApxMCReady contents:NSData.data];
      [self _apxBegin:link];
    });
  };
  dispatch_async(_queue, ^{
    id<MCSessionDelegate> d = self->_delegate;
    if ([d respondsToSelector:@selector(session:didReceiveCertificate:fromPeer:certificateHandler:)])
      [d session:self didReceiveCertificate:nil fromPeer:link->_peer certificateHandler:answer];
    else answer(YES);
  });
}
- (void)_apxBegin:(ApxMCLink *)link {
  if (!link.apxUp) return;
  @synchronized(self) { _connected = [_connected arrayByAddingObject:link->_peer]; }
  [self _apxTell:link->_peer state:MCSessionStateConnected];
  NSMutableArray *all = [NSMutableArray array];
  for (ApxMCLink *l in _links)
    if (l.apxUp) [all addObject:@{@"from" : l->_peer->_key, @"called" : l->_peer.displayName, @"door" : l->_door}];
  NSData *d = ApxMCPack(all);
  for (ApxMCLink *l in _links) if (l.apxUp) [l apxSend:ApxMCPeers contents:d];
}
- (void)_apxGot:(uint8_t)kind contents:(NSData *)contents from:(ApxMCLink *)link {
  if (link->_over) return;
  if (!link->_taken) {
    id door = kind == ApxMCAccept ? [NSPropertyListSerialization propertyListWithData:contents options:0 format:NULL error:NULL] : nil;
    if ([self _apxFits:door]) [self _apxTake:link door:door];
    else if (kind == ApxMCBusy) {
      [_links removeObject:link];
      [link apxClose];
    } else [self _apxLost:link];
  } else if (kind == ApxMCReady && !link->_heard) {
    link->_heard = YES;
    [self _apxBegin:link];
  } else if (kind == ApxMCData && link->_heard) {
    dispatch_async(_queue, ^{ [self->_delegate session:self didReceiveData:contents fromPeer:link->_peer]; });
  } else if (kind == ApxMCPeers && link->_heard) {
    NSArray *all = [NSPropertyListSerialization propertyListWithData:contents options:0 format:NULL error:NULL];
    if (![all isKindOfClass:NSArray.class] || all.count > kMCSessionMaximumNumberOfPeers) return;
    for (NSDictionary *one in all) {
      if (![one isKindOfClass:NSDictionary.class]) continue;
      MCPeerID *peer = [MCPeerID _apxPeer:one[@"from"] name:one[@"called"]];
      if (peer && [_myPeerID->_key compare:peer->_key] < 0 && [self _apxFits:one[@"door"]]) [self _apxJoin:peer door:one[@"door"]];
    }
  }
}
- (void)_apxLost:(ApxMCLink *)link {
  if (![_links containsObject:link]) return;
  [_links removeObject:link];
  [link apxClose];
  @synchronized(self) {
    NSMutableArray *rest = [_connected mutableCopy];
    [rest removeObject:link->_peer];
    _connected = rest;
    for (NSStream *s in _streams.allObjects) if ([[s propertyForKey:@"ApxPeer"] isEqual:link->_peer]) cut(s);
  }
  [self _apxTell:link->_peer state:MCSessionStateNotConnected];
}
- (void)disconnect {
  dispatch_async(ApxMCQueue(), ^{ for (ApxMCLink *l in [self->_links copy]) [self _apxLost:l]; });
}

// ---- For an app that finds its peers by itself ----
- (void)nearbyConnectionDataForPeer:(MCPeerID *)peer withCompletionHandler:(void (^)(NSData *, NSError *))completion {
  dispatch_async(ApxMCQueue(), ^{
    NSData *d = ApxMCPort() ? ApxMCPack([self _apxDoor]) : nil;
    dispatch_async(self->_queue, ^{ completion(d, d ? nil : ApxMCError(MCErrorUnavailable)); });
  });
}
- (void)connectPeer:(MCPeerID *)peer withNearbyConnectionData:(NSData *)data {
  id door = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
  dispatch_async(ApxMCQueue(), ^{ [self _apxJoin:peer door:[door isKindOfClass:NSDictionary.class] ? door : nil]; });
}
- (void)cancelConnectPeer:(MCPeerID *)peer {
  dispatch_async(ApxMCQueue(), ^{
    ApxMCLink *l = [self _apxLinkOf:peer->_key];
    if (l && !l.apxUp) [self _apxLost:l];
  });
}

// ---- Sending ----
// The links of the peers, or nil.
- (NSArray<ApxMCLink *> *)_apxLinks:(NSArray<MCPeerID *> *)peers {
  NSMutableArray *links = [NSMutableArray array];
  dispatch_sync(ApxMCQueue(), ^{
    for (MCPeerID *p in peers) {
      ApxMCLink *l = [self _apxLinkOf:p->_key];
      if (l.apxUp) [links addObject:l];
    }
  });
  return links.count == peers.count ? links : nil;
}
- (BOOL)sendData:(NSData *)data toPeers:(NSArray<MCPeerID *> *)peers withMode:(MCSessionSendDataMode)mode error:(NSError **)error {
  NSArray *links = [self _apxLinks:peers];
  BOOL fits = data && peers.count && data.length <= kMostData;
  if (!fits || !links) {
    if (error) *error = ApxMCError(fits ? MCErrorNotConnected : MCErrorInvalidParameter);
    return NO;
  }
  data = [data copy];
  for (ApxMCLink *l in links) if (mode == MCSessionSendDataReliable || !l.apxWaits) [l apxSend:ApxMCData contents:data];
  return YES;
}
// A new connection to the peer that begins with this frame, or -1.
- (int)_apxOpen:(ApxMCLink *)link kind:(uint8_t)kind about:(NSDictionary *)about {
  NSMutableDictionary *d = [about mutableCopy];
  [d addEntriesFromDictionary:@{@"from" : _myPeerID->_key, @"called" : _myPeerID.displayName, @"secret" : link->_door[@"secret"]}];
  int fd = ApxMCDial([link->_door[@"port"] integerValue]);
  if (fd >= 0 && !ApxMCSay(fd, kind, ApxMCPack(d))) {
    close(fd);
    return -1;
  }
  return fd;
}
- (void)_apxKeep:(NSStream *)stream of:(MCPeerID *)peer {
  [stream setProperty:(id)kCFBooleanTrue forKey:(__bridge NSString *)kCFStreamPropertyShouldCloseNativeSocket];
  [stream setProperty:peer forKey:@"ApxPeer"];
  @synchronized(self) { [_streams addObject:stream]; }
}
- (NSOutputStream *)startStreamWithName:(NSString *)name toPeer:(MCPeerID *)peer error:(NSError **)error {
  ApxMCLink *link = peer ? [self _apxLinks:@[ peer ]].firstObject : nil;
  int fd = link && name ? [self _apxOpen:link kind:ApxMCStream about:@{@"name" : name}] : -1;
  if (fd < 0) {
    if (error) *error = ApxMCError(name && peer ? MCErrorNotConnected : MCErrorInvalidParameter);
    return nil;
  }
  NSOutputStream *out;
  fcntl(fd, F_SETFL, 0);
  APXSocketStreams(nil, 0, fd, NULL, &out);
  [self _apxKeep:out of:peer];
  return out;
}
- (void)_apxStream:(int)fd about:(NSDictionary *)about link:(ApxMCLink *)link {
  NSInputStream *in;
  fcntl(fd, F_SETFL, 0);
  APXSocketStreams(nil, 0, fd, &in, NULL);
  [self _apxKeep:in of:link->_peer];
  NSString *name = [about[@"name"] description] ?: @"";
  dispatch_async(_queue, ^{ [self->_delegate session:self didReceiveStream:in withName:name fromPeer:link->_peer]; });
}

- (NSProgress *)sendResourceAtURL:(NSURL *)url withName:(NSString *)name toPeer:(MCPeerID *)peer withCompletionHandler:(void (^)(NSError *))completion {
  void (^done)(NSError *) = ^(NSError *e) { if (completion) dispatch_async(self->_queue, ^{ completion(e); }); };
  NSString *scheme = url.scheme.lowercaseString;
  BOOL web = [scheme isEqual:@"http"] || [scheme isEqual:@"https"];
  ApxMCLink *link = peer ? [self _apxLinks:@[ peer ]].firstObject : nil;
  MCErrorCode bad = !url || !name || !peer ? MCErrorInvalidParameter : !url.isFileURL && !web ? MCErrorUnsupported : !link ? MCErrorNotConnected : 0;
  if (bad) {
    done(ApxMCError(bad));
    return nil;
  }
  NSProgress *progress = [NSProgress progressWithTotalUnitCount:-1];
  if (!web) {
    [NSThread detachNewThreadWithBlock:^{ done([self _apxSendFile:url.path name:name link:link progress:progress]); }];
    return progress;
  }
  NSURLSessionTask *task = [NSURLSession.sharedSession downloadTaskWithURL:url completionHandler:^(NSURL *file, NSURLResponse *r, NSError *e) {
    NSInteger status = [r isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)r).statusCode : 200;
    // UNDOCUMENTED: which error that is.
    if (!e && status >= 400) e = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadServerResponse userInfo:nil];
    // The file goes away when this returns, and others wait for the shared session's queue.
    NSURL *own = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    if (progress.cancelled) e = ApxMCError(MCErrorCancelled);
    if (e || ![NSFileManager.defaultManager moveItemAtURL:file toURL:own error:&e]) return done(e);
    [NSThread detachNewThreadWithBlock:^{
      NSError *failed = [self _apxSendFile:own.path name:name link:link progress:progress];
      [NSFileManager.defaultManager removeItemAtURL:own error:NULL];
      done(failed);
    }];
  }];
  progress.cancellationHandler = ^{ [task cancel]; };
  [task resume];
  return progress;
}
- (NSError *)_apxSendFile:(NSString *)path name:(NSString *)name link:(ApxMCLink *)link progress:(NSProgress *)progress {
  NSError *e = nil;
  NSNumber *size = [NSFileManager.defaultManager attributesOfItemAtPath:path error:&e][NSFileSize];
  NSFileHandle *file = size ? [NSFileHandle fileHandleForReadingFromURL:[NSURL fileURLWithPath:path] error:&e] : nil;
  if (!file) return e ?: ApxMCError(MCErrorInvalidParameter);
  int64_t all = size.longLongValue, sent = 0;
  progress.totalUnitCount = all;
  BOOL (^stop)(void) = ^BOOL { return progress.cancelled || link->_over; };
  int fd = [self _apxOpen:link kind:ApxMCResource about:@{@"name" : name, @"size" : size}];
  BOOL well = fd >= 0;
  while (well && sent < all) @autoreleasepool {
    NSData *d = [file readDataUpToLength:(NSUInteger)MIN(all - sent, 64 << 10) error:&e];
    well = d.length && ApxMCMove(fd, (void *)d.bytes, d.length, YES, stop);
    sent += (int64_t)d.length;
    progress.completedUnitCount = sent;
  }
  char ok;
  well = well && ApxMCMove(fd, &ok, 1, NO, stop);
  if (fd >= 0) close(fd);
  return well ? nil : e ?: ApxMCError(link->_over || (fd < 0 && !progress.cancelled) ? MCErrorNotConnected : MCErrorCancelled);
}
- (void)_apxResource:(int)fd about:(NSDictionary *)about link:(ApxMCLink *)link {
  NSString *name = [about[@"name"] description] ?: @"";
  NSNumber *size = about[@"size"];
  int64_t all = [size isKindOfClass:NSNumber.class] ? size.longLongValue : -1, got = 0;
  if (all < 0) {
    close(fd);
    return;
  }
  NSProgress *progress = [NSProgress progressWithTotalUnitCount:all];
  dispatch_sync(_queue, ^{ [self->_delegate session:self didStartReceivingResourceWithName:name fromPeer:link->_peer withProgress:progress]; });
  NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString], *base = name.lastPathComponent;
  NSString *path = [folder stringByAppendingPathComponent:!base.length || [@[ @"/", @"..", @"." ] containsObject:base] ? @"resource" : base];
  NSError *e = nil;
  [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&e];
  int file = open(path.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY, 0600);
  BOOL (^stop)(void) = ^BOOL { return progress.cancelled || link->_over; };
  char *part = malloc(64 << 10);
  BOOL written = file >= 0, well = written;
  while (well && got < all) {
    size_t n = (size_t)MIN(all - got, 64 << 10);
    if (!(well = ApxMCMove(fd, part, n, NO, stop))) break;
    well = written = write(file, part, n) == (ssize_t)n;
    got += (int64_t)n;
    progress.completedUnitCount = got;
  }
  free(part);
  if (file >= 0) close(file);
  if (well) well = ApxMCMove(fd, "", 1, YES, stop);
  close(fd);
  if (!well) e = !written ? [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil] : ApxMCError(link->_over ? MCErrorNotConnected : MCErrorCancelled);
  dispatch_sync(_queue, ^{
    [self->_delegate session:self didFinishReceivingResourceWithName:name fromPeer:link->_peer atURL:well ? [NSURL fileURLWithPath:path] : nil withError:well ? nil : e];
  });
  [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
}
@end
