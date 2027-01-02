// Nodes that turn in space, and those with a scene of SceneKit in them.
#import "SpriteKit_Private.h"

// UNDOCUMENTED: turned about x first, then about y, then by zRotation; what is below is seen straight from above, so that a turn makes it narrower and
// the far side is no smaller than the near one.
@implementation SKTransformNode
+ (NSArray *)_apxKeys { return [@[@"xRotation", @"yRotation"] arrayByAddingObjectsFromArray:[super _apxKeys]]; }
- (void)setXRotation:(CGFloat)a { _xRotation = a, CHANGED(); }
- (void)setYRotation:(CGFloat)a { _yRotation = a, CHANGED(); }
- (vector_float3)eulerAngles { return (vector_float3){_xRotation, _yRotation, self.zRotation}; }
- (void)setEulerAngles:(vector_float3)e { self.xRotation = e.x, self.yRotation = e.y, self.zRotation = e.z; }
- (matrix_float3x3)rotationMatrix {
  double a = cos(_xRotation), b = sin(_xRotation), c = cos(_yRotation), d = sin(_yRotation), e = cos(self.zRotation), f = sin(self.zRotation);
  return (matrix_float3x3){{{e * c, f * c, -d}, {e * d * b - f * a, f * d * b + e * a, c * b}, {e * d * a + f * b, f * d * a - e * b, c * a}}};
}
- (void)setRotationMatrix:(matrix_float3x3)m {
  double y = asin(MAX(-1, MIN(1, -m.columns[0].z)));
  if (fabs(m.columns[0].z) > 0.99999) self.eulerAngles = (vector_float3){0, y, atan2(-m.columns[1].x, m.columns[1].y)};  // x and z turn about the same axis
  else self.eulerAngles = (vector_float3){atan2(m.columns[1].z, m.columns[2].z), y, atan2(m.columns[0].y, m.columns[0].x)};
}
- (simd_quatf)quaternion { return simd_quaternion(self.rotationMatrix); }
- (void)setQuaternion:(simd_quatf)q { self.rotationMatrix = simd_matrix3x3(q); }
@end

// SceneKit is a library of its own, which is there when an app has a scene of it: its renderer is asked for by name.
@implementation SK3DNode {
  SCNRenderer *_renderer;
}
+ (NSArray *)_apxKeys { return [@[@"viewportSize", @"scnScene", @"sceneTime", @"playing", @"loops", @"autoenablesDefaultLighting"] arrayByAddingObjectsFromArray:[super _apxKeys]]; }
+ (instancetype)nodeWithViewportSize:(CGSize)size { return [[self alloc] initWithViewportSize:size]; }
- (instancetype)init { return [self initWithViewportSize:CGSizeZero]; }
- (instancetype)initWithViewportSize:(CGSize)size {
  if ((self = [super init])) {
    _viewportSize = size;
    _loops = _autoenablesDefaultLighting = YES;
    _renderer = [[NSClassFromString(@"SCNRenderer") alloc] init];
    [self _apxTell];
  }
  return self;
}
- (void)_apxTell {
  _renderer.scene = _scnScene;
  _renderer.pointOfView = _pointOfView;
  _renderer.autoenablesDefaultLighting = _autoenablesDefaultLighting;
  _renderer.loops = _loops, _renderer.playing = _playing;
  _renderer.sceneTime = _sceneTime;
  CHANGED();
}
- (void)setViewportSize:(CGSize)size { _viewportSize = size, CHANGED(); }
- (void)setScnScene:(SCNScene *)scene {
  if (!_renderer) _renderer = [[NSClassFromString(@"SCNRenderer") alloc] init];
  _scnScene = scene, [self _apxTell];
}
- (void)setPointOfView:(SCNNode *)node { _pointOfView = node, [self _apxTell]; }
- (void)setAutoenablesDefaultLighting:(BOOL)on { _autoenablesDefaultLighting = on, [self _apxTell]; }
- (void)setLoops:(BOOL)on { _loops = on, [self _apxTell]; }
- (void)setPlaying:(BOOL)on { _playing = on, [self _apxTell]; }
- (void)setSceneTime:(NSTimeInterval)t { _sceneTime = t, [self _apxTell]; }
- (void)_apxTick:(double)dt {
  if (!_playing || !_scnScene) return;
  _sceneTime += dt, _renderer.sceneTime = _sceneTime;
  CHANGED();
}
// UNDOCUMENTED: the picture is centred on the node.
- (CGRect)_apxBounds { return _scnScene && _viewportSize.width > 0 && _viewportSize.height > 0 ? CGRectMake(-_viewportSize.width / 2, -_viewportSize.height / 2, _viewportSize.width, _viewportSize.height) : CGRectNull; }
- (void)_apxDraw:(CGContextRef)c {
  CGRect r = [self _apxBounds];
  double scale = MIN(ApxSKScale(c), 1024 / MAX(r.size.width, r.size.height));
  CGSize size = CGSizeMake(MAX(1, round(r.size.width * scale)), MAX(1, round(r.size.height * scale)));
  CGImageRef image = [_renderer snapshotAtTime:_sceneTime withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X].CGImage;
  if (image) CGContextDrawImage(c, r, image);
}
// Places in the picture as the renderer counts them, and back.
- (BOOL)_apxSee {
  CGRect r = [self _apxBounds];
  if (CGRectIsNull(r) || !_renderer) return NO;
  [_renderer snapshotAtTime:_sceneTime withSize:CGSizeMake(MAX(1, round(r.size.width)), MAX(1, round(r.size.height))) antialiasingMode:SCNAntialiasingModeNone];
  return YES;
}
- (NSArray<SCNHitTestResult *> *)hitTest:(CGPoint)p options:(NSDictionary *)options {
  return [self _apxSee] ? [_renderer hitTest:CGPointMake(p.x + _viewportSize.width / 2, _viewportSize.height / 2 - p.y) options:options] : @[];
}
- (vector_float3)projectPoint:(vector_float3)p {
  if (![self _apxSee]) return 0;
  SCNVector3 v = [_renderer projectPoint:(SCNVector3){p.x, p.y, p.z}];
  return (vector_float3){v.x - _viewportSize.width / 2, _viewportSize.height / 2 - v.y, v.z};
}
- (vector_float3)unprojectPoint:(vector_float3)p {
  if (![self _apxSee]) return 0;
  SCNVector3 v = [_renderer unprojectPoint:(SCNVector3){p.x + _viewportSize.width / 2, _viewportSize.height / 2 - p.y, p.z}];
  return (vector_float3){v.x, v.y, v.z};
}
@end
