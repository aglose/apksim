#ifndef APX_AUDIOCONVERTER_H
#define APX_AUDIOCONVERTER_H
// From PCM to PCM, and from what the plugin "video" decodes (AAC, MP3) to PCM. There are no encoders. Where the numbers come from: AudioFile.h.
#include <CoreAudioTypes/CoreAudioTypes.h>
typedef struct OpaqueAudioConverter *AudioConverterRef;
typedef UInt32 AudioConverterPropertyID;
enum {
  kAudioConverterErr_FormatNotSupported = 'fmt?',
  kAudioConverterErr_OperationNotSupported = 0x6F703F3F,  // 'op??', which C would read as a trigraph
  kAudioConverterErr_PropertyNotSupported = 'prop',
  kAudioConverterErr_InvalidInputSize = 'insz',
  kAudioConverterErr_InvalidOutputSize = 'otsz',
  kAudioConverterErr_UnspecifiedError = 'what',
  kAudioConverterErr_BadPropertySizeError = '!siz',
  kAudioConverterErr_RequiresPacketDescriptionsError = '!pkd',
  kAudioConverterErr_InputSampleRateOutOfRange = '!isr',
  kAudioConverterErr_OutputSampleRateOutOfRange = '!osr',
  kAudioConverterErr_HardwareInUse = 'hwiu',
  kAudioConverterErr_NoHardwarePermission = 'perm',
};
enum {
  kAudioConverterPropertyMinimumInputBufferSize = 'mibs',
  kAudioConverterPropertyMinimumOutputBufferSize = 'mobs',
  kAudioConverterPropertyMaximumInputBufferSize = 'xibs',
  kAudioConverterPropertyMaximumInputPacketSize = 'xips',
  kAudioConverterPropertyMaximumOutputPacketSize = 'xops',
  kAudioConverterPropertyCalculateInputBufferSize = 'cibs',
  kAudioConverterPropertyCalculateOutputBufferSize = 'cobs',
  kAudioConverterPropertyInputCodecParameters = 'icdp',
  kAudioConverterPropertyOutputCodecParameters = 'ocdp',
  kAudioConverterSampleRateConverterAlgorithm = 'srci',
  kAudioConverterSampleRateConverterComplexity = 'srca',
  kAudioConverterSampleRateConverterQuality = 'srcq',
  kAudioConverterSampleRateConverterInitialPhase = 'srcp',
  kAudioConverterCodecQuality = 'cdqu',
  kAudioConverterPrimeMethod = 'prmm',
  kAudioConverterPrimeInfo = 'prim',
  kAudioConverterChannelMap = 'chmp',
  kAudioConverterDecompressionMagicCookie = 'dmgc',
  kAudioConverterCompressionMagicCookie = 'cmgc',
  kAudioConverterEncodeBitRate = 'brat',
  kAudioConverterEncodeAdjustableSampleRate = 'ajsr',
  kAudioConverterInputChannelLayout = 'icl ',
  kAudioConverterOutputChannelLayout = 'ocl ',
  kAudioConverterApplicableEncodeBitRates = 'aebr',
  kAudioConverterAvailableEncodeBitRates = 'vebr',
  kAudioConverterApplicableEncodeSampleRates = 'aesr',
  kAudioConverterAvailableEncodeSampleRates = 'vesr',
  kAudioConverterAvailableEncodeChannelLayoutTags = 'aecl',
  kAudioConverterCurrentOutputStreamDescription = 'acod',
  kAudioConverterCurrentInputStreamDescription = 'acid',
  kAudioConverterPropertySettings = 'acps',
  kAudioConverterPropertyBitDepthHint = 'acbd',
  kAudioConverterPropertyFormatList = 'flst',
  kAudioConverterPropertyCanResumeFromInterruption = 'crfi',
};
enum { kAudioConverterQuality_Max = 0x7F, kAudioConverterQuality_High = 0x60, kAudioConverterQuality_Medium = 0x40, kAudioConverterQuality_Low = 0x20, kAudioConverterQuality_Min = 0 };
enum {
  kAudioConverterSampleRateConverterComplexity_Linear = 'line',
  kAudioConverterSampleRateConverterComplexity_Normal = 'norm',
  kAudioConverterSampleRateConverterComplexity_Mastering = 'bats',
};
enum { kConverterPrimeMethod_Pre = 0, kConverterPrimeMethod_Normal = 1, kConverterPrimeMethod_None = 2 };
typedef struct AudioConverterPrimeInfo {
  UInt32 leadingFrames, trailingFrames;
} AudioConverterPrimeInfo;
CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN
typedef OSStatus (*AudioConverterComplexInputDataProc)(AudioConverterRef inAudioConverter, UInt32 *ioNumberDataPackets, AudioBufferList *ioData,
                                                       AudioStreamPacketDescription *_Nullable *_Nullable outDataPacketDescription, void *_Nullable inUserData);
OSStatus AudioConverterNew(const AudioStreamBasicDescription *inSourceFormat, const AudioStreamBasicDescription *inDestinationFormat,
                           AudioConverterRef _Nullable *_Nonnull outAudioConverter);
OSStatus AudioConverterDispose(AudioConverterRef inAudioConverter);
OSStatus AudioConverterReset(AudioConverterRef inAudioConverter);
OSStatus AudioConverterGetPropertyInfo(AudioConverterRef inAudioConverter, AudioConverterPropertyID inPropertyID, UInt32 *_Nullable outSize, Boolean *_Nullable outWritable);
OSStatus AudioConverterGetProperty(AudioConverterRef inAudioConverter, AudioConverterPropertyID inPropertyID, UInt32 *ioPropertyDataSize, void *outPropertyData);
OSStatus AudioConverterSetProperty(AudioConverterRef inAudioConverter, AudioConverterPropertyID inPropertyID, UInt32 inPropertyDataSize, const void *inPropertyData);
OSStatus AudioConverterConvertBuffer(AudioConverterRef inAudioConverter, UInt32 inInputDataSize, const void *inInputData, UInt32 *ioOutputDataSize, void *outOutputData);
OSStatus AudioConverterFillComplexBuffer(AudioConverterRef inAudioConverter, AudioConverterComplexInputDataProc inInputDataProc, void *_Nullable inInputDataProcUserData,
                                         UInt32 *ioOutputDataPacketSize, AudioBufferList *outOutputData, AudioStreamPacketDescription *_Nullable outPacketDescription);
OSStatus AudioConverterConvertComplexBuffer(AudioConverterRef inAudioConverter, UInt32 inNumberPCMFrames, const AudioBufferList *inInputData, AudioBufferList *outOutputData);
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#endif
