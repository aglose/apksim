#import <UIKit/UIKit.h>
#include <math.h>
#include <stdio.h>
extern int failures, checks;
#define CHECK(ok, name, ...) \
  do { \
    checks++; \
    if (!(ok)) failures++, printf("FAIL %s: ", name), printf(__VA_ARGS__), printf(" (%s:%d)\n", __FILE_NAME__, __LINE__); \
  } while (0)
#define NEAR(got, want, by, name) \
  do { \
    double g_ = (got), w_ = (want); \
    CHECK(fabs(g_ - w_) <= (by), name, "got %g, expected %g", g_, w_); \
  } while (0)
#define SAME(got, want, name) \
  do { \
    id g_ = (got), w_ = (want); \
    CHECK(g_ == w_ || [g_ isEqual:w_], name, "got %s, expected %s", [g_ description].UTF8String ?: "nil", \
          [w_ description].UTF8String ?: "nil"); \
  } while (0)
#define FRAME(view, X, Y, W, H, name) \
  do { \
    CGRect r_ = (view).frame; \
    double x_ = (X), y_ = (Y), w_ = (W), h_ = (H); \
    CHECK(fabs(r_.origin.x - x_) <= 0.01 && fabs(r_.origin.y - y_) <= 0.01 && fabs(r_.size.width - w_) <= 0.01 && \
              fabs(r_.size.height - h_) <= 0.01, \
          name, "got {%g, %g, %g, %g}, expected {%g, %g, %g, %g}", r_.origin.x, r_.origin.y, r_.size.width, \
          r_.size.height, x_, y_, w_, h_); \
  } while (0)
NSString *raised(void (^block)(void));  // the name of the exception a block raises, nil when it raises none

// A view with a given intrinsic size that counts what the layout asks of it.
@interface Box : UIView
@property(nonatomic) CGSize content;
@property(nonatomic) int layouts, updates;
+ (instancetype)box:(double)w height:(double)h;
@end
UIView *root(double w, double h);             // outside any window
Box *in(UIView *parent, double w, double h);  // a constrained box in parent
void solver(void);
void guides(void);
void scrolled(void);
void restless(void);
void visual(void);
void stacks(void);
void questions(void);
