#import "Film.h"
#import "../../CoreGraphics/CGPrivate.h"
#import "AudioFile_Private.h"
#include <pthread.h>

uint32_t ApxDecoderCodec(const ApxMediaTrack *t) {
  if (t->kind != 'soun') return t->codec;
  switch (ApxAudioFormatOf(t)) {
    case kAudioFormatMPEG4AAC: return 'mp4a';
    case kAudioFormatMPEGLayer3: return '.mp3';
    default: return t->codec == 'mp4a' ? 0 : t->codec;
  }
}
static NSError *damaged(void) { return ApxMediaError(AVErrorDecodeFailed, @"Cannot Decode", @"The media data could not be decoded. It may be damaged."); }
static int64_t readSource(void *source, int64_t at, void *to, size_t n) { return [(__bridge ApxMediaSource *)source readAt:at into:to length:n]; }

@implementation ApxTrackSamples {
  NSMutableData *_bytes;
  BOOL _opened;
  BOOL _tried;
  ApxMediaSource *_other;  // with the samples, when they are not where the description is
}
- (instancetype)initWithAsset:(AVAsset *)asset track:(AVAssetTrack *)track {
  if (track._apxComposed && self.class == ApxTrackSamples.class) return (id)[[ApxComposedSamples alloc] initWithAsset:asset track:track];
  if ((self = [super init])) {
    _source = asset._apxSource;
    _track = track;
    _ends = INFINITY;
    _t = track._apxMedia;
    _where = asset._apxFile;
    NSURL *other = track->_elsewhere ? [NSURL URLWithString:track->_elsewhere relativeToURL:_where].absoluteURL : nil;
    if (track->_elsewhere) _where = other.isFileURL ? other : nil, _other = _where ? ApxMediaSourceOf(_where, nil, nil) : [ApxMediaSource new];  // no film brings an app to a server
    if (!_source) return nil;
  }
  return self;
}
- (void)dealloc {
  [_source close], [_other close];
  ApxMediaSamplesClose(_samples);
}
- (void)cancel { [_source cancel], [_other cancel]; }
- (double)endOfRank:(uint32_t)rank {
  double next = rank + 1 < _samples->count ? CMTimeGetSeconds([self timeOf:_samples->shown[rank + 1]]) : INFINITY;
  return next < _ends ? next : INFINITY;
}
- (BOOL)open {
  if (_tried) return _samples != NULL;
  _error = nil;
  if (!_opened && ![_source open]) {
    _error = _source->_error ?: damaged();
    _unread = YES;
    return NO;
  }
  _opened = YES;
  ApxMedia *m = NULL;
  BOOL fragments = NO;
  int wrong = ApxMediaOpen(readSource, (__bridge void *)_source, _source->_length, &m);
  if (!wrong) {
    int number = 0;
    fragments = m->fragmented != 0;
    while (number < m->count && m->tracks[number].id != _t->id) number++;
    if (_other && ![_other open]) {
      _error = _other->_error ?: damaged();
      ApxMediaClose(m);
      return NO;
    }
    if (number < m->count && m->tracks[number].entry) _entry = [NSData dataWithBytes:m->tracks[number].entry length:m->tracks[number].entrySize];
    wrong = ApxMediaSamples(readSource, (__bridge void *)(_other ?: _source), (_other ?: _source)->_length, m, number, &_samples);
    // Which was rounded to the film's own timescale. PCM may lose none of its last frames for that.
    if (_t->ends > 0) _ends = _t->ends - (_samples && _samples->count && _t->kind == 'soun' && _samples->sample[0].length <= _samples->sample[0].count ? 1e-6 : 1e-3);
    ApxMediaClose(m);
  } else if (wrong == ApxMediaUnknown) {  // a sound without a container, or a simple one
    NSData *all = [_source whole];
    wrong = !all ? ApxMediaUnread : ApxAudioSamples(all, &_samples) ? ApxMediaFine : ApxMediaDamaged;
  }
  _unread = wrong == ApxMediaUnread;
  _tried = !_unread;
  _empty = wrong == ApxMediaEmpty;
  if (wrong) _error = _unread && _source->_error ? _source->_error : damaged();
  else if (!_samples->whole) apx_gap("AVFoundation: a film with more than two million samples (what follows is left out)");
  if (!wrong && _t->parts > 1 && fragments) apx_gap("AVFoundation: an edit list of several parts in a film in fragments (only where the first one begins is looked at)");
  if (!wrong && _t->speeds) apx_gap("AVFoundation: an edit list that changes the speed (its parts run at their own)");
  return !wrong;
}
- (NSData *)bytesOf:(uint32_t)number {
  const ApxSample *s = _samples->sample + number;
  return [self bytesAt:s->at size:s->size];
}
- (NSData *)bytesAt:(int64_t)at size:(uint32_t)size {
  if (size > 256 << 20) {  // no picture and no sound is that large, whatever the headers say
    _error = damaged();
    return nil;
  }
  if (!_bytes) _bytes = [NSMutableData data];
  _bytes.length = size;
  int64_t got = [_other ?: _source readAt:at into:_bytes.mutableBytes length:size];
  if (got == (int64_t)size) return _bytes;
  _error = (_other ?: _source)->_error ?: damaged();
  return nil;
}
- (CMFormatDescriptionRef)formatOf:(uint32_t)number { return (__bridge CMFormatDescriptionRef)_track.formatDescriptions.firstObject; }
- (CMTime)timeOf:(uint32_t)number {
  int64_t before = llround(_t->start * _t->timescale);
  return CMTimeMake(ApxSampleShown(_samples->sample + number) - _t->from + before, (int32_t)MIN(_t->timescale, INT32_MAX));
}
- (uint32_t)rankAt:(double)seconds {
  seconds = MAX(MIN(seconds, _ends - 1e-6), _t->start);  // before the track begins as well, what the edit list cuts off is nowhere
  double tick = (seconds - _t->start) * _t->timescale + _t->from + MIN(0.25, 1e-6 * _t->timescale);  // a time in seconds is not exact
  uint32_t low = 0, high = _samples->count;  // the last one that is not later
  while (high - low > 1) {
    uint32_t middle = low + (high - low) / 2;
    if (ApxSampleShown(_samples->sample + _samples->shown[middle]) <= tick) low = middle;
    else high = middle;
  }
  return low;
}
@end

// ---- Pictures ----
// UNDOCUMENTED: which colours a film has that does not say it. As most players: those of HD from 720 lines on, else those of old television.
static int usualMatrix(const ApxMediaTrack *t, int height) { return t && t->colours && t->colours != 2 ? t->colours : height >= 720 ? 1 : 6; }

@implementation ApxFilmPicture {
 @package
  ApxPicture *_picture;
  ApxPictureInfo _info;
  int _clean[4], _matrix, _full;
  void *_surface;
}
- (instancetype)initWithPicture:(ApxPicture *)p info:(ApxPictureInfo)info track:(const ApxMediaTrack *)t {
  if ((self = [super init])) {
    _picture = p;
    _info = info;
    _clean[2] = info.width;
    _clean[3] = info.height;
    // The file's own cut is of the size that it gives; a stream whose size changes on the way is shown whole.
    if (t->clean[2] && info.width == t->codedWidth && info.height == t->codedHeight) memcpy(_clean, t->clean, sizeof _clean);
    _matrix = usualMatrix(t, info.height);
    _full = t->fullRange;
    if (info.transfer == 16 || info.transfer == 18) apx_gap("AVFoundation: HDR pictures (shown without tone mapping: their colours are pale)");
  }
  return self;
}
- (void)dealloc {
  if (_picture) apx_media_decoder()->drop(_picture);
  if (_surface) cairo_surface_destroy(_surface);
}
- (CGSize)size { return CGSizeMake(_clean[2], _clean[3]); }
- (void *)surfaceFor:(CGSize)size {
  @synchronized(self) {
    // Halves only: a layer that grows or shrinks slowly does not have it made anew each time.
    int w = _clean[2], h = _clean[3];
    while (w > 2 && h > 2 && (w + 1) / 2 >= size.width && (h + 1) / 2 >= size.height) w = (w + 1) / 2, h = (h + 1) / 2;
    if (_surface && cairo_image_surface_get_width(_surface) == w && cairo_image_surface_get_height(_surface) == h) return _surface;
    cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    ApxPictureTarget t = {.format = 'BGRA', .x = _clean[0], .y = _clean[1], .w = _clean[2], .h = _clean[3], .width = w, .height = h,
                          .plane = {cairo_image_surface_get_data(s)}, .row = {(size_t)cairo_image_surface_get_stride(s)}, .matrix = _matrix, .full = _full};
    if (cairo_surface_status(s) || !apx_media_decoder()->convert(_picture, &t)) {
      cairo_surface_destroy(s);
      return NULL;
    }
    cairo_surface_mark_dirty(s);
    if (_surface) cairo_surface_destroy(_surface);
    return _surface = s;
  }
}
- (CVPixelBufferRef)copyBuffer:(NSDictionary *)attributes {
  return ApxPictureCopyBuffer(apx_media_decoder(), _picture, &_info, _clean, _matrix, _full, attributes);
}
- (CGImageRef)copyImageTurned:(AVAssetTrack *)track within:(CGSize)most {
  CGSize own = track ? track.naturalSize : self.size;
  CGAffineTransform turn = track ? track.preferredTransform : CGAffineTransformIdentity;
  CGRect r = CGRectApplyAffineTransform((CGRect){CGPointZero, own}, turn);
  if (!(r.size.width >= 1 && r.size.height >= 1)) return NULL;
  double k = 1;  // it is never made larger
  if (most.width > 0) k = MIN(k, most.width / r.size.width);
  if (most.height > 0) k = MIN(k, most.height / r.size.height);
  int w = (int)MAX(1, MIN(16384, round(r.size.width * k))), h = (int)MAX(1, MIN(16384, round(r.size.height * k)));
  cairo_surface_t *from = [self surfaceFor:CGSizeMake(own.width * k, own.height * k)], *to = from ? cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h) : NULL;
  if (!to || cairo_surface_status(to)) {
    if (to) cairo_surface_destroy(to);
    return NULL;
  }
  cairo_t *cr = cairo_create(to);
  cairo_scale(cr, w / r.size.width, h / r.size.height);
  cairo_translate(cr, -r.origin.x, -r.origin.y);
  ApxFilmPaint(cr, from, own, turn, 1);
  cairo_destroy(cr);
  return ApxCGImageCreateWithSurface(to);
}
void ApxFilmPaint(void *cr, void *surface, CGSize own, CGAffineTransform turn, double alpha) {
  cairo_matrix_t m = {turn.a, turn.b, turn.c, turn.d, turn.tx, turn.ty};
  cairo_save(cr);
  cairo_transform(cr, &m);
  cairo_scale(cr, own.width / cairo_image_surface_get_width(surface), own.height / cairo_image_surface_get_height(surface));
  cairo_set_source_surface(cr, surface, 0, 0);
  cairo_pattern_set_extend(cairo_get_source(cr), CAIRO_EXTEND_PAD);  // its edge is no mixture with what is around it
  cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_BILINEAR);
  cairo_rectangle(cr, 0, 0, cairo_image_surface_get_width(surface), cairo_image_surface_get_height(surface));
  cairo_clip(cr);
  cairo_paint_with_alpha(cr, alpha);
  cairo_restore(cr);
}
@end

static void attach(CVPixelBufferRef b, CFStringRef key, CFStringRef value) {
  if (value) CVBufferSetAttachment(b, key, value, kCVAttachmentMode_ShouldPropagate);
}
CVPixelBufferRef ApxPictureCopyBuffer(const ApxMediaDecoder *d, ApxPicture *p, const ApxPictureInfo *info, const int clean[4], int matrix, int full, NSDictionary *attributes) {
  id wanted = attributes[(__bridge id)kCVPixelBufferPixelFormatTypeKey];
  // UNDOCUMENTED: what comes when the app does not say it. Two planes, as a phone's decoder has them.
  NSArray *all = [wanted isKindOfClass:NSArray.class] ? wanted : wanted ? @[ wanted ] : @[ @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) ];
  uint32_t format = 0;
  for (NSNumber *n in all) {
    uint32_t one = n.unsignedIntValue;
    if (one == 'BGRA' || one == '420v' || one == '420f' || one == 'x420') {
      format = one;
      break;
    }
  }
  if (!format) {
    apx_gap([NSString stringWithFormat:@"AVFoundation: pictures of a film as pixel format %@", ApxMediaCode([all.firstObject unsignedIntValue])].UTF8String);
    return NULL;
  }
  int w = [attributes[(__bridge id)kCVPixelBufferWidthKey] intValue], h = [attributes[(__bridge id)kCVPixelBufferHeightKey] intValue];
  if (w <= 0 || h <= 0) w = clean[2], h = clean[3];
  CVPixelBufferRef b = NULL;
  if (CVPixelBufferCreate(NULL, (size_t)w, (size_t)h, format, (__bridge CFDictionaryRef)attributes, &b)) return NULL;
  ApxPictureTarget t = {.format = format, .x = clean[0], .y = clean[1], .w = clean[2], .h = clean[3], .width = w, .height = h, .matrix = matrix, .full = full};
  for (size_t i = 0; i < MAX(1, CVPixelBufferGetPlaneCount(b)); i++) {
    t.plane[i] = CVPixelBufferIsPlanar(b) ? CVPixelBufferGetBaseAddressOfPlane(b, i) : CVPixelBufferGetBaseAddress(b);
    t.row[i] = CVPixelBufferIsPlanar(b) ? CVPixelBufferGetBytesPerRowOfPlane(b, i) : CVPixelBufferGetBytesPerRow(b);
  }
  CVPixelBufferLockBaseAddress(b, 0);
  int fine = d->convert(p, &t);
  CVPixelBufferUnlockBaseAddress(b, 0);
  if (!fine) {
    CVPixelBufferRelease(b);
    return NULL;
  }
  int its = info->matrix == 2 || info->matrix == 3 ? matrix : info->matrix;
  if (format != 'BGRA')
    attach(b, kCVImageBufferYCbCrMatrixKey, its == 1 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : its == 9 || its == 10 ? kCVImageBufferYCbCrMatrix_ITU_R_2020
           : its == 7 ? kCVImageBufferYCbCrMatrix_SMPTE_240M_1995 : kCVImageBufferYCbCrMatrix_ITU_R_601_4);
  attach(b, kCVImageBufferColorPrimariesKey, info->primaries == 1 ? kCVImageBufferColorPrimaries_ITU_R_709_2 : info->primaries == 9 ? kCVImageBufferColorPrimaries_ITU_R_2020
         : info->primaries == 5 ? kCVImageBufferColorPrimaries_EBU_3213 : info->primaries == 6 ? kCVImageBufferColorPrimaries_SMPTE_C : NULL);
  attach(b, kCVImageBufferTransferFunctionKey, info->transfer == 1 || info->transfer == 6 ? kCVImageBufferTransferFunction_ITU_R_709_2
         : info->transfer == 16 ? kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ : info->transfer == 18 ? kCVImageBufferTransferFunction_ITU_R_2100_HLG : NULL);
  return b;
}

// ---- Decoding ----
static const double EARLY_SECONDS = 0.3;  // so often something is shown while the right picture is far
@implementation ApxFilm {
  ApxTrackSamples *_file;
  const ApxMediaDecoder *_table;
  ApxDecoder *_decoder;
  uint32_t _next;           // the sample that is given to it next
  BOOL _begun, _drained;    // _drained: it knows that there are no more
  ApxFilmPicture *_last, *_ahead;  // the one that was asked for last, and one behind it that came too early
  NSError *_error;    // for good: nothing can be decoded
  NSError *_passing;  // of the last picture that was asked for
  int _cancelled;
}
- (instancetype)initWithAsset:(AVAsset *)asset track:(AVAssetTrack *)track {
  if (!(self = [super init])) return nil;
  _table = apx_media_decoder();
  if (!_table) return nil;
  if (!_table->can(track._apxMedia->codec)) {
    apx_gap([NSString stringWithFormat:@"AVFoundation: pictures in %@ (the plugin \"video\" was built without: VIDEO_DECODERS)", track._apxCodec].UTF8String);
    return nil;
  }
  _file = [[ApxTrackSamples alloc] initWithAsset:asset track:track];
  return _file ? self : nil;
}
- (void)dealloc {
  if (_decoder) _table->close(_decoder);
}
- (NSError *)error { return _error ?: _passing; }
- (BOOL)opened {  // does not try: what it could not read before is told of first
  @synchronized(self) {
    return _decoder != NULL;
  }
}
- (void)from:(double *)from until:(double *)until of:(double)seconds {
  // Not the times of the picture, which may be only the nearest: those of the one that was asked for.
  uint32_t rank = [_file rankAt:seconds];
  *from = rank && seconds > _file->_t->start ? MIN(seconds, CMTimeGetSeconds([_file timeOf:_file->_samples->shown[rank]]) - 1e-6) : -INFINITY;
  *until = [_file endOfRank:rank] - 1e-6;
}
- (BOOL)empty { return _file->_empty; }
- (BOOL)unread { return !_error && _file->_unread; }
- (void)cancel {
  __atomic_store_n(&_cancelled, 1, __ATOMIC_SEQ_CST);
  [_file cancel];
}
- (ApxTrackSamples *)samples {
  @synchronized(self) {
    if (_decoder) return _file;
    if (_error) return nil;
    if (![_file open]) {
      if (_file->_unread) _passing = _file->_error;
      else _error = _file->_error;
      return nil;
    }
    NSData *config = _file->_track._apxConfig;
    ApxDecoderSetup s = {.codec = _file->_t->codec, .config = config.bytes, .configSize = config.length, .reorder = _file->_samples->reorder};
    _decoder = _table->open(&s);
    if (!_decoder) _error = damaged();
    return _decoder ? _file : nil;
  }
}
- (ApxFilmPicture *)take {  // one out of the decoder
  ApxPictureInfo info;
  ApxPicture *p = _table->picture(_decoder, &info);
  if (!p) return nil;
  ApxFilmPicture *made = [[ApxFilmPicture alloc] initWithPicture:p info:info track:_file->_t];
  uint32_t number = (uint32_t)info.tag;
  made->_time = [_file timeOf:number];
  made->_length = CMTimeMake(_file->_samples->sample[number].length, made->_time.timescale);
  made->_rank = [self rankOf:number];
  return made;
}
- (uint32_t)rankOf:(uint32_t)number {
  const ApxSamples *s = _file->_samples;
  int64_t shown = ApxSampleShown(s->sample + number);
  uint32_t low = 0, high = s->count;  // the first one that is as late or later
  while (low < high) {
    uint32_t middle = low + (high - low) / 2, m = s->shown[middle];
    int64_t its = ApxSampleShown(s->sample + m);
    if (its < shown || (its == shown && m < number)) low = middle + 1;
    else high = middle;
  }
  return low;
}
static uint32_t keyBefore(const ApxSamples *s, uint32_t number) {
  while (number && !s->sample[number].key) number--;
  return number;
}
- (ApxFilmPicture *)pictureAt:(double)seconds early:(void (^)(ApxFilmPicture *))early {
  ApxTrackSamples *f = self.samples;
  return f ? [self pictureOfRank:[f rankAt:seconds] early:early] : nil;
}
- (ApxFilmPicture *)keyPictureAt:(double)seconds notBefore:(double)first {
  ApxTrackSamples *f = self.samples;
  if (!f) return nil;
  uint32_t key = keyBefore(f->_samples, f->_samples->shown[[f rankAt:seconds]]);
  double at = CMTimeGetSeconds([f timeOf:key]);
  first = MAX(first, f->_t->start - 1e-6);  // what the edit list cuts off before is no picture of the film
  return f->_samples->sample[key].key && at >= first && at <= seconds + 1e-6 ? [self pictureOfRank:[self rankOf:key] early:nil] : nil;
}
- (double)lost:(double)seconds {
  const ApxSamples *s = _file->_samples;
  uint32_t i = s->shown[[_file rankAt:seconds]] + 1;
  while (i < s->count && (!s->sample[i].key || ApxSampleShown(s->sample + i) < _file->_t->from)) i++;  // nor one that is never shown
  return i < s->count ? CMTimeGetSeconds([_file timeOf:i]) : INFINITY;
}
- (ApxFilmPicture *)pictureOfRank:(uint32_t)rank early:(void (^)(ApxFilmPicture *))early {
  if (!self.samples) return nil;
  @synchronized(self) {
    const ApxSamples *s = _file->_samples;
    _passing = nil;
    _file->_unread = NO;
    if (rank >= s->count) rank = s->count - 1;
    if (_last && _last->_rank == rank) return _last;
    uint32_t target = s->shown[rank], key = keyBefore(s, target);
    // What is shown before the key picture, though it comes behind it, needs the pictures before that one, too.
    if (key && ApxSampleShown(s->sample + target) < ApxSampleShown(s->sample + key)) key = keyBefore(s, key - 1);
    BOOL goesOn = _begun && _last && rank > _last->_rank && key <= _next;
    ApxFilmPicture *best = nil;
    if (goesOn && _ahead) {
      if (_ahead->_rank > rank) return _last;  // the one between them is missing
      best = _ahead;
      _ahead = nil;
    }
    if (!goesOn) {
      _table->reset(_decoder);
      _begun = YES;
      _drained = NO;
      _next = key;
      _ahead = nil;
    }
    double shown = apx_now();
    while (!(best && best->_rank == rank)) {
      if (__atomic_load_n(&_cancelled, __ATOMIC_SEQ_CST)) return nil;
      ApxFilmPicture *p = [self take];
      if (p && p->_rank > rank) {
        _ahead = p;
        break;
      }
      if (p) {
        best = p;
        if (early && rank != p->_rank && apx_now() - shown > EARLY_SECONDS) {
          early(p);
          shown = apx_now();
        }
        continue;
      }
      if (_drained || (_next > target && _next - target > 64)) break;
      if (_next >= s->count) {
        _drained = YES;
        _table->send(_decoder, NULL, 0, 0, 0);
        continue;
      }
      @autoreleasepool {
        NSData *bytes = [_file bytesOf:_next];
        if (!bytes) {  // it is asked for again, from there on, for the next picture
          _passing = _file->_error;
          _file->_unread = YES;
          if (best) _last = best;
          else if (!goesOn) _begun = NO;  // the decoder stands at that place, and _last is of another
          return best;
        }
        // A picture that cannot be decoded is left out; the next key picture makes good for it.
        if (bytes.length) _table->send(_decoder, bytes.bytes, bytes.length, _next, ApxSampleShown(s->sample + _next) < ApxSampleShown(s->sample + target));
      }
      _next++;
    }
    if (!best) best = _last && goesOn ? _last : _ahead;  // the nearest there is
    if (!best) {
      _begun = NO;
      _passing = damaged();
      return goesOn ? _last : nil;  // the one from before a jump is no answer
    }
    if (best == _ahead) _ahead = nil;
    return _last = best;
  }
}
@end

static const double AGAIN_SECONDS = 1;  // after a read that failed
@implementation ApxFilmScreen {
  id<ApxPictures> _film;
  dispatch_queue_t _queue;
  dispatch_block_t _changed;
  NSCondition *_change;  // guards what follows
  ApxFilmPicture *_shown;
  double _from, _until;  // the times that _shown is the answer for
  double _wanted;        // NAN: nothing
  double _again;         // INFINITY, or when what failed is tried again, on apx_now()'s clock
  double _asked;         // the place that was asked for last
  BOOL _works, _failed, _stopped;
  BOOL _retries;         // it works on what has failed before
  unsigned _jumps, _answered;  // how often the item went elsewhere, and what that was when _shown was asked for
  ApxFilmPicture *_drawn, *_offered;
  unsigned _offeredAt;
  CGSize _room;
}
- (instancetype)initWithFilm:(id<ApxPictures>)film changed:(dispatch_block_t)changed {
  if ((self = [super init])) {
    _film = film;
    _changed = changed;
    _queue = dispatch_queue_create("apksim.film", NULL);
    _change = [NSCondition new];
    _from = INFINITY, _until = -INFINITY;
    _wanted = NAN;
    _again = INFINITY;
  }
  return self;
}
- (void)dealloc { [_film cancel]; }
- (void)stop {
  [_change lock];
  _stopped = YES;
  _wanted = NAN;
  [_change broadcast];
  [_change unlock];
  [_film cancel];
}
- (BOOL)covers:(double)place { return _stopped || (place >= _from && place < _until && apx_now() < _again); }
- (BOOL)failed {
  [_change lock];
  BOOL failed = _failed;
  [_change unlock];
  return failed;
}
- (void)drawn:(ApxFilmPicture *)p room:(CGSize)size {
  [_change lock];
  _drawn = p;
  _room = size;
  [_change unlock];
}
- (BOOL)turns:(double)place render:(unsigned)render {
  [_change lock];
  BOOL turns = _shown != _drawn;
  [_change unlock];
  // The next one only once the last one was drawn, so that a film which nobody watches is not decoded to its end.
  if (!turns) [self pictureAt:place patience:0];
  [_change lock];
  turns = _shown != _drawn;
  if (turns && _offered != _shown) {
    _offered = _shown;
    _offeredAt = render;
  }
  turns = turns && render == _offeredAt;
  [_change unlock];
  return turns;
}
- (BOOL)late:(double)place {
  [_change lock];
  BOOL late = _shown != _drawn || ![self covers:place];
  [_change unlock];
  return late;
}
- (void)jumped {
  [_change lock];
  _jumps++;
  _wanted = NAN;  // that was for the old place
  [_change unlock];
}
- (BOOL)stale:(double)place {
  [_change lock];
  BOOL stale = _answered != _jumps && (_failed || ![self covers:place]);
  [_change unlock];
  return stale;
}
// Whoever is not seen asks for nothing; but an app may wait for the first picture before it shows its layer, or for that of a seek in an output.
- (void)tryAgain {
  [_change lock];
  BOOL needed = !_stopped && !_works && _again != INFINITY;
  double place = _asked;
  [_change unlock];
  if (needed) [self pictureAt:place patience:0];
}
- (BOOL)works {
  [_change lock];
  BOOL works = _works && !_retries;
  [_change unlock];
  return works;
}
- (BOOL)retries {
  [_change lock];
  BOOL retries = _again != INFINITY && !_stopped;
  [_change unlock];
  return retries;
}
- (BOOL)rests:(double)place {
  [_change lock];
  BOOL rests = _failed && [self covers:place] && _until == INFINITY && _again == INFINITY;
  [_change unlock];
  return rests;
}
- (ApxFilmPicture *)pictureAt:(double)place patience:(double)seconds {
  [_change lock];
  _asked = place;
  if (![self covers:place]) {
    BOOL again = _again != INFINITY && place >= _from && place < _until;
    if (!_works || !again) _retries = again;
    _wanted = place;
    if (!_works) {
      _works = YES;
      dispatch_async(_queue, ^{ [self work]; });
    }
    if (seconds > 0) {
      double until = apx_now() + seconds;
      while (![self covers:place] && [_change waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:until - apx_now()]]) {}
      if (![self covers:place]) apx_log([NSString stringWithFormat:@"a film's picture was not ready after %g s: the nearest one is shown", seconds].UTF8String);
    }
  }
  ApxFilmPicture *p = _shown;
  [_change unlock];
  return p;
}
- (void)tryLater {
  __weak ApxFilmScreen *weak = self;
  ApxAfter(AGAIN_SECONDS + 0.01, ^{ [weak tryAgain]; });
}
- (void)show:(ApxFilmPicture *)p from:(double)from until:(double)until again:(double)again answers:(unsigned)jumps {
  [_change lock];
  CGSize room = _room;
  [_change unlock];
  if (room.width > 0) [p surfaceFor:room];
  [_change lock];
  BOOL other = p && (p != _shown || (_answered != _jumps && jumps == _jumps));
  if (p) _shown = p;
  _answered = jumps;
  _failed = NO;
  _again = again;
  _from = from;
  _until = until;
  [_change broadcast];
  BOOL stopped = _stopped;
  [_change unlock];
  if (other && !stopped) _changed();
}
- (void)work {
  for (;;) @autoreleasepool {
    [_change lock];
    double place = _wanted;
    unsigned jumps = _jumps, before = _answered;
    _wanted = NAN;
    if (isnan(place)) _works = NO;
    [_change unlock];
    if (isnan(place)) return;
    ApxFilmPicture *p = nil;
    @try {
      p = [_film pictureAt:place early:^(ApxFilmPicture *e) { [self show:e from:INFINITY until:-INFINITY again:INFINITY answers:before]; }];
    } @catch (NSException *e) {
      ApxMediaRaised(e);
    }
    BOOL opened = _film.opened;
    if (!p || !opened) {
      double until = opened ? [_film lost:place] : INFINITY;  // the next key picture may be a good one again
      [_change lock];
      _failed = YES;
      _from = opened ? place : -INFINITY;
      _until = until;
      _again = _film.unread ? apx_now() + AGAIN_SECONDS : INFINITY;
      BOOL stopped = _stopped, again = _again != INFINITY;
      [_change broadcast];
      [_change unlock];
      if (stopped) continue;
      if (again) [self tryLater];
      apx_log([NSString stringWithFormat:@"a film's pictures cannot be decoded: %@", _film.error.localizedDescription].UTF8String);
      _changed();
      continue;
    }
    double from, until;
    [_film from:&from until:&until of:place];
    double again = _film.unread ? apx_now() + AGAIN_SECONDS : INFINITY;  // it is only the nearest one
    [self show:p from:from until:until again:again answers:jumps];
    if (again != INFINITY) [self tryLater];
  }
}
@end
