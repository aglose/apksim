// Strokes as they become pixels: how much of the ink is on each, from a line of dots. Nothing here knows of Core Graphics.
#pragma once
#include <stddef.h>
#include <stdint.h>

typedef struct { double x, y, w, h, angle, opacity; } ApxInkDot;  // pixels; the ellipse w by h is turned by the angle

// How much ink is on each pixel of a rectangle, 0 to 255. Where a stroke crosses itself it is not darker.
typedef struct {
  uint8_t *a;
  int x, y, w, h;       // the rectangle
  int x0, y0, x1, y1;   // what has been touched of it, from its corner; empty when x1 <= x0
} ApxInkMask;

typedef struct {
  double soft;          // 0: a clean edge, 1: fades from the middle on
  double grain;         // 0: even, 1: only the grain's peaks take ink
  double grainScale;    // pixels for each cell of the grain
  double gx, gy;        // the pixel where the grain begins
  uint32_t seed;
} ApxInkLook;

void apx_ink_line(ApxInkMask *m, ApxInkDot a, ApxInkDot b, const ApxInkLook *look);
// Ink over pixels, 32 bits each, alpha last, multiplied: blue, green, red. The two rectangles are the same.
void apx_ink_over(uint8_t *bgra, const ApxInkMask *m, const double rgba[4]);
void apx_ink_away(uint8_t *bgra, const ApxInkMask *m);
