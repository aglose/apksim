// Core Video's pixel buffers, Core Media's block and sample buffers, and what audio units and video codecs answer.
#import <AudioToolbox/AudioToolbox.h>
#import <CoreMedia/CoreMedia.h>
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>

#define CHECK(x) do { if (!(x)) { NSLog(@"FAIL %s:%d %s", __func__, __LINE__, #x); exit(1); } } while (0)

static int freed;
static void bytesDone(void *context, const void *base) { freed += *(int *)context; }
static void pixels(void) {
  CVPixelBufferRef b = NULL;
  CHECK(!CVPixelBufferCreate(NULL, 30, 20, kCVPixelFormatType_32BGRA, NULL, &b) && b);
  CHECK(CVPixelBufferGetWidth(b) == 30 && CVPixelBufferGetHeight(b) == 20 && CVPixelBufferGetPixelFormatType(b) == 'BGRA' && !CVPixelBufferIsPlanar(b));
  size_t row = CVPixelBufferGetBytesPerRow(b);
  CHECK(row >= 120 && !CVPixelBufferLockBaseAddress(b, 0));
  uint8_t *p = CVPixelBufferGetBaseAddress(b);
  p[19 * row + 119] = 7;
  CHECK(!CVPixelBufferUnlockBaseAddress(b, 0) && CVPixelBufferGetDataSize(b) >= 20 * row && CFGetTypeID(b) == CVPixelBufferGetTypeID());
  CVBufferSetAttachment(b, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
  CVBufferSetAttachment(b, CFSTR("own"), CFSTR("x"), kCVAttachmentMode_ShouldNotPropagate);
  CVAttachmentMode mode = 9;
  CHECK(CFEqual(CVBufferGetAttachment(b, kCVImageBufferYCbCrMatrixKey, &mode), kCVImageBufferYCbCrMatrix_ITU_R_709_2) && mode == kCVAttachmentMode_ShouldPropagate);

  CVPixelBufferRef yuv = NULL;
  NSDictionary *wanted = @{(id)kCVPixelBufferIOSurfacePropertiesKey : @{}, (id)kCVPixelBufferWidthKey : @33, (id)kCVPixelBufferHeightKey : @17,
                           (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)};
  CVPixelBufferPoolRef pool = NULL;
  CHECK(!CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)wanted, &pool) && !CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &yuv));
  CHECK(CVPixelBufferGetPlaneCount(yuv) == 2 && CVPixelBufferGetWidthOfPlane(yuv, 1) == 17 && CVPixelBufferGetHeightOfPlane(yuv, 1) == 9 && CVPixelBufferGetBytesPerRowOfPlane(yuv, 1) >= 34);
  uint8_t *y = CVPixelBufferGetBaseAddressOfPlane(yuv, 0), *c = CVPixelBufferGetBaseAddressOfPlane(yuv, 1);
  CHECK(c >= y + 17 * CVPixelBufferGetBytesPerRowOfPlane(yuv, 0));
  CVPlanarPixelBufferInfo_YCbCrBiPlanar *info = CVPixelBufferGetBaseAddress(yuv);
  CHECK((uint8_t *)info + CFSwapInt32BigToHost((uint32_t)info->componentInfoCbCr.offset) == c);
  CVBufferPropagateAttachments(b, yuv);
  CHECK(CVBufferHasAttachment(yuv, kCVImageBufferYCbCrMatrixKey) && !CVBufferHasAttachment(yuv, CFSTR("own")));
  CVPixelBufferPoolRelease(pool);
  CVPixelBufferRelease(yuv);
  CVPixelBufferRelease(b);

  static uint8_t own[64];
  int one = 1;
  CHECK(!CVPixelBufferCreateWithBytes(NULL, 4, 4, kCVPixelFormatType_32RGBA, own, 16, bytesDone, &one, NULL, &b) && CVPixelBufferGetBaseAddress(b) == own);
  CVPixelBufferRelease(b);
  CHECK(freed == 1);
  CHECK(CVPixelBufferCreate(NULL, 0, 4, 'BGRA', NULL, &b) == kCVReturnInvalidSize && !b);
}

static void blocks(void) {
  static char fixed[] = "0123456789";
  CMBlockBufferRef a = NULL, b = NULL, whole = NULL;
  CHECK(!CMBlockBufferCreateWithMemoryBlock(NULL, fixed, 10, kCFAllocatorNull, NULL, 2, 5, 0, &a) && CMBlockBufferGetDataLength(a) == 5);
  CHECK(!CMBlockBufferCreateWithMemoryBlock(NULL, NULL, 4, NULL, NULL, 0, 4, 0, &b));
  char out[16] = {0}, *at = NULL;
  CHECK(CMBlockBufferCopyDataBytes(b, 0, 4, out) == kCMBlockBufferUnallocatedBlockErr);
  CHECK(!CMBlockBufferReplaceDataBytes("abcd", b, 0, 4) && !CMBlockBufferAppendBufferReference(a, b, 1, 3, 0));
  CHECK(CMBlockBufferGetDataLength(a) == 8 && !CMBlockBufferCopyDataBytes(a, 0, 8, out) && !strcmp(out, "23456bcd"));
  size_t here = 0, all = 0;
  CHECK(!CMBlockBufferGetDataPointer(a, 1, &here, &all, &at) && here == 4 && all == 8 && at == fixed + 3);
  CHECK(!CMBlockBufferIsRangeContiguous(a, 0, 8) && CMBlockBufferIsRangeContiguous(a, 5, 3));
  CHECK(!CMBlockBufferCreateContiguous(NULL, a, NULL, NULL, 0, 0, 0, &whole) && !CMBlockBufferGetDataPointer(whole, 0, &here, NULL, &at) && here == 8 && !memcmp(at, "23456bcd", 8));
  CHECK(CMBlockBufferCopyDataBytes(a, 7, 2, out) == kCMBlockBufferBadLengthParameterErr);
  CFRelease(a);
  CFRelease(b);
  CFRelease(whole);
}

static NSData *packed(NSString *bits) {
  NSMutableData *d = [NSMutableData dataWithLength:(bits.length + 7) / 8];
  for (NSUInteger i = 0; i < bits.length; i++) if ([bits characterAtIndex:i] == '1') ((uint8_t *)d.mutableBytes)[i / 8] |= 0x80 >> (i % 8);
  return d;
}
static void samples(void) {
  // 1920 x 1080 in 120 x 68 macroblocks, the last 8 lines cut off.
  NSMutableData *sps = [NSMutableData dataWithBytes:(uint8_t[]){0x67, 0x42, 0xc0, 0x1e} length:4];
  [sps appendData:packed(@"1" "1" "011" "010" "0" "0000001111000" "0000001000100" "1" "1" "1" "1" "1" "1" "00101" "0" "1")];
  uint8_t pps[] = {0x68, 0xce, 0x3c, 0x80};
  const uint8_t *sets[] = {sps.bytes, pps};
  size_t sizes[] = {sps.length, 4}, size = 0, count = 0;
  CMFormatDescriptionRef format = NULL, same = NULL;
  CHECK(!CMVideoFormatDescriptionCreateFromH264ParameterSets(NULL, 2, sets, sizes, 4, &format));
  CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(format);
  CHECK(d.width == 1920 && d.height == 1080 && CMFormatDescriptionGetMediaSubType(format) == 'avc1' && CMFormatDescriptionGetMediaType(format) == 'vide');
  CFDictionaryRef atoms = CMFormatDescriptionGetExtension(format, kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
  CHECK(!CMVideoFormatDescriptionCreate(NULL, 'avc1', 1920, 1080, (__bridge CFDictionaryRef)@{(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms : (__bridge id)atoms}, &same));
  const uint8_t *set = NULL;
  int header = 0;
  CHECK(!CMVideoFormatDescriptionGetH264ParameterSetAtIndex(same, 1, &set, &size, &count, &header) && size == 4 && count == 2 && header == 4 && !memcmp(set, pps, 4));
  CHECK(CMFormatDescriptionEqual(format, same));

  CMBlockBufferRef data = NULL;
  CMBlockBufferCreateWithMemoryBlock(NULL, NULL, 30, NULL, NULL, 0, 30, kCMBlockBufferAssureMemoryNowFlag, &data);
  CMSampleTimingInfo t = {CMTimeMake(1, 30), CMTimeMake(10, 30), kCMTimeInvalid};
  size_t each[] = {5, 10, 15};
  CMSampleBufferRef s = NULL, moved = NULL;
  CHECK(!CMSampleBufferCreate(NULL, data, true, NULL, NULL, format, 3, 1, &t, 3, each, &s) && CMSampleBufferDataIsReady(s) && CMSampleBufferGetDataBuffer(s) == data);
  CHECK(CMSampleBufferGetNumSamples(s) == 3 && CMSampleBufferGetTotalSampleSize(s) == 30 && CMSampleBufferGetSampleSize(s, 1) == 10);
  CHECK(!CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(s), CMTimeMake(1, 3)) && !CMTimeCompare(CMSampleBufferGetDuration(s), CMTimeMake(1, 10)));
  CHECK(!CMSampleBufferGetSampleTimingInfo(s, 2, &t) && !CMTimeCompare(t.presentationTimeStamp, CMTimeMake(12, 30)));
  CHECK(!CMSampleBufferGetSampleAttachmentsArray(s, false));
  NSArray *attached = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(s, true);
  attached[0][(id)kCMSampleAttachmentKey_NotSync] = @YES;
  CMSampleTimingInfo later = {CMTimeMake(1, 30), CMTimeMake(5, 1), kCMTimeInvalid};
  CHECK(attached.count == 3 && !CMSampleBufferCreateCopyWithNewTiming(NULL, s, 1, &later, &moved));
  CHECK(!CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(moved), CMTimeMake(5, 1)) && CMSampleBufferGetDataBuffer(moved) == data);
  CHECK(!CMSampleBufferInvalidate(moved) && !CMSampleBufferIsValid(moved) && CMSampleBufferIsValid(s));

  CVPixelBufferRef image = NULL;
  CVPixelBufferCreate(NULL, 16, 8, 'BGRA', NULL, &image);
  CMVideoFormatDescriptionRef plain = NULL;
  CMSampleBufferRef frame = NULL;
  CHECK(!CMVideoFormatDescriptionCreateForImageBuffer(NULL, image, &plain) && !CMSampleBufferCreateReadyWithImageBuffer(NULL, image, plain, &later, &frame));
  CHECK(CMSampleBufferGetImageBuffer(frame) == image && CMSampleBufferCreateReadyWithImageBuffer(NULL, image, format, &later, &frame) == kCMSampleBufferError_InvalidMediaFormat);
  VTDecompressionSessionRef decoder = NULL;
  VTCompressionSessionRef encoder = NULL;
  CHECK(VTDecompressionSessionCreate(NULL, format, NULL, NULL, NULL, &decoder) == kVTCouldNotFindVideoDecoderErr && !decoder);
  CHECK(VTCompressionSessionCreate(NULL, 16, 8, 'avc1', NULL, NULL, NULL, NULL, NULL, &encoder) == kVTCouldNotFindVideoEncoderErr && !encoder);
}

static void sound(void) {
  AudioStreamBasicDescription d = {8000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 4, 1, 4, 2, 16, 0};
  CMAudioFormatDescriptionRef format = NULL;
  CHECK(!CMAudioFormatDescriptionCreate(NULL, &d, 0, NULL, 0, NULL, NULL, &format) && CMAudioFormatDescriptionGetStreamBasicDescription(format)->mSampleRate == 8000);
  int16_t in[8] = {1, 2, 3, 4, 5, 6, 7, 8}, got[4] = {0};
  CMBlockBufferRef data = NULL;
  CMBlockBufferCreateWithMemoryBlock(NULL, in, 16, kCFAllocatorNull, NULL, 0, 16, 0, &data);
  CMSampleTimingInfo t = {CMTimeMake(1, 8000), kCMTimeZero, kCMTimeInvalid};
  CMSampleBufferRef s = NULL;
  CHECK(!CMSampleBufferCreateReady(NULL, data, format, 4, 1, &t, 1, (size_t[]){4}, &s));
  AudioBufferList list = {1, {{2, sizeof got, got}}};
  CHECK(!CMSampleBufferCopyPCMDataIntoAudioBufferList(s, 1, 2, &list) && got[0] == 3 && got[3] == 6);
  AudioComponentDescription output = {kAudioUnitType_Output, kAudioUnitSubType_RemoteIO, kAudioUnitManufacturer_Apple, 0, 0};
  CHECK(!AudioComponentFindNext(NULL, &output));
  AudioStreamBasicDescription f32 = {8000, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 8, 1, 8, 2, 32, 0};
  AudioConverterRef converter = NULL;
  CHECK(!AudioConverterNew(&d, &f32, &converter) && converter);
  float converted[8] = {0};
  UInt32 outBytes = sizeof converted;
  CHECK(!AudioConverterConvertBuffer(converter, sizeof in, in, &outBytes, converted) && outBytes == sizeof converted);
  CHECK(fabsf(converted[0] - 1.0f / 32768.0f) < 1e-4f && fabsf(converted[7] - 8.0f / 32768.0f) < 1e-4f);
  CHECK(!AudioConverterDispose(converter));
  AudioStreamBasicDescription aac = {.mSampleRate = 44100, .mFormatID = kAudioFormatMPEG4AAC, .mChannelsPerFrame = 2};
  converter = NULL;
  CHECK(AudioConverterNew(&d, &aac, &converter) == kAudioConverterErr_FormatNotSupported && !converter);
}

int main(void) {
  @autoreleasepool {
    pixels();
    blocks();
    samples();
    sound();
    NSLog(@"Media buffers OK");
  }
  return 0;
}
