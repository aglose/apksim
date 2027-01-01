// Data that is wrong or unusual, and calls that come in an unusual order: nothing of it may crash, and what is right in it must be shown.
#import "Check.h"
#import <Metal/Metal.h>

#define KEPT(o) ({ NSError *e_ = nil; id k_ = [NSKeyedUnarchiver unarchivedObjectOfClass:[o class] fromData:[NSKeyedArchiver archivedDataWithRootObject:(o) requiringSecureCoding:YES error:&e_] error:&e_]; if (!k_) NSLog(@"%@", e_); k_; })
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
static SCNGeometryElement *element(NSData *d, SCNGeometryPrimitiveType type, NSInteger count, NSInteger width) { return [SCNGeometryElement geometryElementWithData:d primitiveType:type primitiveCount:count bytesPerIndex:width]; }
#define BYTES(type, ...) ({ type b_[] = {__VA_ARGS__}; [NSData dataWithBytes:b_ length:sizeof b_]; })
static SCNGeometrySource *points(int count, SCNVector3 *p) { return [SCNGeometrySource geometrySourceWithVertices:p count:count]; }

static void indexes(void) {
  SCNVector3 p[12];
  for (int i = 0; i < 3; i++)  // three squares beside each other
    for (int k = 0; k < 4; k++) p[i * 4 + k] = SCNVector3Make(-4 + 3 * i + 2 * (k == 1 || k == 2), k > 1, 0);
  SCNGeometrySource *v = points(12, p);
  for (int width = -1; width < 4; width++) {
    if (width == 1 || width == 2) continue;
    SCNScene *s = flat(NULL);
    [s.rootNode addChildNode:plain([SCNGeometry geometryWithSources:@[v] elements:@[element([NSMutableData dataWithLength:3000], SCNGeometryPrimitiveTypeTriangles, 1000, width)]], UIColor.redColor)];
    CHECK(taken(s, 0) != nil);
  }
  // polygons: the counts of sides come first, also when a range takes some of the faces
  SCNGeometryElement *e = element(BYTES(uint16_t, 4, 4, 4, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11), SCNGeometryPrimitiveTypePolygon, 3, 2);
  e.primitiveRange = NSMakeRange(0, 2);
  SCNGeometry *g = [SCNGeometry geometryWithSources:@[v] elements:@[e]];
  for (int kept = 0; kept < 2; kept++) {
    SCNScene *s = flat(NULL);
    [s.rootNode addChildNode:plain(kept ? KEPT(g) : g, UIColor.redColor)];
    UIImage *i = taken(s, 0);
    DOT(i, 40, 90, UIColor.redColor), DOT(i, 100, 90, UIColor.redColor), DOT(i, 160, 90, UIColor.clearColor);
  }
  // and when each corner has an index for the places and one for the colors
  float colors[] = {1, 0, 0, 0, 1, 0};
  SCNGeometrySource *c = [SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:colors length:sizeof colors] semantic:SCNGeometrySourceSemanticColor vectorCount:2 floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:0 dataStride:12];
  for (int apart = 0; apart < 2; apart++) {
    e = [SCNGeometryElement geometryElementWithData:apart ? BYTES(uint8_t, 4, 4, 0, 1, 2, 3, 4, 5, 6, 7, 0, 0, 0, 0, 1, 1, 1, 1) : BYTES(uint8_t, 4, 4, 0, 0, 1, 0, 2, 0, 3, 0, 4, 1, 5, 1, 6, 1, 7, 1)
                                      primitiveType:SCNGeometryPrimitiveTypePolygon primitiveCount:2 indicesChannelCount:2 interleavedIndicesChannels:!apart bytesPerIndex:1];
    SCNScene *s = flat(NULL);
    [s.rootNode addChildNode:plain([SCNGeometry geometryWithSources:@[v, c] elements:@[e] sourceChannels:@[@0, @1]], UIColor.whiteColor)];
    UIImage *i = taken(s, 0);
    DOT(i, 40, 90, UIColor.redColor), DOT(i, 100, 90, UIColor.greenColor);
  }
  // more than one line through a mesh can store: the nearest is still the first
  SCNNode *row = [SCNNode node];
  for (int i = 0; i < 300; i++) {
    SCNNode *n = plain([SCNBox boxWithWidth:1 height:1 length:.5 chamferRadius:0], UIColor.redColor);
    n.position = SCNVector3Make(0, 0, i);
    [row addChildNode:n];
  }
  SCNNode *hidden = [SCNNode node], *flat1 = [row flattenedClone];
  NSArray<SCNHitTestResult *> *hits = [flat1 hitTestWithSegmentFromPoint:SCNVector3Make(.1, .2, 400) toPoint:SCNVector3Make(.1, .2, -1) options:nil];
  NEED(hits.count >= 1);
  NEAR(hits[0].worldCoordinates.z, 299.25, .01);
  // what a hidden node holds is not seen, and not in a flat copy
  SCNNode *inside = plain([SCNBox boxWithWidth:9 height:1 length:1 chamferRadius:0], UIColor.redColor), *all = plain([SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], UIColor.redColor);
  hidden.hidden = YES;
  [all addChildNode:hidden], [hidden addChildNode:inside];
  SCNVector3 low, high;
  CHECK([[all flattenedClone] getBoundingBoxMin:&low max:&high]);
  NEAR(high.x, .5, 1e-4);
}
static void nodes(void) {
  SCNNode *parent = [SCNNode node], *n = lit([SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], UIColor.redColor);
  [parent addChildNode:n];
  parent.eulerAngles = SCNVector3Make(0, 0, M_PI_2), parent.position = SCNVector3Make(3, 0, 0), n.position = SCNVector3Make(1, 0, 0);
  NEAR(n.presentationNode.worldOrientation.z, sin(M_PI_4), 1e-4);
  AT(n.presentationNode.worldPosition, 3, 1, 0, 1e-4);
  AT([n.presentationNode convertPosition:SCNVector3Make(1, 0, 0) toNode:nil], 3, 2, 0, 1e-4);
  NSArray<SCNHitTestResult *> *hits = [n.presentationNode hitTestWithSegmentFromPoint:SCNVector3Make(0, .2, 5) toPoint:SCNVector3Make(0, .2, -5) options:nil];
  NEED(hits.count == 1);
  AT(hits[0].worldCoordinates, 2.8, 1, .5, 1e-4);
  // archives keep the pivot
  n.pivot = SCNMatrix4MakeTranslation(0, 1, 0), n.position = SCNVector3Zero, n.scale = SCNVector3Make(2, 2, 2);
  SCNNode *kept = KEPT(n);
  NEED(kept != nil);
  NEAR(kept.pivot.m42, 1, 1e-6), AT(kept.position, 0, 0, 0, 1e-6), AT(kept.scale, 2, 2, 2, 1e-6), AT([kept convertPosition:SCNVector3Zero toNode:nil], 0, -2, 0, 1e-5);
  // an action that takes all away also stops those that come after it in the same frame
  SCNScene *s = [SCNScene scene];
  SCNNode *a = [SCNNode node];
  [s.rootNode addChildNode:a];
  __block int done = 0;
  [a runAction:[SCNAction runBlock:^(SCNNode *m) { [m removeAllActions]; }]];
  [a runAction:[SCNAction moveByX:5 y:0 z:0 duration:0] completionHandler:^{ done++; }];
  SCNRenderer *r = film(s);
  run(r, 1, .2);
  AT(a.position, 0, 0, 0, 0), CHECK(!done && !a.hasActions);
  // an end value stays, also when the animation has shown another one in the same frame
  CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position"];
  move.toValue = [NSValue valueWithSCNVector3:SCNVector3Make(0, 4, 0)], move.duration = .1;
  SCNAnimation *slide = [SCNAnimation animationWithCAAnimation:move];
  slide.appliedOnCompletion = YES, slide.fillsForward = YES, slide.removedOnCompletion = NO;
  [a addAnimation:slide forKey:@"slide"];
  r = film(s);
  run(r, 1, .5);
  AT(a.position, 0, 4, 0, 1e-4);
  [a removeAllAnimations];
  AT(a.presentationNode.position, 0, 4, 0, 1e-4);
  // changes from another thread while frames are made
  dispatch_group_t group = dispatch_group_create();
  dispatch_group_async(group, dispatch_get_global_queue(0, 0), ^{
    for (int i = 0; i < 3000; i++) @autoreleasepool {
      SCNNode *m = [SCNNode node];
      [s.rootNode addChildNode:m], [m runAction:[SCNAction moveByX:1 y:0 z:0 duration:.01]], [m removeFromParentNode];
    }
  });
  run(r, 2, 3);
  dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
  NEAR(s.rootNode.childNodes.count, 1, 0);
}
static void references(void) {
  NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"itself.scn"]], *v = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"outer.scn"]];
  SCNScene *inner = [SCNScene scene];
  SCNNode *leaf = [SCNNode node];
  leaf.name = @"leaf";
  [inner.rootNode addChildNode:leaf];
  CHECK([inner writeToURL:u options:nil delegate:nil progressHandler:nil]);
  SCNScene *outer = [SCNScene scene];
  SCNReferenceNode *n = [SCNReferenceNode referenceNodeWithURL:u];
  [outer.rootNode addChildNode:n], [n load];
  CHECK(n.loaded && [outer writeToURL:v options:nil delegate:nil progressHandler:nil]);
  int (^leaves)(SCNScene *) = ^(SCNScene *s) { return (int)[s.rootNode childNodesPassingTest:^BOOL(SCNNode *m, BOOL *stop) { return [m.name isEqual:@"leaf"]; }].count; };
  NEAR(leaves([SCNScene sceneWithURL:v options:nil error:NULL]), 1, 0);
  [inner.rootNode addChildNode:[SCNReferenceNode referenceNodeWithURL:u]];  // now the file names itself
  CHECK([inner writeToURL:u options:nil delegate:nil progressHandler:nil]);
  CHECK([SCNScene sceneWithURL:u options:nil error:NULL] != nil);
}
@interface Counts : NSObject <SCNPhysicsContactDelegate>
@property(nonatomic) int began, ended;
@end
@implementation Counts
- (void)physicsWorld:(SCNPhysicsWorld *)w didBeginContact:(SCNPhysicsContact *)c { _began++; }
- (void)physicsWorld:(SCNPhysicsWorld *)w didEndContact:(SCNPhysicsContact *)c { _ended++; }
@end
static SCNGeometry *block(float bottom, float top, float away) {  // a box whose origin is not its middle
  SCNVector3 p[8];
  for (int i = 0; i < 8; i++) p[i] = SCNVector3Make(away + (i & 1 ? .5 : -.5), i & 2 ? top : bottom, i & 4 ? .5 : -.5);
  return [SCNGeometry geometryWithSources:@[points(8, p)] elements:@[element(BYTES(uint8_t, 0, 2, 3, 0, 3, 1, 4, 5, 7, 4, 7, 6, 0, 4, 6, 0, 6, 2, 1, 3, 7, 1, 7, 5, 2, 6, 7, 2, 7, 3, 0, 1, 5, 0, 5, 4), SCNGeometryPrimitiveTypeTriangles, 12, 1)]];
}
static void solids(void) {
  // a body whose origin is on its bottom, on a floor of triangles; and one far from its origin
  SCNScene *s = [SCNScene scene];
  SCNPlane *plane = [SCNPlane planeWithWidth:20 height:20];
  SCNNode *floor = solid(s, plane, SCNVector3Zero, [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeStatic shape:[SCNPhysicsShape shapeWithGeometry:plane options:@{SCNPhysicsShapeTypeKey : SCNPhysicsShapeTypeConcavePolyhedron}]]);
  floor.eulerAngles = SCNVector3Make(-M_PI_2, 0, 0);
  SCNNode *foot = solid(s, block(0, 2, 0), SCNVector3Make(0, .3, 0), [SCNPhysicsBody dynamicBody]);
  SCNNode *far = solid(s, block(-.5, .5, 100), SCNVector3Make(-95, 1, 0), [SCNPhysicsBody dynamicBody]);
  far.physicsBody.centerOfMassOffset = SCNVector3Make(100, 0, 0);
  foot.physicsBody.restitution = far.physicsBody.restitution = 0;
  run(film(s), 1, 3);
  NEAR(foot.presentationNode.position.y, 0, .05), NEAR(far.presentationNode.position.y, .5, .05);
  NEAR(fabs(far.presentationNode.orientation.w), 1, .01);
  // a node, its body and the shape made of the node do not hold each other
  __weak SCNNode *gone;
  @autoreleasepool {
    SCNNode *n = lit([SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], UIColor.redColor);
    n.physicsBody = [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeDynamic shape:[SCNPhysicsShape shapeWithNode:n options:nil]];
    gone = n;
    s = [SCNScene scene];
    [s.rootNode addChildNode:n];
    run(film(s), 1, .1);
    [n removeFromParentNode], s = nil;
  }
  CHECK(!gone);
  // a floor that no longer holds
  for (int way = 0; way < 2; way++) {
    s = [SCNScene scene];
    SCNNode *trap = solid(s, [SCNBox boxWithWidth:4 height:1 length:4 chamferRadius:0], SCNVector3Zero, [SCNPhysicsBody staticBody]);
    SCNNode *box = solid(s, [SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], SCNVector3Make(1, 1, 0), [SCNPhysicsBody dynamicBody]);
    SCNRenderer *r = film(s);
    double t = run(r, 1, 3);
    CHECK(box.physicsBody.isResting);
    if (way) trap.physicsBody.physicsShape = [SCNPhysicsShape shapeWithGeometry:[SCNBox boxWithWidth:.5 height:1 length:.5 chamferRadius:0] options:nil];
    else trap.physicsBody.categoryBitMask = 0;
    run(r, t, 1);
    CHECK(box.presentationNode.position.y < -1);
  }
  // a force lasts for the whole frame, however many steps that has
  s = [SCNScene scene];
  SCNNode *hover = solid(s, [SCNSphere sphereWithRadius:.5], SCNVector3Zero, [SCNPhysicsBody dynamicBody]);
  hover.physicsBody.damping = 0;
  SCNRenderer *r = film(s);
  for (int i = 1; i <= 30; i++) [hover.physicsBody applyForce:SCNVector3Make(0, 9.8, 0) impulse:NO], [r updateAtTime:1 + i / 30.];
  NEAR(hover.presentationNode.position.y, 0, .1);
  // a question to the world before the step does not take the speed of what the app moves
  s = [SCNScene scene], s.physicsWorld.gravity = SCNVector3Zero;
  SCNNode *bat = solid(s, [SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], SCNVector3Make(-3, 0, 0), [SCNPhysicsBody kinematicBody]);
  SCNNode *ball = solid(s, [SCNSphere sphereWithRadius:.5], SCNVector3Zero, [SCNPhysicsBody dynamicBody]);
  ball.physicsBody.damping = 0, ball.physicsBody.restitution = 1;
  r = film(s);
  for (int i = 1; i <= 60; i++) {
    if (i < 45) bat.position = SCNVector3Make(-3 + i * .05, 0, 0);
    [s.physicsWorld rayTestWithSegmentFromPoint:SCNVector3Make(9, 9, 9) toPoint:SCNVector3Make(9, -9, 9) options:nil];
    [r updateAtTime:1 + i / 60.];
  }
  CHECK(ball.physicsBody.velocity.x > 2.5);
  // two nodes with one field: each attracts from where it is
  s = [SCNScene scene], s.physicsWorld.gravity = SCNVector3Zero;
  SCNNode *pull = [SCNNode node];
  pull.physicsField = [SCNPhysicsField radialGravityField], pull.physicsField.strength = 5;
  [s.rootNode addChildNode:pull];
  SCNNode *other = [pull clone];
  other.position = SCNVector3Make(1000, 0, 0);
  [s.rootNode addChildNode:other];
  SCNNode *stone = solid(s, [SCNSphere sphereWithRadius:.1], SCNVector3Make(0, 2, 0), [SCNPhysicsBody dynamicBody]);
  run(film(s), 1, .5);
  CHECK(stone.physicsBody.velocity.y < -.3 && fabs(stone.physicsBody.velocity.x) < .1);
  // something that the app moves comes near and does not touch; it then touches, and turns away
  s = [SCNScene scene], s.physicsWorld.gravity = SCNVector3Zero;
  Counts *c = [Counts new];
  s.physicsWorld.contactDelegate = c;
  SCNNode *wall = solid(s, [SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0], SCNVector3Zero, [SCNPhysicsBody staticBody]);
  SCNNode *bar = solid(s, [SCNBox boxWithWidth:4 height:.2 length:.2 chamferRadius:0], SCNVector3Make(2.52, 0, 0), [SCNPhysicsBody kinematicBody]);
  wall.physicsBody.contactTestBitMask = bar.physicsBody.contactTestBitMask = SCNPhysicsCollisionCategoryAll;
  r = film(s);
  double t = run(r, 1, .3);
  NEAR(c.began, 0, 0);
  bar.position = SCNVector3Make(2.3, 0, 0);
  t = run(r, t, .3);
  NEAR(c.began, 1, 0), NEAR(c.ended, 0, 0);
  for (int i = 1; i <= 30; i++) bar.eulerAngles = SCNVector3Make(0, 0, i * M_PI / 60), t = run(r, t, 1 / 60.);
  NEAR(c.ended, 1, 0);
}
static void sparks(void) {
  // particles that leave others when they die, and a system for one time
  SCNScene *s = flat(NULL);
  s.background.contents = UIColor.blackColor;
  SCNParticleSystem *one = [SCNParticleSystem particleSystem], *next = [SCNParticleSystem particleSystem];
  one.birthRate = 50, one.emissionDuration = .1, one.particleLifeSpan = .1, one.loops = NO, one.particleSize = .3, one.particleColor = UIColor.redColor;
  next.birthRate = 50, next.emissionDuration = .1, next.particleLifeSpan = 5, next.loops = NO, next.particleSize = 1, next.particleColor = UIColor.greenColor, next.lightingEnabled = NO, next.affectedByPhysicsFields = YES;
  one.systemSpawnedOnDying = next;
  [s addParticleSystem:one withTransform:SCNMatrix4Identity];
  NEAR(s.particleSystems.count, 1, 0);
  SCNRenderer *r = film(s);
  double t = run(r, 1, .5);
  UIImage *p = [r snapshotAtTime:t withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone];
  saved(p, @"spawned");
  CHECK(light(p, 100, 100) > .2);
  t = run(r, t, 8);
  NEAR(s.particleSystems.count, 0, 0);
}
static NSString *with(NSString *what) { return [NSString stringWithFormat:@"<?xml version='1.0'?><COLLADA version='1.4.1'>%@</COLLADA>", what]; }
static SCNScene *load(NSString *text) { return [[SCNSceneSource sceneSourceWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:nil] sceneWithOptions:nil error:NULL]; }
static void broken(void) {
  NSString *scene = @"<library_visual_scenes><visual_scene id='v'><node id='n'>%@</node></visual_scene></library_visual_scenes><scene><instance_visual_scene url='#v'/></scene>";
  NSString *source = @"<source id='p'><float_array id='a' count='9'>0 0 0 2 0 0 0 2 0</float_array>%@</source>";
  NSString *mesh = @"<library_geometries><geometry id='g'><mesh>%@<vertices id='w'><input semantic='POSITION' source='#p'/></vertices><triangles count='1' %@><input semantic='VERTEX' source='#w' offset='0'/><p>0 1 2</p></triangles></mesh></geometry></library_geometries>";
  NSString *full = [NSString stringWithFormat:source, @"<technique_common><accessor source='#a' count='3' stride='3'><param type='float'/><param type='float'/><param type='float'/></accessor></technique_common>"];
  NSString *use = [NSString stringWithFormat:scene, @"<instance_geometry url='#g'/>"];
  for (int i = 0; i < 2; i++) {  // without a unit; the material has no name, or one that is nowhere
    SCNScene *s = load(with([[NSString stringWithFormat:mesh, full, i ? @"material='none'" : @""] stringByAppendingString:use]));
    SCNNode *n = [s.rootNode childNodesPassingTest:^BOOL(SCNNode *m, BOOL *stop) { return m.geometry != nil; }].firstObject;
    NEED(n != nil);
    CHECK(n.geometry.geometryElements[0].primitiveCount == 1 && n.geometry.firstMaterial);
  }
  NSString *parts[] = {
      @"", @"<asset/>", [NSString stringWithFormat:scene, @"<instance_geometry url='#none'/><instance_light url='#none'/><instance_camera/><instance_controller url='#none'/><instance_node url='#none'/>"],
      [[NSString stringWithFormat:mesh, [NSString stringWithFormat:source, @""], @""] stringByAppendingString:use],
      [[NSString stringWithFormat:mesh, [NSString stringWithFormat:source, @"<technique_common><accessor source='#a' count='3'/></technique_common>"], @""] stringByAppendingString:use],
      [[NSString stringWithFormat:mesh, @"", @""] stringByAppendingString:use],
      [@"<library_lights><light id='l'/></library_lights><library_cameras><camera id='c'/><camera id='d'><optics/></camera></library_cameras>" stringByAppendingFormat:scene, @"<instance_light url='#l'/><instance_camera url='#c'/><instance_camera url='#d'/>"],
      [@"<library_controllers><controller id='k'><skin source='#none'/></controller><controller id='m'><morph source='#none'><targets/></morph></controller><controller id='e'/></library_controllers>"
          stringByAppendingFormat:scene, @"<instance_controller url='#k'/><instance_controller url='#m'/><instance_controller url='#e'/>"],
      [@"<library_effects><effect id='f'><profile_COMMON><technique><phong><diffuse><texture texture='none'/></diffuse></phong></technique></profile_COMMON></effect></library_effects><library_materials><material id='m'><instance_effect url='#f'/></material><material id='o'/></library_materials>"
          stringByAppendingString:[[NSString stringWithFormat:mesh, full, @"material='m'"] stringByAppendingString:use]],
      [@"<library_animations><animation id='x'><sampler id='s'><input semantic='INPUT' source='#none'/></sampler><channel source='#s' target='n/a'/><channel source='#none' target='none'/><channel/></animation></library_animations>" stringByAppendingFormat:scene, @""],
  };
  for (int i = 0; i < 10; i++) load(with(parts[i]));
  NSString *texts[] = {@"<", @"<?xml version='1.0'", @"<!-- -->", @"<a/>", @"<COLLADA"};
  for (int i = 0; i < 5; i++) CHECK(!load(texts[i]));
}
static void drawn(void) {
  // a scene that stands still is not drawn again and again, also with a shadow and a camera that finds its range
  SCNNode *eye;
  SCNScene *s = flat(&eye);
  eye.camera.automaticallyAdjustsZRange = YES;
  solid(s, [SCNBox boxWithWidth:2 height:2 length:2 chamferRadius:0], SCNVector3Zero, nil);
  SCNNode *lamp = [SCNNode node], *sun = [SCNNode node];
  lamp.light = [SCNLight light], lamp.light.type = SCNLightTypeSpot, lamp.light.castsShadow = YES, lamp.position = SCNVector3Make(0, 0, 9);
  sun.light = [SCNLight light], sun.light.type = SCNLightTypeDirectional, sun.light.castsShadow = YES, sun.light.automaticallyAdjustsShadowProjection = NO;
  [s.rootNode addChildNode:lamp], [s.rootNode addChildNode:sun];
  stage.backgroundColor = UIColor.blackColor, stage.scene = s, stage.playing = NO;
  void (^wait)(double) = ^(double seconds) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (until.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
  };
  wait(.3);
  __block int count = 0;
  id seen = [NSNotificationCenter.defaultCenter addObserverForName:nil object:nil queue:nil usingBlock:^(NSNotification *n) { if ([n.name hasPrefix:@"ApxSCN"]) count++; }];
  wait(.3);
  [NSNotificationCenter.defaultCenter removeObserver:seen];
  CHECK(count <= 1);
  // without its scene the view is empty again
  CGFloat (^red)(void) = ^CGFloat {
    CGImageRef i = (__bridge CGImageRef)stage.layer.contents;
    CGFloat r = -1;
    if (i) [dot([UIImage imageWithCGImage:i], CGImageGetWidth(i) / 2., CGImageGetHeight(i) / 2.) getRed:&r green:NULL blue:NULL alpha:NULL];
    return r;
  };
  CHECK(red() > .1);
  stage.scene = nil;
  wait(.2);
  CHECK(red() < .1);
}
static void samples(void) {
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  NEED(device != nil);
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:100 height:50 mipmapped:NO];
  d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
  id<MTLTexture> t = [device newTextureWithDescriptor:d];
  d.textureType = MTLTextureType2DMultisample, d.sampleCount = 4, d.storageMode = MTLStorageModePrivate;
  MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
  pass.colorAttachments[0].texture = [device newTextureWithDescriptor:d], pass.colorAttachments[0].resolveTexture = t;
  pass.colorAttachments[0].loadAction = MTLLoadActionClear, pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1), pass.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve;
  SCNScene *s = flat(NULL);
  [s.rootNode addChildNode:plain([SCNBox boxWithWidth:4 height:4 length:4 chamferRadius:0], UIColor.redColor)];
  SCNRenderer *r = [SCNRenderer rendererWithDevice:device options:nil];
  r.scene = s;
  id<MTLCommandBuffer> b = [[device newCommandQueue] commandBuffer];
  [r renderAtTime:0 viewport:CGRectMake(0, 0, 100, 50) commandBuffer:b passDescriptor:pass];
  [b commit], [b waitUntilCompleted];
  uint8_t p[4] = {0};
  [t getBytes:p bytesPerRow:4 fromRegion:MTLRegionMake2D(50, 25, 1, 1) mipmapLevel:0];
  CHECK(p[0] < 5 && p[2] > 250);
}
void odd(void) { indexes(), nodes(), references(), solids(), sparks(), broken(), drawn(), samples(); }
