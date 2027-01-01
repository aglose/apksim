// What a player and a download tell of their requests: events, logs, headers; and what the app is asked beside the bytes.
#import "Check.h"

@interface Hearer : NSObject <AVMetricEventStreamSubscriber, AVPlayerItemMetadataOutputPushDelegate, NSURLSessionTaskDelegate>
@property NSMutableArray<AVMetricEvent *> *events;
@property int tags;
@end
@implementation Hearer
- (instancetype)init {
  if ((self = [super init])) _events = [NSMutableArray array];
  return self;
}
- (void)publisher:(id<AVMetricEventStreamPublisher>)publisher didReceiveEvent:(AVMetricEvent *)event { [_events addObject:event]; }
- (void)metadataOutput:(AVPlayerItemMetadataOutput *)o didOutputTimedMetadataGroups:(NSArray *)groups fromPlayerItemTrack:(AVPlayerItemTrack *)track { _tags++; }
- (NSArray *)of:(Class)kind {
  return [_events filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id e, NSDictionary *b) { return [e isMemberOfClass:kind]; }]];
}
@end
static AVMetricEventStream *listen(Hearer *l, id<AVMetricEventStreamPublisher> to) {
  AVMetricEventStream *s = [AVMetricEventStream eventStream];
  CHECK([s addPublisher:to] && ![s addPublisher:to]);
  CHECK([s setSubscriber:l queue:dispatch_get_main_queue()]);
  [s subscribeToAllMetricEvents];
  return s;
}

void check_metrics(void) {
  Hearer *l = [Hearer new], *few = [Hearer new];
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:remote(@"two.m3u8")];
  AVPlayerItemMetadataOutput *tags = [[AVPlayerItemMetadataOutput alloc] initWithIdentifiers:nil];
  [tags setDelegate:l queue:dispatch_get_main_queue()];
  [item addOutput:tags];
  AVMetricEventStream *all = listen(l, item), *one = [AVMetricEventStream eventStream];
  [one addPublisher:item];
  [one setSubscriber:few queue:dispatch_get_main_queue()];
  [one subscribeToMetricEvent:AVMetricPlayerItemRateChangeEvent.class];
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item];
  WAIT(item.status);
  WAIT([l of:AVMetricPlayerItemInitialLikelyToKeepUpEvent.class].count);
  AVMetricPlayerItemInitialLikelyToKeepUpEvent *first = [l of:AVMetricPlayerItemInitialLikelyToKeepUpEvent.class].firstObject;
  INT(first.playlistRequestEvents.count, 2);
  CHECK(first.playlistRequestEvents.firstObject.isMultivariantPlaylist && !first.playlistRequestEvents.lastObject.isMultivariantPlaylist);
  SAME(first.playlistRequestEvents.lastObject.url, remote(@"notes.m3u8"));
  NEAR(first.variant.peakBitRate, 200000, 0);
  CHECK(first.timeTaken > 0 && first.sessionID.length);
  AVMetricMediaResourceRequestEvent *r = first.playlistRequestEvents.firstObject.mediaResourceRequestEvent;
  CHECK([r.responseEndTime timeIntervalSinceDate:r.requestStartTime] > 0 && r.networkTransactionMetrics.transactionMetrics.count && !r.errorEvent);
  SAME(r.serverAddress, @"127.0.0.1");
  CHECK(!item.accessLog && !item.errorLog);

  [p play];
  WAIT(l.tags >= 2);
  AVMetricHLSMediaSegmentRequestEvent *segment = [l of:AVMetricHLSMediaSegmentRequestEvent.class].firstObject;
  NEAR(segment.segmentDuration, 1, 1e-6);
  CHECK(!segment.isMapSegment);
  SAME(segment.indexFileURL, remote(@"notes.m3u8"));
  SAME(segment.mediaType, AVMediaTypeVideo);  // the sound has a playlist of its own
  AVMetricPlayerItemRateChangeEvent *rate = [l of:AVMetricPlayerItemRateChangeEvent.class].firstObject;
  CHECK(rate.rate == 1 && rate.previousRate == 0);
  __block BOOL sought = NO;
  [item seekToTime:CMTimeMake(1, 10) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) { sought = YES; }];
  WAIT(sought && [l of:AVMetricPlayerItemSeekDidCompleteEvent.class].count);
  AVMetricPlayerItemSeekDidCompleteEvent *seek = [l of:AVMetricPlayerItemSeekDidCompleteEvent.class].firstObject;
  CHECK(seek.didSeekInBuffer);
  NEAR(CMTimeGetSeconds(seek.mediaTime), 0.1, 0.09);
  INT([l of:AVMetricPlayerItemSeekEvent.class].count, 1);
  rest(0.1);
  item.preferredPeakBitRate = 120000;
  WAIT([l of:AVMetricPlayerItemVariantSwitchEvent.class].count);
  AVMetricPlayerItemVariantSwitchEvent *other = [l of:AVMetricPlayerItemVariantSwitchEvent.class].firstObject;
  CHECK(other.didSucceed && [l of:AVMetricPlayerItemVariantSwitchStartEvent.class].count == 1);
  NEAR(other.fromVariant.peakBitRate, 200000, 0);
  NEAR(other.toVariant.peakBitRate, 100000, 0);
  SAME(other.audioRendition.URL, remote(@"short.m3u8"));
  rest(0.1);
  AVPlayerItemAccessLog *log = item.accessLog;
  INT(log.events.count, 2);
  AVPlayerItemAccessLogEvent *a = log.events.firstObject, *b = log.events.lastObject;
  NEAR(a.indicatedBitrate, 200000, 0);
  NEAR(b.indicatedBitrate, 100000, 0);
  CHECK(a.numberOfMediaRequests >= 4 && a.transferDuration > 0 && a.observedBitrate > 0 && a.observedBitrateStandardDeviation >= 0);
  CHECK(a.segmentsDownloadedDuration >= 1 && a.averageVideoBitrate > 0 && a.downloadOverdue == 0);
  CHECK(a.durationWatched > 0 && b.durationWatched > 0 && b.playbackStartOffset > 0);
  SAME(a.playbackSessionID, first.sessionID);
  NSArray<NSString *> *lines = [[[NSString alloc] initWithData:log.extendedLogData encoding:log.extendedLogDataStringEncoding] componentsSeparatedByString:@"\n"];
  INT(lines.count, 5);  // two of the format, two events, and the end
  CHECK([lines[1] hasPrefix:@"#Fields: date time sc-count uri "]);
  if (lines.count > 2) INT([lines[2] componentsSeparatedByString:@" "].count, [lines[1] componentsSeparatedByString:@" "].count - 1);
  SAME([item.accessLog.extendedLogData isKindOfClass:NSData.class] ? @1 : @0, @1);
  [p replaceCurrentItemWithPlayerItem:nil];
  WAIT([l of:AVMetricPlayerItemPlaybackSummaryEvent.class].count);
  AVMetricPlayerItemPlaybackSummaryEvent *sum = [l of:AVMetricPlayerItemPlaybackSummaryEvent.class].firstObject;
  INT(sum.variantSwitchCount, 1);
  INT(sum.stallCount, 0);
  CHECK(!sum.errorEvent && sum.mediaResourceRequestCount >= a.numberOfMediaRequests && sum.timeSpentInInitialStartup > 0);
  CHECK(sum.timeWeightedPeakBitrate > 100000 && sum.timeWeightedPeakBitrate < 200000);
  CHECK(few.events.count >= 3);  // with the subclasses of what it wants
  for (AVMetricEvent *e in few.events) CHECK([e isKindOfClass:AVMetricPlayerItemRateChangeEvent.class]);
  NSError *e = nil;
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:first requiringSecureCoding:YES error:&e];
  AVMetricPlayerItemInitialLikelyToKeepUpEvent *again = d ? [NSKeyedUnarchiver unarchivedObjectOfClass:AVMetricPlayerItemInitialLikelyToKeepUpEvent.class fromData:d error:&e] : nil;
  SAME(e, nil);
  INT(again.playlistRequestEvents.count, 2);
  SAME(again.playlistRequestEvents.lastObject.url, remote(@"notes.m3u8"));
  INT(again.loadedTimeRanges.count, first.loadedTimeRanges.count);
  CHECK([again.loadedTimeRanges isEqual:first.loadedTimeRanges]);
  NEAR(again.timeTaken, first.timeTaken, 1e-9);
  CHECK(all != nil);

  // One that is not there.
  item = [AVPlayerItem playerItemWithURL:remote(@"nothing.m3u8")];
  l = [Hearer new];
  all = listen(l, item);
  p = [AVPlayer playerWithPlayerItem:item];
  WAIT([l of:AVMetricPlayerItemPlaybackSummaryEvent.class].count);
  sum = [l of:AVMetricPlayerItemPlaybackSummaryEvent.class].firstObject;
  CHECK(sum.errorEvent && !sum.errorEvent.didRecover);
  AVPlayerItemErrorLogEvent *wrong = item.errorLog.events.firstObject;
  INT(item.errorLog.events.count, 1);
  INT(wrong.errorStatusCode, 404);
  SAME(wrong.allHTTPResponseHeaderFields[@"Content-Length"], @"0");
  CHECK([[[NSString alloc] initWithData:item.errorLog.extendedLogData encoding:NSUTF8StringEncoding] containsString:@"404 NSURLErrorDomain \""]);

  // A download has events as well: of a key too.
  l = [Hearer new];
  NSURLSessionConfiguration *c = [NSURLSessionConfiguration backgroundSessionConfigurationWithIdentifier:@"told"];
  AVAssetDownloadURLSession *s = [AVAssetDownloadURLSession sessionWithConfiguration:c assetDownloadDelegate:(id<AVAssetDownloadDelegate>)l delegateQueue:NSOperationQueue.mainQueue];
  AVAssetDownloadTask *t = [s assetDownloadTaskWithURLAsset:[AVURLAsset assetWithURL:remote(@"locked.m3u8")] assetTitle:@"told" assetArtworkData:nil options:nil];
  all = listen(l, t);
  [t resume];
  WAIT([l of:AVMetricDownloadSummaryEvent.class].count);
  AVMetricDownloadSummaryEvent *down = [l of:AVMetricDownloadSummaryEvent.class].firstObject;
  SAME(down.errorEvent, nil);
  INT(down.mediaResourceRequestCount, [l of:AVMetricMediaResourceRequestEvent.class].count);
  CHECK(down.bytesDownloadedCount > 1000 && down.downloadDuration > 0);
  AVMetricContentKeyRequestEvent *key = [l of:AVMetricContentKeyRequestEvent.class].firstObject;
  SAME(key.contentKeySpecifier.keySystem, AVContentKeySystemClearKey);
  if (t.destinationURL) [NSFileManager.defaultManager removeItemAtURL:t.destinationURL error:NULL];
}

@interface Gatekeeper : NSObject <AVAssetResourceLoaderDelegate>
@property int challenges, renewals;
@property AVAssetResourceLoadingRequest *waits;
@property NSArray *types;
@end
@implementation Gatekeeper
- (BOOL)resourceLoader:(AVAssetResourceLoader *)loader shouldWaitForResponseToAuthenticationChallenge:(NSURLAuthenticationChallenge *)c {
  _challenges++;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    [c.sender useCredential:[NSURLCredential credentialWithUser:@"u" password:@"p" persistence:NSURLCredentialPersistenceNone] forAuthenticationChallenge:c];
  });
  return YES;
}
- (BOOL)resourceLoader:(AVAssetResourceLoader *)loader shouldWaitForLoadingOfRequestedResource:(AVAssetResourceLoadingRequest *)r {
  if (!r.contentInformationRequest) {
    _waits = r;  // until it has been renewed
    return YES;
  }
  _types = r.contentInformationRequest.allowedContentTypes;
  r.contentInformationRequest.contentType = AVFileTypeWAVE;
  r.contentInformationRequest.contentLength = 5000;
  r.contentInformationRequest.byteRangeAccessSupported = YES;
  r.contentInformationRequest.renewalDate = [NSDate dateWithTimeIntervalSinceNow:0.05];
  [r.dataRequest respondWithData:[@"RI" dataUsingEncoding:NSUTF8StringEncoding]];
  [r finishLoading];
  return YES;
}
- (BOOL)resourceLoader:(AVAssetResourceLoader *)loader shouldWaitForRenewalOfRequestedResource:(AVAssetResourceRenewalRequest *)r {
  if (++_renewals == 1) r.contentInformationRequest.renewalDate = [NSDate dateWithTimeIntervalSinceNow:0.05];
  [r finishLoading];
  return YES;
}
@end
// Somebody listens, or asks for the logs, before there is a player; and the sound of a variant that lies in its pictures.
void check_early(void) {
  AVURLAsset *a = [AVURLAsset assetWithURL:remote(@"muxed.m3u8")];
  CHECK(a.variants.count == 2);  // it is loaded: its requests wait to be counted
  AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:a];
  Hearer *l = [Hearer new];
  AVMetricEventStream *all = listen(l, item);
  CHECK(!item.accessLog && !item.errorLog);
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item];
  WAIT([l of:AVMetricPlayerItemInitialLikelyToKeepUpEvent.class].count);
  AVMetricPlayerItemInitialLikelyToKeepUpEvent *first = [l of:AVMetricPlayerItemInitialLikelyToKeepUpEvent.class].firstObject;
  INT(first.playlistRequestEvents.count, 2);  // which nobody has lost
  [p play];
  WAIT(CMTimeGetSeconds(item.currentTime) > 0.05);
  item.preferredPeakBitRate = 120000;
  WAIT([l of:AVMetricPlayerItemVariantSwitchEvent.class].count);
  AVMetricPlayerItemVariantSwitchEvent *other = [l of:AVMetricPlayerItemVariantSwitchEvent.class].firstObject;
  NEAR(other.toVariant.peakBitRate, 100000, 0);
  SAME(other.audioRendition.URL, nil);
  [p pause];
  CHECK(all != nil);
}

@interface Ringer : AVCaptureEvent
@end
@implementation Ringer
- (BOOL)shouldPlaySound { return YES; }
@end
// Nothing where something belongs: an answer, or an exception that names it.
void check_nobody(void) {
  NSError *e = nil;
  id none = nil;
  AVAudioEngine *engine = [AVAudioEngine new];
  AVAudioPlayerNode *node = [AVAudioPlayerNode new];
  [engine attachNode:node];
  [engine disconnectNodeInput:none];
  [engine disconnectNodeOutput:none];
  [engine disconnectNodeInput:none bus:0];
  [engine disconnectNodeOutput:none bus:0];
  [engine detachNode:none];
  INT([engine outputConnectionPointsForNode:none outputBus:0].count, 0);
  SAME([engine inputConnectionPointForNode:none inputBus:0], nil);
  SAME(thrown(^{ [engine connect:none toConnectionPoints:@[] fromBus:0 format:nil]; }), NSInvalidArgumentException);

  AVMutableComposition *c = [AVMutableComposition composition];
  [c addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:0];
  SAME([c mutableTrackCompatibleWithTrack:none], nil);
  CHECK(![c insertTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(1, 1)) ofAsset:none atTime:kCMTimeZero error:&e] && e);
  e = nil;
  CHECK(![[AVAssetImageGenerator assetImageGeneratorWithAsset:none] copyCGImageAtTime:kCMTimeZero actualTime:NULL error:&e] && e);
  AVAssetReader *r = [AVAssetReader assetReaderWithAsset:c error:NULL];
  CHECK(r && ![r canAddOutput:none]);
  SAME(thrown(^{ [r addOutput:none]; }), NSInvalidArgumentException);
  e = nil;
  AVCaptionFormatConformer *f = [AVCaptionFormatConformer captionFormatConformerWithConversionSettings:@{AVCaptionMediaTypeKey : AVMediaTypeText, AVCaptionMediaSubTypeKey : @(kCMSubtitleFormatType_WebVTT)}];
  CHECK(![f conformedCaptionForCaption:none error:&e] && e);
  CHECK(![(Ringer *)[(id)Ringer.class new] playSound:none]);

  AVAssetDownloadURLSession *s = [AVAssetDownloadURLSession sessionWithConfiguration:[NSURLSessionConfiguration backgroundSessionConfigurationWithIdentifier:@"none"] assetDownloadDelegate:nil delegateQueue:nil];
  SAME(thrown(^{ [s assetDownloadTaskWithConfiguration:none]; }), NSInvalidArgumentException);
  AVAssetDownloadTask *t = [(id)AVAssetDownloadTask.class new];
  CHECK(!t.URLAsset && !t.destinationURL && !t.options && !t.loadedTimeRanges.count);
  CHECK(!((AVAggregateAssetDownloadTask *)[(id)AVAggregateAssetDownloadTask.class new]).URLAsset);
}

void check_loader(void) {
  Gatekeeper *g = [Gatekeeper new];
  // On the main thread, which has to answer: it is told that there is no value, instead of being kept for good.
  AVURLAsset *kept = [AVURLAsset assetWithURL:remote(@"guarded.m3u8")];
  [kept.resourceLoader setDelegate:g queue:dispatch_get_main_queue()];
  NEAR(CMTimeGetSeconds(kept.duration), 0, 0);
  WAIT([kept statusOfValueForKey:@"duration" error:NULL] == AVKeyValueStatusLoaded);
  NEAR(CMTimeGetSeconds(kept.duration), 1, 0.01);
  // A server that asks for nothing does not need the delegate, so that thread can wait.
  AVURLAsset *open = [AVURLAsset assetWithURL:remote(@"short.m3u8")];
  g = [Gatekeeper new];
  [open.resourceLoader setDelegate:g queue:dispatch_get_main_queue()];
  NEAR(CMTimeGetSeconds(open.duration), 1, 0.01);
  INT(g.challenges, 0);
  g = [Gatekeeper new];
  AVURLAsset *a = [AVURLAsset assetWithURL:remote(@"guarded.m3u8")];
  [a.resourceLoader setDelegate:g queue:dispatch_get_main_queue()];
  CHECK(!a.resourceLoader.sendsCommonMediaClientDataAsHTTPHeaders);
  a.resourceLoader.sendsCommonMediaClientDataAsHTTPHeaders = YES;
  AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:a];
  Hearer *l = [Hearer new];
  AVPlayerItemMetadataOutput *tags = [[AVPlayerItemMetadataOutput alloc] initWithIdentifiers:nil];
  [tags setDelegate:l queue:dispatch_get_main_queue()];
  [item addOutput:tags];
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item];
  WAIT(item.status);
  INT(item.status, AVPlayerItemStatusReadyToPlay);
  CHECK(g.challenges > 0);
  [p play];
  WAIT(l.tags);
  NSString *said = [NSString stringWithContentsOfURL:remote(@"told") encoding:NSUTF8StringEncoding error:NULL];
  CHECK([said containsString:@"guarded.m3u8 - sid=\""]);  // nothing is known of the first one
  CHECK([said containsString:@"n0.ts d=1000,ot=av sf=h,sid=\""] && [said containsString:@"\",st=v"]);
  [p pause];

  a = [AVURLAsset assetWithURL:[NSURL URLWithString:@"kept://film"]];
  [a.resourceLoader setDelegate:g queue:dispatch_get_main_queue()];
  __block BOOL over = NO;
  [a loadValuesAsynchronouslyForKeys:@[ @"duration" ] completionHandler:^{ dispatch_async(dispatch_get_main_queue(), ^{ over = YES; }); }];
  WAIT(g.waits && g.renewals == 2);
  CHECK([g.types containsObject:AVFileTypeWAVE]);
  NSError *e = nil;
  CHECK(![g.waits streamingContentKeyRequestDataForApp:NSData.data contentIdentifier:NSData.data options:nil error:&e] && e);
  [g.waits finishLoadingWithResponse:nil data:[NSMutableData dataWithLength:5000] redirect:nil];
  WAIT(over);
  INT([a statusOfValueForKey:@"duration" error:NULL], AVKeyValueStatusFailed);  // nothing but zeros
}
