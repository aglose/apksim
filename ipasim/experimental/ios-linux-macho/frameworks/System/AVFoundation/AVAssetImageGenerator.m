// Single pictures of a film.
#import "Film.h"

@implementation AVAssetImageGenerator {
  int _round;  // all requests of earlier rounds are cancelled
  ApxFilm *_film;
  ApxComposedFilm *_composed;  // instead
  NSLock *_one;  // whoever makes a picture
}
+ (instancetype)assetImageGeneratorWithAsset:(AVAsset *)asset { return [[self alloc] initWithAsset:asset]; }
- (instancetype)initWithAsset:(AVAsset *)asset {
  if ((self = [super init])) {
    _asset = asset;
    _requestedTimeToleranceBefore = _requestedTimeToleranceAfter = kCMTimePositiveInfinity;
    _one = [NSLock new];
  }
  return self;
}
- (NSError *)_apxFail {  // why there can be no picture; waits for the asset
  if (![_asset _apxWait]) return (_asset ? _asset->_error : nil) ?: ApxMediaError(AVErrorUnknown, @"The operation could not be completed", @"The media is not loaded.");
  if (_asset->_problem) return _asset->_problem;
  if (!_asset._apxPicture) return ApxMediaError(AVErrorNoImageAtTime, @"Cannot Create Image", @"There is no picture in this media.");
  if (apx_is_main_thread() && _asset._apxNeedsMain) {  // on a phone the app would hang here
    apx_gap("AVFoundation: a picture that is asked for on the main thread, while the film's resource loader needs that thread to load it");
    return ApxMediaError(AVErrorUnknown, @"The operation could not be completed", @"The media cannot be read on this thread.");
  }
  if (_videoComposition || _asset._apxComposed) {
    NSArray *tracks = _videoComposition ? [_asset tracksWithMediaType:AVMediaTypeVideo] : @[ _asset._apxPicture ];
    if (!_composed) _composed = [[ApxComposedFilm alloc] initWithAsset:_asset tracks:tracks composition:_videoComposition];
    return nil;
  }
  if (!_film) _film = [[ApxFilm alloc] initWithAsset:_asset track:_asset._apxPicture];
  return _film ? nil : ApxMediaError(AVErrorDecoderNotFound, @"Cannot Decode", @"The decoder required for this media cannot be found.");
}
// UNDOCUMENTED: which picture it is within the tolerances. Here the key picture before the time, which needs no other one; else the exact one.
- (CGImageRef)_apxCopyAt:(CMTime)time actual:(CMTime *)actual error:(NSError **)error {
  [_one lock];
  NSError *wrong = CMTIME_IS_NUMERIC(time) ? [self _apxFail] : ApxMediaError(AVErrorNoImageAtTime, @"Cannot Create Image", @"The time is not valid.");
  CGImageRef image = NULL;
  ApxFilmPicture *p = nil;
  if (!wrong && _composed) {  // the exact one: any other would have to be drawn as well
    @try {
      p = [_composed pictureAt:MAX(0, CMTimeGetSeconds(time)) early:nil];
    } @catch (NSException *e) {
      wrong = ApxMediaRaised(e);
    }
    image = [p copyImageTurned:_appliesPreferredTrackTransform && !_videoComposition ? _asset._apxPicture : nil within:_maximumSize];
    if (!image && !wrong) wrong = _composed.error ?: ApxMediaError(AVErrorDecodeFailed, @"Cannot Decode", @"The picture could not be decoded.");
  } else if (!wrong) {
    double at = MAX(0, CMTimeGetSeconds(time)), before = CMTIME_IS_NUMERIC(_requestedTimeToleranceBefore) ? CMTimeGetSeconds(_requestedTimeToleranceBefore) : INFINITY;
    @try {
      p = [_film keyPictureAt:at notBefore:at - before] ?: [_film pictureAt:at early:nil];
    } @catch (NSException *e) {
      wrong = ApxMediaRaised(e);
    }
    // When nothing near it can be decoded, the film gives the nearest picture it has, which may be one of an earlier request.
    double after = CMTIME_IS_NUMERIC(_requestedTimeToleranceAfter) ? CMTimeGetSeconds(_requestedTimeToleranceAfter) : INFINITY, its = p ? CMTimeGetSeconds(p->_time) : 0;
    if (p && p->_rank != [_film.samples rankAt:at] && !(its >= at - before - 1e-6 && its <= at + after + 1e-6)) p = nil;
    image = [p copyImageTurned:_appliesPreferredTrackTransform ? _asset._apxPicture : nil within:_maximumSize];
    if (!image && !wrong) wrong = _film.error ?: ApxMediaError(AVErrorDecodeFailed, @"Cannot Decode", @"The picture could not be decoded.");
  }
  [_one unlock];
  if (actual) *actual = image ? p->_time : kCMTimeInvalid;
  if (error) *error = wrong;
  return image;
}
- (void)setVideoComposition:(AVVideoComposition *)composition {
  [_one lock];
  _videoComposition = [composition copy];
  _composed = nil;
  [_one unlock];
}
- (id<AVVideoCompositing>)customVideoCompositor { return _composed.compositor; }
- (CGImageRef)copyCGImageAtTime:(CMTime)time actualTime:(CMTime *)actual error:(NSError **)error { return [self _apxCopyAt:time actual:actual error:error]; }
- (void)generateCGImagesAsynchronouslyForTimes:(NSArray<NSValue *> *)times completionHandler:(AVAssetImageGeneratorCompletionHandler)handler {
  int round = __atomic_load_n(&_round, __ATOMIC_SEQ_CST);
  NSArray *all = [times copy];
  [_asset _apxLoad:^{
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      for (NSValue *time in all) @autoreleasepool {
        BOOL cancelled = round != __atomic_load_n(&self->_round, __ATOMIC_SEQ_CST);
        CMTime actual = kCMTimeInvalid;
        NSError *e = nil;
        CGImageRef image = cancelled ? NULL : [self _apxCopyAt:time.CMTimeValue actual:&actual error:&e];
        handler(time.CMTimeValue, image, actual, cancelled ? AVAssetImageGeneratorCancelled : image ? AVAssetImageGeneratorSucceeded : AVAssetImageGeneratorFailed, e);
        CGImageRelease(image);
      }
    });
  }];
}
- (void)generateCGImageAsynchronouslyForTime:(CMTime)time completionHandler:(void (^)(CGImageRef, CMTime, NSError *))handler {
  [self generateCGImagesAsynchronouslyForTimes:@[ [NSValue valueWithCMTime:time] ]
                             completionHandler:^(CMTime asked, CGImageRef image, CMTime actual, AVAssetImageGeneratorResult result, NSError *error) {
                               handler(image, actual, image ? nil : error ?: ApxMediaError(AVErrorOperationCancelled, @"Operation Cancelled", @"The picture was cancelled."));
                             }];
}
- (void)cancelAllCGImageGeneration { __atomic_add_fetch(&_round, 1, __ATOMIC_SEQ_CST); }
@end
