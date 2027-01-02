// Impulses for what touches or is tied together, found by going round all of them a few times ("sequential impulses").
#include "Physics.h"
#include <math.h>
#include <string.h>

static ApxV2 v2(double x, double y) { return (ApxV2){x, y}; }
static ApxV2 sub(ApxV2 a, ApxV2 b) { return v2(a.x - b.x, a.y - b.y); }
static ApxV2 plus(ApxV2 a, ApxV2 b, double k) { return v2(a.x + b.x * k, a.y + b.y * k); }
static double dot(ApxV2 a, ApxV2 b) { return a.x * b.x + a.y * b.y; }
static double cross(ApxV2 a, ApxV2 b) { return a.x * b.y - a.y * b.x; }
ApxV2 ApxTurned(ApxV2 v, double angle) {
  double c = cos(angle), s = sin(angle);
  return v2(v.x * c - v.y * s, v.x * s + v.y * c);
}

void ApxBodyMoved(ApxBody *b) {
  b->reach = 0;
  for (int i = 0; i < b->n; i++) {
    b->corner[i] = plus(b->at, ApxTurned(b->shape[i], b->angle), 1);
    b->reach = fmax(b->reach, hypot(b->shape[i].x, b->shape[i].y));
  }
}

// ---- What touches ----
static ApxV2 outward(const ApxV2 *p, int n, int i) {
  ApxV2 e = sub(p[(i + 1) % n], p[i]);
  double l = hypot(e.x, e.y);
  return l > 0 ? v2(e.y / l, -e.x / l) : v2(0, -1);
}
// The side of p that q is farthest away from; how far.
static double apart(const ApxV2 *p, int n, const ApxV2 *q, int m, int *side) {
  double best = -HUGE_VAL;
  for (int i = 0; i < n; i++) {
    ApxV2 o = outward(p, n, i);
    double least = HUGE_VAL;
    for (int k = 0; k < m; k++) least = fmin(least, dot(o, sub(q[k], p[i])));
    if (least > best) best = least, *side = i;
  }
  return best;
}
int ApxCollide(const ApxBody *b, const ApxV2 *other, int n, double margin, ApxV2 *away, ApxHit hits[2]) {
  int mine = 0, its = 0;
  double fromMe = apart(b->corner, b->n, other, n, &mine), fromIt = apart(other, n, b->corner, b->n, &its);
  if (fromMe > margin || fromIt > margin) return 0;
  bool me = fromMe > fromIt + 0.01;  // whose side it is; the other's, when both will do, so that it does not change
  const ApxV2 *p = me ? b->corner : other, *q = me ? other : b->corner;
  int np = me ? b->n : n, nq = me ? n : b->n, side = me ? mine : its, facing = 0;
  ApxV2 o = outward(p, np, side), from = p[side], to = p[(side + 1) % np];
  double most = HUGE_VAL;
  for (int i = 0; i < nq; i++) {
    double d = dot(o, outward(q, nq, i));
    if (d < most) most = d, facing = i;
  }
  // The side that faces it, as far as it lies in front of the first one.
  ApxV2 e = sub(to, from), u = q[facing], w = q[(facing + 1) % nq];
  double l = hypot(e.x, e.y);
  if (l <= 0) return 0;
  e = v2(e.x / l, e.y / l);
  double a = dot(e, sub(u, from)), c = dot(e, sub(w, from));
  if (fmax(a, c) < 0 || fmin(a, c) > l) return 0;
  ApxV2 ends[2] = {u, w};
  double at[2] = {a, c};
  for (int i = 0; i < 2; i++) {
    double k = fmin(l, fmax(0, at[i])), whole = at[1 - i] - at[i];
    if (k != at[i] && whole != 0) ends[i] = plus(ends[i], sub(i ? u : w, ends[i]), (k - at[i]) / whole);
  }
  int count = 0;
  for (int i = 0; i < 2; i++) {
    double gap = dot(o, sub(ends[i], from));
    if (gap <= margin) hits[count++] = (ApxHit){me ? ends[i] : plus(ends[i], o, -gap), gap};
  }
  *away = me ? v2(-o.x, -o.y) : o;
  return count;
}

// ---- Rows ----
static ApxV2 speedAt(const ApxBody *b, ApxV2 arm) {
  return b ? v2(b->v.x - b->spin * arm.y, b->v.y + b->spin * arm.x) : v2(0, 0);
}
static ApxRow row(ApxBody *a, ApxV2 armA, ApxBody *b, ApxV2 armB, ApxV2 along) {
  ApxRow r = {.a = a, .b = b, .along = along, .low = -HUGE_VAL, .high = HUGE_VAL};
  r.armA = cross(armA, along);
  r.armB = b ? cross(armB, along) : 0;
  double k = a->light + a->turns * r.armA * r.armA + (b ? b->light + b->turns * r.armB * r.armB : 0);
  r.mass = k > 0 ? 1 / k : 0;
  return r;
}
// Holds an error of `off` like a spring, or stiffly.
static void hold(ApxRow *r, double off, double hertz, double damping, double h) {
  if (hertz <= 0) {
    r->bias = 0.2 * off / h;
    return;
  }
  if (r->mass <= 0) return;
  double w = 2 * M_PI * hertz, k = r->mass * w * w, c = 2 * r->mass * damping * w;
  r->soft = 1 / (h * (c + h * k));
  r->bias = off * h * k * r->soft;
  r->mass = 1 / (1 / r->mass + r->soft);
}
int ApxTouchRows(ApxRow *r, ApxBody *a, ApxBody *b, ApxV2 away, ApxHit hit, double h) {
  ApxV2 armA = sub(hit.at, a->at), armB = b ? sub(hit.at, b->at) : v2(0, 0);
  double toward = -dot(sub(speedAt(a, armA), speedAt(b, armB)), away);
  double elasticity = b ? fmax(a->elasticity, b->elasticity) : a->elasticity;
  double friction = b ? sqrt(a->friction * b->friction) : a->friction;
  r[0] = row(a, armA, b, armB, away);
  r[0].low = 0;
  r[0].bias = hit.gap > 0 ? hit.gap / h : 0;  // it may still go so far
  if (toward > 30 && toward * h > hit.gap) r[0].bias = -elasticity * toward;
  r[1] = row(a, armA, b, armB, v2(-away.y, away.x));
  r[1].grip = 1;
  r[1].high = friction;
  return 2;
}
int ApxHoldRows(ApxRow *r, ApxBody *a, ApxV2 p, ApxBody *b, ApxV2 q, double length, double hertz, double damping,
                bool rope, double h) {
  ApxV2 armA = ApxTurned(p, a->angle), armB = b ? ApxTurned(q, b->angle) : v2(0, 0);
  ApxV2 d = sub(plus(a->at, armA, 1), b ? plus(b->at, armB, 1) : q);
  double far = hypot(d.x, d.y);
  if (length < 0.01) {
    for (int i = 0; i < 2; i++) {
      r[i] = row(a, armA, b, armB, i ? v2(0, 1) : v2(1, 0));
      hold(&r[i], i ? d.y : d.x, hertz, damping, h);
    }
    return 2;
  }
  r[0] = row(a, armA, b, armB, far > 0 ? v2(d.x / far, d.y / far) : v2(0, 1));
  hold(&r[0], far - length, hertz, damping, h);
  if (rope) {
    if (far < length) r[0].bias = (far - length) / h;
    r[0].high = 0;
  }
  return 1;
}
int ApxAngleRow(ApxRow *r, ApxBody *a, ApxBody *b, double angle, double hertz, double damping, double h) {
  double k = a->turns + (b ? b->turns : 0);
  *r = (ApxRow){.a = a, .b = b, .angle = true, .mass = k > 0 ? 1 / k : 0, .low = -HUGE_VAL, .high = HUGE_VAL};
  hold(r, remainder(a->angle - (b ? b->angle : 0) - angle, 2 * M_PI), hertz, damping, h);
  return 1;
}
void ApxSolve(ApxRow *rows, int n) {
  for (int round = 0; round < 12; round++) {
    for (int i = 0; i < n; i++) {
      ApxRow *r = &rows[i];
      ApxBody *a = r->a, *b = r->b;
      double high = r->high, low = r->low;
      if (r->grip) high *= r[-r->grip].sum, low = -high;
      double speed = r->angle ? a->spin - (b ? b->spin : 0)
                              : dot(a->v, r->along) + a->spin * r->armA -
                                    (b ? dot(b->v, r->along) + b->spin * r->armB : 0);
      double sum = fmin(high, fmax(low, r->sum - r->mass * (speed + r->bias + r->soft * r->sum))), by = sum - r->sum;
      r->sum = sum;
      if (r->angle) {
        a->spin += by * a->turns;
        if (b) b->spin -= by * b->turns;
        continue;
      }
      a->v = plus(a->v, r->along, by * a->light);
      a->spin += by * r->armA * a->turns;
      if (!b) continue;
      b->v = plus(b->v, r->along, -by * b->light);
      b->spin -= by * r->armB * b->turns;
    }
  }
}
void ApxMove(ApxBody *b, double h) {
  b->at = plus(b->at, b->v, h);
  b->angle += b->spin * h;
}
void ApxPart(ApxBody *a, ApxBody *b, ApxV2 away, double gap) {
  double all = a->light + (b ? b->light : 0), by = 0.3 * (-gap - 0.1);
  if (by <= 0 || all <= 0) return;
  a->at = plus(a->at, away, by * a->light / all);
  if (b) b->at = plus(b->at, away, -by * b->light / all);
}
