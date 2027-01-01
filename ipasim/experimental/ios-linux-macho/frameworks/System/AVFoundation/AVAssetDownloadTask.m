// Downloads of HTTP Live Streams. A task reads the playlists for itself, takes the segments of what was chosen one after the other, and writes a
// folder with playlists of its own over them: AVURLAsset opens its index.m3u8. What was locked stays locked there, with its key beside it.
#import "../../Foundation/Foundation_Private.h"
#import "../../Foundation/net/URLSession_Private.h"
#import "AVPlayer_Private.h"
#import "Stream.h"
#import "Metrics.h"
#include <math.h>
#include "../../../runtime/apx.h"

NSString *const AVAssetDownloadTaskMinimumRequiredMediaBitrateKey = @"AVAssetDownloadTaskMinimumRequiredMediaBitrateKey",
    *const AVAssetDownloadTaskMinimumRequiredPresentationSizeKey = @"AVAssetDownloadTaskMinimumRequiredPresentationSizeKey",
    *const AVAssetDownloadTaskMediaSelectionKey = @"AVAssetDownloadTaskMediaSelectionKey",
    *const AVAssetDownloadTaskMediaSelectionPrefersMultichannelKey = @"AVAssetDownloadTaskMediaSelectionPrefersMultichannelKey",
    *const AVAssetDownloadTaskPrefersHDRKey = @"AVAssetDownloadTaskPrefersHDRKey",
    *const AVAssetDownloadTaskPrefersLosslessAudioKey = @"AVAssetDownloadTaskPrefersLosslessAudioKey";
AVAssetDownloadedAssetEvictionPriority const AVAssetDownloadedAssetEvictionPriorityImportant = @"AVAssetDownloadedAssetEvictionPriorityImportant",
                                             AVAssetDownloadedAssetEvictionPriorityDefault = @"AVAssetDownloadedAssetEvictionPriorityDefault";
static NSString *const INDEX = @"index.m3u8";

// ---- What an app asks for ----
@implementation AVAssetVariantQualifier {
 @package
  NSPredicate *_predicate;  // or
  AVAssetVariant *_variant;
}
+ (instancetype)assetVariantQualifierWithPredicate:(NSPredicate *)predicate {
  AVAssetVariantQualifier *q = [self new];
  q->_predicate = [predicate copy];
  return q;
}
+ (instancetype)assetVariantQualifierWithVariant:(AVAssetVariant *)variant {
  AVAssetVariantQualifier *q = [self new];
  q->_variant = variant;
  return q;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)_apxFits:(AVAssetVariant *)v { return _variant ? _variant == v : [_predicate evaluateWithObject:v]; }
static NSPredicate *compare(double wanted, NSPredicateOperatorType how, double (^of)(AVAssetVariant *)) {
  return [NSPredicate predicateWithBlock:^BOOL(AVAssetVariant *v, NSDictionary *names) {
    double is = [v isKindOfClass:AVAssetVariant.class] ? of(v) : 0;
    if (is <= 0) return NO;  // it does not say it
    switch (how) {
      case NSLessThanPredicateOperatorType: return is < wanted;
      case NSLessThanOrEqualToPredicateOperatorType: return is <= wanted;
      case NSGreaterThanPredicateOperatorType: return is > wanted;
      case NSGreaterThanOrEqualToPredicateOperatorType: return is >= wanted;
      case NSEqualToPredicateOperatorType: return is == wanted;
      case NSNotEqualToPredicateOperatorType: return is != wanted;
      default: return NO;
    }
  }];
}
+ (NSPredicate *)predicateForPresentationWidth:(CGFloat)w operatorType:(NSPredicateOperatorType)how {
  return compare(w, how, ^double(AVAssetVariant *v) { return v.videoAttributes.presentationSize.width; });
}
+ (NSPredicate *)predicateForPresentationHeight:(CGFloat)h operatorType:(NSPredicateOperatorType)how {
  return compare(h, how, ^double(AVAssetVariant *v) { return v.videoAttributes.presentationSize.height; });
}
+ (NSPredicate *)predicateForChannelCount:(NSInteger)n operatorType:(NSPredicateOperatorType)how { return [NSPredicate predicateWithValue:NO]; }
+ (NSPredicate *)predicateForChannelCount:(NSInteger)n mediaSelectionOption:(AVMediaSelectionOption *)o operatorType:(NSPredicateOperatorType)how {
  return [self predicateForChannelCount:n operatorType:how];
}
+ (NSPredicate *)predicateForAudioSampleRate:(double)rate operatorType:(NSPredicateOperatorType)how { return [NSPredicate predicateWithValue:NO]; }
+ (NSPredicate *)predicateForAudioSampleRate:(double)rate mediaSelectionOption:(AVMediaSelectionOption *)o operatorType:(NSPredicateOperatorType)how {
  return [self predicateForAudioSampleRate:rate operatorType:how];
}
+ (NSPredicate *)predicateForBinauralAudio:(BOOL)is { return [NSPredicate predicateWithValue:!is]; }
+ (NSPredicate *)predicateForBinauralAudio:(BOOL)is mediaSelectionOption:(AVMediaSelectionOption *)o { return [self predicateForBinauralAudio:is]; }
+ (NSPredicate *)predicateForImmersiveAudio:(BOOL)is { return [NSPredicate predicateWithValue:!is]; }
+ (NSPredicate *)predicateForImmersiveAudio:(BOOL)is mediaSelectionOption:(AVMediaSelectionOption *)o { return [self predicateForImmersiveAudio:is]; }
+ (NSPredicate *)predicateForDownmixAudio:(BOOL)is { return [NSPredicate predicateWithValue:!is]; }
+ (NSPredicate *)predicateForDownmixAudio:(BOOL)is mediaSelectionOption:(AVMediaSelectionOption *)o { return [self predicateForDownmixAudio:is]; }
@end
@implementation AVAssetDownloadContentConfiguration
- (instancetype)init {
  if ((self = [super init])) {
    _variantQualifiers = @[];
    _mediaSelections = @[];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  AVAssetDownloadContentConfiguration *c = [AVAssetDownloadContentConfiguration new];
  c.variantQualifiers = _variantQualifiers;
  c.mediaSelections = _mediaSelections;
  return c;
}
@end
@interface AVAssetDownloadConfiguration ()
- (instancetype)_initApx;
@end
@implementation AVAssetDownloadConfiguration {
 @package
  AVURLAsset *_asset;
  NSString *_title;
}
+ (instancetype)downloadConfigurationWithAsset:(AVURLAsset *)asset title:(NSString *)title {
  AVAssetDownloadConfiguration *c = [[self alloc] _initApx];
  c->_asset = asset;
  c->_title = [title copy];
  return c;
}
- (instancetype)_initApx {
  if ((self = [super init])) {
    _primaryContentConfiguration = [AVAssetDownloadContentConfiguration new];
    _auxiliaryContentConfigurations = @[];
    _optimizesAuxiliaryContentConfigurations = YES;
  }
  return self;
}
- (void)setDownloadsInterstitialAssets:(BOOL)yes {
  _downloadsInterstitialAssets = yes;
  if (yes) apx_gap("AVFoundation: interstitials beside a downloaded stream (they are not downloaded)");
}
- (void)setInterstitialMediaSelectionCriteria:(NSArray *)criteria forMediaCharacteristic:(AVMediaCharacteristic)c {}
@end

// ---- One playlist of segments on its way to the folder ----
@class ApxDownload;
@interface ApxSaved : NSObject {
 @package
  ApxStream *_stream;
  NSArray<ApxStreamSegment *> *_segments;
  NSUInteger _next;
  NSString *_name;
  NSMutableString *_text;
  NSString *_key, *_map;  // the lines that are in force
}
@end
@implementation ApxSaved
@end

@interface ApxDownload : NSObject {
 @package
  AVURLAsset *_asset;
  NSDictionary *_options;
  AVAssetDownloadConfiguration *_configuration;  // or nil, then the options say it
  NSArray<AVMediaSelection *> *_selections;      // of an aggregate task, or nil
  NSURL *_place;
  __weak NSURLSessionTask *_task;
  ApxTeller *_teller;
  NSArray<AVAssetVariant *> *_taken;  // the variants
  NSMutableArray<NSValue *> *_ranges;
  void (^_variants)(NSArray<AVAssetVariant *> *);
  void (^_resolved)(AVMediaSelection *);
  void (^_loaded)(CMTimeRange, NSArray<NSValue *> *, CMTimeRange, AVMediaSelection *);
  void (^_complete)(AVMediaSelection *);
}
- (NSError *)run;
- (void)stop;
@end
@implementation ApxDownload {
  ApxStream *_stream;
  ApxStreamLoader *_loader;
  NSMutableDictionary<NSString *, NSString *> *_files;  // maps and keys that are there
  NSMutableDictionary<NSNumber *, ApxSaved *> *_done;   // by variant
  NSMapTable<ApxRendition *, NSString *> *_names;       // the playlists of renditions that are there
  NSMutableArray<ApxSaved *> *_all;
  BOOL _stopped, _made;
}
- (void)stop {
  ApxStream *stream;
  ApxStreamLoader *loader;
  @synchronized(self) {
    _stopped = YES;
    stream = _stream;
    loader = _loader;
  }
  [stream cancel];
  [loader cancel];
}
static NSError *cancelled(void) { return ApxMediaError(AVErrorOperationCancelled, @"Operation Cancelled", @"The download was cancelled."); }
static NSError *unfit(void) {
  return ApxMediaError(AVErrorOperationNotSupportedForAsset, @"Cannot Download", @"Only streams that have an end can be downloaded.");
}
static NSString *endingOf(NSURL *url, NSString *other) {
  NSString *e = url.pathExtension.lowercaseString;
  NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789"].invertedSet;
  return e.length && e.length < 6 && [e rangeOfCharacterFromSet:bad].location == NSNotFound ? e : other;
}
- (BOOL)save:(NSData *)data as:(NSString *)name error:(NSError **)error {
  return data && [data writeToURL:[_place URLByAppendingPathComponent:name isDirectory:NO] options:0 error:error];
}
// A map or a key, which many segments share. Returns the name of its file.
- (NSString *)share:(NSURL *)url at:(int64_t)at length:(int64_t)n most:(int64_t)most ending:(NSString *)ending error:(NSError **)error {
  NSString *what = [NSString stringWithFormat:@"%@ %lld %lld", url.absoluteString, (long long)at, (long long)n], *name = _files[what];
  if (name) return name;
  name = [NSString stringWithFormat:@"shared%lu.%@", (unsigned long)_files.count, ending];
  [_loader asks:[ending isEqual:@"key"] ? 'keyy' : 'mapp' for:nil];
  if (![self save:[_loader bytesOf:url at:at length:n most:most error:error] as:name error:error]) return nil;
  return _files[what] = name;
}
- (BOOL)say:(NSURL *)key iv:(NSData *)iv in:(ApxSaved *)p error:(NSError **)error {
  NSString *line = @"#EXT-X-KEY:METHOD=NONE\n";
  if (key) {
    NSString *name = [self share:key at:0 length:0 most:ApxStreamMostKey ending:@"key" error:error];
    if (!name) return NO;
    NSMutableString *hex = [NSMutableString string];
    for (NSUInteger i = 0; i < iv.length; i++) [hex appendFormat:@"%02X", ((const uint8_t *)iv.bytes)[i]];
    line = [NSString stringWithFormat:@"#EXT-X-KEY:METHOD=AES-128,URI=\"%@\",IV=0x%@\n", name, hex];
  }
  if (![line isEqual:p->_key ?: @"#EXT-X-KEY:METHOD=NONE\n"]) [p->_text appendString:line];
  p->_key = line;
  return YES;
}
static NSString *dateText(double since1970) {
  NSISO8601DateFormatter *f = [NSISO8601DateFormatter new];
  f.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
  return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:since1970]];
}
- (BOOL)add:(ApxStreamSegment *)s to:(ApxSaved *)p error:(NSError **)error {
  ApxStreamSegment *before = p->_next ? p->_segments[p->_next - 1] : nil;
  NSUInteger number = p->_next++;
  if (before && before->_turn != s->_turn) [p->_text appendString:@"#EXT-X-DISCONTINUITY\n"];
  if (s->_missing) {
    [p->_text appendFormat:@"#EXT-X-GAP\n#EXTINF:%.6f,\nmissing\n", s->_seconds];
    return YES;
  }
  if (s->_map) {
    NSString *name = [self share:s->_map at:s->_mapAt length:s->_mapLength most:ApxStreamMostMap ending:endingOf(s->_map, @"mp4") error:error];
    NSString *line = [NSString stringWithFormat:@"#EXT-X-MAP:URI=\"%@\"\n", name];
    if (!name) return NO;
    if (![line isEqual:p->_map]) {
      if (![self say:s->_mapKey iv:s->_mapIV in:p error:error]) return NO;
      [p->_text appendString:line];
      p->_map = line;
    }
  }
  if (![self say:s->_key iv:s->_iv in:p error:error]) return NO;
  NSString *name = [NSString stringWithFormat:@"%@-%lu.%@", p->_name, (unsigned long)number, endingOf(s->_url, @"ts")];
  [_loader asks:'segm' for:s];
  if (![self save:[_loader bytesOf:s->_url at:s->_at length:s->_length most:ApxStreamMostSegment error:error] as:name error:error]) return NO;
  if (!isnan(s->_date)) [p->_text appendFormat:@"#EXT-X-PROGRAM-DATE-TIME:%@\n", dateText(s->_date)];
  [p->_text appendFormat:@"#EXTINF:%.6f,\n%@\n", s->_seconds, name];
  return YES;
}
// What the author says of times in the film goes along, with places that do not depend on where the playlist lies.
static NSString *rangesOf(ApxStream *stream) {
  NSMutableString *out = [NSMutableString string];
  for (ApxStreamDates *d in stream.dates) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *name in [d->_says.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
      id value = d->_says[name];
      if ([@[ @"X-ASSET-URI", @"X-ASSET-LIST" ] containsObject:name] && [value isKindOfClass:NSString.class])
        value = [NSURL URLWithString:value relativeToURL:stream->_url].absoluteString ?: value;
      if ([value isKindOfClass:NSData.class]) {
        NSMutableString *hex = [NSMutableString stringWithString:@"0x"];
        for (NSUInteger i = 0; i < [value length]; i++) [hex appendFormat:@"%02X", ((const uint8_t *)[value bytes])[i]];
        value = hex;
      } else if ([value isKindOfClass:NSString.class]) {
        value = [NSString stringWithFormat:[name isEqual:@"END-ON-NEXT"] ? @"%@" : @"\"%@\"", value];
      }
      [parts addObject:[NSString stringWithFormat:@"%@=%@", name, value]];
    }
    [out appendFormat:@"#EXT-X-DATERANGE:%@\n", [parts componentsJoinedByString:@","]];
  }
  return out;
}
- (ApxSaved *)begin:(ApxStream *)stream {
  ApxSaved *p = [ApxSaved new];
  p->_stream = stream;
  p->_segments = stream.segments;
  p->_name = [NSString stringWithFormat:@"part%lu", (unsigned long)_all.count];
  double longest = stream->_target;
  for (ApxStreamSegment *s in p->_segments) longest = MAX(longest, s->_seconds);
  p->_text = [NSMutableString stringWithFormat:@"#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-TARGETDURATION:%lld\n#EXT-X-PLAYLIST-TYPE:VOD\n", (long long)ceil(longest)];
  if (stream.begin > stream.from) [p->_text appendFormat:@"#EXT-X-START:TIME-OFFSET=%.6f\n", stream.begin - stream.from];
  [p->_text appendString:rangesOf(stream)];
  [_all addObject:p];
  return p;
}
- (NSError *)pause {  // nil: go on
  NSURLSessionTask *t = _task;
  while (t.state == NSURLSessionTaskStateSuspended && !t._apxWasCancelled) [NSThread sleepForTimeInterval:0.05];
  return !t || t._apxWasCancelled || _stopped ? cancelled() : nil;
}

// ---- What to take ----
static double areaOf(const ApxVariant *v) { return (double)v->width * v->height; }
- (int)choose:(NSArray<AVAssetVariantQualifier *> *)qualifiers {  // of _stream's variants
  const ApxPlaylist *m = _stream.master;
  double peak = [_options[AVAssetDownloadTaskMinimumRequiredMediaBitrateKey] doubleValue];
  CGSize size = CGSizeZero;
  NSValue *given = _options[AVAssetDownloadTaskMinimumRequiredPresentationSizeKey];
  if ([given isKindOfClass:NSValue.class] && !strcmp(given.objCType, @encode(CGSize))) [given getValue:&size];
  NSArray *own = _asset.variants;
  int best = -1, bestClass = 0;
  for (int i = 0; i < m->variantCount; i++) {
    const ApxVariant *v = m->variants + i, *b = best < 0 ? NULL : m->variants + best;
    // First what an app's qualifiers or limits let in, then what is played here at all.
    BOOL fits = !qualifiers.count && peak <= v->peak && size.width <= v->width && size.height <= v->height;
    for (AVAssetVariantQualifier *q in qualifiers) fits |= (NSUInteger)i < own.count && [q _apxFits:own[(NSUInteger)i]];
    int class = [_stream plays:i] ? fits ? 3 : 2 : fits ? 1 : 0;
    double more = !b ? 1 : areaOf(v) != areaOf(b) ? areaOf(v) - areaOf(b) : v->peak - b->peak;
    if (!qualifiers.count && class == 3 && (peak > 0 || size.width > 0 || size.height > 0)) more = -more;  // the least that is enough
    if (!b || class > bestClass || (class == bestClass && more > 0)) {
      best = i;
      bestClass = class;
    }
  }
  return best;
}
- (NSArray<ApxRendition *> *)renditions:(NSArray<AVMediaSelection *> *)selections {  // nil: all. Of the variant that is open
  NSMutableArray *all = [NSMutableArray array];
  for (NSNumber *kind in @[ @(0u + 'soun'), @(0u + 'sbtl'), @(0u + 'clcp') ]) {
    NSArray<ApxRendition *> *own = [_stream renditionsOf:kind.unsignedIntValue];
    if (!selections || kind.unsignedIntValue == 'clcp') {
      [all addObjectsFromArray:own];
      continue;
    }
    BOOL sound = kind.unsignedIntValue == 'soun';
    AVMediaSelectionGroup *group = [_asset mediaSelectionGroupForMediaCharacteristic:sound ? AVMediaCharacteristicAudible : AVMediaCharacteristicLegible];
    for (AVMediaSelection *s in selections) {
      ApxRendition *wanted = [s selectedMediaOptionInMediaSelectionGroup:group]._apxRendition, *found = nil;
      for (ApxRendition *r in own)
        if (wanted && r->_kind == wanted->_kind && (r->_name == wanted->_name || [r->_name isEqual:wanted->_name]) &&
            (r->_language == wanted->_language || [r->_language isEqual:wanted->_language])) { found = r; break; }
      if (!found && sound) {  // another variant's sounds, or none was chosen: what is played when nobody chooses
        for (ApxRendition *r in own) if (r->_preferred) { found = r; break; }
        found = found ?: own.firstObject;
      }
      if (found && ![all containsObject:found]) [all addObject:found];
    }
  }
  return all;
}
// The variant that is open and these renditions side by side, so that what is reported as loaded can be played.
- (NSError *)take:(NSArray<ApxRendition *> *)renditions for:(AVMediaSelection *)selection {
  NSError *error = nil;
  NSNumber *variant = @(_stream.variant);
  ApxSaved *main = _done[variant];
  BOOL fresh = !main;
  if (fresh) main = _done[variant] = [self begin:_stream];
  NSMutableArray<ApxSaved *> *beside = [NSMutableArray array];
  for (ApxRendition *r in renditions) {
    if (!r->_stream || [_names objectForKey:r]) continue;
    if (!r->_stream.ready || !r->_stream.ended || r->_stream->_locked) return ApxMediaError(AVErrorFileFailedToParse, @"Cannot Download", @"A part of the stream cannot be read.");
    ApxSaved *p = [self begin:r->_stream];
    [_names setObject:[p->_name stringByAppendingString:@".m3u8"] forKey:r];
    [beside addObject:p];
  }
  if (!fresh && !beside.count) return nil;
  NSProgress *progress = _task.progress;
  int64_t more = fresh ? (int64_t)main->_segments.count : 0;
  for (ApxSaved *p in beside) more += (int64_t)p->_segments.count;
  progress.totalUnitCount = MAX(0, progress.totalUnitCount) + more;
  double from = _stream.from;
  CMTimeRange expected = CMTimeRangeMake(kCMTimeZero, CMTimeMakeWithSeconds(_stream.until - from, 90000));
  for (ApxStreamSegment *s in main->_segments) @autoreleasepool {
    if ((error = [self pause])) return error;
    if (fresh) {
      if (![self add:s to:main error:&error]) return error ?: unfit();
      progress.completedUnitCount++;
    }
    BOOL last = s == main->_segments.lastObject;
    for (ApxSaved *p in beside)
      while (p->_next < p->_segments.count && (last || p->_segments[p->_next]->_start < s->_start + s->_seconds)) {
        if ((error = [self pause])) return error;
        if (![self add:p->_segments[p->_next] to:p error:&error]) return error ?: unfit();
        progress.completedUnitCount++;
      }
    CMTime end = CMTimeMakeWithSeconds(s->_start + s->_seconds - from, 90000);
    NSArray *ranges = @[ [NSValue valueWithCMTimeRange:CMTimeRangeMake(kCMTimeZero, end)] ];
    @synchronized(self) { [_ranges setArray:ranges]; }
    _loaded(CMTimeRangeFromTimeToTime(CMTimeMakeWithSeconds(s->_start - from, 90000), end), ranges, expected, selection);
  }
  for (ApxSaved *p in fresh ? [beside arrayByAddingObject:main] : beside) {
    [p->_text appendString:@"#EXT-X-ENDLIST\n"];
    NSString *name = _stream.master ? [p->_name stringByAppendingString:@".m3u8"] : INDEX;
    if (![self save:[p->_text dataUsingEncoding:NSUTF8StringEncoding] as:name error:&error]) return error;
  }
  return nil;
}
static void quote(NSMutableString *line, const char *name, NSString *value) { if (value.length) [line appendFormat:@",%s=\"%@\"", name, value]; }
- (BOOL)writeMaster:(NSError **)error {
  const ApxPlaylist *m = _stream.master;
  if (!m) return YES;
  NSMutableString *out = [NSMutableString stringWithString:@"#EXTM3U\n#EXT-X-VERSION:6\n"];
  for (ApxRendition *r in _stream.renditions) {
    NSString *name = [_names objectForKey:r];
    if (r->_stream ? !name : r->_kind == 'clcp') continue;  // captions within the pictures: what names their channel is not kept
    NSMutableString *line = [NSMutableString stringWithFormat:@"#EXT-X-MEDIA:TYPE=%@", r->_kind == 'soun' ? @"AUDIO" : @"SUBTITLES"];
    quote(line, "GROUP-ID", r->_group);
    quote(line, "NAME", r->_name);
    quote(line, "LANGUAGE", r->_language);
    quote(line, "CHARACTERISTICS", [r->_characteristics componentsJoinedByString:@","]);
    [line appendFormat:@",DEFAULT=%@,AUTOSELECT=%@", r->_preferred ? @"YES" : @"NO", r->_automatic ? @"YES" : @"NO"];
    if (r->_forced) [line appendString:@",FORCED=YES"];
    quote(line, "URI", name);
    [out appendFormat:@"%@\n", line];
  }
  NSArray *(^groups)(uint32_t) = ^(uint32_t kind) {
    NSMutableArray *all = [NSMutableArray array];
    for (ApxRendition *r in self->_stream.renditions) if (r->_kind == kind && (!r->_stream || [self->_names objectForKey:r])) [all addObject:r->_group];
    return all;
  };
  for (ApxSaved *p in _all) {
    NSNumber *number = [_done allKeysForObject:p].firstObject;
    if (!number) continue;
    const ApxVariant *v = m->variants + number.intValue;
    [out appendFormat:@"#EXT-X-STREAM-INF:BANDWIDTH=%lld", (long long)MAX(1, v->peak)];
    if (v->average > 0) [out appendFormat:@",AVERAGE-BANDWIDTH=%lld", (long long)v->average];
    if (v->width) [out appendFormat:@",RESOLUTION=%dx%d", v->width, v->height];
    if (v->rate > 0) [out appendFormat:@",FRAME-RATE=%.3f", v->rate];
    if (v->codecs) quote(out, "CODECS", @(v->codecs));
    if (v->audio && [groups('soun') containsObject:@(v->audio)]) quote(out, "AUDIO", @(v->audio));
    if (v->subtitles && [groups('sbtl') containsObject:@(v->subtitles)]) quote(out, "SUBTITLES", @(v->subtitles));
    [out appendFormat:@"\n%@.m3u8\n", p->_name];
  }
  return [self save:[out dataUsingEncoding:NSUTF8StringEncoding] as:INDEX error:error];
}
- (NSError *)load {
  if (![_asset _apxWait]) return _asset->_error ?: unfit();
  if (!_asset._apxStream || _asset.URL.isFileURL) return unfit();  // UNDOCUMENTED: what a film that is no stream says
  ApxStream *stream = [_asset _apxStreamForDownload];
  ApxTeller *teller = _teller;
  stream->_hears = ^(ApxRequest *r) { if (r->_error.code != NSURLErrorCancelled) [teller request:r fatal:r->_error != nil]; };
  @synchronized(self) { _stream = stream; }
  NSError *error = [self pause];
  if (error) return error;
  if (!stream.ready) return ApxMediaError(AVErrorFileFailedToParse, @"Cannot Download", @"The stream cannot be read.");
  NSArray<AVAssetDownloadContentConfiguration *> *contents = @[];
  NSArray<AVMediaSelection *> *selections = _selections;
  AVMediaSelection *one = _options[AVAssetDownloadTaskMediaSelectionKey];
  if ([one isKindOfClass:AVMediaSelection.class]) selections = @[ one ];
  if (_configuration) {
    contents = [@[ _configuration.primaryContentConfiguration ] arrayByAddingObjectsFromArray:_configuration.auxiliaryContentConfigurations];
    selections = contents[0].mediaSelections.count ? contents[0].mediaSelections : @[ _asset.preferredMediaSelection ];
  }
  // Which variants, as the task says it before the first byte of them.
  NSMutableArray<NSNumber *> *numbers = [NSMutableArray array];
  NSMutableArray<AVAssetVariant *> *variants = [NSMutableArray array];
  for (NSUInteger i = 0; stream.master && i < MAX(1u, contents.count); i++) {
    int n = [self choose:i < contents.count ? contents[i].variantQualifiers : nil];
    // What an auxiliary configuration says nothing of is as the first one has it.
    if (i && !contents[i].variantQualifiers.count) n = numbers[0].intValue;
    [numbers addObject:@(n)];
    if ((NSUInteger)n < _asset.variants.count && ![variants containsObject:_asset.variants[(NSUInteger)n]]) [variants addObject:_asset.variants[(NSUInteger)n]];
  }
  if (numbers.count && numbers[0].intValue != stream.variant && (error = [stream takeVariant:numbers[0].intValue afresh:YES])) return error;
  if (stream->_locked) return ApxMediaError(AVErrorContentIsProtected, @"Cannot Download", @"This content is protected.");
  if (!stream.ended) return unfit();
  _taken = variants;
  if (variants.count) _variants(variants);
  _resolved(selections.firstObject ?: _asset.preferredMediaSelection);

  NSFileManager *files = NSFileManager.defaultManager;
  // Only a folder that this download has made may go with it.
  [files createDirectoryAtPath:_place.path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
  if (![files createDirectoryAtPath:_place.path withIntermediateDirectories:NO attributes:nil error:&error]) return error;
  _made = YES;
  ApxStreamLoader *loader = [[ApxStreamLoader alloc] initWithStream:stream asset:_asset];
  @synchronized(self) { _loader = loader; }
  _files = [NSMutableDictionary dictionary];
  _done = [NSMutableDictionary dictionary];
  _names = [NSMapTable strongToStrongObjectsMapTable];
  _all = [NSMutableArray array];
  if (_selections) {
    for (AVMediaSelection *s in selections) {
      if ((error = [self take:[self renditions:@[ s ]] for:s])) return error;
      _complete(s);
    }
  } else if ((error = [self take:[self renditions:selections] for:nil])) {
    return error;
  }
  for (NSUInteger i = 1; i < contents.count; i++) {
    if (numbers.count && numbers[i].intValue != stream.variant && (error = [stream takeVariant:numbers[i].intValue afresh:YES])) return error;
    if (stream->_locked) return ApxMediaError(AVErrorContentIsProtected, @"Cannot Download", @"This content is protected.");
    if (!stream.ended) return unfit();
    NSArray *its = contents[i].mediaSelections.count ? contents[i].mediaSelections : @[ _asset.preferredMediaSelection ];
    if ((error = [self take:[self renditions:its] for:nil])) return error;
  }
  return [self writeMaster:&error] ? [self pause] : error ?: unfit();
}
- (NSError *)run {
  NSError *error;
  @try {
    error = [self load];
  } @catch (NSException *e) {
    error = ApxMediaRaised(e);
  }
  [_loader cancel];
  if (!error && !_task._apxCommits) error = cancelled();
  if (error && _made) [NSFileManager.defaultManager removeItemAtURL:_place error:NULL];
  return error;
}
@end

// ---- The tasks ----
// As the documentation of an event says of it, a download that has no error has none that it did not recover from.
static NSError *runs(ApxDownload *d) {
  double begun = apx_now();
  NSError *error = [d run];
  ApxTeller *t = d->_teller;
  NSMutableDictionary *says = [NSMutableDictionary dictionary];
  if (error) says[@"errorEvent"] = [t error:error recovered:NO];
  @synchronized(t) {
    says[@"recoverableErrorCount"] = @(t->_mended);
    says[@"mediaResourceRequestCount"] = @(t->_requests);
    says[@"bytesDownloadedCount"] = @((NSInteger)t->_bytes);
  }
  says[@"downloadDuration"] = @(apx_now() - begun);
  says[@"variants"] = d->_taken ?: @[];
  [t tell:AVMetricDownloadSummaryEvent.class at:nil says:says];
  return error;
}
@interface AVAssetDownloadTask () {
 @package
  ApxDownload *_download;
}
@end
@implementation AVAssetDownloadTask  // one that no session has made has no _download
- (AVURLAsset *)URLAsset { return _download ? _download->_asset : nil; }
- (ApxTeller *)_apxTeller { return _download ? _download->_teller : nil; }
- (NSURL *)destinationURL { return _download ? _download->_place : nil; }
- (NSDictionary *)options { return _download ? _download->_options : nil; }
- (NSArray *)loadedTimeRanges {
  ApxDownload *d = _download;
  if (!d) return @[];
  @synchronized(d) { return [d->_ranges copy]; }
}
- (void)cancel {
  [super cancel];
  [_download stop];
}
- (void)_apxRun {
  if (![self _apxBegins]) return;
  ApxDownload *d = _download;
  if (!d) return [self _apxFinish:unfit()];
  NSURLSession *session = _session;
  id told = [self _apxDelegateFor:@selector(URLSession:assetDownloadTask:willDownloadToURL:)];
  if (told) [session _apxEnqueue:^{ [told URLSession:session assetDownloadTask:self willDownloadToURL:d->_place]; }];
  d->_variants = ^(NSArray *all) {
    id to = [self _apxDelegateFor:@selector(URLSession:assetDownloadTask:willDownloadVariants:)];
    if (to) [session _apxEnqueue:^{ [to URLSession:session assetDownloadTask:self willDownloadVariants:all]; }];
  };
  d->_resolved = ^(AVMediaSelection *s) {
    id to = [self _apxDelegateFor:@selector(URLSession:assetDownloadTask:didResolveMediaSelection:)];
    if (to) [session _apxEnqueue:^{ [to URLSession:session assetDownloadTask:self didResolveMediaSelection:s]; }];
  };
  d->_loaded = ^(CMTimeRange range, NSArray *all, CMTimeRange expected, AVMediaSelection *s) {
    id to = [self _apxDelegateFor:@selector(URLSession:assetDownloadTask:didLoadTimeRange:totalTimeRangesLoaded:timeRangeExpectedToLoad:)];
    if (to)
      [session _apxEnqueue:^{
        [to URLSession:session assetDownloadTask:self didLoadTimeRange:range totalTimeRangesLoaded:all timeRangeExpectedToLoad:expected];
      }];
  };
  NSError *error = runs(d);
  d->_variants = nil;
  d->_resolved = nil;
  d->_loaded = nil;
  id done = error ? nil : [self _apxDelegateFor:@selector(URLSession:assetDownloadTask:didFinishDownloadingToURL:)];
  if (done) [session _apxEnqueue:^{ [done URLSession:session assetDownloadTask:self didFinishDownloadingToURL:d->_place]; }];
  [self _apxFinish:error];
}
@end
@interface AVAggregateAssetDownloadTask () {
 @package
  ApxDownload *_download;
}
@end
@implementation AVAggregateAssetDownloadTask
- (AVURLAsset *)URLAsset { return _download ? _download->_asset : nil; }
- (ApxTeller *)_apxTeller { return _download ? _download->_teller : nil; }
- (void)cancel {
  [super cancel];
  [_download stop];
}
- (void)_apxRun {
  if (![self _apxBegins]) return;
  ApxDownload *d = _download;
  if (!d) return [self _apxFinish:unfit()];
  NSURLSession *session = _session;
  id told = [self _apxDelegateFor:@selector(URLSession:aggregateAssetDownloadTask:willDownloadToURL:)];
  if (told) [session _apxEnqueue:^{ [told URLSession:session aggregateAssetDownloadTask:self willDownloadToURL:d->_place]; }];
  d->_variants = ^(NSArray *all) {};
  d->_resolved = ^(AVMediaSelection *s) {};
  d->_loaded = ^(CMTimeRange range, NSArray *all, CMTimeRange expected, AVMediaSelection *s) {
    id to = [self _apxDelegateFor:@selector(URLSession:aggregateAssetDownloadTask:didLoadTimeRange:totalTimeRangesLoaded:timeRangeExpectedToLoad:forMediaSelection:)];
    if (to)
      [session _apxEnqueue:^{
        [to URLSession:session aggregateAssetDownloadTask:self didLoadTimeRange:range totalTimeRangesLoaded:all timeRangeExpectedToLoad:expected forMediaSelection:s];
      }];
  };
  d->_complete = ^(AVMediaSelection *s) {
    id to = [self _apxDelegateFor:@selector(URLSession:aggregateAssetDownloadTask:didCompleteForMediaSelection:)];
    if (to) [session _apxEnqueue:^{ [to URLSession:session aggregateAssetDownloadTask:self didCompleteForMediaSelection:s]; }];
  };
  NSError *error = runs(d);
  d->_variants = nil;
  d->_resolved = d->_complete = nil;
  d->_loaded = nil;
  [self _apxFinish:error];
}
@end

@implementation AVAssetDownloadURLSession
+ (AVAssetDownloadURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration
                                  assetDownloadDelegate:(id<AVAssetDownloadDelegate>)delegate
                                          delegateQueue:(NSOperationQueue *)delegateQueue {
  return (AVAssetDownloadURLSession *)[self sessionWithConfiguration:configuration delegate:delegate delegateQueue:delegateQueue];
}
// UNDOCUMENTED: where downloads lie. Apps keep the path below their home folder, so the URL has that as its relative part.
static NSURL *placeFor(NSString *title) {
  NSMutableCharacterSet *fine = [NSMutableCharacterSet alphanumericCharacterSet];
  [fine addCharactersInString:@" -_"];
  NSString *name = [[title componentsSeparatedByCharactersInSet:fine.invertedSet] componentsJoinedByString:@"_"];
  if (name.length > 40) name = [name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:40].location];
  NSString *path = [NSString stringWithFormat:@"Library/Media Downloads/%@-%@.movpkg", name.length ? name : @"Stream", [NSUUID.UUID.UUIDString substringToIndex:8]];
  return [NSURL fileURLWithPath:path isDirectory:YES relativeToURL:[NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES]];
}
- (id)_apxDownload:(Class)cls asset:(AVURLAsset *)asset place:(NSURL *)place options:(NSDictionary *)options {
  if (!asset) APXRaise(NSInvalidArgumentException, @"A download needs an asset");
  ApxDownload *d = [ApxDownload new];
  d->_asset = asset;
  d->_place = place;
  d->_options = [options copy];
  d->_ranges = [NSMutableArray array];
  for (NSString *key in @[ AVAssetDownloadTaskMediaSelectionPrefersMultichannelKey, AVAssetDownloadTaskPrefersHDRKey, AVAssetDownloadTaskPrefersLosslessAudioKey ])
    if (options[key]) apx_gap("AVFoundation: what kind of sound or pictures a download prefers (every sound is taken, or the one that was chosen)");
  NSURLSessionTask *t;
  @try {
    t = [self _apxTask:cls request:[NSURLRequest requestWithURL:asset.URL] handler:nil];
  } @catch (NSException *e) {
    return nil;  // the session is over
  }
  d->_task = t;
  d->_teller = [[ApxTeller alloc] initFor:(id)t];
  if ([t isKindOfClass:AVAssetDownloadTask.class]) ((AVAssetDownloadTask *)t)->_download = d;
  else ((AVAggregateAssetDownloadTask *)t)->_download = d;
  return t;
}
- (AVAssetDownloadTask *)assetDownloadTaskWithConfiguration:(AVAssetDownloadConfiguration *)c {
  if (!c) APXRaise(NSInvalidArgumentException, @"A download needs a configuration");
  AVAssetDownloadTask *t = [self _apxDownload:AVAssetDownloadTask.class asset:c->_asset place:placeFor(c->_title) options:nil];
  if (t) t->_download->_configuration = c;
  return t;
}
- (AVAssetDownloadTask *)assetDownloadTaskWithURLAsset:(AVURLAsset *)asset assetTitle:(NSString *)title assetArtworkData:(NSData *)art options:(NSDictionary *)options {
  return [self _apxDownload:AVAssetDownloadTask.class asset:asset place:placeFor(title) options:options];
}
- (AVAssetDownloadTask *)assetDownloadTaskWithURLAsset:(AVURLAsset *)asset destinationURL:(NSURL *)place options:(NSDictionary *)options {
  if (!place.isFileURL || [NSFileManager.defaultManager fileExistsAtPath:place.path]) return nil;  // a failed one takes its folder away: never somebody's
  return [self _apxDownload:AVAssetDownloadTask.class asset:asset place:place options:options];
}
- (AVAggregateAssetDownloadTask *)aggregateAssetDownloadTaskWithURLAsset:(AVURLAsset *)asset
                                                         mediaSelections:(NSArray<AVMediaSelection *> *)selections
                                                              assetTitle:(NSString *)title
                                                        assetArtworkData:(NSData *)art
                                                                 options:(NSDictionary *)options {
  AVAggregateAssetDownloadTask *t = [self _apxDownload:AVAggregateAssetDownloadTask.class asset:asset place:placeFor(title) options:options];
  if (t) t->_download->_selections = selections.count ? [selections copy] : @[ asset.preferredMediaSelection ];
  return t;
}
@end

// ---- What is there afterwards ----
@implementation AVAssetCache {
 @package
  NSURL *_index;
}
- (BOOL)isPlayableOffline { return [NSFileManager.defaultManager fileExistsAtPath:_index.path]; }
- (NSArray *)mediaSelectionOptionsInMediaSelectionGroup:(AVMediaSelectionGroup *)group { return self.playableOffline ? group.options : @[]; }
@end
@implementation AVURLAsset (AVURLAssetCache)
NSURL *ApxIndexOfDownload(NSURL *folder) {  // nil: it is none
  if (!folder.isFileURL) return nil;
  NSURL *index = [folder URLByAppendingPathComponent:INDEX isDirectory:NO];
  return [folder.pathExtension isEqual:@"movpkg"] || [NSFileManager.defaultManager fileExistsAtPath:index.path] ? index : nil;
}
- (AVAssetCache *)assetCache {
  NSURL *index = ApxIndexOfDownload(self.URL);
  if (!index) return nil;
  AVAssetCache *c = [AVAssetCache alloc];
  c->_index = index;
  return c;
}
@end

@implementation AVAssetDownloadStorageManagementPolicy {
 @package
  AVAssetDownloadedAssetEvictionPriority _priority;
  NSDate *_expirationDate;
}
- (instancetype)init {
  if ((self = [super init])) {
    _priority = AVAssetDownloadedAssetEvictionPriorityDefault;
    _expirationDate = NSDate.distantFuture;
  }
  return self;
}
- (NSString *)priority { return _priority; }
- (NSDate *)expirationDate { return _expirationDate; }
- (id)_apxAs:(Class)kind {
  AVAssetDownloadStorageManagementPolicy *p = [kind new];
  p->_priority = _priority;
  p->_expirationDate = _expirationDate;
  return p;
}
- (id)copyWithZone:(NSZone *)zone { return [self _apxAs:AVAssetDownloadStorageManagementPolicy.class]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxAs:AVMutableAssetDownloadStorageManagementPolicy.class]; }
@end
@implementation AVMutableAssetDownloadStorageManagementPolicy
@dynamic priority, expirationDate;
- (void)setPriority:(NSString *)priority { _priority = [priority copy]; }
- (void)setExpirationDate:(NSDate *)date { _expirationDate = [date copy]; }
@end
@implementation AVAssetDownloadStorageManager
+ (AVAssetDownloadStorageManager *)sharedDownloadStorageManager {
  static AVAssetDownloadStorageManager *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [self new]; });
  return one;
}
static NSURL *policyOf(NSURL *folder) { return [folder URLByAppendingPathComponent:@"policy.plist" isDirectory:NO]; }
- (void)setStorageManagementPolicy:(AVAssetDownloadStorageManagementPolicy *)policy forURL:(NSURL *)folder {
  if (!policy || !ApxIndexOfDownload(folder)) return;
  NSDictionary *all = @{@"priority" : policy.priority ?: @"", @"expires" : policy.expirationDate ?: NSDate.distantFuture};
  [[NSPropertyListSerialization dataWithPropertyList:all format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL] writeToURL:policyOf(folder) atomically:YES];
}
- (AVAssetDownloadStorageManagementPolicy *)storageManagementPolicyForURL:(NSURL *)folder {
  NSData *data = ApxIndexOfDownload(folder) ? [NSData dataWithContentsOfURL:policyOf(folder)] : nil;
  NSDictionary *all = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
  if (![all isKindOfClass:NSDictionary.class] || ![all[@"priority"] isKindOfClass:NSString.class] || ![all[@"expires"] isKindOfClass:NSDate.class]) return nil;
  AVMutableAssetDownloadStorageManagementPolicy *p = [AVMutableAssetDownloadStorageManagementPolicy new];
  p.priority = all[@"priority"];
  p.expirationDate = all[@"expires"];
  return [p copy];
}
@end
