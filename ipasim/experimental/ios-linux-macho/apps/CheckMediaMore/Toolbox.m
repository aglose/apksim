// AudioFormatGetProperty, channel layouts, sound of unusual widths, a seek while a file is written.
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <stddef.h>
#import "Check.h"

static UInt32 number(AudioFormatPropertyID id, UInt32 size, const void *spec) {
  UInt32 v = 0, n = 4;
  OSStatus s = AudioFormatGetProperty(id, size, spec, &n, &v);
  return s || n != 4 ? 0xDEAD : v;
}
static NSString *text(AudioFormatPropertyID id, UInt32 size, const void *spec) {
  CFStringRef t = NULL;
  UInt32 n = sizeof t;
  return AudioFormatGetProperty(id, size, spec, &n, &t) ? nil : CFBridgingRelease(t);
}
static void formats(void) {
  AudioStreamBasicDescription a = {.mSampleRate = 44100, .mFormatID = kAudioFormatMPEG4AAC, .mChannelsPerFrame = 2};
  UInt32 n = sizeof a;
  CHECK(!AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, NULL, &n, &a) && a.mFramesPerPacket == 1024 && !a.mBytesPerPacket);
  CHECK(number(kAudioFormatProperty_FormatIsVBR, sizeof a, &a) == 1 && number(kAudioFormatProperty_FormatIsExternallyFramed, sizeof a, &a) == 1);
  a = (AudioStreamBasicDescription){.mFormatID = kAudioFormatMPEG4AAC};
  static const uint8_t COOKIE[] = {0x11, 0xB0};  // AAC-LC, 48 kHz, 5.1
  CHECK(!AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 2, COOKIE, &n, &a) && a.mSampleRate == 48000 && a.mChannelsPerFrame == 6);
  AudioFormatInfo info = {a, COOKIE, 2};
  AudioFormatListItem item;
  n = sizeof item;
  CHECK(!AudioFormatGetProperty(kAudioFormatProperty_FormatList, sizeof info, &info, &n, &item) && item.mChannelLayoutTag == kAudioChannelLayoutTag_AAC_5_1 && item.mASBD.mSampleRate == 48000);
  a = (AudioStreamBasicDescription){44100, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 4, 1, 4, 2, 16, 0};
  CHECK(!number(kAudioFormatProperty_FormatIsVBR, sizeof a, &a) && [text(kAudioFormatProperty_FormatName, sizeof a, &a) isEqual:@"16-bit, interleaved"]);
  CHECK(!AudioFormatGetPropertyInfo(kAudioFormatProperty_DecodeFormatIDs, 0, NULL, &n) && n >= 4);
  static const uint8_t TAG[10] = {'I', 'D', '3', 4, 0, 0, 0, 0, 2, 1};
  CHECK(number(kAudioFormatProperty_ID3TagSize, 10, TAG) == 267);
  a.mFormatID = 'none';
  CHECK(AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, NULL, &(UInt32){sizeof a}, &a) == kAudioFormatUnknownFormatError);
}
static void layouts(void) {
  AudioChannelLayoutTag tag = kAudioChannelLayoutTag_MPEG_5_1_A;
  UInt32 n = 0;
  CHECK(!AudioFormatGetPropertyInfo(kAudioFormatProperty_ChannelLayoutForTag, 4, &tag, &n) && n == offsetof(AudioChannelLayout, mChannelDescriptions) + 6 * sizeof(AudioChannelDescription));
  NSMutableData *d = [NSMutableData dataWithLength:n];
  AudioChannelLayout *l = d.mutableBytes;
  CHECK(!AudioFormatGetProperty(kAudioFormatProperty_ChannelLayoutForTag, 4, &tag, &n, l) && l->mChannelDescriptions[3].mChannelLabel == kAudioChannelLabel_LFEScreen);
  CHECK(number(kAudioFormatProperty_TagForChannelLayout, n, l) == tag && number(kAudioFormatProperty_NumberOfChannelsForLayout, n, l) == 6);
  CHECK(number(kAudioFormatProperty_BitmapForLayoutTag, 4, &tag) == 0x3F);
  CHECK([text(kAudioFormatProperty_ChannelLayoutName, n, l) isEqual:@"5.1 (L R C LFE Ls Rs)"]);
  CHECK(!AudioFormatGetProperty(kAudioFormatProperty_ValidateChannelLayout, n, l, NULL, NULL));
  l->mNumberChannelDescriptions = 7;  // more than are there
  CHECK(AudioFormatGetProperty(kAudioFormatProperty_ValidateChannelLayout, n, l, NULL, NULL) == kAudio_ParamError);
  AudioChannelLayout five = {.mChannelLayoutTag = tag}, two = {.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo};
  const AudioChannelLayout *both[2] = {&five, &two};
  Float32 mix[12];
  n = sizeof mix;
  CHECK(!AudioFormatGetProperty(kAudioFormatProperty_MatrixMixMap, sizeof both, both, &n, mix) && mix[0] == 1 && mix[1] == 0 && fabsf(mix[4] - 0.7071f) < 1e-4f && mix[6] == 0 && mix[9] == 0);
  AVAudioChannelLayout *k = [[AVAudioChannelLayout alloc] initWithLayoutTag:tag];
  AVAudioFormat *f = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channelLayout:k];
  CHECK(f.channelCount == 6 && f.channelLayout.layoutTag == tag);
  size_t size = 0;
  const AudioChannelLayout *kept = CMAudioFormatDescriptionGetChannelLayout(f.formatDescription, &size);
  CHECK(kept && size >= 12 && kept->mChannelLayoutTag == tag);
  CHECK([[[AVAudioFormat alloc] initWithCMAudioFormatDescription:f.formatDescription] isEqual:f]);
  CMAudioFormatDescriptionRef bare = NULL;
  CMAudioFormatDescriptionCreate(NULL, f.streamDescription, 0, NULL, 0, NULL, NULL, &bare);
  CHECK(bare && !CMAudioFormatDescriptionGetChannelLayout(bare, NULL) && !CMFormatDescriptionEqual(bare, f.formatDescription));
  if (bare) CFRelease(bare);
}
static void widths(void) {
  // 20 bits in the high part of four bytes, big end first; and 24 bits in the low part of four.
  AudioStreamBasicDescription from = {48000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsAlignedHigh | kAudioFormatFlagIsBigEndian, 4, 1, 4, 1, 20, 0};
  AudioStreamBasicDescription low = {48000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger, 8, 1, 8, 2, 24, 0};
  AudioStreamBasicDescription real = {48000, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 4, 1, 4, 1, 32, 0};
  const uint8_t in[8] = {0x40, 0, 0x0F, 0xFF, 0xC0, 0, 0, 0};  // a half, with bits that do not count, and minus a half
  float out[2] = {0};
  int32_t wide[4] = {0};
  UInt32 n = sizeof out;
  AudioConverterRef c = NULL;
  CHECK(!AudioConverterNew(&from, &real, &c));
  if (c) CHECK(!AudioConverterConvertBuffer(c, 8, in, &n, out) && n == 8 && out[0] == 0.5f && out[1] == -0.5f);
  if (c) AudioConverterDispose(c);
  c = NULL;
  n = sizeof wide;
  CHECK(!AudioConverterNew(&real, &low, &c));
  if (c) CHECK(!AudioConverterConvertBuffer(c, 8, out, &n, wide) && n == 16 && (wide[0] & 0xFFFFFF) == 0x400000 && (wide[1] & 0xFFFFFF) == 0x400000 && (wide[2] & 0xFFFFFF) == 0xC00000);
  if (c) AudioConverterDispose(c);
}
typedef struct { float data[4096]; UInt32 at; } Ramp;
static OSStatus feed(AudioConverterRef c, UInt32 *packets, AudioBufferList *list, AudioStreamPacketDescription **d, void *context) {
  Ramp *r = context;
  *packets = MIN(*packets, 4096 - r->at);
  list->mBuffers[0] = (AudioBuffer){1, *packets * 4, r->data + r->at};
  r->at += *packets;
  return 0;
}
static void priming(void) {
  AudioStreamBasicDescription a = {48000, kAudioFormatLinearPCM, kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, 4, 1, 4, 1, 32, 0}, b = a;
  b.mSampleRate = 24000;
  AudioConverterRef c = NULL;
  CHECK(!AudioConverterNew(&a, &b, &c));
  AudioConverterPrimeInfo info = {200, 0}, back = {0};
  UInt32 n = sizeof back, frames = 100;
  CHECK(!AudioConverterSetProperty(c, kAudioConverterPrimeInfo, sizeof info, &info) && !AudioConverterGetProperty(c, kAudioConverterPrimeInfo, &n, &back) && back.leadingFrames == 200);
  static Ramp r;
  for (int i = 0; i < 4096; i++) r.data[i] = (float)i / 4096;
  float out[100];
  AudioBufferList list = {1, {{1, sizeof out, out}}};
  CHECK(!AudioConverterFillComplexBuffer(c, feed, &r, &frames, &list, NULL) && frames == 100);
  NEAR(out[0], 200 / 4096.0, 1e-3);
  NEAR(out[50], 300 / 4096.0, 1e-3);
  AudioConverterDispose(c);
}
static void seeking(void) {
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"seek.wav"]];
  AudioStreamBasicDescription a = {8000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 2, 1, 2, 1, 16, 0};
  ExtAudioFileRef f = NULL;
  CHECK(!ExtAudioFileCreateWithURL((__bridge CFURLRef)url, kAudioFileWAVEType, &a, NULL, kAudioFileFlags_EraseFile, &f));
  int16_t some[100];
  for (int i = 0; i < 100; i++) some[i] = 1;
  AudioBufferList list = {1, {{1, 200, some}}};
  CHECK(!ExtAudioFileWrite(f, 100, &list));
  CHECK(!ExtAudioFileSeek(f, 40) && ExtAudioFileSeek(f, 101) == kExtAudioFileError_InvalidSeek);
  for (int i = 0; i < 100; i++) some[i] = 2;
  list.mBuffers[0].mDataByteSize = 20;
  SInt64 at = 0;
  CHECK(!ExtAudioFileWrite(f, 10, &list) && !ExtAudioFileTell(f, &at) && at == 50 && !ExtAudioFileDispose(f));
  NSData *d = [NSData dataWithContentsOfURL:url];
  const int16_t *s = (const int16_t *)((const uint8_t *)d.bytes + 44);
  CHECK(d.length == 244 && s[39] == 1 && s[40] == 2 && s[49] == 2 && s[50] == 1 && s[99] == 1);
}
static void head(void) {  // a layout that comes without the place of a first description
  AudioChannelLayout *given = malloc(offsetof(AudioChannelLayout, mChannelDescriptions));
  given->mChannelLayoutTag = kAudioChannelLayoutTag_Stereo, given->mChannelBitmap = 0, given->mNumberChannelDescriptions = 0;
  AudioStreamBasicDescription a = {8000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 4, 1, 4, 2, 16, 0};
  CMAudioFormatDescriptionRef d = NULL;
  size_t size = 0;
  CHECK(!CMAudioFormatDescriptionCreate(NULL, &a, offsetof(AudioChannelLayout, mChannelDescriptions), given, 0, NULL, NULL, &d));
  free(given);
  const AudioChannelLayout *kept = CMAudioFormatDescriptionGetChannelLayout(d, &size);
  CHECK(kept && size == sizeof *kept && kept->mChannelLayoutTag == kAudioChannelLayoutTag_Stereo && !kept->mChannelDescriptions[0].mChannelLabel);
  CHECK([[AVAudioFormat alloc] initWithCMAudioFormatDescription:d].channelLayout.layoutTag == kAudioChannelLayoutTag_Stereo);
  CFRelease(d);
}
void checkToolbox(void) {
  head();
  formats();
  layouts();
  widths();
  priming();
  seeking();
}
