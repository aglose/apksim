// The views of ARKit, and world maps, planes and scanned objects that are kept. No session makes one here, so the first of each comes out of an archive that
// is written as this runner writes them.
#import <ARKit/ARKit.h>
#import "Check.h"
#define S(...) (@[ __VA_ARGS__ ])

static NSData *bytes(const void *p, size_t n) { return [NSData dataWithBytes:p length:n]; }
static NSData *three(float x, float y, float z) { return bytes((float[]){x, y, z}, 12); }
@interface Kept : NSObject <NSSecureCoding> {  // what is written under the name of one of ARKit's classes
 @public
  NSDictionary *_parts;
}
@end
@implementation Kept
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c { return nil; }
- (void)encodeWithCoder:(NSCoder *)c { for (NSString *k in _parts) [c encodeObject:_parts[k] forKey:k]; }
@end
#define KIND(NAME) @interface Kept##NAME : Kept @end @implementation Kept##NAME @end
KIND(Points) KIND(Plane) KIND(Map) KIND(Object)
static id made(Class c, NSDictionary *parts) {
  Kept *k = [c new];
  k->_parts = parts;
  return k;
}
static id readAs(Class c, id kept, NSError **error) {
  NSKeyedArchiver *a = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
  [a setClassName:@"ARPointCloud" forClass:KeptPoints.class], [a setClassName:@"ARPlaneGeometry" forClass:KeptPlane.class];
  [a setClassName:@"ARWorldMap" forClass:KeptMap.class], [a setClassName:@"ARReferenceObject" forClass:KeptObject.class];
  [a encodeObject:kept forKey:NSKeyedArchiveRootObjectKey];
  return [NSKeyedUnarchiver unarchivedObjectOfClass:c fromData:a.encodedData error:error];
}
static id again(id o) { return [NSKeyedUnarchiver unarchivedObjectOfClass:[o class] fromData:[NSKeyedArchiver archivedDataWithRootObject:o requiringSecureCoding:YES error:NULL] error:NULL]; }
static id points(int first, int n) {
  simd_float3 p[8] = {0};
  uint64_t names[8];
  for (int i = 0; i < n; i++) p[i] = (simd_float3){i, 2 * i, 0}, names[i] = first + i;
  return made(KeptPoints.class, @{@"points" : bytes(p, n * sizeof *p), @"identifiers" : bytes(names, n * 8)});
}

@interface Watcher : NSObject <ARSCNViewDelegate, ARSKViewDelegate>
@property int failures, nodes;
@end
@implementation Watcher
- (void)session:(ARSession *)s didFailWithError:(NSError *)e { self.failures += e.code == ARErrorCodeUnsupportedConfiguration; }
- (SCNNode *)renderer:(id<SCNSceneRenderer>)r nodeForAnchor:(ARAnchor *)a { self.nodes++; return [SCNNode node]; }
@end
static NSArray<NSNumber *> *colorAt(UIImage *i, double x, double y) {
  uint8_t c[4] = {0};
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef g = CGBitmapContextCreate(c, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  size_t w = CGImageGetWidth(i.CGImage), h = CGImageGetHeight(i.CGImage);
  CGContextDrawImage(g, CGRectMake(-x * w, -(1 - y) * h, w, h), i.CGImage);
  CGContextRelease(g), CGColorSpaceRelease(space);
  return @[ @(c[0]), @(c[1]), @(c[2]) ];
}

static void checkKept(void) {
  NSError *error;
  ARAnchor *here = [[ARAnchor alloc] initWithName:@"lamp" transform:matrix_identity_float4x4];
  ARWorldMap *m = readAs(ARWorldMap.class, made(KeptMap.class, @{@"anchors" : @[ here ], @"points" : points(7, 3), @"center" : three(1, 2, 3), @"extent" : three(4, 5, 6)}), &error);
  NEED(m);
  CHECK(m.anchors.count == 1 && m.rawFeaturePoints.count == 3 && m.rawFeaturePoints.points[2].y == 4 && m.rawFeaturePoints.identifiers[2] == 9 && m.center.z == 3 && m.extent.y == 5);
  ARWorldMap *other = [m copy];
  other.anchors = @[ here, [[AREnvironmentProbeAnchor alloc] initWithTransform:matrix_identity_float4x4 extent:(simd_float3){1, 1, 1}] ];
  CHECK(m.anchors.count == 1);
  other = again(other);
  NEED(other);
  CHECK(other.anchors.count == 2 && [other.anchors[0].identifier isEqual:here.identifier] && [other.anchors[1] isKindOfClass:AREnvironmentProbeAnchor.class] && other.center.x == 1 && other.rawFeaturePoints.count == 3);
  ARWorldTrackingConfiguration *c = [ARWorldTrackingConfiguration new];
  c.initialWorldMap = other;
  CHECK(((ARWorldTrackingConfiguration *)[c copy]).initialWorldMap == other);
  // Not one of ours, and damaged ones.
  error = nil;
  CHECK(!readAs(ARWorldMap.class, made(KeptMap.class, @{@"NS.data" : @"?"}), &error) && error);
  CHECK(!readAs(ARWorldMap.class, made(KeptMap.class, @{@"anchors" : @[], @"points" : points(0, 1), @"center" : three(NAN, 0, 0), @"extent" : three(0, 0, 0)}), NULL));
  CHECK(!readAs(ARPointCloud.class, made(KeptPoints.class, @{@"points" : bytes("0123456789abcdef", 16), @"identifiers" : bytes("0123", 4)}), NULL));

  // An object of 2 x 1 x 4 with its origin at a corner, which goes to the middle of its underside, a quarter turn about y.
  ARReferenceObject *o = readAs(ARReferenceObject.class, made(KeptObject.class, @{@"name" : @"cup", @"points" : points(0, 3), @"center" : three(1, .5, 2), @"extent" : three(2, 1, 4), @"scale" : three(1, 1, 1)}), NULL);
  NEED(o);
  SAME(o.name, @"cup");
  simd_float4x4 t = simd_matrix4x4(simd_quaternion((float)M_PI_2, (simd_float3){0, 1, 0}));
  t.columns[3] = (simd_float4){1, 0, 2, 1};
  ARReferenceObject *moved = [o referenceObjectByApplyingTransform:t];
  NEAR(moved.center.x, 0, 1e-5), NEAR(moved.center.y, .5, 1e-5), NEAR(moved.center.z, 0, 1e-5);
  NEAR(moved.extent.x, 4, 1e-5), NEAR(moved.extent.z, 2, 1e-5), NEAR(moved.scale.x, 1, 1e-5);
  NEAR(moved.rawFeaturePoints.points[0].x, 2, 1e-5), NEAR(moved.rawFeaturePoints.points[0].z, -1, 1e-5);  // the old origin: x is where -z was
  simd_float4x4 twice = matrix_identity_float4x4;
  for (int i = 0; i < 3; i++) twice.columns[i] *= 2;
  ARReferenceObject *big = [o referenceObjectByApplyingTransform:twice];
  NEAR(big.extent.z, 2, 1e-5), NEAR(big.scale.z, 2, 1e-5), NEAR(big.center.x, .5, 1e-5);  // as large as before, in units of two metres
  ARReferenceObject *both = [o referenceObjectByMergingObject:readAs(ARReferenceObject.class, made(KeptObject.class, @{@"points" : points(2, 2), @"center" : three(2, .5, 2), @"extent" : three(4, 1, 4), @"scale" : three(1, 1, 1)}), NULL)
                                                       error:&error];
  NEED(both);
  CHECK(both.rawFeaturePoints.count == 4);  // 0, 1, 2 and 3
  NEAR(both.extent.x, 4, 1e-5), NEAR(both.center.x, 2, 1e-5);
  error = nil;
  ARReferenceObject *far = readAs(ARReferenceObject.class, made(KeptObject.class, @{@"points" : points(9, 1), @"center" : three(50, 0, 0), @"extent" : three(1, 1, 1), @"scale" : three(1, 1, 1)}), NULL);
  CHECK(![o referenceObjectByMergingObject:far error:&error] && error.code == ARErrorCodeObjectMergeFailed);
  NSURL *file = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"cup." stringByAppendingString:ARReferenceObjectArchiveExtension]];
  UIImage *look = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(9, 9)] imageWithActions:^(UIGraphicsImageRendererContext *g) { UIRectFill(CGRectMake(0, 0, 9, 9)); }];
  CHECK([both exportObjectToURL:file previewImage:look error:NULL]);
  ARReferenceObject *back = [[ARReferenceObject alloc] initWithArchiveURL:file error:NULL];
  CHECK([back.name isEqual:@"cup"] && back.rawFeaturePoints.count == 4 && back.extent.x == both.extent.x && !back.usdzFile);
  c.detectionObjects = [NSSet setWithObject:back];
  CHECK(c.detectionObjects.count == 1);
  [[@"something else" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:file atomically:YES];
  error = nil;
  CHECK(![[ARReferenceObject alloc] initWithArchiveURL:file error:&error] && error.code == ARErrorCodeInvalidReferenceObject);
  CHECK(![[ARReferenceObject alloc] initWithArchiveURL:[file URLByAppendingPathComponent:@"none"] error:&error] && error.code == ARErrorCodeFileIOFailed);
  CHECK(![both exportObjectToURL:[NSURL fileURLWithPath:@"/none/of/this"] previewImage:nil error:&error] && error.code == ARErrorCodeFileIOFailed);
}

static ARPlaneGeometry *square(int last) {
  simd_float3 p[4] = {{-1, 0, -1}, {-1, 0, 1}, {1, 0, 1}, {1, 0, -1}};
  simd_float2 at[4] = {{0, 0}, {0, 1}, {1, 1}, {1, 0}};
  int16_t i[6] = {0, 1, 2, 0, 2, last};
  return readAs(ARPlaneGeometry.class, made(KeptPlane.class, @{@"vertices" : bytes(p, sizeof p), @"textureCoordinates" : bytes(at, sizeof at), @"triangleIndices" : bytes(i, sizeof i), @"boundaryVertices" : bytes(p, sizeof p)}), NULL);
}

static void checkScene(UIView *in) {
  ARSCNView *v = [[ARSCNView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)];
  Watcher *w = [Watcher new];
  v.delegate = w;
  CHECK(v.session && v.scene && v.pointOfView.camera && v.automaticallyUpdatesLighting && v.rendersCameraGrain && !v.rendersMotionBlur && v.delegate == w);
  v.scene = [SCNScene scene];
  NEAR(v.pointOfView.simdWorldPosition.x, 0, 1e-6);
  [in addSubview:v];
  SCNSphere *ball = [SCNSphere sphereWithRadius:.3];
  ball.firstMaterial.diffuse.contents = UIColor.redColor, ball.firstMaterial.lightingModelName = SCNLightingModelConstant;
  SCNNode *node = [SCNNode nodeWithGeometry:ball];
  node.simdPosition = (simd_float3){0, 0, -2};
  [v.scene.rootNode addChildNode:node];
  UIImage *seen = [v snapshot];
  SAME(colorAt(seen, .5, .5), S(@255, @0, @0));
  SAME(colorAt(seen, .02, .02), S(@0, @0, @0));  // where the camera's picture would be
  CHECK([v hitTest:CGPointMake(100, 100) options:nil].firstObject.node == node);
  CHECK([v hitTest:CGPointMake(100, 100) types:ARHitTestResultTypeFeaturePoint].count == 0 && ![v anchorForNode:node]);
  CHECK(![v raycastQueryFromPoint:CGPointMake(100, 100) allowingTarget:ARRaycastTargetEstimatedPlane alignment:ARRaycastTargetAlignmentAny]);
  simd_float4x4 floor = matrix_identity_float4x4;
  floor.columns[3].y = -1;
  simd_float3 down = [v unprojectPoint:CGPointMake(100, 180) ontoPlaneWithTransform:floor], up = [v unprojectPoint:CGPointMake(100, 20) ontoPlaneWithTransform:floor];
  NEAR(down.x, 0, 1e-3), NEAR(down.y, -1, 1e-3);
  SCNVector3 back = [v projectPoint:SCNVector3Make(down.x, down.y, down.z)];
  NEAR(back.y, 180, .1);
  CHECK(down.z < 0 && isnan(up.x));
  v.debugOptions = ARSCNDebugOptionShowWorldOrigin | SCNDebugOptionShowBoundingBoxes;
  CHECK(v.debugOptions == (ARSCNDebugOptionShowWorldOrigin | SCNDebugOptionShowBoundingBoxes));
  v.debugOptions = 0;

  [v.session addAnchor:[[ARAnchor alloc] initWithTransform:matrix_identity_float4x4]];
  [v.session runWithConfiguration:[ARWorldTrackingConfiguration new]];
  CHECK(waits(^{ return (BOOL)(w.failures == 1); }));
  v.session.delegate = (id)w;  // told once, not twice
  [v.session runWithConfiguration:[ARWorldTrackingConfiguration new]];
  CHECK(waits(^{ return (BOOL)(w.failures > 1); }));
  CHECK(w.failures == 2 && w.nodes == 0);
  ARSession *own = [ARSession new];
  v.session = own;
  [own runWithConfiguration:[ARWorldTrackingConfiguration new]];
  CHECK(waits(^{ return (BOOL)(w.failures == 3); }));

  // The shape of a plane, seen from above.
  ARSCNPlaneGeometry *g = [ARSCNPlaneGeometry planeGeometryWithDevice:MTLCreateSystemDefaultDevice()];
  ARPlaneGeometry *flat = square(3);
  NEED(g && flat);
  CHECK(flat.vertexCount == 4 && flat.triangleCount == 2 && flat.boundaryVertexCount == 4 && flat.vertices[2].x == 1 && flat.triangleIndices[5] == 3 && flat.textureCoordinates[1].y == 1);
  CHECK(!square(4) && !square(-1));
  [g updateFromPlaneGeometry:again(flat)];
  CHECK(g.geometrySources.count == 3 && g.geometryElementCount == 1);
  g.firstMaterial.diffuse.contents = UIColor.greenColor, g.firstMaterial.lightingModelName = SCNLightingModelConstant;
  node.geometry = g;
  node.simdPosition = (simd_float3){0, -2, 0};
  v.pointOfView.simdOrientation = simd_quaternion((float)-M_PI_2, (simd_float3){1, 0, 0});
  SAME(colorAt([v snapshot], .5, .5), S(@0, @255, @0));
  CHECK(![ARSCNFaceGeometry faceGeometryWithDevice:MTLCreateSystemDefaultDevice()] && ![[ARFaceGeometry alloc] initWithBlendShapes:@{}]);
  [v removeFromSuperview];

  ARSKView *k = [[ARSKView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)];
  Watcher *x = [Watcher new];
  k.delegate = x;
  SKScene *scene = [SKScene sceneWithSize:CGSizeMake(200, 200)];
  SKSpriteNode *s = [SKSpriteNode spriteNodeWithColor:UIColor.blueColor size:CGSizeMake(50, 50)];
  s.position = CGPointMake(100, 100);
  [scene addChild:s];
  [k presentScene:scene];
  [in addSubview:k];
  UIImage *shot = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(200, 200)] imageWithActions:^(UIGraphicsImageRendererContext *c) { [k drawViewHierarchyInRect:k.bounds afterScreenUpdates:YES]; }];
  SAME(colorAt(shot, .5, .5), S(@0, @0, @255));
  SAME(colorAt(shot, .1, .1), S(@0, @0, @0));
  [k.session runWithConfiguration:[ARImageTrackingConfiguration new]];
  CHECK(waits(^{ return (BOOL)(x.failures == 1); }));
  CHECK(![k anchorForNode:s] && [k hitTest:CGPointZero types:ARHitTestResultTypeFeaturePoint].count == 0);
  [k removeFromSuperview];
}

void checkARViews(UIView *in) { checkKept(), checkScene(in); }
