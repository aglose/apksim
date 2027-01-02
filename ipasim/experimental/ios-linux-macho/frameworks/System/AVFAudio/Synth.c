#include "Synth.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

void ApxInstrumentEnd(ApxInstrument *i) {
  free(i->zones);
  free(i->modulators);
  free(i->own);
  memset(i, 0, sizeof *i);
}

// ---- SoundFont 2 ----
static uint32_t small(const uint8_t *p, int n) {
  uint32_t v = 0;
  for (int i = n; i--;) v = v << 8 | p[i];
  return v;
}
typedef struct { const uint8_t *at; uint32_t count; } Table;
typedef struct { const uint8_t *samples; int64_t frames; Table phdr, pbag, pmod, pgen, inst, ibag, imod, igen, shdr; } Font;
static Table tableOf(const uint8_t *p, uint32_t size, uint32_t each) { return (Table){p, size / each}; }
static bool openFont(const uint8_t *p, size_t size, Font *f) {
  memset(f, 0, sizeof *f);
  if (size < 12 || memcmp(p, "RIFF", 4) || memcmp(p + 8, "sfbk", 4)) return false;
  size_t end = small(p + 4, 4);
  end = end > size - 8 ? size : end + 8;
  for (size_t at = 12; at + 12 <= end;) {
    uint32_t n = small(p + at + 4, 4);
    if (n > end - at - 8) n = (uint32_t)(end - at - 8);
    if (n >= 4 && !memcmp(p + at, "LIST", 4)) {
      size_t stop = at + 8 + n;
      for (size_t c = at + 12; c + 8 <= stop;) {
        uint32_t m = small(p + c + 4, 4);
        const uint8_t *body = p + c + 8;
        if (m > stop - c - 8) m = (uint32_t)(stop - c - 8);
#define TABLE(name, each) if (!memcmp(p + c, #name, 4)) f->name = tableOf(body, m, each);
        TABLE(phdr, 38) TABLE(pbag, 4) TABLE(pmod, 10) TABLE(pgen, 4) TABLE(inst, 22) TABLE(ibag, 4) TABLE(imod, 10) TABLE(igen, 4) TABLE(shdr, 46)
        if (!memcmp(p + c, "smpl", 4)) f->samples = body, f->frames = m / 2;
        c += 8 + (size_t)m + (m & 1);
      }
    }
    at += 8 + (size_t)n + (n & 1);
  }
  return f->samples && f->phdr.count > 1 && f->pbag.count > 1 && f->pgen.count && f->inst.count > 1 && f->ibag.count > 1 && f->igen.count && f->shdr.count > 1;
}
int ApxSoundFontCount(const uint8_t *file, size_t size) {
  Font f;
  return openFont(file, size, &f) ? (int)(f.phdr.count - 1) : -1;
}
enum { GENERATORS = APX_GENERATORS, MOST_ZONES = 4096, MOST_MODULATORS = 64 };
typedef struct { ApxModulator all[MOST_MODULATORS]; int count; } Modulators;  // those of a zone; what comes after so many is left out
typedef struct { int16_t value[GENERATORS]; bool set[GENERATORS]; Modulators mods; } Zone;
static void readZone(Zone *z, const Table *gens, uint32_t from, uint32_t to) {
  for (uint32_t i = from; i < to && i < gens->count; i++) {
    uint32_t kind = small(gens->at + 4 * i, 2);
    if (kind >= GENERATORS) continue;
    z->value[kind] = (int16_t)small(gens->at + 4 * i + 2, 2);
    z->set[kind] = true;
  }
}
// Sources that the specification leaves open or forbids make it ignore a modulator.
static bool sourceIsKnown(uint32_t s) {
  uint32_t i = s & 0x7f;
  if (s >> 10 > 3) return false;
  if (!(s & 0x80)) return i == 0 || i == 2 || i == 3 || i == 10 || i == 13 || i == 14 || i == 16;
  return !(i == 0 || i == 6 || (i >= 32 && i < 64) || (i >= 98 && i <= 101) || i >= 120);
}
static bool canMove(uint32_t g) {  // not where samples lie and which zone plays; the effects are not here
  return (g >= 5 && g <= 11) || g == 13 || g == 17 || (g >= 21 && g <= 40) || g == 48 || g == 51 || g == 52 || g == 56;
}
static void takeModulator(Modulators *to, ApxModulator m, bool adds) {
  for (int i = 0; i < to->count; i++) {
    ApxModulator *o = to->all + i;
    if (o->source != m.source || o->second != m.second || o->to != m.to) continue;
    o->amount = adds ? o->amount + m.amount : m.amount;
    return;
  }
  if (to->count < MOST_MODULATORS) to->all[to->count++] = m;
}
static void readModulators(Modulators *to, const Table *mods, uint32_t from, uint32_t end) {
  for (uint32_t i = from; i < end && i < mods->count; i++) {
    const uint8_t *p = mods->at + 10 * i;
    uint32_t source = small(p, 2), kind = small(p + 2, 2), second = small(p + 6, 2);
    if (!canMove(kind) || !sourceIsKnown(source) || !sourceIsKnown(second) || small(p + 8, 2)) continue;  // a transform but the linear one
    takeModulator(to, (ApxModulator){(uint16_t)source, (uint16_t)second, (uint8_t)kind, (int16_t)small(p + 4, 2)}, false);
  }
}
// Section 8.4: velocity to loudness and filter, pressure and wheel to vibrato, volume, place, expression, pitch wheel. Those for effects are left out.
// The place gets half of the amount that is given there: pan goes from -500 to 500, and with all of it the outer halves of the controller would do nothing.
static const ApxModulator usually[] = {{0x0502, 0, 48, 960}, {0x0102, 0x0d02, 8, -2400}, {0x000d, 0, 6, 50}, {0x0081, 0, 6, 50}, {0x0587, 0, 48, 960},
                                       {0x028a, 0, 17, 500}, {0x058b, 0, 48, 960}, {0x020e, 0x0010, 52, 12700}};
static double secondsOf(double timecents) { return timecents <= -12000 ? 0 : fmin(100, exp2(timecents / 1200.0)); }
// What generators mean, from their sums.
static void settle(ApxZone *z, const double *v, int key) {
#define WITHIN(low, x, high) fmax(low, fmin(high, x))
  z->scale = v[56];
  z->cents = 100 * v[51] + v[52] + z->correction;
  z->pan = WITHIN(-1, v[17] / 500, 1);
  z->decibels = WITHIN(0, v[48] / 10, 144);
  z->volume = (ApxEnvelope){secondsOf(v[33]), secondsOf(v[34]), secondsOf(v[35] + v[39] * (60 - key)), secondsOf(v[36] + v[40] * (60 - key)), secondsOf(v[38]), WITHIN(0, v[37] / 10, 144)};
  z->shape = (ApxEnvelope){secondsOf(v[25]), secondsOf(v[26]), secondsOf(v[27] + v[31] * (60 - key)), secondsOf(v[28] + v[32] * (60 - key)), secondsOf(v[30]), WITHIN(0, 1 - v[29] / 1000, 1)};
  z->swing = (ApxSwing){secondsOf(v[21]), 8.176 * exp2(WITHIN(-16000, v[22], 4500) / 1200)};
  z->vibrato = (ApxSwing){secondsOf(v[23]), 8.176 * exp2(WITHIN(-16000, v[24], 4500) / 1200)};
  z->swingPitch = WITHIN(-12000, v[5], 12000);
  z->vibratoPitch = WITHIN(-12000, v[6], 12000);
  z->shapePitch = WITHIN(-12000, v[7], 12000);
  z->swingCutoff = WITHIN(-12000, v[10], 12000);
  z->shapeCutoff = WITHIN(-12000, v[11], 12000);
  z->swingVolume = WITHIN(-96, v[13] / 10, 96);
  z->cutoff = WITHIN(1500, v[8], 13500);
  z->resonance = WITHIN(0, v[9] / 10, 96);
}
static bool addModulators(ApxInstrument *out, ApxZone *z, const Modulators *m) {
  // Most zones have the same ones as the zone before.
  const ApxZone *last = out->count ? out->zones + out->count - 1 : NULL;
  z->modulatorCount = m->count;
  if (last && last->modulatorCount == m->count && !memcmp(out->modulators + last->modulators, m->all, (size_t)m->count * sizeof *m->all)) return z->modulators = last->modulators, true;
  if (!(out->modulatorCount % 256) || out->modulatorCount / 256 != (out->modulatorCount + m->count) / 256) {
    ApxModulator *all = realloc(out->modulators, (size_t)((out->modulatorCount + m->count) / 256 + 1) * 256 * sizeof *all);
    if (!all) return false;
    out->modulators = all;
  }
  z->modulators = out->modulatorCount;
  memcpy(out->modulators + z->modulators, m->all, (size_t)m->count * sizeof *m->all);
  out->modulatorCount += m->count;
  return true;
}
static bool addZone(ApxInstrument *out, const Font *f, const Zone *inside, const Zone *outside, const uint8_t *s) {
  int v[GENERATORS];
  static const struct { uint8_t kind; int16_t value; } usual[] = {
    {8, 13500}, {21, -12000}, {23, -12000}, {25, -12000}, {26, -12000}, {27, -12000}, {28, -12000}, {30, -12000}, {33, -12000}, {34, -12000}, {35, -12000},
    {36, -12000}, {38, -12000}, {43, 0x7f00}, {44, 0x7f00}, {46, -1}, {47, -1}, {56, 100}, {58, -1}};
  memset(v, 0, sizeof v);
  for (size_t i = 0; i < sizeof usual / sizeof *usual; i++) v[usual[i].kind] = usual[i].value;
  for (int g = 0; g < GENERATORS; g++) {
    if (inside->set[g]) v[g] = inside->value[g];
    // A preset only adds to what an instrument says, and says nothing about its samples.
    if (outside->set[g] && g > 4 && g != 12 && g != 41 && g != 43 && g != 44 && g != 45 && g != 46 && g != 47 && g != 50 && g < 53 && g != 54) v[g] += outside->value[g];
  }
  if (outside->set[56]) v[56] += outside->value[56];
  int low = v[43] & 0xff, high = v[43] >> 8 & 0xff, soft = v[44] & 0xff, loud = v[44] >> 8 & 0xff;
  if (outside->set[43]) low = low > (outside->value[43] & 0xff) ? low : outside->value[43] & 0xff, high = high < (outside->value[43] >> 8 & 0xff) ? high : outside->value[43] >> 8 & 0xff;
  if (outside->set[44]) soft = soft > (outside->value[44] & 0xff) ? soft : outside->value[44] & 0xff, loud = loud < (outside->value[44] >> 8 & 0xff) ? loud : outside->value[44] >> 8 & 0xff;
  if (low > high || soft > loud) return true;
  uint32_t type = small(s + 44, 2);
  if (type & 0x8000) return true;  // in the memory of a sound card
  ApxZone z = {.shorts = f->samples, .count = f->frames, .stride = 1, .lowKey = low, .highKey = high, .lowVelocity = soft, .highVelocity = loud};
  z.from = (int64_t)small(s + 20, 4) + v[0] + 32768LL * v[4];
  z.to = (int64_t)small(s + 24, 4) + v[1] + 32768LL * v[12];
  z.loopFrom = (int64_t)small(s + 28, 4) + v[2] + 32768LL * v[45];
  z.loopTo = (int64_t)small(s + 32, 4) + v[3] + 32768LL * v[50];
  z.rate = small(s + 36, 4);
  if (z.from < 0 || z.to > z.count || z.from >= z.to || !(z.rate >= 400 && z.rate <= 200000)) return true;
  z.loop = (v[54] & 3) == 1 ? 1 : (v[54] & 3) == 3 ? 2 : 0;
  if (z.loopFrom < z.from || z.loopTo > z.to || z.loopTo <= z.loopFrom) z.loop = 0;
  int key = s[40];
  z.root = v[58] >= 0 && v[58] < 128 ? v[58] : key < 128 ? key : 60;
  z.correction = (int8_t)s[41];
  z.key = v[46] >= 0 && v[46] < 128 ? v[46] : -1;
  z.velocity = v[47] >= 0 && v[47] < 128 ? v[47] : -1;
  z.font = true;
  memcpy(z.values, v, sizeof z.values);
  z.group = v[57];
  if (out->count == MOST_ZONES) return true;
  Modulators mods = {0};
  memset(&mods, 0, sizeof mods);  // they are compared as bytes
  for (size_t i = 0; i < sizeof usually / sizeof *usually; i++) takeModulator(&mods, usually[i], false);
  for (int i = 0; i < inside->mods.count; i++) takeModulator(&mods, inside->mods.all[i], false);
  for (int i = 0; i < outside->mods.count; i++) takeModulator(&mods, outside->mods.all[i], true);
  if (!addModulators(out, &z, &mods)) return false;
  if (!(out->count & (out->count - 1))) {
    ApxZone *all = realloc(out->zones, (size_t)(out->count ? out->count * 2 : 1) * sizeof *all);
    if (!all) return false;
    out->zones = all;
  }
  out->zones[out->count++] = z;
  return true;
}
int ApxSoundFontRead(const uint8_t *file, size_t size, int bank, int program, ApxInstrument *out) {
  memset(out, 0, sizeof *out);
  Font f;
  if (!openFont(file, size, &f)) return APX_BANK_BAD;
  uint32_t preset = 0;
  while (preset + 1 < f.phdr.count && ((int)small(f.phdr.at + 38 * preset + 20, 2) != program || (int)small(f.phdr.at + 38 * preset + 22, 2) != bank)) preset++;
  if (preset + 1 >= f.phdr.count) return APX_BANK_NONE;
  uint32_t first = small(f.phdr.at + 38 * preset + 24, 2), last = small(f.phdr.at + 38 * (preset + 1) + 24, 2);
  Zone wide = {0};
  int work = 1 << 20;  // generators that are looked at: a damaged file may name the same ones again and again
  for (uint32_t p = first; p < last && p + 1 < f.pbag.count; p++) {
    Zone outside = wide;
    uint32_t a = small(f.pbag.at + 4 * p, 2), b = small(f.pbag.at + 4 * (p + 1), 2);
    readZone(&outside, &f.pgen, a, b);
    if ((work -= (int)(b > a ? b - a : 0) + 1) < 0) break;
    a = small(f.pbag.at + 4 * p + 2, 2), b = small(f.pbag.at + 4 * (p + 1) + 2, 2);
    readModulators(&outside.mods, &f.pmod, a, b);
    if ((work -= (int)(b > a ? b - a : 0)) < 0) break;
    if (!outside.set[41]) {
      if (p == first) wide = outside;
      continue;
    }
    uint32_t which = (uint16_t)outside.value[41];
    if (which + 1 >= f.inst.count) continue;
    uint32_t from = small(f.inst.at + 22 * which + 20, 2), to = small(f.inst.at + 22 * (which + 1) + 20, 2);
    Zone all = {0};
    for (uint32_t i = from; i < to && i + 1 < f.ibag.count; i++) {
      Zone inside = all;
      uint32_t c = small(f.ibag.at + 4 * i, 2), d = small(f.ibag.at + 4 * (i + 1), 2);
      readZone(&inside, &f.igen, c, d);
      if ((work -= (int)(d > c ? d - c : 0) + 1) < 0) break;
      c = small(f.ibag.at + 4 * i + 2, 2), d = small(f.ibag.at + 4 * (i + 1) + 2, 2);
      readModulators(&inside.mods, &f.imod, c, d);
      if ((work -= (int)(d > c ? d - c : 0)) < 0) break;
      if (!inside.set[53]) {
        if (i == from) all = inside;
        continue;
      }
      uint32_t sample = (uint16_t)inside.value[53];
      if (sample + 1 >= f.shdr.count) continue;
      if (!addZone(out, &f, &inside, &outside, f.shdr.at + 46 * sample)) {
        ApxInstrumentEnd(out);
        return APX_BANK_BAD;
      }
    }
  }
  if (out->count) return APX_BANK_FINE;
  ApxInstrumentEnd(out);
  return APX_BANK_NONE;
}

// ---- WAVE files: `smpl` and `inst` of the "Multimedia Programming Interface and Data Specifications" ----
bool ApxWavePlace(const uint8_t *p, size_t size, ApxZone *z) {
  bool said = false;
  if (size < 12 || memcmp(p, "RIFF", 4) || memcmp(p + 8, "WAVE", 4)) return false;
  for (size_t at = 12; at + 8 <= size;) {
    size_t n = small(p + at + 4, 4);
    const uint8_t *b = p + at + 8;
    if (n > size - at - 8) n = size - at - 8;
    if (!memcmp(p + at, "inst", 4) && n >= 7 && b[0] < 128 && b[3] <= b[4] && b[4] < 128 && b[5] <= b[6] && b[6] < 128) {
      z->root = b[0];
      z->cents = (int8_t)b[1];
      z->decibels = -(double)(int8_t)b[2];
      z->lowKey = b[3];
      z->highKey = b[4];
      z->lowVelocity = b[5];
      z->highVelocity = b[6];
      said = true;
    } else if (!memcmp(p + at, "smpl", 4) && n >= 36 && small(b + 12, 4) < 128) {
      z->root = small(b + 12, 4) + small(b + 16, 4) / 4294967296.0;
      said = true;
      if (small(b + 28, 4) && n >= 60 && !small(b + 40, 4)) {  // forwards; the last frame that it names is played
        z->loop = 1;
        z->loopFrom = small(b + 44, 4);
        z->loopTo = (int64_t)small(b + 48, 4) + 1;
      }
    }
    at += 8 + n + (n & 1);
  }
  return said;
}

// ---- Tones that are made here ----
enum { WAVE = 1024, NOISE = 32768 };
// What an instrument of a family of eight sounds like: how strong its harmonics are, and how it begins and ends.
static const struct { float harmonics[8]; float attack, decay, sustain, release; } families[16] = {
  {{1, .5f, .3f, .2f, .12f, .08f, .05f, .03f}, .002f, 6, 100, .3f},      // pianos
  {{1, 0, 0, .4f, 0, 0, .1f, 0}, .001f, 3, 100, .5f},                    // chromatic percussion
  {{1, .8f, .6f, .4f, 0, .3f, 0, .3f}, .01f, 1, 0, .08f},                // organs
  {{1, .6f, .4f, .3f, .2f, .12f, .08f, .05f}, .002f, 5, 100, .2f},       // guitars
  {{1, .7f, .3f, .15f, .08f, 0, 0, 0}, .004f, 5, 100, .15f},             // basses
  {{1, .5f, .4f, .3f, .22f, .16f, .12f, .1f}, .08f, 1, 3, .25f},         // strings
  {{1, .5f, .35f, .25f, .15f, .1f, .08f, .05f}, .1f, 1, 3, .35f},        // ensembles
  {{1, .8f, .7f, .5f, .4f, .3f, .2f, .15f}, .03f, .5f, 3, .12f},         // brass
  {{1, .1f, .6f, .1f, .35f, .05f, .2f, .05f}, .03f, .5f, 2, .1f},        // reeds
  {{1, .2f, .08f, .03f, 0, 0, 0, 0}, .04f, .5f, 1, .12f},                // pipes
  {{1, .5f, .33f, .25f, .2f, .17f, .14f, .125f}, .005f, .5f, 2, .1f},    // leads
  {{1, .4f, .3f, .2f, .1f, .08f, .05f, .03f}, .3f, 1, 2, .8f},           // pads
  {{1, .3f, .3f, .1f, .2f, 0, .1f, 0}, .1f, 2, 8, .8f},                  // effects
  {{1, .6f, .4f, .4f, .2f, .2f, .1f, .1f}, .002f, 4, 100, .2f},          // plucked, of other countries
  {{1, 0, .3f, 0, 0, .2f, 0, 0}, .001f, 1.5f, 100, .2f},                 // percussive
  {{1, .3f, .2f, .1f, 0, 0, 0, 0}, .05f, 2, 12, .4f},                    // noises
};
static ApxZone toneZone(const float *wave, int64_t frames, double rate, double root) {
  return (ApxZone){.floats = wave, .count = frames, .stride = 1, .to = frames, .loopTo = frames, .loop = 1, .rate = rate, .root = root, .scale = 100, .highKey = 127, .highVelocity = 127,
                   .key = -1, .velocity = -1};
}
bool ApxToneMake(int program, bool drums, ApxInstrument *out) {
  memset(out, 0, sizeof *out);
  // One cycle of a wave for keys that are low enough for so many harmonics.
  static const struct { int harmonics, last; } steps[4] = {{8, 84}, {4, 96}, {2, 108}, {1, 127}};
  size_t frames = WAVE * 4 + (drums ? NOISE : 0);
  float *wave = calloc(frames, sizeof *wave);
  out->zones = calloc(drums ? 128 : 4, sizeof *out->zones);
  out->own = wave;
  if (!wave || !out->zones) return ApxInstrumentEnd(out), false;
  int family = program >= 0 && program < 128 ? program / 8 : 0;
  double all = 0;
  for (int h = 0; h < 8; h++) all += families[family].harmonics[h];
  for (int s = 0; s < 4; s++)
    for (int i = 0; i < WAVE; i++) {
      double v = 0;
      for (int h = 0; h < (drums ? 1 : steps[s].harmonics); h++) v += families[family].harmonics[h] * sin(2 * M_PI * (h + 1) * i / WAVE);
      wave[WAVE * s + i] = (float)(v / (drums ? 1 : all) * 0.5);
    }
  if (!drums) {
    for (int s = 0; s < 4; s++) {
      ApxZone z = toneZone(wave + WAVE * s, WAVE, 440.0 * WAVE, 69);
      z.lowKey = s ? steps[s - 1].last + 1 : 0;
      z.highKey = steps[s].last;
      z.volume.attack = families[family].attack;
      z.volume.decay = families[family].decay;
      z.volume.sustain = families[family].sustain;
      z.volume.release = families[family].release;
      out->zones[out->count++] = z;
    }
    return true;
  }
  uint32_t chance = 1;
  for (int i = 0; i < NOISE; i++) {
    chance = chance * 1664525 + 1013904223;
    wave[WAVE * 4 + i] = (float)((int32_t)chance / 2147483648.0 * 0.35);
  }
  for (int key = 0; key < 128; key++) {
    bool kick = key == 35 || key == 36, tom = key == 41 || key == 43 || key == 45 || key == 47 || key == 48 || key == 50, long_ = key == 49 || key == 51 || key == 52 || key == 55 || key == 57 || key == 59;
    bool tuned = kick || tom || key > 59;
    double pitch = kick ? 55 : tom ? 80 * exp2((key - 41) / 12.0) : 220 * exp2((key - 60) / 24.0);
    ApxZone z = tuned ? toneZone(wave, WAVE, pitch * WAVE, key) : toneZone(wave + WAVE * 4, NOISE, long_ || key == 42 || key == 44 || key == 46 ? 44100 : 22050, key);
    z.lowKey = z.highKey = key;
    z.scale = 0;
    z.volume.attack = 0.001;
    // An envelope falls by 100 dB in this time.
    z.volume.decay = kick ? 1 : tom ? 1.5 : long_ ? 4 : key == 46 ? 1.5 : key == 42 || key == 44 ? 0.2 : 0.7;
    z.volume.sustain = 100;
    z.volume.release = z.volume.decay;
    z.group = key == 42 || key == 44 || key == 46 ? 1 : 0;  // a hi-hat is open or closed
    out->zones[out->count++] = z;
  }
  return true;
}

// ---- Playing ----
static void channelReset(ApxChannel *c) {
  c->expression = 1;
  c->bend = 0;
  c->parameter = -1;
  c->pedal = false;
  int volume = c->controllers[7], pan = c->controllers[10];
  memset(c->controllers, 0, sizeof c->controllers);
  memset(c->keys, 0, sizeof c->keys);
  c->controllers[7] = (uint8_t)volume, c->controllers[10] = (uint8_t)pan, c->controllers[11] = 127;
  c->pressure = 0;
  c->wheel = 8192;
  c->turn++;
}
void ApxSynthBegin(ApxSynth *s, double rate) {
  memset(s, 0, sizeof *s);
  s->rate = rate;
  for (int i = 0; i < 16; i++) {
    channelReset(s->channels + i);
    s->channels[i].volume = 100 / 127.0;
    s->channels[i].controllers[7] = 100;
    s->channels[i].controllers[10] = 64;
    s->channels[i].range = 2;
  }
}
// What a source gives: 0 to 1, or -1 to 1. Curves reach their ends; a line stays short of its end by one part in 128, as the specification has it.
static double heard(const ApxVoice *v, const ApxChannel *c, uint32_t source) {
  int i = source & 0x7f, most = 127, at = 0;
  bool down = source & 0x100, both = source & 0x200;
  if (source & 0x80) at = c->controllers[i];
  else switch (i) {
    case 0: return 1;
    case 2: at = v->velocity; break;
    case 3: at = v->now.key >= 0 ? v->now.key : v->key; break;
    case 10: at = c->keys[v->key]; break;
    case 13: at = c->pressure; break;
    case 14: at = c->wheel, most = 16383; break;
    case 16: return fmin(1, c->range / 127);  // not of 128, or two semitones would be a little less
  }
  int from = down ? most - at : at;
  double x = 0;
  switch (source >> 10) {
    case 0:
      if (both) return (2.0 * at / (most + 1) - 1) * (down ? -1 : 1);
      return from / (most + 1.0);
    // -20/96 * log(value^2 / range^2), counted from the end where it is 0
    case 1: x = from >= most ? 1 : fmin(1, -40 / 96.0 * log10((most - from) / (double)most)); break;
    case 2: x = from <= 0 ? 0 : 1 - fmin(1, -40 / 96.0 * log10(from / (double)most)); break;
    case 3: x = from > most / 2; break;
  }
  return both ? 2 * x - 1 : x;
}
static void listen(ApxVoice *v, const ApxChannel *c) {
  const ApxZone *z = v->zone;
  v->turn = c->turn;
  if (!z->font) return;
  double all[APX_GENERATORS];
  for (int i = 0; i < APX_GENERATORS; i++) all[i] = z->values[i];
  for (int i = 0; i < z->modulatorCount; i++) {
    const ApxModulator *m = v->modulators + i;
    all[m->to] += m->amount * heard(v, c, m->source) * heard(v, c, m->second);
  }
  settle(&v->now, all, z->key >= 0 ? z->key : v->key);
}
static double triangle(double turns) {
  double u = turns - floor(turns);
  return u < 0.25 ? 4 * u : u < 0.75 ? 2 - 4 * u : 4 * u - 4;
}
static double centsOf(const ApxSynth *s, const ApxVoice *v) {
  const ApxZone *z = &v->now;
  const ApxChannel *c = s->channels + v->channel;
  double cents = ((z->key >= 0 ? z->key : v->key) - z->root) * z->scale + z->cents + s->tuning;
  return z->font ? cents : cents + 100 * c->bend * c->range;  // a SoundFont has a modulator for it
}
static void letGo(ApxVoice *v) {
  for (ApxEnvelopePlace *p = &v->volume;; p = &v->shape) {
    if (p->part != 4) *p = (ApxEnvelopePlace){.part = 4, .level = p->level, .from = p->level};
    if (p == &v->shape) return;
  }
}
static void start(ApxSynth *s, const ApxZone *z, int channel, int key, int velocity) {
  ApxVoice *v = s->voices;
  for (int i = 0; i < APX_VOICES; i++) {
    ApxVoice *o = s->voices + i;
    if (o->zone && z->group && o->zone->group == z->group && o->channel == channel && o->key != key) o->zone = NULL;
    if (!o->zone) {
      v = o;
      break;
    }
    // The one that is ending, or the oldest one, makes room.
    if ((o->volume.part == 4) != (v->volume.part == 4) ? o->volume.part == 4 : (int32_t)(o->age - v->age) < 0) v = o;
  }
  if (z->velocity >= 0) velocity = z->velocity;
  double loud = z->font ? 1 : velocity / 127.0;  // a SoundFont has a modulator for it
  const ApxChannel *c = s->channels + channel;
  *v = (ApxVoice){.zone = z, .now = *z, .modulators = c->instrument->modulators + z->modulators, .channel = channel, .key = key, .velocity = velocity, .held = true, .at = (double)z->from,
                  .gain = loud * loud, .fresh = true, .age = s->age++};
  listen(v, c);
}
void ApxSynthNote(ApxSynth *s, int channel, int key, int velocity) {
  ApxChannel *c = s->channels + (channel & 15);
  channel &= 15;
  key &= 127;
  for (int i = 0; i < APX_VOICES; i++) {
    ApxVoice *v = s->voices + i;
    if (!v->zone || !v->held || v->channel != channel || v->key != key) continue;
    v->held = false;
    v->down = c->pedal && velocity <= 0;
    if (!v->down) letGo(v);
  }
  if (velocity <= 0 || !c->instrument) return;
  for (int i = 0; i < c->instrument->count; i++) {
    const ApxZone *z = c->instrument->zones + i;
    if (key >= z->lowKey && key <= z->highKey && velocity >= z->lowVelocity && velocity <= z->highVelocity) start(s, z, channel, key, velocity > 127 ? 127 : velocity);
  }
}
void ApxSynthControl(ApxSynth *s, int channel, int controller, int value) {
  channel &= 15;
  value &= 127;
  ApxChannel *c = s->channels + channel;
  if (controller >= 0 && controller < 120) c->controllers[controller] = (uint8_t)value, c->turn++;
  switch (controller) {
    case 6: if (c->parameter == 0) c->range = value; break;
    case 7: c->volume = value / 127.0; break;
    case 10: c->pan = value == 64 ? 0 : fmax(-1, (value - 64) / 63.0); break;
    case 11: c->expression = value / 127.0; break;
    case 100: c->parameter = value == 0 && c->parameter != -2 ? 0 : -1; break;  // the range of the pitch wheel is 0 of 0
    case 101: c->parameter = value == 0 ? -1 : -2; break;
    case 64:
      c->pedal = value >= 64;
      for (int i = 0; i < APX_VOICES && !c->pedal; i++) {
        ApxVoice *v = s->voices + i;
        if (v->zone && v->channel == channel && v->down) v->down = false, letGo(v);
      }
      break;
    case 120:
      for (int i = 0; i < APX_VOICES; i++) if (s->voices[i].channel == channel) s->voices[i].zone = NULL;
      break;
    case 121: channelReset(c); break;
    case 123: case 124: case 125: case 126: case 127:
      for (int i = 0; i < APX_VOICES; i++) {
        ApxVoice *v = s->voices + i;
        if (v->zone && v->channel == channel) v->held = v->down = false, letGo(v);
      }
      break;
    default: break;
  }
}
void ApxSynthBend(ApxSynth *s, int channel, int value) {
  ApxChannel *c = s->channels + (channel & 15);
  c->wheel = value & 0x3fff;
  c->bend = (c->wheel - 8192) / 8192.0;
  c->turn++;
}
void ApxSynthPress(ApxSynth *s, int channel, int key, int value) {
  ApxChannel *c = s->channels + (channel & 15);
  *(key < 0 ? &c->pressure : c->keys + (key & 127)) = (uint8_t)(value & 127);
  c->turn++;
}
void ApxSynthQuiet(ApxSynth *s) { for (int i = 0; i < APX_VOICES; i++) s->voices[i].zone = NULL; }
void ApxSynthForget(ApxSynth *s, const ApxInstrument *in) {
  for (int i = 0; i < 16; i++) if (s->channels[i].instrument == in) s->channels[i].instrument = NULL;
  for (int i = 0; i < APX_VOICES; i++) if (s->voices[i].zone >= in->zones && s->voices[i].zone < in->zones + in->count) s->voices[i].zone = NULL;
}
static float frameOf(const ApxZone *z, int64_t i) {
  if (i < z->from || i >= z->to || i >= z->count) return 0;
  if (z->floats) return z->floats[i * z->stride];
  return (int16_t)(z->shorts[2 * i] | z->shorts[2 * i + 1] << 8) / 32768.0f;
}
// An envelope so many seconds further on, up to where it falls.
static bool rises(ApxEnvelopePlace *p, const ApxEnvelope *e) {
  if (p->part == 0) {
    if (p->phase < e->delay) return p->level = 0, true;
    p->phase -= e->delay, p->part = 1;
  }
  if (p->part == 1) {
    if (p->phase < e->attack) return p->level = p->phase / e->attack, true;
    p->phase -= e->attack, p->part = 2;
  }
  if (p->part == 2) {
    if (p->phase < e->hold) return p->level = 1, true;
    p->phase -= e->hold, p->part = 3;
  }
  return false;
}
// The one of the volume. Its attack is a line, what falls does so evenly in decibels: 100 of them in the time that is given.
static bool sounds(ApxEnvelopePlace *p, const ApxEnvelope *e, double seconds) {
  p->phase += seconds;
  if (rises(p, e)) return true;
  if (p->part == 3) {
    double down = e->decay > 0 ? 100 * p->phase / e->decay : 144;
    p->level = pow(10, -fmin(down, e->sustain) / 20);
    return !(e->sustain >= 100 && down >= 100);
  }
  double down = 100 * p->phase / fmax(e->release, 0.005);  // never from one sample to the next: that is a click
  p->level = p->from * pow(10, -down / 20);
  return down < 100 && p->level > 1e-5;
}
// The one of pitch and filter: 0 to 1, and what falls is a line. Its attack is such that a semitone parameter goes evenly in Hz; with the 96 dB of the curves.
static double moves(ApxEnvelopePlace *p, const ApxEnvelope *e, double seconds) {
  p->phase += seconds;
  if (rises(p, e)) {
    if (p->part == 1) p->level = p->level > 0 ? fmax(0, 1 + 20 / 96.0 * log10(p->level)) : 0;
  } else if (p->part == 3) {
    p->level = fmax(e->sustain, e->decay > 0 ? 1 - p->phase / e->decay : 0);
  } else {
    p->level = fmax(0, p->from - (e->release > 0 ? p->phase / e->release : 1));
  }
  return p->level;
}
// A low-pass filter of second order, by the "Audio EQ Cookbook": its gain at the cutoff is Q. Half of the resonance goes off the whole. false: it changes nothing.
static bool filter(ApxVoice *v, double cents, double resonance, double rate) {
  if (!(v->now.cutoff > 0) || (cents >= 13500 && resonance <= 0)) return false;
  double hertz = 8.176 * exp2(fmax(1500, fmin(13500, cents)) / 1200);
  if (hertz > rate * 0.45) {
    if (resonance <= 0) return false;
    hertz = rate * 0.45;
  }
  double q = resonance > 0 ? pow(10, resonance / 20) : M_SQRT1_2, all = pow(10, -resonance / 40);
  double w = 2 * M_PI * hertz / rate, alpha = sin(w) / (2 * q), a0 = 1 + alpha;
  v->b0 = v->b2 = all * (1 - cos(w)) / 2 / a0;
  v->b1 = 2 * v->b0;
  v->a1 = -2 * cos(w) / a0;
  v->a2 = (1 - alpha) / a0;
  return true;
}
void ApxSynthRun(ApxSynth *s, float *left, float *right, uint32_t frames) {
  enum { PIECE = 32 };  // frames for which loudness is a line, and pitch and filter stay
  for (int n = 0; n < APX_VOICES; n++) {
    ApxVoice *v = s->voices + n;
    if (!v->zone) continue;
    const ApxZone *z = &v->now;
    const ApxChannel *c = s->channels + v->channel;
    if (v->turn != c->turn) listen(v, c);
    double cents = centsOf(s, v), pan = z->pan, gain = z->decibels >= 96 ? 0 : v->gain * pow(10, -z->decibels / 20);  // at 96 dB there is nothing left
    if (!z->font) pan = fmax(-1, fmin(1, pan + c->pan)), gain *= c->volume * c->volume * c->expression * c->expression;
    double l = gain * cos((pan + 1) * M_PI / 4) * M_SQRT2, r = gain * sin((pan + 1) * M_PI / 4) * M_SQRT2;  // in the middle both are as they are
    bool alive = true;
    for (uint32_t done = 0; done < frames && alive;) {
      uint32_t some = frames - done < PIECE ? frames - done : PIECE;
      double seconds = some / s->rate, bent = cents, cutoff = z->cutoff, up = 1;
      if (v->fresh) v->left = v->right = 0;
      alive = sounds(&v->volume, &z->volume, seconds);
      if (z->font) {
        v->lived += seconds;
        if (v->lived > z->swing.delay) v->swing += fmin(seconds, v->lived - z->swing.delay) * z->swing.hertz;
        if (v->lived > z->vibrato.delay) v->vibrato += fmin(seconds, v->lived - z->vibrato.delay) * z->vibrato.hertz;
        double shape = moves(&v->shape, &z->shape, seconds), swing = triangle(v->swing);
        bent += shape * z->shapePitch + swing * z->swingPitch + triangle(v->vibrato) * z->vibratoPitch;
        cutoff += shape * z->shapeCutoff + swing * z->swingCutoff;
        if (z->swingVolume) up = pow(10, swing * z->swingVolume / 20);
      }
      double step = fmin(64, z->rate / s->rate * exp2(bent / 1200)), l0 = v->left, r0 = v->right, l1 = l * v->volume.level * up, r1 = r * v->volume.level * up;
      if (v->fresh && z->volume.delay <= 0 && z->volume.attack <= 0) l0 = l1, r0 = r1;
      v->fresh = false, v->left = l1, v->right = r1;
      bool filters = filter(v, cutoff, z->resonance, s->rate);
      for (uint32_t i = 0; i < some; i++) {
        bool loops = z->loop == 1 || (z->loop == 2 && v->volume.part != 4);
        if (loops && v->at >= (double)z->loopTo) v->at = (double)z->loopFrom + fmod(v->at - (double)z->loopFrom, (double)(z->loopTo - z->loopFrom));
        if (v->at >= (double)z->to) {
          alive = false;
          break;
        }
        int64_t k = (int64_t)v->at;
        float t = (float)(v->at - (double)k), y[4];
        for (int j = 0; j < 4; j++) {
          int64_t w = k + j - 1;
          if (loops && w >= z->loopTo) w = z->loopFrom + (w - z->loopTo) % (z->loopTo - z->loopFrom);
          else if (loops && w < z->loopFrom && v->at > (double)z->loopFrom + 1 ) w += z->loopTo - z->loopFrom;
          y[j] = frameOf(z, w);
        }
        // A curve of third order through the two in the middle.
        double x = y[1] + t * 0.5f * (y[2] - y[0] + t * (2 * y[0] - 5 * y[1] + 4 * y[2] - y[3] + t * (3 * (y[1] - y[2]) + y[3] - y[0])));
        v->at += step;
        double out = filters ? v->b0 * x + v->b1 * v->x1 + v->b2 * v->x2 - v->a1 * v->y1 - v->a2 * v->y2 : x;  // it goes on from here when it begins later
        v->x2 = v->x1, v->x1 = x, v->y2 = v->y1, v->y1 = out;
        double t1 = (i + 1) / (double)some;
        left[done + i] += (float)(out * (l0 + (l1 - l0) * t1));
        right[done + i] += (float)(out * (r0 + (r1 - r0) * t1));
      }
      done += some;
    }
    if (!alive) v->zone = NULL;
  }
}
