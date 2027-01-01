// The view that a scene is seen in, and the camera that a finger moves.
#import "SceneKit_Private.h"
#import "SCNSceneRenderer.h"

@interface ApxSCNDriver : NSObject {  // a display link keeps its target
 @package
  __weak SCNView *_view;
}
@end
@interface SCNView ()
- (void)_apxFrame:(CADisplayLink *)link;
- (void)_apxWake;
@end
@implementation ApxSCNDriver
- (void)frame:(CADisplayLink *)link {
  SCNView *v = _view;
  if (v) [v _apxFrame:link];
  else [link invalidate];
}
@end

@interface ApxSCNControl : NSObject <SCNCameraControlConfiguration>
@end
@implementation ApxSCNControl
@synthesize allowsTranslation = _allowsTranslation, autoSwitchToFreeCamera = _autoSwitchToFreeCamera, flyModeVelocity = _flyModeVelocity, panSensitivity = _panSensitivity, rotationSensitivity = _rotationSensitivity,
            truckSensitivity = _truckSensitivity;
- (instancetype)init {
  if ((self = [super init])) _allowsTranslation = YES, _flyModeVelocity = _panSensitivity = _rotationSensitivity = _truckSensitivity = 1;
  return self;
}
@end

@interface SCNCameraController ()
- (void)_apxStep:(double)dt;
- (void)_apxDrag:(CGPoint)by size:(CGSize)size mode:(SCNInteractionMode)mode;
@end

@implementation SCNView {
  ApxSCNRender *_r;
  id<MTLDevice> _device;
  id<MTLCommandQueue> _queue;
  MTLRenderPassDescriptor *_pass;
  CADisplayLink *_link;
  double _time, _before, _cost, _full;  // of the last frame; when it was; how long pictures of all pixels take, with one sample for each and with all that the app wants
  unsigned _change;
  int _still, _frames, _fps;
  double _second;
  BOOL _coarse, _dirty;
  ApxSCNControl *_control;
  SCNCameraController *_controller;
  NSMutableArray<UIGestureRecognizer *> *_gestures;
  UILabel *_label;
  SCNNode *_free;  // the camera that fingers move
}
@synthesize drawableResizesAsynchronously = _drawableResizesAsynchronously;
APX_SCENE_RENDERER
- (instancetype)initWithFrame:(CGRect)frame { return [self initWithFrame:frame options:nil]; }
- (instancetype)initWithFrame:(CGRect)frame options:(NSDictionary<NSString *, id> *)options {
  [self _apxMakeRender];
  if ((self = [super initWithFrame:frame])) {
    [self _apxBegin];
    if ([options[SCNPreferredDeviceKey] conformsToProtocol:@protocol(MTLDevice)]) _device = options[SCNPreferredDeviceKey];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  [self _apxMakeRender];
  if ((self = [super initWithCoder:coder])) [self _apxBegin];
  return self;
}
// Before UIView begins: that sets the frame and what an archive says, and a subclass can ask for the scene meanwhile.
- (void)_apxMakeRender { _r = [ApxSCNRender new], _r->_owner = self, _r->_clamps = YES, _preferredFramesPerSecond = 60, _dirty = YES; }
- (void)_apxBegin {
  self.layer.contentsGravity = kCAGravityResize;
  if (!super.backgroundColor) super.backgroundColor = UIColor.whiteColor;  // UNDOCUMENTED
  _r->_background = super.backgroundColor;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxWake) name:@"ApxSCNChanged" object:nil];
}
- (void)dealloc {
  [_link invalidate];
  [NSNotificationCenter.defaultCenter removeObserver:self];
}
- (CGSize)_apxSize { return self.bounds.size; }
- (void)setBackgroundColor:(UIColor *)c { [super setBackgroundColor:c], _r->_background = c, _dirty = YES, [self _apxWake]; }
- (void)setPreferredFramesPerSecond:(NSInteger)n { _preferredFramesPerSecond = n, _link.preferredFramesPerSecond = n; }
- (void)setRendersContinuously:(BOOL)on { _rendersContinuously = on, [self _apxWake]; }
- (void)setAntialiasingMode:(SCNAntialiasingMode)m { _antialiasingMode = m, _dirty = YES, [self _apxWake]; }
- (void)pause:(id)sender { self.scene.paused = YES; }
- (void)play:(id)sender { self.scene.paused = NO, self.playing = YES; }
- (void)stop:(id)sender { self.scene.paused = YES, self.playing = NO, self.sceneTime = [[self.scene attributeForKey:SCNSceneStartTimeAttributeKey] doubleValue]; }
- (double)currentTime { return _time; }
- (void)setCurrentTime:(double)t { _time = t; }

// ---- Frames ----
- (void)didMoveToWindow { [super didMoveToWindow], _dirty = YES, [self _apxWake]; }
- (void)layoutSubviews { [super layoutSubviews], _dirty = YES, [self _apxWake]; }
- (void)setHidden:(BOOL)on { [super setHidden:on], _dirty = YES, [self _apxWake]; }
- (void)_apxWake {
  if (!self.window) {
    [_link invalidate], _link = nil;
    return;
  }
  _still = 0;
  if (_link) { _link.paused = NO; return; }
  ApxSCNDriver *driver = [ApxSCNDriver new];
  driver->_view = self;
  _link = [CADisplayLink displayLinkWithTarget:driver selector:@selector(frame:)];
  _link.preferredFramesPerSecond = _preferredFramesPerSecond;
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)_apxFrame:(CADisplayLink *)link {
  double now = link.timestamp;
  if (self.hidden || !(self.bounds.size.width > 0) || !(self.bounds.size.height > 0)) { link.paused = YES; return; }
  if (!_r->_scene && !_dirty && _change == ApxSCNChanges) { link.paused = YES; return; }  // one that is taken away leaves the background
  double dt = _before ? MIN(0.1, now - _before) : 0;
  _before = _time = now;
  BOOL inertia = _controller.inertiaRunning;
  if (inertia) [_controller _apxStep:dt];
  BOOL moves = [_r step:now];
  if (_r->_overlay) {
    id overlay = _r->_overlay;
    if ([overlay respondsToSelector:@selector(_apxStep:at:)]) [overlay _apxStep:dt at:now];
    moves = YES;
  }
  BOOL changed = _change != ApxSCNChanges;
  _change = ApxSCNChanges;
  if (moves || changed || inertia || _dirty || _rendersContinuously) {
    _still = 0, _dirty = NO;
    [self _apxPaint:moves || inertia || _rendersContinuously];
  } else if (_coarse && _still >= 2) [self _apxPaint:NO];  // at rest it is sharp
  else if (++_still > 10) link.paused = YES, _before = 0;
}
- (void)_apxPaint:(BOOL)moving {
  // While something moves the picture has as many pixels as can be made in time.
  double const enough = 0.022;
  double scale = self.contentScaleFactor, part = 1;
  int most = ApxSCNSamples(_antialiasingMode), samples = moving && _full > enough ? 1 : most;
  if (samples == 1 && moving && _cost > 0) part = MIN(1, MAX(0.34, sqrt(enough / _cost)));
  if (part > 0.9) part = 1;
  _coarse = part < 1 || samples < most;
  double start = CACurrentMediaTime();
  CGImageRef i = [_r picture:self.bounds.size scale:scale * part samples:samples at:_time];
  _coarse |= _r->_smeared;
  double took = (CACurrentMediaTime() - start) / (part * part);
  double *cost = samples == 1 ? &_cost : &_full, before = *cost;
  *cost = before > 0 ? before * 0.8 + took * 0.2 : took;
  if (samples < most && before > 0) _full *= _cost / before;  // a scene that became lighter gets its samples back
  if (!i) return;
  [CATransaction begin], [CATransaction setDisableActions:YES];
  self.layer.contents = (__bridge id)i;
  [CATransaction commit];
  CGImageRelease(i);
  _frames++;
  if (_time - _second >= 1) _fps = (int)lround(_frames / MAX(1e-3, _time - _second)), _frames = 0, _second = _time;
  if (_showsStatistics && !_label) {
    _label = [UILabel new];
    _label.font = [UIFont systemFontOfSize:11], _label.textColor = UIColor.whiteColor, _label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
    [self addSubview:_label];
  }
  _label.hidden = !_showsStatistics;
  if (_showsStatistics) {
    _label.text = [NSString stringWithFormat:@" %d fps  %d objects  %d triangles ", _fps, _r->_items, _r->_triangles];
    CGSize s = [_label sizeThatFits:self.bounds.size];
    CGRect at = CGRectMake(0, self.bounds.size.height - s.height, s.width, s.height);
    if (!CGRectEqualToRect(at, _label.frame)) _label.frame = at;
  }
}
- (UIImage *)snapshot {
  if (_r->_scene && !_time) _time = CACurrentMediaTime(), [_r step:_time];
  double scale = self.contentScaleFactor;
  CGImageRef i = [_r picture:self.bounds.size scale:scale samples:ApxSCNSamples(_antialiasingMode) at:_time];
  UIImage *image = i ? [UIImage imageWithCGImage:i scale:scale orientation:UIImageOrientationUp] : nil;
  CGImageRelease(i);
  return image;
}

// ---- Fingers ----
- (id<SCNCameraControlConfiguration>)cameraControlConfiguration { return _control = _control ?: [ApxSCNControl new]; }
- (SCNCameraController *)defaultCameraController { return _controller = _controller ?: [SCNCameraController new]; }
- (void)setAllowsCameraControl:(BOOL)on {
  if (on == _allowsCameraControl) return;
  _allowsCameraControl = on;
  for (UIGestureRecognizer *g in _gestures) [self removeGestureRecognizer:g];
  _gestures = nil;
  if (!on) return;
  _gestures = [NSMutableArray new];
  for (int fingers = 1; fingers <= 3; fingers++) {
    UIPanGestureRecognizer *p = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPan:)];
    p.minimumNumberOfTouches = p.maximumNumberOfTouches = fingers;
    [_gestures addObject:p];
  }
  [_gestures addObject:[[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPinch:)]];
  [_gestures addObject:[[UIRotationGestureRecognizer alloc] initWithTarget:self action:@selector(_apxTurn:)]];
  UITapGestureRecognizer *t = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxNext:)];
  t.numberOfTapsRequired = 2;
  [_gestures addObject:t];
  for (UIGestureRecognizer *g in _gestures) [self addGestureRecognizer:g];
}
- (SCNCameraController *)_apxHand {  // the camera that is moved is one of its own, not one of the app's
  SCNCameraController *c = self.defaultCameraController;
  if (!_r->_scene) return c;
  if (!_free || _r->_pointOfView != _free) {
    SCNNode *eye = _r.eye;
    _free = [SCNNode node];
    _free.camera = eye.camera ? [eye.camera copy] : [SCNCamera camera];
    ApxPlace p = ApxSCNParts(eye._apxWorldNow);
    _free.simdPosition = p.position, _free.simdOrientation = p.turn;
    self.pointOfView = _free;
    ApxBox b = ApxSCNBoxOf(_r->_scene.rootNode);
    if (c.automaticTarget && apx_has_box(b)) c.target = V3To((b.low + b.high) / 2);
  }
  c.pointOfView = _free;
  return c;
}
- (void)_apxPan:(UIPanGestureRecognizer *)g {
  if (!_r->_scene) return;
  SCNCameraController *c = [self _apxHand];
  CGPoint by = [g translationInView:self], at = [g locationInView:self];
  CGSize size = self.bounds.size;
  id<SCNCameraControlConfiguration> k = self.cameraControlConfiguration;
  [g setTranslation:CGPointZero inView:self];
  NSUInteger fingers = g.maximumNumberOfTouches;
  if (g.state == UIGestureRecognizerStateBegan) [c stopInertia];
  if (fingers == 1) {
    [c _apxDrag:CGPointMake(by.x * k.rotationSensitivity, by.y * k.rotationSensitivity) size:size mode:c.interactionMode];
    if (g.state == UIGestureRecognizerStateEnded) [c endInteraction:at withViewport:size velocity:[g velocityInView:self]];
  } else if (fingers == 2 && k.allowsTranslation) [c _apxDrag:CGPointMake(by.x * k.panSensitivity, by.y * k.panSensitivity) size:size mode:SCNInteractionModePan];
  else if (fingers == 3 && k.allowsTranslation) [c dollyToTarget:-by.y * k.truckSensitivity / MAX(1, size.height)];
}
- (void)_apxPinch:(UIPinchGestureRecognizer *)g {
  if (!_r->_scene || !(g.scale > 0)) return;
  SCNCamera *c = [self _apxHand].pointOfView.camera;
  if (c.usesOrthographicProjection) c.orthographicScale /= g.scale;
  else c.fieldOfView = MIN(150, MAX(1, c.fieldOfView / g.scale));
  g.scale = 1;
}
- (void)_apxTurn:(UIRotationGestureRecognizer *)g {
  if (!_r->_scene) return;
  [[self _apxHand] rollBy:g.rotation * 180 / M_PI aroundScreenPoint:[g locationInView:self] viewport:self.bounds.size];
  g.rotation = 0;
}
- (void)_apxNext:(UITapGestureRecognizer *)g {
  NSMutableArray<SCNNode *> *all = [NSMutableArray new];
  [_r->_scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n, BOOL *stop) { if (n.camera) [all addObject:n]; }];
  if (!all.count) return;
  NSUInteger i = [all indexOfObjectIdenticalTo:self.pointOfView];
  self.pointOfView = all[i == NSNotFound ? 0 : (i + 1) % all.count];
}
@end

// The angles are degrees, the distances those of the scene; what is said for the screen is parts of its size.
@implementation SCNCameraController {
  CGPoint _from, _speed;
  BOOL _runs;
}
- (instancetype)init {
  if ((self = [super init])) _inertiaFriction = 0.05, _interactionMode = SCNInteractionModeOrbitTurntable, _worldUp = SCNNode.localUp, _automaticTarget = YES, _inertiaEnabled = YES;  // UNDOCUMENTED
  return self;
}
- (BOOL)isInertiaRunning { return _runs; }
- (void)_apxTurn:(simd_quatf)q {  // the camera, about the target
  [_pointOfView simdRotateBy:q aroundTarget:V3From(_target)];
}
- (void)rotateByX:(float)dx Y:(float)dy {
  SCNNode *n = _pointOfView;
  if (!n) return;
  V3 up = apx_unit(V3From(_worldUp), (V3){0, 1, 0}), right = n.simdWorldRight;
  float x = dx * M_PI / 180, y = dy * M_PI / 180;
  if (_interactionMode == SCNInteractionModeFly) {
    simd_quatf q = simd_mul(simd_quaternion(-x, up), simd_quaternion(-y, right));
    n.simdWorldOrientation = simd_mul(q, n.simdWorldOrientation);
    return;
  }
  if (_interactionMode == SCNInteractionModeOrbitArcball || _interactionMode == SCNInteractionModeOrbitCenteredArcball) up = n.simdWorldUp;
  else {  // not over the poles, and within the limits of the app
    V3 back = n.simdWorldPosition - V3From(_target);
    float high = asinf(MIN(1, MAX(-1, simd_dot(apx_unit(back, -n.simdWorldFront), up)))), low = -89.5 * M_PI / 180, top = -low;
    if (_minimumVerticalAngle != 0 || _maximumVerticalAngle != 0) low = MAX(low, _minimumVerticalAngle * M_PI / 180), top = MIN(top, _maximumVerticalAngle * M_PI / 180);
    y = MIN(MAX(high, top), MAX(MIN(high, low), high + y)) - high;
    if (_minimumHorizontalAngle != 0 || _maximumHorizontalAngle != 0) {
      V3 side = apx_unit(simd_cross(up, (V3){0, 0, 1}), (V3){1, 0, 0}), ahead = simd_cross(side, up);
      float now = atan2f(simd_dot(back, side), simd_dot(back, ahead)), least = _minimumHorizontalAngle * M_PI / 180, most = _maximumHorizontalAngle * M_PI / 180;
      x = now - MIN(MAX(now, most), MAX(MIN(now, least), now - x));
    }
  }
  [self _apxTurn:simd_mul(simd_quaternion(-x, up), simd_quaternion(-y, right))];
}
- (void)_apxDrag:(CGPoint)by size:(CGSize)size mode:(SCNInteractionMode)mode {
  double wide = MAX(1, MIN(size.width, size.height));
  if (mode == SCNInteractionModePan || mode == SCNInteractionModeTruck) {
    float away = simd_length(_pointOfView.simdWorldPosition - V3From(_target)), half = tan(MIN(170, MAX(1, _pointOfView.camera.fieldOfView)) * M_PI / 360);
    if (_pointOfView.camera.usesOrthographicProjection) away = _pointOfView.camera.orthographicScale / half;
    float unit = 2 * MAX(away, 1e-3) * half / MAX(1, size.height);
    if (mode == SCNInteractionModePan) [self translateInCameraSpaceByX:-by.x * unit Y:by.y * unit Z:0];
    else [self translateInCameraSpaceByX:-by.x * unit Y:0 Z:-by.y * unit];
  } else [self rotateByX:by.x / wide * 180 Y:by.y / wide * 180];
}
- (void)rollAroundTarget:(float)d {
  SCNNode *n = _pointOfView;
  V3 axis = apx_unit(n.simdWorldPosition - V3From(_target), -n.simdWorldFront);
  [self _apxTurn:simd_quaternion((float)(d * M_PI / 180), axis)];
}
- (void)rollBy:(float)d aroundScreenPoint:(CGPoint)p viewport:(CGSize)size {
  SCNNode *n = _pointOfView;
  n.simdWorldOrientation = simd_mul(simd_quaternion((float)(d * M_PI / 180), -n.simdWorldFront), n.simdWorldOrientation);
}
- (void)clearRoll {
  SCNNode *n = _pointOfView;
  if (n) n.simdWorldOrientation = ApxSCNLook(n.simdWorldFront, V3From(_worldUp), (V3){0, 0, -1});
}
- (void)dollyToTarget:(float)d {  // a part of the way there
  SCNNode *n = _pointOfView;
  V3 to = V3From(_target) - n.simdWorldPosition;
  n.simdWorldPosition = n.simdWorldPosition + to * MIN(0.99f, d);
}
- (void)dollyBy:(float)d onScreenPoint:(CGPoint)p viewport:(CGSize)size {
  SCNNode *n = _pointOfView;
  if (!n || !(size.width > 0) || !(size.height > 0)) return;
  float half = tan(MIN(170, MAX(1, n.camera.fieldOfView)) * M_PI / 360), x = (2 * p.x / size.width - 1) * half * size.width / size.height, y = (1 - 2 * p.y / size.height) * half;
  n.simdWorldPosition = n.simdWorldPosition + apx_unit(n.simdWorldFront + n.simdWorldRight * x + n.simdWorldUp * y, n.simdWorldFront) * d;
}
- (void)translateInCameraSpaceByX:(float)x Y:(float)y Z:(float)z {
  SCNNode *n = _pointOfView;
  if (!n) return;
  V3 by = n.simdWorldRight * x + n.simdWorldUp * y - n.simdWorldFront * z;
  n.simdWorldPosition = n.simdWorldPosition + by;
  if (_interactionMode != SCNInteractionModeFly) _target = V3To(V3From(_target) + by);
}
- (void)frameNodes:(NSArray<SCNNode *> *)nodes {
  ApxBox b = ApxNoBox;
  for (SCNNode *n in nodes) b = apx_join(b, ApxSCNBoxOf(n));
  if (!apx_has_box(b) || !_pointOfView) return;
  _target = V3To((b.low + b.high) / 2);
  [[ApxSCNRender new] look:_pointOfView at:b];
}
- (void)beginInteraction:(CGPoint)p withViewport:(CGSize)size { [self stopInertia], _from = p; }
- (void)continueInteraction:(CGPoint)p withViewport:(CGSize)size sensitivity:(CGFloat)s {
  [self _apxDrag:CGPointMake((p.x - _from.x) * s, (p.y - _from.y) * s) size:size mode:_interactionMode];
  _from = p;
}
- (void)endInteraction:(CGPoint)p withViewport:(CGSize)size velocity:(CGPoint)v {
  double wide = MAX(1, MIN(size.width, size.height));
  if (!_inertiaEnabled || _interactionMode == SCNInteractionModePan || _interactionMode == SCNInteractionModeTruck || hypot(v.x, v.y) < 30) return;
  _speed = CGPointMake(v.x / wide * 180, v.y / wide * 180), _runs = YES;
  id<SCNCameraControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(cameraInertiaWillStartForController:)]) [d cameraInertiaWillStartForController:self];
  ApxSCNChanged();
}
- (void)stopInertia {
  if (!_runs) return;
  _runs = NO;
  id<SCNCameraControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(cameraInertiaDidEndForController:)]) [d cameraInertiaDidEndForController:self];
}
- (void)_apxStep:(double)dt {
  if (!_runs) return;
  [self rotateByX:_speed.x * dt Y:_speed.y * dt];
  double keep = pow(1 - MIN(0.99, MAX(0.001, _inertiaFriction)), dt * 60);
  _speed.x *= keep, _speed.y *= keep;
  if (hypot(_speed.x, _speed.y) < 1) [self stopInertia];
}
@end
