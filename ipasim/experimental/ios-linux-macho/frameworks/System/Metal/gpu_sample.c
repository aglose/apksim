// Textures as shaders read them: filters, levels, what lies beyond the edge, the faces of a cube, comparisons of depths.
// The rules are those of the Metal Shading Language Specification (chapters 2.9, 2.10 and 6.12) and the ones that all such interfaces share.
#include <math.h>
#include <string.h>
#include "gpu.h"

enum { CLAMP, MIRROR_ONCE, REPEAT, MIRROR, ZERO, BORDER };

bool apxg_compare(int f, float a, float b) {
  switch (f) {
    case 0: return false;
    case 1: return a < b;
    case 2: return a == b;
    case 3: return a <= b;
    case 4: return a > b;
    case 5: return a != b;
    case 6: return a >= b;
    default: return true;
  }
}
void apxg_swizzle(const GxTexture *t, GxColor *c) {
  GxColor in = *c;
  for (int k = 0; k < 4; k++) {
    int s = t->swizzle[k];
    if (s > 1) c->u[k] = in.u[s - 2];
    else if (t->format->cls == GX_FLOAT) c->f[k] = (float)s;
    else c->u[k] = (uint32_t)s;
  }
}
static void blank(const GxTexture *t, const GxSampler *s, int mode, GxColor *out) {
  bool white = mode == BORDER && s->border == 2, solid = mode == BORDER && s->border;
  if (t->format->cls == GX_FLOAT) out->f[0] = out->f[1] = out->f[2] = white, out->f[3] = solid;
  else out->u[0] = out->u[1] = out->u[2] = white, out->u[3] = solid;
}
// The pixel at `i` along an edge of n, or -1 where there is none.
static int wrapped(int mode, int i, int n) {
  switch (mode) {
    case CLAMP: return i < 0 ? 0 : i >= n ? n - 1 : i;
    case MIRROR_ONCE: i = i < 0 ? -1 - i : i; return i >= n ? n - 1 : i;
    case REPEAT: i %= n; return i < 0 ? i + n : i;
    case MIRROR: i %= 2 * n; if (i < 0) i += 2 * n; return i < n ? i : 2 * n - 1 - i;
    default: return i < 0 || i >= n ? -1 : i;
  }
}
static int whole(float v) {
  uint32_t bits;
  memcpy(&bits, &v, 4);
  if (bits < 0x4e000000) return (int)v;  // 0 up to 2 to the 29th
  return v > -1e9f && v < 1e9f ? (int)floorf(v) : v >= 1e9f ? 1000000000 : -1000000000;
}

// The direction of a cube's coordinates: its face, and where on it, 0...1. The faces are +x, -x, +y, -y, +z, -z.
static int face_of(const float d[3], float *s, float *t) {
  float x = d[0], y = d[1], z = d[2], ax = fabsf(x), ay = fabsf(y), az = fabsf(z), m, u, v;
  int face;
  if (ax >= ay && ax >= az) face = x < 0, m = ax, u = x < 0 ? z : -z, v = -y;
  else if (ay >= az) face = 2 + (y < 0), m = ay, u = x, v = y < 0 ? -z : z;
  else face = 4 + (z < 0), m = az, u = z < 0 ? -x : x, v = -y;
  if (!(m > 0)) m = 1;
  *s = (u / m + 1) * 0.5f;
  *t = (v / m + 1) * 0.5f;
  return face;
}
static bool is_cube(const GxTexture *t) { return t->type == GX_CUBE || t->type == GX_CUBE_ARRAY; }
static int dims(const GxTexture *t) { return t->type == GX_3D ? 3 : t->type == GX_1D || t->type == GX_1D_ARRAY || t->type == GX_BUFFER ? 1 : 2; }

typedef struct {
  const GxTexture *t;
  const GxSampler *s;
  unsigned level, slice;
  int n[3], dims, mode[3];
} Look;
static Look look_at(const GxTexture *t, const GxSampler *s, unsigned level, uint32_t slice) {
  Look k = {t, s, level, slice, {(int)apxg_mip(t->width, level), (int)apxg_mip(t->height, level), (int)apxg_mip(t->depth, level)}, dims(t), {s->wrap[0], s->wrap[1], s->wrap[2]}};
  if (is_cube(t)) k.mode[0] = k.mode[1] = CLAMP;  // the edge of a face goes on in the same face, not in the next one
  return k;
}
// The pixel there; false: beyond the edge, and *out what stands there.
static bool texel(const Look *k, const int at[3], GxColor *out) {
  int p[3] = {0, 0, 0};
  for (int d = 0; d < k->dims; d++) {
    p[d] = wrapped(k->mode[d], at[d], k->n[d]);
    if (p[d] < 0) { blank(k->t, k->s, k->mode[d], out); return false; }
  }
  apxg_load(k->t->format, apxg_texel(k->t, k->level, (uint32_t)p[0], (uint32_t)p[1], k->t->type == GX_3D ? (uint32_t)p[2] : k->slice, 0), out);
  return true;
}
static void scaled(const Look *k, const float at[3], float out[3]) {
  for (int d = 0; d < 3; d++) out[d] = d >= k->dims ? 0 : k->s->pixels ? at[d] : at[d] * (float)k->n[d];
}
// The pixel before a place, and how far the place is from its middle to the next one's. So near to a middle that a byte would not show it, it is that
// pixel alone (our choice; processors have eight bits or so for this share): then a picture that is drawn at its own size costs one pixel each, not four.
static int between(float at, float *part) {
  float v = at - 0.5f;
  int i = whole(v);
  float w = v - (float)i;
  if (!(w >= 1 / 512.0f && w <= 1)) w = 0; else if (w > 1 - 1 / 512.0f) w = 0, i++;
  *part = w;
  return i;
}
static void sample_level(const Look *k, const float at[3], bool linear, const int offset[3], GxColor *out) {
  float p[3];
  int i[3];
  scaled(k, at, p);
  if (!linear || k->t->format->cls != GX_FLOAT) {
    for (int d = 0; d < 3; d++) i[d] = whole(p[d]) + (offset ? offset[d] : 0);
    texel(k, i, out);
    return;
  }
  float w[3] = {0, 0, 0};
  for (int d = 0; d < k->dims; d++) {
    i[d] = between(p[d], &w[d]);
    if (offset) i[d] += offset[d];
  }
  const GxFormat *f = k->t->format;
  if (k->dims == 2 && (f->number == 70 || f->number == 80) && i[0] >= 0 && i[1] >= 0 && i[0] < k->n[0] - 1 && i[1] < k->n[1] - 1) {  // what most are, by the same sums
    typedef float Four __attribute__((vector_size(16)));
    const uint8_t *from = apxg_texel(k->t, k->level, (uint32_t)i[0], (uint32_t)i[1], k->slice, 0);
    const size_t right = 4 * (size_t)k->t->samples, below = k->t->level[k->level].row;
    Four all = {0, 0, 0, 0};
#define ONE(place, share) do { const uint8_t *b = from + (place); all += (Four){gx_byte[b[0]], gx_byte[b[1]], gx_byte[b[2]], gx_byte[b[3]]} * (share); } while (0)
    ONE(0, (1 - w[0]) * (1 - w[1]));
    if (w[0] != 0) ONE(right, w[0] * (1 - w[1]));
    if (w[1] != 0) { ONE(below, (1 - w[0]) * w[1]); if (w[0] != 0) ONE(below + right, w[0] * w[1]); }
    const int red = f->bgra ? 2 : 0;
#undef ONE
    out->f[0] = all[red], out->f[1] = all[1], out->f[2] = all[2 - red], out->f[3] = all[3];
    return;
  }
  GxColor sum = {{0, 0, 0, 0}};
  for (int c = 0; c < 1 << k->dims; c++) {
    float share = 1;
    int q[3] = {0, 0, 0};
    for (int d = 0; d < k->dims; d++) q[d] = i[d] + (c >> d & 1), share *= c >> d & 1 ? w[d] : 1 - w[d];
    if (share == 0) continue;
    GxColor one;
    texel(k, q, &one);
    for (int n = 0; n < 4; n++) sum.f[n] += one.f[n] * share;
  }
  *out = sum;
}
// A row of samples from a picture of bytes with one level and no borders: true when it is one. Most are.
bool apxg_sample_row(const GxTexture *t, const GxSampler *s, int n, const uint8_t *mask, const float *x, const float *y, float *const out[4]) {
  typedef float Four __attribute__((vector_size(16)));
  if (!t || !s || t->type != GX_2D || t->samples != 1 || t->levels != 1 || t->swizzled || !t->level[0].data || s->min != s->mag || (t->format->number != 70 && t->format->number != 80) || s->wrap[0] == BORDER || s->wrap[1] == BORDER || s->wrap[0] == 4 || s->wrap[1] == 4) return false;
  const uint8_t *data = t->level[0].data;
  const size_t row = t->level[0].row;
  const int w = (int)t->width, h = (int)t->height, red = t->format->bgra ? 2 : 0;
  const float across = s->pixels ? 1 : (float)w, down = s->pixels ? 1 : (float)h;
  for (int i = 0; i < n; i++) {
    if (!mask[i]) continue;
    Four all;
    if (!s->mag) {
      const uint8_t *b = data + row * (size_t)wrapped(s->wrap[1], whole(y[i] * down), h) + 4 * (size_t)wrapped(s->wrap[0], whole(x[i] * across), w);
      all = (Four){gx_byte[b[0]], gx_byte[b[1]], gx_byte[b[2]], gx_byte[b[3]]};
    } else {
      float wx, wy;
      int left = between(x[i] * across, &wx), top = between(y[i] * down, &wy), right = left + 1, below = top + 1;
      if (left < 0 || right >= w) left = wrapped(s->wrap[0], left, w), right = wrapped(s->wrap[0], right, w);
      if (top < 0 || below >= h) top = wrapped(s->wrap[1], top, h), below = wrapped(s->wrap[1], below, h);
      const uint8_t *a = data + row * (size_t)top, *z = data + row * (size_t)below;
      all = (Four){0, 0, 0, 0};
#define PIXEL(b) (Four){gx_byte[(b)[0]], gx_byte[(b)[1]], gx_byte[(b)[2]], gx_byte[(b)[3]]}
#define ONE(from, share) all += PIXEL(from) * (share)
      if (wx == 0 && wy == 0) { const uint8_t *b = a + 4 * (size_t)left; for (int k = 0; k < 4; k++) if (out[k]) out[k][i] = gx_byte[b[k == 0 ? red : k == 2 ? 2 - red : k]]; continue; }
      else {
        ONE(a + 4 * (size_t)left, (1 - wx) * (1 - wy));
        if (wx != 0) ONE(a + 4 * (size_t)right, wx * (1 - wy));
        if (wy != 0) { ONE(z + 4 * (size_t)left, (1 - wx) * wy); if (wx != 0) ONE(z + 4 * (size_t)right, wx * wy); }
      }
#undef ONE
#undef PIXEL
    }
    for (int k = 0; k < 4; k++) if (out[k]) out[k][i] = all[k == 0 ? red : k == 2 ? 2 - red : k];
  }
  return true;
}
static void faced(const GxTexture *t, const float at[3], uint32_t *slice, float on[3]) {
  if (is_cube(t)) {
    *slice = *slice * 6 + (uint32_t)face_of(at, &on[0], &on[1]);
    on[2] = 0;
  } else {
    memcpy(on, at, 3 * sizeof *on);
  }
  uint32_t n = t->slices;
  if (*slice >= n) *slice = n ? n - 1 : 0;
}
void apxg_sample(const GxTexture *t, const GxSampler *s, const float at[3], uint32_t slice, float lod, const int offset[3], GxColor *out) {
  if (!t || !t->level[0].data || t->format->block_w > 1) { memset(out, 0, sizeof *out); return; }
  float on[3];
  faced(t, at, &slice, on);
  lod += s->lod_bias;
  if (!(lod >= s->lod_min)) lod = s->lod_min;  // also what is no number
  if (lod > s->lod_max) lod = s->lod_max;
  bool linear = lod > 0 ? s->min : s->mag;
  float top = (float)(t->levels - 1), l = s->mip ? fminf(fmaxf(lod, 0), top) : 0;
  unsigned level = s->mip == 1 ? (unsigned)(l + 0.5f) : (unsigned)l;
  Look k = look_at(t, s, level, slice);
  sample_level(&k, on, linear, offset, out);
  float part = s->mip == 2 ? l - (float)level : 0;
  if (part > 0 && t->format->cls == GX_FLOAT) {
    GxColor next;
    k = look_at(t, s, level + 1, slice);
    sample_level(&k, on, linear, offset, &next);
    for (int n = 0; n < 4; n++) out->f[n] += (next.f[n] - out->f[n]) * part;
  }
  if (t->swizzled) apxg_swizzle(t, out);
}
float apxg_sample_compare(const GxTexture *t, const GxSampler *s, const float at[3], uint32_t slice, float lod, const int offset[3], float reference) {
  if (!t || !t->level[0].data || t->format->block_w > 1) return 0;
  float on[3], p[3];
  faced(t, at, &slice, on);
  lod += s->lod_bias;
  if (!(lod >= s->lod_min)) lod = s->lod_min;
  unsigned level = s->mip ? (unsigned)(fminf(fmaxf(fminf(lod, s->lod_max), 0), (float)(t->levels - 1)) + 0.5f) : 0;
  Look k = look_at(t, s, level, slice);
  bool linear = lod > 0 ? s->min : s->mag;
  scaled(&k, on, p);
  float sum = 0, shift = linear ? 0.5f : 0;
  int x = whole(p[0] - shift), y = whole(p[1] - shift);
  float wx = linear ? p[0] - shift - (float)x : 0, wy = linear ? p[1] - shift - (float)y : 0;
  for (int c = 0; c < 4; c++) {  // each is compared, then they are mixed
    float share = (c & 1 ? wx : 1 - wx) * (c >> 1 ? wy : 1 - wy);
    if (!(share > 0)) continue;
    GxColor one;
    texel(&k, (int[3]){x + (c & 1) + (offset ? offset[0] : 0), y + (c >> 1) + (offset ? offset[1] : 0), 0}, &one);
    if (apxg_compare(s->compare, reference, one.f[0])) sum += share;
  }
  return sum;
}
void apxg_gather(const GxTexture *t, const GxSampler *s, const float at[3], uint32_t slice, const int offset[3], int component, const float *reference, GxColor *out) {
  static const int order[4][2] = {{0, 1}, {1, 1}, {1, 0}, {0, 0}};  // from the lower left, against the clock
  memset(out, 0, sizeof *out);
  if (!t || !t->level[0].data || t->format->block_w > 1) return;
  float on[3], p[3];
  faced(t, at, &slice, on);
  Look k = look_at(t, s, 0, slice);
  scaled(&k, on, p);
  int x = whole(p[0] - 0.5f) + (offset ? offset[0] : 0), y = whole(p[1] - 0.5f) + (offset ? offset[1] : 0);
  for (int c = 0; c < 4; c++) {
    GxColor one;
    texel(&k, (int[3]){x + order[c][0], y + order[c][1], 0}, &one);
    if (t->swizzled) apxg_swizzle(t, &one);
    if (reference) out->f[c] = apxg_compare(s->compare, *reference, one.f[0]);
    else out->u[c] = one.u[component & 3];
  }
}
float apxg_lod(const GxTexture *t, const GxSampler *s, const float dx[3], const float dy[3]) {
  if (!t) return 0;
  float x = 0, y = 0, size[3] = {(float)t->width, (float)t->height, (float)t->depth};
  if (is_cube(t)) size[0] = size[1] = size[2] = (float)t->width * 0.5f;  // near the middle of a face, where the greatest coordinate is 1
  for (int d = 0; d < (is_cube(t) ? 3 : dims(t)); d++) {
    float n = s->pixels ? 1 : size[d];
    x += dx[d] * n * dx[d] * n;
    y += dy[d] * n * dy[d] * n;
  }
  float most = fmaxf(x, y);
  return most > 0 ? 0.5f * log2f(most) : -INFINITY;
}
void apxg_read(const GxTexture *t, uint32_t x, uint32_t y, uint32_t z, uint32_t slice, unsigned level, unsigned sample, GxColor *out) {
  memset(out, 0, sizeof *out);
  if (!t || level >= t->levels || !t->level[level].data || t->format->block_w > 1 || sample >= t->samples || slice >= t->slices) return;
  if (x >= apxg_mip(t->width, level) || y >= apxg_mip(t->height, level) || z >= apxg_mip(t->depth, level)) return;
  apxg_load(t->format, apxg_texel(t, level, x, y, t->type == GX_3D ? z : slice, sample), out);
  if (t->swizzled) apxg_swizzle(t, out);
}
void apxg_write(const GxTexture *t, uint32_t x, uint32_t y, uint32_t z, uint32_t slice, unsigned level, const GxColor *in) {
  if (!t || level >= t->levels || !t->level[level].data || t->format->block_w > 1 || slice >= t->slices) return;
  if (x >= apxg_mip(t->width, level) || y >= apxg_mip(t->height, level) || z >= apxg_mip(t->depth, level)) return;
  apxg_store(t->format, apxg_texel(t, level, x, y, t->type == GX_3D ? z : slice, 0), in);
}
