// What a composition gives to whoever plays or reads it: the samples, the sound and the pictures of its parts as if they were one track, and the
// pictures of several tracks laid over each other, as a video composition says.
#import "SoundReader.h"
#import "VideoComposition_Private.h"
#import "../../CoreGraphics/CGPrivate.h"
#import "../../CoreImage/CoreImage_Private.h"
#import "../../CoreImage/Barcode_Private.h"
#import "../../QuartzCore/QuartzCore_Private.h"

static NSError *unreadable(void) { return ApxMediaError(AVErrorDecodeFailed, @"Cannot Decode", @"The media data could not be decoded. It may be damaged."); }

// ---- Samples ----
enum { MOST_SAMPLES = 2000000 };
static const int32_t FINEST = 705600000;  // the usual timescales of films and rates of sounds are parts of it
@implementation ApxComposedSamples {
  ApxMediaTrack _own;
  uint32_t *_which;  // of each sample: the number of its part
  uint8_t *_hidden;
  uint32_t _room;
  BOOL _tried;
}
- (instancetype)initWithAsset:(AVAsset *)asset track:(AVAssetTrack *)track {
  if (!(self = [super init])) return nil;
  _track = track;
  _ends = INFINITY;
  _own = *track._apxMedia;
  _t = &_own;
  _parts = [asset _apxPartsOf:track];
  NSMapTable *known = [NSMapTable strongToStrongObjectsMapTable];
  NSMutableArray *files = [NSMutableArray array];
  for (ApxPart *p in _parts) {
    ApxTrackSamples *f = p->_track ? [known objectForKey:p->_track] ?: [[ApxTrackSamples alloc] initWithAsset:p->_asset track:p->_track] : nil;
    if (f) [known setObject:f forKey:p->_track];
    [files addObject:f ?: NSNull.null];
  }
  _files = files;
  return self;
}
- (void)dealloc {
  free(_which);
  free(_hidden);
}
- (void)cancel { for (ApxTrackSamples *f in _files) if (f != (id)NSNull.null) [f cancel]; }
- (BOOL)add:(ApxSample)s of:(NSUInteger)part hidden:(BOOL)hidden {
  if (_samples->count >= MOST_SAMPLES) {
    _samples->whole = 0;
    return NO;
  }
  if (_samples->count == _room) {
    uint32_t room = MAX(256, _room * 2);
    ApxSample *a = realloc(_samples->sample, room * sizeof *a);
    if (a) _samples->sample = a;
    uint32_t *b = a ? realloc(_which, room * sizeof *b) : NULL;
    if (b) _which = b;
    uint8_t *c = b ? realloc(_hidden, room) : NULL;
    if (!c) return NO;
    _hidden = c;
    _room = room;
  }
  _which[_samples->count] = (uint32_t)part;
  _hidden[_samples->count] = hidden;
  _samples->sample[_samples->count++] = s;
  return YES;
}
- (void)addPart:(NSUInteger)number {
  ApxPart *p = _parts[number];
  ApxTrackSamples *f = _files[number];
  const ApxSamples *all = f->_samples;
  const ApxMediaTrack *t = f->_t;
  double scale = _own.timescale, own = MAX(1, t->timescale), k = p->_length > 0 ? p->_shown / p->_length : 1;
  double end = p->_in + p->_length;
  // Whole ticks as long as nothing is stretched, so that what follows without a hole in the file does so here.
  BOOL plain = !CMTimeCompare(p->_source.duration, p->_target.duration) && _own.timescale % MAX(1, t->timescale) == 0;
  int64_t times = plain ? _own.timescale / MAX(1, t->timescale) : 1, begins = llround(t->start * own) - t->from;
  int64_t in = CMTimeConvertScale(p->_source.start, (int32_t)_own.timescale, kCMTimeRoundingMethod_Default).value;
  int64_t out = CMTimeConvertScale(p->_target.start, (int32_t)_own.timescale, kCMTimeRoundingMethod_Default).value;
  int64_t (^here)(int64_t) = ^(int64_t tick) { return plain ? (tick + begins) * times - in + out : llround((p->_out + ((double)(tick + begins) / own - p->_in) * k) * scale); };
  uint32_t i = all->shown[[f rankAt:p->_in]];
  while (i && !all->sample[i].key) i--;
  for (; i < all->count; i++) {
    ApxSample s = all->sample[i];
    double at = (double)(ApxSampleShown(&s) + begins) / own, length = s.length / own;
    BOOL hidden = at + length <= p->_in + 1e-6 && t->kind == 'vide';
    if (at >= end - 1e-6) {  // later ones may be shown earlier, and need it
      BOOL last = YES;
      for (uint32_t n = i + 1; all->reorder && n < all->count && n <= i + 16; n++) last &= (double)(ApxSampleShown(all->sample + n) + begins) / own >= end - 1e-6;
      if (last) return;
      hidden = YES;
    }
    int64_t ticks = here(s.ticks), shown = here(ApxSampleShown(&s));
    if (s.count > 1 && s.length) {  // frames of sound, of which only some may be wanted
      double each = length / s.count;
      uint32_t bytes = s.size / s.count, skip = (uint32_t)MIN(s.count, MAX(0, floor((p->_in - at) / each + 1e-3))), rest = (uint32_t)MIN(s.count, ceil((end - at) / each - 1e-3));
      if (skip >= rest) continue;
      ticks = shown = here(ApxSampleShown(&s) + (int64_t)skip * s.length / s.count);
      s.at += (int64_t)skip * bytes;
      s.length = (uint32_t)((uint64_t)s.length * (rest - skip) / s.count);
      s.count = rest - skip;
      s.size = s.count * bytes;
    }
    s.ticks = ticks;
    s.shift = (int32_t)MAX(INT32_MIN, MIN(INT32_MAX, shown - ticks));
    s.length = (uint32_t)MIN(UINT32_MAX, plain ? (double)s.length * times : s.length / own * k * scale);
    if (![self add:s of:number hidden:hidden]) return;
  }
}
- (BOOL)open {
  if (_tried) return _samples != NULL;
  _error = nil;
  uint32_t scale = 0;
  BOOL same = YES;
  for (NSUInteger i = 0; i < _files.count; i++) {
    ApxTrackSamples *f = _files[i];
    if (f == (id)NSNull.null) {
      if (!CMTIMERANGE_IS_VALID(_parts[i]->_source)) continue;
      _error = ApxMediaError(AVErrorNoSourceTrack, @"The operation could not be completed", @"The media of a segment was not found.");
      return NO;
    }
    if (![f open]) {
      if (f->_empty) continue;
      _error = f->_error;
      _unread = f->_unread;
      return NO;
    }
    if (!scale) scale = f->_t->timescale;
    same &= scale == f->_t->timescale && !CMTimeCompare(_parts[i]->_source.duration, _parts[i]->_target.duration);
  }
  _tried = YES;
  _own.timescale = same && scale && scale <= INT32_MAX ? scale : FINEST;
  _samples = calloc(1, sizeof *_samples);
  if (!_samples) return NO;
  _samples->whole = 1;
  for (NSUInteger i = 0; i < _files.count && _samples->whole; i++) {
    ApxTrackSamples *f = _files[i];
    if (f == (id)NSNull.null || !f->_samples) continue;
    _samples->reorder = MAX(_samples->reorder, f->_samples->reorder);
    [self addPart:i];
  }
  if (!_samples->whole) apx_gap("AVFoundation: a composition with more than two million samples (what follows is left out)");
  uint32_t n = _samples->count;
  _samples->shown = malloc(MAX(1, n) * sizeof(uint32_t));
  if (!n || !_samples->shown) {
    ApxMediaSamplesClose(_samples);
    _samples = NULL;
    _empty = !n;
    _error = unreadable();
    return NO;
  }
  // They are nearly in order: each is moved to the front past the few that are shown after it.
  for (uint32_t i = 0; i < n; i++) {
    uint32_t to = i;
    int64_t its = ApxSampleShown(_samples->sample + i);
    while (to && i - to < 256 && ApxSampleShown(_samples->sample + _samples->shown[to - 1]) > its) _samples->shown[to] = _samples->shown[to - 1], to--;
    _samples->shown[to] = i;
  }
  return YES;
}
- (NSData *)bytesOf:(uint32_t)number {
  ApxTrackSamples *f = _files[_which[number]];
  const ApxSample *s = _samples->sample + number;
  NSData *d = [f bytesAt:s->at size:s->size];
  if (!d) _error = f->_error;
  return d;
}
- (CMFormatDescriptionRef)formatOf:(uint32_t)number { return [_files[_which[number]] formatOf:number]; }
- (BOOL)hides:(uint32_t)number { return _hidden[number]; }
- (uint32_t)partOf:(uint32_t)number { return _which[number]; }
@end

// ---- Sound ----
@implementation ApxComposedSound {
  ApxComposedSamples *_all;
  ApxSoundReader *_inner;
  NSUInteger _part;
  double _from, _begins;  // _begins: in the part's own time
}
- (instancetype)initWithSamples:(ApxTrackSamples *)file from:(double)start {
  if ((self = [super init])) {
    _all = (ApxComposedSamples *)file;
    _from = start;
  }
  return self;
}
- (NSData *)next {
  while (!_error && _part < _all->_parts.count) @autoreleasepool {
    ApxPart *p = _all->_parts[_part];
    ApxTrackSamples *f = _all->_files[_part];
    if (f == (id)NSNull.null || !f->_samples || p->_out + p->_shown <= _from) {
      _part++;
      continue;
    }
    if (!_inner) {
      _begins = MAX(p->_in, [p takes:_from]);
      _inner = [[ApxSoundReader alloc] initWithSamples:f from:_begins];
    }
    NSData *d = [_inner next];
    if (!d && (_error = _inner->_error)) return nil;
    int64_t skip = 0, n = 0;
    if (d && _inner->_channels > 0 && _inner->_rate > 0) {
      int64_t frames = (int64_t)(d.length / sizeof(float)) / _inner->_channels;
      skip = (int64_t)MAX(0, MIN((double)frames, rint((_begins - _inner->_time) * _inner->_rate)));
      if (skip >= frames) continue;
      n = (int64_t)MIN((double)frames, rint((p->_in + p->_length - _inner->_time) * _inner->_rate)) - skip;
    }
    if (n <= 0) {
      _inner = nil;
      _part++;
      continue;
    }
    _channels = _inner->_channels;
    _time = [p shows:_inner->_time + (double)skip / _inner->_rate];
    _rate = p->_shown > 0 ? _inner->_rate * p->_length / p->_shown : _inner->_rate;  // UNDOCUMENTED: the pitch changes with the speed
    NSUInteger each = (NSUInteger)_channels * sizeof(float);
    return [d subdataWithRange:NSMakeRange((NSUInteger)skip * each, (NSUInteger)n * each)];
  }
  return nil;
}
@end

// ---- Pictures that were drawn ----
static void letBuffer(void *b) { CVPixelBufferRelease(b); }
@implementation ApxDrawnPicture {
  cairo_surface_t *_drawn;
  CVPixelBufferRef _buffer;
  ApxFilmPicture *_other;
}
- (instancetype)initWithSurface:(void *)surface time:(CMTime)time length:(CMTime)length {
  if ((self = [super init])) _drawn = surface, _time = time, _length = length;
  return self;
}
- (instancetype)initWithBuffer:(CVPixelBufferRef)buffer time:(CMTime)time length:(CMTime)length {
  if ((self = [super init])) _buffer = CVPixelBufferRetain(buffer), _time = time, _length = length;
  return self;
}
- (instancetype)initWithPicture:(ApxFilmPicture *)other time:(CMTime)time length:(CMTime)length {
  if ((self = [super init])) _other = other, _time = time, _length = length;
  return self;
}
- (void)dealloc {
  if (_drawn) cairo_surface_destroy(_drawn);
  CVPixelBufferRelease(_buffer);
}
- (CGSize)size {
  if (_other) return _other.size;
  if (_buffer) return CGSizeMake(CVPixelBufferGetWidth(_buffer), CVPixelBufferGetHeight(_buffer));
  return CGSizeMake(cairo_image_surface_get_width(_drawn), cairo_image_surface_get_height(_drawn));
}
- (void *)surfaceFor:(CGSize)size {
  if (_other) return [_other surfaceFor:size];
  @synchronized(self) {
    if (_drawn || !_buffer) return _drawn;
    if (CVPixelBufferGetPixelFormatType(_buffer) == kCVPixelFormatType_32BGRA) {
      int w = (int)CVPixelBufferGetWidth(_buffer), h = (int)CVPixelBufferGetHeight(_buffer);
      static const cairo_user_data_key_t key;
      CVPixelBufferLockBaseAddress(_buffer, kCVPixelBufferLock_ReadOnly);
      _drawn = cairo_image_surface_create_for_data(CVPixelBufferGetBaseAddress(_buffer), CAIRO_FORMAT_ARGB32, w, h, (int)CVPixelBufferGetBytesPerRow(_buffer));
      CVPixelBufferUnlockBaseAddress(_buffer, kCVPixelBufferLock_ReadOnly);
      cairo_surface_set_user_data(_drawn, &key, CVPixelBufferRetain(_buffer), letBuffer);
      return _drawn;
    }
    CGImageRef image = apx_image_of_pixels(_buffer);
    if (image) _drawn = cairo_surface_reference(ApxCGImageGetSurface(image));
    CGImageRelease(image);
    return _drawn;
  }
}
- (CVPixelBufferRef)copyBuffer:(NSDictionary *)attributes {
  if (_other) return [_other copyBuffer:attributes];
  return ApxSurfaceCopyBuffer([self surfaceFor:CGSizeZero], _buffer, attributes);
}
@end
CVPixelBufferRef ApxSurfaceCopyBuffer(cairo_surface_t *s, CVPixelBufferRef same, NSDictionary *attributes) {
  id wanted = attributes[(__bridge id)kCVPixelBufferPixelFormatTypeKey];
  NSArray *all = [wanted isKindOfClass:NSArray.class] ? wanted : wanted ? @[ wanted ] : @[ @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) ];
  OSType format = 0;
  for (NSNumber *n in all) if (!format && (n.unsignedIntValue == kCVPixelFormatType_32BGRA || apx_has_planes(n.unsignedIntValue))) format = n.unsignedIntValue;
  if (!format) {
    apx_gap([NSString stringWithFormat:@"AVFoundation: pictures of a film as pixel format %@", ApxMediaCode([all.firstObject unsignedIntValue])].UTF8String);
    return NULL;
  }
  if (!s) return NULL;
  int own = cairo_image_surface_get_width(s), tall = cairo_image_surface_get_height(s);
  int w = [attributes[(__bridge id)kCVPixelBufferWidthKey] intValue], h = [attributes[(__bridge id)kCVPixelBufferHeightKey] intValue];
  if (w <= 0 || h <= 0) w = own, h = tall;
  if (same && CVPixelBufferGetPixelFormatType(same) == format && w == own && h == tall) return CVPixelBufferRetain(same);
  if (w > 16384 || h > 16384) return NULL;
  cairo_surface_t *fits = cairo_surface_reference(s);
  if (w != own || h != tall) {
    cairo_surface_destroy(fits);
    fits = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    cairo_t *cr = cairo_create(fits);
    ApxFilmPaint(cr, s, CGSizeMake(w, h), CGAffineTransformIdentity, 1);
    cairo_destroy(cr);
  }
  cairo_surface_flush(fits);
  CVPixelBufferRef b = NULL;
  const uint8_t *from = cairo_image_surface_get_data(fits);
  size_t stride = (size_t)cairo_image_surface_get_stride(fits);
  if (from && !CVPixelBufferCreate(NULL, (size_t)w, (size_t)h, format, (__bridge CFDictionaryRef)attributes, &b)) {
    CVPixelBufferLockBaseAddress(b, 0);
    if (format == kCVPixelFormatType_32BGRA) {
      uint8_t *to = CVPixelBufferGetBaseAddress(b);
      for (int y = 0; y < h; y++) memcpy(to + (size_t)y * CVPixelBufferGetBytesPerRow(b), from + (size_t)y * stride, (size_t)w * 4);
    } else {
      CVBufferSetAttachment(b, kCVImageBufferYCbCrMatrixKey, h >= 720 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4, kCVAttachmentMode_ShouldPropagate);
      NSMutableData *pixels = [NSMutableData dataWithLength:(NSUInteger)w * (NSUInteger)h * 4];
      uint8_t *to = pixels.mutableBytes;
      for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++, to += 4) {
          const uint8_t *c = from + (size_t)y * stride + (size_t)x * 4;
          to[0] = c[2], to[1] = c[1], to[2] = c[0], to[3] = 255;
        }
      apx_fill_planes(b, pixels.bytes, 0, 0, w, h);
    }
    CVPixelBufferUnlockBaseAddress(b, 0);
  }
  cairo_surface_destroy(fits);
  return b;
}

// ---- The pictures of one track ----
@implementation ApxTrackFilm {
  NSArray<ApxPart *> *_parts;
  NSMutableArray<NSArray *> *_open;  // pairs of a track and its film; the last one was used last
  ApxFilmPicture *_inner, *_given;   // the one that was asked for last, as its film has it and as it went out
  ApxPart *_givenOf;
  BOOL _cancelled;
}
- (instancetype)initWithAsset:(AVAsset *)asset track:(AVAssetTrack *)track {
  if ((self = [super init])) {
    _parts = [asset _apxPartsOf:track];
    _open = [NSMutableArray array];
  }
  return self;
}
- (void)cancel {
  @synchronized(_open) {
    _cancelled = YES;
    for (NSArray *pair in _open) [(ApxFilm *)pair[1] cancel];
  }
}
- (ApxFilm *)filmOf:(ApxPart *)p {
  @synchronized(_open) {
    for (NSArray *pair in [_open copy]) {
      if (pair[0] != p->_track) continue;
      [_open removeObjectIdenticalTo:pair];
      [_open addObject:pair];
      return pair[1];
    }
    ApxFilm *film = p->_track && !_cancelled ? [[ApxFilm alloc] initWithAsset:p->_asset track:p->_track] : nil;
    if (!film) {
      _error = _cancelled ? ApxMediaError(AVErrorOperationCancelled, @"Operation Cancelled", @"The pictures were cancelled.")
               : p->_track ? ApxNoDecoder() : ApxMediaError(AVErrorNoSourceTrack, @"The operation could not be completed", @"The media of a segment was not found.");
      return nil;
    }
    [_open addObject:@[ p->_track, film ]];
    if (_open.count > 2) [_open removeObjectAtIndex:0];
    return film;
  }
}
- (ApxFilmPicture *)pictureAt:(double)t from:(double *)from until:(double *)until {
  _error = nil;
  _unread = NO;
  ApxPart *p = nil;
  *from = -INFINITY, *until = INFINITY;
  for (ApxPart *one in _parts) {
    if (t < one->_out) {
      *until = one->_out - 1e-6;
      break;
    }
    if (t < one->_out + one->_shown - 1e-6) {
      p = one;
      break;
    }
    *from = one->_out + one->_shown - 1e-6;
  }
  if (!p) return nil;
  double end = p->_out + p->_shown - 1e-6;
  *from = p->_out - 1e-6;
  *until = end;
  if (!CMTIMERANGE_IS_VALID(p->_source)) return nil;
  ApxFilm *film = [self filmOf:p];
  if (!film) return nil;
  double there = MIN(MAX([p takes:t], p->_in), p->_in + p->_length - 1e-6), a, b;
  if (there < p->_track._apxMedia->start - 1e-6) {  // the track itself begins later
    *until = MIN(end, [p shows:p->_track._apxMedia->start] - 1e-6);
    return nil;
  }
  ApxFilmPicture *own = [film pictureAt:there early:nil];
  if (!own) {
    if (film.empty) return nil;
    _error = film.error ?: unreadable();
    _unread = film.unread;
    return nil;
  }
  [film from:&a until:&b of:there];
  *from = MAX(*from, [p shows:a]);
  *until = MIN(end, isfinite(b) ? [p shows:b + 1e-6] - 1e-6 : INFINITY);
  if (own == _inner && p == _givenOf) return _given;
  CMTime begins = CMTimeMaximum(p->_target.start, CMTimeMapTimeFromRangeToRange(own->_time, p->_source, p->_target));
  CMTime over = CMTimeMinimum(CMTimeRangeGetEnd(p->_target), CMTimeAdd(CMTimeMapTimeFromRangeToRange(own->_time, p->_source, p->_target), CMTimeMapDurationFromRangeToRange(own->_length, p->_source, p->_target)));
  _inner = own;
  _givenOf = p;
  return _given = [[ApxDrawnPicture alloc] initWithPicture:own time:begins length:CMTimeSubtract(over, begins)];
}
@end

// ---- The pictures of several tracks ----
static const double COMPOSITOR_SECONDS = 10;  // so long an app's compositor may work on one picture before it counts as failed
static cairo_surface_t *plane(CGSize size) {
  double w = lround(size.width), h = lround(size.height);
  cairo_surface_t *s = w >= 1 && h >= 1 && w <= 16384 && h <= 16384 ? cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)w, (int)h) : NULL;
  if (s && cairo_surface_status(s)) {
    cairo_surface_destroy(s);
    return NULL;
  }
  return s;
}
CGSize ApxRenderedSize(AVVideoComposition *c, AVAsset *asset) {
  CGSize s = c.renderSize;
  if (!(s.width >= 1 && s.height >= 1)) s = asset._apxNatural;
  double k = c.renderScale > 0 ? c.renderScale : 1;
  return CGSizeMake(MIN(16384, MAX(1, round(s.width * k))), MIN(16384, MAX(1, round(s.height * k))));
}
@implementation ApxComposedFilm {
  AVAsset *_asset;
  NSArray<AVAssetTrack *> *_tracks;
  AVVideoComposition *_c;
  NSMutableDictionary<NSNumber *, ApxTrackFilm *> *_films;
  id<AVVideoCompositing> _compositor;
  AVVideoCompositionRenderContext *_context;
  AVAsynchronousVideoCompositionRequest *_request;  // the compositor's present one; guarded by _films
  ApxFilmPicture *_black;
  NSError *_error;
  BOOL _unread, _opened, _cancelled;
  double _from, _until, _of;
}
- (instancetype)initWithAsset:(AVAsset *)asset tracks:(NSArray<AVAssetTrack *> *)tracks composition:(AVVideoComposition *)composition {
  if ((self = [super init])) {
    _asset = asset;
    _tracks = tracks;
    _c = [composition copy];
    _films = [NSMutableDictionary dictionary];
    for (AVAssetTrack *t in composition ? tracks : tracks.count ? @[ tracks[0] ] : @[]) _films[@(t.trackID)] = [[ApxTrackFilm alloc] initWithAsset:asset track:t];
    Class kind = _c.customVideoCompositorClass;
    if (kind) {
      _compositor = _c._apxCompositor;
      _context = [[AVVideoCompositionRenderContext alloc] _initApxWith:_c size:ApxRenderedSize(_c, asset) attributes:_compositor.requiredPixelBufferAttributesForRenderContext];
      [_compositor renderContextChanged:_context];
    }
  }
  return self;
}
- (id<AVVideoCompositing>)compositor { return _compositor; }
- (void)cancel {
  AVAsynchronousVideoCompositionRequest *request;
  @synchronized(_films) {
    _cancelled = YES;
    request = _request;
  }
  for (ApxTrackFilm *f in _films.allValues) [f cancel];
  if (!request) return;
  if ([_compositor respondsToSelector:@selector(cancelAllPendingVideoCompositionRequests)]) [_compositor cancelAllPendingVideoCompositionRequests];
  [request finishCancelledRequest];
}
- (BOOL)opened { return _opened; }
- (NSError *)error { return _error; }
- (BOOL)unread { return _unread; }
- (double)lost:(double)seconds { return _until > seconds ? _until + 2e-6 : INFINITY; }
- (void)from:(double *)from until:(double *)until of:(double)seconds { *from = _from, *until = _until; }
- (ApxFilmPicture *)pictureOf:(CMPersistentTrackID)number at:(double)t {  // nil: nothing, or _error
  double from, until;
  ApxTrackFilm *f = _films[@(number)];
  if (!f) return nil;  // an instruction may name a track that there is not
  ApxFilmPicture *p = [f pictureAt:t from:&from until:&until];
  if (f->_error) {
    _error = f->_error;
    _unread |= f->_unread;
  }
  return p;
}
- (ApxFilmPicture *)pictureAt:(double)t early:(void (^)(ApxFilmPicture *))early {
  _error = nil;
  _unread = NO;
  if (!_c) return [self plainAt:t];
  CMTime each = _c.frameDuration;
  if (!CMTIME_IS_NUMERIC(each) || each.value <= 0) each = CMTimeMake(1, 30);
  double f = CMTimeGetSeconds(each);
  int64_t n = (int64_t)MIN(MAX(0, floor(t / f + 1e-5)), (double)(INT64_MAX / 2 / each.value));
  CMTime time = CMTimeMake(each.value * n, each.timescale), whole = _asset.duration;
  if (CMTIME_IS_NUMERIC(whole) && CMTimeCompare(time, whole) >= 0 && n) {  // the very end shows the last one
    n = MAX(0, (int64_t)ceil(CMTimeGetSeconds(whole) / f - 1e-5) - 1);
    time = CMTimeMake(each.value * n, each.timescale);
  }
  _from = n ? (double)n * f - 1e-6 : -INFINITY;
  _until = (double)(n + 1) * f - 1e-6;
  ApxFilmPicture *p;
  @autoreleasepool {
    p = [self composedAt:time each:each];
  }
  if (p) _opened = YES;
  else if (!_error) _error = unreadable();
  return p;
}
- (ApxFilmPicture *)plainAt:(double)t {
  ApxTrackFilm *film = _tracks.count ? _films[@(_tracks[0].trackID)] : nil;
  ApxFilmPicture *p = film ? [film pictureAt:t from:&_from until:&_until] : nil;
  _error = film ? film->_error : ApxMediaError(AVErrorNoImageAtTime, @"Cannot Create Image", @"There is no picture in this media.");
  _unread = film ? film->_unread : NO;
  if (_until == INFINITY && !p && !_error && _tracks.count) {  // the very end shows the last picture, if the track goes so far
    double end = CMTimeGetSeconds(CMTimeRangeGetEnd(_tracks[0].timeRange)), from, until;
    if (t < end + 1e-3 && end > 0) p = [film pictureAt:MAX(0, end - 2e-6) from:&from until:&until];
  }
  if (!p && !_error) {  // a hole
    if (!_black) {
      cairo_surface_t *s = plane(_tracks[0].naturalSize) ?: plane(CGSizeMake(16, 16));
      cairo_t *cr = cairo_create(s);
      cairo_paint(cr);
      cairo_destroy(cr);
      _black = [[ApxDrawnPicture alloc] initWithSurface:s time:kCMTimeZero length:kCMTimeZero];
    }
    p = _black;
    p->_time = CMTimeMakeWithSeconds(MAX(0, _from), 1000000);
  }
  if (p) _opened = YES;
  return p;
}
- (id<AVVideoCompositionInstruction>)instructionAt:(CMTime)time {
  for (id<AVVideoCompositionInstruction> i in _c.instructions) if (CMTimeRangeContainsTime(i.timeRange, time)) return i;
  return nil;
}
- (ApxFilmPicture *)composedAt:(CMTime)time each:(CMTime)each {
  id<AVVideoCompositionInstruction> how = [self instructionAt:time];
  CGSize size = ApxRenderedSize(_c, _asset);
  double t = CMTimeGetSeconds(time);
  ApxFilmPicture *made = nil;
  BOOL own = [how isKindOfClass:AVVideoCompositionInstruction.class];
  if (_compositor && how && how.passthroughTrackID == kCMPersistentTrackID_Invalid) {
    made = [self askAt:time each:each how:how];
    if (!made) return nil;
  } else {
    cairo_surface_t *s = plane(size);
    if (!s) {
      _error = ApxMediaError(AVErrorInvalidVideoComposition, @"The operation could not be completed", @"The render size is not valid.");
      return nil;
    }
    cairo_t *cr = cairo_create(s);
    CGFloat back[4] = {0, 0, 0, 1};
    CGColorRef colour = own ? ((AVVideoCompositionInstruction *)how).backgroundColor : NULL;
    if (colour) ApxCGColorGetRGBA(colour, back);
    cairo_set_source_rgb(cr, back[0], back[1], back[2]);
    cairo_paint(cr);
    if (own && !_compositor) {
      double k = _c.renderScale > 0 ? _c.renderScale : 1;
      cairo_scale(cr, k, k);
      for (AVVideoCompositionLayerInstruction *l in ((AVVideoCompositionInstruction *)how).layerInstructions.reverseObjectEnumerator) [self draw:l at:t in:cr];
    } else if (how.passthroughTrackID) {
      ApxFilmPicture *p = [self pictureOf:how.passthroughTrackID at:t];
      void *from = [p surfaceFor:size];
      if (from) ApxFilmPaint(cr, from, size, CGAffineTransformIdentity, 1);
    }
    cairo_destroy(cr);
    made = [[ApxDrawnPicture alloc] initWithSurface:s time:time length:each];
    if (_error) return nil;  // a track that cannot be read is no black picture
  }
  if (_c._apxFilter && !(made = [self filter:made at:time each:each])) return nil;
  if (_c.animationTool && (!how || how.enablePostProcessing)) made = [_c.animationTool _apxAround:made at:t size:size] ?: made;
  return made;
}
- (void)draw:(AVVideoCompositionLayerInstruction *)l at:(double)t in:(cairo_t *)cr {
  double opacity = MIN(1, [l _apxOpacityAt:t]);
  if (!(opacity > 0)) return;
  ApxFilmPicture *p;
  CGSize size;
  CMPersistentTrackID extra = _c.animationTool._apxTrackID;
  if (extra && extra == l.trackID) {
    p = [_c.animationTool _apxPictureAt:t];
    size = p.size;
  } else {
    p = [self pictureOf:l.trackID at:t];
    size = CGSizeZero;
    for (AVAssetTrack *one in _tracks) if (one.trackID == l.trackID) size = one.naturalSize;
  }
  if (!p || !(size.width > 0 && size.height > 0)) return;
  CGAffineTransform m = [l _apxTransformAt:t];
  if (fabs(m.a * m.d - m.b * m.c) < 1e-12) return;  // it has no size, and cairo cannot turn it back
  double x = hypot(m.a, m.b), y = hypot(m.c, m.d);
  cairo_matrix_t now;
  cairo_get_matrix(cr, &now);
  void *surface = [p surfaceFor:CGSizeMake(size.width * x * now.xx, size.height * y * now.yy)];
  if (!surface) return;
  cairo_save(cr);
  CGRect cut = [l _apxCropAt:t];
  if (!CGRectIsInfinite(cut)) {
    cairo_matrix_t turn = {m.a, m.b, m.c, m.d, m.tx, m.ty};
    cairo_transform(cr, &turn);
    cut = CGRectIntersection(cut, (CGRect){CGPointZero, size});
    if (CGRectIsNull(cut)) cut = CGRectZero;
    cairo_rectangle(cr, cut.origin.x, cut.origin.y, cut.size.width, cut.size.height);
    cairo_clip(cr);
    cairo_set_matrix(cr, &now);
  }
  ApxFilmPaint(cr, surface, size, m, opacity);
  cairo_restore(cr);
}
- (ApxFilmPicture *)askAt:(CMTime)time each:(CMTime)each how:(id<AVVideoCompositionInstruction>)how {
  double t = CMTimeGetSeconds(time);
  NSMutableArray *numbers = [NSMutableArray array];
  NSArray *needed = how.requiredSourceTrackIDs;
  if (needed) for (NSNumber *n in needed) [numbers addObject:@(n.intValue)];
  else for (AVAssetTrack *track in _tracks) [numbers addObject:@(track.trackID)];
  NSMutableDictionary *frames = [NSMutableDictionary dictionary];
  NSDictionary *attributes = _compositor.sourcePixelBufferAttributes;
  for (NSNumber *n in numbers) {
    CVPixelBufferRef b = [[self pictureOf:n.intValue at:t] copyBuffer:attributes];
    if (b) frames[n] = CFBridgingRelease(b);
  }
  if (_error) return nil;
  AVAsynchronousVideoCompositionRequest *r = [[AVAsynchronousVideoCompositionRequest alloc] _initApxWith:_context time:time tracks:numbers frames:frames how:how];
  @synchronized(_films) {
    if (_cancelled) return nil;
    _request = r;
  }
  [_compositor startVideoCompositionRequest:r];
  BOOL came = [r _apxWait:COMPOSITOR_SECONDS];
  @synchronized(_films) {
    _request = nil;
  }
  CVPixelBufferRef b = r._apxResult;
  if (!came) apx_gap("AVFoundation: a video compositor that gave no picture for ten seconds");
  if (!b) _error = r._apxError ?: ApxMediaError(AVErrorVideoCompositorFailed, @"The operation could not be completed", @"The video compositor gave no picture.");
  return b ? [[ApxDrawnPicture alloc] initWithBuffer:b time:time length:each] : nil;
}
- (ApxFilmPicture *)filter:(ApxFilmPicture *)p at:(CMTime)time each:(CMTime)each {
  CVPixelBufferRef from = [p copyBuffer:@{(__bridge id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA)}];
  if (!from) return nil;
  AVAsynchronousCIImageFilteringRequest *r = [[AVAsynchronousCIImageFilteringRequest alloc] _initApxWith:from size:_c.renderSize time:time];
  _c._apxFilter(r);
  BOOL came = [r _apxWait:COMPOSITOR_SECONDS];
  if (!came) apx_gap("AVFoundation: Core Image filters of a video composition that gave no picture for ten seconds");
  CVPixelBufferRef b = r._apxResult;
  ApxFilmPicture *made = b ? [[ApxDrawnPicture alloc] initWithBuffer:b time:time length:each] : nil;
  if (!b) _error = r._apxError ?: ApxMediaError(AVErrorVideoCompositorFailed, @"The operation could not be completed", @"The filters gave no picture.");
  CVPixelBufferRelease(from);
  return made;
}
@end
