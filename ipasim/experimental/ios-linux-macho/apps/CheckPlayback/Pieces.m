// Films that are written in pieces: for a delegate, and to a file that can be read while it grows.
#import "Check.h"

@interface Pieces : NSObject <AVAssetWriterDelegate> {
 @public
  NSMutableArray<NSData *> *all;
  NSMutableArray<AVAssetSegmentReport *> *reports;
}
@end
@implementation Pieces
- (instancetype)init {
  if ((self = [super init])) all = [NSMutableArray array], reports = [NSMutableArray array];
  return self;
}
- (void)assetWriter:(AVAssetWriter *)w didOutputSegmentData:(NSData *)d segmentType:(AVAssetSegmentType)type segmentReport:(AVAssetSegmentReport *)report {
  INT(type, all.count ? AVAssetSegmentTypeSeparable : AVAssetSegmentTypeInitialization);
  CHECK(all.count ? report.segmentType == type : !report);
  [all addObject:d];
  if (report) [reports addObject:report];
}
@end
static CVPixelBufferRef grey(int value) {
  CVPixelBufferRef b = NULL;
  CVPixelBufferCreate(NULL, 64, 48, kCVPixelFormatType_32BGRA, NULL, &b);
  CVPixelBufferLockBaseAddress(b, 0);
  memset(CVPixelBufferGetBaseAddress(b), value, CVPixelBufferGetBytesPerRow(b) * 48);
  CVPixelBufferUnlockBaseAddress(b, 0);
  return b;
}
static CMSampleBufferRef sound(CMTime at, int frames) {  // 16 bits, one channel, 8000 Hz
  AudioStreamBasicDescription a = {8000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 2, 1, 2, 1, 16, 0};
  CMFormatDescriptionRef f = NULL;
  CMAudioFormatDescriptionCreate(NULL, &a, 0, NULL, 0, NULL, NULL, &f);
  CMBlockBufferRef b = NULL;
  CMBlockBufferCreateWithMemoryBlock(NULL, NULL, (size_t)frames * 2, NULL, NULL, 0, (size_t)frames * 2, kCMBlockBufferAssureMemoryNowFlag, &b);
  CMBlockBufferFillDataBytes(1, b, 0, (size_t)frames * 2);
  CMSampleTimingInfo t = {CMTimeMake(1, 8000), at, kCMTimeInvalid};
  size_t each = 2;
  CMSampleBufferRef s = NULL;
  CMSampleBufferCreateReady(NULL, b, f, frames, 1, &t, 1, &each, &s);
  CFRelease(b);
  CFRelease(f);
  return s;
}
static AVAssetWriterInput *pictures(void) {
  return [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{AVVideoCodecKey : AVVideoCodecTypeH264, AVVideoWidthKey : @64, AVVideoHeightKey : @48}];
}
static AVAssetWriterInput *sounds(void) {
  return [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{AVFormatIDKey : @(kAudioFormatMPEG4AAC), AVSampleRateKey : @8000, AVNumberOfChannelsKey : @1}];
}
static int count(AVAsset *asset, AVMediaType type, double *first, double *last) {  // samples, and the times of the pictures
  AVAssetReader *r = [[AVAssetReader alloc] initWithAsset:asset error:NULL];
  AVAssetTrack *t = [asset tracksWithMediaType:type].firstObject;
  if (!r || !t) return -1;
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:nil];
  [r addOutput:o];
  [r startReading];
  int n = 0;
  *first = INFINITY, *last = -INFINITY;
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) {
    if (!CMSampleBufferGetNumSamples(b)) continue;
    n += (int)CMSampleBufferGetNumSamples(b);
    double at = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b));
    *first = MIN(*first, at), *last = MAX(*last, at);
  }
  return r.status == AVAssetReaderStatusCompleted ? n : -2;
}
static NSURL *place(NSString *name) {
  NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
  [NSFileManager.defaultManager removeItemAtURL:u error:NULL];
  return u;
}

void check_pieces(void) {
  double first, last;
  // A second each, of three and a half; all the sound comes after the pictures, and still lies beside them.
  AVAssetWriter *w = [[AVAssetWriter alloc] initWithContentType:[UTType typeWithIdentifier:AVFileTypeMPEG4]];
  Pieces *to = [Pieces new];
  AVAssetWriterInput *v = pictures(), *a = sounds();
  [w addInput:v];
  [w addInput:a];
  CHECK(thrown(^{ [w startWriting]; }));  // nobody would get them
  w.delegate = to;
  w.outputFileTypeProfile = AVFileTypeProfileMPEG4AppleHLS;
  w.preferredOutputSegmentInterval = CMTimeMake(1, 1);
  CHECK(thrown(^{ [w startWriting]; }));
  w.initialSegmentStartTime = CMTimeMake(10, 1);
  AVAssetWriterInputPixelBufferAdaptor *p = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
  CHECK([w startWriting]);
  CHECK(thrown(^{ w.preferredOutputSegmentInterval = CMTimeMake(2, 1); }));
  CHECK(thrown(^{ [w flushSegment]; }));
  [w startSessionAtSourceTime:CMTimeMake(10, 1)];
  for (int i = 0; i < 35; i++) {
    CVPixelBufferRef b = grey(i * 7);
    CHECK([p appendPixelBuffer:b withPresentationTime:CMTimeMake(100 + i, 10)]);
    CVPixelBufferRelease(b);
  }
  INT(to->all.count, 0);
  for (int i = 0; i < 35; i++) {
    CMSampleBufferRef b = sound(CMTimeMake(100 + i, 10), 800);
    CHECK([a appendSampleBuffer:b]);
    CFRelease(b);
  }
  CHECK(to->all.count >= 3);  // the description and what is complete
  CHECK([w finishWriting]);
  INT(to->all.count, 5);
  NSMutableData *whole = [NSMutableData data];
  for (NSData *d in to->all) [whole appendData:d];
  for (NSUInteger i = 0; i < to->reports.count; i++) {
    INT(to->reports[i].trackReports.count, 2);
    AVAssetSegmentTrackReport *r = to->reports[i].trackReports.firstObject, *s = to->reports[i].trackReports.lastObject;
    SAME(r.mediaType, AVMediaTypeVideo);
    INT(r.trackID, 1);
    NEAR(CMTimeGetSeconds(r.earliestPresentationTimeStamp), 10 + i, 1e-6);
    NEAR(CMTimeGetSeconds(r.duration), i == 3 ? 0.5 : 1, 1e-3);
    AVAssetSegmentReportSampleInformation *f = r.firstVideoSampleInformation;
    CHECK(f.isSyncSample && f.offset > 0 && f.length > 0 && f.offset + f.length <= (NSInteger)to->all[i + 1].length);
    SAME(s.mediaType, AVMediaTypeAudio);
    SAME(s.firstVideoSampleInformation, nil);
    NEAR(CMTimeGetSeconds(s.earliestPresentationTimeStamp), 10 + i, 0.15);
  }
  NSURL *u = place(@"whole.mp4");
  [whole writeToURL:u atomically:YES];
  AVURLAsset *asset = [AVURLAsset assetWithURL:u];
  INT(asset.tracks.count, 2);
  INT(count(asset, AVMediaTypeVideo, &first, &last), 35);
  NEAR(last - first, 3.4, 1e-3);
  INT(count(asset, AVMediaTypeAudio, &first, &last), 28000);

  // Where the app says, when it asks for no length.
  w = [[AVAssetWriter alloc] initWithContentType:[UTType typeWithIdentifier:AVFileTypeMPEG4]];
  w.delegate = to = [Pieces new];
  w.outputFileTypeProfile = AVFileTypeProfileMPEG4CMAFCompliant;
  w.preferredOutputSegmentInterval = kCMTimeIndefinite;
  a = sounds();
  [w addInput:a];
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  for (int i = 0; i < 4; i++) {
    CMSampleBufferRef b = sound(CMTimeMake(i, 1), 4000);  // with pauses
    [a appendSampleBuffer:b];
    CFRelease(b);
    if (i == 1) [w flushSegment];
  }
  [w finishWriting];
  INT(to->all.count, 3);
  NEAR(CMTimeGetSeconds(to->reports.lastObject.trackReports.firstObject.earliestPresentationTimeStamp), 2, 0.1);

  // A film that breaks off can be seen up to the last fragment.
  u = place(@"grows.mov");
  w = [[AVAssetWriter alloc] initWithURL:u fileType:AVFileTypeQuickTimeMovie error:NULL];
  INT(w.initialMovieFragmentSequenceNumber, 1);
  v = pictures();
  [w addInput:v];
  w.movieFragmentInterval = CMTimeMake(1, 1);
  p = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
  [w startWriting];
  [w startSessionAtSourceTime:CMTimeMake(5, 1)];
  NSURL *half = place(@"half.mov");
  for (int i = 0; i < 30; i++) {
    CVPixelBufferRef b = grey(i * 8);
    [p appendPixelBuffer:b withPresentationTime:CMTimeMake(50 + i, 10)];
    CVPixelBufferRelease(b);
    if (i == 25) CHECK([NSFileManager.defaultManager copyItemAtURL:u toURL:half error:NULL]);
  }
  CHECK([w finishWriting]);
  asset = [AVURLAsset assetWithURL:half];
  INT(count(asset, AVMediaTypeVideo, &first, &last), 20);
  NEAR(CMTimeGetSeconds(asset.duration), 2, 0.05);
  asset = [AVURLAsset assetWithURL:u];
  INT(count(asset, AVMediaTypeVideo, &first, &last), 30);
  NEAR(first, 0, 1e-3);
  NEAR(last, 2.9, 1e-3);
  NEAR(CMTimeGetSeconds(asset.duration), 3, 0.05);

  // And in one, with its description behind the samples or before them.
  for (int before = 0; before < 2; before++) {
    u = place(@"one.mp4");
    w = [[AVAssetWriter alloc] initWithURL:u fileType:AVFileTypeMPEG4 error:NULL];
    w.shouldOptimizeForNetworkUse = before;
    v = pictures(), a = sounds();
    [w addInput:v];
    [w addInput:a];
    p = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
    [w startWriting];
    [w startSessionAtSourceTime:CMTimeMake(5, 1)];
    for (int i = 0; i < 12; i++) {
      CVPixelBufferRef b = grey(i * 20);
      [p appendPixelBuffer:b withPresentationTime:CMTimeMake(50 + i, 10)];
      CVPixelBufferRelease(b);
      CMSampleBufferRef heard = sound(CMTimeMake(50 + i, 10), 800);
      [a appendSampleBuffer:heard];
      CFRelease(heard);
    }
    CHECK([w finishWriting]);
    NSData *file = [NSData dataWithContentsOfURL:u];
    NSUInteger moov = [file rangeOfData:[@"moov" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:NSMakeRange(0, file.length)].location;
    NSUInteger mdat = [file rangeOfData:[@"mdat" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:NSMakeRange(0, file.length)].location;
    CHECK((moov < mdat) == before);
    asset = [AVURLAsset assetWithURL:u];
    INT(count(asset, AVMediaTypeVideo, &first, &last), 12);
    NEAR(first, 0, 1e-3);
    NEAR(last, 1.1, 1e-3);
    INT(count(asset, AVMediaTypeAudio, &first, &last), 9600);
    NEAR(CMTimeGetSeconds(asset.duration), 1.2, 0.05);
  }
}

void check_depth(void) {
  AVCaptureDepthDataOutput *o = [AVCaptureDepthDataOutput new];
  CHECK(![[AVCaptureSession new] canAddOutput:o]);
  AVCaptureDataOutputSynchronizer *s = [[AVCaptureDataOutputSynchronizer alloc] initWithDataOutputs:@[ o ]];
  INT(s.dataOutputs.count, 1);
  NSError *e;
  CHECK(![AVDepthData depthDataFromDictionaryRepresentation:@{} error:&e] && e);
}

static int keys(AVAsset *asset) {  // pictures that need no other
  AVAssetReader *r = [[AVAssetReader alloc] initWithAsset:asset error:NULL];
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:[asset tracksWithMediaType:AVMediaTypeVideo].firstObject outputSettings:nil];
  [r addOutput:o];
  [r startReading];
  int n = 0;
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) {
    NSArray *about = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(b, false);
    if (CMSampleBufferGetNumSamples(b)) n += ![about.firstObject[(__bridge id)kCMSampleAttachmentKey_NotSync] boolValue];
  }
  return n;
}
static AVAssetWriter *segments(Pieces *to, CMTime every) {
  AVAssetWriter *w = [[AVAssetWriter alloc] initWithContentType:[UTType typeWithIdentifier:AVFileTypeMPEG4]];
  w.delegate = to;
  w.outputFileTypeProfile = AVFileTypeProfileMPEG4AppleHLS;
  w.preferredOutputSegmentInterval = every;
  w.initialSegmentStartTime = kCMTimeZero;
  return w;
}
static void draw(AVAssetWriterInputPixelBufferAdaptor *p, int from, int to) {  // ten in a second
  for (int i = from; i < to; i++) {
    CVPixelBufferRef b = grey(i * 7 & 255);
    CHECK([p appendPixelBuffer:b withPresentationTime:CMTimeMake(i, 10)]);
    CVPixelBufferRelease(b);
  }
}
static void play(AVAssetWriterInput *a, int from, int to) {  // seconds
  for (int i = from; i < to; i++) {
    CMSampleBufferRef b = sound(CMTimeMake(i, 1), 8000);
    CHECK([a appendSampleBuffer:b]);
    CFRelease(b);
  }
}
// Tracks that end early, begin late or never come, and an end that the app sets.
void check_ends(void) {
  double first, last;
  for (int drawn = 0; drawn <= 15; drawn += 15) {
    Pieces *to = [Pieces new];
    AVAssetWriter *w = segments(to, CMTimeMake(1, 1));
    AVAssetWriterInput *v = pictures(), *a = sounds();
    [w addInput:v], [w addInput:a];
    AVAssetWriterInputPixelBufferAdaptor *p = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
    [w startWriting];
    [w startSessionAtSourceTime:kCMTimeZero];
    draw(p, 0, drawn);
    [v markAsFinished];
    play(a, 0, 5);
    CHECK(to->all.count >= 4);  // it goes on with the sound alone
    CHECK([w finishWriting]);
  }
  // Pictures that come long before the sound have as many keys as pieces.
  Pieces *to = [Pieces new];
  AVAssetWriter *w = segments(to, CMTimeMake(1, 1));
  AVAssetWriterInput *v = pictures(), *a = sounds();
  [w addInput:v], [w addInput:a];
  AVAssetWriterInputPixelBufferAdaptor *p = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  draw(p, 0, 28);
  play(a, 0, 3);
  [w finishWriting];
  NSMutableData *whole = [NSMutableData data];
  for (NSData *d in to->all) [whole appendData:d];
  NSURL *u = place(@"keys.mp4");
  [whole writeToURL:u atomically:YES];
  INT(keys([AVURLAsset assetWithURL:u]), 3);
  // Sound that begins when the description is out is lost, and nothing else.
  w = segments(to = [Pieces new], kCMTimeIndefinite);
  v = pictures(), a = sounds();
  [w addInput:v], [w addInput:a];
  p = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  draw(p, 0, 5);
  [w flushSegment];
  play(a, 0, 1);
  draw(p, 5, 10);
  CHECK([w finishWriting]);
  INT(to->all.count, 3);
  // A writer that raised can still be used from another thread.
  w = [[AVAssetWriter alloc] initWithContentType:[UTType typeWithIdentifier:AVFileTypeMPEG4]];
  [w addInput:pictures()];
  CHECK(thrown(^{ [w startWriting]; }));
  w.delegate = to;
  w.outputFileTypeProfile = AVFileTypeProfileMPEG4AppleHLS;
  __block BOOL over = NO;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    [w startWriting];
    dispatch_async(dispatch_get_main_queue(), ^{ over = YES; });
  });
  WAIT(over);
  INT(w.status, AVAssetWriterStatusWriting);
  [w cancelWriting];

  // The end of the session, before what is in the file already; and in the middle of a piece of sound.
  u = place(@"until.mov");
  w = [[AVAssetWriter alloc] initWithURL:u fileType:AVFileTypeQuickTimeMovie error:NULL];
  [w addInput:v = pictures()];
  w.movieFragmentInterval = CMTimeMake(1, 1);
  p = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  draw(p, 0, 35);
  [w endSessionAtSourceTime:CMTimeMake(15, 10)];
  CHECK([w finishWriting]);
  AVAsset *asset = [AVURLAsset assetWithURL:u];
  NEAR(CMTimeGetSeconds(asset.duration), 1.5, 0.01);
  INT(count(asset, AVMediaTypeVideo, &first, &last), 15);
  u = place(@"until-sound.mov");
  w = [[AVAssetWriter alloc] initWithURL:u fileType:AVFileTypeQuickTimeMovie error:NULL];
  a = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{AVFormatIDKey : @(kAudioFormatLinearPCM), AVSampleRateKey : @8000, AVNumberOfChannelsKey : @1, AVLinearPCMBitDepthKey : @16,
    AVLinearPCMIsFloatKey : @NO, AVLinearPCMIsBigEndianKey : @NO, AVLinearPCMIsNonInterleaved : @NO}];
  [w addInput:a];
  w.movieFragmentInterval = CMTimeMake(10, 1);
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  play(a, 0, 3);
  [w endSessionAtSourceTime:CMTimeMake(5, 4)];
  CHECK([w finishWriting]);
  asset = [AVURLAsset assetWithURL:u];
  INT(count(asset, AVMediaTypeAudio, &first, &last), 10000);
  NEAR(CMTimeGetSeconds(asset.duration), 1.25, 0.01);
}
