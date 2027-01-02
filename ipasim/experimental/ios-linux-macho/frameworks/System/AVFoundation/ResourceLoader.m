// AVAssetResourceLoader: the app itself delivers the bytes of a film whose URL has a scheme of its own.
#import "AVPlayer_Private.h"
#import "ResourceLoader_Private.h"
#include "../../../runtime/apx.h"

@implementation AVAssetResourceLoadingRequestor
- (instancetype)_initApx { return [super init]; }
- (BOOL)providesExpiredSessionReports { return NO; }
@end
@implementation AVAssetResourceLoadingContentInformationRequest
// UNDOCUMENTED: which ones. Here all that is read, and playlists.
- (instancetype)_initApx {
  if ((self = [super init])) _allowedContentTypes = [AVURLAsset.audiovisualTypes arrayByAddingObject:@"public.m3u-playlist"];
  return self;
}
@end

@implementation AVAssetResourceLoadingDataRequest {
  __weak AVAssetResourceLoadingRequest *_request;
}
- (instancetype)_initApxWithRequest:(AVAssetResourceLoadingRequest *)request at:(int64_t)at length:(int64_t)n toEnd:(BOOL)toEnd {
  if ((self = [super init])) {
    _request = request;
    _requestedOffset = at;
    _requestedLength = (NSInteger)n;
    _requestsAllDataToEndOfResource = toEnd;
  }
  return self;
}
- (long long)currentOffset {
  AVAssetResourceLoadingRequest *r = _request;
  @synchronized(r) {
    return _requestedOffset + (long long)(r ? r->_apxData.length : 0);
  }
}
- (void)respondWithData:(NSData *)data {
  AVAssetResourceLoadingRequest *r = _request;
  if (!r) return;
  @synchronized(r) {
    if (r.isFinished || r.isCancelled) return;
    // UNDOCUMENTED: more than was asked for is left out.
    NSUInteger room = (NSUInteger)_requestedLength - MIN((NSUInteger)_requestedLength, r->_apxData.length);
    [r->_apxData appendData:data.length > room ? [data subdataWithRange:NSMakeRange(0, room)] : data];
  }
}
@end

@implementation AVAssetResourceLoadingRequest {
 @package
  dispatch_semaphore_t _done;
  NSError *_error;
}
- (instancetype)_initApxWithURL:(NSURL *)url at:(int64_t)at length:(int64_t)n toEnd:(BOOL)toEnd info:(BOOL)info {
  if ((self = [super init])) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:url];
    [r setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", (long long)at, (long long)(at + n - 1)] forHTTPHeaderField:@"Range"];
    _request = r;
    _requestor = [[AVAssetResourceLoadingRequestor alloc] _initApx];
    _dataRequest = [[AVAssetResourceLoadingDataRequest alloc] _initApxWithRequest:self at:at length:n toEnd:toEnd];
    if (info) _contentInformationRequest = [[AVAssetResourceLoadingContentInformationRequest alloc] _initApx];
    _apxData = [NSMutableData data];
    _done = dispatch_semaphore_create(0);
  }
  return self;
}
- (BOOL)_apxEnd:(NSError *)error cancelled:(BOOL)cancelled {  // NO: it had ended before
  @synchronized(self) {
    if (_finished || _cancelled) return NO;
    _error = error;
    if (cancelled) _cancelled = YES;
    else _finished = YES;
    _apxRedirect = cancelled ? nil : [_redirect copy];
  }
  dispatch_semaphore_signal(_done);
  return YES;
}
- (void)finishLoading { [self _apxEnd:nil cancelled:NO]; }
- (void)finishLoadingWithError:(NSError *)error {
  [self _apxEnd:error ?: ApxMediaError(AVErrorUnknown, @"The operation could not be completed", @"The app could not load the resource.") cancelled:NO];
}
- (void)finishLoadingWithResponse:(NSURLResponse *)response data:(NSData *)data redirect:(NSURLRequest *)redirect {
  if (response) self.response = response;
  if (redirect) self.redirect = redirect;
  if (response && _contentInformationRequest && !_contentInformationRequest.contentLength) _contentInformationRequest.contentLength = MAX(0, response.expectedContentLength);
  if (data) [_dataRequest respondWithData:data];
  [self finishLoading];
}
static NSData *noKey(NSError **error) {
  apx_gap("AVFoundation: FairPlay (its key requests end with an error)");
  if (error) *error = ApxMediaError(AVErrorContentIsProtected, @"Cannot Open", @"FairPlay is not available on this device.");
  return nil;
}
- (NSData *)streamingContentKeyRequestDataForApp:(NSData *)app contentIdentifier:(NSData *)content options:(NSDictionary *)options error:(NSError **)error { return noKey(error); }
- (NSData *)persistentContentKeyFromKeyVendorResponse:(NSData *)response options:(NSDictionary *)options error:(NSError **)error { return noKey(error); }
- (void)_apxWait { dispatch_semaphore_wait(_done, DISPATCH_TIME_FOREVER); }
@end

@implementation AVAssetResourceRenewalRequest
@end
// What the delegate says to a challenge goes to the request that waits for it, once.
@interface ApxChallengeSender : NSObject <NSURLAuthenticationChallengeSender> {
 @package
  void (^_answer)(NSURLSessionAuthChallengeDisposition, NSURLCredential *);
}
@end
@implementation ApxChallengeSender
- (void)say:(NSURLSessionAuthChallengeDisposition)how with:(NSURLCredential *)credential {
  void (^answer)(NSURLSessionAuthChallengeDisposition, NSURLCredential *);
  @synchronized(self) {
    answer = _answer;
    _answer = nil;
  }
  if (answer) answer(how, credential);
}
- (void)dealloc { [self say:NSURLSessionAuthChallengePerformDefaultHandling with:nil]; }  // the app has forgotten it
- (void)useCredential:(NSURLCredential *)c forAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge { [self say:NSURLSessionAuthChallengeUseCredential with:c]; }
- (void)continueWithoutCredentialForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge { [self say:NSURLSessionAuthChallengeUseCredential with:nil]; }
- (void)cancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge { [self say:NSURLSessionAuthChallengeCancelAuthenticationChallenge with:nil]; }
- (void)performDefaultHandlingForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge { [self say:NSURLSessionAuthChallengePerformDefaultHandling with:nil]; }
- (void)rejectProtectionSpaceAndContinueWithChallenge:(NSURLAuthenticationChallenge *)challenge { [self say:NSURLSessionAuthChallengeRejectProtectionSpace with:nil]; }
@end
@implementation AVAssetResourceLoader {
  NSString *_session;
}
@synthesize _apxAskedMain = _askedMain;
- (NSString *)_apxSession {
  @synchronized(self) {
    if (!_session) _session = NSUUID.UUID.UUIDString;
    return _session;
  }
}
- (void)_apxChallenge:(NSURLAuthenticationChallenge *)c answer:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))answer {
  id<AVAssetResourceLoaderDelegate> delegate = _delegate;
  if (![delegate respondsToSelector:@selector(resourceLoader:shouldWaitForResponseToAuthenticationChallenge:)]) return answer(NSURLSessionAuthChallengePerformDefaultHandling, nil);
  ApxChallengeSender *sender = [ApxChallengeSender new];
  sender->_answer = [answer copy];
  NSURLAuthenticationChallenge *own = [[NSURLAuthenticationChallenge alloc] initWithProtectionSpace:c.protectionSpace proposedCredential:c.proposedCredential previousFailureCount:c.previousFailureCount
                                                                                    failureResponse:c.failureResponse error:c.error sender:sender];
  if (_delegateQueue == dispatch_get_main_queue()) {
    _askedMain = YES;
    if (_apxAsksMain) _apxAsksMain();
  }
  dispatch_async(_delegateQueue, ^{
    if (![delegate resourceLoader:self shouldWaitForResponseToAuthenticationChallenge:own]) [sender say:NSURLSessionAuthChallengePerformDefaultHandling with:nil];
  });
}
- (instancetype)_initApx { return [super init]; }
- (void)setDelegate:(id<AVAssetResourceLoaderDelegate>)delegate queue:(dispatch_queue_t)queue {
  _delegate = delegate;
  _delegateQueue = delegate ? queue ?: dispatch_get_main_queue() : nil;
}
// The delegate is not held while its answer is waited for: it often holds the asset, and when both go the loading ends.
- (NSError *)_apxAsk:(AVAssetResourceLoadingRequest *)request {
  id<AVAssetResourceLoaderDelegate> delegate = _delegate;
  NSError *refused = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorUnsupportedURL
                                     userInfo:@{NSLocalizedDescriptionKey : @"unsupported URL", NSURLErrorFailingURLErrorKey : request.request.URL}];
  if (!delegate) return refused;
  @synchronized(request) {  // so that nobody hears of an end before the beginning
    if (request.isCancelled) return nil;
    request->_apxAsked = YES;
    dispatch_async(_delegateQueue, ^{
      BOOL waits;
      if ([request isKindOfClass:AVAssetResourceRenewalRequest.class])
        waits = [delegate respondsToSelector:@selector(resourceLoader:shouldWaitForRenewalOfRequestedResource:)] && [delegate resourceLoader:self shouldWaitForRenewalOfRequestedResource:(AVAssetResourceRenewalRequest *)request];
      else
        waits = [delegate respondsToSelector:@selector(resourceLoader:shouldWaitForLoadingOfRequestedResource:)] && [delegate resourceLoader:self shouldWaitForLoadingOfRequestedResource:request];
      if (!waits)
        [request _apxEnd:refused cancelled:NO];
    });
  }
  return nil;
}
- (NSError *)_apxLoad:(AVAssetResourceLoadingRequest *)request {
  NSError *refused;
  @autoreleasepool {
    refused = [self _apxAsk:request];
  }
  if (refused) return refused;
  [request _apxWait];
  return request->_error;
}
- (void)_apxCancel:(AVAssetResourceLoadingRequest *)request {
  NSError *error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil];
  BOOL asked;
  @synchronized(request) {
    if (![request _apxEnd:error cancelled:YES]) return;
    asked = request->_apxAsked;
  }
  if (!asked) return;
  id<AVAssetResourceLoaderDelegate> delegate = _delegate;
  if ([delegate respondsToSelector:@selector(resourceLoader:didCancelLoadingRequest:)])
    dispatch_async(_delegateQueue, ^{ [delegate resourceLoader:self didCancelLoadingRequest:request]; });
}
@end
