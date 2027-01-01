// AudioFormatGetProperty: what is known about the formats of sound and about channel layouts.
#import <AudioToolbox/AudioToolbox.h>
#import <Foundation/Foundation.h>
#include "Layout.h"
#include "MediaFile.h"
#include "Mix.h"
#include "apx.h"
#include "media_decoder.h"

typedef AudioStreamBasicDescription Format;

// ---- Channel layouts ----
// Which channel comes where, by the documentation of the tags and the public description of the CAF format.
// UNDOCUMENTED: which of the labels stands for a "rear" loudspeaker of a cube, and that Mono is the centre.
#define K(name) kAudioChannelLabel_##name
static const struct { AudioChannelLayoutTag tag; UInt32 labels[16]; } LAYOUTS[] = {
  {kAudioChannelLayoutTag_Mono, {K(Center)}},
  {kAudioChannelLayoutTag_Stereo, {K(Left), K(Right)}},
  {kAudioChannelLayoutTag_StereoHeadphones, {K(HeadphonesLeft), K(HeadphonesRight)}},
  {kAudioChannelLayoutTag_MatrixStereo, {K(LeftTotal), K(RightTotal)}},
  {kAudioChannelLayoutTag_MidSide, {K(MS_Mid), K(MS_Side)}},
  {kAudioChannelLayoutTag_XY, {K(XY_X), K(XY_Y)}},
  {kAudioChannelLayoutTag_Binaural, {K(Left), K(Right)}},
  {kAudioChannelLayoutTag_Ambisonic_B_Format, {K(Ambisonic_W), K(Ambisonic_X), K(Ambisonic_Y), K(Ambisonic_Z)}},
  {kAudioChannelLayoutTag_Quadraphonic, {K(Left), K(Right), K(LeftSurround), K(RightSurround)}},
  {kAudioChannelLayoutTag_Pentagonal, {K(Left), K(Right), K(LeftSurround), K(RightSurround), K(Center)}},
  {kAudioChannelLayoutTag_Hexagonal, {K(Left), K(Right), K(LeftSurround), K(RightSurround), K(Center), K(CenterSurround)}},
  {kAudioChannelLayoutTag_Octagonal, {K(Left), K(Right), K(LeftSurround), K(RightSurround), K(Center), K(CenterSurround), K(LeftWide), K(RightWide)}},
  {kAudioChannelLayoutTag_Cube, {K(Left), K(Right), K(LeftSurround), K(RightSurround), K(VerticalHeightLeft), K(VerticalHeightRight), K(TopBackLeft), K(TopBackRight)}},
  {kAudioChannelLayoutTag_SMPTE_DTV, {K(Left), K(Right), K(Center), K(LFEScreen), K(LeftSurround), K(RightSurround), K(LeftTotal), K(RightTotal)}},
  {kAudioChannelLayoutTag_TMH_10_2_std, {K(Left), K(Right), K(Center), K(VerticalHeightCenter), K(LeftSurroundDirect), K(RightSurroundDirect), K(LeftSurround), K(RightSurround),
                                         K(VerticalHeightLeft), K(VerticalHeightRight), K(LeftWide), K(RightWide), K(CenterSurroundDirect), K(CenterSurround), K(LFEScreen), K(LFE2)}},
  {kAudioChannelLayoutTag_MPEG_3_0_A, {K(Left), K(Right), K(Center)}},
  {kAudioChannelLayoutTag_MPEG_3_0_B, {K(Center), K(Left), K(Right)}},
  {kAudioChannelLayoutTag_MPEG_4_0_A, {K(Left), K(Right), K(Center), K(CenterSurround)}},
  {kAudioChannelLayoutTag_MPEG_4_0_B, {K(Center), K(Left), K(Right), K(CenterSurround)}},
  {kAudioChannelLayoutTag_MPEG_5_0_A, {K(Left), K(Right), K(Center), K(LeftSurround), K(RightSurround)}},
  {kAudioChannelLayoutTag_MPEG_5_0_B, {K(Left), K(Right), K(LeftSurround), K(RightSurround), K(Center)}},
  {kAudioChannelLayoutTag_MPEG_5_0_C, {K(Left), K(Center), K(Right), K(LeftSurround), K(RightSurround)}},
  {kAudioChannelLayoutTag_MPEG_5_0_D, {K(Center), K(Left), K(Right), K(LeftSurround), K(RightSurround)}},
  {kAudioChannelLayoutTag_MPEG_5_1_A, {K(Left), K(Right), K(Center), K(LFEScreen), K(LeftSurround), K(RightSurround)}},
  {kAudioChannelLayoutTag_MPEG_5_1_B, {K(Left), K(Right), K(LeftSurround), K(RightSurround), K(Center), K(LFEScreen)}},
  {kAudioChannelLayoutTag_MPEG_5_1_C, {K(Left), K(Center), K(Right), K(LeftSurround), K(RightSurround), K(LFEScreen)}},
  {kAudioChannelLayoutTag_MPEG_5_1_D, {K(Center), K(Left), K(Right), K(LeftSurround), K(RightSurround), K(LFEScreen)}},
  {kAudioChannelLayoutTag_MPEG_6_1_A, {K(Left), K(Right), K(Center), K(LFEScreen), K(LeftSurround), K(RightSurround), K(CenterSurround)}},
  {kAudioChannelLayoutTag_MPEG_7_1_A, {K(Left), K(Right), K(Center), K(LFEScreen), K(LeftSurround), K(RightSurround), K(LeftCenter), K(RightCenter)}},
  {kAudioChannelLayoutTag_MPEG_7_1_B, {K(Center), K(LeftCenter), K(RightCenter), K(Left), K(Right), K(LeftSurround), K(RightSurround), K(LFEScreen)}},
  {kAudioChannelLayoutTag_MPEG_7_1_C, {K(Left), K(Right), K(Center), K(LFEScreen), K(LeftSurround), K(RightSurround), K(RearSurroundLeft), K(RearSurroundRight)}},
  {kAudioChannelLayoutTag_Emagic_Default_7_1, {K(Left), K(Right), K(LeftSurround), K(RightSurround), K(Center), K(LFEScreen), K(LeftCenter), K(RightCenter)}},
  {kAudioChannelLayoutTag_ITU_2_1, {K(Left), K(Right), K(CenterSurround)}},
  {kAudioChannelLayoutTag_ITU_2_2, {K(Left), K(Right), K(LeftSurround), K(RightSurround)}},
  {kAudioChannelLayoutTag_DVD_4, {K(Left), K(Right), K(LFEScreen)}},
  {kAudioChannelLayoutTag_DVD_5, {K(Left), K(Right), K(LFEScreen), K(CenterSurround)}},
  {kAudioChannelLayoutTag_DVD_6, {K(Left), K(Right), K(LFEScreen), K(LeftSurround), K(RightSurround)}},
  {kAudioChannelLayoutTag_DVD_10, {K(Left), K(Right), K(Center), K(LFEScreen)}},
  {kAudioChannelLayoutTag_DVD_11, {K(Left), K(Right), K(Center), K(LFEScreen), K(CenterSurround)}},
  {kAudioChannelLayoutTag_DVD_18, {K(Left), K(Right), K(LeftSurround), K(RightSurround), K(LFEScreen)}},
  {kAudioChannelLayoutTag_AudioUnit_6_0, {K(Left), K(Right), K(LeftSurround), K(RightSurround), K(Center), K(CenterSurround)}},
  {kAudioChannelLayoutTag_AudioUnit_7_0, {K(Left), K(Right), K(LeftSurround), K(RightSurround), K(Center), K(RearSurroundLeft), K(RearSurroundRight)}},
  {kAudioChannelLayoutTag_AAC_6_0, {K(Center), K(Left), K(Right), K(LeftSurround), K(RightSurround), K(CenterSurround)}},
  {kAudioChannelLayoutTag_AAC_6_1, {K(Center), K(Left), K(Right), K(LeftSurround), K(RightSurround), K(CenterSurround), K(LFEScreen)}},
  {kAudioChannelLayoutTag_AAC_7_0, {K(Center), K(Left), K(Right), K(LeftSurround), K(RightSurround), K(RearSurroundLeft), K(RearSurroundRight)}},
  {kAudioChannelLayoutTag_AAC_Octagonal, {K(Center), K(Left), K(Right), K(LeftSurround), K(RightSurround), K(RearSurroundLeft), K(RearSurroundRight), K(CenterSurround)}},
};
#undef K
enum { LAYOUTS_N = sizeof LAYOUTS / sizeof *LAYOUTS };
// UNDOCUMENTED: the words of the names. The short ones are those of the CAF format's description.
static const struct { AudioChannelLabel label; const char *name, *brief; } CHANNELS[] = {
  {kAudioChannelLabel_Left, "Left", "L"}, {kAudioChannelLabel_Right, "Right", "R"}, {kAudioChannelLabel_Center, "Center", "C"}, {kAudioChannelLabel_LFEScreen, "LFE Screen", "LFE"},
  {kAudioChannelLabel_LeftSurround, "Left Surround", "Ls"}, {kAudioChannelLabel_RightSurround, "Right Surround", "Rs"}, {kAudioChannelLabel_LeftCenter, "Left Center", "Lc"},
  {kAudioChannelLabel_RightCenter, "Right Center", "Rc"}, {kAudioChannelLabel_CenterSurround, "Center Surround", "Cs"},
  {kAudioChannelLabel_LeftSurroundDirect, "Left Surround Direct", "Lsd"}, {kAudioChannelLabel_RightSurroundDirect, "Right Surround Direct", "Rsd"},
  {kAudioChannelLabel_TopCenterSurround, "Top Center Surround", "Ts"}, {kAudioChannelLabel_VerticalHeightLeft, "Vertical Height Left", "Vhl"},
  {kAudioChannelLabel_VerticalHeightCenter, "Vertical Height Center", "Vhc"}, {kAudioChannelLabel_VerticalHeightRight, "Vertical Height Right", "Vhr"},
  {kAudioChannelLabel_TopBackLeft, "Top Back Left", "Tbl"}, {kAudioChannelLabel_TopBackCenter, "Top Back Center", "Tbc"}, {kAudioChannelLabel_TopBackRight, "Top Back Right", "Tbr"},
  {kAudioChannelLabel_RearSurroundLeft, "Rear Surround Left", "Rls"}, {kAudioChannelLabel_RearSurroundRight, "Rear Surround Right", "Rrs"},
  {kAudioChannelLabel_LeftWide, "Left Wide", "Lw"}, {kAudioChannelLabel_RightWide, "Right Wide", "Rw"}, {kAudioChannelLabel_LFE2, "LFE 2", "LFE2"},
  {kAudioChannelLabel_LeftTotal, "Left Total", "Lt"}, {kAudioChannelLabel_RightTotal, "Right Total", "Rt"}, {kAudioChannelLabel_HearingImpaired, "Hearing Impaired", "HI"},
  {kAudioChannelLabel_Narration, "Narration", "VI"}, {kAudioChannelLabel_Mono, "Mono", "M"}, {kAudioChannelLabel_DialogCentricMix, "Dialog Centric Mix", "DCM"},
  {kAudioChannelLabel_CenterSurroundDirect, "Center Surround Direct", "Csd"}, {kAudioChannelLabel_Ambisonic_W, "Ambisonic W", "W"}, {kAudioChannelLabel_Ambisonic_X, "Ambisonic X", "X"},
  {kAudioChannelLabel_Ambisonic_Y, "Ambisonic Y", "Y"}, {kAudioChannelLabel_Ambisonic_Z, "Ambisonic Z", "Z"}, {kAudioChannelLabel_MS_Mid, "Mid", "Mid"},
  {kAudioChannelLabel_MS_Side, "Side", "Side"}, {kAudioChannelLabel_XY_X, "X", "X"}, {kAudioChannelLabel_XY_Y, "Y", "Y"}, {kAudioChannelLabel_HeadphonesLeft, "Headphones Left", "Hl"},
  {kAudioChannelLabel_HeadphonesRight, "Headphones Right", "Hr"}, {kAudioChannelLabel_ClickTrack, "Click Track", "Click"}, {kAudioChannelLabel_ForeignLanguage, "Foreign Language", "FL"},
  {kAudioChannelLabel_Unused, "Unused", "-"}, {kAudioChannelLabel_Unknown, "Unknown", "?"}, {kAudioChannelLabel_UseCoordinates, "Coordinates", "+"},
};
static const char *nameOf(AudioChannelLabel l, BOOL brief) {
  for (size_t i = 0; i < sizeof CHANNELS / sizeof *CHANNELS; i++) if (CHANNELS[i].label == l) return brief ? CHANNELS[i].brief : CHANNELS[i].name;
  return NULL;
}
static AudioChannelLabel ofBit(int bit) { return (AudioChannelLabel)bit + 1; }  // the format's description numbers both in one order
// A layout as an app gave it: its labels, one for each channel. Nil and an error where it is not right.
static NSArray<NSNumber *> *labelsOf(const AudioChannelLayout *l, UInt32 size, OSStatus *status) {
  *status = kAudio_ParamError;
  if (!l || size < APX_LAYOUT_HEAD) return nil;
  NSMutableArray *all = [NSMutableArray array];
  AudioChannelLayoutTag tag = l->mChannelLayoutTag;
  if (tag == kAudioChannelLayoutTag_UseChannelDescriptions) {
    if (!l->mNumberChannelDescriptions || l->mNumberChannelDescriptions > (size - APX_LAYOUT_HEAD) / sizeof(AudioChannelDescription)) return nil;
    for (UInt32 i = 0; i < l->mNumberChannelDescriptions; i++) [all addObject:@(l->mChannelDescriptions[i].mChannelLabel)];
  } else if (tag == kAudioChannelLayoutTag_UseChannelBitmap) {
    if (!l->mChannelBitmap) return nil;
    for (int i = 0; i < 32; i++) if (l->mChannelBitmap >> i & 1) [all addObject:@(ofBit(i))];
  } else {
    for (int i = 0; i < LAYOUTS_N; i++) {
      if (LAYOUTS[i].tag != tag) continue;
      for (UInt32 c = 0; c < (tag & 0xFFFF); c++) [all addObject:@(LAYOUTS[i].labels[c])];
    }
  }
  *status = kAudioFormatUnknownFormatError;
  if (!all.count) return nil;
  for (NSNumber *n in all) if (!nameOf(n.unsignedIntValue, YES)) return nil;
  *status = 0;
  return all;
}
static AudioChannelLayoutTag tagOf(NSArray<NSNumber *> *labels) {  // 0: none is like it
  for (int i = 0; i < LAYOUTS_N; i++) {
    BOOL same = (LAYOUTS[i].tag & 0xFFFF) == labels.count;
    for (UInt32 c = 0; same && c < labels.count; c++) same = LAYOUTS[i].labels[c] == labels[c].unsignedIntValue;
    if (same) return LAYOUTS[i].tag;
  }
  return labels.count == 1 && labels[0].unsignedIntValue == kAudioChannelLabel_Mono ? kAudioChannelLayoutTag_Mono : 0;
}
static NSData *described(NSArray<NSNumber *> *labels) {
  NSMutableData *d = [NSMutableData dataWithLength:APX_LAYOUT_HEAD + labels.count * sizeof(AudioChannelDescription)];
  AudioChannelLayout *l = d.mutableBytes;
  l->mNumberChannelDescriptions = (UInt32)labels.count;
  for (NSUInteger i = 0; i < labels.count; i++) l->mChannelDescriptions[i].mChannelLabel = labels[i].unsignedIntValue;
  return d;
}
static NSString *layoutName(NSArray<NSNumber *> *labels, BOOL simple) {
  UInt32 low = 0, tag = tagOf(labels);
  NSMutableArray *brief = [NSMutableArray array];
  for (NSNumber *n in labels) {
    low += n.unsignedIntValue == kAudioChannelLabel_LFEScreen || n.unsignedIntValue == kAudioChannelLabel_LFE2;
    [brief addObject:@(nameOf(n.unsignedIntValue, YES))];
  }
  NSString *name = tag == kAudioChannelLayoutTag_Mono ? @"Mono" : tag == kAudioChannelLayoutTag_Stereo ? @"Stereo" : tag == kAudioChannelLayoutTag_Quadraphonic ? @"Quadraphonic"
                 : [NSString stringWithFormat:@"%u.%u", (unsigned)labels.count - low, (unsigned)low];
  return simple || labels.count == 1 ? name : [NSString stringWithFormat:@"%@ (%@)", name, [brief componentsJoinedByString:@" "]];
}
// How loud each channel that comes in is in each that goes out. Down to two or one by the public recommendation ITU-R BS.775: the centre and the
// surrounds 3 dB lower, the low-frequency channel not at all.
static NSData *mixOf(NSArray<NSNumber *> *in, NSArray<NSNumber *> *out) {
  if (in.count * out.count > 4096) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:in.count * out.count * sizeof(Float32)];
  Float32 *m = d.mutableBytes;
  const Float32 less = 0.70710678f;
  for (NSUInteger i = 0; i < in.count; i++) {
    UInt32 from = in[i].unsignedIntValue;
    NSUInteger same = [out indexOfObject:in[i]];
    if (same != NSNotFound) {
      m[i * out.count + same] = 1;
      continue;
    }
    if (from == kAudioChannelLabel_LFEScreen || from == kAudioChannelLabel_LFE2) continue;
    BOOL left = from == kAudioChannelLabel_Left || from == kAudioChannelLabel_LeftSurround || from == kAudioChannelLabel_RearSurroundLeft || from == kAudioChannelLabel_LeftCenter;
    BOOL right = from == kAudioChannelLabel_Right || from == kAudioChannelLabel_RightSurround || from == kAudioChannelLabel_RearSurroundRight || from == kAudioChannelLabel_RightCenter;
    BOOL middle = from == kAudioChannelLabel_Center || from == kAudioChannelLabel_Mono || from == kAudioChannelLabel_CenterSurround;
    if (!left && !right && !middle) return nil;
    BOOL front = from == kAudioChannelLabel_Left || from == kAudioChannelLabel_Right;
    if (out.count == 1) {
      m[i] = middle && from != kAudioChannelLabel_CenterSurround ? 1 : front ? less : 0.5f;
      continue;
    }
    NSUInteger l = [out indexOfObject:@(kAudioChannelLabel_Left)], r = [out indexOfObject:@(kAudioChannelLabel_Right)];
    if (l == NSNotFound || r == NSNotFound) return nil;
    if (left || middle) m[i * out.count + l] = less;
    if (right || middle) m[i * out.count + r] = less;
  }
  return d;
}

// ---- Formats ----
static const struct { AudioFormatID format; const char *name; UInt32 frames, bytes; } FORMATS[] = {  // of a packet: its frames, and its bytes for each channel, 0: they vary
  {kAudioFormatLinearPCM, "Linear PCM", 1, 0}, {kAudioFormatMPEG4AAC, "MPEG-4 AAC", 1024, 0}, {kAudioFormatMPEGLayer3, "MPEG Layer 3", 1152, 0}, {kAudioFormatAppleLossless, "Apple Lossless", 4096, 0},
  {kAudioFormatAppleIMA4, "IMA 4:1", 64, 34}, {kAudioFormatULaw, "µ-Law 2:1", 1, 1}, {kAudioFormatALaw, "A-Law 2:1", 1, 1}, {kAudioFormatAC3, "AC-3", 1536, 0},
  {kAudioFormatEnhancedAC3, "Enhanced AC-3", 0, 0}, {kAudioFormatFLAC, "FLAC", 0, 0}, {kAudioFormatOpus, "Opus", 960, 0},
};
enum { FORMATS_N = sizeof FORMATS / sizeof *FORMATS };
static int formatAt(AudioFormatID id) {
  for (int i = 0; i < FORMATS_N; i++) if (FORMATS[i].format == id) return i;
  return -1;
}
static BOOL canDecode(AudioFormatID id) {
  if (id == kAudioFormatLinearPCM) return YES;
  const ApxMediaDecoder *t = apx_media_decoder();
  return t && t->can(id == kAudioFormatMPEG4AAC ? 'mp4a' : id);
}
// ISO/IEC 14496-3's AudioSpecificConfig, as far as its rate and channels.
static UInt32 bits(const uint8_t *p, size_t size, size_t *at, int n) {
  UInt32 v = 0;
  for (; n > 0; n--, (*at)++) v = v << 1 | (*at / 8 < size ? p[*at / 8] >> (7 - *at % 8) & 1 : 0);
  return v;
}
static BOOL aac(const uint8_t *p, size_t size, Format *a) {
  static const int RATES[13] = {96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350};
  size_t at = 0;
  if (!p || size < 2) return NO;
  if (bits(p, size, &at, 5) == 31) bits(p, size, &at, 6);
  UInt32 rate = bits(p, size, &at, 4), hertz = rate == 15 ? bits(p, size, &at, 24) : rate < 13 ? (UInt32)RATES[rate] : 0, channels = bits(p, size, &at, 4);
  if (!hertz || channels > 7) return NO;
  a->mSampleRate = hertz;
  if (channels) a->mChannelsPerFrame = channels == 7 ? 8 : channels;  // 0: a table further on has them
  a->mFramesPerPacket = bits(p, size, &at, 1) ? 960 : 1024;
  return YES;
}
static BOOL esds(const void *bytes, size_t size, Format *a) {
  size_t n;
  const uint8_t *config = ApxMediaDecoderConfig(bytes, size, &n);
  if (!config) return NO;
  a->mFormatID = kAudioFormatMPEG4AAC;
  return aac(config, n, a);
}
static OSStatus fill(Format *a, const void *cookie, size_t size) {
  int i = formatAt(a->mFormatID);
  if (i < 0) return kAudioFormatUnknownFormatError;
  if (a->mFormatID == kAudioFormatLinearPCM) {
    if (a->mChannelsPerFrame > 1024 || a->mBitsPerChannel > 64) return kAudioFormatUnsupportedDataFormatError;
    a->mFramesPerPacket = 1;
    if (!a->mBytesPerFrame) a->mBytesPerFrame = (a->mBitsPerChannel + 7) / 8 * (a->mFormatFlags & kAudioFormatFlagIsNonInterleaved ? 1 : a->mChannelsPerFrame);
    a->mBytesPerPacket = a->mBytesPerFrame;
    return 0;
  }
  if (a->mFormatID == kAudioFormatMPEG4AAC && size && !esds(cookie, size, a)) aac(cookie, size, a);
  if (!a->mFramesPerPacket) a->mFramesPerPacket = FORMATS[i].frames;
  if (a->mFormatID == kAudioFormatMPEGLayer3 && a->mSampleRate > 0 && a->mSampleRate < 32000) a->mFramesPerPacket = 576;  // of MPEG-2's lower rates
  a->mBytesPerPacket = a->mChannelsPerFrame <= 1024 ? FORMATS[i].bytes * a->mChannelsPerFrame : 0;
  a->mBytesPerFrame = FORMATS[i].frames == 1 ? a->mBytesPerPacket : 0;
  if (FORMATS[i].frames == 1) a->mBitsPerChannel = 8;
  return 0;
}
static AudioChannelLayoutTag usual(const Format *a) {  // UNDOCUMENTED but for AAC, whose standard has an order for each number of channels
  static const AudioChannelLayoutTag TAGS[] = {0, kAudioChannelLayoutTag_Mono, kAudioChannelLayoutTag_Stereo, kAudioChannelLayoutTag_MPEG_3_0_B, kAudioChannelLayoutTag_AAC_4_0,
                                               kAudioChannelLayoutTag_AAC_5_0, kAudioChannelLayoutTag_AAC_5_1, 0, kAudioChannelLayoutTag_AAC_7_1};
  UInt32 n = a->mChannelsPerFrame;
  return n < 3 || (a->mFormatID == kAudioFormatMPEG4AAC && n <= 8) ? TAGS[n] : 0;
}
static NSString *formatName(const Format *a) {
  int i = formatAt(a->mFormatID);
  if (i < 0) return nil;
  if (a->mFormatID != kAudioFormatLinearPCM || !a->mBitsPerChannel) return @(FORMATS[i].name);
  BOOL real = (a->mFormatFlags & kAudioFormatFlagIsFloat) != 0;
  return [NSString stringWithFormat:@"%u-bit%s, %s", (unsigned)a->mBitsPerChannel, real ? " float" : a->mFormatFlags & kAudioFormatFlagIsSignedInteger ? "" : " unsigned",
          a->mFormatFlags & kAudioFormatFlagIsNonInterleaved ? "deinterleaved" : "interleaved"];
}
static UInt32 id3(const uint8_t *p, UInt32 size) {  // the bytes of the tag that a file begins with, by the ID3 v2 description
  if (size < 10 || memcmp(p, "ID3", 3) || (p[6] | p[7] | p[8] | p[9]) & 0x80) return 0;
  return ((UInt32)p[6] << 21 | (UInt32)p[7] << 14 | (UInt32)p[8] << 7 | p[9]) + (p[5] & 0x10 ? 20 : 10);
}

// ---- Properties ----
static NSData *numbers(NSArray<NSNumber *> *all) {
  NSMutableData *d = [NSMutableData data];
  for (NSNumber *n in all) {
    UInt32 v = n.unsignedIntValue;
    [d appendBytes:&v length:4];
  }
  return d;
}
static NSData *number(UInt32 v) { return [NSData dataWithBytes:&v length:4]; }
// The value. For a text `text` is set instead. *given is what lies where the value goes.
static NSData *value(AudioFormatPropertyID id, UInt32 size, const void *spec, const void *given, UInt32 room, NSString *__strong *text, OSStatus *status) {
  *status = 0;
  Format a = {0};
#define NEED(n) if (!spec || size < (n)) { *status = kAudioFormatBadSpecifierSizeError; return nil; }
  switch (id) {
    case kAudioFormatProperty_FormatInfo:
      if (!given) return [NSMutableData dataWithLength:sizeof a];
      if (room < sizeof a) break;
      memcpy(&a, given, sizeof a);
      *status = fill(&a, spec, spec ? size : 0);
      return *status ? nil : [NSData dataWithBytes:&a length:sizeof a];
    case kAudioFormatProperty_FormatName:
      NEED(sizeof a)
      memcpy(&a, spec, sizeof a);
      *text = formatName(&a);
      if (!*text) *status = kAudioFormatUnknownFormatError;
      return nil;
    case kAudioFormatProperty_EncodeFormatIDs: return number(kAudioFormatLinearPCM);
    case kAudioFormatProperty_DecodeFormatIDs: {
      NSMutableArray *all = [NSMutableArray array];
      for (int i = 0; i < FORMATS_N; i++) if (canDecode(FORMATS[i].format)) [all addObject:@(FORMATS[i].format)];
      return numbers(all);
    }
    case kAudioFormatProperty_FormatList: case kAudioFormatProperty_OutputFormatList: {
      AudioFormatInfo info;
      NEED(sizeof info)
      memcpy(&info, spec, sizeof info);
      *status = fill(&info.mASBD, info.mMagicCookie, info.mMagicCookie ? info.mMagicCookieSize : 0);
      if (*status) return nil;
      AudioFormatListItem item = {.mASBD = info.mASBD, .mChannelLayoutTag = usual(&info.mASBD)};
      return [NSData dataWithBytes:&item length:sizeof item];
    }
    case kAudioFormatProperty_FirstPlayableFormatFromList:
      NEED(sizeof(AudioFormatListItem))
      for (UInt32 i = 0; i < size / sizeof(AudioFormatListItem); i++) if (canDecode(((const AudioFormatListItem *)spec)[i].mASBD.mFormatID)) return number(i);
      *status = kAudioFormatUnsupportedDataFormatError;
      return nil;
    case kAudioFormatProperty_ASBDFromESDS: case kAudioFormatProperty_ChannelLayoutFromESDS:
      NEED(1)
      if (!esds(spec, size, &a)) {
        *status = kAudioFormatUnsupportedDataFormatError;
        return nil;
      }
      if (id == kAudioFormatProperty_ASBDFromESDS) return [NSData dataWithBytes:&a length:sizeof a];
      AudioChannelLayout layout = {.mChannelLayoutTag = usual(&a)};
      if (layout.mChannelLayoutTag) return [NSData dataWithBytes:&layout length:sizeof layout];
      *status = kAudioFormatUnsupportedDataFormatError;
      return nil;
    case kAudioFormatProperty_Encoders: case kAudioFormatProperty_Decoders: {
      NEED(4)
      memcpy(&a.mFormatID, spec, 4);
      // UNDOCUMENTED: the type of a codec that decodes. PCM needs none.
      AudioClassDescription one = {'adec', a.mFormatID, 'appl'};
      BOOL any = id == kAudioFormatProperty_Decoders && a.mFormatID != kAudioFormatLinearPCM && canDecode(a.mFormatID);
      return any ? [NSData dataWithBytes:&one length:sizeof one] : [NSData data];
    }
    case kAudioFormatProperty_FormatIsVBR: case kAudioFormatProperty_FormatIsExternallyFramed: {
      NEED(sizeof a)
      memcpy(&a, spec, sizeof a);
      int i = formatAt(a.mFormatID);
      if (i >= 0) return number(a.mFormatID != kAudioFormatLinearPCM && !FORMATS[i].bytes);
      *status = kAudioFormatUnknownFormatError;
      return nil;
    }
    case kAudioFormatProperty_BitmapForLayoutTag: case kAudioFormatProperty_ChannelLayoutForTag: case kAudioFormatProperty_ChannelLayoutForBitmap: {
      NEED(4)
      AudioChannelLayout l = {0};
      BOOL bitmap = id == kAudioFormatProperty_ChannelLayoutForBitmap;
      l.mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelBitmap;
      memcpy(bitmap ? (void *)&l.mChannelBitmap : (void *)&l.mChannelLayoutTag, spec, 4);
      if (!bitmap && l.mChannelLayoutTag <= kAudioChannelLayoutTag_UseChannelBitmap) {
        *status = kAudio_ParamError;
        return nil;
      }
      NSArray *labels = labelsOf(&l, sizeof l, status);
      if (!labels) return nil;
      if (id != kAudioFormatProperty_BitmapForLayoutTag) return described(labels);
      UInt32 map = 0;
      for (NSNumber *n in labels) {
        UInt32 bit = n.unsignedIntValue - 1;
        if (bit < 18 && !(map >> bit & 1)) map |= 1u << bit;
        else *status = kAudioFormatUnsupportedDataFormatError;
      }
      return *status ? nil : number(map);
    }
    case kAudioFormatProperty_TagForChannelLayout: case kAudioFormatProperty_ChannelLayoutName: case kAudioFormatProperty_ChannelLayoutSimpleName:
    case kAudioFormatProperty_NumberOfChannelsForLayout: case kAudioFormatProperty_ValidateChannelLayout: {
      NSArray *labels = labelsOf(spec, size, status);
      if (!labels) return nil;
      if (id == kAudioFormatProperty_ValidateChannelLayout) return [NSData data];
      if (id == kAudioFormatProperty_NumberOfChannelsForLayout) return number((UInt32)labels.count);
      if (id != kAudioFormatProperty_TagForChannelLayout) {
        *text = layoutName(labels, id == kAudioFormatProperty_ChannelLayoutSimpleName);
        return nil;
      }
      AudioChannelLayoutTag tag = ((const AudioChannelLayout *)spec)->mChannelLayoutTag;
      if (tag <= kAudioChannelLayoutTag_UseChannelBitmap) tag = tagOf(labels);
      if (!tag) *status = kAudioFormatUnsupportedDataFormatError;
      return tag ? number(tag) : nil;
    }
    case kAudioFormatProperty_MatrixMixMap: case kAudioFormatProperty_ChannelMap: {
      NEED(2 * sizeof(void *))
      const AudioChannelLayout *both[2];
      memcpy(both, spec, sizeof both);
      NSArray *in = labelsOf(both[0], (UInt32)MIN(ApxLayoutSize(both[0]), UINT32_MAX), status), *out = in ? labelsOf(both[1], (UInt32)MIN(ApxLayoutSize(both[1]), UINT32_MAX), status) : nil;
      if (!out) return nil;
      if (id == kAudioFormatProperty_MatrixMixMap) {
        NSData *m = mixOf(in, out);
        if (!m) *status = kAudioFormatUnsupportedDataFormatError;
        return m;
      }
      NSMutableArray *map = [NSMutableArray array];
      for (NSNumber *n in out) {
        NSUInteger at = [in indexOfObject:n];
        [map addObject:@(at == NSNotFound ? UINT32_MAX : (UInt32)at)];  // -1: nothing comes there
      }
      return numbers(map);
    }
    case kAudioFormatProperty_ChannelName: case kAudioFormatProperty_ChannelShortName: {
      NEED(4)
      const char *name = nameOf(((const AudioChannelDescription *)spec)->mChannelLabel, id == kAudioFormatProperty_ChannelShortName);
      if (name) *text = @(name);
      else *status = kAudioFormatUnknownFormatError;
      return nil;
    }
    case kAudioFormatProperty_TagsForNumberOfChannels: {
      NEED(4)
      UInt32 n;
      memcpy(&n, spec, 4);
      NSMutableArray *all = [NSMutableArray array];
      for (int i = 0; i < LAYOUTS_N; i++) if ((LAYOUTS[i].tag & 0xFFFF) == n) [all addObject:@(LAYOUTS[i].tag)];
      return numbers(all);
    }
    case kAudioFormatProperty_ID3TagSize: {
      NEED(10)
      return number(id3(spec, size));
    }
    default:
      apx_gap([NSString stringWithFormat:@"AudioToolbox: AudioFormatGetProperty of %u ('%c%c%c%c')", (unsigned)id, id >> 24 & 127 ?: '.', id >> 16 & 127 ?: '.', id >> 8 & 127 ?: '.', id & 127 ?: '.'].UTF8String);
      *status = kAudioFormatUnsupportedPropertyError;
      return nil;
  }
  *status = kAudioFormatBadPropertySizeError;
  return nil;
}
OSStatus AudioFormatGetPropertyInfo(AudioFormatPropertyID id, UInt32 size, const void *spec, UInt32 *out) {
  return AudioFormatGetProperty(id, size, spec, out, NULL);
}
OSStatus AudioFormatGetProperty(AudioFormatPropertyID id, UInt32 size, const void *spec, UInt32 *room, void *out) {
  OSStatus status;
  NSString *text = nil;
  UInt32 most = room && out ? *room : 0;
  NSData *d = value(id, size, spec, out, most, &text, &status);
  if (status) return status;
  if (text) {
    if (room) *room = sizeof(CFStringRef);
    if (!out) return 0;
    if (most < sizeof(CFStringRef)) return kAudioFormatBadPropertySizeError;
    CFStringRef mine = CFBridgingRetain(text);
    memcpy(out, &mine, sizeof mine);
    return 0;
  }
  UInt32 n = (UInt32)d.length;
  if (!room) return out && n ? kAudio_ParamError : 0;
  if (out) {
    // A list is given as far as there is room for whole ones; anything else needs all of its room.
    BOOL list = id == kAudioFormatProperty_DecodeFormatIDs || id == kAudioFormatProperty_TagsForNumberOfChannels;
    if (most < n && !list) return kAudioFormatBadPropertySizeError;
    n = most < n ? most / 4 * 4 : n;
    memcpy(out, d.bytes, n);
  }
  *room = n;
  return 0;
}
