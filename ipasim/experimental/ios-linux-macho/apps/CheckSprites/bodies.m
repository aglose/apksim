// Bodies: gravity, impulses, what touches, joints, fields and questions about a place.
#import "Check.h"

@interface Judge : NSObject <SKPhysicsContactDelegate>
@property int begun, ended;
@property(strong) SKPhysicsContact *last;
@end
@implementation Judge
- (void)didBeginContact:(SKPhysicsContact *)c { self.begun++, self.last = c; }
- (void)didEndContact:(SKPhysicsContact *)c { self.ended++; }
@end

static SKScene *scene;
static SKNode *put(SKPhysicsBody *b, double x, double y) {
  SKNode *n = [SKNode node];
  n.position = CGPointMake(x, y);
  n.physicsBody = b;
  [scene addChild:n];
  return n;
}
static void fresh(double gravity) {
  scene = [SKScene sceneWithSize:CGSizeMake(200, 200)];
  scene.physicsWorld.gravity = CGVectorMake(0, gravity);
  [stage presentScene:scene];
}
static void pass(double seconds) {
  __block BOOL done = NO;
  [scene runAction:[SKAction waitForDuration:seconds] completion:^{ done = YES; }];
  waits(^{ return done; });
}
static vector_float3 felt(float x) { return [scene.physicsWorld sampleFieldsAt:(vector_float3){x, 0, 0}]; }
#define BOX(w, h) [SKPhysicsBody bodyWithRectangleOfSize:CGSizeMake(w, h)]

void bodies(void) {
  SKPhysicsBody *b = BOX(150, 300);
  NEAR(b.area, 2, 1e-9), NEAR(b.mass, 2, 1e-9);
  b.mass = 4;
  NEAR(b.density, 2, 1e-9);
  NEAR([SKPhysicsBody bodyWithCircleOfRadius:150].area, M_PI, 1e-6);
  CHECK(b.dynamic && b.affectedByGravity && b.allowsRotation && b.collisionBitMask == UINT32_MAX && !b.contactTestBitMask);
  CHECK(![SKPhysicsBody bodyWithEdgeLoopFromRect:CGRectMake(0, 0, 10, 10)].dynamic);

  // Falling on the ground, and coming to rest there
  fresh(-9.8);
  SKNode *ground = put([SKPhysicsBody bodyWithEdgeFromPoint:CGPointMake(-500, 0) toPoint:CGPointMake(500, 0)], 0, 20);
  SKNode *box = put(BOX(20, 20), 100, 150), *ball = put([SKPhysicsBody bodyWithCircleOfRadius:10], 50, 100);
  ground.physicsBody.restitution = box.physicsBody.restitution = ball.physicsBody.restitution = 0;
  Judge *judge = [Judge new];
  scene.physicsWorld.contactDelegate = judge;
  ground.physicsBody.categoryBitMask = 2, box.physicsBody.contactTestBitMask = 2;
  NEED(waits(^{ return box.physicsBody.resting; }));
  NEAR(box.position.y, 30, .6), NEAR(box.position.x, 100, .5), NEAR(ball.position.y, 30, 1), NEAR(ground.position.y, 20, 0);
  CHECK(judge.begun == 1 && judge.ended == 0 && judge.last.collisionImpulse > 0);
  NEAR(judge.last.contactPoint.y, 20, 2), NEAR(fabs(judge.last.contactNormal.dy), 1, .01);
  CHECK([box.physicsBody.allContactedBodies containsObject:ground.physicsBody]);
  // A jump: v * v / 2g high, a little less for the resistance of the air
  __block double top = 0;
  [box.physicsBody applyImpulse:CGVectorMake(0, box.physicsBody.mass * 500)];
  NEAR(box.physicsBody.velocity.dy, 500, 1e-3);
  NEED(waits(^{ top = MAX(top, box.position.y); return (BOOL)(judge.ended == 1 && judge.begun == 2); }));
  NEAR(top - 30, 500 * 500 / 2 / 1470., 6);

  // A stack does not fall over.
  fresh(-9.8);
  put([SKPhysicsBody bodyWithEdgeFromPoint:CGPointMake(-500, 0) toPoint:CGPointMake(500, 0)], 0, 0);
  NSMutableArray<SKNode *> *stack = [NSMutableArray new];
  for (int i = 0; i < 5; i++) [stack addObject:put(BOX(20, 20), 100, 10 + 21 * i)];
  pass(1.5);
  for (int i = 0; i < 5; i++) NEAR(stack[i].position.y, 10 + 20 * i, 2), NEAR(stack[i].position.x, 100, 4);  // it may lean a little

  // Masks: one that passes through, one that is not moved, one that only tells.
  fresh(0);
  judge = [Judge new];
  scene.physicsWorld.contactDelegate = judge;
  SKNode *wall = put(BOX(10, 100), 100, 100), *shot = put([SKPhysicsBody bodyWithCircleOfRadius:3], 20, 100), *ghost = put([SKPhysicsBody bodyWithCircleOfRadius:3], 20, 70);
  wall.physicsBody.categoryBitMask = 1, wall.physicsBody.collisionBitMask = 0;
  shot.physicsBody.categoryBitMask = ghost.physicsBody.categoryBitMask = 2, shot.physicsBody.collisionBitMask = 1, ghost.physicsBody.collisionBitMask = 0;
  ghost.physicsBody.contactTestBitMask = 1;
  for (SKNode *n in @[shot, ghost]) n.physicsBody.velocity = CGVectorMake(2000, 0), n.physicsBody.linearDamping = 0;
  shot.physicsBody.restitution = 1;
  NEED(waits(^{ return (BOOL)(shot.position.x < 0 && ghost.position.x > 200); }));
  NEAR(wall.position.x, 100, 0), NEAR(shot.physicsBody.velocity.dx, -2000, 50);
  CHECK(judge.begun == 1 && judge.ended == 1 && (judge.last.bodyA == ghost.physicsBody || judge.last.bodyB == ghost.physicsBody));

  // Two that meet share what they have.
  fresh(0);
  SKNode *a = put(BOX(20, 20), 50, 100), *c = put(BOX(20, 20), 100, 100);
  for (SKNode *n in @[a, c]) n.physicsBody.linearDamping = 0, n.physicsBody.restitution = 1, n.physicsBody.friction = 0;
  a.physicsBody.velocity = CGVectorMake(200, 0);
  NEED(waits(^{ return (BOOL)(c.position.x > 130); }));
  NEAR(a.physicsBody.velocity.dx, 0, 10), NEAR(c.physicsBody.velocity.dx, 200, 10);
  a.physicsBody.velocity = CGVectorMake(0, 0);
  [a.physicsBody applyImpulse:CGVectorMake(0, a.physicsBody.mass * 10) atPoint:CGPointMake(a.position.x + 5, a.position.y)];
  CHECK(a.physicsBody.angularVelocity > 0);
  pass(.1);
  CHECK(a.zRotation > 0 && a.position.y > 100);

  // Joints
  fresh(-9.8);
  SKNode *hook = put([SKPhysicsBody bodyWithCircleOfRadius:2], 100, 180), *bob = put([SKPhysicsBody bodyWithCircleOfRadius:5], 150, 180), *far = put(BOX(10, 10), 60, 180), *loose = put(BOX(10, 10), 40, 180);
  hook.physicsBody.dynamic = NO;
  SKPhysicsJointPin *pin = [SKPhysicsJointPin jointWithBodyA:hook.physicsBody bodyB:bob.physicsBody anchor:hook.position];
  [scene.physicsWorld addJoint:pin];
  SKPhysicsJointLimit *rope = [SKPhysicsJointLimit jointWithBodyA:hook.physicsBody bodyB:far.physicsBody anchorA:hook.position anchorB:far.position];
  [scene.physicsWorld addJoint:rope];
  [scene.physicsWorld addJoint:[SKPhysicsJointFixed jointWithBodyA:far.physicsBody bodyB:loose.physicsBody anchor:loose.position]];
  CHECK(hook.physicsBody.joints.count == 2 && rope.maxLength == 40);
  __block double worst = 0, longest = 0, apart = 0;
  __block int frames = 0;
  waits(^{
    worst = MAX(worst, fabs(hypot(bob.position.x - 100, bob.position.y - 180) - 50));
    longest = MAX(longest, hypot(far.position.x - 100, far.position.y - 180));
    apart = MAX(apart, fabs(hypot(far.position.x - loose.position.x, far.position.y - loose.position.y) - 20));
    return (BOOL)(++frames > 100);
  });
  CHECK(bob.position.y < 175);
  NEAR(worst, 0, 1.5), NEAR(longest, 40, 1.5), NEAR(apart, 0, 1);
  [scene.physicsWorld removeAllJoints];
  NEED(waits(^{ return (BOOL)(bob.position.y < -100); }));
  fresh(0);
  SKNode *axle = put(BOX(10, 10), 100, 100), *wheel = put([SKPhysicsBody bodyWithCircleOfRadius:20], 100, 100);
  axle.physicsBody.dynamic = NO;
  pin = [SKPhysicsJointPin jointWithBodyA:wheel.physicsBody bodyB:axle.physicsBody anchor:axle.position];
  pin.shouldEnableLimits = YES, pin.lowerAngleLimit = -1, pin.upperAngleLimit = .5, pin.rotationSpeed = 3;
  [scene.physicsWorld addJoint:pin];
  pass(.8);
  NEAR(wheel.zRotation, .5, .05), NEAR(wheel.position.x, 100, .5);
  fresh(0);
  SKNode *rail = put(BOX(4, 4), 100, 100), *slider = put(BOX(10, 10), 100, 100), *post = put(BOX(4, 4), 20, 20), *spring = put(BOX(10, 10), 60, 20);
  rail.physicsBody.dynamic = post.physicsBody.dynamic = NO;
  SKPhysicsJointSliding *slide = [SKPhysicsJointSliding jointWithBodyA:slider.physicsBody bodyB:rail.physicsBody anchor:rail.position axis:CGVectorMake(1, 0)];
  slide.shouldEnableLimits = YES, slide.lowerDistanceLimit = -5, slide.upperDistanceLimit = 30;
  [scene.physicsWorld addJoint:slide];
  SKPhysicsJointSpring *coil = [SKPhysicsJointSpring jointWithBodyA:post.physicsBody bodyB:spring.physicsBody anchorA:post.position anchorB:spring.position];
  coil.frequency = 2, coil.damping = .3;
  [scene.physicsWorld addJoint:coil];
  slider.physicsBody.velocity = CGVectorMake(100, 80);
  spring.position = CGPointMake(90, 20);
  pass(2.5);
  NEAR(slider.position.x, 130, 1.5), NEAR(slider.position.y, 100, 1.5), NEAR(spring.position.x, 60, 3);

  // Fields
  fresh(0);
  SKNode *leaf = put([SKPhysicsBody bodyWithCircleOfRadius:5], 50, 100);
  SKFieldNode *wind = [SKFieldNode linearGravityFieldWithVector:(vector_float3){2, 0, 0}];
  wind.categoryBitMask = 1;
  [scene addChild:wind];
  leaf.physicsBody.fieldBitMask = 2;
  pass(.2);
  NEAR(leaf.position.x, 50, 0);
  leaf.physicsBody.fieldBitMask = 1;
  NEED(waits(^{ return (BOOL)(leaf.position.x > 60); }));
  NEAR(felt(0).x, 300, .1);
  wind.region = [[SKRegion alloc] initWithRadius:5];
  NEAR(felt(9).x, 0, 0);
  [wind removeFromParent];
  SKFieldNode *star = [SKFieldNode radialGravityField];
  star.position = CGPointMake(100, 100);
  [scene addChild:star];
  CHECK(felt(100).y > 0 && star.falloff == 2);

  // Compound bodies, edges of a path, bodies of pictures; asking what is where
  fresh(0);
  SKNode *pair = put([SKPhysicsBody bodyWithBodies:@[[SKPhysicsBody bodyWithRectangleOfSize:CGSizeMake(10, 10) center:CGPointMake(-20, 0)], [SKPhysicsBody bodyWithCircleOfRadius:5 center:CGPointMake(20, 0)]]], 100, 100);
  SKPhysicsWorld *w = scene.physicsWorld;
  SAME([w bodyAtPoint:CGPointMake(80, 100)], pair.physicsBody);
  SAME([w bodyAtPoint:CGPointMake(100, 100)], nil);
  pair.zRotation = M_PI_2;
  SAME([w bodyAtPoint:CGPointMake(100, 80)], pair.physicsBody);
  SKNode *frame = put([SKPhysicsBody bodyWithEdgeLoopFromRect:CGRectMake(0, 0, 200, 200)], 0, 0);
  NSMutableArray *met = [NSMutableArray new];
  [w enumerateBodiesAlongRayStart:CGPointMake(100, 10) end:CGPointMake(100, 300) usingBlock:^(SKPhysicsBody *b, CGPoint p, CGVector n, BOOL *stop) { [met addObject:@[b.node, @(p.y), @(n.dy)]]; }];
  CHECK(met.count == 2 && met[0][0] == pair && met[1][0] == frame);
  if (met.count == 2) NEAR([met[0][1] doubleValue], 75, .3), NEAR([met[0][2] doubleValue], -1, .01), NEAR([met[1][1] doubleValue], 200, .01);
  SAME([w bodyAlongRayStart:CGPointMake(10, 10) end:CGPointMake(20, 20)], nil);
  SAME([w bodyInRect:CGRectMake(90, 110, 20, 4)], nil);
  SAME([w bodyInRect:CGRectMake(90, 110, 20, 10)], pair.physicsBody);
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1;
  UIImage *disc = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(64, 64) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [UIColor.redColor setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 64, 64)] fill];
  }];
  NEAR([SKPhysicsBody bodyWithTexture:[SKTexture textureWithImage:disc] size:CGSizeMake(300, 300)].area, M_PI, .15);
  UIBezierPath *corner = [UIBezierPath new];
  [corner moveToPoint:CGPointZero], [corner addLineToPoint:CGPointMake(150, 0)], [corner addLineToPoint:CGPointMake(0, 150)], [corner closePath];
  NEAR([SKPhysicsBody bodyWithPolygonFromPath:corner.CGPath].area, .5, 1e-6);
}
