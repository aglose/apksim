#ifndef APX_COREAUDIOTYPES_H
#define APX_COREAUDIOTYPES_H
#include <CoreFoundation/CoreFoundation.h>
typedef UInt32 AudioFormatID;
typedef UInt32 AudioFormatFlags;
typedef struct AudioStreamBasicDescription {
  Float64 mSampleRate;
  AudioFormatID mFormatID;
  AudioFormatFlags mFormatFlags;
  UInt32 mBytesPerPacket;
  UInt32 mFramesPerPacket;
  UInt32 mBytesPerFrame;
  UInt32 mChannelsPerFrame;
  UInt32 mBitsPerChannel;
  UInt32 mReserved;
} AudioStreamBasicDescription;
typedef struct AudioStreamPacketDescription {
  SInt64 mStartOffset;
  UInt32 mVariableFramesInPacket;
  UInt32 mDataByteSize;
} AudioStreamPacketDescription;
typedef struct AudioBuffer {
  UInt32 mNumberChannels;
  UInt32 mDataByteSize;
  void *_Nullable mData;
} AudioBuffer;
typedef struct AudioBufferList {
  UInt32 mNumberBuffers;
  AudioBuffer mBuffers[1];  // as many as mNumberBuffers says
} AudioBufferList;
typedef struct SMPTETime {
  SInt16 mSubframes, mSubframeDivisor;
  UInt32 mCounter, mType, mFlags;
  SInt16 mHours, mMinutes, mSeconds, mFrames;
} SMPTETime;
typedef CF_OPTIONS(UInt32, AudioTimeStampFlags) {
  kAudioTimeStampNothingValid = 0,
  kAudioTimeStampSampleTimeValid = 1u << 0,
  kAudioTimeStampHostTimeValid = 1u << 1,
  kAudioTimeStampRateScalarValid = 1u << 2,
  kAudioTimeStampWordClockTimeValid = 1u << 3,
  kAudioTimeStampSMPTETimeValid = 1u << 4,
  kAudioTimeStampSampleHostTimeValid = kAudioTimeStampSampleTimeValid | kAudioTimeStampHostTimeValid,
};
typedef struct AudioTimeStamp {
  Float64 mSampleTime;
  UInt64 mHostTime;
  Float64 mRateScalar;
  UInt64 mWordClockTime;
  SMPTETime mSMPTETime;
  AudioTimeStampFlags mFlags;
  UInt32 mReserved;
} AudioTimeStamp;
typedef struct AudioComponentDescription {
  OSType componentType, componentSubType, componentManufacturer;
  UInt32 componentFlags, componentFlagsMask;
} AudioComponentDescription;
typedef struct AudioClassDescription {
  OSType mType, mSubType, mManufacturer;
} AudioClassDescription;
enum {
  kAudioFormatLinearPCM = 'lpcm',
  kAudioFormatAppleIMA4 = 'ima4',
  kAudioFormatMPEG4AAC = 'aac ',
  kAudioFormatULaw = 'ulaw',
  kAudioFormatALaw = 'alaw',
  kAudioFormatMPEGLayer3 = '.mp3',
  kAudioFormatAppleLossless = 'alac',
  kAudioFormatAC3 = 'ac-3',
  kAudioFormatEnhancedAC3 = 'ec-3',
  kAudioFormatFLAC = 'flac',
  kAudioFormatOpus = 'opus',
};
enum {
  kAudioFormatFlagIsFloat = 1u << 0,
  kAudioFormatFlagIsBigEndian = 1u << 1,
  kAudioFormatFlagIsSignedInteger = 1u << 2,
  kAudioFormatFlagIsPacked = 1u << 3,
  kAudioFormatFlagIsAlignedHigh = 1u << 4,
  kAudioFormatFlagIsNonInterleaved = 1u << 5,
  kAudioFormatFlagIsNonMixable = 1u << 6,
  kLinearPCMFormatFlagIsFloat = kAudioFormatFlagIsFloat,
  kLinearPCMFormatFlagIsBigEndian = kAudioFormatFlagIsBigEndian,
  kLinearPCMFormatFlagIsSignedInteger = kAudioFormatFlagIsSignedInteger,
  kLinearPCMFormatFlagIsPacked = kAudioFormatFlagIsPacked,
  kLinearPCMFormatFlagIsNonInterleaved = kAudioFormatFlagIsNonInterleaved,
};
// ---- What each channel is for ----
// The numbers of the tags, labels and bits are those of the published "Apple Core Audio Format Specification", which has them for the 'chan' chunk of a CAF file.
typedef UInt32 AudioChannelLabel, AudioChannelLayoutTag;
enum {
  kAudioChannelLabel_Unknown = 0xFFFFFFFFu, kAudioChannelLabel_Unused = 0, kAudioChannelLabel_UseCoordinates = 100, kAudioChannelLabel_Left = 1,
  kAudioChannelLabel_Right = 2, kAudioChannelLabel_Center = 3, kAudioChannelLabel_LFEScreen = 4, kAudioChannelLabel_LeftSurround = 5,
  kAudioChannelLabel_RightSurround = 6, kAudioChannelLabel_LeftCenter = 7, kAudioChannelLabel_RightCenter = 8, kAudioChannelLabel_CenterSurround = 9,
  kAudioChannelLabel_LeftSurroundDirect = 10, kAudioChannelLabel_RightSurroundDirect = 11, kAudioChannelLabel_TopCenterSurround = 12,
  kAudioChannelLabel_VerticalHeightLeft = 13, kAudioChannelLabel_VerticalHeightCenter = 14, kAudioChannelLabel_VerticalHeightRight = 15,
  kAudioChannelLabel_TopBackLeft = 16, kAudioChannelLabel_TopBackCenter = 17, kAudioChannelLabel_TopBackRight = 18, kAudioChannelLabel_RearSurroundLeft = 33,
  kAudioChannelLabel_RearSurroundRight = 34, kAudioChannelLabel_LeftWide = 35, kAudioChannelLabel_RightWide = 36, kAudioChannelLabel_LFE2 = 37,
  kAudioChannelLabel_LeftTotal = 38, kAudioChannelLabel_RightTotal = 39, kAudioChannelLabel_HearingImpaired = 40, kAudioChannelLabel_Narration = 41,
  kAudioChannelLabel_Mono = 42, kAudioChannelLabel_DialogCentricMix = 43, kAudioChannelLabel_CenterSurroundDirect = 44, kAudioChannelLabel_Ambisonic_W = 200,
  kAudioChannelLabel_Ambisonic_X = 201, kAudioChannelLabel_Ambisonic_Y = 202, kAudioChannelLabel_Ambisonic_Z = 203, kAudioChannelLabel_MS_Mid = 204,
  kAudioChannelLabel_MS_Side = 205, kAudioChannelLabel_XY_X = 206, kAudioChannelLabel_XY_Y = 207, kAudioChannelLabel_HeadphonesLeft = 301,
  kAudioChannelLabel_HeadphonesRight = 302, kAudioChannelLabel_ClickTrack = 304, kAudioChannelLabel_ForeignLanguage = 305,
};
enum {
  kAudioChannelLayoutTag_UseChannelDescriptions = (0u << 16) | 0, kAudioChannelLayoutTag_UseChannelBitmap = (1u << 16) | 0,
  kAudioChannelLayoutTag_Mono = (100u << 16) | 1, kAudioChannelLayoutTag_Stereo = (101u << 16) | 2, kAudioChannelLayoutTag_StereoHeadphones = (102u << 16) | 2,
  kAudioChannelLayoutTag_MatrixStereo = (103u << 16) | 2, kAudioChannelLayoutTag_MidSide = (104u << 16) | 2, kAudioChannelLayoutTag_XY = (105u << 16) | 2,
  kAudioChannelLayoutTag_Binaural = (106u << 16) | 2, kAudioChannelLayoutTag_Ambisonic_B_Format = (107u << 16) | 4,
  kAudioChannelLayoutTag_Quadraphonic = (108u << 16) | 4, kAudioChannelLayoutTag_Pentagonal = (109u << 16) | 5, kAudioChannelLayoutTag_Hexagonal = (110u << 16) | 6,
  kAudioChannelLayoutTag_Octagonal = (111u << 16) | 8, kAudioChannelLayoutTag_Cube = (112u << 16) | 8, kAudioChannelLayoutTag_MPEG_1_0 = kAudioChannelLayoutTag_Mono,
  kAudioChannelLayoutTag_MPEG_2_0 = kAudioChannelLayoutTag_Stereo, kAudioChannelLayoutTag_MPEG_3_0_A = (113u << 16) | 3,
  kAudioChannelLayoutTag_MPEG_3_0_B = (114u << 16) | 3, kAudioChannelLayoutTag_MPEG_4_0_A = (115u << 16) | 4, kAudioChannelLayoutTag_MPEG_4_0_B = (116u << 16) | 4,
  kAudioChannelLayoutTag_MPEG_5_0_A = (117u << 16) | 5, kAudioChannelLayoutTag_MPEG_5_0_B = (118u << 16) | 5, kAudioChannelLayoutTag_MPEG_5_0_C = (119u << 16) | 5,
  kAudioChannelLayoutTag_MPEG_5_0_D = (120u << 16) | 5, kAudioChannelLayoutTag_MPEG_5_1_A = (121u << 16) | 6, kAudioChannelLayoutTag_MPEG_5_1_B = (122u << 16) | 6,
  kAudioChannelLayoutTag_MPEG_5_1_C = (123u << 16) | 6, kAudioChannelLayoutTag_MPEG_5_1_D = (124u << 16) | 6, kAudioChannelLayoutTag_MPEG_6_1_A = (125u << 16) | 7,
  kAudioChannelLayoutTag_MPEG_7_1_A = (126u << 16) | 8, kAudioChannelLayoutTag_MPEG_7_1_B = (127u << 16) | 8, kAudioChannelLayoutTag_MPEG_7_1_C = (128u << 16) | 8,
  kAudioChannelLayoutTag_Emagic_Default_7_1 = (129u << 16) | 8, kAudioChannelLayoutTag_SMPTE_DTV = (130u << 16) | 8,
  kAudioChannelLayoutTag_ITU_1_0 = kAudioChannelLayoutTag_Mono, kAudioChannelLayoutTag_ITU_2_0 = kAudioChannelLayoutTag_Stereo,
  kAudioChannelLayoutTag_ITU_2_1 = (131u << 16) | 3, kAudioChannelLayoutTag_ITU_2_2 = (132u << 16) | 4,
  kAudioChannelLayoutTag_ITU_3_0 = kAudioChannelLayoutTag_MPEG_3_0_A, kAudioChannelLayoutTag_ITU_3_1 = kAudioChannelLayoutTag_MPEG_4_0_A,
  kAudioChannelLayoutTag_ITU_3_2 = kAudioChannelLayoutTag_MPEG_5_0_A, kAudioChannelLayoutTag_ITU_3_2_1 = kAudioChannelLayoutTag_MPEG_5_1_A,
  kAudioChannelLayoutTag_ITU_3_4_1 = kAudioChannelLayoutTag_MPEG_7_1_C, kAudioChannelLayoutTag_DVD_0 = kAudioChannelLayoutTag_Mono,
  kAudioChannelLayoutTag_DVD_1 = kAudioChannelLayoutTag_Stereo, kAudioChannelLayoutTag_DVD_2 = kAudioChannelLayoutTag_ITU_2_1,
  kAudioChannelLayoutTag_DVD_3 = kAudioChannelLayoutTag_ITU_2_2, kAudioChannelLayoutTag_DVD_4 = (133u << 16) | 3, kAudioChannelLayoutTag_DVD_5 = (134u << 16) | 4,
  kAudioChannelLayoutTag_DVD_6 = (135u << 16) | 5, kAudioChannelLayoutTag_DVD_7 = kAudioChannelLayoutTag_MPEG_3_0_A,
  kAudioChannelLayoutTag_DVD_8 = kAudioChannelLayoutTag_MPEG_4_0_A, kAudioChannelLayoutTag_DVD_9 = kAudioChannelLayoutTag_MPEG_5_0_A,
  kAudioChannelLayoutTag_DVD_10 = (136u << 16) | 4, kAudioChannelLayoutTag_DVD_11 = (137u << 16) | 5, kAudioChannelLayoutTag_DVD_12 = kAudioChannelLayoutTag_MPEG_5_1_A,
  kAudioChannelLayoutTag_DVD_13 = kAudioChannelLayoutTag_DVD_8, kAudioChannelLayoutTag_DVD_14 = kAudioChannelLayoutTag_DVD_9,
  kAudioChannelLayoutTag_DVD_15 = kAudioChannelLayoutTag_DVD_10, kAudioChannelLayoutTag_DVD_16 = kAudioChannelLayoutTag_DVD_11,
  kAudioChannelLayoutTag_DVD_17 = kAudioChannelLayoutTag_DVD_12, kAudioChannelLayoutTag_DVD_18 = (138u << 16) | 5,
  kAudioChannelLayoutTag_DVD_19 = kAudioChannelLayoutTag_MPEG_5_0_B, kAudioChannelLayoutTag_DVD_20 = kAudioChannelLayoutTag_MPEG_5_1_B,
  kAudioChannelLayoutTag_AudioUnit_4 = kAudioChannelLayoutTag_Quadraphonic, kAudioChannelLayoutTag_AudioUnit_5 = kAudioChannelLayoutTag_Pentagonal,
  kAudioChannelLayoutTag_AudioUnit_6 = kAudioChannelLayoutTag_Hexagonal, kAudioChannelLayoutTag_AudioUnit_8 = kAudioChannelLayoutTag_Octagonal,
  kAudioChannelLayoutTag_AudioUnit_5_0 = kAudioChannelLayoutTag_MPEG_5_0_B, kAudioChannelLayoutTag_AudioUnit_6_0 = (139u << 16) | 6,
  kAudioChannelLayoutTag_AudioUnit_7_0 = (140u << 16) | 7, kAudioChannelLayoutTag_AudioUnit_5_1 = kAudioChannelLayoutTag_MPEG_5_1_A,
  kAudioChannelLayoutTag_AudioUnit_6_1 = kAudioChannelLayoutTag_MPEG_6_1_A, kAudioChannelLayoutTag_AudioUnit_7_1 = kAudioChannelLayoutTag_MPEG_7_1_C,
  kAudioChannelLayoutTag_AAC_Quadraphonic = kAudioChannelLayoutTag_Quadraphonic, kAudioChannelLayoutTag_AAC_4_0 = kAudioChannelLayoutTag_MPEG_4_0_B,
  kAudioChannelLayoutTag_AAC_5_0 = kAudioChannelLayoutTag_MPEG_5_0_D, kAudioChannelLayoutTag_AAC_5_1 = kAudioChannelLayoutTag_MPEG_5_1_D,
  kAudioChannelLayoutTag_AAC_6_0 = (141u << 16) | 6, kAudioChannelLayoutTag_AAC_6_1 = (142u << 16) | 7, kAudioChannelLayoutTag_AAC_7_0 = (143u << 16) | 7,
  kAudioChannelLayoutTag_AAC_7_1 = kAudioChannelLayoutTag_MPEG_7_1_B, kAudioChannelLayoutTag_AAC_Octagonal = (144u << 16) | 8,
  kAudioChannelLayoutTag_TMH_10_2_std = (145u << 16) | 16, kAudioChannelLayoutTag_TMH_10_2_full = (146u << 16) | 21,
};
typedef CF_OPTIONS(UInt32, AudioChannelBitmap) {
  kAudioChannelBit_Left = (1u << 0), kAudioChannelBit_Right = (1u << 1), kAudioChannelBit_Center = (1u << 2), kAudioChannelBit_LFEScreen = (1u << 3),
  kAudioChannelBit_LeftSurround = (1u << 4), kAudioChannelBit_RightSurround = (1u << 5), kAudioChannelBit_LeftCenter = (1u << 6),
  kAudioChannelBit_RightCenter = (1u << 7), kAudioChannelBit_CenterSurround = (1u << 8), kAudioChannelBit_LeftSurroundDirect = (1u << 9),
  kAudioChannelBit_RightSurroundDirect = (1u << 10), kAudioChannelBit_TopCenterSurround = (1u << 11), kAudioChannelBit_VerticalHeightLeft = (1u << 12),
  kAudioChannelBit_VerticalHeightCenter = (1u << 13), kAudioChannelBit_VerticalHeightRight = (1u << 14), kAudioChannelBit_TopBackLeft = (1u << 15),
  kAudioChannelBit_TopBackCenter = (1u << 16), kAudioChannelBit_TopBackRight = (1u << 17),
};
typedef CF_OPTIONS(UInt32, AudioChannelFlags) {
  kAudioChannelFlags_AllOff = 0, kAudioChannelFlags_RectangularCoordinates = 1u << 0, kAudioChannelFlags_SphericalCoordinates = 1u << 1, kAudioChannelFlags_Meters = 1u << 2,
};
typedef struct AudioChannelDescription {
  AudioChannelLabel mChannelLabel;
  AudioChannelFlags mChannelFlags;
  Float32 mCoordinates[3];
} AudioChannelDescription;
typedef struct AudioChannelLayout {
  AudioChannelLayoutTag mChannelLayoutTag;
  AudioChannelBitmap mChannelBitmap;
  UInt32 mNumberChannelDescriptions;
  AudioChannelDescription mChannelDescriptions[1];  // as many as mNumberChannelDescriptions says
} AudioChannelLayout;
CF_INLINE UInt32 AudioChannelLayoutTag_GetNumberOfChannels(AudioChannelLayoutTag inLayoutTag) { return inLayoutTag & 0xFFFF; }
enum {
  kAudio_ParamError = -50,
  kAudio_FileNotFoundError = -43,
  kAudio_MemFullError = -108,
};
#endif
