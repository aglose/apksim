#import <UIKit/UIKit.h>
#include <math.h>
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
#define PATH(s, r) [NSIndexPath indexPathForRow:(r) inSection:(s)]

NSString *raised(void (^block)(void));           // the name of the exception a block raises, nil when it raises none
NSString *paths(NSArray<NSIndexPath *> *paths);  // "0.1 0.2"
void tables(UIWindow *window);
void controls(UIWindow *window);
void controllers(UIWindow *window);
void private_names(UIWindow *window);
void direction(UIWindow *window);
UIViewController *panel(void);
UITabBarController *tabs(void);
void split(UIWindow *window);
UIViewController *splitDemo(void);

// A controller that writes down what it hears, as "name.+will" and the like, and the log they share.
extern NSMutableArray<NSString *> *heard;
NSString *take(void);  // the log, joined, and emptied
void spin(double seconds);
BOOL until(BOOL (^done)(void));
@interface Page : UIViewController
@property(nonatomic, copy) NSString *name;
@property(nonatomic) CGRect seen;  // the view's frame in the last viewDidAppear:
@property(nonatomic, copy) void (^appeared)(Page *page);
+ (instancetype)named:(NSString *)name;
- (void)say:(NSString *)what;
@end
void lifecycle(UIWindow *window);

// A data source of arrays of strings and a delegate that writes down what it is told.
@interface List : NSObject <UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, strong) NSMutableArray<NSMutableArray<NSString *> *> *sections;
@property(nonatomic, strong) NSArray<NSString *> *headers, *footers;
@property(nonatomic, strong) NSMutableArray<NSString *> *log;
@property(nonatomic) int made, configured;
@property(nonatomic) BOOL wrap;
+ (instancetype)list:(NSArray<NSArray<NSString *> *> *)sections;
- (NSString *)take;  // the log, joined, and emptied
@end
