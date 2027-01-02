#ifndef APX_AUDIOUNIT_H
#define APX_AUDIOUNIT_H
// The runner plays through AVFAudio only: there are no audio components to find.
#include <CoreAudioTypes/CoreAudioTypes.h>
typedef struct OpaqueAudioComponent *AudioComponent;
typedef struct ComponentInstanceRecord *AudioComponentInstance;
typedef AudioComponentInstance AudioUnit;
typedef UInt32 AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, AudioUnitParameterID, AudioUnitRenderActionFlags;
typedef Float32 AudioUnitParameterValue;
typedef UInt32 AudioFormatPropertyID;
enum { kAudioUnitErr_InvalidProperty = -10879, kAudioUnitErr_InvalidElement = -10877, kAudioUnitErr_NoConnection = -10876, kAudioUnitErr_Uninitialized = -10867 };
// UNDOCUMENTED: the numbers of these, which are in the order of the documentation's list, and of the errors below. An app that was built with others leaves a gap that names its own.
enum {
  kAudioFormatProperty_FormatInfo = 1, kAudioFormatProperty_FormatName, kAudioFormatProperty_EncodeFormatIDs, kAudioFormatProperty_DecodeFormatIDs,
  kAudioFormatProperty_FormatList, kAudioFormatProperty_ASBDFromESDS, kAudioFormatProperty_ChannelLayoutFromESDS, kAudioFormatProperty_OutputFormatList,
  kAudioFormatProperty_FirstPlayableFormatFromList, kAudioFormatProperty_Encoders, kAudioFormatProperty_Decoders, kAudioFormatProperty_FormatIsVBR,
  kAudioFormatProperty_FormatIsExternallyFramed, kAudioFormatProperty_AvailableEncodeBitRates, kAudioFormatProperty_AvailableEncodeSampleRates,
  kAudioFormatProperty_AvailableEncodeChannelLayoutTags, kAudioFormatProperty_AvailableEncodeNumberChannels, kAudioFormatProperty_ASBDFromMPEGPacket,
  kAudioFormatProperty_BitmapForLayoutTag, kAudioFormatProperty_MatrixMixMap, kAudioFormatProperty_ChannelMap, kAudioFormatProperty_NumberOfChannelsForLayout,
  kAudioFormatProperty_ValidateChannelLayout, kAudioFormatProperty_ChannelLayoutForTag, kAudioFormatProperty_TagForChannelLayout,
  kAudioFormatProperty_ChannelLayoutName, kAudioFormatProperty_ChannelLayoutSimpleName, kAudioFormatProperty_ChannelLayoutForBitmap,
  kAudioFormatProperty_ChannelName, kAudioFormatProperty_ChannelShortName, kAudioFormatProperty_TagsForNumberOfChannels, kAudioFormatProperty_PanningMatrix,
  kAudioFormatProperty_ID3TagSize,
};
enum {
  kAudioFormatUnspecifiedError = 'wht?', kAudioFormatUnsupportedPropertyError = 'prop', kAudioFormatBadPropertySizeError = '!siz', kAudioFormatBadSpecifierSizeError = '!spc',
  kAudioFormatUnsupportedDataFormatError = 'fmt?', kAudioFormatUnknownFormatError = 'unk?',
};
typedef struct AudioFormatInfo {
  AudioStreamBasicDescription mASBD;
  const void *_Null_unspecified mMagicCookie;
  UInt32 mMagicCookieSize;
} AudioFormatInfo;
typedef struct AudioFormatListItem {
  AudioStreamBasicDescription mASBD;
  AudioChannelLayoutTag mChannelLayoutTag;
} AudioFormatListItem;
enum { kAudioUnitType_Output = 'auou', kAudioUnitSubType_RemoteIO = 'rioc', kAudioUnitSubType_VoiceProcessingIO = 'vpio', kAudioUnitManufacturer_Apple = 'appl' };
CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN
AudioComponent _Nullable AudioComponentFindNext(AudioComponent _Nullable inComponent, const AudioComponentDescription *inDesc);
OSStatus AudioComponentInstanceNew(AudioComponent inComponent, AudioComponentInstance _Nullable *_Nonnull outInstance);
OSStatus AudioComponentInstanceDispose(AudioComponentInstance inInstance);
OSStatus AudioUnitInitialize(AudioUnit inUnit);
OSStatus AudioUnitUninitialize(AudioUnit inUnit);
OSStatus AudioUnitGetProperty(AudioUnit inUnit, AudioUnitPropertyID inID, AudioUnitScope inScope, AudioUnitElement inElement, void *outData, UInt32 *ioDataSize);
OSStatus AudioUnitSetProperty(AudioUnit inUnit, AudioUnitPropertyID inID, AudioUnitScope inScope, AudioUnitElement inElement, const void *_Nullable inData, UInt32 inDataSize);
OSStatus AudioUnitRender(AudioUnit inUnit, AudioUnitRenderActionFlags *_Nullable ioActionFlags, const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber,
                         UInt32 inNumberFrames, AudioBufferList *ioData);
OSStatus AudioOutputUnitStart(AudioUnit ci);
OSStatus AudioOutputUnitStop(AudioUnit ci);
OSStatus AudioFormatGetPropertyInfo(AudioFormatPropertyID inPropertyID, UInt32 inSpecifierSize, const void *_Nullable inSpecifier, UInt32 *outPropertyDataSize);
OSStatus AudioFormatGetProperty(AudioFormatPropertyID inPropertyID, UInt32 inSpecifierSize, const void *_Nullable inSpecifier, UInt32 *_Nullable ioPropertyDataSize,
                                void *_Nullable outPropertyData);
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#endif
