// Geometry: the shapes there are, those an app makes of its own points, and what a line through them meets.
#import "Check.h"

static void known(void) {
  SCNNode *eye;
  SCNScene *s = flat(&eye);
  s.background.contents = UIColor.blackColor;
  struct { SCNGeometry *g; float w, h, l; } all[] = {
      {[SCNBox boxWithWidth:2 height:1 length:3 chamferRadius:0], 2, 1, 3},
      {[SCNBox boxWithWidth:2 height:2 length:2 chamferRadius:.3], 2, 2, 2},
      {[SCNSphere sphereWithRadius:1], 2, 2, 2},
      {[SCNPyramid pyramidWithWidth:2 height:2 length:1], 2, 2, 1},
      {[SCNCone coneWithTopRadius:0 bottomRadius:1 height:2], 2, 2, 2},
      {[SCNCylinder cylinderWithRadius:1 height:3], 2, 3, 2},
      {[SCNCapsule capsuleWithCapRadius:.5 height:3], 1, 3, 1},
      {[SCNTube tubeWithInnerRadius:.5 outerRadius:1 height:2], 2, 2, 2},
      {[SCNTorus torusWithRingRadius:1 pipeRadius:.25], 2.5, .5, 2.5},
      {[SCNPlane planeWithWidth:3 height:2], 3, 2, 0},
  };
  for (int i = 0; i < 10; i++) {
    SCNVector3 low, high;
    CHECK([all[i].g getBoundingBoxMin:&low max:&high]);
    float up = i == 3 ? all[i].h / 2 : 0;  // a pyramid stands on the origin
    AT(low, -all[i].w / 2, up - all[i].h / 2, -all[i].l / 2, .01), AT(high, all[i].w / 2, up + all[i].h / 2, all[i].l / 2, .01);
    CHECK(all[i].g.geometryElementCount >= 1 && all[i].g.geometrySources.count >= 3);
    SCNNode *n = plain(all[i].g, UIColor.redColor);
    n.position = SCNVector3Make(-4 + 2 * (i % 5), i < 5 ? 2 : -2, 0), n.scale = SCNVector3Make(.6, .6, .6);
    [s.rootNode addChildNode:n];
  }
  UIImage *p = taken(s, 0);
  saved(p, @"shapes");
  CHECK(p.size.width == 200 && p.size.height == 200);
  DOT(p, 20, 60, UIColor.redColor);
  DOT(p, 20, 70, UIColor.blackColor);   // below the flat box
  DOT(p, 60, 60, UIColor.redColor);
  DOT(p, 48, 48, UIColor.blackColor);   // a corner that was cut
  DOT(p, 100, 60, UIColor.redColor);
  DOT(p, 90, 50, UIColor.blackColor);   // beside the ball
  DOT(p, 140, 55, UIColor.redColor);
  DOT(p, 133, 42, UIColor.blackColor);  // beside the tip
  DOT(p, 180, 60, UIColor.redColor);
  DOT(p, 172, 50, UIColor.blackColor);
  DOT(p, 100, 140, UIColor.redColor);
  DOT(p, 60, 123, UIColor.redColor);    // the round end of the capsule
  DOT(p, 100, 100, UIColor.blackColor);
  // seen from above, there is a hole in the tube and in the ring
  for (SCNNode *n in s.rootNode.childNodes) n.hidden = n.position.y > 0;
  eye.position = SCNVector3Make(0, 20, 0), eye.eulerAngles = SCNVector3Make(-M_PI_2, 0, 0);
  p = taken(s, 0);
  saved(p, @"above");
  DOT(p, 140, 100, UIColor.blackColor), DOT(p, 100, 100, UIColor.blackColor), DOT(p, 109, 100, UIColor.redColor), DOT(p, 149, 100, UIColor.redColor);
  SCNSphere *ball = [SCNSphere sphereWithRadius:1];
  ball.geodesic = YES, ball.segmentCount = 12;
  NSInteger faces = ball.geometryElements[0].primitiveCount;
  ball.segmentCount = 24;
  CHECK(faces > 20 && ball.geometryElements[0].primitiveCount > faces);
  ball.radius = 2;
  SCNVector3 low, high;
  [ball getBoundingBoxMin:&low max:&high];
  AT(high, 2, 2, 2, .05);
  SCNVector3 middle;
  CGFloat radius;
  CHECK([[SCNNode nodeWithGeometry:ball] getBoundingSphereCenter:&middle radius:&radius]);
  AT(middle, 0, 0, 0, .01), NEAR(radius, 2, 1.6);
}
static void own(void) {
  SCNScene *s = flat(NULL);
  SCNVector3 points[] = {{-4, 1, 0}, {-2, 1, 0}, {-2, 3, 0}, {-4, 3, 0}, {1, 1, 0}, {3, 1, 0}, {1, 3, 0}, {3, 3, 0}, {-4, -1, 0}, {-2, -3, 0}};
  uint16_t square[] = {0, 1, 2, 0, 2, 3}, strip[] = {4, 5, 6, 7}, line[] = {8, 9};
  uint8_t dots[] = {8, 9};
  float colors[10][4];
  for (int i = 0; i < 10; i++) colors[i][0] = i < 4, colors[i][1] = i >= 4, colors[i][2] = 0, colors[i][3] = 1;
  SCNGeometrySource *v = [SCNGeometrySource geometrySourceWithVertices:points count:10];
  SCNGeometrySource *c = [SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:colors length:sizeof colors] semantic:SCNGeometrySourceSemanticColor vectorCount:10 floatComponents:YES componentsPerVector:4 bytesPerComponent:4 dataOffset:0 dataStride:16];
  SCNGeometryElement *a = [SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:square length:sizeof square] primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:2 bytesPerIndex:2];
  SCNGeometryElement *b = [SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:strip length:sizeof strip] primitiveType:SCNGeometryPrimitiveTypeTriangleStrip primitiveCount:2 bytesPerIndex:2];
  SCNGeometryElement *l = [SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:line length:sizeof line] primitiveType:SCNGeometryPrimitiveTypeLine primitiveCount:1 bytesPerIndex:2];
  SCNGeometryElement *d = [SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:dots length:2] primitiveType:SCNGeometryPrimitiveTypePoint primitiveCount:2 bytesPerIndex:1];
  d.pointSize = 1, d.minimumPointScreenSpaceRadius = 5, d.maximumPointScreenSpaceRadius = 5;
  SCNGeometry *g = [SCNGeometry geometryWithSources:@[v, c] elements:@[a, b, l, d]];
  CHECK(v.vectorCount == 10 && v.componentsPerVector == 3 && v.floatComponents && v.dataStride == 12);
  SAME(v.semantic, SCNGeometrySourceSemanticVertex);
  SAME([g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject, c);
  CHECK(g.geometryElementCount == 4 && [g geometryElementAtIndex:1].primitiveCount == 2);
  [s.rootNode addChildNode:plain(g, UIColor.whiteColor)];
  UIImage *p = taken(s, 0);
  saved(p, @"own");
  DOT(p, 40, 60, UIColor.redColor), DOT(p, 140, 60, UIColor.greenColor), DOT(p, 155, 45, UIColor.greenColor);
  DOT(p, 100, 60, UIColor.clearColor);
  DOT(p, 20, 120, UIColor.greenColor), DOT(p, 60, 158, UIColor.greenColor);  // the points
  BOOL seen = NO;
  for (int x = -1; x < 2; x++) seen |= light(p, 40 + x, 140) > 0;
  CHECK(seen);  // the line
  // shapes of paths and letters
  s = flat(NULL);
  UIBezierPath *path = [UIBezierPath bezierPathWithRect:CGRectMake(-4, -4, 4, 4)];
  [path appendPath:[UIBezierPath bezierPathWithRect:CGRectMake(-3, -3, 2, 2)]];
  path.usesEvenOddFillRule = YES;
  SCNShape *shape = [SCNShape shapeWithPath:path extrusionDepth:1];
  [s.rootNode addChildNode:plain(shape, UIColor.blueColor)];
  SCNText *text = [SCNText textWithString:@"I" extrusionDepth:.5];
  text.font = [UIFont boldSystemFontOfSize:4], text.flatness = .1;
  SCNNode *letter = plain(text, UIColor.redColor);
  letter.position = SCNVector3Make(1, 0, 0);
  [s.rootNode addChildNode:letter];
  p = taken(s, 0);
  saved(p, @"paths");
  DOT(p, 30, 150, UIColor.blueColor), DOT(p, 60, 140, UIColor.clearColor);
  SCNVector3 low, high;
  CHECK([text getBoundingBoxMin:&low max:&high]);
  CHECK(high.y - low.y > 2 && high.y - low.y < 4 && high.x > low.x);
  NEAR(high.z - low.z, .5, .01);
  DOT(p, 100 + 20 * (1 + (low.x + high.x) / 2), 100 - 20 * (low.y + high.y) / 2, UIColor.redColor);
  [shape getBoundingBoxMin:&low max:&high];
  NEAR(high.z - low.z, 1, .01), NEAR(low.x, -4, .01);
}
static void met(void) {
  SCNScene *s = flat(NULL);
  SCNNode *near = plain([SCNBox boxWithWidth:2 height:2 length:2 chamferRadius:0], UIColor.redColor), *far = plain([SCNSphere sphereWithRadius:1], UIColor.greenColor);
  near.position = SCNVector3Make(1, 0, 0), near.name = @"near", far.position = SCNVector3Make(1, 0, -5), far.name = @"far";
  [s.rootNode addChildNode:near], [near addChildNode:far], far.position = SCNVector3Make(0, 0, -5);
  NSArray<SCNHitTestResult *> *hits = [s.rootNode hitTestWithSegmentFromPoint:SCNVector3Make(1.2, .3, 10) toPoint:SCNVector3Make(1.2, .3, -10) options:nil];
  NEED(hits.count == 2);
  SAME(hits[0].node, near), SAME(hits[1].node, far);
  AT(hits[0].worldCoordinates, 1.2, .3, 1, 1e-3), AT(hits[0].localCoordinates, .2, .3, 1, 1e-3), AT(hits[0].worldNormal, 0, 0, 1, 1e-3);
  CGPoint uv = [hits[0] textureCoordinatesWithMappingChannel:0];
  NEAR(uv.x, .6, .01);
  CHECK([s.rootNode hitTestWithSegmentFromPoint:SCNVector3Make(4, 0, 10) toPoint:SCNVector3Make(4, 0, -10) options:nil].count == 0);
  near.hidden = YES;
  CHECK([s.rootNode hitTestWithSegmentFromPoint:SCNVector3Make(1, 0, 10) toPoint:SCNVector3Make(1, 0, -10) options:nil].count == 0);
  CHECK([s.rootNode hitTestWithSegmentFromPoint:SCNVector3Make(1, 0, 10) toPoint:SCNVector3Make(1, 0, -10) options:@{SCNHitTestIgnoreHiddenNodesKey : @NO}].count == 2);
  near.hidden = NO, near.categoryBitMask = 4;
  hits = [s.rootNode hitTestWithSegmentFromPoint:SCNVector3Make(1, 0, 10) toPoint:SCNVector3Make(1, 0, -10) options:@{SCNHitTestOptionCategoryBitMask : @4}];
  CHECK(hits.count == 1 && hits[0].node == near);
}
static void trees(void) {
  SCNNode *a = [SCNNode node], *b = [SCNNode node], *c = [SCNNode node];
  a.name = @"a", b.name = @"b", c.name = @"c";
  [a addChildNode:b], [b addChildNode:c];
  a.position = SCNVector3Make(1, 2, 3), b.eulerAngles = SCNVector3Make(0, M_PI_2, 0), b.scale = SCNVector3Make(2, 2, 2), c.position = SCNVector3Make(1, 0, 0);
  AT(c.worldPosition, 1, 2, 1, 1e-5);
  AT([c convertPosition:SCNVector3Make(0, 1, 0) toNode:nil], 1, 4, 1, 1e-5);
  AT([b convertPosition:SCNVector3Make(1, 2, 1) fromNode:nil], 1, 0, 0, 1e-5);
  AT([b convertVector:SCNVector3Make(1, 0, 0) toNode:a], 0, 0, -2, 1e-5);
  SAME([a childNodeWithName:@"c" recursively:YES], c), SAME([a childNodeWithName:@"c" recursively:NO], nil);
  SAME(c.parentNode, b);
  AT(b.eulerAngles, 0, M_PI_2, 0, 1e-3);
  NEAR(b.rotation.w, M_PI_2, 1e-4), NEAR(b.orientation.y, sin(M_PI_4), 1e-4);
  SCNMatrix4 m = SCNMatrix4Mult(SCNMatrix4MakeScale(2, 2, 2), SCNMatrix4MakeTranslation(1, 0, 0));
  AT(((SCNVector3){m.m41, m.m42, m.m43}), 1, 0, 0, 0);
  c.transform = m;
  AT(c.position, 1, 0, 0, 1e-6), AT(c.scale, 2, 2, 2, 1e-5);
  m = SCNMatrix4Mult(m, SCNMatrix4Invert(m));
  CHECK(fabs(m.m11 - 1) < 1e-5 && fabs(m.m41) < 1e-5);
  a.pivot = SCNMatrix4MakeTranslation(1, 0, 0);
  AT([a convertPosition:SCNVector3Zero toNode:nil], 0, 2, 3, 1e-5), AT(a.position, 1, 2, 3, 0);
  a.pivot = SCNMatrix4Identity;
  a.simdPosition = simd_make_float3(5, 0, 0);
  AT(a.position, 5, 0, 0, 0);
  NEAR(a.simdTransform.columns[3].x, 5, 0);
  [a lookAt:SCNVector3Make(5, 0, 10)];
  AT(a.worldFront, 0, 0, 1, 1e-4);
  a.worldPosition = SCNVector3Make(0, 1, 0);
  AT(a.position, 0, 1, 0, 1e-5);
  SCNNode *copy = [a clone];
  CHECK(copy != a && copy.childNodes.count == 1 && copy.childNodes[0].childNodes.count == 1);
  __block int count = 0;
  [a enumerateChildNodesUsingBlock:^(SCNNode *n, BOOL *stop) { count++; }];
  NEAR(count, 2, 0);
  [b removeFromParentNode];
  CHECK(!b.parentNode && !a.childNodes.count);
}
void shapes(void) { known(), own(), met(), trees(); }
