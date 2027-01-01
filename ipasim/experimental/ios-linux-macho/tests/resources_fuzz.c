// Driver for tests/resources.py: runs the catalog and nib parsers of frameworks/UIKit/resources, and the GIF and PNG
// decoders of frameworks/ImageIO, on a file.
//   car FILE                                     every asset for a few devices: one line each
//   pixels FILE NAME SCALE IDIOM DARK OUT        writes BGRA bytes and prints the asset
//   data FILE NAME OUT
//   nib FILE                                     objects, keys and values
//   film FILE                                    tracks, texts and length of an MPEG-4 or QuickTime file, or a sound's texts
//   stream FILE                                  a playlist of HTTP Live Streaming, or one of its transport streams
//   music FILE                                   a MIDI file's events, or a sound bank's instruments and how loud they are
//   filmcost FILE                                reads it as `film` does: peak MB, ms of CPU, tracks, texts
//   picture FILE FRAMES OUT                      a GIF or PNG, animated or not: writes BGRA bytes and prints its frames
//   rewrite FILE gif|png OUT                     reads and writes again
//   cost FILE FRAMES                             reads it and draws the first frames and the last: peak MB, ms of CPU,
//                                                those of the reading, frames, how often the last one had to be asked
//                                                for, 0 when there is nothing to see of it
//   noroom FILE                                  draws all frames and writes them, with the first allocation failing,
//                                                the second, ... : how many there are
//   flat SEED COUNT                              writes TIFF and BMP files, reads them again, and damages them
//   codes SEED COUNT                             draws barcodes of random texts and random codewords
//   fuzz SEED COUNT FILE...                      damages the files in memory and parses them
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>
#include <zlib.h>

#include "../frameworks/CoreImage/Barcodes.h"
#include "../frameworks/ImageIO/Flat.h"
#include "../frameworks/ImageIO/Gif.h"
#include "../frameworks/System/AVFAudio/MidiFile.h"
#include "../frameworks/System/AVFAudio/Synth.h"
#include "../frameworks/System/AVFoundation/MediaFile.h"
#include "../frameworks/System/AVFoundation/Playlist.h"
#include "../frameworks/UIKit/resources/ApxCar.h"
#include "../frameworks/UIKit/resources/ApxNib.h"

// Linked with --wrap: the allocation with this number gets no memory. Volatile, as compilers know malloc and that it
// changes no variable of ours.
static volatile size_t allocations, fails;
void *__real_malloc(size_t n), *__real_calloc(size_t n, size_t size), *__real_realloc(void *p, size_t n);
void *__wrap_malloc(size_t n) { return ++allocations == fails ? NULL : __real_malloc(n); }
void *__wrap_calloc(size_t n, size_t size) { return ++allocations == fails ? NULL : __real_calloc(n, size); }
void *__wrap_realloc(void *p, size_t n) { return ++allocations == fails ? NULL : __real_realloc(p, n); }
// zlib's own are in a library, where --wrap does not see them.
static void *give(void *context, uInt n, uInt size) { return (void)context, calloc(n, size); }
static void take(void *context, void *p) { (void)context, free(p); }
int __real_inflateInit2_(z_streamp z, int bits, const char *version, int size);
int __wrap_inflateInit2_(z_streamp z, int bits, const char *version, int size) {
  z->zalloc = give, z->zfree = take;
  return __real_inflateInit2_(z, bits, version, size);
}

static uint8_t *slurp(const char *path, size_t *n) {
  FILE *f = fopen(path, "rb");
  if (!f) {
    perror(path);
    exit(2);
  }
  fseek(f, 0, SEEK_END);
  *n = (size_t)ftell(f);
  rewind(f);
  uint8_t *b = malloc(*n + 1);
  if (fread(b, 1, *n, f) != *n) exit(2);
  fclose(f);
  return b;
}

static uint32_t hash(const uint8_t *p, size_t n) {
  uint32_t h = 2166136261u;
  while (n--) h = (h ^ *p++) * 16777619u;
  return h;
}

static int quiet;

static void show(ApxCar *c, const char *name, const ApxCarTraits *t, ApxCarWant want) {
  ApxCarAsset a;
  if (!apx_car_find(c, name, want, t, &a)) return;
  char what[256] = "";
  uint32_t h = 0;
  if (a.kind == APX_CAR_BITMAP) {
    const char *why = NULL;
    uint8_t *p = apx_car_pixels(c, &a, &why);
    if (p) h = hash(p, 4 * (size_t)a.width * (size_t)a.height);
    snprintf(what, sizeof what, "%s", p ? "ok" : why);
    free(p);
  } else if (a.kind == APX_CAR_COLOR) {
    ApxCarColor k;
    if (apx_car_color(c, &a, &k)) {
      snprintf(what, sizeof what, "space %d: %.3f %.3f %.3f %.3f %s", k.space, k.components[0], k.components[1],
               k.components[2], k.components[3], k.system_name);
    }
  } else {
    size_t n;
    void *owned;
    const uint8_t *p = apx_car_data(c, &a, &n, &owned);
    if (p) h = hash(p, n);
    snprintf(what, sizeof what, p ? "%zu bytes" : "damaged", n);
    free(owned);
  }
  if (quiet) return;
  printf(
      "%s @%d idiom %d dark %d: kind %d %dx%d scale %d %s mode %d caps %g %g %g %g tile %d align %g %g %g %g %s | %08x "
      "%s\n",
      name, t->scale, t->idiom, t->dark, a.kind, a.width, a.height, a.scale, a.format, a.rendering_mode, a.cap_top,
      a.cap_left, a.cap_bottom, a.cap_right, a.resizable ? a.tile : -1, a.align_top, a.align_left, a.align_bottom,
      a.align_right, a.file, h, what);
}

static int car(const uint8_t *b, size_t n, int limit) {
  ApxCar *c = apx_car_open(b, n);
  if (!c) {
    if (!quiet) puts("not a catalog");
    return 1;
  }
  size_t count = apx_car_name_count(c);
  for (size_t i = 0; i < count && (int)i < limit; i++) {
    char name[256];
    if (apx_car_name(c, i, name, sizeof name) >= sizeof name) continue;
    for (int v = 0; v < (quiet ? 1 : 4); v++) {
      ApxCarTraits t = {.scale = v == 0 ? 3 : v == 1 ? 2 : v == 2 ? 1 : 3, .idiom = v == 1 ? 2 : 1, .dark = v == 3};
      for (int want = 0; want < 3; want++) show(c, name, &t, (ApxCarWant)want);
    }
  }
  apx_car_close(c);
  return 0;
}

static int nib(const uint8_t *b, size_t n) {
  ApxNib *x = apx_nib_open(b, n);
  if (!x) {
    if (!quiet) puts("not a nib");
    return 1;
  }
  for (uint32_t i = 0; i < apx_nib_object_count(x); i++) {
    uint32_t first, count;
    const char *name = apx_nib_object(x, i, &first, &count);
    if (!quiet) printf("#%u %s\n", i, name);
    for (uint32_t k = first; k < first + count; k++) {
      ApxNibValue v;
      if (!apx_nib_value(x, k, &v)) continue;
      uint32_t h = v.type == APX_NIB_DATA ? hash(v.data, v.size) : 0;
      const char *key = apx_nib_key(x, v.key);
      if (quiet) continue;
      printf("  %s %d ", key, v.type);
      if (v.type == APX_NIB_DATA) printf("%zu %08x\n", v.size, h);
      else if (v.type == APX_NIB_OBJECT) printf("#%u\n", v.object);
      else if (v.type == APX_NIB_FLOAT || v.type == APX_NIB_DOUBLE) printf("%g\n", v.real);
      else printf("%lld\n", (long long)v.integer);
    }
  }
  apx_nib_close(x);
  return 0;
}

// ---- Films ----
typedef struct { const uint8_t *b; size_t n; } Whole;
static int64_t from_memory(void *context, int64_t at, void *to, size_t n) {
  Whole *w = context;
  if (at < 0 || (size_t)at >= w->n) return 0;
  if (n > w->n - (size_t)at) n = w->n - (size_t)at;
  memcpy(to, w->b + at, n);
  return (int64_t)n;
}
static const char *code(uint32_t c) {
  static char all[4][5];
  static int turn;
  char *s = all[turn = (turn + 1) % 4];
  for (int i = 0; i < 4; i++) s[i] = (char)(c >> (24 - i * 8) & 255), s[i] = s[i] >= 32 && s[i] < 127 ? s[i] : '?';
  return c ? s : "-";
}
static bool is_sound(const uint8_t *b, size_t n) { return n >= 4 && (!memcmp(b, "ID3", 3) || !memcmp(b, "fLaC", 4)); }
// The samples of every track: all in the file, and each of them shown once, in order.
static void samples(Whole *w, const ApxMedia *m) {
  for (int i = 0; i < m->count; i++) {
    ApxSamples *s;
    if (ApxMediaSamples(from_memory, w, (int64_t)w->n, m, i, &s)) {
      if (!quiet) printf("track %u: none\n", m->tracks[i].id);
      continue;
    }
    uint8_t *seen = calloc(1, s->count);
    int64_t last = INT64_MIN;
    int keys = 0;
    for (uint32_t j = 0; j < s->count; j++) {
      const ApxSample *x = s->sample + j, *y = s->sample + s->shown[j];
      if (x->at < 0 || x->at + x->size > (int64_t)w->n || !x->count) abort();
      if (s->shown[j] >= s->count || seen[s->shown[j]]++ || ApxSampleShown(y) < last) abort();
      last = ApxSampleShown(y);
      keys += x->key;
    }
    if (!quiet) printf("track %u: %u samples, %d keys, reorder %d, from %lld\n", m->tracks[i].id, s->count, keys, s->reorder, (long long)m->tracks[i].from);
    free(seen);
    ApxMediaSamplesClose(s);
  }
}
static int samples_of(const uint8_t *b, size_t n) {
  Whole w = {b, n};
  ApxMedia *m;
  if (ApxMediaOpen(from_memory, &w, (int64_t)n, &m)) return 1;
  samples(&w, m);
  ApxMediaClose(m);
  return 0;
}
static int film(const uint8_t *b, size_t n) {
  Whole w = {b, n};
  ApxMedia *m;
  int wrong = is_sound(b, n) ? ApxMediaTags(b, n, &m) : ApxMediaOpen(from_memory, &w, (int64_t)n, &m);
  if (wrong) return quiet ? 1 : (printf("no film: %d\n", wrong), 1);
  volatile uint32_t sum = 0;  // reads all bytes that it points to
  for (int i = 0; i < m->count; i++) {
    ApxMediaTrack *t = m->tracks + i;
    if (t->config) sum ^= hash(t->config, t->configSize);
    if (quiet) continue;
    printf("%s %s%s id %u %d/%u start %g for %g samples %llu of %llu bytes, least %u", code(t->kind), code(t->codec), t->encrypted ? " locked" : "", t->id,
           (int)t->ticks, t->timescale, t->start, t->seconds, (unsigned long long)t->samples, (unsigned long long)t->bytes, t->shortest);
    if (t->kind == 'vide') printf(" %gx%g coded %dx%d turn %g %g %g %g %g %g%s", t->width, t->height, t->codedWidth, t->codedHeight, t->matrix[0], t->matrix[1], t->matrix[2], t->matrix[3], t->matrix[4], t->matrix[5], t->reorders ? " reorders" : "");
    if (t->kind == 'soun') printf(" %g Hz %d channels %d bits%s%s object %x", t->rate, t->channels, t->bits, t->isFloat ? " float" : "", t->bigEndian ? " big" : "", t->object);
    printf(" %s %zu%s%s%s\n", code(t->configKind), t->configSize, *t->language ? " in " : "", t->language, t->enabled ? "" : " off");
  }
  for (int i = 0; i < m->texts; i++) {
    sum ^= hash(m->text[i].bytes, m->text[i].size);
    if (!quiet) printf("text %s %s type %u %.*s\n", code(m->text[i].key & 0x7fffffff), m->text[i].name ? m->text[i].name : "", m->text[i].type, m->text[i].type == 1 ? (int)m->text[i].size : 0, (const char *)m->text[i].bytes);
  }
  if (quiet) samples(&w, m);
  if (!quiet) printf("%g s%s\n", (double)m->ticks / m->timescale, m->fragmented ? " in pieces" : "");
  ApxMediaClose(m);
  return 0;
}

static uint64_t state;
static uint32_t rnd(void) {
  state = state * 6364136223846793005ull + 1442695040888963407ull;
  return (uint32_t)(state >> 33);
}

// ---- Pictures ----

static bool is_png(const uint8_t *b, size_t n) { return n >= 4 && !memcmp(b, "\x89PNG", 4); }
static bool is_stream(const uint8_t *b, size_t n) { return (n >= 7 && !memcmp(b, "#EXTM3U", 7)) || ApxIsTransport(b, n); }
static void use(const char *s) {  // every byte of it is looked at
  if (s && strlen(s) == (size_t)-1) abort();
}
static int stream(const uint8_t *b, size_t n, bool text) {
  if (text) {
    ApxPlaylist *p;
    if (ApxPlaylistRead((const char *)b, n, &p)) return quiet ? 1 : (puts("no playlist"), 1);
    if (!quiet)
      printf("%s %d segments %g s, %d maps, %d keys, %d renditions%s%s%s target %g begin %g\n", p->master ? "master" : "media", p->segmentCount, p->seconds, p->mapCount, p->keyCount,
             p->choiceCount, p->ended ? " ended" : "", p->event ? " event" : "", p->independent ? " independent" : "", p->target, p->begin);
    for (int i = 0; i < p->variantCount; i++) {
      ApxVariant *v = p->variants + i;
      if (!v->uri) abort();
      use(v->uri), use(v->codecs), use(v->audio), use(v->subtitles);
      if (!quiet) printf("  %s %g/%g %dx%d %g %s\n", v->uri, v->peak, v->average, v->width, v->height, v->rate, v->codecs ? v->codecs : "-");
    }
    for (int i = 0; i < p->choiceCount; i++) {
      ApxMediaChoice *c = p->choices + i;
      use(c->uri), use(c->group), use(c->name), use(c->language), use(c->characteristics);
      if (!quiet) printf("  %s of %s: %s %s%s\n", c->name ? c->name : "-", c->group ? c->group : "-", c->language ? c->language : "-", c->uri ? c->uri : "inside", c->preferred ? " first" : "");
    }
    for (int i = 0; i < p->nameCount; i++) use(p->names[i].name), use(p->names[i].value);
    for (int i = 0; i < p->segmentCount; i++) {
      ApxSegment *s = p->segments + i;
      if (s->map >= p->mapCount || s->key >= p->keyCount || s->map < -1 || s->key < -1 || !(s->seconds >= 0) || s->place.at < 0 || s->place.length < 0) abort();
      use(s->place.uri);
      if (s->map >= 0) use(p->maps[s->map].place.uri);
      if (s->map >= 0 && (p->maps[s->map].key < -1 || p->maps[s->map].key >= p->keyCount)) abort();
      if (s->key >= 0) use(p->keys[s->key].uri);
      if (quiet) continue;
      printf("  %lld turn %lld %s %lld+%lld at %g for %g map %d", (long long)s->number, (long long)s->turn, s->place.uri, (long long)s->place.at, (long long)s->place.length, s->start, s->seconds, s->map);
      if (s->map >= 0 && p->maps[s->map].key >= 0) printf(" locked by %s", p->keys[p->maps[s->map].key].uri);
      if (s->key >= 0) printf(" key %d %s iv %d %02x..%02x", p->keys[s->key].method, p->keys[s->key].uri, p->keys[s->key].hasIV, p->keys[s->key].iv[0], p->keys[s->key].iv[15]);
      puts(s->missing ? " missing" : "");
    }
    for (int i = 0; i < p->segmentCount; i++) if (!quiet && !isnan(p->segments[i].date)) printf("  %lld is of %.3f\n", (long long)p->segments[i].number, p->segments[i].date);
    for (int i = 0; i < p->rangeCount; i++) {
      ApxDateRange *r = p->ranges + i;
      if (r->first < 0 || r->count < 0 || r->first + r->count > p->attributeCount) abort();
      use(r->id), use(r->label);
      if (!quiet) printf("  dates %s of %s: %.3f..%.3f planned %g%s", r->id, r->label ? r->label : "-", r->from, r->until, r->planned, r->onNext ? " until the next" : "");
      for (int k = 0; k < r->count; k++) {
        ApxPlaylistAttribute *a = p->attributes + r->first + k;
        use(a->name), use(a->value);
        if (!quiet && !strncmp(a->name, "X-", 2)) printf(" %s=%s%s", a->name, a->value, a->quoted ? " text" : "");
      }
      if (!quiet) puts("");
    }
    ApxPlaylistFree(p);
    return 0;
  }
  ApxTransport *t;
  if (ApxTransportRead(b, n, &t)) return quiet ? 1 : (puts("no stream"), 1);
  for (int i = 0; i < t->count && !quiet; i++) {
    ApxTransportStream *s = t->stream + i;
    char code[5] = {(char)(s->codec >> 24), (char)(s->codec >> 16), (char)(s->codec >> 8), (char)s->codec, 0};
    printf("%s type %x pid %d%s: %u packets from %lld, %dx%d, %d Hz %d channels\n", s->codec ? code : "?", (unsigned)s->type, s->pid, s->encrypted ? " locked" : "", s->packets, (long long)s->first,
           s->width, s->height, s->rate, s->channels);
  }
  int keys = 0;
  uint64_t sum = 0;
  size_t behind = 0;
  for (uint32_t i = 0; i < t->unitCount; i++) {
    ApxTransportUnit *u = t->units + i;
    if (u->at != behind || u->size > t->size - u->at) abort();
    behind = u->at + u->size;
    keys += u->key;
    for (size_t k = 0; k < u->size; k++) sum = sum * 31 + t->bytes[u->at + k];
  }
  size_t said = 0;
  for (uint32_t i = 0; i < t->noteCount; i++) {
    ApxTransportUnit *u = t->notes + i;
    if (u->at != said || u->size > t->notedSize - u->at) abort();
    said += u->size;
    for (size_t k = 0; k < u->size; k++) sum = sum * 31 + t->noted[u->at + k];
    if (!quiet) printf("note at %lld: %zu bytes\n", (long long)u->shown, u->size);
  }
  if (said != t->notedSize || t->notedSize > n) abort();
  if (t->size > n || behind != t->size || (t->unitCount && t->picture < 0)) abort();
  if (!quiet) printf("%u pictures, %d keys, %zu bytes, %d\n", t->unitCount, keys, t->size, (int)(sum % 1000));
  ApxTransportFree(t);
  return 0;
}
static bool is_film(const uint8_t *b, size_t n) { return n >= 8 && (!memcmp(b + 4, "ftyp", 4) || !memcmp(b + 4, "moov", 4)); }
static bool is_picture(const uint8_t *b, size_t n) { return is_png(b, n) || (n >= 4 && (!memcmp(b, "GIF8", 4) || !memcmp(b, "RIFF", 4))); }
// In the runner this is libwebp (runtime/webp.c): here every picture is one that depends on all of its bytes.
int apx_webp_read(const uint8_t *bytes, size_t len, int width, int height, uint8_t *bgra) {
  uint32_t v = 1;
  for (size_t i = 0; i < len; i++) v = v * 31 + bytes[i];
  for (size_t i = 0; i < (size_t)width * (size_t)height * 4; i++) bgra[i] = (uint8_t)(v >> i % 23);
  return 1;
}

static void wrong(const char *what, int i) {
  fprintf(stderr, "Sanitizer of our own: frame %d %s\n", i, what);
  abort();
}

// Frame i of a movie, malloc'ed; NULL when there is nothing to see. Also what the encoders ask for. With the small
// APX_REPLAY of tests/resources.py it often has to be asked for more than once.
static uint32_t *drawn(void *movie, int i) {
  ApxMovie *m = movie;
  size_t area = (size_t)m->width * (size_t)m->height;
  uint32_t *pixels = area <= APX_PICTURE_AREA ? malloc(area * 4) : NULL;
  for (int asked = 1; pixels; asked++) {
    if (ApxMovieDraw(m, i, pixels)) return pixels;
    if (!m->costly) break;
    if (asked > i) wrong("gets no nearer", i);
  }
  free(pixels);
  return NULL;
}

// Every pixel is read, so that one that was never written is noticed here. Returns whether none of them is clear.
static bool look(const uint32_t *pixels, size_t area, int i) {
  bool opaque = true;
  for (size_t k = 0; k < area; k++) {
    uint32_t c = pixels[k], a = c >> 24;
    if ((c >> 16 & 255) > a || (c >> 8 & 255) > a || (c & 255) > a) wrong("has more colour than alpha", i);
    opaque = opaque && a == 255;
  }
  return opaque;
}

static int by_value(const void *a, const void *b) {
  uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
  return x < y ? -1 : x > y;
}

static uint8_t *written(ApxMovie *m, bool png, size_t *n) {
  double *delays = malloc((size_t)m->count * sizeof *delays);
  for (int i = 0; i < m->count; i++) delays[i] = m->frames[i].delay;
  ApxFilm film = {m->width, m->height, m->count, m->loops, delays, drawn, m};
  uint8_t *file = png ? ApxPngEncode(&film, n) : ApxGifEncode(&film, n);
  free(delays);
  return file;
}

// Written and read again a picture is the same: as a PNG always, as a GIF when it is opaque or clear, with at most 255
// colours.
static void again(ApxMovie *m, uint32_t *const *want, bool png) {
  size_t area = (size_t)m->width * (size_t)m->height, n;
  uint8_t *file = written(m, png, &n);
  if (!file) wrong("was not written", m->count);
  ApxMovie *back = ApxMovieRead(file, n);
  if (!back || back->width != m->width || back->height != m->height || back->count != m->count)
    wrong("is the last one, and not in the file that was written", m->count);
  uint32_t *sorted = malloc(area * 4);
  for (int i = 0; i < m->count; i++) {
    uint32_t *got = drawn(back, i);
    bool same = got && !memcmp(want[i], got, area * 4), exact = true;
    size_t colours = 0;
    memcpy(sorted, want[i], area * 4);
    qsort(sorted, area, 4, by_value);
    for (size_t k = 0; k < area; k++) {
      if (sorted[k] >> 24 != 255 && sorted[k]) exact = false;
      colours += sorted[k] && (!k || sorted[k] != sorted[k - 1]);
    }
    if (!same && (png || (exact && colours <= 255)))
      wrong(png ? "is another picture after it was written as PNG" : "is another picture after it was written as GIF",
            i);
    free(got);
  }
  free(sorted), free(file);
  ApxMovieFree(back);
}

// The same frame, whichever were drawn before it, and also when the first part of the file was read before the rest of
// it came.
static void any_order(const uint8_t *b, size_t n, uint32_t *const *want, int frames) {
  size_t some = rnd() % (n + 1);
  uint8_t *part = malloc(some ? some : 1);
  memcpy(part, b, some);
  ApxMovie *before = rnd() % 2 ? ApxMovieRead(part, some) : NULL, *m = ApxMovieRead(b, n);
  size_t area = (size_t)m->width * (size_t)m->height;
  if (before) {
    for (int k = rnd() % 3; k >= 0; k--) free(drawn(before, (int)(rnd() % (uint32_t)before->count)));
    ApxMovieGoOn(m, before);
    ApxMovieFree(before);
  }
  free(part);
  for (int k = 0; k < 6; k++) {
    int i = (int)(rnd() % (uint32_t)frames);
    uint32_t *got = drawn(m, i);
    if (!got != !want[i] || (got && memcmp(got, want[i], area * 4)))
      wrong("is another picture when it is drawn after others", i);
    free(got);
  }
  ApxMovieFree(m);
}

static int picture(const uint8_t *b, size_t n, int frames, const char *out) {
  ApxMovie *m = ApxMovieRead(b, n);
  if (!m) {
    if (!quiet) puts("no picture");
    return 1;
  }
  if (frames > m->count) frames = m->count;
  size_t area = (size_t)m->width * (size_t)m->height;
  bool small = area * (size_t)frames < 40000, all = true;
  uint32_t **pixels = calloc((size_t)frames, sizeof *pixels);
  char flags[41] = "", full[41] = "";
  FILE *f = out ? fopen(out, "wb") : NULL;
  for (int i = 0; i < frames; i++) {
    if (!(m->frames[i].delay >= 0 && m->frames[i].delay <= 65535)) wrong("has no real delay", i);
    pixels[i] = drawn(m, i);
    bool opaque = pixels[i] && look(pixels[i], area, i);
    if (i < 40) flags[i] = m->frames[i].opaque ? '1' : '0', full[i] = opaque ? '1' : '0';
    if (f && pixels[i]) fwrite(pixels[i], 4, area, f);
    all = all && pixels[i];
    if (!small) free(pixels[i]), pixels[i] = NULL;
  }
  if (f) fclose(f);
  if (!quiet) {
    printf("%dx%d %sloops %d frames %d:", m->width, m->height, m->animated ? "animated " : "", m->loops, m->count);
    for (int i = 0; i < frames && i < 40; i++) printf(" %g", m->frames[i].delay);
    printf(" | opaque %s, says %s%s%s\n", full, flags, m->frames[m->count - 1].whole ? "" : ", not whole",
           all ? "" : ", not all drawn");
  } else if (small) {
    if (frames == m->count && all && rnd() % 4 == 0) again(m, pixels, rnd() % 2);
    any_order(b, n, pixels, frames);
  }
  for (int i = 0; i < frames; i++) free(pixels[i]);
  free(pixels);
  ApxMovieFree(m);
  return all ? 0 : 1;
}

static long peak(void) {  // KB; ru_maxrss would be the parent's when that is larger
  long kb = 0;
  char line[256];
  FILE *f = fopen("/proc/self/status", "r");
  while (f && fgets(line, sizeof line, f)) sscanf(line, "VmHWM: %ld", &kb);
  if (f) fclose(f);
  return kb;
}
static int filmcost(const uint8_t *b, size_t n) {
  struct rlimit room = {6ul << 30, 6ul << 30}, time = {60, 60};
  setrlimit(RLIMIT_AS, &room), setrlimit(RLIMIT_CPU, &time);
  Whole w = {b, n};
  ApxMedia *m;
  clock_t start = clock();
  if (ApxMediaOpen(from_memory, &w, (int64_t)n, &m)) return 1;
  long ms = (long)((clock() - start) * 1000 / CLOCKS_PER_SEC);
  printf("%ld %ld %d %d\n", peak() / 1024, ms, m->count, m->texts);
  ApxMediaClose(m);
  return 0;
}

// What an app costs that reads the file, plays the first frames and goes to the last one.
static int cost(const uint8_t *b, size_t n, int frames) {
  struct rlimit room = {6ul << 30, 6ul << 30}, time = {60, 60};
  setrlimit(RLIMIT_AS, &room), setrlimit(RLIMIT_CPU, &time);
  clock_t start = clock();
  ApxMovie *m = ApxMovieRead(b, n);
  long read = (long)((clock() - start) * 1000 / CLOCKS_PER_SEC);
  for (int i = 0; m && i < frames && i < m->count - 1; i++) free(drawn(m, i));
  size_t area = m ? (size_t)m->width * (size_t)m->height : 0;
  uint32_t *last = area <= APX_PICTURE_AREA ? malloc(area * 4) : NULL;
  bool there = m && last && ApxMovieDraw(m, m->count - 1, last);
  long ms = (long)((clock() - start) * 1000 / CLOCKS_PER_SEC);
  long kb = peak();
  int asked = 1;
  while (!there && m && m->costly) there = ApxMovieDraw(m, m->count - 1, last), asked++;
  printf("%ld %ld %ld %d %d\n", kb / 1024, ms, read, m ? m->count : 0, there ? asked : 0);
  free(last);
  ApxMovieFree(m);
  return 0;
}

static int noroom(const uint8_t *b, size_t n) {
  ApxMovie *whole = ApxMovieRead(b, n);
  int frames = whole->count;
  size_t area = (size_t)whole->width * (size_t)whole->height;
  uint32_t **want = calloc((size_t)frames, sizeof *want);
  for (int i = 0; i < frames; i++) want[i] = drawn(whole, i);
  ApxMovieFree(whole);
  for (fails = 1;; fails++) {
    allocations = 0;
    ApxMovie *m = ApxMovieRead(b, n);
    // From the last one back, each of which needs those before it, and then one after the other. One that there was no
    // memory for is left out, and those after it look as they always do.
    for (int k = 0; m && k < m->count * 2; k++) {
      int i = k < m->count ? m->count - 1 - k : k - m->count;
      size_t before = allocations;
      uint32_t *got = drawn(m, i);
      if (!got && (fails <= before || fails > allocations)) wrong("is not there, and no memory was missing", i);
      if (got && memcmp(got, want[i], area * 4)) wrong("is another picture when there was no memory for a while", i);
      free(got);
    }
    for (int png = 0; m && png < 2; png++) {
      double delays[64] = {0};
      ApxFilm film = {m->width, m->height, m->count < 64 ? m->count : 64, m->loops, delays, drawn, m};
      size_t size = 1;
      uint8_t *file = png ? ApxPngEncode(&film, &size) : ApxGifEncode(&film, &size);
      if (!file != !size) wrong("is the last one, and the size of the file is not that of the file", m->count);
      free(file);
    }
    ApxMovieFree(m);
    if (allocations < fails) break;
  }
  for (int i = 0; i < frames; i++) free(want[i]);
  free(want);
  return printf("%zu\n", allocations), 0;
}

// Leaves out, repeats and moves chunks of a PNG, which random bytes hardly ever do. Returns a new file of *size bytes.
static uint8_t *reordered(const uint8_t *b, size_t *size) {
  size_t at[64], length[64], n = 0, count = 0, total = 8;
  for (size_t p = 8; p + 12 <= *size && n < 32; n++) {
    size_t body = (size_t)b[p] << 24 | (size_t)b[p + 1] << 16 | (size_t)b[p + 2] << 8 | b[p + 3];
    if (body > *size - p - 12) break;
    at[n] = p, length[n] = body + 12, p += body + 12;
  }
  uint32_t order[64];
  for (uint32_t i = 0; i < n; i++) order[count++] = i;
  for (uint32_t k = rnd() % 3 + 1; k && count > 1; k--) {
    size_t from = 1 + rnd() % (count - 1),
           to = 1 + rnd() % (count - 1);  // the header stays: without it nothing is read
    uint32_t one = order[from];
    switch (rnd() % 3) {
      case 0: memmove(order + from, order + from + 1, (--count - from) * sizeof *order); break;
      case 1:
        if (count == 64) break;
        memmove(order + to + 1, order + to, (count++ - to) * sizeof *order);
        order[to] = one;
        break;
      default: order[from] = order[to], order[to] = one;
    }
  }
  for (size_t i = 0; i < count; i++) total += length[order[i]];
  uint8_t *out = malloc(total), *to = out + 8;
  memcpy(out, b, 8);
  for (size_t i = 0; i < count; i++) memcpy(to, b + at[order[i]], length[order[i]]), to += length[order[i]];
  *size = total;
  return out;
}

// A picture of at most 1023 x 1023: what the largest cost is for "cost", and there would be one in every tenth file.
static void keep_small(uint8_t *b, size_t n) {
  size_t at = is_png(b, n) ? ApxPngHeader(b, n) : 0;
  if (at) b[at] = b[at + 1] = b[at + 4] = b[at + 5] = 0, b[at + 2] &= 3, b[at + 6] &= 3;
  else if (!is_png(b, n) && n >= 10) b[7] &= 3, b[9] &= 3;
}

static long shared_strips(void);
static int flat(int count) {
  int parsed = 0;
  if (shared_strips() > 5000) wrong("with shared strips takes too long", 0);
  for (int i = 0; i < count; i++) {
    uint8_t *file = NULL;
    size_t n = 0;
    ApxFlat f[3];
    uint32_t *pixels[3], pages = rnd() % 4 ? 1 + rnd() % 3 : 0;  // 0: a BMP
    for (uint32_t k = 0; k < (pages ? pages : 1); k++) {
      f[k] = (ApxFlat){1 + rnd() % 20, 1 + rnd() % 20, pages ? 1 + (int)(rnd() % 8) : 1, rnd() % 2, pages && rnd() % 2};
      size_t area = (size_t)f[k].width * f[k].height;
      pixels[k] = malloc(area * 4);
      for (size_t j = 0; j < area; j++) {
        uint32_t a = f[k].alpha && rnd() % 2 ? rnd() % 256 : 255, g = rnd() % (a + 1);
        pixels[k][j] = a << 24 | (f[k].gray ? g : rnd() % (a + 1)) << 16 | g << 8 | (f[k].gray ? g : rnd() % (a + 1));
      }
      if (pages ? !apx_tiff_add(&file, &n, pixels[k], f + k) : !(file = apx_bmp_make(pixels[k], f + k, &n))) wrong("was not written", (int)k);
    }
    if (pages && apx_tiff_pages(file, n) != (int)pages) wrong("is not the last one", (int)pages);
    for (uint32_t k = 0; k < (pages ? pages : 1); k++) {
      ApxFlat got;
      size_t area = (size_t)f[k].width * f[k].height;
      uint32_t *back = malloc(area * 4);
      if ((pages ? apx_tiff_info(file, n, (int)k, &got) : apx_bmp_info(file, n, &got)) || got.width != f[k].width || got.height != f[k].height || got.turn != f[k].turn ||
          got.alpha != f[k].alpha || (pages && got.gray != f[k].gray))
        wrong("is told to be another one", (int)k);
      if (pages ? apx_tiff_read(file, n, (int)k, back) : apx_bmp_read(file, n, back)) wrong("cannot be read again", (int)k);
      look(back, area, (int)k);
      for (size_t j = 0; j < area * 4; j++)
        if (abs(((uint8_t *)back)[j] - ((uint8_t *)pixels[k])[j]) > !pages) wrong("is another picture", (int)k);
      free(back), free(pixels[k]);
    }
    for (int times = 0; times < 40; times++) {
      size_t size = rnd() % 4 ? n : rnd() % (n + 1);
      uint8_t *m = malloc(size ? size : 1);
      memcpy(m, file, size);
      for (uint32_t k = 1 + rnd() % 6; k && size; k--) {
        size_t at = !pages ? rnd() % (size < 122 ? size : 122) : size > 250 ? size - 1 - rnd() % 250 : rnd() % size;
        m[at] = rnd() % 2 ? (uint8_t)rnd() : rnd() % 2 ? 0 : 0xff;
      }
      int there = pages ? apx_tiff_pages(m, size) : 1;
      for (int k = 0; k < there && k < 4; k++) {
        ApxFlat got;
        if ((pages ? apx_tiff_info(m, size, k, &got) : apx_bmp_info(m, size, &got)) || (uint64_t)got.width * got.height > 1 << 20) continue;
        uint32_t *back = malloc((size_t)got.width * got.height * 4);
        if (!(pages ? apx_tiff_read(m, size, k, back) : apx_bmp_read(m, size, back))) look(back, (size_t)got.width * got.height, k), parsed++;
        free(back);
      }
      free(m);
    }
    free(file);
  }
  return printf("%d pages of %d damaged files read\n", parsed, count * 40), 0;
}
// 32767 strips that share one long run of bytes that say nothing: ms of CPU.
static long shared_strips(void) {
  enum { TALL = 32767, RUN = 1 << 20, FIELDS = 8, LIST = 8 + 2 + 12 * FIELDS + 4 };
  size_t n = LIST + 8 * TALL + RUN;
  uint8_t *b = calloc(1, n), *p = b;
#define P2(v) (*p++ = (uint8_t)(v), *p++ = (uint8_t)((v) >> 8))
#define P4(v) (P2((v) & 0xffff), P2((uint32_t)(v) >> 16))
  P2(0x4949), P2(42), P4(8), P2(FIELDS);
  const uint32_t fields[FIELDS][4] = {{256, 4, 1, 1}, {257, 4, 1, TALL}, {258, 3, 1, 8}, {259, 3, 1, 32773}, {262, 3, 1, 1}, {273, 4, TALL, LIST}, {278, 4, 1, 1}, {279, 4, TALL, LIST + 4 * TALL}};
  for (int i = 0; i < FIELDS; i++) P2(fields[i][0]), P2(fields[i][1]), P4(fields[i][2]), P4(fields[i][3]);
  P4(0);
  for (int i = 0; i < TALL; i++) P4(LIST + 8 * TALL);
  for (int i = 0; i < TALL; i++) P4(RUN);
  memset(p, 0x80, RUN);
  uint32_t *out = malloc(TALL * 4);
  clock_t start = clock();
  if (apx_tiff_read(b, n, 0, out)) wrong("with shared strips is not read", 0);
  long ms = (long)((clock() - start) * 1000 / CLOCKS_PER_SEC);
  free(out), free(b);
  return ms;
}
static int codes(int count) {
  int made = 0, w, h;
  for (int i = 0; i < count; i++) {
    size_t n = rnd() % 8 ? rnd() % 200 : rnd() % 3000;
    uint8_t *text = malloc(n ? n : 1), *code[5];
    uint32_t mask = rnd() % 2 ? 127 : 255;
    for (size_t k = 0; k < n; k++) text[k] = (uint8_t)(rnd() & mask);
    ApxStackedRules r = {(int)(rnd() % 12) - 2, (int)(rnd() % 95), (int)(rnd() % 32), (rnd() % 100 + 1) / 10.0, (int)(rnd() % 300), (int)(rnd() % 600), (int)(rnd() % 100), (int)(rnd() % 400),
                         3, (int)(rnd() % 4), rnd() % 2, rnd() % 2};
    if (rnd() % 2) r.rows = r.columns = r.least_width = r.most_width = r.least_height = r.most_height = 0;
    int words[928];
    for (int k = 0; k < 928; k++) words[k] = (int)(rnd() % (rnd() % 100 ? 929 : 70000));
    code[0] = apx_code128_make(text, n, &w);
    code[1] = apx_aztec_make(text, n, (int)(rnd() % 120) - 5, (int)(rnd() % 40) - 3, (int)(rnd() % 3) - 1, &w);
    code[2] = apx_aztec_words(text, n, (int)(rnd() % 2000) - 5, (int)(rnd() % 40) - 3, rnd() % 2, &w);
    code[3] = apx_stacked_make(text, n, &r, &w, &h);
    code[4] = apx_stacked_words(words, (int)(rnd() % 928), (int)(rnd() % 100) - 3, (int)(rnd() % 40) - 3, rnd() % 2, &w);
    for (int k = 0; k < 5; k++) made += code[k] != NULL, free(code[k]);
    free(text);
  }
  return printf("%d of %d codes drawn\n", made, count * 5), 0;
}

static int is_music(const uint8_t *b, size_t n) { return n >= 12 && (!memcmp(b, "MThd", 4) || (!memcmp(b, "RIFF", 4) && !memcmp(b + 8, "sfbk", 4))); }
static int music(const uint8_t *b, size_t n, int bank) {
  if (!bank) {
    ApxMidiFile f;
    int bad = ApxMidiRead(b, n, &f);
    if (bad) return bad;
    uint32_t h = 0;
    for (size_t i = 0; i < f.count; i++) {
      ApxMidiEvent e = f.events[i];
      if (e.size) h ^= hash(e.data, e.size);
      if (!quiet) printf("%u %u %02x %u %u %u\n", e.track, e.tick, e.status, e.a, e.b, e.size);
    }
    if (!quiet) printf("format %d tracks %d division %d %08x\n", f.format, f.tracks, f.division, h);
    ApxMidiEnd(&f);
    return 0;
  }
  int count = ApxSoundFontCount(b, n), fine = 0;
  ApxZone z = {0};
  ApxWavePlace(b, n, &z);
  if (!quiet) printf("%d presets\n", count);
  for (int k = 0; k < 2; k++) {
    ApxInstrument in = {0};
    if (ApxSoundFontRead(b, n, k * 128, 0, &in)) continue;
    fine++;
    ApxSynth *s = malloc(sizeof *s);
    float left[512], right[512];
    double loud = 0;
    ApxSynthBegin(s, 44100);
    for (int i = 0; i < 16; i++) s->channels[i].instrument = &in;
    for (int key = 0; key < 128; key += 7) ApxSynthNote(s, key % 16, key, 100);
    for (int t = 0; t < 12; t++) {
      if (t == 6) for (int key = 0; key < 128; key += 7) ApxSynthNote(s, key % 16, key, 0);
      if (t == 3) for (int c = 0; c < 16; c++) ApxSynthControl(s, c, 1 + 73 * (c & 1), 90), ApxSynthPress(s, c, c & 2 ? -1 : 7 * c, 80), ApxSynthBend(s, c, 12000);
      memset(left, 0, sizeof left), memset(right, 0, sizeof right);
      ApxSynthRun(s, left, right, 512);
      for (int i = 0; i < 512; i++) loud = fmax(loud, fmax(fabs(left[i]), fabs(right[i])));
    }
    if (!isfinite(loud)) wrong("is no number any more", k);
    if (!quiet) printf("bank %d: %d zones, %s\n", k * 128, in.count, loud > 0.01 ? "sounds" : "silent");
    ApxSynthForget(s, &in);
    ApxInstrumentEnd(&in);
    free(s);
  }
  return !fine;
}

int main(int argc, char **argv) {
  size_t n;
  if (argc >= 3 && !strcmp(argv[1], "car")) {
    uint8_t *b = slurp(argv[2], &n);
    int rc = car(b, n, 1 << 30);
    free(b);
    return rc;
  }
  if (argc >= 3 && !strcmp(argv[1], "nib")) {
    uint8_t *b = slurp(argv[2], &n);
    int rc = nib(b, n);
    free(b);
    return rc;
  }
  if (argc == 3 && !strcmp(argv[1], "film")) {
    uint8_t *b = slurp(argv[2], &n);
    int rc = film(b, n);
    free(b);
    return rc;
  }
  if (argc == 3 && !strcmp(argv[1], "stream")) {
    uint8_t *b = slurp(argv[2], &n);
    int rc = stream(b, n, !ApxIsTransport(b, n));
    free(b);
    return rc;
  }
  if (argc == 3 && !strcmp(argv[1], "samples")) {
    uint8_t *b = slurp(argv[2], &n);
    int rc = samples_of(b, n);
    free(b);
    return rc;
  }
  if (argc == 8 && !strcmp(argv[1], "pixels")) {
    uint8_t *b = slurp(argv[2], &n);
    ApxCar *c = apx_car_open(b, n);
    ApxCarTraits t = {.scale = atoi(argv[4]), .idiom = atoi(argv[5]), .dark = atoi(argv[6])};
    ApxCarAsset a;
    const char *why = "no such asset";
    if (!c || !apx_car_find(c, argv[3], APX_CAR_WANT_IMAGE, &t, &a)) return puts(why), 1;
    uint8_t *p = apx_car_pixels(c, &a, &why);
    if (!p) return printf("%s: %s\n", a.format, why), 1;
    show(c, argv[3], &t, APX_CAR_WANT_IMAGE);
    FILE *f = fopen(argv[7], "wb");
    fwrite(p, 4, (size_t)a.width * (size_t)a.height, f);
    fclose(f);
    free(p);
    apx_car_close(c);
    free(b);
    return 0;
  }
  if (argc == 5 && !strcmp(argv[1], "data")) {
    uint8_t *b = slurp(argv[2], &n);
    ApxCar *c = apx_car_open(b, n);
    ApxCarTraits t = {.scale = 2, .idiom = 1};
    ApxCarAsset a;
    size_t size;
    void *owned;
    if (!c || !apx_car_find(c, argv[3], APX_CAR_WANT_DATA, &t, &a)) return puts("no such asset"), 1;
    const uint8_t *p = apx_car_data(c, &a, &size, &owned);
    if (!p) return puts("damaged"), 1;
    printf("%s\n", a.uti);
    FILE *f = fopen(argv[4], "wb");
    fwrite(p, 1, size, f);
    fclose(f);
    free(owned);
    apx_car_close(c);
    free(b);
    return 0;
  }
  if (argc == 5 && !strcmp(argv[1], "picture")) {
    uint8_t *b = slurp(argv[2], &n);
    b = realloc(b, n ? n : 1);
    int rc = picture(b, n, atoi(argv[3]), argv[4]);
    free(b);
    return rc;
  }
  if (argc == 5 && !strcmp(argv[1], "rewrite")) {
    uint8_t *b = slurp(argv[2], &n);
    ApxMovie *m = ApxMovieRead(b, n);
    if (!m) return puts("no picture"), 1;
    uint8_t *file = written(m, !strcmp(argv[3], "png"), &n);
    if (!file) return puts("not written"), 1;
    FILE *f = fopen(argv[4], "wb");
    fwrite(file, 1, n, f);
    fclose(f);
    ApxMovieFree(m);
    free(file), free(b);
    return 0;
  }
  if (argc == 3 && !strcmp(argv[1], "filmcost")) {
    uint8_t *b = slurp(argv[2], &n);
    int rc = filmcost(b, n);
    free(b);
    return rc;
  }
  if (argc == 4 && !strcmp(argv[1], "cost")) {
    uint8_t *b = slurp(argv[2], &n);
    int rc = cost(b, n, atoi(argv[3]));
    free(b);
    return rc;
  }
  if (argc == 3 && !strcmp(argv[1], "noroom")) {
    uint8_t *b = slurp(argv[2], &n);
    int rc = noroom(b, n);
    fails = 0;
    free(b);
    return rc;
  }
  if (argc == 4 && (!strcmp(argv[1], "flat") || !strcmp(argv[1], "codes"))) {
    state = strtoull(argv[2], NULL, 10);
    return (argv[1][0] == 'f' ? flat : codes)(atoi(argv[3]));
  }
  if (argc == 3 && !strcmp(argv[1], "music")) {
    uint8_t *b = slurp(argv[2], &n);
    int bad = music(b, n, !memcmp(b, "RIFF", n < 4 ? n : 4));
    return free(b), bad;
  }
  if (argc >= 5 && !strcmp(argv[1], "fuzz")) {
    quiet = 1;
    state = strtoull(argv[2], NULL, 10);
    int count = atoi(argv[3]), parsed = 0;
    for (int f = 4; f < argc; f++) {
      uint8_t *b = slurp(argv[f], &n);
      for (int i = 0; i < count; i++) {
        size_t size = rnd() % 8 ? n : rnd() % (n + 1);
        uint8_t *m = malloc(size ? size : 1);  // exactly as long, so that a read past the end is caught
        memcpy(m, b, size);
        bool tune = is_music(b, n), image = !tune && is_picture(b, n), some = is_stream(b, n), packets = some && ApxIsTransport(b, n);
        for (uint32_t k = packets ? rnd() % 6 : 0; k && size >= 188; k--) {  // the heads of packets, of tables and of what is in them
          size_t at = rnd() % (size / 188) * 188;
          if (rnd() % 4 == 0) memcpy(m + at, m + rnd() % (size / 188) * 188, 188);  // another one in its place
          else m[at + rnd() % 40] = (uint8_t)(rnd() % 3 ? rnd() : 0xff);
        }
        for (uint32_t k = some && !packets ? rnd() % 4 : 0; k && size > 64; k--) {  // tags in other places
          size_t length = rnd() % 60 + 1;
          memmove(m + rnd() % (size - length), m + rnd() % (size - length), length);
        }
        if (is_png(b, n) && size > 8 && rnd() % 2) {
          uint8_t *other = reordered(m, &size);
          free(m);
          m = other;
        }
        for (uint32_t k = image ? rnd() % 6 : rnd() % 12 + 1; k && size; k--) {
          size_t at = rnd() % 3 ? rnd() % size : rnd() % (size < 4096 ? size : 4096);
          switch (rnd() % 4) {
            case 0: m[at] ^= (uint8_t)(1 << rnd() % 8); break;
            case 1: m[at] = (uint8_t)rnd(); break;
            case 2: m[at] = 0xff; break;
            default:
              for (size_t j = at; j < at + 4 && j < size; j++) m[j] = (uint8_t)(rnd() % 2 ? 0 : 0xff);
          }
        }
        if (image) keep_small(m, size);
        parsed += !(tune ? music(m, size, *b == 'R') : image                                       ? picture(m, size, rnd() % 4 ? 10000 : 1, NULL)
                    : some                                      ? stream(m, size, !packets)
                    : is_film(b, n) || is_sound(b, n)           ? film(m, size)
                    : n >= 10 && !memcmp(b, "NIBArchive", 10) ? nib(m, size)
                                                                : car(m, size, 40));
        free(m);
      }
      free(b);
    }
    printf("%d of %d damaged files parsed\n", parsed, count * (argc - 4));
    return 0;
  }
  fputs("see the top of tests/resources_fuzz.c\n", stderr);
  return 2;
}
