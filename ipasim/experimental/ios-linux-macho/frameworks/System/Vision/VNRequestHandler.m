// Handlers, the pictures they hold, and what all requests have in common.
#import <CoreMedia/CoreMedia.h>
#import <objc/runtime.h>
#include <stdatomic.h>
#import "Vision_Private.h"

NSError *apx_vision_error(VNErrorCode code, NSString *what) {
  return [NSError errorWithDomain:VNErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : what}];
}
NSError *apx_vision_missing(NSString *what) {
  apx_gap([@"Vision: " stringByAppendingString:what].UTF8String);
  return apx_vision_error(VNErrorUnsupportedRequest, [what stringByAppendingString:@" is not supported here"]);
}
static BOOL fail(NSError **error, NSError *e) {
  if (error) *error = e;
  return NO;
}

@implementation ApxVisionPicture {
  id _source;
  int _orientation;
  NSData *_gray;
  long _w, _h;
}
+ (instancetype)pictureOf:(id)source orientation:(int)orientation {
  ApxVisionPicture *p = [self new];
  p->_source = source, p->_orientation = orientation;
  return p;
}
static NSData *upright(NSData *raw, long *w, long *h, int o) {  // orientations as EXIF numbers them
  if (o < 2 || o > 8 || !raw) return raw;
  long W = *w, H = *h, nw = o > 4 ? H : W, nh = o > 4 ? W : H;
  NSMutableData *d = [NSMutableData dataWithLength:raw.length];
  const uint8_t *p = raw.bytes;
  uint8_t *q = d.mutableBytes;
  for (long y = 0; y < nh; y++)
    for (long x = 0; x < nw; x++) {
      long u = o > 4 ? y : x, v = o > 4 ? x : y;
      if (o == 2 || o == 3 || o == 7 || o == 8) u = W - 1 - u;
      if (o == 3 || o == 4 || o == 6 || o == 7) v = H - 1 - v;
      q[y * nw + x] = p[v * W + u];
    }
  *w = nw, *h = nh;
  return d;
}
- (BOOL)read:(NSError **)error {
  if (_gray) return YES;
  id s = _source;
  int o = _orientation;
  CFTypeID kind = s ? CFGetTypeID((__bridge CFTypeRef)s) : 0;
  if ([s isKindOfClass:[NSURL class]]) {
    NSError *why = nil;
    if (!(s = [NSData dataWithContentsOfURL:s options:0 error:&why])) return fail(error, why ?: apx_vision_error(VNErrorIOError, @"The image could not be read"));
  }
  if ([s isKindOfClass:[NSData class]]) {
    CIImage *image = [CIImage imageWithData:s options:nil];
    if (!o) o = [image.properties[(__bridge NSString *)kCGImagePropertyOrientation] intValue];  // UNDOCUMENTED: that the file's own counts
    _gray = image ? apx_gray_of_image(image, &_w, &_h) : nil;
  } else if ([s isKindOfClass:[CIImage class]]) _gray = apx_gray_of_image(s, &_w, &_h);
  else if (s && kind == CGImageGetTypeID()) _gray = apx_gray_of_cgimage((__bridge CGImageRef)s, &_w, &_h);
  else if (s && kind == CVPixelBufferGetTypeID()) _gray = apx_gray_of_pixels((__bridge CVPixelBufferRef)s, &_w, &_h);
  else if (s && kind == CMSampleBufferGetTypeID()) {
    CVImageBufferRef b = CMSampleBufferGetImageBuffer((__bridge CMSampleBufferRef)s);
    _gray = b ? apx_gray_of_pixels(b, &_w, &_h) : nil;
  }
  if (!_gray) return fail(error, apx_vision_error(VNErrorInvalidImage, @"The image is invalid"));
  _gray = upright(_gray, &_w, &_h, o);
  _source = nil;
  return YES;
}
- (NSData *)gray:(CGRect)r width:(long *)w height:(long *)h error:(NSError **)error {
  @synchronized(self) {
    if (![self read:error]) return nil;
  }
  *w = _w, *h = _h;
  if (CGRectEqualToRect(r, VNNormalizedIdentityRect)) return _gray;
  long x = lround(r.origin.x * _w), y = lround((1 - CGRectGetMaxY(r)) * _h);
  *w = MIN(MAX(lround(r.size.width * _w), 1), _w - x), *h = MIN(MAX(lround(r.size.height * _h), 1), _h - y);
  if (*w < 1 || *h < 1) return fail(error, apx_vision_error(VNErrorInvalidArgument, @"The region of interest is empty")), nil;
  NSMutableData *part = [NSMutableData dataWithLength:(NSUInteger)(*w * *h)];
  for (long i = 0; i < *h; i++) memcpy((uint8_t *)part.mutableBytes + i * *w, (const uint8_t *)_gray.bytes + (y + i) * _w + x, (size_t)*w);
  return part;
}
@end

static BOOL perform(NSArray<VNRequest *> *requests, ApxVisionPicture *picture, NSError **error) {
  NSError *first = nil;
  for (VNRequest *r in requests) {
    NSError *e = nil;
    @autoreleasepool {
      NSError *inner = nil;
      [r _apxPerformOn:picture error:&inner];
      e = inner;
    }
    if (!first) first = e;
  }
  return first ? fail(error, first) : YES;  // UNDOCUMENTED: that the first one is returned and that the others are still performed
}

@implementation VNImageRequestHandler { ApxVisionPicture *_picture; }
#define HANDLER(one, type, name, value) \
  -(instancetype)one : (type)name options : (NSDictionary *)options { return [self one:name orientation:0 options:options]; } \
  -(instancetype)one : (type)name orientation : (CGImagePropertyOrientation)orientation options : (NSDictionary *)options { \
    self = [super init]; \
    _picture = [ApxVisionPicture pictureOf:value orientation:(int)orientation]; \
    return self; \
  }
HANDLER(initWithCGImage, CGImageRef, image, (__bridge id)image)
HANDLER(initWithCIImage, CIImage *, image, image)
HANDLER(initWithCVPixelBuffer, CVPixelBufferRef, buffer, (__bridge id)buffer)
HANDLER(initWithCMSampleBuffer, CMSampleBufferRef, buffer, (__bridge id)buffer)
HANDLER(initWithData, NSData *, data, [data copy])
HANDLER(initWithURL, NSURL *, url, url)
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests error:(NSError **)error { return perform(requests, _picture, error); }
@end

@implementation VNSequenceRequestHandler
- (instancetype)init { return [super init]; }
#define SEQUENCE(on, type, name, value) \
  -(BOOL)performRequests : (NSArray *)requests on : (type)name error : (NSError **)error { return [self performRequests:requests on:name orientation:0 error:error]; } \
  -(BOOL)performRequests : (NSArray *)requests on : (type)name orientation : (CGImagePropertyOrientation)orientation error : (NSError **)error { \
    return perform(requests, [ApxVisionPicture pictureOf:value orientation:(int)orientation], error); \
  }
SEQUENCE(onCGImage, CGImageRef, image, (__bridge id)image)
SEQUENCE(onCIImage, CIImage *, image, image)
SEQUENCE(onCVPixelBuffer, CVPixelBufferRef, buffer, (__bridge id)buffer)
SEQUENCE(onCMSampleBuffer, CMSampleBufferRef, buffer, (__bridge id)buffer)
SEQUENCE(onImageData, NSData *, data, data)
SEQUENCE(onImageURL, NSURL *, url, url)
@end

@implementation VNRequest { atomic_bool _cancelled; }
+ (NSUInteger)currentRevision {
  static NSDictionary<NSString *, NSNumber *> *last;  // of the requests that have had more than one
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    last = @{
      @"VNDetectBarcodesRequest" : @4, @"VNRecognizeTextRequest" : @3, @"VNDetectFaceRectanglesRequest" : @3, @"VNDetectFaceLandmarksRequest" : @3,
      @"VNDetectFaceCaptureQualityRequest" : @3, @"VNClassifyImageRequest" : @2, @"VNDetectHumanRectanglesRequest" : @2,
      @"VNGenerateAttentionBasedSaliencyImageRequest" : @2, @"VNGenerateObjectnessBasedSaliencyImageRequest" : @2, @"VNGenerateImageFeaturePrintRequest" : @2,
      @"VNGenerateOpticalFlowRequest" : @2, @"VNRecognizeAnimalsRequest" : @2, @"VNTrackObjectRequest" : @2,
    };
  });
  for (Class c = self; c && c != [VNRequest class]; c = [c superclass]) {
    NSNumber *n = last[NSStringFromClass(c)];
    if (n) return n.unsignedIntegerValue;
  }
  return 1;
}
+ (NSUInteger)defaultRevision { return [self currentRevision]; }
+ (NSIndexSet *)supportedRevisions { return [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, [self currentRevision])]; }
- (instancetype)init { return [self initWithCompletionHandler:nil]; }
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)handler {
  self = [super init];
  _completionHandler = [handler copy];
  _revision = [self.class defaultRevision];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  VNRequest *r = [[self.class alloc] initWithCompletionHandler:_completionHandler];
  NSMutableArray<Class> *line = [NSMutableArray array];  // the superclass's first: setting the revision sets others back
  for (Class c = self.class; c && c != [NSObject class]; c = [c superclass]) [line insertObject:c atIndex:0];
  for (Class c in line) {
    unsigned n = 0;
    objc_property_t *all = class_copyPropertyList(c, &n);
    for (unsigned i = 0; i < n; i++) {
      char *readonly = property_copyAttributeValue(all[i], "R");
      NSString *name = @(property_getName(all[i]));
      if (!readonly) [r setValue:[self valueForKey:name] forKey:name];
      free(readonly);
    }
    free(all);
  }
  return r;
}
- (void)cancel { atomic_store(&_cancelled, true); }
- (NSArray *)_apxResultsOf:(ApxVisionPicture *)picture error:(NSError **)error {
  *error = apx_vision_missing(NSStringFromClass(self.class));
  return nil;
}
- (NSError *)_apxWrong { return nil; }  // with what it was asked for
- (void)_apxPerformOn:(ApxVisionPicture *)picture error:(NSError **)error {
  NSError *e = [self _apxWrong];
  NSArray *found = nil;
  _results = nil;  // in every case: what is there afterwards is of this picture
  if (e) {
  } else if (![[self.class supportedRevisions] containsIndex:_revision])
    e = apx_vision_error(VNErrorUnsupportedRevision, [NSString stringWithFormat:@"%@ does not support revision %lu", self.class, (unsigned long)_revision]);
  else if (!atomic_load(&_cancelled)) found = [self _apxResultsOf:picture error:&e];
  if (atomic_exchange(&_cancelled, false)) found = nil, e = apx_vision_error(VNErrorRequestCancelled, @"The request was cancelled");
  _results = found;
  if (_completionHandler) _completionHandler(self, e);
  *error = e;
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; revision %lu>", self.class, self, (unsigned long)_revision]; }
@end

@implementation VNImageBasedRequest
- (instancetype)initWithCompletionHandler:(VNRequestCompletionHandler)handler {
  self = [super initWithCompletionHandler:handler];
  _regionOfInterest = VNNormalizedIdentityRect;
  return self;
}
- (NSError *)_apxWrong {
  CGRect r = _regionOfInterest;
  if (r.origin.x >= 0 && r.origin.y >= 0 && r.size.width > 0 && r.size.height > 0 && CGRectGetMaxX(r) <= 1 + 1e-9 && CGRectGetMaxY(r) <= 1 + 1e-9) return nil;
  return apx_vision_error(VNErrorInvalidArgument, [NSString stringWithFormat:@"The region of interest %@ is not within the normalized bounds of [0 0 1 1]", NSStringFromCGRect(r)]);
}
@end
