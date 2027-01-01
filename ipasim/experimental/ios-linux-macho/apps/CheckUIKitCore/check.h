#import <UIKit/UIKit.h>
#include <math.h>
#include <stdio.h>

extern int failures, checks;
extern UIWindow *window;
extern UIView *stage;  // an empty view in the window that every check gets fresh

#define CHECK(ok, name, ...) \
  do { \
    checks++; \
    if (!(ok)) { \
      failures++; \
      printf("FAIL %s: ", name); \
      printf(__VA_ARGS__); \
      printf(" (%s:%d)\n", __FILE_NAME__, __LINE__); \
      fflush(stdout); \
    } \
  } while (0)
#define NEAR(got, want, by, name) \
  do { \
    double g_ = (got), w_ = (want); \
    CHECK(fabs(g_ - w_) <= (by), name, "got %g, want %g", g_, w_); \
  } while (0)
#define RECT(got, X, Y, W, H, name) \
  do { \
    CGRect r_ = (got); \
    CHECK(fabs(r_.origin.x - (X)) < 1e-6 && fabs(r_.origin.y - (Y)) < 1e-6 && fabs(r_.size.width - (W)) < 1e-6 && \
              fabs(r_.size.height - (H)) < 1e-6, \
          name, "got %g,%g %gx%g", r_.origin.x, r_.origin.y, r_.size.width, r_.size.height); \
  } while (0)
#define POINT(got, X, Y, name) \
  do { \
    CGPoint p_ = (got); \
    CHECK(fabs(p_.x - (X)) < 1e-6 && fabs(p_.y - (Y)) < 1e-6, name, "got %g,%g", p_.x, p_.y); \
  } while (0)
#define SAME(got, want, name) \
  do { \
    id g_ = (got), w_ = (want); \
    CHECK(g_ == w_ || [g_ isEqual:w_], name, "got %s, want %s", [g_ description].UTF8String ?: "nil", \
          [w_ description].UTF8String ?: "nil"); \
  } while (0)

typedef struct { int r, g, b, a; } Px;
Px pixelOf(CALayer *layer, double x, double y);  // renderInContext:, at 1x
BOOL like(Px p, int r, int g, int b, int a);
#define PIXEL(layer, x, y, R, G, B, A, name) \
  do { \
    Px p_ = pixelOf(layer, x, y); \
    CHECK(like(p_, R, G, B, A), name, "got %d,%d,%d,%d", p_.r, p_.g, p_.b, p_.a); \
  } while (0)

// Nothing here may depend on frames coming in time. What an animation shows is read with the stage's clock standing
// still; that something ends, or is called, is waited for; and what must have happened by then happens in spin().
void spin(double seconds);                // the run loop goes round, at least once and with all that was waiting
BOOL spinUntil(BOOL (^done)(void));       // up to 20 seconds
void freeze(void);                        // stops the stage's clock
void at(double seconds);                  // sets it to so long after freeze()
void thaw(void);                          // time goes on, a thousand seconds later: what moved has ended
void event(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);  // a line check.py compares

// What was called, in order: "a b c".
@interface Calls : NSObject
+ (void)add:(NSString *)call;
+ (NSString *)take;
@end

void views(void);
void layers(void);
void animations(void);
void scrolling(void);
void dynamics(void);
void application(void);
UIViewController *screenNamed(NSString *name);
