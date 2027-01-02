#import "MovieFile.h"
#import "Captions.h"
#import "VideoComposition_Private.h"
#import "AudioFile_Private.h"
#import "../../CoreGraphics/CGPrivate.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

// ---- Pictures to H.264 ----
@implementation ApxFilmEncoder {
  ApxH264 *_h264;
  CMFormatDescriptionRef _format;
  int _matrix;
}
- (instancetype)initWithWidth:(int)width height:(int)height rate:(double)rate bits:(double)bits keys:(int)keys {
  if ((self = [super init])) {
    // Colours have half the size, so a picture cannot be cut to an odd one: one more, also in the description.
    width += width & 1, height += height & 1;
    _width = width, _height = height;
    _matrix = height >= 720 ? 1 : 6;  // as ApxSurfaceCopyBuffer chooses it
    ApxH264Setup s = {.width = width, .height = height, .rate = rate > 0 ? rate : 30, .bits = bits, .keys = keys, .matrix = _matrix};
    _h264 = ApxH264New(&s);
    if (!_h264) return nil;
    uint8_t config[160];
    NSData *atom = [NSData dataWithBytes:config length:ApxH264Config(_h264, config, sizeof config)];
    CMVideoFormatDescriptionCreate(NULL, kCMVideoCodecType_H264, width, height,
                                   (__bridge CFDictionaryRef)@{(__bridge id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms : @{@"avcC" : atom}}, &_format);
  }
  return self;
}
- (void)dealloc {
  ApxH264Free(_h264);
  if (_format) CFRelease(_format);
}
- (CMFormatDescriptionRef)format { return _format; }
- (NSData *)encode:(CVPixelBufferRef)picture mode:(NSString *)mode key:(BOOL)key isKey:(BOOL *)isKey {
  if (!picture) return nil;
  size_t w = CVPixelBufferGetWidth(picture), h = CVPixelBufferGetHeight(picture);
  if (!w || !h) return nil;
  CVPixelBufferRef planes = NULL;
  id matrix = CFBridgingRelease(CVBufferCopyAttachment(picture, kCVImageBufferYCbCrMatrixKey, NULL));
  // Pictures that are already as the encoder wants them, in its own colours.
  BOOL same = CVPixelBufferGetPixelFormatType(picture) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange && w == (size_t)_width && h == (size_t)_height &&
              (!matrix || [matrix isEqual:(__bridge id)(_matrix == 1 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4)]);
  if (same) {
    planes = CVPixelBufferRetain(picture);
  } else {
    ApxDrawnPicture *own = [[ApxDrawnPicture alloc] initWithBuffer:picture time:kCMTimeInvalid length:kCMTimeInvalid];
    cairo_surface_t *s = [own surfaceFor:CGSizeZero];
    if (!s) return nil;
    NSDictionary *wanted = @{(__bridge id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)};
    cairo_surface_t *to = cairo_image_surface_create(CAIRO_FORMAT_RGB24, _width, _height);
    cairo_t *cr = cairo_create(to);
    // UNDOCUMENTED: that Fit, which makes the film smaller by itself, is as ResizeAspect here.
    double x = (double)_width / (double)w, y = (double)_height / (double)h;
    if ([mode isEqual:AVVideoScalingModeResizeAspectFill]) x = y = MAX(x, y);
    else if ([mode isEqual:AVVideoScalingModeResizeAspect] || [mode isEqual:AVVideoScalingModeFit]) x = y = MIN(x, y);
    CGSize size = CGSizeMake((double)w * x, (double)h * y);
    ApxFilmPaint(cr, s, size, CGAffineTransformMakeTranslation((_width - size.width) / 2, (_height - size.height) / 2), 1);
    cairo_destroy(cr);
    planes = ApxSurfaceCopyBuffer(to, NULL, wanted);
    cairo_surface_destroy(to);
  }
  if (!planes) return nil;
  size_t n = 0;
  int itself = 0;
  CVPixelBufferLockBaseAddress(planes, kCVPixelBufferLock_ReadOnly);
  const uint8_t *bytes = ApxH264Encode(_h264, CVPixelBufferGetBaseAddressOfPlane(planes, 0), CVPixelBufferGetBytesPerRowOfPlane(planes, 0),
                                       CVPixelBufferGetBaseAddressOfPlane(planes, 1), CVPixelBufferGetBytesPerRowOfPlane(planes, 1), key, &n, &itself);
  CVPixelBufferUnlockBaseAddress(planes, kCVPixelBufferLock_ReadOnly);
  CVPixelBufferRelease(planes);
  *isKey = itself != 0;
  return bytes ? [NSData dataWithBytes:bytes length:n] : nil;
}
@end

// ---- Boxes ----
@interface NSMutableData (ApxBoxes)
@end
@implementation NSMutableData (ApxBoxes)
- (void)_apxPut:(uint64_t)v bytes:(int)n {
  uint8_t b[8];
  for (int i = 0; i < n; i++) b[i] = (uint8_t)(v >> 8 * (n - 1 - i));
  [self appendBytes:b length:(NSUInteger)n];
}
- (void)_apxZeros:(NSUInteger)n { self.length += n; }
- (void)_apxFixed:(double)v ones:(double)one { [self _apxPut:(uint32_t)(int32_t)llround(MAX(-2147483648.0, MIN(2147483647.0, v * one))) bytes:4]; }
- (NSUInteger)_apxOpen:(uint32_t)type {
  [self _apxPut:0 bytes:4];
  [self _apxPut:type bytes:4];
  return self.length - 8;
}
- (NSUInteger)_apxOpen:(uint32_t)type version:(int)version flags:(uint32_t)flags {
  NSUInteger at = [self _apxOpen:type];
  [self _apxPut:(uint32_t)version << 24 | flags bytes:4];
  return at;
}
- (void)_apxClose:(NSUInteger)at {
  uint32_t n = CFSwapInt32HostToBig((uint32_t)(self.length - at));
  [self replaceBytesInRange:NSMakeRange(at, 4) withBytes:&n];
}
@end
CMSampleBufferRef ApxSampleOf(const void *bytes, size_t length, CMFormatDescriptionRef format, CMItemCount count, CMSampleTimingInfo time, size_t each) {
  CMBlockBufferRef block = NULL;
  CMSampleBufferRef out = NULL;
  if (length ? CMBlockBufferCreateWithMemoryBlock(NULL, NULL, length, NULL, NULL, 0, length, kCMBlockBufferAssureMemoryNowFlag, &block) : CMBlockBufferCreateEmpty(NULL, 0, 0, &block)) return NULL;
  if (!length || !CMBlockBufferReplaceDataBytes(bytes, block, 0, length)) CMSampleBufferCreateReady(NULL, block, format, count, 1, &time, 1, &each, &out);
  CFRelease(block);
  return out;
}

// ---- Tracks ----
typedef struct { uint32_t count, value; } Run;
typedef struct { uint64_t at; uint32_t count; } Chunk;
typedef struct {  // of a file in fragments: a sample, or frames of PCM that follow each other
  int64_t at;      // when it is decoded, in the track's timescale
  uint64_t place;  // in _payload
  uint32_t frames, length, size;  // length: of one
  int32_t shift;
  BOOL key;
} Waiting;
enum { MOST_IN_CHUNK = 32, MOST_SAMPLES = 1 << 26 };
@implementation ApxMovieTrack {
 @package
  NSMutableData *_lengths, *_shifts, *_sizes, *_keys, *_chunks;  // Run, Run, uint32_t, uint32_t, Chunk
  uint64_t _bytes;
  BOOL _shifted, _notKeys;
  int64_t _zero, _at, _last;  // in _scale: when the first sample is decoded, the present one, and how long that was
  uint32_t _each;             // PCM: bytes of a frame, which is a sample of its own
  BOOL _pieced;
  NSMutableData *_waiting, *_payload;  // Waiting
  NSUInteger _looked;                  // so many of them begin no fragment
  NSUInteger _lengthAt;                // where the length of its part of the film stands in the description
  BOOL _late;                          // it began when the description was written
  int64_t _base;                       // where the time of the fragments begins
}
- (instancetype)init {
  if ((self = [super init])) {
    _turn = CGAffineTransformIdentity;
    _volume = 1;
    _enabled = YES;
    _first = _end = kCMTimeInvalid;
    _lengths = [NSMutableData data], _shifts = [NSMutableData data], _sizes = [NSMutableData data], _keys = [NSMutableData data], _chunks = [NSMutableData data];
  }
  return self;
}
- (void)dealloc {
  if (_format) CFRelease(_format);
}
static void addRun(NSMutableData *all, uint32_t count, uint32_t value) {
  Run *r = all.mutableBytes;
  NSUInteger n = all.length / sizeof(Run);
  if (n && r[n - 1].value == value && r[n - 1].count <= UINT32_MAX - count) {
    r[n - 1].count += count;
    return;
  }
  Run one = {count, value};
  [all appendBytes:&one length:sizeof one];
}
static int64_t ticks(CMTime t, CMTimeScale scale) { return CMTIME_IS_NUMERIC(t) ? CMTimeConvertScale(t, scale, kCMTimeRoundingMethod_RoundHalfAwayFromZero).value : 0; }
static uint64_t dataLength(NSData *d) { return d.length; }

// ---- The description of a sample ----
static NSData *esdsOf(uint32_t codec, NSData *cookie, const AudioStreamBasicDescription *a) {
  static const int RATES[13] = {96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350};
  size_t n = 0;
  const uint8_t *inside = cookie ? ApxMediaDecoderConfig(cookie.bytes, cookie.length, &n) : NULL;
  NSData *config = inside ? [NSData dataWithBytes:inside length:n] : cookie;
  if (codec == '.mp3') config = nil;
  else if (!config.length) {  // ISO/IEC 14496-3: AAC LC, the rate, the channels
    int i = 0;
    while (i < 12 && RATES[i] != (int)a->mSampleRate) i++;
    uint32_t v = 2u << 11 | (uint32_t)i << 7 | (a->mChannelsPerFrame & 15) << 3;
    uint8_t b[2] = {(uint8_t)(v >> 8), (uint8_t)v};
    config = [NSData dataWithBytes:b length:2];
  }
  if (config.length > 90) return nil;
  NSUInteger inner = 13 + (config ? 2 + config.length : 0);
  NSMutableData *d = [NSMutableData data];
  [d _apxPut:0 bytes:4];
  [d _apxPut:3 bytes:1];
  [d _apxPut:3 + 2 + inner + 3 bytes:1];
  [d _apxPut:0 bytes:3];
  [d _apxPut:4 bytes:1];
  [d _apxPut:inner bytes:1];
  [d _apxPut:codec == '.mp3' ? 0x6B : 0x40 bytes:1];
  [d _apxPut:0x15 bytes:1];  // sound
  [d _apxZeros:11];
  if (config) {
    [d _apxPut:5 bytes:1];
    [d _apxPut:config.length bytes:1];
    [d appendData:config];
  }
  [d _apxPut:0x060102 bytes:3];
  return d;
}
- (void)_apxEntry:(NSMutableData *)d movie:(BOOL)movie {
  if (_entry) {
    [d appendData:_entry];
    return;
  }
  uint32_t codec = CMFormatDescriptionGetMediaSubType(_format);
  if (_kind == 'vide') {
    CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(_format);
    NSUInteger e = [d _apxOpen:codec];
    [d _apxPut:1 bytes:8];
    [d _apxZeros:16];
    [d _apxPut:(uint32_t)size.width bytes:2];
    [d _apxPut:(uint32_t)size.height bytes:2];
    [d _apxPut:0x00480000 bytes:4];
    [d _apxPut:0x00480000 bytes:4];
    [d _apxZeros:4];
    [d _apxPut:1 bytes:2];
    [d _apxZeros:32];
    [d _apxPut:0x18 bytes:2];
    [d _apxPut:0xffff bytes:2];
    NSDictionary *atoms = (__bridge NSDictionary *)CMFormatDescriptionGetExtension(_format, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
    for (NSString *name in [atoms.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
      id value = [atoms[name] isKindOfClass:NSArray.class] ? [atoms[name] firstObject] : atoms[name];
      NSData *four = [name dataUsingEncoding:NSISOLatin1StringEncoding];
      if (four.length != 4 || ![value isKindOfClass:NSData.class]) continue;
      NSUInteger b = [d _apxOpen:CFSwapInt32BigToHost(*(const uint32_t *)four.bytes)];
      [d appendData:value];
      [d _apxClose:b];
    }
    [d _apxClose:e];
    return;
  }
  if (_kind == 'meta') {
    [d appendData:ApxMetadataEntry(_format, 1)];
    return;
  }
  if (_kind != 'soun') {
    [d appendData:ApxTextEntry(codec)];
    return;
  }
  const AudioStreamBasicDescription *a = CMAudioFormatDescriptionGetStreamBasicDescription(_format);
  BOOL pcm = _each != 0, big = (a->mFormatFlags & kAudioFormatFlagIsBigEndian) != 0, real = (a->mFormatFlags & kAudioFormatFlagIsFloat) != 0;
  BOOL two = pcm && a->mBitsPerChannel == 16 && !real && a->mChannelsPerFrame <= 2 && a->mSampleRate < 65535.5;  // no higher rate has a place in the first version
  NSUInteger e = [d _apxOpen:!pcm ? movie || codec != '.mp3' ? codec == 'aac ' ? 'mp4a' : codec : 'mp4a' : two ? big ? 'twos' : 'sowt' : 'lpcm'];
  [d _apxPut:1 bytes:8];
  if (pcm && !two) {  // QuickTime's second version, which says all
    union { double d; uint64_t u; } rate = {a->mSampleRate};
    [d _apxPut:2 bytes:2];
    [d _apxZeros:6];
    [d _apxPut:3 bytes:2];
    [d _apxPut:16 bytes:2];
    [d _apxPut:0xfffe bytes:2];
    [d _apxPut:0 bytes:2];
    [d _apxPut:65536 bytes:4];
    [d _apxPut:72 bytes:4];
    [d _apxPut:rate.u bytes:8];
    [d _apxPut:a->mChannelsPerFrame bytes:4];
    [d _apxPut:0x7f000000 bytes:4];
    [d _apxPut:a->mBitsPerChannel bytes:4];
    [d _apxPut:a->mFormatFlags bytes:4];
    [d _apxPut:_each bytes:4];
    [d _apxPut:1 bytes:4];
  } else {
    [d _apxZeros:8];
    [d _apxPut:a->mChannelsPerFrame bytes:2];
    [d _apxPut:16 bytes:2];
    [d _apxZeros:4];
    [d _apxPut:a->mSampleRate < 65536 ? (uint32_t)llround(a->mSampleRate * 65536) : 0 bytes:4];
    size_t n = 0;
    const void *bytes = CMAudioFormatDescriptionGetMagicCookie(_format, &n);
    NSData *cookie = bytes && n ? [NSData dataWithBytes:bytes length:n] : nil;
    if (codec == kAudioFormatMPEG4AAC || (codec == '.mp3' && !movie)) {
      NSUInteger b = [d _apxOpen:'esds'];
      [d appendData:esdsOf(codec, cookie, a)];
      [d _apxClose:b];
    } else if (cookie && !pcm) {
      NSUInteger b = [d _apxOpen:codec == kAudioFormatFLAC ? 'dfLa' : codec];
      [d appendData:cookie];
      [d _apxClose:b];
    }
  }
  [d _apxClose:e];
}
static void runs(NSMutableData *d, uint32_t type, int version, NSData *all) {
  NSUInteger b = [d _apxOpen:type version:version flags:0], n = all.length / sizeof(Run);
  const Run *r = all.bytes;
  [d _apxPut:n bytes:4];
  for (NSUInteger i = 0; i < n; i++) {
    [d _apxPut:r[i].count bytes:4];
    [d _apxPut:r[i].value bytes:4];
  }
  [d _apxClose:b];
}
static void words(NSMutableData *d, NSData *all) {
  const uint32_t *w = all.bytes;
  [d _apxPut:all.length / 4 bytes:4];
  for (NSUInteger i = 0; i < all.length / 4; i++) [d _apxPut:w[i] bytes:4];
}
static uint32_t languageCode(NSString *language) {
  const char *s = language.UTF8String;
  if (!s || strlen(s) != 3) s = "und";
  uint32_t v = 0;
  for (int i = 0; i < 3; i++) v = v << 5 | ((uint32_t)s[i] - 0x60 & 31);
  return v;
}
static void matrix(NSMutableData *d, CGAffineTransform t) {
  [d _apxFixed:t.a ones:65536];
  [d _apxFixed:t.b ones:65536];
  [d _apxPut:0 bytes:4];
  [d _apxFixed:t.c ones:65536];
  [d _apxFixed:t.d ones:65536];
  [d _apxPut:0 bytes:4];
  [d _apxFixed:t.tx ones:65536];
  [d _apxFixed:t.ty ones:65536];
  [d _apxPut:0x40000000 bytes:4];
}
static void handler(NSMutableData *d, uint32_t kind, BOOL movie) {
  NSUInteger b = [d _apxOpen:'hdlr' version:0 flags:0];
  [d _apxPut:movie && kind != 'mdta' ? 'mhlr' : 0 bytes:4];
  [d _apxPut:kind bytes:4];
  [d _apxPut:kind == 'mdir' ? 'appl' : 0 bytes:4];
  [d _apxZeros:9];
  [d _apxClose:b];
}
static void metadata(NSMutableData *d, NSArray<AVMetadataItem *> *items, BOOL movie) {
  NSArray<NSArray *> *all = ApxMetadataForFile(items, movie);
  if (!all.count) return;
  NSUInteger outer = movie ? 0 : [d _apxOpen:'udta'], meta = movie ? [d _apxOpen:'meta'] : [d _apxOpen:'meta' version:0 flags:0];
  handler(d, movie ? 'mdta' : 'mdir', movie);
  if (movie) {
    NSUInteger keys = [d _apxOpen:'keys' version:0 flags:0];
    [d _apxPut:all.count bytes:4];
    for (NSArray *one in all) {
      NSUInteger k = [d _apxOpen:'mdta'];
      [d appendData:[one[0] dataUsingEncoding:NSUTF8StringEncoding]];
      [d _apxClose:k];
    }
    [d _apxClose:keys];
  }
  NSUInteger list = [d _apxOpen:'ilst'];
  uint32_t number = 0;
  for (NSArray *one in all) {
    number++;
    NSData *four = [one[0] dataUsingEncoding:NSISOLatin1StringEncoding];
    NSUInteger i = [d _apxOpen:movie ? number : CFSwapInt32BigToHost(*(const uint32_t *)four.bytes)], data = [d _apxOpen:'data'];
    [d _apxPut:[one[2] unsignedIntValue] bytes:4];
    [d _apxPut:0 bytes:4];
    [d appendData:one[1]];
    [d _apxClose:data];
    [d _apxClose:i];
  }
  [d _apxClose:list];
  [d _apxClose:meta];
  if (!movie) [d _apxClose:outer];
}
// Its part of the film from `start` to `end`, in the film's timescale. 0: it has none.
- (int64_t)_apxLasts:(CMTime)start to:(CMTime)end scale:(CMTimeScale)scale {
  const ApxEdit *e = _edits.bytes;
  int64_t all = 0;
  for (NSUInteger i = 0; i < _edits.length / sizeof *e; i++) all += e[i].lasts;
  if (_edits) return all;
  CMTime last = CMTIME_IS_NUMERIC(end) ? CMTimeMinimum(end, _end) : _end;
  return MAX(0, CMTimeConvertScale(CMTimeSubtract(last, start), scale, kCMTimeRoundingMethod_RoundTowardPositiveInfinity).value);
}
- (void)_apxBox:(NSMutableData *)d number:(uint32_t)number from:(CMTime)start to:(CMTime)end scale:(CMTimeScale)scale shift:(uint64_t)shift wide:(BOOL)wide movie:(BOOL)movie created:(uint64_t)now {
  int64_t lasts = _pieced ? 0 : [self _apxLasts:start to:end scale:scale], media = _pieced ? 0 : _at + _last - _zero;
  NSUInteger trak = [d _apxOpen:'trak'];
  NSUInteger b = [d _apxOpen:'tkhd' version:1 flags:_enabled ? 7 : 6];
  [d _apxPut:now bytes:8];
  [d _apxPut:now bytes:8];
  [d _apxPut:number bytes:4];
  [d _apxPut:0 bytes:4];
  [d _apxPut:(uint64_t)lasts bytes:8];
  [d _apxZeros:8];
  [d _apxPut:(uint16_t)_layer bytes:2];
  [d _apxPut:(uint32_t)_group bytes:2];
  [d _apxPut:_kind == 'soun' ? (uint32_t)llround(MAX(0, MIN(127, _volume)) * 256) : 0 bytes:2];
  [d _apxPut:0 bytes:2];
  matrix(d, _turn);
  CGSize size = _size;
  if (_kind == 'vide' && !(size.width > 0 && size.height > 0)) size = CMVideoFormatDescriptionGetPresentationDimensions(_format, YES, YES);
  [d _apxFixed:_kind != 'soun' && _kind != 'meta' ? size.width : 0 ones:65536];
  [d _apxFixed:_kind != 'soun' && _kind != 'meta' ? size.height : 0 ones:65536];
  [d _apxClose:b];

  // Where in the samples the film begins, and how long it waits for the first one.
  // Fragments have a time of their own, which only has to begin early enough.
  int64_t empty = _pieced ? 0 : MAX(0, CMTimeConvertScale(CMTimeSubtract(_first, start), scale, kCMTimeRoundingMethod_RoundHalfAwayFromZero).value);
  if (empty > lasts) empty = lasts;
  int64_t from = _pieced ? CMTIME_IS_NUMERIC(start) ? MAX(0, ticks(start, _scale) - _base) : 0 : MAX(0, ticks(CMTimeMaximum(_first, start), _scale) - _zero);
  NSUInteger edts = [d _apxOpen:'edts'], elst = [d _apxOpen:'elst' version:1 flags:0];
  const ApxEdit *parts = _edits.bytes;
  NSUInteger several = _edits.length / sizeof *parts;
  [d _apxPut:_edits ? several : empty ? 2 : 1 bytes:4];
  for (NSUInteger i = 0; i < several; i++) {
    [d _apxPut:(uint64_t)parts[i].lasts bytes:8];
    [d _apxPut:(uint64_t)parts[i].from bytes:8];
    [d _apxPut:0x00010000 bytes:4];
  }
  for (int i = empty ? 0 : 1; i < 2 && !_edits; i++) {
    _lengthAt = d.length;
    [d _apxPut:(uint64_t)(i ? lasts - empty : empty) bytes:8];
    [d _apxPut:i ? (uint64_t)from : UINT64_MAX bytes:8];
    [d _apxPut:0x00010000 bytes:4];
  }
  [d _apxClose:elst];
  [d _apxClose:edts];
  NSUInteger tref = 0;
  for (NSArray *one in _beside) {
    ApxMovieTrack *other = one[0];
    if (!other->_number) continue;  // it had no samples
    if (!tref) tref = [d _apxOpen:'tref'];
    b = [d _apxOpen:[one[1] unsignedIntValue]];
    [d _apxPut:other->_number bytes:4];
    [d _apxClose:b];
  }
  if (tref) [d _apxClose:tref];
  if (_aperture[0] > 0 && movie) {
    static const uint32_t KINDS[3] = {'clef', 'prof', 'enof'};
    NSUInteger tapt = [d _apxOpen:'tapt'];
    for (int i = 0; i < 3; i++) {
      b = [d _apxOpen:KINDS[i] version:0 flags:0];
      [d _apxFixed:_aperture[i * 2] ones:65536];
      [d _apxFixed:_aperture[i * 2 + 1] ones:65536];
      [d _apxClose:b];
    }
    [d _apxClose:tapt];
  }

  NSUInteger mdia = [d _apxOpen:'mdia'];
  b = [d _apxOpen:'mdhd' version:1 flags:0];
  [d _apxPut:now bytes:8];
  [d _apxPut:now bytes:8];
  [d _apxPut:(uint32_t)_scale bytes:4];
  [d _apxPut:(uint64_t)MAX(0, media) bytes:8];
  [d _apxPut:languageCode(_language) bytes:2];
  [d _apxPut:0 bytes:2];
  [d _apxClose:b];
  handler(d, _kind, movie);
  if (_tag.UTF8String) {
    b = [d _apxOpen:'elng' version:0 flags:0];
    [d appendBytes:_tag.UTF8String length:strlen(_tag.UTF8String) + 1];
    [d _apxClose:b];
  }
  NSUInteger minf = [d _apxOpen:'minf'];
  BOOL other = _kind != 'vide' && _kind != 'soun';
  if (other && movie) {  // the header that QuickTime has for all but pictures and sounds
    NSUInteger base = [d _apxOpen:'gmhd'];
    b = [d _apxOpen:'gmin' version:0 flags:0];
    [d _apxZeros:12];
    [d _apxClose:b];
    [d _apxClose:base];
  } else {
    b = _kind == 'vide' ? [d _apxOpen:'vmhd' version:0 flags:1] : [d _apxOpen:other ? 'nmhd' : 'smhd' version:0 flags:0];
    [d _apxZeros:_kind == 'vide' ? 8 : other ? 0 : 4];
    [d _apxClose:b];
  }
  NSUInteger dinf = [d _apxOpen:'dinf'];
  b = [d _apxOpen:'dref' version:0 flags:0];
  [d _apxPut:1 bytes:4];
  NSUInteger here = [d _apxOpen:'url ' version:0 flags:_elsewhere ? 0 : 1];
  if (_elsewhere.UTF8String) [d appendBytes:_elsewhere.UTF8String length:strlen(_elsewhere.UTF8String) + 1];
  [d _apxClose:here];
  [d _apxClose:b];
  [d _apxClose:dinf];

  NSUInteger stbl = [d _apxOpen:'stbl'];
  b = [d _apxOpen:'stsd' version:0 flags:0];
  [d _apxPut:1 bytes:4];
  [self _apxEntry:d movie:movie];
  [d _apxClose:b];
  NSMutableData *lengths = [_lengths mutableCopy];
  if (!_pieced) addRun(lengths, 1, (uint32_t)MIN(_last, UINT32_MAX));  // the last one, whose length nothing says that comes behind it
  runs(d, 'stts', 0, lengths);
  if (_shifted) runs(d, 'ctts', 1, _shifts);
  if (_notKeys && !_pieced) {
    b = [d _apxOpen:'stss' version:0 flags:0];
    words(d, _keys);
    [d _apxClose:b];
  }
  const Chunk *c = _chunks.bytes;
  NSUInteger chunks = _chunks.length / sizeof(Chunk), kinds = 0, before = 0;
  b = [d _apxOpen:'stsc' version:0 flags:0];
  NSUInteger where = d.length;
  [d _apxPut:0 bytes:4];
  for (NSUInteger i = 0; i < chunks; i++) {
    if (c[i].count == before) continue;
    before = c[i].count;
    kinds++;
    [d _apxPut:i + 1 bytes:4];
    [d _apxPut:before bytes:4];
    [d _apxPut:1 bytes:4];
  }
  uint32_t swapped = CFSwapInt32HostToBig((uint32_t)kinds);
  [d replaceBytesInRange:NSMakeRange(where, 4) withBytes:&swapped];
  [d _apxClose:b];
  b = [d _apxOpen:'stsz' version:0 flags:0];
  [d _apxPut:_each bytes:4];
  if (_each) [d _apxPut:_pieced ? 0 : _count bytes:4];
  else words(d, _sizes);
  [d _apxClose:b];
  b = [d _apxOpen:wide ? 'co64' : 'stco' version:0 flags:0];
  [d _apxPut:chunks bytes:4];
  for (NSUInteger i = 0; i < chunks; i++) [d _apxPut:c[i].at + shift bytes:wide ? 8 : 4];
  [d _apxClose:b];
  [d _apxClose:stbl];
  [d _apxClose:minf];
  [d _apxClose:mdia];
  metadata(d, _metadata, movie);
  [d _apxClose:trak];
}
- (void)first:(CMTime *)decoded shown:(CMTime *)shown of:(CMSampleBufferRef)last {
  CMSampleTimingInfo time;
  CMItemCount n = CMSampleBufferGetNumSamples(last);
  if (CMSampleBufferGetSampleTimingInfo(last, 0, &time)) return;
  CMTime when = CMTIME_IS_NUMERIC(time.decodeTimeStamp) ? time.decodeTimeStamp : time.presentationTimeStamp;
  int64_t at = _each || n == 1 ? _at - (_each ? n - 1 : 0) - _zero : ticks(when, _scale) - _zero;  // times that had to be pushed on are told so
  *decoded = CMTimeMake(at, _scale);
  *shown = CMTimeAdd(*decoded, CMTimeMake(_kind == 'soun' ? 0 : ticks(time.presentationTimeStamp, _scale) - ticks(when, _scale), _scale));
}
- (CMTimeRange)media:(BOOL)shown {
  if (!_count) return kCMTimeRangeZero;
  int64_t first = shown ? ticks(_first, _scale) - _zero : 0, end = shown && _kind != 'soun' ? ticks(_end, _scale) - _zero : _at + _last - _zero;
  return CMTimeRangeMake(CMTimeMake(first, _scale), CMTimeMake(end - first, _scale));
}
@end

// ---- The file ----
@implementation ApxMovieFile {
  int _fd;
  NSString *_path;
  BOOL _movie;  // QuickTime's kind
  uint64_t _place, _data;  // where the next bytes go; where the box of the samples begins
  NSUInteger _measured;    // for how many tracks _fixed is
  int64_t _fixed;          // bytes of the description that do not grow with the samples
  NSMutableArray<ApxMovieTrack *> *_tracks;  // in which something is
  uint32_t _brand;
  void (^_give)(NSData *, NSArray *);
  BOOL _headed;
  CMTimeScale _headScale;
  CMTime _asked;  // before it no other key picture is wanted
  BOOL _describes;
}
static NSError *writing(int number) {
  NSError *why = [NSError errorWithDomain:NSPOSIXErrorDomain code:number userInfo:nil];
  NSError *e = number == EEXIST ? ApxMediaError(AVErrorFileAlreadyExists, @"Cannot Save", @"A file with that name already exists.")
             : number == ENOSPC || number == EDQUOT ? ApxMediaError(AVErrorDiskFull, @"Cannot Save", @"There is no more space on the disk.")
                                : ApxMediaError(AVErrorUnknown, @"Cannot Create File", @"The file could not be written.");
  NSMutableDictionary *more = [e.userInfo mutableCopy];
  more[NSUnderlyingErrorKey] = why;
  return [NSError errorWithDomain:e.domain code:e.code userInfo:more];
}
static int put(int fd, const void *bytes, size_t n, uint64_t at) {  // 0, or errno
  for (size_t done = 0; done < n;) {
    ssize_t some = pwrite(fd, (const uint8_t *)bytes + done, n - done, (off_t)(at + done));
    if (some < 0 && errno == EINTR) continue;
    if (some <= 0) return some ? errno : EIO;
    done += (size_t)some;
  }
  return 0;
}
static NSMutableData *kinds(uint32_t brand, uint32_t other) {
  NSMutableData *d = [NSMutableData data];
  NSUInteger b = [d _apxOpen:'ftyp'];
  [d _apxPut:brand bytes:4];
  [d _apxPut:0 bytes:4];
  [d _apxPut:brand bytes:4];
  if (brand != 'qt  ') [d _apxPut:'isom' bytes:4];
  if (other && other != brand) [d _apxPut:other bytes:4];
  [d _apxClose:b];
  return d;
}
- (void)_apxType:(AVFileType)type {
  _movie = [type isEqual:AVFileTypeQuickTimeMovie];
  _brand = _movie ? 'qt  ' : [type isEqual:AVFileTypeAppleM4A] ? 'M4A ' : [type isEqual:AVFileTypeAppleM4V] ? 'M4V ' : [type isEqual:AVFileType3GPP] ? '3gp5' : [type isEqual:AVFileType3GPP2] ? '3g2a' : 'mp42';
}
- (instancetype)initWithURL:(NSURL *)url type:(AVFileType)type error:(NSError **)error {
  if (!(self = [super init])) return nil;
  _path = url.path;
  _fd = open(url.fileSystemRepresentation, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
  if (_fd < 0) {
    *error = writing(errno);
    return nil;
  }
  _tracks = [NSMutableArray array];
  _next = _every = _start = _asked = kCMTimeInvalid;
  _number = 1;
  [self _apxType:type];
  NSMutableData *d = kinds(_brand, _movie ? 0 : 'mp42');
  _data = d.length;
  [d _apxPut:1 bytes:4];  // its length has 64 bits, and comes at the end
  [d _apxPut:'mdat' bytes:4];
  [d _apxPut:16 bytes:8];
  int wrong = put(_fd, d.bytes, d.length, 0);
  _place = d.length;
  if (wrong) {
    *error = writing(wrong);
    [self drop];
    return nil;
  }
  return self;
}
- (instancetype)initWithProfile:(NSString *)profile give:(void (^)(NSData *, NSArray<AVAssetSegmentTrackReport *> *))give {
  if ((self = [super init])) {
    _fd = -1;
    _tracks = [NSMutableArray array];
    _pieced = YES;
    _next = _every = _start = _asked = kCMTimeInvalid;
    _number = 1;
    _brand = [profile isEqual:AVFileTypeProfileMPEG4CMAFCompliant] ? 'cmfc' : 'iso6';
    _give = give;
  }
  return self;
}
- (void)dealloc {
  if (_fd >= 0) close(_fd);
}
- (void)drop {
  _give = nil;
  if (_fd < 0) return;
  close(_fd);
  _fd = -1;
  unlink(_path.fileSystemRepresentation);
}
- (int64_t)length {
  int64_t n = (int64_t)_place;
  for (ApxMovieTrack *t in _tracks) n += (int64_t)t->_payload.length;
  return n;
}
- (int64_t)tables:(NSArray<AVMetadataItem *> *)items {
  if (!_fixed || _measured != _tracks.count) {
    NSMutableData *d = [NSMutableData data];
    metadata(d, items, _movie);
    for (ApxMovieTrack *t in _tracks) {
      metadata(d, t->_metadata, _movie);
      if (t->_kind == 'meta') [d appendData:ApxMetadataEntry(t->_format, 1)];
    }
    _measured = _tracks.count;
    _fixed = 1024 + 2048 * (int64_t)_measured + (int64_t)d.length;
  }
  int64_t n = _fixed;
  for (ApxMovieTrack *t in _tracks)
    n += (int64_t)(t->_lengths.length + t->_shifts.length + t->_sizes.length + t->_keys.length + t->_chunks.length / sizeof(Chunk) * 20);
  return n;
}
static NSError *unlike(void) { return ApxMediaError(AVErrorInvalidSourceMedia, @"Cannot Save", @"The samples are not of the format that the track has."); }
- (NSError *)add:(ApxMovieTrack *)t sample:(CMSampleBufferRef)buffer {
  if (_fd < 0 && !_give) return ApxMediaError(AVErrorUnknown, @"Cannot Save", @"The file is closed.");
  CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(buffer);
  CMBlockBufferRef block = CMSampleBufferGetDataBuffer(buffer);
  CMItemCount count = CMSampleBufferGetNumSamples(buffer);
  if (!count) return nil;  // it only carries attachments
  if (!format || !block || count < 0 || CMFormatDescriptionGetMediaType(format) != t->_kind) return unlike();
  if (t->_kind != 'vide' && t->_kind != 'soun' && t->_kind != 'meta' && !t->_entry && !ApxTextEntry(CMFormatDescriptionGetMediaSubType(format))) return unlike();
  CMSampleTimingInfo time;
  if (CMSampleBufferGetSampleTimingInfo(buffer, 0, &time) || !CMTIME_IS_NUMERIC(time.presentationTimeStamp)) return ApxMediaError(AVErrorInvalidSourceMedia, @"Cannot Save", @"A sample has no time.");
  if (!t->_format) {
    if (_headed) {  // the others are worth more than a film without an end
      if (!t->_late) apx_gap("AVFoundation: a track whose first sample comes when the description of a film in fragments is written (it is left out)");
      t->_late = YES;
      return nil;
    }
    t->_pieced = _pieced;
    if (_pieced) t->_waiting = [NSMutableData data], t->_payload = [NSMutableData data];
    t->_format = (CMFormatDescriptionRef)CFRetain(format);
    if (t->_kind == 'soun') {
      const AudioStreamBasicDescription *a = CMAudioFormatDescriptionGetStreamBasicDescription(format);
      if (!a || !(a->mSampleRate >= 1 && a->mSampleRate <= 1e6)) return unlike();
      if (a->mFormatID == kAudioFormatLinearPCM) t->_each = a->mBytesPerFrame;
      t->_scale = (CMTimeScale)a->mSampleRate;
    }
    if (t->_scale <= 0) {  // UNDOCUMENTED: which one it chooses. Here the times' own, or a multiple of it from 600 on
      CMTimeScale own = time.presentationTimeStamp.timescale;
      t->_scale = own > 1000000 || own < 1 ? 90000 : own >= 600 ? own : 600 % own ? own * ((600 + own - 1) / own) : 600;
    }
    [_tracks addObject:t];
  } else if (!CFEqual(t->_format, format) && !CMFormatDescriptionEqual(t->_format, format)) {
    // One description for all samples: what a decoder needs may not change on the way.
    if (CMFormatDescriptionGetMediaSubType(t->_format) != CMFormatDescriptionGetMediaSubType(format)) return unlike();
    if (t->_kind == 'meta') return unlike();  // its short numbers would mean something else
    if (t->_kind == 'vide') {
      id a = (__bridge id)CMFormatDescriptionGetExtension(t->_format, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
      id b = (__bridge id)CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
      if (a != b && ![a isEqual:b]) {
        apx_gap("AVFoundation: a written film whose compressed pictures change their format on the way");
        return unlike();
      }
    }
  }
  size_t size = CMBlockBufferGetDataLength(block);
  if (t->_each && (CMItemCount)(size / t->_each) < count) return unlike();
  uint32_t limit = t->_each ? UINT32_MAX : MOST_SAMPLES;  // only samples that have entries of their own take memory
  if (count > limit || t->_count > limit - (uint32_t)count) return ApxMediaError(AVErrorMaximumDurationReached, @"Cannot Save", @"The film is too long.");
  NSMutableData *own = nil;
  char *bytes = NULL;
  size_t together = 0;
  if (size && (CMBlockBufferGetDataPointer(block, 0, &together, NULL, &bytes) || together < size)) {
    own = [NSMutableData dataWithLength:size];
    if (CMBlockBufferCopyDataBytes(block, 0, size, own.mutableBytes)) return unlike();
    bytes = own.mutableBytes;
  }
  if (t->_each) size = (size_t)count * t->_each;
  uint64_t place = t->_payload.length;
  if (_pieced) [t->_payload appendBytes:bytes length:size];
  int wrong = size && !_pieced ? put(_fd, bytes, size, _place) : 0;
  if (wrong) return writing(wrong);

  // One entry for each sample; a frame of PCM is one too, and they all are alike.
  uint32_t entries = t->_each ? 1 : (uint32_t)count, frames = t->_each ? (uint32_t)count : 1;
  NSArray *about = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(buffer, false);
  for (uint32_t i = 0; i < entries; i++) {
    if (i && CMSampleBufferGetSampleTimingInfo(buffer, i, &time)) return unlike();
    CMTime shown = time.presentationTimeStamp, decoded = CMTIME_IS_NUMERIC(time.decodeTimeStamp) ? time.decodeTimeStamp : shown;
    int64_t at = ticks(decoded, t->_scale), length = t->_each ? 1 : ticks(time.duration, t->_scale);
    if (t->_count) {
      int64_t since = at - t->_at;
      // Times that are only rounded are no pause; those that go back are pushed on.
      if (t->_kind == 'soun' && llabs(since - t->_last) <= 2) since = t->_last;
      if (since < 0 || (since == 0 && t->_kind == 'soun')) since = t->_kind == 'soun' ? MAX(1, t->_last) : 0;
      if (since > UINT32_MAX) return ApxMediaError(AVErrorMaximumDurationReached, @"Cannot Save", @"The pause between two samples is too long.");
      Waiting *w = t->_waiting.mutableBytes;
      if (!_pieced) addRun(t->_lengths, 1, (uint32_t)since);
      else if (t->_waiting.length && !t->_each) w[t->_waiting.length / sizeof(Waiting) - 1].length = (uint32_t)since;
      t->_at += since;
      if (length <= 0) length = since;
    } else {
      t->_zero = t->_at = at;
    }
    t->_last = length > 0 ? length : t->_count ? t->_last : MAX(1, t->_scale / 30);
    int64_t began = t->_at;
    if (frames > 1) {
      if (!_pieced) addRun(t->_lengths, frames - 1, 1);
      t->_at += frames - 1;
    }
    int64_t shift = t->_kind == 'soun' ? 0 : ticks(shown, t->_scale) - t->_at;
    if (shift > INT32_MAX || shift < INT32_MIN) return unlike();
    t->_shifted |= shift != 0;
    if (!t->_each && !_pieced) addRun(t->_shifts, frames, (uint32_t)(int32_t)shift);
    CMTime end = CMTimeAdd(shown, t->_each ? CMTimeMake((int64_t)frames, t->_scale) : CMTimeMake(t->_last, t->_scale));
    t->_first = CMTIME_IS_VALID(t->_first) ? CMTimeMinimum(t->_first, shown) : shown;
    t->_end = CMTIME_IS_VALID(t->_end) ? CMTimeMaximum(t->_end, end) : end;
    t->_count += frames;
    if (_pieced) {
      Waiting w = {began, place, frames, (uint32_t)MIN(t->_last, UINT32_MAX), t->_each ? (uint32_t)size : (uint32_t)(count == 1 ? size : CMSampleBufferGetSampleSize(buffer, i)), (int32_t)shift, YES};
      w.key = !(t->_kind == 'vide' && i < about.count && [about[i][(__bridge id)kCMSampleAttachmentKey_NotSync] boolValue]);
      if (w.size > t->_payload.length - place) return unlike();
      place += w.size;
      [t->_waiting appendBytes:&w length:sizeof w];
    } else if (!t->_each) {
      uint32_t bytesOfOne = (uint32_t)(count == 1 ? size : CMSampleBufferGetSampleSize(buffer, i));
      [t->_sizes appendBytes:&bytesOfOne length:4];
      BOOL needs = t->_kind == 'vide' && i < about.count && [about[i][(__bridge id)kCMSampleAttachmentKey_NotSync] boolValue];
      if (needs) t->_notKeys = YES;
      else if (t->_kind == 'vide') [t->_keys appendBytes:&t->_count length:4];
    }
  }
  if (_pieced) return [self cutIfDue];
  Chunk *c = t->_chunks.mutableBytes;
  NSUInteger chunks = t->_chunks.length / sizeof(Chunk);
  if (chunks && c[chunks - 1].at + t->_bytes == _place && c[chunks - 1].count + count <= (t->_each ? (CMItemCount)t->_scale : MOST_IN_CHUNK)) {
    c[chunks - 1].count += (uint32_t)count;
    t->_bytes += size;
  } else {
    Chunk one = {_place, (uint32_t)count};
    [t->_chunks appendBytes:&one length:sizeof one];
    t->_bytes = size;  // of the last chunk
  }
  _place += size;
  return nil;
}

// ---- In fragments ----
enum { MOST_HELD = 64 << 20 };  // bytes that wait for a track that is behind
// The first place behind `time` on the grid that `from` is on.
- (CMTime)_apxAfter:(CMTime)time from:(CMTime)from {
  if (!CMTIME_IS_NUMERIC(_every)) return kCMTimeInvalid;
  double off = CMTimeGetSeconds(CMTimeSubtract(time, from)) / CMTimeGetSeconds(_every);
  return off < 1e6 ? CMTimeAdd(from, CMTimeMultiply(_every, (int32_t)floor(MAX(0, off)) + 1)) : CMTimeAdd(time, _every);
}
- (BOOL)wantsKeyAt:(CMTime)time {
  if (!_pieced || !CMTIME_IS_NUMERIC(_next)) return NO;
  CMTime due = CMTIME_IS_NUMERIC(_asked) && CMTimeCompare(_asked, _next) > 0 ? _asked : _next;
  if (CMTimeCompare(time, due) < 0) return NO;
  _asked = [self _apxAfter:time from:due];  // one for each piece, also while the pieces wait for another track
  return YES;
}
// The sample of the track that the next fragment can begin with.
- (NSUInteger)_apxDue:(ApxMovieTrack *)t {
  const Waiting *w = t->_waiting.bytes;
  NSUInteger n = t->_waiting.length / sizeof(Waiting), i = MAX(1, t->_looked);
  while (i < n && !(w[i].key && CMTimeCompare(CMTimeMake(w[i].at + w[i].shift, t->_scale), _next) >= 0)) i++;
  t->_looked = MIN(i, n);
  return i < n ? i : NSNotFound;
}
- (NSError *)cutIfDue {
  while (CMTIME_IS_NUMERIC(_next)) {
    ApxMovieTrack *lead = nil;
    NSUInteger held = 0;
    for (ApxMovieTrack *t in _expected) {
      held += t->_payload.length;
      if (!t->_format && (_headed || t->_ended)) continue;
      if (t->_ended && [self _apxDue:t] == NSNotFound) continue;  // the others go on without it
      if (!lead || (t->_kind == 'vide' && lead->_kind != 'vide')) lead = t;
    }
    NSUInteger i = lead && lead->_format ? [self _apxDue:lead] : NSNotFound;
    // No memory for a track that never comes, or that has no other key picture: then a fragment begins with one that needs those before it.
    if (!lead || i == NSNotFound) return held < MOST_HELD ? nil : [self cut];
    const Waiting *w = lead->_waiting.bytes;
    CMTime there = CMTimeMake(w[i].at, lead->_scale), shown = CMTimeMake(w[i].at + w[i].shift, lead->_scale);
    BOOL all = YES;
    for (ApxMovieTrack *t in _expected)
      if (t != lead && !t->_ended && (t->_format ? CMTimeCompare(CMTimeMake(t->_at + t->_last, t->_scale), there) < 0 : !_headed)) all = NO;
    if (!all && held < MOST_HELD) return nil;
    NSError *e = [self _apxCut:there];
    if (e) return e;
    _next = [self _apxAfter:shown from:_next];  // on the same grid
  }
  return nil;
}
- (NSError *)cut { return _pieced ? [self _apxCut:kCMTimeInvalid] : nil; }
- (NSError *)_apxOut:(NSData *)d reports:(NSArray *)reports {
  if (_give) {
    _give(d, reports);
    return nil;
  }
  int wrong = put(_fd, d.bytes, d.length, _place);
  _place += d.length;
  return wrong ? writing(wrong) : nil;
}
- (NSError *)_apxHead:(NSArray<AVMetadataItem *> *)items scale:(CMTimeScale)scale {
  if (_headed) return nil;
  _headed = YES;
  if (scale <= 0) {
    scale = 600;
    for (ApxMovieTrack *t in _tracks) scale = MAX(scale, t->_scale);
  }
  for (ApxMovieTrack *t in _tracks) t->_base = _give ? 0 : CMTIME_IS_NUMERIC(_start) ? MIN(t->_zero, ticks(_start, t->_scale)) : t->_zero;
  NSMutableData *d = _give ? kinds(_brand, 'mp42') : [NSMutableData data];
  _headScale = scale;
  if (!_give) _place = _data;  // the box of the samples that was begun there is not needed
  uint64_t now = (uint64_t)MAX(0, (int64_t)time(NULL) + 2082844800);
  [self _apxMoov:d scale:scale lasts:0 from:_give ? kCMTimeInvalid : _start to:kCMTimeInvalid shift:0 wide:NO metadata:items created:now];
  if (!_give) for (ApxMovieTrack *t in _tracks) t->_lengthAt += _place;
  return [self _apxOut:d reports:nil];
}
// What is decoded before `there` goes out; all of it when that is no time.
- (NSError *)_apxCut:(CMTime)there {
  BOOL any = NO;
  for (ApxMovieTrack *t in _tracks) any |= t->_waiting.length > 0;
  if (!any) return nil;
  NSError *e = [self _apxHead:_metadata scale:_scale];
  if (e) return e;
  NSMutableData *d = [NSMutableData data], *payload = [NSMutableData data];
  NSMutableArray *reports = [NSMutableArray array], *places = [NSMutableArray array];  // where in `d` an offset stands, and where in `payload` it leads
  NSUInteger moof = [d _apxOpen:'moof'], b = [d _apxOpen:'mfhd' version:0 flags:0];
  [d _apxPut:_number++ bytes:4];
  [d _apxClose:b];
  NSMutableArray *firsts = [NSMutableArray array];
  uint32_t number = 0;
  for (ApxMovieTrack *t in _tracks) {
    number++;
    const Waiting *w = t->_waiting.bytes;
    NSUInteger all = t->_waiting.length / sizeof(Waiting), n = 0;
    while (n < all && !(CMTIME_IS_NUMERIC(there) && CMTimeCompare(CMTimeMake(w[n].at, t->_scale), there) >= 0)) n++;
    if (!n) continue;
    uint64_t taken = w[n - 1].place + w[n - 1].size;
    int64_t from = INT64_MAX, to = INT64_MIN;
    for (NSUInteger i = 0; i < n; i++) {
      from = MIN(from, w[i].at + w[i].shift);
      to = MAX(to, w[i].at + w[i].shift + (t->_each ? (int64_t)w[i].frames : (int64_t)w[i].length));
    }
    // PCM has no entries for its frames: what does not follow without a pause gets a box of its own.
    for (NSUInteger i = 0, z; i < n; i = z) {
      uint32_t samples = 0;
      for (z = i; z < n && !(t->_each && z > i && w[z].at != w[z - 1].at + w[z - 1].frames); z++) samples += w[z].frames;
      NSUInteger traf = [d _apxOpen:'traf'];
      b = [d _apxOpen:'tfhd' version:0 flags:t->_each ? 0x020018 : 0x020000];  // places count from the beginning of the fragment
      [d _apxPut:number bytes:4];
      if (t->_each) [d _apxPut:1 bytes:4], [d _apxPut:t->_each bytes:4];
      [d _apxClose:b];
      b = [d _apxOpen:'tfdt' version:1 flags:0];
      [d _apxPut:(uint64_t)MAX(0, w[i].at - t->_base) bytes:8];
      [d _apxClose:b];
      b = [d _apxOpen:'trun' version:1 flags:t->_each ? 1 : 0xf01];
      [d _apxPut:samples bytes:4];
      [places addObject:@[ @(d.length), @(payload.length + w[i].place) ]];
      [d _apxPut:0 bytes:4];
      for (NSUInteger k = i; k < z && !t->_each; k++) {
        [d _apxPut:w[k].length bytes:4];
        [d _apxPut:w[k].size bytes:4];
        [d _apxPut:w[k].key ? 0x02000000 : 0x01010000 bytes:4];
        [d _apxPut:(uint32_t)w[k].shift bytes:4];
      }
      [d _apxClose:b];
      [d _apxClose:traf];
    }
    [reports addObject:@[ @(number), t->_kind == 'vide' ? AVMediaTypeVideo : t->_kind == 'soun' ? AVMediaTypeAudio : ApxMediaCode(t->_kind), [NSValue valueWithCMTime:CMTimeMake(from, t->_scale)], [NSValue valueWithCMTime:CMTimeMake(to - from, t->_scale)] ]];
    [firsts addObject:t->_kind == 'vide' ? @[ [NSValue valueWithCMTime:CMTimeMake(w[0].at + w[0].shift, t->_scale)], @(payload.length), @(w[0].size), @(w[0].key) ] : NSNull.null];
    [payload appendBytes:t->_payload.bytes length:(NSUInteger)taken];
    [t->_payload replaceBytesInRange:NSMakeRange(0, (NSUInteger)taken) withBytes:NULL length:0];
    [t->_waiting replaceBytesInRange:NSMakeRange(0, n * sizeof(Waiting)) withBytes:NULL length:0];
    Waiting *left = t->_waiting.mutableBytes;
    for (NSUInteger i = 0; i < all - n; i++) left[i].place -= taken;
    t->_looked = 0;
  }
  [d _apxClose:moof];
  if (payload.length > INT32_MAX - d.length - 8) return ApxMediaError(AVErrorMaximumDurationReached, @"Cannot Save", @"The part of the film between two pictures that need no other is too long.");
  NSUInteger begins = d.length + 8;
  for (NSArray *one in places) {
    uint32_t swapped = CFSwapInt32HostToBig((uint32_t)(begins + [one[1] unsignedIntegerValue]));
    [d replaceBytesInRange:NSMakeRange([one[0] unsignedIntegerValue], 4) withBytes:&swapped];
  }
  b = [d _apxOpen:'mdat'];
  [d appendData:payload];
  [d _apxClose:b];
  NSMutableArray *told = [NSMutableArray array];
  for (NSUInteger i = 0; i < reports.count; i++) {
    NSArray *r = reports[i], *f = firsts[i];
    AVAssetSegmentReportSampleInformation *first = f == (id)NSNull.null ? nil
      : [[AVAssetSegmentReportSampleInformation alloc] _initApxAt:[f[0] CMTimeValue] offset:(NSInteger)begins + [f[1] integerValue] length:[f[2] integerValue] key:[f[3] boolValue]];
    [told addObject:[[AVAssetSegmentTrackReport alloc] _initApx:[r[0] intValue] type:r[1] from:[r[2] CMTimeValue] lasts:[r[3] CMTimeValue] first:first]];
  }
  return [self _apxOut:d reports:told];
}
- (NSError *)_apxClosePieces:(CMTime)end {
  for (ApxMovieTrack *t in _tracks) {  // what comes behind the end is left out
    const Waiting *w = t->_waiting.bytes;
    NSUInteger n = t->_waiting.length / sizeof(Waiting);
    while (CMTIME_IS_NUMERIC(end) && n && CMTimeCompare(CMTimeMake(w[n - 1].at + w[n - 1].shift, t->_scale), end) >= 0) n--;
    t->_waiting.length = n * sizeof(Waiting);
    if (!t->_each || !n || !CMTIME_IS_NUMERIC(end)) continue;
    Waiting *last = (Waiting *)t->_waiting.mutableBytes + n - 1;
    last->frames = (uint32_t)MAX(1, MIN((int64_t)last->frames, ticks(end, t->_scale) - last->at));
    last->size = last->frames * t->_each;
  }
  NSError *e = [self cut] ?: [self _apxHead:_metadata scale:_scale];
  int wrong = 0;
  if (_fd >= 0) {
    // What is behind the end and went out in a fragment is still there: the edit list says that it is not of the film.
    for (ApxMovieTrack *t in _tracks) {
      if (e || wrong || !CMTIME_IS_NUMERIC(end) || CMTimeCompare(t->_end, end) <= 0) continue;
      uint64_t lasts = CFSwapInt64HostToBig((uint64_t)MAX(1, CMTimeConvertScale(CMTimeSubtract(end, CMTIME_IS_NUMERIC(_start) ? _start : CMTimeMake(t->_zero, t->_scale)), _headScale, kCMTimeRoundingMethod_RoundTowardPositiveInfinity).value));
      wrong = put(_fd, &lasts, 8, t->_lengthAt);
    }
    if (ftruncate(_fd, (off_t)_place)) wrong = errno;
    if (close(_fd) && !wrong) wrong = errno;
    if (e || wrong) unlink(_path.fileSystemRepresentation);
  }
  _fd = -1;
  _give = nil;
  return e ?: wrong ? writing(wrong) : nil;
}
- (void)_apxMoov:(NSMutableData *)d scale:(CMTimeScale)scale lasts:(int64_t)lasts from:(CMTime)start to:(CMTime)end shift:(uint64_t)shift wide:(BOOL)wide metadata:(NSArray<AVMetadataItem *> *)items created:(uint64_t)now {
  NSUInteger moov = [d _apxOpen:'moov'], b = [d _apxOpen:'mvhd' version:1 flags:0];
  [d _apxPut:now bytes:8];
  [d _apxPut:now bytes:8];
  [d _apxPut:(uint32_t)scale bytes:4];
  [d _apxPut:(uint64_t)lasts bytes:8];
  uint32_t number = 1, next = 1;
  for (ApxMovieTrack *t in _tracks) t->_number = t->_id ?: number, number++, next = MAX(next, t->_number + 1);
  [d _apxFixed:_describes ? _rate : 1 ones:65536];
  [d _apxPut:(uint16_t)(int16_t)llround(_describes ? MAX(-127, MIN(127, _loud)) * 256 : 256) bytes:2];
  [d _apxZeros:10];
  matrix(d, _describes ? _turn : CGAffineTransformIdentity);
  [d _apxZeros:24];
  [d _apxPut:next bytes:4];
  [d _apxClose:b];
  for (ApxMovieTrack *t in _tracks) [t _apxBox:d number:t->_number from:start to:end scale:scale shift:shift wide:wide movie:_movie created:now];
  if (_pieced) {
    NSUInteger mvex = [d _apxOpen:'mvex'];
    for (uint32_t i = 1; i < number; i++) {
      b = [d _apxOpen:'trex' version:0 flags:0];
      [d _apxPut:i bytes:4];
      [d _apxPut:1 bytes:4];
      [d _apxZeros:12];
      [d _apxClose:b];
    }
    [d _apxClose:mvex];
  }
  metadata(d, items, _movie);
  [d _apxClose:moov];
}
- (NSError *)closeFrom:(CMTime)start to:(CMTime)end scale:(CMTimeScale)scale metadata:(NSArray<AVMetadataItem *> *)items first:(BOOL)first {
  if (_pieced) return [self _apxClosePieces:end];
  if (_fd < 0) return ApxMediaError(AVErrorUnknown, @"Cannot Save", @"The file is closed.");
  if (scale <= 0) {  // UNDOCUMENTED: which one it chooses. Here the finest of the tracks
    scale = 600;
    for (ApxMovieTrack *t in _tracks) scale = MAX(scale, t->_scale);
  }
  uint64_t length = CFSwapInt64HostToBig(_place - _data), now = (uint64_t)MAX(0, (int64_t)time(NULL) + 2082844800);
  int wrong = put(_fd, &length, 8, _data + 8);
  int64_t lasts = 0;
  for (ApxMovieTrack *t in _tracks) lasts = MAX(lasts, [t _apxLasts:start to:end scale:scale]);
  NSMutableData *d = nil;
  uint64_t shift = 0;
  // Written twice when it comes first: how long it is does not depend on the places in it.
  for (int pass = first ? 0 : 1; pass < 2; pass++) {
    BOOL wide = _place > UINT32_MAX - (64u << 20) || dataLength(d) > (64u << 20);
    d = [NSMutableData data];
    [self _apxMoov:d scale:scale lasts:lasts from:start to:end shift:shift wide:wide metadata:items created:now];
    shift = d.length;
  }
  uint64_t at = _place;
  if (first && !wrong) {  // the samples go back by its length, the last ones first
    NSMutableData *piece = [NSMutableData dataWithLength:1 << 20];
    for (uint64_t left = _place; left > _data && !wrong;) {
      size_t n = (size_t)MIN(piece.length, left - _data);
      left -= n;
      ssize_t got = pread(_fd, piece.mutableBytes, n, (off_t)left);
      wrong = got == (ssize_t)n ? put(_fd, piece.bytes, n, left + d.length) : got < 0 ? errno : EIO;
    }
    at = _data;
  }
  if (!wrong) wrong = put(_fd, d.bytes, d.length, at);
  _place += d.length;
  if (close(_fd) && !wrong) wrong = errno;
  _fd = -1;
  if (wrong) unlink(_path.fileSystemRepresentation);
  return wrong ? writing(wrong) : nil;
}

// ---- Described only ----
- (instancetype)initOfType:(AVFileType)type {
  if ((self = [super init])) {
    _fd = -1;
    _tracks = [NSMutableArray array];
    _next = _every = _start = _asked = kCMTimeInvalid;
    _number = 1;
    _describes = YES;
    _rate = _loud = 1;
    _turn = CGAffineTransformIdentity;
    [self _apxType:type];
  }
  return self;
}
- (NSError *)add:(ApxMovieTrack *)t sample:(CMSampleBufferRef)buffer to:(int)file at:(uint64_t)place {
  _fd = file;
  _place = place;
  NSError *e = [self add:t sample:buffer];
  _fd = -1;
  return e;
}
- (NSError *)refer:(ApxMovieTrack *)t to:(ApxComposedSamples *)s places:(const int64_t *)places scale:(CMTimeScale)scale {
  const ApxSamples *all = s->_samples;
  CMFormatDescriptionRef format = [s formatOf:0];
  if (!format) return unlike();
  if (t->_kind != 'vide' && t->_kind != 'soun' && t->_kind != 'meta' && !t->_entry) return unlike();  // only as it was in its file
  t->_format = (CMFormatDescriptionRef)CFRetain(format);
  t->_scale = (CMTimeScale)s->_t->timescale;
  t->_edits = [NSMutableData data];
  const AudioStreamBasicDescription *a = t->_kind == 'soun' ? CMAudioFormatDescriptionGetStreamBasicDescription(t->_format) : NULL;
  BOOL pcm = a && a->mFormatID == kAudioFormatLinearPCM;
  if (pcm) t->_each = all->sample[0].size / MAX(1, all->sample[0].count);
  int64_t begins = 0, held = 0, ended = 0;  // where the samples of the part begin; how long the last one is, which is written with the next; the film so far
  uint32_t i = 0;
  ApxEdit (^edit)(int64_t, int64_t) = ^(int64_t lasts, int64_t from) {
    ApxEdit e = {lasts, from};
    if (lasts > 0) [t->_edits appendBytes:&e length:sizeof e];
    return e;
  };
  for (NSUInteger number = 0; number < s->_parts.count; number++) {
    ApxPart *p = s->_parts[number];
    int64_t end = ticks(CMTimeRangeGetEnd(p->_target), scale), lasts = end - ended, out = ticks(p->_target.start, t->_scale);
    ended = end;
    uint32_t first = i;
    int64_t seen = INT64_MAX, most = 0;
    for (; i < all->count && [s partOf:i] == number; i++) {
      if (![s hides:i]) seen = MIN(seen, ApxSampleShown(all->sample + i));
      most = MAX(most, all->sample[i].shift);
    }
    if (i == first || seen == INT64_MAX) {
      edit(lasts, -1);
      continue;
    }
    if (first && CMFormatDescriptionEqual(t->_format, [s formatOf:first]) == NO) {
      apx_gap("AVFoundation: the description of a film with a track whose parts have different formats");
      return unlike();
    }
    if (t->_kind == 'soun' && fabs(p->_shown - p->_length) > 1e-6) {
      apx_gap("AVFoundation: the description of a film with sound that is to be faster or slower");
      return ApxMediaError(AVErrorOperationNotSupportedForAsset, @"Cannot Save", @"Sound that is faster or slower cannot be described.");
    }
    int64_t zero = all->sample[first].ticks, late = MAX(0, seen - out);  // it begins with nothing when the track does
    int64_t waits = MIN(lasts, CMTimeConvertScale(CMTimeMake(late, t->_scale), scale, kCMTimeRoundingMethod_RoundTowardZero).value);
    edit(waits, -1);
    edit(lasts - waits, MAX(0, begins + out + (waits ? late : 0) - zero));
    for (uint32_t k = first; k < i; k++) {
      const ApxSample *one = all->sample + k;
      uint32_t frames = pcm ? MAX(1, one->count) : 1, length = one->length / frames;
      if (t->_count > MOST_SAMPLES * (pcm ? 32u : 1u) || (pcm && one->size / frames != t->_each)) return unlike();
      int64_t follows = k + 1 < i ? all->sample[k + 1].ticks - one->ticks : one->length + most;  // the next part's pictures all come behind those of this one
      if (t->_count) addRun(t->_lengths, 1, (uint32_t)held);
      if (frames > 1) addRun(t->_lengths, frames - 1, length);
      held = MAX(0, MIN(UINT32_MAX, follows - (int64_t)(frames - 1) * length));
      t->_shifted |= one->shift != 0;
      t->_count += frames;
      if (!pcm) {
        addRun(t->_shifts, 1, (uint32_t)one->shift);
        [t->_sizes appendBytes:&one->size length:4];
        if (!one->key) t->_notKeys = YES;
        else [t->_keys appendBytes:&t->_count length:4];
      }
      uint64_t at = (uint64_t)(places ? places[k] : one->at);
      Chunk *c = t->_chunks.mutableBytes;
      NSUInteger chunks = t->_chunks.length / sizeof(Chunk);
      if (chunks && c[chunks - 1].at + t->_bytes == at && c[chunks - 1].count + frames <= (pcm ? (uint32_t)t->_scale : MOST_IN_CHUNK)) c[chunks - 1].count += frames, t->_bytes += one->size;
      else {
        Chunk fresh = {at, frames};
        [t->_chunks appendBytes:&fresh length:sizeof fresh];
        t->_bytes = one->size;
      }
      begins += follows;
    }
  }
  t->_zero = 0;
  t->_last = held;
  t->_at = begins - held;
  [_tracks addObject:t];
  return nil;
}
- (NSMutableData *)description:(NSArray<AVMetadataItem *> *)items scale:(CMTimeScale)scale {
  NSMutableData *d = [NSMutableData data];
  int64_t lasts = 0;
  CMTime from = kCMTimeZero, to = kCMTimeInvalid;
  for (ApxMovieTrack *t in _tracks) {
    if (!t->_edits) from = t->_first, to = t->_end;
    lasts = MAX(lasts, [t _apxLasts:from to:to scale:scale]);
  }
  [self _apxMoov:d scale:scale lasts:lasts from:from to:to shift:0 wide:YES metadata:items created:(uint64_t)MAX(0, (int64_t)time(NULL) + 2082844800)];
  return d;
}
- (NSMutableData *)beginning { return kinds(_brand, _movie ? 0 : 'mp42'); }
@end
