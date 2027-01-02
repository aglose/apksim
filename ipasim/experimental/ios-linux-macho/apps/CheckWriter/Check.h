#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <UIKit/UIKit.h>
void check_result(BOOL ok, const char *file, int line, NSString *what);
#define F(...) [NSString stringWithFormat:__VA_ARGS__]
#define CHECK(...) check_result(!!(__VA_ARGS__), __FILE__, __LINE__, @#__VA_ARGS__)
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
// Runs the main loop until e is true, half a minute at most.
#define WAIT(e) \
  do { \
    NSDate *until_ = [NSDate dateWithTimeIntervalSinceNow:30]; \
    while (!(e) && until_.timeIntervalSinceNow > 0) \
      [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]]; \
    check_result(!!(e), __FILE__, __LINE__, @"waited for " #e); \
  } while (0)
AVURLAsset *film(NSString *name);
AVAssetTrack *seen(AVAsset *a);
AVAssetTrack *heard(AVAsset *a);
CMTime at(double seconds);
CMTimeRange range(double from, double length);
// What make_films.py drew: the number in the upper half of a picture. -1: it is no such picture. -2: there is none.
int number_of(CGImageRef image);
int shown(AVAsset *a, AVVideoComposition *c, double seconds);
void color_at(CGImageRef image, double x, double y, int rgb[3]);  // in parts of the size
NSURL *fresh(NSString *name);  // a place for a file that is not there
void sound_of(AVAsset *a, double from, double length, double *most, double *hertz);  // how loud it is at most, and its pitch
