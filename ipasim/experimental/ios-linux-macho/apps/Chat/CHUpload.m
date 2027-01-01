#import "CHUpload.h"

@implementation CHAsyncOperation {
  BOOL _isExecuting, _isFinished;
}

- (BOOL)isAsynchronous {
  return YES;
}

- (BOOL)isExecuting {
  @synchronized(self) {
    return _isExecuting;
  }
}

- (BOOL)isFinished {
  @synchronized(self) {
    return _isFinished;
  }
}

// The queue learns from KVO that an operation has ended.
- (void)setExecuting:(BOOL)executing finished:(BOOL)finished {
  [self willChangeValueForKey:@"isExecuting"];
  [self willChangeValueForKey:@"isFinished"];
  @synchronized(self) {
    _isExecuting = executing;
    _isFinished = finished;
  }
  [self didChangeValueForKey:@"isFinished"];
  [self didChangeValueForKey:@"isExecuting"];
}

- (void)start {
  if (self.isCancelled) {
    [self setExecuting:NO finished:YES];
    return;
  }
  [self setExecuting:YES finished:NO];
  [self main];
}

- (void)main {
  [self finish];
}

- (void)finish {
  if (self.isExecuting) [self setExecuting:NO finished:YES];
}

@end

@implementation CHCompressOperation {
  UIImage *_image;
  CGFloat _maxPixels;
}

- (instancetype)initWithImage:(UIImage *)image fileURL:(NSURL *)fileURL maxPixels:(CGFloat)maxPixels {
  if (!(self = [super init])) return nil;
  _image = image;
  _fileURL = fileURL;
  _maxPixels = maxPixels;
  return self;
}

- (void)main {
  @autoreleasepool {
    UIImage *image = _image;
    _image = nil;
    CGFloat longer = MAX(image.size.width, image.size.height) * image.scale;
    if (longer > _maxPixels) {
      CGFloat ratio = _maxPixels / longer;
      CGSize size = CGSizeMake(round(image.size.width * image.scale * ratio), round(image.size.height * image.scale * ratio));
      UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
      format.scale = 1;
      format.opaque = YES;
      image = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
      }];
    }
    if (self.isCancelled) return;
    NSError *error = nil;
    NSData *data = UIImageJPEGRepresentation(image, 0.8);
    [data writeToURL:self.fileURL options:NSDataWritingAtomic error:&error];
    _error = error;
  }
}

@end

@interface CHUploadOperation () <NSURLSessionTaskDelegate, NSURLSessionDataDelegate>
@end

@implementation CHUploadOperation {
  NSURLRequest *_request;
  NSDictionary<NSString *, NSString *> *_fields;
  NSURL *_fileURL;
  NSURLSession *_session;
  NSMutableData *_answer;
}

- (instancetype)initWithRequest:(NSURLRequest *)request fields:(NSDictionary *)fields fileURL:(NSURL *)fileURL {
  if (!(self = [super init])) return nil;
  _request = [request copy];
  _fields = [fields copy];
  _fileURL = fileURL;
  _answer = [NSMutableData data];
  return self;
}

- (NSData *)bodyWithBoundary:(NSString *)boundary file:(NSData *)file {
  NSMutableData *body = [NSMutableData dataWithCapacity:file.length + 1024];
  void (^append)(NSString *) = ^(NSString *string) {
    [body appendData:[string dataUsingEncoding:NSUTF8StringEncoding]];
  };
  for (NSString *name in [_fields.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    append([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"\r\n\r\n%@\r\n", boundary, name, _fields[name]]);
  }
  append([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"image\"; filename=\"%@\"\r\n", boundary, _fileURL.lastPathComponent]);
  append(@"Content-Type: image/jpeg\r\n\r\n");
  [body appendData:file];
  append([NSString stringWithFormat:@"\r\n--%@--\r\n", boundary]);
  return body;
}

- (void)main {
  for (NSOperation *before in self.dependencies) {
    if ([before isKindOfClass:CHCompressOperation.class] && ((CHCompressOperation *)before).error) {
      _error = ((CHCompressOperation *)before).error;
      [self finish];
      return;
    }
  }
  NSError *error = nil;
  NSData *file = [NSData dataWithContentsOfURL:_fileURL options:NSDataReadingMappedIfSafe error:&error];
  if (!file) {
    _error = error;
    [self finish];
    return;
  }
  NSString *boundary = [@"chat-" stringByAppendingString:NSUUID.UUID.UUIDString];
  NSMutableURLRequest *request = [_request mutableCopy];
  request.HTTPMethod = @"POST";
  [request setValue:[@"multipart/form-data; boundary=" stringByAppendingString:boundary] forHTTPHeaderField:@"Content-Type"];
  _session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration delegate:self delegateQueue:nil];
  [[_session uploadTaskWithRequest:request fromData:[self bodyWithBoundary:boundary file:file]] resume];
}

- (void)cancel {
  [super cancel];
  [_session invalidateAndCancel];
}

- (void)URLSession:(NSURLSession *)session
                        task:(NSURLSessionTask *)task
             didSendBodyData:(int64_t)bytesSent
              totalBytesSent:(int64_t)totalBytesSent
    totalBytesExpectedToSend:(int64_t)totalBytesExpectedToSend {
  if (totalBytesExpectedToSend <= 0) return;
  double fraction = (double)totalBytesSent / totalBytesExpectedToSend;
  void (^handler)(double) = self.progressHandler;
  if (handler) dispatch_async(dispatch_get_main_queue(), ^{ handler(fraction); });
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
  [_answer appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
  NSInteger status = ((NSHTTPURLResponse *)task.response).statusCode;
  NSDictionary *json = error ? nil : [NSJSONSerialization JSONObjectWithData:_answer options:0 error:&error];
  NSString *name = status == 201 && [json isKindOfClass:NSDictionary.class] ? json[@"attachment"] : nil;
  _attachment = [name copy];
  if (!name) _error = error ?: [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadServerResponse userInfo:nil];
  [session finishTasksAndInvalidate];
  [self finish];
}

@end
