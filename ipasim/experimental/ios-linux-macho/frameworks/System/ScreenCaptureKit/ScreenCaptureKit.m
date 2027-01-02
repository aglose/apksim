// ScreenCaptureKit, as on a phone whose owner does not let the app record the screen. The screen of an app can be recorded from outside (README).
#import <ScreenCaptureKit/ScreenCaptureKit.h>

// UNDOCUMENTED: the text of these constants.
NSErrorDomain const SCStreamErrorDomain = @"SCStreamErrorDomain";
#define INFO(name) SCStreamFrameInfo const SCStreamFrameInfo##name = @"SCStreamFrameInfo" #name
INFO(Status); INFO(DisplayTime); INFO(ScaleFactor); INFO(ContentScale); INFO(ContentRect); INFO(BoundingRect); INFO(ScreenRect); INFO(DirtyRects); INFO(PresenterOverlayContentRect); INFO(VideoOrientation);

static NSError *failure(SCStreamErrorCode code, NSString *text) { return [NSError errorWithDomain:SCStreamErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: text}]; }
static NSError *declined(void) { return failure(SCStreamErrorUserDeclined, @"The user declined to let the app record the screen."); }
static void tell(void (^done)(NSError *), NSError *error) { if (done) dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ done(error); }); }

@implementation SCStreamConfiguration
- (instancetype)init {
  if ((self = [super init])) {
    _width = 1920, _height = 1080, _pixelFormat = 'BGRA', _queueDepth = 3, _sampleRate = 48000, _channelCount = 2, _showsCursor = _preservesAspectRatio = YES;
    _minimumFrameInterval = CMTimeMake(1, 60);
  }
  return self;
}
@end
@implementation SCContentFilter
@end
@implementation SCStream { NSMutableArray *_outputs; }
- (instancetype)initWithFilter:(SCContentFilter *)f configuration:(SCStreamConfiguration *)c delegate:(id<SCStreamDelegate>)d {
  if ((self = [super init])) _outputs = [NSMutableArray new];
  return self;
}
- (CMClockRef)synchronizationClock { return NULL; }
- (BOOL)isCapturing { return NO; }
- (BOOL)addStreamOutput:(id<SCStreamOutput>)o type:(SCStreamOutputType)t sampleHandlerQueue:(dispatch_queue_t)q error:(NSError **)error {
  if (o && t >= SCStreamOutputTypeScreen && t <= SCStreamOutputTypeMicrophone) { [_outputs addObject:@[o, @(t)]]; return YES; }
  if (error) *error = failure(SCStreamErrorInvalidParameter, @"There is no such output.");
  return NO;
}
- (BOOL)removeStreamOutput:(id<SCStreamOutput>)o type:(SCStreamOutputType)t error:(NSError **)error {
  for (NSArray *a in _outputs) if (a[0] == o && [a[1] integerValue] == t) { [_outputs removeObjectIdenticalTo:a]; return YES; }
  if (error) *error = failure(SCStreamErrorInvalidParameter, @"The stream does not have this output.");
  return NO;
}
- (void)updateContentFilter:(SCContentFilter *)f completionHandler:(void (^)(NSError *))done { tell(done, failure(SCStreamErrorAttemptToUpdateFilterState, @"The stream is not capturing.")); }
- (void)updateConfiguration:(SCStreamConfiguration *)c completionHandler:(void (^)(NSError *))done { tell(done, failure(SCStreamErrorAttemptToConfigState, @"The stream is not capturing.")); }
- (void)startCaptureWithCompletionHandler:(void (^)(NSError *))done { tell(done, declined()); }
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *))done { tell(done, failure(SCStreamErrorAttemptToStopStreamState, @"The stream is not capturing.")); }
@end

@implementation SCContentSharingPicker { NSMutableArray<id<SCContentSharingPickerObserver>> *_observers; }
+ (SCContentSharingPicker *)sharedPicker {
  static SCContentSharingPicker *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [self new]; });
  return one;
}
- (instancetype)init { if ((self = [super init])) _observers = [NSMutableArray new]; return self; }
- (BOOL)isAvailable { return NO; }
- (void)addObserver:(id<SCContentSharingPickerObserver>)o { @synchronized (self) { if (o && ![_observers containsObject:o]) [_observers addObject:o]; } }
- (void)removeObserver:(id<SCContentSharingPickerObserver>)o { @synchronized (self) { if (o) [_observers removeObject:o]; } }
- (void)present {
  dispatch_async(dispatch_get_main_queue(), ^{
    NSArray *all;
    @synchronized (self) { all = [self->_observers copy]; }
    for (id<SCContentSharingPickerObserver> o in all) [o contentSharingPickerStartDidFailWithError:declined()];
  });
}
- (void)presentPickerUsingContentStyle:(SCShareableContentStyle)style { [self present]; }
- (void)presentPickerForStream:(SCStream *)stream { [self present]; }
- (void)presentPickerForStream:(SCStream *)stream usingContentStyle:(SCShareableContentStyle)style { [self present]; }
- (void)presentPickerForCurrentApplication { [self present]; }
@end
