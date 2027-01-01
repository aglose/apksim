#include "Raw.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct { const uint8_t *b; size_t n; bool big; } File;
static uint32_t u16(const File *f, size_t at) { return at + 2 > f->n ? 0 : f->big ? (uint32_t)f->b[at] << 8 | f->b[at + 1] : (uint32_t)f->b[at + 1] << 8 | f->b[at]; }
static uint32_t u32(const File *f, size_t at) { return f->big ? u16(f, at) << 16 | u16(f, at + 2) : u16(f, at + 2) << 16 | u16(f, at); }
enum { SUBFILE = 254, WIDTH = 256, HEIGHT = 257, BITS = 258, COMPRESSION = 259, PHOTOMETRIC = 262, MAKE = 271, MODEL = 272, STRIPS = 273, ORIENTATION = 274, SAMPLES = 277, ROWS = 278,
       COUNTS = 279, PLANAR = 284, TILE_WIDTH = 322, TILE_HEIGHT = 323, TILES = 324, TILE_COUNTS = 325, SUBS = 330, FORMAT = 339, PATTERN_SIZE = 33421, PATTERN = 33422,
       VERSION = 50706, UNIQUE_MODEL = 50708, LAYOUT = 50711, LINEARIZATION = 50712, BLACK_SIZE = 50713, BLACK = 50714, WHITE = 50717, CROP_ORIGIN = 50719, CROP_SIZE = 50720,
       MATRIX1 = 50721, MATRIX2 = 50722, NEUTRAL = 50728, WHITE_XY = 50729, BASELINE = 50730, LIGHT1 = 50778, LIGHT2 = 50779, ACTIVE = 50829 };
enum { MOST_LISTS = 32, MOST_SAMPLES = 150000000 };

typedef struct { uint32_t type, count; size_t at; } Field;
static size_t type_size(uint32_t type) { static const uint8_t size[] = {0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8, 4}; return type < sizeof size ? size[type] : 0; }
static bool find(const File *f, size_t dir, uint32_t tag, Field *out) {
  uint32_t many = u16(f, dir);
  for (uint32_t i = 0; i < many; i++) {
    size_t at = dir + 2 + 12 * (size_t)i;
    if (at + 12 > f->n) return false;
    if (u16(f, at) != tag) continue;
    *out = (Field){u16(f, at + 2), u32(f, at + 4), at + 8};
    size_t size = type_size(out->type);
    if (!size || !out->count) return false;
    if (size * out->count > 4) out->at = u32(f, at + 8);
    return out->at < f->n && size * (uint64_t)out->count <= f->n - out->at;
  }
  return false;
}
static double value(const File *f, const Field *d, uint32_t i) {
  if (i >= d->count) return 0;
  size_t at = d->at + i * type_size(d->type);
  switch (d->type) {
    case 1: case 7: return f->b[at];
    case 6: return (int8_t)f->b[at];
    case 3: return u16(f, at);
    case 8: return (int16_t)u16(f, at);
    case 4: case 13: return u32(f, at);
    case 9: return (int32_t)u32(f, at);
    case 5: { uint32_t below = u32(f, at + 4); return below ? (double)u32(f, at) / below : 0; }
    case 10: { int32_t below = (int32_t)u32(f, at + 4); return below ? (double)(int32_t)u32(f, at) / below : 0; }
    default: return 0;
  }
}
static uint32_t whole(const File *f, size_t dir, uint32_t tag, uint32_t i, uint32_t usual) {
  Field d;
  if (!find(f, dir, tag, &d) || i >= d.count) return usual;
  double v = value(f, &d, i);
  return v >= 0 && v <= UINT32_MAX ? (uint32_t)v : usual;
}
static void text(const File *f, size_t dir, uint32_t tag, char out[64]) {
  Field d;
  if (!find(f, dir, tag, &d) || d.type != 2) return;
  size_t n = d.count < 63 ? d.count : 63, i = 0;
  for (; i < n && f->b[d.at + i] >= ' ' && f->b[d.at + i] < 127; i++) out[i] = (char)f->b[d.at + i];
  out[i] = 0;
}

// ---- Lossless JPEG: T.81, process 14 ----
typedef struct { bool there; uint8_t length[65536]; uint8_t size[65536]; } Table;  // by the next 16 bits
typedef struct { const uint8_t *b; size_t n, at; uint64_t bits; int have; } Bits;
static void more(Bits *s) {
  while (s->have <= 48) {
    uint32_t c = 0;
    if (s->at < s->n) {
      c = s->b[s->at];
      if (c == 0xFF && s->at + 1 < s->n && s->b[s->at + 1]) c = 0;  // a marker: nothing comes behind it before a restart
      else s->at += c == 0xFF ? 2 : 1;
    }
    s->bits = s->bits << 8 | c, s->have += 8;
  }
}
static uint32_t take(Bits *s, int n) {
  if (!n) return 0;
  s->have -= n;
  return (uint32_t)(s->bits >> s->have) & ((1u << n) - 1);
}
static bool jpeg(const uint8_t *b, size_t n, uint16_t *out, uint32_t row, uint32_t rows) {  // row: samples of one
  Table *tables = calloc(4, sizeof *tables);
  if (!tables) return false;
  uint32_t width = 0, height = 0, parts = 0, precision = 0, restart = 0;
  uint8_t names[4] = {0};
  bool done = false;
  size_t at = 2;
  if (n < 4 || b[0] != 0xFF || b[1] != 0xD8) goto end;
  while (at + 4 <= n) {
    if (b[at] != 0xFF) goto end;
    uint8_t mark = b[at + 1];
    if (mark == 0xFF) { at++; continue; }
    size_t size = (size_t)b[at + 2] << 8 | b[at + 3];
    const uint8_t *p = b + at + 4;
    if (size < 2 || size > n - at - 2) goto end;
    size_t left = size - 2;
    at += 2 + size;
    if (mark == 0xC4) {
      while (left >= 17) {
        int which = p[0] & 15, many = 0;
        for (int i = 1; i <= 16; i++) many += p[i];
        if (which > 3 || many > 17 || left < 17 + (size_t)many) goto end;
        Table *t = &tables[which];
        memset(t, 0, sizeof *t), t->there = true;
        uint32_t code = 0;
        for (int l = 1, k = 0; l <= 16; l++) {
          for (int i = 0; i < p[l]; i++, k++) {
            uint32_t span = 1u << (16 - l);
            if (code + span > 65536 || p[17 + k] > 16) goto end;
            memset(t->length + code, l, span), memset(t->size + code, p[17 + k], span);
            code += span;
          }
        }
        p += 17 + many, left -= 17 + (size_t)many;
      }
    } else if (mark == 0xC3) {
      if (left < 6) goto end;
      precision = p[0], height = (uint32_t)p[1] << 8 | p[2], width = (uint32_t)p[3] << 8 | p[4], parts = p[5];
      if (precision < 2 || precision > 16 || !parts || parts > 4 || left < 6 + 3 * (size_t)parts || !width || !height) goto end;
      for (uint32_t i = 0; i < parts; i++) {
        names[i] = p[6 + 3 * i];
        if (p[7 + 3 * i] != 0x11) goto end;
      }
    } else if (mark == 0xDD) {
      if (left < 2) goto end;
      restart = (uint32_t)p[0] << 8 | p[1];
    } else if (mark == 0xDA) {
      if (!width || left < 4 + 2 * (size_t)parts || p[0] != parts) goto end;
      const Table *of[4];
      for (uint32_t i = 0; i < parts; i++) {
        of[i] = &tables[p[2 + 2 * i] >> 4 & 3];
        if (p[1 + 2 * i] != names[i] || !of[i]->there) goto end;
      }
      int predictor = p[1 + 2 * parts], low = p[3 + 2 * parts] & 15;
      if (predictor < 1 || predictor > 7 || low >= (int)precision || (uint64_t)width * parts * height > (uint64_t)row * rows) goto end;
      // The rows of the JPEG need not be those of the picture: its samples are taken as they come.
      uint32_t line = width * parts, since = 0;
      Bits s = {b, n, at, 0, 0};
      uint16_t *above = NULL, *here = out;
      bool first = true;
      for (uint32_t y = 0; y < height; y++, above = here, here += line)
        for (uint32_t x = 0; x < width; x++, since++) {
          if (restart && since == restart) {  // whole rows, as the standard wants
            s.bits = 0, s.have = 0, since = 0, first = true;
            while (s.at + 1 < n && !(b[s.at] == 0xFF && b[s.at + 1] >= 0xD0 && b[s.at + 1] <= 0xD7)) s.at++;
            s.at += 2;
          }
          for (uint32_t c = 0; c < parts; c++) {
            uint16_t *q = here + x * parts + c;
            more(&s);
            uint32_t next = (uint32_t)(s.bits >> (s.have - 16)) & 0xFFFF;
            int length = of[c]->length[next], size = of[c]->size[next];
            if (!length) goto end;
            s.have -= length;
            int32_t d = 0;
            if (size == 16) d = 32768;
            else if (size) {
              d = (int32_t)take(&s, size);
              if (d < 1 << (size - 1)) d -= (1 << size) - 1;
            }
            int32_t a = x ? q[-(long)parts] : 0, up = above ? above[x * parts + c] : 0, corner = above && x ? above[(x - 1) * parts + c] : 0, guess;
            if (first && !x) guess = 1 << (precision - (uint32_t)low - 1);
            else if (first) guess = a;
            else if (!x) guess = up;
            else
              switch (predictor) {
                case 1: guess = a; break;
                case 2: guess = up; break;
                case 3: guess = corner; break;
                case 4: guess = a + up - corner; break;
                case 5: guess = a + ((up - corner) >> 1); break;
                case 6: guess = up + ((a - corner) >> 1); break;
                default: guess = (a + up) >> 1;
              }
            *q = (uint16_t)(guess + d);
          }
          if (x + 1 == width) first = false;
        }
      if (low) for (size_t i = 0; i < (size_t)line * height; i++) out[i] = (uint16_t)(out[i] << low);
      done = true;
      goto end;
    }
  }
end:
  free(tables);
  return done;
}

// ---- The file ----
static bool pieces(const File *f, size_t dir, ApxRaw *r, uint32_t bits, uint32_t packed) {
  Field where, size;
  bool tiles = find(f, dir, TILES, &where);
  if (!tiles && !find(f, dir, STRIPS, &where)) return false;
  if (!find(f, dir, tiles ? TILE_COUNTS : COUNTS, &size)) return false;
  uint32_t w = tiles ? whole(f, dir, TILE_WIDTH, 0, 0) : r->width, h = tiles ? whole(f, dir, TILE_HEIGHT, 0, 0) : whole(f, dir, ROWS, 0, r->height);
  if (!tiles && h > r->height) h = r->height;
  if (!w || !h || w > r->width + 65536 || h > r->height + 65536 || (uint64_t)w * h * r->planes > MOST_SAMPLES) return false;
  uint32_t across = (r->width + w - 1) / w, down = (r->height + h - 1) / h, row = w * r->planes;
  if ((uint64_t)across * down > where.count || (uint64_t)across * down > size.count || (uint64_t)across * down > (packed == 7 ? 16384 : 65536)) return false;
  uint16_t *piece = malloc((size_t)row * h * 2);
  if (!piece) return false;
  bool any = false;
  for (uint32_t i = 0; i < across * down; i++) {
    size_t at = (size_t)value(f, &where, i), n = (size_t)value(f, &size, i);
    if (at >= f->n) continue;
    if (n > f->n - at) n = f->n - at;
    memset(piece, 0, (size_t)row * h * 2);
    if (packed == 7) { if (!jpeg(f->b + at, n, piece, row, h)) continue; }
    else {
      size_t bytes = ((size_t)row * bits + 7) / 8;
      for (uint32_t y = 0; y < h && (y + 1) * bytes <= n; y++) {
        const uint8_t *p = f->b + at + y * bytes;
        for (uint32_t x = 0; x < row; x++) {
          if (bits == 16) piece[y * row + x] = (uint16_t)u16(f, at + y * bytes + 2 * (size_t)x);
          else {  // the upper bits first, whatever the order of the bytes
            size_t bit = (size_t)x * bits;
            uint32_t v = 0;
            for (int k = 0; k < 3; k++) v = v << 8 | (bit / 8 + (size_t)k < bytes ? p[bit / 8 + (size_t)k] : 0);
            piece[y * row + x] = (uint16_t)(v >> (24 - bit % 8 - bits) & ((1u << bits) - 1));
          }
        }
      }
    }
    any = true;
    uint32_t x0 = i % across * w, y0 = i / across * h, take = (r->width - x0 < w ? r->width - x0 : w) * r->planes;
    for (uint32_t y = 0; y < h && y0 + y < r->height; y++)
      memcpy(r->samples + ((size_t)(y0 + y) * r->width + x0) * r->planes, piece + (size_t)y * row, (size_t)take * 2);
  }
  free(piece);
  return any;
}
static void numbers(const File *f, size_t dir, uint32_t tag, float *out, uint32_t many) {
  Field d;
  if (find(f, dir, tag, &d) && d.count >= many) for (uint32_t i = 0; i < many; i++) out[i] = (float)value(f, &d, i);
}
ApxRawResult apx_raw_read(const uint8_t *b, size_t n, ApxRaw *r, bool pixels) {
  memset(r, 0, sizeof *r);
  if (n < 16 || (memcmp(b, "II*\0", 4) && memcmp(b, "MM\0*", 4))) return APX_RAW_NONE;
  File f = {b, n, b[0] == 'M'};
  size_t lists[MOST_LISTS], first = u32(&f, 4), chosen = 0;
  int many = 0;
  Field d;
  if (!find(&f, first, VERSION, &d)) return find(&f, first, SUBS, &d) || whole(&f, first, PHOTOMETRIC, 0, 0) == 32803 ? APX_RAW_OTHER : APX_RAW_NONE;
  lists[many++] = first;
  for (int i = 0; i < many; i++)  // the one with the greatest picture of the sensor's values
    if (find(&f, lists[i], SUBS, &d)) for (uint32_t k = 0; k < d.count && many < MOST_LISTS; k++) {
      size_t at = (size_t)value(&f, &d, k);
      bool known = !at || at >= n;
      for (int j = 0; j < many; j++) known = known || lists[j] == at;
      if (!known) lists[many++] = at;
    }
  uint64_t most = 0, seen = 0;
  for (int i = 0; i < many; i++) {
    uint32_t sort = whole(&f, lists[i], PHOTOMETRIC, 0, 0), packed = whole(&f, lists[i], COMPRESSION, 0, 1);
    uint64_t area = (uint64_t)whole(&f, lists[i], WIDTH, 0, 0) * whole(&f, lists[i], HEIGHT, 0, 0);
    if ((sort == 32803 || sort == 34892) && !(whole(&f, lists[i], SUBFILE, 0, 0) & 1) && area > most) most = area, chosen = lists[i];
    if (sort == 6 && packed == 7 && area >= seen && whole(&f, lists[i], STRIPS, 0, 0) && !whole(&f, lists[i], STRIPS, 1, 0)) {
      size_t at = whole(&f, lists[i], STRIPS, 0, 0), size = whole(&f, lists[i], COUNTS, 0, 0);
      if (at < n && size <= n - at) seen = area, r->preview = at, r->preview_size = size;
    }
  }
  text(&f, first, MAKE, r->make), text(&f, first, *r->make || find(&f, first, MODEL, &d) ? MODEL : UNIQUE_MODEL, r->model);
  r->turn = (int)whole(&f, first, ORIENTATION, 0, 1);
  if (r->turn < 1 || r->turn > 8) r->turn = 1;
  if (!chosen) return APX_RAW_BROKEN;
  bool mosaic = whole(&f, chosen, PHOTOMETRIC, 0, 0) == 32803;
  uint32_t bits = whole(&f, chosen, BITS, 0, 16), packed = whole(&f, chosen, COMPRESSION, 0, 1);
  r->width = whole(&f, chosen, WIDTH, 0, 0), r->height = whole(&f, chosen, HEIGHT, 0, 0), r->planes = whole(&f, chosen, SAMPLES, 0, 1);
  if (!r->width || !r->height || (uint64_t)r->width * r->height > MOST_SAMPLES || (uint64_t)r->width * r->height * r->planes > MOST_SAMPLES) return APX_RAW_BROKEN;
  if ((packed != 1 && packed != 7) || r->planes != (mosaic ? 1 : 3) || bits < 8 || bits > 16 || whole(&f, chosen, PLANAR, 0, 1) != 1 || whole(&f, chosen, FORMAT, 0, 1) != 1 ||
      whole(&f, chosen, LAYOUT, 0, 1) != 1) return APX_RAW_OTHER;
  r->across = r->down = 1;
  if (mosaic) {
    r->down = whole(&f, chosen, PATTERN_SIZE, 0, 0), r->across = whole(&f, chosen, PATTERN_SIZE, 1, 0);
    if (!r->across || !r->down || r->across > 8 || r->down > 8 || !find(&f, chosen, PATTERN, &d) || d.count < r->across * r->down) return APX_RAW_BROKEN;
    for (uint32_t i = 0; i < r->across * r->down; i++) {
      r->pattern[i] = (uint8_t)value(&f, &d, i);
      if (r->pattern[i] > 2) return APX_RAW_OTHER;
    }
  }
  uint32_t area[4] = {whole(&f, chosen, ACTIVE, 0, 0), whole(&f, chosen, ACTIVE, 1, 0), whole(&f, chosen, ACTIVE, 2, r->height), whole(&f, chosen, ACTIVE, 3, r->width)};
  if (area[0] >= area[2] || area[1] >= area[3] || area[2] > r->height || area[3] > r->width) return APX_RAW_BROKEN;
  r->top = area[0], r->left = area[1];
  uint32_t w = r->wide = area[3] - area[1], h = r->high = area[2] - area[0];
  uint32_t crop[4] = {whole(&f, chosen, CROP_ORIGIN, 0, 0), whole(&f, chosen, CROP_ORIGIN, 1, 0), whole(&f, chosen, CROP_SIZE, 0, w), whole(&f, chosen, CROP_SIZE, 1, h)};
  if (crop[0] >= w || crop[1] >= h) crop[0] = crop[1] = 0;
  if (!crop[2] || crop[2] > w - crop[0]) crop[2] = w - crop[0];
  if (!crop[3] || crop[3] > h - crop[1]) crop[3] = h - crop[1];
  memcpy(r->crop, crop, sizeof crop);
  r->black_down = whole(&f, chosen, BLACK_SIZE, 0, 1), r->black_across = whole(&f, chosen, BLACK_SIZE, 1, 1);
  if (!r->black_down || !r->black_across || r->black_down > 8 || r->black_across > 8) r->black_down = r->black_across = 1;
  if (find(&f, chosen, BLACK, &d) && d.count >= r->black_down * r->black_across * r->planes)
    for (uint32_t i = 0; i < r->black_down * r->black_across * r->planes; i++) r->black[i / r->planes][i % r->planes] = (float)value(&f, &d, i);
  for (uint32_t i = 0; i < 3; i++) r->white[i] = (float)whole(&f, chosen, WHITE, i < r->planes ? i : 0, whole(&f, chosen, WHITE, 0, (1u << bits) - 1));
  for (int i = 0; i < 3; i++) r->neutral[i] = 1;
  numbers(&f, first, NEUTRAL, r->neutral, 3);
  // The matrix for daylight (EXIF's light 21), of the two that there may be.
  bool second = find(&f, first, MATRIX2, &d) && d.count == 9 && whole(&f, first, LIGHT1, 0, 0) != 21;
  r->has_matrix = find(&f, first, second ? MATRIX2 : MATRIX1, &d) && d.count == 9;
  if (r->has_matrix) numbers(&f, first, second ? MATRIX2 : MATRIX1, r->matrix, 9);
  float xy[2] = {0, 0};
  numbers(&f, first, WHITE_XY, xy, 2);
  if (r->has_matrix && xy[1] > 0 && !find(&f, first, NEUTRAL, &d))
    for (int i = 0; i < 3; i++) r->neutral[i] = (r->matrix[3 * i] * xy[0] + r->matrix[3 * i + 1] * xy[1] + r->matrix[3 * i + 2] * (1 - xy[0] - xy[1])) / xy[1];
  numbers(&f, first, BASELINE, &r->baseline, 1);
  for (int i = 0; i < 3; i++) if (!(r->neutral[i] > 1e-4f && r->neutral[i] < 1e4f)) r->neutral[0] = r->neutral[1] = r->neutral[2] = 1;
  if (!(fabsf(r->baseline) < 20)) r->baseline = 0;
  if (!pixels) return APX_RAW_OK;
  r->samples = calloc((size_t)r->width * r->height * r->planes, 2);
  if (!r->samples || !pieces(&f, chosen, r, bits, packed)) {
    free(r->samples), r->samples = NULL;
    return packed == 7 ? APX_RAW_OTHER : APX_RAW_BROKEN;
  }
  if (find(&f, chosen, LINEARIZATION, &d) && d.type == 3)
    for (size_t i = 0; i < (size_t)r->width * r->height * r->planes; i++) {
      uint32_t k = r->samples[i] < d.count ? r->samples[i] : d.count - 1;
      r->samples[i] = (uint16_t)u16(&f, d.at + 2 * (size_t)k);
    }
  return APX_RAW_OK;
}
static float level(const ApxRaw *r, long x, long y, uint32_t plane, uint32_t colour) {
  float black = r->black[(uint32_t)y % r->black_down * r->black_across + (uint32_t)x % r->black_across][plane], white = r->white[colour];
  float v = r->samples[((size_t)(y + r->top) * r->width + (size_t)(x + r->left)) * r->planes + plane];
  return white > black ? (v - black) / (white - black) : 0;
}
void apx_raw_at(const ApxRaw *r, long x, long y, float out[3]) {
  x += r->crop[0], y += r->crop[1];
  long w = r->wide, h = r->high;
  x = x < 0 ? 0 : x >= w ? w - 1 : x, y = y < 0 ? 0 : y >= h ? h - 1 : y;
  if (r->planes == 3) {
    for (uint32_t c = 0; c < 3; c++) out[c] = level(r, x, y, c, c);
    return;
  }
  uint32_t own = r->pattern[(uint32_t)y % r->down * r->across + (uint32_t)x % r->across];
  out[0] = out[1] = out[2] = 0;
  out[own] = level(r, x, y, 0, own);
  for (uint32_t c = 0; c < 3; c++) {
    if (c == own) continue;
    float sum = 0;
    int many = 0;
    for (long reach = 1; reach <= 3 && !many; reach++)  // the nearest ones that have it
      for (long j = -reach; j <= reach; j++)
        for (long i = -reach; i <= reach; i++) {
          long u = x + i, v = y + j;
          if (u < 0 || v < 0 || u >= w || v >= h || r->pattern[(uint32_t)v % r->down * r->across + (uint32_t)u % r->across] != c) continue;
          sum += level(r, u, v, 0, c), many++;
        }
    if (many) out[c] = sum / many;
  }
}
