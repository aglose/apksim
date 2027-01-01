// Agents in space, the net over an area, and the components that hold a node of SpriteKit or SceneKit.
#import "Check.h"
#import <GameplayKit/GameplayKit.h>
#import <SceneKit/SceneKit.h>
#import <SpriteKit/SpriteKit.h>

static double apart(vector_float3 a, vector_float3 b) { return simd_distance(a, b); }
static GKAgent3D *flyer(vector_float3 p, GKGoal *g) {
  GKAgent3D *a = [GKAgent3D new];
  a.position = p, a.maxSpeed = 10, a.maxAcceleration = 40;
  if (g) a.behavior = [GKBehavior behaviorWithGoal:g weight:1];
  return a;
}
static void fly(GKAgent3D *a, double seconds, void (^each)(void)) {
  for (int i = 0; i < seconds * 60; i++) {
    [a updateWithDeltaTime:1 / 60.];
    if (each) each();
  }
}
static BOOL turns(matrix_float3x3 m) {  // it only rotates: three unit vectors square to each other
  return fabs(simd_length(m.columns[0]) - 1) < 1e-4 && fabs(simd_length(m.columns[1]) - 1) < 1e-4 && simd_distance(simd_cross(m.columns[0], m.columns[1]), m.columns[2]) < 1e-4;
}

void flyers(void) {
  vector_float3 none = {0, 0, 0};
  GKAgent3D *mark = flyer((vector_float3){20, 30, 40}, nil), *a = flyer(none, [GKGoal goalToSeekAgent:mark]);
  CHECK(!a.rightHanded && turns(a.rotation) && apart(a.velocity, none) == 0);
  __block double least = 1e9;
  fly(a, 1, nil);
  // On the straight line to the mark, as fast as it may, and looking there.
  vector_float3 way = simd_normalize(mark.position);
  CHECK(a.speed > 9 && a.speed < 10.001 && apart(a.position, way * simd_length(a.position)) < .01);
  CHECK(apart(a.velocity, way * a.speed) < .01 && turns(a.rotation) && apart(a.rotation.columns[2], way) < 1e-3);
  fly(a, 8, ^{ least = MIN(least, apart(a.position, mark.position)); });
  CHECK(least < 1);

  // One that is right-handed looks along the other end of its axis, and goes the same way.
  GKAgent3D *right = flyer(none, [GKGoal goalToSeekAgent:mark]);
  right.rightHanded = YES;
  fly(right, 1, nil);
  CHECK(apart(right.velocity, way * right.speed) < .01 && turns(right.rotation) && apart(right.rotation.columns[2], -way) < 1e-3);
  GKAgent3D *straight = flyer(none, nil);
  straight.speed = 3;
  CHECK(apart(straight.velocity, (vector_float3){0, 0, 3}) < 1e-5);
  straight.rotation = (matrix_float3x3){{{0, 0, -1}, {0, 1, 0}, {1, 0, 0}}};
  CHECK(apart(straight.velocity, (vector_float3){3, 0, 0}) < 1e-5);

  // Straight up, where no side is the upper one.
  GKAgent3D *star = flyer((vector_float3){0, 50, 0}, nil), *up = flyer(none, [GKGoal goalToSeekAgent:star]);
  fly(up, 2, nil);
  CHECK(up.position.y > 10 && turns(up.rotation));

  // A ball in the way; one that lies beside it in height only is none.
  GKSphereObstacle *ball = [GKSphereObstacle obstacleWithRadius:4], *high = [GKSphereObstacle obstacleWithRadius:4];
  ball.position = (vector_float3){0, 0, 25}, high.position = (vector_float3){0, 0, 60};
  GKAgent3D *end = flyer((vector_float3){0, 0, 50}, nil), *careful = flyer(none, nil);
  careful.behavior = [GKBehavior behaviorWithGoals:@[[GKGoal goalToSeekAgent:end], [GKGoal goalToAvoidObstacles:@[ball] maxPredictionTime:1]] andWeights:@[@1, @5]];
  __block double near = 1e9;
  least = 1e9;
  fly(careful, 12, ^{ near = MIN(near, apart(careful.position, ball.position)), least = MIN(least, apart(careful.position, end.position)); });
  if (near < 4 || least > 3) NSLog(@"%g from the ball, %g from the end", near, least);
  CHECK(near > 4 && least < 3);
  GKAgent3D *under = flyer(none, nil);
  under.speed = 5, under.behavior = [GKBehavior behaviorWithGoal:[GKGoal goalToAvoidObstacles:@[high] maxPredictionTime:1] weight:1];
  fly(under, 1, nil);
  CHECK(apart(under.position, (vector_float3){0, 0, 5}) < .01);

  vector_float3 corners[] = {{0, 0, 0}, {20, 0, 0}, {20, 20, 0}, {20, 20, 20}};
  GKPath *path = [GKPath pathWithFloat3Points:corners count:4 radius:1 cyclical:NO];
  GKAgent3D *walker = flyer((vector_float3){0, 1, 0}, [GKGoal goalToFollowPath:path maxPredictionTime:.5 forward:YES]);
  fly(walker, 12, nil);
  if (apart(walker.position, corners[3]) > 2) NSLog(@"at %g %g %g", walker.position.x, walker.position.y, walker.position.z);
  CHECK(apart(walker.position, corners[3]) < 2);
  GKAgent3D *lost = flyer(none, [GKGoal goalToWander:5]);
  fly(lost, 3, nil);
  CHECK(lost.speed > 1 && lost.speed < 6 && turns(lost.rotation) && fabs(lost.position.y) > 1e-3);

  // The node goes with the agent, and the entity is known to the node.
  SCNNode *node = [SCNNode node];
  node.position = SCNVector3Make(1, 2, 3);
  GKSCNNodeComponent *shown = [[GKSCNNodeComponent alloc] initWithNode:node];
  GKAgent3D *mind = flyer(none, [GKGoal goalToSeekAgent:mark]);
  mind.delegate = shown;
  GKEntity *entity = [GKEntity entity];
  [entity addComponent:shown], [entity addComponent:mind];
  CHECK(shown.node == node && node.entity == entity);
  [entity updateWithDeltaTime:1 / 60.];
  CHECK(apart(mind.position, (vector_float3){1, 2, 3}) < 1 && apart(node.simdPosition, mind.position) < 1e-5);
  for (int i = 0; i < 60; i++) [entity updateWithDeltaTime:1 / 60.];
  CHECK(apart(node.simdPosition, mind.position) < 1e-4 && apart(node.simdPosition, (vector_float3){1, 2, 3}) > 5);
  CHECK(apart(simd_act(node.simdOrientation, (vector_float3){0, 0, 1}), mind.rotation.columns[2]) < 1e-3);
  [entity removeComponentForClass:GKSCNNodeComponent.class];
  CHECK(!node.entity);

  SKNode *sprite = [SKNode node];
  sprite.position = CGPointMake(5, 6);
  GKSKNodeComponent *flat = [GKSKNodeComponent componentWithNode:sprite];
  GKAgent2D *goal = [GKAgent2D new], *there = [GKAgent2D new];
  goal.position = (vector_float2){5, 100}, there.maxSpeed = 10, there.maxAcceleration = 40;
  there.behavior = [GKBehavior behaviorWithGoal:[GKGoal goalToSeekAgent:goal] weight:1], there.delegate = flat;
  for (int i = 0; i < 60; i++) [there updateWithDeltaTime:1 / 60.];
  CHECK(fabs(sprite.position.x - 5) < .01 && sprite.position.y > 10 && fabs(sprite.zRotation - M_PI_2) < .01);
}

@interface Spot : GKGraphNode2D
@end
@implementation Spot
@end
static GKPolygonObstacle *block(float x, float y, float w, float h) {
  vector_float2 p[] = {{x, y}, {x + w, y}, {x + w, y + h}, {x, y + h}};
  return [GKPolygonObstacle obstacleWithPoints:p count:4];
}
static BOOL clear(vector_float2 p, float x, float y, float w, float h, float by) { return p.x <= x - by + .01 || p.x >= x + w + by - .01 || p.y <= y - by + .01 || p.y >= y + h + by - .01; }
static double area(GKMeshGraph *g) {
  double sum = 0;
  for (NSUInteger i = 0; i < g.triangleCount; i++) {
    GKTriangle t = [g triangleAtIndex:i];
    vector_float3 a = t.points[1] - t.points[0], b = t.points[2] - t.points[0];
    sum += fabs(a.x * b.y - a.y * b.x) / 2;
  }
  return sum;
}

void meshes(void) {
  GKMeshGraph<Spot *> *g = [GKMeshGraph graphWithBufferRadius:2 minCoordinate:(vector_float2){0, 0} maxCoordinate:(vector_float2){100, 50} nodeClass:Spot.class];
  CHECK(!g.nodes.count && !g.triangleCount && g.bufferRadius == 2 && [g classForGenericArgumentAtIndex:0] == Spot.class);
  g.triangulationMode = GKMeshGraphTriangulationModeVertices;
  [g triangulate];
  NEAR(area(g), 5000, 1);
  CHECK(g.nodes.count > 100 && [g.nodes[0] isKindOfClass:Spot.class]);

  // A wall with a door above; nothing changes until it is parted again.
  GKPolygonObstacle *wall = block(48, 0, 4, 40);
  NSUInteger before = g.triangleCount;
  [g addObstacles:@[wall]];
  CHECK(g.triangleCount == before && g.obstacles.count == 1);
  [g triangulate];
  CHECK(area(g) < 5000 - 8 * 42 + 1 && area(g) > 5000 - 12 * 46);
  BOOL free = YES;
  for (Spot *n in g.nodes) free &= clear(n.position, 48, 0, 4, 40, 2);
  CHECK(free);
  Spot *a = [Spot nodeWithPoint:(vector_float2){10, 5}], *b = [Spot nodeWithPoint:(vector_float2){90, 5}];
  [g connectNodeUsingObstacles:a], [g connectNodeUsingObstacles:b];
  CHECK(a.connectedNodes.count && b.connectedNodes.count);
  NSArray<GKGraphNode2D *> *way = [g findPathFromNode:a toNode:b];
  float top = 0;
  for (GKGraphNode2D *n in way) top = MAX(top, n.position.y);
  CHECK(way.count > 4 && way.firstObject == a && way.lastObject == b && top >= 41.9);

  // Those of the app stay in the graph, and find the new net.
  GKPolygonObstacle *door = block(48, 38, 4, 12);
  [g addObstacles:@[door]], [g triangulate];
  CHECK([g.nodes containsObject:a] && a.connectedNodes.count && ![g findPathFromNode:a toNode:b].count);
  [g removeObstacles:@[wall, door]], [g triangulate];
  CHECK(!g.obstacles.count && [g findPathFromNode:a toNode:b].count > 4);
  NEAR(area(g), 5000, 1);

  // Where the nodes are.
  GKMeshGraph *small = [GKMeshGraph graphWithBufferRadius:0 minCoordinate:(vector_float2){-1, -1} maxCoordinate:(vector_float2){1, 1}];
  [small triangulate];
  NSUInteger triangles = small.triangleCount, corners = small.nodes.count;
  small.triangulationMode = GKMeshGraphTriangulationModeCenters, [small triangulate];
  CHECK(small.triangleCount == triangles && small.nodes.count == triangles);
  CHECK([small findPathFromNode:small.nodes.firstObject toNode:small.nodes.lastObject].count > 10);
  small.triangulationMode = GKMeshGraphTriangulationModeEdgeMidpoints, [small triangulate];
  CHECK(small.nodes.count == corners + triangles - 1);  // of any net without holes
  small.triangulationMode = GKMeshGraphTriangulationModeVertices | GKMeshGraphTriangulationModeCenters | GKMeshGraphTriangulationModeEdgeMidpoints, [small triangulate];
  CHECK(small.nodes.count == 2 * corners + 2 * triangles - 1);
  @try {
    [small triangleAtIndex:small.triangleCount];
    CHECK(!"a triangle that is not there");
  } @catch (NSException *e) { SAME(e.name, NSRangeException); }
  [small addObstacles:@[block(-3, -3, 6, 6)]], [small triangulate];
  CHECK(!small.nodes.count && !small.triangleCount);  // all of it lies in the obstacle

  // It is kept with its net, which the next triangulation replaces.
  GKMeshGraph *made = [GKMeshGraph graphWithBufferRadius:1 minCoordinate:(vector_float2){0, 0} maxCoordinate:(vector_float2){10, 10}];
  [made addObstacles:@[block(4, 4, 2, 2)]], [made triangulate];
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:made requiringSecureCoding:YES error:nil];
  GKMeshGraph *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:GKMeshGraph.class fromData:data error:nil];
  NSUInteger count = made.nodes.count;
  CHECK(kept.nodes.count == count && kept.triangleCount == made.triangleCount && kept.obstacles.count == 1 && kept.bufferRadius == 1);
  [kept triangulate];
  CHECK(kept.nodes.count == count);
}
