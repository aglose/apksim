// What a video composition says; Composer.m draws it.
#import "VideoComposition_Private.h"
#import <CoreImage/CoreImage.h>
#import "../../CoreGraphics/CGPrivate.h"
#import "../../QuartzCore/QuartzCore_Private.h"

AVVideoCompositionPerFrameHDRDisplayMetadataPolicy const AVVideoCompositionPerFrameHDRDisplayMetadataPolicyPropagate = @"AVVideoCompositionPerFrameHDRDisplayMetadataPolicyPropagate",
                                                         AVVideoCompositionPerFrameHDRDisplayMetadataPolicyGenerate = @"AVVideoCompositionPerFrameHDRDisplayMetadataPolicyGenerate";

// ---- Layer instructions: numbers that change with time ----
typedef struct { double v[6]; } Six;
@interface ApxRamp : NSObject {
 @package
  Six _a, _b;
  CMTimeRange _range;
}
@end
@implementation ApxRamp
@end
@implementation AVVideoCompositionLayerInstruction {
 @package
  CMPersistentTrackID _trackID;
  NSMutableArray<ApxRamp *> *_ramps[3];  // place, opacity, cut; each in the order of time
}
- (instancetype)init {
  if ((self = [super init])) for (int i = 0; i < 3; i++) _ramps[i] = [NSMutableArray array];
  return self;
}
- (id)_apxCopyAs:(Class)kind {
  AVVideoCompositionLayerInstruction *l = [kind new];
  l->_trackID = _trackID;
  for (int i = 0; i < 3; i++) [l->_ramps[i] addObjectsFromArray:_ramps[i]];
  return l;
}
- (id)copyWithZone:(NSZone *)zone { return [self _apxCopyAs:AVVideoCompositionLayerInstruction.class]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxCopyAs:AVMutableVideoCompositionLayerInstruction.class]; }
- (CMPersistentTrackID)trackID { return _trackID; }
- (void)_apxAdd:(int)kind from:(Six)a to:(Six)b range:(CMTimeRange)range {
  if (!CMTIME_IS_VALID(range.start)) return;
  ApxRamp *r = [ApxRamp new];
  r->_a = a, r->_b = b, r->_range = range;
  NSUInteger i = _ramps[kind].count;
  while (i && CMTimeCompare(_ramps[kind][i - 1]->_range.start, range.start) >= 0) {
    i--;
    if (!CMTimeCompare(_ramps[kind][i]->_range.start, range.start)) [_ramps[kind] removeObjectAtIndex:i];  // the later word counts
  }
  [_ramps[kind] insertObject:r atIndex:i];
}
- (ApxRamp *)_apxRamp:(int)kind at:(CMTime)time {
  ApxRamp *hit = nil;
  for (ApxRamp *r in _ramps[kind]) {
    if (CMTimeCompare(time, r->_range.start) < 0) break;
    hit = r;
  }
  return hit;
}
- (BOOL)_apx:(int)kind at:(double)t value:(Six *)out {
  ApxRamp *hit = nil;
  for (ApxRamp *r in _ramps[kind]) {
    if (t < CMTimeGetSeconds(r->_range.start) - 1e-9) break;
    hit = r;
  }
  if (!hit) return NO;
  double length = CMTimeGetSeconds(hit->_range.duration), u = isfinite(length) && length > 0 ? (t - CMTimeGetSeconds(hit->_range.start)) / length : 1;
  u = MIN(1, MAX(0, u));
  for (int i = 0; i < 6; i++) out->v[i] = u >= 1 ? hit->_b.v[i] : hit->_a.v[i] + (hit->_b.v[i] - hit->_a.v[i]) * u;
  return YES;
}
static CGAffineTransform transformOf(Six s) { return CGAffineTransformMake(s.v[0], s.v[1], s.v[2], s.v[3], s.v[4], s.v[5]); }
static CGRect rectOf(Six s) { return s.v[4] ? CGRectInfinite : CGRectMake(s.v[0], s.v[1], s.v[2], s.v[3]); }
- (CGAffineTransform)_apxTransformAt:(double)t {
  Six s;
  return [self _apx:0 at:t value:&s] ? transformOf(s) : CGAffineTransformIdentity;
}
- (double)_apxOpacityAt:(double)t {
  Six s;
  return [self _apx:1 at:t value:&s] ? s.v[0] : 1;
}
- (CGRect)_apxCropAt:(double)t {
  Six s;
  return [self _apx:2 at:t value:&s] ? rectOf(s) : CGRectInfinite;
}
- (BOOL)getTransformRampForTime:(CMTime)time startTransform:(CGAffineTransform *)a endTransform:(CGAffineTransform *)b timeRange:(CMTimeRange *)range {
  ApxRamp *r = [self _apxRamp:0 at:time];
  if (r && a) *a = transformOf(r->_a);
  if (r && b) *b = transformOf(r->_b);
  if (r && range) *range = r->_range;
  return r != nil;
}
- (BOOL)getOpacityRampForTime:(CMTime)time startOpacity:(float *)a endOpacity:(float *)b timeRange:(CMTimeRange *)range {
  ApxRamp *r = [self _apxRamp:1 at:time];
  if (r && a) *a = (float)r->_a.v[0];
  if (r && b) *b = (float)r->_b.v[0];
  if (r && range) *range = r->_range;
  return r != nil;
}
- (BOOL)getCropRectangleRampForTime:(CMTime)time startCropRectangle:(CGRect *)a endCropRectangle:(CGRect *)b timeRange:(CMTimeRange *)range {
  ApxRamp *r = [self _apxRamp:2 at:time];
  if (r && a) *a = rectOf(r->_a);
  if (r && b) *b = rectOf(r->_b);
  if (r && range) *range = r->_range;
  return r != nil;
}
@end
@implementation AVMutableVideoCompositionLayerInstruction
@dynamic trackID;
+ (instancetype)videoCompositionLayerInstruction { return [self new]; }
+ (instancetype)videoCompositionLayerInstructionWithAssetTrack:(AVAssetTrack *)track {
  AVMutableVideoCompositionLayerInstruction *l = [self new];
  l->_trackID = track.trackID;
  return l;
}
- (void)setTrackID:(CMPersistentTrackID)number { _trackID = number; }
static CMTimeRange onwards(CMTime time) { return CMTimeRangeMake(time, kCMTimePositiveInfinity); }
static Six sixOf(CGAffineTransform m) { return (Six){{m.a, m.b, m.c, m.d, m.tx, m.ty}}; }
static Six sixOfRect(CGRect r) { return CGRectIsInfinite(r) ? (Six){{0, 0, 0, 0, 1}} : (Six){{r.origin.x, r.origin.y, r.size.width, r.size.height}}; }
- (void)setTransformRampFromStartTransform:(CGAffineTransform)a toEndTransform:(CGAffineTransform)b timeRange:(CMTimeRange)range { [self _apxAdd:0 from:sixOf(a) to:sixOf(b) range:range]; }
- (void)setTransform:(CGAffineTransform)m atTime:(CMTime)time { [self _apxAdd:0 from:sixOf(m) to:sixOf(m) range:onwards(time)]; }
- (void)setOpacityRampFromStartOpacity:(float)a toEndOpacity:(float)b timeRange:(CMTimeRange)range { [self _apxAdd:1 from:(Six){{a}} to:(Six){{b}} range:range]; }
- (void)setOpacity:(float)opacity atTime:(CMTime)time { [self _apxAdd:1 from:(Six){{opacity}} to:(Six){{opacity}} range:onwards(time)]; }
- (void)setCropRectangleRampFromStartCropRectangle:(CGRect)a toEndCropRectangle:(CGRect)b timeRange:(CMTimeRange)range { [self _apxAdd:2 from:sixOfRect(a) to:sixOfRect(b) range:range]; }
- (void)setCropRectangle:(CGRect)r atTime:(CMTime)time { [self _apxAdd:2 from:sixOfRect(r) to:sixOfRect(r) range:onwards(time)]; }
@end

// ---- Instructions ----
@implementation AVVideoCompositionInstruction {
 @package
  CMTimeRange _timeRange;
  id _color;
  NSArray *_layerInstructions, *_data;
  BOOL _enablePostProcessing;
}
- (instancetype)init {
  if ((self = [super init])) {
    _timeRange = kCMTimeRangeInvalid;
    _layerInstructions = _data = @[];
    _enablePostProcessing = YES;
  }
  return self;
}
- (id)_apxCopyAs:(Class)kind {
  AVVideoCompositionInstruction *i = [kind new];
  i->_timeRange = _timeRange;
  i->_color = _color;
  i->_layerInstructions = _layerInstructions;
  i->_data = _data;
  i->_enablePostProcessing = _enablePostProcessing;
  return i;
}
- (id)copyWithZone:(NSZone *)zone { return [self _apxCopyAs:AVVideoCompositionInstruction.class]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxCopyAs:AVMutableVideoCompositionInstruction.class]; }
- (CMTimeRange)timeRange { return _timeRange; }
- (CGColorRef)backgroundColor { return (__bridge CGColorRef)_color; }
- (NSArray *)layerInstructions { return _layerInstructions; }
- (BOOL)enablePostProcessing { return _enablePostProcessing; }
- (NSArray *)requiredSourceSampleDataTrackIDs { return _data; }
- (NSArray *)requiredSourceTrackIDs {
  NSMutableArray *all = [NSMutableArray array];
  for (AVVideoCompositionLayerInstruction *l in _layerInstructions) if (![all containsObject:@(l.trackID)]) [all addObject:@(l.trackID)];
  return all;
}
- (CMPersistentTrackID)passthroughTrackID { return kCMPersistentTrackID_Invalid; }
- (BOOL)containsTweening {
  for (AVVideoCompositionLayerInstruction *l in _layerInstructions) for (int i = 0; i < 3; i++) for (ApxRamp *r in l->_ramps[i]) if (memcmp(&r->_a, &r->_b, sizeof r->_a)) return YES;
  return NO;
}
@end
@implementation AVMutableVideoCompositionInstruction
@dynamic timeRange, backgroundColor, layerInstructions, enablePostProcessing, requiredSourceSampleDataTrackIDs;
+ (instancetype)videoCompositionInstruction { return [self new]; }
- (void)setTimeRange:(CMTimeRange)range { _timeRange = range; }
- (void)setBackgroundColor:(CGColorRef)color { _color = (__bridge id)color; }
- (void)setLayerInstructions:(NSArray *)all { _layerInstructions = all ? [[NSArray alloc] initWithArray:all copyItems:YES] : @[]; }
- (void)setEnablePostProcessing:(BOOL)on { _enablePostProcessing = on; }
- (void)setRequiredSourceSampleDataTrackIDs:(NSArray *)numbers { _data = [numbers copy] ?: @[]; }
@end

// ---- Core Animation around a film ----
@implementation AVVideoCompositionCoreAnimationTool {
  CMPersistentTrackID _number;
  CALayer *_whole;
  NSArray<CALayer *> *_films;
}
+ (instancetype)videoCompositionCoreAnimationToolWithAdditionalLayer:(CALayer *)layer asTrackID:(CMPersistentTrackID)number {
  AVVideoCompositionCoreAnimationTool *t = [self new];
  t->_whole = layer;
  t->_number = number;
  return t;
}
+ (instancetype)videoCompositionCoreAnimationToolWithPostProcessingAsVideoLayer:(CALayer *)film inLayer:(CALayer *)whole {
  return [self videoCompositionCoreAnimationToolWithPostProcessingAsVideoLayers:film ? @[ film ] : @[] inLayer:whole];
}
+ (instancetype)videoCompositionCoreAnimationToolWithPostProcessingAsVideoLayers:(NSArray<CALayer *> *)films inLayer:(CALayer *)whole {
  AVVideoCompositionCoreAnimationTool *t = [self new];
  t->_whole = whole;
  t->_films = [films copy];
  return t;
}
- (CMPersistentTrackID)_apxTrackID { return _number; }
// UNDOCUMENTED: that the layers' origin is at the top left, as everywhere on a phone, whether or not geometryFlipped is set.
- (ApxFilmPicture *)_apxPictureAt:(double)t size:(CGSize)size {
  CGRect b = _whole.bounds;
  if (!(size.width >= 1 && size.height >= 1 && size.width <= 16384 && size.height <= 16384 && b.size.width > 0 && b.size.height > 0)) return nil;
  cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)lround(size.width), (int)lround(size.height));
  cairo_t *cr = cairo_create(s);
  cairo_scale(cr, size.width / b.size.width, size.height / b.size.height);
  cairo_translate(cr, -b.origin.x, -b.origin.y);
  ApxCALayoutTree(_whole);
  ApxCADisplayTree(_whole);
  ApxCARenderFilmLayer(_whole, cr, MAX(t, AVCoreAnimationBeginTimeAtZero));
  cairo_destroy(cr);
  return [[ApxDrawnPicture alloc] initWithSurface:s time:kCMTimeInvalid length:kCMTimeInvalid];
}
- (ApxFilmPicture *)_apxPictureAt:(double)t { return [self _apxPictureAt:t size:_whole.bounds.size]; }
- (ApxFilmPicture *)_apxAround:(ApxFilmPicture *)film at:(double)t size:(CGSize)size {
  if (_number || !_whole) return nil;
  CGImageRef image = [film copyImageTurned:nil within:CGSizeZero];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (CALayer *l in _films) l.contents = (__bridge id)image;
  [CATransaction commit];
  CGImageRelease(image);
  ApxFilmPicture *p = [self _apxPictureAt:t size:size];
  if (p) p->_time = film->_time, p->_length = film->_length;
  return p;
}
@end

// ---- The composition ----
typedef void (^Filter)(AVAsynchronousCIImageFilteringRequest *);
@implementation AVVideoComposition {
 @package
  Class _customVideoCompositorClass;
  id<AVVideoCompositing> _made;
  CMTime _frameDuration;
  CMPersistentTrackID _sourceTrackIDForFrameTiming;
  CGSize _renderSize;
  float _renderScale;
  NSArray *_instructions, *_sourceSampleDataTrackIDs;
  AVVideoCompositionCoreAnimationTool *_animationTool;
  NSString *_colorPrimaries, *_colorYCbCrMatrix, *_colorTransferFunction, *_perFrameHDRDisplayMetadataPolicy;
  Filter _filter;
}
- (instancetype)init {
  if ((self = [super init])) {
    _frameDuration = kCMTimeInvalid;
    _renderScale = 1;
    _instructions = _sourceSampleDataTrackIDs = @[];
    _perFrameHDRDisplayMetadataPolicy = AVVideoCompositionPerFrameHDRDisplayMetadataPolicyPropagate;
  }
  return self;
}
- (id)_apxCopyAs:(Class)kind {
  AVVideoComposition *c = [kind new];
  c->_customVideoCompositorClass = _customVideoCompositorClass;
  c->_frameDuration = _frameDuration;
  c->_sourceTrackIDForFrameTiming = _sourceTrackIDForFrameTiming;
  c->_renderSize = _renderSize;
  c->_renderScale = _renderScale;
  c->_instructions = _instructions;
  c->_sourceSampleDataTrackIDs = _sourceSampleDataTrackIDs;
  c->_animationTool = _animationTool;
  c->_colorPrimaries = _colorPrimaries;
  c->_colorYCbCrMatrix = _colorYCbCrMatrix;
  c->_colorTransferFunction = _colorTransferFunction;
  c->_perFrameHDRDisplayMetadataPolicy = _perFrameHDRDisplayMetadataPolicy;
  c->_filter = _filter;
  return c;
}
- (id)copyWithZone:(NSZone *)zone { return self.class == AVVideoComposition.class ? self : [self _apxCopyAs:AVVideoComposition.class]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxCopyAs:AVMutableVideoComposition.class]; }
- (Class)customVideoCompositorClass { return _customVideoCompositorClass; }
// The same with a compositor that is there already, which an export session shows before it begins.
- (AVVideoComposition *)_apxWithCompositor:(id<AVVideoCompositing>)one {
  AVVideoComposition *c = [self _apxCopyAs:AVVideoComposition.class];
  c->_made = one;
  return c;
}
- (id<AVVideoCompositing>)_apxCompositor { return _made ?: _customVideoCompositorClass ? [_customVideoCompositorClass new] : nil; }
- (CMTime)frameDuration { return _frameDuration; }
- (CMPersistentTrackID)sourceTrackIDForFrameTiming { return _sourceTrackIDForFrameTiming; }
- (CGSize)renderSize { return _renderSize; }
- (float)renderScale { return _renderScale; }
- (NSArray *)instructions { return _instructions; }
- (NSArray *)sourceSampleDataTrackIDs { return _sourceSampleDataTrackIDs; }
- (AVVideoCompositionCoreAnimationTool *)animationTool { return _animationTool; }
- (NSString *)colorPrimaries { return _colorPrimaries; }
- (NSString *)colorYCbCrMatrix { return _colorYCbCrMatrix; }
- (NSString *)colorTransferFunction { return _colorTransferFunction; }
- (NSString *)perFrameHDRDisplayMetadataPolicy { return _perFrameHDRDisplayMetadataPolicy; }
- (Filter)_apxFilter { return _filter; }

// All tracks with pictures over each other for as long as the asset lasts, each as its file turns it. UNDOCUMENTED: that it is one instruction, and
// the size for tracks of several sizes. Here that of the largest.
+ (id)_apxOf:(AVAsset *)asset like:(AVVideoCompositionInstruction *)like filter:(Filter)filter {
  AVMutableVideoComposition *c = [AVMutableVideoComposition new];
  AVMutableVideoCompositionInstruction *how = [like mutableCopy] ?: [AVMutableVideoCompositionInstruction new];
  how.timeRange = CMTimeRangeMake(kCMTimeZero, asset.duration);
  NSMutableArray *layers = [NSMutableArray array];
  CGSize size = CGSizeZero;
  float rate = 0;
  for (AVAssetTrack *t in [asset tracksWithMediaType:AVMediaTypeVideo]) {
    if (!t.isEnabled) continue;
    CGAffineTransform m = t.preferredTransform;
    CGRect r = CGRectApplyAffineTransform((CGRect){CGPointZero, t.naturalSize}, m);
    AVMutableVideoCompositionLayerInstruction *l = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:t];
    [l setTransform:CGAffineTransformConcat(m, CGAffineTransformMakeTranslation(-r.origin.x, -r.origin.y)) atTime:kCMTimeZero];
    [layers addObject:l];
    size = CGSizeMake(MAX(size.width, r.size.width), MAX(size.height, r.size.height));
    rate = MAX(rate, t.nominalFrameRate);
  }
  how.layerInstructions = layers;
  c->_frameDuration = rate > 0 ? fabs(rate - round(rate)) < 0.01 ? CMTimeMake(1, (int32_t)round(rate)) : CMTimeMake(1000, (int32_t)MIN(1e8, ceil(rate * 1000))) : CMTimeMake(1, 30);
  c->_renderSize = size;
  c->_instructions = @[ [how copy] ];
  c->_filter = filter;
  return self == AVVideoComposition.class ? [c copy] : c;
}
+ (void)_apxOf:(AVAsset *)asset like:(AVVideoCompositionInstruction *)like filter:(Filter)filter done:(void (^)(id, NSError *))done {
  [asset _apxLoad:^{
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      if ([asset _apxWait]) done([self _apxOf:asset like:like filter:filter], nil);
      else done(nil, asset->_error);
    });
  }];
}
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wmismatched-parameter-types"  // the composition, mutable or not
+ (id)videoCompositionWithPropertiesOfAsset:(AVAsset *)asset { return [self _apxOf:asset like:nil filter:nil]; }
+ (void)videoCompositionWithPropertiesOfAsset:(AVAsset *)asset completionHandler:(void (^_Nonnull)(id _Nullable, NSError *_Nullable))done { [self _apxOf:asset like:nil filter:nil done:done]; }
+ (id)videoCompositionWithAsset:(AVAsset *)asset applyingCIFiltersWithHandler:(Filter)filter { return [self _apxOf:asset like:nil filter:filter]; }
+ (void)videoCompositionWithAsset:(AVAsset *)asset applyingCIFiltersWithHandler:(Filter)filter completionHandler:(void (^_Nonnull)(id _Nullable, NSError *_Nullable))done {
  [self _apxOf:asset like:nil filter:filter done:done];
}

- (BOOL)isValidForAsset:(AVAsset *)asset timeRange:(CMTimeRange)range validationDelegate:(id<AVVideoCompositionValidationHandling>)d {
  return [self _apxFits:asset ? [asset tracksWithMediaType:AVMediaTypeVideo] : nil of:asset lasts:asset ? asset.duration : kCMTimeInvalid in:range delegate:d];
}
- (BOOL)isValidForTracks:(NSArray<AVAssetTrack *> *)tracks assetDuration:(CMTime)duration timeRange:(CMTimeRange)range validationDelegate:(id<AVVideoCompositionValidationHandling>)d {
  return [self _apxFits:tracks of:tracks.firstObject.asset lasts:duration in:range delegate:d];
}
- (void)determineValidityForAsset:(AVAsset *)asset timeRange:(CMTimeRange)range validationDelegate:(id<AVVideoCompositionValidationHandling>)d
                completionHandler:(void (^)(BOOL, NSError *))handler {
  void (^judge)(void) = ^{
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      if (asset && ![asset _apxWait]) return handler(NO, asset->_error);
      handler([self isValidForAsset:asset timeRange:range validationDelegate:d], nil);
    });
  };
  if (asset) [asset _apxLoad:judge];
  else judge();
}
// Goes on behind a mistake only when the delegate wants to hear of the next one.
- (BOOL)_apxFits:(NSArray<AVAssetTrack *> *)tracks of:(AVAsset *)asset lasts:(CMTime)duration in:(CMTimeRange)range delegate:(id<AVVideoCompositionValidationHandling>)d {
  BOOL fine = YES;
  SEL key = @selector(videoComposition:shouldContinueValidatingAfterFindingInvalidValueForKey:), hole = @selector(videoComposition:shouldContinueValidatingAfterFindingEmptyTimeRange:),
      wrong = @selector(videoComposition:shouldContinueValidatingAfterFindingInvalidTimeRangeInInstruction:),
      track = @selector(videoComposition:shouldContinueValidatingAfterFindingInvalidTrackIDInInstruction:layerInstruction:asset:);
#define MISTAKE(selector, ...)                                       \
  do {                                                               \
    fine = NO;                                                       \
    if (![d respondsToSelector:selector] || !(__VA_ARGS__)) return NO; \
  } while (0)
  if (!(CMTIME_IS_NUMERIC(_frameDuration) && _frameDuration.value > 0)) MISTAKE(key, [d videoComposition:self shouldContinueValidatingAfterFindingInvalidValueForKey:@"frameDuration"]);
  if (!(_renderSize.width > 0 && _renderSize.height > 0)) MISTAKE(key, [d videoComposition:self shouldContinueValidatingAfterFindingInvalidValueForKey:@"renderSize"]);
  if (!(_renderScale > 0)) MISTAKE(key, [d videoComposition:self shouldContinueValidatingAfterFindingInvalidValueForKey:@"renderScale"]);
  CMTime at = CMTIME_IS_NUMERIC(range.start) ? range.start : kCMTimeZero, last = kCMTimeZero, end = CMTimeRangeGetEnd(range);
  if (!CMTIME_IS_NUMERIC(end)) end = duration;
  if (CMTIME_IS_NUMERIC(duration)) end = CMTimeMinimum(end, duration);
  for (id<AVVideoCompositionInstruction> i in _instructions) {
    CMTimeRange r = i.timeRange;
    if (!CMTIMERANGE_IS_VALID(r) || CMTIMERANGE_IS_EMPTY(r) || CMTimeCompare(r.start, last) < 0) {
      MISTAKE(wrong, [d videoComposition:self shouldContinueValidatingAfterFindingInvalidTimeRangeInInstruction:i]);
      continue;
    }
    if (CMTimeCompare(r.start, at) > 0 && (!CMTIME_IS_NUMERIC(end) || CMTimeCompare(at, end) < 0))
      MISTAKE(hole, [d videoComposition:self shouldContinueValidatingAfterFindingEmptyTimeRange:CMTimeRangeFromTimeToTime(at, r.start)]);
    last = CMTimeRangeGetEnd(r);
    at = CMTimeMaximum(at, last);
    if (!tracks || ![(id)i isKindOfClass:AVVideoCompositionInstruction.class]) continue;
    for (AVVideoCompositionLayerInstruction *l in ((AVVideoCompositionInstruction *)i).layerInstructions) {
      BOOL known = _animationTool._apxTrackID && l.trackID == _animationTool._apxTrackID;
      for (AVAssetTrack *t in tracks) known |= t.trackID == l.trackID;
      if (!known) MISTAKE(track, [d videoComposition:self shouldContinueValidatingAfterFindingInvalidTrackIDInInstruction:i layerInstruction:l asset:asset]);
    }
  }
  if (CMTIME_IS_NUMERIC(end) && CMTimeCompare(at, end) < 0) MISTAKE(hole, [d videoComposition:self shouldContinueValidatingAfterFindingEmptyTimeRange:CMTimeRangeFromTimeToTime(at, end)]);
  return fine;
}
@end
#pragma clang diagnostic ignored "-Wincomplete-implementation"  // what only has narrower types here is the class before's
@implementation AVMutableVideoComposition
@dynamic customVideoCompositorClass, frameDuration, sourceTrackIDForFrameTiming, renderSize, renderScale, instructions, animationTool, sourceSampleDataTrackIDs, colorPrimaries,
    colorYCbCrMatrix, colorTransferFunction, perFrameHDRDisplayMetadataPolicy;
+ (AVMutableVideoComposition *)videoComposition { return [self new]; }
+ (AVMutableVideoComposition *)videoCompositionWithPropertiesOfAsset:(AVAsset *)asset prototypeInstruction:(AVVideoCompositionInstruction *)like { return [self _apxOf:asset like:like filter:nil]; }
+ (void)videoCompositionWithPropertiesOfAsset:(AVAsset *)asset prototypeInstruction:(AVVideoCompositionInstruction *)like completionHandler:(void (^)(AVMutableVideoComposition *, NSError *))done {
  [self _apxOf:asset like:like filter:nil done:done];
}
- (void)setCustomVideoCompositorClass:(Class)kind { _customVideoCompositorClass = kind; }
- (void)setFrameDuration:(CMTime)time { _frameDuration = time; }
- (void)setSourceTrackIDForFrameTiming:(CMPersistentTrackID)number { _sourceTrackIDForFrameTiming = number; }
- (void)setRenderSize:(CGSize)size { _renderSize = size; }
- (void)setRenderScale:(float)scale { _renderScale = scale; }
- (void)setInstructions:(NSArray *)all {  // an app's own ones need not be able to be copied
  NSMutableArray *copies = [NSMutableArray array];
  for (id i in all) [copies addObject:[i isKindOfClass:AVVideoCompositionInstruction.class] && [i class] == AVMutableVideoCompositionInstruction.class ? [i copy] : i];
  _instructions = copies;
}
- (void)setAnimationTool:(AVVideoCompositionCoreAnimationTool *)tool { _animationTool = tool; }
- (void)setSourceSampleDataTrackIDs:(NSArray *)numbers { _sourceSampleDataTrackIDs = [numbers copy] ?: @[]; }
- (void)setColorPrimaries:(NSString *)s { _colorPrimaries = [s copy]; }
- (void)setColorYCbCrMatrix:(NSString *)s { _colorYCbCrMatrix = [s copy]; }
- (void)setColorTransferFunction:(NSString *)s { _colorTransferFunction = [s copy]; }
- (void)setPerFrameHDRDisplayMetadataPolicy:(NSString *)s { _perFrameHDRDisplayMetadataPolicy = [s copy]; }
@end

// ---- Requests to an app: it answers whenever it wants, on any thread, once ----
@interface ApxAnswer : NSObject {
 @package
  dispatch_semaphore_t _came;
  CVPixelBufferRef _buffer;
  NSError *_error;
  BOOL _over;
}
@end
@implementation ApxAnswer
- (instancetype)init {
  if ((self = [super init])) _came = dispatch_semaphore_create(0);
  return self;
}
- (void)dealloc { CVPixelBufferRelease(_buffer); }
- (void)give:(CVPixelBufferRef)buffer error:(NSError *)error {
  @synchronized(self) {
    if (_over) return;
    _over = YES;
    _buffer = CVPixelBufferRetain(buffer);
    _error = error;
  }
  dispatch_semaphore_signal(_came);
}
- (BOOL)wait:(double)seconds {
  BOOL came = !dispatch_semaphore_wait(_came, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)));
  [self give:NULL error:nil];  // what comes later is not looked at
  return came;
}
@end
static NSError *cancelled(void) { return ApxMediaError(AVErrorOperationCancelled, @"Operation Cancelled", @"The request was cancelled."); }

@implementation AVVideoCompositionRenderContext {
  NSDictionary *_attributes;
}
- (instancetype)_initApxWith:(AVVideoComposition *)composition size:(CGSize)size attributes:(NSDictionary *)attributes {
  if ((self = [super init])) {
    _videoComposition = composition;
    _size = size;
    _renderScale = composition.renderScale > 0 ? composition.renderScale : 1;
    _renderTransform = CGAffineTransformMakeScale(_renderScale, _renderScale);
    _pixelAspectRatio = (AVPixelAspectRatio){1, 1};
    _highQualityRendering = YES;
    NSMutableDictionary *all = [attributes ?: @{} mutableCopy];
    all[(__bridge id)kCVPixelBufferWidthKey] = all[(__bridge id)kCVPixelBufferHeightKey] = nil;
    _attributes = all;
  }
  return self;
}
- (CVPixelBufferRef)newPixelBuffer {
  id wanted = _attributes[(__bridge id)kCVPixelBufferPixelFormatTypeKey];
  if ([wanted isKindOfClass:NSArray.class]) wanted = [wanted firstObject];
  CVPixelBufferRef b = NULL;
  CVPixelBufferCreate(NULL, (size_t)_size.width, (size_t)_size.height, wanted ? [wanted unsignedIntValue] : kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)_attributes, &b);
  return b;
}
@end
@implementation AVVideoCompositionRenderHint
- (instancetype)init {
  if ((self = [super init])) _startCompositionTime = _endCompositionTime = kCMTimeInvalid;
  return self;
}
@end
@implementation AVAsynchronousVideoCompositionRequest {
  NSDictionary *_frames;
  ApxAnswer *_answer;
}
- (instancetype)_initApxWith:(AVVideoCompositionRenderContext *)context time:(CMTime)time tracks:(NSArray *)numbers frames:(NSDictionary *)frames how:(id<AVVideoCompositionInstruction>)how {
  if ((self = [super init])) {
    _renderContext = context;
    _compositionTime = time;
    _sourceTrackIDs = numbers;
    _frames = frames;
    _videoCompositionInstruction = how;
    _answer = [ApxAnswer new];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (CVPixelBufferRef)sourceFrameByTrackID:(CMPersistentTrackID)number { return (__bridge CVPixelBufferRef)_frames[@(number)]; }
- (CMSampleBufferRef)sourceSampleBufferByTrackID:(CMPersistentTrackID)number { return NULL; }  // of tracks with data, which no composition here has
- (AVTimedMetadataGroup *)sourceTimedMetadataByTrackID:(CMPersistentTrackID)number { return nil; }
- (void)finishWithComposedVideoFrame:(CVPixelBufferRef)frame { [_answer give:frame error:nil]; }
- (void)finishWithError:(NSError *)error { [_answer give:NULL error:error]; }
- (void)finishCancelledRequest { [_answer give:NULL error:cancelled()]; }
- (BOOL)_apxWait:(double)seconds { return [_answer wait:seconds]; }
- (CVPixelBufferRef)_apxResult { return _answer->_buffer; }
- (NSError *)_apxError { return _answer->_error; }
@end
@implementation AVAsynchronousCIImageFilteringRequest {
  ApxAnswer *_answer;
  size_t _w, _h;
}
- (instancetype)_initApxWith:(CVPixelBufferRef)picture size:(CGSize)size time:(CMTime)time {
  if ((self = [super init])) {
    _sourceImage = [CIImage imageWithCVPixelBuffer:picture];
    _renderSize = size;
    _compositionTime = time;
    _answer = [ApxAnswer new];
    _w = CVPixelBufferGetWidth(picture);
    _h = CVPixelBufferGetHeight(picture);
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)finishWithImage:(CIImage *)image context:(CIContext *)context {
  static CIContext *usual;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ usual = [CIContext contextWithOptions:nil]; });
  CVPixelBufferRef b = NULL;
  CVPixelBufferCreate(NULL, _w, _h, kCVPixelFormatType_32BGRA, NULL, &b);
  if (b && image) [context ?: usual render:image toCVPixelBuffer:b];
  [_answer give:image ? b : NULL error:nil];
  CVPixelBufferRelease(b);
}
- (void)finishWithError:(NSError *)error { [_answer give:NULL error:error]; }
- (BOOL)_apxWait:(double)seconds { return [_answer wait:seconds]; }
- (CVPixelBufferRef)_apxResult { return _answer->_buffer; }
- (NSError *)_apxError { return _answer->_error; }
@end
