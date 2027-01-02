#import <UIKit/UIKit.h>

// A page of the test: a controller of this class is shown when the app is opened with checkmore://NAME for the class NAMEPage.
@interface Page : UIViewController
@property (nonatomic, strong) UILabel *says;
- (UIButton *)button:(NSString *)title at:(CGRect)frame does:(void (^)(void))action;
@end

UIColor *hue(double h);
// In the log: "ok ..." or "FAIL ...", which check.py looks for, and "done NAME" at the end of a page that runs by itself.
#define CHECK(ok, what, ...) NSLog(@"%s %s" what, (ok) ? "ok" : "FAIL", "", ##__VA_ARGS__)
void after(double seconds, void (^block)(void));
CGFloat shownX(UIView *view);  // where it is on the screen now, while it moves
#define say(...) NSLog(__VA_ARGS__)
