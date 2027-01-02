// Ways through graphs, trees of places, noise, what sprites give and get.
#import "Check.h"

static double length(NSArray<GKGraphNode2D *> *way) {
  double sum = 0;
  for (NSUInteger i = 1; i < way.count; i++) sum += hypot(way[i].position.x - way[i - 1].position.x, way[i].position.y - way[i - 1].position.y);
  return sum;
}
@interface Swamp : GKGridGraphNode
@end
@implementation Swamp  // dear to walk on
- (float)costToNode:(GKGraphNode *)n { return 10; }
@end
static int freed;
@interface Counted : GKGridGraphNode
@end
@implementation Counted
- (void)dealloc { freed++; }
@end
static GKPolygonObstacle *box(float x, float y, float w, float h) {
  vector_float2 p[] = {at(x, y), at(x + w, y), at(x + w, y + h), at(x, y + h)};
  return [GKPolygonObstacle obstacleWithPoints:p count:4];
}
void graphs(void) {
  GKGridGraph *g = [GKGridGraph graphFromGridStartingAt:cell(0, 0) width:5 height:5 diagonalsAllowed:NO];
  CHECK(g.nodes.count == 25 && g.gridWidth == 5 && [g nodeAtGridPosition:cell(2, 2)].connectedNodes.count == 4 && ![g nodeAtGridPosition:cell(5, 0)]);
  GKGridGraphNode *a = [g nodeAtGridPosition:cell(0, 0)], *b = [g nodeAtGridPosition:cell(4, 0)];
  CHECK([g findPathFromNode:a toNode:b].count == 5);
  NSMutableArray *wall = [NSMutableArray new];
  for (int y = 0; y < 4; y++) [wall addObject:[g nodeAtGridPosition:cell(2, y)]];
  [g removeNodes:wall];
  NSArray<GKGridGraphNode *> *way = [a findPathToNode:b];
  CHECK(way.count == 13 && way.firstObject == a && way.lastObject == b);  // four up, four across, four down
  BOOL steps = YES;
  for (NSUInteger i = 1; i < way.count; i++) steps &= abs(way[i].gridPosition.x - way[i - 1].gridPosition.x) + abs(way[i].gridPosition.y - way[i - 1].gridPosition.y) == 1;
  CHECK(steps);
  [g removeNodes:@[[g nodeAtGridPosition:cell(2, 4)]]];
  CHECK([a findPathToNode:b].count == 0);
  GKGridGraphNode *door = [GKGridGraphNode nodeWithGridPosition:cell(2, 0)];
  [g connectNodeToAdjacentNodes:door];
  CHECK(door.connectedNodes.count == 2 && [a findPathToNode:b].count == 5);
  GKGridGraphNode *next = [GKGridGraphNode nodeWithGridPosition:cell(2, 1)], *second = [GKGridGraphNode nodeWithGridPosition:cell(2, 1)];
  [g connectNodeToAdjacentNodes:next];
  CHECK([g nodeAtGridPosition:cell(2, 0)] == door && next.connectedNodes.count == 3 && [door.connectedNodes containsObject:next]);
  [g connectNodeToAdjacentNodes:second];
  CHECK([g nodeAtGridPosition:cell(2, 1)] == next);
  [g removeNodes:@[next, second]];
  CHECK(![g nodeAtGridPosition:cell(2, 1)] && door.connectedNodes.count == 2);
  GKGridGraph *slanted = [GKGridGraph graphFromGridStartingAt:cell(-2, -2) width:5 height:5 diagonalsAllowed:YES];
  CHECK([slanted nodeAtGridPosition:cell(0, 0)].connectedNodes.count == 8);
  CHECK([[slanted nodeAtGridPosition:cell(-2, -2)] findPathToNode:[slanted nodeAtGridPosition:cell(2, 2)]].count == 5);
  GKGridGraph *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:GKGridGraph.class fromData:[NSKeyedArchiver archivedDataWithRootObject:g requiringSecureCoding:YES error:nil] error:nil];
  CHECK(kept.nodes.count == g.nodes.count && [[kept nodeAtGridPosition:cell(0, 0)] findPathToNode:[kept nodeAtGridPosition:cell(4, 0)]].count == 5);

  // The nodes go with their graph, but for what leads on from those that somebody keeps.
  @autoreleasepool { [GKGridGraph graphFromGridStartingAt:cell(0, 0) width:30 height:30 diagonalsAllowed:YES nodeClass:Counted.class]; }
  CHECK(freed == 900);
  freed = 0;
  GKGraph *copy;
  GKGraphNode *corner;
  @autoreleasepool {
    GKGridGraph *three = [GKGridGraph graphFromGridStartingAt:cell(0, 0) width:3 height:3 diagonalsAllowed:NO nodeClass:Counted.class];
    copy = [three copy], corner = [three nodeAtGridPosition:cell(0, 0)];
  }
  @autoreleasepool { CHECK(!freed && [corner findPathToNode:copy.nodes.lastObject].count == 5); }
  copy = nil;
  @autoreleasepool { CHECK(!freed && corner.connectedNodes.count == 2 && [corner.connectedNodes[0] connectedNodes].count == 3); }
  corner = nil;
  @autoreleasepool { for (int i = 0; i < 3; i++) [GKGraph new]; }
  CHECK(freed == 9);

  // A graph for one search, whose way outlives it.
  freed = 0;
  NSArray *path;
  @autoreleasepool {
    GKGridGraph *once = [GKGridGraph graphFromGridStartingAt:cell(0, 0) width:9 height:9 diagonalsAllowed:NO nodeClass:Counted.class];
    path = [once findPathFromNode:[once nodeAtGridPosition:cell(0, 0)] toNode:[once nodeAtGridPosition:cell(8, 0)]];
  }
  CHECK(path.count == 9 && !freed);
  path = nil;
  @autoreleasepool { for (int i = 0; i < 3; i++) [GKGraph new]; }
  CHECK(freed == 81);

  // Many graphs of the same kept nodes do not keep what others left from being looked at.
  freed = 0;
  NSArray<GKGraphNode *> *few = @[[GKGraphNode new], [GKGraphNode new]];
  [few[0] addConnectionsToNodes:@[few[1]] bidirectional:YES];
  for (int i = 0; i < 300; i++) @autoreleasepool { [GKGraph graphWithNodes:few]; }
  @autoreleasepool {
    GKGridGraph *once = [GKGridGraph graphFromGridStartingAt:cell(0, 0) width:9 height:9 diagonalsAllowed:NO nodeClass:Counted.class];
    path = [once findPathFromNode:[once nodeAtGridPosition:cell(0, 0)] toNode:[once nodeAtGridPosition:cell(8, 0)]];
  }
  path = nil;
  @autoreleasepool { for (int i = 0; i < 3; i++) [GKGraph new]; }
  CHECK(freed == 81 && few[0].connectedNodes.count == 1);

  // Of two nodes at one place, the first has it, also when the grid is read again.
  GKGridGraph *twice = [GKGridGraph graphFromGridStartingAt:cell(0, 0) width:2 height:1 diagonalsAllowed:NO];
  [twice connectNodeToAdjacentNodes:[GKGridGraphNode nodeWithGridPosition:cell(0, 0)]];
  twice = [NSKeyedUnarchiver unarchivedObjectOfClass:GKGridGraph.class fromData:[NSKeyedArchiver archivedDataWithRootObject:twice requiringSecureCoding:YES error:nil] error:nil];
  CHECK(twice.nodes.count == 3 && [twice nodeAtGridPosition:cell(0, 0)] == twice.nodes[0]);

  // The cheap way round, not the short one through the middle.
  NSArray<GKGraphNode2D *> *n = @[[GKGraphNode2D nodeWithPoint:at(0, 0)], [GKGraphNode2D nodeWithPoint:at(10, 0)], [GKGraphNode2D nodeWithPoint:at(5, 1)], [GKGraphNode2D nodeWithPoint:at(5, 9)]];
  GKGraph *free = [GKGraph graphWithNodes:n];
  for (int i = 2; i < 4; i++) [n[0] addConnectionsToNodes:@[n[i]] bidirectional:YES], [n[i] addConnectionsToNodes:@[n[1]] bidirectional:NO];
  SAME([n[0] findPathToNode:n[1]], (@[n[0], n[2], n[1]]));
  CHECK([n[1] findPathToNode:n[0]].count == 0);  // one way only
  [n[2] removeConnectionsToNodes:@[n[1]] bidirectional:NO];
  SAME([free findPathFromNode:n[0] toNode:n[1]], (@[n[0], n[3], n[1]]));
  GKGraphNode2D *late = [GKGraphNode2D nodeWithPoint:at(11, 0)];
  [free connectNodeToLowestCostNode:late bidirectional:YES];
  SAME(late.connectedNodes, @[n[1]]);
  Swamp *mud = [[Swamp alloc] initWithGridPosition:cell(0, 0)];
  NEAR([mud costToNode:a], 10, 0), NEAR([n[0] costToNode:n[1]], 10, 1e-5);
  GKGraphNode3D *up = [GKGraphNode3D nodeWithPoint:(vector_float3){1, 2, 2}];
  NEAR([up costToNode:[GKGraphNode3D nodeWithPoint:(vector_float3)0]], 3, 1e-5);

  GKPolygonObstacle *block = box(-1, -2, 2, 4);
  GKObstacleGraph *o = [GKObstacleGraph graphWithObstacles:@[block] bufferRadius:0];
  GKGraphNode2D *left = [GKGraphNode2D nodeWithPoint:at(-5, 0)], *right = [GKGraphNode2D nodeWithPoint:at(5, 0)];
  [o connectNodeUsingObstacles:left], [o connectNodeUsingObstacles:right];
  NSArray<GKGraphNode2D *> *round = [o findPathFromNode:left toNode:right];
  CHECK(round.count == 4 && [o nodesForObstacle:block].count == 4);
  NEAR(length(round), 2 * hypot(4, 2) + 2, .01);
  GKObstacleGraph *wide = [GKObstacleGraph graphWithObstacles:@[block] bufferRadius:1];
  GKGraphNode2D *l2 = [GKGraphNode2D nodeWithPoint:at(-5, 0)], *r2 = [GKGraphNode2D nodeWithPoint:at(5, 0)];
  [wide connectNodeUsingObstacles:l2], [wide connectNodeUsingObstacles:r2];
  CHECK(length([l2 findPathToNode:r2]) > length(round) + .5);
  GKPolygonObstacle *beside = box(20, 0, 2, 2);
  [o addObstacles:@[beside]];
  GKObstacleGraph *again = [NSKeyedUnarchiver unarchivedObjectOfClass:GKObstacleGraph.class fromData:[NSKeyedArchiver archivedDataWithRootObject:o requiringSecureCoding:YES error:nil] error:nil];
  CHECK(again.nodes.count == 10 && again.obstacles.count == 2 && [again nodesForObstacle:again.obstacles.firstObject].count == 4);
  NEAR(((GKGraphNode2D *)[again nodesForObstacle:again.obstacles.lastObject].firstObject).position.x, [o nodesForObstacle:beside].firstObject.position.x, 0);
  [again removeObstacles:@[again.obstacles.firstObject]];
  CHECK(again.nodes.count == 6 && again.obstacles.count == 1);
  [again removeAllObstacles];
  CHECK(again.nodes.count == 2 && [again.nodes[0] findPathToNode:again.nodes[1]].count == 2);
  [o removeAllObstacles];
  GKGraphNode2D *l3 = [GKGraphNode2D nodeWithPoint:at(-5, 0)], *r3 = [GKGraphNode2D nodeWithPoint:at(5, 0)];
  [o connectNodeUsingObstacles:l3], [o connectNodeUsingObstacles:r3];
  CHECK([l3 findPathToNode:r3].count == 2);
}

void trees(void) {
  GKQuadtree *q = [GKQuadtree quadtreeWithBoundingQuad:(GKQuad){at(0, 0), at(100, 100)} minimumCellSize:5];
  GKRTree *r = [GKRTree treeWithMaxNumberOfChildren:4];
  GKOctree *o = [GKOctree octreeWithBoundingBox:(GKBox){{0, 0, 0}, {100, 100, 100}} minimumCellSize:5];
  for (int i = 0; i < 100; i++) {
    float x = i % 10 * 10 + 5, y = i / 10 * 10 + 5;
    [q addElement:@(i) withPoint:at(x, y)];
    [r addElement:@(i) boundingRectMin:at(x - 1, y - 1) boundingRectMax:at(x + 1, y + 1) splitStrategy:GKRTreeSplitStrategyLinear];
    [o addElement:@(i) withPoint:(vector_float3){x, y, 50}];
  }
  NSSet *want = [NSSet setWithArray:@[@0, @1, @10, @11]];
  GKQuad corner = {at(0, 0), at(19, 19)};
  GKBox cube = {{0, 0, 40}, {19, 19, 60}};
  SAME([NSSet setWithArray:[q elementsInQuad:corner]], want);
  SAME([NSSet setWithArray:[r elementsInBoundingRectMin:at(0, 0) rectMax:at(19, 19)]], want);
  SAME([NSSet setWithArray:[o elementsInBox:cube]], want);
  CHECK(![o elementsInBox:(GKBox){{0, 0, 60}, {19, 19, 70}}].count);
  CHECK([q removeElement:@11] && ![q removeElement:@11] && [q elementsInQuad:(GKQuad){at(0, 0), at(19, 19)}].count == 3);
  [r removeElement:@11 boundingRectMin:at(14, 14) boundingRectMax:at(16, 16)];
  CHECK([r elementsInBoundingRectMin:at(0, 0) rectMax:at(19, 19)].count == 3 && [r elementsInBoundingRectMin:at(-9, -9) rectMax:at(200, 200)].count == 99);
  // Without a node there is nothing to take away, and what has no end is kept too.
  GKQuadtreeNode *flat = nil;
  GKOctreeNode *deep = nil;
  CHECK(![q removeElement:@1 withNode:flat] && ![o removeElement:@1 withNode:deep]);
  [r addElement:@"all" boundingRectMin:at(-INFINITY, -INFINITY) boundingRectMax:at(INFINITY, INFINITY) splitStrategy:GKRTreeSplitStrategyLinear];
  [r addElement:@"more" boundingRectMin:at(-INFINITY, -INFINITY) boundingRectMax:at(INFINITY, INFINITY) splitStrategy:GKRTreeSplitStrategyLinear];
  NSArray *endless = [r elementsInBoundingRectMin:at(500, 500) rectMax:at(501, 501)];
  CHECK([endless containsObject:@"all"] && [endless containsObject:@"more"]);
}

static GKNoise *constant(double v) { return [GKNoise noiseWithNoiseSource:[GKConstantNoiseSource constantNoiseWithValue:v]]; }
static GKNoise *board(void) { return [GKNoise noiseWithNoiseSource:[GKCheckerboardNoiseSource checkerboardNoiseWithSquareSize:1]]; }
static UIColor *texel(SKTexture *t, int x, int y) {  // y from below
  uint8_t p[4] = {0};
  CGImageRef image = t.CGImage;
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, rgb, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  CGContextDrawImage(c, CGRectMake(-x, -y, CGImageGetWidth(image), CGImageGetHeight(image)), image);
  CGContextRelease(c);
  return [UIColor colorWithRed:p[0] / 255. green:p[1] / 255. blue:p[2] / 255. alpha:p[3] / 255.];
}
void noises(void) {
  NSArray<GKNoiseSource *> *sources = @[[GKPerlinNoiseSource new], [GKBillowNoiseSource new], [GKRidgedNoiseSource new], [GKVoronoiNoiseSource new], [GKCylindersNoiseSource new], [GKSpheresNoiseSource new]];
  for (GKNoiseSource *s in sources) {
    GKNoise *n = [GKNoise noiseWithNoiseSource:s], *same = [GKNoise noiseWithNoiseSource:s];
    double low = 9, high = -9;
    BOOL equal = YES;
    for (int i = 0; i < 2000; i++) {
      vector_float2 p = at(i % 50 * .37 - 9, i / 50 * .41 - 8);
      double v = [n valueAtPosition:p];
      equal &= v == [same valueAtPosition:p];
      low = MIN(low, v), high = MAX(high, v);
    }
    if (low < -1 || high > 1 || high - low < .5) NSLog(@"%@: from %g to %g", s.class, low, high);
    CHECK(equal && low >= -1 && high <= 1 && high - low > .5);
  }
  GKPerlinNoiseSource *p = [GKPerlinNoiseSource perlinNoiseSourceWithFrequency:2 octaveCount:3 persistence:.4 lacunarity:2.5 seed:9];
  CHECK(p.frequency == 2 && p.octaveCount == 3 && p.persistence == .4 && p.lacunarity == 2.5 && p.seed == 9);
  GKNoise *hills = [GKNoise noiseWithNoiseSource:p];
  float before = [hills valueAtPosition:at(.3, .7)];
  NEAR([hills valueAtPosition:at(.3001, .7)], before, .01);  // no jumps
  p.seed = 10;
  CHECK([hills valueAtPosition:at(.3, .7)] == before && [[GKNoise noiseWithNoiseSource:p] valueAtPosition:at(.3, .7)] != before);
  [hills moveBy:(vector_double3){5, 0, 0}];
  NEAR([hills valueAtPosition:at(5.3, .7)], before, 1e-4);
  [hills scaleBy:(vector_double3){2, 2, 1}];
  NEAR([hills valueAtPosition:at(10.6, 1.4)], before, 1e-4);
  [hills rotateBy:(vector_double3){0, 0, M_PI_2}];
  NEAR([hills valueAtPosition:at(-1.4, 10.6)], before, 1e-4);

  GKNoise *n = constant(-.5);
  [n applyAbsoluteValue], NEAR([n valueAtPosition:at(0, 0)], .5, 1e-6);
  [n raiseToPower:2], NEAR([n valueAtPosition:at(0, 0)], .25, 1e-6);
  [n invert], NEAR([n valueAtPosition:at(0, 0)], -.25, 1e-6);
  [n addWithNoise:constant(1)], NEAR([n valueAtPosition:at(0, 0)], .75, 1e-6);
  [n multiplyWithNoise:constant(2)], NEAR([n valueAtPosition:at(0, 0)], 1.5, 1e-6);
  [n clampWithLowerBound:-1 upperBound:1], NEAR([n valueAtPosition:at(0, 0)], 1, 1e-6);
  [n minimumWithNoise:constant(.2)], NEAR([n valueAtPosition:at(0, 0)], .2, 1e-6);
  [n maximumWithNoise:constant(.4)], NEAR([n valueAtPosition:at(0, 0)], .4, 1e-6);
  [n raiseToPowerWithNoise:constant(2)], NEAR([n valueAtPosition:at(0, 0)], .16, 1e-6);
  [n remapValuesToCurveWithControlPoints:@{@-1: @-1, @0: @0, @.16: @.8, @1: @1}], NEAR([n valueAtPosition:at(0, 0)], .8, 1e-5);
  // No noise is a silent one.
  GKNoise *silent = nil, *still = constant(.5);
  [still addWithNoise:silent], [still displaceXWithNoise:silent yWithNoise:silent zWithNoise:silent], NEAR([still valueAtPosition:at(0, 0)], .5, 1e-6);
  GKNoise *chosen = [GKNoise noiseWithComponentNoises:@[constant(.1), constant(.2)] selectionNoise:silent];
  NEAR([chosen valueAtPosition:at(0, 0)], .2, 1e-6);
  NEAR([[GKNoiseMap noiseMapWithNoise:silent] valueAtPosition:cell(1, 1)], 0, 1e-6);
  GKNoise *steps = constant(.5);
  [steps remapValuesToTerracesWithPeaks:@[@-1, @0, @1] terracesInverted:NO], NEAR([steps valueAtPosition:at(0, 0)], .75, 1e-6);
  GKNoise *shifted = board();
  [shifted displaceXWithNoise:constant(1) yWithNoise:constant(0) zWithNoise:constant(0)];
  CHECK([shifted valueAtPosition:at(.5, .5)] == -[board() valueAtPosition:at(.5, .5)]);
  GKNoise *rough = [GKNoise noiseWithNoiseSource:[GKSpheresNoiseSource new]];
  [rough applyTurbulenceWithFrequency:2 power:.5 roughness:3 seed:1];
  CHECK([rough valueAtPosition:at(.4, .3)] != [[GKNoise noiseWithNoiseSource:[GKSpheresNoiseSource new]] valueAtPosition:at(.4, .3)]);

  GKNoise *red = constant(1), *blue = constant(-1);
  red.gradientColors = @{@-1: UIColor.blackColor, @1: UIColor.redColor}, blue.gradientColors = @{@-1: UIColor.blueColor, @1: UIColor.whiteColor};
  GKNoise *both = [GKNoise noiseWithComponentNoises:@[blue, red] selectionNoise:board()];
  double here = [board() valueAtPosition:at(.5, .5)];
  NEAR([both valueAtPosition:at(.5, .5)], here, 1e-6), NEAR([both valueAtPosition:at(1.5, .5)], -here, 1e-6);
  GKNoise *soft = [GKNoise noiseWithComponentNoises:@[constant(0), constant(1)] selectionNoise:constant(.3) componentBoundaries:@[@.3] boundaryBlendDistances:@[@.2]];
  NEAR([soft valueAtPosition:at(0, 0)], .5, 1e-6);
  GKNoiseMap *map = [GKNoiseMap noiseMapWithNoise:both size:(vector_double2){2, 2} origin:(vector_double2){0, 0} sampleCount:cell(4, 4) seamless:NO];
  CHECK(map.sampleCount.x == 4 && map.size.y == 2 && !map.seamless);
  NEAR([map valueAtPosition:cell(0, 0)], here, 1e-6), NEAR([map valueAtPosition:cell(3, 0)], -here, 1e-6);
  SKTexture *t = [SKTexture textureWithNoiseMap:map];
  CHECK(t.size.width == 4 && t.size.height == 4);
  SAME(texel(t, 0, 0), here > 0 ? [UIColor colorWithRed:1 green:0 blue:0 alpha:1] : [UIColor colorWithRed:0 green:0 blue:1 alpha:1]);
  SAME(texel(t, 3, 0), here < 0 ? [UIColor colorWithRed:1 green:0 blue:0 alpha:1] : [UIColor colorWithRed:0 green:0 blue:1 alpha:1]);
  [map setValue:0 atPosition:cell(0, 0)], [map setValue:1 atPosition:cell(1, 0)];
  NEAR([map interpolatedValueAtPosition:at(.25, 0)], .5, 1e-6);
  // Without seams the last column goes on in the first.
  GKNoiseMap *ring = [GKNoiseMap noiseMapWithNoise:[GKNoise noiseWithNoiseSource:[GKPerlinNoiseSource new]] size:(vector_double2){1.3, 1.3} origin:(vector_double2){.2, .2} sampleCount:cell(200, 200) seamless:YES];
  double jump = 0;
  for (int i = 0; i < 200; i++) jump = MAX(jump, fabs([ring valueAtPosition:cell(199, i)] - [ring valueAtPosition:cell(0, i)]));
  CHECK(jump < .2);

  SKScene *scene = [SKScene sceneWithSize:CGSizeMake(100, 100)];
  SKSpriteNode *sprite = [SKSpriteNode spriteNodeWithColor:UIColor.redColor size:CGSizeMake(20, 10)];
  sprite.position = CGPointMake(50, 50);
  [scene addChild:sprite];
  GKPolygonObstacle *edge = [SKNode obstaclesFromNodeBounds:@[sprite]].firstObject;
  CHECK(edge.vertexCount == 4);
  float left = 1e9, top = -1e9;
  for (int i = 0; i < 4; i++) left = MIN(left, [edge vertexAtIndex:i].x), top = MAX(top, [edge vertexAtIndex:i].y);
  NEAR(left, 40, .01), NEAR(top, 55, .01);
  CHECK(![SKNode obstaclesFromNodePhysicsBodies:@[sprite]].count);
  sprite.physicsBody = [SKPhysicsBody bodyWithRectangleOfSize:sprite.size];
  CHECK([SKNode obstaclesFromNodePhysicsBodies:@[sprite]].firstObject.vertexCount == 4);
}
