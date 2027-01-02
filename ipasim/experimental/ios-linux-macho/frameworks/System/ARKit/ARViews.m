// The views that show a scene over what the camera sees. Without a session that runs, there is black where the camera's picture would be, no anchor has a
// node, and the camera of the scene stays where a session begins: at the origin of the world, looking along -z.
#import "ARKit_Private.h"
#import "apx.h"

// UNDOCUMENTED: the bits
const SCNDebugOptions ARSCNDebugOptionShowWorldOrigin = 1UL << 16, ARSCNDebugOptionShowFeaturePoints = 1UL << 17;

@interface ARSCNView () <ApxARWatcher>
@end
@implementation ARSCNView {
  SCNNode *_eye;
  SCNDebugOptions _shows;
}
@dynamic delegate, scene;
@synthesize session = _session;
- (instancetype)initWithFrame:(CGRect)frame options:(NSDictionary<NSString *, id> *)options {
  if ((self = [super initWithFrame:frame options:options])) [self _apxOpen];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) [self _apxOpen];
  return self;
}
- (void)_apxOpen {
  self.backgroundColor = UIColor.blackColor;
  _eye = [SCNNode node];
  _eye.camera = [SCNCamera camera];
  self.session = [ARSession new];
  self.scene = [SCNScene scene];
  self.automaticallyUpdatesLighting = YES;
  _rendersCameraGrain = YES;
}
- (void)setSession:(ARSession *)session {
  [_session _apxRemoveView:self];
  _session = session ?: [ARSession new];
  [_session _apxAddView:self];
}
- (id<ARSessionObserver>)_apxObserver { return self.delegate; }
// UNDOCUMENTED: that the camera's node is in the scene, as what an app puts under it moves with it and is seen.
- (void)setScene:(SCNScene *)scene {
  if (scene == self.scene && scene) return;
  BOOL ours = !self.scene || self.pointOfView == _eye;
  [super setScene:scene ?: [SCNScene scene]];
  if (!ours) return;
  [self.scene.rootNode addChildNode:_eye];
  self.pointOfView = _eye;
}
- (void)presentScene:(SCNScene *)scene withTransition:(SKTransition *)t incomingPointOfView:(SCNNode *)eye completionHandler:(void (^)(void))done {
  [super presentScene:scene withTransition:t incomingPointOfView:eye ?: _eye completionHandler:done];
  if (!eye) [self.scene.rootNode addChildNode:_eye];
}
// "Estimated lighting information from the camera scene": there is none, so a scene without lights gets the plain ones of SceneKit.
- (void)setAutomaticallyUpdatesLighting:(BOOL)on { _automaticallyUpdatesLighting = on, self.autoenablesDefaultLighting = on; }
- (SCNDebugOptions)debugOptions { return super.debugOptions | _shows; }
- (void)setDebugOptions:(SCNDebugOptions)o {
  _shows = o & (ARSCNDebugOptionShowWorldOrigin | ARSCNDebugOptionShowFeaturePoints);
  if (_shows) apx_log("ARKit: no session runs, so there is no world origin and no feature points to show");
  super.debugOptions = o & ~_shows;
}
- (ARAnchor *)anchorForNode:(SCNNode *)node { return nil; }
- (SCNNode *)nodeForAnchor:(ARAnchor *)anchor { return nil; }
- (NSArray<ARHitTestResult *> *)hitTest:(CGPoint)point types:(ARHitTestResultType)types { return @[]; }
- (ARRaycastQuery *)raycastQueryFromPoint:(CGPoint)point allowingTarget:(ARRaycastTarget)target alignment:(ARRaycastTargetAlignment)alignment { return nil; }  // "nil if the query cannot be created": it takes a frame
- (simd_float3)unprojectPoint:(CGPoint)point ontoPlaneWithTransform:(simd_float4x4)plane {
  simd_float3 near = SCNVector3ToFloat3([self unprojectPoint:SCNVector3Make(point.x, point.y, 0)]), far = SCNVector3ToFloat3([self unprojectPoint:SCNVector3Make(point.x, point.y, 1)]);
  simd_float3 way = far - near, up = plane.columns[1].xyz;
  float along = simd_dot(way, up), t = simd_dot(plane.columns[3].xyz - near, up) / along;
  if (!(fabsf(along) > 1e-6f * simd_length(way)) || !(t >= 0)) return (simd_float3){NAN, NAN, NAN};  // UNDOCUMENTED: what stands for none outside of Swift
  return near + way * t;
}
@end

@interface ARSKView () <ApxARWatcher>
@end
@implementation ARSKView
@dynamic delegate;
@synthesize session = _session;
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxOpen];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) [self _apxOpen];
  return self;
}
- (void)_apxOpen {
  self.allowsTransparency = YES;  // the scene's own background would hide the camera's picture
  self.backgroundColor = UIColor.blackColor;
  self.session = [ARSession new];
}
- (void)setSession:(ARSession *)session {
  [_session _apxRemoveView:self];
  _session = session ?: [ARSession new];
  [_session _apxAddView:self];
}
- (id<ARSessionObserver>)_apxObserver { return self.delegate; }
- (ARAnchor *)anchorForNode:(SKNode *)node { return nil; }
- (SKNode *)nodeForAnchor:(ARAnchor *)anchor { return nil; }
- (NSArray<ARHitTestResult *> *)hitTest:(CGPoint)point types:(ARHitTestResultType)types { return @[]; }
@end

// ---- Shapes for SceneKit ----
@interface SCNGeometry (ApxARShape)
- (id)_apxMade;
- (id)_apxBuild;
- (void)_apxRebuild;
@end
void ApxSCNChanged(void);  // SceneKit's: views at rest wake up
@implementation ARSCNPlaneGeometry {
  SCNGeometry *_mesh;
}
+ (instancetype)planeGeometryWithDevice:(id<MTLDevice>)device { return device ? [self new] : nil; }
- (void)updateFromPlaneGeometry:(ARPlaneGeometry *)g {
  NSUInteger n = g.vertexCount;
  simd_float3 up = {0, 1, 0};  // of the plane, which is spanned by its x and z
  NSMutableData *points = [NSMutableData dataWithCapacity:n * 12], *normals = [NSMutableData dataWithCapacity:n * 12];
  for (NSUInteger i = 0; i < n; i++) [points appendBytes:&g.vertices[i] length:12], [normals appendBytes:&up length:12];
  NSData *at = [NSData dataWithBytes:g.textureCoordinates length:g.textureCoordinateCount * sizeof(simd_float2)];
  SCNGeometrySource *(^source)(NSData *, SCNGeometrySourceSemantic, NSInteger) = ^(NSData *d, SCNGeometrySourceSemantic s, NSInteger parts) {
    return [SCNGeometrySource geometrySourceWithData:d semantic:s vectorCount:n floatComponents:YES componentsPerVector:parts bytesPerComponent:4 dataOffset:0 dataStride:4 * parts];
  };
  SCNGeometryElement *e = [SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:g.triangleIndices length:g.triangleCount * 6] primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                       primitiveCount:g.triangleCount bytesPerIndex:2];
  _mesh = n ? [SCNGeometry geometryWithSources:@[ source(points, SCNGeometrySourceSemanticVertex, 3), source(normals, SCNGeometrySourceSemanticNormal, 3), source(at, SCNGeometrySourceSemanticTexcoord, 2) ]
                                      elements:@[ e ]] : nil;
  [self _apxRebuild];
  ApxSCNChanged();
}
- (id)_apxBuild { return [_mesh _apxMade]; }
- (id)copyWithZone:(NSZone *)z {
  ARSCNPlaneGeometry *g = [super copyWithZone:z];
  g->_mesh = _mesh;
  return g;
}
@end
@implementation ARSCNFaceGeometry  // "nil if ... ARKit face tracking is not supported on the current device"
+ (instancetype)faceGeometryWithDevice:(id<MTLDevice>)device { return nil; }
+ (instancetype)faceGeometryWithDevice:(id<MTLDevice>)device fillMesh:(BOOL)fillMesh { return nil; }
- (void)updateFromFaceGeometry:(ARFaceGeometry *)g {}
@end
