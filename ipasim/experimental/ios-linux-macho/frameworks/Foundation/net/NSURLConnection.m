// The old interface, on NSURLSession.
#import "URLSession_Private.h"

typedef void (^Answer)(NSURLSessionAuthChallengeDisposition, NSURLCredential *);

// What a delegate answers a challenge with. The first answer counts.
@interface __APXChallengeSender : NSObject <NSURLAuthenticationChallengeSender> {
 @public
  Answer _answer;
}
@end
@implementation __APXChallengeSender
- (void)answer:(NSURLSessionAuthChallengeDisposition)how with:(NSURLCredential *)credential {
  Answer answer;
  @synchronized(self) {
    answer = _answer;
    _answer = nil;
  }
  if (answer) answer(how, credential);
}
- (void)useCredential:(NSURLCredential *)credential forAuthenticationChallenge:(NSURLAuthenticationChallenge *)c {
  [self answer:NSURLSessionAuthChallengeUseCredential with:credential];
}
- (void)continueWithoutCredentialForAuthenticationChallenge:(NSURLAuthenticationChallenge *)c {
  [self answer:NSURLSessionAuthChallengeUseCredential with:nil];
}
- (void)cancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)c {
  [self answer:NSURLSessionAuthChallengeCancelAuthenticationChallenge with:nil];
}
- (void)performDefaultHandlingForAuthenticationChallenge:(NSURLAuthenticationChallenge *)c {
  [self answer:NSURLSessionAuthChallengePerformDefaultHandling with:nil];
}
- (void)rejectProtectionSpaceAndContinueWithChallenge:(NSURLAuthenticationChallenge *)c {
  [self answer:NSURLSessionAuthChallengeRejectProtectionSpace with:nil];
}
@end

@interface NSURLConnection () <NSURLSessionDataDelegate>
@end

@implementation NSURLConnection {
  NSURLRequest *_original;
  NSURLSession *_session;  // from the start on
  NSURLSessionDataTask *_task;
  id _delegate;  // until the connection ends or is cancelled
  // What the delegate implements
  struct { BOOL request, storage, challenge, oldChallenge, space, sent, stream, cache; } _has;
  NSOperationQueue *_queue;
  NSRunLoop *_loop;
  NSMutableArray<NSRunLoopMode> *_modes;
  BOOL _started, _cancelled, _refused;
}
+ (NSURLSessionConfiguration *)configuration {
  NSURLSessionConfiguration *c = NSURLSessionConfiguration.defaultSessionConfiguration;
  c.protocolClasses = [APXRegisteredProtocols() arrayByAddingObjectsFromArray:c.protocolClasses];
  return c;
}
+ (NSURLSession *)_apxCommon {
  static NSURLSession *session;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSOperationQueue *q = [[NSOperationQueue alloc] init];
    q.name = @"NSURLConnection";
    session = [NSURLSession sessionWithConfiguration:self.configuration delegate:nil delegateQueue:q];
  });
  // The registered protocols are those of the moment.
  [session _apxConfig].protocolClasses = self.configuration.protocolClasses;
  return session;
}
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate startImmediately:(BOOL)start {
  if ((self = [super init])) {
    _original = [request copy];
    _delegate = delegate;
#define HAS(field, name) _has.field = [delegate respondsToSelector:@selector(name)]
    HAS(request, connection:willSendRequest:redirectResponse:);
    HAS(storage, connectionShouldUseCredentialStorage:);
    HAS(challenge, connection:willSendRequestForAuthenticationChallenge:);
    HAS(oldChallenge, connection:didReceiveAuthenticationChallenge:);
    HAS(space, connection:canAuthenticateAgainstProtectionSpace:);
    HAS(sent, connection:didSendBodyData:totalBytesWritten:totalBytesExpectedToWrite:);
    HAS(stream, connection:needNewBodyStream:);
    HAS(cache, connection:willCacheResponse:);
    _loop = NSRunLoop.currentRunLoop;
    _modes = [NSMutableArray arrayWithObject:NSDefaultRunLoopMode];
    if (start) [self start];
  }
  return self;
}
- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate {
  return [self initWithRequest:request delegate:delegate startImmediately:YES];
}
+ (NSURLConnection *)connectionWithRequest:(NSURLRequest *)request delegate:(id)delegate {
  return [[self alloc] initWithRequest:request delegate:delegate];
}
- (NSURLRequest *)originalRequest { return _original; }
- (NSURLRequest *)currentRequest { return _task.currentRequest ?: _original; }
- (void)start {
  @synchronized(self) {
    if (_started) return;
    _started = YES;
  }
  // With willSendRequestForAuthenticationChallenge:, nobody asks the delegate for less.
  BOOL storage = _has.storage && !_has.challenge;
  if (!_has.request && !storage) {
    [self _apxLoad:_original withStorage:YES];
    return;
  }
  [self _apxTell:^(id d) {
    NSURLRequest *r = self->_original;
    if (self->_has.request) r = [d connection:self willSendRequest:r redirectResponse:nil];
    if (r) [self _apxLoad:r withStorage:!storage || [d connectionShouldUseCredentialStorage:self]];
    else [self _apxEnd:APXURLError(NSURLErrorCancelled, self->_original.URL)];
  }];
}
- (void)_apxLoad:(NSURLRequest *)request withStorage:(BOOL)storage {
  NSOperationQueue *q = [[NSOperationQueue alloc] init];
  q.maxConcurrentOperationCount = 1;
  NSURLSessionConfiguration *c = [NSURLConnection configuration];
  if (!storage) c.URLCredentialStorage = nil;
  @synchronized(self) {
    if (_cancelled) return;
    _session = [NSURLSession sessionWithConfiguration:c delegate:self delegateQueue:q];
    // The session is this connection's alone, but what it opens serves the next ones too, as iOS shares it within the
    // app. A delegate that decides about certificates shares it with its class only: others may be stricter. (No other
    // number is a class's address, as they count from 1.)
    BOOL trust = _has.challenge || (_has.oldChallenge && _has.space);
    [_session _apxSetConnections:trust ? (int64_t)(intptr_t)[_delegate class] : 0];
    _task = [_session dataTaskWithRequest:request];
  }
  [_task _apxResume];
}
- (void)cancel {
  @synchronized(self) {
    _cancelled = YES;
    _delegate = nil;
  }
  [_session invalidateAndCancel];
}
- (void)scheduleInRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode {
  if (loop != _loop) [_modes removeAllObjects];
  _loop = loop;
  if (![_modes containsObject:mode]) [_modes addObject:mode];
}
- (void)setDelegateQueue:(NSOperationQueue *)queue { _queue = queue; }
+ (BOOL)canHandleRequest:(NSURLRequest *)request {
  for (Class c in [APXRegisteredProtocols() arrayByAddingObjectsFromArray:APXBuiltinProtocols()]) if ([c canInitWithRequest:request]) return YES;
  return NO;
}
- (void)_apxTell:(void (^)(id delegate))block {
  dispatch_block_t b = ^{
    id d;
    @synchronized(self) { d = self->_delegate; }
    if (d) block(d);
  };
  if (_queue) [_queue addOperationWithBlock:b];
  else [_loop performInModes:_modes block:b];
}
- (void)_apxEnd:(NSError *)error {
  [self _apxTell:^(id d) {
    @synchronized(self) { self->_delegate = nil; }
    if (error) {
      if ([d respondsToSelector:@selector(connection:didFailWithError:)]) [d connection:self didFailWithError:error];
    } else if ([d respondsToSelector:@selector(connectionDidFinishLoading:)]) [d connectionDidFinishLoading:self];
  }];
}

// ---- What the session asks and tells ----
// It takes its defaults for what the delegate does not implement.
- (BOOL)respondsToSelector:(SEL)s {
  if (s == @selector(URLSession:task:didReceiveChallenge:completionHandler:))
    return _has.challenge || _has.oldChallenge;
  if (s == @selector(URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:)) return _has.request;
  if (s == @selector(URLSession:task:didSendBodyData:totalBytesSent:totalBytesExpectedToSend:)) return _has.sent;
  if (s == @selector(URLSession:task:needNewBodyStream:)) return _has.stream;
  if (s == @selector(URLSession:dataTask:willCacheResponse:completionHandler:)) return _has.cache;
  return [super respondsToSelector:s];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didReceiveChallenge:(NSURLAuthenticationChallenge *)c
    completionHandler:(Answer)done {
  NSString *method = c.protectionSpace.authenticationMethod;
  BOOL trust = [method isEqualToString:NSURLAuthenticationMethodServerTrust];
  __APXChallengeSender *sender = [__APXChallengeSender new];
  sender->_answer = ^(NSURLSessionAuthChallengeDisposition how, NSURLCredential *credential) {
    if (how == NSURLSessionAuthChallengeCancelAuthenticationChallenge ||
        (trust && how == NSURLSessionAuthChallengeRejectProtectionSpace)) self->_refused = YES;
    done(how, credential);
  };
  NSURLAuthenticationChallenge *mine = [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:c.protectionSpace
      proposedCredential:c.proposedCredential previousFailureCount:c.previousFailureCount
      failureResponse:c.failureResponse error:c.error sender:sender];
  [self _apxTell:^(id d) {
    if (self->_has.challenge) [d connection:self willSendRequestForAuthenticationChallenge:mine];
    // Certificates are the system's business unless the delegate says that it knows about them.
    else if (self->_has.space ? [d connection:self canAuthenticateAgainstProtectionSpace:c.protectionSpace]
                              : !trust && ![method isEqualToString:NSURLAuthenticationMethodClientCertificate])
      [d connection:self didReceiveAuthenticationChallenge:mine];
    else [sender performDefaultHandlingForAuthenticationChallenge:mine];
  }];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))done {
  [self _apxTell:^(id d) { done([d connection:self willSendRequest:request redirectResponse:r]); }];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didSendBodyData:(int64_t)n totalBytesSent:(int64_t)sent
    totalBytesExpectedToSend:(int64_t)all {
  [self _apxTell:^(id d) {
    [d connection:self didSendBodyData:n totalBytesWritten:sent totalBytesExpectedToWrite:all];
  }];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t needNewBodyStream:(void (^)(NSInputStream *))done {
  [self _apxTell:^(id d) { done([d connection:self needNewBodyStream:t.currentRequest]); }];
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t willCacheResponse:(NSCachedURLResponse *)r
    completionHandler:(void (^)(NSCachedURLResponse *))done {
  [self _apxTell:^(id d) { done([d connection:self willCacheResponse:r]); }];
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r
    completionHandler:(void (^)(NSURLSessionResponseDisposition))done {
  [self _apxTell:^(id d) { if ([d respondsToSelector:@selector(connection:didReceiveResponse:)]) [d connection:self didReceiveResponse:r]; }];
  done(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)data {
  [self _apxTell:^(id d) { if ([d respondsToSelector:@selector(connection:didReceiveData:)]) [d connection:self didReceiveData:data]; }];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)error {
  if (error && _refused)
    error = APXURLError(NSURLErrorUserCancelledAuthentication, error.userInfo[NSURLErrorFailingURLErrorKey]);
  [self _apxEnd:error];
  [_session finishTasksAndInvalidate];
}

+ (NSData *)sendSynchronousRequest:(NSURLRequest *)request returningResponse:(NSURLResponse **)response error:(NSError **)error {
  __block NSData *data = nil;
  __block NSURLResponse *r = nil;
  __block NSError *e = nil;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  [[self._apxCommon dataTaskWithRequest:request completionHandler:^(NSData *d, NSURLResponse *answer, NSError *failed) {
    data = d;
    r = answer;
    e = failed;
    dispatch_semaphore_signal(done);
  }] _apxResume];
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  if (response) *response = r;
  if (e) APXSetError(error, e);
  return e ? nil : data;
}
+ (void)sendAsynchronousRequest:(NSURLRequest *)request queue:(NSOperationQueue *)queue
              completionHandler:(void (^)(NSURLResponse *, NSData *, NSError *))handler {
  [[self._apxCommon dataTaskWithRequest:request completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
    [queue addOperationWithBlock:^{ handler(r, d, e); }];
  }] _apxResume];
}
@end
