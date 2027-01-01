#ifndef APX_EXTENDEDAUDIOFILE_H
#define APX_EXTENDEDAUDIOFILE_H
// Sound files, read and written as PCM. Written are WAVE, AIFF, AIFC and CAF with PCM in them. ExtAudioFileWrapAudioFileID is not here, as there are no
// AudioFileIDs. Where the numbers come from: AudioFile.h.
#include <AudioToolbox/AudioConverter.h>
#include <AudioToolbox/AudioFile.h>
struct AudioChannelLayout;
typedef struct OpaqueExtAudioFile *ExtAudioFileRef;
typedef UInt32 ExtAudioFilePropertyID;
enum {
  kExtAudioFileProperty_FileDataFormat = 'ffmt',
  kExtAudioFileProperty_FileChannelLayout = 'fclo',
  kExtAudioFileProperty_ClientDataFormat = 'cfmt',
  kExtAudioFileProperty_ClientChannelLayout = 'cclo',
  kExtAudioFileProperty_CodecManufacturer = 'cman',
  kExtAudioFileProperty_AudioConverter = 'acnv',
  kExtAudioFileProperty_AudioFile = 'afil',
  kExtAudioFileProperty_FileMaxPacketSize = 'fmps',
  kExtAudioFileProperty_ClientMaxPacketSize = 'cmps',
  kExtAudioFileProperty_FileLengthFrames = '#frm',
  kExtAudioFileProperty_ConverterConfig = 'accf',
  kExtAudioFileProperty_IOBufferSizeBytes = 'iobs',
  kExtAudioFileProperty_IOBuffer = 'iobf',
  kExtAudioFileProperty_PacketTable = 'xpti',
};
enum {
  kExtAudioFileError_CodecUnavailableInputConsumed = -66559,
  kExtAudioFileError_CodecUnavailableInputNotConsumed = -66560,
  kExtAudioFileError_InvalidProperty = -66561,
  kExtAudioFileError_InvalidPropertySize = -66562,
  kExtAudioFileError_NonPCMClientFormat = -66563,
  kExtAudioFileError_InvalidChannelMap = -66564,
  kExtAudioFileError_InvalidOperationOrder = -66565,
  kExtAudioFileError_InvalidDataFormat = -66566,
  kExtAudioFileError_MaxPacketSizeUnknown = -66567,
  kExtAudioFileError_InvalidSeek = -66568,
  kExtAudioFileError_AsyncWriteTooLarge = -66569,
  kExtAudioFileError_AsyncWriteBufferOverflow = -66570,
};
CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN
OSStatus ExtAudioFileOpenURL(CFURLRef inURL, ExtAudioFileRef _Nullable *_Nonnull outExtAudioFile);
OSStatus ExtAudioFileCreateWithURL(CFURLRef inURL, AudioFileTypeID inFileType, const AudioStreamBasicDescription *inStreamDesc,
                                   const struct AudioChannelLayout *_Nullable inChannelLayout, UInt32 inFlags, ExtAudioFileRef _Nullable *_Nonnull outExtAudioFile);
OSStatus ExtAudioFileDispose(ExtAudioFileRef inExtAudioFile);
OSStatus ExtAudioFileRead(ExtAudioFileRef inExtAudioFile, UInt32 *ioNumberFrames, AudioBufferList *ioData);
OSStatus ExtAudioFileWrite(ExtAudioFileRef inExtAudioFile, UInt32 inNumberFrames, const AudioBufferList *ioData);
OSStatus ExtAudioFileWriteAsync(ExtAudioFileRef inExtAudioFile, UInt32 inNumberFrames, const AudioBufferList *_Nullable ioData);
OSStatus ExtAudioFileSeek(ExtAudioFileRef inExtAudioFile, SInt64 inFrameOffset);
OSStatus ExtAudioFileTell(ExtAudioFileRef inExtAudioFile, SInt64 *outFrameOffset);
OSStatus ExtAudioFileGetPropertyInfo(ExtAudioFileRef inExtAudioFile, ExtAudioFilePropertyID inPropertyID, UInt32 *_Nullable outSize, Boolean *_Nullable outWritable);
OSStatus ExtAudioFileGetProperty(ExtAudioFileRef inExtAudioFile, ExtAudioFilePropertyID inPropertyID, UInt32 *ioPropertyDataSize, void *outPropertyData);
OSStatus ExtAudioFileSetProperty(ExtAudioFileRef inExtAudioFile, ExtAudioFilePropertyID inPropertyID, UInt32 inPropertyDataSize, const void *inPropertyData);
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#endif
