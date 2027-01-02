// What media is made of. The size of H.264 video is read from its sequence parameter set.
#include "Buffer_Private.h"
#include "Layout.h"

// GUESS: the text of these keys, but for the atoms' own names, which are those of the file format.
const CFStringRef kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms = CFSTR("SampleDescriptionExtensionAtoms"),
                  kCMFormatDescriptionExtension_VerbatimSampleDescription = CFSTR("VerbatimSampleDescription"),
                  kCMFormatDescriptionExtension_FormatName = CFSTR("FormatName"), kCMFormatDescriptionExtension_FullRangeVideo = CFSTR("FullRangeVideo");

@interface ApxMediaFormat : NSObject {
 @package
  CMMediaType _type;
  FourCharCode _subtype;
  NSDictionary *_extensions;
  CMVideoDimensions _size;
  AudioStreamBasicDescription _sound;
  NSData *_cookie, *_layout;
  NSArray<NSData *> *_sets;
  int _header;
}
@end
@implementation ApxMediaFormat
- (CFTypeID)_cfTypeID { return (CFTypeID)(__bridge void *)self.class; }
- (BOOL)isEqual:(id)other {
  if (![other isKindOfClass:ApxMediaFormat.class]) return NO;
  ApxMediaFormat *o = other;
#define SAME(field) (field == o->field || [field isEqual:o->field])
  return _type == o->_type && _subtype == o->_subtype && _size.width == o->_size.width && _size.height == o->_size.height && _header == o->_header &&
         !memcmp(&_sound, &o->_sound, sizeof _sound) && SAME(_extensions) && SAME(_cookie) && SAME(_layout) && SAME(_sets);
}
- (NSUInteger)hash { return _type ^ _subtype ^ (NSUInteger)_size.width << 16 ^ (NSUInteger)_size.height; }
@end
static ApxMediaFormat *fd(CMFormatDescriptionRef f) { return (__bridge ApxMediaFormat *)f; }
static OSStatus give(ApxMediaFormat *f, CMFormatDescriptionRef *out) {
  *out = (CMFormatDescriptionRef)CFBridgingRetain(f);
  return 0;
}

CFTypeID CMFormatDescriptionGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxMediaFormat.class; }
OSStatus CMFormatDescriptionCreate(CFAllocatorRef a, CMMediaType type, FourCharCode subtype, CFDictionaryRef extensions, CMFormatDescriptionRef *out) {
  if (!out) return kCMFormatDescriptionError_InvalidParameter;
  ApxMediaFormat *f = [ApxMediaFormat new];
  f->_type = type;
  f->_subtype = subtype;
  f->_extensions = [(__bridge NSDictionary *)extensions copy];
  return give(f, out);
}
CMMediaType CMFormatDescriptionGetMediaType(CMFormatDescriptionRef f) { return f ? fd(f)->_type : 0; }
FourCharCode CMFormatDescriptionGetMediaSubType(CMFormatDescriptionRef f) { return f ? fd(f)->_subtype : 0; }
CFDictionaryRef CMFormatDescriptionGetExtensions(CMFormatDescriptionRef f) { return f ? (__bridge CFDictionaryRef)fd(f)->_extensions : NULL; }
CFPropertyListRef CMFormatDescriptionGetExtension(CMFormatDescriptionRef f, CFStringRef key) { return f ? (__bridge CFPropertyListRef)fd(f)->_extensions[ns(key)] : NULL; }
Boolean CMFormatDescriptionEqual(CMFormatDescriptionRef a, CMFormatDescriptionRef b) { return a == b || (a && b && [fd(a) isEqual:fd(b)]); }

// ---- H.264 ----
typedef struct { const uint8_t *bytes; size_t bits, at; } Bits;
static unsigned bit(Bits *b) {
  if (b->at >= b->bits) { b->at++; return 0; }
  unsigned v = b->bytes[b->at >> 3] >> (7 - (b->at & 7)) & 1;
  b->at++;
  return v;
}
static unsigned bits(Bits *b, int n) { unsigned v = 0; while (n--) v = v << 1 | bit(b); return v; }
static unsigned ue(Bits *b) {  // Exp-Golomb
  int zeros = 0;
  while (zeros < 32 && b->at < b->bits && !bit(b)) zeros++;
  return zeros > 31 ? 0 : (1u << zeros) - 1 + bits(b, zeros);
}
static int se(Bits *b) { unsigned v = ue(b); return v & 1 ? (int)((v + 1) / 2) : -(int)(v / 2); }
static BOOL h264_size(NSData *set, CMVideoDimensions *out) {
  const uint8_t *in = set.bytes;
  if (set.length < 5 || (in[0] & 31) != 7) return NO;
  NSMutableData *plain = [NSMutableData data];  // without the bytes that keep start codes away
  for (NSUInteger i = 1; i < set.length; i++)
    if (!(i > 2 && in[i] == 3 && !in[i - 1] && !in[i - 2])) [plain appendBytes:in + i length:1];
  Bits b = {plain.bytes, plain.length * 8, 0};
  unsigned profile = bits(&b, 8), chroma = 1, separate = 0;
  bits(&b, 16);
  ue(&b);
  for (const char *p = "\144\156\172\364\54\123\126\166\200\212\213\206\207"; *p; p++)
    if (profile == (uint8_t)*p) {
      if ((chroma = ue(&b)) == 3) separate = bit(&b);
      ue(&b);
      ue(&b);
      bit(&b);
      if (bit(&b))
        for (int i = 0; i < (chroma == 3 ? 12 : 8); i++) {
          if (!bit(&b)) continue;
          int last = 8, next = 8;
          for (int j = 0; j < (i < 6 ? 16 : 64); j++) {
            if (next) next = (last + se(&b) + 256) & 255;
            last = next ?: last;
          }
        }
      break;
    }
  ue(&b);
  unsigned order = ue(&b);
  if (order == 0) ue(&b);
  else if (order == 1) {
    bit(&b);
    se(&b);
    se(&b);
    for (unsigned n = ue(&b); n && b.at < b.bits; n--) se(&b);
  }
  ue(&b);
  bit(&b);
  unsigned wide = (ue(&b) + 1) * 16, high = (ue(&b) + 1) * 16, frames = bit(&b);
  if (!frames) bit(&b);
  bit(&b);
  high *= 2 - frames;
  if (bit(&b)) {
    unsigned x = !separate && (chroma == 1 || chroma == 2) ? 2 : 1, y = (!separate && chroma == 1 ? 2 : 1) * (2 - frames);
    unsigned left = ue(&b), right = ue(&b), top = ue(&b), bottom = ue(&b);
    wide -= x * (left + right);
    high -= y * (top + bottom);
  }
  if (b.at > b.bits || !wide || !high || wide > 1 << 16 || high > 1 << 16) return NO;
  *out = (CMVideoDimensions){(int32_t)wide, (int32_t)high};
  return YES;
}
// The avcC atom of a file (ISO/IEC 14496-15).
static NSArray<NSData *> *sets_of(NSData *atom, int *header) {
  const uint8_t *b = atom.bytes;
  NSUInteger n = atom.length, at = 5;
  if (n < 7 || b[0] != 1) return nil;
  *header = (b[4] & 3) + 1;
  NSMutableArray *sets = [NSMutableArray array];
  for (int round = 0; round < 2; round++) {
    if (at >= n) return nil;
    for (int count = round ? b[at++] : b[at++] & 31; count; count--) {
      if (at + 2 > n) return nil;
      NSUInteger length = (NSUInteger)(b[at] << 8 | b[at + 1]);
      at += 2;
      if (at + length > n) return nil;
      [sets addObject:[atom subdataWithRange:NSMakeRange(at, length)]];
      at += length;
    }
  }
  return sets.count ? sets : nil;
}
OSStatus CMVideoFormatDescriptionCreateFromH264ParameterSets(CFAllocatorRef a, size_t count, const uint8_t *const *sets, const size_t *sizes, int header, CMFormatDescriptionRef *out) {
  if (!out || count < 2 || !sets || !sizes || (header != 1 && header != 2 && header != 4)) return kCMFormatDescriptionError_InvalidParameter;
  *out = NULL;
  ApxMediaFormat *f = [ApxMediaFormat new];
  NSMutableArray *all = [NSMutableArray array];
  NSMutableData *first = [NSMutableData data], *second = [NSMutableData data];
  uint8_t counts[2] = {0};
  const uint8_t *seq = NULL;
  for (size_t i = 0; i < count; i++) {
    if (!sets[i] || !sizes[i] || sizes[i] > 0xffff) return kCMFormatDescriptionError_InvalidParameter;
    int kind = sets[i][0] & 31;
    NSData *set = [NSData dataWithBytes:sets[i] length:sizes[i]];
    [all addObject:set];
    if (kind != 7 && kind != 8) continue;
    if (kind == 7 && !seq && h264_size(set, &f->_size)) seq = sets[i];
    counts[kind - 7]++;
    NSMutableData *part = kind == 7 ? first : second;
    [part appendBytes:(uint8_t[]){(uint8_t)(sizes[i] >> 8), (uint8_t)sizes[i]} length:2];
    [part appendData:set];
  }
  if (!seq || !counts[1]) return kCMFormatDescriptionError_InvalidParameter;
  NSMutableData *atom = [NSMutableData dataWithBytes:(uint8_t[]){1, seq[1], seq[2], seq[3], (uint8_t)(0xfc | (header - 1)), (uint8_t)(0xe0 | counts[0])} length:6];
  [atom appendData:first];
  [atom appendBytes:&counts[1] length:1];
  [atom appendData:second];
  f->_type = kCMMediaType_Video;
  f->_subtype = kCMVideoCodecType_H264;
  f->_sets = all;
  f->_header = header;
  f->_extensions = @{ns(kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) : @{@"avcC" : atom}};
  return give(f, out);
}
OSStatus CMVideoFormatDescriptionGetH264ParameterSetAtIndex(CMFormatDescriptionRef d, size_t index, const uint8_t **set, size_t *size, size_t *count, int *header) {
  if (!d || fd(d)->_subtype != kCMVideoCodecType_H264) return kCMFormatDescriptionError_InvalidParameter;
  ApxMediaFormat *f = fd(d);
  if (!f->_sets) return kCMFormatDescriptionError_ValueNotAvailable;
  if (count) *count = f->_sets.count;
  if (header) *header = f->_header;
  if (index >= f->_sets.count) return set || size ? kCMFormatDescriptionError_InvalidParameter : 0;
  if (set) *set = f->_sets[index].bytes;
  if (size) *size = f->_sets[index].length;
  return 0;
}

// ---- Video ----
OSStatus CMVideoFormatDescriptionCreate(CFAllocatorRef a, CMVideoCodecType codec, int32_t width, int32_t height, CFDictionaryRef extensions, CMVideoFormatDescriptionRef *out) {
  if (!out) return kCMFormatDescriptionError_InvalidParameter;
  ApxMediaFormat *f = [ApxMediaFormat new];
  f->_type = kCMMediaType_Video;
  f->_subtype = codec;
  f->_size = (CMVideoDimensions){width, height};
  f->_extensions = [(__bridge NSDictionary *)extensions copy];
  id atoms = f->_extensions[ns(kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms)], atom = [atoms isKindOfClass:NSDictionary.class] ? atoms[@"avcC"] : nil;
  if (codec == kCMVideoCodecType_H264 && [atom isKindOfClass:NSData.class]) f->_sets = sets_of(atom, &f->_header);
  return give(f, out);
}
OSStatus CMVideoFormatDescriptionCreateForImageBuffer(CFAllocatorRef a, CVImageBufferRef b, CMVideoFormatDescriptionRef *out) {
  if (!b) return kCMFormatDescriptionError_InvalidParameter;
  return CMVideoFormatDescriptionCreate(a, CVPixelBufferGetPixelFormatType(b), (int32_t)CVPixelBufferGetWidth(b), (int32_t)CVPixelBufferGetHeight(b), NULL, out);
}
Boolean CMVideoFormatDescriptionMatchesImageBuffer(CMVideoFormatDescriptionRef d, CVImageBufferRef b) {
  return d && b && fd(d)->_type == kCMMediaType_Video && fd(d)->_subtype == CVPixelBufferGetPixelFormatType(b) && fd(d)->_size.width == (int32_t)CVPixelBufferGetWidth(b) &&
         fd(d)->_size.height == (int32_t)CVPixelBufferGetHeight(b);
}
CMVideoDimensions CMVideoFormatDescriptionGetDimensions(CMVideoFormatDescriptionRef d) { return d ? fd(d)->_size : (CMVideoDimensions){0, 0}; }
// Its offsets go from the middle of the picture to that of the part, to the right and down (ISO/IEC 14496-12, 'clap'). Without one, or with one that is
// not inside the picture, all of it is clean.
CGRect CMVideoFormatDescriptionGetCleanAperture(CMVideoFormatDescriptionRef f, Boolean top) {
  CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(f);
  CGRect all = CGRectMake(0, 0, d.width, d.height);
  NSDictionary *part = f ? (__bridge NSDictionary *)CMFormatDescriptionGetExtension(f, kCVImageBufferCleanApertureKey) : nil;
  double (^value)(CFStringRef) = ^(CFStringRef key) { return [part[(__bridge id)key] doubleValue]; };
  double w = value(kCVImageBufferCleanApertureWidthKey), h = value(kCVImageBufferCleanApertureHeightKey);
  if (!(w > 0) || !(h > 0)) return all;
  double x = (d.width - w) / 2 + value(kCVImageBufferCleanApertureHorizontalOffsetKey), y = (d.height - h) / 2 + value(kCVImageBufferCleanApertureVerticalOffsetKey);
  CGRect r = CGRectMake(x, top ? y : d.height - y - h, w, h);
  return CGRectContainsRect(all, r) ? r : all;
}
CGSize CMVideoFormatDescriptionGetPresentationDimensions(CMVideoFormatDescriptionRef f, Boolean aspect, Boolean clean) {
  CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(f);
  CGSize size = CGSizeMake(d.width, d.height);
  NSDictionary *part = clean && f ? (__bridge NSDictionary *)CMFormatDescriptionGetExtension(f, kCVImageBufferCleanApertureKey) : nil;
  double w = [part[(__bridge id)kCVImageBufferCleanApertureWidthKey] doubleValue], h = [part[(__bridge id)kCVImageBufferCleanApertureHeightKey] doubleValue];
  if (w > 0 && h > 0) size = CGSizeMake(w, h);
  NSDictionary *pixel = aspect && f ? (__bridge NSDictionary *)CMFormatDescriptionGetExtension(f, kCVImageBufferPixelAspectRatioKey) : nil;
  double across = [pixel[(__bridge id)kCVImageBufferPixelAspectRatioHorizontalSpacingKey] doubleValue], down = [pixel[(__bridge id)kCVImageBufferPixelAspectRatioVerticalSpacingKey] doubleValue];
  if (across > 0 && down > 0) size.width *= across / down;
  return size;
}

// ---- Audio ----
OSStatus CMAudioFormatDescriptionCreate(CFAllocatorRef a, const AudioStreamBasicDescription *sound, size_t layoutSize, const AudioChannelLayout *layout, size_t cookieSize, const void *cookie,
                                        CFDictionaryRef extensions, CMAudioFormatDescriptionRef *out) {
  if (!out || !sound) return kCMFormatDescriptionError_InvalidParameter;
  if (layoutSize && (!layout || layoutSize < APX_LAYOUT_HEAD || layoutSize > 1 << 20 || ApxLayoutSize(layout) > MAX(layoutSize, sizeof *layout))) return kCMFormatDescriptionError_InvalidParameter;
  ApxMediaFormat *f = [ApxMediaFormat new];
  f->_type = kCMMediaType_Audio;
  f->_subtype = sound->mFormatID;
  f->_sound = *sound;
  if (layoutSize) {  // whole, also when it came without the place of a first description
    NSMutableData *whole = [NSMutableData dataWithLength:MAX(layoutSize, sizeof *layout)];
    memcpy(whole.mutableBytes, layout, layoutSize);
    f->_layout = whole;
  }
  f->_cookie = cookieSize ? [NSData dataWithBytes:cookie length:cookieSize] : nil;
  f->_extensions = [(__bridge NSDictionary *)extensions copy];
  return give(f, out);
}
const AudioStreamBasicDescription *CMAudioFormatDescriptionGetStreamBasicDescription(CMAudioFormatDescriptionRef d) { return d && fd(d)->_type == kCMMediaType_Audio ? &fd(d)->_sound : NULL; }
const AudioChannelLayout *CMAudioFormatDescriptionGetChannelLayout(CMAudioFormatDescriptionRef d, size_t *size) {
  NSData *layout = d ? fd(d)->_layout : nil;
  if (size) *size = layout.length;
  return layout.bytes;
}
const void *CMAudioFormatDescriptionGetMagicCookie(CMAudioFormatDescriptionRef d, size_t *size) {
  NSData *cookie = d ? fd(d)->_cookie : nil;
  if (size) *size = cookie.length;
  return cookie.bytes;
}
