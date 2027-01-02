// Sound from one format of PCM to another: what the audio converters, AVAudioFile and AVAssetReader share.
#ifndef APX_MIX_H
#define APX_MIX_H
#include <CoreAudioTypes/CoreAudioTypes.h>
#include <stdbool.h>

// ---- Samples in memory ----
enum { APX_MOST_CHANNELS = 64 };
bool ApxPCMKnown(const AudioStreamBasicDescription *a);  // integers of 1 to 32 bits and floats, in either order of bytes, also in more bytes than they need
UInt32 ApxPCMBytes(const AudioStreamBasicDescription *a);  // from one channel's sample to the next one's, of PCM that is known
double ApxPCMLoad(const uint8_t *p, const AudioStreamBasicDescription *a);
void ApxPCMStore(uint8_t *p, const AudioStreamBasicDescription *a, double v);
UInt32 ApxPCMFrames(const AudioStreamBasicDescription *a, const AudioBufferList *list);  // for how many there is room, or data; 0 also for a list that does not fit the format

// ---- A stream that changes its rate and its channels ----
typedef struct {
  int in, out;                      // channels
  double from, to;                  // frames in a second
  int32_t map[APX_MOST_CHANNELS];   // for each one that goes out, which one comes in; -1: silence
  bool mean;                        // each one that goes out is the mean of all instead
  int zeros;                        // of the filter, on each side: 4 to 64, more is finer
  // From here on nobody else's.
  double *held;
  int64_t frames, room;             // of `held`
  int64_t half;                     // so many frames on each side of a point count for it; 0: the rate stays
  int64_t dropped, given;           // frames that are no longer in `held`, and that went out
  double begins;                    // where the first one lies, in frames
  float *table;
  bool ended;
} ApxMix;
// How many of the frames before and behind a point are in the sound: kAudioConverterPrimeMethod.
enum { APX_MIX_PRE, APX_MIX_NORMAL, APX_MIX_NONE };
bool ApxMixBegin(ApxMix *m, int in, double from, int out, double to, int zeros, int prime);  // false: it cannot be done, or there is no memory
bool ApxMixTurn(ApxMix *m, double from);                  // what follows comes in at another rate, without a seam; false as above
void ApxMixEnd(ApxMix *m);                                // frees what it holds; any number of times
double *ApxMixRoom(ApxMix *m, int64_t frames);            // for so many frames more, channel by channel; NULL: no memory
void ApxMixAdd(ApxMix *m, int64_t frames);                // so many were written there
UInt32 ApxMixGive(ApxMix *m, const AudioStreamBasicDescription *a, AudioBufferList *list, UInt32 at, UInt32 most);  // writes them from frame `at` on; how many there were
int64_t ApxMixNeeds(const ApxMix *m, UInt32 frames);      // of what comes in, until so many can go out
#endif
