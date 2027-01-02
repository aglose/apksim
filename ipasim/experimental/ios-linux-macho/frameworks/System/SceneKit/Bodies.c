// See Bodies.h. The nearest points of two solids come from the simplex method of Gilbert, Johnson and Keerthi; how deep they are in each other from a polytope that
// grows to the surface of their difference (Van den Bergen). The faces that look at each other are then clipped, which gives places enough to stand on.
#include "Bodies.h"
#include <math.h>
#include <string.h>

static D3 unit(D3 v, D3 otherwise) { double l = simd_length(v); return l > 1e-12 ? v / l : otherwise; }
ApxPose apx_pose(const ApxPose *o, const ApxPose *i) { return (ApxPose){simd_mul(o->turn, i->turn), apx_out(o, i->at)}; }

typedef struct { const ApxSolid *s; ApxPose pose; D3 one[3]; int single; double skin; } Shape;  // single: one triangle; skin: a radius about the points
static D3 furthest(const Shape *s, D3 way) {  // the point of the core that is furthest that way
  if (s->single) {
    int best = 0;
    for (int i = 1; i < 3; i++) if (simd_dot(s->one[i], way) > simd_dot(s->one[best], way)) best = i;
    return s->one[best];
  }
  const ApxSolid *o = s->s;
  D3 d = simd_mul(simd_transpose(s->pose.turn), way), p = {0, 0, 0};
  double across = sqrt(d.x * d.x + d.z * d.z);
  switch (o->kind) {
    case APX_BRICK: p = (D3){copysign(o->half.x, d.x), copysign(o->half.y, d.y), copysign(o->half.z, d.z)}; break;
    case APX_CAPSULE: p.y = copysign(o->half.y, d.y); break;
    case APX_CYLINDER: p = across > 1e-12 ? (D3){d.x / across * o->half.x, copysign(o->half.y, d.y), d.z / across * o->half.x} : (D3){0, copysign(o->half.y, d.y), 0}; break;
    case APX_CONE: {
      double up = across * o->top + d.y * o->half.y, down = across * o->half.x - d.y * o->half.y, r = up > down ? o->top : o->half.x;
      p = (D3){across > 1e-12 ? d.x / across * r : 0, up > down ? o->half.y : -o->half.y, across > 1e-12 ? d.z / across * r : 0};
      break;
    }
    case APX_HULL: {
      double most = -INFINITY;
      for (int i = 0; i < o->count; i++) { double f = simd_dot(o->points[i], d); if (f > most) most = f, p = o->points[i]; }
      break;
    }
    default: break;
  }
  return apx_out(&s->pose, p);
}
typedef struct { D3 w, a, b; } Corner;  // of the difference: w = a - b
static Corner corner(const Shape *a, const Shape *b, D3 way) {
  Corner c = {.a = furthest(a, way), .b = furthest(b, -way)};
  c.w = c.a - c.b;
  return c;
}
// The point of a simplex nearest to the origin, as weights; corners that do not count are dropped.
static D3 nearest_line(Corner *s, double *l, int *n) {
  D3 d = s[1].w - s[0].w;
  double t = simd_dot(d, d) > 0 ? -simd_dot(s[0].w, d) / simd_dot(d, d) : 0;
  if (t <= 0) return *n = 1, l[0] = 1, s[0].w;
  if (t >= 1) return s[0] = s[1], *n = 1, l[0] = 1, s[0].w;
  return *n = 2, l[0] = 1 - t, l[1] = t, s[0].w + d * t;
}
static D3 nearest_triangle(Corner *s, double *l, int *n) {
  D3 a = s[0].w, ab = s[1].w - a, ac = s[2].w - a, normal = simd_cross(ab, ac);
  double size = simd_dot(normal, normal);
  if (size > 1e-24) {
    double v = simd_dot(simd_cross(-a, ac), normal) / size, w = simd_dot(simd_cross(ab, -a), normal) / size, u = 1 - v - w;
    if (u >= 0 && v >= 0 && w >= 0) return *n = 3, l[0] = u, l[1] = v, l[2] = w, a + ab * v + ac * w;
  }
  Corner best[2];
  double bl[2] = {1, 0}, least = INFINITY;
  int bn = 1;
  D3 at = a;
  for (int i = 0; i < 3; i++) {
    Corner e[2] = {s[i], s[(i + 1) % 3]};
    double el[2];
    int en;
    D3 p = nearest_line(e, el, &en);
    if (simd_dot(p, p) < least) least = simd_dot(p, p), at = p, bn = en, memcpy(best, e, sizeof e), memcpy(bl, el, sizeof el);
  }
  memcpy(s, best, bn * sizeof *s), memcpy(l, bl, bn * sizeof *l), *n = bn;
  return at;
}
static D3 nearest_corner(Corner *s, double *l, int *n) {
  if (*n == 1) return l[0] = 1, s[0].w;
  if (*n == 2) return nearest_line(s, l, n);
  if (*n == 3) return nearest_triangle(s, l, n);
  static const int face[4][4] = {{0, 1, 2, 3}, {0, 1, 3, 2}, {0, 2, 3, 1}, {1, 2, 3, 0}};
  Corner best[3];
  double bl[3], least = INFINITY;
  int bn = 0;
  D3 at = {0, 0, 0};
  for (int f = 0; f < 4; f++) {
    D3 a = s[face[f][0]].w, m = simd_cross(s[face[f][1]].w - a, s[face[f][2]].w - a);
    double inner = simd_dot(m, s[face[f][3]].w - a), origin = -simd_dot(m, a);
    if (inner * origin > 0 && fabs(inner) > 1e-18) continue;  // the origin is on the inner side of this face
    Corner t[3] = {s[face[f][0]], s[face[f][1]], s[face[f][2]]};
    double tl[3];
    int tn;
    D3 p = nearest_triangle(t, tl, &tn);
    if (simd_dot(p, p) < least) least = simd_dot(p, p), at = p, bn = tn, memcpy(best, t, sizeof t), memcpy(bl, tl, sizeof tl);
  }
  if (!bn) return l[0] = l[1] = l[2] = l[3] = 0.25, (D3){0, 0, 0};  // inside
  memcpy(s, best, bn * sizeof *s), memcpy(l, bl, bn * sizeof *l), *n = bn;
  return at;
}
// How deep the origin is in the difference: the nearest face of a polytope that is inside of it.
typedef struct { int v[3]; D3 normal; double far; int gone; } Face;
static int face(const Corner *c, int a, int b, int d, Face *f) {
  D3 n = simd_cross(c[b].w - c[a].w, c[d].w - c[a].w);
  double l = simd_length(n);
  if (l < 1e-14) return 0;
  *f = (Face){{a, b, d}, n / l, simd_dot(n / l, c[a].w), 0};
  return 1;
}
static int deep(const Shape *a, const Shape *b, Corner *simplex, int n, D3 *normal, double *depth, D3 *pa, D3 *pb) {
  Corner c[80];
  Face f[200];
  int faces = 0;
  memcpy(c, simplex, n * sizeof *c);
  static const D3 ways[] = {{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}, {0.577, 0.577, 0.577}, {-0.577, 0.577, -0.577}, {0.577, -0.577, -0.577}, {-0.577, -0.577, 0.577}};
  for (int i = 0; i < 10 && n < 4; i++) {  // a body to begin with
    Corner k = corner(a, b, ways[i]);
    int new = 1;
    if (n == 1) new = simd_length(k.w - c[0].w) > 1e-9;
    else if (n == 2) new = simd_length(simd_cross(c[1].w - c[0].w, k.w - c[0].w)) > 1e-12;
    else if (n == 3) new = fabs(simd_dot(simd_cross(c[1].w - c[0].w, c[2].w - c[0].w), k.w - c[0].w)) > 1e-14;
    if (n == 0 || new) c[n++] = k;
  }
  if (n < 4) return 0;
  if (simd_dot(simd_cross(c[1].w - c[0].w, c[2].w - c[0].w), c[3].w - c[0].w) > 0) { Corner k = c[0]; c[0] = c[1], c[1] = k; }
  static const int first[4][3] = {{0, 1, 2}, {0, 3, 1}, {0, 2, 3}, {1, 3, 2}};
  for (int i = 0; i < 4; i++) if (!face(c, first[i][0], first[i][1], first[i][2], f + faces++)) return 0;
  int best = 0;
  for (int turn = 0; turn < 60; turn++) {
    best = -1;
    for (int i = 0; i < faces; i++) if (!f[i].gone && (best < 0 || f[i].far < f[best].far)) best = i;
    if (best < 0) return 0;
    Corner k = corner(a, b, f[best].normal);
    if (simd_dot(k.w, f[best].normal) - f[best].far < 1e-6 || n >= 80) break;
    int edge[200][2], edges = 0, at = n;
    c[n++] = k;
    for (int i = 0; i < faces; i++) {  // what the new corner sees goes; its rim is joined to the corner
      if (f[i].gone || simd_dot(f[i].normal, k.w) - f[i].far <= 1e-10) continue;
      f[i].gone = 1;
      for (int e = 0; e < 3; e++) {
        int p = f[i].v[e], q = f[i].v[(e + 1) % 3], twice = 0;
        for (int j = 0; j < edges; j++) if (edge[j][0] == q && edge[j][1] == p) { edge[j][0] = edge[--edges][0], edge[j][1] = edge[edges][1], twice = 1; break; }
        if (!twice && edges < 200) edge[edges][0] = p, edge[edges++][1] = q;
      }
    }
    int to = 0;
    for (int i = 0; i < faces; i++) if (!f[i].gone) f[to++] = f[i];
    faces = to;
    for (int e = 0; e < edges && faces < 200; e++) if (face(c, edge[e][0], edge[e][1], at, f + faces)) faces++;
    best = -1;
  }
  if (best < 0) for (int i = 0; i < faces; i++) if (best < 0 || f[i].far < f[best].far) best = i;
  if (best < 0) return 0;
  *normal = f[best].normal, *depth = f[best].far;
  Corner t[3] = {c[f[best].v[0]], c[f[best].v[1]], c[f[best].v[2]]};
  D3 o = f[best].normal * f[best].far, ab = t[1].w - t[0].w, ac = t[2].w - t[0].w, m = simd_cross(ab, ac);
  double size = simd_dot(m, m), v = simd_dot(simd_cross(o - t[0].w, ac), m) / size, w = simd_dot(simd_cross(ab, o - t[0].w), m) / size;
  *pa = t[0].a * (1 - v - w) + t[1].a * v + t[2].a * w, *pb = t[0].b * (1 - v - w) + t[1].b * v + t[2].b * w;
  return 1;
}

// The side of a solid that looks a way: up to 8 corners around it, in the scene.
static int side(const Shape *s, D3 way, D3 *out) {
  if (s->single) { for (int i = 0; i < 3; i++) out[i] = s->one[i]; return 3; }
  const ApxSolid *o = s->s;
  D3 d = simd_mul(simd_transpose(s->pose.turn), way);
  int n = 0;
  double across = sqrt(d.x * d.x + d.z * d.z);
  switch (o->kind) {
    case APX_BRICK: {
      int k = fabs(d.x) > fabs(d.y) ? (fabs(d.x) > fabs(d.z) ? 0 : 2) : fabs(d.y) > fabs(d.z) ? 1 : 2, u = (k + 1) % 3, v = (k + 2) % 3;
      for (int i = 0; i < 4; i++) {
        D3 p = {0, 0, 0};
        p[k] = copysign(o->half[k], d[k]), p[u] = (i == 1 || i == 2 ? 1 : -1) * o->half[u], p[v] = (i >= 2 ? 1 : -1) * o->half[v];
        out[n++] = p;
      }
      break;
    }
    case APX_CAPSULE:
      if (fabs(d.y) > 0.1) out[n++] = (D3){0, copysign(o->half.y, d.y), 0};
      else out[n++] = (D3){0, o->half.y, 0}, out[n++] = (D3){0, -o->half.y, 0};
      break;
    case APX_CYLINDER: case APX_CONE: {
      double top = o->kind == APX_CONE ? o->top : o->half.x, lean = (o->half.x - top) / (2 * o->half.y);  // of the wall
      double l = sqrt(1 + lean * lean), wall = across / l + d.y * lean / l;
      if (fabs(d.y) > wall && (d.y < 0 || top > 1e-9)) {
        double r = d.y > 0 ? top : o->half.x;
        for (int i = 0; i < 8; i++) out[n++] = (D3){r * cos(i * M_PI / 4), copysign(o->half.y, d.y), r * sin(i * M_PI / 4)};
      } else if (wall > 0.99 && across > 1e-9) out[n++] = (D3){d.x / across * top, o->half.y, d.z / across * top}, out[n++] = (D3){d.x / across * o->half.x, -o->half.y, d.z / across * o->half.x};
      break;
    }
    case APX_HULL: {
      double most = -INFINITY;
      D3 low = {INFINITY, INFINITY, INFINITY}, high = -low;
      for (int i = 0; i < o->count; i++) most = fmax(most, simd_dot(o->points[i], d)), low = simd_min(low, o->points[i]), high = simd_max(high, o->points[i]);
      double size = simd_length(high - low) / 2;  // wherever its points are
      D3 found[64], middle = {0, 0, 0}, u = unit(simd_cross(d, fabs(d.x) < 0.9 ? (D3){1, 0, 0} : (D3){0, 1, 0}), (D3){1, 0, 0}), v = simd_cross(d, u);
      int many = 0;
      for (int i = 0; i < o->count && many < 64; i++) if (simd_dot(o->points[i], d) > most - 0.03 * size) found[many++] = o->points[i];
      for (int i = 0; i < many; i++) middle += found[i] / many;
      for (int k = 0; k < 8 && many; k++) {  // the furthest in eight directions, in their order
        double a = -M_PI + (k + 0.5) * M_PI / 4;
        int best = 0;
        for (int i = 1; i < many; i++) if (simd_dot(found[i] - middle, u * cos(a) + v * sin(a)) > simd_dot(found[best] - middle, u * cos(a) + v * sin(a)) + 1e-9) best = i;
        if (!n || (simd_length(out[n - 1] - found[best]) > 1e-9 && simd_length(out[0] - found[best]) > 1e-9)) out[n++] = found[best];
      }
      break;
    }
    default: break;
  }
  for (int i = 0; i < n; i++) out[i] = apx_out(&s->pose, out[i]);
  return n;
}
static int convex(const Shape *a, const Shape *b, double near, ApxTouch *out, int room) {
  Corner s[4];
  double l[4] = {1, 0, 0, 0};
  int n = 0, inside = 0;
  D3 v = a->single ? a->one[0] - b->pose.at : a->pose.at - b->pose.at, pa, pb, normal;
  if (b->single) v = a->pose.at - b->one[0];
  if (simd_length(v) < 1e-9) v = (D3){0, 1, 0};
  for (int turn = 0; turn < 64; turn++) {
    Corner c = corner(a, b, -v);
    double far = simd_dot(v, v);
    int again = 0;
    for (int i = 0; i < n; i++) again |= simd_length(s[i].w - c.w) < 1e-12;
    if (n && (again || far - simd_dot(v, c.w) <= 1e-10 * far + 1e-16)) break;
    s[n++] = c;
    v = nearest_corner(s, l, &n);
    if (n == 4 || simd_dot(v, v) < 1e-16) { inside = 1; break; }
  }
  double gap;
  if (!inside) {
    pa = pb = (D3){0, 0, 0};
    for (int i = 0; i < n; i++) pa += s[i].a * l[i], pb += s[i].b * l[i];
    gap = simd_length(v) - a->skin - b->skin;
    if (gap > near) return 0;
    normal = unit(v, (D3){0, 1, 0});
  } else {
    double depth;
    if (!deep(a, b, s, n, &normal, &depth, &pa, &pb)) {
      normal = unit(a->pose.at - b->pose.at, (D3){0, 1, 0}), depth = 0;
      pa = pb = a->single ? b->pose.at : a->pose.at;
    }
    normal = -normal, gap = -depth - a->skin - b->skin;  // to leave, the first goes against the face that is nearest
  }
  pa -= normal * a->skin, pb += normal * b->skin;
  ApxTouch one = {(pa + pb) / 2, normal, gap};
  // the faces against each other
  D3 fa[8], fb[8], poly[24], next[24];
  int na = side(a, -normal, fa), nb = side(b, normal, fb);
  if (na < 2 || nb < 2 || room < 2) return out[0] = one, 1;
  for (int i = 0; i < na; i++) fa[i] -= normal * a->skin;
  for (int i = 0; i < nb; i++) fb[i] += normal * b->skin;
  int swap = na < 3 && nb >= 3;  // `fa` cuts, so it must be a face
  if (na < 3 && nb < 3) {
    D3 da = unit(fa[1] - fa[0], normal), db = unit(fb[1] - fb[0], normal);
    if (fabs(simd_dot(da, db)) < 0.98) return out[0] = one, 1;  // crossed lines touch once
    double lo = fmax(fmin(simd_dot(fa[0], da), simd_dot(fa[1], da)), fmin(simd_dot(fb[0], da), simd_dot(fb[1], da))), hi = fmin(fmax(simd_dot(fa[0], da), simd_dot(fa[1], da)), fmax(simd_dot(fb[0], da), simd_dot(fb[1], da)));
    if (hi - lo < 1e-6) return out[0] = one, 1;
    for (int i = 0; i < 2; i++) out[i] = one, out[i].at += da * ((i ? hi : lo) - simd_dot(one.at, da));
    return 2;
  }
  const D3 *cut = swap ? fb : fa, *given = swap ? fa : fb;
  int nc = swap ? nb : na, ng = swap ? na : nb;
  D3 middle = {0, 0, 0}, flat = {0, 0, 0};
  for (int i = 0; i < nc; i++) middle += cut[i] / nc;
  for (int i = 0; i < nc; i++) flat += simd_cross(cut[i] - middle, cut[(i + 1) % nc] - middle);
  flat = unit(flat, normal);
  double lean = simd_dot(flat, normal);
  if (fabs(lean) < 0.5) return out[0] = one, 1;
  memcpy(poly, given, ng * sizeof *poly);
  int np = ng;
  for (int e = 0; e < nc && np > 0; e++) {
    D3 p = cut[e], q = cut[(e + 1) % nc], m = simd_cross(normal, q - p);
    if (simd_dot(m, middle - p) < 0) m = -m;
    m = unit(m, (D3){0, 0, 0});
    int k = 0;
    for (int i = 0; i < np && k < 22; i++) {
      if (np == 2 && i == 1 && ng == 2) {  // a line has one way only
        double d0 = simd_dot(m, poly[0] - p), d1 = simd_dot(m, poly[1] - p);
        if (d1 >= -1e-9) next[k++] = poly[1];
        else if (d0 > 0) next[k++] = poly[0] + (poly[1] - poly[0]) * (d0 / (d0 - d1));
        break;
      }
      D3 c = poly[i], d = poly[(i + 1) % np];
      double dc = simd_dot(m, c - p), dd = simd_dot(m, d - p);
      if (np == 2 && ng == 2) { if (dc >= -1e-9) next[k++] = c; else if (dd > 0) next[k++] = c + (d - c) * (dc / (dc - dd)); continue; }
      if (dc >= -1e-9) next[k++] = c;
      if ((dc > 1e-9 && dd < -1e-9) || (dc < -1e-9 && dd > 1e-9)) next[k++] = c + (d - c) * (dc / (dc - dd));
    }
    np = k, memcpy(poly, next, np * sizeof *poly);
  }
  ApxTouch all[24];
  int count = 0, deepest = -1;
  for (int i = 0; i < np; i++) {
    double t = simd_dot(flat, middle - poly[i]) / lean, g = swap ? -t : t;  // along the normal from the given face to the cutting one
    if (g > near || (count && simd_length(all[count - 1].at - poly[i]) < 1e-6)) continue;
    if (g < gap - 0.5 * fabs(gap) - 0.02) g = gap;  // never much deeper than the deepest place
    all[count] = (ApxTouch){poly[i] + normal * ((swap ? -g : g) / 2), normal, g};
    if (deepest < 0 || g < all[deepest].gap) deepest = count;
    count++;
  }
  if (!count) return out[0] = one, 1;
  if (count <= 4 && count <= room) { memcpy(out, all, count * sizeof *out); return count; }
  // the deepest, the furthest from it, and the two that make the largest area with them
  int pick[4] = {deepest, 0, -1, -1};
  double most = -1, high = 0, low = 0;
  for (int i = 0; i < count; i++) { double d = simd_length(all[i].at - all[deepest].at); if (d > most) most = d, pick[1] = i; }
  for (int i = 0; i < count; i++) {
    double d = simd_dot(simd_cross(all[pick[1]].at - all[deepest].at, all[i].at - all[deepest].at), normal);
    if (d > high) high = d, pick[2] = i;
    if (d < low) low = d, pick[3] = i;
  }
  int k = 0;
  for (int i = 0; i < 4 && k < room; i++) if (pick[i] >= 0 && !(i == 1 && pick[1] == deepest)) out[k++] = all[pick[i]];
  return k;
}
static Shape shape(const ApxSolid *s, const ApxPose *p) {
  Shape o = {.s = s, .pose = apx_pose(p, &s->pose)};
  if (s->kind == APX_BALL || s->kind == APX_CAPSULE) o.skin = s->half.x;
  return o;
}
void apx_solid_box(const ApxSolid *s, const ApxPose *p, D3 *low, D3 *high) {
  Shape o = shape(s, p);
  if (s->kind == APX_FACES) {
    *low = (D3){INFINITY, INFINITY, INFINITY}, *high = -*low;
    for (int i = 0; i < s->count; i++) { D3 q = apx_out(&o.pose, s->points[i]); *low = simd_min(*low, q), *high = simd_max(*high, q); }
    *low -= s->margin, *high += s->margin;
    return;
  }
  for (int i = 0; i < 3; i++) {
    D3 way = {0, 0, 0};
    way[i] = 1, (*high)[i] = furthest(&o, way)[i] + o.skin + s->margin, (*low)[i] = furthest(&o, -way)[i] - o.skin - s->margin;
  }
}
static int touching(const ApxSolid *a, const ApxPose *pa, const ApxSolid *b, const ApxPose *pb, double near, ApxTouch *out, int room) {
  if (a->kind == APX_FACES && b->kind == APX_FACES) return 0;
  if (a->kind == APX_FACES) {
    int n = touching(b, pb, a, pa, near, out, room);
    for (int i = 0; i < n; i++) out[i].normal = -out[i].normal;
    return n;
  }
  Shape sa = shape(a, pa), sb = shape(b, pb);
  if (b->kind != APX_FACES) return convex(&sa, &sb, near, out, room);
  D3 low, high;
  ApxPose back = {simd_transpose(sb.pose.turn), simd_mul(simd_transpose(sb.pose.turn), -sb.pose.at)}, in = apx_pose(&back, pa);
  apx_solid_box(a, &in, &low, &high);
  low -= near, high += near;
  D3 center = (low + high) / 2;  // its place may be at its edge, or outside of it
  int n = 0;
  sb.single = 1;
  for (int i = 0; i < b->triangles && n < room; i++) {
    D3 t[3] = {b->points[b->corners[3 * i]], b->points[b->corners[3 * i + 1]], b->points[b->corners[3 * i + 2]]};
    D3 l = simd_min(simd_min(t[0], t[1]), t[2]), h = simd_max(simd_max(t[0], t[1]), t[2]);
    if (l.x > high.x || l.y > high.y || l.z > high.z || h.x < low.x || h.y < low.y || h.z < low.z) continue;
    D3 flat = unit(simd_cross(t[1] - t[0], t[2] - t[0]), (D3){0, 0, 0});
    double above = simd_dot(flat, center - t[0]);
    if (simd_dot(flat, flat) < 0.5 || above < 0) continue;  // it is behind this one: only the front keeps things out
    for (int k = 0; k < 3; k++) sb.one[k] = apx_out(&sb.pose, t[k]);
    ApxTouch some[4];
    int m = convex(&sa, &sb, near, some, 4);
    D3 up = simd_mul(sb.pose.turn, flat);
    for (int k = 0; k < m && n < room; k++) {
      if (simd_dot(some[k].normal, up) < 0.7) some[k].normal = up;  // edges inside a surface push along it otherwise
      out[n++] = some[k];
    }
  }
  return n;
}
int apx_touch(const ApxSolid *a, const ApxPose *pa, const ApxSolid *b, const ApxPose *pb, double near, ApxTouch *out, int room) {
  double margin = a->margin + b->margin;
  int n = touching(a, pa, b, pb, near + margin, out, room);
  for (int i = 0; i < n; i++) out[i].gap -= margin;
  return n;
}

double apx_ray(const ApxSolid *s, const ApxPose *p, D3 from, D3 way, int behind, D3 *normal) {
  Shape o = shape(s, p);
  if (s->kind == APX_FACES) {
    D3 a = apx_in(&o.pose, from), d = simd_mul(simd_transpose(o.pose.turn), way);
    double best = 2;
    for (int i = 0; i < s->triangles; i++) {
      D3 q = s->points[s->corners[3 * i]], e1 = s->points[s->corners[3 * i + 1]] - q, e2 = s->points[s->corners[3 * i + 2]] - q, h = simd_cross(d, e2), r = a - q;
      double k = simd_dot(e1, h);
      if (k == 0 || (k < 0 && !behind)) continue;
      double u = simd_dot(r, h) / k;
      D3 c = simd_cross(r, e1);
      double v = simd_dot(d, c) / k, t = simd_dot(e2, c) / k;
      if (u < 0 || v < 0 || u + v > 1 || t < 0 || t > 1 || t >= best) continue;
      best = t, *normal = simd_mul(o.pose.turn, unit(simd_cross(e1, e2), (D3){0, 1, 0})) * (k < 0 ? -1 : 1);
    }
    return best;
  }
  // steps to the plane in front of the nearest point, until it is there
  double t = 0, length = simd_length(way);
  if (!(length > 0)) return 2;
  ApxSolid dot = {.kind = APX_BALL};
  for (int i = 0; i < 64; i++) {
    ApxPose at = {matrix_identity_double3x3, from + way * t};
    Shape point = shape(&dot, &at);
    ApxTouch one;
    if (!convex(&point, &o, INFINITY, &one, 1)) return 2;
    if (one.gap < 1e-6) return i ? t : 2;  // from the inside nothing is met
    double toward = -simd_dot(one.normal, way);
    if (toward <= 1e-12) return 2;
    *normal = one.normal, t += one.gap / toward;
    if (t > 1) return 2;
  }
  return t;
}
