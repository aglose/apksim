// Lays codes and sheets into pictures, turned, seen aslant, blurred, noisy, in uneven light, and has them read. Then rubbish. Run by
// barcodes.py, which says what the arguments are.
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "QRCode.h"
#include "Scan.h"

typedef struct { const char *name; double scale, angle, slant, blur, noise, shade; int bars; } Way;  // bars: also for codes of bars
static const Way WAYS[] = {
    {"as it is", 1, 0, 0, 0, 0, 0, 1},       {"three times", 3, 0, 0, 0, 0, 0, 1},      {"4.4 times", 4.4, 0, 0, 0, 0, 0, 1},
    {"turned a little", 4, 17, 0, 0, 0, 0, 1}, {"turned by 45", 4, 45, 0, 0, 0, 0, 1},    {"on its side", 3, 90, 0, 0, 0, 0, 1},
    {"upside down", 3, 180, 0, 0, 0, 0, 1},  {"soft and noisy", 5, -100, 0, 1.2, 8, 0, 1}, {"slanted", 6, 0, 0.12, 0, 0, 0, 1},
    {"slanted and turned", 6, 30, 0.18, 1, 0, 0, 0}, {"in a shadow", 4, 0, 0, 0, 0, 0.6, 1}, {"grainy", 4, 0, 0, 0, 25, 0, 1},
};
static const struct { const char *name; int kind; } KINDS[] = {{"qr", APX_CODE_QR}, {"aztec", APX_CODE_AZTEC}, {"128", APX_CODE_128},
    {"39", APX_CODE_39}, {"93", APX_CODE_93}, {"ean13", APX_CODE_EAN13}, {"ean8", APX_CODE_EAN8}, {"upce", APX_CODE_UPCE},
    {"itf", APX_CODE_ITF}, {"codabar", APX_CODE_CODABAR}, {"matrix", APX_CODE_MATRIX}, {"pdf417", APX_CODE_PDF417}};
static int failed, passed;

static unsigned seed = 7;
static unsigned any(void) { return (seed = seed * 1103515245u + 12345u) >> 8 & 0xFFFFFF; }
static double part(void) { return any() / 16777216.0; }

// A sheet of w by h modules in the middle of a new picture; `corner` tells where its corners went.
static uint8_t *photo(const uint8_t *dark, int w, int h, int tall, const Way *t, int *side, ApxDot corner[4], int paper, int ink) {
  double half = hypot(w, h * tall) / 2 * t->scale * (1 + 2 * t->slant), quiet = tall > 1 ? 10 : 4;
  int d = *side = (int)(2 * half + 4 * quiet * t->scale) + 24;
  if ((d ^ (int)(w * t->scale)) & 1) d = ++*side;  // so that the modules are on whole pixels when nothing is turned
  double a = t->angle * M_PI / 180, c = cos(a), s = sin(a), k = t->slant / half;
  float *wide = malloc((size_t)(d * d) * sizeof *wide), *spare = malloc((size_t)(d * d) * sizeof *spare);
  uint8_t *out = malloc((size_t)(d * d));
  if (!wide || !spare || !out) abort();
  for (int y = 0; y < d; y++)
    for (int x = 0; x < d; x++) {
      double sum = 0;
      for (int i = 0; i < 9; i++) {
        double px = x + (i % 3 + 0.5) / 3 - d / 2.0, py = y + (i / 3 + 0.5) / 3 - d / 2.0, z = 1 - k * px - k * 0.5 * py;
        px /= z, py /= z;
        double u = (px * c + py * s) / t->scale + w / 2.0, v = ((py * c - px * s) / t->scale + h * tall / 2.0) / tall;
        double m = quiet, n = quiet / tall;
        int in = u >= 0 && v >= 0 && u < w && v < h, sheet = u >= -m && v >= -n && u < w + m && v < h + n;
        sum += dark && in && dark[(int)v * w + (int)u] ? ink : sheet ? paper : dark ? 215 : ink;
      }
      wide[y * d + x] = (float)(sum / 9 * (1 - t->shade * x / d));
    }
  int r = (int)ceil(t->blur * 3);
  for (int pass = 0; pass < 2 && r; pass++) {
    for (int y = 0; y < d; y++)
      for (int x = 0; x < d; x++) {
        double sum = 0, all = 0;
        for (int i = -r; i <= r; i++) {
          int p = pass ? y : x, q = p + i;
          if (q < 0 || q >= d) continue;
          double g = exp(-i * i / (2 * t->blur * t->blur));
          sum += g * wide[pass ? q * d + x : y * d + q], all += g;
        }
        spare[y * d + x] = (float)(sum / all);
      }
    float *swap = wide;
    wide = spare, spare = swap;
  }
  for (int i = 0; i < d * d; i++) {
    double v = wide[i] + t->noise * (part() + part() + part() + part() - 2) * 1.7;
    out[i] = (uint8_t)(v < 0 ? 0 : v > 255 ? 255 : v);
  }
  double m = dark ? 0 : quiet;
  for (int i = 0; i < 4; i++) {
    double u = ((i == 1 || i == 2 ? w + m : -m) - w / 2.0) * t->scale, v = ((i > 1 ? h * tall + m : -m) - h * tall / 2.0) * t->scale;
    double px = u * c - v * s, py = u * s + v * c, z = 1 + k * px + k * 0.5 * py;
    corner[i] = (ApxDot){px / z + d / 2.0, py / z + d / 2.0};
  }
  free(wide), free(spare);
  return out;
}

static double off(const ApxDot *a, const ApxDot *b) {
  double most = 0;
  for (int i = 0; i < 4; i++) most = fmax(most, hypot(a[i].x - b[i].x, a[i].y - b[i].y));
  return most;
}

typedef struct { char name[16]; int kind, w, h; bool gs1; uint8_t *want, *dark; size_t length; } Sample;
static Sample samples[128];
static int sample_count;

static void load(const char *path) {
  FILE *f = fopen(path, "r");
  static char line[1 << 20], message[1 << 16], rows[1 << 19];
  if (!f) perror(path), exit(2);
  while (fgets(line, sizeof line, f)) {
    Sample s = {0};
    if (line[0] == '#' || sscanf(line, "%15s %65535s %d %d %524287s", s.name, message, &s.w, &s.h, rows) != 5) continue;
    s.length = strlen(message) / 2;
    s.want = malloc(s.length), s.dark = malloc((size_t)(s.w * s.h));
    if (!s.want || !s.dark || sample_count == sizeof samples / sizeof *samples) abort();
    for (size_t i = 0; i < s.length; i++) sscanf(message + 2 * i, "%2hhx", &s.want[i]);
    for (int i = 0; i < s.w * s.h; i++) {
      char digit[2] = {rows[i / 4], 0};
      s.dark[i] = strtol(digit, NULL, 16) >> (3 - i % 4) & 1;
    }
    char *plus = strchr(s.name, '+');
    if (plus) s.gs1 = true, *plus = 0;
    for (size_t i = 0; i < sizeof KINDS / sizeof *KINDS; i++) s.kind |= strcmp(s.name, KINDS[i].name) ? 0 : KINDS[i].kind;
    samples[sample_count++] = s;
  }
  fclose(f);
}

static void codes(void) {
  for (int k = 0; k < sample_count; k++) {
    const char *name = samples[k].name;
    const uint8_t *want = samples[k].want, *dark = samples[k].dark;
    int w = samples[k].w, h = samples[k].h, kind = samples[k].kind;
    size_t length = samples[k].length;
    for (size_t i = 0; i < sizeof WAYS / sizeof *WAYS; i++) {
      if (h == 1 && !WAYS[i].bars) continue;
      if (((kind == APX_CODE_MATRIX && w * h > 400) || (kind == APX_CODE_PDF417 && w * h > 2500)) && i != 1 && i != 3 && i != 10) continue;  // they are many, and slow to paint
      if (h > 1 && w > 120 && (WAYS[i].slant || WAYS[i].blur)) continue;  // hundreds of small modules
      int side;
      ApxDot corner[4];
      uint8_t *g = photo(dark, w, h, h == 1 ? 40 : 1, &WAYS[i], &side, corner, 250, 12);
      ApxCode *found = apx_codes_find(g, side, side, APX_CODE_ALL);
      const char *bad = !found ? "not found" : found->next ? "more than one" : found->kind != kind ? "another kind"
          : found->length != length || memcmp(found->message, want, length) ? "another message"
          : (h > 1 || samples[k].gs1) && found->gs1 != samples[k].gs1 ? "wrong about GS1" : NULL;
      double d = found && h > 1 ? off(found->corner, corner) : 0;
      if (!bad && d > 1.2 * WAYS[i].scale) bad = "corners elsewhere";
      if (bad) failed++, printf("FAIL %s of %zu bytes, %s: %s (%.1f)\n", name, length, WAYS[i].name, bad, d);
      else passed++;
      apx_codes_free(found);
      // Only what is asked for.
      found = apx_codes_find(g, side, side, APX_CODE_ALL & ~kind);
      if (found) failed++, printf("FAIL %s %s: kind %d although it was not asked for that\n", name, WAYS[i].name, found->kind);
      apx_codes_free(found);
      free(g);
    }
  }
}

// ---- Several codes in a picture ----

typedef struct { const Sample *s; double x, y, scale, angle; bool light; } Place;  // the middle; light: the code is light on a dark sheet

// Paints each onto its own sheet, has the picture read, and wants all of them and nothing else.
static void scene(const char *name, int w, int h, const Place *places, int count) {
  uint8_t *g = malloc((size_t)w * (size_t)h);
  if (!g) abort();
  memset(g, 235, (size_t)w * (size_t)h);
  for (int k = 0; k < count; k++) {
    const Place *p = &places[k];
    const Sample *s = p->s;
    int tall = s->h == 1 ? 40 : 1;
    double c = cos(p->angle * M_PI / 180), d = sin(p->angle * M_PI / 180), quiet = tall > 1 ? 10 : 4, reach = (hypot(s->w, s->h * tall) / 2 + quiet * 1.5) * p->scale;
    for (int y = (int)fmax(0, p->y - reach); y < h && y < p->y + reach; y++)
      for (int x = (int)fmax(0, p->x - reach); x < w && x < p->x + reach; x++) {
        double sum = 0;
        int on = 0;
        for (int i = 0; i < 9; i++) {
          double px = x + (i % 3 + 0.5) / 3 - p->x, py = y + (i / 3 + 0.5) / 3 - p->y;
          double u = (px * c + py * d) / p->scale + s->w / 2.0, v = (py * c - px * d) / p->scale / tall + s->h / 2.0;
          if (u < -quiet || v < -quiet / tall || u >= s->w + quiet || v >= s->h + quiet / tall) continue;
          bool ink = u >= 0 && v >= 0 && u < s->w && v < s->h && s->dark[(int)v * s->w + (int)u];
          on++, sum += ink != p->light ? 15 : 250;
        }
        if (on) g[(size_t)y * (size_t)w + (size_t)x] = (uint8_t)((sum + (9 - on) * g[(size_t)y * (size_t)w + (size_t)x]) / 9);
      }
  }
  clock_t from = clock();
  ApxCode *found = apx_codes_find(g, w, h, APX_CODE_ALL);
  double took = (double)(clock() - from) / CLOCKS_PER_SEC;
  if (getenv("VERBOSE")) printf("%s: %.2f s\n", name, took);
  int missing = 0, extra = 0;
  for (int k = 0; k < count; k++) {
    bool have = false;
    for (ApxCode *o = found; o; o = o->next)
      have |= o->kind == places[k].s->kind && o->length == places[k].s->length && !memcmp(o->message, places[k].s->want, o->length) && o->inverted == places[k].light &&
              hypot((o->corner[0].x + o->corner[2].x) / 2 - places[k].x, (o->corner[0].y + o->corner[2].y) / 2 - places[k].y) < 40 * places[k].scale;
    if (!have) printf("FAIL %s: %s at %.0f, %.0f was not found\n", name, places[k].s->name, places[k].x, places[k].y), missing++;
  }
  for (ApxCode *o = found; o; o = o->next) extra++;
  extra -= count - missing;
  if (extra) printf("FAIL %s: %d too many\n", name, extra);
  if (missing || extra) failed++;
  else passed++;
  apx_codes_free(found), free(g);
}
static const Sample *a(const char *name, size_t length) {  // a sample of the kind, no longer than that
  for (int i = 0; i < sample_count; i++) if (!strcmp(samples[i].name, name) && samples[i].length <= length) return &samples[i];
  abort();
}
static void scenes(void) {
  const Sample *qr = a("qr", 60), *aztec = a("aztec", 60), *c128 = a("128", 60), *ean = a("ean13", 60), *c39 = a("39", 60);
  scene("a square and a slanted label", 1100, 700, (Place[]){{qr, 160, 160, 5}, {c128, 700, 350, 2.2, 45}}, 2);
  scene("labels each its own way", 1300, 1100, (Place[]){{ean, 200, 100, 2}, {c128, 900, 300, 2, 30}, {c39, 300, 700, 2, 105}, {ean, 900, 800, 2, 135}}, 4);
  scene("a large square and small labels", 2700, 2000, (Place[]){{qr, 700, 700, 30}, {ean, 1900, 400, 2}, {aztec, 2000, 1500, 3, 10}}, 3);
  scene("a camera's picture", 4032, 3024, (Place[]){{qr, 1000, 1000, 40}, {ean, 3000, 700, 2}, {c128, 2800, 2200, 6, 20}}, 3);
  scene("light bars on dark, slanted", 1100, 500, (Place[]){{ean, 250, 250, 2.5, 30, true}, {c128, 750, 250, 2, 60, true}}, 2);
  scene("light on dark beside dark on light", 900, 400, (Place[]){{qr, 150, 200, 6}, {aztec, 420, 200, 6, 0, true}, {qr, 700, 200, 6, 0, true}}, 3);
  const Sample *matrix = a("matrix", 16), *wide = samples;
  while (wide->kind != APX_CODE_MATRIX || wide->w < 30 || wide->h > 16) wide++;
  scene("Data Matrix codes beside others", 1300, 800, (Place[]){{matrix, 120, 120, 4}, {wide, 400, 130, 4, 20}, {qr, 800, 200, 5}, {matrix, 1100, 300, 5, 200},
      {c128, 400, 550, 2, 15}, {matrix, 900, 600, 5, 45, true}, {aztec, 1150, 650, 5}}, 7);
  const Sample *stacked = a("pdf417", 20);
  scene("PDF417 beside others", 1300, 900, (Place[]){{stacked, 300, 120, 4}, {stacked, 900, 250, 4, 200}, {c128, 300, 550, 2, 15}, {matrix, 600, 450, 5}, {qr, 900, 600, 5, 20}}, 5);
  scene("a small one in a camera's picture", 4032, 3024, (Place[]){{matrix, 2500, 900, 4, 63}, {qr, 900, 1900, 20}}, 2);
  static uint8_t dark[96][29 * 29];
  static Sample made[96];
  static uint8_t text[96][32];
  for (int i = 0; i < 96; i++) {
    static uint8_t big[APX_QR_MOST * APX_QR_MOST];
    snprintf((char *)text[i], sizeof text[i], "https://example.com/%03d/%03d", i * 7 % 100, i);
    int length = (int)strlen((char *)text[i]), side = apx_qr_code(text[i], (size_t)length, 1, -1, big);
    if (side != 29) abort();
    memcpy(dark[i], big, sizeof dark[i]);
    made[i] = (Sample){.name = "qr", .kind = APX_CODE_QR, .w = side, .h = side, .want = text[i], .dark = dark[i], .length = (size_t)length};
  }
  static const struct { int across, down; double angle, scale, pitch; } SHEETS[] = {
      {3, 4, 0, 4, 44}, {4, 4, 0, 4, 44}, {4, 4, 9, 3.3, 44}, {5, 8, 0, 3, 40}, {8, 10, 0, 3, 38}, {6, 6, -33, 3, 58}};
  for (size_t k = 0; k < sizeof SHEETS / sizeof *SHEETS; k++) {
    Place p[96];
    int n = SHEETS[k].across * SHEETS[k].down;
    double c = cos(SHEETS[k].angle * M_PI / 180), d = sin(SHEETS[k].angle * M_PI / 180), gap = SHEETS[k].pitch * SHEETS[k].scale;
    int w = (int)((SHEETS[k].across * fabs(c) + SHEETS[k].down * fabs(d)) * gap) + 60, h = (int)((SHEETS[k].down * fabs(c) + SHEETS[k].across * fabs(d)) * gap) + 60;
    for (int i = 0; i < n; i++) {
      double u = (i % SHEETS[k].across - (SHEETS[k].across - 1) / 2.0) * gap, v = (i / SHEETS[k].across - (SHEETS[k].down - 1) / 2.0) * gap;
      p[i] = (Place){&made[i], w / 2.0 + u * c - v * d, h / 2.0 + u * d + v * c, SHEETS[k].scale, SHEETS[k].angle};
    }
    char name[60];
    snprintf(name, sizeof name, "%d by %d squares, turned by %.0f", SHEETS[k].across, SHEETS[k].down, SHEETS[k].angle);
    scene(name, w, h, p, n);
  }
}

static void sheets(void) {
  const ApxQuadRules rules = {0.3, 1, 0.1, 30, 0};
  for (size_t i = 0; i < sizeof WAYS / sizeof *WAYS; i++)
    for (int turn = 0; turn < 2; turn++) {
      Way way = WAYS[i];
      way.scale *= 3;
      if (way.shade) way.shade = 0.2;
      int side;
      ApxDot corner[4];
      uint8_t *g = photo(NULL, 40, 62, 1, &way, &side, corner, turn ? 60 : 200, turn ? 170 : 90);
      ApxQuad q[4];
      int n = apx_quads_find(g, side, side, &rules, q, 4);
      double best = 1e9;  // the corners may begin elsewhere when it is turned
      for (int k = 0; n && k < 4; k++) {
        ApxDot p[4];
        for (int j = 0; j < 4; j++) p[j] = q[0].corner[(j + k) % 4];
        best = fmin(best, off(p, corner));
      }
      if (n != 1 || best > 2) failed++, printf("FAIL sheet, %s: %d found, %.1f pixels off\n", way.name, n, best);
      else passed++;
      free(g);
    }
}

static void nothing(void) {  // pictures without anything
  const ApxQuadRules rules = {0, 1, 0.1, 45, 0};
  for (int i = 0; i < 24; i++) {
    int w = 200 + (int)(any() % 200), h = 200 + (int)(any() % 200);
    uint8_t *g = malloc((size_t)(w * h));
    if (!g) abort();
    double cx = w * part(), cy = h * part(), step = 3 + part() * 20;
    for (int y = 0; y < h; y++)
      for (int x = 0; x < w; x++) {
        double r = hypot(x - cx, y - cy);
        g[y * w + x] = (uint8_t)(i % 4 == 0 ? any() & 255 : i % 4 == 1 ? 127 + 120 * sin(r / step) : i % 4 == 2 ? 127 + 120 * sin(x / step) : r < 70 ? 20 : 220);
      }
    ApxCode *c = apx_codes_find(g, w, h, APX_CODE_ALL);
    if (c) failed++, printf("FAIL a code of kind %d in picture %d without any\n", c->kind, i);
    apx_codes_free(c);
    ApxQuad q[4];
    if (i % 4 && apx_quads_find(g, w, h, &rules, q, 4)) failed++, printf("FAIL a rectangle in picture %d without any\n", i);
    free(g);
  }
}

static void rubbish(int rounds) {
  static uint8_t d[APX_QR_MOST * APX_QR_MOST];
  for (int i = 0; i < rounds; i++) {
    int side = 17 + 4 * (1 + (int)(any() % (i % 50 ? 6 : 40)));
    if (i % 2) {
      uint8_t m[40];
      for (int k = 0; k < 40; k++) m[k] = (uint8_t)any();
      side = apx_qr_code(m, any() % 40, (int)(any() % 4), -1, d);
      for (int n = (int)(any() % 20); n; n--) d[any() % (unsigned)(side * side)] ^= 1;
    } else
      for (int k = 0; k < side * side; k++) d[k] = any() & 1;
    ApxCode *c = calloc(1, sizeof *c);
    if (!c) abort();
    if (apx_qr_read(d, side, c)) {
      if (!(i % 2)) failed++, printf("FAIL a message in random modules\n");
      // What was read makes the same code again.
      static uint8_t again[APX_QR_MOST * APX_QR_MOST];
      if (apx_qr_words(c->words, c->word_count, c->version, c->level, c->mask, again) != side) failed++, printf("FAIL its codewords make no code\n");
      int other = 0;
      for (int k = 0; k < side * side; k++) other += d[k] != again[k];
      if (other > 20) failed++, printf("FAIL %d modules differ in the code that its codewords make\n", other);
    }
    apx_codes_free(c);
  }
  for (int i = 0; i < rounds; i++) {  // any words may stand in a Data Matrix code; those that change what follows more often
    static const uint8_t TURNS[] = {230, 231, 232, 233, 235, 236, 238, 239, 240, 241, 254};
    int n = 1 + (int)(any() % 60);
    uint8_t *words = malloc((size_t)n);  // of that size, so that reading past its end is noticed
    ApxCode *c = calloc(1, sizeof *c);
    if (!words || !c) abort();
    for (int k = 0; k < n; k++) words[k] = any() % 4 ? (uint8_t)any() : TURNS[any() % sizeof TURNS];
    apx_matrix_message(c, words, n);
    free(words);
    apx_codes_free(c);
  }
  for (int i = 0; i < rounds; i++) {  // the same for PDF417, whose first word is their number
    static const int TURNS[] = {900, 901, 902, 913, 924, 925, 926, 927, 928};
    int n = 1 + (int)(any() % 60), *words = malloc((size_t)n * sizeof *words);
    ApxCode *c = calloc(1, sizeof *c);
    if (!words || !c) abort();
    for (int k = 0; k < n; k++) words[k] = any() % 5 ? (int)(any() % 929) : TURNS[any() % 9];
    apx_stacked_message(c, words, n);
    free(words);
    apx_codes_free(c);
  }
  for (int i = 0; i < rounds / 100; i++) {
    int w = 1 + (int)(any() % 90), h = 1 + (int)(any() % 90);
    uint8_t *g = malloc((size_t)(w * h));
    if (!g) abort();
    for (int k = 0; k < w * h; k++) g[k] = (uint8_t)(i % 2 ? any() % 2 * 255 : any());
    apx_codes_free(apx_codes_find(g, w, h, APX_CODE_ALL));
    ApxQuad q[2];
    apx_quads_find(g, w, h, &(ApxQuadRules){0, 1, 0, 90, 0}, q, 2);
    free(g);
  }
}

int main(int count, char **argument) {
  if (count < 3) return 2;
  if (atoi(argument[2])) rubbish(atoi(argument[2]));
  else load(argument[1]), scenes(), codes(), sheets(), nothing();
  printf("%d read, %d failed\n", passed, failed);
  return failed > 0;
}
