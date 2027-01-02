// What a sound file says about itself, and where its samples are.
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudioTypes/CoreAudioTypes.h>
#import <Foundation/Foundation.h>
#include "MediaFile.h"
typedef struct {
  double seconds, rate;
  UInt32 format;  // kAudioFormat...
  int channels, bits, bitRate;
  double bytes;   // of the sound
  BOOL bigEndian, isFloat;
} ApxAudioInfo;
BOOL ApxAudioSamples(NSData *file, ApxSamples **out);  // of PCM, MP3 and ADTS without a container of MPEG-4's; for ApxMediaSamplesClose
OSStatus ApxAudioRead(NSData *file, ApxAudioInfo *info);  // 0, or the error that AudioFile functions give
OSStatus ApxExtAudioFileCut(ExtAudioFileRef file, SInt64 frames);  // one that is written: what lies behind so many goes away. The last thing before it is closed
UInt32 ApxAudioFormatOf(const ApxMediaTrack *t);  // kAudioFormat... of a sound track, or its own code for what has none
