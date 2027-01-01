// What a camera does to a picture after it is drawn, and how much of the light from all around reaches each place. All of it works on what is on the screen: colors and distances.
#include "Raster.h"
#include <dispatch/dispatch.h>
#include <float.h>
#include <stdlib.h>
#include <string.h>

static inline float clampf(float v, float low, float high) { return v < low ? low : v > high ? high : v; }
static inline float length2(V2 v) { return sqrtf(v.x * v.x + v.y * v.y); }
static inline int within(int i, int n) { return i < 0 ? 0 : i >= n ? n - 1 : i; }
static float noise(uint32_t x, uint32_t y, uint32_t seed) {  // from 0 to 1, always the same for the same three
  uint32_t h = x * 0x9E3779B1u ^ y * 0x85EBCA77u ^ seed * 0xC2B2AE3Du;
  h ^= h >> 15, h *= 0x2C1B3C6Du, h ^= h >> 12, h *= 0x297A2D39u, h ^= h >> 15;
  return (h >> 8) / 16777216.f;
}
float apx_away(const ApxFrame *f, float depth) {  // from the plane of the eye, of a depth as Raster.c has it
  if (depth == -FLT_MAX) return INFINITY;
  if (f->perspective) return depth > 0 ? 1 / depth : INFINITY;
  float z = f->projection.columns[2].z;
  return z != 0 ? -(-depth - f->projection.columns[3].z) / z : 0;
}

typedef struct {
  const ApxFrame *f;
  const V4 *from;
  V4 *to;
  const float *blur;  // of the focus: how many pixels a place spreads, positive behind what is sharp and negative before it
  const V2 *most;     // of each square of pixels and those around it: how far anything in it spreads (x), or moves
  int across, width, height;
} Pass;
enum { SQUARE = 32, FURTHEST = 64 };  // no blur reaches further than two squares

static V2 *spread_out(const V2 *own, int across, int down) {  // the furthest of the squares around each
  V2 *out = malloc((size_t)across * down * sizeof *out);
  for (int y = 0; out && y < down; y++)
    for (int x = 0; x < across; x++) {
      V2 best = {0, 0};
      for (int j = y - 2; j <= y + 2; j++)
        for (int i = x - 2; i <= x + 2; i++) {
          if (i < 0 || j < 0 || i >= across || j >= down) continue;
          V2 v = own[(size_t)j * across + i];
          int away = abs(i - x) > abs(j - y) ? abs(i - x) : abs(j - y);
          if (length2(v) > (away > 1 ? (away - 1) * SQUARE : 0) && length2(v) > length2(best)) best = v;
        }
      out[(size_t)y * across + x] = best;
    }
  return out;
}
static void focus_row(void *context, size_t y) {
  const Pass *p = context;
  const ApxEffects *e = p->f->effects;
  int n = e->focus_samples < 1 ? 1 : e->focus_samples > 128 ? 128 : e->focus_samples, w = p->width, h = p->height, blades = e->blades >= 3 && e->blades <= 16 ? e->blades : 0;
  for (int x = 0; x < w; x++) {
    size_t here = y * w + x;
    float reach = p->most[(y / SQUARE) * p->across + x / SQUARE].x, own = p->blur[here];
    V4 color = p->from[here];
    if (reach < 0.5f) { p->to[here] = color; continue; }
    V4 sum = {0, 0, 0, 0};
    float all = 0, turn = (x % 3 * 3 + y % 3) * (2 * (float)M_PI / 9), side = blades ? 2 * (float)M_PI / blades : 0;
    for (int i = 0; i < n; i++) {
      float r = reach * sqrtf((i + 0.5f) / n), a = i * 2.39996323f + turn;
      if (blades) r *= cosf(side / 2) / cosf(fmodf(a, side) - side / 2);  // the opening of the lens has corners
      int sx = within((int)lrintf(x + r * cosf(a)), w), sy = within((int)lrintf(y + r * sinf(a)), h);
      size_t there = (size_t)sy * w + sx;
      float c = p->blur[there];
      if (c > own && c > 0) c = fminf(c, fabsf(own));  // what is behind does not spread over what is before it
      c = fmaxf(fabsf(c), 0.5f);
      // a place gives its light to all that it spreads over
      float part = clampf(c - r + 0.5f, 0, 1) * reach * reach / (n * c * c);
      sum += p->from[there] * part, all += part;
    }
    p->to[here] = all >= 1 ? sum / all : sum + color * (1 - all);
  }
}
// Nine pixels in a square looked at different places: their mean hides which. What is sharp keeps out.
static void soften_row(void *context, size_t y) {
  const Pass *p = context;
  int w = p->width, h = p->height;
  for (int x = 0; x < w; x++) {
    size_t here = y * w + x;
    V4 sum = p->from[here];
    int all = 1;
    for (int k = 0; k < 9 && fabsf(p->blur[here]) > 1; k++) {
      int sx = x + k % 3 - 1, sy = (int)y + k / 3 - 1;
      size_t there = (size_t)sy * w + sx;
      if (k == 4 || sx < 0 || sy < 0 || sx >= w || sy >= h || fabsf(p->blur[there]) <= 1 || p->blur[there] > 0 != p->blur[here] > 0) continue;
      sum += p->from[there], all++;
    }
    p->to[here] = sum / all;
  }
}
static int focused(const ApxFrame *f, V4 **picture, V4 **spare, const float *depth) {
  const ApxEffects *e = f->effects;
  int w = f->width, h = f->height, across = (w + SQUARE - 1) / SQUARE, down = (h + SQUARE - 1) / SQUARE;
  float *blur = malloc((size_t)w * h * sizeof *blur), most = clampf(e->focus_most, 0, FURTHEST);
  V2 *own = calloc((size_t)across * down, sizeof *own), *all = NULL;
  if (blur && own) {
    for (int y = 0; y < h; y++)
      for (int x = 0; x < w; x++) {
        float d = apx_away(f, depth[(size_t)y * w + x]), b;
        if (e->focus == APX_LENS) b = isinf(d) ? e->focus_scale : d > 1e-6f ? e->focus_scale * (d - e->focus_at) / d : -most;
        else {
          float beyond = isinf(d) ? INFINITY : fabsf(d - e->focus_at) - e->focus_range / 2;
          b = beyond <= 0 ? 0 : most * (e->focus_soft > 1e-6f ? clampf(beyond / e->focus_soft, 0, 1) : 1);
          if (d < e->focus_at) b = -b;
        }
        blur[(size_t)y * w + x] = b = clampf(b, -most, most);
        V2 *square = own + (size_t)(y / SQUARE) * across + x / SQUARE;
        square->x = fmaxf(square->x, fabsf(b));
      }
    all = spread_out(own, across, down);
  }
  if (all) {
    Pass p = {.f = f, .from = *picture, .to = *spare, .blur = blur, .most = all, .across = across, .width = w, .height = h};
    dispatch_apply_f(h, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), &p, focus_row);
    p.from = p.to, p.to = *picture;
    dispatch_apply_f(h, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), &p, soften_row);
  }
  int done = all != NULL;
  free(blur), free(own), free(all);
  return done;
}

static inline V2 moved(const ApxFrame *f, int x, int y) {
  const ApxEffects *e = f->effects;
  V2 v = e->motion[(size_t)(y * e->motion_height / f->height) * e->motion_width + x * e->motion_width / f->width];
  float l = length2(v);
  return l > FURTHEST ? v * (FURTHEST / l) : v;
}
static void motion_row(void *context, size_t y) {
  const Pass *p = context;
  const ApxFrame *f = p->f;
  int w = p->width, h = p->height;
  for (int x = 0; x < w; x++) {
    size_t here = y * w + x;
    V2 way = p->most[(y / SQUARE) * p->across + x / SQUARE], mine = moved(f, x, (int)y);
    float l = length2(way), own = length2(mine) / 2;
    V4 color = p->from[here], sum = {0, 0, 0, 0};
    if (l < 0.5f) { p->to[here] = color; continue; }
    int n = l > 32 ? 21 : 13;
    for (int i = 0; i < n; i++) {
      float t = (i + 0.5f) / n - 0.5f, r = fabsf(t) * l;
      int sx = within((int)lrintf(x + way.x * t), w), sy = within((int)lrintf(y + way.y * t), h);
      sum += r <= own || length2(moved(f, sx, sy)) / 2 >= r ? p->from[(size_t)sy * w + sx] : color;
    }
    p->to[here] = sum / n;
  }
}
static int smeared(const ApxFrame *f, V4 **picture, V4 **spare) {
  int w = f->width, h = f->height, across = (w + SQUARE - 1) / SQUARE, down = (h + SQUARE - 1) / SQUARE;
  V2 *own = calloc((size_t)across * down, sizeof *own), *all = NULL;
  if (own) {
    for (int y = 0; y < h; y++)
      for (int x = 0; x < w; x++) {
        V2 v = moved(f, x, y), *square = own + (size_t)(y / SQUARE) * across + x / SQUARE;
        if (length2(v) > length2(*square)) *square = v;
      }
    all = spread_out(own, across, down);
  }
  if (all) {
    Pass p = {.f = f, .from = *picture, .to = *spare, .most = all, .across = across, .width = w, .height = h};
    dispatch_apply_f(h, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), &p, motion_row);
    *spare = *picture, *picture = p.to;
  }
  free(own), free(all);
  return all != NULL;
}
static V4 between(const V4 *p, int w, int h, float x, float y) {
  x = clampf(x, 0, w - 1), y = clampf(y, 0, h - 1);
  int ix = (int)x, iy = (int)y, nx = ix + 1 < w ? ix + 1 : ix, ny = iy + 1 < h ? iy + 1 : iy;
  V4 a = p[(size_t)iy * w + ix], b = p[(size_t)ny * w + ix];
  a += (p[(size_t)iy * w + nx] - a) * (x - ix), b += (p[(size_t)ny * w + nx] - b) * (x - ix);
  return a + (b - a) * (y - iy);
}
static void fringe_row(void *context, size_t y) {  // red goes outward and blue inward, more so towards the edges
  const Pass *p = context;
  const ApxEffects *e = p->f->effects;
  for (int x = 0; x < p->width; x++) {
    V2 by = (V2){x + 0.5f - p->width / 2.f, y + 0.5f - p->height / 2.f} * (0.02f * e->fringe_strength);
    V4 own = p->from[y * p->width + x], c = own;
    c.x = c.z = 0;
    for (int i = 1; i <= 3; i++) c.x += between(p->from, p->width, p->height, x - by.x * i / 3, y - by.y * i / 3).x / 3, c.z += between(p->from, p->width, p->height, x + by.x * i / 3, y + by.y * i / 3).z / 3;
    p->to[y * p->width + x] = own + (c - own) * clampf(e->fringe, 0, 1);
  }
}
int apx_effects(const ApxFrame *f, V4 **picture, V4 **spare, const float *depth) {
  const ApxEffects *e = f->effects;
  if (e->focus && depth && !focused(f, picture, spare, depth)) return 0;
  if (e->motion && !smeared(f, picture, spare)) return 0;
  if (e->fringe > 0 && e->fringe_strength != 0) {
    Pass p = {.f = f, .from = *picture, .to = *spare, .width = f->width, .height = f->height};
    dispatch_apply_f(f->height, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), &p, fringe_row);
    *spare = *picture, *picture = p.to;
  }
  return 1;
}
float apx_exposure(const ApxEffects *e, const V4 *picture, size_t count) {  // moves on to the one that makes the mean of the picture a middle gray
  double sum = 0, area = 0;
  for (size_t i = 0; i < count; i++) {
    V4 c = picture[i];
    float l = 0.2126f * c.x + 0.7152f * c.y + 0.0722f * c.z;
    if (isfinite(l)) sum += l, area += c.w;
  }
  if (area > 0) {
    float want = clampf(log2f(0.18f / fmaxf((float)(sum / area), 1e-6f)), e->exposure_least, e->exposure_most), now = *e->exposure;
    *e->exposure = isnan(now) ? want : now + (want - now) * clampf(want > now ? e->brightens : e->darkens, 0, 1);
    *e->adapting = fabsf(want - *e->exposure) > 0.01f && (want > *e->exposure ? e->follows_up : e->follows_down);
  }
  return isnan(*e->exposure) ? 0 : *e->exposure;
}
V4 apx_graded(const ApxFrame *f, V4 c, float x, float y) {  // the colors of one pixel
  const ApxEffects *e = f->effects;
  if (e->balances) c.xyz *= e->balance;
  if (e->grading) {
    int n = e->grading_size;
    float at[3], over = c.w > 0 ? 1 / c.w : 0;
    int low[3], high[3];
    for (int i = 0; i < 3; i++) at[i] = apx_srgb(clampf(c[i] * over, 0, 1)) * (n - 1), low[i] = within((int)at[i], n), high[i] = within(low[i] + 1, n), at[i] -= low[i];
    V4 sum = {0, 0, 0, 0};
    for (int k = 0; k < 8; k++)
      sum += e->grading[((size_t)(k & 4 ? high[2] : low[2]) * n + (k & 2 ? high[1] : low[1])) * n + (k & 1 ? high[0] : low[0])] * ((k & 1 ? at[0] : 1 - at[0]) * (k & 2 ? at[1] : 1 - at[1]) * (k & 4 ? at[2] : 1 - at[2]));
    c.xyz = sum.xyz * c.w;
  }
  if (e->grain > 0) {
    float s = e->grain_scale > 0.05f ? e->grain_scale : 0.05f;
    uint32_t gx = (uint32_t)(x / s), gy = (uint32_t)(y / s);
    for (int i = 0; i < 3; i++) c[i] = fmaxf(0, c[i] + (noise(gx, gy, e->seed + (e->grain_colored ? i * 7919 : 0)) - 0.5f) * 0.25f * e->grain * c.w);
  }
  return c;
}

// ---- How open a place is ----
typedef struct { const ApxFrame *f; const float *depth; const ApxOcclusion *o; float *out; const float *in; int blur; } Open;
static V3 spot(const ApxFrame *f, const float *depth, int x, int y) {  // in front of the camera, at the middle of a pixel
  float away = apx_away(f, depth[(size_t)y * f->width + x]), nx = 2 * (x + 0.5f) / f->width - 1, ny = 1 - 2 * (y + 0.5f) / f->height;
  const M4 *p = &f->projection;
  float w = f->perspective ? away : 1;
  return (V3){(nx * w - p->columns[3].x + p->columns[2].x * away) / p->columns[0].x, (ny * w - p->columns[3].y + p->columns[2].y * away) / p->columns[1].y, -away};
}
static V3 step(const ApxFrame *f, const float *depth, int x, int y, int dx, int dy, V3 at) {  // to the neighbor on the side where the surface goes on
  V3 best = {0, 0, 0};
  for (int s = -1; s <= 1; s += 2) {
    int i = x + s * dx, j = y + s * dy;
    if (i < 0 || j < 0 || i >= f->width || j >= f->height || depth[(size_t)j * f->width + i] == -FLT_MAX) continue;
    V3 d = (spot(f, depth, i, j) - at) * s;
    if (simd_length_squared(best) == 0 || fabsf(d.z) < fabsf(best.z)) best = d;
  }
  return best;
}
static void open_row(void *context, size_t y) {
  const Open *a = context;
  const ApxFrame *f = a->f;
  enum { N = 16 };
  for (int x = 0; x < f->width; x++) {
    float *out = a->out + y * f->width + x;
    *out = 1;
    if (a->depth[y * f->width + x] == -FLT_MAX) continue;
    V3 at = spot(f, a->depth, x, (int)y), n = simd_cross(step(f, a->depth, x, (int)y, 1, 0, at), step(f, a->depth, x, (int)y, 0, -1, at));
    float l = simd_length(n), reach = a->o->radius * f->projection.columns[1].y / (f->perspective ? -at.z : 1) * f->height / 2, dark = 0;
    if (!(l > 0) || reach < 1) continue;
    n /= l;
    if (simd_dot(n, f->perspective ? at : (V3){0, 0, -1}) > 0) n = -n;
    reach = fminf(reach, f->height / 4.f);
    float turn = noise(x & 3, y & 3, 5) * 2 * (float)M_PI;
    for (int i = 0; i < N; i++) {
      float r = reach * (i + 0.5f) / N, t = i * 2.39996323f + turn;
      int sx = (int)lrintf(x + r * cosf(t)), sy = (int)lrintf(y + r * sinf(t));
      if (sx < 0 || sy < 0 || sx >= f->width || sy >= f->height || (sx == x && sy == (int)y) || a->depth[(size_t)sy * f->width + sx] == -FLT_MAX) continue;
      V3 to = spot(f, a->depth, sx, sy) - at;
      float d = simd_length(to);
      if (d > a->o->radius || d < 1e-9f || fabsf(to.z) > a->o->threshold) continue;
      dark += clampf((simd_dot(n, to) - a->o->bias) / d, 0, 1) * (1 - d / a->o->radius);
    }
    *out = clampf(1 - a->o->intensity * 2 * dark / N, 0, 1);
  }
}
static void soft_row(void *context, size_t y) {  // the mean of what is around and as far away
  const Open *a = context;
  const ApxFrame *f = a->f;
  for (int x = 0; x < f->width; x++) {
    float own = apx_away(f, a->depth[y * f->width + x]), sum = 0;
    int count = 0;
    for (int j = -a->blur; j <= a->blur && !isinf(own); j++)
      for (int i = -a->blur; i <= a->blur; i++) {
        int sx = x + i, sy = (int)y + j;
        if (sx < 0 || sy < 0 || sx >= f->width || sy >= f->height || !(fabsf(apx_away(f, a->depth[(size_t)sy * f->width + sx]) - own) <= a->o->threshold)) continue;
        sum += a->in[(size_t)sy * f->width + sx], count++;
      }
    a->out[y * f->width + x] = count ? sum / count : 1;
  }
}
int apx_occlude(const ApxFrame *f, const float *depth, const ApxOcclusion *o, float *out) {
  float *raw = malloc((size_t)f->width * f->height * sizeof *raw);
  if (!raw) return 0;
  Open a = {.f = f, .depth = depth, .o = o, .out = raw, .blur = (int)clampf(2 + o->soft * 2, 1, 4)};
  dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
  dispatch_apply_f(f->height, q, &a, open_row);
  a.in = raw, a.out = out;
  dispatch_apply_f(f->height, q, &a, soft_row);
  free(raw);
  return 1;
}

// What the picture shows of itself in what mirrors: a ray from each such place goes over the picture until it is behind something that the picture has there.
// The normals are as long as one more than the roughness; one that is longer than two belongs to what does not mirror, and a place without one (w is 0) neither.
typedef struct { const ApxFrame *f; const float *depth; const V4 *picture, *normals; const ApxTrace *how; V4 *out; } Trace;
static V3 placed(const ApxFrame *f, float x, float y, float away) {  // in the camera's coordinates
  const M4 *p = &f->projection;
  float w = f->perspective ? away : 1, nx = 2 * x / f->width - 1, ny = 1 - 2 * y / f->height;
  return (V3){(nx * w + p->columns[2].x * away - p->columns[3].x) / p->columns[0].x, (ny * w + p->columns[2].y * away - p->columns[3].y) / p->columns[1].y, -away};
}
static V2 shown(const ApxFrame *f, V3 at) {
  V4 c = simd_mul(f->projection, simd_make_float4(at, 1));
  return (V2){(c.x / c.w * 0.5f + 0.5f) * f->width, (0.5f - c.y / c.w * 0.5f) * f->height};
}
static void trace_row(void *context, size_t row) {
  const Trace *t = context;
  const ApxFrame *f = t->f;
  int y = (int)row, w = f->width, h = f->height;
  for (int x = 0; x < w; x++) {
    size_t i = row * w + x;
    V4 *out = t->out + i;
    *out = (V4){0, 0, 0, 0};
    V3 n = t->normals[i].xyz;
    float a0 = apx_away(f, t->depth[i]), long_ = simd_length(n), rough = clampf(long_ - 1, 0, 1);
    if (t->normals[i].w < 0.5f || !isfinite(a0) || !(long_ > 0.1f) || long_ > 2.2f) continue;
    n = simd_normalize(simd_mul(f->view, simd_make_float4(n, 0)).xyz);
    V3 from = placed(f, x + 0.5f, y + 0.5f, a0), to_it = f->perspective ? simd_normalize(from) : (V3){0, 0, -1};
    if (simd_dot(n, to_it) > 0) n = -n;
    V3 r = simd_reflect(to_it, n);
    float far_ = t->how->furthest;
    if (f->perspective && r.z > 0) far_ = fminf(far_, (a0 * 0.98f) / r.z);  // not behind the eye
    if (!(far_ > 0)) continue;
    from += n * (a0 * 1e-3f);
    V3 to = from + r * far_;
    V2 p0 = shown(f, from), p1 = shown(f, to), way = p1 - p0;
    // as far as it is in the picture
    float part = 1;
    if (way.x > 0) part = fminf(part, (w - p0.x) / way.x); else if (way.x < 0) part = fminf(part, -p0.x / way.x);
    if (way.y > 0) part = fminf(part, (h - p0.y) / way.y); else if (way.y < 0) part = fminf(part, -p0.y / way.y);
    float a1 = -to.z, pixels = length2(way) * part;
    a0 = -from.z;
    if (!(pixels > 1)) continue;
#define AWAY(s) (f->perspective ? 1 / (1 / a0 + (1 / a1 - 1 / a0) * (s)) : a0 + (a1 - a0) * (s))
#define THERE(s) apx_away(f, t->depth[(size_t)within((int)(p0.y + way.y * (s)), h) * w + within((int)(p0.x + way.x * (s)), w)])
    int steps = (int)fminf(t->how->samples, ceilf(pixels / fmaxf(t->how->stride, 1)));
    float last = fminf(part, 1.5f * part / pixels), before = AWAY(last), found = -1;
    for (int k = 1; k <= steps && found < 0; k++) {
      float s = part * k / steps;
      if (s <= last) continue;
      float now = AWAY(s), there = THERE(s), thick = fmaxf(there * 0.02f, fabsf(now - before));
      if (fmaxf(now, before) > there * 1.001f && fminf(now, before) < there + thick) {
        float a = last, b = s;
        for (int j = 0; j < 7; j++) { float m = (a + b) / 2; if (AWAY(m) > THERE(m) * 1.001f) b = m; else a = m; }
        float at = THERE(b), past = AWAY(b) - at;
        if (past >= 0 && past < fmaxf(at * 0.03f, 2 * fabsf(AWAY(b) - AWAY(a)))) found = b;
      }
      last = s, before = now;
    }
#undef THERE
    if (found < 0) continue;
    V2 hit = p0 + way * found;
    size_t place = (size_t)within((int)hit.y, h) * w + within((int)hit.x, w);
    V4 other = t->normals[place];
    if (other.w >= 0.5f && simd_length(other.xyz) < 2.2f && simd_dot(simd_mul(f->view, simd_make_float4(other.xyz, 0)).xyz, r) > 0) continue;  // its back is not in the picture
    float border = fminf(fminf(hit.x, w - hit.x) / w, fminf(hit.y, h - hit.y) / h), sure = clampf(border / 0.05f, 0, 1);
    float gone = simd_length(placed(f, hit.x, hit.y, AWAY(found)) - from) / t->how->furthest;
#undef AWAY
    sure *= clampf((1 - gone) / 0.2f, 0, 1);
    // what is rough mirrors the more blurred, the further away the other thing is
    float spread = clampf(rough * rough * pixels * found / part, 0, 48);
    V3 sum = {0, 0, 0};
    int taps = spread < 1 ? 1 : 16;
    for (int k = 0; k < taps; k++) {
      float d = taps > 1 ? spread * sqrtf((k + 0.5f) / taps) : 0, angle = k * 2.39996323f;
      sum += t->picture[(size_t)within((int)(hit.y + d * sinf(angle)), h) * w + within((int)(hit.x + d * cosf(angle)), w)].xyz;
    }
    *out = simd_make_float4(sum / taps * sure, sure);
  }
}
int apx_trace(const ApxFrame *f, const float *depth, const V4 *picture, const V4 *normals, const ApxTrace *how, V4 *out) {
  if (how->samples < 1 || !(how->furthest > 0) || f->projection.columns[0].x == 0 || f->projection.columns[1].y == 0) return 0;
  Trace t = {f, depth, picture, normals, how, out};
  dispatch_apply_f(f->height, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), &t, trace_row);
  return 1;
}
