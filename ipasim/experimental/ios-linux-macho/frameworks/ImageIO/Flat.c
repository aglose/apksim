// TIFF revision 6.0, part 1 (baseline: gray, RGB and palette pictures without compression or in PackBits), and the bitmap file of Windows:
// BITMAPFILEHEADER, BITMAPINFOHEADER and BITMAPV4HEADER, with uncompressed pixels.
#include "Flat.h"
#include <stdlib.h>
#include <string.h>

static uint32_t premultiplied(uint32_t r, uint32_t g, uint32_t b, uint32_t a) {
  return a << 24 | (r * a + 127) / 255 << 16 | (g * a + 127) / 255 << 8 | (b * a + 127) / 255;
}
static uint32_t straight(uint32_t v, uint32_t a) { return !a ? 0 : (v * 255 + a / 2) / a > 255 ? 255 : (v * 255 + a / 2) / a; }

// ---- TIFF ----

enum { WIDTH = 256, HEIGHT, BITS, COMPRESSION, PHOTOMETRIC = 262, STRIPS = 273, ORIENTATION, SAMPLES = 277, ROWS, COUNTS, X_RESOLUTION = 282, Y_RESOLUTION,
       PLANAR, UNIT = 296, COLORMAP = 320, TILES = 322, EXTRA = 338, FORMAT = 339 };
enum { PAGES = 1000, MOST_FIELDS = 1000 };  // of a file whose list of pages goes round, or that wants to keep its reader busy
typedef struct { const uint8_t *b; size_t n; bool big; } File;
static uint32_t u16(const File *f, size_t at) { return at + 2 > f->n ? 0 : f->big ? (uint32_t)f->b[at] << 8 | f->b[at + 1] : f->b[at] | (uint32_t)f->b[at + 1] << 8; }
static uint32_t u32(const File *f, size_t at) { return f->big ? u16(f, at) << 16 | u16(f, at + 2) : u16(f, at) | u16(f, at + 2) << 16; }

// How long a list of fields is with the place of the next one; 0: it is not whole.
static size_t list(const File *f, size_t at) {
  uint32_t many = u16(f, at);
  size_t size = 2 + 12 * (size_t)many + 4;
  return at && many && many <= MOST_FIELDS && at < f->n && f->n - at >= size ? size : 0;
}
// Where the list of a page's fields is; 0: there is no such page.
static size_t directory(const uint8_t *b, size_t n, int page, File *f) {
  if (n < 8 || (b[0] != 'M' && b[0] != 'I')) return 0;
  *f = (File){b, n, b[0] == 'M'};
  size_t at = u32(f, 4);
  for (; at && page > 0; page--) {
    size_t size = list(f, at);
    at = size ? u32(f, at + size - 4) : 0;
  }
  return list(f, at) ? at : 0;
}
// The i-th number of a field, or `usual`; how many it has goes to *count.
static uint32_t field(const File *f, size_t dir, uint32_t tag, uint32_t i, uint32_t usual, uint32_t *count) {
  if (count) *count = 0;
  for (uint32_t k = 0, all = u16(f, dir); k < all; k++) {
    size_t at = dir + 2 + 12 * (size_t)k;
    if (u16(f, at) != tag) continue;
    uint32_t type = u16(f, at + 2), many = u32(f, at + 4), size = type == 3 ? 2 : type == 4 ? 4 : 1;
    if (type != 1 && type != 3 && type != 4) return usual;
    size_t from = (uint64_t)many * size <= 4 ? at + 8 : u32(f, at + 8);
    if (from > f->n || many > (f->n - from) / size) return usual;
    if (count) *count = many;
    if (i >= many) return usual;
    from += (size_t)i * size;
    return size == 4 ? u32(f, from) : size == 2 ? u16(f, from) : f->b[from];
  }
  return usual;
}
int apx_tiff_pages(const uint8_t *b, size_t n) {
  File f;
  size_t at = directory(b, n, 0, &f);
  int pages = 0;
  for (size_t size; at && pages < PAGES && (size = list(&f, at)); pages++) at = u32(&f, at + size - 4);
  return pages;
}
typedef struct { uint32_t samples, bits, photometric, extra, packed; } Sort;
static ApxFlatResult about(const File *f, size_t dir, ApxFlat *out, Sort *s) {
  *out = (ApxFlat){field(f, dir, WIDTH, 0, 0, NULL), field(f, dir, HEIGHT, 0, 0, NULL), (int)field(f, dir, ORIENTATION, 0, 1, NULL), false, false};
  if (out->turn < 1 || out->turn > 8) out->turn = 1;
  if (!out->width || !out->height) return APX_FLAT_BROKEN;
  *s = (Sort){field(f, dir, SAMPLES, 0, 1, NULL), field(f, dir, BITS, 0, 1, NULL), field(f, dir, PHOTOMETRIC, 0, 1, NULL), 0, field(f, dir, COMPRESSION, 0, 1, NULL)};
  uint32_t colours = s->photometric == 2 ? 3 : 1;
  if (s->samples > colours) s->extra = field(f, dir, EXTRA, 0, 0, NULL);
  out->alpha = s->extra == 1 || s->extra == 2;
  out->gray = s->photometric < 2;
  bool known = s->photometric <= 3 && s->samples >= colours && s->samples <= 8 && (s->bits == 8 || s->bits == 16 || (s->samples == 1 && (s->bits == 1 || s->bits == 4))) &&
               (s->packed == 1 || s->packed == 32773) && field(f, dir, PLANAR, 0, 1, NULL) == 1 && field(f, dir, FORMAT, 0, 1, NULL) == 1 &&
               !field(f, dir, TILES, 0, 0, NULL);
  for (uint32_t i = 1; i < s->samples && known; i++) known = field(f, dir, BITS, i, s->bits, NULL) == s->bits;
  return known ? APX_FLAT_OK : APX_FLAT_OTHER;
}
ApxFlatResult apx_tiff_info(const uint8_t *b, size_t n, int page, ApxFlat *out) {
  File f;
  Sort s;
  size_t dir = directory(b, n, page, &f);
  return dir ? about(&f, dir, out, &s) : APX_FLAT_BROKEN;
}
// PackBits, section 9. What the data does not have stays 0.
static void unpack(const uint8_t *p, size_t n, uint8_t *out, size_t room) {
  for (size_t i = 0, o = 0; i < n && o < room;) {
    int8_t k = (int8_t)p[i++];
    if (k == -128) continue;
    size_t many = k >= 0 ? (size_t)k + 1 : (size_t)(1 - k);
    if (many > room - o) many = room - o;
    if (k >= 0) {
      if (many > n - i) many = n - i;
      memcpy(out + o, p + i, many);
      i += (size_t)k + 1;
    } else if (i < n) memset(out + o, p[i++], many);
    o += many;
  }
}
ApxFlatResult apx_tiff_read(const uint8_t *b, size_t n, int page, uint32_t *out) {
  File f;
  Sort s;
  ApxFlat a;
  size_t dir = directory(b, n, page, &f);
  ApxFlatResult known = dir ? about(&f, dir, &a, &s) : APX_FLAT_BROKEN;
  if (known) return known;
  size_t row = ((size_t)a.width * s.samples * s.bits + 7) / 8, step = s.bits / 8;
  uint32_t strips, rows = field(&f, dir, ROWS, 0, a.height, NULL), last = (1u << (s.bits > 8 ? 8 : s.bits)) - 1;
  if (!rows || rows > a.height) rows = a.height;
  field(&f, dir, STRIPS, 0, 0, &strips);
  if (strips < (a.height + (uint64_t)rows - 1) / rows) return APX_FLAT_BROKEN;
  uint8_t *line = NULL, colours[256][3] = {{0}};
  for (uint32_t i = 0; s.photometric == 3 && i <= last; i++)
    for (uint32_t k = 0; k < 3; k++) colours[i][k] = (uint8_t)(field(&f, dir, COLORMAP, i + k * (last + 1), 0, NULL) >> 8);
  line = calloc(rows, row);
  if (!line) return APX_FLAT_BROKEN;
  for (uint32_t strip = 0, y = 0; y < a.height; strip++) {
    uint32_t here = a.height - y < rows ? a.height - y : rows;
    size_t at = field(&f, dir, STRIPS, strip, 0, NULL), size = field(&f, dir, COUNTS, strip, (uint32_t)-1, NULL);
    if (at > n) at = n;
    if (size > n - at) size = n - at;
    if (s.packed != 1 && size > 2 * here * row + 16) size = 2 * here * row + 16;  // the most that such rows can need: many strips may share one long run of nothing
    memset(line, 0, here * row);
    if (s.packed == 1) memcpy(line, b + at, size < here * row ? size : here * row);
    else unpack(b + at, size, line, here * row);
    for (uint32_t i = 0; i < here; i++, y++)
      for (uint32_t x = 0; x < a.width; x++) {
        const uint8_t *p = line + i * row;
        uint32_t v[4] = {0, 0, 0, 255};
        if (s.bits < 8) v[0] = p[x * s.bits / 8] >> (8 - s.bits - x * s.bits % 8) & last;
        else {
          uint32_t many = s.photometric == 2 ? 3 : 1;
          p += (size_t)x * s.samples * step + (step == 2 && !f.big);  // the upper byte of each
          for (uint32_t k = 0; k < many; k++) v[k] = p[k * step];
          if (a.alpha) v[3] = p[many * step];
        }
        if (s.photometric == 3) {
          const uint8_t *c = colours[v[0]];
          v[0] = c[0], v[1] = c[1], v[2] = c[2];
        } else if (s.photometric < 2) {
          v[0] = v[0] * 255 / last;
          if (!s.photometric) v[0] = (a.alpha && s.extra == 1 ? v[3] : 255) - (v[0] > v[3] && s.extra == 1 ? v[3] : v[0]);
          v[1] = v[2] = v[0];
        }
        if (s.extra != 1) *out++ = premultiplied(v[0], v[1], v[2], v[3]);
        else {
          for (int k = 0; k < 3; k++) if (v[k] > v[3]) v[k] = v[3];
          *out++ = v[3] << 24 | v[0] << 16 | v[1] << 8 | v[2];
        }
      }
  }
  free(line);
  return APX_FLAT_OK;
}

static uint8_t *le(uint8_t *p, uint32_t v, int bytes) {
  for (int i = 0; i < bytes; i++) *p++ = (uint8_t)(v >> 8 * i);
  return p;
}
bool apx_tiff_add(uint8_t **file, size_t *n, const uint32_t *pixels, const ApxFlat *f) {
  size_t samples = (f->gray ? 1 : 3) + f->alpha, start = *n ? *n : 8, data = samples * f->width * f->height;
  enum { FIELDS = 14, LIST = 2 + 12 * FIELDS + 4, BESIDE = 8 + 16 };  // beside the list: the bits of the samples, and two fractions
  size_t dir = (start + data + 1) & ~(size_t)1, end = dir + LIST + BESIDE;
  if (end > UINT32_MAX) return false;
  uint8_t *b = realloc(*file, end);
  if (!b) return false;
  if (!*n) memcpy(b, "II\x2a\0", 4), le(b + 4, (uint32_t)dir, 4);
  else {  // the last page there is tells where this one is
    File old = {b, *n, false};
    size_t at = 4;
    for (int i = 0; i < PAGES && u32(&old, at); i++) at = u32(&old, at), at += 2 + 12 * (size_t)u16(&old, at);
    le(b + at, (uint32_t)dir, 4);
  }
  *file = b, *n = end;
  uint8_t *p = b + start;
  for (size_t i = 0; i < (size_t)f->width * f->height; i++) {
    uint32_t c = pixels[i];
    if (!f->gray) *p++ = (uint8_t)(c >> 16);
    *p++ = (uint8_t)(c >> 8);
    if (!f->gray) *p++ = (uint8_t)c;
    if (f->alpha) *p++ = (uint8_t)(c >> 24);
  }
  while (p < b + dir) *p++ = 0;
  uint32_t beside = (uint32_t)(dir + LIST);
  const struct { uint32_t tag, type, count, value; } fields[FIELDS] = {
      {WIDTH, 4, 1, f->width}, {HEIGHT, 4, 1, f->height}, {BITS, 3, (uint32_t)samples, samples > 2 ? beside : samples == 2 ? 8 | 8 << 16 : 8}, {COMPRESSION, 3, 1, 1},
      {PHOTOMETRIC, 3, 1, f->gray ? 1 : 2}, {STRIPS, 4, 1, (uint32_t)start}, {ORIENTATION, 3, 1, (uint32_t)f->turn}, {SAMPLES, 3, 1, (uint32_t)samples},
      {ROWS, 4, 1, f->height}, {COUNTS, 4, 1, (uint32_t)data}, {X_RESOLUTION, 5, 1, beside + 8}, {Y_RESOLUTION, 5, 1, beside + 16},
      {UNIT, 3, 1, 2}, {EXTRA, 3, 1, 1}};
  int many = f->alpha ? FIELDS : FIELDS - 1;
  p = le(p, (uint32_t)many, 2);
  for (int i = 0; i < many; i++) p = le(le(le(le(p, fields[i].tag, 2), fields[i].type, 2), fields[i].count, 4), fields[i].value, 4);
  memset(p, 0, (size_t)(b + end - p));
  p = b + beside;
  for (int i = 0; i < 4; i++) p = le(p, 8, 2);
  for (int i = 0; i < 2; i++) p = le(le(p, 72, 4), 1, 4);
  return true;
}

// ---- BMP ----

typedef struct { uint32_t bits, masks[4], colours, table, entry, pixels; bool up; } Bitmap;
static ApxFlatResult bitmap(const File *f, ApxFlat *out, Bitmap *m) {
  uint32_t head = u32(f, 14), packed = 0;
  *m = (Bitmap){.pixels = u32(f, 10), .table = 14 + head, .entry = 4, .up = true};
  *out = (ApxFlat){.turn = 1};
  if (f->n < 26 || head > f->n - 14) return APX_FLAT_BROKEN;
  if (head == 12) {  // BITMAPCOREHEADER
    out->width = u16(f, 18), out->height = u16(f, 20), m->bits = u16(f, 24), m->entry = 3;
  } else if (head >= 40) {
    int32_t w = (int32_t)u32(f, 18), h = (int32_t)u32(f, 22);
    if (w < 0 || h == INT32_MIN) return APX_FLAT_BROKEN;
    m->up = h > 0;
    out->width = (uint32_t)w, out->height = (uint32_t)(h < 0 ? -h : h), m->bits = u16(f, 28), packed = u32(f, 30), m->colours = u32(f, 46);
  } else return APX_FLAT_OTHER;
  if (!out->width || !out->height) return APX_FLAT_BROKEN;
  if (m->bits == 16) m->masks[0] = 0x7C00, m->masks[1] = 0x3E0, m->masks[2] = 0x1F;
  else m->masks[0] = 0xFF0000, m->masks[1] = 0xFF00, m->masks[2] = 0xFF;
  if (packed == 3 && (m->bits == 16 || m->bits == 32)) {  // the masks are in a longer header, or behind the short one
    for (uint32_t i = 0; i < 3; i++) m->masks[i] = u32(f, 54 + 4 * (size_t)i);
    if (head >= 56) m->masks[3] = u32(f, 66);
  } else if (packed) return APX_FLAT_OTHER;
  if (m->bits <= 8 && (!m->colours || m->colours > 1u << m->bits)) m->colours = 1u << m->bits;
  out->alpha = m->masks[3] != 0;
  return m->bits == 1 || m->bits == 4 || m->bits == 8 || m->bits == 16 || m->bits == 24 || m->bits == 32 ? APX_FLAT_OK : APX_FLAT_OTHER;
}
ApxFlatResult apx_bmp_info(const uint8_t *b, size_t n, ApxFlat *out) {
  Bitmap m;
  return bitmap(&(File){b, n, false}, out, &m);
}
static uint32_t masked(uint32_t v, uint32_t mask) {
  if (!mask) return 0;
  int low = __builtin_ctz(mask);
  return (uint32_t)((uint64_t)((v & mask) >> low) * 255 / (mask >> low));
}
ApxFlatResult apx_bmp_read(const uint8_t *b, size_t n, uint32_t *out) {
  File f = {b, n, false};
  ApxFlat a;
  Bitmap m;
  ApxFlatResult known = bitmap(&f, &a, &m);
  if (known) return known;
  size_t row = ((size_t)a.width * m.bits + 31) / 32 * 4;
  if (m.pixels > n || row > n - m.pixels) return APX_FLAT_BROKEN;
  for (uint32_t y = 0; y < a.height; y++) {
    uint32_t *q = out + (size_t)(m.up ? a.height - 1 - y : y) * a.width;
    size_t at = m.pixels + y * row;
    for (uint32_t x = 0; x < a.width; x++) {
      if (m.bits <= 8) {
        size_t p = at + (size_t)x * m.bits / 8;
        uint32_t i = p < n ? b[p] >> (8 - m.bits - x * m.bits % 8) & ((1u << m.bits) - 1) : 0;
        size_t c = m.table + (size_t)i * m.entry;
        q[x] = 0xFF000000 | (i < m.colours && c + 3 <= n ? (uint32_t)b[c + 2] << 16 | (uint32_t)b[c + 1] << 8 | b[c] : 0);
      } else {
        size_t p = at + (size_t)x * m.bits / 8;
        uint32_t v = p + m.bits / 8 > n ? 0 : m.bits == 16 ? u16(&f, p) : m.bits == 24 ? b[p] | (uint32_t)b[p + 1] << 8 | (uint32_t)b[p + 2] << 16 : u32(&f, p);
        q[x] = premultiplied(masked(v, m.masks[0]), masked(v, m.masks[1]), masked(v, m.masks[2]), a.alpha ? masked(v, m.masks[3]) : 255);
      }
    }
  }
  return APX_FLAT_OK;
}
uint8_t *apx_bmp_make(const uint32_t *pixels, const ApxFlat *f, size_t *n) {
  uint32_t head = f->alpha ? 108 : 40, bytes = f->alpha ? 4 : 3;
  size_t row = ((size_t)f->width * bytes + 3) & ~(size_t)3, from = 14 + head, all = from + row * f->height;
  uint8_t *b = all > UINT32_MAX ? NULL : calloc(1, all);
  if (!b) return NULL;
  b[0] = 'B', b[1] = 'M';
  le(le(le(b + 2, (uint32_t)all, 4), 0, 4), (uint32_t)from, 4);
  uint8_t *p = le(le(le(b + 14, head, 4), f->width, 4), f->height, 4);
  p = le(le(le(le(p, 1, 2), 8 * bytes, 2), f->alpha ? 3 : 0, 4), (uint32_t)(row * f->height), 4);
  p = le(le(p, 2835, 4), 2835, 4) + 8;  // 72 dots an inch, told for a metre
  if (f->alpha) memcpy(le(le(le(le(p, 0xFF0000, 4), 0xFF00, 4), 0xFF, 4), 0xFF000000, 4), "BGRs", 4);  // LCS_sRGB
  for (uint32_t y = 0; y < f->height; y++) {
    const uint32_t *q = pixels + (size_t)(f->height - 1 - y) * f->width;
    p = b + from + y * row;
    for (uint32_t x = 0; x < f->width; x++, q++, p += bytes) {
      uint32_t a = f->alpha ? *q >> 24 : 255;
      p[0] = (uint8_t)straight(*q & 255, a), p[1] = (uint8_t)straight(*q >> 8 & 255, a), p[2] = (uint8_t)straight(*q >> 16 & 255, a);
      if (f->alpha) p[3] = (uint8_t)a;
    }
  }
  *n = all;
  return b;
}
