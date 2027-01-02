// A movie that is trimmed, headphones that tell how the head is held, what only a watch has, and what needs a model or a camera for depth.
#import <AVFoundation/AVFoundation.h>
#import <CoreMotion/CoreMotion.h>
#import <Vision/Vision.h>
#import "more.h"

@interface FilmPage : Page <UINavigationControllerDelegate, UIVideoEditorControllerDelegate>
@end
@implementation FilmPage {
  UILabel *_said;
  NSString *_path;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _said = [self label:@"no film" at:CGRectMake(20, 100, 350, 30)];
  _path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"long.mov"];
  CHECK(![UIVideoEditorController canEditVideoAtPath:@"/nowhere.mov"], "a movie that is not there");
  [self button:@"Trim" at:CGRectMake(20, 140, 100, 40) does:^{
    if (![UIVideoEditorController canEditVideoAtPath:self->_path]) return;
    UIVideoEditorController *e = [UIVideoEditorController new];
    e.videoPath = self->_path, e.videoMaximumDuration = 2, e.videoQuality = UIImagePickerControllerQualityTypeMedium, e.delegate = self;
    [self presentViewController:e animated:YES completion:nil];
  }];
  [self write];
}
- (void)write {  // three seconds with ten frames each
  [NSFileManager.defaultManager removeItemAtPath:_path error:NULL];
  AVAssetWriter *w = [[AVAssetWriter alloc] initWithURL:[NSURL fileURLWithPath:_path] fileType:AVFileTypeQuickTimeMovie error:NULL];
  AVAssetWriterInput *v = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{AVVideoCodecKey : AVVideoCodecTypeH264, AVVideoWidthKey : @160, AVVideoHeightKey : @96}];
  AVAssetWriterInputPixelBufferAdaptor *a = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:v
      sourcePixelBufferAttributes:@{(__bridge id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA)}];
  [w addInput:v];
  [w startWriting];
  [w startSessionAtSourceTime:kCMTimeZero];
  __block int n = 0;
  [v requestMediaDataWhenReadyOnQueue:dispatch_queue_create("film", NULL) usingBlock:^{
    while (v.readyForMoreMediaData && n < 30) {
      CVPixelBufferRef b = NULL;
      CVPixelBufferCreate(NULL, 160, 96, kCVPixelFormatType_32BGRA, NULL, &b);
      CVPixelBufferLockBaseAddress(b, 0);
      memset(CVPixelBufferGetBaseAddress(b), n * 8, CVPixelBufferGetBytesPerRow(b) * 96);
      CVPixelBufferUnlockBaseAddress(b, 0);
      [a appendPixelBuffer:b withPresentationTime:CMTimeMake(n++, 10)];
      CVPixelBufferRelease(b);
    }
    if (n < 30) return;
    n = 31;
    [v markAsFinished];
    [w endSessionAtSourceTime:CMTimeMake(30, 10)];
    [w finishWritingWithCompletionHandler:^{
      dispatch_async(dispatch_get_main_queue(), ^{
        CHECK([UIVideoEditorController canEditVideoAtPath:self->_path], "a movie that can be trimmed: %@", w.error);
        self->_said.text = @"film there";
        NSLog(@"done Film");
      });
    }];
  }];
}
- (void)videoEditorController:(UIVideoEditorController *)editor didSaveEditedVideoToPath:(NSString *)path {
  AVURLAsset *piece = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
  _said.text = [NSString stringWithFormat:@"saved %.1f s", CMTimeGetSeconds(piece.duration)];
  [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
  [self dismissViewControllerAnimated:NO completion:nil];
}
- (void)videoEditorController:(UIVideoEditorController *)editor didFailWithError:(NSError *)error {
  _said.text = @"failed";
  NSLog(@"FAIL to trim: %@", error);
  [self dismissViewControllerAnimated:NO completion:nil];
}
- (void)videoEditorControllerDidCancel:(UIVideoEditorController *)editor {
  _said.text = @"cancelled";
  [self dismissViewControllerAnimated:NO completion:nil];
}
@end

@interface MotionPage : Page <CMHeadphoneMotionManagerDelegate, CMWaterSubmersionManagerDelegate>
@end
@implementation MotionPage {
  CMHeadphoneMotionManager *_head;
  CMHeadphoneActivityManager *_worn;
  CMHeadphoneMotionManager *_brief;  // these two are stopped as soon as they were started
  CMHeadphoneActivityManager *_briefly;
  CMPedometer *_steps;  // and so are these
  CMMotionActivityManager *_moves;
  CMAltimeter *_height;
  int _late, _values;
  CMWaterSubmersionManager *_water;
  UILabel *_link, *_turned, *_walks;
  BOOL _ended;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _link = [self label:@"no link" at:CGRectMake(20, 100, 350, 30)];
  _turned = [self label:@"no turn" at:CGRectMake(20, 140, 350, 30)];
  _walks = [self label:@"no walk" at:CGRectMake(20, 180, 350, 30)];
  CHECK(!CMBatchedSensorManager.accelerometerSupported && !CMBatchedSensorManager.deviceMotionSupported && ![CMBatchedSensorManager new].accelerometerBatch, "batches");
  CHECK(!CMFallDetectionManager.available && !CMMovementDisorderManager.isAvailable && !CMMovementDisorderManager.version && !CMWaterSubmersionManager.waterSubmersionAvailable, "what a watch has");
  _water = [CMWaterSubmersionManager new];
  CHECK(!_water.maximumDepth, "no depth");
  _water.delegate = self;
}
- (void)manager:(CMWaterSubmersionManager *)m didUpdateEvent:(CMWaterSubmersionEvent *)e {}
- (void)manager:(CMWaterSubmersionManager *)m didUpdateMeasurement:(CMWaterSubmersionMeasurement *)e {}
- (void)manager:(CMWaterSubmersionManager *)m didUpdateTemperature:(CMWaterTemperature *)e {}
- (void)manager:(CMWaterSubmersionManager *)m errorOccurred:(NSError *)error {
  CHECK(error.code == CMErrorNotAvailable, "water");
  [[CMBatchedSensorManager new] startAccelerometerUpdatesWithHandler:^(NSArray *data, NSError *e) {
    CHECK(!data && e.code == CMErrorNotAvailable, "a batch");
    [[CMMovementDisorderManager new] queryTremorFromDate:NSDate.distantPast toDate:NSDate.date withHandler:^(NSArray *all, NSError *none) {
      CHECK(!all && none.code == CMErrorNotAvailable, "tremor");
      dispatch_async(dispatch_get_main_queue(), ^{ [self listen]; });
    }];
  }];
}
- (void)listen {
  _head = [CMHeadphoneMotionManager new], _worn = [CMHeadphoneActivityManager new];
  _head.delegate = self;
  if (!_worn.statusAvailable) {
    CHECK(!_head.deviceMotionAvailable && !_worn.activityAvailable, "nothing of headphones");
    NSLog(@"done Motion");
    return;
  }
  __weak MotionPage *weak = self;
  // Stopped before the answer about the permission is there. The others below are started later, so their values come after that answer.
  void (^late)(void) = ^{ MotionPage *p = weak; if (p) p->_late++; };
  _brief = [CMHeadphoneMotionManager new], _briefly = [CMHeadphoneActivityManager new];
  [_brief startDeviceMotionUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMDeviceMotion *m, NSError *e) { late(); }], [_brief stopDeviceMotionUpdates];
  [_briefly startStatusUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMHeadphoneActivityStatus s, NSError *e) { late(); }], [_briefly stopStatusUpdates];
  [_briefly startActivityUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMMotionActivity *a, NSError *e) { late(); }], [_briefly stopActivityUpdates];
  _steps = [CMPedometer new], _moves = [CMMotionActivityManager new], _height = [CMAltimeter new];
  [_steps startPedometerUpdatesFromDate:NSDate.distantPast withHandler:^(CMPedometerData *d, NSError *e) { dispatch_async(dispatch_get_main_queue(), late); }], [_steps stopPedometerUpdates];
  [_moves startActivityUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMMotionActivity *a) { late(); }], [_moves stopActivityUpdates];
  [_height startRelativeAltitudeUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMAltitudeData *d, NSError *e) { late(); }], [_height stopRelativeAltitudeUpdates];
  [_height startAbsoluteAltitudeUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMAbsoluteAltitudeData *d, NSError *e) { late(); }], [_height stopAbsoluteAltitudeUpdates];
  [_head startConnectionStatusUpdates];
  CHECK(_head.connectionStatusActive, "listens");
  [_worn startStatusUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMHeadphoneActivityStatus s, NSError *e) {
    NSLog(@"headphones %@", e ? @"refused" : s == CMHeadphoneActivityStatusConnected ? @"connected" : @"disconnected");
  }];
  [_worn startActivityUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMMotionActivity *a, NSError *e) {
    MotionPage *p = weak;
    if (p) p->_walks.text = e ? @"not allowed" : a.walking ? @"walking" : @"not walking";
  }];
  [_head startDeviceMotionUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMDeviceMotion *m, NSError *e) {
    MotionPage *p = weak;
    if (!p || p->_ended) return;
    if (++p->_values == 3)
      CHECK(!p->_late && !p->_brief.deviceMotionActive && !p->_briefly.statusActive && !p->_briefly.activityActive, "what was stopped at once does not begin: %d calls, %d %d %d", p->_late, p->_brief.deviceMotionActive, p->_briefly.statusActive, p->_briefly.activityActive);
    p->_turned.text = e ? @"not allowed" : [NSString stringWithFormat:@"roll %.0f", m.attitude.roll * 180 / M_PI];
  }];
  NSLog(@"done Motion");
}
- (void)headphoneMotionManagerDidConnect:(CMHeadphoneMotionManager *)m { _link.text = @"linked"; }
- (void)headphoneMotionManagerDidDisconnect:(CMHeadphoneMotionManager *)m { _link.text = @"link lost"; }
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  _ended = YES;
  [_head stopDeviceMotionUpdates];
  [_head stopConnectionStatusUpdates];
  [_worn stopStatusUpdates];
  [_worn stopActivityUpdates];
}
@end

@interface SightPage : Page
@end
@implementation SightPage
- (void)viewDidLoad {
  [super viewDidLoad];
  simd_float4x4 m = {{{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0.5, 1.5, -2, 1}}};
  VNPoint3D *p = [[VNPoint3D alloc] initWithPosition:m];
  VNPoint3D *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:[VNPoint3D class] fromData:[NSKeyedArchiver archivedDataWithRootObject:p requiringSecureCoding:YES error:NULL] error:NULL];
  CHECK(kept.position.columns[3].y == 1.5f && kept.position.columns[0].x == 1 && [kept isEqual:p], "a point in space");
  UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(60, 60)];
  UIImage *image = [r imageWithActions:^(UIGraphicsImageRendererContext *c) { [c fillRect:CGRectMake(10, 10, 20, 30)]; }];
  __block int told = 0;
  VNDetectHumanBodyPose3DRequest *pose = [[VNDetectHumanBodyPose3DRequest alloc] initWithCompletionHandler:^(VNRequest *q, NSError *e) { told += e != nil; }];
  NSError *e = nil;
  BOOL done = [[[VNImageRequestHandler alloc] initWithCGImage:image.CGImage options:@{}] performRequests:@[ pose ] error:&e];
  CHECK(!done && [e.domain isEqual:VNErrorDomain] && !pose.results.count && told == 1, "a pose in space is not found, and that is said: %@ %d", e, told);
  e = nil;
  MLModel *model = (MLModel *)[NSObject new];
  CHECK(![VNCoreMLModel modelForMLModel:model error:&e] && e.code == VNErrorInvalidModel, "no model");
  CHECK([VNHumanBodyPose3DObservationJointNameTopHead length] && ![VNHumanBodyPose3DObservationJointNameTopHead isEqual:VNHumanBodyPose3DObservationJointNameRoot], "names of joints");
  NSLog(@"done Sight");
}
@end
