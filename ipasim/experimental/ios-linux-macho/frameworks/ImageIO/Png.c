// PNG for what the host's decoder does not do: animations (APNG), files that are not all there, and what a file says of
// itself before it is decoded.
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#include "Gif.h"

static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static uint32_t be16(const uint8_t *p) { return (uint32_t)p[0] << 8 | p[1]; }

static const int CHANNELS[] = {1, 0, 3, 1, 2, 0, 4};
static uint32_t colour(const ApxMovie *f, const uint8_t *row, size_t x) {
  int v[4], channels = CHANNELS[f->kind];
  if (f->crushed) {
    const uint8_t *p = row + x * channels;
    uint32_t a = channels == 4 ? p[3] : 255, c = a << 24;
    for (int i = 0; i < 3; i++) c |= (p[i] < a ? p[i] : a) << i * 8;
    return c;
  }
  for (int i = 0; i < channels; i++) {
    size_t at = x * channels + i;
    if (f->depth == 16) v[i] = (int)be16(row + at * 2);
    else if (f->depth == 8) v[i] = row[at];
    else v[i] = row[at * f->depth / 8] >> (8 - f->depth - at * f->depth % 8) & ((1 << f->depth) - 1);
  }
  if (f->kind == 3) return v[0] < f->entries ? ApxPremultiplied(f->palette[v[0]]) : 0xFF000000;
  bool rgb = f->kind & 2, alpha = f->kind & 4;
  if (!alpha && f->key[0] == v[0] && (!rgb || (f->key[1] == v[1] && f->key[2] == v[2]))) return 0;
  for (int i = 0; i < channels; i++) v[i] = f->depth == 16 ? v[i] >> 8 : v[i] * 255 / ((1 << f->depth) - 1);
  uint32_t r = (uint32_t)v[0], g = rgb ? (uint32_t)v[1] : r, b = rgb ? (uint32_t)v[2] : r,
           a = alpha ? (uint32_t)v[channels - 1] : 255;
  return ApxPremultiplied(a << 24 | r << 16 | g << 8 | b);
}

static bool unfilter(uint8_t *row, const uint8_t *up, size_t n, size_t step, int filter) {
  if (filter > 4) return false;
  for (size_t i = 0; filter && i < n; i++) {
    int a = i >= step ? row[i - step] : 0, b = up ? up[i] : 0, c = up && i >= step ? up[i - step] : 0, add = a;
    if (filter == 2) add = b;
    if (filter == 3) add = (a + b) / 2;
    if (filter == 4) {
      int p = a + b - c, pa = abs(p - a), pb = abs(p - b), pc = abs(p - c);
      add = pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
    }
    row[i] = (uint8_t)(row[i] + add);
  }
  return true;
}

// The compressed data of a frame, chunk by chunk.
typedef struct { const uint8_t *data; size_t at, to; } Chunks;
static void feed(Chunks *c, z_stream *z) {
  while (!z->avail_in && c->to - c->at >= 8) {
    const uint8_t *p = c->data + c->at;
    size_t n = be32(p), left = c->to - c->at - 8,
           skip = memcmp(p + 4, "IDAT", 4) ? 4 : 0;  // fdAT: a number comes first
    bool is = !memcmp(p + 4, "IDAT", 4) || !memcmp(p + 4, "fdAT", 4);
    c->at = n + 4 > left ? c->to : c->at + 12 + n;
    if (n > left) n = left;
    if (is && n > skip) z->next_in = (Bytef *)p + 8 + skip, z->avail_in = (uInt)(n - skip);
  }
}
// Z_OK, or what kept it from reading all of the row.
static int read_row(Chunks *c, z_stream *z, uint8_t *row, size_t n) {
  z->next_out = row, z->avail_out = (uInt)n;
  while (z->avail_out) {
    feed(c, z);
    uInt in = z->avail_in, out = z->avail_out;
    int how = inflate(z, Z_NO_FLUSH);  // which may have something left when there is no more data
    if (!z->avail_out) break;
    if (how != Z_OK && how != Z_BUF_ERROR) return how;
    if (z->avail_in == in && z->avail_out == out) return Z_BUF_ERROR;
  }
  return Z_OK;
}

int ApxPngFrameDraw(const ApxMovie *m, const ApxFrame *f, uint32_t *canvas) {
  static const int x0[] = {0, 4, 0, 2, 0, 1, 0, 0}, y0[] = {0, 0, 4, 0, 2, 0, 1, 0}, dx[] = {8, 8, 4, 4, 2, 2, 1, 1},
                   dy[] = {8, 8, 8, 4, 4, 2, 2, 1};
  if (m->crushed && (m->depth != 8 || (m->kind != 2 && m->kind != 6))) return 0;  // a gap in runtime/gfx.c
  size_t bits = (size_t)CHANNELS[m->kind] * m->depth, step = (bits + 7) / 8, widest = (f->w * bits + 7) / 8 + 1;
  uint32_t *place = canvas + (size_t)f->y * m->width + f->x;
  uint8_t *rows = malloc(widest * 2);
  z_stream z = {0};
  if (!rows || inflateInit2(&z, m->crushed ? -MAX_WBITS : MAX_WBITS) != Z_OK) {
    free(rows);
    return -1;
  }
  Chunks chunks = {m->data, f->from, f->to};
  bool more = true;
  int how = Z_OK, last = 0;
  for (int p = m->interlaced ? 0 : 7; p < (m->interlaced ? 7 : 8) && more; p++) {
    if (f->w <= x0[p] || f->h <= y0[p]) continue;
    size_t cols = (size_t)((f->w - x0[p] + dx[p] - 1) / dx[p]), stride = (cols * bits + 7) / 8;
    uint8_t *row = rows, *up = NULL;
    for (int y = y0[p]; y < f->h; y += dy[p]) {
      how = read_row(&chunks, &z, row, stride + 1);
      more = how == Z_OK && unfilter(row + 1, up ? up + 1 : NULL, stride, step, row[0]);
      if (!more) break;
      uint32_t *to = place + (size_t)y * m->width + x0[p];
      for (size_t x = 0; x < cols; x++, to += dx[p])
        *to = f->blend ? ApxOver(colour(m, row + 1, x), *to) : colour(m, row + 1, x);
      last = y + 1 > last ? y + 1 : last, up = row, row = row == rows ? rows + widest : rows;
    }
  }
  inflateEnd(&z);
  free(rows);
  return how == Z_MEM_ERROR ? -1 : last;
}

size_t ApxPngHeader(const uint8_t *data, size_t length) {
  size_t at = 8;
  if (length >= 20 && !memcmp(data + 12, "CgBI", 4)) {
    if (be32(data + 8) > length - 20) return 0;
    at = 20 + be32(data + 8);
  }
  return length >= at + 16 && !memcmp(data + at + 4, "IHDR", 4) ? at + 8 : 0;
}

static bool animated(const uint8_t *data, size_t length, size_t p) {
  while (p + 16 <= length) {
    size_t n = be32(data + p);
    if (!memcmp(data + p + 4, "acTL", 4)) return n >= 8 && be32(data + p + 8) > 1;
    if (!memcmp(data + p + 4, "IDAT", 4) || n > length - p - 12) return false;
    p += 12 + n;
  }
  return false;
}

void ApxPngScan(ApxMovie *m) {
  const uint8_t *data = m->data;
  size_t from = ApxPngHeader(data, m->length);
  if (!from || m->length - from < 17) return;
  uint32_t width = be32(data + from), height = be32(data + from + 4);
  m->depth = data[from + 8], m->kind = data[from + 9], m->interlaced = data[from + 12] == 1, m->crushed = from > 16;
  from += 17;
  for (int i = 0; i < 3; i++) m->key[i] = -1;
  if (!width || !height || width > INT32_MAX || height > INT32_MAX || m->kind > 6 || !CHANNELS[m->kind]) return;
  bool small = m->depth == 1 || m->depth == 2 || m->depth == 4;
  if (!(m->depth == 8 || (m->depth == 16 && m->kind != 3) || (small && (m->kind == 0 || m->kind == 3)))) return;
  m->animated = animated(data, m->length, from);
  m->width = (int)width, m->height = (int)height;
  // In an animation a picture before the first frame's place is for readers that do not know animations.
  ApxFrame f = {.w = m->width, .h = m->height, .clear = -1};
  bool wanted = !m->animated, started = false, clear = m->kind & 4;
  for (size_t p = from; m->length - p >= 8;) {
    size_t n = be32(data + p), left = m->length - p - 8;
    const uint8_t *name = data + p + 4, *body = data + p + 8;
    bool number = !memcmp(name, "fdAT", 4), picture = number || !memcmp(name, "IDAT", 4),
         end = !memcmp(name, "IEND", 4), place = !memcmp(name, "fcTL", 4) && m->animated;
    if ((end || place) && started) {
      f.to = p, f.whole = true;
      if (!ApxMovieAdd(m, &f)) return;
      started = wanted = false;
    }
    if (end || (n > left && !picture)) break;
    if (picture && wanted && !started && (n < left ? n : left) > (number ? 4 : 0))
      started = true, f.from = p, f.opaque = !clear;
    if (!memcmp(name, "PLTE", 4) && !started) {
      for (m->entries = 0; m->entries < 256 && (size_t)m->entries * 3 + 3 <= n; m->entries++)
        m->palette[m->entries] = 0xFF000000 | be32(body + m->entries * 3 - 1) << 8 >> 8;
    } else if (!memcmp(name, "tRNS", 4) && !started) {
      for (size_t i = 0; m->kind == 3 && i < n && i < 256; i++)
        m->palette[i] = (m->palette[i] & 0xFFFFFF) | (uint32_t)body[i] << 24;
      for (size_t i = 0; m->kind != 3 && i < 3 && i * 2 + 2 <= n; i++) m->key[i] = (int)be16(body + i * 2);
      clear = true;
    } else if (!memcmp(name, "acTL", 4) && n >= 8 && m->animated) {
      m->loops = (int)(be32(body + 4) & INT32_MAX);
    } else if (place && n >= 26) {
      uint32_t w = be32(body + 4), h = be32(body + 8), x = be32(body + 12), y = be32(body + 16),
               above = be16(body + 20), below = be16(body + 22);
      if (!w || !h || w > width || h > height || x > width - w || y > height - h) break;
      f = (ApxFrame){.x = (int)x, .y = (int)y, .w = (int)w, .h = (int)h, .clear = -1, .blend = body[25]};
      f.delay = (double)above / (below ? below : 100);
      f.after = body[24] == 2 ? APX_RESTORE : body[24] ? APX_CLEAR : APX_KEEP;
      wanted = true;
    }
    if (n + 4 > left) break;
    p += 12 + n;
  }
  if (started) f.to = m->length, ApxMovieAdd(m, &f);
}

typedef struct { uint8_t *bytes; size_t n, room; bool full; } Pack;  // full: there was no memory for all of it
static void append(Pack *p, const uint8_t *bytes, size_t n) {
  if (!n || p->full) return;
  if (p->n + n > p->room) {
    size_t room = (p->n + n) * 2;
    uint8_t *bigger = realloc(p->bytes, room);
    if (!bigger) {
      p->full = true;
      return;
    }
    p->bytes = bigger, p->room = room;
  }
  memcpy(p->bytes + p->n, bytes, n);
  p->n += n;
}

static void chunk(Pack *p, const char *name, const uint8_t *body, size_t n) {
  uint8_t size[] = {(uint8_t)(n >> 24), (uint8_t)(n >> 16), (uint8_t)(n >> 8), (uint8_t)n};
  append(p, size, 4);
  size_t from = p->n;
  append(p, (const uint8_t *)name, 4);
  append(p, body, n);
  if (p->full) return;
  uint32_t sum = (uint32_t)crc32(0, p->bytes + from, (uInt)(n + 4));
  append(p, (uint8_t[]){(uint8_t)(sum >> 24), (uint8_t)(sum >> 16), (uint8_t)(sum >> 8), (uint8_t)sum}, 4);
}
static void put32(uint8_t *p, uint32_t v) { p[0] = (uint8_t)(v >> 24), p[1] = (uint8_t)(v >> 16), p[2] = (uint8_t)(v >> 8), p[3] = (uint8_t)v; }

// A picture as RGBA, compressed: each row as its difference to the pixel on the left or to the row above, whichever is smaller.
// NULL: no memory.
static uint8_t *compressed(const uint32_t *pixels, int w, int h, uLongf *n) {
  size_t stride = (size_t)w * 4 + 1;
  uint8_t *raw = malloc(stride * h), *rows = calloc(stride, 2), *out = NULL;
  for (int y = 0; raw && rows && y < h; y++) {
    uint8_t *row = rows + stride * (y & 1), *up = rows + stride * (~y & 1), *to = raw + stride * y;
    size_t left = 0, above = 0;
    for (int x = 0; x < w; x++) {
      uint32_t c = pixels[(size_t)y * w + x], a = c >> 24;
      for (int k = 0; k < 3; k++) {
        uint32_t v = c >> (16 - k * 8) & 255;
        row[x * 4 + k] = (uint8_t)(!a ? 0 : (v = (v * 255 + a / 2) / a) > 255 ? 255 : v);
      }
      row[x * 4 + 3] = (uint8_t)a;
    }
    for (size_t i = 0; i < stride - 1; i++) {
      left += (size_t)abs((int8_t)(row[i] - (i >= 4 ? row[i - 4] : 0)));
      above += (size_t)abs((int8_t)(row[i] - up[i]));
    }
    to[0] = above <= left ? 2 : 1;
    for (size_t i = 0; i < stride - 1; i++) to[i + 1] = (uint8_t)(row[i] - (above <= left ? up[i] : i >= 4 ? row[i - 4] : 0));
  }
  *n = compressBound(stride * h);
  if (raw && rows) out = malloc(*n);
  if (out && compress(out, n, raw, stride * h) != Z_OK) free(out), out = NULL;
  free(raw), free(rows);
  return out;
}

uint8_t *ApxPngEncode(const ApxFilm *g, size_t *length) {
  Pack out = {0}, body = {0};
  uint8_t header[13] = {0}, control[8], place[26] = {0}, number[4];
  put32(header, (uint32_t)g->width), put32(header + 4, (uint32_t)g->height), header[8] = 8, header[9] = 6;
  put32(control, (uint32_t)g->count), put32(control + 4, (uint32_t)(g->loops < 0 ? 1 : g->loops));
  append(&out, (const uint8_t *)"\x89PNG\r\n\x1a\n", 8);
  chunk(&out, "IHDR", header, 13);
  chunk(&out, "acTL", control, 8);
  uint32_t order = 0;
  for (int i = 0; i < g->count && !out.full; i++) {
    double delay = g->delays[i];
    int ms = delay < 0 ? 0 : delay > 65 ? 65000 : (int)(delay * 1000 + 0.5);
    put32(place, order++);
    memcpy(place + 4, header, 8);  // each frame is a whole picture that takes the place of the one before
    place[20] = (uint8_t)(ms >> 8), place[21] = (uint8_t)ms, place[22] = 1000 >> 8, place[23] = 1000 & 255;
    chunk(&out, "fcTL", place, 26);
    uLongf n = 0;
    uint32_t *pixels = g->frame(g->context, i);
    uint8_t *data = pixels ? compressed(pixels, g->width, g->height, &n) : NULL;
    free(pixels);
    if (!data) {
      out.full = true;
      break;
    }
    body.n = 0;
    if (i) put32(number, order++), append(&body, number, 4);
    append(&body, data, n);
    out.full = out.full || body.full;
    chunk(&out, i ? "fdAT" : "IDAT", body.bytes, body.n);
    free(data);
  }
  chunk(&out, "IEND", NULL, 0);
  free(body.bytes);
  if (out.full) free(out.bytes), out = (Pack){0};
  *length = out.n;
  return out.bytes;
}
