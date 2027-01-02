// Sample buffers of the app's own: pictures and sounds that go by a timebase, and the synchronizer that several of them go by.
#import "AVSampleBufferRenderer.h"
#include <VideoToolbox/VideoToolbox.h>
#import "../../QuartzCore/QuartzCore_Private.h"
#import "../../CoreGraphics/CGPrivate.h"
#import "../../CoreImage/Barcode_Private.h"
#import "TimeObserver.h"
#import "SoundOutput.h"
#import "SoundReader.h"

#define K(type, name) type const name = @ #name;
K(NSNotificationName, AVSampleBufferDisplayLayerReadyForDisplayDidChangeNotification)
K(NSNotificationName, AVSampleBufferRenderSynchronizerRateDidChangeNotification)
K(NSNotificationName, AVSampleBufferVideoRendererDidFailToDecodeNotification)
K(NSNotificationName, AVSampleBufferVideoRendererRequiresFlushToResumeDecodingDidChangeNotification)
K(NSNotificationName, AVSampleBufferAudioRendererWasFlushedAutomaticallyNotification)
K(NSString *, AVSampleBufferVideoRendererDidFailToDecodeNotificationErrorKey)
K(NSString *, AVSampleBufferAudioRendererFlushTimeKey)

static CMTime timeOf(double seconds) { return isfinite(seconds) ? CMTimeMakeWithSeconds(seconds, 1000000000) : kCMTimeInvalid; }

// ---- Time ----
@implementation ApxSampleClock {
  id _base;
  dispatch_queue_t _queue;
  dispatch_source_t _timer;
  dispatch_block_t _alarm, _changed;
  id _jumps, _rates;
}
- (instancetype)initWithAlarm:(dispatch_block_t)alarm changed:(dispatch_block_t)changed {
  if ((self = [super init])) {
    _alarm = alarm;
    _changed = changed;
    _queue = dispatch_queue_create("apksim.samples.clock", NULL);
  }
  return self;
}
- (void)dealloc { [self leave]; }
- (void)leave {  // locked, or nobody else has it
  if (!_base) return;
  CMTimebaseRemoveTimerDispatchSource((__bridge CMTimebaseRef)_base, _timer);
  dispatch_source_cancel(_timer);
  [NSNotificationCenter.defaultCenter removeObserver:_jumps];
  [NSNotificationCenter.defaultCenter removeObserver:_rates];
}
- (CMTimebaseRef)timebase {
  @synchronized(self) {
    return (__bridge CMTimebaseRef)_base;
  }
}
- (void)use:(CMTimebaseRef)timebase {
  @synchronized(self) {
    [self leave];
    _base = (__bridge id)timebase;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_event_handler(_timer, _alarm);
    CMTimebaseAddTimerDispatchSource(timebase, _timer);
    dispatch_resume(_timer);
    dispatch_queue_t queue = _queue;
    dispatch_block_t changed = _changed;
    void (^told)(NSNotification *) = ^(NSNotification *n) { dispatch_async(queue, changed); };  // whoever set it may hold a lock
    _jumps = [NSNotificationCenter.defaultCenter addObserverForName:(__bridge NSString *)kCMTimebaseNotification_TimeJumped object:_base queue:nil usingBlock:told];
    _rates = [NSNotificationCenter.defaultCenter addObserverForName:(__bridge NSString *)kCMTimebaseNotification_EffectiveRateChanged object:_base queue:nil usingBlock:told];
  }
  dispatch_async(_queue, _changed);
}
- (double)now {
  @synchronized(self) {
    CMTime t = CMTimebaseGetTime((__bridge CMTimebaseRef)_base);
    return CMTIME_IS_NUMERIC(t) ? CMTimeGetSeconds(t) : NAN;
  }
}
- (double)rate {
  @synchronized(self) {
    return CMTimebaseGetEffectiveRate((__bridge CMTimebaseRef)_base);
  }
}
- (void)aim:(double)seconds {
  @synchronized(self) {
    CMTimebaseSetTimerDispatchSourceNextFireTime((__bridge CMTimebaseRef)_base, _timer, timeOf(seconds), 0);
  }
}
@end
static id newBase(CMTime time, double rate) {
  CMTimebaseRef t = NULL;
  CMTimebaseCreateWithSourceClock(NULL, CMClockGetHostTimeClock(), &t);
  CMTimebaseSetRateAndAnchorTime(t, rate, time, time);
  return CFBridgingRelease(t);
}

// ---- Asking for more ----
@implementation ApxSampleRequest {
  BOOL (^_ready)(void);
  dispatch_queue_t _queue;
  dispatch_block_t _block;
  BOOL _asked;
  unsigned _number;  // of what is asked for: a call that is on its way to an earlier block's queue is not for the present one
}
- (instancetype)initWithReady:(BOOL (^)(void))ready {
  if ((self = [super init])) _ready = ready;
  return self;
}
- (void)on:(dispatch_queue_t)queue call:(dispatch_block_t)block {
  @synchronized(self) {
    _queue = queue;
    _block = [block copy];
    _number++;
    _asked = NO;
  }
  [self kick];
}
- (void)stop {
  @synchronized(self) {
    _queue = nil;
    _block = nil;
    _number++;
    _asked = NO;
  }
}
- (void)kick {
  if (!_ready()) return;
  dispatch_queue_t queue;
  unsigned number;
  @synchronized(self) {
    if (!_block || _asked) return;
    _asked = YES;
    queue = _queue;
    number = _number;
  }
  dispatch_async(queue, ^{
    dispatch_block_t block;
    @synchronized(self) {
      if (number != self->_number) return;
      block = self->_block;
    }
    block();
    @synchronized(self) {
      if (number != self->_number) return;
      self->_asked = NO;
    }
    // UNDOCUMENTED: how soon it is called again when it left without having filled the queue. An app that waits for data itself is not to be called all the time.
    if (self->_ready()) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC), queue, ^{ [self kick]; });
  });
}
@end

// ---- Pictures ----
@implementation AVVideoPerformanceMetrics {
 @package
  NSInteger _dropped, _broken, _all;
  double _late;
}
- (NSInteger)totalNumberOfFrames { return _all; }
- (NSInteger)numberOfDroppedFrames { return _dropped; }
- (NSInteger)numberOfCorruptedFrames { return _broken; }
- (NSInteger)numberOfFramesDisplayedUsingOptimizedCompositing { return 0; }
- (NSTimeInterval)totalAccumulatedFrameDelay { return _late; }
@end

@interface ApxSamplePicture : NSObject {
 @package
  double _at;       // -INFINITY: at once
  BOOL _hidden;
  BOOL _behind;     // its time is before that of what is seen: only for when the time runs backwards
  BOOL _lost;       // counted as dropped, until it is seen after all
  id _pixels;       // nil: from then on nothing is seen
  CGImageRef _image;
  CGSize _size;     // as it is shown
  CGRect _clean;    // the part of the pixels that is; null: all of them
  NSUInteger _round;
}
@end
@implementation ApxSamplePicture
- (void)dealloc { CGImageRelease(_image); }
@end

enum { AHEAD = 4, ROOM = 24 };  // pictures that wait decoded; samples that wait before the app is told to hold back. UNDOCUMENTED, how many on a phone
static const double ALIVE = 1;  // seconds: a stream whose last picture is not older than that goes on

@interface AVSampleBufferVideoRenderer () {
 @package
  NSCondition *_change;  // guards all that follows, down to _metrics
  NSMutableArray *_queue;                       // samples, in the order in which they came
  NSMutableArray<ApxSamplePicture *> *_ready;   // pictures that wait for their time, the earliest first
  ApxSamplePicture *_now;                       // what is to be seen
  ApxSamplePicture *_drawn;
  AVQueuedSampleBufferRenderingStatus _status;
  NSError *_error;
  BOOL _needsFlush, _working, _again;           // _again: a new decoder comes first
  NSUInteger _round;                            // another one after each flush
  NSMutableArray<NSNumber *> *_owed;            // the times of what the decoder has and has not given back
  double _came;                                 // when the last sample did, on apx_now()'s clock
  ApxSamplePicture *_offered;                   // to the clock of the screen, before the drawing _offeredAt
  unsigned _offeredAt;
  AVVideoPerformanceMetrics *_metrics;
  id _format;                                   // the worker's, as the next one
  VTDecompressionSessionRef _session;
  NSMutableSet<ApxSamplePicture *> *_inside;    // what the session has; the worker's
  dispatch_queue_t _worker;
  ApxSampleClock *_clock;
  NSLock *_passes;                              // one pass at a time, from the look at the clock to the next alarm
  ApxSampleRequest *_request;
  id _control;                                  // the layer's timebase
  __weak AVSampleBufferRenderSynchronizer *_synchronizer;
  __weak AVSampleBufferDisplayLayer *_layer;
  id _background;
}
@end
@interface AVSampleBufferDisplayLayer ()
- (void)_apxSees;
- (void)_apxWill:(NSString *)key;
- (void)_apxDid:(NSString *)key;
@end

static id attached(CMSampleBufferRef b, CFStringRef key) {  // to its first sample
  NSArray *all = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, false);
  return [all.firstObject objectForKey:(__bridge id)key];
}
static BOOL marked(CMSampleBufferRef b, CFStringRef key) { return [(__bridge id)CMGetAttachment(b, key, NULL) boolValue]; }

@implementation AVSampleBufferVideoRenderer
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _change = [NSCondition new];
  _queue = [NSMutableArray array];
  _ready = [NSMutableArray array];
  _owed = [NSMutableArray array];
  _inside = [NSMutableSet set];
  _passes = [NSLock new];
  _metrics = [AVVideoPerformanceMetrics new];
  _worker = dispatch_queue_create("apksim.samples.pictures", NULL);
  __weak AVSampleBufferVideoRenderer *weak = self;
  _clock = [[ApxSampleClock alloc] initWithAlarm:^{ [weak _apxPass]; } changed:^{ [weak _apxPass]; [weak _apxTell:YES]; }];
  _request = [[ApxSampleRequest alloc] initWithReady:^BOOL { return weak.readyForMoreMediaData; }];
  [self _apxChooseBase];
  // "When your app enters a state where using a video decoder resources is not permissible". UNDOCUMENTED: which states, and the error. It is the background here.
  _background = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
    AVSampleBufferVideoRenderer *me = weak;
    if (!me) return;
    [me->_change lock];
    BOOL decodes = me->_session != NULL && !me->_needsFlush;
    [me->_change unlock];
    if (decodes) [me _apxFail:ApxMediaError(AVErrorOperationInterrupted, @"Operation Interrupted", @"The app is in the background.") sample:NO];
  }];
  return self;
}
- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:_background];
  if (_session) {
    VTDecompressionSessionInvalidate(_session);
    CFRelease(_session);
  }
}
- (void)_apxLayer:(AVSampleBufferDisplayLayer *)layer { _layer = layer; }

// ---- Which time it goes by ----
- (ApxSampleClock *)_apxClock { return _clock; }
- (AVSampleBufferRenderSynchronizer *)_apxSynchronizer { return _synchronizer; }
- (CMTimebaseRef)timebase { return _clock.timebase; }
- (void)_apxChooseBase {
  AVSampleBufferRenderSynchronizer *s = _synchronizer;
  // By itself it goes by the host's time.
  id own = s || _control ? nil : newBase(CMClockGetTime(CMClockGetHostTimeClock()), 1);
  [_clock use:s ? s.timebase : (__bridge CMTimebaseRef)(_control ?: own)];
}
- (void)_apxGoesTo:(AVSampleBufferRenderSynchronizer *)s {
  _synchronizer = s;
  [self _apxChooseBase];
}
- (void)_apxControl:(CMTimebaseRef)t {
  _control = (__bridge id)t;
  if (!_synchronizer) [self _apxChooseBase];
}

// ---- What the app gives and asks ----
- (BOOL)isReadyForMoreMediaData {
  [_change lock];
  BOOL ready = _queue.count < ROOM && _status != AVQueuedSampleBufferRenderingStatusFailed;
  [_change unlock];
  return ready;
}
- (BOOL)hasSufficientMediaDataForReliablePlaybackStart {  // UNDOCUMENTED: how much that is
  [_change lock];
  BOOL enough = (_now && _now->_round == _round) || _ready.count > 0;  // after a flush the old picture may still be seen
  [_change unlock];
  return enough;
}
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block { [_request on:queue call:block]; }
- (void)stopRequestingMediaData { [_request stop]; }
- (AVQueuedSampleBufferRenderingStatus)status {
  [_change lock];
  AVQueuedSampleBufferRenderingStatus s = _status;
  [_change unlock];
  return s;
}
- (NSError *)error {
  [_change lock];
  NSError *e = _error;
  [_change unlock];
  return e;
}
- (BOOL)requiresFlushToResumeDecoding {
  [_change lock];
  BOOL needs = _needsFlush;
  [_change unlock];
  return needs;
}
- (void)_apxStatus:(AVQueuedSampleBufferRenderingStatus)status error:(NSError *)error {
  if (self.status == status) return;
  AVSampleBufferDisplayLayer *layer = _layer;
  for (NSString *key in @[ @"error", @"status" ]) {
    [self willChangeValueForKey:key];
    [layer _apxWill:key];
  }
  [_change lock];
  _status = status;
  _error = error;
  [_change broadcast];
  [_change unlock];
  for (NSString *key in @[ @"status", @"error" ]) {
    [layer _apxDid:key];
    [self didChangeValueForKey:key];
  }
}
- (void)_apxNeedsFlush:(BOOL)needs {
  [_change lock];
  BOOL other = needs != _needsFlush;
  _needsFlush = needs;
  [_change unlock];
  if (!other) return;
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  [center postNotificationName:AVSampleBufferVideoRendererRequiresFlushToResumeDecodingDidChangeNotification object:self];
  if (_layer) [center postNotificationName:AVSampleBufferDisplayLayerRequiresFlushToResumeDecodingDidChangeNotification object:_layer];
}
// UNDOCUMENTED: that one damaged sample is enough to fail, and that nothing is taken from then on until a flush.
- (void)_apxFail:(NSError *)error sample:(BOOL)sample {
  [_change lock];
  if (sample) _metrics->_broken++;
  [_queue removeAllObjects];
  [_owed removeAllObjects];
  [_change unlock];
  if (!sample) [self _apxNeedsFlush:YES];
  [self _apxStatus:AVQueuedSampleBufferRenderingStatusFailed error:error];
  if (!sample) return;
  AVSampleBufferDisplayLayer *layer = _layer;
  ApxOnMain(^{
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center postNotificationName:AVSampleBufferVideoRendererDidFailToDecodeNotification object:self userInfo:@{AVSampleBufferVideoRendererDidFailToDecodeNotificationErrorKey : error}];
    if (layer)
      [center postNotificationName:AVSampleBufferDisplayLayerFailedToDecodeNotification object:layer
                          userInfo:@{AVSampleBufferDisplayLayerFailedToDecodeNotificationErrorKey : error}];
  });
}
- (void)enqueueSampleBuffer:(CMSampleBufferRef)b {
  if (!b) [NSException raise:NSInvalidArgumentException format:@"*** -[%@ enqueueSampleBuffer:]: the sample buffer is NULL", self.class];
  if (self.status == AVQueuedSampleBufferRenderingStatusUnknown) [self _apxStatus:AVQueuedSampleBufferRenderingStatusRendering error:nil];
  [_change lock];
  if (_status != AVQueuedSampleBufferRenderingStatusFailed) {
    [_queue addObject:(__bridge id)b];
    _came = apx_now();
  }
  [_change unlock];
  [self _apxWork];
}
- (void)flush { [self flushWithRemovalOfDisplayedImage:NO completionHandler:nil]; }
- (void)flushWithRemovalOfDisplayedImage:(BOOL)remove completionHandler:(void (^)(void))done {
  [_passes lock];
  [_change lock];
  _round++;
  [_queue removeAllObjects];
  [_ready removeAllObjects];
  [_owed removeAllObjects];
  _again = YES;
  if (remove) _now = nil;
  [_change broadcast];
  [_change unlock];
  [_clock aim:NAN];
  [_passes unlock];
  [self _apxNeedsFlush:NO];
  [self _apxStatus:AVQueuedSampleBufferRenderingStatusUnknown error:nil];
  if (remove) [self _apxTell:YES];
  if (done) dispatch_async(_worker, ^{ ApxOnMain(done); });  // UNDOCUMENTED: on which queue
  [_request kick];
}
// Hints: a phone may show pictures sooner with them.
- (void)expectMinimumUpcomingSampleBufferPresentationTime:(CMTime)time {}
- (void)expectMonotonicallyIncreasingUpcomingSampleBufferPresentationTimes {}
- (void)resetUpcomingSampleBufferPresentationTimeExpectations {}
- (CVPixelBufferRef)copyDisplayedPixelBuffer {
  [_change lock];
  id pixels = _now ? _now->_pixels : nil;
  [_change unlock];
  return (CVPixelBufferRef)CFBridgingRetain(pixels);
}
- (void)loadVideoPerformanceMetricsWithCompletionHandler:(void (^)(AVVideoPerformanceMetrics *))done {
  AVVideoPerformanceMetrics *m = [AVVideoPerformanceMetrics new];
  [_change lock];
  m->_all = _metrics->_all;
  m->_dropped = _metrics->_dropped;
  m->_broken = _metrics->_broken;
  m->_late = _metrics->_late;
  [_change unlock];
  ApxOnMain(^{ done(m); });
}

// ---- The worker: decodes a few pictures ahead ----
static void lose(AVSampleBufferVideoRenderer *r, ApxSamplePicture *p) {  // locked
  if (!p->_lost) r->_metrics->_dropped++;
  p->_lost = YES;
}
static BOOL hungry(AVSampleBufferVideoRenderer *r) {  // locked
  NSUInteger n = 0;
  for (ApxSamplePicture *p in r->_ready) n += !p->_behind;
  return n < AHEAD;
}
- (void)_apxWork {
  [_change lock];
  BOOL starts = !_working && _queue.count && hungry(self);
  if (starts) _working = YES;
  [_change unlock];
  if (starts) dispatch_async(_worker, ^{ [self _apxDecodeAll]; });
}
- (void)_apxDecodeAll {
  for (;;) @autoreleasepool {
    [_change lock];
    id sample = hungry(self) && _status != AVQueuedSampleBufferRenderingStatusFailed ? _queue.firstObject : nil;
    if (sample) [_queue removeObjectAtIndex:0];
    else _working = NO;
    NSUInteger round = _round;
    BOOL again = _again, owed = !sample && !_queue.count && _owed.count;
    _again = NO;
    [_change broadcast];
    [_change unlock];
    if (again) [self _apxForget];
    if (!sample) {
      // The last pictures of a stream with B-frames: its decoder keeps them, as it does not know that nothing follows.
      if (owed) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), _worker, ^{ [self _apxFinish:round]; });
      [_request kick];
      return;
    }
    [self _apxTake:(__bridge CMSampleBufferRef)sample round:round];
    [_request kick];
  }
}
- (void)_apxForget {
  _format = nil;
  if (!_session) return;
  VTDecompressionSessionInvalidate(_session);
  [_change lock];
  VTDecompressionSessionRef old = _session;
  _session = NULL;
  [_change unlock];
  CFRelease(old);
  [_inside removeAllObjects];  // nobody hears of these any more
}
- (void)_apxFinish:(NSUInteger)round {
  [_change lock];
  BOOL still = round == _round && !_queue.count && _owed.count && !_working;
  [_change unlock];
  if (still && _session) VTDecompressionSessionFinishDelayedFrames(_session);
  if (!still) return;
  [_change lock];
  if (round == _round) [_owed removeAllObjects];
  [_change broadcast];
  [_change unlock];
}
static void came(void *me, void *context, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef pixels, CMTime at, CMTime length) {
  ApxSamplePicture *p = (__bridge ApxSamplePicture *)context;
  AVSampleBufferVideoRenderer *r = (__bridge AVSampleBufferVideoRenderer *)me;
  [r->_inside removeObject:p];
  p->_pixels = (__bridge id)pixels;
  [r _apxGot:p status:status];
}
static CGSize shownSize(CMVideoFormatDescriptionRef format, CVPixelBufferRef pixels) {
  CGSize s = format ? CMVideoFormatDescriptionGetPresentationDimensions(format, true, true) : CGSizeZero;
  if (s.width > 0 && s.height > 0) return s;
  return pixels ? CGSizeMake(CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels)) : CGSizeZero;
}
static CGRect cleanPart(CMVideoFormatDescriptionRef format) {
  CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(format);
  CGRect r = CMVideoFormatDescriptionGetCleanAperture(format, true);
  return CGRectEqualToRect(r, CGRectMake(0, 0, d.width, d.height)) ? CGRectNull : r;
}
- (void)_apxTake:(CMSampleBufferRef)b round:(NSUInteger)round {
  CMItemCount n = CMSampleBufferGetNumSamples(b);
  if (n > 1 && !CMSampleBufferMakeDataReady(b)) {
    // What the buffer says as a whole of the decoder counts before its first picture, and behind its last one.
    BOOL anew = marked(b, kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding), drain = marked(b, kCMSampleBufferAttachmentKey_DrainAfterDecoding);
    if (!CMSampleBufferCallBlockForEachSample(b, ^OSStatus(CMSampleBufferRef one, CMItemCount i) {
          if (anew && !i) CMSetAttachment(one, kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding, kCFBooleanTrue, kCMAttachmentMode_ShouldNotPropagate);
          if (drain && i == n - 1) CMSetAttachment(one, kCMSampleBufferAttachmentKey_DrainAfterDecoding, kCFBooleanTrue, kCMAttachmentMode_ShouldNotPropagate);
          [self _apxTake:one round:round];
          return 0;
        })) return;
  }
  CMTime at = CMSampleBufferGetOutputPresentationTimeStamp(b);
  ApxSamplePicture *p = [ApxSamplePicture new];
  p->_round = round;
  p->_hidden = [attached(b, kCMSampleAttachmentKey_DoNotDisplay) boolValue];
  p->_at = [attached(b, kCMSampleAttachmentKey_DisplayImmediately) boolValue] ? -INFINITY : CMTIME_IS_NUMERIC(at) ? CMTimeGetSeconds(at) : -INFINITY;
  if (!CMSampleBufferGetNumSamples(b)) {
    if (marked(b, kCMSampleBufferAttachmentKey_EmptyMedia)) [self _apxGot:p status:0];
    return;
  }
  CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(b);
  CVPixelBufferRef pixels = CMSampleBufferGetImageBuffer(b);
  p->_size = shownSize(format, pixels);
  p->_clean = format ? cleanPart(format) : CGRectNull;
  [_change lock];
  if (!p->_hidden) _metrics->_all++;
  [_change unlock];
  if (pixels) {
    p->_pixels = (__bridge id)pixels;
    [self _apxGot:p status:0];
    return;
  }
  if (CMSampleBufferMakeDataReady(b) || !format) {
    [self _apxFail:ApxMediaError(AVErrorDecodeFailed, @"Cannot Decode", @"The media data could not be decoded. It may be damaged.") sample:YES];
    return;
  }
  BOOL anew = marked(b, kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding);
  if (_session && (anew || !CMFormatDescriptionEqual((__bridge CMFormatDescriptionRef)_format, format))) {
    VTDecompressionSessionFinishDelayedFrames(_session);
    [self _apxForget];
  }
  if (!_session) {
    NSDictionary *wanted = @{(__bridge id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA)};
    VTDecompressionOutputCallbackRecord back = {came, (__bridge void *)self};
    VTDecompressionSessionRef s = NULL;
    if (VTDecompressionSessionCreate(NULL, format, NULL, (__bridge CFDictionaryRef)wanted, &back, &s)) {
      [self _apxFail:ApxMediaError(AVErrorDecoderNotFound, @"Cannot Decode", @"The decoder required for this media cannot be found.") sample:YES];
      return;
    }
    [_change lock];
    _session = s;
    [_change unlock];
    _format = (__bridge id)format;
  }
  [_change lock];
  if (round == _round) [_owed addObject:@(p->_at)];
  [_change unlock];
  [_inside addObject:p];
  VTDecompressionSessionDecodeFrame(_session, b, kVTDecodeFrame_EnableTemporalProcessing | (p->_hidden ? kVTDecodeFrame_DoNotOutputFrame : 0), (__bridge void *)p, NULL);
  if (_session && marked(b, kCMSampleBufferAttachmentKey_DrainAfterDecoding)) VTDecompressionSessionFinishDelayedFrames(_session);
}
- (void)_apxGot:(ApxSamplePicture *)p status:(OSStatus)status {
  if (!status && p->_pixels && !p->_hidden) p->_image = apx_image_of_pixels((__bridge CVPixelBufferRef)p->_pixels);
  if (p->_image && !CGRectIsNull(p->_clean)) {
    CGImageRef part = CGImageCreateWithImageInRect(p->_image, p->_clean);
    if (part) {
      CGImageRelease(p->_image);
      p->_image = part;
    }
  }
  [_change lock];
  BOOL fine = p->_round == _round;
  NSUInteger i = [_owed indexOfObject:@(p->_at)];
  if (fine && i != NSNotFound) [_owed removeObjectAtIndex:i];
  fine = fine && _status != AVQueuedSampleBufferRenderingStatusFailed;
  if (fine && !status && !p->_hidden) {
    if (isinf(p->_at)) {  // it takes the place of all that came before
      for (ApxSamplePicture *q in _ready) lose(self, q);
      [_ready removeAllObjects];
      _now = p;
    } else {
      NSUInteger n = _ready.count;
      while (n && _ready[n - 1]->_at > p->_at) n--;
      [_ready insertObject:p atIndex:n];
    }
  }
  [_change broadcast];
  [_change unlock];
  if (!fine) return;
  if (status) {
    [self _apxFail:ApxMediaError(AVErrorDecodeFailed, @"Cannot Decode", @"The media data could not be decoded. It may be damaged.") sample:YES];
    return;
  }
  if (p->_hidden) return;
  [self _apxPass];
  AVSampleBufferRenderSynchronizer *s = _synchronizer;
  if (s) ApxSampleMoreSufficient(s);
}
// Time has passed, or a picture is there: finds what is to be seen now, and the next alarm. Any thread.
- (void)_apxPass {
  [_passes lock];
  double now = _clock.now, rate = _clock.rate;
  [_change lock];
  ApxSamplePicture *before = _now;
  // A timer may come a little early.
  // Backwards, the picture of a time is still the latest one that is not behind it; those behind it are over, and the ones before it are to come.
  if (rate < 0) {
    NSUInteger n = _ready.count, all = n;
    while (n && _ready[n - 1]->_at > now + 1e-6) n--;
    BOOL none = !_now || isinf(_now->_at);
    ApxSamplePicture *best = n && (none || _now->_at > now + 1e-6 || _ready[n - 1]->_at > _now->_at) ? _ready[n - 1] : !n && all && (none || _now->_at > _ready[0]->_at) ? _ready[0] : nil;
    NSUInteger from = best && n ? n - 1 : n;
    for (NSUInteger i = from; i < all; i++) if (_ready[i] != best) lose(self, _ready[i]);
    [_ready removeObjectsInRange:NSMakeRange(from, all - from)];
    if (best) _now = best;
    if (best && best->_lost) best->_lost = NO, _metrics->_dropped--;
    for (ApxSamplePicture *p in _ready) p->_behind = p->_at < _now->_at;
  } else if (rate == 0) {
    // While the time stands still nobody knows which way it will go. A picture that comes late is not seen for being the last one, and is kept.
    NSUInteger n = 0;
    while (n < _ready.count && _ready[n]->_at <= now + 1e-6) n++;
    if (n && (!_now || isinf(_now->_at) || _now->_at > now + 1e-6 || _ready[n - 1]->_at >= _now->_at)) {
      _now = _ready[--n];
      if (_now->_lost) _now->_lost = NO, _metrics->_dropped--;
      [_ready removeObjectAtIndex:n];
    }
    for (NSUInteger i = 0; i < n; i++) _ready[i]->_behind = YES, lose(self, _ready[i]);
    for (; n > AHEAD; n--) [_ready removeObjectAtIndex:0];
  } else {
    // What the time has passed already does not come back, but where it has jumped to before what is seen.
    while (_ready.count && _ready[0]->_behind && _now && _now->_at <= now + 1e-6) {
      lose(self, _ready[0]);
      [_ready removeObjectAtIndex:0];
    }
    while (_ready.count && _ready[0]->_at <= now + 1e-6) {
      if (_now != before && _now->_pixels) _metrics->_dropped++;
      _now = _ready[0];
      if (_now->_lost) _now->_lost = NO, _metrics->_dropped--;
      [_ready removeObjectAtIndex:0];
    }
  }
  if (_now != before && _now && !isinf(_now->_at) && rate > 0) _metrics->_late += MAX(0, (now - _now->_at) / rate);
  BOOL other = _now != before || _now != _drawn;
  double next = NAN;
  if (rate < 0) next = _ready.count ? _ready.lastObject->_at : NAN;
  else for (ApxSamplePicture *p in _ready) if (!p->_behind) { next = p->_at; break; }
  if (rate < 0 && _now && !isinf(_now->_at)) next = _now->_at - 2e-6 < now ? _now->_at - 2e-6 : NAN;  // else the next picture that comes looks at the clock
  [_change broadcast];
  [_change unlock];
  [_clock aim:next];
  [_passes unlock];
  [self _apxWork];
  if (other) [self _apxTell:NO];
}
- (void)_apxTell:(BOOL)anyway {
  AVSampleBufferDisplayLayer *layer = _layer;
  if (layer) ApxOnMainNow(^{ [layer _apxSees]; });
}
@end

// ---- The layer ----
@implementation AVSampleBufferDisplayLayer {
 @package
  AVSampleBufferVideoRenderer *_renderer;
  AVLayerVideoGravity _gravity;
  BOOL _clocked;  // the clock of the screen asks for its pictures
}
static NSHashTable<AVSampleBufferDisplayLayer *> *gLayers;  // the main thread's
- (instancetype)init {
  if ((self = [super init])) {
    _renderer = [AVSampleBufferVideoRenderer new];
    [_renderer _apxLayer:self];
    _preventsDisplaySleepDuringVideoPlayback = _preventsAutomaticBackgroundingDuringVideoPlayback = YES;
    __weak AVSampleBufferDisplayLayer *weak = self;
    ApxOnMainNow(^{
      if (!gLayers) gLayers = [NSHashTable weakObjectsHashTable];
      if (weak) [gLayers addObject:weak];
    });
  }
  return self;
}
- (instancetype)initWithLayer:(id)layer {
  if ((self = [super initWithLayer:layer]) && [layer isKindOfClass:AVSampleBufferDisplayLayer.class]) {
    AVSampleBufferDisplayLayer *o = layer;
    _renderer = o->_renderer;
    _gravity = o->_gravity;
    _readyForDisplay = o->_readyForDisplay;
  } else if (self) {
    _renderer = [AVSampleBufferVideoRenderer new];  // of a layer that is none of these
  }
  return self;
}
- (AVSampleBufferVideoRenderer *)sampleBufferRenderer { return _renderer; }
- (AVLayerVideoGravity)videoGravity { return _gravity ?: AVLayerVideoGravityResizeAspect; }
- (void)setVideoGravity:(AVLayerVideoGravity)gravity {
  id<CAAction> action = ApxLayerWillChange(self, @"videoGravity");
  _gravity = [gravity copy];
  ApxLayerDidChange(self, @"videoGravity", action);
}
- (CMTimebaseRef)controlTimebase { return (__bridge CMTimebaseRef)_renderer->_control; }
- (void)setControlTimebase:(CMTimebaseRef)timebase { [_renderer _apxControl:timebase]; }
- (BOOL)outputObscuredDueToInsufficientExternalProtection { return NO; }
- (void)_apxWill:(NSString *)key { [self willChangeValueForKey:key]; }
- (void)_apxDid:(NSString *)key { [self didChangeValueForKey:key]; }

- (CMTimebaseRef)timebase { return _renderer.timebase; }
- (AVQueuedSampleBufferRenderingStatus)status { return _renderer.status; }
- (NSError *)error { return _renderer.error; }
- (BOOL)requiresFlushToResumeDecoding { return _renderer.requiresFlushToResumeDecoding; }
- (BOOL)isReadyForMoreMediaData { return _renderer.readyForMoreMediaData; }
- (BOOL)hasSufficientMediaDataForReliablePlaybackStart { return _renderer.hasSufficientMediaDataForReliablePlaybackStart; }
- (void)enqueueSampleBuffer:(CMSampleBufferRef)b { [_renderer enqueueSampleBuffer:b]; }
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block { [_renderer requestMediaDataWhenReadyOnQueue:queue usingBlock:block]; }
- (void)stopRequestingMediaData { [_renderer stopRequestingMediaData]; }
- (void)flush { [_renderer flush]; }
- (void)flushAndRemoveImage { [_renderer flushWithRemovalOfDisplayedImage:YES completionHandler:nil]; }

static ApxSamplePicture *pictureOf(AVSampleBufferDisplayLayer *l) {
  AVSampleBufferVideoRenderer *r = l->_renderer;
  [r->_change lock];
  ApxSamplePicture *p = r->_now;
  [r->_change unlock];
  return p;
}
static BOOL visible(AVSampleBufferDisplayLayer *l) {
  if (!ApxLayerRoot(l)->_isRoot) return NO;
  for (CALayer *up = l; up; up = up->_superlayer) if (up->_v.hidden) return NO;
  return YES;
}
static BOOL alive(AVSampleBufferVideoRenderer *r) {  // pictures come, or wait for their time
  if (!r->_clock.rate) return NO;
  [r->_change lock];
  BOOL yes = r->_ready.count || r->_queue.count || r->_owed.count || (r->_came && apx_now() - r->_came < ALIVE);
  [r->_change unlock];
  return yes;
}
static BOOL news(AVSampleBufferVideoRenderer *r) {
  [r->_change lock];
  BOOL yes = r->_now != r->_drawn;
  [r->_change unlock];
  return yes;
}
// There is another picture, or time goes otherwise. While the clock of the screen asks for the pictures of a stream anyway, they are no reason to draw of
// their own: something that never ends must not look like something that somebody has to wait for.
- (void)_apxSees {
  ApxSamplePicture *p = pictureOf(self);
  BOOL ready = p && p->_pixels;
  if (ready != _readyForDisplay) {
    SET_KEY(self, "readyForDisplay", _readyForDisplay = ready);
    [NSNotificationCenter.defaultCenter postNotificationName:AVSampleBufferDisplayLayerReadyForDisplayDidChangeNotification object:self];
  }
  if (p && !p->_image) {  // nothing is drawn for it
    [_renderer->_change lock];
    if (_renderer->_now == p) _renderer->_drawn = p;
    [_renderer->_change unlock];
    ApxLayerDidChange(self, nil, nil);
    return;
  }
  if (!_clocked) ApxLayerDidChange(self, nil, nil);
}
int ApxSampleLayersState(unsigned render) {
  int state = 0;
  for (AVSampleBufferDisplayLayer *l in gLayers.allObjects) {
    AVSampleBufferVideoRenderer *r = l->_renderer;
    BOOL was = l->_clocked, there = visible(l), gone, other = news(r);
    l->_clocked = there && alive(r);
    if (!was && !l->_clocked) continue;
    [r->_change lock];
    gone = !r->_now && r->_drawn;
    if (gone) r->_drawn = nil;  // nothing is drawn for it, so nobody else says it
    [r->_change unlock];
    // The clock leaves it: what it has not brought to the screen yet, as the last picture of all, is a change like any other from now on.
    if (gone || (there && !l->_clocked && other)) ApxLayerDidChange(l, nil, nil);
    if (!l->_clocked) continue;
    // Until the next drawing; what that left out, nobody sees. This is also called by those who do not draw.
    [r->_change lock];
    if (r->_offered != r->_now) r->_offered = r->_now, r->_offeredAt = render;
    BOOL draw = r->_now != r->_drawn && r->_offeredAt == render;
    [r->_change unlock];
    state = MAX(state, draw ? 2 : 1);
  }
  return state;
}
BOOL ApxSampleLayersLate(void) {
  for (AVSampleBufferDisplayLayer *l in gLayers.allObjects) if (l->_clocked && visible(l) && news(l->_renderer)) return YES;
  return NO;
}
BOOL ApxSampleLayersWork(void) {  // time stands, and a picture that counts for that time is still being made
  for (AVSampleBufferDisplayLayer *l in gLayers.allObjects) {
    AVSampleBufferVideoRenderer *r = l->_renderer;
    if (r->_clock.rate || !visible(l)) continue;
    [r->_change lock];
    // What a decoder keeps back counts only when nothing follows it, so that it is told to give it; else it does so when time goes on.
    BOOL works = r->_working || (r->_owed.count && !r->_queue.count && r->_ready.count < AHEAD);
    [r->_change unlock];
    if (works) return YES;
  }
  return NO;
}
- (BOOL)_apxHasOwnContent {
  ApxSamplePicture *p = pictureOf(self);
  return p && p->_image;
}
- (void)_apxDrawContentInCairo:(cairo_t *)cr alpha:(double)alpha {
  ApxSamplePicture *p = pictureOf(self);
  CGRect whole = p ? ApxVideoRect(p->_size, self.bounds, self.videoGravity) : CGRectZero, r = CGRectIntersection(whole, self.bounds);
  if (!p) return;
  [_renderer->_change lock];
  _renderer->_drawn = p;
  [_renderer->_change unlock];
  if (!p->_image || CGRectIsEmpty(r)) return;
  cairo_rectangle(cr, r.origin.x, r.origin.y, r.size.width, r.size.height);
  cairo_clip(cr);
  CGContextRef c = ApxCGContextCreateWithCairo(cr, self.contentsScale);
  UIGraphicsPushContext(c);
  [[UIImage imageWithCGImage:p->_image] drawInRect:whole blendMode:kCGBlendModeNormal alpha:alpha];
  UIGraphicsPopContext();
  CGContextRelease(c);
}
@end

// ---- Sounds ----
static const double SOUND = 1.5, REFILL = 1;  // seconds that wait before the app is told to hold back, and those with which it is asked again. UNDOCUMENTED
enum { MOST_FRAMES = 1 << 22 };               // of one buffer: what has more is not heard
@interface ApxSampleSound : NSObject {
 @package
  double _from, _until;
  NSData *_pcm;  // floats, channel by channel for each frame, under --audio on; nil: nothing is heard of it
  double _rate;
  int _channels;
}
@end
@implementation ApxSampleSound
@end

// What is heard of a renderer while its time goes on: from one place of the timebase on, at one rate. A jump of the time, another rate or a flush
// ends it, and so does that there is nothing more; another one follows.
@interface ApxSampleStretch : NSObject {
 @package
  __weak AVSampleBufferAudioRenderer *_renderer;
  double _from, _when, _speed;  // the timebase's time _from is heard at _when, on apx_now()'s clock
  double _next;                 // of the timebase: up to where the mix has sound; the playing thread's, as the next two
  ApxSoundMix *_mix;
  BOOL _ended;
  _Atomic int _stopped;
}
- (void)play;
@end
@interface AVSampleBufferAudioRenderer ()
- (ApxSampleSound *)_apxSoundFor:(ApxSampleStretch *)stretch at:(double)time;  // that is not over then; nil: none, and the stretch is let go
- (float)_apxSoundGain;
@end
@implementation ApxSampleStretch
- (void)more {
  AVSampleBufferAudioRenderer *r = _renderer;
  ApxSampleSound *s = [r _apxSoundFor:self at:_next];
  if (!s) {
    _ended = YES;
    [_mix end];
    return;
  }
  // What is not heard of the sound, and what lies between two, is silence.
  int channels = s->_pcm ? s->_channels : 2;
  double rate = s->_pcm ? s->_rate : 48000;
  int64_t frames = s->_pcm ? (int64_t)(s->_pcm.length / sizeof(float)) / channels : 0, quiet = 0, n = 0;
  if (s->_from > _next + 0.5 / rate) {
    quiet = MAX(1, llround(MIN(s->_from - _next, 0.1) * rate));
  } else {
    int64_t skip = MAX(0, llround((_next - s->_from) * rate)), left = llround((s->_until - _next) * rate);
    if (left <= 0) {
      _next = s->_until;
      return;
    }
    n = MIN(left, MAX(0, frames - skip));
    if (n > 0 && ![_mix put:(const float *)s->_pcm.bytes + skip * channels frames:n channels:channels rate:rate]) _ended = YES;
    if (!n) quiet = MIN(left, 4096);
  }
  if (quiet > 0 && ![_mix put:NULL frames:quiet channels:channels rate:rate]) _ended = YES;
  _next += (n + quiet) / rate;
}
- (UInt32)give:(int16_t *)out most:(UInt32)most {
  UInt32 n = 0;
  while (n < most && !_stopped) @autoreleasepool {
    n += [_mix give:out + 2 * n most:most - n];
    if (n == most || _ended) break;
    [self more];
  }
  return n;
}
- (void)play {
  __weak AVSampleBufferAudioRenderer *renderer = _renderer;
  ApxSoundPlay(_when, &_stopped, ^UInt32(int16_t *samples, UInt32 most, BOOL *failed) { return [self give:samples most:most]; },
               ^float { return [renderer _apxSoundGain]; });
}
@end

@implementation AVSampleBufferAudioRenderer {
  NSMutableArray<ApxSampleSound *> *_sounds;  // guarded by self, as the next ones
  AVQueuedSampleBufferRenderingStatus _status;
  NSError *_error;
  float _volume;
  BOOL _muted;
  ApxSampleStretch *_stretch;  // what is heard
  double _heard;               // of the timebase: how far a stretch that had nothing more came
  dispatch_queue_t _soundQueue;
  NSLock *_decodes;            // guards the decoder
  const ApxMediaDecoder *_table;
  ApxDecoder *_decoder;
  uint32_t _codec;             // that it was made for, as the next ones
  NSData *_cookie;
  int _decoderRate, _decoderChannels;
  ApxSampleClock *_clock;
  ApxSampleRequest *_request;
  __weak AVSampleBufferRenderSynchronizer *_synchronizer;
}
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _sounds = [NSMutableArray array];
  _volume = 1;
  _heard = -INFINITY;
  _decodes = [NSLock new];
  _audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmLowQualityZeroLatency;
  _allowedAudioSpatializationFormats = AVAudioSpatializationFormatMultichannel;
  __weak AVSampleBufferAudioRenderer *weak = self;
  _clock = [[ApxSampleClock alloc] initWithAlarm:^{ [weak _apxPass]; } changed:^{ [weak _apxMoved]; }];
  _request = [[ApxSampleRequest alloc] initWithReady:^BOOL { return weak.readyForMoreMediaData; }];
  [self _apxGoesTo:nil];
  return self;
}
- (void)dealloc {
  if (_stretch) _stretch->_stopped = 1;
  if (_decoder) _table->close(_decoder);
}
- (ApxSampleClock *)_apxClock { return _clock; }
- (AVSampleBufferRenderSynchronizer *)_apxSynchronizer { return _synchronizer; }
- (CMTimebaseRef)timebase { return _clock.timebase; }
- (void)_apxGoesTo:(AVSampleBufferRenderSynchronizer *)s {
  _synchronizer = s;
  id own = s ? nil : newBase(kCMTimeZero, 0);  // it plays nothing without a synchronizer
  [_clock use:s ? s.timebase : (__bridge CMTimebaseRef)own];
}
- (float)volume {
  @synchronized(self) {
    return _volume;
  }
}
- (void)setVolume:(float)volume {
  @synchronized(self) {
    _volume = volume;
  }
}
- (BOOL)isMuted {
  @synchronized(self) {
    return _muted;
  }
}
- (void)setMuted:(BOOL)muted {
  @synchronized(self) {
    _muted = muted;
  }
}
- (float)_apxSoundGain {
  @synchronized(self) {
    return !_muted && _volume > 0 ? MIN(1, _volume) : 0;
  }
}
- (ApxSampleSound *)_apxSoundFor:(ApxSampleStretch *)stretch at:(double)time {
  @synchronized(self) {
    ApxSampleSound *best = nil;
    for (ApxSampleSound *s in _sounds)
      if (s->_until > time + 1e-6 && (!best || s->_from < best->_from)) best = s;
    if (!best && _stretch == stretch) _stretch = nil, _heard = time;
    return best;
  }
}
// Starts, stops or leaves what is heard, by what there is and what the time does.
- (void)_apxHear {
  if (!ApxSoundWanted()) return;
  double now = _clock.now, rate = _clock.rate, when = apx_now();
  if (rate > 0 && (rate < 0.125 || rate > 8)) apx_gap("AVSampleBufferAudioRenderer: audio rate outside 1/8 to 8");
  @synchronized(self) {
    BOOL wanted = rate >= 0.125 && rate <= 8 && !isnan(now) && _status != AVQueuedSampleBufferRenderingStatusFailed;
    ApxSampleStretch *old = _stretch;
    // It goes on while it is where the time is.
    if (old && wanted && old->_speed == rate && fabs(old->_from + (when - old->_when) * rate - now) < 0.03) return;
    if (old) old->_stopped = 1;
    _stretch = nil;
    double from = MAX(now, _heard);
    BOOL more = NO;
    for (ApxSampleSound *s in _sounds) more |= s->_until > from + 1e-6;
    if (!wanted || !more) return;
    ApxSampleStretch *stretch = [ApxSampleStretch new];
    stretch->_renderer = self;
    stretch->_from = stretch->_next = from;
    stretch->_when = when + (from - now) / rate;
    stretch->_speed = rate;
    stretch->_mix = [[ApxSoundMix alloc] initWithSpeed:rate];
    _stretch = stretch;
    if (!_soundQueue) _soundQueue = dispatch_queue_create("apksim.samples.sound", NULL);
    dispatch_async(_soundQueue, ^{ [stretch play]; });
  }
}
- (void)_apxHush {  // what is heard, and what was
  @synchronized(self) {
    if (_stretch) _stretch->_stopped = 1;
    _stretch = nil;
    _heard = -INFINITY;
  }
}
- (void)_apxMoved {  // the time jumped, or goes otherwise
  @synchronized(self) {
    _heard = -INFINITY;
  }
  [self _apxPass];
}
- (double)_apxLeft:(double)now {  // seconds that are there and not over; locked
  ApxSampleSound *first = _sounds.firstObject, *last = _sounds.lastObject;
  return first ? MAX(0, last->_until - MAX(isnan(now) ? -INFINITY : now, first->_from)) : 0;
}
- (void)_apxPass {
  @synchronized(self) {  // up to the next alarm, as another pass may know of more sounds
    double now = _clock.now, next = NAN;
    while (_sounds.count && _sounds[0]->_until <= now) [_sounds removeObjectAtIndex:0];
    if (_sounds.count) next = MAX(MIN(_sounds[0]->_until, INFINITY), _sounds.lastObject->_until - REFILL);
    if (next <= now) next = _sounds.count ? _sounds.lastObject->_until : NAN;
    [_clock aim:next];
  }
  [self _apxHear];
  [_request kick];
}
- (BOOL)isReadyForMoreMediaData {
  double now = _clock.now;
  @synchronized(self) {
    return _status != AVQueuedSampleBufferRenderingStatusFailed && [self _apxLeft:now] < SOUND;
  }
}
- (BOOL)hasSufficientMediaDataForReliablePlaybackStart {  // UNDOCUMENTED: how much that is
  double now = _clock.now;
  @synchronized(self) {
    return [self _apxLeft:now] >= 0.2;
  }
}
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block { [_request on:queue call:block]; }
- (void)stopRequestingMediaData { [_request stop]; }
- (AVQueuedSampleBufferRenderingStatus)status {
  @synchronized(self) {
    return _status;
  }
}
- (NSError *)error {
  @synchronized(self) {
    return _error;
  }
}
- (void)_apxStatus:(AVQueuedSampleBufferRenderingStatus)status error:(NSError *)error {
  if (self.status == status) return;
  [self willChangeValueForKey:@"error"];
  [self willChangeValueForKey:@"status"];
  @synchronized(self) {
    _status = status;
    _error = error;
  }
  [self didChangeValueForKey:@"status"];
  [self didChangeValueForKey:@"error"];
}
// ---- What a buffer says, as floats ----
- (void)_apxPCM:(CMSampleBufferRef)b format:(const AudioStreamBasicDescription *)d into:(ApxSampleSound *)s {
  if (!ApxPCMKnown(d)) {
    apx_gap("AVSampleBufferAudioRenderer: PCM of this layout is not heard");
    return;
  }
  CMBlockBufferRef data = CMSampleBufferGetDataBuffer(b);
  CMItemCount frames = CMSampleBufferGetNumSamples(b);
  if (!data || frames <= 0 || frames > MOST_FRAMES || !(d->mSampleRate >= 1 && d->mSampleRate <= 1e7)) return;
  BOOL apart = (d->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;  // one plane for each channel, one behind the other
  size_t channels = d->mChannelsPerFrame, stride = d->mBytesPerFrame, plane = (size_t)frames * stride, total = apart ? plane * channels : plane;
  if (channels > 32 || total > CMBlockBufferGetDataLength(data)) return;
  NSMutableData *raw = [NSMutableData dataWithLength:total], *out = [NSMutableData dataWithLength:(size_t)frames * channels * sizeof(float)];
  if (CMBlockBufferCopyDataBytes(data, 0, total, raw.mutableBytes)) return;
  const uint8_t *from = raw.bytes;
  float *to = out.mutableBytes;
  for (size_t f = 0; f < (size_t)frames; f++)
    for (size_t c = 0; c < channels; c++)
      to[f * channels + c] = (float)ApxPCMLoad(from + (apart ? c * plane + f * stride : f * stride + c * ApxPCMBytes(d)), d);
  s->_pcm = out;
  s->_channels = (int)channels;
  s->_rate = d->mSampleRate;
}
- (void)_apxPackets:(CMSampleBufferRef)b format:(const AudioStreamBasicDescription *)d into:(ApxSampleSound *)s {
  uint32_t codec = d->mFormatID == kAudioFormatMPEG4AAC || d->mFormatID == 'aach' || d->mFormatID == 'aacp' ? 'mp4a'
                   : d->mFormatID == kAudioFormatMPEGLayer3                                                 ? '.mp3'
                                                                                                            : 0;
  if (!codec) {
    apx_gap([NSString stringWithFormat:@"AVSampleBufferAudioRenderer: sound of the kind '%@' is not heard", ApxMediaCode(d->mFormatID)].UTF8String);
    return;
  }
  CMBlockBufferRef data = CMSampleBufferGetDataBuffer(b);
  size_t length = data ? CMBlockBufferGetDataLength(data) : 0;
  CMItemCount count = CMSampleBufferGetNumSamples(b);
  if (!length || length > 32 << 20 || count <= 0 || count > MOST_FRAMES) return;
  NSMutableData *raw = [NSMutableData dataWithLength:length], *out = [NSMutableData data];
  if (CMBlockBufferCopyDataBytes(data, 0, length, raw.mutableBytes)) return;
  size_t cookieSize = 0;
  const void *cookie = CMAudioFormatDescriptionGetMagicCookie(CMSampleBufferGetFormatDescription(b), &cookieSize);
  NSData *given = cookie && cookieSize && cookieSize < 1 << 16 ? [NSData dataWithBytes:cookie length:cookieSize] : [NSData data];
  [_decodes lock];
  const ApxMediaDecoder *table = apx_media_decoder();
  if (!table || !table->can(codec)) {
    apx_gap("AVSampleBufferAudioRenderer: compressed sound is not heard without the decoders (the plugin \"video\")");
    [_decodes unlock];
    return;
  }
  int rate = (int)MIN(d->mSampleRate, 1e6), channels = (int)MIN(d->mChannelsPerFrame, 64);
  if (!_decoder || codec != _codec || rate != _decoderRate || channels != _decoderChannels || ![_cookie isEqual:given]) {
    if (_decoder) _table->close(_decoder);
    _table = table;
    _codec = codec, _decoderRate = rate, _decoderChannels = channels, _cookie = given;
    ApxDecoderSetup setup = {.codec = codec, .rate = rate, .channels = channels};
    // The cookie of an AAC stream is what an MPEG-4 file's 'esds' box holds (as a track's format description here has it), its ES descriptor
    // alone (as Apple's has it), or what the decoder takes itself. Without one the packets carry ADTS headers, or are those of plain AAC
    // (ISO/IEC 14496-3, 1.6.2.1).
    const uint8_t *k = given.bytes, *first = raw.bytes;
    static const int rates[] = {96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350};
    uint8_t plain[2];
    NSMutableData *box = [NSMutableData dataWithLength:4];  // the version and flags that an 'esds' begins with
    if (codec == 'mp4a' && given.length > 4 && !k[0] && k[4] == 3) {
      setup.config = ApxMediaDecoderConfig(k, given.length, &setup.configSize);
    } else if (codec == 'mp4a' && given.length && k[0] == 3) {
      [box appendData:given];
      setup.config = ApxMediaDecoderConfig(box.bytes, box.length, &setup.configSize);
    } else if (codec == 'mp4a' && given.length) {
      setup.config = k, setup.configSize = given.length;
    } else if (codec == 'mp4a' && !(length >= 2 && first[0] == 0xff && (first[1] & 0xf6) == 0xf0)) {
      int i = 0;
      while (i < 13 && rates[i] != rate) i++;
      if (i < 13 && channels > 0 && channels < 7) {
        plain[0] = (uint8_t)(2 << 3 | i >> 1);
        plain[1] = (uint8_t)((i & 1) << 7 | channels << 3);
        setup.config = plain, setup.configSize = 2;
      }
    }
    _decoder = table->open(&setup);
  }
  if (_decoder) {
    size_t at = 0;
    for (CMItemIndex i = 0; i < count && at < length; i++) {
      size_t size = CMSampleBufferGetSampleSize(b, i) ?: d->mBytesPerPacket ?: (count == 1 ? length : 0);
      if (!size || size > length - at) break;
      _table->send(_decoder, (const uint8_t *)raw.bytes + at, size, i, 0);  // a damaged one is left out
      at += size;
      ApxSound sound;
      while (_table->sound(_decoder, &sound)) {
        if (sound.channels <= 0 || sound.frames <= 0 || out.length > (size_t)MOST_FRAMES * 4) continue;
        if (s->_channels && sound.channels != s->_channels) continue;
        s->_channels = sound.channels;
        s->_rate = sound.rate;
        [out appendBytes:sound.samples length:(size_t)sound.frames * (size_t)sound.channels * sizeof(float)];
      }
    }
  }
  [_decodes unlock];
  if (out.length && s->_rate >= 1) s->_pcm = out;
}
- (void)enqueueSampleBuffer:(CMSampleBufferRef)b {
  if (!b) [NSException raise:NSInvalidArgumentException format:@"*** -[AVSampleBufferAudioRenderer enqueueSampleBuffer:]: the sample buffer is NULL"];
  if (self.status == AVQueuedSampleBufferRenderingStatusFailed) return;
  if (!CMSampleBufferGetNumSamples(b)) return;  // a marker
  CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(b);
  CMTime at = CMSampleBufferGetOutputPresentationTimeStamp(b), length = CMSampleBufferGetOutputDuration(b);
  const AudioStreamBasicDescription *d = format && CMFormatDescriptionGetMediaType(format) == kCMMediaType_Audio ? CMAudioFormatDescriptionGetStreamBasicDescription(format) : NULL;
  if (!d || !CMTIME_IS_NUMERIC(at)) {
    [self _apxStatus:AVQueuedSampleBufferRenderingStatusFailed error:ApxMediaError(AVErrorDecodeFailed, @"Cannot Decode", @"The media data could not be decoded. It may be damaged.")];
    return;
  }
  ApxSampleSound *s = [ApxSampleSound new];
  s->_from = CMTimeGetSeconds(at);
  double seconds = CMTIME_IS_NUMERIC(length) ? CMTimeGetSeconds(length) : 0;
  if (seconds <= 0 && d->mSampleRate > 0) seconds = CMSampleBufferGetNumSamples(b) * MAX(1, d->mFramesPerPacket) / d->mSampleRate;
  s->_until = s->_from + seconds;
  if (!ApxSoundWanted()) apx_gap("AVSampleBufferAudioRenderer: sound is not heard (its time goes by)");
  else if (!CMSampleBufferMakeDataReady(b)) {
    if (d->mFormatID == kAudioFormatLinearPCM) [self _apxPCM:b format:d into:s];
    else [self _apxPackets:b format:d into:s];
  }
  @synchronized(self) {
    [_sounds addObject:s];
  }
  [self _apxStatus:AVQueuedSampleBufferRenderingStatusRendering error:nil];
  [self _apxPass];
  AVSampleBufferRenderSynchronizer *owner = _synchronizer;
  if (owner) ApxSampleMoreSufficient(owner);
}
- (void)flush {
  [_decodes lock];
  if (_decoder) _table->reset(_decoder);
  [_decodes unlock];
  @synchronized(self) {
    [_sounds removeAllObjects];
  }
  [self _apxHush];
  [self _apxStatus:AVQueuedSampleBufferRenderingStatusUnknown error:nil];
  [self _apxPass];
}
- (void)flushFromSourceTime:(CMTime)time completionHandler:(void (^)(BOOL))done {
  double from = CMTIME_IS_NUMERIC(time) ? CMTimeGetSeconds(time) : NAN, now = _clock.now;
  // UNDOCUMENTED: how close is too close. What is heard within a tenth of a second is on its way.
  BOOL fine = !isnan(from) && (!_clock.rate || from > now + 0.1) && !(from < now);
  if (fine) {
    @synchronized(self) {
      NSIndexSet *gone = [_sounds indexesOfObjectsPassingTest:^BOOL(ApxSampleSound *s, NSUInteger i, BOOL *stop) { return s->_from >= from; }];
      [_sounds removeObjectsAtIndexes:gone];
    }
    [self _apxHush];  // it may have been taken further already
    [self _apxPass];
  }
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ done(fine); });  // UNDOCUMENTED: on which queue
}
@end

// ---- Several of them together ----
@interface ApxSampleLeaving : NSObject {
 @package
  id<ApxSampleRenderer> _renderer;
  double _at;
  void (^_done)(BOOL);
}
@end
@implementation ApxSampleLeaving
@end
@implementation AVSampleBufferRenderSynchronizer {
  id _base;
  ApxSampleClock *_clock;
  float _rate;  // what the app asked for; guarded by self, as all that follows
  BOOL _waits;  // for media data, before that rate is taken
  NSRecursiveLock *_sets;  // from the choice of a rate until the timebase has it; observers of the timebase run in it
  NSMutableArray<id<AVQueuedSampleBufferRendering>> *_renderers;
  NSMutableArray<ApxSampleLeaving *> *_leaving;
  NSMutableArray<ApxTimeObserver *> *_observers;
  double _seen;  // the place up to which boundaries were told
  BOOL _jumps;   // its time is being set: what lies between is not crossed
}
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _sets = [NSRecursiveLock new];
  _renderers = [NSMutableArray array];
  _leaving = [NSMutableArray array];
  _observers = [NSMutableArray array];
  _base = newBase(kCMTimeZero, 0);
  __weak AVSampleBufferRenderSynchronizer *weak = self;
  _clock = [[ApxSampleClock alloc] initWithAlarm:^{ [weak _apxTick:NO]; } changed:^{ [weak _apxTick:YES]; }];
  [_clock use:(__bridge CMTimebaseRef)_base];
  return self;
}
- (CMTimebaseRef)timebase { return (__bridge CMTimebaseRef)_base; }
- (CMTime)currentTime { return CMTimebaseGetTime((__bridge CMTimebaseRef)_base); }
- (NSArray<id<AVQueuedSampleBufferRendering>> *)renderers {
  @synchronized(self) {
    return [_renderers copy];
  }
}

// ---- The rate ----
- (float)rate {
  @synchronized(self) {
    return _rate;
  }
}
- (void)setRate:(float)rate { [self setRate:rate time:kCMTimeInvalid]; }
- (void)setRate:(float)rate time:(CMTime)time { [self setRate:rate time:time atHostTime:kCMTimeInvalid]; }
- (void)setRate:(float)rate time:(CMTime)time atHostTime:(CMTime)host {
  if (!(rate >= 0) || isinf(rate)) [NSException raise:NSInvalidArgumentException format:@"*** -[AVSampleBufferRenderSynchronizer setRate:time:]: the rate must be greater than or equal to 0.0"];
  if (CMTIME_IS_NUMERIC(time) && CMTimeCompare(time, kCMTimeZero) < 0)
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVSampleBufferRenderSynchronizer setRate:time:]: the time must be greater than or equal to zero, or invalid"];
  CMTimebaseRef base = (__bridge CMTimebaseRef)_base;
  BOOL other, waits;
  [_sets lock];
  @synchronized(self) {
    other = rate != _rate;
    _rate = rate;
    _jumps = CMTIME_IS_NUMERIC(time);
    waits = _waits = rate && _delaysRateChangeUntilHasSufficientMediaData && !CMTIME_IS_NUMERIC(host) && ![self _apxEnough];
  }
  if (waits) {
    if (CMTIME_IS_NUMERIC(time)) CMTimebaseSetTime(base, time);
  } else if (CMTIME_IS_NUMERIC(host)) {
    // Until then its time lies before `time`, and nothing of it is due.
    CMTimebaseSetRateAndAnchorTime(base, rate, CMTIME_IS_NUMERIC(time) ? time : CMTimebaseGetTime(base), host);
  } else if (CMTIME_IS_NUMERIC(time)) {
    CMTimebaseSetRateAndAnchorTime(base, rate, time, CMClockGetTime(CMClockGetHostTimeClock()));
  } else {
    CMTimebaseSetRate(base, rate);
  }
  [_sets unlock];
  if (other) [self _apxTellRate];
}
- (void)_apxTellRate {  // UNDOCUMENTED: on which thread, and that a rate that waits for data is told at once
  ApxOnMainNow(^{ [NSNotificationCenter.defaultCenter postNotificationName:AVSampleBufferRenderSynchronizerRateDidChangeNotification object:self]; });
}
- (BOOL)_apxEnough {
  for (id<AVQueuedSampleBufferRendering> r in _renderers) if (!r.hasSufficientMediaDataForReliablePlaybackStart) return NO;
  return YES;
}
void ApxSampleMoreSufficient(AVSampleBufferRenderSynchronizer *s) {
  float rate;
  BOOL now;
  [s->_sets lock];
  @synchronized(s) {
    now = s->_waits && [s _apxEnough];
    if (now) s->_waits = NO;
    rate = s->_rate;
  }
  if (now) CMTimebaseSetRate((__bridge CMTimebaseRef)s->_base, rate);
  [s->_sets unlock];
}

// ---- Renderers ----
static id<ApxSampleRenderer> plain(id<AVQueuedSampleBufferRendering> r) {  // a layer's own one
  id o = [(id)r isKindOfClass:AVSampleBufferDisplayLayer.class] ? ((AVSampleBufferDisplayLayer *)r).sampleBufferRenderer : (id)r;
  return [o conformsToProtocol:@protocol(ApxSampleRenderer)] ? o : nil;
}
- (void)addRenderer:(id<AVQueuedSampleBufferRendering>)renderer {
  id<ApxSampleRenderer> r = plain(renderer);
  if (!r) [NSException raise:NSInvalidArgumentException format:@"*** -[AVSampleBufferRenderSynchronizer addRenderer:]: %@ is no renderer", renderer];
  // "can only be attached to a single synchronizer". UNDOCUMENTED: that it raises.
  if (r._apxSynchronizer) [NSException raise:NSInvalidArgumentException format:@"*** -[AVSampleBufferRenderSynchronizer addRenderer:]: the renderer has a synchronizer already"];
  @synchronized(self) {
    [_renderers addObject:renderer];
  }
  [r _apxGoesTo:self];
}
- (void)removeRenderer:(id<AVQueuedSampleBufferRendering>)renderer atTime:(CMTime)time completionHandler:(void (^)(BOOL))done {
  id<ApxSampleRenderer> r = plain(renderer);
  void (^before)(BOOL) = nil;
  BOOL there;
  @synchronized(self) {
    there = [_renderers indexOfObjectIdenticalTo:renderer] != NSNotFound;
    for (ApxSampleLeaving *l in there ? [_leaving copy] : nil) {
      if (l->_renderer != r) continue;
      before = l->_done;
      [_leaving removeObject:l];
    }
    if (there) {
      ApxSampleLeaving *l = [ApxSampleLeaving new];
      l->_renderer = r;
      l->_at = CMTIME_IS_NUMERIC(time) ? CMTimeGetSeconds(time) : -INFINITY;
      l->_done = [done copy];
      [_leaving addObject:l];
    }
  }
  dispatch_async(dispatch_get_global_queue(0, 0), ^{  // UNDOCUMENTED: on which queue
    if (before) before(NO);
    if (!there && done) done(NO);
    if (there) [self _apxTick:NO];
  });
}

// ---- Observers of time ----
- (id)_apxObserver:(ApxTimeObserver *)o queue:(dispatch_queue_t)queue {
  o->_owner = self;
  o->_queue = queue ?: dispatch_get_main_queue();
  o->_next = NAN;
  @synchronized(self) {
    o->_since = _clock.now;  // what lies before that was not crossed while it was there
    if (!_observers.count) _seen = o->_since;
    [_observers addObject:o];
  }
  if (o->_periodic) [o tell:self.currentTime];  // UNDOCUMENTED: once at the beginning, as AVPlayer does
  [self _apxTick:NO];
  return o;
}
- (id)addPeriodicTimeObserverForInterval:(CMTime)interval queue:(dispatch_queue_t)queue usingBlock:(void (^)(CMTime))block {
  if (!block) [NSException raise:NSInvalidArgumentException format:@"*** -[AVSampleBufferRenderSynchronizer addPeriodicTimeObserverForInterval:queue:usingBlock:]: the block is nil"];
  return [self _apxObserver:[ApxTimeObserver every:interval call:block] queue:queue];
}
- (id)addBoundaryTimeObserverForTimes:(NSArray<NSValue *> *)times queue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block {
  if (!block || !times.count) [NSException raise:NSInvalidArgumentException format:@"*** -[AVSampleBufferRenderSynchronizer addBoundaryTimeObserverForTimes:queue:usingBlock:]: no times or no block"];
  return [self _apxObserver:[ApxTimeObserver at:times call:block] queue:queue];
}
- (void)removeTimeObserver:(id)observer {
  ApxTimeObserver *o = observer;
  if (![o isKindOfClass:ApxTimeObserver.class] || o->_owner != self)
    [NSException raise:NSInvalidArgumentException format:@"An instance of AVSampleBufferRenderSynchronizer cannot remove a time observer that was added by a different instance."];
  [o remove];
  @synchronized(self) {
    [_observers removeObject:o];
  }
}
// changed: the time jumped, or the rate is another one.
- (void)_apxTick:(BOOL)changed {
  NSMutableArray<ApxSampleLeaving *> *gone = [NSMutableArray array];
  @synchronized(self) {  // from the look at the clock to the next alarm, so that none is overwritten by one who knows less
    double now = _clock.now, rate = _clock.rate, next = INFINITY;
    CMTime time = self.currentTime;
    if (_jumps && !changed) return;
    _jumps = NO;
    for (ApxSampleLeaving *l in [_leaving copy]) {
      if (l->_at > now) {
        next = MIN(next, l->_at);
        continue;
      }
      [_leaving removeObject:l];
      [gone addObject:l];
      for (id<AVQueuedSampleBufferRendering> r in [_renderers copy]) if (plain(r) == l->_renderer) [_renderers removeObjectIdenticalTo:r];
    }
    for (ApxTimeObserver *o in _observers) {
      if (o->_periodic) {
        if (changed || (rate > 0 && now >= o->_next - APX_NEAR)) [o tell:time];
        if (changed || isnan(o->_next) || now >= o->_next - APX_NEAR) [o aimFrom:now speed:1];
        next = MIN(next, o->_next);
      }
      BOOL told = NO;
      if (changed) o->_since = -INFINITY;
      for (NSNumber *n in o->_times) {
        double t = n.doubleValue;
        if (!told && !changed && t > MAX(_seen, o->_since) + APX_NEAR && t <= now + APX_NEAR) [o tell:time], told = YES;
        if (t > now + APX_NEAR) next = MIN(next, t);
      }
    }
    _seen = now;
    [_clock aim:isinf(next) ? NAN : MAX(next, now + 0.01 * rate)];
  }
  for (ApxSampleLeaving *l in gone) {
    [l->_renderer _apxGoesTo:nil];
    if (l->_done) l->_done(YES);
  }
  if (gone.count) ApxSampleMoreSufficient(self);  // it may have been the one that was waited for
}
@end
