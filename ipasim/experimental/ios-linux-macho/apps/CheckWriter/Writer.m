// AVAssetWriter: what is written is read again.
#import "Check.h"

NSURL *fresh(NSString *name) {
  NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
  [NSFileManager.defaultManager removeItemAtURL:u error:NULL];
  return u;
}
// A picture with a number in its upper half, as the clips have them, and a colour below.
static void draw(CVPixelBufferRef b, int number, UIColor *below) {
  size_t w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b);
  CVPixelBufferLockBaseAddress(b, 0);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(b), w, h, 8, CVPixelBufferGetBytesPerRow(b), space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGContextSetFillColorWithColor(c, below.CGColor);
  CGContextFillRect(c, CGRectMake(0, 0, w, h / 2));  // from below here
  for (int i = 0; i < 8; i++) {
    CGContextSetGrayFillColor(c, number >> (7 - i) & 1, 1);
    CGContextFillRect(c, CGRectMake(w * i / 8.0, h / 2, w / 8.0, h / 2));
  }
  CGContextRelease(c);
  CGColorSpaceRelease(space);
  CVPixelBufferUnlockBaseAddress(b, 0);
}
CMSampleBufferRef CF_RETURNS_RETAINED tone(double from, int frames, double rate, int channels, double hertz, BOOL real) {
  AudioStreamBasicDescription a = {.mSampleRate = rate, .mFormatID = kAudioFormatLinearPCM, .mFramesPerPacket = 1, .mChannelsPerFrame = (UInt32)channels, .mBitsPerChannel = real ? 32 : 16,
    .mFormatFlags = kAudioFormatFlagIsPacked | (real ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger)};
  a.mBytesPerFrame = a.mBytesPerPacket = a.mBitsPerChannel / 8 * channels;
  CMFormatDescriptionRef format;
  CMAudioFormatDescriptionCreate(NULL, &a, 0, NULL, 0, NULL, NULL, &format);
  size_t size = (size_t)frames * a.mBytesPerFrame;
  CMBlockBufferRef block;
  CMBlockBufferCreateWithMemoryBlock(NULL, NULL, size, NULL, NULL, 0, size, kCMBlockBufferAssureMemoryNowFlag, &block);
  char *p;
  CMBlockBufferGetDataPointer(block, 0, NULL, NULL, &p);
  for (int i = 0; i < frames * channels; i++) {
    double v = 0.5 * sin(2 * M_PI * hertz * (from + (i / channels) / rate));
    if (real) ((float *)p)[i] = (float)v;
    else ((int16_t *)p)[i] = (int16_t)lround(v * 32767);
  }
  CMSampleTimingInfo time = {CMTimeMake(1, (int)rate), CMTimeMakeWithSeconds(from, (int)rate), kCMTimeInvalid};
  size_t each = a.mBytesPerFrame;
  CMSampleBufferRef out;
  CMSampleBufferCreateReady(NULL, block, format, frames, 1, &time, 1, &each, &out);
  CFRelease(block);
  CFRelease(format);
  return out;
}
#define RAISES(...)                              \
  do {                                            \
    BOOL raised_ = NO;                            \
    @try {                                        \
      __VA_ARGS__;                                       \
    } @catch (NSException * e) { raised_ = YES; } \
    check_result(raised_, __FILE__, __LINE__, @"nothing raised by " #__VA_ARGS__); \
  } while (0)
static AVMetadataItem *item(AVMetadataIdentifier identifier, id value) {
  AVMutableMetadataItem *i = [AVMutableMetadataItem metadataItem];
  i.identifier = identifier;
  i.value = value;
  return i;
}
static void finish(AVAssetWriter *w) {
  __block BOOL done = NO;
  [w finishWritingWithCompletionHandler:^{ done = YES; }];
  WAIT(done);
  if (w.status != AVAssetWriterStatusCompleted) check_result(NO, __FILE__, __LINE__, F(@"not written: %@", w.error));
}

// Pictures through the adaptor, sound beside them; the session begins at 10 s of their time.
static void film_of(AVFileType type, NSString *name, BOOL first) {
  NSURL *url = fresh(name);
  NSError *e;
  AVAssetWriter *w = [[AVAssetWriter alloc] initWithURL:url fileType:type error:&e];
  AVAssetWriterInput *v = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
      outputSettings:@{AVVideoCodecKey : AVVideoCodecTypeH264, AVVideoWidthKey : @160, AVVideoHeightKey : @96, AVVideoCompressionPropertiesKey : @{AVVideoMaxKeyFrameIntervalKey : @10}}];
  AVAssetWriterInput *s = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
      outputSettings:@{AVFormatIDKey : @(kAudioFormatMPEG4AAC), AVSampleRateKey : @44100, AVNumberOfChannelsKey : @2, AVEncoderBitRateKey : @128000}];
  AVAssetWriterInputPixelBufferAdaptor *a = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v
      sourcePixelBufferAttributes:@{(__bridge id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA)}];
  v.transform = CGAffineTransformMake(0, 1, -1, 0, 96, 0);
  s.languageCode = @"deu";
  s.extendedLanguageTag = @"de-CH";
  w.shouldOptimizeForNetworkUse = first;
  w.metadata = @[ item(AVMetadataCommonIdentifierTitle, @"A film — of ours"), item(AVMetadataCommonIdentifierArtwork, [NSData dataWithBytes:"\xff\xd8\xff\xe0 no picture" length:15]) ];
  CHECK([w canAddInput:v] && [w canAddInput:s]);
  [w addInput:v];
  [w addInput:s];
  CHECK(![w canAddInput:v] && !a.pixelBufferPool && !v.readyForMoreMediaData);
  RAISES([v appendSampleBuffer:tone(0, 10, 44100, 2, 440, NO)]);
  CHECK([w startWriting] && w.status == AVAssetWriterStatusWriting && v.readyForMoreMediaData);

  [w startSessionAtSourceTime:at(10)];
  RAISES([w addInput:v]);
  __block int next = 0;
  __block double heardTo = 10;
  dispatch_queue_t q = dispatch_queue_create("pictures", NULL), r = dispatch_queue_create("sounds", NULL);
  [v requestMediaDataWhenReadyOnQueue:q usingBlock:^{
    while (v.readyForMoreMediaData) {
      if (next == 30) {
        [v markAsFinished];
        break;
      }
      CVPixelBufferRef b = NULL;
      CVPixelBufferPoolCreatePixelBuffer(NULL, a.pixelBufferPool, &b);
      draw(b, next * 3, next % 2 ? UIColor.redColor : UIColor.blueColor);
      CHECK([a appendPixelBuffer:b withPresentationTime:CMTimeMake(300 + next, 30)]);
      CVPixelBufferRelease(b);
      next++;
    }
  }];
  [s requestMediaDataWhenReadyOnQueue:r usingBlock:^{
    for (int i = 0; i < 3 && s.readyForMoreMediaData; i++) {
      if (heardTo > 10.999) return [s markAsFinished];
      CMSampleBufferRef b = tone(heardTo, 4800, 48000, 1, 500, YES);  // another rate, and one channel
      CHECK([s appendSampleBuffer:b]);
      CFRelease(b);
      heardTo += 0.1;
    }
  }];
  WAIT(!v.readyForMoreMediaData && !s.readyForMoreMediaData);
  [w endSessionAtSourceTime:at(11)];
  finish(w);

  NSData *bytes = [NSData dataWithContentsOfURL:url];
  NSRange moov = [bytes rangeOfData:[@"moov" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, bytes.length)];
  CHECK((moov.location < 100) == first);
  AVURLAsset *film = [AVURLAsset URLAssetWithURL:url options:nil];
  NEAR(CMTimeGetSeconds(film.duration), 1, 0.001);
  INT(film.tracks.count, 2);
  CHECK(film.playable && CGSizeEqualToSize(seen(film).naturalSize, CGSizeMake(160, 96)) && CGAffineTransformEqualToTransform(seen(film).preferredTransform, v.transform));
  NEAR(seen(film).nominalFrameRate, 30, 0.1);
  CHECK([heard(film).languageCode isEqual:@"deu"] && [heard(film).extendedLanguageTag isEqual:@"de-CH"]);
  NSArray *titles = [AVMetadataItem metadataItemsFromArray:film.commonMetadata withKey:AVMetadataCommonKeyTitle keySpace:AVMetadataKeySpaceCommon];
  CHECK([[titles.firstObject stringValue] isEqual:@"A film — of ours"]);
  INT(film.commonMetadata.count, 2);
  for (int i = 0; i < 30; i += 7) {
    AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:film];
    g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = kCMTimeZero;
    CMTime actual;
    CGImageRef image = [g copyCGImageAtTime:CMTimeMake(i, 30) actualTime:&actual error:&e];
    INT(number_of(image), i * 3);
    NEAR(CMTimeGetSeconds(actual), i / 30.0, 1e-3);
    int c[3];
    color_at(image, 0.5, 0.8, c);
    CHECK(i % 2 ? c[0] > 200 && c[2] < 60 : c[2] > 200 && c[0] < 60);
    CGImageRelease(image);
  }
  double most, hertz;
  sound_of(film, 0.1, 0.8, &most, &hertz);
  NEAR(most, 0.5, 0.03);
  NEAR(hertz, 500, 8);
}
static void sounds(void) {
  for (AVFileType type in @[ AVFileTypeWAVE, AVFileTypeAIFF, AVFileTypeCoreAudioFormat, AVFileTypeAppleM4A, AVFileTypeQuickTimeMovie ]) {
    BOOL compressed = [type isEqual:AVFileTypeAppleM4A], movie = [type isEqual:AVFileTypeQuickTimeMovie];
    NSURL *url = fresh(F(@"sound.%@", @{AVFileTypeWAVE : @"wav", AVFileTypeAIFF : @"aiff", AVFileTypeCoreAudioFormat : @"caf", AVFileTypeAppleM4A : @"m4a", AVFileTypeQuickTimeMovie : @"mov"}[type]));
    AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:type error:NULL];
    NSDictionary *pcm = @{AVFormatIDKey : @(kAudioFormatLinearPCM), AVSampleRateKey : @22050, AVNumberOfChannelsKey : @2, AVLinearPCMBitDepthKey : movie ? @32 : @16, AVLinearPCMIsFloatKey : @(movie)};
    CHECK([w canApplyOutputSettings:pcm forMediaType:AVMediaTypeAudio] == !compressed);
    CHECK([w canApplyOutputSettings:@{AVVideoCodecKey : AVVideoCodecTypeH264, AVVideoWidthKey : @64, AVVideoHeightKey : @64} forMediaType:AVMediaTypeVideo] == movie);
    AVAssetWriterInput *s = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
        outputSettings:compressed ? @{AVFormatIDKey : @(kAudioFormatMPEG4AAC), AVSampleRateKey : @44100, AVNumberOfChannelsKey : @1} : pcm];
    [w addInput:s];
    CHECK([w startWriting]);
    [w startSessionAtSourceTime:kCMTimeZero];
    for (int i = 0; i < 5; i++) {
      CMSampleBufferRef b = tone(i * 0.1, 4410, 44100, 2, 300, NO);
      CHECK([s appendSampleBuffer:b]);
      CFRelease(b);
    }
    finish(w);
    AVURLAsset *a = [AVURLAsset URLAssetWithURL:url options:nil];
    NEAR(CMTimeGetSeconds(a.duration), 0.5, 0.002);
    double most, hertz;
    sound_of(a, 0.05, 0.4, &most, &hertz);
    NEAR(most, 0.5, 0.02);
    NEAR(hertz, 300, 8);
  }
}
static void times(void) {  // a file without times of its own has what lies in the session, and silence for a pause
  for (NSString *kind in @[ @"wav", @"aiff", @"caf" ]) {
    NSURL *url = fresh([@"times." stringByAppendingString:kind]);
    AVFileType type = [kind isEqual:@"wav"] ? AVFileTypeWAVE : [kind isEqual:@"aiff"] ? AVFileTypeAIFF : AVFileTypeCoreAudioFormat;
    AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:type error:NULL];
    AVAssetWriterInput *s = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
        outputSettings:@{AVFormatIDKey : @(kAudioFormatLinearPCM), AVSampleRateKey : @44100, AVNumberOfChannelsKey : @1, AVLinearPCMBitDepthKey : [kind isEqual:@"wav"] ? @8 : @16}];
    [w addInput:s];
    [w startWriting];
    [w startSessionAtSourceTime:at(0.15)];
    for (int i = 0; i < 6; i++) {
      if (i == 3) continue;
      CMSampleBufferRef b = tone(i * 0.1, 4410, 44100, 1, 300, NO);
      CHECK([s appendSampleBuffer:b]);
      CFRelease(b);
    }
    [w endSessionAtSourceTime:at(0.55)];
    finish(w);
    AVURLAsset *a = [AVURLAsset URLAssetWithURL:url options:nil];
    NEAR(CMTimeGetSeconds(a.duration), 0.4, 1e-4);
    double most, hertz;
    sound_of(a, 0.02, 0.1, &most, &hertz);
    NEAR(most, 0.5, 0.02);
    sound_of(a, 0.17, 0.06, &most, &hertz);
    NEAR(most, 0, 0.001);
    sound_of(a, 0.27, 0.1, &most, &hertz);
    NEAR(most, 0.5, 0.02);
    NEAR(hertz, 300, 11);
  }
}
static void shapes(void) {  // a rate that the old description of PCM has no room for, and pictures of an odd size
  NSURL *url = fresh(@"fast.mov");
  AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:NULL];
  AVAssetWriterInput *s = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
      outputSettings:@{AVFormatIDKey : @(kAudioFormatLinearPCM), AVSampleRateKey : @96000, AVNumberOfChannelsKey : @1, AVLinearPCMBitDepthKey : @16}];
  AVAssetWriterInput *v = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{AVVideoCodecKey : AVVideoCodecTypeH264, AVVideoWidthKey : @65, AVVideoHeightKey : @49}];
  AVAssetWriterInputPixelBufferAdaptor *p = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
  [w addInput:s];
  [w addInput:v];
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  CMSampleBufferRef b = tone(0, 9600, 96000, 1, 300, NO);
  CHECK([s appendSampleBuffer:b]);
  CFRelease(b);
  CVPixelBufferRef picture;
  CVPixelBufferCreate(NULL, 128, 96, kCVPixelFormatType_32BGRA, NULL, &picture);
  CHECK([p appendPixelBuffer:picture withPresentationTime:kCMTimeZero]);
  CVPixelBufferRelease(picture);
  finish(w);
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:url options:nil];
  NEAR(CMAudioFormatDescriptionGetStreamBasicDescription((__bridge CMFormatDescriptionRef)heard(a).formatDescriptions.firstObject)->mSampleRate, 96000, 0);
  NEAR(CMTimeGetSeconds(heard(a).timeRange.duration), 0.1, 1e-3);
  CGImageRef image = [[AVAssetImageGenerator assetImageGeneratorWithAsset:a] copyCGImageAtTime:kCMTimeZero actualTime:NULL error:NULL];
  INT(CGImageGetWidth(image), 66);
  INT(CGImageGetHeight(image), 50);
  CHECK(CGSizeEqualToSize(seen(a).naturalSize, CGSizeMake(66, 50)));
  CGImageRelease(image);
}
static void hours(void) {  // more frames than 2^26, which are 25 minutes at 44100 Hz
  NSURL *url = fresh(@"hours.mov");
  AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:NULL];
  AVAssetWriterInput *s = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:nil];
  [w addInput:s];
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  enum { SOME = 1 << 20 };
  AudioStreamBasicDescription d = {.mSampleRate = 8000, .mFormatID = kAudioFormatLinearPCM, .mFramesPerPacket = 1, .mChannelsPerFrame = 1, .mBitsPerChannel = 8, .mBytesPerFrame = 1,
                                   .mBytesPerPacket = 1, .mFormatFlags = kAudioFormatFlagIsPacked | kAudioFormatFlagIsSignedInteger};
  CMFormatDescriptionRef format;
  CMAudioFormatDescriptionCreate(NULL, &d, 0, NULL, 0, NULL, NULL, &format);
  CMBlockBufferRef block;
  CMBlockBufferCreateWithMemoryBlock(NULL, NULL, SOME, NULL, NULL, 0, SOME, kCMBlockBufferAssureMemoryNowFlag, &block);
  CMBlockBufferFillDataBytes(0, block, 0, SOME);
  BOOL fine = YES;
  for (int i = 0; i < 66 && fine; i++) @autoreleasepool {
    CMSampleTimingInfo time = {CMTimeMake(1, 8000), CMTimeMake((int64_t)i * SOME, 8000), kCMTimeInvalid};
    size_t each = 1;
    CMSampleBufferRef b;
    CMSampleBufferCreateReady(NULL, block, format, SOME, 1, &time, 1, &each, &b);
    fine = [s appendSampleBuffer:b];
    CFRelease(b);
  }
  CFRelease(block);
  CFRelease(format);
  CHECK(fine);
  finish(w);
  NEAR(CMTimeGetSeconds([AVURLAsset URLAssetWithURL:url options:nil].duration), 66.0 * SOME / 8000, 0.01);
  [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
}
static void copies(void) {  // as they are, from the reader; behind each other and with a beginning that is not theirs
  NSURL *url = fresh(@"copy.mov");
  AVURLAsset *from = film(@"numbers.mp4"), *tone = film(@"tone.m4a");
  AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:NULL];
  AVAssetWriterInput *v = [[AVAssetWriterInput alloc] initWithMediaType:AVMediaTypeVideo outputSettings:nil sourceFormatHint:(__bridge CMFormatDescriptionRef)seen(from).formatDescriptions.firstObject];
  AVAssetWriterInput *s = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:nil];
  [w addInput:v];
  [w addInput:s];
  [w startWriting];
  [w startSessionAtSourceTime:at(0.4)];
  for (AVAsset *a in @[ from, tone ]) {
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:NULL];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:a.tracks.firstObject outputSettings:nil];
    [r addOutput:o];
    [r startReading];
    for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) CHECK([a == from ? v : s appendSampleBuffer:b]);
  }
  finish(w);
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:url options:nil];
  NEAR(CMTimeGetSeconds(a.duration), 2.6, 0.01);
  INT(shown(a, nil, 0), 10);
  INT(shown(a, nil, 1), 35);
  INT(shown(a, nil, 2.5), 72);
  double most, hertz;
  sound_of(a, 0.05, 0.4, &most, &hertz);
  NEAR(hertz, 440, 8);
  CHECK(CMAudioFormatDescriptionGetStreamBasicDescription((__bridge CMFormatDescriptionRef)heard(a).formatDescriptions.firstObject)->mFormatID == kAudioFormatMPEG4AAC);
}
static void mistakes(void) {
  NSURL *url = fresh(@"wrong.mp4");
  RAISES((void)[[AVAssetWriter alloc] initWithURL:url fileType:@"no.such.type" error:NULL]);
  RAISES((void)[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{AVVideoCodecKey : AVVideoCodecTypeH264}]);
  NSDictionary *small = @{AVVideoCodecKey : AVVideoCodecTypeH264, AVVideoWidthKey : @64, AVVideoHeightKey : @64};
  [[NSData data] writeToURL:url atomically:NO];
  AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:NULL];
  [w addInput:[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:small]];
  CHECK(![w startWriting] && w.status == AVAssetWriterStatusFailed && w.error.code == AVErrorFileAlreadyExists);
  CHECK([NSFileManager.defaultManager fileExistsAtPath:url.path]);  // which is not ours
  url = fresh(@"wrong.mp4");
  w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:NULL];
  AVAssetWriterInput *v = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:small];
  [w addInput:v];
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  CVPixelBufferRef b;
  CVPixelBufferCreate(NULL, 128, 64, kCVPixelFormatType_32BGRA, NULL, &b);
  AVAssetWriterInputPixelBufferAdaptor *a = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
  CHECK([a appendPixelBuffer:b withPresentationTime:at(1)] && ![a appendPixelBuffer:b withPresentationTime:at(1)]);
  CHECK(w.status == AVAssetWriterStatusFailed && w.error && !v.readyForMoreMediaData && ![a appendPixelBuffer:b withPresentationTime:at(2)]);
  CHECK(![NSFileManager.defaultManager fileExistsAtPath:url.path]);
  CVPixelBufferRelease(b);
  w = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeMPEG4 error:NULL];
  [w addInput:[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:small]];
  [w startWriting];
  [w cancelWriting];
  CHECK(w.status == AVAssetWriterStatusCancelled && ![w finishWriting] && ![NSFileManager.defaultManager fileExistsAtPath:url.path]);
}
void check_writer(void) {
  film_of(AVFileTypeMPEG4, @"film.mp4", YES);
  film_of(AVFileTypeQuickTimeMovie, @"film.mov", NO);
  sounds();
  times();
  shapes();
  hours();
  copies();
  mistakes();
}
