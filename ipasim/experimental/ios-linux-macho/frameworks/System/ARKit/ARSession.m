// A session of a device without support: it takes a configuration and says that it cannot run it. And the view that coaches, which an app can still show itself.
#import <ARKit/ARKit.h>
#import "ApxSystem_Private.h"
#import "apx.h"
#import "ARKit_Private.h"

@implementation ARSession {
  NSUUID *_identifier;
  NSHashTable<id<ApxARWatcher>> *_views;
  ARConfiguration *_configuration;
}
- (instancetype)init {
  if ((self = [super init])) _identifier = NSUUID.UUID, _views = [NSHashTable weakObjectsHashTable];
  return self;
}
- (void)_apxAddView:(id<ApxARWatcher>)view { @synchronized(self) { [_views addObject:view]; } }
- (void)_apxRemoveView:(id<ApxARWatcher>)view { @synchronized(self) { [_views removeObject:view]; } }
+ (BOOL)automaticallyNotifiesObserversOfIdentifier { return NO; }
- (NSUUID *)identifier { @synchronized(self) { return _identifier; } }
- (ARConfiguration *)configuration { @synchronized(self) { return _configuration; } }
- (ARFrame *)currentFrame { return nil; }
- (void)runWithConfiguration:(ARConfiguration *)c { [self runWithConfiguration:c options:0]; }
- (void)runWithConfiguration:(ARConfiguration *)c options:(ARSessionRunOptions)options {
  ARConfiguration *copy = [c copy];
  @synchronized(self) { _configuration = copy; }
  apx_log("ARKit: this device has no support, so the session fails, as documented for one");
  __weak ARSession *weak = self;
  dispatch_async(self.delegateQueue ?: dispatch_get_main_queue(), ^{
    ARSession *s = weak;
    if (!s) return;
    [s willChangeValueForKey:@"identifier"];
    @synchronized(s) { s->_identifier = NSUUID.UUID; }
    [s didChangeValueForKey:@"identifier"];
    id<ARSessionDelegate> d = s.delegate;
    NSError *error = ApxARError(copy ? ARErrorCodeUnsupportedConfiguration : ARErrorCodeInvalidConfiguration);
    if ([d respondsToSelector:@selector(session:didFailWithError:)]) [d session:s didFailWithError:error];
    ApxOnMain(^{  // the delegate of a view is told too. UNDOCUMENTED: once, when it is that of the session as well
      NSArray<id<ApxARWatcher>> *views;
      @synchronized(s) { views = s->_views.allObjects; }
      for (id<ApxARWatcher> v in views) {
        id<ARSessionObserver> o = v._apxObserver;
        if (o != (id)d && [o respondsToSelector:@selector(session:didFailWithError:)]) [o session:s didFailWithError:error];
      }
    });
  });
}
- (void)pause {}
// Without a frame nothing holds an anchor.
- (void)addAnchor:(ARAnchor *)a {}
- (void)removeAnchor:(ARAnchor *)a {}
- (void)setWorldOrigin:(simd_float4x4)t {}
- (void)updateWithCollaborationData:(ARCollaborationData *)d {}
- (NSArray<ARRaycastResult *> *)raycast:(ARRaycastQuery *)q { return @[]; }
- (ARTrackedRaycast *)trackedRaycast:(ARRaycastQuery *)q updateHandler:(void (^)(NSArray<ARRaycastResult *> *))handler { return nil; }
// UNDOCUMENTED: which error a session that does not run answers with.
- (void)_apxRefuse:(void (^)(NSError *))done {
  dispatch_async(self.delegateQueue ?: dispatch_get_main_queue(), ^{ done(ApxARError(ARErrorCodeRequestFailed)); });
}
- (void)getCurrentWorldMapWithCompletionHandler:(void (^)(ARWorldMap *, NSError *))done { [self _apxRefuse:^(NSError *e) { done(nil, e); }]; }
- (void)createReferenceObjectWithTransform:(simd_float4x4)t center:(simd_float3)center extent:(simd_float3)extent completionHandler:(void (^)(ARReferenceObject *, NSError *))done {
  [self _apxRefuse:^(NSError *e) { done(nil, e); }];
}
- (void)getGeoLocationForPoint:(simd_float3)at completionHandler:(void (^)(CLLocationCoordinate2D, CLLocationDistance, NSError *))done { [self _apxRefuse:^(NSError *e) { done(kCLLocationCoordinate2DInvalid, 0, e); }]; }
- (void)captureHighResolutionFrameWithCompletion:(void (^)(ARFrame *, NSError *))done { [self _apxRefuse:^(NSError *e) { done(nil, e); }]; }
@end

@implementation ARCoachingOverlayView {
  UILabel *_label;
  BOOL _active;
}
- (instancetype)initWithFrame:(CGRect)f {
  if ((self = [super initWithFrame:f])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) [self _apxSetUp];
  return self;
}
- (void)_apxSetUp {
  _activatesAutomatically = YES;  // which happens while a session starts: here none does
  self.hidden = YES;
  self.backgroundColor = [UIColor colorWithWhite:0 alpha:.4];
  _label = [UILabel new];
  _label.textAlignment = NSTextAlignmentCenter;
  _label.textColor = UIColor.whiteColor;
  _label.numberOfLines = 0;
  [self addSubview:_label];
  self.goal = ARCoachingGoalTracking;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize s = self.bounds.size;
  CGFloat x = MIN(24, s.width / 4), y = MIN(24, s.height / 4);
  _label.frame = CGRectMake(x, y, s.width - 2 * x, s.height - 2 * y);
}
- (void)setGoal:(ARCoachingGoal)goal {  // UNDOCUMENTED: the words
  _goal = goal;
  _label.text = goal == ARCoachingGoalTracking ? @"Move your iPhone to start." : goal == ARCoachingGoalGeoTracking ? @"Point your iPhone at the buildings around you."
                : goal == ARCoachingGoalVerticalPlane ? @"Move your iPhone to find a wall." : @"Move your iPhone to find a surface.";
}
- (BOOL)isActive { return _active; }
- (void)setActive:(BOOL)active animated:(BOOL)animated {
  if (active == _active) return;
  id<ARCoachingOverlayViewDelegate> d = _delegate;
  _active = active;
  if (active) {
    if ([d respondsToSelector:@selector(coachingOverlayViewWillActivate:)]) [d coachingOverlayViewWillActivate:self];
    self.hidden = NO;
    self.alpha = animated ? 0 : 1;
    if (animated) [UIView animateWithDuration:.3 animations:^{ self.alpha = 1; }];
    return;
  }
  void (^gone)(BOOL) = ^(BOOL finished) {
    if (self->_active) return;  // it came back meanwhile
    self.hidden = YES;
    self.alpha = 1;
    if ([d respondsToSelector:@selector(coachingOverlayViewDidDeactivate:)]) [d coachingOverlayViewDidDeactivate:self];
  };
  if (animated) [UIView animateWithDuration:.3 animations:^{ self.alpha = 0; } completion:gone];
  else gone(YES);
}
@end

@implementation ARQuickLookPreviewItem {
  NSURL *_url;
}
- (instancetype)initWithFileAtURL:(NSURL *)url {
  if ((self = [super init])) _url = url, _allowsContentScaling = YES;
  return self;
}
- (NSURL *)previewItemURL { return _url; }
@end
