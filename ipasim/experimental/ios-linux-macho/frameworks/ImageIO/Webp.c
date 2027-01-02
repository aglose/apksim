// WebP's container (RFC 9649): which frames there are and where. Their pixels are decoded by the host's libwebp (runtime/webp.c).
#include <stdlib.h>
#include <string.h>
#include "Gif.h"

int apx_webp_read(const uint8_t *bytes, size_t len, int width, int height, uint8_t *bgra);  // apx.h, which tests/resources_fuzz.c does without

static uint32_t le24(const uint8_t *p) { return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16; }
static uint32_t le32(const uint8_t *p) { return le24(p) | (uint32_t)p[3] << 24; }

// What the first bytes of the chunk VP8 or VP8L at `p` say of their picture; there are n.
static bool stream_size(const uint8_t *p, size_t n, ApxFrame *f) {
  if (n >= 18 && !memcmp(p, "VP8 ", 4) && !(p[8] & 1) && !memcmp(p + 11, "\x9D\x01\x2A", 3)) {
    f->w = (p[14] | p[15] << 8) & 0x3FFF, f->h = (p[16] | p[17] << 8) & 0x3FFF;
  } else if (n >= 13 && !memcmp(p, "VP8L", 4) && p[8] == 0x2F) {
    uint32_t v = le32(p + 9);
    f->w = (int)(v & 0x3FFF) + 1, f->h = (int)(v >> 14 & 0x3FFF) + 1;
    if (v >> 28 & 1) f->opaque = false;
  } else {
    return false;
  }
  return f->w && f->h;
}
// The picture among the chunks from `at` to `end`: its own, and before it one with its alpha.
static bool find_stream(const uint8_t *b, size_t at, size_t end, ApxFrame *f) {
  f->from = 0, f->opaque = true;
  while (end - at >= 8) {
    size_t n = le32(b + at + 4), left = end - at - 8, whole = n + (n & 1);
    if (!memcmp(b + at, "ALPH", 4) && !f->from) f->from = at, f->opaque = false;
    if (!memcmp(b + at, "VP8", 3) && b[at + 3] != 'X') {
      if (!f->from) f->from = at;
      f->to = at + 8 + (n < left ? n : left), f->whole = n <= left;
      return stream_size(b + at, end - at, f);
    }
    if (whole > left) break;
    at += 8 + whole;
  }
  return false;
}

void ApxWebpScan(ApxMovie *m) {
  const uint8_t *b = m->data;
  size_t end = m->length, at = 12;
  if (le32(b + 4) < end - 8) end = le32(b + 4) + 8;
  if (end < 30) return;
  bool extended = !memcmp(b + 12, "VP8X", 4);
  if (extended) {
    m->width = (int)le24(b + 24) + 1, m->height = (int)le24(b + 27) + 1;
    m->animated = b[20] & 2;
  }
  if (!m->animated) {
    ApxFrame f = {.after = APX_KEEP};
    if (!find_stream(b, 12, end, &f)) return;
    if (extended && (f.w != m->width || f.h != m->height)) return;
    m->width = f.w, m->height = f.h;
    ApxMovieAdd(m, &f);
    return;
  }
  while (end - at >= 8) {
    size_t n = le32(b + at + 4), left = end - at - 8, whole = n + (n & 1);
    const uint8_t *p = b + at + 8;
    if (!memcmp(b + at, "ANIM", 4) && n >= 6 && left >= 6) m->loops = p[4] | p[5] << 8;  // its colour of the ground may be left alone, as the format says
    if (!memcmp(b + at, "ANMF", 4) && n >= 16 && left >= 16) {
      ApxFrame f = {0};
      bool found = find_stream(b, at + 24, at + 8 + (n < left ? n : left), &f);
      f.x = (int)le24(p) * 2, f.y = (int)le24(p + 3) * 2;
      f.delay = le24(p + 12) / 1000., f.blend = !(p[15] & 2), f.after = p[15] & 1 ? APX_CLEAR : APX_KEEP;
      if (found && f.w == (int)le24(p + 6) + 1 && f.h == (int)le24(p + 9) + 1 && f.x + f.w <= m->width && f.y + f.h <= m->height && !ApxMovieAdd(m, &f)) return;
    }
    if (whole > left) break;
    at += 8 + whole;
  }
}

// What a file says beside its picture, as a chunk of that name; NULL when it has none.
const uint8_t *ApxWebpChunk(const uint8_t *b, size_t length, const char *name, size_t *n) {
  for (size_t at = 12; length > at && length - at >= 8;) {
    size_t size = le32(b + at + 4), left = length - at - 8;
    if (size > left) break;
    if (!memcmp(b + at, name, 4)) return *n = size, b + at + 8;
    if (size + (size & 1) > left) break;
    at += 8 + size + (size & 1);
  }
  return NULL;
}

int ApxWebpFrameDraw(const ApxMovie *m, const ApxFrame *f, uint32_t *canvas) {
  if (!f->whole) return 0;
  uint8_t *all = malloc((size_t)f->w * (size_t)f->h * 4);
  if (!all) return -1;
  if (!apx_webp_read(m->data + f->from, f->to - f->from, f->w, f->h, all)) return free(all), 0;
  for (int y = 0; y < f->h; y++) {
    const uint8_t *p = all + (size_t)y * (size_t)f->w * 4;
    uint32_t *to = canvas + (size_t)(f->y + y) * (size_t)m->width + f->x;
    for (int x = 0; x < f->w; x++, p += 4) {
      uint32_t c = ApxPremultiplied(le32(p));
      to[x] = f->blend ? ApxOver(c, to[x]) : c;
    }
  }
  free(all);
  return f->h;
}
