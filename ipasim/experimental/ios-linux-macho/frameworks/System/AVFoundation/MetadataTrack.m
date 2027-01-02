// Tracks of metadata, as the QuickTime File Format has them under "Timed metadata media": what an item is in a sample, and the two adaptors that
// write and read groups of items. The description of such a track is Core Media's (CMMetadata.m).
#import "AVPlayer_Private.h"
#import "MovieFile.h"
#include "apx.h"

enum { MOST_BYTES = 64 << 20, MOST_ITEMS = 1 << 16 };  // of a value; of a sample
static BOOL is(NSString *base, CFStringRef type) { return [base isEqual:(__bridge id)type]; }

// ---- Values ----
// UNDOCUMENTED: as which objects the values with several numbers come: a point, a size and a rectangle as the dictionaries that Core Graphics makes of
// them, lines as an array of points, transforms as an array of nine numbers. An app may give them so, as NSValue, or as the bytes themselves.
static void putFloat(NSMutableData *d, double v) {
  CFSwappedFloat32 s = CFConvertFloat32HostToSwapped((float)v);
  [d appendBytes:&s length:4];
}
static void putDouble(NSMutableData *d, double v) {
  CFSwappedFloat64 s = CFConvertFloat64HostToSwapped(v);
  [d appendBytes:&s length:8];
}
static double floatAt(const uint8_t *p) {
  CFSwappedFloat32 s;
  memcpy(&s, p, 4);
  return CFConvertFloat32SwappedToHost(s);
}
static double doubleAt(const uint8_t *p) {
  CFSwappedFloat64 s;
  memcpy(&s, p, 8);
  return CFConvertFloat64SwappedToHost(s);
}
static BOOL holds(id value, const char *type) { return [value isKindOfClass:NSValue.class] && ![value isKindOfClass:NSNumber.class] && !strcmp([value objCType], type); }
static BOOL numbersOf(id value, NSString *base, double v[4], int *n) {
  CGRect r;
  *n = is(base, kCMMetadataBaseDataType_RectF32) ? 4 : 2;
  BOOL there = NO, given = [value isKindOfClass:NSDictionary.class];
  if (*n == 4) {
    there = given ? CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)value, &r) : holds(value, @encode(CGRect));
    if (there && !given) [value getValue:&r size:sizeof r];
    if (there) v[0] = r.origin.x, v[1] = r.origin.y, v[2] = r.size.width, v[3] = r.size.height;
  } else if (is(base, kCMMetadataBaseDataType_DimensionsF32)) {
    there = given ? CGSizeMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)value, &r.size) : holds(value, @encode(CGSize));
    if (there && !given) [value getValue:&r.size size:sizeof r.size];
    if (there) v[0] = r.size.width, v[1] = r.size.height;
  } else {
    there = given ? CGPointMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)value, &r.origin) : holds(value, @encode(CGPoint));
    if (there && !given) [value getValue:&r.origin size:sizeof r.origin];
    if (there) v[0] = r.origin.x, v[1] = r.origin.y;
  }
  return there;
}
typedef struct { CFStringRef type; int bytes; BOOL sign; } Whole;
static Whole wholeOf(NSString *base) {
  const Whole all[] = {{kCMMetadataBaseDataType_SInt8, 1, YES}, {kCMMetadataBaseDataType_SInt16, 2, YES}, {kCMMetadataBaseDataType_SInt32, 4, YES}, {kCMMetadataBaseDataType_SInt64, 8, YES},
                       {kCMMetadataBaseDataType_UInt8, 1, NO}, {kCMMetadataBaseDataType_UInt16, 2, NO}, {kCMMetadataBaseDataType_UInt32, 4, NO}, {kCMMetadataBaseDataType_UInt64, 8, NO}};
  for (int i = 0; i < 8; i++) if (is(base, all[i].type)) return all[i];
  return (Whole){0};
}
static NSStringEncoding textOf(NSString *base) {  // 0: it is no text
  return is(base, kCMMetadataBaseDataType_UTF8) ? NSUTF8StringEncoding : is(base, kCMMetadataBaseDataType_UTF16) ? NSUTF16BigEndianStringEncoding :
         is(base, kCMMetadataBaseDataType_ISOLatin1) ? NSISOLatin1StringEncoding : is(base, kCMMetadataBaseDataType_MacRoman) ? NSMacOSRomanStringEncoding : 0;
}
static NSString *baseOf(NSString *type) { return (__bridge NSString *)CMMetadataDataTypeRegistryGetBaseDataTypeForConformingDataType((__bridge CFStringRef)type); }

static NSData *bytesOf(AVMetadataItem *item, NSString *type) {
  id value = item.value;
  if ([value isKindOfClass:NSData.class]) return value;  // whatever it is, the app has made it
  NSString *base = baseOf(type);
  if (!value || !base) return nil;
  NSMutableData *d = [NSMutableData data];
  NSStringEncoding text = textOf(base);
  if (text) {
    if ([value isKindOfClass:NSDate.class]) value = [[NSISO8601DateFormatter new] stringFromDate:value];
    if ([value isKindOfClass:NSNumber.class]) value = [value stringValue];
    return [value isKindOfClass:NSString.class] ? [value dataUsingEncoding:text] : nil;
  }
  Whole w = wholeOf(base);
  if (w.bytes) {
    NSNumber *n = item.numberValue;
    if (!n) return nil;
    double about = n.doubleValue, least = w.sign ? -ldexp(1, w.bytes * 8 - 1) : 0, most = ldexp(1, w.bytes * 8 - (w.sign ? 1 : 0));
    if (!(about >= least && about < most) && !(w.bytes == 8 && about == most)) return nil;  // it would be another number
    uint64_t v = CFSwapInt64HostToBig(w.sign ? (uint64_t)n.longLongValue : n.unsignedLongLongValue);
    return [NSData dataWithBytes:(uint8_t *)&v + 8 - w.bytes length:(NSUInteger)w.bytes];
  }
  if (is(base, kCMMetadataBaseDataType_Float32) || is(base, kCMMetadataBaseDataType_Float64)) {
    NSNumber *n = item.numberValue;
    if (!n) return nil;
    if (is(base, kCMMetadataBaseDataType_Float32)) putFloat(d, n.doubleValue);
    else putDouble(d, n.doubleValue);
    return d;
  }
  if (is(base, kCMMetadataBaseDataType_PointF32) || is(base, kCMMetadataBaseDataType_DimensionsF32) || is(base, kCMMetadataBaseDataType_RectF32)) {
    double v[4];
    int n;
    if (!numbersOf(value, base, v, &n)) return nil;
    for (int i = 0; i < n; i++) putFloat(d, v[i]);
    return d;
  }
  if (is(base, kCMMetadataBaseDataType_PolygonF32) || is(base, kCMMetadataBaseDataType_PolylineF32)) {
    if (![value isKindOfClass:NSArray.class] || [value count] < (is(base, kCMMetadataBaseDataType_PolygonF32) ? 3 : 2)) return nil;
    for (id one in value) {
      double v[4];
      int n;
      if (!numbersOf(one, (__bridge id)kCMMetadataBaseDataType_PointF32, v, &n)) return nil;
      putFloat(d, v[0]);
      putFloat(d, v[1]);
    }
    return d;
  }
  if (is(base, kCMMetadataBaseDataType_AffineTransformF64) || is(base, kCMMetadataBaseDataType_PerspectiveTransformF64)) {
    double v[9];
    CGAffineTransform t;
    if (holds(value, @encode(CGAffineTransform))) {
      [value getValue:&t size:sizeof t];
      memcpy(v, (double[9]){t.a, t.b, 0, t.c, t.d, 0, t.tx, t.ty, 1}, sizeof v);
    } else if ([value isKindOfClass:NSArray.class] && [value count] == 9) {
      for (int i = 0; i < 9; i++) {
        if (![value[i] isKindOfClass:NSNumber.class]) return nil;
        v[i] = [value[i] doubleValue];
      }
    } else {
      return nil;
    }
    for (int i = 0; i < 9; i++) putDouble(d, v[i]);
    return d;
  }
  if (is(base, kCMMetadataBaseDataType_JSON)) {
    if ([value isKindOfClass:NSString.class]) return [value dataUsingEncoding:NSUTF8StringEncoding];
    return [NSJSONSerialization isValidJSONObject:value] ? [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL] : nil;
  }
  return nil;  // pictures and the like are bytes
}
static id valueOf(const uint8_t *p, size_t n, NSString *type) {
  NSString *base = baseOf(type);
  NSData *raw = [NSData dataWithBytes:p length:n];
  if (!base) return raw;  // UNDOCUMENTED: of a kind that nobody has registered here, as its bytes
  NSStringEncoding text = textOf(base);
  if (text) return [[NSString alloc] initWithData:raw encoding:text] ?: raw;
  Whole w = wholeOf(base);
  if (w.bytes && n == (size_t)w.bytes) {
    uint64_t v = w.sign && p[0] >> 7 ? UINT64_MAX : 0;
    for (size_t i = 0; i < n; i++) v = v << 8 | p[i];
    return w.sign ? @((int64_t)v) : @(v);
  }
  if (is(base, kCMMetadataBaseDataType_Float32) && n == 4) return @((float)floatAt(p));
  if (is(base, kCMMetadataBaseDataType_Float64) && n == 8) return @(doubleAt(p));
  if (is(base, kCMMetadataBaseDataType_PointF32) && n == 8) return CFBridgingRelease(CGPointCreateDictionaryRepresentation(CGPointMake(floatAt(p), floatAt(p + 4))));
  if (is(base, kCMMetadataBaseDataType_DimensionsF32) && n == 8) return CFBridgingRelease(CGSizeCreateDictionaryRepresentation(CGSizeMake(floatAt(p), floatAt(p + 4))));
  if (is(base, kCMMetadataBaseDataType_RectF32) && n == 16)
    return CFBridgingRelease(CGRectCreateDictionaryRepresentation(CGRectMake(floatAt(p), floatAt(p + 4), floatAt(p + 8), floatAt(p + 12))));
  if ((is(base, kCMMetadataBaseDataType_PolygonF32) || is(base, kCMMetadataBaseDataType_PolylineF32)) && n >= 16 && n % 8 == 0) {
    NSMutableArray *all = [NSMutableArray array];
    for (size_t i = 0; i < n; i += 8) [all addObject:CFBridgingRelease(CGPointCreateDictionaryRepresentation(CGPointMake(floatAt(p + i), floatAt(p + i + 4))))];
    return all;
  }
  if ((is(base, kCMMetadataBaseDataType_AffineTransformF64) || is(base, kCMMetadataBaseDataType_PerspectiveTransformF64)) && n == 72) {
    NSMutableArray *all = [NSMutableArray array];
    for (size_t i = 0; i < n; i += 8) [all addObject:@(doubleAt(p + i))];
    return all;
  }
  return raw;
}

// ---- Samples ----
CMFormatDescriptionRef ApxMetadataFormatOf(NSArray<AVMetadataItem *> *items) {
  NSMutableArray *all = [NSMutableArray array];
  for (AVMetadataItem *i in items) {
    if (!i.dataType) [NSException raise:NSInvalidArgumentException format:@"*** -[AVTimedMetadataGroup copyFormatDescription] every item needs a dataType: %@", i];
    if (!i.identifier) continue;
    NSMutableDictionary *d = [@{(__bridge id)kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier : i.identifier,
                                (__bridge id)kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType : i.dataType} mutableCopy];
    if (i.extendedLanguageTag) d[(__bridge id)kCMMetadataFormatDescriptionMetadataSpecificationKey_ExtendedLanguageTag] = i.extendedLanguageTag;
    [all addObject:d];
  }
  CMFormatDescriptionRef f = NULL;
  if (all.count) CMMetadataFormatDescriptionCreateWithMetadataSpecifications(NULL, kCMMetadataFormatType_Boxed, (__bridge CFArrayRef)all, &f);
  return f;
}
static NSArray<NSDictionary *> *keysOf(CMFormatDescriptionRef f) {
  id t = (__bridge id)CMFormatDescriptionGetExtension(f, kCMFormatDescriptionExtensionKey_MetadataKeyTable);
  return [t isKindOfClass:NSArray.class] ? t : @[];
}
#define KEY(entry, name) (entry)[(__bridge id)kCMMetadataFormatDescriptionKey_##name]
static void word(NSMutableData *d, uint32_t v) {
  v = CFSwapInt32HostToBig(v);
  [d appendBytes:&v length:4];
}
NSData *ApxMetadataSample(NSArray<AVMetadataItem *> *items, CMFormatDescriptionRef format) {
  NSMutableData *out = [NSMutableData data];
  NSArray *keys = keysOf(format);
  if (items.count > MOST_ITEMS) return nil;
  for (AVMetadataItem *item in items) {
    NSDictionary *fits = nil;  // one of its language, or else one that says none
    NSString *kind = nil;
    for (NSDictionary *k in keys) {
      NSString *identifier, *type, *tag = KEY(k, LanguageTag);
      ApxMetadataKeyOf(k, &identifier, &type);
      if (![identifier isEqual:item.identifier] || (item.dataType && ![type isEqual:item.dataType])) continue;
      if (tag && ![tag isEqual:item.extendedLanguageTag]) continue;
      if (!fits || tag) fits = k, kind = type;
    }
    NSData *d = fits ? bytesOf(item, kind) : nil;
    if (!d || d.length > MOST_BYTES || out.length > MOST_BYTES) return nil;
    word(out, (uint32_t)d.length + 8);
    word(out, [KEY(fits, LocalID) unsignedIntValue]);
    [out appendData:d];
  }
  if (!out.length) word(out, 8), word(out, 0);  // a sample has bytes; this is the one that says nothing
  return out;
}
NSArray<AVMetadataItem *> *ApxMetadataOfSample(NSData *bytes, CMFormatDescriptionRef format, CMTimeRange range) {
  NSMutableArray *all = [NSMutableArray array];
  const uint8_t *p = bytes.bytes, *end = p + bytes.length;
  while (end - p >= 8 && all.count < MOST_ITEMS) {
    uint32_t size, number;
    memcpy(&size, p, 4);
    memcpy(&number, p + 4, 4);
    size = CFSwapInt32BigToHost(size), number = CFSwapInt32BigToHost(number);
    if (size < 8 || size > (size_t)(end - p)) break;
    NSDictionary *k = number && number != UINT32_MAX ? (__bridge NSDictionary *)CMMetadataFormatDescriptionGetKeyWithLocalID(format, number) : nil;
    if (k) {
      NSString *identifier, *type;
      ApxMetadataKeyOf(k, &identifier, &type);
      AVMutableMetadataItem *item = [AVMutableMetadataItem new];
      item.identifier = identifier;
      item.dataType = type;
      item.extendedLanguageTag = KEY(k, LanguageTag);
      item.value = valueOf(p + 8, size - 8, type);
      item.time = range.start;
      item.duration = range.duration;
      [all addObject:[item copy]];
    }
    p += size;
  }
  return all;
}

// ---- Writing ----
@implementation AVAssetWriterInputMetadataAdaptor {
  CMFormatDescriptionRef _format;
  CMTime _begun, _ends;  // of the group before
}
+ (instancetype)assetWriterInputMetadataAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input { return [[self alloc] initWithAssetWriterInput:input]; }
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input {
  if (![input.mediaType isEqual:AVMediaTypeMetadata])
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInputMetadataAdaptor initWithAssetWriterInput:] the input is not one for metadata"];
  if ((self = [super init])) {
    _assetWriterInput = input;
    _begun = _ends = kCMTimeInvalid;
    if (input.sourceFormatHint) _format = (CMFormatDescriptionRef)CFRetain(input.sourceFormatHint);
  }
  return self;
}
- (void)dealloc {
  if (_format) CFRelease(_format);
}
- (BOOL)_apxPut:(NSData *)d at:(CMTime)time length:(CMTime)length {
  CMSampleTimingInfo when = {.duration = length, .presentationTimeStamp = time, .decodeTimeStamp = kCMTimeInvalid};
  CMSampleBufferRef b = ApxSampleOf(d.bytes, d.length, _format, 1, when, d.length);
  if (!b) return NO;
  BOOL done = [_assetWriterInput appendSampleBuffer:b];
  CFRelease(b);
  return done;
}
// UNDOCUMENTED: what does not fit is refused with NO, and the writer goes on: an item that the description does not have, a value that is not of its
// kind, a group that begins before the last one. Without a description the items of the first group make it.
- (BOOL)appendTimedMetadataGroup:(AVTimedMetadataGroup *)group {
  if (!group) [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetWriterInputMetadataAdaptor appendTimedMetadataGroup:] invalid parameter not satisfying: timedMetadataGroup != nil"];
  CMTimeRange range = group.timeRange;
  if (!CMTIME_IS_NUMERIC(range.start) || (CMTIME_IS_VALID(_begun) && CMTimeCompare(range.start, _begun) <= 0)) return NO;
  if (!_format) _format = ApxMetadataFormatOf(group.items);
  NSData *d = _format ? ApxMetadataSample(group.items, _format) : nil;
  if (!d) return NO;
  // Samples lie one behind the other: where nothing was said there is one without items.
  if (CMTIME_IS_NUMERIC(_ends) && CMTimeCompare(range.start, _ends) > 0 && ![self _apxPut:ApxMetadataSample(@[], _format) at:_ends length:CMTimeSubtract(range.start, _ends)]) return NO;
  BOOL lasts = CMTIME_IS_NUMERIC(range.duration) && range.duration.value > 0;
  if (![self _apxPut:d at:range.start length:lasts ? range.duration : kCMTimeInvalid]) return NO;
  _begun = range.start;
  _ends = lasts ? CMTimeRangeGetEnd(range) : kCMTimeInvalid;
  return YES;
}
@end

// ---- Reading ----
@implementation AVAssetReaderOutputMetadataAdaptor
+ (instancetype)assetReaderOutputMetadataAdaptorWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)output { return [[self alloc] initWithAssetReaderTrackOutput:output]; }
- (instancetype)initWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)output {
  if (![output.mediaType isEqual:AVMediaTypeMetadata])
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderOutputMetadataAdaptor initWithAssetReaderTrackOutput:] the output is not one of metadata"];
  if (![output _apxAdapt])
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVAssetReaderOutputMetadataAdaptor initWithAssetReaderTrackOutput:] the output has an adaptor already, or its reader has begun"];
  if ((self = [super init])) _assetReaderTrackOutput = output;
  return self;
}
- (AVTimedMetadataGroup *)nextTimedMetadataGroup {  // one without items says that there is nothing in its time
  CMSampleBufferRef b = [_assetReaderTrackOutput _apxCopyForAdaptor];
  AVTimedMetadataGroup *g = b ? [[AVTimedMetadataGroup alloc] initWithSampleBuffer:b] : nil;
  if (b) CFRelease(b);
  return g;
}
@end
