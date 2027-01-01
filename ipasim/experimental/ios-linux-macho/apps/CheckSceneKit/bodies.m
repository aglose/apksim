// Bodies that fall, touch, rest and are tied together. The times are the ones that the checks give, so all runs are the same.
#import "Check.h"

@interface Contacts : NSObject <SCNPhysicsContactDelegate>
@property(nonatomic) int began, updated, ended;
@property(nonatomic, strong) SCNPhysicsContact *first;
@end
@implementation Contacts
- (void)physicsWorld:(SCNPhysicsWorld *)w didBeginContact:(SCNPhysicsContact *)c { _began++; if (!_first) _first = c; }
- (void)physicsWorld:(SCNPhysicsWorld *)w didUpdateContact:(SCNPhysicsContact *)c { _updated++; }
- (void)physicsWorld:(SCNPhysicsWorld *)w didEndContact:(SCNPhysicsContact *)c { _ended++; }
@end
static SCNRenderer *film(SCNScene *s) {
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s;
  [r updateAtTime:1];
  return r;
}
static double run(SCNRenderer *r, double from, double seconds) {
  int n = (int)round(seconds * 60);
  for (int i = 1; i <= n; i++) @autoreleasepool { [r updateAtTime:from + i / 60.]; }
  return from + n / 60.;
}
static SCNNode *solid(SCNScene *s, SCNGeometry *g, SCNVector3 at, SCNPhysicsBody *body) {
  SCNNode *n = lit(g, UIColor.redColor);
  n.position = at, n.physicsBody = body;
  [s.rootNode addChildNode:n];
  return n;
}
static SCNScene *ground(void) {
  SCNScene *s = [SCNScene scene];
  solid(s, [SCNFloor floor], SCNVector3Zero, [SCNPhysicsBody staticBody]);
  return s;
}
static void distances(void) {  // a margin keeps others off, also from shapes in a compound and from triangles
  SCNScene *s = ground();
  SCNGeometry *box = [SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0];
  SCNPhysicsShape *(^shape)(double, NSString *) = ^(double margin, NSString *type) { return [SCNPhysicsShape shapeWithGeometry:box options:@{SCNPhysicsShapeOptionCollisionMargin : @(margin), SCNPhysicsShapeTypeKey : type}]; };
  SCNPhysicsShape *near = shape(.2, SCNPhysicsShapeTypeConvexHull), *all[] = {shape(0, SCNPhysicsShapeTypeConvexHull), near, [SCNPhysicsShape shapeWithShapes:@[near] transforms:nil]};
  SCNNode *n[4];
  for (int i = 0; i < 3; i++) n[i] = solid(s, box, SCNVector3Make(i * 4, 1.5, 0), [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeDynamic shape:all[i]]);
  solid(s, box, SCNVector3Make(20, 3, 0), [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeStatic shape:shape(.3, SCNPhysicsShapeTypeConcavePolyhedron)]);
  n[3] = solid(s, [SCNSphere sphereWithRadius:.5], SCNVector3Make(20, 5, 0), [SCNPhysicsBody dynamicBody]);
  run(film(s), 1, 4);
  static const double high[] = {.5, .7, .7, 4.3};
  for (int i = 0; i < 4; i++) NEAR(n[i].presentationNode.position.y, high[i], .03);
}
static void falls(void) {
  SCNScene *s = ground();
  AT(s.physicsWorld.gravity, 0, -9.8, 0, 1e-5);
  NEAR(s.physicsWorld.timeStep, 1 / 60., 1e-9);
  SCNPhysicsBody *b = [SCNPhysicsBody dynamicBody];
  CHECK(b.mass == 1 && b.friction == .5 && b.restitution == .5 && fabs(b.damping - .1) < 1e-6 && b.affectedByGravity && b.categoryBitMask == SCNPhysicsCollisionCategoryDefault && b.contactTestBitMask == 0);
  CHECK([SCNPhysicsBody staticBody].categoryBitMask == SCNPhysicsCollisionCategoryStatic && [SCNPhysicsBody staticBody].mass == 0);
  b.damping = 0, b.contactTestBitMask = SCNPhysicsCollisionCategoryStatic;
  SCNNode *ball = solid(s, [SCNSphere sphereWithRadius:.5], SCNVector3Make(0, 5.5, 0), b);
  Contacts *c = [Contacts new];
  s.physicsWorld.contactDelegate = c;
  SCNRenderer *r = film(s);
  double t = run(r, 1, .5);
  NEAR(ball.presentationNode.position.y, 5.5 - 9.8 / 8, .08), NEAR(b.velocity.y, -4.9, .05);
  AT(ball.position, 0, 5.5, 0, 0);
  CHECK(!c.began && !b.isResting);
  t = run(r, t, .8);
  NEAR(c.began, 1, 0), NEAR(c.ended, 1, 0);
  NEED(c.first != nil);
  CHECK((c.first.nodeA == ball || c.first.nodeB == ball) && c.first.collisionImpulse > 5);
  NEAR(c.first.contactPoint.y, 0, .1), NEAR(fabs(c.first.contactNormal.y), 1, .01);
  CHECK(b.velocity.y > 1);  // it came back up
  t = run(r, t, 10);
  NEAR(ball.presentationNode.position.y, .5, .02);
  CHECK(b.isResting);
  [b applyForce:SCNVector3Make(0, 5, 0) impulse:YES];
  CHECK(!b.isResting);
  NEAR(b.velocity.y, 5, .01);
  run(r, t, .2);
  CHECK(ball.presentationNode.position.y > .9);
}
static void stands(void) {
  SCNScene *s = ground();
  NSMutableArray<SCNNode *> *all = [NSMutableArray new];
  for (int i = 0; i < 5; i++) [all addObject:solid(s, [SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], SCNVector3Make(0, .5 + i, 0), [SCNPhysicsBody dynamicBody])];
  SCNRenderer *r = film(s);
  double t = run(r, 1, 4);
  for (int i = 0; i < 5; i++) {
    AT(all[i].presentationNode.position, 0, .5 + i, 0, .05);
    CHECK(all[i].physicsBody.isResting);
  }
  // hit by something heavy, the tower falls
  SCNPhysicsBody *b = [SCNPhysicsBody dynamicBody];
  b.mass = 20, b.velocity = SCNVector3Make(15, 0, 0), b.affectedByGravity = NO;
  solid(s, [SCNSphere sphereWithRadius:.5], SCNVector3Make(-4, 2.5, 0), b);
  run(r, t, 2);
  CHECK(all[4].presentationNode.position.y < 2 && all[2].presentationNode.position.x > 1);
  // a slope: with enough friction a box stays, with little it slides
  for (int i = 0; i < 2; i++) {
    s = [SCNScene scene];
    SCNNode *slope = solid(s, [SCNBox boxWithWidth:20 height:1 length:4 chamferRadius:0], SCNVector3Zero, [SCNPhysicsBody staticBody]);
    slope.eulerAngles = SCNVector3Make(0, 0, .3), slope.physicsBody.friction = 1;
    SCNNode *box = solid(s, [SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], SCNVector3Make(-sin(.3) * 1.01, cos(.3) * 1.01, 0), [SCNPhysicsBody dynamicBody]);
    box.eulerAngles = slope.eulerAngles, box.physicsBody.friction = i ? .01 : 1;
    SCNVector3 from = box.position;
    run(film(s), 1, 1);
    double way = box.presentationNode.position.x - from.x;
    if (i) CHECK(way < -.8);
    else NEAR(way, 0, .05);
  }
  // every shape comes to lie at its own height
  s = ground();
  SCNGeometry *g[] = {[SCNCylinder cylinderWithRadius:.5 height:2], [SCNCapsule capsuleWithCapRadius:.5 height:2], [SCNCone coneWithTopRadius:0 bottomRadius:1 height:2], [SCNPyramid pyramidWithWidth:2 height:1 length:2], [SCNTorus torusWithRingRadius:1 pipeRadius:.25]};
  double high[] = {1, .5, 1, 0, .25};
  SCNNode *n[5];
  for (int i = 0; i < 5; i++) {
    n[i] = solid(s, g[i], SCNVector3Make(i * 4, 1.5, 0), [SCNPhysicsBody dynamicBody]);
    n[i].physicsBody.restitution = 0;
    if (i == 1) n[i].eulerAngles = SCNVector3Make(0, 0, M_PI_2);
  }
  run(film(s), 1, 3);
  for (int i = 0; i < 5; i++) NEAR(n[i].presentationNode.position.y, high[i], .06);
}
static void masks(void) {
  SCNScene *s = ground();
  SCNPhysicsBody *b = [SCNPhysicsBody dynamicBody];
  b.collisionBitMask = 0;
  SCNNode *ghost = solid(s, [SCNSphere sphereWithRadius:.5], SCNVector3Make(0, 1, 0), b);
  SCNNode *hall = solid(s, [SCNTorus torusWithRingRadius:3 pipeRadius:1], SCNVector3Make(20, 1, 0),
                        [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeStatic shape:[SCNPhysicsShape shapeWithGeometry:[SCNTorus torusWithRingRadius:3 pipeRadius:1] options:@{SCNPhysicsShapeTypeKey : SCNPhysicsShapeTypeConcavePolyhedron}]]);
  SCNNode *in = solid(s, [SCNSphere sphereWithRadius:.5], SCNVector3Make(20, 4, 0), [SCNPhysicsBody dynamicBody]);
  run(film(s), 1, 3);
  CHECK(ghost.presentationNode.position.y < -10);
  NEAR(in.presentationNode.position.y, .5, .05);  // through the hole
  CHECK(hall != nil);
  // a kinematic body pushes; several shapes in one
  s = ground();
  SCNNode *hand = solid(s, [SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], SCNVector3Make(-3, .5, 0), [SCNPhysicsBody kinematicBody]);
  SCNPhysicsShape *ball = [SCNPhysicsShape shapeWithGeometry:[SCNSphere sphereWithRadius:.5] options:nil];
  SCNPhysicsShape *two = [SCNPhysicsShape shapeWithShapes:@[ball, ball] transforms:@[[NSValue valueWithSCNMatrix4:SCNMatrix4MakeTranslation(0, .5, 0)], [NSValue valueWithSCNMatrix4:SCNMatrix4MakeTranslation(0, -.5, 0)]]];
  CHECK([two.sourceObject count] == 2 && two.transforms.count == 2);
  SCNPhysicsBody *body = [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeDynamic shape:two];
  body.angularVelocityFactor = SCNVector3Zero;
  SCNNode *pair = solid(s, [SCNBox boxWithWidth:.1 height:.1 length:.1 chamferRadius:0], SCNVector3Make(0, 1.2, 0), body);
  [hand runAction:[SCNAction moveTo:SCNVector3Make(1, .5, 0) duration:1]];
  run(film(s), 1, 1.5);
  NEAR(pair.presentationNode.position.y, 1, .05);
  CHECK(pair.presentationNode.position.x > 1.9);
}
static void ties(void) {
  SCNScene *s = [SCNScene scene];
  SCNPhysicsWorld *w = s.physicsWorld;
  SCNPhysicsBody *b = [SCNPhysicsBody dynamicBody];
  SCNNode *bob = solid(s, [SCNSphere sphereWithRadius:.2], SCNVector3Make(2, 0, 0), b);
  [w addBehavior:[SCNPhysicsBallSocketJoint jointWithBody:b anchor:SCNVector3Make(-2, 0, 0)]];  // hangs at the origin
  SCNPhysicsBody *d = [SCNPhysicsBody dynamicBody];
  SCNNode *door = solid(s, [SCNBox boxWithWidth:2 height:1 length:.1 chamferRadius:0], SCNVector3Make(10, 0, 0), d);
  [w addBehavior:[SCNPhysicsHingeJoint jointWithBody:d axis:SCNVector3Make(0, 1, 0) anchor:SCNVector3Make(-1, 0, 0)]];
  SCNPhysicsBody *e = [SCNPhysicsBody dynamicBody];
  SCNNode *lift = solid(s, [SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], SCNVector3Make(20, 0, 0), e);
  SCNPhysicsSliderJoint *rail = [SCNPhysicsSliderJoint jointWithBody:e axis:SCNVector3Make(0, 1, 0) anchor:SCNVector3Zero];
  rail.minimumLinearLimit = -1, rail.maximumLinearLimit = 2;
  [w addBehavior:rail];
  CHECK(w.allBehaviors.count == 3);
  SCNRenderer *r = film(s);
  double t = 1, longest = 0, lowest = 0;
  for (int i = 0; i < 60; i++) {
    t = run(r, t, 1 / 60.);
    SCNVector3 p = bob.presentationNode.position;
    longest = fmax(longest, fabs(sqrt(p.x * p.x + p.y * p.y + p.z * p.z) - 2)), lowest = fmin(lowest, p.y);
  }
  CHECK(longest < .05 && lowest < -1.9);
  AT([door.presentationNode convertPosition:SCNVector3Make(-1, 0, 0) toNode:nil], 9, 0, 0, .05);  // gravity does not turn it
  AT(door.presentationNode.position, 10, 0, 0, .05);
  AT(lift.presentationNode.position, 20, -1, 0, .05);
  [d applyTorque:SCNVector4Make(0, 1, 0, 2) impulse:YES];
  rail.motorTargetLinearVelocity = 3, rail.motorMaximumForce = 100;
  t = run(r, t, .5);
  AT([door.presentationNode convertPosition:SCNVector3Make(-1, 0, 0) toNode:nil], 9, 0, 0, .05);
  CHECK(fabs(door.presentationNode.eulerAngles.y) > .3);
  NEAR(lift.presentationNode.position.y, .5, .15);
  run(r, t, 1.5);
  AT(lift.presentationNode.position, 20, 2, 0, .06);
}
static void asks(void) {
  SCNScene *s = ground();
  SCNNode *a = solid(s, [SCNBox boxWithWidth:2 height:2 length:2 chamferRadius:0], SCNVector3Make(0, 5, 0), [SCNPhysicsBody staticBody]);
  SCNNode *b = solid(s, [SCNSphere sphereWithRadius:1], SCNVector3Make(1.5, 5, 0), [SCNPhysicsBody kinematicBody]);
  SCNPhysicsWorld *w = s.physicsWorld;
  NSArray<SCNHitTestResult *> *hits = [w rayTestWithSegmentFromPoint:SCNVector3Make(-.5, 10, 0) toPoint:SCNVector3Make(-.5, -1, 0) options:@{SCNPhysicsTestSearchModeKey : SCNPhysicsTestSearchModeAll}];
  NEED(hits.count == 2);
  SAME(hits[0].node, a);
  AT(hits[0].worldCoordinates, -.5, 6, 0, 1e-3), AT(hits[0].worldNormal, 0, 1, 0, 1e-3), AT(hits[1].worldCoordinates, -.5, 0, 0, 1e-3);
  CHECK([w rayTestWithSegmentFromPoint:SCNVector3Make(-.5, 10, 0) toPoint:SCNVector3Make(-.5, -1, 0) options:@{SCNPhysicsTestCollisionBitMaskKey : @8}].count == 0);
  NSArray<SCNPhysicsContact *> *touches = [w contactTestBetweenBody:a.physicsBody andBody:b.physicsBody options:nil];
  NEED(touches.count > 0);
  NEAR(touches[0].penetrationDistance, .5, .02), NEAR(fabs(touches[0].contactNormal.x), 1, .02);
  b.position = SCNVector3Make(5, 5, 0);
  [w updateCollisionPairs];
  CHECK([w contactTestBetweenBody:a.physicsBody andBody:b.physicsBody options:nil].count == 0);
  CHECK([w contactTestWithBody:b.physicsBody options:nil].count == 0);
  touches = [w convexSweepTestWithShape:[SCNPhysicsShape shapeWithGeometry:[SCNSphere sphereWithRadius:.5] options:nil] fromTransform:SCNMatrix4MakeTranslation(-6, 5, 0) toTransform:SCNMatrix4MakeTranslation(0, 5, 0) options:nil];
  NEED(touches.count == 1);
  NEAR(touches[0].sweepTestFraction, .75, .01);
}
static void fields(void) {
  SCNScene *s = [SCNScene scene];
  s.physicsWorld.gravity = SCNVector3Zero;
  SCNNode *wind = [SCNNode node], *n = solid(s, [SCNSphere sphereWithRadius:.5], SCNVector3Zero, [SCNPhysicsBody dynamicBody]), *out = solid(s, [SCNSphere sphereWithRadius:.5], SCNVector3Make(20, 0, 0), [SCNPhysicsBody dynamicBody]);
  wind.physicsField = [SCNPhysicsField linearGravityField];
  wind.physicsField.direction = SCNVector3Make(1, 0, 0), wind.physicsField.strength = 2, wind.physicsField.halfExtent = SCNVector3Make(5, 5, 5), n.physicsBody.damping = 0;
  [s.rootNode addChildNode:wind];
  double t = run(film(s), 1, 1);
  NEAR(n.presentationNode.position.x, 1, .05), NEAR(out.presentationNode.position.x, 20, 0);
  CHECK(t > 1);
  // something fast and small goes through a thin wall, unless it is told to look where it goes
  for (int i = 0; i < 2; i++) {
    s = [SCNScene scene];
    solid(s, [SCNBox boxWithWidth:.05 height:4 length:4 chamferRadius:0], SCNVector3Make(5, 0, 0), [SCNPhysicsBody staticBody]);
    SCNPhysicsBody *b = [SCNPhysicsBody dynamicBody];
    b.velocity = SCNVector3Make(100, 0, 0), b.continuousCollisionDetectionThreshold = i ? .1 : 0;
    SCNNode *bullet = solid(s, [SCNSphere sphereWithRadius:.1], SCNVector3Make(.2, 0, 0), b);
    run(film(s), 1, .2);
    if (i) CHECK(bullet.presentationNode.position.x < 5);
    else CHECK(bullet.presentationNode.position.x > 10);
  }
}
static void drives(void) {
  SCNScene *s = ground();
  SCNPhysicsBody *b = [SCNPhysicsBody dynamicBody];
  b.mass = 10, b.allowsResting = NO;
  SCNNode *car = solid(s, [SCNBox boxWithWidth:2 height:.5 length:4 chamferRadius:0], SCNVector3Make(0, 1.5, 0), b);
  NSMutableArray<SCNPhysicsVehicleWheel *> *wheels = [NSMutableArray new];
  for (int i = 0; i < 4; i++) {
    SCNNode *n = lit([SCNSphere sphereWithRadius:.4], UIColor.blackColor);
    n.position = SCNVector3Make(i % 2 ? 1 : -1, -.1, i < 2 ? -1.5 : 1.5);
    [car addChildNode:n];
    SCNPhysicsVehicleWheel *w = [SCNPhysicsVehicleWheel wheelWithNode:n];
    w.suspensionRestLength = .8, w.suspensionStiffness = 4;
    [wheels addObject:w];
  }
  NEAR([wheels[0] radius], .4, .01);
  SCNPhysicsVehicle *v = [SCNPhysicsVehicle vehicleWithChassisBody:b wheels:wheels];
  [s.physicsWorld addBehavior:v];
  SCNRenderer *r = film(s);
  double t = run(r, 1, 2);
  SCNVector3 at = car.presentationNode.position;
  CHECK(at.y > .8 && at.y < 1.6 && fabs(at.x) < .05 && fabs(at.z) < .05);
  SCNNode *front = [wheels[0] node];
  NEAR(front.presentationNode.worldPosition.y, .4, .1);
  for (int i = 0; i < 60; i++) {
    [v applyEngineForce:20 forWheelAtIndex:2], [v applyEngineForce:20 forWheelAtIndex:3];
    t = run(r, t, 1 / 60.);
  }
  CHECK(car.presentationNode.position.z < -.8 && v.speedInKilometersPerHour > 5);
  for (int i = 0; i < 60; i++) {
    for (int k = 0; k < 4; k++) [v applyBrakingForce:100 forWheelAtIndex:k];
    t = run(r, t, 1 / 60.);
  }
  NEAR(v.speedInKilometersPerHour, 0, .5);
  [v setSteeringAngle:.4 forWheelAtIndex:0], [v setSteeringAngle:.4 forWheelAtIndex:1];
  double x = car.presentationNode.position.x;
  for (int i = 0; i < 90; i++) {
    [v applyEngineForce:20 forWheelAtIndex:2], [v applyEngineForce:20 forWheelAtIndex:3];
    t = run(r, t, 1 / 60.);
  }
  CHECK(car.presentationNode.position.x > x + .3);  // to the right, looking to -z
}
void bodies(void) { falls(), distances(), stands(), masks(), ties(), asks(), fields(), drives(); }
