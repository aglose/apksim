// What files say about themselves, and what is wrong with those that cannot be played.
#import "Clips.h"

static NSString *code(uint32_t c) { return F(@"%c%c%c%c", c >> 24, c >> 16 & 255, c >> 8 & 255, c & 255); }

void check_tracks(void) {
  AVURLAsset *film = [AVURLAsset URLAssetWithURL:clip(@"film.mp4") options:nil];
  INT([film statusOfValueForKey:@"duration" error:NULL], AVKeyValueStatusUnknown);
  __block BOOL loaded = NO, onMain = YES;
  [film loadValuesAsynchronouslyForKeys:@[ @"duration", @"tracks" ] completionHandler:^{
    onMain = NSThread.isMainThread;
    loaded = YES;
  }];
  WAIT(loaded);
  CHECK(!onMain);
  NSError *error = [NSError errorWithDomain:@"before" code:1 userInfo:nil];
  INT([film statusOfValueForKey:@"duration" error:&error], AVKeyValueStatusLoaded);
  CHECK(!error);
  NEAR(CMTimeGetSeconds(film.duration), 3, 0.05);
  CHECK(film.playable && !film.hasProtectedContent && film.exportable);
  INT(film.tracks.count, 2);

  AVAssetTrack *v = [film tracksWithMediaType:AVMediaTypeVideo].firstObject;
  SAME(v.mediaType, AVMediaTypeVideo);
  CHECK(CGSizeEqualToSize(v.naturalSize, CGSizeMake(160, 90)));
  CHECK(CGAffineTransformIsIdentity(v.preferredTransform));
  NEAR(v.nominalFrameRate, 25, 0.5);
  NEAR(CMTimeGetSeconds(v.minFrameDuration), 0.04, 0.001);
  CHECK(v.estimatedDataRate > 1000 && v.totalSampleDataLength > 100);
  NEAR(CMTimeGetSeconds(v.timeRange.duration), 3, 0.05);
  CHECK([v hasMediaCharacteristic:AVMediaCharacteristicVisual] && ![v hasMediaCharacteristic:AVMediaCharacteristicAudible]);
  CHECK(v.asset == film && [film trackWithTrackID:v.trackID] == v && ![film trackWithTrackID:77]);
  CMFormatDescriptionRef d = (__bridge CMFormatDescriptionRef)v.formatDescriptions.firstObject;
  SAME(code(CMFormatDescriptionGetMediaSubType(d)), @"avc1");
  INT(CMVideoFormatDescriptionGetDimensions(d).width, 160);
  NSDictionary *atoms = (__bridge NSDictionary *)CMFormatDescriptionGetExtension(d, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
  CHECK([atoms[@"avcC"] length] > 8);

  AVAssetTrack *s = [film tracksWithMediaCharacteristic:AVMediaCharacteristicAudible].firstObject;
  SAME(s.mediaType, AVMediaTypeAudio);
  SAME(s.languageCode, @"deu");
  d = (__bridge CMFormatDescriptionRef)s.formatDescriptions.firstObject;
  const AudioStreamBasicDescription *a = CMAudioFormatDescriptionGetStreamBasicDescription(d);
  SAME(code(a->mFormatID), @"aac ");
  INT(a->mSampleRate, s.naturalTimeScale);

  __block NSArray *got;
  __block NSError *none;
  [film loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *e) {
    none = e;
    got = tracks;
  }];
  WAIT(got);
  CHECK(got.firstObject == v && !none);

  AVAssetTrack *turned = [[AVURLAsset assetWithURL:clip(@"turned.mov")] tracksWithMediaType:AVMediaTypeVideo].firstObject;
  CGAffineTransform t = turned.preferredTransform;
  CHECK(t.a == 0 && t.b == 1 && t.c == -1 && t.d == 0);
  NEAR(CMTimeGetSeconds([AVAsset assetWithURL:clip(@"pieces.mp4")].duration), 2, 0.1);
  CHECK([AVAsset assetWithURL:clip(@"hevc.mp4")].playable);
  NEAR(CMTimeGetSeconds([AVAsset assetWithURL:clip(@"sound.flac")].duration), 1, 0.01);
  CHECK([AVURLAsset isPlayableExtendedMIMEType:@"video/mp4; codecs=\"avc1.42E01E, mp4a.40.2\""]);
  CHECK(![AVURLAsset isPlayableExtendedMIMEType:@"video/mp4; codecs=\"vp09.00.10.08\""] && ![AVURLAsset isPlayableExtendedMIMEType:@"video/webm"]);
}

static void fails(NSURL *url, NSString *domain, NSInteger number) {
  AVPlayer *p = [AVPlayer playerWithURL:url];
  Diary *diary = [Diary new];
  [diary watch:p.currentItem keys:@[ @"status" ]];
  [p play];
  WAIT(diary.lines.count);
  SAME(diary.lines, @[ @"status 2" ]);
  [diary stop];
  check_result([p.currentItem.error.domain isEqual:domain] && p.currentItem.error.code == number, __FILE__, __LINE__, F(@"%@ ends with %@", url, p.currentItem.error));
  INT(p.timeControlStatus, AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate);
  __block int finished = -1;
  [p seekToTime:at(1) completionHandler:^(BOOL f) { finished = f; }];
  WAIT(finished >= 0);
  INT(finished, 0);
}
void check_failures(void) {
  fails(clip(@"unknown.mp4"), AVFoundationErrorDomain, AVErrorDecoderNotFound);
  fails(clip(@"locked.mp4"), AVFoundationErrorDomain, AVErrorContentIsProtected);
  fails(clip(@"Info.plist"), AVFoundationErrorDomain, AVErrorFileFormatNotRecognized);
  fails(clip(@"absent.mp4"), NSURLErrorDomain, NSURLErrorFileDoesNotExist);
  fails(remote(@"absent.mp4"), NSURLErrorDomain, NSURLErrorFileDoesNotExist);
  fails(remote(@"forbidden.mp4"), NSURLErrorDomain, NSURLErrorNoPermissionsToReadFile);
  fails(remote(@"live.m3u8"), NSURLErrorDomain, NSURLErrorFileDoesNotExist);  // its segment; streams that play are in CheckVideo
  fails([NSURL URLWithString:@"http://127.0.0.1:1/film.mp4"], NSURLErrorDomain, NSURLErrorCannotConnectToHost);
  NSError *error;
  AVAsset *missing = [AVAsset assetWithURL:clip(@"absent.mp4")];
  INT(missing.tracks.count, 0);
  INT([missing statusOfValueForKey:@"tracks" error:&error], AVKeyValueStatusFailed);
  INT(error.code, NSURLErrorFileDoesNotExist);
  __block NSError *told;
  [missing loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray *tracks, NSError *e) { told = e; }];
  WAIT(told);
  AVURLAsset *slow = [AVURLAsset assetWithURL:remote(@"slow/film.mp4")];
  __block BOOL over = NO;
  [slow loadValuesAsynchronouslyForKeys:@[ @"duration" ] completionHandler:^{ over = YES; }];
  [slow cancelLoading];
  WAIT(over);
  INT([slow statusOfValueForKey:@"duration" error:&error], AVKeyValueStatusCancelled);
}

void check_pictures(void) {
  AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVAsset assetWithURL:clip(@"film.mp4")]];
  NSError *error;
  CHECK(![g copyCGImageAtTime:at(1) actualTime:NULL error:&error]);
  INT(error.code, AVErrorDecoderNotFound);
  NSMutableArray *got = [NSMutableArray array];
  [g generateCGImagesAsynchronouslyForTimes:@[ [NSValue valueWithCMTime:at(0)], [NSValue valueWithCMTime:at(1)] ]
                          completionHandler:^(CMTime asked, CGImageRef image, CMTime actual, AVAssetImageGeneratorResult result, NSError *e) {
                            @synchronized(got) {
                              [got addObject:F(@"%g %d %ld %ld", CMTimeGetSeconds(asked), image != NULL, (long)result, (long)e.code)];
                            }
                          }];
  WAIT(got.count == 2);
  SAME(got, (@[ @"0 0 1 -11833", @"1 0 1 -11833" ]));
  g = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVAsset assetWithURL:clip(@"sound.m4a")]];
  CHECK(![g copyCGImageAtTime:at(0) actualTime:NULL error:&error]);
  INT(error.code, AVErrorNoImageAtTime);
}
