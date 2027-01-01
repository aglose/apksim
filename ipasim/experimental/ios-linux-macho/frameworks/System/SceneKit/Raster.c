// See Raster.h. The picture is drawn in bands of rows, each by one thread with buffers of its own. In a band, solid surfaces first leave only which triangle is
// in front at every sample; it is shaded once when all are known. Surfaces that let something through are shaded in their order, over what is there.
#include "Raster.h"
#include <dispatch/dispatch.h>
#include <float.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

enum { BAND = 16, MOST_TRIANGLES = 6000000 };
static float to_linear[256], to_raw[256];
static uint8_t to_srgb[4097];
float apx_linear(float c) { return c <= 0.04045f ? c / 12.92f : powf((c + 0.055f) / 1.055f, 2.4f); }
float apx_srgb(float c) { return c <= 0.0031308f ? c * 12.92f : 1.055f * powf(c, 1 / 2.4f) - 0.055f; }
static void tables(void) {
  for (int i = 0; i < 256; i++) to_linear[i] = apx_linear(i / 255.f), to_raw[i] = i / 255.f;
  for (int i = 0; i <= 4096; i++) to_srgb[i] = (uint8_t)lrintf(apx_srgb(i / 4096.f) * 255);
}
static void prepare(void) {
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, tables);
}
static inline float clampf(float v, float low, float high) { return v < low ? low : v > high ? high : v; }
static inline V3 max0(V3 v) { return (V3){v.x > 0 ? v.x : 0, v.y > 0 ? v.y : 0, v.z > 0 ? v.z : 0}; }
static inline V3 mix3(V3 a, V3 b, float t) { return a + (b - a) * t; }
static inline float luminance(V3 c) { return 0.2126f * c.x + 0.7152f * c.y + 0.0722f * c.z; }
static inline V4 with(V3 c, float a) { return (V4){c.x, c.y, c.z, a}; }
static inline V3 unit(V3 v) {
  float l = simd_dot(v, v);
  return l > 1e-20f ? v / sqrtf(l) : (V3){0, 0, 1};
}

// Pictures

void apx_image_free(ApxImage *image) {
  for (int i = 0; i < image->levels; i++) free(image->level[i]);
  memset(image, 0, sizeof *image);
}
int apx_image_make(ApxImage *image, int width, int height, uint8_t *rgba) {
  memset(image, 0, sizeof *image);
  if (!rgba || width < 1 || height < 1) return free(rgba), 0;
  prepare();
  image->width = width, image->height = height, image->levels = 1, image->level[0] = rgba, image->opaque = 1;
  for (size_t i = 0, n = (size_t)width * height; i < n && image->opaque; i++) image->opaque = rgba[4 * i + 3] == 255;
  for (int w = width, h = height; (w > 1 || h > 1) && image->levels < APX_IMAGE_LEVELS;) {
    int nw = w > 1 ? w / 2 : 1, nh = h > 1 ? h / 2 : 1;
    const uint8_t *from = image->level[image->levels - 1];
    uint8_t *to = malloc((size_t)nw * nh * 4);
    if (!to) break;
    for (int y = 0; y < nh; y++)
      for (int x = 0; x < nw; x++) {
        const uint8_t *p[4];
        for (int k = 0; k < 4; k++) {
          int sx = 2 * x + (k & 1), sy = 2 * y + (k >> 1);
          p[k] = from + 4 * ((size_t)(sy < h ? sy : h - 1) * w + (sx < w ? sx : w - 1));
        }
        int a = p[0][3] + p[1][3] + p[2][3] + p[3][3];
        uint8_t *o = to + 4 * ((size_t)y * nw + x);
        for (int c = 0; c < 3; c++) o[c] = a ? (p[0][c] * p[0][3] + p[1][c] * p[1][3] + p[2][c] * p[2][3] + p[3][c] * p[3][3] + a / 2) / a : 0;
        o[3] = (a + 2) / 4;
      }
    image->level[image->levels++] = to, w = nw, h = nh;
  }
  return 1;
}

static inline V4 texel(const ApxImage *image, int level, int x, int y, const float *table) {
  int w = image->width >> level;
  const uint8_t *p = image->level[level] + 4 * ((size_t)y * (w > 1 ? w : 1) + x);
  float a = to_raw[p[3]];
  return (V4){table[p[0]] * a, table[p[1]] * a, table[p[2]] * a, a};
}
static inline int wrapped(int i, int n, int mode) {
  if (i >= 0 && i < n) return i;
  if (mode == APX_REPEAT) return (i %= n) < 0 ? i + n : i;
  if (mode == APX_MIRROR) return (i %= 2 * n) < 0 ? i += 2 * n : i, i < n ? i : 2 * n - 1 - i;
  return mode == APX_BORDER ? -1 : i < 0 ? 0 : n - 1;
}
static V4 filtered(const ApxImage *image, int level, float u, float v, const ApxMap *map, int linear) {  // v from the top, as shaders have it
  int w = image->width >> level, h = image->height >> level;
  if (w < 1) w = 1;
  if (h < 1) h = 1;
  const float *table = map->raw ? to_raw : to_linear;
  // whole turns are taken off first, so that a large coordinate keeps its fraction
  u = clampf(u, -1e6f, 1e6f), v = clampf(v, -1e6f, 1e6f);
  float x = u * w, y = v * h;
  if (!linear) {
    int i = wrapped((int)floorf(x), w, map->wrap_s), j = wrapped((int)floorf(y), h, map->wrap_t);
    return i < 0 || j < 0 ? map->border : texel(image, level, i, j, table);
  }
  x -= 0.5f, y -= 0.5f;
  float fx = floorf(x), fy = floorf(y);
  int x0 = wrapped((int)fx, w, map->wrap_s), x1 = wrapped((int)fx + 1, w, map->wrap_s), y0 = wrapped((int)fy, h, map->wrap_t), y1 = wrapped((int)fy + 1, h, map->wrap_t);
#define AT(i, j) ((i) < 0 || (j) < 0 ? map->border : texel(image, level, i, j, table))
  V4 a = AT(x0, y0), b = AT(x1, y0), c = AT(x0, y1), d = AT(x1, y1);
#undef AT
  fx = x - fx, fy = y - fy;
  a += (b - a) * fx, c += (d - c) * fx;
  return a + (c - a) * fy;
}
typedef struct { V2 at[2], dx[2], dy[2]; } Coordinates;
static V4 sample(const ApxMap *map, const Coordinates *c) {  // linear, multiplied by the alpha, which the intensity does not change
  V4 color = map->color;
  if (map->image) {
    const ApxImage *image = map->image;
    V2 at = c->at[map->channel], dx = c->dx[map->channel], dy = c->dy[map->channel];
    float u = map->u[0] * at.x + map->u[1] * at.y + map->u[2], v = map->v[0] * at.x + map->v[1] * at.y + map->v[2];
    // how many texels a step of a pixel is, along the longer and the shorter direction
    float ax = (map->u[0] * dx.x + map->u[1] * dx.y) * image->width, ay = (map->v[0] * dx.x + map->v[1] * dx.y) * image->height;
    float bx = (map->u[0] * dy.x + map->u[1] * dy.y) * image->width, by = (map->v[0] * dy.x + map->v[1] * dy.y) * image->height;
    float a2 = ax * ax + ay * ay, b2 = bx * bx + by * by, longest = a2 > b2 ? a2 : b2, shortest = a2 > b2 ? b2 : a2;
    if (longest <= 1.0001f) color = filtered(image, 0, u, v, map, map->magnify != APX_NEAREST);
    else if (!map->mip || image->levels < 2) color = filtered(image, 0, u, v, map, map->minify != APX_NEAREST);
    else {  // a surface seen at a flat angle is sampled several times along its length, instead of blurred in both directions
      float ratio = shortest > longest / 16 ? sqrtf(longest / shortest) : 4;
      int n = (int)ceilf(ratio - 0.01f);
      float lod = 0.5f * log2f(longest) - log2f(n);
      lod = clampf(lod, 0, image->levels - 1);
      int low = map->mip == APX_LINEAR ? (int)lod : (int)(lod + 0.5f), linear = map->minify != APX_NEAREST;
      float part = map->mip == APX_LINEAR ? lod - low : 0;
      float su = (a2 > b2 ? ax : bx) / image->width, sv = (a2 > b2 ? ay : by) / image->height;
      color = (V4){0, 0, 0, 0};
      for (int i = 0; i < n; i++) {
        float t = (i + 0.5f) / n - 0.5f;
        V4 one = filtered(image, low, u + su * t, v + sv * t, map, linear);
        if (part > 0.01f && low + 1 < image->levels) one += (filtered(image, low + 1, u + su * t, v + sv * t, map, linear) - one) * part;
        color += one;
      }
      color /= n;
    }
  }
  color.xyz *= map->intensity;
  return color;
}
V4 apx_map_at(const ApxMap *map, V2 uv0, V2 uv1) {
  prepare();
  Coordinates c = {.at = {uv0, uv1}};
  return sample(map, &c);
}
static inline V3 opaque_color(V4 c) { return c.w > 0 && c.w < 1 ? c.xyz / c.w : c.xyz; }
static inline float number(const ApxMap *map, const Coordinates *c) {
  V4 v = sample(map, c);
  return map->component ? v[map->component - 1] : v.x * 0.2126f + v.y * 0.7152f + v.z * 0.0722f;
}

float apx_map_number(const ApxMap *map, V2 uv0, V2 uv1) {
  prepare();
  Coordinates c = {.at = {uv0, uv1}};
  return number(map, &c);
}

static V3 looking(const ApxSurroundings *s, V3 d, float blur) {  // blur: 0 to 1
  static const ApxMap plain = {.wrap_s = APX_CLAMP, .wrap_t = APX_CLAMP}, round_it = {.wrap_s = APX_REPEAT, .wrap_t = APX_CLAMP};
  const ApxImage *image;
  float u, v;
  const ApxMap *map = &plain;
  if (s->sphere) {
    image = s->sphere, map = &round_it;
    u = atan2f(d.x, -d.z) / (2 * (float)M_PI) + 0.5f, v = acosf(clampf(d.y, -1, 1)) / (float)M_PI;
  } else {  // the faces as seen from inside
    float x = fabsf(d.x), y = fabsf(d.y), z = fabsf(d.z);
    int face;
    float m, a, b;
    if (x >= y && x >= z) face = d.x > 0 ? 0 : 1, m = x, a = d.x > 0 ? d.z : -d.z, b = d.y;
    else if (y >= z) face = d.y > 0 ? 2 : 3, m = y, a = d.x, b = d.y > 0 ? d.z : -d.z;
    else face = d.z > 0 ? 4 : 5, m = z, a = d.z > 0 ? -d.x : d.x, b = d.y;
    image = s->face[face], u = 0.5f + 0.5f * a / m, v = 0.5f - 0.5f * b / m;
  }
  if (!image || !image->levels) return (V3){0, 0, 0};
  float lod = blur * (image->levels - 1);
  int low = (int)lod;
  V4 c = filtered(image, low, u, v, map, 1);
  if (lod > low && low + 1 < image->levels) c += (filtered(image, low + 1, u, v, map, 1) - c) * (lod - low);
  return c.xyz * s->intensity;
}
static void harmonics(V3 d, float h[9]) {
  h[0] = 0.282095f, h[1] = 0.488603f * d.y, h[2] = 0.488603f * d.z, h[3] = 0.488603f * d.x, h[4] = 1.092548f * d.x * d.y, h[5] = 1.092548f * d.y * d.z;
  h[6] = 0.315392f * (3 * d.z * d.z - 1), h[7] = 1.092548f * d.x * d.z, h[8] = 0.546274f * (d.x * d.x - d.y * d.y);
}
void apx_surroundings_light(ApxSurroundings *s) {  // nine spherical harmonics of the light that comes from every side, each weakened as a diffuse surface does
  prepare();
  memset(s->light, 0, sizeof s->light);
  float intensity = s->intensity, h[9];
  s->intensity = 1;
  enum { N = 512 };
  for (int i = 0; i < N; i++) {  // directions evenly on the sphere, along a spiral
    float y = 1 - (2 * i + 1) / (float)N, r = sqrtf(1 - y * y), a = i * 2.39996323f;
    V3 d = {r * cosf(a), y, r * sinf(a)}, c = looking(s, d, 0.6f);
    harmonics(d, h);
    for (int k = 0; k < 9; k++) s->light[k] += c * h[k];
  }
  static const float weaker[9] = {1, 2 / 3.f, 2 / 3.f, 2 / 3.f, 0.25f, 0.25f, 0.25f, 0.25f, 0.25f};
  for (int k = 0; k < 9; k++) s->light[k] *= 4 * (float)M_PI / N * weaker[k];
  s->intensity = intensity;
}
static V3 surrounding_light(const ApxSurroundings *s, V3 n) {
  float h[9];
  V3 c = {0, 0, 0};
  harmonics(n, h);
  for (int k = 0; k < 9; k++) c += s->light[k] * h[k];
  return max0(c) * s->intensity;
}

// Triangles

typedef struct { float x, y, z, over; V3 at, normal; V2 uv[2]; V4 color; } Vertex;  // x and y in samples from the top left; z: larger is nearer; over: 1 / w
typedef struct { uint32_t v[3], item; int32_t x0, y0, x1, y1; } Triangle;
typedef struct {
  const ApxFrame *frame;
  Vertex *vertex;
  Triangle *triangle;
  size_t vertices, triangles, vertex_room, triangle_room;
  int width, height;  // in samples
  int failed;
} Work;
typedef struct { V4 clip; V3 at, normal; V2 uv[2]; V4 color; } Corner;

static Vertex *new_vertices(Work *w, int n) {
  if (w->vertices + n > w->vertex_room) {
    size_t room = w->vertex_room * 2 + 4096;
    Vertex *more = room < UINT32_MAX ? realloc(w->vertex, room * sizeof *more) : NULL;
    if (!more) return w->failed = 1, NULL;
    w->vertex = more, w->vertex_room = room;
  }
  return w->vertex + w->vertices;
}
static uint32_t place(Work *w, const Corner *c) {
  Vertex *v = new_vertices(w, 1);
  if (!v) return 0;
  float over = 1 / c->clip.w;
  v->x = (c->clip.x * over * 0.5f + 0.5f) * w->width, v->y = (0.5f - c->clip.y * over * 0.5f) * w->height;
  v->z = w->frame->perspective ? over : -c->clip.z * over, v->over = over;
  v->at = c->at, v->normal = c->normal, v->uv[0] = c->uv[0], v->uv[1] = c->uv[1], v->color = c->color;
  return (uint32_t)w->vertices++;
}
static void add(Work *w, uint32_t a, uint32_t b, uint32_t c, uint32_t item) {
  if (w->failed) return;
  const Vertex *v = w->vertex;
  float x0 = fminf(v[a].x, fminf(v[b].x, v[c].x)), x1 = fmaxf(v[a].x, fmaxf(v[b].x, v[c].x));
  float y0 = fminf(v[a].y, fminf(v[b].y, v[c].y)), y1 = fmaxf(v[a].y, fmaxf(v[b].y, v[c].y));
  if (!(x1 > 0 && y1 > 0 && x0 < w->width && y0 < w->height)) return;  // outside, or not a number
  Triangle t = {{a, b, c}, item, x0 > 0 ? (int)x0 : 0, y0 > 0 ? (int)y0 : 0, x1 < w->width - 1 ? (int)x1 : w->width - 1, y1 < w->height - 1 ? (int)y1 : w->height - 1};
  if (w->triangles == w->triangle_room) {
    size_t room = w->triangle_room * 2 + 4096;
    Triangle *more = room <= MOST_TRIANGLES * 2 ? realloc(w->triangle, room * sizeof *more) : NULL;
    if (!more) {
      w->failed = 1;
      return;
    }
    w->triangle = more, w->triangle_room = room;
  }
  w->triangle[w->triangles++] = t;
}
static Corner between(const Corner *a, const Corner *b, float t) {
  Corner c;
  c.clip = a->clip + (b->clip - a->clip) * t, c.at = a->at + (b->at - a->at) * t, c.normal = a->normal + (b->normal - a->normal) * t;
  c.uv[0] = a->uv[0] + (b->uv[0] - a->uv[0]) * t, c.uv[1] = a->uv[1] + (b->uv[1] - a->uv[1]) * t, c.color = a->color + (b->color - a->color) * t;
  return c;
}
// How far a corner is inside the near side, the far side, and the space in front of the eye.
static inline float inside(V4 c, int side) { return side == 0 ? c.z + c.w : side == 1 ? c.w - c.z : c.w - 1e-6f; }
static int clip(Corner *c, int n) {
  Corner out[10];
  for (int side = 0; side < 3; side++) {
    int m = 0;
    for (int i = 0; i < n; i++) {
      const Corner *a = c + i, *b = c + (i + 1) % n;
      float da = inside(a->clip, side), db = inside(b->clip, side);
      if (da >= 0) out[m++] = *a;
      if ((da >= 0) != (db >= 0)) out[m++] = between(a, b, da / (da - db));
    }
    memcpy(c, out, m * sizeof *c);
    if ((n = m) < 2) return 0;
  }
  return n;
}
static void broad(Work *w, const Corner *a, const Corner *b, float half_x, float half_y, uint32_t item) {  // a line, or a point if both are the same: two triangles
  uint32_t p = place(w, a), q = place(w, a), r = place(w, b), s = place(w, b);
  if (w->failed) return;
  Vertex *v = w->vertex;
  if (a == b) {
    v[p].x -= half_x, v[p].y -= half_y, v[q].x -= half_x, v[q].y += half_y, v[r].x += half_x, v[r].y += half_y, v[s].x += half_x, v[s].y -= half_y;
  } else {
    float dx = v[r].x - v[p].x, dy = v[r].y - v[p].y, l = sqrtf(dx * dx + dy * dy);
    if (!(l > 1e-6f)) dx = 1, dy = 0, l = 1;
    dx /= l, dy /= l;
    v[p].x += dy * half_x, v[p].y -= dx * half_y, v[q].x -= dy * half_x, v[q].y += dx * half_y;
    v[r].x -= dy * half_x, v[r].y += dx * half_y, v[s].x += dy * half_x, v[s].y -= dx * half_y;
  }
  add(w, p, q, r, item), add(w, p, r, s, item);
}
static void collect(Work *w, uint32_t number) {
  const ApxFrame *f = w->frame;
  const ApxItem *it = f->items + number;
  if (!it->vertices || !it->index) return;
  M4 matrix = simd_mul(simd_mul(f->projection, f->view), it->model);
  M3 turn = {{it->model.columns[0].xyz, it->model.columns[1].xyz, it->model.columns[2].xyz}};
  float determinant = simd_determinant(turn);
  M3 across = {{simd_cross(turn.columns[1], turn.columns[2]), simd_cross(turn.columns[2], turn.columns[0]), simd_cross(turn.columns[0], turn.columns[1])}};
  if (determinant < 0) across = simd_mul(-1.f, across);  // normals keep pointing outward in a mirrored node
  uint32_t first = (uint32_t)w->vertices;
  Corner *corner = malloc(it->vertices * sizeof *corner);
  uint32_t *placed = malloc(it->vertices * sizeof *placed);
  if (!corner || !placed) {
    free(corner), free(placed), w->failed = 1;
    return;
  }
  (void)first;
  for (uint32_t i = 0; i < it->vertices; i++) {
    V3 p = it->position[i];
    Corner *c = corner + i;
    c->clip = simd_mul(matrix, with(p, 1)), c->at = simd_mul(it->model, with(p, 1)).xyz;
    c->normal = it->normal ? unit(simd_mul(across, it->normal[i])) : (V3){0, 0, 0};
    c->uv[0] = it->uv[0] ? it->uv[0][i] : (V2){0, 0}, c->uv[1] = it->uv[1] ? it->uv[1][i] : c->uv[0];
    c->color = it->color ? it->color[i] : (V4){1, 1, 1, 1};
    placed[i] = UINT32_MAX;
  }
  int step = it->kind == APX_TRIANGLES ? 3 : it->kind == APX_LINES ? 2 : 1;
  for (uint32_t k = 0; k + step <= it->indices && !w->failed; k += step) {
    const uint32_t *index = it->index + k;
    int bad = 0, out = 0, whole = 1;
    for (int j = 0; j < step; j++) bad |= index[j] >= it->vertices;
    if (bad) continue;
    unsigned sides = 63;
    for (int j = 0; j < step; j++) {  // which sides of the view a corner is beyond
      V4 c = corner[index[j]].clip;
      sides &= (c.x < -c.w) | (c.x > c.w) << 1 | (c.y < -c.w) << 2 | (c.y > c.w) << 3 | (c.z < -c.w) << 4 | (c.z > c.w) << 5;
      for (int s = 0; s < 3; s++) whole &= inside(c, s) >= 0;
      out |= !isfinite(c.x + c.y + c.z + c.w);
    }
    if (out || (sides && step > 1)) continue;
    if (step == 1) {
      const Corner *c = corner + index[0];
      if (!whole) continue;
      // the size is one of the scene's; the least and the most are of the screen
      float r = it->point_size / 2 * simd_length(f->projection.columns[1].xyz) / c->clip.w * f->height / 2;
      if (it->point_most > 0 && r > it->point_most) r = it->point_most;
      if (r < it->point_least) r = it->point_least;
      if (r > 0) broad(w, c, c, r * f->samples_x, r * f->samples_y, number);
      continue;
    }
    Corner c[10];
    int n = step;
    if (!whole) {
      for (int j = 0; j < step; j++) c[j] = corner[index[j]];
      if ((n = clip(c, step)) < step) continue;
    }
    if (step == 2) {
      broad(w, whole ? corner + index[0] : c, whole ? corner + index[1] : c + 1, 0.5f * f->samples_x, 0.5f * f->samples_y, number);
      continue;
    }
    uint32_t v[10];
    for (int j = 0; j < n; j++) {
      if (!whole) v[j] = place(w, c + j);
      else if (placed[index[j]] == UINT32_MAX) v[j] = placed[index[j]] = place(w, corner + index[j]);
      else v[j] = placed[index[j]];
    }
    if (w->failed) break;
    for (int j = 1; j + 1 < n; j++) {
      const Vertex *a = w->vertex + v[0], *b = w->vertex + v[j], *d = w->vertex + v[j + 1];
      double area = ((double)b->x - a->x) * ((double)d->y - a->y) - ((double)b->y - a->y) * ((double)d->x - a->x);
      if (area == 0) continue;
      int front = (area < 0) == (determinant >= 0);  // y grows downward: counterclockwise is negative
      if (it->faces & (front ? 1 : 2)) add(w, v[0], v[j], v[j + 1], number);
    }
  }
  free(corner), free(placed);
}

// Shading

typedef struct {  // what is the same for a whole triangle
  uint32_t id;
  const ApxItem *item;
  const Vertex *v[3];
  double a[3], b[3], c[3];  // the weight of each corner: a * x + b * y + c
  V3 flat, tangent, bitangent;
  int bent;  // if there are a tangent and a bitangent
} Face;
static void take_face(const Work *w, uint32_t id, Face *f) {
  const Triangle *t = w->triangle + id;
  f->id = id, f->item = w->frame->items + t->item;
  for (int i = 0; i < 3; i++) f->v[i] = w->vertex + t->v[i];
  const Vertex *p = f->v[0], *q = f->v[1], *r = f->v[2];
  double area = ((double)q->x - p->x) * ((double)r->y - p->y) - ((double)q->y - p->y) * ((double)r->x - p->x);
  for (int i = 0; i < 3; i++) {
    const Vertex *m = f->v[(i + 1) % 3], *n = f->v[(i + 2) % 3];
    f->a[i] = ((double)m->y - n->y) / area, f->b[i] = ((double)n->x - m->x) / area, f->c[i] = ((double)m->x * n->y - (double)n->x * m->y) / area;
  }
  V3 e1 = q->at - p->at, e2 = r->at - p->at;
  f->flat = unit(simd_cross(e1, e2)), f->bent = 0, f->tangent = f->bitangent = (V3){0, 0, 0};
  if (f->item->material->has_normal || f->item->material->has_coat_normal || f->item->stages) {
    int k = f->item->material->has_normal ? f->item->material->normal.channel : f->item->material->coat_normal.channel;
    V2 u1 = q->uv[k] - p->uv[k], u2 = r->uv[k] - p->uv[k];
    float d = u1.x * u2.y - u2.x * u1.y;
    if (fabsf(d) > 1e-12f) f->tangent = unit((e1 * u2.y - e2 * u1.y) / d), f->bitangent = unit((e1 * u2.x - e2 * u1.x) / d), f->bent = 1;  // the bitangent goes up in the picture, v down
  }
}
static inline void weights(const Face *f, double x, double y, float w[3]) {  // of the corners at a place of the screen, as they are in space
  float sum = 0;
  for (int i = 0; i < 3; i++) sum += w[i] = (float)(f->a[i] * x + f->b[i] * y + f->c[i]) * f->v[i]->over;
  for (int i = 0; i < 3; i++) w[i] /= sum;
}

static float in_shadow(const ApxLight *l, V3 at, V3 n) {
  if (!l->map) return 0;
  float slope = 1 - fabsf(simd_dot(n, l->type == APX_DIRECTIONAL ? l->direction : unit(at - l->position)));
  V4 p = simd_mul(l->to_map, with(at, 1));
  if (p.w <= 0) return 0;
  p /= p.w;
  if (fabsf(p.x) > 1 || fabsf(p.y) > 1 || p.z > 1) return 0;
  float x = (p.x * 0.5f + 0.5f) * l->map_width - 0.5f, y = (0.5f - p.y * 0.5f) * l->map_height - 0.5f, z = p.z - l->bias * (1 + 4 * slope), dark = 0;
  int n_samples = l->samples < 1 ? 1 : l->samples > 32 ? 32 : l->samples;
  for (int i = 0; i < n_samples; i++) {  // places on a spiral around it, each between its four neighbors
    float r = n_samples > 1 ? l->spread * sqrtf((i + 0.5f) / n_samples) : 0, a = i * 2.39996323f, sx = x + r * cosf(a), sy = y + r * sinf(a), fx = floorf(sx), fy = floorf(sy);
    int ix = (int)fx, iy = (int)fy;
    float part = 0;
    for (int k = 0; k < 4; k++) {
      int px = ix + (k & 1), py = iy + (k >> 1);
      if (px < 0 || py < 0 || px >= l->map_width || py >= l->map_height) continue;
      if (z > l->map[(size_t)py * l->map_width + px]) part += (k & 1 ? sx - fx : 1 - sx + fx) * (k >> 1 ? sy - fy : 1 - sy + fy);
    }
    dark += part;
  }
  return dark / n_samples;
}
static float reach(const ApxLight *l, float distance) {  // UNDOCUMENTED: how it falls from the start to the end
  if (l->end <= 0 || l->end <= l->start) return 1;
  float t = clampf(1 - (distance - l->start) / (l->end - l->start), 0, 1);
  return l->falloff == 1 ? t : l->falloff <= 0 ? t > 0 : powf(t, l->falloff);
}
static float by_profile(const ApxLight *l, V3 d) {
  float v = acosf(clampf(simd_dot(d, l->direction), -1, 1)) / (float)M_PI * (l->profile_high - 1), h = atan2f(simd_dot(d, l->up), simd_dot(d, l->right)) / (2 * (float)M_PI);
  h = (h < 0 ? h + 1 : h) * l->profile_round;
  int iv = (int)v, ih = (int)h, nv = iv + 1 < l->profile_high ? iv + 1 : iv;
  const float *a = l->profile + (size_t)(ih % l->profile_round) * l->profile_high, *b = l->profile + (size_t)((ih + 1) % l->profile_round) * l->profile_high;
  float p = a[iv] + (a[nv] - a[iv]) * (v - iv), q = b[iv] + (b[nv] - b[iv]) * (v - iv);
  return p + (q - p) * (h - ih);
}
// The light that comes to a place from a direction; `to` is set to where it comes from. What a shadow puts in its place is added to `added`.
static V3 arriving(const ApxLight *l, V3 at, V3 n, int part, V3 *to, float *shadow) {
  V3 color = l->color;
  *shadow = 0;
  if (l->type == APX_DIRECTIONAL) *to = -l->direction;
  else {
    V3 from = l->position;
    if (l->type == APX_AREA && part) from += l->right * (l->width * (part & 1 ? 0.35f : -0.35f)) + l->up * (l->height * (part & 2 ? 0.35f : -0.35f));
    V3 d = from - at;
    float distance = simd_length(d);
    *to = distance > 1e-6f ? d / distance : n;
    color *= reach(l, distance);
    if (l->profile) color *= by_profile(l, -*to);
    if (l->type == APX_SPOT) {
      float c = -simd_dot(*to, l->direction);
      if (c <= l->outer) return (V3){0, 0, 0};
      if (c < l->inner) {
        float t = (c - l->outer) / (l->inner - l->outer);
        color *= t * t * (3 - 2 * t);
      }
    } else if (l->type == APX_AREA) color *= clampf(-simd_dot(*to, l->direction), 0, 1);
    if (l->gobo && l->type == APX_SPOT) {
      V4 p = simd_mul(l->to_map, with(at, 1));
      Coordinates c = {.at = {{p.x / p.w * 0.5f + 0.5f, 0.5f - p.y / p.w * 0.5f}, {0, 0}}};
      if (p.w > 0) color *= sample(l->gobo, &c).xyz;
    }
  }
  if (l->casts) {
    *shadow = in_shadow(l, at, n);
    float s = *shadow * l->shadow.w;
    color = color * (1 - s) + l->shadow.xyz * s;
  }
  return color;
}

static inline float physical_spread(float nh, float a2) {
  float d = nh * nh * (a2 - 1) + 1;
  return a2 / ((float)M_PI * d * d);
}
typedef struct { ApxSurface s; Coordinates c; float far_away; V3 coat; V4 screen; } Look;  // one sample; places and directions of the scene, unless a shader has it
static ApxMap with_intensity(const ApxMap *m, float intensity) { ApxMap c = *m; c.intensity = intensity; return c; }
static V3 reflected_picture(const ApxFrame *frame, const ApxMaterial *m, V3 E, V3 N) {
  V3 seen, R = simd_reflect(-E, N);
  if (m->reflected) seen = looking(m->reflected, R, 0) * m->reflective.intensity;
  else {
    Coordinates round_it = {.at = {{0, 0}, {0, 0}}};
    V3 r = simd_mul(frame->view, with(R, 0)).xyz;
    float s = 2 * sqrtf(r.x * r.x + r.y * r.y + (r.z + 1) * (r.z + 1));
    if (s > 1e-6f) round_it.at[0] = round_it.at[1] = (V2){r.x / s + 0.5f, 0.5f - r.y / s};
    seen = sample(&m->reflective, &round_it).xyz;
  }
  return m->fresnel > 0 ? seen * powf(clampf(1 - simd_dot(N, E), 0, 1), m->fresnel) : seen;
}
static inline V2 coordinates(const ApxMap *m, const Coordinates *c) {
  V2 at = c->at[m->channel];
  return (V2){m->u[0] * at.x + m->u[1] * at.y + m->u[2], m->v[0] * at.x + m->v[1] * at.y + m->v[2]};
}
static inline float seen_part(const ApxMaterial *m, const ApxSurface *s) {  // its alpha
  return clampf((m->rgb_zero ? 1 - luminance(s->transparent.xyz) * m->transparency : s->transparent.w) * s->diffuse.w, 0, 1);
}
// What the material is at a place. all: also what the lighting model does not ask for, as a shader may. 0: nothing of it is seen.
static int look(const Work *w, const Face *f, double x, double y, int all, Look *k_) {
  const ApxFrame *frame = w->frame;
  const ApxItem *it = f->item;
  const ApxMaterial *m = it->material;
  ApxSurface *s = &k_->s;
  float k[3], kx[3], ky[3];
  weights(f, x, y, k), weights(f, x + frame->samples_x, y, kx), weights(f, x, y + frame->samples_y, ky);
#define ACROSS(what) (f->v[0]->what * k[0] + f->v[1]->what * k[1] + f->v[2]->what * k[2])
  V3 at = ACROSS(at), to_eye = frame->perspective ? frame->eye - at : (V3){frame->view.columns[0].z, frame->view.columns[1].z, frame->view.columns[2].z};
  k_->far_away = frame->perspective ? simd_length(to_eye) : fabsf(simd_dot(frame->eye - at, to_eye));
  V3 E = unit(to_eye);
  Coordinates c;
  for (int i = 0; i < 2; i++) {
    const V2 a = f->v[0]->uv[i], b = f->v[1]->uv[i], d = f->v[2]->uv[i];
    c.at[i] = a * k[0] + b * k[1] + d * k[2];
    c.dx[i] = a * kx[0] + b * kx[1] + d * kx[2] - c.at[i], c.dy[i] = a * ky[0] + b * ky[1] + d * ky[2] - c.at[i];
  }
  k_->c = c;
  V4 tint = it->color ? ACROSS(color) : (V4){1, 1, 1, 1};
  V4 base = sample(&m->diffuse, &c) * tint;
  if (it->color && tint.w < 1) base.xyz *= tint.w;
  s->transparent = sample(&m->transparent, &c);
  s->diffuse = with(opaque_color(base), base.w * it->opacity * (m->rgb_zero ? 1 : m->transparency));
  if (!all && m->model != APX_SHADOW_ONLY && seen_part(m, s) <= 0) return 0;
  V3 N = it->normal ? unit(ACROSS(normal)) : f->flat;
  // the side that is seen: normals of a face seen from behind point away
  if (it->kind == APX_TRIANGLES) {
    V3 facing = simd_dot(f->flat, E) < 0 ? -f->flat : f->flat;
    if (!it->normal) N = facing;
    else if (it->faces != 1 && simd_dot(N, facing) < 0) N = -N;
  } else if (!it->normal) N = E;
#undef ACROSS
  k_->coat = N;
  if (f->bent && m->has_coat_normal) {
    V3 b = opaque_color(sample(&m->coat_normal, &c)) * 2 - 1;
    k_->coat = unit(f->tangent * b.x + f->bitangent * b.y + N * (b.z > 0.01f ? b.z : 0.01f));
  }
  if (f->bent && m->has_normal) {
    ApxMap map = with_intensity(&m->normal, 1);
    V3 b = opaque_color(sample(&map, &c)) * 2 - 1;
    N = unit(f->tangent * (b.x * m->normal.intensity) + f->bitangent * (b.y * m->normal.intensity) + N * (b.z > 0.01f ? b.z : 0.01f));
  }
  s->view = E, s->position = at, s->normal = N;
  s->ambientOcclusion = number(&m->occlusion, &c);
  if (frame->occlusion) {
    int ow = frame->occlusion_width, oh = frame->occlusion_height;
    float u = clampf((float)x / w->width * ow - 0.5f, 0, ow - 1), v = clampf((float)y / w->height * oh - 0.5f, 0, oh - 1);
    int ix = (int)u, iy = (int)v, right = ix + 1 < ow, down = iy + 1 < oh ? ow : 0;
    const float *o = frame->occlusion + (size_t)iy * ow + ix;
    float top = o[0] + (o[right] - o[0]) * (u - ix), low = o[down] + (o[down + right] - o[down]) * (u - ix);
    s->ambientOcclusion *= top + (low - top) * (v - iy);
  }
  k_->screen = (V4){0, 0, 0, 0};
  if (frame->screen) {
    int ow = frame->screen_width, oh = frame->screen_height;
    float u = clampf((float)x / w->width * ow - 0.5f, 0, ow - 1), v = clampf((float)y / w->height * oh - 0.5f, 0, oh - 1);
    int ix = (int)u, iy = (int)v, right = ix + 1 < ow, down = iy + 1 < oh ? ow : 0;
    const V4 *o = frame->screen + (size_t)iy * ow + ix;
    V4 top = o[0] + (o[right] - o[0]) * (u - ix), low = o[down] + (o[down + right] - o[down]) * (u - ix);
    k_->screen = top + (low - top) * (v - iy);
  }
  s->shininess = m->shininess, s->fresnel = m->fresnel;
  int physical = m->model == APX_PHYSICAL;
  s->metalness = physical || all ? clampf(number(&m->metalness, &c), 0, 1) : 0, s->roughness = physical || all ? clampf(number(&m->roughness, &c), 0, 1) : 0;
  s->specular = !physical && m->model > APX_LAMBERT && m->model != APX_SHADOW_ONLY ? sample(&m->specular, &c) : all ? sample(&m->specular, &c) : (V4){0, 0, 0, 0};
  if (m->ambient_is_diffuse) s->ambient = s->diffuse;
  else { V4 a = sample(&m->ambient, &c); s->ambient = with(opaque_color(a), a.w); }
  s->selfIllumination = m->has_self ? sample(&m->self, &c) : (V4){0, 0, 0, 0};
  s->emission = sample(&m->emission, &c);
  s->multiply = (V4){1, 1, 1, 1};
  if (m->multiply.image || m->multiply.color.x != 1 || m->multiply.color.y != 1 || m->multiply.color.z != 1) {
    ApxMap map = with_intensity(&m->multiply, 1);
    s->multiply = 1 - (1 - sample(&map, &c)) * m->multiply.intensity;
  }
  s->reflective = m->has_reflective && !physical ? with(reflected_picture(frame, m, E, N), 1) : (V4){0, 0, 0, 0};
  if (all) {
    s->tangent = f->tangent, s->bitangent = f->bitangent;
    s->diffuseTexcoord = coordinates(&m->diffuse, &c), s->ambientTexcoord = coordinates(&m->ambient, &c), s->specularTexcoord = coordinates(&m->specular, &c);
    s->emissionTexcoord = coordinates(&m->emission, &c), s->multiplyTexcoord = coordinates(&m->multiply, &c), s->transparentTexcoord = coordinates(&m->transparent, &c);
  }
  return 1;
}
#define EACH_LIGHT(l) for (uint32_t i_ = 0; i_ < frame->light_count; i_++) for (const ApxLight *l = it->lights >> i_ & 1 ? frame->lights + i_ : NULL; l; l = NULL)
// A scene without lights, or with none but ambient ones, shows its surfaces in their full colors, whichever way they face; only the physical model is dark.
// Measured with a scene of our own: a light of intensity 0, or one whose mask leaves a surface out, is a light all the same.
// Ambient light comes on top; what a material lights itself with does not.
static inline V3 unlit(const ApxFrame *frame) { return frame->light_count ? (V3){0, 0, 0} : (V3){1, 1, 1}; }
// The light that a surface gets, for the models that are not physical; light probes give these none.
static ApxContribution lighted(const ApxFrame *frame, const ApxItem *it, const ApxSurface *s) {
  const ApxMaterial *m = it->material;
  ApxContribution sum = {.ambient = frame->ambient, .diffuse = unlit(frame)};
  int glossy = m->model != APX_LAMBERT && s->specular.x + s->specular.y + s->specular.z > 0;
  EACH_LIGHT(l) {
    int parts = l->type == APX_AREA ? 4 : 1;
    for (int p = 0; p < parts; p++) {
      V3 L;
      float shadow;
      V3 come = arriving(l, s->position, s->normal, parts > 1 ? p + 4 : 0, &L, &shadow) / parts;
      float nl = simd_dot(s->normal, L);
      if (nl <= 0) continue;
      sum.diffuse += come * nl;
      if (glossy) {
        float g = m->model == APX_PHONG ? simd_dot(simd_reflect(-L, s->normal), s->view) : simd_dot(s->normal, unit(L + s->view));
        if (g > 0) sum.specular += come * powf(g, m->model == APX_PHONG ? s->shininess : 4 * s->shininess) * (1 - shadow * l->shadow.w);
      }
    }
  }
  return sum;
}
static V3 physically(const ApxFrame *frame, const ApxItem *it, const Look *k) {
  const ApxMaterial *m = it->material;
  const ApxSurface *s = &k->s;
  V3 N = s->normal, E = s->view, diffuse = s->diffuse.xyz, color = {0, 0, 0};
  float metal = s->metalness, rough = clampf(s->roughness, 0.045f, 1), a = rough * rough, a2 = a * a;
  V3 F0 = mix3((V3){0.04f, 0.04f, 0.04f}, diffuse, metal), matte = diffuse * (1 - metal);
  float nv = clampf(simd_dot(N, E), 1e-4f, 1), coat = m->has_coat ? clampf(number(&m->coat, &k->c), 0, 1) : 0;
  float coat_rough = m->has_coat ? clampf(number(&m->coat_roughness, &k->c), 0.045f, 1) : 1, coat2 = coat_rough * coat_rough * coat_rough * coat_rough;
  EACH_LIGHT(l) {
    int parts = l->type == APX_AREA ? 4 : 1;
    for (int p = 0; p < parts; p++) {
      V3 L;
      float shadow;
      V3 come = arriving(l, s->position, N, parts > 1 ? p + 4 : 0, &L, &shadow) / parts;
      float nl = simd_dot(N, L);
      if (nl <= 0) continue;
      V3 H = unit(L + E);
      float nh = clampf(simd_dot(N, H), 0, 1), vh = clampf(simd_dot(E, H), 0, 1), g = 0.5f / (nl * sqrtf(nv * nv * (1 - a2) + a2) + nv * sqrtf(nl * nl * (1 - a2) + a2));
      float grazing = 1 - vh, g5 = grazing * grazing * grazing * grazing * grazing;
      V3 F = F0 + (1 - F0) * g5;
      // a light of full strength on a white surface that faces it gives white, as with the other models: the factor pi is left out of both parts
      V3 one = matte * (1 - F) + F * (physical_spread(nh, a2) * g * (float)M_PI);
      if (coat > 0) one = one * (1 - coat * (0.04f + 0.96f * g5)) + coat * (0.04f + 0.96f * g5) * physical_spread(clampf(simd_dot(k->coat, H), 0, 1), coat2) * 0.25f * (float)M_PI;
      color += one * come * nl;
    }
  }
  V3 around = frame->ambient, mirrored = frame->ambient;
  const ApxSurroundings *from = it->probes && it->probes_replace ? it->probes : frame->surroundings;
  if (from) around += surrounding_light(from, N);
  if (it->probes && from != it->probes) around += surrounding_light(it->probes, N);
  const ApxSurroundings *seen = it->mirrored ? it->mirrored : frame->surroundings;
  if (seen) mirrored += looking(seen, simd_reflect(-E, N), rough * 0.9f);
  mirrored = mirrored * (1 - k->screen.w) + k->screen.xyz;
  if (m->has_self) around = s->selfIllumination.xyz;
  // an approximation of how much of the surroundings is mirrored, from the angle and the roughness
  float r0 = 1 - rough, r1 = 0.0425f - 0.0275f * rough, a004 = fminf(r0 * r0, exp2f(-9.28f * nv)) * r0 + r1;
  V3 mirror = F0 * (-1.04f * a004 + 1.04f - 0.572f * rough) + (1.04f * a004 - 0.04f + 0.022f * rough);
  return color + (around * matte + mirrored * max0(mirror)) * s->ambientOcclusion;
}
// The color, linear and multiplied by its alpha. given: the light that a shader worked out.
static V4 finished(const Work *w, const Face *f, const Look *k, const ApxContribution *given, double x, double y) {
  const ApxFrame *frame = w->frame;
  const ApxItem *it = f->item;
  const ApxMaterial *m = it->material;
  const ApxSurface *s = &k->s;
  float alpha = seen_part(m, s);
  V3 color = {0, 0, 0};
  if (m->model == APX_SHADOW_ONLY) {
    float dark = 0;
    EACH_LIGHT(l) {
      if (!l->map) continue;
      dark = 1 - (1 - dark) * (1 - in_shadow(l, s->position, s->normal) * l->shadow.w), color = l->shadow.xyz;
    }
    alpha *= dark;
  } else {
    if (m->model == APX_CONSTANT) color = s->diffuse.xyz + (m->ambient_is_diffuse ? (V3){0, 0, 0} : s->ambient.xyz * frame->ambient * s->ambientOcclusion);
    else if (m->model == APX_PHYSICAL && !given) color = physically(frame, it, k);
    else {
      ApxContribution own;
      if (!given) own = lighted(frame, it, s), given = &own;
      V3 ambient = m->ambient_is_diffuse ? s->diffuse.xyz : s->ambient.xyz;  // a shader that sets the diffuse color sets both
      color = ambient * given->ambient * s->ambientOcclusion + s->diffuse.xyz * (given->diffuse + (frame->light_count ? s->selfIllumination.xyz : (V3){0, 0, 0})) + s->specular.xyz * given->specular;
    }
    color += s->reflective.xyz;
    if (it->mirror && frame->reflection) {  // the picture of the other side, as deep as the floor lets see
      float u = clampf((float)x / w->width * frame->reflection_width - 0.5f, 0, frame->reflection_width - 1.001f);
      float v = clampf((float)y / w->height * frame->reflection_height - 0.5f, 0, frame->reflection_height - 1.001f);
      int ix = (int)u, iy = (int)v, right = ix + 1 < frame->reflection_width, down = iy + 1 < frame->reflection_height;
      const V4 *p = (const V4 *)frame->reflection + (size_t)iy * frame->reflection_width + ix;
      V4 top = p[0] + (p[right] - p[0]) * (u - ix), low = down ? p[frame->reflection_width] + (p[frame->reflection_width + right] - p[frame->reflection_width]) * (u - ix) : top;
      top += (low - top) * (v - iy);
      color = color * (1 - top.w * it->reflectivity) + top.xyz * it->reflectivity;
    }
    color = (color + s->emission.xyz) * s->multiply.xyz;
  }
  if (frame->fog_end > 0 && frame->fog_end > frame->fog_start) {
    float t = clampf((k->far_away - frame->fog_start) / (frame->fog_end - frame->fog_start), 0, 1);
    color = mix3(color, frame->fog, t <= 0 ? 0 : frame->fog_exponent == 1 ? t : powf(t, frame->fog_exponent));
  }
  return with(color * alpha, alpha);
}
static V4 shade(const Work *w, const Face *f, double x, double y) {
  Look k;
  return look(w, f, x, y, 0, &k) ? finished(w, f, &k, NULL, x, y) : (V4){0, 0, 0, 0};
}

// Shaders of the app: many samples of one item at once

typedef struct { uint32_t triangle, x, y, hit; float cx, cy, z[16]; } Waiting;  // a pixel: its first sample, the samples that it covers and their middle
typedef struct { Waiting *all; uint32_t count, room; } Queue;
static Waiting *wait_for(Queue *q) {
  if (q->count == q->room) {
    uint32_t room = q->room * 2 + 256;
    Waiting *more = realloc(q->all, room * sizeof *more);
    if (!more) return NULL;
    q->all = more, q->room = room;
  }
  return q->all + q->count++;
}
static void turned(ApxSurface *s, const M4 *m) {  // from the scene to the camera, or back
  s->position = simd_mul(*m, with(s->position, 1)).xyz;
  V3 *d[] = {&s->view, &s->normal, &s->tangent, &s->bitangent};
  for (int i = 0; i < 4; i++) *d[i] = simd_mul(*m, with(*d[i], 0)).xyz;
}
enum { MOST_AT_ONCE = 4096 };
// The colors of pixels of one item; what a shader threw away has gone[i] set.
static int shade_all(const Work *w, const Waiting *p, uint32_t n, V4 *color, uint32_t *gone) {
  const ApxFrame *frame = w->frame;
  const ApxItem *it = frame->items + w->triangle[p->triangle].item;
  uint32_t lights = 0;
  EACH_LIGHT(l) lights += l->type == APX_AREA ? 4 : 1;
  Look *k = aligned_alloc(16, n * sizeof *k);
  ApxSurface *s = aligned_alloc(16, n * sizeof *s);
  ApxContribution *c = aligned_alloc(16, n * sizeof *c);
  ApxShaderLight *l_ = it->stages & APX_STAGE_LIGHTING ? aligned_alloc(16, ((size_t)n * lights + 1) * sizeof *l_) : NULL;
  int done = k && s && c && (l_ || !(it->stages & APX_STAGE_LIGHTING));
  if (done) {
    ApxBatch b = {.surface = s, .light = c, .lights = l_, .light_count = lights, .color = color, .gone = gone, .count = n, .frame = frame, .item = it};
    M4 back = simd_inverse(frame->view);
    Face face = {.id = UINT32_MAX};
    memset(gone, 0, n * sizeof *gone), memset(k, 0, n * sizeof *k), memset(c, 0, n * sizeof *c);
    for (uint32_t i = 0; i < n; i++) {
      if (face.id != p[i].triangle) take_face(w, p[i].triangle, &face);
      look(w, &face, p[i].cx, p[i].cy, 1, k + i), s[i] = k[i].s, turned(s + i, &frame->view);
    }
    if (it->stages & APX_STAGE_SURFACE) it->modify(it->modifies, APX_STAGE_SURFACE, &b);
    for (uint32_t i = 0; i < n; i++) {
      k[i].s = s[i], turned(&k[i].s, &back), k[i].s.normal = unit(k[i].s.normal);
      if (!l_) { if (it->stages & APX_STAGE_FRAGMENT && it->material->model != APX_PHYSICAL) c[i] = lighted(frame, it, &k[i].s); continue; }
      c[i] = (ApxContribution){.ambient = frame->ambient, .diffuse = it->material->model == APX_PHYSICAL ? (V3){0, 0, 0} : unlit(frame)};
      uint32_t at = i * lights;
      EACH_LIGHT(l) {
        int parts = l->type == APX_AREA ? 4 : 1;
        for (int part = 0; part < parts; part++) {
          V3 L;
          float shadow;
          V3 come = arriving(l, k[i].s.position, k[i].s.normal, parts > 1 ? part + 4 : 0, &L, &shadow) / parts;
          l_[at++] = (ApxShaderLight){with(come, 1), simd_mul(frame->view, with(L, 0)).xyz};
        }
      }
    }
    if (l_ && lights) it->modify(it->modifies, APX_STAGE_LIGHTING, &b);
    for (uint32_t i = 0; i < n; i++) {
      if (face.id != p[i].triangle) take_face(w, p[i].triangle, &face);
      color[i] = finished(w, &face, k + i, l_ ? c + i : NULL, p[i].cx, p[i].cy);
    }
    if (it->stages & APX_STAGE_FRAGMENT) it->modify(it->modifies, APX_STAGE_FRAGMENT, &b);
  }
  free(k), free(s), free(c), free(l_);
  return done;
}
static inline V4 blended(V4 d, V4 s, const ApxMaterial *m) {
  V4 r;
  switch (m->blend) {
    case APX_ADD: r = with(d.xyz + s.xyz, d.w); break;
    case APX_SUBTRACT: r = with(max0(d.xyz - s.xyz), d.w); break;
    case APX_MULTIPLY: r = with(d.xyz * (s.xyz + 1 - s.w), d.w); break;
    case APX_SCREEN: r = with(d.xyz + s.xyz - d.xyz * s.xyz, d.w); break;
    case APX_REPLACE: r = s; break;
    case APX_MAX: r = (V4){fmaxf(d.x, s.x), fmaxf(d.y, s.y), fmaxf(d.z, s.z), fmaxf(d.w, s.w)}; break;
    default: r = s + d * (1 - s.w);
  }
  if (m->mask == 15) return r;
  return (V4){m->mask & 8 ? r.x : d.x, m->mask & 4 ? r.y : d.y, m->mask & 2 ? r.z : d.z, m->mask & 1 ? r.w : d.w};
}

// Bands

typedef struct { Work *work; uint32_t **list; uint32_t *count; uint8_t *bgra; size_t row; float *linear, *depth; } Job;
typedef struct { float dx, dy; double c; float edge; } Side;  // dx * x + dy * y + c is 0 on it and positive inside

static inline V4 developed(const ApxFrame *f, V4 c, float x, float y) {
  if (f->exposure != 1) c.xyz *= f->exposure;
  if (f->white > 1) {
    float l = luminance(c.xyz);
    c.xyz *= (1 + l / (f->white * f->white)) / (1 + l);
  }
  if (f->saturation != 1) {
    float l = luminance(c.xyz);
    c.xyz = max0(l + (c.xyz - l) * f->saturation);
  }
  if (f->contrast != 0) c.xyz = max0((c.xyz - 0.18f) * (1 + f->contrast) + 0.18f);
  if (f->vignette > 0) {
    float dx = 2 * x / f->width - 1, dy = 2 * y / f->height - 1;
    c.xyz *= clampf(1 - f->vignette * powf(clampf((dx * dx + dy * dy) / 2, 0, 1), f->vignette_power), 0, 1);
  }
  if (f->effects) c = apx_graded(f, c, x, y);
  return c;
}
static inline uint8_t level(float v) { return to_srgb[(int)(clampf(v, 0, 1) * 4096 + 0.5f)]; }
static inline void write_pixel(uint8_t *p, V4 c) {
  float a = clampf(c.w, 0, 1);
  if (a >= 0.9999f) p[0] = level(c.z), p[1] = level(c.y), p[2] = level(c.x), p[3] = 255;
  else if (a <= 0 && c.x + c.y + c.z <= 0) memset(p, 0, 4);
  else {  // the color is multiplied by the alpha after it is encoded
    float over = a > 0 ? 1 / a : 0;
    for (int i = 0; i < 3; i++) p[i] = (uint8_t)(level(c[2 - i] * over) * a + 0.5f);
    p[3] = (uint8_t)(a * 255 + 0.5f);
  }
}
static V4 behind(const ApxFrame *f, M4 back, float x, float y) {  // the background at a pixel
  if (f->background_sphere) {
    float nx = 2 * x / f->width - 1, ny = 1 - 2 * y / f->height;
    V4 far_point = simd_mul(back, (V4){nx, ny, 1, 1}), near_point = simd_mul(back, (V4){nx, ny, -1, 1});
    return with(looking(f->background_sphere, unit(far_point.xyz / far_point.w - near_point.xyz / near_point.w), 0), 1);
  }
  if (f->background_map) {
    float u = x / f->width, v = y / f->height;
    Coordinates c = {.at = {{u, v}, {u, v}}, .dx = {{1.f / f->width, 0}, {1.f / f->width, 0}}, .dy = {{0, 1.f / f->height}, {0, 1.f / f->height}}};
    V4 s = sample(f->background_map, &c);
    return s + f->background * (1 - s.w);
  }
  return f->background;
}
typedef struct { V4 *color; float *depth; int width, top; } Tiles;  // the samples of a band
static int settle(const Work *w, Queue *q, Tiles t, int solid) {  // shades what waits and puts it into the picture, all of one item after another
  int sx = w->frame->samples_x, n = sx * w->frame->samples_y;
  V4 *color = q->count ? aligned_alloc(16, MOST_AT_ONCE * sizeof *color) : NULL;
  uint32_t *gone = q->count ? malloc(MOST_AT_ONCE * sizeof *gone) : NULL;
  int done = !q->count || (color && gone);
  for (uint32_t i = 0; i < q->count && done;) {
    uint32_t item = w->triangle[q->all[i].triangle].item, many = 1;
    int quads = w->frame->items[item].quads;
    while (i + many < q->count && many < (quads ? MOST_AT_ONCE / 4 : MOST_AT_ONCE) && w->triangle[q->all[i + many].triangle].item == item) many++;
    const ApxMaterial *m = w->frame->items[item].material;
    if (quads) {  // with the places beside each, as if the triangle went on there
      Waiting *four = malloc(4 * (size_t)many * sizeof *four);
      for (uint32_t k = 0; four && k < 4 * many; k++) four[k] = q->all[i + k / 4], four[k].cx += k & 1 ? sx : 0, four[k].cy += k & 2 ? w->frame->samples_y : 0;
      done = four && shade_all(w, four, 4 * many, color, gone);
      for (uint32_t k = 1; k < many && done; k++) color[k] = color[4 * k], gone[k] = gone[4 * k];
      free(four);
    } else done = shade_all(w, q->all + i, many, color, gone);
    for (uint32_t k = 0; k < many && done; k++) {
      const Waiting *p = q->all + i + k;
      V4 c = color[k];
      if (!solid && (gone[k] || (c.w <= 0 && c.x + c.y + c.z <= 0 && m->blend != APX_REPLACE))) continue;
      if (solid) c.w = 1;
      for (int s = 0; s < n; s++) {
        if (!(p->hit >> s & 1)) continue;
        size_t o = (size_t)(p->y + s / sx) * t.width + p->x + s % sx;
        t.color[o] = solid ? c : blended(t.color[o], c, m);
        if (!solid && m->writes_depth && c.w > 0) t.depth[o] = p->z[s];
      }
    }
    i += many;
  }
  q->count = 0;
  free(color), free(gone);
  return done;
}
static int by_item(const void *a, const void *b, const Triangle *t) {
  uint32_t x = t[((const Waiting *)a)->triangle].item, y = t[((const Waiting *)b)->triangle].item;
  return x < y ? -1 : x > y;
}
static void sorted(Queue *q, const Triangle *t) {  // by item, each in its order; there are few items in a band
  Waiting *to = q->count > 1 ? malloc(q->count * sizeof *to) : NULL;
  if (!to) return;
  int ready = 1;
  for (uint32_t i = 1; i < q->count && ready; i++) ready = by_item(q->all + i - 1, q->all + i, t) <= 0;
  for (uint32_t step = 1; step < q->count && !ready; step *= 2) {
    for (uint32_t i = 0; i < q->count; i += 2 * step) {
      uint32_t a = i, b = i + step < q->count ? i + step : q->count, m = b, e = b + step < q->count ? b + step : q->count;
      for (uint32_t o = i; o < e; o++) to[o] = a < m && (b >= e || by_item(q->all + a, q->all + b, t) <= 0) ? q->all[a++] : q->all[b++];
    }
    memcpy(q->all, to, q->count * sizeof *to);
  }
  free(to);
}
static void draw_band(void *context, size_t band) {
  Job *job = context;
  Work *w = job->work;
  const ApxFrame *f = w->frame;
  int sx = f->samples_x, sy = f->samples_y, width = w->width, top = (int)band * BAND * sy, rows = w->height - top < BAND * sy ? w->height - top : BAND * sy, n = sx * sy;
  size_t samples = (size_t)width * rows;
  int shared = f->samples && !job->depth;
  float *depth = shared ? f->depths + (size_t)top * width : malloc(samples * sizeof *depth);
  uint32_t *id = job->depth ? NULL : calloc(samples, sizeof *id);  // 1 + the triangle that waits to be shaded
  V4 *color = job->depth ? NULL : shared ? f->samples + (size_t)top * width : aligned_alloc(16, samples * sizeof *color);
  if (!depth || (!job->depth && (!id || !color))) {
    __atomic_store_n(&w->failed, 1, __ATOMIC_RELAXED);
    free(id);
    if (!shared) free(depth), free(color);
    return;
  }
  Queue queue = {0};
  uint32_t *stamp = NULL, now = 1;  // for each pixel, when it began to wait
  Tiles tiles = {color, depth, width, top};
  if (!shared || !f->goes_on) for (size_t i = 0; i < samples; i++) depth[i] = -FLT_MAX;
  if (color && (!shared || !f->goes_on)) {
    int plain = !f->background_map && !f->background_sphere;
    M4 view = f->view, back;
    if (!plain) {
      view.columns[3] = (V4){0, 0, 0, 1}, back = simd_inverse(simd_mul(f->projection, view));
      for (int y = 0; y < rows; y += sy)
        for (int x = 0; x < width; x += sx) {
          V4 c = behind(f, back, x / sx + 0.5f, (top + y) / sy + 0.5f);
          for (int j = 0; j < sy; j++)
            for (int i = 0; i < sx; i++) color[(size_t)(y + j) * width + x + i] = c;
        }
    } else
      for (size_t i = 0; i < samples; i++) color[i] = f->background;
  }
  int waiting = 0;
  uint32_t last = UINT32_MAX, count = job->count[band];
  Face face = {.id = UINT32_MAX};
  for (uint32_t k = 0; k <= count; k++) {
    const Triangle *t = k < count ? w->triangle + job->list[band][k] : NULL;
    const ApxItem *it = t ? f->items + t->item : NULL;
    int solid = it && !it->transparent;
    if (queue.count && (!it || t->item != last) && (now++, !settle(w, &queue, tiles, 0))) __atomic_store_n(&w->failed, 1, __ATOMIC_RELAXED);
    if (waiting && (!it || (t->item != last && !solid))) {  // shade what is in front so far
      for (int y = 0; y < rows; y += sy)
        for (int x = 0; x < width; x += sx) {
          uint32_t *ids = id + (size_t)y * width + x;
          for (int s = 0; s < n; s++) {
            uint32_t one = ids[(size_t)(s / sx) * width + s % sx];
            if (!one) continue;
            float mx = 0, my = 0;
            int covered = 0;
            for (int q = s; q < n; q++)
              if (ids[(size_t)(q / sx) * width + q % sx] == one) mx += q % sx, my += q / sx, covered++;
            if (f->items[w->triangle[one - 1].item].stages) {
              Waiting *p = wait_for(&queue);
              if (!p) __atomic_store_n(&w->failed, 1, __ATOMIC_RELAXED);
              else *p = (Waiting){.triangle = one - 1, .x = x, .y = y, .cx = x + mx / covered + 0.5f, .cy = top + y + my / covered + 0.5f};
              for (int q = s; q < n; q++) {
                uint32_t *o = ids + (size_t)(q / sx) * width + q % sx;
                if (*o == one) *o = 0, p ? p->hit |= 1u << q : 0;
              }
              continue;
            }
            if (face.id != one - 1) take_face(w, one - 1, &face);
            V4 c = shade(w, &face, x + mx / covered + 0.5, top + y + my / covered + 0.5);
            c.w = 1;
            for (int q = s; q < n; q++) {
              size_t o = (size_t)(q / sx) * width + q % sx;
              if (ids[o] == one) color[(size_t)y * width + x + o] = c, ids[o] = 0;
            }
          }
        }
      waiting = 0;
      sorted(&queue, w->triangle);
      if (!settle(w, &queue, tiles, 1)) __atomic_store_n(&w->failed, 1, __ATOMIC_RELAXED);
    }
    if (!t) break;
    last = t->item;
    const Vertex *v[3] = {w->vertex + t->v[0], w->vertex + t->v[1], w->vertex + t->v[2]};
    double area = ((double)v[1]->x - v[0]->x) * ((double)v[2]->y - v[0]->y) - ((double)v[1]->y - v[0]->y) * ((double)v[2]->x - v[0]->x);
    if (area == 0) continue;
    Side side[3];
    for (int i = 0; i < 3; i++) {  // computed from the same end for both triangles of an edge, so that they never overlap and leave no gap
      const Vertex *a = v[(i + 1) % 3], *b = v[(i + 2) % 3];
      int turned = a->y > b->y || (a->y == b->y && a->x > b->x);
      if (turned) { const Vertex *swap = a; a = b, b = swap; }
      double dx = (double)a->y - b->y, dy = (double)b->x - a->x, c = -(dx * a->x + dy * a->y);
      int sign = turned == (area > 0) ? -1 : 1;
      side[i] = (Side){(float)(sign * dx), (float)(sign * dy), sign * c, 0};
      side[i].edge = side[i].dx > 0 || (side[i].dx == 0 && side[i].dy > 0) ? 0 : FLT_MIN;  // a sample exactly on an edge belongs to one side
    }
    double ia[3], ib[3], ic[3], za = 0, zb = 0, zc = 0;
    for (int i = 0; i < 3; i++) {
      const Vertex *p = v[(i + 1) % 3], *q = v[(i + 2) % 3];
      ia[i] = ((double)p->y - q->y) / area, ib[i] = ((double)q->x - p->x) / area, ic[i] = ((double)p->x * q->y - (double)q->x * p->y) / area;
      za += ia[i] * v[i]->z, zb += ib[i] * v[i]->z, zc += ic[i] * v[i]->z;
    }
    int y0 = t->y0 - top, y1 = t->y1 - top;
    if (y0 < 0) y0 = 0;
    if (y1 >= rows) y1 = rows - 1;
    const ApxMaterial *m = it->material;
    if (solid || job->depth) {
      uint32_t mine = job->list[band][k] + 1;
      for (int y = y0; y <= y1; y++) {
        float *z = depth + (size_t)y * width;
        double cy = top + y + 0.5;
        float at[3], zr = (float)(za * 0.5 + zb * cy + zc), zx = (float)za;
        int x0 = t->x0, x1 = t->x1, empty = 0;
        for (int i = 0; i < 3; i++) {
          double r = side[i].dy * cy + side[i].c;
          at[i] = (float)(r + side[i].dx * 0.5);
          // the part of the row that can be inside this side
          if (side[i].dx > 0) { double from = -r / side[i].dx - 1.5; if (from > x0) x0 = from > width ? width : (int)from; }
          else if (side[i].dx < 0) { double to = -r / side[i].dx + 0.5; if (to < x1) x1 = to < 0 ? -1 : (int)to; }
          else if (r < 0) empty = 1;
        }
        if (empty) continue;
        for (int x = x0; x <= x1; x++) {
          float d = zr + zx * x;
          if (at[0] + side[0].dx * x < side[0].edge || at[1] + side[1].dx * x < side[1].edge || at[2] + side[2].dx * x < side[2].edge || d <= z[x]) continue;
          z[x] = d;
          if (id) id[(size_t)y * width + x] = mine;
        }
      }
      waiting = id != NULL;
      continue;
    }
    int first = 1;
    for (int y = y0 / sy * sy; y <= y1; y += sy)
      for (int x = t->x0 / sx * sx; x <= t->x1; x += sx) {
        unsigned hit = 0;
        float mx = 0, my = 0, d[16] = {0};
        int covered = 0;
        for (int s = 0; s < n; s++) {
          int px = x + s % sx, py = y + s / sx;
          double cx = px + 0.5, cy = top + py + 0.5;
          if (px >= width || py >= rows) continue;
          int in = 1;
          for (int i = 0; i < 3 && in; i++) in = (float)(side[i].dy * cy + side[i].c + side[i].dx * 0.5) + side[i].dx * px >= side[i].edge;
          if (!in) continue;
          d[s] = (float)(za * cx + zb * cy + zc);
          float z = depth[(size_t)py * width + px];
          if (m->reads_depth && d[s] < z - fabsf(z) * 1e-6f) continue;
          hit |= 1u << s, covered++, mx += s % sx, my += s / sx;
        }
        if (!hit) continue;
        if (it->stages) {
          size_t pixel = (size_t)(y / sy) * f->width + x / sx;
          if (!stamp && !(stamp = calloc((size_t)f->width * BAND, sizeof *stamp))) { __atomic_store_n(&w->failed, 1, __ATOMIC_RELAXED); break; }
          if (stamp[pixel] == now || queue.count >= MOST_AT_ONCE) {  // one part of the item in front of another
            now++;
            if (!settle(w, &queue, tiles, 0)) __atomic_store_n(&w->failed, 1, __ATOMIC_RELAXED);
            // what was there before has a depth only now
            for (int s = 0; s < n; s++) {
              float z = hit >> s & 1 && m->reads_depth ? depth[(size_t)(y + s / sx) * width + x + s % sx] : -FLT_MAX;
              if (hit >> s & 1 && d[s] < z - fabsf(z) * 1e-6f) hit &= ~(1u << s), covered--, mx -= s % sx, my -= s / sx;
            }
            if (!hit) continue;
          }
          Waiting *p = wait_for(&queue);
          if (!p) { __atomic_store_n(&w->failed, 1, __ATOMIC_RELAXED); break; }
          stamp[pixel] = now;
          *p = (Waiting){.triangle = job->list[band][k], .x = x, .y = y, .hit = hit, .cx = x + mx / covered + 0.5f, .cy = top + y + my / covered + 0.5f};
          memcpy(p->z, d, sizeof p->z);
          continue;
        }
        if (first) take_face(w, job->list[band][k], &face), first = 0;
        V4 c = shade(w, &face, x + mx / covered + 0.5, top + y + my / covered + 0.5);
        if (c.w <= 0 && c.x + c.y + c.z <= 0 && m->blend != APX_REPLACE) continue;
        for (int s = 0; s < n; s++) {
          if (!(hit >> s & 1)) continue;
          size_t o = (size_t)(y + s / sx) * width + x + s % sx;
          color[o] = blended(color[o], c, m);
          if (m->writes_depth && c.w > 0) depth[o] = d[s];
        }
      }
  }
  if (job->depth) memcpy(job->depth + (size_t)top * width, depth, samples * sizeof *depth);
  else if (job->linear || job->bgra)
    for (int y = 0; y < rows; y += sy) {
      int py = (top + y) / sy;
      for (int x = 0; x < width; x += sx) {
        int px = x / sx;
        V4 c = {0, 0, 0, 0};
        if (n == 1) c = color[(size_t)y * width + x];
        else {
          for (int s = 0; s < n; s++) {  // what is brighter than white must not outweigh the other samples of its pixel
            V4 one = color[(size_t)(y + s / sx) * width + x + s % sx];
            c += f->develops || job->linear ? one : (V4){fminf(one.x, 1), fminf(one.y, 1), fminf(one.z, 1), one.w};
          }
          c /= n;
        }
        if (job->linear) ((V4 *)job->linear)[(size_t)py * f->width + px] = c;
        else write_pixel(job->bgra + py * job->row + 4 * (size_t)px, f->develops ? developed(f, c, px + 0.5f, py + 0.5f) : c);
      }
    }
  free(id), free(queue.all), free(stamp);
  if (!shared) free(depth), free(color);
}

static void glow(const ApxFrame *f, V4 *picture) {  // adds the brightest places, blurred, at a quarter of the size
  int w = (f->width + 3) / 4, h = (f->height + 3) / 4, r = (int)clampf(f->bloom_radius / 4, 1, 32);
  V4 *a = aligned_alloc(16, (size_t)w * h * sizeof *a), *b = aligned_alloc(16, (size_t)w * h * sizeof *b);
  if (a && b) {
    for (int y = 0; y < h; y++)
      for (int x = 0; x < w; x++) {
        V4 sum = {0, 0, 0, 0};
        int n = 0;
        for (int j = 4 * y; j < 4 * y + 4 && j < f->height; j++)
          for (int i = 4 * x; i < 4 * x + 4 && i < f->width; i++) {
            V3 c = picture[(size_t)j * f->width + i].xyz;
            float l = luminance(c);
            if (l > f->bloom_threshold) sum.xyz += c * ((l - f->bloom_threshold) / l);
            n++;
          }
        a[(size_t)y * w + x] = sum / n;
      }
    for (int pass = 0; pass < 4; pass++) {  // twice in each direction is close to a round blur
      int across = !(pass & 1), length = across ? w : h, lines = across ? h : w;
      size_t step = across ? 1 : w, line = across ? w : 1;
      for (int l = 0; l < lines; l++) {
        const V4 *from = a + l * line;
        V4 sum = {0, 0, 0, 0};
        for (int i = -r; i <= r; i++) sum += i < 0 || i >= length ? (V4){0, 0, 0, 0} : from[i * step];
        for (int i = 0; i < length; i++) {
          b[l * line + i * step] = sum / (2 * r + 1);
          if (i + r + 1 < length) sum += from[(i + r + 1) * step];
          if (i - r >= 0) sum -= from[(i - r) * step];
        }
      }
      V4 *swap = a;
      a = b, b = swap;
    }
    for (int y = 0; y < f->height; y++)
      for (int x = 0; x < f->width; x++) {
        float u = clampf((x + 0.5f) / 4 - 0.5f, 0, w - 1), v = clampf((y + 0.5f) / 4 - 0.5f, 0, h - 1);
        int ix = (int)u, iy = (int)v, nx = ix + 1 < w ? ix + 1 : ix, ny = iy + 1 < h ? iy + 1 : iy;
        V4 p = a[(size_t)iy * w + ix], q = a[(size_t)ny * w + ix];
        p += (a[(size_t)iy * w + nx] - p) * (u - ix), q += (a[(size_t)ny * w + nx] - q) * (u - ix);
        picture[(size_t)y * f->width + x].xyz += max0((p + (q - p) * (v - iy)).xyz) * f->bloom;
      }
  }
  free(a), free(b);
}

// How far each pixel is: of the samples that are there, or of what is solid.
static float *depths_of(const ApxFrame *f) {
  float *out = malloc((size_t)f->width * f->height * sizeof *out);
  if (!out) return NULL;
  if (f->samples) {
    int w = f->width * f->samples_x;
    for (size_t i = 0; i < (size_t)f->width * f->height; i++) out[i] = -FLT_MAX;
    for (int y = 0; y < f->height * f->samples_y; y++)
      for (int x = 0; x < w; x++) {
        float *to = out + (size_t)(y / f->samples_y) * f->width + x / f->samples_x;
        *to = fmaxf(*to, f->depths[(size_t)y * w + x]);
      }
    return out;
  }
  ApxFrame g = *f;
  ApxItem *items = aligned_alloc(16, ((size_t)f->item_count + 1) * sizeof *items);
  g.item_count = 0, g.samples_x = g.samples_y = 1, g.items = items;
  for (uint32_t i = 0; items && i < f->item_count; i++) if (!f->items[i].transparent) items[g.item_count++] = f->items[i];
  if (!items || !apx_raster(&g, NULL, 0, NULL, out)) free(out), out = NULL;
  free(items);
  return out;
}
static int finish(const ApxFrame *f, uint8_t *bgra, size_t row) {  // a picture that needs its neighbors, or a look at all of it
  size_t size = (size_t)f->width * f->height;
  const ApxEffects *e = f->effects;
  ApxFrame g = *f;
  V4 *picture = aligned_alloc(16, size * sizeof *picture), *spare = e ? aligned_alloc(16, size * sizeof *spare) : NULL;
  int done = picture && (spare || !e) && apx_raster(f, NULL, 0, (float *)picture, NULL);
  float *depth = done && e && e->focus ? depths_of(f) : NULL;  // of the samples only now, when they are drawn
  if (done && e) done = (depth || !e->focus) && apx_effects(f, &picture, &spare, depth);
  if (done && e && e->exposure) g.exposure *= exp2f(apx_exposure(e, picture, size));
  if (done && f->bloom > 0) glow(f, picture);
  for (int y = 0; y < f->height && done; y++)
    for (int x = 0; x < f->width; x++) write_pixel(bgra + y * row + 4 * (size_t)x, developed(&g, picture[(size_t)y * f->width + x], x + 0.5f, y + 0.5f));
  free(picture), free(spare), free(depth);
  return done;
}
int apx_raster(const ApxFrame *f, uint8_t *bgra, size_t row, float *linear, float *depth) {
  prepare();
  if (f->width < 1 || f->height < 1 || f->width > 16384 || f->height > 16384 || f->samples_x * f->samples_y > 16) return 0;
  if (bgra && !linear && !depth && (f->bloom > 0 || f->effects)) return finish(f, bgra, row);
  Work w = {.frame = f, .width = f->width * f->samples_x, .height = f->height * f->samples_y};
  for (uint32_t i = 0; i < f->item_count && !w.failed; i++) collect(&w, i);
  int bands = (f->height + BAND - 1) / BAND, high = BAND * f->samples_y;
  uint32_t *count = calloc(bands, sizeof *count), **list = calloc(bands, sizeof *list), *all = NULL;
  if (!w.failed && count && list) {
    size_t total = 0;
    for (size_t i = 0; i < w.triangles; i++)
      for (int b = w.triangle[i].y0 / high; b <= w.triangle[i].y1 / high; b++) count[b]++, total++;
    all = malloc((total + 1) * sizeof *all);
    if (all) {
      size_t at = 0;
      for (int b = 0; b < bands; b++) list[b] = all + at, at += count[b], count[b] = 0;
      for (uint32_t i = 0; i < w.triangles; i++)
        for (int b = w.triangle[i].y0 / high; b <= w.triangle[i].y1 / high; b++) list[b][count[b]++] = i;
      Job job = {&w, list, count, bgra, row, linear, depth};
      dispatch_apply_f(bands, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), &job, draw_band);
    }
  }
  int done = all && !w.failed;
  free(all), free(count), free(list), free(w.vertex), free(w.triangle);
  return done;
}
