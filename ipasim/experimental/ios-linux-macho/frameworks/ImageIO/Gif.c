#include "Gif.h"
#include <stdlib.h>
#include <string.h>

typedef struct { const uint8_t *p, *end; } In;
static int byte(In *in) { return in->p < in->end ? *in->p++ : -1; }
static int word(In *in) {
  int a = byte(in), b = byte(in);
  return b < 0 ? -1 : a | b << 8;
}

// The data sub-blocks of an image as one bit stream.
typedef struct { In *in; int left; uint32_t bits; int count; } Bits;
static int take(Bits *b, int n) {
  while (b->count < n) {
    if (b->left == 0 && (b->left = byte(b->in)) <= 0) return -1;
    int v = byte(b->in);
    if (v < 0) return -1;
    b->left--;
    b->bits |= (uint32_t)v << b->count;
    b->count += 8;
  }
  int v = b->bits & ((1u << n) - 1);
  b->bits >>= n;
  b->count -= n;
  return v;
}
// Whether the end of the blocks is there.
static bool skip_blocks(In *in) {
  int n;
  while ((n = byte(in)) > 0) in->p = in->end - in->p < n ? in->end : in->p + n;
  return n == 0;
}

static void read_table(const uint8_t *p, uint32_t *table, int bits) {
  for (int i = 0; i < 256; i++, p += 3)
    table[i] = 0xFF000000 | (i < 2 << bits ? (uint32_t)p[0] << 16 | (uint32_t)p[1] << 8 | (uint32_t)p[2] : 0);
}

// Where the pixels of a frame go on the canvas, row by row.
typedef struct {
  const ApxFrame *f;
  uint32_t *canvas;
  const uint32_t *table;
  int width, columns, rows;  // columns, rows: how many of the frame's are on the canvas
  int pass, x, y;
  bool done;  // nothing that comes now is on the canvas
} Place;
static bool next_row(Place *p) {
  static const int starts[] = {0, 4, 2, 1}, steps[] = {8, 8, 4, 2};
  if (!p->f->interlaced) return ++p->y < p->rows;
  for (p->y += steps[p->pass]; p->y >= p->f->h; p->y = starts[p->pass])
    if (++p->pass > 3) return false;
  bool more = p->y < p->rows;
  for (int k = p->pass + 1; k < 4; k++) more = more || starts[k] < p->rows;
  return more;
}
// The next n pixels. Whether one of them is on the canvas; without pixels that is all it finds out.
static bool put_pixels(Place *p, const uint8_t *pixels, int n) {
  bool seen = false;
  while (n && !p->done) {
    int k = p->f->w - p->x < n ? p->f->w - p->x : n;
    if (p->y < p->rows && p->x < p->columns) {
      uint32_t *to = p->canvas + (size_t)(p->f->y + p->y) * p->width + p->f->x + p->x;
      for (int i = 0; pixels && i < k && p->x + i < p->columns; i++)
        if (pixels[i] != p->f->clear) to[i] = p->table[pixels[i]];
      seen = true;
    }
    if (pixels) pixels += k;
    n -= k, p->x += k;
    if (p->x == p->f->w) p->x = 0, p->done = !next_row(p);
  }
  return seen;
}

// LZW onto the canvas, as far as the data goes: what is missing stays as it is there. Whether there was a pixel of it.
static bool unpack(In *in, Place *p) {
  enum { MAX = 4096 };
  uint16_t prefix[MAX], length[MAX];
  uint8_t head[MAX], suffix[MAX], string[MAX];  // of the string of a code: its first and its last pixel
  int least = byte(in), clear = 1 << least, stop = clear + 1, size = least + 1, next = stop + 1, old = -1;
  for (int i = 0; i < clear; i++) prefix[i] = 0, length[i] = 1, head[i] = suffix[i] = (uint8_t)i;
  bool over = p->columns < p->f->w || p->rows < p->f->h, any = false;
  for (Bits bits = {in, 0, 0, 0}; !p->done;) {
    int code = take(&bits, size);
    if (code < 0 || code == stop) break;
    if (code == clear) {
      size = least + 1, next = stop + 1, old = -1;
      continue;
    }
    if (code > next || (old < 0 && code >= clear)) break;  // damaged
    if (old >= 0 && next < MAX) {
      prefix[next] = (uint16_t)old, length[next] = length[old] + 1;
      head[next] = head[old], suffix[next] = head[code == next ? old : code];
      if (++next == 1 << size && size < 12) size++;
    }
    old = code, any = true;
    // A few bytes can stand for millions of pixels beside the canvas: their colours are not looked up.
    Place after = *p;
    if (over && !put_pixels(&after, NULL, length[code])) {
      *p = after;
      continue;
    }
    for (int i = length[code], c = code; i > 0; c = prefix[c]) string[--i] = suffix[c];
    put_pixels(p, string, length[code]);
  }
  return any;
}

int ApxGifFrameDraw(const ApxMovie *m, const ApxFrame *f, uint32_t *canvas) {
  In in = {m->data + f->from, m->data + m->length};
  uint32_t own[256];
  if (f->colours) read_table(in.p - (3 << f->colours), own, f->colours - 1);
  int columns = m->width - f->x, rows = m->height - f->y;
  Place p = {.f = f, .canvas = canvas, .table = f->colours ? own : m->palette, .width = m->width};
  p.columns = columns < f->w ? columns : f->w, p.rows = rows < f->h ? rows : f->h;
  if (p.columns <= 0 || p.rows <= 0) return 1;  // beside the canvas it shows nothing, and is there all the same
  if (!unpack(&in, &p)) return 0;
  return f->interlaced || p.y >= p.rows ? p.rows : p.y + 1;
}

void ApxGifScan(ApxMovie *m) {
  In in = {m->data + 6, m->data + m->length};
  m->width = word(&in), m->height = word(&in);
  int flags = byte(&in);
  in.p += 2;
  if (flags & 0x80) {
    if (in.end - in.p < 3 << ((flags & 7) + 1)) return;
    read_table(in.p, m->palette, flags & 7), in.p += 3 << ((flags & 7) + 1);
    m->colours = true;
  }
  ApxFrame f = {.clear = -1};
  for (int kind; (kind = byte(&in)) == 0x21 || kind == 0x2C || kind == 0;) {
    if (kind == 0) continue;
    if (kind == 0x21) {
      int label = byte(&in);
      if (label == 0xF9 && in.end - in.p >= 6 && in.p[0] == 4) {
        int disposal = in.p[1] >> 2 & 7;
        f.after = disposal == 2 ? APX_CLEAR : disposal == 3 ? APX_RESTORE : APX_KEEP;
        f.delay = (in.p[2] | in.p[3] << 8) / 100.0;
        f.clear = in.p[1] & 1 ? in.p[4] : -1;
      } else if (label == 0xFF && in.end - in.p >= 16 && in.p[0] == 11 && !memcmp(in.p + 1, "NETSCAPE2.0", 11) &&
                 in.p[12] == 3) {
        m->loops = in.p[14] | in.p[15] << 8;
      }
      skip_blocks(&in);
      continue;
    }
    f.x = word(&in), f.y = word(&in), f.w = word(&in), f.h = word(&in);
    int how = byte(&in);
    if (how < 0) break;
    f.interlaced = how & 0x40, f.colours = how & 0x80 ? (how & 7) + 1 : 0;
    if (f.colours) {
      if (in.end - in.p < 3 << f.colours) break;
      in.p += 3 << f.colours;
    }
    f.from = (size_t)(in.p - m->data);
    int least = byte(&in);
    bool some = in.end - in.p >= 2 && in.p[0];  // one byte of the picture
    f.whole = skip_blocks(&in);
    f.opaque = f.clear < 0, f.blend = true;
    if (some && least >= 1 && least <= 8 && f.w && f.h && !ApxMovieAdd(m, &f)) break;
    f = (ApxFrame){.clear = -1};
  }
}

// ---- Writing ----

typedef struct { uint8_t *bytes; size_t n, room; bool full; } Out;  // full: there was no memory for all of it
static void put(Out *o, int v) {
  if (o->n == o->room && !o->full) {
    size_t room = o->room ? o->room * 2 : 4096;
    uint8_t *bigger = realloc(o->bytes, room);
    if (bigger) o->bytes = bigger, o->room = room;
    else o->full = true;
  }
  if (o->full) return;
  o->bytes[o->n++] = (uint8_t)v;
}
static void put_word(Out *o, int v) { put(o, v & 255), put(o, v >> 8 & 255); }

static uint32_t straight(uint32_t c) {  // opaque: a GIF has no other
  uint32_t a = c >> 24, out = 0;
  if (a == 255) return c & 0xFFFFFF;
  for (int s = 0; s < 24; s += 8) {
    uint32_t v = ((c >> s & 255) * 255 + a / 2) / a;
    out |= (v > 255 ? 255 : v) << s;
  }
  return out;
}

enum { CLEAR = 255, BINS = 1 << 15 };
static int bin(uint32_t c) { return (int)(c >> 9 & 0x7C00) | (int)(c >> 6 & 0x3E0) | (int)(c >> 3 & 0x1F); }
typedef struct { int from, to; size_t weight; } Box;
static _Thread_local int axis;
static int along(const void *a, const void *b) { return (*(const int *)a >> axis & 31) - (*(const int *)b >> axis & 31); }

// The palette of a picture and its indexes: its own colours when there are at most 255, else the middles of as many boxes (median cut).
// False: no memory.
static bool quantize(const uint32_t *pixels, size_t n, uint32_t *palette, uint8_t *indexes) {
  int count = 0;
  int16_t table[1024];
  memset(table, -1, sizeof table);
  for (size_t i = 0; i < n; i++) {
    if (pixels[i] >> 24 < 128) {
      indexes[i] = CLEAR;
      continue;
    }
    uint32_t c = straight(pixels[i]), at = c * 2654435761u >> 22;
    while (table[at] >= 0 && palette[table[at]] != c) at = (at + 1) & 1023;
    if (table[at] < 0) {
      if (count == CLEAR) goto many;
      palette[count] = c, table[at] = (int16_t)count++;
    }
    indexes[i] = (uint8_t)table[at];
  }
  return true;
many:;
  size_t *seen = calloc(BINS, sizeof *seen), *sums = calloc(BINS * 3, sizeof *sums);
  int *used = malloc(BINS * sizeof *used), bins = 0;
  uint8_t *place = malloc(BINS);
  bool room = seen && sums && used && place;
  if (!room) goto done;
  for (size_t i = 0; i < n; i++) {
    if (pixels[i] >> 24 < 128) continue;
    uint32_t c = straight(pixels[i]);
    int b = bin(c);
    if (!seen[b]++) used[bins++] = b;
    for (int k = 0; k < 3; k++) sums[b * 3 + k] += c >> k * 8 & 255;
  }
  Box boxes[CLEAR] = {{0, bins, n}};
  for (count = 1; count < CLEAR; count++) {
    int best = -1, way = 0;
    size_t most = 0;
    for (int i = 0; i < count; i++)
      for (int k = 0; k < 15 && boxes[i].to - boxes[i].from > 1; k += 5) {
        int low = 31, high = 0;
        for (int j = boxes[i].from; j < boxes[i].to; j++) {
          int v = used[j] >> k & 31;
          low = v < low ? v : low, high = v > high ? v : high;
        }
        if ((size_t)(high - low) * boxes[i].weight > most) most = (size_t)(high - low) * boxes[i].weight, best = i, way = k;
      }
    if (best < 0) break;
    Box *b = &boxes[best];
    axis = way;
    qsort(used + b->from, (size_t)(b->to - b->from), sizeof *used, along);
    size_t half = 0;
    int cut = b->from;
    while (cut < b->to - 1 && (cut == b->from || half + seen[used[cut]] <= b->weight / 2)) half += seen[used[cut++]];
    boxes[count] = (Box){cut, b->to, b->weight - half};
    b->to = cut, b->weight = half;
  }
  for (int i = 0; i < count; i++) {
    size_t all = 0, sum[3] = {0};
    for (int j = boxes[i].from; j < boxes[i].to; j++) {
      place[used[j]] = (uint8_t)i, all += seen[used[j]];
      for (int k = 0; k < 3; k++) sum[k] += sums[used[j] * 3 + k];
    }
    palette[i] = all ? (uint32_t)(sum[2] / all << 16 | sum[1] / all << 8 | sum[0] / all) : 0;
  }
  for (size_t i = 0; i < n; i++) indexes[i] = pixels[i] >> 24 < 128 ? CLEAR : place[bin(straight(pixels[i]))];
done:
  free(seen), free(sums), free(used), free(place);
  return room;
}

typedef struct { Out *out; size_t block; uint32_t bits; int count; } Sink;  // block: where the length of the open sub-block is
static void give(Sink *s, int v, int n) {
  s->bits |= (uint32_t)v << s->count;
  for (s->count += n; s->count >= 8; s->count -= 8, s->bits >>= 8) {
    if (s->out->n - s->block == 256) s->block = s->out->n, put(s->out, 0);
    put(s->out, (int)(s->bits & 255));
    if (!s->out->full) s->out->bytes[s->block]++;
  }
}

static void pack(Out *o, const uint8_t *indexes, size_t n) {
  enum { SLOTS = 8192 };
  int32_t keys[SLOTS];
  int16_t codes[SLOTS];
  put(o, 8);
  Sink s = {o, o->n, 0, 0};
  put(o, 0);
  int size = 9, next = 258, old = indexes[0];
  memset(keys, -1, sizeof keys);
  give(&s, 256, size);
  for (size_t i = 1; i < n; i++) {
    int32_t key = old << 8 | indexes[i];
    uint32_t at = (uint32_t)key * 2654435761u >> 19;
    while (keys[at] >= 0 && keys[at] != key) at = (at + 1) & (SLOTS - 1);
    if (keys[at] == key) {
      old = codes[at];
      continue;
    }
    give(&s, old, size);
    if (next < 4096) {
      if (next == 1 << size) size++;
      keys[at] = key, codes[at] = (int16_t)next++;
    } else {
      give(&s, 256, size);
      memset(keys, -1, sizeof keys);
      size = 9, next = 258;
    }
    old = indexes[i];
  }
  give(&s, old, size);
  if (next == 1 << size && size < 12) size++;
  give(&s, 257, size);
  if (s.count) give(&s, 0, 8 - s.count);
  put(o, 0);
}

uint8_t *ApxGifEncode(const ApxFilm *g, size_t *length) {
  *length = 0;
  if (g->width > 65535 || g->height > 65535 || !g->count) return NULL;
  size_t area = (size_t)g->width * g->height;
  uint8_t *indexes = malloc(area);
  if (!indexes) return NULL;
  Out o = {0};
  for (const char *c = "GIF89a"; *c; c++) put(&o, *c);
  put_word(&o, g->width), put_word(&o, g->height);
  put(&o, 0x70), put(&o, 0), put(&o, 0);
  if (g->loops >= 0) {
    put(&o, 0x21), put(&o, 0xFF), put(&o, 11);
    for (const char *c = "NETSCAPE2.0"; *c; c++) put(&o, *c);
    put(&o, 3), put(&o, 1), put_word(&o, g->loops > 65535 ? 65535 : g->loops), put(&o, 0);
  }
  for (int i = 0; i < g->count && !o.full; i++) {
    uint32_t palette[256] = {0}, *pixels = g->frame(g->context, i);
    o.full = !pixels || !quantize(pixels, area, palette, indexes);
    free(pixels);
    if (o.full) break;
    double delay = g->delays[i] * 100 + 0.5;
    put(&o, 0x21), put(&o, 0xF9), put(&o, 4), put(&o, 2 << 2 | 1);  // every frame starts from an empty picture
    put_word(&o, delay < 0 ? 0 : delay > 65535 ? 65535 : (int)delay), put(&o, CLEAR), put(&o, 0);
    put(&o, 0x2C), put_word(&o, 0), put_word(&o, 0), put_word(&o, g->width), put_word(&o, g->height), put(&o, 0x80 | 7);
    for (int k = 0; k < 256; k++) put(&o, (int)(palette[k] >> 16 & 255)), put(&o, (int)(palette[k] >> 8 & 255)), put(&o, (int)(palette[k] & 255));
    pack(&o, indexes, area);
  }
  put(&o, 0x3B);
  free(indexes);
  if (o.full) free(o.bytes), o = (Out){0};
  *length = o.n;
  return o.bytes;
}
