// A task runs on one thread of its own from its first resume to its end (runtime/net.c does the transfer); what needs an
// answer from a delegate blocks that thread. Every message to a delegate goes over the session's queue, in Apple's order:
// redirections, challenges, didSendBodyData, didReceiveResponse, didReceiveData..., willCacheResponse, metrics,
// didCompleteWithError.
#import "URLSession_Private.h"
#import "../../System/Security/Keys_Private.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>
#include "../../../runtime/apx.h"

enum { MaxRedirects = 20, MaxDiscarded = 1 << 16 };

// ---- What a request says about itself ----
static NSDictionary *infoDictionary(void) { return NSBundle.mainBundle.infoDictionary; }

static NSString *userAgent(void) {
  static NSString *agent;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSDictionary *info = infoDictionary();
    NSString *name = info[@"CFBundleName"] ?: NSProcessInfo.processInfo.processName, *version = info[@"CFBundleVersion"] ?: @"1";
    agent = [NSString stringWithFormat:@"%@/%@ CFNetwork/1498.700.2 Darwin/23.6.0", APXPercentEncode(name, APXURLUnreserved, NO), version];
  });
  return agent;
}
static NSString *acceptLanguage(void) {
  NSMutableArray *all = [NSMutableArray array], *out = [NSMutableArray array];
  for (NSString *tag in NSLocale.preferredLanguages) {
    if (![all containsObject:tag]) [all addObject:tag];
    NSString *base = [tag componentsSeparatedByString:@"-"].firstObject;
    if (![all containsObject:base]) [all addObject:base];
  }
  for (NSUInteger i = 0; i < all.count && i < 6; i++)
    [out addObject:i ? [NSString stringWithFormat:@"%@;q=0.%lu", all[i], (unsigned long)(10 - i)] : all[i]];
  return out.count ? [out componentsJoinedByString:@","] : @"en-US,en;q=0.9";
}

// App Transport Security: whether Info.plist lets this http: URL load, or an https: one whose certificate only the app
// itself accepts. Addresses, .local and names without a dot always may.
static BOOL mayLoadInsecurely(NSURL *url, BOOL web) {
  NSString *host = url.host.lowercaseString;
  if (![host containsString:@"."] || [host hasSuffix:@".local"] || [host containsString:@":"]) return YES;
  if (![host rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789."].invertedSet].length) return YES;
  NSDictionary *ats = infoDictionary()[@"NSAppTransportSecurity"], *domains = ats[@"NSExceptionDomains"];
  for (NSString *domain in domains) {
    NSDictionary *d = domains[domain];
    NSString *name = domain.lowercaseString;
    BOOL below = [d[@"NSIncludesSubdomains"] boolValue] && [host hasSuffix:[@"." stringByAppendingString:name]];
    if (![host isEqualToString:name] && !below) continue;
    id allows = d[@"NSExceptionAllowsInsecureHTTPLoads"] ?: d[@"NSTemporaryExceptionAllowsInsecureHTTPLoads"];
    return [allows boolValue];
  }
  // The narrower keys switch the wide one off.
  if (web && ats[@"NSAllowsArbitraryLoadsInWebContent"]) return [ats[@"NSAllowsArbitraryLoadsInWebContent"] boolValue];
  if (ats[@"NSAllowsLocalNetworking"] || ats[@"NSAllowsArbitraryLoadsInWebContent"] || ats[@"NSAllowsArbitraryLoadsForMedia"]) return NO;
  return [ats[@"NSAllowsArbitraryLoads"] boolValue];
}

static NSString *mimeOf(NSString *extension) {
  static NSDictionary *map;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    map = @{@"html" : @"text/html", @"htm" : @"text/html", @"txt" : @"text/plain", @"css" : @"text/css", @"csv" : @"text/csv",
            @"xml" : @"application/xml", @"json" : @"application/json", @"pdf" : @"application/pdf", @"zip" : @"application/zip",
            @"png" : @"image/png", @"jpg" : @"image/jpeg", @"jpeg" : @"image/jpeg", @"gif" : @"image/gif", @"webp" : @"image/webp",
            @"heic" : @"image/heic", @"svg" : @"image/svg+xml", @"mp4" : @"video/mp4", @"mov" : @"video/quicktime",
            @"mp3" : @"audio/mpeg", @"m4a" : @"audio/x-m4a", @"wav" : @"audio/vnd.wave", @"js" : @"text/javascript",
            @"md" : @"text/markdown", @"rtf" : @"text/rtf"};
  });
  return map[extension.lowercaseString] ?: @"application/octet-stream";
}

// The schemes of a WWW-Authenticate header: {scheme, realm}.
static NSArray<NSDictionary *> *challengesIn(NSString *header) {
  NSMutableArray<NSMutableDictionary *> *out = [NSMutableArray array];
  const char *s = header.UTF8String ?: "";
  while (*s) {
    s += strspn(s, " \t,");
    size_t n = strcspn(s, " \t,=");
    if (!n) { if (*s) s++; continue; }
    const char *after = s + n + strspn(s + n, " \t");
    if (*after != '=') {
      [out addObject:[NSMutableDictionary dictionaryWithObject:APXStringUTF8(s, n).lowercaseString ?: @"" forKey:@"scheme"]];
      s = after;
      continue;
    }
    NSString *name = APXStringUTF8(s, n).lowercaseString, *value;
    s = after + 1;
    s += strspn(s, " \t");
    if (*s == '"') {
      APXBytes b = {0};
      for (s++; *s && *s != '"'; s++) {
        if (*s == '\\' && s[1]) s++;
        APXBytesByte(&b, *s);
      }
      if (*s) s++;
      value = APXBytesNSString(&b);
    } else {
      n = strcspn(s, " \t,");
      value = APXStringUTF8(s, n);
      s += n;
    }
    if ([name isEqualToString:@"realm"] && value) out.lastObject[@"realm"] = value;
  }
  return out;
}

NSData *APXDataOfPEM(const char *pem) {
  const char *from = strstr(pem, "-----BEGIN CERTIFICATE-----"), *to = strstr(pem, "-----END CERTIFICATE-----");
  if (!from || !to) return nil;
  from += 27;
  return [[NSData alloc] initWithBase64EncodedData:[NSData dataWithBytes:from length:to - from]
                                           options:NSDataBase64DecodingIgnoreUnknownCharacters];
}

// ---- NSURLProtocol: a thread with a run loop, and what an instance reports ----
@interface __APXProtocolThread : NSObject
@end
@implementation __APXProtocolThread
+ (void)loop {
  @autoreleasepool {
    [NSTimer scheduledTimerWithTimeInterval:1e9 repeats:YES block:^(NSTimer *t) {}];  // keeps the loop running
    for (;;) @autoreleasepool { [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantFuture]; }
  }
}
+ (void)call:(dispatch_block_t)block { block(); }
+ (void)perform:(dispatch_block_t)block {
  static NSThread *thread;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    thread = [[NSThread alloc] initWithTarget:self selector:@selector(loop) object:nil];
    thread.name = @"com.apple.CFNetwork.CustomProtocols";
    [thread start];
  });
  [self performSelector:@selector(call:) onThread:thread withObject:[block copy] waitUntilDone:NO];
}
@end

typedef NS_ENUM(int, EventKind) { EventResponse, EventData, EventFinish, EventFail, EventRedirect, EventCacheValid, EventChallenge };
@interface __APXProtocolEvent : NSObject {
 @public
  EventKind _kind;
  id _value, _other;
  BOOL _cacheable;
}
@end
@implementation __APXProtocolEvent
@end

@interface __APXProtocolClient : NSObject <NSURLProtocolClient> {
 @public
  NSCondition *_cond;                             // the task's
  NSMutableArray<__APXProtocolEvent *> *_events;  // nil once nobody listens
}
@end
@implementation __APXProtocolClient
- (void)add:(EventKind)kind value:(id)value other:(id)other cacheable:(BOOL)cacheable {
  __APXProtocolEvent *e = [__APXProtocolEvent new];
  e->_kind = kind;
  e->_value = value;
  e->_other = other;
  e->_cacheable = cacheable;
  [_cond lock];
  [_events addObject:e];
  [_cond broadcast];
  [_cond unlock];
}
- (void)URLProtocol:(NSURLProtocol *)p wasRedirectedToRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)response {
  [self add:EventRedirect value:[request copy] other:response cacheable:NO];
}
- (void)URLProtocol:(NSURLProtocol *)p didReceiveResponse:(NSURLResponse *)r cacheStoragePolicy:(NSURLCacheStoragePolicy)policy {
  [self add:EventResponse value:r other:nil cacheable:policy != NSURLCacheStorageNotAllowed];
}
- (void)URLProtocol:(NSURLProtocol *)p didLoadData:(NSData *)data { [self add:EventData value:[data copy] other:nil cacheable:NO]; }
- (void)URLProtocolDidFinishLoading:(NSURLProtocol *)p { [self add:EventFinish value:nil other:nil cacheable:NO]; }
- (void)URLProtocol:(NSURLProtocol *)p didFailWithError:(NSError *)error { [self add:EventFail value:error other:nil cacheable:NO]; }
- (void)URLProtocol:(NSURLProtocol *)p cachedResponseIsValid:(NSCachedURLResponse *)c { [self add:EventCacheValid value:c other:nil cacheable:NO]; }
- (void)URLProtocol:(NSURLProtocol *)p didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)c {
  [self add:EventChallenge value:c other:nil cacheable:NO];
}
- (void)URLProtocol:(NSURLProtocol *)p didCancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)c {}
@end

// ---- Metrics ----
@implementation NSURLSessionTaskTransactionMetrics
- (NSURLRequest *)request { return _request; }
- (NSURLResponse *)response { return _response; }
- (NSDate *)fetchStartDate { return _start; }
- (NSDate *)domainLookupStartDate { return nil; }
- (NSDate *)domainLookupEndDate { return nil; }
- (NSDate *)connectStartDate { return nil; }
- (NSDate *)secureConnectionStartDate { return nil; }
- (NSDate *)secureConnectionEndDate { return nil; }
- (NSDate *)connectEndDate { return nil; }
- (NSDate *)requestStartDate { return _start; }
- (NSDate *)requestEndDate { return _start; }
- (NSDate *)responseStartDate { return _firstByte; }
- (NSDate *)responseEndDate { return _end; }
- (NSString *)networkProtocolName { return _fromCache ? nil : @"http/1.1"; }
- (BOOL)isProxyConnection { return NO; }
- (BOOL)isReusedConnection { return NO; }
- (NSURLSessionTaskMetricsResourceFetchType)resourceFetchType {
  return _fromCache ? NSURLSessionTaskMetricsResourceFetchTypeLocalCache : NSURLSessionTaskMetricsResourceFetchTypeNetworkLoad;
}
- (int64_t)countOfRequestBodyBytesSent { return _sent; }
- (int64_t)countOfResponseBodyBytesReceived { return _received; }
@end
@implementation NSURLSessionTaskMetrics
- (NSArray *)transactionMetrics { return _all; }
- (NSUInteger)redirectCount { return _all.count ? _all.count - 1 : 0; }
- (NSDateInterval *)taskInterval {
  return [[NSDateInterval alloc] initWithStartDate:_created endDate:_all.lastObject->_end ?: _created];
}
@end

// ---- The task ----
@implementation NSURLSessionTask {
 @package
  NSCondition *_cond;       // guards what follows, and wakes the worker when an answer, a resume or a cancel arrives
  volatile int _cancelled;  // read by the transfer as it runs
  int _suspends;
  BOOL _started, _running, _done, _committed;
  NSURLSessionTaskState _state;
  NSURLRequest *_original, *_current;
  NSURLResponse *_response;
  NSError *_error;
  id _handler;
  NSProgress *_progress;
  int64_t _received, _sent, _expectSend, _expectReceive;
  __weak NSOperation *_lastCall;  // on the delegate queue; the queue keeps it until it is over
  NSURLSessionTaskMetrics *_metrics;

  // The body
  NSData *_uploadData;
  NSURL *_uploadFile;
  BOOL _streamed, _streamUsed;
  NSInputStream *_bodyStream;

  // What arrived and was not handed over yet
  NSMutableData *_pending;
  int64_t _reported, _reportedSent;  // what the delegate heard of, which is what the app sees as the counts
  BOOL _reportQueued, _sentQueued;
  NSMutableData *_collected;
  BOOL _collect, _cacheable;

  // A download
  BOOL _toFile;
  int _file;
  NSString *_path;
  int64_t _offset;  // where a resumed one began
  NSDictionary *_resume;
  void (^_resumeHandler)(NSData *);
  NSURLSessionDownloadTask *_become;  // the download that a data task turned into; this one goes on working for it
  __weak NSURLSessionTask *_engine;   // and the way back

  // The transfer under way; only the worker uses these
  NSURLRequest *_next;
  BOOL _retry, _discard, _dropBody;
  int64_t _discarded;
  NSInteger _failures, _loadError;
  NSData *_identity;  // the bytes of the one that this request showed
  int _untrusted;  // the error of a certificate that did not pass, while the delegate is asked about it
  BOOL _guessed;  // _credential was sent unasked, because this server took it before
  NSURLCredential *_credential, *_digest;
  NSURLProtectionSpace *_space;
  NSCachedURLResponse *_revalidating;
  NSHTTPURLResponse *_notModified;
}
@synthesize delegate = _delegate, taskDescription = _taskDescription, priority = _priority, earliestBeginDate = _earliestBeginDate,
            countOfBytesClientExpectsToSend = _clientSend, countOfBytesClientExpectsToReceive = _clientReceive,
            prefersIncrementalDelivery = _incremental;

- (instancetype)_initApxWithSession:(NSURLSession *)session request:(NSURLRequest *)request handler:(id)handler {
  if (!(self = [super init])) return nil;
  _session = session;
  _cond = [[NSCondition alloc] init];
  _suspends = 1;
  _state = NSURLSessionTaskStateSuspended;
  _original = [request copy];
  _handler = [handler copy];
  _priority = NSURLSessionTaskPriorityDefault;
  _clientSend = _clientReceive = NSURLSessionTransferSizeUnknown;
  _incremental = YES;
  _file = -1;
  _toFile = [self isKindOfClass:[NSURLSessionDownloadTask class]];
  _metrics = [NSURLSessionTaskMetrics new];
  _metrics->_all = [NSMutableArray array];
  _metrics->_created = [NSDate date];
  NSMutableURLRequest *r = [request mutableCopy];
  NSDictionary *extra = [session _apxConfig].HTTPAdditionalHeaders;
  for (id k in extra) {
    NSString *name = [k description];
    if (![r valueForHTTPHeaderField:name]) [r setValue:[extra[k] description] forHTTPHeaderField:name];
  }
  _current = [r copy];
  _expectSend = r.HTTPBodyStream ? [self _apxStreamLength] : (int64_t)r.HTTPBody.length;
  _progress = [NSProgress discreteProgressWithTotalUnitCount:-1];
  __weak NSURLSessionTask *weak = self;
  _progress.cancellationHandler = ^{ [weak cancel]; };
  return self;
}
- (instancetype)init {
  return [self _initApxWithSession:NSURLSession.sharedSession request:[NSURLRequest requestWithURL:(NSURL *_Nonnull)nil] handler:nil];
}
- (void)dealloc {
  if (_file >= 0) close(_file);
}
- (void)_apxSetUploadData:(NSData *)data file:(NSURL *)file streamed:(BOOL)streamed {
  _uploadData = [data copy];
  _uploadFile = file;
  _streamed = streamed;
  struct stat st;
  if (data) _expectSend = data.length;
  else if (file && !stat(file.fileSystemRepresentation, &st)) _expectSend = st.st_size;
  else if (streamed) _expectSend = [self _apxStreamLength];
}
// Only the request's own Content-Length tells what a stream has.
- (int64_t)_apxStreamLength {
  NSString *given = [_current valueForHTTPHeaderField:@"Content-Length"];
  return given.length ? given.longLongValue : NSURLSessionTransferSizeUnknown;
}
- (void)_apxSetResume:(NSDictionary *)info {
  NSString *path = info[@"NSURLSessionResumeInfoTempFileName"];
  if (![path isKindOfClass:[NSString class]]) return;
  path = [NSTemporaryDirectory() stringByAppendingPathComponent:path.lastPathComponent];
  struct stat st;
  int64_t bytes = [info[@"NSURLSessionResumeBytesReceived"] longLongValue];
  if (stat(path.fileSystemRepresentation, &st) || st.st_size < bytes || bytes <= 0) return;
  _resume = info;
  _path = path;
  _offset = bytes;
}

// ---- Properties ----
- (NSURLSessionTask *)_apxFace { return _become ?: self; }  // whom the delegates hear of
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)taskIdentifier { return _identifier; }
- (NSURLRequest *)originalRequest { return _original; }
#define LOCKED(type, name, value) \
  -(type)name {                   \
    [_cond lock];                 \
    type v = value;               \
    [_cond unlock];               \
    return v;                     \
  }
LOCKED(NSURLRequest *, currentRequest, _current)
LOCKED(NSURLResponse *, response, _response)
LOCKED(NSError *, error, _error)
LOCKED(NSURLSessionTaskState, state, _state)
LOCKED(int64_t, countOfBytesReceived, _reported)
LOCKED(int64_t, countOfBytesSent, _reportedSent)
LOCKED(int64_t, countOfBytesExpectedToSend, _expectSend)
LOCKED(int64_t, countOfBytesExpectedToReceive, _expectReceive)
- (NSProgress *)progress { return _progress; }
- (NSString *)description {
  NSString *kind = [self isKindOfClass:[NSURLSessionUploadTask class]] ? @"Upload" : _toFile ? @"Download" : @"Data";
  return [NSString stringWithFormat:@"Local%@Task <%p>.<%lu>", kind, (void *)_session, (unsigned long)_identifier];
}
- (void)_apxSetCurrent:(NSURLRequest *)r {
  [_cond lock];
  _current = [r copy];
  if (_become) _become->_current = _current;
  [_cond unlock];
}
// Nothing comes after the end, nor a pause after a cancel: the thread that reports one of them may be overtaken by that of the other.
- (void)setState:(NSURLSessionTaskState)state {
  NSURLSessionTask *face = self._apxFace;
  [self willChangeValueForKey:@"state"];
  if (face != self) [face willChangeValueForKey:@"state"];
  [_cond lock];
  if (_state == NSURLSessionTaskStateCompleted) state = _state;
  else if (state != NSURLSessionTaskStateCompleted)
    state = _cancelled ? NSURLSessionTaskStateCanceling : _suspends > 0 ? NSURLSessionTaskStateSuspended : NSURLSessionTaskStateRunning;
  _state = face->_state = state;
  [_cond unlock];
  if (face != self) [face didChangeValueForKey:@"state"];
  [self didChangeValueForKey:@"state"];
}

- (void)resume { [self _apxResume]; }
- (void)_apxResume {
  if (_engine) return [_engine resume];
  [_cond lock];
  BOOL running = !_done && !_cancelled && _suspends > 0 && --_suspends == 0, first = running && !_started;
  if (first) _started = YES;
  [_cond broadcast];
  [_cond unlock];
  if (running) [self setState:NSURLSessionTaskStateRunning];
  if (first) [_session _apxStart:self];
}
- (void)suspend {
  if (_engine) return [_engine suspend];
  [_cond lock];
  BOOL change = !_done && !_cancelled && _suspends++ == 0;
  [_cond unlock];
  if (change) [self setState:NSURLSessionTaskStateSuspended];
}
- (void)cancel {
  if (_engine) return [_engine cancel];
  [_cond lock];
  BOOL first = !_cancelled && !_done && !_committed, waiting = !_running;
  if (first) _cancelled = 1;
  [_cond broadcast];
  [_cond unlock];
  if (!first) return;
  [self setState:NSURLSessionTaskStateCanceling];
  if (waiting) [self _apxFinish:nil];
}

// ---- Talking to delegates ----
// On the delegate queue, once what this task put there before is over. The queue should be serial, but apps do give ones
// that are not, and UNDOCUMENTED: there too a task's calls come one at a time and in order, its end last.
- (void)_apxEnqueue:(dispatch_block_t)block {
  NSBlockOperation *call = [[NSBlockOperation alloc] init];
  __weak NSBlockOperation *own = call;
  [call addExecutionBlock:^{
    NSBlockOperation *me = own;
    for (NSOperation *o in me.dependencies) [me removeDependency:o];  // else a long transfer keeps all of them
    block();
  }];
  @synchronized(_cond) {
    NSOperation *before = _lastCall;
    if (before) [call addDependency:before];
    _lastCall = call;
  }
  [_session.delegateQueue addOperation:call];
}
- (id)_apxDelegateFor:(SEL)method {
  id d = self._apxFace.delegate;
  if ([d respondsToSelector:method]) return d;
  d = _session.delegate;
  return [d respondsToSelector:method] ? d : nil;
}
// Runs block on the delegate queue and waits until it called `done`. NO when the task was cancelled meanwhile.
- (BOOL)_apxAsk:(void (^)(dispatch_block_t done))block {
  __block BOOL answered = NO;
  NSCondition *cond = _cond;
  [self _apxEnqueue:^{
    if (self->_cancelled) return;  // nobody waits any more
    block(^{
      [cond lock];
      answered = YES;
      [cond broadcast];
      [cond unlock];
    });
  }];
  [cond lock];
  while (!answered && !_cancelled) [cond wait];
  [cond unlock];
  return !_cancelled;
}
- (BOOL)_apxGoOn {  // waits while suspended; NO when cancelled
  [_cond lock];
  while (_suspends > 0 && !_cancelled) [_cond wait];
  [_cond unlock];
  return !_cancelled;
}
- (void)_apxUpdateProgress {
  int64_t up = MAX(0, _expectSend), down = _expectReceive;
  if (down > 0) _progress.totalUnitCount = up + down;
  _progress.completedUnitCount = _sent + _received;
}

- (BOOL)_apxDeliverResponse:(NSURLResponse *)r {
  [self _apxGoOn];
  NSURLSessionTaskTransactionMetrics *m = _metrics->_all.lastObject;
  if (m) {
    m->_response = r;
    m->_firstByte = [NSDate date];
  }
  [_cond lock];
  _response = r;
  _expectReceive = r.expectedContentLength;
  if (_become) _become->_response = r;
  [_cond unlock];
  if (_toFile) return [self _apxOpenFile:r];
  _collect = _handler != nil;
  BOOL told = !_handler && [self isKindOfClass:[NSURLSessionDataTask class]];
  id d = told ? [self _apxDelegateFor:@selector(URLSession:dataTask:didReceiveResponse:completionHandler:)] : nil;
  if (!d) return YES;
  __block NSURLSessionResponseDisposition disposition = NSURLSessionResponseCancel;
  BOOL ok = [self _apxAsk:^(dispatch_block_t done) {
    [d URLSession:self->_session dataTask:(NSURLSessionDataTask *)self didReceiveResponse:r
        completionHandler:^(NSURLSessionResponseDisposition answer) {
          disposition = answer;
          done();
        }];
  }];
  if (!ok) return NO;
  switch (disposition) {
    case NSURLSessionResponseAllow: return YES;
    case NSURLSessionResponseBecomeDownload: return [self _apxBecomeDownload:r];
    case NSURLSessionResponseBecomeStream: APXGap(self, _cmd, "a data task becoming a stream task");  // fall through
    case NSURLSessionResponseCancel: break;
  }
  [self cancel];
  return NO;
}
- (BOOL)_apxBecomeDownload:(NSURLResponse *)r {
  NSURLSessionDownloadTask *t = [[NSURLSessionDownloadTask alloc] _initApxWithSession:_session request:_original handler:nil];
  [_session _apxAdopt:t];
  t->_engine = self;
  t->_started = t->_running = YES;
  t->_suspends = 0;
  t->_state = NSURLSessionTaskStateRunning;
  t->_response = r;
  t->_current = _current;
  t->_expectReceive = _expectReceive;
  t.delegate = self.delegate;
  _become = t;
  _toFile = YES;
  id d = [self _apxDelegateFor:@selector(URLSession:dataTask:didBecomeDownloadTask:)];
  [self _apxEnqueue:^{ [d URLSession:self->_session dataTask:(NSURLSessionDataTask *)self didBecomeDownloadTask:t]; }];
  return [self _apxOpenFile:r];
}
- (BOOL)_apxOpenFile:(NSURLResponse *)r {
  NSInteger status = [r isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)r).statusCode : 200;
  if (_file >= 0) close(_file);
  _file = -1;
  if (_offset && status == 206) {
    _file = open(_path.fileSystemRepresentation, O_WRONLY | O_CLOEXEC);
    if (_file >= 0 && (ftruncate(_file, _offset) || lseek(_file, _offset, SEEK_SET) != _offset)) close(_file), _file = -1;
  } else _offset = 0;
  if (_file < 0) {
    NSString *name = [NSString stringWithFormat:@"CFNetworkDownload_%@.tmp", [NSUUID.UUID.UUIDString substringToIndex:8]];
    _path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    _file = open(_path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (_file < 0) {
      _path = nil;
      _loadError = NSURLErrorCannotCreateFile;
      return NO;
    }
  }
  if (_offset) {
    int64_t at = _offset, total = _expectReceive < 0 ? -1 : _expectReceive + at;
    [_cond lock];
    _received = _reported = at;
    _expectReceive = total;
    [_cond unlock];
    id d = [self _apxDelegateFor:@selector(URLSession:downloadTask:didResumeAtOffset:expectedTotalBytes:)];
    if (d && !_handler) [self _apxEnqueue:^{
      [d URLSession:self->_session downloadTask:(NSURLSessionDownloadTask *)self._apxFace didResumeAtOffset:at expectedTotalBytes:total];
    }];
  }
  return YES;
}
- (BOOL)_apxDeliverData:(const uint8_t *)bytes length:(size_t)n {
  if (![self _apxGoOn]) return NO;
  if (!n) return YES;
  if (_toFile) {
    for (size_t done = 0; done < n;) {
      ssize_t w = write(_file, bytes + done, n - done);
      if (w < 0 && errno == EINTR) continue;
      if (w <= 0) {
        _loadError = NSURLErrorCannotWriteToFile;
        return NO;
      }
      done += w;
    }
  } else if (_collect || _cacheable) {
    if (!_collected) _collected = [NSMutableData data];
    [_collected appendBytes:bytes length:n];
    if (!_collect && _collected.length > MAX([_session _apxConfig].URLCache.memoryCapacity, [_session _apxConfig].URLCache.diskCapacity / 20)) {
      _cacheable = NO;
      _collected = nil;
    }
  }
  SEL method = _toFile ? @selector(URLSession:downloadTask:didWriteData:totalBytesWritten:totalBytesExpectedToWrite:)
                       : @selector(URLSession:dataTask:didReceiveData:);
  id d = _handler ? nil : [self _apxDelegateFor:method];
  [_cond lock];
  _received += n;
  if (d && !_toFile) {
    if (!_pending) _pending = [NSMutableData data];
    [_pending appendBytes:bytes length:n];
  }
  BOOL queue = d && !_reportQueued;
  if (queue) _reportQueued = YES;
  int64_t all = _received;
  [_cond unlock];
  if (!d) [self _apxShowReceived:all];
  [self _apxUpdateProgress];
  // What arrives before the delegate gets to it is handed over in one piece.
  if (queue) [self _apxEnqueue:^{ [self _apxReport:d]; }];
  return YES;
}
- (void)_apxShowReceived:(int64_t)count {
  NSURLSessionTask *face = self._apxFace;
  [face willChangeValueForKey:@"countOfBytesReceived"];
  [_cond lock];
  _reported = face->_reported = count;
  [_cond unlock];
  [face didChangeValueForKey:@"countOfBytesReceived"];
}
- (void)_apxShowSent:(int64_t)count {
  [self willChangeValueForKey:@"countOfBytesSent"];
  [_cond lock];
  _reportedSent = count;
  [_cond unlock];
  [self didChangeValueForKey:@"countOfBytesSent"];
}
- (void)_apxReport:(id)d {
  [_cond lock];
  _reportQueued = NO;
  NSData *data = _pending;
  _pending = nil;
  int64_t written = _received - _reported, total = _received, expected = _expectReceive;
  BOOL gone = _cancelled != 0;
  [_cond unlock];
  if (gone) return;
  [self _apxShowReceived:total];
  if (_toFile)
    [d URLSession:_session downloadTask:(NSURLSessionDownloadTask *)self._apxFace didWriteData:written totalBytesWritten:total
        totalBytesExpectedToWrite:expected];
  else if (data) [d URLSession:_session dataTask:(NSURLSessionDataTask *)self didReceiveData:data];
}
- (int)_apxDidSend:(int64_t)sent total:(int64_t)total {
  id d = [self _apxDelegateFor:@selector(URLSession:task:didSendBodyData:totalBytesSent:totalBytesExpectedToSend:)];
  [_cond lock];
  _sent = sent;
  BOOL queue = d && !_sentQueued;
  if (queue) _sentQueued = YES;
  [_cond unlock];
  if (!d) [self _apxShowSent:sent];
  [self _apxUpdateProgress];
  if (queue) [self _apxEnqueue:^{
    [self->_cond lock];
    self->_sentQueued = NO;
    int64_t now = self->_sent, piece = now - self->_reportedSent;
    [self->_cond unlock];
    [self _apxShowSent:now];
    if (piece > 0) [d URLSession:self->_session task:self didSendBodyData:piece totalBytesSent:now totalBytesExpectedToSend:total];
  }];
  return ![self _apxGoOn];
}

// ---- The end ----
- (NSData *)_apxResumeData {
  NSHTTPURLResponse *r = (NSHTTPURLResponse *)_response;
  if (!_toFile || !_path || !_received || ![r isKindOfClass:[NSHTTPURLResponse class]]) return nil;
  if (![_current.HTTPMethod isEqualToString:@"GET"] || (r.statusCode != 200 && r.statusCode != 206)) return nil;
  NSString *tag = [r valueForHTTPHeaderField:@"ETag"], *date = [r valueForHTTPHeaderField:@"Last-Modified"];
  if ((!tag || [tag hasPrefix:@"W/"]) && !date) return nil;
  if ([[r valueForHTTPHeaderField:@"Accept-Ranges"] isEqualToString:@"none"] || [r valueForHTTPHeaderField:@"Content-Encoding"]) return nil;
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  info[@"NSURLSessionResumeInfoVersion"] = @2;
  info[@"NSURLSessionDownloadURL"] = _current.URL.absoluteString;
  info[@"NSURLSessionResumeBytesReceived"] = @(_received);
  info[@"NSURLSessionResumeInfoTempFileName"] = _path.lastPathComponent;
  info[@"NSURLSessionResumeEntityTag"] = [tag hasPrefix:@"W/"] ? nil : tag;
  info[@"NSURLSessionResumeServerDownloadDate"] = date;
  NSMutableDictionary *headers = [_original.allHTTPHeaderFields mutableCopy];
  if (headers.count) info[@"NSURLSessionResumeHeaders"] = headers;
  return [NSPropertyListSerialization dataWithPropertyList:info format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}
- (NSError *)_apxErrorFor:(NSError *)error resumeData:(NSData *)resume {
  if (!error || ![error.domain isEqualToString:NSURLErrorDomain]) return error;
  NSMutableDictionary *info = [error.userInfo mutableCopy];
  NSString *name = self._apxFace.description;
  info[@"_NSURLErrorFailingURLSessionTaskErrorKey"] = name;
  info[@"_NSURLErrorRelatedURLSessionTaskErrorKey"] = @[name];
  info[NSURLSessionDownloadTaskResumeData] = resume;
  return [NSError errorWithDomain:error.domain code:error.code userInfo:info];
}
- (void)_apxFinish:(NSError *)error {
  [_cond lock];
  BOOL done = _done;
  _done = YES;
  [_cond unlock];
  if (done) return;
  [_session _apxConnectionFreed:self];
  if (_cancelled) error = APXURLError(NSURLErrorCancelled, _current.URL);
  if (_file >= 0) close(_file);
  _file = -1;
  NSData *resume = error ? [self _apxResumeData] : nil;
  if (error && !resume && _path) unlink(_path.fileSystemRepresentation);
  error = [self _apxErrorFor:error resumeData:resume];
  if (!error && _progress.totalUnitCount <= 0) _progress.totalUnitCount = _progress.completedUnitCount = MAX(1, _sent + _received);
  if (_metrics->_all.lastObject) {
    _metrics->_all.lastObject->_end = [NSDate date];
    _metrics->_all.lastObject->_sent = _sent;
    _metrics->_all.lastObject->_received = _received;
  }
  NSURLSessionTask *face = self._apxFace;
  [_cond lock];
  _error = face->_error = error;
  [_cond unlock];
  NSURLSession *session = _session;
  void (^resumeHandler)(NSData *) = _resumeHandler;
  id handler = _handler;
  NSData *data = _collected ?: [NSData data];
  NSURL *file = _path && !error ? [NSURL fileURLWithPath:_path isDirectory:NO] : nil;
  if (resumeHandler) [self _apxEnqueue:^{ resumeHandler(resume); }];
  if (_toFile && !handler && file) {
    id d = [self _apxDelegateFor:@selector(URLSession:downloadTask:didFinishDownloadingToURL:)];
    [self _apxEnqueue:^{
      [d URLSession:session downloadTask:(NSURLSessionDownloadTask *)face didFinishDownloadingToURL:file];
      unlink(file.fileSystemRepresentation);  // unless the delegate moved it
    }];
  }
  id measured = [self _apxDelegateFor:@selector(URLSession:task:didFinishCollectingMetrics:)];
  if (measured) [self _apxEnqueue:^{ [measured URLSession:session task:face didFinishCollectingMetrics:self->_metrics]; }];
  id completed = handler ? nil : [self _apxDelegateFor:@selector(URLSession:task:didCompleteWithError:)];
  NSURLResponse *response = _response;
  [self _apxEnqueue:^{
    // Completed means that the delegate hears nothing more but this end: what waits in the queue, the last progress too, comes before.
    [self setState:NSURLSessionTaskStateCompleted];
    // Off the session's list first: a handler that counts the tasks, itself or on another thread, does not find this one.
    [session _apxTasksFinish:@[ face, self ]];
    if (handler && self->_toFile) {
      ((APXDownloadTaskCompletion)handler)(file, response, error);
      if (file) unlink(file.fileSystemRepresentation);
    } else if (handler) ((APXDataTaskCompletion)handler)(error ? nil : data, response, error);
    else [completed URLSession:session task:face didCompleteWithError:error];
    self->_handler = nil;
    self->_resumeHandler = nil;
    [session _apxTaskEnded];
  }];
}
- (void)_apxStoreInCache {
  if (!_cacheable || !_collected) return;
  NSURLCache *cache = [_session _apxConfig].URLCache;
  __block NSCachedURLResponse *c = [[NSCachedURLResponse alloc] initWithResponse:_response data:_collected];
  id d = _handler ? nil : [self _apxDelegateFor:@selector(URLSession:dataTask:willCacheResponse:completionHandler:)];
  if (d && ![self _apxAsk:^(dispatch_block_t done) {
        [d URLSession:self->_session dataTask:(NSURLSessionDataTask *)self willCacheResponse:c completionHandler:^(NSCachedURLResponse *answer) {
          c = answer;
          done();
        }];
      }]) return;
  if (c) [cache storeCachedResponse:c forRequest:_current];
}

// ---- Loading ----
- (BOOL)_apxBegins {
  [_cond lock];
  BOOL done = _done;
  _running = YES;
  [_cond unlock];
  if (done) [_session _apxConnectionFreed:self];
  return !done;
}
- (BOOL)_apxCommits {
  [_cond lock];
  _committed = !_cancelled;
  [_cond unlock];
  return _committed;
}
- (void)_apxRun {
  [_cond lock];
  BOOL done = _done;
  _running = YES;
  [_cond unlock];
  NSError *error = done ? nil : [self load];
  // Also when it was cancelled while it was being resumed, which took the place after the end.
  [_session _apxConnectionFreed:self];
  if (done) return;
  if (!error) [self _apxStoreInCache];  // this may wait for the delegate, so the end is not yet: a cancel has to count
  [self _apxFinish:error];
}
- (NSError *)load {
  if (_earliestBeginDate && [self _apxIsBackground]) {
    [_cond lock];
    // By the app's date, which may stand still or be set meanwhile.
    for (double left; !_cancelled && (left = _earliestBeginDate.timeIntervalSinceNow) > 0;) [_cond waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:MIN(left, 0.5)]];
    [_cond unlock];
  }
  for (int redirects = 0;; redirects++) {
    NSURLRequest *request = _current;
    if (redirects > MaxRedirects) return APXURLError(NSURLErrorHTTPTooManyRedirects, request.URL);
    if (!request.URL.scheme) return APXURLError(NSURLErrorUnsupportedURL, request.URL);
    Class cls = [_session _apxProtocolClassForTask:self];
    if (!cls) return APXURLError(NSURLErrorUnsupportedURL, request.URL);
    NSURLSessionTaskTransactionMetrics *m = [NSURLSessionTaskTransactionMetrics new];
    m->_request = request;
    m->_start = [NSDate date];
    if (_metrics->_all.lastObject) _metrics->_all.lastObject->_end = m->_start;
    [_metrics->_all addObject:m];
    _next = nil;
    _loadError = 0;
    NSUInteger builtin = [APXBuiltinProtocols() indexOfObjectIdenticalTo:cls];
    NSError *error = builtin == 0 ? [self _apxLoadHTTP:request] : builtin == 1 ? [self _apxLoadDataURL:request.URL] : builtin == 2
        ? [self _apxLoadFile:request.URL] : builtin == 3 ? [self _apxLoadAbout:request.URL] : [self _apxLoadWithProtocol:cls];
    if (_cancelled) return APXURLError(NSURLErrorCancelled, request.URL);
    if (_loadError) return APXURLError(_loadError, request.URL);
    if (error || !_next) return error;
    if (![self _apxMayFollow:_next.URL from:builtin == NSNotFound ? request.URL : nil])
      return APXURLError(NSURLErrorUnsupportedURL, _next.URL);
    [self _apxSetCurrent:_next];
  }
}
// Where a redirection may lead. A server sends an app to other web addresses only: files, data: and the like are the
// app's own to open. An app's protocol (`own` is the address it was loading) may also use its own scheme and those of
// the app's other protocols; when it passes on what a server said, a file must not come of that either.
- (BOOL)_apxMayFollow:(NSURL *)to from:(NSURL *)own {
  NSString *scheme = to.scheme.lowercaseString;
  if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) return YES;
  if (!own || !scheme) return NO;
  if ([scheme isEqualToString:own.scheme.lowercaseString]) return YES;
  for (Class c in APXBuiltinProtocols()) if ([c canInitWithRequest:[NSURLRequest requestWithURL:to]]) return NO;
  return YES;  // nobody loads what no protocol knows
}
- (BOOL)_apxIsBackground { return [_session _apxConfig].identifier != nil; }

- (NSError *)_apxLoadFile:(NSURL *)url {
  NSString *path = url.path;
  struct stat st;
  int fd = path.length ? open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC) : -1;
  if (fd < 0 || fstat(fd, &st)) {
    NSInteger code = path.length && errno == EACCES ? NSURLErrorNoPermissionsToReadFile : NSURLErrorFileDoesNotExist;
    if (fd >= 0) close(fd);
    return APXURLError(code, url);
  }
  if (S_ISDIR(st.st_mode)) {
    close(fd);
    return APXURLError(NSURLErrorFileIsDirectory, url);
  }
  NSURLResponse *r = [[NSURLResponse alloc] initWithURL:url MIMEType:mimeOf(path.pathExtension) expectedContentLength:st.st_size textEncodingName:nil];
  uint8_t *buffer = malloc(1 << 16);
  BOOL ok = [self _apxDeliverResponse:r];
  ssize_t n = 0;
  while (ok && (n = read(fd, buffer, 1 << 16)) > 0) ok = [self _apxDeliverData:buffer length:n];
  free(buffer);
  close(fd);
  return ok && n < 0 ? APXURLError(NSURLErrorCannotOpenFile, url) : nil;
}
- (NSError *)_apxLoadDataURL:(NSURL *)url {  // RFC 2397
  NSString *text = url.absoluteString;
  NSRange comma = [text rangeOfString:@","];
  if (!comma.length) return APXURLError(NSURLErrorBadURL, url);
  NSArray<NSString *> *head = [[text substringWithRange:NSMakeRange(5, comma.location - 5)] componentsSeparatedByString:@";"];
  BOOL base64 = head.count > 1 && [head.lastObject caseInsensitiveCompare:@"base64"] == NSOrderedSame;
  NSString *charset = nil;
  for (NSString *part in head) if ([part.lowercaseString hasPrefix:@"charset="]) charset = [part substringFromIndex:8];
  APXBytes b = {0};
  for (const char *s = [text substringFromIndex:NSMaxRange(comma)].UTF8String; s && *s && *s != '#'; s++) {
    unsigned v;
    if (*s == '%' && isxdigit((uint8_t)s[1]) && isxdigit((uint8_t)s[2]) && sscanf(s + 1, "%2x", &v) == 1) APXBytesByte(&b, v), s += 2;
    else APXBytesByte(&b, *s);
  }
  NSData *data = APXBytesData(&b);
  if (base64) data = [[NSData alloc] initWithBase64EncodedData:data options:NSDataBase64DecodingIgnoreUnknownCharacters];
  if (!data) return APXURLError(NSURLErrorCannotDecodeRawData, url);
  NSString *mime = [head[0] containsString:@"/"] ? head[0].lowercaseString : @"text/plain";
  NSURLResponse *r = [[NSURLResponse alloc] initWithURL:url MIMEType:mime expectedContentLength:data.length
                                       textEncodingName:charset.lowercaseString ?: (head[0].length ? nil : @"us-ascii")];
  if ([self _apxDeliverResponse:r]) [self _apxDeliverData:data.bytes length:data.length];
  return nil;
}
- (NSError *)_apxLoadAbout:(NSURL *)url {
  [self _apxDeliverResponse:[[NSURLResponse alloc] initWithURL:url MIMEType:@"text/html" expectedContentLength:0 textEncodingName:@"utf-8"]];
  return nil;
}

- (double)_apxTimeoutFor:(NSURLRequest *)r { return [r _apxTimeoutWasSet] ? r.timeoutInterval : [_session _apxConfig].timeoutIntervalForRequest; }

- (NSError *)_apxLoadWithProtocol:(Class)cls {
  [self _apxSetCurrent:[cls canonicalRequestForRequest:_current]];
  NSURL *url = _current.URL;
  __APXProtocolClient *client = [__APXProtocolClient new];
  client->_cond = _cond;
  client->_events = [NSMutableArray array];
  NSCachedURLResponse *cached = [[_session _apxConfig].URLCache cachedResponseForRequest:_current];
  __block NSURLProtocol *loader = nil;
  [__APXProtocolThread perform:^{
    loader = [[cls alloc] initWithTask:self cachedResponse:cached client:client];
    [loader startLoading];
  }];
  NSError *error = nil;
  double timeout = [self _apxTimeoutFor:_current];
  for (BOOL ended = NO; !ended;) {
    double limit = apx_now() + (timeout > 0 ? timeout : 60), left;
    [_cond lock];
    while (!client->_events.count && !_cancelled && (left = limit - apx_now()) > 0) [_cond waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:left]];
    __APXProtocolEvent *e = client->_events.firstObject;
    if (e) [client->_events removeObjectAtIndex:0];
    [_cond unlock];
    if (_cancelled) break;
    if (!e) {
      error = APXURLError(NSURLErrorTimedOut, url);
      break;
    }
    switch (e->_kind) {
      case EventResponse:
        _cacheable = e->_cacheable && !_toFile && [e->_value isKindOfClass:[NSHTTPURLResponse class]] && APXMayCache(_current, e->_value);
        ended = ![self _apxDeliverResponse:e->_value];
        break;
      case EventData: ended = ![self _apxDeliverData:[e->_value bytes] length:[e->_value length]]; break;
      case EventCacheValid: {
        NSCachedURLResponse *c = e->_value;
        ended = ![self _apxDeliverResponse:c.response] || ![self _apxDeliverData:c.data.bytes length:c.data.length];
        break;
      }
      case EventFinish: ended = YES; break;
      case EventFail:
        error = e->_value ?: APXURLError(NSURLErrorUnknown, url);
        ended = YES;
        break;
      case EventRedirect:
        _next = [self _apxAllowed:e->_value after:e->_other];
        if (_next) ended = YES;
        else if (!_cancelled) ended = ![self _apxDeliverResponse:e->_other];
        break;
      case EventChallenge: [self _apxPass:e->_value]; break;
    }
  }
  [_cond lock];
  client->_events = nil;
  [_cond unlock];
  [__APXProtocolThread perform:^{ [loader stopLoading]; }];
  return error;
}
- (void)_apxPass:(NSURLAuthenticationChallenge *)c {
  __block NSURLSessionAuthChallengeDisposition answer = NSURLSessionAuthChallengePerformDefaultHandling;
  __block NSURLCredential *credential = nil;
  if (![self _apxAnswer:c into:&answer credential:&credential]) return;
  id<NSURLAuthenticationChallengeSender> sender = c.sender;
  [__APXProtocolThread perform:^{
    if (answer == NSURLSessionAuthChallengeUseCredential && credential) [sender useCredential:credential forAuthenticationChallenge:c];
    else if (answer == NSURLSessionAuthChallengeCancelAuthenticationChallenge) [sender cancelAuthenticationChallenge:c];
    else if (answer == NSURLSessionAuthChallengePerformDefaultHandling &&
             [sender respondsToSelector:@selector(performDefaultHandlingForAuthenticationChallenge:)])
      [sender performDefaultHandlingForAuthenticationChallenge:c];
    else [sender continueWithoutCredentialForAuthenticationChallenge:c];
  }];
}

// The request to go on with after a redirection, or nil when the delegate keeps the response.
- (NSURLRequest *)_apxAllowed:(NSURLRequest *)proposed after:(NSURLResponse *)response {
  id d = [self _apxDelegateFor:@selector(URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:)];
  if (!d || [self _apxIsBackground]) return proposed;
  __block NSURLRequest *chosen = nil;
  BOOL ok = [self _apxAsk:^(dispatch_block_t done) {
    [d URLSession:self->_session task:self willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:proposed
        completionHandler:^(NSURLRequest *answer) {
          chosen = [answer copy];
          done();
        }];
  }];
  return ok ? chosen : nil;
}

// ---- HTTP ----
static int64_t on_read(void *ctx, uint8_t *to, size_t max) {
  @autoreleasepool {
    NSURLSessionTask *t = (__bridge NSURLSessionTask *)ctx;
    return [t _apxGoOn] ? [t->_bodyStream read:to maxLength:max] : -1;
  }
}
static int on_sent(void *ctx, int64_t sent, int64_t total) {
  @autoreleasepool { return [(__bridge NSURLSessionTask *)ctx _apxDidSend:sent total:total]; }
}
static int on_trust(void *ctx, const char *const *pem, int count) {
  @autoreleasepool { return [(__bridge NSURLSessionTask *)ctx _apxGotCertificates:pem count:count]; }
}
static int on_identity(void *ctx, const uint8_t *const *names, const size_t *lengths, int count, ApxIdentity *own) {
  @autoreleasepool {
    NSMutableArray *all = [NSMutableArray array];
    for (int i = 0; i < count; i++) [all addObject:[NSData dataWithBytes:names[i] length:lengths[i]]];
    return [(__bridge NSURLSessionTask *)ctx _apxIdentityFor:all into:own];
  }
}
static int on_response(void *ctx, int status, const char *headers) {
  @autoreleasepool { return [(__bridge NSURLSessionTask *)ctx _apxGotStatus:status headers:headers]; }
}
static int on_data(void *ctx, const uint8_t *bytes, size_t n) {
  @autoreleasepool {
    NSURLSessionTask *t = (__bridge NSURLSessionTask *)ctx;
    if (t->_discard) return (t->_discarded += n) > MaxDiscarded;  // a short body is read so that the connection is kept
    return ![t _apxDeliverData:bytes length:n];
  }
}

static NSString *originOf(NSURL *u) {
  return [NSString stringWithFormat:@"%@://%@:%@", u.scheme.lowercaseString, u.host.lowercaseString, u.port ?: @0];
}
- (NSInteger)_apxPortOf:(NSURL *)u { return u.port ? u.port.integerValue : [u.scheme caseInsensitiveCompare:@"https"] ? 80 : 443; }

// The body for one more attempt: into *q as bytes, or *s as a stream. An error when there is none to send again.
- (NSError *)_apxBody:(NSURLRequest *)request into:(ApxHttpRequest *)q stream:(ApxHttpStream *)s {
  NSData *data = _dropBody ? nil : _uploadData ?: request.HTTPBody;
  _bodyStream = nil;
  if (data) {
    q->body = data.length ? data.bytes : (const uint8_t *)"";
    q->body_len = data.length;
    return nil;
  }
  if (_dropBody) return nil;
  int64_t length = -1;
  if (_uploadFile) {
    struct stat st;
    if (stat(_uploadFile.fileSystemRepresentation, &st)) return APXURLError(NSURLErrorFileDoesNotExist, _uploadFile);
    length = st.st_size;
    _bodyStream = [NSInputStream inputStreamWithURL:_uploadFile];
  } else if (_streamed || request.HTTPBodyStream) {
    if (!_streamUsed) _bodyStream = request.HTTPBodyStream;
    _streamUsed = YES;
    id d = _bodyStream ? nil : [self _apxDelegateFor:@selector(URLSession:task:needNewBodyStream:)];
    __block NSInputStream *stream = nil;
    if (d && ![self _apxAsk:^(dispatch_block_t done) {
          [d URLSession:self->_session task:self needNewBodyStream:^(NSInputStream *answer) {
            stream = answer;
            done();
          }];
        }]) return nil;
    if (!_bodyStream) _bodyStream = stream;
    if (!_bodyStream) return APXURLError(NSURLErrorRequestBodyStreamExhausted, request.URL);
    NSString *given = [request valueForHTTPHeaderField:@"Content-Length"];
    if (given.length) length = given.longLongValue;
  } else return nil;
  if (_bodyStream.streamStatus == NSStreamStatusNotOpen) [_bodyStream open];
  s->read = on_read;
  s->read_len = length;
  return nil;
}

- (NSMutableDictionary<NSString *, NSString *> *)_apxHeadersFor:(NSURLRequest *)request hasBody:(BOOL)hasBody {
  NSURLSessionConfiguration *config = [_session _apxConfig];
  NSMutableURLRequest *r = [request mutableCopy];
  if (![r valueForHTTPHeaderField:@"Accept"]) [r setValue:@"*/*" forHTTPHeaderField:@"Accept"];
  if (![r valueForHTTPHeaderField:@"User-Agent"]) [r setValue:userAgent() forHTTPHeaderField:@"User-Agent"];
  if (![r valueForHTTPHeaderField:@"Accept-Language"]) [r setValue:acceptLanguage() forHTTPHeaderField:@"Accept-Language"];
  if (hasBody && ![r valueForHTTPHeaderField:@"Content-Type"])
    [r setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
  if (request.HTTPShouldHandleCookies && config.HTTPShouldSetCookies) {
    NSString *cookies = [NSHTTPCookie requestHeaderFieldsWithCookies:[config.HTTPCookieStorage cookiesForURL:request.URL] ?: @[]][@"Cookie"];
    if (cookies) [r setValue:cookies forHTTPHeaderField:@"Cookie"];
  }
  if (_credential && [_space.authenticationMethod isEqualToString:NSURLAuthenticationMethodHTTPBasic]) {
    NSURLAuthenticationChallenge *c = [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:_space proposedCredential:nil
        previousFailureCount:0 failureResponse:nil error:nil sender:nil];
    [r setValue:[c _apxAuthorizationWith:_credential] forHTTPHeaderField:@"Authorization"];
  }
  if (_offset) {
    [r setValue:[NSString stringWithFormat:@"bytes=%lld-", (long long)_offset] forHTTPHeaderField:@"Range"];
    NSString *same = _resume[@"NSURLSessionResumeEntityTag"] ?: _resume[@"NSURLSessionResumeServerDownloadDate"];
    if ([same isKindOfClass:[NSString class]]) [r setValue:same forHTTPHeaderField:@"If-Range"];
  }
  if (_revalidating) {
    NSDictionary *had = ((NSHTTPURLResponse *)_revalidating.response).allHeaderFields;
    if (had[@"ETag"]) [r setValue:had[@"ETag"] forHTTPHeaderField:@"If-None-Match"];
    if (had[@"Last-Modified"]) [r setValue:had[@"Last-Modified"] forHTTPHeaderField:@"If-Modified-Since"];
  }
  return [r.allHTTPHeaderFields mutableCopy];
}

- (NSCachedURLResponse *)_apxCachedFor:(NSURLRequest *)request usable:(BOOL *)usable only:(BOOL *)only {
  NSURLRequestCachePolicy policy = request.cachePolicy;
  if (policy == NSURLRequestUseProtocolCachePolicy) policy = [_session _apxConfig].requestCachePolicy;
  *only = policy == NSURLRequestReturnCacheDataDontLoad;
  if (_toFile || policy == NSURLRequestReloadIgnoringLocalCacheData || policy == NSURLRequestReloadIgnoringLocalAndRemoteCacheData) return nil;
  for (NSString *own in @[@"If-None-Match", @"If-Modified-Since", @"If-Match", @"If-Range", @"Range"])
    if ([request valueForHTTPHeaderField:own]) return nil;
  NSCachedURLResponse *c = [[_session _apxConfig].URLCache cachedResponseForRequest:request];
  *usable = c && (policy == NSURLRequestReturnCacheDataElseLoad || *only ||
                  (policy == NSURLRequestUseProtocolCachePolicy && APXCacheFreshness(c, request) == APXFresh));
  return c;
}
- (void)_apxDeliverCached:(NSCachedURLResponse *)c {
  _metrics->_all.lastObject->_fromCache = YES;
  _cacheable = NO;
  if ([self _apxDeliverResponse:c.response]) [self _apxDeliverData:c.data.bytes length:c.data.length];
}

- (int)_apxTransfer:(const ApxHttpRequest *)q stream:(const ApxHttpStream *)s cancelled:(volatile int *)cancelled text:(char *)text capacity:(size_t)cap {
  return apx_http_stream(q, s, cancelled, text, cap);
}
- (BOOL)_apxWasCancelled { return _cancelled; }
- (NSError *)_apxLoadHTTP:(NSURLRequest *)request {
  NSURL *url = request.URL;
  NSURLSessionConfiguration *config = [_session _apxConfig];
  BOOL secure = [url.scheme caseInsensitiveCompare:@"https"] == NSOrderedSame, usable = NO, only = NO;
  BOOL web = [NSURLProtocol propertyForKey:APXWebContent inRequest:request] != nil;
  if (!url.host.length) return APXURLError(NSURLErrorBadURL, url);
  if (!secure && !mayLoadInsecurely(url, web)) {
    NSLog(@"App Transport Security has blocked a cleartext HTTP connection to %@ since it is insecure. Use HTTPS instead or add this "
          @"domain to Exception Domains in your Info.plist.", url.host);
    return APXURLError(NSURLErrorAppTransportSecurityRequiresSecureConnection, url);
  }
  if ([request.HTTPMethod isEqualToString:@"GET"] && !_dropBody && (_uploadData.length || _uploadFile || request.HTTPBody.length))
    return APXURLError(NSURLErrorDataLengthExceedsMaximum, url);
  NSCachedURLResponse *cached = [self _apxCachedFor:request usable:&usable only:&only];
  if (usable) {
    [self _apxDeliverCached:cached];
    return nil;
  }
  if (only) return APXURLError(NSURLErrorResourceUnavailable, url);
  NSDictionary *had = [cached.response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)cached.response).allHeaderFields : nil;
  _revalidating = had[@"ETag"] || had[@"Last-Modified"] ? cached : nil;
  // An Authorization header of the app's own goes out as it is.
  _credential = [request valueForHTTPHeaderField:@"Authorization"] ? nil : [_session _apxCredentialForOrigin:originOf(url)];
  _space = _credential ? [[NSURLProtectionSpace alloc] initWithHost:url.host port:[self _apxPortOf:url] protocol:url.scheme realm:nil
                                               authenticationMethod:NSURLAuthenticationMethodHTTPBasic] : nil;
  _digest = nil;
  _failures = 0;
  _guessed = _credential != nil;

  for (;;) {
    ApxHttpRequest q = {.method = request.HTTPMethod.UTF8String, .timeout = [self _apxTimeoutFor:request]};
    ApxHttpStream s = {.ctx = (__bridge void *)self, .read_len = -1, .sent = on_sent, .response = on_response, .data = on_data};
    s.resource_timeout = config.timeoutIntervalForResource;
    NSError *error = [self _apxBody:request into:&q stream:&s];
    if (error || _cancelled) return error;
    BOOL hasBody = q.body || s.read;
    // Without a body, these still say that there is none.
    if (!hasBody && [@[@"POST", @"PUT", @"PATCH"] containsObject:request.HTTPMethod]) q.body = (const uint8_t *)"";
    NSString *address = [url.absoluteString componentsSeparatedByString:@"#"].firstObject;
    q.url = address.UTF8String;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSDictionary *headers = [self _apxHeadersFor:request hasBody:hasBody];
    NSCharacterSet *breaks = [NSCharacterSet characterSetWithCharactersInString:@"\r\n"];
    for (NSString *k in headers) {
      NSString *line = [NSString stringWithFormat:@"%@: %@", k, headers[k]];
      if (![line rangeOfCharacterFromSet:breaks].length) [lines addObject:line];  // else it would become several headers
    }
    const char *list[lines.count + 1];
    for (NSUInteger i = 0; i < lines.count; i++) list[i] = lines[i].UTF8String;
    list[lines.count] = NULL;
    q.headers = list;
    id asked = secure ? [self _apxTrustDelegate] : nil;
    if (asked && (s.connections = [_session _apxConnections])) {
      s.trust = on_trust;
      s.identity = on_identity;
      if (asked != _session.delegate) s.connections = [_session _apxConnectionsOf:asked];
    }
    NSString *user = _digest.user, *password = _digest.password, *proxy = nil;
    s.user = user.UTF8String;
    s.password = password.UTF8String;
    NSDictionary *proxies = config.connectionProxyDictionary;
    NSString *prefix = secure ? @"HTTPS" : @"HTTP", *host = proxies[[prefix stringByAppendingString:@"Proxy"]];
    if (host && [proxies[[prefix stringByAppendingString:@"Enable"]] ?: @(secure) boolValue])
      proxy = [NSString stringWithFormat:@"%@:%@", host, proxies[[prefix stringByAppendingString:@"Port"]] ?: @80];
    s.proxy = proxy.UTF8String;

    _retry = _discard = NO;
    _discarded = 0;
    _notModified = nil;
    if (_sent) {
      [_cond lock];
      _sent = _reportedSent = 0;
      [_cond unlock];
    }
    char text[256];
    int code = [self _apxTransfer:&q stream:&s cancelled:&_cancelled text:text capacity:sizeof text];
    BOOL own = s.trust && code < NSURLErrorSecureConnectionFailed && code >= NSURLErrorServerCertificateNotYetValid;
    if (own && !mayLoadInsecurely(url, web)) {
      NSLog(@"App Transport Security does not let the app itself accept the certificate of %@: that takes an exception in Info.plist.", url.host);
    } else if (own && !_cancelled) {
      // A certificate that the system does not trust. Nothing has been sent, and the delegate may accept it.
      _untrusted = code;
      s.unverified = 1;
      s.connections = [_session _apxConnectionsOf:asked];
      code = [self _apxTransfer:&q stream:&s cancelled:&_cancelled text:NULL capacity:0];
      if (_loadError == _untrusted) {
        code = (int)_loadError;
        _loadError = 0;
      }
      _untrusted = 0;
    }
    if (_bodyStream) [_bodyStream close];
    if (_cancelled || _loadError) return nil;
    if (_retry) continue;
    if (_next) return nil;
    if (_notModified) {
      [self _apxServeRevalidated];
      return nil;
    }
    if (!code) return nil;
    if (code == NSURLErrorNotConnectedToInternet && config.waitsForConnectivity) {
      if (![self _apxWaitForConnectivity]) return _cancelled ? nil : APXURLError(NSURLErrorTimedOut, url);
      continue;
    }
    if (code <= -1200 && code >= -1204)
      NSLog(@"%@: %s. A certificate authority of your own goes in with --ios-ca-cert.", url.host, text);
    return APXURLError(code, url);
  }
}
- (BOOL)_apxWaitForConnectivity {
  id d = [self _apxDelegateFor:@selector(URLSession:taskIsWaitingForConnectivity:)];
  if (d) [self _apxEnqueue:^{ [d URLSession:self->_session taskIsWaitingForConnectivity:self]; }];
  double limit = apx_now() + [_session _apxConfig].timeoutIntervalForResource;
  BOOL offline = YES;
  [_cond lock];
  while (offline && !_cancelled && apx_now() < limit) {
    [_cond waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
    const char *v = apx_param("noNetwork");
    offline = v && *v == '1';
  }
  [_cond unlock];
  return !offline && !_cancelled;
}
- (void)_apxServeRevalidated {
  NSHTTPURLResponse *old = (NSHTTPURLResponse *)_revalidating.response;
  NSMutableDictionary *fields = [old.allHeaderFields mutableCopy];
  for (NSString *k in _notModified.allHeaderFields) {
    if ([k caseInsensitiveCompare:@"Content-Length"] == NSOrderedSame) continue;
    for (NSString *mine in fields.allKeys) if ([mine caseInsensitiveCompare:k] == NSOrderedSame) [fields removeObjectForKey:mine];
    fields[k] = _notModified.allHeaderFields[k];
  }
  NSHTTPURLResponse *r = [[NSHTTPURLResponse alloc] initWithURL:old.URL statusCode:old.statusCode HTTPVersion:nil headerFields:fields];
  NSCachedURLResponse *c = [[NSCachedURLResponse alloc] initWithResponse:r data:_revalidating.data userInfo:_revalidating.userInfo
                                                           storagePolicy:_revalidating.storagePolicy];
  [[_session _apxConfig].URLCache storeCachedResponse:c forRequest:_current];
  [self _apxDeliverCached:c];
}

- (int)_apxGotStatus:(int)status headers:(const char *)headers {
  NSURL *url = _current.URL;
  NSURLSessionConfiguration *config = [_session _apxConfig];
  NSHTTPURLResponse *r = [NSHTTPURLResponse _apxResponseWithURL:url status:status lines:headers];
  if (_current.HTTPShouldHandleCookies && config.HTTPShouldSetCookies && config.HTTPCookieAcceptPolicy != NSHTTPCookieAcceptPolicyNever) {
    NSArray *cookies = [NSHTTPCookie cookiesWithResponseHeaderFields:r.allHeaderFields forURL:url];
    if (cookies.count) [config.HTTPCookieStorage setCookies:cookies forURL:url mainDocumentURL:_current.mainDocumentURL];
  }
  if (status == 304 && _revalidating) {
    _notModified = r;
    _discard = YES;
    return 0;
  }
  NSString *location = [r valueForHTTPHeaderField:@"Location"];
  if (location.length && (status == 301 || status == 302 || status == 303 || status == 307 || status == 308)) {
    NSURL *to = [NSURL URLWithString:location relativeToURL:url].absoluteURL;
    if (to) {
      _next = [self _apxAllowed:[self _apxRedirect:to status:status] after:r];
      if (_cancelled) return 1;
      if (_next) {
        if (![_next.HTTPMethod isEqualToString:_current.HTTPMethod] && !_next.HTTPBody && !_next.HTTPBodyStream) _dropBody = YES;
        _discard = YES;
        return 0;
      }
    }
  }
  if (status == 401) {
    int answer = [self _apxAuthenticate:r];
    if (answer < 0) {
      _loadError = NSURLErrorCancelled;
      return 1;
    }
    if (answer) {
      _retry = _discard = YES;
      return 0;
    }
  } else if (_credential && _credential.persistence != NSURLCredentialPersistenceNone && _space.realm) {
    if (!_digest) [_session _apxSetCredential:_credential forOrigin:originOf(url)];
    [config.URLCredentialStorage setDefaultCredential:_credential forProtectionSpace:_space];
  }
  _cacheable = !_toFile && config.URLCache && APXMayCache(_current, r);
  return ![self _apxDeliverResponse:r];
}
- (NSURLRequest *)_apxRedirect:(NSURL *)to status:(int)status {
  NSMutableURLRequest *r = [_current mutableCopy];
  r.URL = to;
  NSString *method = _current.HTTPMethod;
  BOOL get = (status == 303 && ![method isEqualToString:@"HEAD"]) || ((status == 301 || status == 302) && [method isEqualToString:@"POST"]);
  if (get) {
    r.HTTPMethod = @"GET";
    r.HTTPBody = nil;
    r.HTTPBodyStream = nil;
    for (NSString *h in @[@"Content-Type", @"Content-Length", @"Content-Encoding"]) [r setValue:nil forHTTPHeaderField:h];
  }
  for (NSString *h in @[@"Authorization", @"Host", @"Cookie"]) [r setValue:nil forHTTPHeaderField:h];
  return r;
}

// ---- Challenges ----
- (id)_apxTrustDelegate {
  id d = self.delegate;
  if ([d respondsToSelector:@selector(URLSession:task:didReceiveChallenge:completionHandler:)]) return d;
  d = _session.delegate;
  return [d respondsToSelector:@selector(URLSession:didReceiveChallenge:completionHandler:)] ||
         [d respondsToSelector:@selector(URLSession:task:didReceiveChallenge:completionHandler:)] ? d : nil;
}
// NO when the task was cancelled. Without a delegate, the default handling.
- (BOOL)_apxAnswer:(NSURLAuthenticationChallenge *)c into:(NSURLSessionAuthChallengeDisposition *)answer credential:(NSURLCredential **)credential {
  SEL ofTask = @selector(URLSession:task:didReceiveChallenge:completionHandler:);
  // Of the connection rather than of a request, so of the session's.
  BOOL trust = [@[ NSURLAuthenticationMethodServerTrust, NSURLAuthenticationMethodClientCertificate ] containsObject:c.protectionSpace.authenticationMethod];
  id d = trust ? [self _apxTrustDelegate] : [self _apxDelegateFor:ofTask];
  if (!d) return YES;
  // The session's own method hears of the trust, unless this task has a delegate for it.
  BOOL ofSession = trust && d == _session.delegate && [d respondsToSelector:@selector(URLSession:didReceiveChallenge:completionHandler:)];
  __block NSURLSessionAuthChallengeDisposition chosen = NSURLSessionAuthChallengePerformDefaultHandling;
  __block NSURLCredential *with = nil;
  BOOL ok = [self _apxAsk:^(dispatch_block_t done) {
    void (^reply)(NSURLSessionAuthChallengeDisposition, NSURLCredential *) = ^(NSURLSessionAuthChallengeDisposition a, NSURLCredential *cr) {
      chosen = a;
      with = cr;
      done();
    };
    if (ofSession) [d URLSession:self->_session didReceiveChallenge:c completionHandler:reply];
    else [d URLSession:self->_session task:self didReceiveChallenge:c completionHandler:reply];
  }];
  *answer = chosen;
  *credential = with;
  return ok;
}
// To reject the protection space is to refuse the connection, as there is no other to try. One that was verified is
// taken unless the delegate refuses it, and one that was not only when the delegate says that it trusts it.
- (int)_apxGotCertificates:(const char *const *)pem count:(int)count {
  NSURL *url = _current.URL;
  NSMutableArray *chain = [NSMutableArray array];
  for (int i = 0; i < count; i++) {
    NSData *der = APXDataOfPEM(pem[i]);
    if (der) [chain addObject:der];
  }
  NSURLProtectionSpace *space = [[NSURLProtectionSpace alloc] _initApxWithTrust:chain verified:!_untrusted host:url.host port:[self _apxPortOf:url]];
  NSURLAuthenticationChallenge *c = [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:space proposedCredential:nil
      previousFailureCount:0 failureResponse:nil error:nil sender:nil];
  NSURLSessionAuthChallengeDisposition answer = NSURLSessionAuthChallengePerformDefaultHandling;
  NSURLCredential *credential = nil;
  if (![self _apxAnswer:c into:&answer credential:&credential]) return 1;
  if (answer != NSURLSessionAuthChallengeCancelAuthenticationChallenge && answer != NSURLSessionAuthChallengeRejectProtectionSpace) {
    if (!_untrusted || (answer == NSURLSessionAuthChallengeUseCredential && [credential _apxIsForTrust])) return 0;
    _loadError = _untrusted;
  } else {
    _loadError = NSURLErrorCancelled;
  }
  return 1;
}
// Without an identity from the delegate the server is told that there is none, and decides.
- (int)_apxIdentityFor:(NSArray<NSData *> *)names into:(ApxIdentity *)own {
  NSURL *url = _current.URL;
  NSURLProtectionSpace *space = [[NSURLProtectionSpace alloc] _initApxWithNames:names host:url.host port:[self _apxPortOf:url]];
  NSURLAuthenticationChallenge *c = [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:space proposedCredential:nil
      previousFailureCount:0 failureResponse:nil error:nil sender:nil];
  NSURLSessionAuthChallengeDisposition answer = NSURLSessionAuthChallengePerformDefaultHandling;
  NSURLCredential *credential = nil;
  if (![self _apxAnswer:c into:&answer credential:&credential]) return 1;
  if (answer == NSURLSessionAuthChallengeCancelAuthenticationChallenge) {
    _loadError = NSURLErrorCancelled;
    return 1;
  }
  if (answer == NSURLSessionAuthChallengeUseCredential && credential.identity)
    _identity = ApxIdentityBytes([@[ (__bridge id)credential.identity ] arrayByAddingObjectsFromArray:credential.certificates], own);
  return 0;
}
// 1: send the request again. 0: the 401 is the answer. -1: the delegate cancelled.
- (int)_apxAuthenticate:(NSHTTPURLResponse *)r {
  NSURL *url = _current.URL;
  NSMutableArray<NSURLProtectionSpace *> *spaces = [NSMutableArray array];
  for (NSDictionary *c in challengesIn([r valueForHTTPHeaderField:@"WWW-Authenticate"] ?: @"")) {
    BOOL digest = [c[@"scheme"] isEqualToString:@"digest"];
    if (!digest && ![c[@"scheme"] isEqualToString:@"basic"]) continue;  // Negotiate and NTLM: a gap
    NSURLProtectionSpace *s = [[NSURLProtectionSpace alloc] initWithHost:url.host port:[self _apxPortOf:url] protocol:url.scheme.lowercaseString
        realm:c[@"realm"] ?: @"" authenticationMethod:digest ? NSURLAuthenticationMethodHTTPDigest : NSURLAuthenticationMethodHTTPBasic];
    if (digest) [spaces insertObject:s atIndex:0];  // the stronger one first
    else [spaces addObject:s];
  }
  if (_credential) [_session _apxSetCredential:nil forOrigin:originOf(url)];  // otherwise something else was refused
  if (_credential && !_guessed) _failures++;
  if (_guessed) _credential = nil;
  _guessed = NO;
  for (NSURLProtectionSpace *space in spaces) {
    NSURLCredential *proposed = nil;
    if (url.user.length) proposed = [NSURLCredential credentialWithUser:url.user.stringByRemovingPercentEncoding ?: url.user
        password:url.password.stringByRemovingPercentEncoding ?: @"" persistence:NSURLCredentialPersistenceForSession];
    if (!proposed) proposed = [[_session _apxConfig].URLCredentialStorage defaultCredentialForProtectionSpace:space];
    NSURLAuthenticationChallenge *c = [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:space proposedCredential:proposed
        previousFailureCount:_failures failureResponse:r error:nil sender:nil];
    NSURLSessionAuthChallengeDisposition answer = NSURLSessionAuthChallengePerformDefaultHandling;
    NSURLCredential *credential = nil;
    if (![self _apxAnswer:c into:&answer credential:&credential]) return -1;
    if (answer == NSURLSessionAuthChallengeCancelAuthenticationChallenge) return -1;
    if (answer == NSURLSessionAuthChallengeRejectProtectionSpace) continue;
    if (answer == NSURLSessionAuthChallengePerformDefaultHandling)
      credential = proposed && !(_credential && [proposed.user isEqual:_credential.user] && [proposed.password isEqual:_credential.password])
          ? proposed : nil;
    if (!credential.user) return 0;
    _credential = credential;
    _space = space;
    _digest = [space.authenticationMethod isEqualToString:NSURLAuthenticationMethodHTTPDigest] ? credential : nil;
    return 1;
  }
  return 0;
}
@end

@implementation NSURLSessionDataTask
@end
@implementation NSURLSessionUploadTask
@end
@implementation NSURLSessionDownloadTask
- (void)cancelByProducingResumeData:(void (^)(NSData *))handler {
  NSURLSessionTask *t = _engine ?: self;
  [t->_cond lock];
  BOOL done = t->_done;
  if (!done) t->_resumeHandler = [handler copy];
  [t->_cond unlock];
  if (done) [t _apxEnqueue:^{ handler(nil); }];
  else [t cancel];
}
@end
