// What works on the picture or on neighbors in it: filters of nodes, reflections of what is on the screen, the change from pixel to pixel in modifiers.
#import "Check.h"
#import <CoreImage/CoreImage.h>

static SCNNode *square(double x, double y, double z, double side, UIColor *color) {
  SCNNode *n = plain([SCNPlane planeWithWidth:side height:side], color);
  n.position = SCNVector3Make(x, y, z);
  return n;
}
static void filters(void) {
  SCNNode *eye;
  SCNScene *s = flat(&eye);
  s.background.contents = UIColor.whiteColor;
  SCNNode *group = [SCNNode node], *red = square(-2, 2, 0, 2, UIColor.redColor), *behind = square(2, 2, -1, 2, UIColor.greenColor), *other = square(-2, -2, 0, 2, UIColor.redColor);
  [group addChildNode:red], [group addChildNode:square(2, -2, 0, 2, UIColor.blueColor)];
  [s.rootNode addChildNode:group], [s.rootNode addChildNode:behind], [s.rootNode addChildNode:other];
  CIFilter *turn = [CIFilter filterWithName:@"CIColorInvert"];
  group.filters = @[turn];
  UIImage *p = taken(s, 0);
  saved(p, @"filters");
  DOT(p, 60, 60, UIColor.cyanColor);  // it and what is below it, but nothing else
  DOT(p, 140, 140, UIColor.yellowColor);
  DOT(p, 140, 60, UIColor.greenColor);
  DOT(p, 60, 140, UIColor.redColor);
  DOT(p, 100, 100, UIColor.whiteColor);
  // Something before it hides it, and it hides what is behind.
  SCNNode *front = square(-2, 2, 2, 1, UIColor.blackColor);
  [s.rootNode addChildNode:front];
  behind.position = SCNVector3Make(-1.2, 2, -1);
  p = taken(s, 0);
  DOT(p, 60, 60, UIColor.blackColor);
  DOT(p, 74, 60, UIColor.cyanColor);
  DOT(p, 90, 60, UIColor.greenColor);
  [front removeFromParentNode], [behind removeFromParentNode], [other removeFromParentNode];
  // Two in a row, the second by its name, also in an animation; the edges run over what they do not cover.
  CIFilter *soft = [CIFilter filterWithName:@"CIGaussianBlur"];
  soft.name = @"soft";
  group.filters = @[turn, soft];
  [group setValue:@0 forKeyPath:@"filters.soft.inputRadius"];
  NEAR([[soft valueForKey:@"inputRadius"] doubleValue], 0, 1e-6);
  double before = light(taken(s, 0), 84, 60);
  NEAR(before, 1, .02);
  [group setValue:@8 forKeyPath:@"filters.soft.inputRadius"];
  p = taken(s, 0);
  saved(p, @"soft");
  CHECK(light(p, 84, 60) < .97 && light(p, 76, 60) > .7);
  [group setValue:@0 forKeyPath:@"filters.soft.inputRadius"];
  CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"filters.soft.inputRadius"];
  a.fromValue = a.toValue = @8, a.duration = 100, a.usesSceneTimeBase = YES;
  [group addAnimation:a forKey:nil];
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s, r.sceneTime = 1;
  p = [r snapshotAtTime:0 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeMultisampling4X];
  CHECK(light(p, 84, 60) < .97);
  NEAR([[soft valueForKey:@"inputRadius"] doubleValue], 0, 1e-6);
  [group removeAllAnimations];
  // One within the other: turned twice it is what it was.
  group.filters = @[turn], red.filters = @[[CIFilter filterWithName:@"CIColorInvert"]];
  p = taken(s, 0);
  DOT(p, 60, 60, UIColor.redColor);
  DOT(p, 140, 140, UIColor.yellowColor);
  group.filters = nil, red.filters = nil;
  DOT(taken(s, 0), 60, 60, UIColor.redColor);
  // What only adds its light covers nothing, and is seen through a filter all the same.
  SCNScene *night = flat(NULL);
  night.background.contents = UIColor.blackColor;
  SCNNode *glow = square(0, 0, 0, 4, UIColor.redColor);
  glow.geometry.firstMaterial.blendMode = SCNBlendModeAdd;
  [night.rootNode addChildNode:glow];
  DOT(taken(night, 0), 100, 100, UIColor.redColor);
  CIFilter *none = [CIFilter filterWithName:@"CIGaussianBlur"];
  [none setValue:@0 forKey:@"inputRadius"], glow.filters = @[none];
  p = taken(night, 0);
  saved(p, @"glow");
  DOT(p, 100, 100, UIColor.redColor), DOT(p, 20, 20, UIColor.blackColor);
}
static void mirrors(void) {
  SCNScene *s = [SCNScene scene];
  s.background.contents = UIColor.blackColor;
  SCNNode *eye = [SCNNode node];
  eye.camera = [SCNCamera camera], eye.position = SCNVector3Make(0, 3, 8);
  [eye lookAt:SCNVector3Make(0, 0.5, 0)];
  [s.rootNode addChildNode:eye];
  SCNNode *floor = lit([SCNPlane planeWithWidth:20 height:20], UIColor.whiteColor), *box = plain([SCNBox boxWithWidth:2 height:2 length:.5 chamferRadius:0], UIColor.redColor);
  floor.eulerAngles = SCNVector3Make(-M_PI_2, 0, 0), box.position = SCNVector3Make(0, 1.2, 0);
  SCNMaterial *metal = floor.geometry.firstMaterial;
  metal.lightingModelName = SCNLightingModelPhysicallyBased, metal.metalness.contents = @1, metal.roughness.contents = @0;
  [s.rootNode addChildNode:floor], [s.rootNode addChildNode:box];
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s, r.pointOfView = eye;
  UIImage *(^shot)(void) = ^{ return [r snapshotAtTime:0 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone]; };
  SCNVector3 on = [r projectPoint:SCNVector3Make(0, 0, 1.2)], beside = [r projectPoint:SCNVector3Make(3, 0, 1.2)];  // the box is mirrored before it, and nothing beside it
  CGFloat x = on.x * 200 / r.currentViewport.size.width, y = on.y * 200 / r.currentViewport.size.height;
  if (!(r.currentViewport.size.width > 0)) x = 100, y = 125;
  (void)beside;
  UIImage *p = shot();
  CHECK(light(p, 100, 85) > .3 && light(p, x, y) < .05);
  s.wantsScreenSpaceReflection = YES;
  p = shot();
  saved(p, @"mirrors");
  CGFloat red = 0, green = 0, blue = 0;
  [dot(p, x, y) getRed:&red green:&green blue:&blue alpha:NULL];
  CHECK(red > .8 && green < .1 && blue < .1);
  CHECK(light(p, 30, y) < .05);  // the mirror picture of nothing
  double sharp = light(p, x, y);
  metal.roughness.contents = @.5;
  CHECK(light(shot(), x, y) < sharp && light(shot(), x, y) > .05);
  metal.roughness.contents = @0;
  s.screenSpaceReflectionMaximumDistance = .1;  // the box is further away
  CHECK(light(shot(), x, y) < .05);
  s.screenSpaceReflectionMaximumDistance = 1000, s.screenSpaceReflectionSampleCount = 0;
  CHECK(light(shot(), x, y) < .05);
}
static void neighbors(void) {
  SCNScene *s = flat(NULL);
  SCNNode *n = plain([SCNPlane planeWithWidth:10 height:10], UIColor.whiteColor);
  [s.rootNode addChildNode:n];
  // A pixel is a 200th of the plane, whose coordinates go down in v.
  n.geometry.shaderModifiers = @{SCNShaderModifierEntryPointSurface : @"float2 uv = _surface.diffuseTexcoord; _surface.diffuse = float4(dfdx(uv.x) * 100.0, dfdy(uv.y) * 200.0, fwidth(uv.x + uv.y) * 25.0 + dfdy(uv.x), 1.0);"};
  UIImage *p = taken(s, 0);
  CGFloat r = 0, g = 0, b = 0;
  for (int i = 0; i < 4; i++) {
    [dot(p, i & 1 ? 151 : 40, i & 2 ? 171 : 20) getRed:&r green:&g blue:&b alpha:NULL];
    NEAR(r, .735, .015), NEAR(g, 1, .015), NEAR(b, .537, .015);  // .5, 1 and .25 as they are shown
  }
  n.geometry.shaderModifiers = @{SCNShaderModifierEntryPointFragment : @"_output.color = vec4(dFdx(_surface.diffuseTexcoord.x) * 100.0, -dFdy(_surface.diffuseTexcoord.y) * 200.0, 0.0, 1.0);"};
  p = taken(s, 0);
  [dot(p, 77, 88) getRed:&r green:&g blue:&b alpha:NULL];
  NEAR(r, .735, .015), NEAR(g, 1, .015), NEAR(b, 0, .015);
}
static void outlines(void) {
  SCNNode *eye;
  SCNScene *s = flat(&eye);
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s, r.pointOfView = eye;
  __block NSString *name = nil;
  // Where lines must be, in units of the scene, and where not.
  void (^shows)(SCNDebugOptions, NSArray<NSArray *> *, NSArray<NSArray *> *) = ^(SCNDebugOptions option, NSArray<NSArray *> *there, NSArray<NSArray *> *empty) {
    r.debugOptions = option;
    UIImage *p = [r snapshotAtTime:0 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone];
    saved(p, name);
    double (^most)(NSArray *) = ^(NSArray *at) {
      CGFloat best = 0, a = 0;
      for (int i = -1; i < 2; i++) for (int k = -1; k < 2; k++) { [dot(p, 100 + [at[0] doubleValue] * 20 + i, 100 - [at[1] doubleValue] * 20 + k) getRed:NULL green:NULL blue:NULL alpha:&a]; best = MAX(best, a); }
      return (double)best;
    };
    for (NSArray *at in there) check(most(at) > .3, "screen.m", (int)option, [NSString stringWithFormat:@"%@: no line at %@ %@", name, at[0], at[1]]);
    for (NSArray *at in empty) check(most(at) < .1, "screen.m", (int)option, [NSString stringWithFormat:@"%@: a line at %@ %@", name, at[0], at[1]]);
    r.debugOptions = SCNDebugOptionNone;
    check([dot([r snapshotAtTime:0 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone], 100 + [there[0][0] doubleValue] * 20, 100 - [there[0][1] doubleValue] * 20) isEqual:dot(p, 1, 1)], "screen.m", (int)option, [name stringByAppendingString:@": lines without the option"]);
  };
  SCNNode *(^node)(double, double) = ^(double x, double y) { SCNNode *n = [SCNNode node]; n.position = SCNVector3Make(x, y, 0); [s.rootNode addChildNode:n]; return n; };
  void (^clear)(void) = ^{ for (SCNNode *n in s.rootNode.childNodes) if (n != eye && !n.camera) [n removeFromParentNode]; };
  clear();
  SCNNode *a = node(-2, 0), *b = node(2, 1);
  a.light = [SCNLight light], a.light.type = SCNLightTypeOmni, a.light.attenuationEndDistance = 2;
  b.light = [SCNLight light], b.light.type = SCNLightTypeSpot, b.light.spotOuterAngle = 90, b.light.attenuationEndDistance = 2, b.eulerAngles = SCNVector3Make(M_PI_2 * -1, 0, 0);  // down
  name = @"lights", shows(SCNDebugOptionShowLightInfluences, @[@[@-2, @0], @[@2, @1], @[@2, @.3]], @[@[@-4, @0], @[@3, @0]]);
  name = @"extents", shows(SCNDebugOptionShowLightExtents, @[@[@-4, @0], @[@-2, @2], @[@3, @0], @[@1, @0], @[@3.5, @-1]], @[@[@-3, @.7], @[@4.5, @0]]);
  clear();
  a = node(0, 0), a.camera = [SCNCamera camera], a.eulerAngles = SCNVector3Make(0, M_PI_2, 0), a.camera.zNear = 1, a.camera.zFar = 4, a.camera.fieldOfView = 90;
  name = @"cameras", shows(SCNDebugOptionShowCameras, @[@[@-1, @.5], @[@-3, @3], @[@-4, @0]], @[@[@-2, @0], @[@2, @0]]);
  [a removeFromParentNode], clear();
  // each shape of a body
  NSArray<SCNGeometry *> *all = @[[SCNSphere sphereWithRadius:1], [SCNCapsule capsuleWithCapRadius:.5 height:3], [SCNCone coneWithTopRadius:0 bottomRadius:1 height:2], [SCNPyramid pyramidWithWidth:2 height:2 length:2]];
  for (int i = 0; i < 4; i++) {
    SCNNode *n = node(i * 2.5 - 3.75, 0);
    n.physicsBody = [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeStatic shape:[SCNPhysicsShape shapeWithGeometry:all[i] options:nil]];
  }
  a = node(0, -3), a.physicsBody = [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeStatic shape:[SCNPhysicsShape shapeWithGeometry:[SCNBox boxWithWidth:2 height:1 length:1 chamferRadius:0] options:@{SCNPhysicsShapeTypeKey : SCNPhysicsShapeTypeConcavePolyhedron}]];
  name = @"bodies", shows(SCNDebugOptionShowPhysicsShapes, @[@[@-4.75, @0], @[@-3.75, @1], @[@-1.75, @0], @[@-1.25, @1.5], @[@.75, @0], @[@.25, @-1], @[@3.25, @0], @[@4.75, @0], @[@-1, @-3], @[@0, @-2.5]], @[@[@-4.5, @1], @[@2.5, @.6], @[@4.6, @.8]]);
  clear();
  a = node(-2, 0), a.physicsField = [SCNPhysicsField linearGravityField], a.physicsField.halfExtent = SCNVector3Make(1, 2, 1);
  b = node(2, 0), b.physicsField = [SCNPhysicsField vortexField], b.physicsField.halfExtent = SCNVector3Make(1, 2, 1), b.physicsField.usesEllipsoidalExtent = YES;
  node(0, -4).physicsField = [SCNPhysicsField dragField];
  name = @"fields", shows(SCNDebugOptionShowPhysicsFields, @[@[@-3, @1], @[@-2, @2], @[@2, @2], @[@1, @0], @[@0, @-4]], @[@[@1, @1.9], @[@-3, @2.5]]);
  clear();
  a = node(-2, 0), b = node(2, 2);
  a.constraints = @[[SCNLookAtConstraint lookAtConstraintWithTarget:b]];
  name = @"constraints", shows(SCNDebugOptionShowConstraints, @[@[@0, @1], @[@2, @2.2]], @[@[@0, @0]]);
  clear();
  SCNNode *root = node(-3, -1), *middle = [SCNNode node], *end = [SCNNode node], *skin = node(0, 0);
  middle.position = SCNVector3Make(3, 0, 0), end.position = SCNVector3Make(0, 3, 0), [root addChildNode:middle], [middle addChildNode:end];
  float ones[] = {1, 1, 1}, none[] = {0, 0, 0};
  SCNGeometry *g = [SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:(SCNVector3[3]){{0, 0, 0}, {0, 0, 0}, {0, 0, 0}} count:3]] elements:nil];
  SCNGeometrySource *(^of)(float *, NSString *) = ^(float *v, NSString *semantic) { return [SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:v length:12] semantic:semantic vectorCount:3 floatComponents:YES componentsPerVector:1 bytesPerComponent:4 dataOffset:0 dataStride:4]; };
  NSValue *same = [NSValue valueWithSCNMatrix4:SCNMatrix4Identity];
  skin.skinner = [SCNSkinner skinnerWithBaseGeometry:g bones:@[root, middle, end] boneInverseBindTransforms:@[same, same, same] boneWeights:of(ones, SCNGeometrySourceSemanticBoneWeights) boneIndices:of(none, SCNGeometrySourceSemanticBoneIndices)];
  name = @"skeleton", shows(SCNDebugOptionShowSkeletons, @[@[@-1.5, @-1], @[@0, @1]], @[@[@-1.5, @.5]]);
  clear();
  // of a square, whose crease is its upper side
  g = [SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:(SCNVector3[4]){{-2, -2, 0}, {2, -2, 0}, {2, 2, 0}, {-2, 2, 0}} count:4]]
                              elements:@[[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:(uint8_t[]){0, 2, 1, 0, 3, 2} length:6] primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:2 bytesPerIndex:1]]];  // seen from behind
  g.edgeCreasesElement = [SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:(uint8_t[]){2, 3} length:2] primitiveType:SCNGeometryPrimitiveTypeLine primitiveCount:1 bytesPerIndex:1];
  node(0, 0).geometry = g;
  name = @"creases", shows(SCNDebugOptionShowCreases, @[@[@0, @2]], @[@[@0, @-2], @[@0, @0]]);
}
void screen(void) { filters(), mirrors(), neighbors(), outlines(); }
