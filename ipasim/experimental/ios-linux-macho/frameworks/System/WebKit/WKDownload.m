// WKDownload: runner-side download over NSURLSession so the untrusted web helper never touches the app's destination files.
#import "WebEngine_Private.h"
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

@interface WKDownload () <NSURLSessionDataDelegate>
@end

static NSString *safe_filename(NSString *raw) {
  NSString *name = raw.lastPathComponent;
  if (!name.length || [name isEqual:@"."] || [name isEqual:@".."] || [name isEqual:@"/"] ||
      [name rangeOfString:@"/"].length || [name rangeOfString:@"\\"].length || [name rangeOfString:@"\0"].length)
    return @"download";
  return name;
}

@implementation WKDownload {
  NSURLSession *_session;
  NSURLSessionDataTask *_task;
  NSURL *_destination;
  NSFileHandle *_file;
  BOOL _ended, _cancelled;
  NSMutableArray<void (^)(NSData *)> *_cancelHandlers;
  NSError *_destinationError;
}
- (instancetype)_initApxWithRequest:(NSURLRequest *)request webView:(WKWebView *)webView frame:(WKFrameInfo *)frame {
  if ((self = [super init])) {
    _originalRequest = [request copy];
    _webView = webView;
    _originatingFrame = frame ?: [webView _apxWebFrame];
    _progress = [NSProgress progressWithTotalUnitCount:-1];
  }
  return self;
}
- (void)_apxStart {
  if (_ended || _task) return;
  if (_cancelled) {
    ApxOnMain(^{ [self _apxFinish:nil]; });
    return;
  }
  NSURL *url = _originalRequest.URL;
  NSString *scheme = url.scheme.lowercaseString;
  if (!url || (![scheme isEqual:@"http"] && ![scheme isEqual:@"https"])) {
    NSError *err = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorUnsupportedURL
                                   userInfo:@{NSLocalizedDescriptionKey : @"Unsupported download URL scheme"}];
    ApxOnMain(^{ [self _apxFinish:err]; });
    return;
  }
  NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
  _session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:nil];
  _task = [_session dataTaskWithRequest:_originalRequest];
  [_task resume];
}
- (void)cancel:(void (^)(NSData *))completionHandler {
  void (^cb)(NSData *) = [completionHandler copy];
  ApxOnMain(^{
    if (self->_ended) {
      if (cb) cb(nil);
      return;
    }
    self->_cancelled = YES;
    if (cb) {
      if (!self->_cancelHandlers) self->_cancelHandlers = [NSMutableArray array];
      [self->_cancelHandlers addObject:cb];
    }
    if (self->_task) [self->_task cancel];
    else [self _apxFinish:nil];
  });
}
- (void)_apxCloseFile {
  @synchronized(self) {
    [_file closeFile];
    _file = nil;
  }
}
- (void)_apxFinish:(NSError *)error {
  if (_ended) return;
  _ended = YES;
  [self _apxCloseFile];
  [_session finishTasksAndInvalidate];
  _session = nil;
  _task = nil;
  NSArray<void (^)(NSData *)> *handlers = [_cancelHandlers copy];
  _cancelHandlers = nil;
  NSError *finalError = _destinationError ?: error;
  _destinationError = nil;
  if (_cancelled) {
    for (void (^cb)(NSData *) in handlers) cb(nil);
    return;
  }
  id<WKDownloadDelegate> d = _delegate;
  if (finalError) {
    if ([d respondsToSelector:@selector(download:didFailWithError:resumeData:)]) [d download:self didFailWithError:finalError resumeData:nil];
  } else {
    if ([d respondsToSelector:@selector(downloadDidFinish:)]) [d downloadDidFinish:self];
  }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completionHandler {
  ApxOnMain(^{
    id<WKDownloadDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(download:willPerformHTTPRedirection:newRequest:decisionHandler:)]) {
      [d download:self willPerformHTTPRedirection:response newRequest:request decisionHandler:^(WKDownloadRedirectPolicy policy) {
        completionHandler(policy == WKDownloadRedirectPolicyAllow ? request : nil);
      }];
    } else {
      completionHandler(request);
    }
  });
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
      completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler {
  ApxOnMain(^{
    id<WKDownloadDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(download:didReceiveAuthenticationChallenge:completionHandler:)]) {
      [d download:self didReceiveAuthenticationChallenge:challenge completionHandler:completionHandler];
    } else {
      completionHandler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
    }
  });
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
  NSString *suggested = safe_filename(response.suggestedFilename.length ? response.suggestedFilename : response.URL.lastPathComponent);
  if (response.expectedContentLength > 0) _progress.totalUnitCount = response.expectedContentLength;
  ApxOnMain(^{
    id<WKDownloadDelegate> d = self.delegate;
    if (!d) {
      completionHandler(NSURLSessionResponseCancel);
      return;
    }
    __block BOOL answered = NO;
    [d download:self decideDestinationUsingResponse:response suggestedFilename:suggested completionHandler:^(NSURL *dest) {
      if (answered) return;
      answered = YES;
      if (!dest || !dest.isFileURL || !dest.path.length) {
        completionHandler(NSURLSessionResponseCancel);
        return;
      }
      NSFileManager *fm = NSFileManager.defaultManager;
      [fm createDirectoryAtURL:dest.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
      int fd = open(dest.path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
      if (fd < 0) {
        int err = errno;
        self->_destinationError = [NSError errorWithDomain:NSPOSIXErrorDomain code:err
                                                  userInfo:@{NSLocalizedDescriptionKey : @(strerror(err))}];
        completionHandler(NSURLSessionResponseCancel);
        return;
      }
      BOOL ok = NO;
      @synchronized(self) {
        self->_destination = [dest copy];
        self->_file = [[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:YES];
        ok = self->_file != nil;
      }
      if (!ok) close(fd);
      completionHandler(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
    }];
  });
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
  if (!data.length) return;
  @synchronized(self) {
    if (_file) {
      [_file writeData:data];
      _progress.completedUnitCount += (int64_t)data.length;
    }
  }
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
  ApxOnMain(^{ [self _apxFinish:error]; });
}
@end
