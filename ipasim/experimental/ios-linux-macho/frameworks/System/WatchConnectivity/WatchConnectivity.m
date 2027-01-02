// The phone's side of a watch. There is none until the control command `watch` pairs one and plays its app.
#import <WatchConnectivity/WatchConnectivity.h>
#import "ApxSystem_Private.h"

NSString *const WCErrorDomain = @"WCErrorDomain";
static NSError *failure(NSInteger code) { return [NSError errorWithDomain:WCErrorDomain code:code userInfo:nil]; }

enum { kLargest = 65536, kReceivedMost = 100 };  // UNDOCUMENTED: the size, in bytes, that a dictionary may have
static const double kReplyWithin = 60;            // UNDOCUMENTED: seconds before a message has timed out
static BOOL gPaired, gInstalled, gReachable, gComplication;
static NSMutableArray<NSString *> *gReceived;  // what the watch got, until it is asked
static void (^gReplies[kReceivedMost])(id reply, NSError *error);  // of the messages that wait for an answer, by number
static BOOL gWantsData[kReceivedMost];  // the message was data, so its answer is too
#define WATCH @synchronized([WCSession class])

// For the command: a dictionary as JSON, with data in hex and dates as text.
static id plain(id v, int depth) {
  if (depth > 20) return @"…";
  if ([v isKindOfClass:[NSDictionary class]]) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (id k in v) d[[k description]] = plain(v[k], depth + 1);
    return d;
  }
  if ([v isKindOfClass:[NSArray class]]) {
    NSMutableArray *a = [NSMutableArray array];
    for (id e in v) [a addObject:plain(e, depth + 1)];
    return a;
  }
  if ([v isKindOfClass:[NSData class]]) {
    NSMutableString *s = [NSMutableString string];
    const uint8_t *b = [v bytes];
    for (NSUInteger i = 0; i < [v length]; i++) [s appendFormat:@"%02X", b[i]];
    return s;
  }
  return [v isKindOfClass:[NSString class]] || ([v isKindOfClass:[NSNumber class]] && isfinite([v doubleValue])) ? v : [v description];
}
static NSString *shown(id v) {
  if ([v isKindOfClass:[NSData class]]) return plain(v, 0);
  NSData *d = [NSJSONSerialization dataWithJSONObject:plain(v, 0) options:NSJSONWritingSortedKeys error:NULL];
  return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"{}";
}
static void received(NSString *line) {
  WATCH {
    if (!gReceived) gReceived = [NSMutableArray array];
    if (gReceived.count == kReceivedMost) [gReceived removeObjectAtIndex:0];
    [gReceived addObject:line];
  }
}

@interface WCSessionFile ()
- (instancetype)initApxURL:(NSURL *)url metadata:(NSDictionary *)metadata;
@end
@implementation WCSessionFile
- (instancetype)initApxURL:(NSURL *)url metadata:(NSDictionary *)metadata {
  if ((self = [super init])) {
    _fileURL = url;
    _metadata = [metadata copy];
  }
  return self;
}
@end
@interface WCSessionFileTransfer () {
 @package
  WCSessionFile *_file;
  NSProgress *_progress;
}
@property (readwrite, getter=isTransferring) BOOL transferring;
@end
@implementation WCSessionFileTransfer
- (WCSessionFile *)file { return _file; }
- (NSProgress *)progress { return _progress; }
- (void)cancel { self.transferring = NO; }
@end
@interface WCSessionUserInfoTransfer () {
 @package
  NSDictionary *_userInfo;
  BOOL _currentComplicationInfo;
}
@property (readwrite, getter=isTransferring) BOOL transferring;
@end
@implementation WCSessionUserInfoTransfer
- (BOOL)isCurrentComplicationInfo { return _currentComplicationInfo; }
- (NSDictionary *)userInfo { return _userInfo; }
- (void)cancel { self.transferring = NO; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_userInfo forKey:@"userInfo"];
  [coder encodeBool:_currentComplicationInfo forKey:@"complication"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) {
    NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class], [NSNumber class], [NSData class], [NSDate class], nil];
    _userInfo = [coder decodeObjectOfClasses:classes forKey:@"userInfo"] ?: @{};
    _currentComplicationInfo = [coder decodeBoolForKey:@"complication"];
  }
  return self;
}
@end

@interface WCSession ()
@property (atomic) WCSessionActivationState apxState;
@end
@implementation WCSession {
 @package
  dispatch_queue_t _queue;  // delegate methods come on a queue of the session's own
  NSDictionary *_context, *_theirContext;
  NSMutableArray<WCSessionUserInfoTransfer *> *_infos;
  NSMutableArray<WCSessionFileTransfer *> *_files;
}
+ (BOOL)isSupported { return YES; }
+ (WCSession *)defaultSession {
  static WCSession *session;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    session = [WCSession new];
    session->_queue = dispatch_queue_create("WatchConnectivity", DISPATCH_QUEUE_SERIAL);
    session->_infos = [NSMutableArray array];
    session->_files = [NSMutableArray array];
  });
  return session;
}
- (void)activateSession {
  if (!self.delegate) {
    apx_log("WCSession: activateSession without a delegate does nothing");
    return;
  }
  dispatch_async(_queue, ^{
    self.apxState = WCSessionActivationStateActivated;
    [self.delegate session:self activationDidCompleteWithState:WCSessionActivationStateActivated error:nil];
  });
}
- (WCSessionActivationState)activationState { return self.apxState; }
- (BOOL)isPaired { return self.apxState && gPaired; }
- (BOOL)isWatchAppInstalled { return self.paired && gInstalled; }
- (BOOL)isComplicationEnabled { return self.watchAppInstalled && gComplication; }
- (BOOL)isReachable { return self.watchAppInstalled && gReachable && self.apxState == WCSessionActivationStateActivated; }
- (BOOL)hasContentPending { return NO; }
- (NSURL *)watchDirectoryURL {
  if (!self.watchAppInstalled) return nil;
  NSURL *u = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/.apksim/watch"] isDirectory:YES];
  [NSFileManager.defaultManager createDirectoryAtURL:u withIntermediateDirectories:YES attributes:nil error:NULL];
  return u;
}

// Why that cannot be sent, or nil. `now`: only a watch in reach gets it.
- (NSError *)_apxRefuse:(id)payload now:(BOOL)now {
  if (self.apxState != WCSessionActivationStateActivated)
    return failure(self.apxState == WCSessionActivationStateInactive ? WCErrorCodeSessionInactive : WCErrorCodeSessionNotActivated);
  NSData *d = [payload isKindOfClass:[NSData class]] ? payload
                                                     : [NSPropertyListSerialization dataWithPropertyList:payload format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
  if (!d) return failure(WCErrorCodePayloadUnsupportedTypes);
  if (d.length > kLargest) return failure(WCErrorCodePayloadTooLarge);
  if (!gPaired) return failure(WCErrorCodeDeviceNotPaired);
  if (!gInstalled) return failure(WCErrorCodeWatchAppNotInstalled);
  return now && !gReachable ? failure(WCErrorCodeNotReachable) : nil;
}
- (BOOL)updateApplicationContext:(NSDictionary *)context error:(NSError **)error {
  NSError *e = [self _apxRefuse:context now:NO];
  if (e) {
    if (error) *error = e;
    return NO;
  }
  WATCH {
    if ([_context isEqual:context]) return YES;
    _context = [context copy];
  }
  received([@"context " stringByAppendingString:shown(context)]);
  return YES;
}
- (NSDictionary *)applicationContext {
  WATCH { return _context ?: @{}; }
}
- (NSDictionary *)receivedApplicationContext {
  WATCH { return _theirContext ?: @{}; }
}
- (void)_apxSend:(id)message as:(NSString *)word reply:(void (^)(id))reply error:(void (^)(NSError *))failed {
  NSError *e = [self _apxRefuse:message now:YES];
  if (e) {
    if (failed) dispatch_async(_queue, ^{ failed(e); });
    return;
  }
  int n = 0;
  if (reply) {
    WATCH {
      while (n < kReceivedMost && gReplies[n]) n++;
      if (n < kReceivedMost) gWantsData[n] = [word isEqual:@"data"];
      if (n < kReceivedMost) gReplies[n] = ^(id answer, NSError *error) {
        dispatch_async(self->_queue, ^{
          if (answer) reply(answer);
          else if (failed) failed(error);
        });
      };
    }
    if (n == kReceivedMost) {
      if (failed) dispatch_async(_queue, ^{ failed(failure(WCErrorCodeDeliveryFailed)); });
      return;
    }
    void (^mine)(id, NSError *) = gReplies[n];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kReplyWithin * NSEC_PER_SEC)), _queue, ^{
      WATCH {
        if (gReplies[n] != mine) return;
        gReplies[n] = nil;
      }
      mine(nil, failure(WCErrorCodeMessageReplyTimedOut));
    });
  }
  received([NSString stringWithFormat:@"%@%@ %@", word, reply ? [NSString stringWithFormat:@"?%d", n + 1] : @"", shown(message)]);
}
- (void)sendMessage:(NSDictionary *)message replyHandler:(void (^)(NSDictionary<NSString *, id> *))reply errorHandler:(void (^)(NSError *))failed {
  [self _apxSend:message as:@"message" reply:reply error:failed];
}
- (void)sendMessageData:(NSData *)data replyHandler:(void (^)(NSData *))reply errorHandler:(void (^)(NSError *))failed {
  [self _apxSend:data as:@"data" reply:reply error:failed];
}

- (NSUInteger)remainingComplicationUserInfoTransfers { return self.complicationEnabled ? 50 : 0; }  // a day's; they are not counted
- (WCSessionUserInfoTransfer *)_apxTransfer:(NSDictionary *)info complication:(BOOL)complication {
  WCSessionUserInfoTransfer *t = [WCSessionUserInfoTransfer new];
  t->_userInfo = [info copy];
  t->_currentComplicationInfo = complication;
  t.transferring = YES;
  WATCH { [_infos addObject:t]; }
  dispatch_async(_queue, ^{
    WATCH { [self->_infos removeObject:t]; }
    if (!t.transferring) return;  // cancelled
    t.transferring = NO;
    NSError *e = [self _apxRefuse:info now:NO];
    if (!e) received([NSString stringWithFormat:@"%@ %@", complication ? @"complication" : @"userinfo", shown(info)]);
    if ([self.delegate respondsToSelector:@selector(session:didFinishUserInfoTransfer:error:)]) [self.delegate session:self didFinishUserInfoTransfer:t error:e];
  });
  return t;
}
- (WCSessionUserInfoTransfer *)transferUserInfo:(NSDictionary *)info { return [self _apxTransfer:info complication:NO]; }
- (WCSessionUserInfoTransfer *)transferCurrentComplicationUserInfo:(NSDictionary *)info {
  return [self _apxTransfer:info complication:self.complicationEnabled];
}
- (NSArray<WCSessionUserInfoTransfer *> *)outstandingUserInfoTransfers {
  WATCH { return [_infos copy]; }
}
- (WCSessionFileTransfer *)transferFile:(NSURL *)file metadata:(NSDictionary *)metadata {
  WCSessionFileTransfer *t = [WCSessionFileTransfer new];
  t->_file = [[WCSessionFile alloc] initApxURL:file metadata:metadata];
  t->_progress = [NSProgress discreteProgressWithTotalUnitCount:1];
  t.transferring = YES;
  WATCH { [_files addObject:t]; }
  dispatch_async(_queue, ^{
    WATCH { [self->_files removeObject:t]; }
    if (!t.transferring) return;
    t.transferring = NO;
    NSNumber *size = [NSFileManager.defaultManager attributesOfItemAtPath:file.path ?: @"" error:NULL][NSFileSize];
    NSError *e = [self _apxRefuse:metadata ?: @{} now:NO] ?: (size ? nil : failure(WCErrorCodeFileAccessDenied));
    if (!e) {
      t->_progress.completedUnitCount = 1;
      received([NSString stringWithFormat:@"file %@ %@ bytes %@", file.lastPathComponent, size, shown(metadata ?: @{})]);
    }
    if ([self.delegate respondsToSelector:@selector(session:didFinishFileTransfer:error:)]) [self.delegate session:self didFinishFileTransfer:t error:e];
  });
  return t;
}
- (NSArray<WCSessionFileTransfer *> *)outstandingFileTransfers {
  WATCH { return [_files copy]; }
}
@end

// ---- The command ----
static NSString *tell(SEL method, void (^block)(WCSession *s, id<WCSessionDelegate> d)) {
  WCSession *s = WCSession.defaultSession;
  if (s.apxState != WCSessionActivationStateActivated) return @"error: the app has not activated its session";
  if (!gPaired || !gInstalled) return @"error: there is no watch with the app: watch pair, watch install";
  if (![s.delegate respondsToSelector:method]) return [NSString stringWithFormat:@"error: the app's delegate has no %@", NSStringFromSelector(method)];
  dispatch_async(s->_queue, ^{ block(s, s.delegate); });
  return @"ok";
}
static NSString *change(void (^set)(void)) {
  WCSession *s = WCSession.defaultSession;
  BOOL paired = gPaired, installed = gInstalled, complication = gComplication, reachable = gReachable;
  set();
  if (!gPaired) gInstalled = NO;
  if (!gInstalled) gReachable = gComplication = NO;
  BOOL state = paired != gPaired || installed != gInstalled || complication != gComplication, reach = reachable != gReachable;
  if (s.apxState != WCSessionActivationStateActivated) return @"ok";
  dispatch_async(s->_queue, ^{
    if (state && [s.delegate respondsToSelector:@selector(sessionWatchStateDidChange:)]) [s.delegate sessionWatchStateDidChange:s];
    if (reach && [s.delegate respondsToSelector:@selector(sessionReachabilityDidChange:)]) [s.delegate sessionReachabilityDidChange:s];
  });
  return @"ok";
}
static NSString *run(NSArray<NSString *> *w, NSString *json) {
  NSString *verb = w.firstObject.lowercaseString ?: @"status";
  WCSession *s = WCSession.defaultSession;
  if ([verb isEqual:@"status"]) {
    static NSString *const states[] = {@"not activated", @"inactive", @"activated"};
    return [NSString stringWithFormat:@"%@%@%@%@%@", states[s.apxState], gPaired ? @", paired" : @", no watch", gInstalled ? @", app installed" : @"",
                                      gReachable ? @", reachable" : @"", gComplication ? @", complication" : @""];
  }
  if ([verb isEqual:@"received"]) {
    WATCH {
      NSString *all = gReceived.count ? [gReceived componentsJoinedByString:@"; "] : @"nothing";
      [gReceived removeAllObjects];
      return all;
    }
  }
  if ([verb isEqual:@"pair"]) return change(^{ gPaired = YES; });
  if ([verb isEqual:@"unpair"]) return change(^{ gPaired = NO; });
  if ([verb isEqual:@"install"]) return change(^{ gPaired = gInstalled = YES; });
  if ([verb isEqual:@"uninstall"]) return change(^{ gInstalled = NO; });
  if ([verb isEqual:@"reach"]) return change(^{ gPaired = gInstalled = gReachable = YES; });
  if ([verb isEqual:@"unreach"]) return change(^{ gReachable = NO; });
  if ([verb isEqual:@"complication"] && w.count == 2) {
    BOOL on = [w[1] isEqual:@"on"];
    return gInstalled ? change(^{ gComplication = on; }) : @"error: watch install";
  }
  if ([verb isEqual:@"switch"]) {  // to another watch
    if (s.apxState != WCSessionActivationStateActivated) return @"error: the app has not activated its session";
    dispatch_async(s->_queue, ^{
      s.apxState = WCSessionActivationStateInactive;
      [s.delegate sessionDidBecomeInactive:s];
      s.apxState = WCSessionActivationStateNotActivated;
      [s.delegate sessionDidDeactivate:s];
    });
    return @"ok";
  }
  BOOL answer = [verb isEqual:@"reply"];
  if (answer || [verb isEqual:@"fail"]) {
    long n = 0;
    BOOL known = w.count > 1 && ApxInteger(w[1], 1, kReceivedMost, &n);
    void (^reply)(id, NSError *) = nil;
    id v = nil;
    if (answer && w.count > 2) {
      json = [[w subarrayWithRange:NSMakeRange(2, w.count - 2)] componentsJoinedByString:@" "];
      v = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
      if (!v && [json hasPrefix:@"text:"]) v = [[json substringFromIndex:5] dataUsingEncoding:NSUTF8StringEncoding];
    }
    if (answer && ![v isKindOfClass:[NSDictionary class]] && ![v isKindOfClass:[NSData class]]) return @"error: watch reply N JSON, or text:… to data";
    WATCH {
      if (!known || !(reply = gReplies[n - 1])) return @"error: no message with that number waits for an answer";
      if (answer && gWantsData[n - 1] != [v isKindOfClass:[NSData class]])
        return gWantsData[n - 1] ? @"error: that message is data, so its answer is text:…" : @"error: that message is a dictionary, so its answer is JSON";
      gReplies[n - 1] = nil;
    }
    reply(v, answer ? nil : failure(WCErrorCodeMessageReplyFailed));
    return @"ok";
  }
  if ([verb isEqual:@"data"] && json.length) {
    NSData *d = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (!gReachable) return @"error: the watch is not in reach: watch reach";
    return tell(@selector(session:didReceiveMessageData:), ^(WCSession *of, id<WCSessionDelegate> to) { [to session:of didReceiveMessageData:d]; });
  }
  if ([verb isEqual:@"file"] && w.count > 1) {
    NSString *name = w[1].lastPathComponent, *text = [[w subarrayWithRange:NSMakeRange(2, w.count - 2)] componentsJoinedByString:@" "];
    return tell(@selector(session:didReceiveFile:), ^(WCSession *of, id<WCSessionDelegate> to) {
      NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"watch-" stringByAppendingString:NSUUID.UUID.UUIDString]];
      [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:NULL];
      NSURL *u = [dir URLByAppendingPathComponent:name];
      [[text dataUsingEncoding:NSUTF8StringEncoding] writeToURL:u atomically:NO];
      [to session:of didReceiveFile:[[WCSessionFile alloc] initApxURL:u metadata:nil]];
      [NSFileManager.defaultManager removeItemAtURL:dir error:NULL];  // the app has moved it if it wants it
    });
  }
  BOOL ask = [verb isEqual:@"ask"], message = [verb isEqual:@"message"], context = [verb isEqual:@"context"];
  if (ask || message || context || [verb isEqual:@"userinfo"]) {
    NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    if (![d isKindOfClass:[NSDictionary class]] || ![NSPropertyListSerialization propertyList:d isValidForFormat:NSPropertyListBinaryFormat_v1_0])
      return [NSString stringWithFormat:@"error: watch %@ JSON, an object without null", verb];
    if ((ask || message) && !gReachable) return @"error: the watch is not in reach: watch reach";
    if (ask) return tell(@selector(session:didReceiveMessage:replyHandler:), ^(WCSession *of, id<WCSessionDelegate> to) {
      [to session:of didReceiveMessage:d replyHandler:^(NSDictionary *reply) { received([@"reply " stringByAppendingString:shown(reply ?: @{})]); }];
    });
    if (message) return tell(@selector(session:didReceiveMessage:), ^(WCSession *of, id<WCSessionDelegate> to) { [to session:of didReceiveMessage:d]; });
    if (context) return tell(@selector(session:didReceiveApplicationContext:), ^(WCSession *of, id<WCSessionDelegate> to) {
      WATCH { of->_theirContext = d; }
      [to session:of didReceiveApplicationContext:d];
    });
    return tell(@selector(session:didReceiveUserInfo:), ^(WCSession *of, id<WCSessionDelegate> to) { [to session:of didReceiveUserInfo:d]; });
  }
  return @"error: watch status|pair|unpair|install|uninstall|reach|unreach|complication on|off|switch|message JSON|ask JSON|data TEXT|context JSON|userinfo JSON|"
         @"file NAME TEXT|received|reply N JSON|fail N";
}
// `raw` is what follows the first word after `watch`. The caller frees the answer.
char *ApxWatchCommand(int argc, char **argv, const char *raw) {
  NSMutableArray *words = [NSMutableArray array];
  for (int i = 1; i < argc; i++) [words addObject:@(argv[i]) ?: @""];
  return strdup(run(words, @(raw) ?: @"").UTF8String);
}
