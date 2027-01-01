#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
extern int failures, checks;
#define CHECK(ok, name, ...)                                                                                     \
  do {                                                                                                           \
    checks++;                                                                                                    \
    if (!(ok))                                                                                                   \
      failures++, printf("FAIL %s: ", name), printf(__VA_ARGS__), printf(" (%s:%d)\n", __FILE_NAME__, __LINE__); \
  } while (0)
#define NEAR(got, want, by, name) \
  do { \
    double g_ = (got), w_ = (want); \
    CHECK(fabs(g_ - w_) <= (by), name, "got %g, expected %g", g_, w_); \
  } while (0)
#define SAME(got, want, name)                                                                      \
  do {                                                                                             \
    id g_ = (got), w_ = (want);                                                                    \
    CHECK(g_ == w_ || [g_ isEqual:w_], name, "got %s, expected %s", [[g_ description] UTF8String], \
          [[w_ description] UTF8String]);                                                          \
  } while (0)
#define RECT(got, X, Y, W, H, by, name)                                                                              \
  do {                                                                                                               \
    CGRect r_ = (got);                                                                                               \
    CHECK(fabs(r_.origin.x - (X)) <= (by) && fabs(r_.origin.y - (Y)) <= (by) && fabs(r_.size.width - (W)) <= (by) && \
              fabs(r_.size.height - (H)) <= (by),                                                                    \
          name, "got {%g, %g, %g, %g}, expected {%g, %g, %g, %g}", r_.origin.x, r_.origin.y, r_.size.width,          \
          r_.size.height, (double)(X), (double)(Y), (double)(W), (double)(H));                                       \
  } while (0)
// Straight RGBA bytes of a pixel, counted from the top left.
typedef struct { int r, g, b, a; } Px;
CGContextRef bitmap(size_t w, size_t h) CF_RETURNS_RETAINED;  // RGBA, premultiplied, y up
Px at(CGContextRef bitmap, int x, int y);
Px pixel(CGImageRef image, int x, int y);
#define PIXEL(got, R, G, B, A, by, name)                                                                            \
  do {                                                                                                              \
    Px p_ = (got);                                                                                                  \
    CHECK(abs(p_.r - (R)) <= (by) && abs(p_.g - (G)) <= (by) && abs(p_.b - (B)) <= (by) && abs(p_.a - (A)) <= (by), \
          name, "got %d %d %d %d, expected %d %d %d %d", p_.r, p_.g, p_.b, p_.a, R, G, B, A);                       \
  } while (0)
void core_graphics(void);
void colors_and_fonts(void);
void text(void);
void core_text(void);
void shapes(void);
void pages(void);
void right_to_left(void);
void images(void);
void filters(void);
