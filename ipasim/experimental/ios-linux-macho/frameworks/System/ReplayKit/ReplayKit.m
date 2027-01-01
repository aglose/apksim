// The screen is not recorded and there is nobody to broadcast to: the recorder is not available, and starting fails.
// Use the runner's own screenshots. An app's broadcast extension never runs.
#import <ReplayKit/ReplayKit.h>
#import "ApxSystem_Private.h"

NSErrorDomain const RPRecordingErrorDomain = @"RPRecordingErrorDomain";
NSString *const RPApplicationInfoBundleIdentifierKey = @"RPApplicationInfoBundleIdentifierKey",
                *const RPVideoSampleOrientationKey = @"RPVideoSampleOrientationKey";

static void fail(void (^handler)(NSError *), NSInteger code) {
  if (handler) ApxOnMain(^{ handler([NSError errorWithDomain:RPRecordingErrorDomain code:code userInfo:nil]); });
}
@implementation RPScreenRecorder
+ (RPScreenRecorder *)sharedRecorder {
  static RPScreenRecorder *recorder;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ recorder = [RPScreenRecorder new]; });
  return recorder;
}
- (instancetype)init { return [super init]; }
- (BOOL)isAvailable { return NO; }
- (BOOL)isRecording { return NO; }
- (UIView *)cameraPreviewView { return nil; }
- (void)startRecordingWithHandler:(void (^)(NSError *))handler { fail(handler, RPRecordingErrorFailedToStart); }
- (void)startRecordingWithMicrophoneEnabled:(BOOL)enabled handler:(void (^)(NSError *))handler {
  self.microphoneEnabled = enabled;
  fail(handler, RPRecordingErrorFailedToStart);
}
- (void)stopRecordingWithHandler:(void (^)(RPPreviewViewController *, NSError *))handler {
  fail(handler ? ^(NSError *e) { handler(nil, e); } : nil, RPRecordingErrorAttemptToStopNonRecording);
}
- (void)stopRecordingWithOutputURL:(NSURL *)url completionHandler:(void (^)(NSError *))handler {
  fail(handler, RPRecordingErrorAttemptToStopNonRecording);
}
- (void)startCaptureWithHandler:(void (^)(CMSampleBufferRef, RPSampleBufferType, NSError *))capture completionHandler:(void (^)(NSError *))handler {
  fail(handler, RPRecordingErrorFailedToStart);
}
- (void)stopCaptureWithHandler:(void (^)(NSError *))handler { fail(handler, RPRecordingErrorAttemptToStopNonRecording); }
- (void)discardRecordingWithHandler:(void (^)(void))handler { ApxOnMain(handler); }
- (void)startClipBufferingWithCompletionHandler:(void (^)(NSError *))handler { fail(handler, RPRecordingErrorFailedToStart); }
- (void)stopClipBufferingWithCompletionHandler:(void (^)(NSError *))handler { fail(handler, RPRecordingErrorAttemptToStopNonRecording); }
- (void)exportClipToURL:(NSURL *)url duration:(NSTimeInterval)duration completionHandler:(void (^)(NSError *))handler {
  fail(handler, RPRecordingErrorAttemptToStopNonRecording);
}
@end

@implementation RPPreviewViewController
- (void)viewDidLoad {  // an app gets one only from a recorder that has recorded
  [super viewDidLoad];
  __weak RPPreviewViewController *weak = self;
  ApxPlaceholder(self, @"", @"Cancel", nil, @"There is no recording.", ^{
    RPPreviewViewController *vc = weak;
    id<RPPreviewViewControllerDelegate> d = vc.previewControllerDelegate;
    if ([d respondsToSelector:@selector(previewControllerDidFinish:)]) [d previewControllerDidFinish:vc];
    else ApxDismiss(vc);
  });
}
@end
@implementation RPBroadcastController
- (NSURL *)broadcastURL { return [NSURL URLWithString:@""]; }
- (NSDictionary *)serviceInfo { return nil; }
- (NSString *)broadcastExtensionBundleID { return nil; }
- (BOOL)isBroadcasting { return NO; }
- (BOOL)isPaused { return NO; }
- (void)startBroadcastWithHandler:(void (^)(NSError *))handler { fail(handler, RPRecordingErrorBroadcastSetupFailed); }
- (void)finishBroadcastWithHandler:(void (^)(NSError *))handler { fail(handler, RPRecordingErrorBroadcastInvalidSession); }
- (void)pauseBroadcast {}
- (void)resumeBroadcast {}
@end
@implementation RPBroadcastActivityViewController
+ (void)loadBroadcastActivityViewControllerWithHandler:(void (^)(RPBroadcastActivityViewController *, NSError *))handler {
  [self loadBroadcastActivityViewControllerWithPreferredExtension:nil handler:handler];
}
+ (void)loadBroadcastActivityViewControllerWithPreferredExtension:(NSString *)extension
                                                          handler:(void (^)(RPBroadcastActivityViewController *, NSError *))handler {
  ApxOnMain(^{ handler([RPBroadcastActivityViewController new], nil); });
}
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak RPBroadcastActivityViewController *weak = self;
  ApxPlaceholder(self, @"Broadcast", @"Cancel", nil, @"No app on this phone can broadcast.", ^{
    RPBroadcastActivityViewController *vc = weak;
    NSError *e = [NSError errorWithDomain:RPRecordingErrorDomain code:RPRecordingErrorUserDeclined userInfo:nil];
    if (vc.delegate) [vc.delegate broadcastActivityViewController:vc didFinishWithBroadcastController:nil error:e];
    else ApxDismiss(vc);
  });
}
@end
@implementation RPSystemBroadcastPickerView {
  UIButton *_button;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self _apxSetUp];
  return self;
}
- (void)_apxSetUp {
  _showsMicrophoneButton = YES;
  _button = [UIButton buttonWithType:UIButtonTypeSystem];
  UIImage *ring = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(28, 28)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    UIBezierPath *line = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 2, 24, 24)];
    line.lineWidth = 2;
    [line stroke];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(8, 8, 12, 12)] fill];
  }];
  [_button setImage:[ring imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
  _button.accessibilityLabel = @"Screen Broadcast";
  _button.frame = self.bounds;
  _button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_button addTarget:self action:@selector(_apxPick) forControlEvents:UIControlEventTouchUpInside];
  [self addSubview:_button];
}
- (void)_apxPick {
  ApxSystemAlert(@"Screen Broadcast", @"No app on this phone can broadcast.", @[ @"OK" ], ^(NSInteger index) {});
}
@end

// Bases of an app's broadcast extension. Nobody asks them for anything here.
@implementation RPBroadcastHandler
- (void)updateServiceInfo:(NSDictionary *)info { apx_gap("RPBroadcastHandler: there is no broadcast"); }
- (void)updateBroadcastURL:(NSURL *)url { apx_gap("RPBroadcastHandler: there is no broadcast"); }
@end
@implementation RPBroadcastSampleHandler
- (void)broadcastStartedWithSetupInfo:(NSDictionary *)info {}
- (void)broadcastPaused {}
- (void)broadcastResumed {}
- (void)broadcastFinished {}
- (void)broadcastAnnotatedWithApplicationInfo:(NSDictionary *)info {}
- (void)processSampleBuffer:(CMSampleBufferRef)buffer withType:(RPSampleBufferType)type {}
- (void)finishBroadcastWithError:(NSError *)error { apx_gap("RPBroadcastSampleHandler: there is no broadcast"); }
@end
@implementation RPBroadcastMP4ClipHandler
- (void)processMP4ClipWithURL:(NSURL *)url setupInfo:(NSDictionary *)info finished:(BOOL)finished {}
- (void)finishedProcessingMP4ClipWithUpdatedBroadcastConfiguration:(RPBroadcastConfiguration *)configuration error:(NSError *)error {
  apx_gap("RPBroadcastMP4ClipHandler: there is no broadcast");
}
@end
@implementation RPBroadcastConfiguration
- (instancetype)init {
  if ((self = [super init])) _clipDuration = 5;  // UNDOCUMENTED
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeDouble:_clipDuration forKey:@"clipDuration"];
  [coder encodeObject:_videoCompressionProperties forKey:@"videoCompressionProperties"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    _clipDuration = [coder decodeDoubleForKey:@"clipDuration"];
    NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSString class], [NSNumber class], nil];
    _videoCompressionProperties = [coder decodeObjectOfClasses:classes forKey:@"videoCompressionProperties"];
  }
  return self;
}
@end
