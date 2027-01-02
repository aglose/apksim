// What a camera does to its picture, light that is measured, surfaces that become finer, films on materials, and one scene after another.
#import "Check.h"
#import <Metal/Metal.h>

static UIImage *now(SCNRenderer *r, double t) { return [r snapshotAtTime:t withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone]; }
@interface Counter : NSObject <SCNSceneRendererDelegate>
@property int pictures;
@end
@implementation Counter
- (void)renderer:(id<SCNSceneRenderer>)r didRenderScene:(SCNScene *)s atTime:(NSTimeInterval)t { self.pictures++; }
@end
static void runs(double seconds) {
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (until.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
}
static BOOL rests(SCNScene *s) {  // the view stops drawing it
  Counter *c = [Counter new];
  stage.scene = s, stage.delegate = c, stage.playing = NO;
  BOOL done = waits(^BOOL { int before = c.pictures; runs(.4); return before && c.pictures == before; });
  stage.scene = nil, stage.delegate = nil;
  return done;
}
static SCNRenderer *of(SCNScene *s) {
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s;
  return r;
}
static CGFloat part(UIImage *p, CGFloat x, CGFloat y, int which) {
  CGFloat c[4] = {0};
  [dot(p, x, y) getRed:c green:c + 1 blue:c + 2 alpha:c + 3];
  return c[which];
}
static SCNScene *dark(SCNNode **eye) {
  SCNScene *s = flat(eye);
  s.background.contents = UIColor.blackColor;
  return s;
}
static void focus(void) {
  SCNNode *eye;
  SCNScene *s = dark(&eye);
  SCNNode *near = plain([SCNPlane planeWithWidth:4 height:2], UIColor.whiteColor), *far = plain([SCNPlane planeWithWidth:4 height:2], UIColor.whiteColor);
  near.position = SCNVector3Make(0, 3, 0), far.position = SCNVector3Make(0, -3, -10);
  [s.rootNode addChildNode:near], [s.rootNode addChildNode:far];
  SCNCamera *c = eye.camera;
  UIImage *p = taken(s, 0);
  DOT(p, 57, 40, UIColor.blackColor), DOT(p, 57, 160, UIColor.blackColor), DOT(p, 63, 160, UIColor.whiteColor);
  for (int kind = 0; kind < 2; kind++) {
    if (kind) c.focalBlurRadius = 0, c.wantsDepthOfField = YES, c.focusDistance = 20, c.fStop = 0.02;
    else c.focalBlurRadius = 8, c.focalDistance = 20, c.aperture = 0.1;
    p = taken(s, 0);
    saved(p, kind ? @"lens" : @"range");
    DOT(p, 57, 40, UIColor.blackColor), DOT(p, 63, 40, UIColor.whiteColor);
    CHECK(light(p, 57, 160) > .15 && light(p, 57, 160) < .75 && light(p, 63, 160) > .4 && light(p, 63, 160) < .95 && light(p, 40, 160) < .02);
    DOT(p, 100, 160, UIColor.whiteColor);
  }
  c.focusDistance = 30;  // now the other one is sharp
  p = taken(s, 0);
  CHECK(light(p, 57, 40) > .1), DOT(p, 57, 160, UIColor.blackColor);
  c.usesOrthographicProjection = NO, c.fieldOfView = 30, c.focusDistance = 20, c.fStop = 5.6;  // a lens as they are: at this size nearly all is sharp
  CHECK(taken(s, 0) != nil);
}
static void motion(void) {
  SCNNode *eye;
  SCNScene *s = dark(&eye);
  SCNNode *moving = plain([SCNPlane planeWithWidth:1 height:2], UIColor.whiteColor), *still = plain([SCNPlane planeWithWidth:1 height:2], UIColor.whiteColor);
  moving.position = SCNVector3Make(-1, 2, 0), still.position = SCNVector3Make(0, -2, 0);
  [s.rootNode addChildNode:moving], [s.rootNode addChildNode:still];
  eye.camera.motionBlurIntensity = 1;
  SCNRenderer *r = of(s);
  UIImage *p = now(r, 1);
  DOT(p, 80, 60, UIColor.whiteColor), DOT(p, 95, 60, UIColor.blackColor);
  moving.position = SCNVector3Make(1, 2, 0);
  p = now(r, 1.1);
  saved(p, @"motion");
  CHECK(light(p, 100, 60) > .2 && light(p, 100, 60) < .95 && light(p, 140, 60) > .2 && light(p, 120, 60) > .4);
  DOT(p, 160, 60, UIColor.blackColor), DOT(p, 100, 140, UIColor.whiteColor), DOT(p, 85, 140, UIColor.blackColor);
  p = now(r, 1.2);  // it stands
  DOT(p, 120, 60, UIColor.whiteColor), DOT(p, 105, 60, UIColor.blackColor);
  eye.position = SCNVector3Make(1, 0, 20);
  p = now(r, 1.3);
  CHECK(light(p, 87, 140) > .1 && light(p, 87, 140) < .95 && light(p, 73, 140) > .02);
  eye.position = SCNVector3Make(0, 0, 20);
  // in a view the last picture is one of what stands still
  Counter *count = [Counter new];
  stage.scene = s, stage.delegate = count, stage.playing = NO;
  CHECK(waits(^BOOL { return count.pictures > 0; }));
  int seen = count.pictures;
  moving.position = SCNVector3Make(0, 2, 0);
  CHECK(waits(^BOOL { return count.pictures > seen; }));
  moving.position = SCNVector3Make(-2, 2, 0);
  CHECK(waits(^BOOL { return count.pictures > seen + 1; }));
  CHECK(waits(^BOOL {
    CGImageRef i = (__bridge CGImageRef)stage.layer.contents;
    double k = CGImageGetWidth(i) / 200.;
    UIImage *p = [UIImage imageWithCGImage:i];
    return light(p, 60 * k, 60 * k) > .99 && light(p, 73 * k, 60 * k) < .01 && light(p, 90 * k, 60 * k) < .01;
  }));
  stage.scene = nil, stage.delegate = nil, moving.position = SCNVector3Make(1, 2, 0);
  eye.camera.motionBlurIntensity = 0;
  DOT(now(r, 1.4), 85, 140, UIColor.blackColor);
}
static void openness(void) {
  SCNNode *eye;
  SCNScene *s = dark(&eye);
  SCNNode *wall = lit([SCNPlane planeWithWidth:10 height:10], UIColor.whiteColor), *box = lit([SCNBox boxWithWidth:3 height:3 length:1 chamferRadius:0], UIColor.whiteColor), *lamp = [SCNNode node];
  lamp.light = [SCNLight light], lamp.light.type = SCNLightTypeAmbient;
  box.position = SCNVector3Make(0, 0, .5);
  SCNNode *off = [SCNNode node];  // with no light but the ambient one, all is seen in full
  off.light = [SCNLight light], off.light.intensity = 0;
  for (SCNNode *n in @[wall, box, lamp, off]) [s.rootNode addChildNode:n];
  double before = light(taken(s, 0), 65, 100);
  NEAR(before, 1, .01);
  SCNCamera *c = eye.camera;
  c.screenSpaceAmbientOcclusionIntensity = 1.5, c.screenSpaceAmbientOcclusionRadius = 2, c.screenSpaceAmbientOcclusionDepthThreshold = 4;
  UIImage *p = taken(s, 0);
  saved(p, @"occlusion");
  CHECK(light(p, 66, 100) < .97 && light(p, 66, 100) > .2);
  NEAR(light(p, 10, 10), 1, .02), NEAR(light(p, 100, 100), 1, .02);
  CHECK(light(p, 66, 100) < light(p, 50, 100));
  c.screenSpaceAmbientOcclusionDepthThreshold = .01;  // nothing is that near in depth
  NEAR(light(taken(s, 0), 66, 100), 1, .02);
}
static void colors(void) {
  SCNNode *eye;
  SCNScene *s = dark(&eye);
  UIColor *gray = [UIColor colorWithWhite:.151 alpha:1];  // 0.02 of white
  SCNNode *all = plain([SCNPlane planeWithWidth:20 height:20], gray);
  [s.rootNode addChildNode:all];
  SCNCamera *c = eye.camera;
  c.wantsHDR = YES;
  SCNRenderer *r = of(s);
  NEAR(light(now(r, 1), 100, 100), .461, .02);  // 0.18 of white
  all.geometry.firstMaterial.diffuse.contents = [UIColor colorWithWhite:.461 alpha:1];
  double first = light(now(r, 1.05), 100, 100), later = light(now(r, 1.5), 100, 100);
  CHECK(first > .7 && later < first && later > .47);
  for (int i = 0; i < 20; i++) now(r, 2.5 + i);
  NEAR(light(now(r, 30), 100, 100), .461, .02);
  // held where it is: nothing goes on, so a view may rest
  c.exposureAdaptationDarkeningSpeedFactor = c.exposureAdaptationBrighteningSpeedFactor = 0;
  now(r, 31), all.geometry.firstMaterial.diffuse.contents = gray, now(r, 32);
  __block UIColor *shade = gray;
  Counter *count = [Counter new];
  stage.scene = s, stage.delegate = count, stage.playing = NO;
  CHECK(waits(^BOOL { return count.pictures > 0; }));
  shade = [UIColor colorWithWhite:.6 alpha:1], all.geometry.firstMaterial.diffuse.contents = shade;
  CHECK(waits(^BOOL { int before = count.pictures; runs(.4); return count.pictures == before; }));
  stage.scene = nil, stage.delegate = nil;
  c.exposureAdaptationDarkeningSpeedFactor = c.exposureAdaptationBrighteningSpeedFactor = 1;
  c.wantsExposureAdaptation = NO;
  all.geometry.firstMaterial.diffuse.contents = gray;
  NEAR(light(taken(s, 0), 100, 100), .151, .02);
  c.averageGray = .02;
  NEAR(light(taken(s, 0), 100, 100), .461, .02);
  c.averageGray = .18, c.exposureOffset = 1;
  NEAR(light(taken(s, 0), 100, 100), .222, .02);
  c.exposureOffset = 0;
  // a table that inverts: two squares of two by two, for no blue and for all of it
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(4, 2), YES, 1);
  for (int x = 0; x < 4; x++) for (int y = 0; y < 2; y++) [[UIColor colorWithRed:!(x & 1) green:!y blue:!(x >> 1) alpha:1] setFill], UIRectFill(CGRectMake(x, y, 1, 1));
  c.colorGrading.contents = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  all.geometry.firstMaterial.diffuse.contents = UIColor.redColor;
  DOT(taken(s, 0), 100, 100, UIColor.cyanColor);
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  if (device) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor new];
    d.textureType = MTLTextureType3D, d.pixelFormat = MTLPixelFormatRGBA8Unorm, d.width = d.height = d.depth = 2;
    id<MTLTexture> t = [device newTextureWithDescriptor:d];
    uint8_t cells[32];
    for (int i = 0; i < 8; i++) cells[4 * i] = i & 2 ? 255 : 0, cells[4 * i + 1] = i & 1 ? 255 : 0, cells[4 * i + 2] = i & 4 ? 255 : 0, cells[4 * i + 3] = 255;  // red and green change places
    [t replaceRegion:MTLRegionMake3D(0, 0, 0, 2, 2, 2) mipmapLevel:0 slice:0 withBytes:cells bytesPerRow:8 bytesPerImage:16];
    c.colorGrading.contents = t;
    DOT(taken(s, 0), 100, 100, UIColor.greenColor);
  }
  c.colorGrading.contents = nil;
  // rainbows at the edges: red goes out
  all.geometry = plain([SCNPlane planeWithWidth:8 height:8], UIColor.whiteColor).geometry;
  c.colorFringeIntensity = 1, c.colorFringeStrength = 3;
  UIImage *p = taken(s, 0);
  saved(p, @"fringe");
  CHECK(part(p, 182, 100, 0) > .3 && part(p, 182, 100, 2) < .02 && part(p, 178, 100, 2) < .9 && part(p, 178, 100, 0) > .98), DOT(p, 100, 100, UIColor.whiteColor);
  c.colorFringeIntensity = 0;
  // grain, and warmer
  all.geometry.firstMaterial.diffuse.contents = UIColor.grayColor;
  c.wantsHDR = NO, c.grainIntensity = 1;
  p = taken(s, 0);
  double low = 1, high = 0, apart = 0;
  for (int i = 0; i < 40; i++) low = MIN(low, light(p, 60 + i, 100)), high = MAX(high, light(p, 60 + i, 100)), apart = MAX(apart, fabs(part(p, 60 + i, 100, 0) - part(p, 60 + i, 100, 2)));
  CHECK(high - low > .05 && apart < .01);
  c.grainIsColored = YES, p = taken(s, 0);
  for (int i = 0; i < 40; i++) apart = MAX(apart, fabs(part(p, 60 + i, 100, 0) - part(p, 60 + i, 100, 2)));
  CHECK(apart > .05);
  c.grainIntensity = 0, c.whiteBalanceTemperature = 50, p = taken(s, 0);
  CHECK(part(p, 100, 100, 0) > part(p, 100, 100, 1) + .02 && part(p, 100, 100, 2) < part(p, 100, 100, 1) - .02);
  SCNCamera *back = [NSKeyedUnarchiver unarchivedObjectOfClass:SCNCamera.class fromData:[NSKeyedArchiver archivedDataWithRootObject:c requiringSecureCoding:YES error:NULL] error:NULL];
  CHECK(back.whiteBalanceTemperature == 50 && back.colorFringeStrength == 3 && ((SCNCamera *)[c copy]).whiteBalanceTemperature == 50);
}
static void probes(void) {
  SCNNode *eye;
  SCNScene *s = dark(&eye);
  SCNNode *ball = lit([SCNSphere sphereWithRadius:1.5], UIColor.whiteColor), *probe = [SCNNode node];
  for (int side = -1; side <= 1; side += 2) {
    SCNNode *wall = plain([SCNPlane planeWithWidth:8 height:8], side < 0 ? UIColor.redColor : UIColor.blueColor);
    wall.position = SCNVector3Make(side * 4, 0, 0), wall.eulerAngles = SCNVector3Make(0, -side * M_PI_2, 0);
    [s.rootNode addChildNode:wall];
  }
  probe.light = [SCNLight light], probe.light.type = SCNLightTypeProbe;
  ball.geometry.firstMaterial.lightingModelName = SCNLightingModelPhysicallyBased;  // probes light no other
  [s.rootNode addChildNode:ball], [s.rootNode addChildNode:probe];
  CHECK(probe.light.sphericalHarmonicsCoefficients.length == 27 * 4 && probe.light.probeEnvironment);
  DOT(taken(s, 0), 85, 100, UIColor.blackColor);  // it saw nothing yet
  SCNRenderer *r = of(s);
  [r updateProbes:@[probe] atTime:0];
  UIImage *p = taken(s, 0);
  saved(p, @"probe");
  CHECK(part(p, 78, 100, 0) > .4 && part(p, 78, 100, 2) < part(p, 78, 100, 0) / 2 && part(p, 122, 100, 2) > .4 && part(p, 122, 100, 0) < part(p, 122, 100, 2) / 2);
  const float *f = probe.light.sphericalHarmonicsCoefficients.bytes;
  CHECK(f[0] > .1 && f[18] > .1 && fabsf(f[9]) < .01 && f[3] < -.1 && f[21] > .1);  // red comes from the left, blue from the right, no green
  probe.light.intensity = 0;
  DOT(taken(s, 0), 85, 100, UIColor.blackColor);
  probe.light.intensity = 1000;
  // surroundings that change give another light
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  if (device) {
    id<MTLTexture> t = [device newTextureWithDescriptor:[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:4 height:2 mipmapped:NO]];
    SCNScene *lone = dark(NULL);
    [lone.rootNode addChildNode:lit([SCNSphere sphereWithRadius:1.5], UIColor.whiteColor)];
    lone.rootNode.childNodes[1].geometry.firstMaterial.lightingModelName = SCNLightingModelPhysicallyBased;
    for (int k = 0; k < 2; k++) {
      uint8_t cells[32];
      for (int i = 0; i < 8; i++) cells[4 * i] = k ? 0 : 255, cells[4 * i + 1] = 0, cells[4 * i + 2] = k ? 255 : 0, cells[4 * i + 3] = 255;
      [t replaceRegion:MTLRegionMake2D(0, 0, 4, 2) mipmapLevel:0 withBytes:cells bytesPerRow:16];
      if (!k) lone.lightingEnvironment.contents = t;
      p = taken(lone, 0);
      CHECK(part(p, 100, 100, k ? 2 : 0) > .4 && part(p, 100, 100, k ? 0 : 2) < .05);
    }
  }
  // one that is always up to date
  probe.light.probeUpdateType = SCNLightProbeUpdateTypeRealtime;
  s.rootNode.childNodes[1].hidden = YES;
  p = taken(s, 0);
  CHECK(part(p, 78, 100, 0) < .02 && part(p, 122, 100, 2) > .4);
  s.rootNode.childNodes[1].hidden = NO;
  // one that is mirrored
  probe.light.probeType = SCNLightProbeTypeRadiance, probe.light.probeExtents = simd_make_float3(4, 4, 4);
  SCNMaterial *m = ball.geometry.firstMaterial;
  m.lightingModelName = SCNLightingModelPhysicallyBased, m.metalness.contents = @1, m.roughness.contents = @0;
  p = taken(s, 0);
  saved(p, @"mirrored");
  CHECK([probe.light.probeEnvironment.contents count] == 6 && part(p, 79, 100, 0) > .6 && part(p, 79, 100, 2) < .1 && part(p, 121, 100, 2) > .6 && part(p, 121, 100, 0) < .1);
  probe.light.probeExtents = simd_make_float3(1, 1, 1), probe.position = SCNVector3Make(0, 3, 0);  // too far away
  CHECK(part(taken(s, 0), 79, 100, 0) < .1);
}
static void profiles(void) {
  SCNNode *eye;
  SCNScene *s = dark(&eye);
  SCNNode *lamp = [SCNNode node], *wall = lit([SCNPlane planeWithWidth:10 height:10], UIColor.whiteColor);
  lamp.position = SCNVector3Make(0, 0, 5), lamp.light = [SCNLight light];
  [s.rootNode addChildNode:lamp], [s.rootNode addChildNode:wall];
  NSString *(^file)(NSString *) = ^(NSString *text) {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".ies"]];
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return path;
  };
  UIImage *(^with)(NSString *) = ^(NSString *text) { lamp.light.IESProfileURL = [NSURL fileURLWithPath:file(text)], lamp.light.type = SCNLightTypeIES; return taken(s, 0); };
  UIImage *p = with(@"IESNA:LM-63-2002\r\n[TEST] none\r\n[MANUFAC] none\r\nTILT=NONE\r\n1 1000 1 4 1 1 2 0 0 0\r\n1 1 60\r\n0 30 31 180\r\n0\r\n800 800 0 0\r\n");
  saved(p, @"profile");
  CHECK(light(p, 100, 100) > .95 && light(p, 150, 100) > .8 && light(p, 170, 100) < .02 && light(p, 100, 30) < .02);
  // four planes: it shines only to the right, half as bright upward
  p = with(@"IESNA91\nTILT=INCLUDE\n1\n2\n0 90\n1 1\n1 -1 1 3 5 1 1 0 0 0 1 1 10\n0, 90, 180\n0 90 180 270 360\n100 100 0\n50 50 0\n0 0 0\n0 0 0\n100 100 0");
  CHECK(light(p, 150, 100) > light(p, 100, 50) + .05 && light(p, 100, 50) > .3 && light(p, 50, 100) < .1 && light(p, 100, 150) < .1);
  lamp.eulerAngles = SCNVector3Make(0, 0, M_PI);
  CHECK(light(taken(s, 0), 50, 100) > .5);
  lamp.eulerAngles = SCNVector3Make(0, 0, 0);
  // A headlight and a floodlight, with angles across and up from the beam: a wide one that shines more to the right, and one only upward.
  for (int type = 2; type < 4; type++) {
    p = with([NSString stringWithFormat:@"IESNA91\nTILT=NONE\n1 1 1 3 3 %d 1 0 0 0 1 1 1\n-10 0 10\n-40 0 40\n0 0 0\n0 100 0\n0 100 0", type]);
    CHECK(light(p, 140, 100) > light(p, 100, 100) * .4 && light(p, 60, 100) < light(p, 140, 100) * .8 && light(p, 100, 60) < .02 && light(p, 100, 140) < .02);
    p = with([NSString stringWithFormat:@"IESNA91\nTILT=NONE\n1 1 1 3 2 %d 1 0 0 0 1 1 1\n0 40 90\n0 10\n100 100 0\n100 100 0", type]);
    CHECK(light(p, 100, 60) > .3 && fabs(light(p, 100, 140) - light(p, 100, 60)) < .05 && light(p, 60, 100) < .02 && light(p, 140, 100) < .02);
    // far aside, 26 degrees up for the one is 33 degrees for the other, whose planes turn about the axis across
    p = with([NSString stringWithFormat:@"IESNA91\nTILT=NONE\n1 1 1 4 1 %d 1 0 0 0 1 1 1\n0 28 30 90\n0\n0 0 100 100", type]);
    saved(p, type == 2 ? @"typeB" : @"typeA");
    CHECK((light(p, 190, 39) > .1) == (type == 2) && light(p, 100, 35) > .1);
  }
  // what cannot be read shines like a lamp without one
  for (NSString *bad in @[@"", @"IESNA91\nTILT=NONE\n1 1 1 99999999 9999999 1 1 0 0 0 1 1 1", @"TILT=NONE\n1 1 1 2 1 1 1 0 0 0 1 1 1 0 90 0 5", @"TILT=NONE\n1 1 1 2 1 1 1 0 0 0 1 1 1 90 0 0 5 5"]) CHECK(light(with(bad), 170, 100) > .3);
}
static SCNGeometry *cube(float half, BOOL creases, BOOL corners) {  // of six squares
  SCNVector3 v[8];
  for (int i = 0; i < 8; i++) v[i] = SCNVector3Make(i & 1 ? half : -half, i & 2 ? half : -half, i & 4 ? half : -half);
  static const int32_t faces[30] = {4, 4, 4, 4, 4, 4, 4, 5, 7, 6, 1, 0, 2, 3, 0, 4, 6, 2, 5, 1, 3, 7, 6, 7, 3, 2, 0, 1, 5, 4}, edges[24] = {0, 1, 1, 3, 3, 2, 2, 0, 4, 5, 5, 7, 7, 6, 6, 4, 0, 4, 1, 5, 2, 6, 3, 7};
  float ten[12];
  for (int i = 0; i < 12; i++) ten[i] = 10;
  NSMutableArray *sources = [NSMutableArray arrayWithObject:[SCNGeometrySource geometrySourceWithVertices:v count:8]];
  if (corners) [sources addObject:[SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:ten length:32] semantic:SCNGeometrySourceSemanticVertexCrease vectorCount:8 floatComponents:YES componentsPerVector:1 bytesPerComponent:4 dataOffset:0 dataStride:4]];
  SCNGeometry *g = [SCNGeometry geometryWithSources:sources elements:@[[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:faces length:30 * 4] primitiveType:SCNGeometryPrimitiveTypePolygon primitiveCount:6 bytesPerIndex:4]]];
  if (creases) {
    g.edgeCreasesElement = [SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:edges length:sizeof edges] primitiveType:SCNGeometryPrimitiveTypeLine primitiveCount:12 bytesPerIndex:4];
    g.edgeCreasesSource = [SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:ten length:sizeof ten] semantic:SCNGeometrySourceSemanticEdgeCrease vectorCount:12 floatComponents:YES componentsPerVector:1 bytesPerComponent:4 dataOffset:0 dataStride:4];
  }
  return g;
}
static void finer(void) {
  SCNScene *s = flat(NULL);
  SCNNode *n = plain(cube(3, NO, NO), UIColor.redColor);
  [s.rootNode addChildNode:n];
  DOT(taken(s, 0), 45, 45, UIColor.redColor);
  n.geometry.subdivisionLevel = 3;
  UIImage *p = taken(s, 0);
  saved(p, @"smooth");
  DOT(p, 100, 100, UIColor.redColor), DOT(p, 45, 45, UIColor.clearColor), DOT(p, 46, 100, UIColor.clearColor), DOT(p, 65, 100, UIColor.redColor), DOT(p, 70, 70, UIColor.redColor);
  CHECK(n.geometry.geometrySources[0].vectorCount == 8);  // the geometry stays what it is
  n.geometry = plain(cube(3, YES, NO), UIColor.redColor).geometry, n.geometry.subdivisionLevel = 3;
  p = taken(s, 0);
  DOT(p, 45, 45, UIColor.redColor), DOT(p, 43, 100, UIColor.redColor);
  n.geometry = plain(cube(3, NO, YES), UIColor.redColor).geometry, n.geometry.subdivisionLevel = 3;
  p = taken(s, 0);
  DOT(p, 42, 42, UIColor.redColor), DOT(p, 45, 100, UIColor.clearColor);
  // its light is smooth: no two colors on one side of a box
  SCNNode *lamp = [SCNNode node], *b = lit(cube(3, NO, NO), UIColor.whiteColor);
  lamp.light = [SCNLight light], lamp.light.type = SCNLightTypeDirectional, b.geometry.subdivisionLevel = 4, n.hidden = YES;
  [s.rootNode addChildNode:lamp], [s.rootNode addChildNode:b];
  p = taken(s, 0);
  CHECK(light(p, 100, 100) > .97 && light(p, 80, 80) < light(p, 90, 90) && light(p, 90, 90) < light(p, 100, 100) + .001 && light(p, 72, 72) < .9);
  b.hidden = YES;
  // displaced along its normals
  SCNNode *ball = plain([SCNSphere sphereWithRadius:1], UIColor.greenColor);
  [s.rootNode addChildNode:ball];
  DOT(taken(s, 0), 130, 100, UIColor.clearColor);
  SCNMaterialProperty *d = ball.geometry.firstMaterial.displacement;
  d.contents = UIColor.whiteColor;
  p = taken(s, 0);
  DOT(p, 130, 100, UIColor.greenColor), DOT(p, 145, 100, UIColor.clearColor);
  d.intensity = 2;
  DOT(taken(s, 0), 145, 100, UIColor.greenColor);
  // a picture, on a plane with four corners: only cut into more triangles it has a hill
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), YES, 1);
  [UIColor.blackColor setFill], UIRectFill(CGRectMake(0, 0, 16, 16)), [UIColor.whiteColor setFill], UIRectFill(CGRectMake(4, 4, 8, 8));
  UIImage *hill = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  ball.geometry = plain([SCNPlane planeWithWidth:6 height:6], UIColor.greenColor).geometry, ball.geometry.firstMaterial.doubleSided = YES;
  ball.eulerAngles = SCNVector3Make(0, M_PI_2, 0), ball.geometry.firstMaterial.displacement.contents = hill, ball.geometry.firstMaterial.displacement.intensity = 3;
  DOT(taken(s, 0), 130, 100, UIColor.clearColor);
  SCNGeometryTessellator *t = [SCNGeometryTessellator new];
  t.edgeTessellationFactor = t.insideTessellationFactor = 16, ball.geometry.tessellator = t;
  p = taken(s, 0);
  saved(p, @"hill");
  DOT(p, 130, 100, UIColor.greenColor), DOT(p, 155, 100, UIColor.greenColor), DOT(p, 165, 100, UIColor.clearColor), DOT(p, 130, 50, UIColor.clearColor);
  // a rough ball becomes round
  SCNVector3 v[6] = {{4, 0, 0}, {-4, 0, 0}, {0, 4, 0}, {0, -4, 0}, {0, 0, 4}, {0, 0, -4}};
  static const uint8_t eight[24] = {0, 2, 4, 2, 1, 4, 1, 3, 4, 3, 0, 4, 2, 0, 5, 1, 2, 5, 3, 1, 5, 0, 3, 5};
  SCNGeometry *g = [SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:v count:6], [SCNGeometrySource geometrySourceWithNormals:v count:6]]
                                           elements:@[[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:eight length:24] primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:8 bytesPerIndex:1]]];
  ball.geometry = plain(g, UIColor.greenColor).geometry, ball.eulerAngles = SCNVector3Zero, g.tessellator = t;
  DOT(taken(s, 0), 145, 55, UIColor.clearColor);
  for (int mode = SCNTessellationSmoothingModePhong; mode <= SCNTessellationSmoothingModePNTriangles; mode++) {
    t.smoothingMode = mode;
    DOT(taken(s, 0), 145, 55, UIColor.greenColor);
  }
  t.adaptive = YES, t.maximumEdgeLength = 1;
  DOT(taken(s, 0), 145, 55, UIColor.greenColor);
  t.screenSpace = YES, t.maximumEdgeLength = 1000;
  DOT(taken(s, 0), 145, 55, UIColor.clearColor);
  // nonsense
  t.maximumEdgeLength = 1e-30, t.tessellationFactorScale = 1e30, g.subdivisionLevel = 1000000;
  CHECK(taken(s, 0) != nil);
  SCNGeometry *copy = [NSKeyedUnarchiver unarchivedObjectOfClass:SCNGeometry.class fromData:[NSKeyedArchiver archivedDataWithRootObject:cube(3, YES, NO) requiringSecureCoding:YES error:NULL] error:NULL];
  CHECK(copy.edgeCreasesElement.primitiveCount == 12 && copy.edgeCreasesSource.vectorCount == 12);
}
static void mute(void) {  // a film that cannot come does not keep a view busy
  SCNScene *s = dark(NULL);
  SCNNode *n = plain([SCNPlane planeWithWidth:8 height:4], UIColor.redColor);
  n.geometry.firstMaterial.diffuse.contents = [AVPlayer playerWithURL:[NSURL fileURLWithPath:@"/no/such/film.mp4"]];
  [s.rootNode addChildNode:n];
  CHECK(rests(s));
  // nor does a material that changes in another scene, but one of its own does
  SCNScene *other = dark(NULL);
  SCNNode *far = plain([SCNPlane planeWithWidth:8 height:4], UIColor.redColor);
  [other.rootNode addChildNode:far];
  CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transparency"];
  a.fromValue = @1, a.toValue = @0, a.duration = 1, a.repeatCount = INFINITY;
  [far.geometry.firstMaterial addAnimation:a forKey:@"fade"];
  CHECK(rests(s));
  Counter *c = [Counter new];
  stage.scene = other, stage.delegate = c;
  CHECK(waits(^BOOL { return c.pictures > 20; }));
  stage.scene = nil, stage.delegate = nil;
}
static void film(void) {  // needs the plugin "video"
  if (getenv("NO_VIDEO")) return;
  NSURL *url = [NSBundle.mainBundle URLForResource:@"numbers" withExtension:@"mp4"];
  NEED(url != nil);
  AVPlayer *player = [AVPlayer playerWithURL:url];
  CHECK(waits(^BOOL { return player.currentItem.status == AVPlayerItemStatusReadyToPlay; }));
  __block BOOL there = NO;
  [player seekToTime:CMTimeMake(1, 1) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL done) { there = YES; }];
  CHECK(waits(^BOOL { return there; }));
  SCNScene *s = flat(NULL);
  SCNNode *n = plain([SCNPlane planeWithWidth:8 height:4.8], UIColor.redColor);
  n.geometry.firstMaterial.diffuse.contents = player;
  [s.rootNode addChildNode:n];
  AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:player.currentItem.asset];
  g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = kCMTimeZero;
  CGImageRef i = [g copyCGImageAtTime:CMTimeMake(1, 1) actualTime:NULL error:NULL];
  UIImage *want = i ? [UIImage imageWithCGImage:i] : nil;
  CGImageRelease(i);
  NEED(want != nil);
  __block UIImage *p;
  double (^apart)(void) = ^double {
    double most = 0;
    p = taken(s, 0);
    for (int x = 5; x < 155; x += 10) for (int y = 5; y < 95; y += 10) most = MAX(most, fabs(light(p, 20 + x, 52 + y) - light(want, x, y)));
    return most;
  };
  CHECK(waits(^BOOL { return apart() < .1; }));
  saved(p, @"film");
  // a view goes on drawing while it plays
  stage.scene = s, stage.playing = NO;
  [player play];
  UIImage *first = [stage snapshot];
  CHECK(waits(^BOOL {
    UIImage *later = [UIImage imageWithCGImage:(__bridge CGImageRef)stage.layer.contents];
    double most = 0, k = later.size.width / 200;
    for (int x = 25; x < 175; x += 10) for (int y = 57; y < 147; y += 10) most = MAX(most, fabs(light(later, x * k, y * k) - light(first, x, y)));
    return most > .3;
  }));
  [player pause], stage.scene = nil;
}
static void passages(void) {
  SCNScene *a = dark(NULL), *b = dark(NULL);
  [a.rootNode addChildNode:plain([SCNPlane planeWithWidth:20 height:20], UIColor.redColor)], [b.rootNode addChildNode:plain([SCNPlane planeWithWidth:20 height:20], UIColor.blueColor)];
  SCNRenderer *r = of(a);
  DOT(now(r, 1), 100, 100, UIColor.redColor);
  __block int done = 0;
  [r presentScene:b withTransition:[SKTransition crossFadeWithDuration:1] incomingPointOfView:nil completionHandler:^{ done++; }];
  SAME(r.scene, b);
  DOT(now(r, 10), 100, 100, UIColor.redColor);
  UIImage *p = now(r, 10.5);
  CHECK(fabs(part(p, 100, 100, 0) - .5) < .05 && fabs(part(p, 100, 100, 2) - .5) < .05 && !done);
  DOT(now(r, 11.1), 100, 100, UIColor.blueColor);
  CHECK(waits(^BOOL { return done == 1; }));
  [r presentScene:a withTransition:[SKTransition pushWithDirection:SKTransitionDirectionLeft duration:2] incomingPointOfView:nil completionHandler:nil];
  now(r, 20), p = now(r, 21);
  DOT(p, 50, 100, UIColor.blueColor), DOT(p, 150, 100, UIColor.redColor);
  [r presentScene:b withTransition:[SKTransition fadeWithDuration:5] incomingPointOfView:nil completionHandler:^{ done++; }];  // the one before ends at once
  [r presentScene:a withTransition:[SKTransition fadeWithDuration:0] incomingPointOfView:nil completionHandler:^{ done++; }];
  DOT(now(r, 22), 100, 100, UIColor.redColor);
  CHECK(waits(^BOOL { return done == 3; }));
  stage.scene = a;
  [stage presentScene:b withTransition:[SKTransition revealWithDirection:SKTransitionDirectionUp duration:.2] incomingPointOfView:nil completionHandler:^{ done++; }];
  CHECK(waits(^BOOL { return done == 4; }));
  DOT([stage snapshot], 100, 100, UIColor.blueColor);
  // and one that nobody sees
  stage.scene = a, stage.hidden = YES;
  [stage presentScene:b withTransition:[SKTransition crossFadeWithDuration:.1] incomingPointOfView:nil completionHandler:^{ done++; }];
  CHECK(waits(^BOOL { return done == 5; }));
  stage.hidden = NO;
  stage.scene = nil;
}
void cameras(void) { focus(), motion(), openness(), colors(), probes(), profiles(), finer(), mute(), film(), passages(); }
