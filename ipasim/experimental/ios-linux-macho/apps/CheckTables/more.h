#import <UIKit/UIKit.h>

// A page of the test: a controller of this class is shown when the app is opened with checktables://NAME for the class NAMEPage.
@interface Page : UIViewController
- (UIButton *)button:(NSString *)title at:(CGRect)frame does:(void (^)(void))action;
@end
extern BOOL gBusy;  // then nothing can be refreshed
// In the log: "ok ..." or "FAIL ...", which check.py looks for.
#define CHECK(ok, what, ...) NSLog(@"%s %s" what, (ok) ? "ok" : "FAIL", "", ##__VA_ARGS__)
#define say(...) NSLog(__VA_ARGS__)
