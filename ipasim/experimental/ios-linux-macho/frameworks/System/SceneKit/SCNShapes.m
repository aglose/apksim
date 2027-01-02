// The triangles of the shapes. Every part is what one material covers. Texture coordinates go from the lower left corner of a side, seen from outside.
#import "SceneKit_Private.h"

@implementation ApxSCNMesh
- (void)measure {
  m.box = ApxNoBox;
  for (uint32_t i = 0; i < m.count; i++) m.box.low = apx_min(m.box.low, m.position[i]), m.box.high = apx_max(m.box.high, m.position[i]);
}
- (void)dealloc { apx_mesh_free(&m); }
@end

enum { MOST = 4000000 };  // points, or indexes of a part
typedef struct { ApxSCNMesh *mesh; uint32_t room; uint32_t indexRoom; BOOL failed; } Maker;
static uint32_t point(Maker *k, V3 p, V3 n, V2 t) {
  ApxMesh *m = &k->mesh->m;
  if (m->count == k->room) {
    uint32_t room = k->room * 2 + 256;
    V3 *a = room <= MOST ? realloc(m->position, room * sizeof *a) : NULL, *b;
    V2 *c;
    if (a) m->position = a;
    if (!a || !(b = realloc(m->normal, room * sizeof *b))) return k->failed = YES, 0;
    m->normal = b;
    if (!(c = realloc(m->uv[0], room * sizeof *c))) return k->failed = YES, 0;
    m->uv[0] = c, k->room = room;
  }
  m->position[m->count] = p, m->normal[m->count] = n, m->uv[0][m->count] = (V2){t.x, 1 - t.y};  // the shapes count from the bottom of a picture, textures from the top
  return m->count++;
}
static void part(Maker *k) {
  ApxMesh *m = &k->mesh->m;
  ApxPart *more = realloc(m->part, (m->parts + 1) * sizeof *more);
  if (!more) { k->failed = YES; return; }
  m->part = more, more[m->parts++] = (ApxPart){APX_TRIANGLES, NULL, 0, 1, 1, 1}, k->indexRoom = 0;
}
static void triangle(Maker *k, uint32_t a, uint32_t b, uint32_t c) {
  if (k->failed || !k->mesh->m.parts) return;
  ApxPart *p = k->mesh->m.part + k->mesh->m.parts - 1;
  if (p->count + 3 > k->indexRoom) {
    uint32_t room = k->indexRoom * 2 + 384, *more = room <= MOST * 3 ? realloc(p->index, room * sizeof *more) : NULL;
    if (!more) { k->failed = YES; return; }
    p->index = more, k->indexRoom = room;
  }
  p->index[p->count++] = a, p->index[p->count++] = b, p->index[p->count++] = c;
}
static Maker start(void) { return (Maker){[ApxSCNMesh new], 0, 0, NO}; }
static ApxSCNMesh *finished(Maker *k) {
  if (k->failed) return nil;
  [k->mesh measure];
  return k->mesh;
}
static int count(int n, int least) { return n < least ? least : n > 1000 ? 1000 : n; }
// A grid of (columns + 1) x (rows + 1) points that `at` gives; the first row is the lowest, and the first column on the left, seen from outside.
static void grid(Maker *k, int columns, int rows, void (^at)(int i, int j, V3 *p, V3 *n, V2 *t)) {
  uint32_t base = k->mesh->m.count;
  for (int j = 0; j <= rows && !k->failed; j++)
    for (int i = 0; i <= columns; i++) {
      V3 p, n;
      V2 t = {(float)i / columns, (float)j / rows};
      at(i, j, &p, &n, &t);
      point(k, p, n, t);
    }
  if (k->failed) return;
  const V3 *p = k->mesh->m.position + base;
  for (int j = 0; j < rows; j++)
    for (int i = 0; i < columns; i++) {
      uint32_t a = j * (columns + 1) + i, b = a + 1, c = a + columns + 1, d = c + 1;
      // where a side is only a point (the pole of a sphere) one triangle is enough
      if (!simd_equal(p[a], p[b]) && !simd_equal(p[b], p[d])) triangle(k, base + a, base + b, base + d);
      if (!simd_equal(p[c], p[d]) && !simd_equal(p[a], p[c])) triangle(k, base + a, base + d, base + c);
    }
}

ApxSCNMesh *ApxSCNPlaneMesh(double w, double h, int ws, int hs, double corner, int cs) {
  Maker k = start();
  if (!(w > 0) || !(h > 0) || corner < 0) return finished(&k);
  part(&k);
  if (corner > 0) {
    float r = MIN(corner, MIN(w, h) / 2);
    int n = count(cs, 1);
    uint32_t middle = point(&k, (V3){0, 0, 0}, (V3){0, 0, 1}, (V2){0.5f, 0.5f}), first = middle + 1;
    for (int q = 0; q < 4; q++)
      for (int i = 0; i <= n; i++) {
        float a = (q + (float)i / n) * (float)M_PI_2, x = (q == 0 || q == 3 ? 1 : -1) * (w / 2 - r) + r * cosf(a), y = (q < 2 ? 1 : -1) * (h / 2 - r) + r * sinf(a);
        point(&k, (V3){x, y, 0}, (V3){0, 0, 1}, (V2){x / w + 0.5f, y / h + 0.5f});
      }
    uint32_t all = 4 * (n + 1);
    for (uint32_t i = 0; i < all; i++) triangle(&k, middle, first + i, first + (i + 1) % all);
    return finished(&k);
  }
  ws = count(ws, 1), hs = count(hs, 1);
  grid(&k, ws, hs, ^(int i, int j, V3 *p, V3 *n, V2 *t) { *p = (V3){(t->x - 0.5f) * w, (t->y - 0.5f) * h, 0}, *n = (V3){0, 0, 1}; });
  return finished(&k);
}

// The six sides in the order front, right, back, left, top, bottom (UNDOCUMENTED): where each looks, and what is right and up on it.
static const V3 sides[6][3] = {{{0, 0, 1}, {1, 0, 0}, {0, 1, 0}}, {{1, 0, 0}, {0, 0, -1}, {0, 1, 0}}, {{0, 0, -1}, {-1, 0, 0}, {0, 1, 0}},
                               {{-1, 0, 0}, {0, 0, 1}, {0, 1, 0}}, {{0, 1, 0}, {1, 0, 0}, {0, 0, -1}}, {{0, -1, 0}, {1, 0, 0}, {0, 0, 1}}};
// A step of a side with a rounded border: how far it is along the flat part (-1 to 1), and how it leans.
static void leaning(int i, int flat, int round, float *along, float *lean) {
  int all = flat + 2 * round;
  if (i < round) *along = -1, *lean = -tanf((float)M_PI_4 * (round - i) / round);
  else if (i > all - round) *along = 1, *lean = tanf((float)M_PI_4 * (i - all + round) / round);
  else *along = 2 * (float)(i - round) / flat - 1, *lean = 0;
}
ApxSCNMesh *ApxSCNBoxMesh(double w, double h, double l, int ws, int hs, int ls, double chamfer, int cs) {
  Maker k = start();
  if (!(w > 0) || !(h > 0) || !(l > 0)) return finished(&k);
  V3 half = {w / 2, h / 2, l / 2};
  float r = MAX(0, MIN(chamfer, MIN(w, MIN(h, l)) / 2));
  int round = r > 0 ? count(cs, 1) : 0;
  const int segments[3] = {count(ws, 1), count(hs, 1), count(ls, 1)};
  for (int s = 0; s < 6; s++) {
    V3 out = sides[s][0], right = sides[s][1], up = sides[s][2];
    int a = right.x ? 0 : right.y ? 1 : 2, b = up.x ? 0 : up.y ? 1 : 2, fa = segments[a], fb = segments[b];
    float ha = half[a], hb = half[b], ho = fabsf(simd_dot(out, half));
    part(&k);
    grid(&k, fa + 2 * round, fb + 2 * round, ^(int i, int j, V3 *p, V3 *n, V2 *t) {
      float x, y, lx, ly;
      leaning(i, fa, round, &x, &lx), leaning(j, fb, round, &y, &ly);
      V3 lean = simd_normalize(out + right * lx + up * ly);
      *n = lean;
      *p = right * (x * (ha - r)) + up * (y * (hb - r)) + out * (ho - r) + lean * r;
      *t = (V2){simd_dot(*p, right) / ha / 2 + 0.5f, simd_dot(*p, up) / hb / 2 + 0.5f};
    });
  }
  return finished(&k);
}
ApxSCNMesh *ApxSCNPyramidMesh(double w, double h, double l, int ws, int hs, int ls) {  // stands on the plane y = 0
  Maker k = start();
  if (!(w > 0) || !(h > 0) || !(l > 0)) return finished(&k);
  for (int s = 0; s < 4; s++) {
    V3 out = sides[s][0], right = sides[s][1];
    float wide = right.x ? w : l, deep = right.x ? l : w;
    V3 n0 = simd_normalize((V3){out.x * h, deep / 2, out.z * h});
    part(&k);
    grid(&k, count(right.x ? ws : ls, 1), count(hs, 1), ^(int i, int j, V3 *p, V3 *n, V2 *t) {
      float left = 1 - t->y;
      *p = right * ((t->x - 0.5f) * wide * left) + out * (deep / 2 * left) + (V3){0, t->y * h, 0}, *n = n0;
    });
  }
  part(&k);
  grid(&k, count(ws, 1), count(ls, 1), ^(int i, int j, V3 *p, V3 *n, V2 *t) { *p = (V3){(t->x - 0.5f) * w, 0, (t->y - 0.5f) * l}, *n = (V3){0, -1, 0}; });
  return finished(&k);
}

static V3 around(float u, float r, float y) {  // u from 0 to 1, from the back round to the right as seen from the front; +z is in the middle
  float a = (2 * u - 1) * (float)M_PI;
  return (V3){r * sinf(a), y, r * cosf(a)};
}
// What the line of points (radius, height), from the lowest to the highest, makes when it turns around the y axis; `inner`: seen from the axis.
static void turned(Maker *k, const V2 *line, const V2 *normal, int n, int radial, BOOL inner) {
  float length = 0, *at = calloc(n, sizeof *at);
  if (!at) { k->failed = YES; return; }
  for (int i = 1; i < n; i++) at[i] = length += simd_distance(line[i], line[i - 1]);
  part(k);
  grid(k, radial, n - 1, ^(int i, int j, V3 *p, V3 *q, V2 *t) {
    float u = i == radial ? 0 : t->x;  // the last column is exactly where the first is
    *p = around(inner ? 1 - u : u, line[j].x, line[j].y), *q = around(inner ? 1 - u : u, normal[j].x, normal[j].y);
    if (length > 0) t->y = at[j] / length;
  });
  free(at);
}
static void disc(Maker *k, float inner, float outer, float y, int radial, BOOL up) {  // of the end of a cylinder
  part(k);
  grid(k, radial, 1, ^(int i, int j, V3 *p, V3 *n, V2 *t) {
    float u = i == radial ? 0 : t->x, r = (j == 1) == up ? inner : outer;
    *p = around(u, r, y), *n = (V3){0, up ? 1 : -1, 0};
    if (!up) *p = around(u, r, y);
    *t = (V2){p->x / outer / 2 + 0.5f, (up ? -p->z : p->z) / outer / 2 + 0.5f};
  });
}
// A cylinder, a cone or a tube: `inner` is the radius of the hole.
static ApxSCNMesh *column(double top, double bottom, double inner, double h, int radial, int hs) {
  Maker k = start();
  if (!(h > 0) || top < 0 || bottom < 0 || !(top + bottom > 0) || inner < 0) return finished(&k);
  radial = count(radial, 3), hs = count(hs, 1);
  V2 *line = calloc(hs + 1, sizeof *line), *normal = calloc(hs + 1, sizeof *normal), out = simd_normalize((V2){h, bottom - top});
  if (line && normal) {
    for (int i = 0; i <= hs; i++) line[i] = (V2){bottom + (top - bottom) * i / hs, h * i / hs - h / 2}, normal[i] = out;
    turned(&k, line, normal, hs + 1, radial, NO);
    if (inner > 0) {
      for (int i = 0; i <= hs; i++) line[i].x = inner, normal[i] = (V2){-1, 0};
      turned(&k, line, normal, hs + 1, radial, YES);
    }
    if (top > 0) disc(&k, inner, top, h / 2, radial, YES);
    if (bottom > 0) disc(&k, inner, bottom, -h / 2, radial, NO);
  } else k.failed = YES;
  free(line), free(normal);
  return finished(&k);
}
ApxSCNMesh *ApxSCNColumnMesh(double top, double bottom, double inner, double h, int radial, int hs) { return column(top, bottom, inner, h, radial, hs); }
ApxSCNMesh *ApxSCNCapsuleMesh(double r, double h, int radial, int cap, int hs) {
  Maker k = start();
  if (!(r > 0) || !(h > 0)) return finished(&k);
  cap = count(cap, 1), hs = count(hs, 1);
  float half = MAX(0, h / 2 - r);
  int n = 2 * (cap + 1) + hs - 1, at = 0;
  V2 *line = calloc(n + 1, sizeof *line), *normal = calloc(n + 1, sizeof *normal);
  if (line && normal) {
    for (int i = 0; i <= cap; i++) {
      float a = (float)M_PI_2 * i / cap;
      normal[at] = (V2){i ? sinf(a) : 0, -cosf(a)}, line[at] = normal[at] * (float)r - (V2){0, half}, at++;
    }
    for (int i = 1; i < hs; i++) normal[at] = (V2){1, 0}, line[at++] = (V2){r, half * (2 * (float)i / hs - 1)};
    for (int i = 0; i <= cap; i++) {
      float a = (float)M_PI_2 * i / cap;
      normal[at] = (V2){i < cap ? cosf(a) : 0, sinf(a)}, line[at] = normal[at] * (float)r + (V2){0, half}, at++;
    }
    turned(&k, line, normal, at, count(radial, 3), NO);
  } else k.failed = YES;
  free(line), free(normal);
  return finished(&k);
}
ApxSCNMesh *ApxSCNTorusMesh(double ring, double pipe, int rs, int ps) {
  Maker k = start();
  if (!(ring > 0) || !(pipe > 0)) return finished(&k);
  ps = count(ps, 3);
  part(&k);
  int columns = count(rs, 3);
  grid(&k, columns, ps, ^(int i, int j, V3 *p, V3 *n, V2 *t) {
    float a = 2 * (float)M_PI * (j % ps) / ps, u = (float)(i % columns) / columns;  // from the outside over the top to the inside
    *n = around(u, 1, 0) * cosf(a) + (V3){0, sinf(a), 0}, *p = around(u, ring, 0) + *n * (float)pipe;
  });
  return finished(&k);
}
ApxSCNMesh *ApxSCNSphereMesh(double r, int segments, BOOL geodesic) {
  Maker k = start();
  if (!(r > 0)) return finished(&k);
  if (!geodesic) {
    int around_it = count(segments, 3), n = MAX(2, around_it / 2) + 1;
    V2 line[502], normal[502];
    for (int i = 0; i < n; i++) {
      float a = (float)M_PI * i / (n - 1);
      normal[i] = (V2){i && i < n - 1 ? sinf(a) : 0, -cosf(a)}, line[i] = normal[i] * (float)r;
    }
    turned(&k, line, normal, n, around_it, NO);
    return finished(&k);
  }
  // twenty triangles, each cut into smaller ones and pushed out to the sphere
  const float g = (1 + sqrtf(5)) / 2;
  const V3 corner[12] = {{-1, g, 0}, {1, g, 0}, {-1, -g, 0}, {1, -g, 0}, {0, -1, g}, {0, 1, g}, {0, -1, -g}, {0, 1, -g}, {g, 0, -1}, {g, 0, 1}, {-g, 0, -1}, {-g, 0, 1}};
  static const uint8_t face[20][3] = {{0, 11, 5}, {0, 5, 1}, {0, 1, 7}, {0, 7, 10}, {0, 10, 11}, {1, 5, 9}, {5, 11, 4}, {11, 10, 2}, {10, 7, 6}, {7, 1, 8},
                                      {3, 9, 4}, {3, 4, 2}, {3, 2, 6}, {3, 6, 8}, {3, 8, 9}, {4, 9, 5}, {2, 4, 11}, {6, 2, 10}, {8, 6, 7}, {9, 8, 1}};
  int n = MIN(count(segments, 1), 128);
  part(&k);
  for (int f = 0; f < 20 && !k.failed; f++) {
    V3 a = corner[face[f][0]], b = corner[face[f][1]], c = corner[face[f][2]], middle = simd_normalize(a + b + c);
    float turn = atan2f(middle.x, middle.z);
    uint32_t base = k.mesh->m.count;
    for (int j = 0; j <= n; j++)
      for (int i = 0; i <= n - j; i++) {
        V3 d = simd_normalize(a * (float)(n - i - j) + b * (float)i + c * (float)j);
        float u = atan2f(d.x, d.z);
        // near the seam and the poles the coordinates stay next to those of the middle of the triangle
        if (d.x * d.x + d.z * d.z < 1e-8f) u = turn;
        if (u - turn > (float)M_PI) u -= 2 * (float)M_PI;
        if (turn - u > (float)M_PI) u += 2 * (float)M_PI;
        point(&k, d * (float)r, d, (V2){u / 2 / (float)M_PI + 0.5f, asinf(MAX(-1, MIN(1, d.y))) / (float)M_PI + 0.5f});
      }
    for (int j = 0, row = base; j < n; row += n - j + 1, j++)
      for (int i = 0; i < n - j; i++) {
        uint32_t p = row + i, q = p + n - j + 1;
        triangle(&k, p, p + 1, q);
        if (i + 1 < n - j) triangle(&k, p + 1, q + 1, q);
      }
  }
  return finished(&k);
}

// ---- Outlines ----
typedef struct { V2 *p; int n, room; } Line;
typedef struct { Line *line; int n; V2 last, first; double flat; BOOL failed; int total; } Outline;
static void more(Outline *o, V2 p) {
  if (!o->n || o->failed) return;
  Line *l = o->line + o->n - 1;
  o->last = p;
  if (l->n && simd_distance(l->p[l->n - 1], p) < 1e-5f) return;
  if (l->n == l->room) {
    V2 *q = realloc(l->p, (l->room = l->room * 2 + 32) * sizeof *q);
    if (!q || o->total > 200000) { o->failed = YES; if (q) l->p = q; return; }
    l->p = q;
  }
  l->p[l->n++] = p, o->total++;
}
static void begin(Outline *o, V2 p) {
  Line *l = realloc(o->line, (o->n + 1) * sizeof *l);
  if (!l) { o->failed = YES; return; }
  o->line = l, l[o->n++] = (Line){NULL, 0, 0}, o->first = p;
  more(o, p);
}
static void element(void *info, const CGPathElement *e) {
  Outline *o = info;
  V2 p[3];
  int n = e->type == kCGPathElementAddCurveToPoint ? 3 : e->type == kCGPathElementAddQuadCurveToPoint ? 2 : e->type == kCGPathElementCloseSubpath ? 0 : 1;
  for (int i = 0; i < n; i++) p[i] = (V2){e->points[i].x, e->points[i].y};
  if (e->type == kCGPathElementMoveToPoint) return begin(o, p[0]);
  if (e->type == kCGPathElementCloseSubpath) { more(o, o->first); return; }
  if (e->type == kCGPathElementAddLineToPoint) return more(o, p[0]);
  V2 a = o->last;
  if (n == 2) p[2] = p[1], p[1] = p[1] + (p[0] - p[1]) * (2 / 3.f), p[0] = a + (p[0] - a) * (2 / 3.f);
  // as many steps as keep the lines within the flatness of the curve
  float bend = MAX(simd_length(a - 2 * p[0] + p[1]), simd_length(p[0] - 2 * p[1] + p[2]));
  int steps = (int)ceilf(sqrtf(0.75f * bend / MAX(1e-4, o->flat)));
  steps = MAX(1, MIN(64, steps));
  for (int i = 1; i <= steps; i++) {
    float t = (float)i / steps, u = 1 - t;
    more(o, a * (u * u * u) + p[0] * (3 * u * u * t) + p[1] * (3 * u * t * t) + p[2] * (t * t * t));
  }
}
static float area(const V2 *p, int n) {
  float a = 0;
  for (int i = 0, j = n - 1; i < n; j = i++) a += p[j].x * p[i].y - p[i].x * p[j].y;
  return a / 2;
}
static BOOL within(const V2 *p, int n, V2 q) {
  BOOL in = NO;
  for (int i = 0, j = n - 1; i < n; j = i++)
    if ((p[i].y > q.y) != (p[j].y > q.y) && q.x < (p[j].x - p[i].x) * (q.y - p[i].y) / (p[j].y - p[i].y) + p[i].x) in = !in;
  return in;
}
static float cross2(V2 a, V2 b, V2 c) { return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x); }
typedef struct { V2 p; uint32_t id; } Dot;
// Cuts a polygon that runs counterclockwise into triangles, one corner after the other. Holes were joined to it by a line there and back.
static void cut(Dot *d, int n, void (^use)(uint32_t a, uint32_t b, uint32_t c)) {
  int stuck = 0, i = 0;
  while (n > 3) {
    if (i >= n) i = 0;
    Dot *a = d + (i + n - 1) % n, *b = d + i, *c = d + (i + 1) % n;
    float turn = cross2(a->p, b->p, c->p);
    BOOL ear = turn > 0;
    if (ear && stuck < 2 * n)
      for (int k = 0; k < n && ear; k++) {
        V2 q = d[k].p;
        if (simd_equal(q, a->p) || simd_equal(q, b->p) || simd_equal(q, c->p)) continue;
        if (cross2(a->p, b->p, q) >= 0 && cross2(b->p, c->p, q) >= 0 && cross2(c->p, a->p, q) >= 0) ear = NO;
      }
    if (ear || turn == 0 || stuck >= 3 * n) {  // a corner without area goes; so does any if the outline crosses itself
      if (turn > 0) use(a->id, b->id, c->id);
      memmove(d + i, d + i + 1, (n - i - 1) * sizeof *d), n--, stuck = 0;
      if (i) i--;
      else i = n - 1;
    } else i++, stuck++;
  }
  if (n == 3 && cross2(d[0].p, d[1].p, d[2].p) > 0) use(d[0].id, d[1].id, d[2].id);
}
// Joins a hole to the polygon around it, at a corner that sees the hole's rightmost point.
static int joined(Dot *d, int n, const Dot *hole, int m) {
  int right = 0, best = -1;
  for (int i = 1; i < m; i++) if (hole[i].p.x > hole[right].p.x) right = i;
  V2 h = hole[right].p;
  float x = INFINITY;
  for (int i = 0; i < n; i++) {  // the first edge on the way to the right
    V2 a = d[i].p, b = d[(i + 1) % n].p;
    if (!(a.y <= h.y && b.y >= h.y) || a.y == b.y) continue;
    float at = a.x + (b.x - a.x) * (h.y - a.y) / (b.y - a.y);
    if (at >= h.x && at < x) x = at, best = a.x > b.x ? i : (i + 1) % n;
  }
  if (best < 0) return n;
  V2 q = d[best].p, hit = {x, h.y};
  float least = INFINITY;
  for (int i = 0; i < n; i++) {  // a corner between them hides that one: take the one at the flattest angle
    V2 p = d[i].p;
    if (i == best || p.x < h.x || simd_equal(p, q)) continue;
    float s = cross2(h, hit, q) > 0 ? 1 : -1;
    if (s * cross2(h, hit, p) < 0 || s * cross2(hit, q, p) < 0 || s * cross2(q, h, p) < 0) continue;
    if (cross2(d[(i + n - 1) % n].p, p, d[(i + 1) % n].p) > 0) continue;  // sticks out: cannot hide
    float angle = fabsf(p.y - h.y) / MAX(1e-9f, p.x - h.x);
    if (angle < least) least = angle, best = i;
  }
  // the way there, once round the hole, and the way back
  memmove(d + best + m + 3, d + best + 1, (n - best - 1) * sizeof *d);
  Dot from = d[best];
  for (int i = 0; i <= m; i++) d[best + 1 + i] = hole[(right + i) % m];
  d[best + m + 2] = from;
  return n + m + 2;
}
// Both sides, the rim, and the rounded edges.
ApxSCNMesh *ApxSCNExtruded(UIBezierPath *path, double flatness, double depth, double chamfer, SCNChamferMode mode, UIBezierPath *profile, int chamferSegments) {
  Maker maker = start(), *k = &maker;  // blocks change it
  Outline o = {.flat = flatness > 0 ? flatness : 0.6};
  if (path && !path.isEmpty) CGPathApply(path.CGPath, &o, element);
  BOOL evenOdd = path.usesEvenOddFillRule;
  int *level = calloc(o.n + 1, sizeof *level), *winding = calloc(o.n + 1, sizeof *winding);
  BOOL *drawn = calloc(o.n + 1, sizeof *drawn);
  if (o.failed || !level || !winding || !drawn || o.n > 5000) k->failed = YES;  // all outlines are freed at the end
  V2 low = {INFINITY, INFINITY}, high = {-INFINITY, -INFINITY};
  for (int i = 0; i < o.n && !k->failed; i++) {
    Line *l = o.line + i;
    while (l->n > 1 && simd_distance(l->p[0], l->p[l->n - 1]) < 1e-5f) l->n--;
    if (l->n < 3 || area(l->p, l->n) == 0) l->n = 0;
    for (int j = 0; j < l->n; j++) low.x = MIN(low.x, l->p[j].x), low.y = MIN(low.y, l->p[j].y), high.x = MAX(high.x, l->p[j].x), high.y = MAX(high.y, l->p[j].y);
  }
  // which outlines are the edge of something: how often each lies in the others
  for (int i = 0; i < o.n && !k->failed; i++) {
    Line *l = o.line + i;
    if (!l->n) continue;
    int in = 0, wind = 0;
    for (int j = 0; j < o.n; j++)
      if (j != i && o.line[j].n && within(o.line[j].p, o.line[j].n, l->p[0])) in++, wind += area(o.line[j].p, o.line[j].n) > 0 ? 1 : -1;
    int own = area(l->p, l->n) > 0 ? 1 : -1;
    BOOL outside = evenOdd ? in & 1 : wind != 0, inside = evenOdd ? !(in & 1) : wind + own != 0;
    level[i] = in, drawn[i] = outside != inside;
    BOOL hole = outside;
    winding[i] = hole ? -1 : 1;
    if ((own > 0) == hole)  // edges run counterclockwise, holes clockwise
      for (int a = 0, b = l->n - 1; a < b; a++, b--) { V2 t = l->p[a]; l->p[a] = l->p[b], l->p[b] = t; }
  }
  depth = MAX(0, depth);
  chamfer = depth > 0 ? MIN(MAX(0, chamfer), depth / 2) : 0;
  BOOL front = chamfer > 0 && mode != SCNChamferModeBack, back = chamfer > 0 && mode != SCNChamferModeFront;
  // the contour of a rounded edge, from the side (1, 0) to the face (0, 1)
  Outline round = {.flat = 0.01};
  if (chamfer > 0) {
    if (profile && !profile.isEmpty) CGPathApply(profile.CGPath, &round, element);
    if (!round.n || round.line[0].n < 2) {
      int n = MAX(1, MIN(64, chamferSegments));
      begin(&round, (V2){1, 0});
      for (int i = 1; i <= n; i++) more(&round, (V2){cosf((float)M_PI_2 * i / n), sinf((float)M_PI_2 * i / n)});
    }
  }
  V2 size = high - low;
  size = (V2){size.x > 0 ? size.x : 1, size.y > 0 ? size.y : 1};
  // where a point goes when the outline is made narrower by a distance: along the middle of its two edges
  V2 (^narrow)(const Line *, int, float) = ^V2(const Line *l, int i, float by) {
    V2 p = l->p[i], a = p - l->p[(i + l->n - 1) % l->n], b = l->p[(i + 1) % l->n] - p;
    a = simd_normalize(a), b = simd_normalize(b);
    V2 n = (V2){-a.y, a.x} + (V2){-b.y, b.x};
    float s = simd_length_squared(n);
    return s > 0.1f ? p + n * (2 * by / s) : p + (V2){-a.y, a.x} * by;
  };
  for (int side = 0; side < (depth > 0 ? 2 : 1) && !k->failed; side++) {
    float z = side ? -depth / 2 : depth / 2, by = (side ? back : front) ? chamfer : 0;
    part(k);
    for (int i = 0; i < o.n; i++) {
      if (!drawn[i] || winding[i] < 0) continue;
      int n = o.line[i].n, most = n;
      for (int j = 0; j < o.n; j++) most += drawn[j] && winding[j] < 0 ? o.line[j].n + 2 : 0;
      Dot *d = calloc(most + 4, sizeof *d);
      if (!d) { k->failed = YES; break; }
      void (^take)(const Line *, Dot *) = ^(const Line *l, Dot *to) {
        for (int j = 0; j < l->n; j++) {
          V2 p = by > 0 ? narrow(l, j, by) : l->p[j], t = (p - low) / size;
          to[j] = (Dot){p, point(k, (V3){p.x, p.y, z}, (V3){0, 0, side ? -1 : 1}, (V2){side ? 1 - t.x : t.x, t.y})};
        }
      };
      take(o.line + i, d);
      // its own holes, the one that reaches furthest to the right first
      int holes[256], h = 0;
      for (int j = 0; j < o.n && h < 256; j++)
        if (drawn[j] && winding[j] < 0 && o.line[j].n && level[j] == level[i] + 1 && within(o.line[i].p, o.line[i].n, o.line[j].p[0])) holes[h++] = j;
      float (^reach)(int) = ^float(int j) { float x = -INFINITY; for (int q = 0; q < o.line[j].n; q++) x = MAX(x, o.line[j].p[q].x); return x; };
      for (int a = 1; a < h; a++) for (int b = a; b && reach(holes[b]) > reach(holes[b - 1]); b--) { int t = holes[b]; holes[b] = holes[b - 1], holes[b - 1] = t; }
      for (int a = 0; a < h; a++) {
        Dot *inner = calloc(o.line[holes[a]].n, sizeof *inner);
        if (!inner) { k->failed = YES; break; }
        take(o.line + holes[a], inner), n = joined(d, n, inner, o.line[holes[a]].n);
        free(inner);
      }
      if (!k->failed) cut(d, n, ^(uint32_t a, uint32_t b, uint32_t c) { if (side) triangle(k, a, c, b); else triangle(k, a, b, c); });
      free(d);
    }
  }
  // the rim, and the two rounded edges
  for (int strip = 0; strip < 3 && depth > 0 && !k->failed; strip++) {
    if ((strip == 1 && !front) || (strip == 2 && !back)) continue;
    part(k);
    const Line *r = strip ? &round.line[0] : NULL;
    int rows = strip ? r->n - 1 : 1;
    for (int i = 0; i < o.n; i++) {
      const Line *l = o.line + i;
      if (!drawn[i]) continue;
      float length = 0, went = 0;
      for (int j = 0; j < l->n; j++) length += simd_distance(l->p[j], l->p[(j + 1) % l->n]);
      for (int j = 0; j < l->n && !k->failed; j++) {
        int next = (j + 1) % l->n;
        V2 a = l->p[j], b = l->p[next], e = simd_normalize(b - a), out = {e.y, -e.x};
        // a smooth curve is lit as one: the direction of a corner is shared if it turns little
        V2 (^toward)(int, V2) = ^V2(int at, V2 own) {
          V2 before = simd_normalize(l->p[at] - l->p[(at + l->n - 1) % l->n]), after = simd_normalize(l->p[(at + 1) % l->n] - l->p[at]);
          return simd_dot(before, after) > 0.85f ? simd_normalize((V2){before.y, -before.x} + (V2){after.y, -after.x}) : own;
        };
        V2 na = toward(j, out), nb = toward(next, out);
        float step = simd_distance(a, b), ua = went / length, ub = (went + step) / length;
        went += step;
        uint32_t base = k->mesh->m.count;
        for (int q = 0; q <= rows; q++) {
          float z, by = 0, v = (float)q / rows;
          V2 lean = {1, 0};  // how much the surface looks out and to the front
          if (strip) {
            V2 c = r->p[q], along = simd_normalize(r->p[MIN(q + 1, rows)] - r->p[MAX(q - 1, 0)]);
            by = (1 - c.x) * chamfer, z = depth / 2 - chamfer + c.y * chamfer, lean = (V2){along.y, -along.x};
            if (lean.x + lean.y < 0) lean = -lean;
          } else z = q ? depth / 2 - (front ? chamfer : 0) : -depth / 2 + (back ? chamfer : 0);
          float zz = strip == 2 ? -z : z, face = strip == 2 ? -lean.y : lean.y;
          V2 pa = by > 0 ? narrow(l, j, by) : a, pb = by > 0 ? narrow(l, next, by) : b;
          point(k, (V3){pa.x, pa.y, zz}, (V3){na.x * lean.x, na.y * lean.x, face}, (V2){ua, v});
          point(k, (V3){pb.x, pb.y, zz}, (V3){nb.x * lean.x, nb.y * lean.x, face}, (V2){ub, v});
        }
        for (int q = 0; q < rows; q++) {
          uint32_t p = base + 2 * q;
          if (strip == 2) triangle(k, p, p + 3, p + 1), triangle(k, p, p + 2, p + 3);
          else triangle(k, p, p + 1, p + 3), triangle(k, p, p + 3, p + 2);
        }
      }
    }
  }
  for (int i = 0; i < o.n; i++) free(o.line[i].p);
  for (int i = 0; i < round.n; i++) free(round.line[i].p);
  free(o.line), free(round.line), free(level), free(winding), free(drawn);
  return finished(k);
}
