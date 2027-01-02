#include "Signal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

// ---- Filters ----
ApxBiquad ApxBiquadMake(int kind, double rate, double frequency, double octaves, double decibels) {
  frequency = fmax(1, fmin(frequency, rate * 0.499));
  double w = 2 * M_PI * frequency / rate, c = cos(w), s = sin(w), A = pow(10, decibels / 40);
  double alpha = octaves > 0 ? s * sinh(M_LN2 / 2 * octaves * w / s) : s / 2 * M_SQRT2;  // Q is 1/sqrt(2), and so it is of a shelf of slope 1
  double b0, b1, b2, a0, a1, a2, r = 2 * sqrt(A) * alpha;
  switch (kind) {
    case APX_LOW_PASS: b1 = 1 - c; b0 = b2 = b1 / 2; a0 = 1 + alpha; a1 = -2 * c; a2 = 1 - alpha; break;
    case APX_HIGH_PASS: b1 = -(1 + c); b0 = b2 = -b1 / 2; a0 = 1 + alpha; a1 = -2 * c; a2 = 1 - alpha; break;
    case APX_BAND_PASS: b0 = alpha; b1 = 0; b2 = -alpha; a0 = 1 + alpha; a1 = -2 * c; a2 = 1 - alpha; break;
    case APX_NOTCH: b0 = b2 = 1; b1 = -2 * c; a0 = 1 + alpha; a1 = -2 * c; a2 = 1 - alpha; break;
    case APX_LOW_SHELF:
      b0 = A * ((A + 1) - (A - 1) * c + r); b1 = 2 * A * ((A - 1) - (A + 1) * c); b2 = A * ((A + 1) - (A - 1) * c - r);
      a0 = (A + 1) + (A - 1) * c + r; a1 = -2 * ((A - 1) + (A + 1) * c); a2 = (A + 1) + (A - 1) * c - r;
      break;
    case APX_HIGH_SHELF:
      b0 = A * ((A + 1) + (A - 1) * c + r); b1 = -2 * A * ((A - 1) + (A + 1) * c); b2 = A * ((A + 1) + (A - 1) * c - r);
      a0 = (A + 1) - (A - 1) * c + r; a1 = 2 * ((A - 1) - (A + 1) * c); a2 = (A + 1) - (A - 1) * c - r;
      break;
    default: b0 = 1 + alpha * A; b1 = a1 = -2 * c; b2 = 1 - alpha * A; a0 = 1 + alpha / A; a2 = 1 - alpha / A; break;
  }
  return (ApxBiquad){b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0};
}
void ApxBiquadRun(const ApxBiquad *q, double state[2], float *samples, uint32_t n) {
  double s0 = state[0], s1 = state[1];
  for (uint32_t i = 0; i < n; i++) {
    double x = samples[i], y = q->b0 * x + s0;
    s0 = q->b1 * x - q->a1 * y + s1;
    s1 = q->b2 * x - q->a2 * y;
    samples[i] = (float)y;
  }
  state[0] = isfinite(s0) && fabs(s0) > 1e-30 ? s0 : 0;  // a value that is not a number does not stay, nor do the tiny ones, which are slow
  state[1] = isfinite(s1) && fabs(s1) > 1e-30 ? s1 : 0;
}

// ---- Stretching ----
bool ApxStretchBegin(ApxStretch *s, int channels, double rate, double overlap) {
  memset(s, 0, sizeof *s);
  int parts = overlap >= 4 ? 4 : 3;  // more than four pieces over each other change nothing that is heard here
  s->channels = channels;
  s->hop = (int)fmax(16, fmin(rate * 0.046, 1 << 15) / parts);
  s->size = s->hop * parts;
  s->search = s->size / 4;
  s->last = -1;
  s->out = calloc((size_t)s->size * (size_t)channels, sizeof(float));
  s->weight = calloc((size_t)s->size, sizeof(float));
  s->window = malloc((size_t)s->size * sizeof(float));
  if (!s->out || !s->weight || !s->window) {
    ApxStretchEnd(s);
    return false;
  }
  for (int i = 0; i < s->size; i++) s->window[i] = (float)(0.5 - 0.5 * cos(2 * M_PI * (i + 0.5) / s->size));
  return true;
}
void ApxStretchEnd(ApxStretch *s) {
  free(s->in);
  free(s->out);
  free(s->weight);
  free(s->window);
  memset(s, 0, sizeof *s);
}
static double next(const ApxStretch *s, double speed) { return s->last < 0 ? s->ideal : s->ideal + s->hop * speed; }
int64_t ApxStretchNeeds(const ApxStretch *s, double speed) {
  int64_t end = (int64_t)floor(next(s, speed)) + s->search + s->size, more = s->last < 0 ? 0 : s->last + s->hop + s->size;
  end = (end > more ? end : more) - s->dropped - s->frames;
  return end > 0 ? end : 0;
}
float *ApxStretchRoom(ApxStretch *s, int64_t frames) {
  int64_t need = s->frames + frames;
  if (need > s->room) {
    float *more = realloc(s->in, (size_t)(need + need / 2) * (size_t)s->channels * sizeof(float));
    if (!more) return NULL;
    s->in = more;
    s->room = need + need / 2;
  }
  float *to = s->in + s->frames * s->channels;
  s->frames = need;
  return to;
}
static double alike(const ApxStretch *s, const float *a, const float *b, int step) {  // how much two stretches are, without regard to how loud they are
  double both = 0, one = 1e-9;
  for (int i = 0; i < (s->size - s->hop) * s->channels; i += step) {
    both += (double)a[i] * b[i];
    one += (double)b[i] * b[i];
  }
  return both / sqrt(one);
}
const float *ApxStretchStep(ApxStretch *s, double speed) {
  int c = s->channels;
  // What the last step gave out goes away.
  if (s->last >= 0) {
    memmove(s->out, s->out + s->hop * c, (size_t)((s->size - s->hop) * c) * sizeof(float));
    memset(s->out + (s->size - s->hop) * c, 0, (size_t)(s->hop * c) * sizeof(float));
    memmove(s->weight, s->weight + s->hop, (size_t)(s->size - s->hop) * sizeof(float));
    memset(s->weight + s->size - s->hop, 0, (size_t)s->hop * sizeof(float));
  }
  s->ideal = next(s, speed);
  int64_t at = (int64_t)floor(s->ideal);
  if (s->last >= 0) {
    // The piece that follows the last one in the sound itself would fit without a seam: the one that is most like it is taken.
    const float *want = s->in + (s->last + s->hop - s->dropped) * c;
    int64_t best = at, first = at - s->search, end = at + s->search;
    if (first < s->dropped) first = s->dropped;
    double most = alike(s, want, s->in + (at - s->dropped) * c, 4 * c + 1);
    for (int64_t i = first; i <= end; i += 8) {
      double here = alike(s, want, s->in + (i - s->dropped) * c, 4 * c + 1);
      if (here > most + 1e-6) most = here, best = i;
    }
    int64_t near = best;
    for (int64_t i = near - 7; i <= near + 7; i++) {
      if (i < first || i > end) continue;
      double here = alike(s, want, s->in + (i - s->dropped) * c, 4 * c + 1);
      if (here > most + 1e-6) most = here, best = i;
    }
    if (s->last + s->hop == at) best = at;  // at its own speed the sound stays what it is
    at = best;
  }
  const float *from = s->in + (at - s->dropped) * c;
  for (int i = 0; i < s->size; i++) {
    for (int k = 0; k < c; k++) s->out[i * c + k] += from[i * c + k] * s->window[i];
    s->weight[i] += s->window[i];
  }
  s->last = at;
  for (int i = 0; i < s->hop; i++) {
    for (int k = 0; k < c; k++) s->out[i * c + k] /= s->weight[i];
  }
  // Nothing before the last piece, or before where the next one can begin, is needed any more.
  int64_t keep = (int64_t)floor(s->ideal) - s->search - 1, past = (at < keep ? at : keep) - s->dropped;
  if (past > s->frames) past = s->frames;
  if (past > s->size) {
    memmove(s->in, s->in + past * c, (size_t)((s->frames - past) * c) * sizeof(float));
    s->frames -= past;
    s->dropped += past;
  }
  return s->out;
}

// ---- Echoes ----
bool ApxDelayBegin(ApxDelay *d, int64_t most) {
  *d = (ApxDelay){.line = calloc((size_t)most + 1, sizeof(float)), .size = most + 1};
  return d->line != NULL;
}
void ApxDelayEnd(ApxDelay *d) {
  free(d->line);
  *d = (ApxDelay){0};
}
void ApxDelayRun(ApxDelay *d, float *samples, uint32_t n, int64_t frames, double back, double keep, double dry, double wet) {
  frames = frames < 1 ? 1 : frames >= d->size ? d->size - 1 : frames;
  for (uint32_t i = 0; i < n; i++) {
    int64_t from = d->at - frames;
    double old = d->line[from < 0 ? from + d->size : from];
    d->low = old + (d->low - old) * keep;
    if (fabs(d->low) < 1e-20 || !isfinite(d->low)) d->low = 0;
    d->line[d->at] = (float)(samples[i] + d->low * back);
    d->at = d->at + 1 < d->size ? d->at + 1 : 0;
    samples[i] = (float)(samples[i] * dry + d->low * wet);
  }
}
bool ApxRoomBegin(ApxRoom *r, double rate, int channel) {
  static const double combs[] = {0.0297, 0.0371, 0.0411, 0.0437}, passes[] = {0.0050, 0.0017};
  *r = (ApxRoom){0};
  bool ok = true;
  double wide = 1 + 0.013 * channel;  // so that the channels do not sound the same
  for (int i = 0; i < 4; i++) ok = ApxDelayBegin(&r->comb[i], (int64_t)(combs[i] * wide * rate) + 1) && ok;
  for (int i = 0; i < 2; i++) ok = ApxDelayBegin(&r->pass[i], (int64_t)(passes[i] * wide * rate) + 1) && ok;
  if (!ok) ApxRoomEnd(r);
  return ok;
}
void ApxRoomEnd(ApxRoom *r) {
  for (int i = 0; i < 4; i++) ApxDelayEnd(&r->comb[i]);
  for (int i = 0; i < 2; i++) ApxDelayEnd(&r->pass[i]);
}
void ApxRoomRun(ApxRoom *r, float *samples, uint32_t n, double seconds, double rate, double wet) {
  float part[256], sum[256];
  for (uint32_t at = 0; at < n; at += 256) {
    uint32_t m = n - at < 256 ? n - at : 256;
    memset(sum, 0, sizeof sum);
    for (int k = 0; k < 4; k++) {
      ApxDelay *d = &r->comb[k];
      memcpy(part, samples + at, m * sizeof(float));
      ApxDelayRun(d, part, m, d->size - 1, pow(10, -3 * (double)(d->size - 1) / rate / seconds), 0.2, 0, 0.25);
      for (uint32_t i = 0; i < m; i++) sum[i] += part[i];
    }
    for (int k = 0; k < 2; k++) {  // y = -g x + d, where d is what went in before, and x + g d goes in
      ApxDelay *d = &r->pass[k];
      const double g = 0.7;
      for (uint32_t i = 0; i < m; i++) {
        double old = d->line[d->at], in = sum[i] + g * old;
        d->line[d->at] = (float)in;
        d->at = d->at + 1 < d->size ? d->at + 1 : 0;
        sum[i] = (float)(old - g * in);
      }
    }
    for (uint32_t i = 0; i < m; i++) samples[at + i] = (float)(samples[at + i] * (1 - wet) + sum[i] * wet);
  }
}
