#ifndef APX_AUDIOFILE_H
#define APX_AUDIOFILE_H
// The kinds of files and the errors. The functions of Audio File Services are not here: ExtAudioFile and AVAudioFile read and write files.
// The numbers here and in AudioConverter.h and ExtendedAudioFile.h are not in Apple's documentation. They are those of dotnet/macios
// (src/AudioToolbox and src/AudioUnit at commit 0ce48694987fcd2d21d3f4562c42b0fe988b29cd), Copyright (c) .NET Foundation Contributors, MIT licence.
#include <CoreAudioTypes/CoreAudioTypes.h>
typedef UInt32 AudioFileTypeID;
enum {
  kAudioFileAIFFType = 'AIFF',
  kAudioFileAIFCType = 'AIFC',
  kAudioFileWAVEType = 'WAVE',
  kAudioFileRF64Type = 'RF64',
  kAudioFileSoundDesigner2Type = 'Sd2f',
  kAudioFileNextType = 'NeXT',
  kAudioFileMP3Type = 'MPG3',
  kAudioFileMP2Type = 'MPG2',
  kAudioFileMP1Type = 'MPG1',
  kAudioFileAC3Type = 'ac-3',
  kAudioFileAAC_ADTSType = 'adts',
  kAudioFileMPEG4Type = 'mp4f',
  kAudioFileM4AType = 'm4af',
  kAudioFileM4BType = 'm4bf',
  kAudioFileCAFType = 'caff',
  kAudioFile3GPType = '3gpp',
  kAudioFile3GP2Type = '3gp2',
  kAudioFileAMRType = 'amrf',
  kAudioFileFLACType = 'flac',
  kAudioFileLATMInLOASType = 'loas',
};
typedef CF_OPTIONS(UInt32, AudioFileFlags) {
  kAudioFileFlags_EraseFile = 1,
  kAudioFileFlags_DontPageAlignAudioData = 2,
};
enum {
  kAudioFileUnspecifiedError = 'wht?',
  kAudioFileUnsupportedFileTypeError = 'typ?',
  kAudioFileUnsupportedDataFormatError = 'fmt?',
  kAudioFileUnsupportedPropertyError = 'pty?',
  kAudioFileBadPropertySizeError = '!siz',
  kAudioFilePermissionsError = 'prm?',
  kAudioFileNotOptimizedError = 'optm',
  kAudioFileInvalidChunkError = 'chk?',
  kAudioFileDoesNotAllow64BitDataSizeError = 'off?',
  kAudioFileInvalidPacketOffsetError = 'pck?',
  kAudioFileInvalidFileError = 'dta?',
  kAudioFileOperationNotSupportedError = 0x6F703F3F,  // 'op??', which C would read as a trigraph
  kAudioFileNotOpenError = -38,
  kAudioFileEndOfFileError = -39,
  kAudioFilePositionError = -40,
  kAudioFileFileNotFoundError = -43,
};
#endif
