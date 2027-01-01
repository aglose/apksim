// Films as files: opened, edited and written again without touching their samples.
#import "Check.h"
#include <sys/stat.h>
#include <unistd.h>

static CMTimeRange span(double from, double lasts) { return CMTimeRangeMake(CMTimeMakeWithSeconds(from, 600), CMTimeMakeWithSeconds(lasts, 600)); }
static NSData *bytes(NSURL *u) { return [NSData dataWithContentsOfURL:u]; }
static BOOL has(NSData *d, const char *text) { return [d rangeOfData:[NSData dataWithBytes:text length:strlen(text)] options:0 range:NSMakeRange(0, d.length)].length > 0; }
static int count(AVAsset *a, AVMediaType kind, double *first, double *last) { return samples(a, [a tracksWithMediaType:kind].firstObject, first, last); }
static AVAsset *again(NSURL *u) { return [AVURLAsset URLAssetWithURL:u options:nil]; }

void check_opens(void) {
  double a, b;
  NSURL *u = film(@"opens.mov", AVFileTypeQuickTimeMovie, 10, 0.1, YES);
  AVMovie *m = [AVMovie movieWithURL:u options:nil];
  SAME(m.URL, u);
  INT(m.tracks.count, 2);
  NEAR(CMTimeGetSeconds(m.duration), 1, 1e-6);
  AVMovieTrack *v = [m tracksWithMediaType:AVMediaTypeVideo].firstObject;
  CHECK([v isKindOfClass:AVMovieTrack.class]);
  CHECK(v.asset == m);
  CHECK(v.selfContained);
  INT(v.formatDescriptions.count, 1);
  NEAR(CMTimeGetSeconds(v.mediaDecodeTimeRange.duration), 1, 1e-6);
  NEAR(CMTimeGetSeconds(v.mediaPresentationTimeRange.start), 0, 1e-6);
  INT(count(m, AVMediaTypeVideo, &a, &b), 10);
  NEAR(b, 0.9, 1e-6);
  CHECK(!m.canContainMovieFragments && !m.containsMovieFragments);
  CHECK([m isCompatibleWithFileType:AVFileTypeQuickTimeMovie]);
  CHECK(![m isCompatibleWithFileType:AVFileTypeMPEG4]);  // its sound is PCM
  CHECK(![m isCompatibleWithFileType:AVFileTypeWAVE]);
  CHECK([AVMovie.movieTypes containsObject:AVFileTypeQuickTimeMovie]);
  __block NSArray *got = nil;
  [m loadTracksWithMediaType:AVMediaTypeAudio completionHandler:^(NSArray<AVMovieTrack *> *all, NSError *e) { dispatch_async(dispatch_get_main_queue(), ^{ got = all; }); }];
  WAIT(got);
  INT(got.count, 1);

  AVMovie *d = [AVMovie movieWithData:bytes(u) options:nil];
  CHECK(!d.URL && d.data.length);
  INT(count(d, AVMediaTypeVideo, &a, &b), 10);
  NSError *e = nil;
  CHECK(![d movieHeaderWithFileType:AVFileTypeQuickTimeMovie error:&e]);  // its samples are in no file
  INT(e.code, AVErrorOperationNotSupportedForAsset);

  NSURL *bad = place(@"bad.mov");
  [[@"no film at all" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:bad atomically:YES];
  CHECK(![[AVMutableMovie alloc] initWithURL:bad options:nil error:&e]);
  CHECK(e != nil);
  INT([AVMovie movieWithURL:bad options:nil].tracks.count, 0);
  CHECK(![[AVMutableMovie alloc] initWithData:NSData.data options:nil error:&e]);
}

void check_edits(void) {
  double a, b;
  NSError *e = nil;
  NSURL *u = film(@"edits.mov", AVFileTypeQuickTimeMovie, 10, 0.1, YES);
  NSData *before = bytes(u);
  AVMutableMovie *m = [AVMutableMovie movieWithURL:u options:nil error:&e];
  SAME(e, nil);
  CHECK(!m.modified);
  AVMutableMovieTrack *v = [m tracksWithMediaType:AVMediaTypeVideo].firstObject, *s = [m tracksWithMediaType:AVMediaTypeAudio].firstObject;
  CHECK([v isKindOfClass:AVMutableMovieTrack.class] && v.asset == m);
  [m removeTimeRange:span(0.2, 0.3)];
  CHECK(m.modified && v.modified);
  NEAR(CMTimeGetSeconds(m.duration), 0.7, 1e-6);
  NEAR(CMTimeGetSeconds(v.timeRange.duration), 0.7, 1e-6);
  INT(v.segments.count, 2);
  NEAR(CMTimeGetSeconds(v.segments[1].timeMapping.source.start), 0.5, 1e-6);
  v.preferredTransform = CGAffineTransformMake(0, 1, -1, 0, 48, 0);
  v.naturalSize = CGSizeMake(128, 96);
  v.layer = -3;
  v.cleanApertureDimensions = CGSizeMake(120, 90);
  s.preferredVolume = 0.5;
  s.languageCode = @"fra";
  s.extendedLanguageTag = @"fr-CA";
  s.alternateGroupID = 7;
  m.preferredRate = 2;
  m.preferredVolume = 0.25;
  AVMutableMetadataItem *title = [AVMutableMetadataItem metadataItem];
  title.identifier = AVMetadataCommonIdentifierTitle;
  title.value = @"Cut";
  m.metadata = @[ title ];
  int played = count(m, AVMediaTypeVideo, &a, &b);
  CHECK(played >= 7);

  // Into its own file: the samples stay, and the movie that is open goes on with them.
  CHECK([m writeMovieHeaderToURL:u fileType:AVFileTypeQuickTimeMovie options:AVMovieWritingAddMovieHeaderToDestination error:&e]);
  SAME(e, nil);
  CHECK(!m.modified && !v.modified);
  NSData *after = bytes(u);
  CHECK(after.length > before.length);
  for (int i = 0; i < 2; i++) {
    AVAsset *r = i ? [AVMovie movieWithURL:u options:nil] : again(u);
    INT(r.tracks.count, 2);
    NEAR(CMTimeGetSeconds(r.duration), 0.7, 2e-3);
    AVAssetTrack *rv = [r tracksWithMediaType:AVMediaTypeVideo].firstObject, *rs = [r tracksWithMediaType:AVMediaTypeAudio].firstObject;
    INT(rv.trackID, v.trackID);
    CHECK(rv.selfContained);
    CHECK(CGAffineTransformEqualToTransform(rv.preferredTransform, v.preferredTransform));
    NEAR(rv.naturalSize.width, 128, 0.01);
    NEAR(rs.preferredVolume, 0.5, 0.01);
    SAME(rs.languageCode, @"fra");
    SAME(rs.extendedLanguageTag, @"fr-CA");
    NEAR(r.preferredRate, 2, 1e-3);
    NEAR(r.preferredVolume, 0.25, 0.01);
    SAME([AVMetadataItem metadataItemsFromArray:r.commonMetadata filteredByIdentifier:AVMetadataCommonIdentifierTitle].firstObject.stringValue, @"Cut");
    double from, to;
    CHECK(samples(r, rv, &from, &to) >= 7);
    NEAR(to, 0.6, 2e-3);
    NEAR(samples(r, rs, &from, &to), 5600, 30);
    if (i) INT([(AVMovieTrack *)rs alternateGroupID], 7);
  }
  INT(count(m, AVMediaTypeVideo, &a, &b), played);
  AVMutableMovie *n = [AVMutableMovie movieWithURL:u options:nil error:NULL];
  AVMutableMovieTrack *nv = [n tracksWithMediaType:AVMediaTypeVideo].firstObject;
  NEAR(nv.cleanApertureDimensions.width, 120, 0.01);
  NEAR(nv.encodedPixelsDimensions.width, 128, 0.01);

  // Slower, a hole, and once more into the same file.
  [m removeTrack:s];
  INT(m.tracks.count, 1);
  [m scaleTimeRange:span(0, 0.7) toDuration:CMTimeMake(14, 10)];
  [v insertEmptyTimeRange:span(0, 0.5)];
  NEAR(CMTimeGetSeconds(m.duration), 1.9, 1e-6);
  CHECK([m writeMovieHeaderToURL:u fileType:AVFileTypeQuickTimeMovie options:0 error:&e]);
  AVAsset *r = again(u);
  INT(r.tracks.count, 1);
  NEAR(CMTimeGetSeconds(r.duration), 1.9, 5e-3);
  CHECK(count(r, AVMediaTypeVideo, &a, &b) >= 7);
  NEAR(b, 1.7, 5e-3);
  NSRange samplesOf = NSMakeRange(48, 400);
  SAME([before subdataWithRange:samplesOf], [bytes(u) subdataWithRange:samplesOf]);

  AVMutableMovie *copy = [m mutableCopy];
  [copy removeTimeRange:span(0, 1)];
  NEAR(CMTimeGetSeconds(m.duration), 1.9, 1e-6);
  NEAR(CMTimeGetSeconds(copy.duration), 0.9, 1e-6);
}

void check_refers(void) {
  double a, b;
  NSError *e = nil;
  NSURL *u = film(@"refers.mov", AVFileTypeQuickTimeMovie, 10, 0.1, YES), *to = place(@"reference.mov"), *near = place(@"near.mov");
  AVMutableMovie *m = [AVMutableMovie movieWithURL:u options:nil error:&e];
  CHECK(![m writeMovieHeaderToURL:u fileType:AVFileTypeQuickTimeMovie options:AVMovieWritingTruncateDestinationToMovieHeaderOnly error:&e]);  // that would be the end of its samples
  INT(e.code, AVErrorOperationNotAllowed);
  CHECK(![m writeMovieHeaderToURL:to fileType:AVFileTypeMPEG4 options:0 error:&e]);  // with PCM
  [m removeTimeRange:span(0, 0.5)];
  CHECK([m writeMovieHeaderToURL:to fileType:AVFileTypeQuickTimeMovie options:AVMovieWritingTruncateDestinationToMovieHeaderOnly error:&e]);
  SAME(e, nil);
  CHECK(bytes(to).length < 6000 && has(bytes(to), "file:///"));
  AVAsset *r = again(to);
  NEAR(CMTimeGetSeconds(r.duration), 0.5, 2e-3);
  CHECK(!r.tracks.firstObject.selfContained);
  CHECK(count(r, AVMediaTypeVideo, &a, &b) >= 5);
  NEAR(b, 0.4, 2e-3);
  NEAR(count(r, AVMediaTypeAudio, &a, &b), 4000, 30);

  for (AVMutableMovieTrack *t in m.tracks) t.sampleReferenceBaseURL = u.URLByDeletingLastPathComponent;
  CHECK([m writeMovieHeaderToURL:near fileType:AVFileTypeQuickTimeMovie options:0 error:&e]);
  CHECK(!has(bytes(near), "file:///") && has(bytes(near), "refers.mov"));
  CHECK(count(again(near), AVMediaTypeVideo, &a, &b) >= 5);

  // A header of a header leads to the same samples; an app can forbid that.
  NSData *d = [[AVMovie movieWithURL:to options:nil] movieHeaderWithFileType:AVFileTypeQuickTimeMovie error:&e];
  SAME(e, nil);
  CHECK(count([AVMovie movieWithData:d options:nil], AVMediaTypeVideo, &a, &b) >= 5);
  AVMovie *none = [AVMovie movieWithURL:to options:@{AVMovieReferenceRestrictionsKey : @(AVAssetReferenceRestrictionForbidLocalReferenceToLocal)}];
  INT(none.tracks.count, 0);
  INT([none statusOfValueForKey:@"tracks" error:&e], AVKeyValueStatusFailed);
  [NSFileManager.defaultManager removeItemAtURL:u error:NULL];
  INT(count(again(to), AVMediaTypeVideo, &a, &b), -1);
}

void check_adds(void) {
  double a, b;
  NSError *e = nil;
  NSURL *u = film(@"adds.mov", AVFileTypeQuickTimeMovie, 10, 0.1, YES), *to = place(@"store.mov");
  AVMutableMovie *m = [AVMutableMovie movieWithSettingsFromMovie:nil options:nil error:&e];
  AVAsset *from = again(u);
  CHECK(![m insertTimeRange:span(0, 1) ofAsset:from atTime:kCMTimeZero copySampleData:YES error:&e]);  // where to?
  CHECK(e != nil);
  m.defaultMediaDataStorage = [[AVMediaDataStorage alloc] initWithURL:to options:nil];
  SAME(m.defaultMediaDataStorage.URL, to);
  CHECK([m insertTimeRange:span(0.2, 0.5) ofAsset:from atTime:kCMTimeZero copySampleData:YES error:&e]);
  SAME(e, nil);
  CHECK([m insertTimeRange:span(0, 0.3) ofAsset:from atTime:kCMTimeInvalid copySampleData:YES error:&e]);
  SAME(e, nil);
  INT(m.tracks.count, 2);
  NEAR(CMTimeGetSeconds(m.duration), 0.8, 2e-3);
  [NSFileManager.defaultManager removeItemAtURL:u error:NULL];  // nothing of it is needed any more
  CHECK([m writeMovieHeaderToURL:to fileType:AVFileTypeQuickTimeMovie options:0 error:&e]);
  SAME(e, nil);
  AVAsset *r = again(to);
  INT(r.tracks.count, 2);
  NEAR(CMTimeGetSeconds(r.duration), 0.8, 5e-3);
  CHECK(count(r, AVMediaTypeVideo, &a, &b) >= 8);
  NEAR(b, 0.7, 5e-3);
  NEAR(count(r, AVMediaTypeAudio, &a, &b), 6400, 60);
  CHECK(r.tracks.firstObject.selfContained);

  // Samples of the app's own, behind those that are there.
  AVMutableMovieTrack *s = [m tracksWithMediaType:AVMediaTypeAudio].firstObject;
  AVMutableMovieTrack *new = [m addMutableTrackWithMediaType:AVMediaTypeAudio copySettingsFromTrack:s options:nil];
  CMTime when, shown;
  for (int i = 0; i < 3; i++) {
    CMSampleBufferRef one = sound(CMTimeMake(800 * i, 8000), 800);
    CHECK([new appendSampleBuffer:one decodeTime:&when presentationTime:&shown error:&e]);
    CFRelease(one);
    NEAR(CMTimeGetSeconds(when), i * 0.1, 1e-6);
    NEAR(CMTimeGetSeconds(shown), i * 0.1, 1e-6);
  }
  NEAR(CMTimeGetSeconds(new.timeRange.duration), 0, 0);  // that is media, and not part of the film so far
  NEAR(CMTimeGetSeconds(new.mediaPresentationTimeRange.duration), 0.3, 1e-6);
  CHECK(![new insertMediaTimeRange:span(5, 1) intoTimeRange:span(0, 1)]);
  CHECK([new insertMediaTimeRange:span(0.1, 0.2) intoTimeRange:CMTimeRangeMake(kCMTimeInvalid, CMTimeMake(2, 10))]);
  NEAR(CMTimeGetSeconds(new.timeRange.duration), 0.2, 1e-6);
  NEAR(samples(m, new, &a, &b), 1600, 2);

  // Compressed pictures: read from one film and appended to another.
  NSURL *two = film(@"two.mov", AVFileTypeQuickTimeMovie, 6, 0.1, NO);
  AVAsset *other = again(two);
  AVMutableMovie *n = [AVMutableMovie movieWithSettingsFromMovie:m options:nil error:&e];
  AVMutableMovieTrack *v = [n addMutableTracksCopyingSettingsFromTracks:other.tracks options:nil].firstObject;
  AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:other error:NULL];
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:other.tracks.firstObject outputSettings:nil];
  [reader addOutput:o];
  [reader startReading];
  CMSampleBufferRef one = [o copyNextSampleBuffer];
  CHECK(![v appendSampleBuffer:one decodeTime:NULL presentationTime:NULL error:&e]);
  NSURL *third = place(@"third.mov");
  v.mediaDataStorage = [[AVMediaDataStorage alloc] initWithURL:third options:nil];
  for (; one; one = [o copyNextSampleBuffer]) {
    if (CMSampleBufferGetNumSamples(one)) CHECK([v appendSampleBuffer:one decodeTime:NULL presentationTime:NULL error:&e]);
    CFRelease(one);
  }
  CHECK([v insertMediaTimeRange:v.mediaPresentationTimeRange intoTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMultiply(v.mediaPresentationTimeRange.duration, 2))]);
  CHECK([n writeMovieHeaderToURL:third fileType:AVFileTypeQuickTimeMovie options:0 error:&e]);
  SAME(e, nil);
  r = again(third);
  INT(count(r, AVMediaTypeVideo, &a, &b), 6);
  NEAR(CMTimeGetSeconds(r.duration), 1.2, 5e-3);
  NEAR(b, 1.0, 5e-3);
}

@interface Pieces : NSObject <AVAssetWriterDelegate>
@property (nonatomic, readonly) NSMutableArray<NSData *> *all;
@end
@implementation Pieces
- (instancetype)init {
  if ((self = [super init])) _all = [NSMutableArray array];
  return self;
}
- (void)assetWriter:(AVAssetWriter *)writer didOutputSegmentData:(NSData *)data segmentType:(AVAssetSegmentType)type {
  @synchronized(self) {
    [_all addObject:data];
  }
}
@end
void check_grows(void) {
  Pieces *p = [Pieces new];
  AVAssetWriter *w = [[AVAssetWriter alloc] initWithContentType:UTTypeMPEG4Movie];
  w.outputFileTypeProfile = AVFileTypeProfileMPEG4AppleHLS;
  w.preferredOutputSegmentInterval = CMTimeMake(1, 1);
  w.initialSegmentStartTime = kCMTimeZero;
  w.delegate = p;
  AVAssetWriterInput *v = pictures();
  AVAssetWriterInputPixelBufferAdaptor *put = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
  [w addInput:v];
  CHECK([w startWriting]);
  [w startSessionAtSourceTime:kCMTimeZero];
  for (int i = 0; i < 12; i++) {
    CVPixelBufferRef one = shade(i * 20);
    CHECK([put appendPixelBuffer:one withPresentationTime:CMTimeMake(i, 4)]);
    CVPixelBufferRelease(one);
  }
  __block BOOL done = NO;
  [w finishWritingWithCompletionHandler:^{ dispatch_async(dispatch_get_main_queue(), ^{ done = YES; }); }];
  WAIT(done);
  CHECK(p.all.count >= 4);
  if (p.all.count < 4) return;

  NSURL *u = place(@"grows.mp4");
  NSMutableData *d = [p.all[0] mutableCopy];
  [d appendData:p.all[1]];
  [d writeToURL:u atomically:NO];
  AVFragmentedMovie *m = [[AVFragmentedMovie alloc] initWithURL:u options:nil];
  AVFragmentedAsset *f = [AVFragmentedAsset fragmentedAssetWithURL:u options:nil];
  NEAR(CMTimeGetSeconds(m.duration), 1, 0.01);
  NEAR(CMTimeGetSeconds(f.duration), 1, 0.01);
  CHECK(m.canContainMovieFragments && m.containsMovieFragments && f.canContainFragments && f.containsFragments);
  CHECK([m.tracks.firstObject isKindOfClass:AVFragmentedMovieTrack.class]);
  CHECK([f.tracks.firstObject isKindOfClass:AVFragmentedAssetTrack.class]);
  AVFragmentedMovieMinder *minder = [[AVFragmentedMovieMinder alloc] initWithMovie:m mindingInterval:0.1];
  AVFragmentedAssetMinder *other = [[AVFragmentedAssetMinder alloc] initWithAsset:f mindingInterval:0.1];
  INT(minder.movies.count, 1);
  CHECK(m.associatedWithFragmentMinder && f.associatedWithFragmentMinder);
  __block int longer = 0, whole = 0;
  id one = [NSNotificationCenter.defaultCenter addObserverForName:AVAssetDurationDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) { longer++; CHECK(NSThread.isMainThread); }];
  id two = [NSNotificationCenter.defaultCenter addObserverForName:AVAssetWasDefragmentedNotification object:m queue:nil usingBlock:^(NSNotification *n) { whole++; }];
  AVAssetTrack *track = m.tracks.firstObject;
  NSFileHandle *h = [NSFileHandle fileHandleForWritingToURL:u error:NULL];
  [h seekToEndOfFile];
  [h writeData:p.all[2]];
  WAIT(longer == 2);
  NEAR(CMTimeGetSeconds(m.duration), 2, 0.01);
  NEAR(CMTimeGetSeconds(f.duration), 2, 0.01);
  CHECK(m.tracks.firstObject == track);
  NEAR(CMTimeGetSeconds(track.timeRange.duration), 2, 0.01);
  double a, b;
  INT(samples(m, track, &a, &b), 8);

  // Edited as a movie: its header then says all, and nothing can follow.
  [other removeFragmentedAsset:f];
  CHECK(!f.associatedWithFragmentMinder);
  AVMutableMovie *edit = [AVMutableMovie movieWithURL:u options:nil error:NULL];
  [edit removeTimeRange:span(1, 1)];
  NSError *e = nil;
  CHECK([edit writeMovieHeaderToURL:u fileType:AVFileTypeMPEG4 options:0 error:&e]);
  SAME(e, nil);
  WAIT(whole == 1);
  CHECK(!m.canContainMovieFragments && !m.containsMovieFragments);
  NEAR(CMTimeGetSeconds(m.duration), 1, 0.01);
  AVAsset *r = again(u);
  INT(samples(edit, edit.tracks.firstObject, &a, &b), samples(r, r.tracks.firstObject, &a, &b));
  NEAR(CMTimeGetSeconds(f.duration), 2, 0.01);  // nobody minds it
  [NSNotificationCenter.defaultCenter removeObserver:one];
  [NSNotificationCenter.defaultCenter removeObserver:two];
}

// ---- Files and tracks that are not as usual ----
static uint32_t big(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static void put(uint8_t *p, uint32_t v) { p[0] = (uint8_t)(v >> 24), p[1] = (uint8_t)(v >> 16), p[2] = (uint8_t)(v >> 8), p[3] = (uint8_t)v; }
static NSData *plain(AVAsset *a) {  // the bytes of all samples of its first track
  AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:NULL];
  if (!r || !a.tracks.count) return nil;
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:a.tracks.firstObject outputSettings:nil];
  [r addOutput:o];
  [r startReading];
  NSMutableData *all = [NSMutableData data];
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) {
    CMBlockBufferRef d = CMSampleBufferGetDataBuffer(b);
    NSUInteger at = all.length, n = d ? CMBlockBufferGetDataLength(d) : 0;
    all.length += n;
    if (n) CMBlockBufferCopyDataBytes(d, 0, n, (uint8_t *)all.mutableBytes + at);
  }
  return all;
}
// The same film with its samples at the very beginning: a box of samples with a header of 8 bytes, and the description. nil: it is not laid out as film() does it.
static NSData *bare(NSData *whole) {
  const uint8_t *p = whole.bytes;
  NSData *samples = nil;
  NSMutableData *moov = nil;
  uint32_t was = 0;
  for (NSUInteger at = 0; at + 16 <= whole.length;) {
    uint32_t size = big(p + at), head = size == 1 ? 16 : 8;
    if (size == 1) size = big(p + at + 12);
    if (size < 8 || size > whole.length - at) break;
    NSData *d = [whole subdataWithRange:NSMakeRange(at + head, size - head)];
    if (!memcmp(p + at + 4, "mdat", 4)) samples = d, was = (uint32_t)at + head;
    if (!memcmp(p + at + 4, "moov", 4)) moov = [[whole subdataWithRange:NSMakeRange(at, size)] mutableCopy];
    at += size;
  }
  if (!samples || !moov) return nil;
  uint8_t *m = moov.mutableBytes;
  for (NSUInteger i = 0; i + 16 <= moov.length; i++) {
    BOOL wide = !memcmp(m + i, "co64", 4);
    if (!wide && memcmp(m + i, "stco", 4)) continue;
    uint32_t n = big(m + i + 8);
    for (uint32_t k = 0; k < n; k++) {
      uint8_t *one = m + i + 12 + k * (wide ? 8 : 4) + (wide ? 4 : 0);
      put(one, big(one) - was + 8);
    }
  }
  uint8_t head[8] = {0, 0, 0, 0, 'm', 'd', 'a', 't'};
  put(head, (uint32_t)samples.length + 8);
  NSMutableData *all = [NSMutableData dataWithBytes:head length:8];
  [all appendData:samples];
  [all appendData:moov];
  return all;
}
void check_corners(void) {
  double a, b;
  NSError *e = nil;
  NSURL *u = film(@"corners.mov", AVFileTypeQuickTimeMovie, 10, 0.1, NO);

  // A track that nothing was appended to, and one that is empty in a film that is written.
  AVMutableMovie *m = [AVMutableMovie movieWithURL:u options:nil error:&e];
  AVMutableMovieTrack *v = m.tracks.firstObject;
  NEAR(CMTimeGetSeconds(v.mediaPresentationTimeRange.duration), 1, 1e-3);
  NEAR(CMTimeGetSeconds(v.mediaDecodeTimeRange.duration), 1, 1e-3);
  CHECK([v insertMediaTimeRange:span(0, 0.5) intoTimeRange:CMTimeRangeMake(kCMTimeInvalid, CMTimeMake(2, 1))]);
  NEAR(CMTimeGetSeconds(m.duration), 3, 5e-3);  // at the end, and slower
  AVMutableMovieTrack *none = [m addMutableTrackWithMediaType:AVMediaTypeAudio copySettingsFromTrack:nil options:nil];
  CHECK(CMTIMERANGE_IS_EMPTY(none.mediaPresentationTimeRange) && CMTIMERANGE_IS_EMPTY(none.mediaDecodeTimeRange));
  CHECK(![none insertMediaTimeRange:span(0, 1) intoTimeRange:span(0, 1)]);
  CHECK([m movieHeaderWithFileType:AVFileTypeQuickTimeMovie error:&e].length);
  SAME(e, nil);

  // A few bytes behind the last box: what is written there would not be found again, and the old header would be gone.
  NSURL *odd = place(@"odd.mov");
  NSMutableData *d = [bytes(u) mutableCopy];
  [d appendBytes:"\1\2\3" length:3];
  [d writeToURL:odd atomically:NO];
  m = [AVMutableMovie movieWithURL:odd options:nil error:&e];
  CHECK(![m writeMovieHeaderToURL:odd fileType:AVFileTypeQuickTimeMovie options:0 error:&e]);
  INT(e.code, AVErrorFileFormatNotRecognized);
  m.defaultMediaDataStorage = [[AVMediaDataStorage alloc] initWithURL:odd options:nil];
  CHECK(![m insertTimeRange:span(0, 1) ofAsset:again(u) atTime:kCMTimeZero copySampleData:YES error:&e]);
  SAME(bytes(odd), d);

  // Samples right behind a short header.
  NSURL *first = place(@"first.mov");
  NSData *made = bare(bytes(u));
  CHECK(made != nil);
  [made writeToURL:first atomically:NO];
  NSData *right = plain(again(u));
  CHECK(right.length > 100);
  SAME(plain(again(first)), right);
  SAME(plain([AVMovie movieWithURL:first options:nil]), right);

  // A header alone, over the one that is there: at once or not at all.
  NSURL *to = place(@"alone.mov");
  AVMovieWritingOptions alone = AVMovieWritingTruncateDestinationToMovieHeaderOnly;
  m = [AVMutableMovie movieWithURL:u options:nil error:&e];
  AVMutableMetadataItem *title = [AVMutableMetadataItem metadataItem];
  title.identifier = AVMetadataCommonIdentifierTitle;
  title.value = [@"" stringByPaddingToLength:3000 withString:@"long " startingAtIndex:0];
  m.metadata = @[ title ];
  CHECK([m writeMovieHeaderToURL:to fileType:AVFileTypeQuickTimeMovie options:alone error:&e]);
  chmod(to.fileSystemRepresentation, 0600);
  NSData *before = bytes(to);
  NSURL *kept = place(@"kept.mov");  // the same file under another name: what is written over it is seen there
  CHECK(!link(to.fileSystemRepresentation, kept.fileSystemRepresentation));
  m.preferredRate = 2;
  CHECK([m writeMovieHeaderToURL:to fileType:AVFileTypeQuickTimeMovie options:alone error:&e]);
  SAME(bytes(kept), before);
  CHECK(![bytes(to) isEqual:before]);
  for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:NSTemporaryDirectory() error:NULL]) CHECK(![name hasPrefix:@".header."]);

  // The film that is open goes on, though its own file is another one now, and shorter.
  AVMutableMovie *n = [AVMutableMovie movieWithURL:to options:nil error:&e];
  n.metadata = @[];
  CHECK([n writeMovieHeaderToURL:to fileType:AVFileTypeQuickTimeMovie options:alone error:&e]);
  CHECK(bytes(to).length < before.length - 2000);
  struct stat st;
  CHECK(!stat(to.fileSystemRepresentation, &st));
  INT(st.st_mode & 0777, 0600);
  INT(count(n, AVMediaTypeVideo, &a, &b), 10);
  [n removeTimeRange:span(0, 0.5)];
  CHECK([n writeMovieHeaderToURL:to fileType:AVFileTypeQuickTimeMovie options:alone error:&e]);
  NEAR(CMTimeGetSeconds(again(to).duration), 0.5, 2e-3);

  // Instructions for a track that there is not: what is left is the ground.
  AVMutableVideoComposition *c = [AVMutableVideoComposition videoComposition];
  c.renderSize = CGSizeMake(16, 16);
  c.frameDuration = CMTimeMake(1, 10);
  AVMutableVideoCompositionInstruction *how = [AVMutableVideoCompositionInstruction videoCompositionInstruction];
  how.timeRange = span(0, 1);
  how.backgroundColor = UIColor.redColor.CGColor;
  AVMutableVideoCompositionLayerInstruction *l = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstruction];
  l.trackID = 99;
  how.layerInstructions = @[ l ];
  c.instructions = @[ how ];
  AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:again(u)];
  g.videoComposition = c;
  CGImageRef image = [g copyCGImageAtTime:CMTimeMake(1, 10) actualTime:NULL error:&e];
  CHECK(image && CGImageGetWidth(image) == 16);
  CGImageRelease(image);
}
