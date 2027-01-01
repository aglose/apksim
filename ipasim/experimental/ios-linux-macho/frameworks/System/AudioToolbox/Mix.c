// Samples of PCM, and a filter that changes their rate: a sinc under a Hann window, cut below the lower of the two rates.
#include "Mix.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

// ---- Samples in memory ----
static UInt32 planes(const AudioStreamBasicDescription *a) { return a->mFormatFlags & kAudioFormatFlagIsNonInterleaved ? a->mChannelsPerFrame : 1; }
static UInt32 together(const AudioStreamBasicDescription *a) { return a->mFormatFlags & kAudioFormatFlagIsNonInterleaved ? 1 : a->mChannelsPerFrame; }
bool ApxPCMKnown(const AudioStreamBasicDescription *a) {
  if (!a || a->mFormatID != kAudioFormatLinearPCM || !(a->mSampleRate >= 1 && a->mSampleRate <= 1e7) || !a->mChannelsPerFrame || a->mChannelsPerFrame > APX_MOST_CHANNELS) return false;
  UInt32 bits = a->mBitsPerChannel;
  if (a->mFormatFlags & kAudioFormatFlagIsFloat ? bits != 32 && bits != 64 : bits < 1 || bits > 32) return false;
  if (a->mBytesPerFrame % together(a)) return false;
  UInt32 bytes = a->mBytesPerFrame / together(a);
  if (bytes < (bits + 7) / 8 || bytes > 8) return false;
  return !(a->mFormatFlags & kAudioFormatFlagIsPacked) || bytes * 8 == bits;  // "packed" says that the bits fill all of the bytes
}
UInt32 ApxPCMBytes(const AudioStreamBasicDescription *a) { return a->mBytesPerFrame / together(a); }
// How far the lowest bit of a sample is from that of its bytes.
static UInt32 above(const AudioStreamBasicDescription *a, int bytes) { return a->mFormatFlags & kAudioFormatFlagIsAlignedHigh ? (UInt32)bytes * 8 - a->mBitsPerChannel : 0; }
double ApxPCMLoad(const uint8_t *p, const AudioStreamBasicDescription *a) {
  int bytes = (int)ApxPCMBytes(a);
  uint64_t v = 0;
  for (int i = 0; i < bytes; i++) v = v << 8 | p[a->mFormatFlags & kAudioFormatFlagIsBigEndian ? i : bytes - 1 - i];
  v >>= above(a, bytes);
  if (a->mFormatFlags & kAudioFormatFlagIsFloat) {
    if (a->mBitsPerChannel == 64) {
      double d;
      memcpy(&d, &v, 8);
      return d;
    }
    float f;
    uint32_t w = (uint32_t)v;
    memcpy(&f, &w, 4);
    return f;
  }
  uint32_t w = (uint32_t)v << (32 - a->mBitsPerChannel);
  if (!(a->mFormatFlags & kAudioFormatFlagIsSignedInteger)) w ^= 0x80000000u;  // its middle is silence
  return (int32_t)w / 2147483648.0;
}
void ApxPCMStore(uint8_t *p, const AudioStreamBasicDescription *a, double v) {
  int bytes = (int)ApxPCMBytes(a);
  uint64_t bits = 0;
  if (a->mFormatFlags & kAudioFormatFlagIsFloat) {
    if (a->mBitsPerChannel == 64) {
      memcpy(&bits, &v, 8);
    } else {
      float f = (float)v;
      uint32_t w;
      memcpy(&w, &f, 4);
      bits = w;
    }
  } else {
    double most = ldexp(1, (int)a->mBitsPerChannel - 1);
    double n = isnan(v) ? 0 : fmax(-most, fmin(most - 1, rint(v * most)));
    if (!(a->mFormatFlags & kAudioFormatFlagIsSignedInteger)) n += most;
    bits = (uint64_t)(int64_t)n;
  }
  bits <<= above(a, bytes);
  for (int i = 0; i < bytes; i++) p[i] = (uint8_t)(bits >> 8 * (a->mFormatFlags & kAudioFormatFlagIsBigEndian ? bytes - 1 - i : i));
}
UInt32 ApxPCMFrames(const AudioStreamBasicDescription *a, const AudioBufferList *list) {
  UInt32 n = UINT32_MAX;
  if (!list || !a->mBytesPerFrame || list->mNumberBuffers < planes(a)) return 0;
  for (UInt32 i = 0; i < planes(a); i++) {
    UInt32 here = list->mBuffers[i].mData ? list->mBuffers[i].mDataByteSize / a->mBytesPerFrame : 0;
    n = here < n ? here : n;
  }
  return n;
}

// ---- The stream ----
enum { STEPS = 256 };  // of the table between two zeros of the filter; a straight line goes from one to the next
static bool filter(ApxMix *m) {
  if (m->from / m->to > 4096) return false;  // it would be longer than any sound
  m->half = (int64_t)ceil(m->zeros * fmax(1, m->from / m->to / 0.95)) + 1;
  if (m->table) return true;
  int size = m->zeros * STEPS + 2;
  m->table = malloc((size_t)size * sizeof(float));
  if (!m->table) return false;
  for (int i = 0; i < size; i++) {
    double x = i / (double)STEPS, turn = M_PI * x;
    m->table[i] = x >= m->zeros ? 0 : (float)((i ? sin(turn) / turn : 1) * (0.5 + 0.5 * cos(turn / m->zeros)));
  }
  return true;
}
bool ApxMixBegin(ApxMix *m, int in, double from, int out, double to, int zeros, int prime) {
  memset(m, 0, sizeof *m);
  if (in < 1 || in > APX_MOST_CHANNELS || out < 1 || out > APX_MOST_CHANNELS || !(from >= 1 && from <= 1e7) || !(to >= 1 && to <= 1e7)) return false;
  m->in = in;
  m->out = out;
  m->from = from;
  m->to = to;
  // UNDOCUMENTED: which channel goes where. One goes to all, else each to its own place, and what has none is silent.
  for (int c = 0; c < out; c++) m->map[c] = in == 1 ? 0 : c < in ? c : -1;
  m->zeros = zeros < 4 ? 4 : zeros > 64 ? 64 : zeros;
  if (from == to) return true;
  if (!filter(m)) return false;
  m->begins = prime == APX_MIX_PRE ? (double)m->half : prime == APX_MIX_NONE ? -(double)m->half : 0;
  return true;
}
static double place(const ApxMix *m, int64_t number);
bool ApxMixTurn(ApxMix *m, double from) {
  if (!(from >= 1 && from <= 1e7)) return false;
  double begins = place(m, m->given) + (double)m->dropped;
  m->from = from;
  m->begins = begins;
  m->given = 0;
  return filter(m);
}
void ApxMixEnd(ApxMix *m) {
  free(m->held);
  free(m->table);
  m->held = NULL;
  m->table = NULL;
  m->frames = m->room = 0;
}
double *ApxMixRoom(ApxMix *m, int64_t frames) {
  if (frames < 0 || frames > INT32_MAX || !m->in) return NULL;
  int64_t need = m->frames + frames;
  if (need > m->room) {
    int64_t room = need + need / 2;
    double *more = realloc(m->held, (size_t)room * (size_t)m->in * sizeof(double));
    if (!more) return NULL;
    m->held = more;
    m->room = room;
  }
  return m->held + m->frames * m->in;
}
void ApxMixAdd(ApxMix *m, int64_t frames) { m->frames += frames; }
static double place(const ApxMix *m, int64_t number) {  // in `held`
  return m->half ? m->begins + (double)number * (m->from / m->to) - (double)m->dropped : (double)(number - m->dropped);
}
int64_t ApxMixNeeds(const ApxMix *m, UInt32 frames) {
  if (!frames) return 0;
  double last = floor(place(m, m->given + frames - 1) + 1e-9) + (double)m->half + 1 - (double)m->frames;
  return last > 1 ? (int64_t)fmin(last, INT32_MAX) : 1;
}
static double sum(const ApxMix *m, double at, int channel) {  // at a point between frames; -1: the mean of all channels
  double narrow = fmin(1, m->to / m->from * 0.95), total = 0, weights = 0;
  int64_t first = (int64_t)floor(at) - m->half + 1;
  for (int64_t i = first; i < first + 2 * m->half; i++) {
    double x = fabs((double)i - at) * narrow * STEPS;
    int64_t whole = (int64_t)x;
    if (whole >= (int64_t)m->zeros * STEPS) continue;
    double w = m->table[whole] + (m->table[whole + 1] - m->table[whole]) * (x - (double)whole);
    weights += w;
    if (i < 0 || i >= m->frames) continue;  // silence
    const double *frame = m->held + i * m->in;
    if (channel >= 0) {
      total += w * frame[channel];
    } else {
      for (int c = 0; c < m->in; c++) total += w * frame[c] / m->in;
    }
  }
  return total / weights;
}
UInt32 ApxMixGive(ApxMix *m, const AudioStreamBasicDescription *a, AudioBufferList *list, UInt32 at, UInt32 most) {
  UInt32 n = 0, bytes = ApxPCMBytes(a);
  bool apart = (a->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
  for (; n < most; n++, m->given++) {
    double p = place(m, m->given);
    int64_t whole = (int64_t)floor(p + 1e-9);  // a point that is a frame but for the rounding
    if (whole >= m->frames || (!m->ended && whole + m->half >= m->frames)) break;
    double one = 0;
    for (int c = 0; c < m->out; c++) {
      int from = m->mean ? -1 : m->map[c];
      double v = 0;
      if (m->mean && c) {
        v = one;
      } else if (m->mean || (from >= 0 && from < m->in)) {
        if (m->half) {
          v = sum(m, p, from);
        } else if (from >= 0) {
          v = m->held[whole * m->in + from];
        } else {
          for (int i = 0; i < m->in; i++) v += m->held[whole * m->in + i] / m->in;
        }
        one = v;
      }
      uint8_t *to = (uint8_t *)list->mBuffers[apart ? c : 0].mData + (size_t)(at + n) * a->mBytesPerFrame + (apart ? 0 : (size_t)c * bytes);
      ApxPCMStore(to, a, v);
    }
  }
  int64_t past = (int64_t)floor(place(m, m->given)) - m->half;  // what no point needs any more
  if (past > m->frames) past = m->frames;
  if (past > 0 && (past > 4096 || past * 2 > m->frames)) {
    memmove(m->held, m->held + past * m->in, (size_t)(m->frames - past) * (size_t)m->in * sizeof(double));
    m->frames -= past;
    m->dropped += past;
  }
  return n;
}
