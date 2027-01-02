// What GameplayKit gets from nodes, and gives to textures. Its classes are found by name: an app may use this part without that one.
#import "SpriteKit_Private.h"

@interface NSObject (ApxGameplay)
- (instancetype)initWithPoints:(vector_float2 *)points count:(size_t)count;
- (NSData *)_apxPixels;
@end
@implementation SKNode (GKObstacles)
static void add(NSMutableArray *all, const CGPoint *p, int n, CGT t) {
  vector_float2 points[APX_SHAPE];
  for (int i = 0; i < n; i++) {
    CGPoint q = CGPointApplyAffineTransform(p[i], t);
    points[i] = (vector_float2){q.x, q.y};
  }
  id o = [[NSClassFromString(@"GKPolygonObstacle") alloc] initWithPoints:points count:n];
  if (o) [all addObject:o];
}
+ (NSArray<GKPolygonObstacle *> *)obstaclesFromNodeBounds:(NSArray<SKNode *> *)nodes {
  NSMutableArray *all = [NSMutableArray new];
  for (SKNode *n in nodes) {
    CGRect r = [n _apxBounds];
    if (CGRectIsNull(r)) r = CGRectZero;
    CGPoint p[4] = {r.origin, {CGRectGetMaxX(r), r.origin.y}, {CGRectGetMaxX(r), CGRectGetMaxY(r)}, {r.origin.x, CGRectGetMaxY(r)}};
    add(all, p, 4, ApxSKToScene(n));
  }
  return all;
}
static void addBody(NSMutableArray *all, SKPhysicsBody *b, SKNode *n) {
  if (!b) return;
  const ApxShape *s = b->_shapes.bytes;
  for (NSUInteger i = 0; i < b->_shapes.length / sizeof *s; i++) {
    CGPoint p[APX_SHAPE];
    for (int k = 0; k < s[i].n; k++) p[k] = CGPointMake(s[i].p[k].x, s[i].p[k].y);
    add(all, p, s[i].n, ApxSKToScene(n));
  }
}
+ (NSArray<GKPolygonObstacle *> *)obstaclesFromNodePhysicsBodies:(NSArray<SKNode *> *)nodes {
  NSMutableArray *all = [NSMutableArray new];
  for (SKNode *n in nodes) if (n.physicsBody) addBody(all, n.physicsBody, n);
  return all;
}
// As the bodies of textures are made: some convex shapes for each picture, whatever the accuracy.
+ (NSArray<GKPolygonObstacle *> *)obstaclesFromSpriteTextures:(NSArray<SKNode *> *)sprites accuracy:(float)accuracy {
  NSMutableArray *all = [NSMutableArray new];
  for (SKSpriteNode *n in sprites) if ([n isKindOfClass:SKSpriteNode.class] && n.texture) addBody(all, [SKPhysicsBody bodyWithTexture:n.texture size:n.size], n);
  return all;
}
@end
@implementation SKTexture (GKNoise)
+ (instancetype)textureWithNoiseMap:(GKNoiseMap *)map {
  typedef __attribute__((__ext_vector_type__(2))) int Two;
  Two (*count)(id, SEL) = (Two (*)(id, SEL))[(id)map methodForSelector:@selector(sampleCount)];
  Two n = count((id)map, @selector(sampleCount));
  return [self textureWithData:[(id)map _apxPixels] size:CGSizeMake(n.x, n.y)];
}
@end
