// What moves nodes: actions, animations, transactions, constraints, particles, and shapes that change.
#import "Check.h"

static SCNRenderer *film(SCNScene *s) {
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s;
  return r;
}
static void run(SCNRenderer *r, double from, double to) {  // the frames in between, without a picture
  for (double t = from; t < to - 1e-6; t += 1 / 60.) [r updateAtTime:t];
  [r updateAtTime:to];
}
static void actions(void) {
  SCNScene *s = [SCNScene scene];
  SCNRenderer *r = film(s);
  SCNNode *n = [SCNNode node], *m = [SCNNode node], *k = [SCNNode node];
  [s.rootNode addChildNode:n], [s.rootNode addChildNode:m], [s.rootNode addChildNode:k];
  __block int runs = 0, done = 0;
  [n runAction:[SCNAction sequence:@[[SCNAction moveTo:SCNVector3Make(2, 0, 0) duration:1], [SCNAction runBlock:^(SCNNode *x) { runs++; }], [SCNAction moveByX:0 y:3 z:0 duration:1]]] completionHandler:^{ done++; }];
  [m runAction:[SCNAction repeatActionForever:[SCNAction rotateByX:0 y:1 z:0 duration:1]] forKey:@"turn"];
  [k runAction:[SCNAction group:@[[SCNAction fadeOpacityTo:.5 duration:1], [SCNAction scaleTo:3 duration:2]]]];
  CHECK(n.hasActions && [m.actionKeys isEqual:@[@"turn"]]);
  run(r, 1, 1.5);
  NEAR(n.presentationNode.position.x, 1, .05);
  NEAR(m.presentationNode.eulerAngles.y, .5, .05), NEAR(k.presentationNode.opacity, .75, .03);
  run(r, 1.5, 3.1);
  AT(n.position, 2, 3, 0, 1e-4);
  NEAR(k.scale.x, 3, 1e-3);
  waits(^BOOL { return runs == 1 && done == 1; });
  CHECK(runs == 1 && done == 1 && !n.hasActions && m.hasActions);
  [m removeActionForKey:@"turn"];
  CHECK(!m.hasActions);
  [n runAction:[SCNAction removeFromParentNode]];
  run(r, 3.1, 3.2);
  CHECK(!n.parentNode);
}
static void animations(void) {
  SCNScene *s = [SCNScene scene];
  SCNRenderer *r = film(s);
  SCNNode *n = plain([SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], UIColor.redColor), *m = [SCNNode node];
  [s.rootNode addChildNode:n], [s.rootNode addChildNode:m];
  [r updateAtTime:1];
  CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"position.x"];
  a.fromValue = @0, a.toValue = @4, a.duration = 2;
  [n addAnimation:a forKey:@"go"];
  CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"rotation"];
  k.values = @[[NSValue valueWithSCNVector4:SCNVector4Make(0, 0, 1, 0)], [NSValue valueWithSCNVector4:SCNVector4Make(0, 0, 1, 1)]], k.duration = 1, k.repeatCount = INFINITY, k.autoreverses = YES;
  [m addAnimation:k forKey:@"swing"];
  CHECK([n.animationKeys isEqual:@[@"go"]] && [n animationForKey:@"go"].duration == 2);
  run(r, 1, 2);
  NEAR(n.presentationNode.position.x, 2, .1), NEAR(n.position.x, 0, 0);
  run(r, 2, 2.5);
  NEAR(m.presentationNode.rotation.w, .5, .1);
  run(r, 2.5, 3.2);
  NEAR(n.presentationNode.position.x, 0, 0);
  CHECK(n.animationKeys.count == 0 && m.animationKeys.count == 1);
  [m removeAllAnimations];
  // a change in a transaction moves what is seen; the property has its new value at once
  __block BOOL finished = NO;
  [SCNTransaction begin];
  SCNTransaction.animationDuration = 1, SCNTransaction.animationTimingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear], SCNTransaction.completionBlock = ^{ finished = YES; };
  n.position = SCNVector3Make(0, 2, 0), n.geometry.firstMaterial.diffuse.contents = UIColor.blueColor;
  [SCNTransaction commit];
  AT(n.position, 0, 2, 0, 0);
  run(r, 4, 4.5);
  NEAR(n.presentationNode.position.y, 1, .1);
  run(r, 4.5, 5.2);
  NEAR(n.presentationNode.position.y, 2, 0);
  waits(^BOOL { return finished; });
  CHECK(finished);
}
static void constraints(void) {
  SCNScene *s = [SCNScene scene];
  SCNRenderer *r = film(s);
  SCNNode *target = [SCNNode node], *n = [SCNNode node], *b = [SCNNode node], *d = [SCNNode node], *eye = [SCNNode node];
  eye.camera = [SCNCamera camera], eye.position = SCNVector3Make(0, 0, 10);
  for (SCNNode *x in @[target, n, b, d, eye]) [s.rootNode addChildNode:x];
  target.position = SCNVector3Make(5, 0, 0);
  n.constraints = @[[SCNLookAtConstraint lookAtConstraintWithTarget:target]];
  b.position = SCNVector3Make(3, 0, 6), b.constraints = @[[SCNBillboardConstraint billboardConstraint]];
  SCNDistanceConstraint *far = [SCNDistanceConstraint distanceConstraintWithTarget:target];
  far.maximumDistance = 2, d.constraints = @[far], d.position = SCNVector3Make(-5, 0, 0);
  [r updateAtTime:1];
  AT(n.presentationNode.worldFront, 1, 0, 0, 1e-3);
  AT(d.presentationNode.position, 3, 0, 0, 1e-3), AT(d.position, -5, 0, 0, 0);
  SCNVector3 z = [b.presentationNode convertVector:SCNVector3Make(0, 0, 1) toNode:nil];
  CHECK(z.z > .5);
  n.constraints = @[[SCNTransformConstraint positionConstraintInWorldSpace:YES withBlock:^SCNVector3(SCNNode *x, SCNVector3 p) { return SCNVector3Make(p.x, 7, p.z); }]];
  [r updateAtTime:1.1];
  AT(n.presentationNode.position, 0, 7, 0, 1e-4);
  // an arm of two pieces reaches for a point
  SCNNode *root = [SCNNode node], *elbow = [SCNNode node], *hand = [SCNNode node];
  elbow.position = SCNVector3Make(0, 2, 0), hand.position = SCNVector3Make(0, 2, 0);
  [root addChildNode:elbow], [elbow addChildNode:hand], [s.rootNode addChildNode:root];
  SCNIKConstraint *ik = [SCNIKConstraint inverseKinematicsConstraintWithChainRootNode:root];
  ik.targetPosition = SCNVector3Make(2, 2, 0), hand.constraints = @[ik];
  for (int i = 0; i < 5; i++) [r updateAtTime:1.2 + i / 60.];
  AT(hand.presentationNode.worldPosition, 2, 2, 0, .1);
}
static void particles(void) {
  SCNScene *s = flat(NULL);
  s.background.contents = UIColor.blackColor;
  SCNParticleSystem *p = [SCNParticleSystem particleSystem];
  p.birthRate = 200, p.particleLifeSpan = 1, p.emissionDuration = 1, p.loops = NO, p.particleSize = .4, p.particleColor = UIColor.redColor, p.particleVelocity = 3, p.emittingDirection = SCNVector3Make(1, 0, 0), p.spreadingAngle = 0;
  p.blendMode = SCNParticleBlendModeAlpha, p.emitterShape = nil;
  SCNNode *n = [SCNNode node];
  [s.rootNode addChildNode:n], [n addParticleSystem:p];
  SAME(n.particleSystems, @[p]);
  SCNRenderer *r = film(s);
  run(r, 1, 1.8);
  UIImage *one = [r snapshotAtTime:1.8 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone];
  saved(one, @"particles");
  CGFloat red, g, b, a;
  [dot(one, 125, 100) getRed:&red green:&g blue:&b alpha:&a];
  CHECK(red > .3 && g < .1);
  DOT(one, 60, 100, UIColor.blackColor), DOT(one, 100, 60, UIColor.blackColor);
  run(r, 1.8, 4);
  CHECK(n.particleSystems.count == 0);  // over
  DOT([r snapshotAtTime:4 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone], 125, 100, UIColor.blackColor);
}
static void bends(void) {
  SCNScene *s = flat(NULL);
  SCNNode *n = plain([SCNPlane planeWithWidth:2 height:2], UIColor.redColor);
  SCNMorpher *m = [SCNMorpher new];
  SCNPlane *wide = [SCNPlane planeWithWidth:8 height:2];
  wide.name = @"wide", m.targets = @[wide];
  n.morpher = m;
  [s.rootNode addChildNode:n];
  DOT(taken(s, 0), 150, 100, UIColor.clearColor);
  [m setWeight:1 forTargetNamed:@"wide"];
  NEAR([m weightForTargetAtIndex:0], 1, 0);
  DOT(taken(s, 0), 170, 100, UIColor.redColor);
  [m setWeight:.5 forTargetAtIndex:0];
  UIImage *p = taken(s, 0);
  DOT(p, 145, 100, UIColor.redColor), DOT(p, 155, 100, UIColor.clearColor);
  [n removeFromParentNode];
  // a strip whose upper half follows a bone
  SCNVector3 v[] = {{-.5, -4, 0}, {.5, -4, 0}, {-.5, 0, 0}, {.5, 0, 0}, {-.5, 4, 0}, {.5, 4, 0}};
  uint8_t t[] = {0, 1, 3, 0, 3, 2, 2, 3, 5, 2, 5, 4}, index[] = {0, 0, 0, 0, 1, 0, 1, 0, 1, 0, 1, 0};
  float w[] = {1, 0, 1, 0, 1, 0, 1, 0, 1, 0, 1, 0};
  SCNGeometry *g = [SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:v count:6]] elements:@[[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:t length:12] primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:4 bytesPerIndex:1]]];
  SCNNode *low = [SCNNode node], *high = [SCNNode node];
  low.name = @"low", high.name = @"high", [low addChildNode:high], [s.rootNode addChildNode:low];
  n = plain(g, UIColor.greenColor);
  n.geometry.firstMaterial.doubleSided = YES;
  n.skinner = [SCNSkinner skinnerWithBaseGeometry:g bones:@[low, high] boneInverseBindTransforms:@[[NSValue valueWithSCNMatrix4:SCNMatrix4Identity], [NSValue valueWithSCNMatrix4:SCNMatrix4Identity]]
                                      boneWeights:[SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:w length:sizeof w] semantic:SCNGeometrySourceSemanticBoneWeights vectorCount:6 floatComponents:YES componentsPerVector:2 bytesPerComponent:4 dataOffset:0 dataStride:8]
                                      boneIndices:[SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:index length:sizeof index] semantic:SCNGeometrySourceSemanticBoneIndices vectorCount:6 floatComponents:NO componentsPerVector:2 bytesPerComponent:1 dataOffset:0 dataStride:2]];
  n.skinner.skeleton = low;
  [s.rootNode addChildNode:n];
  p = taken(s, 0);
  DOT(p, 100, 40, UIColor.greenColor), DOT(p, 160, 100, UIColor.clearColor);
  high.eulerAngles = SCNVector3Make(0, 0, -M_PI_2);
  p = taken(s, 0);
  saved(p, @"bone");
  DOT(p, 160, 100, UIColor.greenColor), DOT(p, 100, 40, UIColor.clearColor), DOT(p, 100, 160, UIColor.greenColor);
}
static void empty(void) {  // a player that was only made, and an event without anything to do
  SCNNode *eye;
  SCNScene *s = flat(&eye);
  SCNNode *n = plain([SCNBox boxWithWidth:2 height:2 length:2 chamferRadius:0], UIColor.redColor);
  [s.rootNode addChildNode:n];
  SCNAnimationPlayer *p = [SCNAnimationPlayer new];
  [n addAnimationPlayer:p forKey:@"none"], [p play];
  CHECK([n animationPlayerForKey:@"none"] == p && ![n animationForKey:@"none"]);
  CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"position.x"];
  a.toValue = @2, a.duration = 1, a.animationEvents = @[[SCNAnimationEvent animationEventWithKeyTime:.5 block:(id _Nonnull)nil]];
  [n addAnimation:a forKey:@"along"];
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s;
  for (int i = 0; i < 4; i++) [r snapshotAtTime:1 + i * .3 withSize:CGSizeMake(20, 20) antialiasingMode:SCNAntialiasingModeNone];
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
  [n removeAnimationForKey:@"none"];
  CHECK(![n animationPlayerForKey:@"none"]);
}
void moves(void) { empty(), actions(), animations(), constraints(), particles(), bends(); }
