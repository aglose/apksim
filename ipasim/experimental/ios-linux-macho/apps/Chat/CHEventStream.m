#import "CHEventStream.h"

static const NSTimeInterval kFirstDelay = 0.5, kLongestDelay = 30;

@interface CHEventStream () <NSURLSessionDataDelegate>
@end

@implementation CHEventStream {
  NSURL *_baseURL;
  NSString *_token;
  NSURLSession *_session;
  NSURLSessionDataTask *_task;
  NSMutableData *_buffer;  // the start of a line whose end has not come yet
  NSUInteger _failures;
  NSTimer *_retryTimer;
}

- (instancetype)initWithBaseURL:(NSURL *)baseURL token:(NSString *)token {
  if (!(self = [super init])) return nil;
  _baseURL = baseURL;
  _token = [token copy];
  _buffer = [NSMutableData data];
  return self;
}

- (void)start {
  if (_session) return;
  NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  configuration.timeoutIntervalForRequest = 90;  // between two pieces of data; the server sends a ping sooner
  configuration.HTTPAdditionalHeaders = @{@"Authorization" : [@"Bearer " stringByAppendingString:_token]};
  // The session keeps its delegate until it is invalidated, which is what -stop does.
  _session = [NSURLSession sessionWithConfiguration:configuration delegate:self delegateQueue:NSOperationQueue.mainQueue];
  [self connect];
}

- (void)stop {
  [_retryTimer invalidate];
  _retryTimer = nil;
  [_session invalidateAndCancel];
  _session = nil;
  _task = nil;
  _failures = 0;
  [self setConnected:NO];
}

- (void)setConnected:(BOOL)connected {
  if (connected == _connected) return;
  _connected = connected;
  [self.delegate eventStream:self didChangeConnected:connected];
}

- (void)connect {
  _buffer.length = 0;
  NSURLComponents *components = [NSURLComponents componentsWithURL:[_baseURL URLByAppendingPathComponent:@"events"]
                                           resolvingAgainstBaseURL:NO];
  components.queryItems = @[ [NSURLQueryItem queryItemWithName:@"since" value:@(self.lastSequence).stringValue] ];
  _task = [_session dataTaskWithURL:components.URL];
  [_task resume];
}

- (void)reconnectAfterFailure {
  NSTimeInterval delay = MIN(kFirstDelay * pow(2, _failures), kLongestDelay);
  _failures++;
  __weak CHEventStream *weakSelf = self;
  _retryTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
    [weakSelf connect];
  }];
}

- (void)consumeLine:(NSData *)line {
  if (line.length == 0) return;
  NSError *error = nil;
  NSDictionary *event = [NSJSONSerialization JSONObjectWithData:line options:0 error:&error];
  if (![event isKindOfClass:NSDictionary.class]) {
    NSLog(@"Chat: unreadable event: %@", error.localizedDescription);
    return;
  }
  NSNumber *sequence = event[@"seq"];
  if (sequence) {
    if (sequence.longLongValue <= self.lastSequence) return;
    self.lastSequence = sequence.longLongValue;
  }
  [self.delegate eventStream:self didReceiveEvent:event];
}

#pragma mark - NSURLSessionDataDelegate

- (void)URLSession:(NSURLSession *)session
              dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
  BOOL ok = ((NSHTTPURLResponse *)response).statusCode == 200;
  completionHandler(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
  if (ok && dataTask == _task) {
    _failures = 0;
    [self setConnected:YES];
  }
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
  if (dataTask != _task) return;
  [_buffer appendData:data];
  NSData *newline = [NSData dataWithBytes:"\n" length:1];
  NSUInteger start = 0;
  while (YES) {
    NSRange rest = NSMakeRange(start, _buffer.length - start);
    NSRange end = [_buffer rangeOfData:newline options:0 range:rest];
    if (end.location == NSNotFound) break;
    NSData *line = [_buffer subdataWithRange:NSMakeRange(start, end.location - start)];
    start = NSMaxRange(end);
    [self consumeLine:line];
    if (dataTask != _task) return;  // the delegate stopped the stream
  }
  [_buffer replaceBytesInRange:NSMakeRange(0, start) withBytes:NULL length:0];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
  if (task != _task) return;
  _task = nil;
  NSInteger status = ((NSHTTPURLResponse *)task.response).statusCode;
  if (!error && status == 200) {
    [self connect];  // the server ended it in good order
    return;
  }
  [self setConnected:NO];
  [self reconnectAfterFailure];
}

@end
