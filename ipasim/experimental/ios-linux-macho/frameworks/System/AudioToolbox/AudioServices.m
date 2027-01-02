#import <AudioToolbox/AudioToolbox.h>
#import "ApxSystem_Private.h"
#import "../AVFoundation/AudioFile_Private.h"

@interface ApxShortSound : NSObject {
 @package
  double _seconds;
  AudioServicesSystemSoundCompletionProc _done;
  void *_info;
}
@end
@implementation ApxShortSound
@end
static NSMutableDictionary<NSNumber *, ApxShortSound *> *sounds(void) {
  static NSMutableDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [NSMutableDictionary dictionary]; });
  return all;
}
static ApxShortSound *sound(SystemSoundID i) { @synchronized(sounds()) { return sounds()[@(i)]; } }

OSStatus AudioServicesCreateSystemSoundID(CFURLRef url, SystemSoundID *out) {
  if (!url || !out) return kAudio_ParamError;
  *out = 0;
  NSData *file = [NSData dataWithContentsOfURL:(__bridge NSURL *)url];
  if (!file) return kAudio_FileNotFoundError;
  ApxAudioInfo info;
  if (ApxAudioRead(file, &info)) return kAudioServicesSystemSoundUnspecifiedError;
  if (info.seconds > 30) return kAudioServicesSystemSoundUnspecifiedError;  // documented: 30 seconds at most
  ApxShortSound *s = [ApxShortSound new];
  s->_seconds = info.seconds;
  static SystemSoundID next = 4096;  // below are the system's own
  @synchronized(sounds()) {
    *out = next++;
    sounds()[@(*out)] = s;
  }
  return kAudioServicesNoError;
}
OSStatus AudioServicesDisposeSystemSoundID(SystemSoundID i) {
  @synchronized(sounds()) {
    if (!sounds()[@(i)]) return kAudioServicesSystemSoundUnspecifiedError;
    [sounds() removeObjectForKey:@(i)];
  }
  return kAudioServicesNoError;
}
void AudioServicesPlaySystemSoundWithCompletion(SystemSoundID i, void (^completion)(void)) {
  ApxShortSound *s = sound(i);
  AudioServicesSystemSoundCompletionProc done = s ? s->_done : NULL;
  void *info = s ? s->_info : NULL;
  if (!completion && !done) return;
  ApxAfter(s ? s->_seconds : 0.4, ^{
    if (done) done(i, info);
    if (completion) dispatch_async(dispatch_get_global_queue(0, 0), completion);
  });
}
void AudioServicesPlayAlertSoundWithCompletion(SystemSoundID i, void (^completion)(void)) {
  AudioServicesPlaySystemSoundWithCompletion(i, completion);
}
void AudioServicesPlaySystemSound(SystemSoundID i) { AudioServicesPlaySystemSoundWithCompletion(i, nil); }
void AudioServicesPlayAlertSound(SystemSoundID i) { AudioServicesPlaySystemSoundWithCompletion(i, nil); }
OSStatus AudioServicesAddSystemSoundCompletion(SystemSoundID i, CFRunLoopRef loop, CFStringRef mode,
                                               AudioServicesSystemSoundCompletionProc routine, void *info) {
  ApxShortSound *s = sound(i);
  if (!s && i < 4096) {  // one of the system's
    s = [ApxShortSound new];
    s->_seconds = 0.4;
    @synchronized(sounds()) { sounds()[@(i)] = s; }
  }
  if (!s || !routine) return kAudioServicesSystemSoundUnspecifiedError;
  s->_done = routine;
  s->_info = info;
  return kAudioServicesNoError;
}
void AudioServicesRemoveSystemSoundCompletion(SystemSoundID i) {
  ApxShortSound *s = sound(i);
  if (s) s->_done = NULL;
}
OSStatus AudioServicesGetProperty(AudioServicesPropertyID property, UInt32 specifierSize, const void *specifier,
                                  UInt32 *size, void *out) {
  if (property != kAudioServicesPropertyIsUISound && property != kAudioServicesPropertyCompletePlaybackIfAppDies)
    return kAudioServicesUnsupportedPropertyError;
  if (!size || *size < 4) return kAudioServicesBadPropertySizeError;
  *size = 4;
  if (out) *(UInt32 *)out = property == kAudioServicesPropertyIsUISound;
  return kAudioServicesNoError;
}
OSStatus AudioServicesSetProperty(AudioServicesPropertyID property, UInt32 specifierSize, const void *specifier,
                                  UInt32 size, const void *data) {
  if (property != kAudioServicesPropertyIsUISound && property != kAudioServicesPropertyCompletePlaybackIfAppDies)
    return kAudioServicesUnsupportedPropertyError;
  return size == 4 ? kAudioServicesNoError : kAudioServicesBadPropertySizeError;  // nothing is heard either way
}
