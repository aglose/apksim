#import "SoundOutput.h"
#import "../AVFAudio/Session_Private.h"
#include "apx.h"

BOOL ApxSoundWanted(void) {
  const char *audio = apx_param("audio");
  return audio && !strcmp(audio, "on");
}

void ApxSoundPlay(double when, const _Atomic int *stopped, ApxSoundSource give, float (^gain)(void)) {
  void *pcm = NULL;
  BOOL finished = NO;
  @try {
    if (*stopped || !(pcm = apx_sound_open())) return;
    int16_t samples[480 * 2];
    double due = when;
    while (!*stopped) @autoreleasepool {
      BOOL failed = NO;
      UInt32 n = give(samples, 480, &failed);
      if (!n) { finished = !failed; break; }
      // Keep at most 20 ms queued even for a sink that never blocks.
      double wait;
      while (!*stopped && (wait = due - apx_now() - 0.020) > 0)
        [NSThread sleepForTimeInterval:MIN(wait, 0.010)];
      if (*stopped) break;
      double end = due + n / 48000.0;
      if (end >= apx_now() - 0.060) {
        float level = ApxAudioSessionMuted() ? 0 : gain();
        for (UInt32 k = 0; k < 2 * n; k++) samples[k] = (int16_t)(samples[k] * level);
        if (!apx_sound_write(pcm, samples, (int)n)) break;
      }
      due = end;
    }
  } @catch (NSException *e) {
    apx_gap("AVFoundation: cannot read a sound that is to be heard");
  } @finally {
    if (pcm) apx_sound_close(pcm, finished && !*stopped);
  }
}

@implementation ApxSoundMix {
  ApxMix _mix;
  double _speed;
}
- (instancetype)initWithSpeed:(double)speed {
  if ((self = [super init])) _speed = speed;
  return self;
}
- (void)dealloc { ApxMixEnd(&_mix); }
- (BOOL)put:(const float *)from frames:(int64_t)n channels:(int)channels rate:(double)rate {
  if (n <= 0 || channels < 1 || channels > APX_MOST_CHANNELS || !(rate >= 1 && rate <= 1e7)) return YES;
  if (!_mix.in || _mix.in != channels || _mix.from != rate || _mix.ended) {  // a change on the way is rare: what the filter still holds is lost
    ApxMixEnd(&_mix);
    if (!ApxMixBegin(&_mix, channels, rate, 2, 48000 / _speed, 16, APX_MIX_NORMAL)) return NO;
  }
  double *to = ApxMixRoom(&_mix, n);
  if (!to) return NO;
  for (int64_t i = 0; i < n * channels; i++) to[i] = from ? from[i] : 0;
  ApxMixAdd(&_mix, n);
  return YES;
}
- (UInt32)give:(int16_t *)out most:(UInt32)most {
  if (!_mix.in || !most) return 0;
  AudioStreamBasicDescription format = {.mSampleRate = 48000 / _speed, .mFormatID = kAudioFormatLinearPCM,
    .mFormatFlags = kAudioFormatFlagIsPacked | kAudioFormatFlagIsSignedInteger, .mBytesPerPacket = 4, .mFramesPerPacket = 1,
    .mBytesPerFrame = 4, .mChannelsPerFrame = 2, .mBitsPerChannel = 16};
  AudioBufferList buffers = {.mNumberBuffers = 1, .mBuffers = {{2, most * 4, out}}};
  return ApxMixGive(&_mix, &format, &buffers, 0, most);
}
- (void)end { _mix.ended = true; }
@end
