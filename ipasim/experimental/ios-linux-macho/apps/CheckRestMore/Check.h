// What the files of this app share: a check says which line failed; the page prints how many passed.
#import <UIKit/UIKit.h>
void check(BOOL ok, const char *file, int line, NSString *what);
#define CHECK(ok) check((ok), __FILE_NAME__, __LINE__, @#ok)
#define SAME(a, b) ({ id x_ = (a), y_ = (b); check(x_ == y_ || [x_ isEqual:y_], __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %@, not %@", #a, x_, y_]); })
#define NEAR(a, b, by) ({ double x_ = (a), y_ = (b); check(fabs(x_ - y_) <= (by), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s is %g, not %g", #a, x_, y_]); })
void detectors(void);
void documents(void);
void symbols(UIView *page);
void pencil(void);
UIViewController *pencilPage(void);
void metal(UIView *page);
void layers(UIView *page);
void columns(void);
void pdfs(void);
