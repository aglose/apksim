// What the files of this app share: a check says which line failed; the end prints how many passed.
#import <UIKit/UIKit.h>
void check(BOOL ok, const char *file, int line, NSString *what);
BOOL waits(BOOL (^until)(void));  // runs the loop, 10 s at most; once that was in vain, half a second: without check.py nobody answers
#define CHECK(...) check((__VA_ARGS__), __FILE_NAME__, __LINE__, @#__VA_ARGS__)
#define NEED(...) do { BOOL ok_ = (__VA_ARGS__); check(ok_, __FILE_NAME__, __LINE__, @#__VA_ARGS__); if (!ok_) return; } while (0)  // for what the rest stands on
#define SAME(a, b) ({ id x_ = (a), y_ = (b); check(x_ == y_ || [x_ isEqual:y_], __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %@, not %@", #a, x_, y_]); })
#define NEAR(a, b, by) ({ double x_ = (a), y_ = (b); check(fabs(x_ - y_) <= (by), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %g, not %g", #a, x_, y_]); })
#define PLEASE(...) NSLog(@"PLEASE %@", [NSString stringWithFormat:__VA_ARGS__])  // check.py gives this command
BOOL sees(NSString *text);  // a label in one of the windows
UIWindow *window(void);
UIViewController *show(UIViewController *vc);  // as the window's
extern NSURL *opened;
