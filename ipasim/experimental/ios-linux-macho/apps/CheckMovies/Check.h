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
// Runs the main loop until e is true, eight seconds at most, or longer on a slow machine.
#define WAIT(e) \
  do { \
    NSDate *until_ = [NSDate dateWithTimeIntervalSinceNow:8 * slowness()]; \
    while (!(e) && until_.timeIntervalSinceNow > 0) \
      [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]]; \
    check_result(!!(e), __FILE__, __LINE__, @"waited for " #e); \
  } while (0)
double slowness(void);  // APKSIM_TEST_SLOW: how much longer everything may take
NSString *thrown(void (^block)(void));  // the name of the exception it raises, or nil

#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
void rest(double seconds);         // runs the main loop for so long
NSURL *place(NSString *name);      // of a file in the temporary folder, which is not there yet
// Writes a film of so many pictures of 64 x 48, `each` seconds apart, whose shade says their number; with sound as long, if wanted.
NSURL *film(NSString *name, AVFileType type, int pictures, double each, BOOL sound);
CVPixelBufferRef shade(int value) CF_RETURNS_RETAINED;
CMSampleBufferRef sound(CMTime at, int frames) CF_RETURNS_RETAINED;  // 16 bits, one channel, 8000 Hz
AVAssetWriterInput *pictures(void);
// The samples of a track as they are in the file: their number, and when the first is shown and the last one. -1: it cannot be read.
int samples(AVAsset *asset, AVAssetTrack *track, double *first, double *last);
