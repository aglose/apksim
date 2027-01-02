// AVMetricEvent and its kinds, the stream that brings them to an app, and the logs of an item, which count the same requests.
#import "Metrics.h"
#import "AVPlayer_Private.h"
#import "Stream.h"
#include "../../../runtime/apx.h"

// ---- Events ----
@interface AVMetricEvent () {
 @package
  NSDictionary<NSString *, id> *_says;  // all but the first three
}
@end
@implementation AVMetricEvent
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_initApxAt:(NSDate *)date time:(CMTime)time session:(NSString *)session says:(NSDictionary *)says __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _date = date;
    _mediaTime = time;
    _sessionID = session;
    _says = [says copy] ?: @{};
  }
  return self;
}
// UNDOCUMENTED: what of an event is archived. Variants, renditions, keys and the measurements of a connection are not.
static BOOL kept(id v) {
  if ([v isKindOfClass:NSArray.class]) {
    for (id one in v) if (!kept(one)) return NO;
    return YES;
  }
  for (Class c in @[ NSString.class, NSNumber.class, NSValue.class, NSURL.class, NSDate.class, NSError.class, AVMetricEvent.class ]) if ([v isKindOfClass:c]) return YES;
  return NO;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_date forKey:@"date"];
  [c encodeObject:_sessionID forKey:@"session"];
  [c encodeInt64:_mediaTime.value forKey:@"time"];
  [c encodeInt32:_mediaTime.timescale forKey:@"scale"];
  [c encodeInt32:(int32_t)_mediaTime.flags forKey:@"flags"];
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *name in _says) if (kept(_says[name])) all[name] = _says[name];
  if (all[@"loadedTimeRanges"]) {  // archives take no such structures
    NSMutableArray *ranges = [NSMutableArray array];
    for (NSValue *v in all[@"loadedTimeRanges"]) {
      CMTimeRange r = v.CMTimeRangeValue;
      [ranges addObject:@[ CFBridgingRelease(CMTimeCopyAsDictionary(r.start, NULL)), CFBridgingRelease(CMTimeCopyAsDictionary(r.duration, NULL)) ]];
    }
    all[@"loadedTimeRanges"] = ranges;
  }
  [c encodeObject:all forKey:@"says"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *classes = [NSSet setWithObjects:NSDictionary.class, NSArray.class, NSString.class, NSNumber.class, NSValue.class, NSURL.class, NSDate.class, NSError.class, AVMetricEvent.class,
                    AVMetricErrorEvent.class, AVMetricMediaResourceRequestEvent.class, AVMetricHLSPlaylistRequestEvent.class, AVMetricHLSMediaSegmentRequestEvent.class, AVMetricContentKeyRequestEvent.class, nil];
  CMTime t = {[c decodeInt64ForKey:@"time"], [c decodeInt32ForKey:@"scale"], (CMTimeFlags)[c decodeInt32ForKey:@"flags"], 0};
  NSDictionary *says = [c decodeObjectOfClasses:classes forKey:@"says"];
  if (![says isKindOfClass:NSDictionary.class]) says = nil;
  if (says[@"loadedTimeRanges"]) {
    NSMutableDictionary *all = [says mutableCopy];
    NSMutableArray *ranges = [NSMutableArray array];
    if ([says[@"loadedTimeRanges"] isKindOfClass:NSArray.class])
      for (NSArray *one in says[@"loadedTimeRanges"])
        if ([one isKindOfClass:NSArray.class] && one.count == 2 && [one[0] isKindOfClass:NSDictionary.class] && [one[1] isKindOfClass:NSDictionary.class])
          [ranges addObject:[NSValue valueWithCMTimeRange:CMTimeRangeMake(CMTimeMakeFromDictionary((__bridge CFDictionaryRef)one[0]), CMTimeMakeFromDictionary((__bridge CFDictionaryRef)one[1]))]];
    all[@"loadedTimeRanges"] = ranges;
    says = all;
  }
  return [self _initApxAt:[c decodeObjectOfClass:NSDate.class forKey:@"date"] ?: [NSDate date] time:t session:[c decodeObjectOfClass:NSString.class forKey:@"session"]
                     says:says];
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p, %@ at %g, %@>", self.class, self, _date, CMTimeGetSeconds(_mediaTime), _says]; }
@end
#define OBJ(type, name) - (type)name { return _says[@#name]; }
#define NUM(type, name, how) - (type)name { return [_says[@#name] how]; }
@implementation AVMetricErrorEvent
OBJ(NSError *, error) NUM(BOOL, didRecover, boolValue)
@end
@implementation AVMetricMediaResourceRequestEvent
OBJ(NSURL *, url) OBJ(NSString *, serverAddress) OBJ(NSDate *, requestStartTime) OBJ(NSDate *, requestEndTime) OBJ(NSDate *, responseStartTime) OBJ(NSDate *, responseEndTime)
NUM(NSRange, byteRange, rangeValue) OBJ(AVMetricErrorEvent *, errorEvent) OBJ(NSURLSessionTaskMetrics *, networkTransactionMetrics)
- (BOOL)wasReadFromCache { return [_says[@"readFromCache"] boolValue]; }
@end
@implementation AVMetricHLSPlaylistRequestEvent
OBJ(NSURL *, url) NUM(BOOL, isMultivariantPlaylist, boolValue) OBJ(AVMediaType, mediaType) OBJ(AVMetricMediaResourceRequestEvent *, mediaResourceRequestEvent)
@end
@implementation AVMetricHLSMediaSegmentRequestEvent
OBJ(NSURL *, url) NUM(BOOL, isMapSegment, boolValue) OBJ(AVMediaType, mediaType) NUM(NSRange, byteRange, rangeValue) OBJ(NSURL *, indexFileURL) NUM(NSTimeInterval, segmentDuration, doubleValue)
OBJ(AVMetricMediaResourceRequestEvent *, mediaResourceRequestEvent)
@end
@implementation AVMetricContentKeyRequestEvent
OBJ(AVContentKeySpecifier *, contentKeySpecifier) OBJ(AVMediaType, mediaType) NUM(BOOL, isClientInitiated, boolValue) OBJ(AVMetricMediaResourceRequestEvent *, mediaResourceRequestEvent)
@end
@implementation AVMetricPlayerItemLikelyToKeepUpEvent
OBJ(AVAssetVariant *, variant) NUM(NSTimeInterval, timeTaken, doubleValue) OBJ(NSArray *, loadedTimeRanges)
@end
@implementation AVMetricPlayerItemInitialLikelyToKeepUpEvent
OBJ(NSArray *, playlistRequestEvents) OBJ(NSArray *, mediaSegmentRequestEvents) OBJ(NSArray *, contentKeyRequestEvents)
@end
@implementation AVMetricPlayerItemRateChangeEvent
NUM(double, rate, doubleValue) NUM(double, previousRate, doubleValue) OBJ(AVAssetVariant *, variant)
@end
@implementation AVMetricPlayerItemStallEvent
@end
@implementation AVMetricPlayerItemSeekEvent
@end
@implementation AVMetricPlayerItemSeekDidCompleteEvent
NUM(BOOL, didSeekInBuffer, boolValue)
@end
@implementation AVMetricMediaRendition
- (instancetype)_initApx:(NSURL *)url __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _URL = url;
  return self;
}
@end
#define SWITCH OBJ(AVAssetVariant *, fromVariant) OBJ(AVAssetVariant *, toVariant) OBJ(NSArray *, loadedTimeRanges) \
  OBJ(AVMetricMediaRendition *, videoRendition) OBJ(AVMetricMediaRendition *, audioRendition) OBJ(AVMetricMediaRendition *, subtitleRendition)
@implementation AVMetricPlayerItemVariantSwitchStartEvent
SWITCH
@end
@implementation AVMetricPlayerItemVariantSwitchEvent
SWITCH NUM(BOOL, didSucceed, boolValue)
@end
@implementation AVMetricPlayerItemPlaybackSummaryEvent
OBJ(AVMetricErrorEvent *, errorEvent) NUM(NSInteger, recoverableErrorCount, integerValue) NUM(NSInteger, stallCount, integerValue) NUM(NSInteger, variantSwitchCount, integerValue)
NUM(NSInteger, playbackDuration, integerValue) NUM(NSInteger, mediaResourceRequestCount, integerValue) NUM(NSTimeInterval, timeSpentRecoveringFromStall, doubleValue)
NUM(NSTimeInterval, timeSpentInInitialStartup, doubleValue) NUM(NSInteger, timeWeightedAverageBitrate, integerValue) NUM(NSInteger, timeWeightedPeakBitrate, integerValue)
@end
@implementation AVMetricDownloadSummaryEvent
OBJ(AVMetricErrorEvent *, errorEvent) NUM(NSInteger, recoverableErrorCount, integerValue) NUM(NSInteger, mediaResourceRequestCount, integerValue)
NUM(NSInteger, bytesDownloadedCount, integerValue) NUM(NSTimeInterval, downloadDuration, doubleValue) OBJ(NSArray *, variants)
@end
@implementation AVMetricPlaybackModeSwitchEvent
NUM(AVMetricPlaybackMode, mode, integerValue)
@end

// ---- To the app ----
@interface AVMetricEventStream ()
- (void)_apxGive:(AVMetricEvent *)event of:(id<AVMetricEventStreamPublisher>)publisher;
@end
@implementation AVMetricEventStream {
  __weak id<AVMetricEventStreamSubscriber> _subscriber;
  dispatch_queue_t _queue;
  NSMutableSet<Class> *_wanted;
}
- (instancetype)_initApx __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _wanted = [NSMutableSet set];
  return self;
}
+ (instancetype)eventStream { return [[self alloc] _initApx]; }
// UNDOCUMENTED: what NO means. Here: it is none that has events, or is one of its publishers already; and there is no subscriber.
- (BOOL)addPublisher:(id<AVMetricEventStreamPublisher>)publisher {
  id one = publisher;
  return [one respondsToSelector:@selector(_apxTeller)] && [[one _apxTeller] listen:self];
}
- (BOOL)setSubscriber:(id<AVMetricEventStreamSubscriber>)subscriber queue:(dispatch_queue_t)queue {
  @synchronized(self) {
    _subscriber = subscriber;
    _queue = queue ?: dispatch_get_main_queue();
  }
  return subscriber != nil;
}
- (void)subscribeToMetricEvent:(Class)kind { [self subscribeToMetricEvents:kind ? @[ kind ] : @[]]; }
- (void)subscribeToMetricEvents:(NSArray<Class> *)kinds {
  @synchronized(self) {
    [_wanted addObjectsFromArray:kinds ?: @[]];
  }
}
- (void)subscribeToAllMetricEvents { [self subscribeToMetricEvent:AVMetricEvent.class]; }
// UNDOCUMENTED: that who wants a kind of event gets those of its subclasses as well.
- (void)_apxGive:(AVMetricEvent *)event of:(id<AVMetricEventStreamPublisher>)publisher {
  @synchronized(self) {
    BOOL wanted = NO;
    for (Class c in _wanted) wanted |= [event isKindOfClass:c];
    if (!wanted || !_subscriber) return;
    dispatch_async(_queue, ^{
      id<AVMetricEventStreamSubscriber> to;
      @synchronized(self) { to = self->_subscriber; }
      [to publisher:publisher didReceiveEvent:event];
    });
  }
}
@end

@implementation ApxTeller {
  NSHashTable<AVMetricEventStream *> *_streams;
}
- (instancetype)initFor:(id<AVMetricEventStreamPublisher>)whose {
  if ((self = [super init])) {
    _whose = whose;
    _session = NSUUID.UUID.UUIDString;
    _streams = [NSHashTable weakObjectsHashTable];
  }
  return self;
}
- (BOOL)listen:(AVMetricEventStream *)stream {
  @synchronized(self) {
    if ([_streams containsObject:stream]) return NO;
    [_streams addObject:stream];
    return YES;
  }
}
- (AVMetricEvent *)tell:(Class)kind at:(NSDate *)date says:(NSDictionary *)says {
  id whose = _whose;
  CMTime time = [whose isKindOfClass:AVPlayerItem.class] ? ((AVPlayerItem *)whose).currentTime : kCMTimeInvalid;
  AVMetricEvent *e = [[kind alloc] _initApxAt:date ?: [NSDate date] time:time session:_session says:says];
  NSArray *to;
  @synchronized(self) { to = _streams.allObjects; }
  if (whose) for (AVMetricEventStream *s in to) [s _apxGive:e of:whose];
  return e;
}
- (AVMetricEvent *)error:(NSError *)error recovered:(BOOL)fine { return [self tell:AVMetricErrorEvent.class at:nil says:@{@"error" : error, @"didRecover" : @(fine)}]; }
- (AVMetricEvent *)request:(ApxRequest *)r fatal:(BOOL)fatal {
  AVMetricEvent *wrong = r->_error && r->_error.code != NSURLErrorCancelled ? [self error:r->_error recovered:!fatal] : nil;
  @synchronized(self) {
    _requests++;
    _bytes += r->_bytes;
    if (wrong && !fatal) _mended++;
  }
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  NSURLSessionTaskTransactionMetrics *last = r->_metrics.transactionMetrics.lastObject;
  NSRange range = r->_length ? NSMakeRange((NSUInteger)r->_at, (NSUInteger)r->_length) : NSMakeRange(0, 0);
  d[@"url"] = r->_url;
  d[@"serverAddress"] = r->_url.host;
  d[@"requestStartTime"] = r->_begun;
  d[@"requestEndTime"] = last.requestEndDate ?: r->_begun;
  d[@"responseStartTime"] = r->_answered ?: r->_over;
  d[@"responseEndTime"] = r->_over;
  d[@"byteRange"] = [NSValue valueWithRange:range];
  d[@"readFromCache"] = @(last && last.resourceFetchType == NSURLSessionTaskMetricsResourceFetchTypeLocalCache);
  d[@"errorEvent"] = wrong;
  d[@"networkTransactionMetrics"] = r->_metrics;
  AVMetricEvent *e = [self tell:AVMetricMediaResourceRequestEvent.class at:r->_over says:d];
  AVMediaType media = r->_media ? ApxMediaCode(r->_media) : AVMediaTypeMuxed;
  NSMutableDictionary *more = [@{@"mediaResourceRequestEvent" : e, @"mediaType" : media} mutableCopy];
  more[@"url"] = r->_url;
  switch (r->_kind) {
    case 'mast': case 'list':
      more[@"isMultivariantPlaylist"] = @(r->_kind == 'mast');
      return [self tell:AVMetricHLSPlaylistRequestEvent.class at:r->_over says:more];
    case 'mapp': case 'segm':
      more[@"isMapSegment"] = @(r->_kind == 'mapp');
      more[@"byteRange"] = [NSValue valueWithRange:range];
      more[@"indexFileURL"] = r->_index;
      more[@"segmentDuration"] = @(r->_seconds);
      return [self tell:AVMetricHLSMediaSegmentRequestEvent.class at:r->_over says:more];
    case 'keyy':
      more[@"contentKeySpecifier"] = [[AVContentKeySpecifier alloc] initForKeySystem:AVContentKeySystemClearKey identifier:r->_url options:@{}];
      return [self tell:AVMetricContentKeyRequestEvent.class at:r->_over says:more];
    default: return e;
  }
}
@end

// ---- The logs of an item ----
// What is negative is not known, as the documentation says.
@interface AVPlayerItemAccessLogEvent () {
 @package
  NSInteger _numberOfMediaRequests, _numberOfStalls, _numberOfSegmentsDownloaded, _downloadOverdue;
  NSDate *_playbackStartDate;
  NSString *_URI, *_playbackSessionID, *_playbackType;
  NSTimeInterval _durationWatched, _startupTime, _segmentsDownloadedDuration, _transferDuration, _playbackStartOffset;
  long long _numberOfBytesTransferred;
  double _indicatedBitrate, _indicatedAverageBitrate, _observedMinBitrate, _observedMaxBitrate;
  double _sum, _squares;  // of the bits a second of all segments
  double _heard[2], _bits[2];  // seconds and bits of segments with only sound, and of the others
}
@end
@implementation AVPlayerItemAccessLogEvent
- (instancetype)_initApx __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _indicatedBitrate = _indicatedAverageBitrate = _observedMinBitrate = _observedMaxBitrate = -1;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (AVPlayerItemAccessLogEvent *)_apxNow {  // one that stays as it is
  AVPlayerItemAccessLogEvent *e = [[AVPlayerItemAccessLogEvent alloc] _initApx];
#define SAME(name) e->_##name = _##name;
  SAME(numberOfMediaRequests) SAME(numberOfStalls) SAME(numberOfSegmentsDownloaded) SAME(downloadOverdue) SAME(playbackStartDate) SAME(URI) SAME(playbackSessionID) SAME(playbackType)
  SAME(durationWatched) SAME(startupTime) SAME(segmentsDownloadedDuration) SAME(transferDuration) SAME(playbackStartOffset) SAME(numberOfBytesTransferred) SAME(indicatedBitrate)
  SAME(indicatedAverageBitrate) SAME(observedMinBitrate) SAME(observedMaxBitrate) SAME(sum) SAME(squares)
  memcpy(e->_heard, _heard, sizeof _heard);
  memcpy(e->_bits, _bits, sizeof _bits);
  return e;
}
- (NSString *)serverAddress { return [NSURL URLWithString:_URI ?: @""].host; }
- (NSInteger)numberOfServerAddressChanges { return 0; }
- (double)observedBitrate { return _transferDuration > 0 ? (double)_numberOfBytesTransferred * 8 / _transferDuration : -1; }
- (double)observedBitrateStandardDeviation {
  double n = _numberOfSegmentsDownloaded;
  return n > 0 ? sqrt(MAX(0, _squares / n - _sum / n * (_sum / n))) : -1;
}
- (double)averageVideoBitrate { return _heard[1] > 0 ? _bits[1] / _heard[1] : -1; }
- (double)averageAudioBitrate { return _heard[0] > 0 ? _bits[0] / _heard[0] : -1; }
- (NSInteger)numberOfDroppedVideoFrames { return -1; }
- (NSInteger)mediaRequestsWWAN { return 0; }
- (double)switchBitrate { return -1; }  // nothing is switched for it
@end
static NSString *logDate(NSDate *date) {
  static NSDateFormatter *f;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
  });
  return date ? [f stringFromDate:date] : nil;
}
// The W3C's Extended Log File Format. The documentation has the names of the fields; one that is not known is "-", and a text with spaces is quoted.
static NSData *written(NSArray<NSString *> *names, NSArray<NSArray *> *lines) {
  NSMutableString *s = [NSMutableString stringWithFormat:@"#Version: 1.0\n#Fields: %@\n", [names componentsJoinedByString:@" "]];
  for (NSArray *line in lines) {
    NSMutableArray *all = [NSMutableArray array];
    for (id v in line) {
      NSString *text = [v isKindOfClass:NSString.class] ? v : [v isKindOfClass:NSNumber.class] ? ([v doubleValue] < 0 ? @"-" : [NSString stringWithFormat:@"%.15g", [v doubleValue]]) : @"-";
      if ([text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\r\n\""]].length)
        text = [NSString stringWithFormat:@"\"%@\"", [[[text stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""] stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByReplacingOccurrencesOfString:@"\r" withString:@" "]];
      [all addObject:text.length ? text : @"-"];
    }
    [s appendFormat:@"%@\n", [all componentsJoinedByString:@" "]];
  }
  return [s dataUsingEncoding:NSUTF8StringEncoding];
}
@implementation AVPlayerItemAccessLog
- (instancetype)_initApx:(NSArray *)events __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _events = [events copy];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSStringEncoding)extendedLogDataStringEncoding { return NSUTF8StringEncoding; }
- (NSData *)extendedLogData {
  NSMutableArray *lines = [NSMutableArray array];
  for (AVPlayerItemAccessLogEvent *e in _events)
    [lines addObject:@[ logDate(e.playbackStartDate) ?: @"", @(e.numberOfMediaRequests), e.URI ?: @"", e.serverAddress ?: @"", @(e.numberOfServerAddressChanges), e.playbackSessionID ?: @"",
                        @(e.playbackStartOffset), @(e.segmentsDownloadedDuration), @(e.durationWatched), @(e.numberOfStalls), @(e.numberOfDroppedVideoFrames), @(e.numberOfBytesTransferred),
                        @(e.observedBitrate), @(e.indicatedBitrate), @(e.indicatedAverageBitrate), @(e.averageVideoBitrate), @(e.averageAudioBitrate), @(e.transferDuration), @(e.startupTime),
                        @(e.downloadOverdue), @(e.observedMaxBitrate), @(e.observedMinBitrate), @(e.observedBitrateStandardDeviation), e.playbackType ?: @"", @(e.mediaRequestsWWAN), @(e.switchBitrate) ]];
  return written(@[ @"date time", @"sc-count", @"uri", @"s-ip", @"s-ip-changes", @"cs-guid", @"c-start-time", @"c-duration-downloaded", @"c-duration-watched", @"c-stalls", @"c-frames-dropped", @"bytes",
                    @"c-observed-bitrate", @"sc-indicated-bitrate", @"sc-indicated-avg-bitrate", @"c-avg-video-bitrate", @"c-avg-audio-bitrate", @"c-transfer-duration", @"c-startup-time",
                    @"c-overdue", @"c-observed-max-bitrate", @"c-observed-min-bitrate", @"c-observed-bitrate-sd", @"s-playback-type", @"sc-wwan-count", @"c-switch-bitrate" ], lines);
}
@end
@implementation AVPlayerItemErrorLogEvent
- (instancetype)_initApxWithError:(NSError *)error url:(NSURL *)url status:(int)status session:(NSString *)session headers:(NSDictionary *)headers __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _date = [NSDate date];
    _URI = url.absoluteString;
    _playbackSessionID = session;
    _errorStatusCode = status >= 400 ? status : error.code;
    _errorDomain = error.domain;
    _errorComment = error.localizedDescription;
    _allHTTPResponseHeaderFields = headers;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)serverAddress { return [NSURL URLWithString:_URI ?: @""].host; }
@end
@implementation AVPlayerItemErrorLog
- (instancetype)_initApx:(NSArray *)events __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _events = [events copy];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSStringEncoding)extendedLogDataStringEncoding { return NSUTF8StringEncoding; }
- (NSData *)extendedLogData {
  NSMutableArray *lines = [NSMutableArray array];
  for (AVPlayerItemErrorLogEvent *e in _events)
    [lines addObject:@[ logDate(e.date) ?: @"", e.URI ?: @"", e.serverAddress ?: @"", e.playbackSessionID ?: @"", [NSString stringWithFormat:@"%ld", (long)e.errorStatusCode], e.errorDomain, e.errorComment ?: @"" ]];
  return written(@[ @"date time", @"uri", @"s-ip", @"cs-guid", @"status", @"domain", @"comment" ], lines);
}
@end

enum { MOST_PARTS = 200, MOST_ERRORS = 200, MOST_FIRST = 200 };
@implementation ApxItemLog {
  // Under @synchronized(self), as the rest. A part goes from one variant to the next.
  NSMutableArray<AVPlayerItemAccessLogEvent *> *_parts;
  NSMutableArray<AVPlayerItemErrorLogEvent *> *_errors;
  NSMutableArray<AVMetricEvent *> *_first;  // what was asked for until it could be played; nil: that is over
  uint64_t _taken;
  double _asked, _startup, _since, _waited, _rate;  // _since: when it stalled, 0: it did not
  double _weighed[2], _weight;                      // bits a second times the seconds that they were played, peak and average
  int _stalls, _switches;
  double _watched, _ran;                            // _ran: since the last summary
  AVMetricEvent *_wrong;
  BOOL _failing;
}
- (AVPlayerItem *)item { return (AVPlayerItem *)_whose; }
- (AVAssetVariant *)variant { return self.item.asset._apxStream.present; }
- (NSArray *)ranges { return self.item.loadedTimeRanges ?: @[]; }
- (void)part:(BOOL)played from:(CMTime)place {  // a new one
  ApxStream *stream = self.item.asset._apxStream;
  AVPlayerItemAccessLogEvent *e = [[AVPlayerItemAccessLogEvent alloc] _initApx];
  if (stream) e->_indicatedBitrate = stream->_peak, e->_indicatedAverageBitrate = stream->_average;
  if (played) e->_playbackStartDate = [NSDate date], e->_playbackStartOffset = CMTimeGetSeconds(place);
  e->_playbackSessionID = _session;
  if (!_parts) _parts = [NSMutableArray array];
  if (_parts.count >= MOST_PARTS) [_parts removeObjectAtIndex:1];
  [_parts addObject:e];
}
- (void)begins {
  @synchronized(self) {
    _asked = apx_now();
    _first = [NSMutableArray array];
    [self part:NO from:kCMTimeZero];
  }
}
- (void)take {
  AVAsset *asset = self.item.asset;
  if (!asset._apxServes) return;
  NSMutableArray<ApxRequest *> *new = [NSMutableArray array];
  BOOL failing;
  @synchronized(self) {
    if (!_parts.count) return;  // it has not begun: they are counted then
    [new addObjectsFromArray:[asset _apxRequestsFrom:&_taken]];
    failing = _failing;
    AVPlayerItemAccessLogEvent *e = _parts.lastObject;
    for (ApxRequest *r in new) {
      double took = MAX(1e-4, r->_took), bits = (double)r->_bytes * 8;
      e->_numberOfMediaRequests++;
      e->_numberOfBytesTransferred += r->_bytes;
      e->_transferDuration += took;
      if (r->_kind == 'segm' && !r->_error) {
        e->_numberOfSegmentsDownloaded++;
        e->_segmentsDownloadedDuration += r->_seconds;
        e->_downloadOverdue += took > r->_seconds;
        e->_sum += bits / took;
        e->_squares += bits / took * (bits / took);
        e->_observedMinBitrate = e->_observedMinBitrate < 0 ? bits / took : MIN(e->_observedMinBitrate, bits / took);
        e->_observedMaxBitrate = MAX(e->_observedMaxBitrate, bits / took);
        int which = r->_media != 'soun';
        if (!which || r->_media != 'sbtl') e->_heard[which] += r->_seconds, e->_bits[which] += bits;
      }
      if (r->_error && r->_error.code != NSURLErrorCancelled) [self wrong:r->_error at:r->_url status:r->_status headers:r->_headers];
    }
  }
  for (ApxRequest *r in new) {
    AVMetricEvent *e = [self request:r fatal:failing && r == new.lastObject];
    @synchronized(self) {
      if (_first.count < MOST_FIRST) [_first addObject:e];
    }
  }
}
- (void)wrong:(NSError *)error at:(NSURL *)url status:(int)status headers:(NSDictionary *)headers {
  if (!_errors) _errors = [NSMutableArray array];
  if (_errors.count >= MOST_ERRORS) [_errors removeObjectAtIndex:0];
  [_errors addObject:[[AVPlayerItemErrorLogEvent alloc] _initApxWithError:error url:url status:status session:_session headers:headers]];
  __weak AVPlayerItem *item = self.item;
  ApxOnMain(^{ if (item) [NSNotificationCenter.defaultCenter postNotificationName:AVPlayerItemNewErrorLogEntryNotification object:item]; });
}
- (void)failed:(NSError *)error {
  @synchronized(self) { _failing = YES; }
  [self take];
  AVURLAsset *asset = (AVURLAsset *)self.item.asset;
  @synchronized(self) {
    _failing = NO;
    // The request that it failed for is there already.
    AVPlayerItemErrorLogEvent *last = _errors.lastObject;
    if (asset._apxServes && [asset isKindOfClass:AVURLAsset.class] && !([last.errorDomain isEqual:error.domain] && [last.errorComment isEqual:error.localizedDescription]))
      [self wrong:error at:asset.URL status:0 headers:nil];
  }
  _wrong = [self error:error recovered:NO];
  [self leaves];
}
- (void)ready {
  [self take];
  NSArray *first;
  @synchronized(self) {
    first = _first ?: @[];
    _first = nil;
    ApxStream *stream = self.item.asset._apxStream;
    AVPlayerItemAccessLogEvent *e = _parts.lastObject;
    if (stream) e->_indicatedBitrate = stream->_peak, e->_indicatedAverageBitrate = stream->_average;
  }
  NSArray *(^of)(Class) = ^(Class c) { return [first filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id e, NSDictionary *b) { return [e isKindOfClass:c]; }]]; };
  NSMutableDictionary *d = [@{@"timeTaken" : @(apx_now() - _asked), @"loadedTimeRanges" : self.ranges, @"playlistRequestEvents" : of(AVMetricHLSPlaylistRequestEvent.class),
                              @"mediaSegmentRequestEvents" : of(AVMetricHLSMediaSegmentRequestEvent.class), @"contentKeyRequestEvents" : of(AVMetricContentKeyRequestEvent.class)} mutableCopy];
  d[@"variant"] = self.variant;
  [self tell:AVMetricPlayerItemInitialLikelyToKeepUpEvent.class at:nil says:d];
}
- (void)plays {
  CMTime place = self.item.currentTime;  // never under this lock: the item has one of its own
  @synchronized(self) {
    AVPlayerItemAccessLogEvent *e = _parts.lastObject;
    if (e->_playbackStartDate) return;
    e->_playbackStartDate = [NSDate date];
    e->_playbackStartOffset = CMTimeGetSeconds(place);
    if (!_startup) e->_startupTime = _startup = apx_now() - _asked;
  }
}
- (void)stops:(double)seconds {
  if (!(seconds > 0)) return;
  @synchronized(self) {
    AVPlayerItemAccessLogEvent *e = _parts.lastObject;
    e->_durationWatched += seconds;
    _watched += seconds;
    _ran += seconds;
    if (e->_indicatedBitrate >= 0) {
      _weight += seconds;
      _weighed[0] += e->_indicatedBitrate * seconds;
      _weighed[1] += (e->_indicatedAverageBitrate >= 0 ? e->_indicatedAverageBitrate : e->_indicatedBitrate) * seconds;
    }
  }
}
- (NSMutableDictionary *)to:(double)rate {
  NSMutableDictionary *d = [@{@"rate" : @(rate), @"previousRate" : @(_rate)} mutableCopy];
  d[@"variant"] = self.variant;
  _rate = rate;
  return d;
}
- (void)rate:(double)rate {
  NSDictionary *d;
  @synchronized(self) {
    if (rate == _rate) return;
    d = [self to:rate];
  }
  [self tell:AVMetricPlayerItemRateChangeEvent.class at:nil says:d];
}
- (void)stalled:(double)rate {
  NSDictionary *d;
  @synchronized(self) {
    _stalls++;
    AVPlayerItemAccessLogEvent *e = _parts.lastObject;
    e->_numberOfStalls++;
    _since = apx_now();
    d = [self to:0];
  }
  [self tell:AVMetricPlayerItemStallEvent.class at:nil says:d];
}
- (void)goesOn {
  double took;
  @synchronized(self) {
    if (!_since) return;
    took = apx_now() - _since;
    _waited += took;
    _since = 0;
  }
  NSMutableDictionary *d = [@{@"timeTaken" : @(took), @"loadedTimeRanges" : self.ranges} mutableCopy];
  d[@"variant"] = self.variant;
  [self tell:AVMetricPlayerItemLikelyToKeepUpEvent.class at:nil says:d];
}
- (void)seeks:(double)rate {
  NSDictionary *d;
  @synchronized(self) { d = [self to:rate]; }
  [self tell:AVMetricPlayerItemSeekEvent.class at:nil says:d];
}
- (void)sought:(double)rate inside:(BOOL)inside {
  NSMutableDictionary *d;
  @synchronized(self) { d = [self to:rate]; }
  d[@"didSeekInBuffer"] = @(inside);
  [self tell:AVMetricPlayerItemSeekDidCompleteEvent.class at:nil says:d];
}
- (AVMetricMediaRendition *)rendition:(AVMediaCharacteristic)c {
  AVMediaSelectionGroup *g = [self.item.asset mediaSelectionGroupForMediaCharacteristic:c];
  ApxRendition *r = g ? [self.item.currentMediaSelection selectedMediaOptionInMediaSelectionGroup:g]._apxRendition : nil;
  ApxStream *s = r ? r->_stream : nil;  // one without an address lies in the pictures' segments
  return [[AVMetricMediaRendition alloc] _initApx:s ? s->_url : nil];
}
- (void)variant:(AVAssetVariant *)before since:(NSDate *)date {
  [self take];
  AVAssetVariant *now = self.variant;
  CMTime place = self.item.currentTime;
  ApxStream *s = self.item.asset._apxStream;  // nil: the item goes just now
  @synchronized(self) {
    _switches++;
    AVPlayerItemAccessLogEvent *e = _parts.lastObject;
    if (e && e->_playbackStartDate) [self part:YES from:place];
    else if (e && s) e->_indicatedBitrate = s->_peak, e->_indicatedAverageBitrate = s->_average;
  }
  if (!now) return;
  NSMutableDictionary *d = [@{@"toVariant" : now, @"loadedTimeRanges" : self.ranges, @"videoRendition" : [[AVMetricMediaRendition alloc] _initApx:s ? s->_url : nil],
                              @"audioRendition" : [self rendition:AVMediaCharacteristicAudible], @"subtitleRendition" : [self rendition:AVMediaCharacteristicLegible]} mutableCopy];
  d[@"fromVariant"] = before;
  [self tell:AVMetricPlayerItemVariantSwitchStartEvent.class at:date says:d];
  d[@"didSucceed"] = @YES;
  [self tell:AVMetricPlayerItemVariantSwitchEvent.class at:nil says:d];
}
// UNDOCUMENTED: when a session ends. Here when the item leaves its player, or has failed.
- (void)leaves {
  [self take];
  NSMutableDictionary *d;
  @synchronized(self) {
    if (!_ran && !_wrong) return;
    double w = MAX(_weight, 1e-9);
    d = [@{@"recoverableErrorCount" : @(_mended), @"stallCount" : @(_stalls), @"variantSwitchCount" : @(_switches), @"playbackDuration" : @((NSInteger)llround(_watched)),
           @"mediaResourceRequestCount" : @(_requests), @"timeSpentRecoveringFromStall" : @(_waited), @"timeSpentInInitialStartup" : @(_startup),
           @"timeWeightedPeakBitrate" : @((NSInteger)(_weighed[0] / w)), @"timeWeightedAverageBitrate" : @((NSInteger)(_weighed[1] / w))} mutableCopy];
    d[@"errorEvent"] = _wrong;
    _wrong = nil;
    _ran = 0;
  }
  [self tell:AVMetricPlayerItemPlaybackSummaryEvent.class at:nil says:d];
}
// UNDOCUMENTED: that files on the device have no log, and what is in the log of a plain file from a server.
- (AVPlayerItemAccessLog *)accessLog {
  AVPlayerItem *item = self.item;
  AVAsset *asset = item.asset;
  if (!asset._apxServes) return nil;
  [self take];
  double runs = item._apxRanFor;
  ApxStream *stream = asset._apxStream;
  @synchronized(self) {
    if (!_parts.count || !_parts.firstObject->_playbackStartDate) return nil;
    NSMutableArray *all = [NSMutableArray array];
    for (AVPlayerItemAccessLogEvent *one in _parts) {
      AVPlayerItemAccessLogEvent *e = one._apxNow;
      e->_URI = [asset isKindOfClass:AVURLAsset.class] ? ((AVURLAsset *)asset).URL.absoluteString : nil;
      e->_playbackType = !stream ? @"FILE" : stream.ended ? @"VOD" : @"LIVE";
      if (one == _parts.lastObject) e->_durationWatched += runs;
      if (!stream) e->_segmentsDownloadedDuration = CMTIME_IS_NUMERIC(item.duration) ? CMTimeGetSeconds(item.duration) : 0, e->_downloadOverdue = -1;
      [all addObject:e];
    }
    return [[AVPlayerItemAccessLog alloc] _initApx:all];
  }
}
- (AVPlayerItemErrorLog *)errorLog {
  [self take];
  @synchronized(self) {
    return _errors.count ? [[AVPlayerItemErrorLog alloc] _initApx:_errors] : nil;
  }
}
@end
