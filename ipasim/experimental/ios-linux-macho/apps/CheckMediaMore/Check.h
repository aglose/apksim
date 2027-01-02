#import <Foundation/Foundation.h>
extern int failures;
#define CHECK(x) do { if (!(x)) { NSLog(@"FAIL %s:%d %s", __FILE_NAME__, __LINE__, #x); failures++; } } while (0)
#define NEAR(a, b, by) do { double va_ = (a), vb_ = (b); if (!(fabs(va_ - vb_) <= (by))) { NSLog(@"FAIL %s:%d %s is %g, not %g", __FILE_NAME__, __LINE__, #a, va_, vb_); failures++; } } while (0)
void checkSound(void);
void checkToolbox(void);
void checkBuffers(void);
void checkPictures(void);
void checkFilm(void);
void hearFilm(void);
int checkScreen(int argc, char **argv);
// Runs the main loop until e is true, 20 seconds at most.
#define WAIT(e) \
  do { \
    NSDate *until_ = [NSDate dateWithTimeIntervalSinceNow:20]; \
    while (!(e) && until_.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]]; \
    if (!(e)) { NSLog(@"FAIL %s:%d waited for %s", __FILE_NAME__, __LINE__, #e); failures++; } \
  } while (0)
