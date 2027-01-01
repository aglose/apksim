#import <UIKit/UIKit.h>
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
// Straight RGBA of a pixel, counted from the top left.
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
void formats(void);
void archives(void);
BOOL waited(double seconds, BOOL (^done)(void));  // runs the main run loop until then
UIImage *shown(CGSize size, void (^draw)(CGContextRef c));  // at one pixel for a point
void webp(void);
void textures(void);
void tables(void);
void people(void);
void repeats(void);
void photos(void);
void files(void);
