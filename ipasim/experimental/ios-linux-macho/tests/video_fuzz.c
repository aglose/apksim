// The plugin "video" by itself, for tests/video.py: what it makes of whole films, and what it does with damaged ones. The planes it is given
// end at a page that nobody may touch. What the scaler itself writes to does so in the library that build.py --guarded makes: its fast loops for arm64
// are no compiler's, and no sanitizer sees them.
#include "../frameworks/System/AVFoundation/MediaFile.h"
#include "../runtime/media_decoder.h"

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

typedef struct { uint8_t *b; size_t n; } Whole;
static int64_t from_memory(void *context, int64_t at, void *to, size_t n) {
  Whole *w = context;
  if (at < 0 || (size_t)at >= w->n) return 0;
  if (n > w->n - (size_t)at) n = w->n - (size_t)at;
  memcpy(to, w->b + at, n);
  return (int64_t)n;
}
static Whole slurp(const char *path) {
  FILE *f = fopen(path, "rb");
  if (!f) exit(3);
  fseek(f, 0, SEEK_END);
  Whole w = {NULL, (size_t)ftell(f)};
  rewind(f);
  w.b = malloc(w.n + 1);
  if (fread(w.b, 1, w.n, f) != w.n) exit(3);
  fclose(f);
  return w;
}
static uint64_t state;
static uint32_t dice(uint32_t n) {
  state ^= state << 13, state ^= state >> 7, state ^= state << 17;
  return n ? (uint32_t)(state >> 20) % n : 0;
}
static uint32_t hash(uint32_t h, const uint8_t *p, size_t n) {
  while (n--) h = (h ^ *p++) * 16777619u;
  return h;
}

// Room for one plane, up to the last byte before a page that is closed.
typedef struct { uint8_t *all, *p; size_t mapped; } Room;
static Room room(size_t n) {
  size_t page = (size_t)sysconf(_SC_PAGESIZE), size = (n + page - 1) / page * page;
  Room r = {mmap(NULL, size + page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0), NULL, size + page};
  if (r.all == MAP_FAILED || mprotect(r.all + size, page, PROT_NONE)) abort();
  r.p = r.all + size - n;
  return r;
}
static int convert(const ApxMediaDecoder *d, ApxPicture *p, uint32_t format, const int part[4], int w, int h, uint32_t *sum) {
  int two = format != 'BGRA', bytes = format == 'BGRA' ? 4 : format == 'x420' ? 2 : 1;
  size_t line = (size_t)w * (size_t)bytes, second = (size_t)((w + 1) / 2 * 2 * bytes);
  Room a = room(line * (size_t)h), b = room(two ? second * (size_t)((h + 1) / 2) : 1);
  ApxPictureTarget t = {.format = format, .x = part[0], .y = part[1], .w = part[2], .h = part[3], .width = w, .height = h, .plane = {a.p, b.p}, .row = {line, second}, .matrix = 6};
  int fine = d->convert(p, &t);
  if (fine) *sum = hash(hash(*sum, a.p, line * (size_t)h), b.p, two ? second * (size_t)((h + 1) / 2) : 0);
  munmap(a.all, a.mapped), munmap(b.all, b.mapped);
  return fine;
}
static const uint32_t formats[] = {'BGRA', '420v', '420f', 'x420'};
static int quiet, ranges, ordered, odd;
// Black and white of a film's first two pictures (tests/tools/make_films.py: the first square is black, the last one of number 1 white), at the film's
// own size, where planes may be copied, and at half of it.
static void ends(const ApxMediaDecoder *d, ApxPicture *p, const ApxPictureInfo *i) {
  static const struct { uint32_t format; int black, white, off; } want[] = {{'BGRA', 0, 255, 4}, {'420v', 16, 235, 2}, {'420f', 0, 255, 3}, {'x420', 64, 940, 8}};
  for (int f = 0; f < 4; f++)
    for (int half = 1; half <= 2; half++) {
      int w = i->width / half, h = i->height / half, bytes = want[f].format == 'BGRA' ? 4 : want[f].format == 'x420' ? 2 : 1;
      uint8_t *a = calloc(1, (size_t)w * (size_t)h * 4), *b = calloc(1, (size_t)w * (size_t)h * 4);
      ApxPictureTarget t = {.format = want[f].format, .width = w, .height = h, .plane = {a, b}, .row = {(size_t)w * 4, (size_t)w * 4}, .matrix = 6};
      int fine = d->convert(p, &t), got[2];
      for (int x = 0; x < 2; x++) {
        const uint8_t *q = a + h / 4 * w * 4 + (x ? w - 4 : 4) * bytes;
        got[x] = bytes == 2 ? (q[0] | q[1] << 8) >> 6 : q[0];
      }
      if (!fine || abs(got[0] - want[f].black) > want[f].off || (i->tag == 1 && ordered && abs(got[1] - want[f].white) > want[f].off))
        printf("wrong range: picture %lld at 1/%d in %.4s: %d and %d\n", (long long)i->tag, half, (char[]){(char)(want[f].format >> 24), (char)(want[f].format >> 16), (char)(want[f].format >> 8), (char)want[f].format}, got[0], got[1]);
      free(a), free(b);
    }
}

// At its own size but for a column and a line, so that both are odd: what is only copied has colours to the end, and nothing of what the memory had before.
static void edge(const ApxMediaDecoder *d, ApxPicture *p, const ApxPictureInfo *i) {
  int w = (i->width - 1) | 1, h = (i->height - 1) | 1;
  w -= w > i->width ? 2 : 0, h -= h > i->height ? 2 : 0;
  int part[4] = {0, 0, w, h};
  uint8_t *plane[2][2];
  size_t second = (size_t)(w + 1) / 2 * 2;
  for (int deep = 0; deep < 2; deep++) {
    size_t bytes = deep ? 2 : 1;
    plane[deep][0] = calloc((size_t)w * (size_t)h, bytes), plane[deep][1] = calloc(second * (size_t)(h + 1) / 2, bytes);
    ApxPictureTarget t = {.format = deep ? 'x420' : '420v', .w = w, .h = h, .width = w, .height = h, .plane = {plane[deep][0], plane[deep][1]}, .row = {(size_t)w * bytes, second * bytes}, .matrix = 6};
    if (!d->convert(p, &t)) printf("not converted: ");
  }
  for (int k = 0; k < 2; k++) {
    size_t n = k ? second * (size_t)((h + 1) / 2) : (size_t)w * (size_t)h, wrong = 0;
    for (size_t j = 0; j < n; j++) wrong += abs((plane[1][k][2 * j] | plane[1][k][2 * j + 1] << 8) / 256 - plane[0][k][j]) > 2;
    if (wrong) printf("wrong: picture %lld as x420 has %zu other values in plane %d\n", (long long)i->tag, wrong, k);
    free(plane[0][k]), free(plane[1][k]);
  }
  uint32_t sum = 2166136261u;
  for (int f = 0; f < 4; f++) convert(d, p, formats[f], part, w, h, &sum);
  printf("picture %lld: %dx%d, %08x\n", (long long)i->tag, w, h, sum);
}

static void take(const ApxMediaDecoder *d, ApxDecoder *x, int kind) {
  ApxPictureInfo i;
  ApxPicture *p;
  ApxSound s;
  while (kind == 'soun' && d->sound(x, &s)) {
    float loud = 0;
    for (int j = 0; j < s.frames * s.channels; j++) loud += s.samples[j] * s.samples[j];
    if (!quiet) printf("sound %lld: %d frames of %d at %d, loud %.0f\n", (long long)s.tag, s.frames, s.channels, s.rate, loud);
  }
  while (kind == 'vide' && (p = d->picture(x, &i))) {
    if (i.width < 1 || i.height < 1 || (int64_t)i.width * i.height > 4096 * 2304) abort();
    if (ranges && i.tag < 2) ends(d, p, &i);
    if (odd) edge(d, p, &i);
    if (ranges || odd) {
      d->drop(p);
      continue;
    }
    int whole[4] = {0}, some[4] = {(int)dice((uint32_t)i.width), (int)dice((uint32_t)i.height), 0, 0};
    some[2] = 1 + (int)dice((uint32_t)(i.width - some[0])), some[3] = 1 + (int)dice((uint32_t)(i.height - some[1]));
    uint32_t sum = 2166136261u;
    if (quiet) convert(d, p, formats[dice(4)], dice(2) ? some : whole, 1 + (int)dice(200), 1 + (int)dice(200), &sum);
    else {
      uint32_t plain = sum;
      convert(d, p, i.full == 1 ? '420f' : '420v', whole, i.width, i.height, &plain);  // only put together otherwise
      for (int f = 0; f < 4; f++)
        if (!convert(d, p, formats[f], whole, i.width, i.height, &sum) || !convert(d, p, formats[f], (int[]){3, 5, i.width - 7, i.height - 9}, 33, 17, &sum)) printf("not converted: ");
      printf("picture %lld: %dx%d, %d bits, full %d, matrix %d, %08x, %08x\n", (long long)i.tag, i.width, i.height, i.bits, i.full, i.matrix, plain, sum);
    }
    d->drop(p);
  }
}
static void play(const ApxMediaDecoder *d, Whole *w, int damage) {
  ApxMedia *m;
  if (ApxMediaOpen(from_memory, w, (int64_t)w->n, &m)) return;
  for (int i = 0; i < m->count; i++) {
    const ApxMediaTrack *t = m->tracks + i;
    ApxSamples *s;
    if ((t->kind != 'vide' && t->kind != 'soun') || ApxMediaSamples(from_memory, w, (int64_t)w->n, m, i, &s)) continue;
    size_t size = t->configSize;
    const uint8_t *from = t->kind == 'soun' ? ApxMediaDecoderConfig(t->config, t->configSize, &size) : t->config;
    uint8_t *config = malloc(size + 1);
    if (from) memcpy(config, from, size);
    if (damage && size && dice(3) == 0)
      for (uint32_t k = dice(4); k; k--) config[dice((uint32_t)size)] ^= (uint8_t)(1 << dice(8));
    uint32_t codec = t->codec == 'mp4a' && (t->object == 0x6b || t->object == 0x69) ? '.mp3' : t->codec;  // as Film.m
    ApxDecoderSetup setup = {.codec = codec, .config = from && !(damage && dice(20) == 0) ? config : NULL, .configSize = size, .reorder = damage ? (int)dice(20) - 1 : s->reorder, .rate = 44100, .channels = 2};
    ApxDecoder *x = d->can(codec) ? d->open(&setup) : NULL;
    free(config);
    ordered = !s->reorder;  // else what is decoded second is not number 1
    for (uint32_t k = 0; x && k < s->count; k++) {
      const ApxSample *one = s->sample + (damage && dice(10) == 0 ? dice(s->count) : k);
      uint8_t *b = malloc(one->size + 1);
      from_memory(w, one->at, b, one->size);
      size_t n = one->size;
      if (damage && n && dice(4) == 0)
        for (uint32_t j = 1 + dice(6); j; j--) b[dice((uint32_t)n)] = dice(3) ? (uint8_t)dice(256) : (uint8_t)(dice(2) ? 255 : 0);
      if (damage && dice(20) == 0) n = dice((uint32_t)n + 1);
      if (n) d->send(x, b, n, k, damage && dice(5) == 0);
      free(b);
      if (!damage || dice(3)) take(d, x, (int)t->kind);
      if (damage && dice(30) == 0) d->reset(x);
      if (damage && dice(60) == 0) d->send(x, NULL, 0, 0, 0);  // and more behind the end
    }
    if (x) {
      d->send(x, NULL, 0, 0, 0);
      take(d, x, (int)t->kind);
      d->close(x);
    }
    ApxMediaSamplesClose(s);
  }
  ApxMediaClose(m);
}

int main(int argc, char **argv) {
  if (argc < 4) return 2;
  void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  ApxMediaDecoderEntry entry = lib ? (ApxMediaDecoderEntry)dlsym(lib, APX_MEDIA_DECODER_ENTRY) : NULL;
  if (!entry) return fprintf(stderr, "%s\n", dlerror()), 3;
  if (entry(APX_MEDIA_DECODER_VERSION + 1)) return 4;  // it must not claim another version
  const ApxMediaDecoder *d = entry(APX_MEDIA_DECODER_VERSION);
  if (!strcmp(argv[2], "about")) {
    printf("%s; %d%d%d%d%d\n", d->about, d->can('avc1'), d->can('hvc1'), d->can('vp09'), d->can('mp4a'), d->can('.mp3'));
    return 0;
  }
  if (!strcmp(argv[2], "play") || !strcmp(argv[2], "range") || !strcmp(argv[2], "odd")) {
    ranges = argv[2][0] == 'r', odd = argv[2][0] == 'o';
    Whole w = slurp(argv[3]);
    play(d, &w, 0);
    free(w.b);
    return 0;
  }
  // fuzz SEED COUNT FILE...
  uint32_t seed = (uint32_t)atoi(argv[3]), count = (uint32_t)atoi(argv[4]);
  quiet = 1;
  for (int f = 5; f < argc; f++) {
    Whole w = slurp(argv[f]);
    for (uint32_t i = 0; i < count; i++) {
      state = ((uint64_t)seed << 40 ^ (uint64_t)f << 32 ^ i) * 0x9e3779b97f4a7c15u | 1;
      play(d, &w, 1);
    }
    free(w.b);
  }
  char line[200];
  long kb = 0;
  FILE *p = fopen("/proc/self/status", "r");
  while (p && fgets(line, sizeof line, p)) sscanf(line, "VmHWM: %ld", &kb);
  if (p) fclose(p);
  printf("%ld\n", kb / 1024);
  return 0;
}
