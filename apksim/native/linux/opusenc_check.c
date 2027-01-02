// Build-time selftest for native/linux/opusenc_linux.c (the image's build stage, never shipped): the settings AudioTap
// uses (OPUS_APPLICATION_AUDIO, 20 ms packets, 96 kbit/s stereo and 64 kbit/s mono), on a 1 kHz tone (and 1.5 kHz in
// the right channel), decoded back with libopus: each channel's pitch within 0.5%, its level within 1 dB, its SINAD
// (the residual once the fitted sine is taken out) at least OPUSENC_MIN_SNR dB (default 30), every packet's TOC byte a
// 20 ms CELT or hybrid frame with the right stereo flag, and the bit rate on noise within the target's bounds.
// OPUSENC_MIN_SNR=99 must fail (the check can fail). `--bench [FILE.s16]` prints the settings measured for
// docs/internals/serve-and-beam.md "Opus": bit rate, encode time per second of audio and the tone's SINAD, on the tone
// and on FILE (raw 48 kHz stereo 16-bit little-endian), for both applications, 10 and 20 ms, 64/96/128 kbit/s.
#include "opusenc_linux.c"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#define RATE 48000

static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}

static double toneHz(int ch) {
  return ch == 0 ? 1000.0 : 1500.0;
}

/** [secs] of the tone (0.3 of full scale), interleaved for [channels]. */
static opus_int16 *tone(int channels, int secs) {
  opus_int16 *p = malloc(sizeof *p * RATE * secs * channels);
  for (int i = 0; i < RATE * secs; i++)
    for (int c = 0; c < channels; c++) p[i * channels + c] = (opus_int16)lrint(9830 * sin(2 * M_PI * toneHz(c) * i / RATE));
  return p;
}

/** Pitch from zero crossings, the level in dBFS and the SINAD of [n] samples of channel [c]: a sine fitted at [hz]. */
static void measure(const float *x, int n, double hz, double *pitch, double *levelDb, double *sinad) {
  int first = -1, last = -1, crossings = 0;
  for (int i = 1; i < n; i++)
    if (x[i - 1] < 0 && x[i] >= 0) {
      if (first < 0) first = i;
      last = i;
      crossings++;
    }
  *pitch = crossings > 1 ? (crossings - 1) * (double)RATE / (last - first) : 0;
  double ss = 0, sc = 0, cc = 0, xs = 0, xc = 0, e = 0;
  for (int i = 0; i < n; i++) {
    double s = sin(2 * M_PI * hz * i / RATE), co = cos(2 * M_PI * hz * i / RATE);
    ss += s * s, sc += s * co, cc += co * co, xs += x[i] * s, xc += x[i] * co, e += (double)x[i] * x[i];
  }
  double det = ss * cc - sc * sc, a = (xs * cc - xc * sc) / det, b = (xc * ss - xs * sc) / det;
  double fitted = 0, resid = 0;
  for (int i = 0; i < n; i++) {
    double f = a * sin(2 * M_PI * hz * i / RATE) + b * cos(2 * M_PI * hz * i / RATE);
    fitted += f * f;
    resid += (x[i] - f) * (x[i] - f);
  }
  *levelDb = 10 * log10(e / n / (32768.0 * 32768.0) + 1e-20);
  *sinad = 10 * log10(fitted / (resid + 1e-9));
}

typedef struct {
  double kbps, usPerSec, worstSinad, worstPitchErr, worstLevelErr;
  int badToc, packets;
} Result;

/** Encodes [secs] of [pcm] with these settings, decodes it back, and measures the tone (when [isTone]). */
static int run(const opus_int16 *pcm, int secs, int channels, int bitrate, int frame, int lowDelay, int isTone, Result *r) {
  OpusStream *s = opusOpen(channels, bitrate, frame, lowDelay, 10);
  if (!s) return 0;
  int err = 0;
  OpusDecoder *dec = opus_decoder_create(RATE, channels, &err);
  if (!dec || err != OPUS_OK) return 0;
  int total = RATE * secs, packets = total / frame;
  float *out = calloc((size_t)total * channels, sizeof *out);
  long bytes = 0;
  double spent = 0;
  memset(r, 0, sizeof *r);
  unsigned char packet[1500];
  for (int k = 0; k < packets; k++) {
    double t0 = now();
    int len = opusEncodeFrame(s, pcm + (size_t)k * frame * channels, packet, sizeof packet);
    spent += now() - t0;
    if (len <= 0) {
      fprintf(stderr, "opusenc_check: packet %d: error %d\n", k, len);
      return 0;
    }
    bytes += len;
    // TOC (RFC 6716 3.1): config 16..31 is CELT-only, 12..15 hybrid; frame size from config's low bits; s: stereo.
    int config = packet[0] >> 3, stereo = (packet[0] >> 2) & 1, code = packet[0] & 3;
    int celt = config >= 16, ms10 = celt ? (config & 3) == 2 : (config & 1) == 0;
    int ms20 = celt ? (config & 3) == 3 : (config & 1) == 1;
    if (config < 12 || stereo != (channels == 2) || code != 0 || (frame == 960 ? !ms20 : !ms10)) r->badToc++;
    opus_int16 dpcm[960 * 2];
    int got = opus_decode(dec, packet, len, dpcm, frame, 0);
    if (got != frame) {
      fprintf(stderr, "opusenc_check: packet %d decoded to %d samples, not %d\n", k, got, frame);
      return 0;
    }
    for (int i = 0; i < frame * channels; i++) out[(size_t)k * frame * channels + i] = dpcm[i];
  }
  r->packets = packets;
  r->kbps = bytes * 8.0 / secs / 1000;
  r->usPerSec = spent * 1e6 / secs;
  if (isTone) {
    // Past the encoder's lookahead and its first 100 ms (the decoder's start), to the last packet's end.
    int from = s->lookahead + RATE / 10, n = packets * frame - from;
    float *x = malloc(sizeof *x * n);
    for (int c = 0; c < channels; c++) {
      for (int i = 0; i < n; i++) x[i] = out[(size_t)(from + i) * channels + c];
      double pitch, level, sinad;
      measure(x, n, toneHz(c), &pitch, &level, &sinad);
      double want = 20 * log10(9830 / 32768.0 / sqrt(2));
      double pe = fabs(pitch - toneHz(c)) / toneHz(c), le = fabs(level - want);
      if (c == 0 || sinad < r->worstSinad) r->worstSinad = sinad;
      if (pe > r->worstPitchErr) r->worstPitchErr = pe;
      if (le > r->worstLevelErr) r->worstLevelErr = le;
    }
    free(x);
  }
  free(out);
  opus_decoder_destroy(dec);
  opusClose(s);
  return 1;
}

static opus_int16 *noise(int channels, int secs) {
  opus_int16 *p = malloc(sizeof *p * RATE * secs * channels);
  unsigned seed = 7;
  for (int i = 0; i < RATE * secs * channels; i++) {
    seed = seed * 1103515245 + 12345;
    p[i] = (opus_int16)(((int)(seed >> 16) & 0x3fff) - 0x2000);
  }
  return p;
}

static int bench(const char *file) {
  opus_int16 *t = tone(2, 4), *music = NULL;
  int musicSecs = 0;
  if (file) {
    FILE *f = fopen(file, "rb");
    if (!f) return 1;
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    musicSecs = (int)(size / (RATE * 4));
    music = malloc((size_t)musicSecs * RATE * 4);
    if (fread(music, 4, (size_t)musicSecs * RATE, f) != (size_t)musicSecs * RATE) return 1;
    fclose(f);
  }
  printf("app       ms kbit/s | tone: kbit/s enc us/s SINAD dB | file: kbit/s enc us/s\n");
  for (int lowDelay = 0; lowDelay < 2; lowDelay++)
    for (int frame = 480; frame <= 960; frame += 480)
      for (int kb = 64; kb <= 128; kb += 32) {
        Result a, b = {0};
        if (!run(t, 4, 2, kb * 1000, frame, lowDelay, 1, &a)) return 1;
        if (music && !run(music, musicSecs, 2, kb * 1000, frame, lowDelay, 0, &b)) return 1;
        printf("%-9s %2d %6d | %6.1f %8.0f %8.1f | %6.1f %8.0f\n", lowDelay ? "lowdelay" : "audio", frame / 48, kb, a.kbps,
               a.usPerSec, a.worstSinad, b.kbps, b.usPerSec);
      }
  return 0;
}

int main(int argc, char **argv) {
  if (!Java_dev_apksim_video_OpusEncoder_nativeAvailable(NULL, NULL)) {
    fprintf(stderr, "opusenc_check: libopus not available\n");
    return 1;
  }
  if (argc > 1 && !strcmp(argv[1], "--bench")) return bench(argc > 2 ? argv[2] : NULL);
  const char *env = getenv("OPUSENC_MIN_SNR");
  double minSnr = env ? atof(env) : 30;
  int fails = 0;
  for (int channels = 1; channels <= 2; channels++) {
    int bitrate = channels == 2 ? 96000 : 64000;
    opus_int16 *t = tone(channels, 2), *n = noise(channels, 2);
    Result r, rn;
    if (!run(t, 2, channels, bitrate, 960, 0, 1, &r) || !run(n, 2, channels, bitrate, 960, 0, 0, &rn)) {
      fprintf(stderr, "opusenc_check: %d ch: the encoder did not open or run\n", channels);
      return 1;
    }
    int ok = r.packets == 100 && !r.badToc && r.worstPitchErr < 0.005 && r.worstLevelErr < 1 && r.worstSinad >= minSnr
             && rn.kbps > bitrate / 1000.0 * 0.5 && rn.kbps < bitrate / 1000.0 * 1.3;
    printf("opusenc_check: %d ch at %d kbit/s: %d packets (%d bad TOC), pitch off %.3f%%, level off %.2f dB, SINAD %.1f dB, "
           "tone %.1f kbit/s, noise %.1f kbit/s, %.0f us per s encoding: %s\n",
           channels, bitrate / 1000, r.packets, r.badToc, r.worstPitchErr * 100, r.worstLevelErr, r.worstSinad, r.kbps,
           rn.kbps, r.usPerSec, ok ? "ok" : "FAIL");
    fails += !ok;
    free(t);
    free(n);
  }
  return fails ? 1 : 0;
}
