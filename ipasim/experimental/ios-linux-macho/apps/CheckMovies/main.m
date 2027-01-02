// Films that are more than pictures and sound: tracks of metadata, films that are edited in place. The app makes all its files itself.
#import "Check.h"

#define PARTS(X) X(describes) X(tracks) X(plays) X(opens) X(edits) X(refers) X(adds) X(grows) X(corners) X(captions) X(draws) X(subtitles) X(timedtext)
#define DECLARE(name) void check_##name(void);
PARTS(DECLARE)

static int gChecks, gFailed;
void check_result(BOOL ok, const char *file, int line, NSString *what) {
  @synchronized([UIApplication class]) {
    gChecks++;
    if (ok) return;
    gFailed++;
    const char *slash = strrchr(file, '/');
    fprintf(stderr, "FAIL %s:%d %s\n", slash ? slash + 1 : file, line, what.UTF8String);
  }
}
NSString *thrown(void (^block)(void)) {
  @try {
    block();
  } @catch (NSException *e) {
    fprintf(stderr, "raised: %s\n", e.reason.UTF8String);
    return e.name;
  }
  return nil;
}
double slowness(void) {
  const char *s = getenv("CHECKMOVIES_SLOW");
  return s ? MAX(1, atof(s)) : 1;
}
void rest(double seconds) {
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (until.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:until];
}

// ---- What is written for the checks ----
NSURL *place(NSString *name) {
  NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
  [NSFileManager.defaultManager removeItemAtURL:u error:NULL];
  return u;
}
CVPixelBufferRef shade(int value) {
  CVPixelBufferRef b = NULL;
  CVPixelBufferCreate(NULL, 64, 48, kCVPixelFormatType_32BGRA, NULL, &b);
  CVPixelBufferLockBaseAddress(b, 0);
  memset(CVPixelBufferGetBaseAddress(b), value, CVPixelBufferGetBytesPerRow(b) * 48);
  CVPixelBufferUnlockBaseAddress(b, 0);
  return b;
}
CMSampleBufferRef sound(CMTime at, int frames) {
  AudioStreamBasicDescription a = {8000, kAudioFormatLinearPCM, kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, 2, 1, 2, 1, 16, 0};
  CMFormatDescriptionRef f = NULL;
  CMAudioFormatDescriptionCreate(NULL, &a, 0, NULL, 0, NULL, NULL, &f);
  CMBlockBufferRef b = NULL;
  CMBlockBufferCreateWithMemoryBlock(NULL, NULL, (size_t)frames * 2, NULL, NULL, 0, (size_t)frames * 2, kCMBlockBufferAssureMemoryNowFlag, &b);
  CMBlockBufferFillDataBytes(1, b, 0, (size_t)frames * 2);
  CMSampleTimingInfo t = {CMTimeMake(1, 8000), at, kCMTimeInvalid};
  size_t each = 2;
  CMSampleBufferRef s = NULL;
  CMSampleBufferCreateReady(NULL, b, f, frames, 1, &t, 1, &each, &s);
  CFRelease(b);
  CFRelease(f);
  return s;
}
AVAssetWriterInput *pictures(void) {
  return [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{AVVideoCodecKey : AVVideoCodecTypeH264, AVVideoWidthKey : @64, AVVideoHeightKey : @48}];
}
NSURL *film(NSString *name, AVFileType type, int count, double each, BOOL heard) {
  NSURL *u = place(name);
  AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:u fileType:type error:NULL];
  AVAssetWriterInput *v = pictures(), *a = heard ? [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:nil] : nil;
  AVAssetWriterInputPixelBufferAdaptor *p = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v sourcePixelBufferAttributes:nil];
  [w addInput:v];
  if (a) [w addInput:a];
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  for (int i = 0; i < count; i++) {
    CVPixelBufferRef b = shade(i * 20 + 10);
    CHECK([p appendPixelBuffer:b withPresentationTime:CMTimeMakeWithSeconds(i * each, 600)]);
    CVPixelBufferRelease(b);
  }
  if (a) {
    CMSampleBufferRef s = sound(kCMTimeZero, (int)(count * each * 8000));
    CHECK([a appendSampleBuffer:s]);
    CFRelease(s);
  }
  [w endSessionAtSourceTime:CMTimeMakeWithSeconds(count * each, 600)];
  __block BOOL done = NO;
  [w finishWritingWithCompletionHandler:^{ dispatch_async(dispatch_get_main_queue(), ^{ done = YES; }); }];
  WAIT(done);
  INT(w.status, AVAssetWriterStatusCompleted);
  return u;
}
int samples(AVAsset *asset, AVAssetTrack *track, double *first, double *last) {
  AVAssetReader *r = [[AVAssetReader alloc] initWithAsset:asset error:NULL];
  if (!r || !track) return -1;
  AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil];
  [r addOutput:o];
  [r startReading];
  int n = 0;
  *first = INFINITY, *last = -INFINITY;
  for (CMSampleBufferRef b; (b = [o copyNextSampleBuffer]); CFRelease(b)) {
    if (!CMSampleBufferGetNumSamples(b)) continue;
    n += (int)CMSampleBufferGetNumSamples(b);
    double at = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(b));
    *first = MIN(*first, at), *last = MAX(*last, at);
  }
  return r.status == AVAssetReaderStatusCompleted ? n : -1;
}

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic) UIWindow *window;
@end
@implementation AppDelegate {
  UILabel *_label;
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  self.window.rootViewController.view.backgroundColor = UIColor.whiteColor;
  [self.window makeKeyAndVisible];
  _label = [[UILabel alloc] initWithFrame:CGRectMake(20, 100, 340, 60)];
  _label.numberOfLines = 0;
  _label.text = @"checking";
  [self.window.rootViewController.view addSubview:_label];
  [self performSelector:@selector(checks) withObject:nil afterDelay:0];  // the main queue does not run inside its own blocks
  return YES;
}
- (void)checks {
  const char *only = getenv("CHECKMOVIES_ONLY");
#define RUN(name)                                                     \
  if (!only || strstr(only, #name)) {                                 \
    NSDate *began = [NSDate date];                                    \
    NSString *raised = thrown(^{ check_##name(); });                  \
    check_result(!raised, __FILE__, __LINE__, F(@"%s raised %@", #name, raised)); \
    fprintf(stderr, "PART %s %.1f s\n", #name, -began.timeIntervalSinceNow);      \
  }
  PARTS(RUN)
  fprintf(stderr, "DONE %d checks, %d failed\n", gChecks, gFailed);
  _label.text = @"done";
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
  }
}
