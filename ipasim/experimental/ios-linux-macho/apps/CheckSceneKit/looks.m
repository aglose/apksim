// Materials, lights, shadows and what surrounds a scene.
#import "Check.h"

static UIImage *halves(UIColor *left, UIColor *right) {
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 8)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [left setFill], UIRectFill(CGRectMake(0, 0, 4, 8)), [right setFill], UIRectFill(CGRectMake(4, 0, 4, 8));
  }];
}
static SCNNode *lamp(SCNLightType type, SCNVector3 at) {
  SCNNode *n = [SCNNode node];
  n.light = [SCNLight light], n.light.type = type, n.position = at;
  return n;
}
static void materials(void) {
  SCNScene *s = flat(NULL);
  SCNNode *a = plain([SCNPlane planeWithWidth:4 height:4], UIColor.redColor);
  a.position = SCNVector3Make(-2.5, 2.5, 0), a.geometry.firstMaterial.diffuse.contents = halves(UIColor.redColor, UIColor.blueColor);
  [s.rootNode addChildNode:a];
  SCNNode *b = plain([SCNPlane planeWithWidth:4 height:4], UIColor.greenColor), *back = plain([SCNPlane planeWithWidth:4 height:4], UIColor.redColor);
  b.position = SCNVector3Make(2.5, 2.5, 1), back.position = SCNVector3Make(2.5, 2.5, 0), b.opacity = .5;
  [s.rootNode addChildNode:b], [s.rootNode addChildNode:back];
  SCNNode *c = plain([SCNPlane planeWithWidth:4 height:4], UIColor.whiteColor);
  c.position = SCNVector3Make(-2.5, -2.5, 0), c.geometry.firstMaterial.multiply.contents = UIColor.yellowColor;
  [s.rootNode addChildNode:c];
  SCNNode *d = plain([SCNPlane planeWithWidth:4 height:4], UIColor.whiteColor);
  d.position = SCNVector3Make(2.5, -2.5, 0), d.eulerAngles = SCNVector3Make(0, M_PI, 0);
  [s.rootNode addChildNode:d];
  UIImage *p = taken(s, 0);
  saved(p, @"materials");
  DOT(p, 30, 50, UIColor.redColor), DOT(p, 70, 50, UIColor.blueColor);
  CGFloat r, g, l, o;
  [dot(p, 150, 50) getRed:&r green:&g blue:&l alpha:&o];
  CHECK(r > .4 && r < .8 && g > .4 && g < .8 && l < .02 && o > .97);
  DOT(p, 50, 150, UIColor.yellowColor);
  DOT(p, 150, 150, UIColor.clearColor);  // from behind
  d.geometry.firstMaterial.doubleSided = YES;
  DOT(taken(s, 0), 150, 150, UIColor.whiteColor);
  // the picture moved by half, and repeated
  SCNMaterialProperty *q = a.geometry.firstMaterial.diffuse;
  q.contentsTransform = SCNMatrix4MakeTranslation(.5, 0, 0), q.wrapS = SCNWrapModeRepeat;
  p = taken(s, 0);
  DOT(p, 30, 50, UIColor.blueColor), DOT(p, 70, 50, UIColor.redColor);
  // behind something, and drawn in front of it all the same
  back.position = SCNVector3Make(2.5, 2.5, 3), b.opacity = 1;
  DOT(taken(s, 0), 150, 50, UIColor.redColor);
  b.renderingOrder = 5, b.geometry.firstMaterial.readsFromDepthBuffer = NO;
  DOT(taken(s, 0), 150, 50, UIColor.greenColor);
  b.hidden = YES;
  DOT(taken(s, 0), 150, 50, UIColor.redColor);
}
static void lights(void) {
  SCNScene *s = flat(NULL);
  s.background.contents = UIColor.blackColor;
  SCNNode *ball = lit([SCNSphere sphereWithRadius:3], UIColor.whiteColor);
  [s.rootNode addChildNode:ball];
  UIImage *p = taken(s, 0);
  NEAR(light(p, 100, 100), 1, .01), NEAR(light(p, 130, 100), 1, .01);  // without a light in the scene all is seen, and flat
  ball.geometry.firstMaterial.lightingModelName = SCNLightingModelPhysicallyBased;
  NEAR(light(taken(s, 0), 100, 100), 0, .01);  // but not this model
  ball.geometry.firstMaterial.lightingModelName = SCNLightingModelBlinn;
  SCNMaterial *m = ball.geometry.firstMaterial;
  SCNNode *all = lamp(SCNLightTypeAmbient, SCNVector3Zero), *off = lamp(SCNLightTypeOmni, SCNVector3Make(0, 0, 9));
  m.diffuse.contents = [UIColor colorWithWhite:.4 alpha:1];
  NEAR(light(taken(s, 0), 100, 100), .4, .01);
  m.selfIllumination.contents = UIColor.whiteColor;
  NEAR(light(taken(s, 0), 100, 100), .4, .01);  // it is seen in full already
  all.light.intensity = 300;
  [s.rootNode addChildNode:all];
  NEAR(light(taken(s, 0), 100, 100), .4527, .015);  // but the light from all around comes on top
  m.selfIllumination.contents = nil, m.diffuse.contents = UIColor.whiteColor;
  [all removeFromParentNode];
  off.light.intensity = 0;
  [s.rootNode addChildNode:off];
  NEAR(light(taken(s, 0), 100, 100), 0, .01);  // a light that is off is a light
  [off removeFromParentNode];
  SCNNode *sun = lamp(SCNLightTypeDirectional, SCNVector3Zero);
  sun.eulerAngles = SCNVector3Make(0, M_PI_2, 0);  // it shines to -x
  [s.rootNode addChildNode:sun];
  p = taken(s, 0);
  saved(p, @"sun");
  CHECK(light(p, 155, 100) > .85 && light(p, 45, 100) < .02 && light(p, 120, 100) < light(p, 150, 100) && light(p, 120, 100) > .05);
  sun.light.intensity = 250;
  CHECK(light(taken(s, 0), 155, 100) < .7);
  sun.light.intensity = 1000, sun.light.color = UIColor.redColor;
  CGFloat r, g, b, a;
  [dot(taken(s, 0), 155, 100) getRed:&r green:&g blue:&b alpha:&a];
  CHECK(r > .85 && g < .02 && b < .02);
  [sun removeFromParentNode];
  [s.rootNode addChildNode:lamp(SCNLightTypeAmbient, SCNVector3Zero)];
  p = taken(s, 0);
  CHECK(light(p, 100, 100) > .95 && light(p, 50, 100) > .95);
  [s.rootNode.childNodes.lastObject removeFromParentNode];
  SCNNode *bulb = lamp(SCNLightTypeOmni, SCNVector3Make(0, 10, 0));
  [s.rootNode addChildNode:bulb];
  p = taken(s, 0);
  CHECK(light(p, 100, 45) > .8 && light(p, 100, 155) < .02);
  bulb.light.attenuationStartDistance = 1, bulb.light.attenuationEndDistance = 5;
  CHECK(light(taken(s, 0), 100, 45) < .02);
  [bulb removeFromParentNode], [ball removeFromParentNode];
  // a cone of light on a wall, with something in its way
  SCNNode *wall = lit([SCNPlane planeWithWidth:10 height:10], UIColor.whiteColor);
  [s.rootNode addChildNode:wall];
  SCNNode *spot = lamp(SCNLightTypeSpot, SCNVector3Make(0, 0, 10));
  spot.light.spotInnerAngle = 30, spot.light.spotOuterAngle = 32;
  [s.rootNode addChildNode:spot];
  p = taken(s, 0);
  saved(p, @"spot");
  CHECK(light(p, 100, 100) > .9 && light(p, 140, 100) > .8 && light(p, 165, 100) < .02);
  SCNNode *block = lit([SCNBox boxWithWidth:.5 height:.5 length:.5 chamferRadius:0], UIColor.redColor);
  block.position = SCNVector3Make(1, 0, 5);  // its shadow is twice as far from the middle
  [s.rootNode addChildNode:block];
  CHECK(light(taken(s, 0), 143, 100) > .8);
  spot.light.castsShadow = YES, spot.light.shadowColor = UIColor.blackColor, spot.light.shadowRadius = 0;
  p = taken(s, 0);
  saved(p, @"shadow");
  CHECK(light(p, 143, 100) < .1 && light(p, 60, 100) > .8);
  block.castsShadow = NO;
  CHECK(light(taken(s, 0), 143, 100) > .8);
}
static void models(void) {  // a shine for phong and blinn, none for lambert; rough and smooth metal
  SCNScene *s = flat(NULL);
  s.background.contents = UIColor.blackColor;
  SCNNode *sun = lamp(SCNLightTypeDirectional, SCNVector3Zero);
  [s.rootNode addChildNode:sun];
  NSArray *names = @[SCNLightingModelLambert, SCNLightingModelPhong, SCNLightingModelBlinn, SCNLightingModelPhysicallyBased];
  double middle[4], edge[4];
  SCNNode *ball = lit([SCNSphere sphereWithRadius:3], [UIColor colorWithWhite:.4 alpha:1]);
  [s.rootNode addChildNode:ball];
  SCNMaterial *m = ball.geometry.firstMaterial;
  m.specular.contents = UIColor.whiteColor, m.shininess = .5, m.metalness.contents = @0, m.roughness.contents = @.3;
  for (int i = 0; i < 4; i++) {
    m.lightingModelName = names[i];
    UIImage *p = taken(s, 0);
    saved(p, names[i]);
    middle[i] = light(p, 100, 100), edge[i] = light(p, 145, 100);
  }
  CHECK(middle[1] > middle[0] + .2 && middle[2] > middle[0] + .2 && middle[3] > edge[3]);
  NEAR(edge[1], edge[0], .1);
  m.lightingModelName = SCNLightingModelLambert, m.emission.contents = UIColor.blueColor;
  CGFloat r, g, b, a;
  [dot(taken(s, 0), 60, 100) getRed:&r green:&g blue:&b alpha:&a];
  CHECK(b > .98 && r < .8);
}
static void around(void) {
  SCNNode *eye;
  SCNScene *s = flat(&eye);
  eye.camera.usesOrthographicProjection = NO, eye.camera.fieldOfView = 90, eye.position = SCNVector3Zero;
  NSMutableArray *six = [NSMutableArray new];
  for (UIColor *c in @[UIColor.redColor, UIColor.cyanColor, UIColor.greenColor, UIColor.magentaColor, UIColor.blueColor, UIColor.yellowColor]) [six addObject:halves(c, c)];
  s.background.contents = six;
  DOT(taken(s, 0), 100, 100, UIColor.yellowColor);  // -z
  eye.eulerAngles = SCNVector3Make(0, -M_PI_2, 0);
  DOT(taken(s, 0), 100, 100, UIColor.redColor);     // +x
  eye.eulerAngles = SCNVector3Make(M_PI_2, 0, 0);
  DOT(taken(s, 0), 100, 100, UIColor.greenColor);
  // a picture behind it all
  eye.eulerAngles = SCNVector3Zero, s.background.contents = halves(UIColor.redColor, UIColor.blueColor);
  UIImage *p = taken(s, 0);
  DOT(p, 40, 100, UIColor.redColor), DOT(p, 160, 100, UIColor.blueColor);
  // fog
  s.background.contents = UIColor.blackColor, s.fogStartDistance = 5, s.fogEndDistance = 10, s.fogDensityExponent = 1, s.fogColor = UIColor.greenColor;
  SCNNode *near = plain([SCNPlane planeWithWidth:2 height:2], UIColor.redColor), *far = plain([SCNPlane planeWithWidth:20 height:20], UIColor.redColor);
  near.position = SCNVector3Make(-1.5, 0, -3), far.position = SCNVector3Make(5, 0, -20);
  [s.rootNode addChildNode:near], [s.rootNode addChildNode:far];
  p = taken(s, 0);
  DOT(p, 50, 100, UIColor.redColor), DOT(p, 125, 100, UIColor.greenColor);
  // a floor goes on to the horizon and mirrors what stands on it
  s = flat(&eye);
  s.background.contents = UIColor.blackColor;
  eye.camera.usesOrthographicProjection = NO, eye.position = SCNVector3Make(0, 2, 8);
  SCNFloor *floor = [SCNFloor floor];
  floor.reflectivity = 0;
  [s.rootNode addChildNode:plain(floor, UIColor.grayColor)];
  SCNNode *cube = plain([SCNBox boxWithWidth:2 height:2 length:2 chamferRadius:0], UIColor.redColor);
  cube.position = SCNVector3Make(0, 1, 0);
  [s.rootNode addChildNode:cube];
  p = taken(s, 0);
  DOT(p, 100, 10, UIColor.blackColor), DOT(p, 10, 180, UIColor.grayColor), DOT(p, 100, 100, UIColor.redColor), DOT(p, 100, 160, UIColor.grayColor);
  floor.reflectivity = .5;
  p = taken(s, 0);
  saved(p, @"floor");
  CGFloat r, g, b, a;
  [dot(p, 100, 155) getRed:&r green:&g blue:&b alpha:&a];
  CHECK(r > g + .15);
}
void looks(void) { materials(), lights(), models(), around(); }
