// What goes to the ALSA device under --audio on: films of files and streams, and the sample buffers of an app's own.
#ifndef APX_SOUND_OUTPUT_H
#define APX_SOUND_OUTPUT_H
#import "Film.h"
#include "Mix.h"

BOOL ApxSoundWanted(void);  // --audio on; with mute or off the device is never opened

// The next frames of stereo S16 at the device's 48 kHz. 0: that was all, or `failed`.
typedef UInt32 (^ApxSoundSource)(int16_t *samples, UInt32 most, BOOL *failed);
// Plays on the calling thread, which it keeps to itself, until the source gives nothing more or `stopped`. The first frame is due at `when`, on
// apx_now()'s clock; what is late by then is left out. `gain` is asked for before each 10 ms.
void ApxSoundPlay(double when, const _Atomic int *stopped, ApxSoundSource give, float (^gain)(void));

// Floats, channel by channel for each frame, to the device's format. `speed`: seconds of the sound in a second of the output, 1/8 to 8.
// For one thread at a time.
@interface ApxSoundMix : NSObject
- (instancetype)initWithSpeed:(double)speed;
- (BOOL)put:(const float *)from frames:(int64_t)n channels:(int)channels rate:(double)rate;  // NULL: silence; NO: it cannot be done
- (UInt32)give:(int16_t *)out most:(UInt32)most;  // what can be given of what was put
- (void)end;                                      // nothing more comes: the rest can be given too
@end
#endif
