#import <UIKit/UIKit.h>
// One line per failure in the log, and "DONE n checks, m failed" when every part has ended; check.py reads them.
void check_result(BOOL ok, const char *file, int line, NSString *what);
#define F(...) [NSString stringWithFormat:__VA_ARGS__]
#define CHECK(e) check_result(!!(e), __FILE__, __LINE__, @#e)
#define SAME(a, b) \
  do { \
    id a_ = (a), b_ = (b); \
    check_result(a_ == b_ || [a_ isEqual:b_], __FILE__, __LINE__, F(@"%s is %@, not %@", #a, a_, b_)); \
  } while (0)
#define INT(a, b) \
  do { \
    long long a_ = (long long)(a), b_ = (long long)(b); \
    check_result(a_ == b_, __FILE__, __LINE__, F(@"%s is %lld, not %lld", #a, a_, b_)); \
  } while (0)
#define NEAR(a, b, eps) \
  do { \
    double a_ = (a), b_ = (b); \
    check_result(fabs(a_ - b_) <= (eps), __FILE__, __LINE__, F(@"%s is %.10g, not %.10g", #a, a_, b_)); \
  } while (0)
// Runs the main loop until e is true, a minute at most.
#define WAIT(e) \
  do { \
    NSDate *until_ = [NSDate dateWithTimeIntervalSinceNow:60]; \
    while (!(e) && until_.timeIntervalSinceNow > 0) \
      [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]]; \
    check_result(!!(e), __FILE__, __LINE__, @"waited for " #e); \
  } while (0)

// Buttons that check.py taps: a name and what it does. Text goes to the screen's status label.
void button(NSString *title, void (^action)(void));
void status(NSString *text);
UIViewController *root(void);
#import <AVFoundation/AVFoundation.h>
NSURL *clip(NSString *name);
CMTime at(double seconds);
// What make_films.py drew: the number in the upper half, and whether the four colours below are right. -1: it is no such picture.
int number_in(const uint8_t *bgra, size_t row, size_t width, size_t height, BOOL colours);
int number_of_image(CGImageRef image, BOOL colours);
int number_of_buffer(CVPixelBufferRef b);
AVURLAsset *film(NSString *name);
AVAssetImageGenerator *exact(NSString *name);  // no tolerance
int shown(AVAssetImageGenerator *g, double seconds, double *when);
AVAssetReader *reading(NSString *name, AVMediaType type, NSDictionary *settings, CMTimeRange range, AVAssetReaderTrackOutput **out);
