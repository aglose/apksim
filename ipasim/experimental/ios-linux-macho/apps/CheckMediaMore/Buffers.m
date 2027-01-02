// Sample buffers: parts of one, several pictures in one, a clean aperture, and a time that runs backwards.
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <VideoToolbox/VideoToolbox.h>
#import "Check.h"
// A picture whose left half has the one colour and whose right half the other one, as bytes of BGRA.
static CMSampleBufferRef picture(const uint8_t *left, const uint8_t *right, NSDictionary *extensions, CMTime at) {
  CVPixelBufferRef b = NULL;
  CVPixelBufferCreate(NULL, 40, 20, kCVPixelFormatType_32BGRA, NULL, &b);
  CVPixelBufferLockBaseAddress(b, 0);
  uint8_t *p = CVPixelBufferGetBaseAddress(b);
  for (int y = 0; y < 20; y++)
    for (int x = 0; x < 40; x++) memcpy(p + (size_t)y * CVPixelBufferGetBytesPerRow(b) + x * 4, x < 20 ? left : right, 4);
  CVPixelBufferUnlockBaseAddress(b, 0);
  CMVideoFormatDescriptionRef f = NULL;
  CMVideoFormatDescriptionCreate(NULL, kCVPixelFormatType_32BGRA, 40, 20, (__bridge CFDictionaryRef)extensions, &f);
  CMSampleTimingInfo time = {.duration = CMTimeMake(1, 10), .presentationTimeStamp = at, .decodeTimeStamp = kCMTimeInvalid};
  CMSampleBufferRef out = NULL;
  CHECK(!CMSampleBufferCreateReadyWithImageBuffer(NULL, b, f, &time, &out));
  CFRelease(f);
  CVPixelBufferRelease(b);
  return out;
}
static const uint8_t RED[] = {0, 0, 255, 255}, GREEN[] = {0, 255, 0, 255};

static void parts(void) {
  uint8_t bytes[60];
  for (int i = 0; i < 60; i++) bytes[i] = (uint8_t)i;
  CMBlockBufferRef data = NULL;
  CMBlockBufferCreateWithMemoryBlock(NULL, NULL, 60, NULL, NULL, 0, 60, kCMBlockBufferAssureMemoryNowFlag, &data);
  CMBlockBufferReplaceDataBytes(bytes, data, 0, 60);
  CMSampleTimingInfo time = {.duration = CMTimeMake(1, 10), .presentationTimeStamp = CMTimeMake(5, 10), .decodeTimeStamp = kCMTimeInvalid};
  size_t sizes[] = {10, 20, 30};
  CMSampleBufferRef all = NULL, some = NULL;
  CMSampleBufferCreateReady(NULL, data, NULL, 3, 1, &time, 3, sizes, &all);
  ((NSMutableDictionary *)((__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(all, true))[2])[(__bridge id)kCMSampleAttachmentKey_NotSync] = @YES;
  CHECK(!CMSampleBufferCopySampleBufferForRange(NULL, all, CFRangeMake(1, 2), &some));
  CHECK(CMSampleBufferGetNumSamples(some) == 2 && CMSampleBufferGetTotalSampleSize(some) == 50);
  CHECK(!CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(some), CMTimeMake(6, 10)) && !CMTimeCompare(CMSampleBufferGetDuration(some), CMTimeMake(2, 10)));
  uint8_t first = 0;
  CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(some), 0, 1, &first);
  CHECK(first == 10 && CMBlockBufferGetDataLength(CMSampleBufferGetDataBuffer(some)) == 50);
  NSArray *about = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(some, false);
  CHECK(about.count == 2 && ![about[0] count] && [about[1] count] == 1);
  CFRelease(some);
  CHECK(CMSampleBufferCopySampleBufferForRange(NULL, all, CFRangeMake(2, 2), &some) == kCMSampleBufferError_SampleIndexOutOfRange && !some);
  __block int seen = 0;
  CHECK(CMSampleBufferCallBlockForEachSample(all, ^OSStatus(CMSampleBufferRef one, CMItemCount i) {
          CHECK(CMSampleBufferGetTotalSampleSize(one) == (size_t)(i + 1) * 10);
          return ++seen == 2 ? 7 : 0;
        }) == 7 && seen == 2);
  CFRelease(all);
  CFRelease(data);
}
static void count(void *me, void *context, OSStatus status, VTDecodeInfoFlags flags, CVImageBufferRef pixels, CMTime at, CMTime length) {
  [(__bridge NSMutableArray *)me addObject:status || !pixels ? @-1 : @(llround(CMTimeGetSeconds(at) * 25))];
}
static void several(void) {  // five compressed pictures of a film in one buffer
  AVAsset *a = [AVAsset assetWithURL:[[NSBundle mainBundle] URLForResource:@"texts" withExtension:@"mp4"]];
  AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:nil];
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:[a tracksWithMediaType:AVMediaTypeVideo].firstObject outputSettings:nil];
  [r addOutput:o];
  CHECK([r startReading]);
  CMSampleTimingInfo times[5];
  size_t sizes[5];
  NSMutableData *bytes = [NSMutableData data];
  CMFormatDescriptionRef format = NULL;
  for (int i = 0; i < 5; i++) {
    CMSampleBufferRef b = [o copyNextSampleBuffer];
    CHECK(b);
    if (!b) return;
    CMSampleBufferGetSampleTimingInfo(b, 0, times + i);
    sizes[i] = CMSampleBufferGetTotalSampleSize(b);
    NSMutableData *d = [NSMutableData dataWithLength:sizes[i]];
    CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(b), 0, sizes[i], d.mutableBytes);
    [bytes appendData:d];
    if (!format) format = (CMFormatDescriptionRef)CFRetain(CMSampleBufferGetFormatDescription(b));
    CFRelease(b);
  }
  [r cancelReading];
  CMBlockBufferRef data = NULL;
  CMBlockBufferCreateWithMemoryBlock(NULL, NULL, bytes.length, NULL, NULL, 0, bytes.length, kCMBlockBufferAssureMemoryNowFlag, &data);
  CMBlockBufferReplaceDataBytes(bytes.bytes, data, 0, bytes.length);
  CMSampleBufferRef all = NULL;
  CHECK(!CMSampleBufferCreateReady(NULL, data, format, 5, 5, times, 5, sizes, &all));
  NSMutableArray *got = [NSMutableArray array];
  VTDecompressionOutputCallbackRecord back = {count, (__bridge void *)got};
  VTDecompressionSessionRef s = NULL;
  CHECK(!VTDecompressionSessionCreate(NULL, format, NULL, NULL, &back, &s));
  CHECK(!VTDecompressionSessionDecodeFrame(s, all, kVTDecodeFrame_EnableTemporalProcessing, NULL, NULL));
  VTDecompressionSessionFinishDelayedFrames(s);
  CHECK([got isEqual:(@[ @0, @1, @2, @3, @4 ])]);
  VTDecompressionSessionInvalidate(s);
  CFRelease(s);
  AVSampleBufferDisplayLayer *l = [AVSampleBufferDisplayLayer new];
  CMTimebaseRef base = NULL;
  CMTimebaseCreateWithSourceClock(NULL, CMClockGetHostTimeClock(), &base);
  CMTimebaseSetTime(base, CMTimeMake(2, 25));
  l.controlTimebase = base;
  [l.sampleBufferRenderer enqueueSampleBuffer:all];
  WAIT(l.sampleBufferRenderer.copyDisplayedPixelBuffer != NULL);
  CFRelease(base);
  CFRelease(all);
  CFRelease(data);
  CFRelease(format);
}
static void clean(void) {
  NSDictionary *right = @{(__bridge id)kCVImageBufferCleanApertureKey : @{(__bridge id)kCVImageBufferCleanApertureWidthKey : @20, (__bridge id)kCVImageBufferCleanApertureHeightKey : @20,
                                                                          (__bridge id)kCVImageBufferCleanApertureHorizontalOffsetKey : @10, (__bridge id)kCVImageBufferCleanApertureVerticalOffsetKey : @0}};
  CMSampleBufferRef b = picture(RED, GREEN, right, kCMTimeZero);
  CHECK(CGRectEqualToRect(CMVideoFormatDescriptionGetCleanAperture(CMSampleBufferGetFormatDescription(b), true), CGRectMake(20, 0, 20, 20)));
  AVSampleBufferDisplayLayer *l = [AVSampleBufferDisplayLayer new];
  l.frame = CGRectMake(0, 0, 40, 40);
  [l.sampleBufferRenderer enqueueSampleBuffer:b];
  WAIT(l.readyForDisplay);
  uint8_t data[40 * 40 * 4] = {0};
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(data, 40, 40, 8, 160, rgb, kCGImageAlphaPremultipliedLast);
  [l renderInContext:c];
  CGContextRelease(c);
  CGColorSpaceRelease(rgb);
  for (int x = 5; x < 40; x += 10) CHECK(data[(20 * 40 + x) * 4] < 20 && data[(20 * 40 + x) * 4 + 1] > 235);  // green from one edge to the other
  CHECK(data[(2 * 40 + 20) * 4 + 1] > 235);  // and it is a square now
  CFRelease(b);
}
static int shade(AVSampleBufferDisplayLayer *l) {
  CVPixelBufferRef b = [l.sampleBufferRenderer copyDisplayedPixelBuffer];
  if (!b) return -1;
  CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  int v = *(uint8_t *)CVPixelBufferGetBaseAddress(b);
  CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  CVPixelBufferRelease(b);
  return v;
}
static void backwards(BOOL late) {  // pictures of 0.3 to 0 s, each with its number as a colour; late: all are there before the time runs
  AVSampleBufferDisplayLayer *l = [AVSampleBufferDisplayLayer new];
  CMTimebaseRef base = NULL;
  CMTimebaseCreateWithSourceClock(NULL, CMClockGetHostTimeClock(), &base);
  CMTimebaseSetTime(base, CMTimeMake(39, 100));
  l.controlTimebase = base;
  for (int i = 3; i >= 0; i--) {
    CMSampleBufferRef b = picture((uint8_t[]){(uint8_t)i, 0, 0, 255}, RED, nil, CMTimeMake(i, 10));
    [l.sampleBufferRenderer enqueueSampleBuffer:b];
    CFRelease(b);
  }
  if (late) {
    WAIT(shade(l) >= 0);
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
    CHECK(shade(l) == 3);  // the picture of the time that stands still, not the last one that came
  }
  double slow = MAX(1, NSProcessInfo.processInfo.environment[@"APKSIM_TEST_SLOW"].doubleValue);  // as in tests/apptest.py
  CMTimebaseSetRate(base, -0.5 / slow);  // each picture stays for 0.2 s, times that
  NSMutableArray *seen = [NSMutableArray array];
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:3 * slow];
  while (until.timeIntervalSinceNow > 0 && ![seen.lastObject isEqual:@0]) {
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    NSNumber *n = @(shade(l));
    if (n.intValue >= 0 && ![n isEqual:seen.lastObject]) [seen addObject:n];
  }
  CHECK([seen isEqual:(@[ @3, @2, @1, @0 ])]);
  if (![seen isEqual:(@[ @3, @2, @1, @0 ])]) NSLog(@"seen %@", [seen componentsJoinedByString:@" "]);
  NEAR(CMTimeGetSeconds(CMTimebaseGetTime(base)), 0.09, 0.05);
  l.controlTimebase = NULL;
  CFRelease(base);
}
void checkBuffers(void) {
  parts();
  clean();
  backwards(NO);
  backwards(YES);
  if (getenv("CHECKMEDIA_HTTP")) several();  // with a decoder
}
