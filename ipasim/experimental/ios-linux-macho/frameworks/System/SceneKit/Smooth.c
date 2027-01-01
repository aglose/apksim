// See Mesh.h.
#include "Mesh.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

enum { MOST_FACES = 200000, NONE = UINT32_MAX };
void apx_mesh_free(ApxMesh *m) {
  for (int i = 0; i < m->parts; i++) {
    if (m->part) free(m->part[i].index);
    if (m->face) free(m->face[i]);
  }
  free(m->position), free(m->normal), free(m->uv[0]), free(m->uv[1]), free(m->color), free(m->part), free(m->face);
  memset(m, 0, sizeof *m);
}
static inline V3 unit(V3 v, V3 otherwise) { float l = simd_length(v); return l > 1e-20f && isfinite(l) ? v / l : otherwise; }
static void *some(size_t n, size_t size) { return aligned_alloc(16, ((n ? n : 1) * size + 15) / 16 * 16); }
static inline uint32_t mixed(uint32_t h, uint32_t v) { h ^= v, h *= 0x9E3779B1u; return h ^ h >> 15; }
static uint32_t room_for(size_t n) { uint32_t r = 16; while (r < n * 2) r *= 2; return r; }

// Points at the same place get the same number. with: normals that must be alike too, or NULL.
static uint32_t *weld(const V3 *at, const V3 *with, uint32_t n, uint32_t *count) {
  uint32_t room = room_for(n), *table = malloc(room * sizeof *table), *id = malloc(((size_t)n + 1) * sizeof *id), made = 0;
  uint32_t *first = malloc(((size_t)n + 1) * sizeof *first);
  if (!table || !id || !first) return free(table), free(id), free(first), NULL;
  memset(table, 255, room * sizeof *table);
  for (uint32_t i = 0; i < n; i++) {
    float k[6] = {at[i].x + 0.f, at[i].y + 0.f, at[i].z + 0.f, with ? roundf(with[i].x * 500) + 0.f : 0, with ? roundf(with[i].y * 500) + 0.f : 0, with ? roundf(with[i].z * 500) + 0.f : 0};
    uint32_t h = 7, bits;
    for (int j = 0; j < 6; j++) memcpy(&bits, k + j, 4), h = mixed(h, bits);
    for (h &= room - 1;; h = (h + 1) & (room - 1)) {
      uint32_t o = table[h];
      if (o == NONE) { table[h] = made, first[made] = i, id[i] = made++; break; }
      uint32_t f = first[o];
      if (at[f].x == at[i].x && at[f].y == at[i].y && at[f].z == at[i].z && (!with || simd_length_squared(with[f] - with[i]) < 1e-4f)) { id[i] = o; break; }
    }
  }
  free(table), free(first);
  if (count) *count = made;
  return id;
}

// ---- Subdivision ----
typedef struct { uint32_t point; V2 uv[2]; V4 color; } Corner;
typedef struct { uint32_t a, b, faces; V3 sum; float sharp; uint32_t corner[2][2]; } Edge;  // corner: of the first two faces, the ones at a and at b
typedef struct {
  V3 *point;
  float *crisp;  // of each point
  Corner *corner;
  uint32_t *start, *part;  // of each face; one start more than there are faces
  uint32_t points, corners, faces;
  ApxCrease *crease;
  uint32_t creases;
} Net;
static void net_free(Net *n) { free(n->point), free(n->crisp), free(n->corner), free(n->start), free(n->part), free(n->crease); memset(n, 0, sizeof *n); }
static int net_room(Net *n, size_t points, size_t corners, size_t faces, size_t creases) {
  memset(n, 0, sizeof *n);
  if (points > 100000000 || corners > 100000000) return 0;
  n->point = some(points, sizeof *n->point), n->crisp = calloc(points + 1, sizeof *n->crisp), n->corner = some(corners, sizeof *n->corner), n->start = malloc((faces + 1) * sizeof *n->start);
  n->part = malloc((faces + 1) * sizeof *n->part), n->crease = malloc((creases + 1) * sizeof *n->crease);
  return n->point && n->crisp && n->corner && n->start && n->part && n->crease;
}
typedef struct { Edge *all; uint32_t count, *table, room; } Edges;
static uint32_t *slot(const Edges *e, uint32_t a, uint32_t b) {  // a < b
  uint32_t h = mixed(mixed(7, a), b) & (e->room - 1);
  while (e->table[h] != NONE && (e->all[e->table[h]].a != a || e->all[e->table[h]].b != b)) h = (h + 1) & (e->room - 1);
  return e->table + h;
}
static int edges_of(const Net *n, Edges *e) {
  *e = (Edges){.all = some(n->corners, sizeof(Edge)), .room = room_for(n->corners)};
  e->table = malloc(e->room * sizeof *e->table);
  if (!e->all || !e->table) return 0;
  memset(e->table, 255, e->room * sizeof *e->table);
  for (uint32_t f = 0; f < n->faces; f++) {
    V3 middle = {0, 0, 0};
    uint32_t from = n->start[f], to = n->start[f + 1];
    for (uint32_t c = from; c < to; c++) middle += n->point[n->corner[c].point];
    middle /= to - from;
    for (uint32_t c = from; c < to; c++) {
      uint32_t d = c + 1 < to ? c + 1 : from, a = n->corner[c].point, b = n->corner[d].point, turned = a > b, *s;
      if (turned) { uint32_t swap = a; a = b, b = swap; }
      s = slot(e, a, b);
      if (*s == NONE) *s = e->count, e->all[e->count++] = (Edge){.a = a, .b = b, .sum = {0, 0, 0}};
      Edge *x = e->all + *s;
      if (x->faces < 2) x->corner[x->faces][0] = turned ? d : c, x->corner[x->faces][1] = turned ? c : d;
      x->faces++, x->sum += middle;
    }
  }
  for (uint32_t i = 0; i < n->creases; i++) {
    uint32_t a = n->crease[i].a, b = n->crease[i].b;
    if (a == b || a >= n->points || b >= n->points) continue;
    uint32_t s = *slot(e, a < b ? a : b, a < b ? b : a);
    if (s != NONE) e->all[s].sharp = fmaxf(e->all[s].sharp, n->crease[i].sharp);
  }
  for (uint32_t i = 0; i < e->count; i++) if (e->all[i].faces != 2) e->all[i].sharp = 10;  // a border stays one
  return 1;
}
static void edges_free(Edges *e) { free(e->all), free(e->table); }
static inline float duller(float sharp) { return sharp >= 10 ? 10 : sharp > 1 ? sharp - 1 : 0; }
static Corner halfway(const Corner *a, const Corner *b) { return (Corner){0, {(a->uv[0] + b->uv[0]) / 2, (a->uv[1] + b->uv[1]) / 2}, (a->color + b->color) / 2}; }
typedef struct { V3 faces, middles, ends; float sharp; uint32_t face_count, edge_count, sharp_count; } Around;  // of a point
static int once_more(const Net *n, Net *to) {
  Edges e = {0};
  Around *around = NULL;
  int done = edges_of(n, &e) && (around = some(n->points, sizeof *around)) && net_room(to, (size_t)n->points + e.count + n->faces, (size_t)n->corners * 4, n->corners, (size_t)e.count * 2);
  if (done) {
    memset(around, 0, n->points * sizeof *around);
    to->points = n->points + e.count + n->faces;
    for (uint32_t i = 0; i < e.count; i++) {
      Edge *x = e.all + i;
      V3 a = n->point[x->a], b = n->point[x->b], crisp = (a + b) / 2, smooth = x->faces == 2 ? (a + b + x->sum) / 4 : crisp;
      to->point[n->points + i] = smooth + (crisp - smooth) * fminf(1, x->sharp);
      Around *p[2] = {around + x->a, around + x->b};
      for (int k = 0; k < 2; k++) {
        p[k]->middles += crisp, p[k]->edge_count++;
        if (x->sharp > 0) p[k]->ends += k ? a : b, p[k]->sharp += fminf(1, x->sharp), p[k]->sharp_count++;
      }
      float left = duller(x->sharp);
      if (left > 0 && x->faces == 2) to->crease[to->creases++] = (ApxCrease){x->a, n->points + i, left}, to->crease[to->creases++] = (ApxCrease){n->points + i, x->b, left};
    }
    for (uint32_t f = 0; f < n->faces; f++) {
      uint32_t from = n->start[f], end = n->start[f + 1], sides = end - from, own = n->points + e.count + f;
      V3 middle = {0, 0, 0};
      Corner center = {own, {{0, 0}, {0, 0}}, {0, 0, 0, 0}};
      for (uint32_t c = from; c < end; c++) middle += n->point[n->corner[c].point], center.uv[0] += n->corner[c].uv[0] / sides, center.uv[1] += n->corner[c].uv[1] / sides, center.color += n->corner[c].color / sides;
      to->point[own] = middle /= sides;
      for (uint32_t c = from; c < end; c++) {
        const Corner *now = n->corner + c, *next = n->corner + (c + 1 < end ? c + 1 : from), *last = n->corner + (c > from ? c - 1 : end - 1);
        around[now->point].faces += middle, around[now->point].face_count++;
        Corner a = halfway(now, next), b = halfway(last, now);
        uint32_t p = now->point, q = next->point, r = last->point;
        a.point = n->points + *slot(&e, p < q ? p : q, p < q ? q : p), b.point = n->points + *slot(&e, p < r ? p : r, p < r ? r : p);
        to->start[to->faces] = to->corners, to->part[to->faces++] = n->part[f];
        Corner *o = to->corner + to->corners;
        o[0] = *now, o[1] = a, o[2] = center, o[3] = b, to->corners += 4;
      }
    }
    to->start[to->faces] = to->corners;
    for (uint32_t i = 0; i < n->points; i++) {
      const Around *a = around + i;
      V3 p = n->point[i], q = p;
      float k = a->face_count;
      if (k > 0 && a->edge_count > 0) {
        V3 smooth = (a->faces / k + 2 * a->middles / a->edge_count + (k - 3) * p) / k;
        if (k < 3 && a->sharp_count == 0) smooth = p;
        if (a->sharp_count < 2) q = smooth;
        else {
          V3 crisp = a->sharp_count == 2 ? (6 * p + a->ends) / 8 : p;
          q = smooth + (crisp - smooth) * fminf(1, a->sharp / a->sharp_count);
        }
      }
      to->point[i] = q + (p - q) * fminf(1, n->crisp[i]), to->crisp[i] = duller(n->crisp[i]);
    }
  }
  free(around), edges_free(&e);
  return done;
}
static uint32_t root(uint32_t *up, uint32_t i) {
  while (up[i] != i) i = up[i] = up[up[i]];
  return i;
}
static int same_corner(const Corner *a, const Corner *b) { return !memcmp(a->uv, b->uv, sizeof a->uv) && !memcmp(&a->color, &b->color, sizeof a->color); }
static int net_mesh(const Net *n, const ApxMesh *like, ApxMesh *to) {
  Edges e = {0};
  uint32_t *up = malloc(((size_t)n->corners + 1) * sizeof *up), *place = malloc(((size_t)n->corners + 1) * sizeof *place), *next = malloc(((size_t)n->corners + 1) * sizeof *next), *fill = calloc(like->parts + 1, sizeof *fill);
  V3 *normal = some(n->corners, sizeof *normal);
  int done = up && place && next && fill && normal && edges_of(n, &e);
  size_t c = n->corners;
  if (done) {
    to->position = some(c, sizeof *to->position), to->normal = some(c, sizeof *to->normal);
    for (int i = 0; i < 2; i++) if (like->uv[i]) done &= (to->uv[i] = some(c, sizeof *to->uv[i])) != NULL;
    if (like->color) done &= (to->color = some(c, sizeof *to->color)) != NULL;
    done &= to->position && to->normal;
  }
  if (done) {
    // corners that meet over an edge that is not sharp share their normal
    for (uint32_t i = 0; i < c; i++) up[i] = i, normal[i] = (V3){0, 0, 0};
    for (uint32_t i = 0; i < e.count; i++) {
      const Edge *x = e.all + i;
      if (x->faces != 2 || x->sharp >= 10) continue;
      for (int k = 0; k < 2; k++) up[root(up, x->corner[0][k])] = root(up, x->corner[1][k]);
    }
    for (uint32_t f = 0; f < n->faces; f++) {
      V3 way = {0, 0, 0}, first = n->point[n->corner[n->start[f]].point];
      for (uint32_t k = n->start[f] + 1; k + 1 < n->start[f + 1]; k++) way += simd_cross(n->point[n->corner[k].point] - first, n->point[n->corner[k + 1].point] - first);
      for (uint32_t k = n->start[f]; k < n->start[f + 1]; k++) normal[root(up, k)] += way;
      fill[n->part[f]] += 3 * (n->start[f + 1] - n->start[f] - 2);
    }
    uint32_t made = 0;
    memset(next, 255, c * sizeof *next);  // the points that were made of one root, one after another; `up` of a root is itself
    uint32_t *head = next;
    uint32_t *chain = malloc((c + 1) * sizeof *chain), *source = malloc((c + 1) * sizeof *source);
    done = chain && source;
    for (uint32_t i = 0; i < c && done; i++) {
      uint32_t r = root(up, i), p = head[r];
      while (p != NONE && !same_corner(n->corner + source[p], n->corner + i)) p = chain[p];
      if (p == NONE) {
        p = made++, chain[p] = head[r], head[r] = p, source[p] = i;
        to->position[p] = n->point[n->corner[i].point], to->normal[p] = unit(normal[r], (V3){0, 0, 1});
        for (int k = 0; k < 2; k++) if (to->uv[k]) to->uv[k][p] = n->corner[i].uv[k];
        if (to->color) to->color[p] = n->corner[i].color;
      }
      place[i] = p;
    }
    free(chain), free(source);
    to->count = made;
  }
  if (done && (to->part = calloc(like->parts + 1, sizeof *to->part))) {
    for (int k = 0; k < like->parts && done; k++) {
      to->part[k] = like->part[k], to->part[k].count = 0, to->parts = k + 1;
      if (like->part[k].kind == APX_TRIANGLES) done = (to->part[k].index = malloc(((size_t)fill[k] + 1) * sizeof(uint32_t))) != NULL;
      else to->part[k].index = calloc(1, sizeof(uint32_t));  // UNDOCUMENTED: lines and points of a subdivided geometry are not drawn
    }
    for (uint32_t f = 0; f < n->faces && done; f++) {
      ApxPart *p = to->part + n->part[f];
      for (uint32_t k = n->start[f] + 1; k + 1 < n->start[f + 1]; k++) p->index[p->count++] = place[n->start[f]], p->index[p->count++] = place[k], p->index[p->count++] = place[k + 1];
    }
  } else done = 0;
  free(up), free(place), free(next), free(fill), free(normal), edges_free(&e);
  return done;
}
int apx_subdivide(const ApxMesh *m, int levels, const ApxCrease *edges, uint32_t edge_count, const float *corner, ApxMesh *to) {
  memset(to, 0, sizeof *to);
  size_t triangles = 0;
  for (int k = 0; k < m->parts; k++) if (m->part[k].kind == APX_TRIANGLES) triangles += m->part[k].count / 3;
  uint32_t points, *id = weld(m->position, NULL, m->count, &points);
  Net n;
  int done = net_room(&n, m->count, triangles * 3, triangles, edge_count) && id;
  if (done) {
    n.points = points;
    for (uint32_t i = 0; i < m->count; i++) {
      n.point[id[i]] = m->position[i];
      if (corner) n.crisp[id[i]] = fmaxf(n.crisp[id[i]], corner[i]);
    }
    for (uint32_t i = 0; i < edge_count; i++) if (edges[i].a < m->count && edges[i].b < m->count && edges[i].sharp > 0) n.crease[n.creases++] = (ApxCrease){id[edges[i].a], id[edges[i].b], edges[i].sharp};
    for (int k = 0; k < m->parts; k++) {
      const ApxPart *p = m->part + k;
      const uint32_t *face = m->face ? m->face[k] : NULL;
      if (p->kind != APX_TRIANGLES) continue;
      for (uint32_t t = 0; t < p->count / 3;) {
        uint32_t from = t, begin = n.corners, bad = 0;
        while (t < p->count / 3 && (t == from || (face && face[t] == face[from]))) t++;
        for (uint32_t i = 0; i < t - from + 2; i++) {  // a polygon was cut from its first corner
          uint32_t v = i < 2 ? p->index[from * 3 + i] : p->index[(from + i - 2) * 3 + 2];
          if (v >= m->count) { bad = 1; break; }
          Corner c = {id[v], {m->uv[0] ? m->uv[0][v] : (V2){0, 0}, m->uv[1] ? m->uv[1][v] : (V2){0, 0}}, m->color ? m->color[v] : (V4){1, 1, 1, 1}};
          if (n.corners > begin && n.corner[n.corners - 1].point == c.point) continue;
          n.corner[n.corners++] = c;
        }
        while (n.corners > begin + 1 && n.corner[n.corners - 1].point == n.corner[begin].point) n.corners--;
        if (bad || n.corners - begin < 3) { n.corners = begin; continue; }
        n.start[n.faces] = begin, n.part[n.faces++] = k;
      }
    }
    n.start[n.faces] = n.corners;
  }
  for (int i = 0; i < levels && done && n.corners <= MOST_FACES; i++) {
    Net finer = {0};
    done = once_more(&n, &finer);
    net_free(&n), n = finer;
  }
  if (done) done = net_mesh(&n, m, to);
  free(id), net_free(&n);
  if (!done) apx_mesh_free(to);
  return done;
}

// ---- Tessellation ----
static int before(V3 a, V3 b) { return a.x != b.x ? a.x < b.x : a.y != b.y ? a.y < b.y : a.z < b.z; }
int apx_tessellate(const ApxMesh *m, int pieces, int smoothing, ApxMesh *to) {
  memset(to, 0, sizeof *to);
  size_t triangles = 0;
  for (int k = 0; k < m->parts; k++) if (m->part[k].kind == APX_TRIANGLES) triangles += m->part[k].count / 3;
  if (pieces < 1) pieces = 1;
  while (pieces > 1 && triangles * pieces * pieces > 4 * MOST_FACES) pieces--;
  size_t each = (size_t)(pieces + 1) * (pieces + 2) / 2, count = m->count + triangles * each;
  if (count > 100000000 || !m->position) return 0;
  int bent = smoothing != APX_FLAT && m->normal;
  to->position = some(count, sizeof *to->position), to->part = calloc(m->parts + 1, sizeof *to->part);
  int done = to->position && to->part;
#define ROOM(field) if (m->field) done &= (to->field = some(count, sizeof *to->field)) != NULL;
  ROOM(normal) ROOM(uv[0]) ROOM(uv[1]) ROOM(color)
#undef ROOM
  if (done) {  // the points of lines, and of what is not cut
    memcpy(to->position, m->position, m->count * sizeof *m->position);
#define SAME(field) if (m->field) memcpy(to->field, m->field, m->count * sizeof *m->field);
    SAME(normal) SAME(uv[0]) SAME(uv[1]) SAME(color)
#undef SAME
    to->count = m->count;
  }
  for (int k = 0; k < m->parts && done; k++) {
    const ApxPart *p = m->part + k;
    ApxPart *q = to->part + k;
    int cut = p->kind == APX_TRIANGLES;
    size_t room = cut ? (size_t)(p->count / 3) * pieces * pieces * 3 : p->count;
    *q = *p, q->count = 0, to->parts = k + 1;
    if (!(q->index = malloc((room + 1) * sizeof *q->index))) { done = 0; break; }
    if (!cut) { memcpy(q->index, p->index, p->count * sizeof *p->index), q->count = p->count; continue; }
    for (uint32_t t = 0; t + 2 < p->count; t += 3) {
      uint32_t v[3] = {p->index[t], p->index[t + 1], p->index[t + 2]}, order[3] = {0, 1, 2}, first = to->count;
      if (v[0] >= m->count || v[1] >= m->count || v[2] >= m->count) continue;
      // sums go in an order that does not depend on the triangle: both sides of an edge get the same points
      for (int a = 0; a < 2; a++) for (int b = 0; b < 2 - a; b++) if (before(m->position[v[order[b + 1]]], m->position[v[order[b]]])) { uint32_t s = order[b]; order[b] = order[b + 1], order[b + 1] = s; }
      V3 P[3], N[3], b_[3][3], center = {0, 0, 0};
      for (int i = 0; i < 3; i++) P[i] = m->position[v[order[i]]], N[i] = m->normal ? m->normal[v[order[i]]] : (V3){0, 0, 1};
      if (bent && smoothing == APX_PN_TRIANGLES) {  // the cubic patch of Vlachos and others: b_[i][j] is a third of the way from corner i to corner j
        V3 sum = {0, 0, 0};
        for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++) if (i != j) b_[i][j] = (2 * P[i] + P[j] - simd_dot(P[j] - P[i], N[i]) * N[i]) / 3, sum += b_[i][j];
        sum /= 6, center = sum + (sum - (P[0] + P[1] + P[2]) / 3) / 2;
      }
      for (int i = 0; i <= pieces; i++)
        for (int j = 0; j <= pieces - i; j++) {
          float raw[3] = {(float)(pieces - i - j) / pieces, (float)i / pieces, (float)j / pieces}, w[3];
          for (int o = 0; o < 3; o++) w[o] = raw[order[o]];
          V3 at = P[0] * w[0] + P[1] * w[1] + P[2] * w[2];
          if (bent && smoothing == APX_PHONG_TESSELLATION) {
            V3 round_ = {0, 0, 0};
            for (int o = 0; o < 3; o++) round_ += w[o] * (at - simd_dot(at - P[o], N[o]) * N[o]);
            at += (round_ - at) * 0.75f;
          } else if (bent) {
            at = P[0] * (w[0] * w[0] * w[0]) + P[1] * (w[1] * w[1] * w[1]) + P[2] * (w[2] * w[2] * w[2]) + center * (6 * w[0] * w[1] * w[2]);
            for (int a = 0; a < 3; a++) for (int b = 0; b < 3; b++) if (a != b) at += b_[a][b] * (3 * w[a] * w[a] * w[b]);
          }
          uint32_t n = to->count++;
          to->position[n] = at;
          if (to->normal) to->normal[n] = unit(N[0] * w[0] + N[1] * w[1] + N[2] * w[2], N[0]);
#define MIXED(field) if (to->field) to->field[n] = m->field[v[0]] * raw[0] + m->field[v[1]] * raw[1] + m->field[v[2]] * raw[2];
          MIXED(uv[0]) MIXED(uv[1]) MIXED(color)
#undef MIXED
        }
#define AT(i, j) (first + (uint32_t)((i) * (pieces + 1) - (i) * ((i) - 1) / 2 + (j)))
      for (int i = 0; i < pieces; i++)
        for (int j = 0; j < pieces - i; j++) {
          uint32_t *x = q->index + q->count;
          x[0] = AT(i, j), x[1] = AT(i + 1, j), x[2] = AT(i, j + 1), q->count += 3;
          if (j < pieces - i - 1) x[3] = AT(i + 1, j), x[4] = AT(i + 1, j + 1), x[5] = AT(i, j + 1), q->count += 3;
        }
#undef AT
    }
  }
  if (!done) apx_mesh_free(to);
  return done;
}

int apx_displace(ApxMesh *m, const ApxMap *const *maps) {
  uint32_t places, sides, *place = weld(m->position, NULL, m->count, &places), *side = weld(m->position, m->normal, m->count, &sides);
  V3 *by = calloc((size_t)places + 1, sizeof *by), *turned = calloc((size_t)sides + 1, sizeof *turned);
  uint8_t *seen = calloc((size_t)m->count + 1, 1);
  float *how = calloc((size_t)places + 1, sizeof *how);
  int done = place && side && by && turned && seen && how && m->normal;
  for (int k = 0; k < m->parts && done; k++) {
    const ApxPart *p = m->part + k;
    if (!maps[k]) continue;
    for (uint32_t i = 0; i < p->count; i++) {
      uint32_t v = p->index[i];
      if (v >= m->count || seen[v]) continue;
      float d = apx_map_number(maps[k], m->uv[0] ? m->uv[0][v] : (V2){0, 0}, m->uv[1] ? m->uv[1][v] : (V2){0, 0});
      seen[v] = 1, how[place[v]]++;
      if (isfinite(d)) by[place[v]] += m->normal[v] * d;
    }
  }
  if (done) {
    for (uint32_t i = 0; i < m->count; i++) if (how[place[i]] > 0) m->position[i] += by[place[i]] / how[place[i]];  // the mean, so that seams stay closed
    for (int k = 0; k < m->parts; k++) {
      const ApxPart *p = m->part + k;
      for (uint32_t t = 0; p->kind == APX_TRIANGLES && t + 2 < p->count; t += 3) {
        const uint32_t *v = p->index + t;
        if (v[0] >= m->count || v[1] >= m->count || v[2] >= m->count) continue;
        V3 way = simd_cross(m->position[v[1]] - m->position[v[0]], m->position[v[2]] - m->position[v[0]]);
        for (int i = 0; i < 3; i++) turned[side[v[i]]] += way;
      }
    }
    for (uint32_t i = 0; i < m->count; i++) m->normal[i] = unit(turned[side[i]], m->normal[i]);
  }
  free(place), free(side), free(by), free(turned), free(seen), free(how);
  return done;
}
