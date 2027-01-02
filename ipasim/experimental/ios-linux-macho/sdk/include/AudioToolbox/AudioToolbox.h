#ifndef APX_AUDIOTOOLBOX_H
#define APX_AUDIOTOOLBOX_H
// Short sounds, converters and extended audio files. Audio queues and AudioFile's own functions are not here, and audio units say that there are none.
#include <AudioToolbox/AudioConverter.h>
#include <AudioToolbox/AudioFile.h>
#include <AudioToolbox/AudioUnit.h>
#include <AudioToolbox/ExtendedAudioFile.h>
#include <CoreAudioTypes/CoreAudioTypes.h>
typedef UInt32 SystemSoundID;
typedef UInt32 AudioServicesPropertyID;
typedef void (*AudioServicesSystemSoundCompletionProc)(SystemSoundID ssID, void *_Nullable clientData);
enum {
  kAudioServicesNoError = 0,
  kAudioServicesUnsupportedPropertyError = 'pty?',
  kAudioServicesBadPropertySizeError = '!siz',
  kAudioServicesBadSpecifierSizeError = '!spc',
  kAudioServicesSystemSoundUnspecifiedError = -1500,
  kAudioServicesSystemSoundClientTimedOutError = -1501,
};
enum {
  kSystemSoundID_Vibrate = 0x00000FFF,
};
enum {
  kAudioServicesPropertyIsUISound = 'isui',
  kAudioServicesPropertyCompletePlaybackIfAppDies = 'ifdi',
};
CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN
OSStatus AudioServicesCreateSystemSoundID(CFURLRef inFileURL, SystemSoundID *outSystemSoundID);
OSStatus AudioServicesDisposeSystemSoundID(SystemSoundID inSystemSoundID);
void AudioServicesPlaySystemSound(SystemSoundID inSystemSoundID);
void AudioServicesPlayAlertSound(SystemSoundID inSystemSoundID);
void AudioServicesPlaySystemSoundWithCompletion(SystemSoundID inSystemSoundID, void (^_Nullable inCompletionBlock)(void));
void AudioServicesPlayAlertSoundWithCompletion(SystemSoundID inSystemSoundID, void (^_Nullable inCompletionBlock)(void));
OSStatus AudioServicesAddSystemSoundCompletion(SystemSoundID inSystemSoundID, CFRunLoopRef _Nullable inRunLoop,
                                               CFStringRef _Nullable inRunLoopMode,
                                               AudioServicesSystemSoundCompletionProc inCompletionRoutine,
                                               void *_Nullable inClientData);
void AudioServicesRemoveSystemSoundCompletion(SystemSoundID inSystemSoundID);
OSStatus AudioServicesGetProperty(AudioServicesPropertyID inPropertyID, UInt32 inSpecifierSize, const void *_Nullable inSpecifier,
                                  UInt32 *ioPropertyDataSize, void *_Nullable outPropertyData);
OSStatus AudioServicesSetProperty(AudioServicesPropertyID inPropertyID, UInt32 inSpecifierSize, const void *_Nullable inSpecifier,
                                  UInt32 inPropertyDataSize, const void *inPropertyData);
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#endif
