#import "URLSession_Private.h"
#import <objc/runtime.h>
#include "../../../runtime/apx.h"

const int64_t NSURLSessionTransferSizeUnknown = -1;
const float NSURLSessionTaskPriorityDefault = 0.5, NSURLSessionTaskPriorityLow = 0.25, NSURLSessionTaskPriorityHigh = 0.75;

static void run_task(void *ctx) {
  @autoreleasepool {
    NSURLSessionTask *t = CFBridgingRelease(ctx);
    [t _apxRun];
  }
}

@implementation NSURLSession {
  NSURLSessionConfiguration *_configuration;
  id<NSURLSessionDelegate> _delegate;
  NSOperationQueue *_queue;
  BOOL _shared, _invalid;
  NSUInteger _next;
  int64_t _connections;  // -1 until it is asked for
  NSMutableArray<NSURLSessionTask *> *_tasks;                              // until they are done
  NSMutableDictionary<NSString *, NSNumber *> *_active;                    // host -> transfers under way
  NSMutableDictionary<NSString *, NSMutableArray<NSURLSessionTask *> *> *_waiting;
  NSMutableDictionary<NSString *, NSURLCredential *> *_accepted;
  NSUInteger _ending;  // tasks off the list whose last call is not over: on a concurrent delegate queue there may be several
}
@synthesize sessionDescription = _sessionDescription;

+ (NSURLSession *)sharedSession {
  static NSURLSession *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [[self alloc] _initApxWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration delegate:nil queue:nil];
    shared->_shared = YES;
  });
  return shared;
}
- (instancetype)_initApxWithConfiguration:(NSURLSessionConfiguration *)c delegate:(id<NSURLSessionDelegate>)delegate queue:(NSOperationQueue *)q {
  if ((self = [super init])) {
    _configuration = [c copy];
    _delegate = delegate;
    if (!q) {
      q = [[NSOperationQueue alloc] init];
      q.maxConcurrentOperationCount = 1;
      q.name = [NSString stringWithFormat:@"NSURLSession %p delegate queue", self];
    }
    _queue = q;
    _connections = -1;
    _tasks = [NSMutableArray array];
    _active = [NSMutableDictionary dictionary];
    _waiting = [NSMutableDictionary dictionary];
    _accepted = [NSMutableDictionary dictionary];
  }
  return self;
}
- (instancetype)init {
  return [self _initApxWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration delegate:nil queue:nil];
}
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)c { return [self sessionWithConfiguration:c delegate:nil delegateQueue:nil]; }
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)c delegate:(id<NSURLSessionDelegate>)d delegateQueue:(NSOperationQueue *)q {
  return [[self alloc] _initApxWithConfiguration:c ?: NSURLSessionConfiguration.defaultSessionConfiguration delegate:d queue:q];
}
- (NSOperationQueue *)delegateQueue { return _queue; }
- (id<NSURLSessionDelegate>)delegate { @synchronized(self) { return _delegate; } }
- (NSURLSessionConfiguration *)configuration { return [_configuration copy]; }
- (NSURLSessionConfiguration *)_apxConfig { return _configuration; }
- (BOOL)_apxIsShared { return _shared; }
- (void)_apxEnqueue:(dispatch_block_t)block { [_queue addOperationWithBlock:block]; }

- (Class)_apxProtocolClassForTask:(NSURLSessionTask *)task {
  NSArray<Class> *classes = _configuration.protocolClasses ?: @[];
  if (_shared) classes = [APXRegisteredProtocols() arrayByAddingObjectsFromArray:classes];
  for (Class c in [classes arrayByAddingObjectsFromArray:APXBuiltinProtocols()]) if ([c canInitWithTask:task]) return c;
  return Nil;
}

static int64_t newConnections(void) {
  static int64_t last;
  return __atomic_add_fetch(&last, 1, __ATOMIC_RELAXED);
}
- (int64_t)_apxConnections {
  @synchronized(self) {
    if (_connections < 0) _connections = newConnections();
    return _connections;
  }
}
- (int64_t)_apxConnectionsOf:(id)delegate {
  const void *key = (__bridge const void *)self;
  @synchronized(self) {
    NSNumber *own = objc_getAssociatedObject(delegate, key);
    if (!own) objc_setAssociatedObject(delegate, key, own = @(newConnections()), OBJC_ASSOCIATION_RETAIN);
    return own.longLongValue;
  }
}
- (void)_apxSetConnections:(int64_t)number { @synchronized(self) { _connections = number; } }
- (NSURLCredential *)_apxCredentialForOrigin:(NSString *)origin { @synchronized(self) { return _accepted[origin]; } }
- (void)_apxSetCredential:(NSURLCredential *)c forOrigin:(NSString *)origin {
  @synchronized(self) {
    if (c) _accepted[origin] = c;
    else [_accepted removeObjectForKey:origin];
  }
}

// ---- Tasks ----
- (void)_apxAdopt:(NSURLSessionTask *)t {
  @synchronized(self) {
    t->_identifier = ++_next;
    [_tasks addObject:t];
  }
}
- (id)_apxTask:(Class)cls request:(NSURLRequest *)request handler:(id)handler {
  @synchronized(self) {
    if (_invalid) APXRaise(NSGenericException, @"Task created in a session that has been invalidated");
  }
  NSURLSessionTask *t = [[cls alloc] _initApxWithSession:self request:request handler:handler];
  [self _apxAdopt:t];
  id d = self.delegate;
  if ([d respondsToSelector:@selector(URLSession:didCreateTask:)]) [d URLSession:self didCreateTask:t];
  return t;
}
- (void)_apxStart:(NSURLSessionTask *)t {
  NSURL *u = t.currentRequest.URL;
  NSString *host = [NSString stringWithFormat:@"%@://%@:%@", u.scheme.lowercaseString, u.host.lowercaseString, u.port];
  @synchronized(self) {
    NSUInteger active = _active[host].unsignedIntegerValue;
    t->_hostKey = host;
    if (u.host && active >= (NSUInteger)MAX(1, _configuration.HTTPMaximumConnectionsPerHost)) {
      if (!_waiting[host]) _waiting[host] = [NSMutableArray array];
      [_waiting[host] addObject:t];
      return;
    }
    _active[host] = @(active + 1);
  }
  apx_worker(run_task, (void *)CFBridgingRetain(t));
}
- (void)_apxConnectionFreed:(NSURLSessionTask *)t {
  NSURLSessionTask *next = nil;
  @synchronized(self) {
    NSString *host = t->_hostKey;
    if (!host) return;
    t->_hostKey = nil;
    NSMutableArray *queue = _waiting[host];
    if ([queue containsObject:t]) {  // cancelled before its turn: it never had one
      [queue removeObjectIdenticalTo:t];
      return;
    }
    next = queue.firstObject;
    if (next) [queue removeObjectAtIndex:0];
    else {
      [_waiting removeObjectForKey:host];
      NSUInteger active = _active[host].unsignedIntegerValue;
      if (active > 1) _active[host] = @(active - 1);
      else [_active removeObjectForKey:host];
    }
  }
  if (next) apx_worker(run_task, (void *)CFBridgingRetain(next));
}
- (void)_apxInvalidated {  // no task is left
  [self _apxEnqueue:^{
    id d = self.delegate;
    if ([d respondsToSelector:@selector(URLSession:didBecomeInvalidWithError:)]) [d URLSession:self didBecomeInvalidWithError:nil];
    @synchronized(self) { self->_delegate = nil; }
  }];
}
- (void)_apxTasksFinish:(NSArray<NSURLSessionTask *> *)tasks {
  @synchronized(self) {
    for (NSURLSessionTask *t in tasks) [_tasks removeObjectIdenticalTo:t];
    _ending++;
  }
}
- (void)_apxTaskEnded {
  BOOL last;
  @synchronized(self) { last = !--_ending && _invalid && !_tasks.count; }
  if (last) [self _apxInvalidated];
}
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)r completionHandler:(APXDataTaskCompletion)h {
  return [self _apxTask:[NSURLSessionDataTask class] request:r handler:h];
}
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)r { return [self dataTaskWithRequest:r completionHandler:nil]; }
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)u { return [self dataTaskWithURL:u completionHandler:nil]; }
- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)u completionHandler:(APXDataTaskCompletion)h {
  return [self dataTaskWithRequest:[NSURLRequest requestWithURL:u] completionHandler:h];
}
- (NSURLSessionUploadTask *)_apxUpload:(NSURLRequest *)r data:(NSData *)data file:(NSURL *)file streamed:(BOOL)streamed handler:(APXDataTaskCompletion)h {
  NSURLSessionUploadTask *t = [self _apxTask:[NSURLSessionUploadTask class] request:r handler:h];
  [t _apxSetUploadData:data file:file streamed:streamed];
  return t;
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)r fromFile:(NSURL *)f { return [self uploadTaskWithRequest:r fromFile:f completionHandler:nil]; }
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)r fromData:(NSData *)d { return [self uploadTaskWithRequest:r fromData:d completionHandler:nil]; }
- (NSURLSessionUploadTask *)uploadTaskWithStreamedRequest:(NSURLRequest *)r { return [self _apxUpload:r data:nil file:nil streamed:YES handler:nil]; }
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)r fromFile:(NSURL *)f completionHandler:(APXDataTaskCompletion)h {
  if (!f.isFileURL) APXRaise(NSInvalidArgumentException, @"Cannot read file at %@", f);
  return [self _apxUpload:r data:nil file:f streamed:NO handler:h];
}
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)r fromData:(NSData *)d completionHandler:(APXDataTaskCompletion)h {
  return [self _apxUpload:r data:d ?: r.HTTPBody file:nil streamed:NO handler:h];
}
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)r completionHandler:(APXDownloadTaskCompletion)h {
  return [self _apxTask:[NSURLSessionDownloadTask class] request:r handler:h];
}
- (NSURLSessionDownloadTask *)downloadTaskWithRequest:(NSURLRequest *)r { return [self downloadTaskWithRequest:r completionHandler:nil]; }
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)u { return [self downloadTaskWithURL:u completionHandler:nil]; }
- (NSURLSessionDownloadTask *)downloadTaskWithURL:(NSURL *)u completionHandler:(APXDownloadTaskCompletion)h {
  return [self downloadTaskWithRequest:[NSURLRequest requestWithURL:u] completionHandler:h];
}
- (NSURLSessionDownloadTask *)downloadTaskWithResumeData:(NSData *)d { return [self downloadTaskWithResumeData:d completionHandler:nil]; }
- (NSURLSessionDownloadTask *)downloadTaskWithResumeData:(NSData *)d completionHandler:(APXDownloadTaskCompletion)h {
  NSDictionary *info = d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL] : nil;
  if (![info isKindOfClass:[NSDictionary class]]) info = nil;
  NSString *url = info[@"NSURLSessionDownloadURL"];
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:(NSURL *_Nonnull)([url isKindOfClass:[NSString class]] ? [NSURL URLWithString:url] : nil)];
  NSDictionary *headers = info[@"NSURLSessionResumeHeaders"];
  if ([headers isKindOfClass:[NSDictionary class]]) r.allHTTPHeaderFields = headers;
  NSURLSessionDownloadTask *t = [self downloadTaskWithRequest:r completionHandler:h];
  if (info) [t _apxSetResume:info];
  return t;
}
// The request is one over HTTP, so that currentRequest has http: or https:.  UNDOCUMENTED: that one can see it. Nothing of it is cached.
- (NSURLSessionWebSocketTask *)webSocketTaskWithRequest:(NSURLRequest *)r {
  NSString *scheme = r.URL.scheme.lowercaseString;
  NSURLSessionWebSocketTask *t = [self _apxTask:[NSURLSessionWebSocketTask class] request:r handler:nil];
  NSMutableURLRequest *over = [t.currentRequest mutableCopy];
  over.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
  if ([@[@"ws", @"wss"] containsObject:scheme ?: @""])
    over.URL = [NSURL URLWithString:[[scheme isEqualToString:@"ws"] ? @"http" : @"https" stringByAppendingString:[r.URL.absoluteString substringFromIndex:scheme.length]]];
  [t _apxSetCurrent:over];
  return t;
}
- (NSURLSessionWebSocketTask *)webSocketTaskWithURL:(NSURL *)u { return [self webSocketTaskWithRequest:[NSURLRequest requestWithURL:u]]; }
- (NSURLSessionWebSocketTask *)webSocketTaskWithURL:(NSURL *)u protocols:(NSArray<NSString *> *)p {
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:u];
  if (p.count) [r setValue:[p componentsJoinedByString:@", "] forHTTPHeaderField:@"Sec-WebSocket-Protocol"];
  return [self webSocketTaskWithRequest:r];
}

- (NSURLSessionStreamTask *)streamTaskWithHostName:(NSString *)host port:(NSInteger)port {
  if (!host.length || port < 0 || port > 65535) APXRaise(NSInvalidArgumentException, @"streamTaskWithHostName:port: needs a host and a port");
  NSURLSessionStreamTask *t = [self _apxTask:[NSURLSessionStreamTask class] request:nil handler:nil];
  [t _apxSetHost:host port:port];
  return t;
}
- (NSURLSessionStreamTask *)streamTaskWithNetService:(NSNetService *)service {
  return [self streamTaskWithHostName:service.hostName ?: @"" port:service.port];
}

// ---- The session as a whole ----
- (void)finishTasksAndInvalidate {
  if (_shared) return;
  BOOL done;
  @synchronized(self) {
    if (_invalid) return;
    _invalid = YES;
    done = !_tasks.count && !_ending;
  }
  if (done) [self _apxInvalidated];
}
- (void)invalidateAndCancel {
  if (_shared) return;
  NSArray *tasks;
  @synchronized(self) { tasks = [_tasks copy]; }
  [self finishTasksAndInvalidate];
  for (NSURLSessionTask *t in tasks) [t cancel];
}
- (void)resetWithCompletionHandler:(void (^)(void))handler {
  for (NSHTTPCookie *c in _configuration.HTTPCookieStorage.cookies) [_configuration.HTTPCookieStorage deleteCookie:c];
  [_configuration.URLCache removeAllCachedResponses];
  @synchronized(self) { [_accepted removeAllObjects]; }
  [self _apxEnqueue:handler];
}
- (void)flushWithCompletionHandler:(void (^)(void))handler { [self _apxEnqueue:handler]; }
- (void)getAllTasksWithCompletionHandler:(void (^)(NSArray<__kindof NSURLSessionTask *> *))handler {
  NSArray *tasks;
  @synchronized(self) { tasks = [_tasks copy]; }
  [self _apxEnqueue:^{ handler(tasks); }];
}
- (void)getTasksWithCompletionHandler:(void (^)(NSArray<NSURLSessionDataTask *> *, NSArray<NSURLSessionUploadTask *> *,
                                                NSArray<NSURLSessionDownloadTask *> *))handler {
  [self getAllTasksWithCompletionHandler:^(NSArray *tasks) {
    NSMutableArray *data = [NSMutableArray array], *up = [NSMutableArray array], *down = [NSMutableArray array];
    for (NSURLSessionTask *t in tasks) {
      if ([t isKindOfClass:[NSURLSessionUploadTask class]]) [up addObject:t];
      else if ([t isKindOfClass:[NSURLSessionDataTask class]]) [data addObject:t];
      else if ([t isKindOfClass:[NSURLSessionDownloadTask class]]) [down addObject:t];
    }
    handler(data, up, down);
  }];
}
@end
