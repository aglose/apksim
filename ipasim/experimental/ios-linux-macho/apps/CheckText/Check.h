#import <UIKit/UIKit.h>
// Counts what holds and logs what does not; the app shows the numbers.
extern int passed, failed;
void check(BOOL ok, const char *file, int line, NSString *what);
#define CHECK(ok) check((ok), __FILE__, __LINE__, @#ok)
#define SAME(a, b) \
  ({ \
    id x_ = (a), y_ = (b); \
    check(x_ == y_ || [x_ isEqual:y_], __FILE__, __LINE__, \
          [NSString stringWithFormat:@"%s is %@, not %@", #a, x_, y_]); \
  })
#define NEAR(a, b) \
  ({ \
    double x_ = (a), y_ = (b); \
    check(fabs(x_ - y_) < 0.51, __FILE__, __LINE__, [NSString stringWithFormat:@"%s is %g, not %g", #a, x_, y_]); \
  })
#define RANGE(a, at, n) \
  ({ \
    NSRange x_ = (a); \
    check(NSEqualRanges(x_, NSMakeRange(at, n)), __FILE__, __LINE__, \
          [NSString stringWithFormat:@"%s is %@, not {%d, %d}", #a, NSStringFromRange(x_), (int)(at), (int)(n)]); \
  })
void check_textkit(void);
void check_text_view(UIView *place);
void check_pickers(UIView *place);
