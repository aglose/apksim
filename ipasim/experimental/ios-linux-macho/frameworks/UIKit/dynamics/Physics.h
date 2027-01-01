#pragma once
// Stiff bodies in a plane, for UIKit Dynamics. Points and seconds; y goes down.
#include <stdbool.h>

typedef struct { double x, y; } ApxV2;
enum { APX_SHAPE = 24 };

typedef struct {
  ApxV2 at, v;                // the centre, and points per second
  double angle, spin;         // radians, and radians per second
  double light, turns;        // 1 / mass and 1 / moment of inertia: 0 for what nothing moves
  double elasticity, friction;
  int n;
  ApxV2 shape[APX_SHAPE];     // the corners around the centre, convex, in the direction of a clock's hands
  ApxV2 corner[APX_SHAPE];    // the same where the body is now
  double reach;               // the farthest corner
} ApxBody;

// What holds two bodies, or one and a point (b is NULL then), along one direction or in their angle.
typedef struct ApxRow {
  ApxBody *a, *b;
  ApxV2 along;
  double armA, armB;
  bool angle;
  double bias, soft, mass, low, high, sum;
  int grip;                   // friction: how many rows before this one the pressure is, 0 for another kind
} ApxRow;

typedef struct { ApxV2 at; double gap; } ApxHit;  // a place on what is hit, and how far the body is from there

ApxV2 ApxTurned(ApxV2 v, double angle);
void ApxBodyMoved(ApxBody *b);  // after a change of at, angle or shape
// Up to two points where the body is nearer than `margin` to a convex shape (two corners are a wall with two sides),
// and the direction in which the body gets away from it.
int ApxCollide(const ApxBody *b, const ApxV2 *other, int n, double margin, ApxV2 *away, ApxHit hits[2]);
// The rows of a point where a touches b, or something that does not move: two.
int ApxTouchRows(ApxRow *r, ApxBody *a, ApxBody *b, ApxV2 away, ApxHit hit, double h);
// p, seen from a's centre in its own directions, is held `length` away from q on b, or q in the plane. hertz 0:
// stiffly. Up to two rows.
int ApxHoldRows(ApxRow *r, ApxBody *a, ApxV2 p, ApxBody *b, ApxV2 q, double length, double hertz, double damping,
                bool rope, double h);
int ApxAngleRow(ApxRow *r, ApxBody *a, ApxBody *b, double angle, double hertz, double damping, double h);
void ApxSolve(ApxRow *rows, int n);
void ApxMove(ApxBody *b, double h);
void ApxPart(ApxBody *a, ApxBody *b, ApxV2 away, double gap);  // takes apart what is inside each other
