// What the effects of the audio engine do to samples. One struct is for one stream and one thread at a time.
#ifndef APX_SIGNAL_H
#define APX_SIGNAL_H
#include <stdbool.h>
#include <stdint.h>

// ---- A filter of second order, by the formulas of Robert Bristow-Johnson's "Audio EQ Cookbook" (a W3C note) ----
typedef struct { double b0, b1, b2, a1, a2; } ApxBiquad;
enum { APX_PEAK, APX_LOW_PASS, APX_HIGH_PASS, APX_BAND_PASS, APX_NOTCH, APX_LOW_SHELF, APX_HIGH_SHELF };
// `octaves`: the width; 0: a Butterworth filter, or a shelf as steep as it can be without a bump.
ApxBiquad ApxBiquadMake(int kind, double rate, double frequency, double octaves, double decibels);
void ApxBiquadRun(const ApxBiquad *q, double state[2], float *samples, uint32_t n);

// ---- Slower or faster at the same pitch: pieces that overlap, each taken from where it fits best to the last one (WSOLA) ----
typedef struct {
  int channels, size, hop, search;  // frames of a piece, from one to the next, and how far its place may move
  float *in;                        // interleaved
  int64_t frames, room, dropped;
  double ideal;                     // where the next piece should begin
  int64_t last;                     // where the last one did; -1: there was none
  float *out, *weight, *window;     // what the pieces add up to
} ApxStretch;
bool ApxStretchBegin(ApxStretch *s, int channels, double rate, double overlap);  // false: no memory
void ApxStretchEnd(ApxStretch *s);
int64_t ApxStretchNeeds(const ApxStretch *s, double speed);   // more frames before the next step; 0: it can be done
float *ApxStretchRoom(ApxStretch *s, int64_t frames);         // for so many more; NULL: no memory
const float *ApxStretchStep(ApxStretch *s, double speed);     // the next `hop` frames; speed: frames in for one that goes out

// ---- Echoes ----
typedef struct {
  float *line;
  int64_t size, at;
  double low;  // of the filter in the loop
} ApxDelay;
bool ApxDelayBegin(ApxDelay *d, int64_t most);
void ApxDelayEnd(ApxDelay *d);
// What comes out is `dry` of what goes in and `wet` of what went in `frames` ago, which goes in again with the factor `back`. `keep` is how much of the last value the loop's
// filter keeps.
void ApxDelayRun(ApxDelay *d, float *samples, uint32_t n, int64_t frames, double back, double keep, double dry, double wet);

// ---- A room, as M. R. Schroeder describes it in "Natural Sounding Artificial Reverberation" (1962): four echoes side by side, two all-pass filters behind them ----
typedef struct { ApxDelay comb[4], pass[2]; } ApxRoom;
bool ApxRoomBegin(ApxRoom *r, double rate, int channel);
void ApxRoomEnd(ApxRoom *r);
void ApxRoomRun(ApxRoom *r, float *samples, uint32_t n, double seconds, double rate, double wet);  // seconds: until an echo is 60 dB down
#endif
