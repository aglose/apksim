#import <AVKit/AVKit.h>
#import <objc/runtime.h>
#include "apx.h"

@implementation AVRoutePickerView {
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
  _button = [UIButton buttonWithType:UIButtonTypeSystem];
  [_button setImage:[UIImage systemImageNamed:@"speaker.wave.2"] forState:UIControlStateNormal];
  _button.accessibilityLabel = @"AirPlay";
  _button.frame = self.bounds;
  _button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_button addTarget:self action:@selector(_apxShow) forControlEvents:UIControlEventTouchUpInside];
  [self addSubview:_button];
}
- (UIColor *)activeTintColor { return _activeTintColor ?: UIColor.systemBlueColor; }
- (void)_apxShow {
  UIViewController *from = self.window.rootViewController;
  while (from.presentedViewController) from = from.presentedViewController;
  if (!from) return;
  id<AVRoutePickerViewDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(routePickerViewWillBeginPresentingRoutes:)]) [d routePickerViewWillBeginPresentingRoutes:self];
  UIAlertController *list = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  void (^end)(UIAlertAction *) = ^(UIAlertAction *action) {
    if ([d respondsToSelector:@selector(routePickerViewDidEndPresentingRoutes:)]) [d routePickerViewDidEndPresentingRoutes:self];
  };
  [list addAction:[UIAlertAction actionWithTitle:UIDevice.currentDevice.name style:UIAlertActionStyleDefault handler:end]];
  [list addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:end]];
  list.popoverPresentationController.sourceView = self;
  [from presentViewController:list animated:YES completion:nil];
}
@end

@implementation AVPictureInPictureVideoCallViewController
@end
@implementation AVPictureInPictureControllerContentSource
- (instancetype)initWithPlayerLayer:(AVPlayerLayer *)layer {
  if ((self = [super init])) _playerLayer = layer;
  return self;
}
- (instancetype)initWithSampleBufferDisplayLayer:(AVSampleBufferDisplayLayer *)layer playbackDelegate:(id<AVPictureInPictureSampleBufferPlaybackDelegate>)delegate {
  if ((self = [super init])) _sampleBufferDisplayLayer = layer, _sampleBufferPlaybackDelegate = delegate;
  return self;
}
- (instancetype)initWithActiveVideoCallSourceView:(UIView *)view contentViewController:(AVPictureInPictureVideoCallViewController *)controller {
  if ((self = [super init])) _activeVideoCallSourceView = view, _activeVideoCallContentViewController = controller;
  return self;
}
@end
@implementation AVPictureInPictureController
- (instancetype)initWithContentSource:(AVPictureInPictureControllerContentSource *)source { return [self initWithPlayerLayer:(id _Nonnull)source.playerLayer]; }
- (void)invalidatePlaybackState {}
+ (BOOL)isPictureInPictureSupported { return NO; }
- (instancetype)initWithPlayerLayer:(AVPlayerLayer *)layer {
  apx_log("AVPictureInPictureController: made on a device that does not support it");
  return nil;
}
- (BOOL)isPictureInPicturePossible { return NO; }
- (BOOL)isPictureInPictureActive { return NO; }
- (BOOL)isPictureInPictureSuspended { return NO; }
- (void)startPictureInPicture { apx_gap("AVPictureInPictureController: startPictureInPicture"); }
- (void)stopPictureInPicture {}
@end

// ---- Speeds ----
@implementation AVPlaybackSpeed
+ (NSArray *)systemDefaultSpeeds {  // UNDOCUMENTED: which ones, and their names
  static NSArray *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray *made = [NSMutableArray array];
    for (NSNumber *n in @[ @0.5, @1, @1.25, @1.5, @2 ]) [made addObject:[[AVPlaybackSpeed alloc] initWithRate:n.floatValue localizedName:[NSString stringWithFormat:@"%@×", n]]];
    all = [made copy];
  });
  return all;
}
- (instancetype)initWithRate:(float)rate localizedName:(NSString *)name {
  if ((self = [super init])) _rate = rate, _localizedName = [name copy];
  return self;
}
- (NSString *)localizedNumericName { return [NSString stringWithFormat:@"%@×", [NSNumberFormatter localizedStringFromNumber:@(_rate) numberStyle:NSNumberFormatterDecimalStyle]]; }
@end
@implementation AVPlayerViewController (ApxSpeeds)
- (NSArray *)speeds { return objc_getAssociatedObject(self, @selector(speeds)) ?: AVPlaybackSpeed.systemDefaultSpeeds; }
- (void)setSpeeds:(NSArray *)speeds { objc_setAssociatedObject(self, @selector(speeds), speeds ?: @[], OBJC_ASSOCIATION_COPY); }
- (AVPlaybackSpeed *)selectedSpeed {
  float rate = self.player.defaultRate;
  for (AVPlaybackSpeed *s in self.speeds) if (self.player && s.rate == rate) return s;
  return nil;
}
- (void)selectSpeed:(AVPlaybackSpeed *)speed {
  AVPlayer *player = self.player;
  if (![self.speeds containsObject:speed]) return;
  player.defaultRate = speed.rate;
  if (player.rate != 0) player.rate = speed.rate;
}
@end

// ---- Buttons ----
@implementation AVCaptureEvent
@end
@implementation AVCaptureEventInteraction
static BOOL gQuiet;
+ (BOOL)defaultCaptureSoundDisabled { return gQuiet; }
+ (void)setDefaultCaptureSoundDisabled:(BOOL)quiet { gQuiet = quiet; }
- (instancetype)initWithEventHandler:(void (^)(AVCaptureEvent *))handler { return [self initWithPrimaryEventHandler:handler secondaryEventHandler:handler]; }
- (instancetype)initWithPrimaryEventHandler:(void (^)(AVCaptureEvent *))first secondaryEventHandler:(void (^)(AVCaptureEvent *))second {
  if ((self = [super init])) _enabled = YES;
  return self;
}
@synthesize view = _view;
- (void)willMoveToView:(UIView *)view {}
- (void)didMoveToView:(UIView *)view { _view = view; }
@end
