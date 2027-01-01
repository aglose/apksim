#import <UIKit/UIKit.h>

// A page of the test: a controller of this class is shown when the app is opened with checkleft://NAME for the class NAMEPage.
@interface Page : UIViewController
- (UIButton *)button:(NSString *)title at:(CGRect)frame does:(void (^)(void))action;
- (UILabel *)label:(NSString *)text at:(CGRect)frame;
@end
// In the log: "ok ..." or "FAIL ...", which check.py looks for, and "done NAME" at the end of a page that runs by itself.
#define CHECK(ok, what, ...) NSLog(@"%s %s:%d %s" what, (ok) ? "ok" : "FAIL", __FILE_NAME__, __LINE__, "", ##__VA_ARGS__)
void after(double seconds, void (^block)(void));
