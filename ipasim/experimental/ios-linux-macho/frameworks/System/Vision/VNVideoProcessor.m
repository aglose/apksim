// Gives some frames of a film to requests, one after the other, on the thread that asks.
#import <AVFoundation/AVFoundation.h>
#import "VNObservation_Private.h"

@implementation VNVideoProcessorCadence
- (id)copyWithZone:(NSZone *)zone { return self; }
- (double)_apxStep:(double)frame { return frame; }
@end
@implementation VNVideoProcessorFrameRateCadence
- (instancetype)initWithFrameRate:(NSInteger)rate {
  if ((self = [super init])) _frameRate = rate;
  return self;
}
- (double)_apxStep:(double)frame { return _frameRate > 0 ? MAX(frame, 1.0 / _frameRate) : frame; }
@end
@implementation VNVideoProcessorTimeIntervalCadence
- (instancetype)initWithTimeInterval:(CFTimeInterval)seconds {
  if ((self = [super init])) _timeInterval = seconds;
  return self;
}
- (double)_apxStep:(double)frame { return _timeInterval > frame ? _timeInterval : frame; }
@end
@implementation VNVideoProcessorRequestProcessingOptions
- (id)copyWithZone:(NSZone *)zone {
  VNVideoProcessorRequestProcessingOptions *o = [VNVideoProcessorRequestProcessingOptions new];
  o.cadence = _cadence;
  return o;
}
@end

@implementation VNVideoProcessor {
  NSURL *_url;
  NSMapTable<VNRequest *, VNVideoProcessorRequestProcessingOptions *> *_requests;
  _Atomic BOOL _cancelled;
}
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [super init])) {
    _url = [url copy];
    _requests = [NSMapTable strongToStrongObjectsMapTable];
  }
  return self;
}
- (BOOL)addRequest:(VNRequest *)request processingOptions:(VNVideoProcessorRequestProcessingOptions *)options error:(NSError **)error {
  @synchronized(self) { [_requests setObject:[options copy] ?: [VNVideoProcessorRequestProcessingOptions new] forKey:request]; }
  return YES;
}
- (BOOL)removeRequest:(VNRequest *)request error:(NSError **)error {
  BOOL found;
  @synchronized(self) {
    found = [_requests objectForKey:request] != nil;
    [_requests removeObjectForKey:request];
  }
  if (!found && error) *error = apx_vision_error(VNErrorInvalidArgument, @"The request was not added to the video processor.");
  return found;
}
- (void)cancel { _cancelled = YES; }
- (BOOL)analyzeTimeRange:(CMTimeRange)range error:(NSError **)error {
  _cancelled = NO;
  AVURLAsset *film = [AVURLAsset URLAssetWithURL:_url options:nil];
  AVAssetTrack *track = [film tracksWithMediaType:AVMediaTypeVideo].firstObject;
  double end = CMTimeGetSeconds(film.duration), at = CMTIME_IS_NUMERIC(range.start) ? CMTimeGetSeconds(range.start) : 0, length = CMTimeGetSeconds(range.duration);
  if (!track || !(end > 0)) {
    if (error) *error = apx_vision_error(VNErrorIOError, @"The film cannot be read.");
    return NO;
  }
  at = MAX(at, 0);
  if (CMTIME_IS_NUMERIC(range.duration)) end = MIN(end, at + length);
  double frame = track.nominalFrameRate > 0 ? 1 / MIN(track.nominalFrameRate, 240) : 1.0 / 30;
  AVAssetImageGenerator *pictures = [AVAssetImageGenerator assetImageGeneratorWithAsset:film];
  pictures.appliesPreferredTrackTransform = YES;
  pictures.requestedTimeToleranceBefore = pictures.requestedTimeToleranceAfter = kCMTimeZero;
  NSMapTable *due = [NSMapTable strongToStrongObjectsMapTable];  // when each request gets its next frame
  for (long i = 0; at + i * frame < end - 1e-6; i++) @autoreleasepool {
    double t = at + i * frame;
    if (_cancelled) {
      if (error) *error = apx_vision_error(VNErrorRequestCancelled, @"The analysis was cancelled.");
      return NO;
    }
    NSMutableArray *now = [NSMutableArray new];
    @synchronized(self) {
      for (VNRequest *r in _requests) {
        if ([[due objectForKey:r] doubleValue] > t + 1e-6) continue;
        VNVideoProcessorCadence *c = [_requests objectForKey:r].cadence;
        [due setObject:@(t + (c ? [c _apxStep:frame] : frame)) forKey:r];
        [now addObject:r];
      }
    }
    if (!now.count) continue;
    NSError *why = nil;
    CGImageRef picture = [pictures copyCGImageAtTime:CMTimeMakeWithSeconds(t, 600000) actualTime:NULL error:&why];
    BOOL done = picture && [[[VNImageRequestHandler alloc] initWithCGImage:picture options:@{}] performRequests:now error:&why];
    CGImageRelease(picture);
    if (!done) {
      if (error) *error = why;
      return NO;
    }
  }
  return YES;
}
@end
