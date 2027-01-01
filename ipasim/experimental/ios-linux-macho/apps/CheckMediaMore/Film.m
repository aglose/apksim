// Streams from the server of check.py: renditions, subtitles, variables, limits, and a segment that comes late.
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#include <stdlib.h>
#include <time.h>
#import "Check.h"
static NSURL *served(NSString *path) { return [NSURL URLWithString:[@(getenv("CHECKMEDIA_HTTP") ?: "http://127.0.0.1:1") stringByAppendingString:path]]; }
static AVPlayer *player(NSURL *url, void (^before)(AVPlayerItem *)) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
  if (before) before(item);
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item];
  WAIT(item.status != AVPlayerItemStatusUnknown);
  if (item.status != AVPlayerItemStatusReadyToPlay) NSLog(@"FAIL %@: %@", url.lastPathComponent, item.error), failures++;
  return p;
}
// How many white pixels are in the lower half, where the film itself has four colours; -1: there is no picture.
static int white(AVPlayer *player) {
  enum { W = 640, H = 384 };
  static uint8_t data[W * H * 4];
  AVPlayerLayer *l = [AVPlayerLayer playerLayerWithPlayer:player];
  l.frame = CGRectMake(0, 0, W, H);
  [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  memset(data, 0, sizeof data);
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(data, W, H, 8, W * 4, rgb, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  CGContextTranslateCTM(c, 0, H);
  CGContextScaleCTM(c, 1, -1);
  [l renderInContext:c];
  CGContextRelease(c);
  l.player = nil;
  const uint8_t *red = data + (300 * W + 20) * 4;
  if (red[0] < 200 || red[1] > 60) return -1;
  int n = 0;
  for (int i = W * H / 2; i < W * H; i++) n += data[i * 4] > 230 && data[i * 4 + 1] > 230 && data[i * 4 + 2] > 230;
  return n;
}
static void go(AVPlayer *p, double to) {
  __block BOOL there = NO;
  [p seekToTime:CMTimeMakeWithSeconds(to, 1000) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) { there = YES; }];
  WAIT(there);
}
static NSArray *names(AVMediaSelectionGroup *g) { return [g.options valueForKey:@"displayName"]; }

static void renditions(void) {
  AVPlayer *p = player(served(@"/master.m3u8"), nil);
  AVPlayerItem *item = p.currentItem;
  AVMediaSelectionGroup *sounds = [item.asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible];
  AVMediaSelectionGroup *texts = [item.asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicLegible];
  CHECK([names(sounds) isEqual:(@[ @"English", @"Deutsch" ])]);
  CHECK([names(texts) isEqual:(@[ @"English", @"Forced" ])]);
  CHECK(sounds.options.count == 2 && [sounds.options[1].extendedLanguageTag isEqual:@"de"] && sounds.defaultOption == sounds.options[0]);
  CHECK(!sounds.allowsEmptySelection && texts.allowsEmptySelection);
  if (texts.options.count < 2) return;
  CHECK([texts.options[1] hasMediaCharacteristic:AVMediaCharacteristicContainsOnlyForcedSubtitles] && ![texts.options[0] hasMediaCharacteristic:AVMediaCharacteristicContainsOnlyForcedSubtitles]);
  CHECK([item.currentMediaSelection selectedMediaOptionInMediaSelectionGroup:sounds] == sounds.options[0]);
  go(p, 0.6);
  [item selectMediaOption:nil inMediaSelectionGroup:texts];
  WAIT(white(p) == 0);
  [item selectMediaOption:texts.options[0] inMediaSelectionGroup:texts];
  CHECK([item.currentMediaSelection selectedMediaOptionInMediaSelectionGroup:texts] == texts.options[0]);
  WAIT(white(p) > 100);  // "In the first", from 0.5 to 0.9
  go(p, 0.95);
  WAIT(white(p) == 0);
  go(p, 2.5);  // its cue is in the third segment
  WAIT(white(p) > 100);
  [item selectMediaOption:nil inMediaSelectionGroup:texts];
  WAIT(white(p) == 0);
}
static void file(void) {
  AVPlayer *p = player([[NSBundle mainBundle] URLForResource:@"texts" withExtension:@"mp4"], nil);
  AVMediaSelectionGroup *texts = [p.currentItem.asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicLegible];
  CHECK(texts.options.count == 1 && [texts.options[0].extendedLanguageTag isEqual:@"en"]);
  if (!texts.options.count) return;
  go(p, 1);
  [p.currentItem selectMediaOption:nil inMediaSelectionGroup:texts];
  WAIT(white(p) == 0);
  [p.currentItem selectMediaOption:texts.options[0] inMediaSelectionGroup:texts];
  WAIT(white(p) > 100);
  go(p, 1.8);
  WAIT(white(p) == 0);
}
static double rate(AVPlayer *p) {  // there is no log before it has played
  if (!p.currentItem.accessLog) {
    [p play];
    WAIT(p.currentItem.accessLog);
    [p pause];
  }
  return p.currentItem.accessLog.events.lastObject.indicatedBitrate;
}
static void limits(void) {
  AVPlayer *p = player(served(@"/sizes.m3u8"), nil);
  CHECK(rate(p) == 190000);
  p.currentItem.preferredPeakBitRate = 100000;
  WAIT(rate(p) == 90000);
  WAIT(white(p) == 0);
  p.currentItem.preferredPeakBitRate = 0;
  WAIT(rate(p) == 190000);
  WAIT(white(p) == 0);
  p = player(served(@"/sizes.m3u8"), ^(AVPlayerItem *i) { i.preferredPeakBitRate = 100000; });
  CHECK(rate(p) == 90000);
  p = player(served(@"/sizes.m3u8"), ^(AVPlayerItem *i) { i.preferredMaximumResolution = CGSizeMake(200, 100); });
  CHECK(rate(p) == 90000);
}
static void variables(void) {
  AVPlayer *p = player(served(@"/variables.m3u8?from=ts1"), nil);
  NEAR(CMTimeGetSeconds(p.currentItem.duration), 2, 0.05);
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:served(@"/variables.m3u8")];  // without the parameter that it needs
  p = [AVPlayer playerWithPlayerItem:item];
  WAIT(item.status == AVPlayerItemStatusFailed);
}
static void late(void) {
  AVPlayer *p = player(served(@"/late.m3u8"), nil);
  AVPlayerItem *item = p.currentItem;
  __block int stalls = 0;
  id seen = [[NSNotificationCenter defaultCenter] addObserverForName:AVPlayerItemPlaybackStalledNotification object:item queue:nil usingBlock:^(NSNotification *n) { stalls++; }];
  go(p, 0);
  [p play];
  WAIT(stalls);
  double at = CMTimeGetSeconds(p.currentTime);
  CHECK(p.timeControlStatus == AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate && [p.reasonForWaitingToPlay isEqual:AVPlayerWaitingToMinimizeStallsReason]);
  CHECK(p.rate == 1 && !item.playbackLikelyToKeepUp && item.playbackBufferEmpty);
  NEAR(at, 2, 0.15);
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
  NEAR(CMTimeGetSeconds(p.currentTime), at, 0.05);
  [NSData dataWithContentsOfURL:served(@"/go")];  // now the server has the rest
  WAIT(p.timeControlStatus == AVPlayerTimeControlStatusPlaying);
  WAIT(CMTimeGetSeconds(p.currentTime) > 2.3);
  CHECK(stalls == 1 && item.accessLog.events.lastObject.numberOfStalls == 1);
  [p pause];
  [[NSNotificationCenter defaultCenter] removeObserver:seen];
}
// Reading in several passes: the times of the samples that come, in twenty-fifths of a second.
static NSArray *times(AVAssetReaderOutput *o) {
  NSMutableArray *all = [NSMutableArray array];
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]);) {
    [all addObject:@(llround(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b)) * 25))];
    CFRelease(b);
  }
  return all;
}
static NSValue *range(int from, int count) { return [NSValue valueWithCMTimeRange:CMTimeRangeMake(CMTimeMake(from, 25), CMTimeMake(count, 25))]; }
static BOOL refuses(void (^b)(void)) {
  @try {
    b();
  } @catch (NSException *e) {
    return YES;
  }
  return NO;
}
static void passes(void) {
  AVAsset *a = [AVAsset assetWithURL:[[NSBundle mainBundle] URLForResource:@"texts" withExtension:@"mp4"]];
  AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:nil];
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:[a tracksWithMediaType:AVMediaTypeVideo].firstObject
                                                                          outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA)}];
  o.supportsRandomAccess = YES;
  [r addOutput:o];
  r.timeRange = range(0, 3).CMTimeRangeValue;
  CHECK([r startReading]);
  CHECK(refuses(^{ [o resetForReadingTimeRanges:@[ range(3, 1) ]]; }));  // there is more to read
  CHECK([times(o) isEqual:(@[ @0, @1, @2 ])]);
  CHECK(r.status == AVAssetReaderStatusReading);
  CHECK(refuses(^{ [o resetForReadingTimeRanges:(@[ range(3, 4), range(5, 1) ])]; }));
  [o resetForReadingTimeRanges:@[ range(1, 2), range(40, 3) ]];
  CHECK([times(o) isEqual:(@[ @1, @2, @40, @41, @42 ])]);
  CHECK(r.status == AVAssetReaderStatusReading);
  [o markConfigurationAsFinal];
  CHECK(r.status == AVAssetReaderStatusCompleted);
  CHECK(refuses(^{ [o resetForReadingTimeRanges:@[ range(3, 1) ]]; }));
}
// Streams with pictures alone, also when a sound is announced that cannot be read.
static void dumb(void) {
  for (NSString *path in @[ @"/dumb.m3u8", @"/beside-lost.m3u8", @"/beside-gap.m3u8", @"/beside-none.m3u8" ]) {
    AVPlayer *p = player(served(path), nil);
    NEAR(CMTimeGetSeconds(p.currentItem.duration), 2, 0.05);
    WAIT(white(p) >= 0);
    [p play];
    WAIT(CMTimeGetSeconds(p.currentTime) > 0.2);
    [p pause];
  }
  AVPlayer *p = [AVPlayer playerWithURL:served(@"/none.m3u8")];  // no segments at all
  WAIT(p.currentItem.status != AVPlayerItemStatusUnknown);
}
// A limit that is set when the first variant is already on its way.
static void inBetween(void) {
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:served(@"/held.m3u8")];
  AVPlayer *p = [AVPlayer playerWithPlayerItem:item];
  __block BOOL asked = NO;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    [NSData dataWithContentsOfURL:served(@"/asked")];
    dispatch_async(dispatch_get_main_queue(), ^{ asked = YES; });
  });
  WAIT(asked);
  CHECK(item.status == AVPlayerItemStatusUnknown);
  item.preferredPeakBitRate = 100000;
  [NSData dataWithContentsOfURL:served(@"/free")];
  WAIT(item.status == AVPlayerItemStatusReadyToPlay);
  WAIT(rate(p) == 90000);
}
// Subtitles that take long to read when each beginning of a mark is followed to the end.
static void hostile(void) {
  clock_t began = clock();
  AVPlayer *p = player(served(@"/hostile.m3u8"), nil);
  AVMediaSelectionGroup *texts = [p.currentItem.asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicLegible];
  if (texts.options.count) [p.currentItem selectMediaOption:texts.options[0] inMediaSelectionGroup:texts];
  go(p, 0.6);
  WAIT(white(p) > 100);
  double spent = (double)(clock() - began) / CLOCKS_PER_SEC;  // of the processor, whatever else the machine does
  CHECK(spent < 4);
}
void checkFilm(void) {
  if (!getenv("CHECKMEDIA_HTTP")) {
    NSLog(@"Film: SKIPPED, for want of the plugin \"video\"");
    return;
  }
  dumb();
  inBetween();
  hostile();
  renditions();
  file();
  passes();
  limits();
  variables();
  late();
}
// HEAR=0: a second and a half of the first language. HEAR=1: a second of it, and the rest in the other one. check.py listens.
void hearFilm(void) {
  AVPlayer *p = player(served(@"/master.m3u8"), nil);
  AVMediaSelectionGroup *sounds = [p.currentItem.asset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible];
  BOOL other = atoi(getenv("HEAR"));
  if (sounds.options.count < 2) return;
  [p play];
  WAIT(CMTimeGetSeconds(p.currentTime) > (other ? 1 : 1.5));
  if (!other) return;
  [p.currentItem selectMediaOption:sounds.options[1] inMediaSelectionGroup:sounds];
  WAIT(CMTimeGetSeconds(p.currentTime) > 2.8);
}
