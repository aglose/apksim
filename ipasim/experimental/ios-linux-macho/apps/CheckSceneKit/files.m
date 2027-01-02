// Scenes in files: Wavefront, Collada, and archives.
#import "Check.h"

static NSString *put(NSString *name, NSString *text) {
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
  [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  return path;
}
static void wavefront(void) {
  put(@"two.mtl", @"newmtl red\nKd 1 0 0\nillum 0\nnewmtl painted\nKd 1 1 1\nillum 0\nmap_Kd two.png\n");
  UIImage *i = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 8)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [UIColor.greenColor setFill], UIRectFill(CGRectMake(0, 0, 8, 4)), [UIColor.blueColor setFill], UIRectFill(CGRectMake(0, 4, 8, 4));
  }];
  [UIImagePNGRepresentation(i) writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:@"two.png"] atomically:YES];
  NSString *path = put(@"two.obj", @"# two squares\nmtllib two.mtl\nv -4 -2 0\nv -1 -2 0\nv -1 2 0\nv -4 2 0\nv 1 -2 0\nv 4 -2 0\nv 4 2 0\nv 1 2 0\nvt 0 0\nvt 1 0\nvt 1 1\nvt 0 1\nvn 0 0 1\n"
                                   @"o left\nusemtl red\nf 1//1 2//1 \\\n 3//1 4//1\no right\nusemtl painted\nf -4/1/1 -3/2/1 -2/3/1 -1/4/1\n");
  NSError *e = nil;
  SCNScene *s = [SCNScene sceneWithURL:[NSURL fileURLWithPath:path] options:nil error:&e];
  NEED(s != nil);
  SCNNode *left = [s.rootNode childNodeWithName:@"left" recursively:YES], *right = [s.rootNode childNodeWithName:@"right" recursively:YES];
  NEED(left.geometry && right.geometry);
  SAME(left.geometry.firstMaterial.name, @"red");
  CHECK(left.geometry.geometryElements[0].primitiveCount == 2 && [left.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].count == 1);
  SCNNode *eye;
  SCNScene *f = flat(&eye);
  [f.rootNode addChildNode:left], [f.rootNode addChildNode:right];
  UIImage *p = taken(f, 0);
  saved(p, @"wavefront");
  DOT(p, 50, 100, UIColor.redColor), DOT(p, 150, 80, UIColor.greenColor), DOT(p, 150, 120, UIColor.blueColor), DOT(p, 100, 100, UIColor.clearColor);
  CHECK(![SCNScene sceneWithURL:[NSURL fileURLWithPath:put(@"bad.obj", @"v 0 0 0\nf 1 2 3\n")] options:nil error:&e] && e);
  SAME(e.domain, SCNErrorDomain);
}
static NSString *const collada = @"<?xml version='1.0'?><COLLADA xmlns='http://www.collada.org/2005/11/COLLADASchema' version='1.4.1'>"
    @"<asset><contributor><author>somebody</author></contributor><created>2020-01-02T03:04:05Z</created><unit name='centimeter' meter='0.01'/><up_axis>Y_UP</up_axis></asset>"
    @"<library_effects><effect id='fx'><profile_COMMON><technique sid='c'><constant><emission><color>0 0 0 1</color></emission></constant></technique></profile_COMMON></effect>"
    @"<effect id='fy'><profile_COMMON><technique sid='c'><lambert><diffuse><color>0 1 0 1</color></diffuse></lambert></technique></profile_COMMON></effect></library_effects>"
    @"<library_materials><material id='m' name='grass'><instance_effect url='#fy'/></material></library_materials>"
    @"<library_lights><light id='l'><technique_common><ambient><color>1 1 1</color></ambient></technique_common></light></library_lights>"
    @"<library_cameras><camera id='c'><optics><technique_common><orthographic><ymag>5</ymag><znear>1</znear><zfar>100</zfar></orthographic></technique_common></optics></camera></library_cameras>"
    @"<library_geometries><geometry id='g' name='square'><mesh><source id='gp'><float_array id='gpa' count='12'>-1 -1 0 1 -1 0 1 1 0 -1 1 0</float_array><technique_common><accessor source='#gpa' count='4' stride='3'>"
    @"<param name='X' type='float'/><param name='Y' type='float'/><param name='Z' type='float'/></accessor></technique_common></source><vertices id='gv'><input semantic='POSITION' source='#gp'/></vertices>"
    @"<polylist count='1' material='s'><input semantic='VERTEX' source='#gv' offset='0'/><vcount>4</vcount><p>0 1 2 3</p></polylist></mesh></geometry></library_geometries>"
    @"<library_animations><animation id='slide'><source id='ai'><float_array id='aia' count='2'>0 2</float_array><technique_common><accessor source='#aia' count='2' stride='1'><param name='TIME' type='float'/></accessor></technique_common></source>"
    @"<source id='ao'><float_array id='aoa' count='2'>-2 2</float_array><technique_common><accessor source='#aoa' count='2' stride='1'><param name='X' type='float'/></accessor></technique_common></source>"
    @"<source id='ah'><Name_array id='aha' count='2'>LINEAR LINEAR</Name_array><technique_common><accessor source='#aha' count='2' stride='1'><param name='INTERPOLATION' type='name'/></accessor></technique_common></source>"
    @"<sampler id='as'><input semantic='INPUT' source='#ai'/><input semantic='OUTPUT' source='#ao'/><input semantic='INTERPOLATION' source='#ah'/></sampler><channel source='#as' target='n/move.X'/></animation></library_animations>"
    @"<library_visual_scenes><visual_scene id='v'><node id='eye'><translate>0 0 10</translate><instance_camera url='#c'/></node><node id='sky'><instance_light url='#l'/></node>"
    @"<node id='n' name='mover'><translate sid='move'>-2 3 0</translate><rotate sid='r'>0 0 1 90</rotate><instance_geometry url='#g'><bind_material><technique_common><instance_material symbol='s' target='#m'/></technique_common></bind_material></instance_geometry>"
    @"<node id='kid'><matrix>1 0 0 0 0 1 0 5 0 0 1 0 0 0 0 1</matrix></node></node></visual_scene></library_visual_scenes><scene><instance_visual_scene url='#v'/></scene></COLLADA>";
static void exchange(void) {
  SCNSceneSource *source = [SCNSceneSource sceneSourceWithData:[collada dataUsingEncoding:NSUTF8StringEncoding] options:nil];
  NEED(source != nil);
  SAME([source propertyForKey:SCNSceneSourceAssetAuthorKey], @"somebody");
  NEAR([[source propertyForKey:SCNSceneSourceAssetUnitKey][SCNSceneSourceAssetUnitMeterKey] doubleValue], .01, 1e-6);
  SAME([source identifiersOfEntriesWithClass:SCNGeometry.class], @[@"g"]);
  CHECK(((CAAnimation *)[source entryWithIdentifier:@"slide" withClass:CAAnimation.class]).duration == 2);
  NSError *e = nil;
  SCNScene *s = [source sceneWithOptions:nil error:&e];
  NEED(s != nil);
  SCNNode *n = [s.rootNode childNodeWithName:@"mover" recursively:YES];
  NEED(n.geometry != nil);
  SAME(n.geometry.firstMaterial.name, @"grass"), SAME(n.geometry.firstMaterial.lightingModelName, SCNLightingModelLambert);
  AT(n.childNodes[0].worldPosition, -7, 3, 0, 1e-4);
  CHECK(n.animationKeys.count == 1);
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s;
  [r updateAtTime:1], [r updateAtTime:1.01];
  UIImage *p = [r snapshotAtTime:1.02 withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone];
  saved(p, @"collada");
  DOT(p, 60, 40, UIColor.greenColor), DOT(p, 100, 40, UIColor.clearColor);
  for (int i = 0; i <= 60; i++) [r updateAtTime:1.02 + i / 60.];
  NEAR(n.presentationNode.position.x, 0, .1);
  s = [source sceneWithOptions:@{SCNSceneSourceAnimationImportPolicyKey : SCNSceneSourceAnimationImportPolicyDoNotPlay, SCNSceneSourceConvertUnitsToMetersKey : @1} error:&e];
  n = [s.rootNode childNodeWithName:@"mover" recursively:YES];
  CHECK(n && n.animationKeys.count == 0);
  AT(n.worldPosition, -.02, .03, 0, 1e-5);
  CHECK(![[SCNSceneSource sceneSourceWithData:[@"<COLLADA><library_" dataUsingEncoding:NSUTF8StringEncoding] options:nil] sceneWithOptions:nil error:&e] && [e.domain isEqual:SCNErrorDomain]);
  CHECK(![[SCNSceneSource sceneSourceWithData:[@"PK\x03\x04 a usdz file" dataUsingEncoding:NSUTF8StringEncoding] options:nil] sceneWithOptions:nil error:&e] && e);
}
static NSString *numbers(NSString *name, NSString *values, int parts) {  // a <source>
  NSUInteger n = [values componentsSeparatedByString:@" "].count;
  NSMutableString *params = [NSMutableString new];
  for (int i = 0; i < parts; i++) [params appendString:@"<param type='float'/>"];
  return [NSString stringWithFormat:@"<source id='%@'><float_array id='%@-a' count='%lu'>%@</float_array><technique_common><accessor source='#%@-a' count='%lu' stride='%d'>%@</accessor></technique_common></source>", name, name, n, values, name, n / parts, parts, params];
}
static NSString *channel(NSString *name, NSString *values, int parts, NSString *target) {
  return [NSString stringWithFormat:@"<animation id='%@'>%@%@<sampler id='%@-s'><input semantic='INPUT' source='#%@-i'/><input semantic='OUTPUT' source='#%@-o'/></sampler><channel source='#%@-s' target='%@'/></animation>",
          name, numbers([name stringByAppendingString:@"-i"], @"0 2", 1), numbers([name stringByAppendingString:@"-o"], values, parts), name, name, name, name, target];
}
static NSString *curve(NSString *name, NSString *kind, NSString *closed, NSString *points, NSString *in, NSString *out) {
  NSString *all = [name stringByAppendingString:@"-p"], *how = [NSString stringWithFormat:@"%@ %@ %@ %@", kind, kind, kind, kind];
  return [NSString stringWithFormat:@"<geometry id='%@'><spline closed='%@'>%@%@%@<source id='%@-h'><Name_array count='4'>%@</Name_array></source><control_vertices><input semantic='POSITION' source='#%@'/>%@%@<input semantic='INTERPOLATION' source='#%@-h'/></control_vertices></spline></geometry>",
          name, closed, numbers(all, points, 3), in ? numbers([name stringByAppendingString:@"-in"], in, 3) : @"", out ? numbers([name stringByAppendingString:@"-out"], out, 3) : @"", name, how, all,
          in ? [NSString stringWithFormat:@"<input semantic='IN_TANGENT' source='#%@-in'/>", name] : @"", out ? [NSString stringWithFormat:@"<input semantic='OUT_TANGENT' source='#%@-out'/>", name] : @"", name];
}
static simd_float3 lastPoint(SCNGeometry *g, float part) {  // of a spline
  SCNGeometrySource *s = [g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
  NSInteger n = s.vectorCount;
  if (n < 2) return (simd_float3){NAN, NAN, NAN};
  const float *f = (const float *)((const char *)s.data.bytes + s.dataOffset + (NSInteger)(part * (n - 1)) * s.dataStride);
  return (simd_float3){f[0], f[1], f[2]};
}
#define PLACE(g, part, X, Y) ({ simd_float3 v_ = lastPoint(g, part); NEAR(v_.x, X, 1e-3); NEAR(v_.y, Y, 1e-3); })
static void moving(void) {  // materials, lights, cameras and weights that move, and curves
  NSString *effect = @"<library_effects><effect id='fx'><profile_COMMON><technique sid='common'><constant><emission><color>0 0 0 1</color></emission></constant></technique></profile_COMMON></effect>"
      @"<effect id='fy'><profile_COMMON><technique sid='common'><phong><emission><color sid='emission'>0 0 0 1</color></emission><diffuse><color sid='diffuse'>1 0 0 1</color></diffuse><shininess><float sid='shininess'>10</float></shininess>"
      @"<transparent opaque='A_ONE'><color>1 1 1 1</color></transparent><transparency><float sid='transparency'>1</float></transparency></phong></technique></profile_COMMON></effect></library_effects>"
      @"<library_materials><material id='m'><instance_effect url='#fy'/></material></library_materials>";
  NSString *things = @"<library_lights><light id='l'><technique_common><spot><color sid='color'>1 1 1</color><falloff_angle sid='falloff_angle'>90</falloff_angle></spot></technique_common></light></library_lights>"
      @"<library_cameras><camera id='c'><optics><technique_common><perspective><yfov sid='yfov'>40</yfov><znear>1</znear><zfar>100</zfar></perspective></technique_common></optics></camera></library_cameras>";
  NSString *(^square)(NSString *, NSString *) = ^(NSString *name, NSString *points) {
    return [NSString stringWithFormat:@"<geometry id='%@'><mesh>%@<vertices id='%@-v'><input semantic='POSITION' source='#%@-p'/></vertices><triangles count='2' material='s'><input semantic='VERTEX' source='#%@-v' offset='0'/><p>0 1 2 0 2 3</p></triangles></mesh></geometry>", name, numbers([name stringByAppendingString:@"-p"], points, 3), name, name, name];
  };
  NSString *shapes = [@[@"<library_geometries>", square(@"g", @"-1 -1 0 1 -1 0 1 1 0 -1 1 0"), square(@"h", @"-1 -1 0 3 -1 0 3 1 0 -1 1 0"),
                        curve(@"line", @"LINEAR", @"false", @"0 0 0 1 0 0 1 2 0", nil, nil), curve(@"round", @"BEZIER", @"true", @"0 0 0 2 0 0", @"0 1 0 2 1 0", @"0 1 0 2 -1 0"),
                        curve(@"hermite", @"HERMITE", @"false", @"0 0 0 2 0 0", @"0 0 0 0 -4 0", @"0 4 0 0 0 0"), curve(@"cardinal", @"CARDINAL", @"false", @"0 0 0 1 1 0 2 0 0", nil, nil),
                        curve(@"basis", @"BSPLINE", @"false", @"0 0 0 1 1 0 2 0 0", nil, nil), @"</library_geometries>"] componentsJoinedByString:@""];
  NSString *morph = [NSString stringWithFormat:@"<library_controllers><controller id='k'><morph source='#g' method='NORMALIZED'><source id='k-t'><IDREF_array count='1'>h</IDREF_array></source>%@<targets><input semantic='MORPH_TARGET' source='#k-t'/><input semantic='MORPH_WEIGHT' source='#k-w'/></targets></morph></controller></library_controllers>", numbers(@"k-w", @"0", 1)];
  NSString *moves = [@[@"<library_animations>", channel(@"hue", @"1 0 0 1 0 1 0 1", 4, @"fy/common/diffuse"), channel(@"glow", @"0 1", 1, @"fy/common/emission.B"), channel(@"clear", @"1 0", 1, @"fy/common/transparency"), channel(@"shine", @"10 30", 1, @"fy/shininess"),
                       channel(@"lamp", @"1 1 1 3 0 0", 3, @"l/color"), channel(@"cone", @"90 30", 1, @"l/falloff_angle"), channel(@"zoom", @"40 80", 1, @"c/yfov"), channel(@"form", @"0 1", 1, @"k-w(0)"), channel(@"none", @"0 1", 1, @"fy/common/nothing.R"), @"</library_animations>"] componentsJoinedByString:@""];
  NSString *use = @"<bind_material><technique_common><instance_material symbol='s' target='#m'/></technique_common></bind_material>";
  NSMutableString *nodes = [NSMutableString new];
  for (NSString *n in @[@"line", @"round", @"hermite", @"cardinal", @"basis"]) [nodes appendFormat:@"<node name='%@'><translate>0 0 -5</translate><instance_geometry url='#%@'>%@</instance_geometry></node>", n, n, use];
  NSString *all = [@[@"<?xml version='1.0'?><COLLADA version='1.4.1'>", effect, things, shapes, morph, moves, @"<library_visual_scenes><visual_scene id='v'><node name='eye'><translate>0 0 10</translate><instance_camera url='#c'/></node><node name='sky'><instance_light url='#l'/></node><node name='n'><instance_controller url='#k'>", use,
                     @"</instance_controller></node>", nodes, @"</visual_scene></library_visual_scenes><scene><instance_visual_scene url='#v'/></scene></COLLADA>"] componentsJoinedByString:@""];
  SCNSceneSource *source = [SCNSceneSource sceneSourceWithData:[all dataUsingEncoding:NSUTF8StringEncoding] options:nil];
  NSError *e = nil;
  SCNScene *s = [source sceneWithOptions:@{SCNSceneSourceAnimationImportPolicyKey : SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase} error:&e];
  if (!s) NSLog(@"%@", e);
  NEED(s != nil);
  SCNNode *(^node)(NSString *) = ^(NSString *n) { return [s.rootNode childNodeWithName:n recursively:YES]; };
  SCNGeometry *(^line)(NSString *) = ^(NSString *n) { return node(n).geometry; };
  SCNMaterial *m = node(@"n").geometry.firstMaterial;
  CHECK(line(@"round").firstMaterial == m && line(@"round").geometryElements[0].primitiveType == SCNGeometryPrimitiveTypeLine);
  PLACE(line(@"line"), 0, 0, 0), PLACE(line(@"line"), .5, 1, 0), PLACE(line(@"line"), 1, 1, 2);
  PLACE(line(@"round"), .25, 1, .75), PLACE(line(@"round"), .5, 2, 0), PLACE(line(@"round"), .75, 1, .0), PLACE(line(@"round"), 1, 0, 0);
  PLACE(line(@"hermite"), .5, 1, 1), PLACE(line(@"hermite"), 1, 2, 0);
  PLACE(line(@"cardinal"), .25, .4375, .5625), PLACE(line(@"cardinal"), .5, 1, 1), PLACE(line(@"cardinal"), 1, 2, 0);
  PLACE(line(@"basis"), .5, 1, 4 / 6.);
  NSArray *keys = m.animationKeys;
  CHECK(keys.count == 4 && node(@"sky").light.animationKeys.count == 3 && node(@"eye").camera.animationKeys.count == 1 && node(@"n").animationKeys.count == 1);
  for (SCNNode *c in s.rootNode.childNodes) if (c.camera || c.light) [c removeFromParentNode];
  SCNNode *eye = [SCNNode node], *sky = [SCNNode node];
  eye.camera = [SCNCamera camera], eye.camera.usesOrthographicProjection = YES, eye.camera.orthographicScale = 5, eye.position = SCNVector3Make(0, 0, 10), sky.light = [SCNLight light], sky.light.type = SCNLightTypeAmbient;
  [s.rootNode addChildNode:eye], [s.rootNode addChildNode:sky];
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s, r.pointOfView = eye;
  UIImage *(^at)(double) = ^(double t) { r.sceneTime = t; return [r snapshotAtTime:t withSize:CGSizeMake(200, 200) antialiasingMode:SCNAntialiasingModeNone]; };
  UIImage *p = at(0);
  saved(p, @"moving");
  DOT(p, 100, 100, UIColor.redColor), DOT(p, 150, 100, UIColor.clearColor);
  p = at(1);
  saved(p, @"moved");
  CGFloat red = 0, green = 0, blue = 0, alpha = 0;
  [dot(p, 130, 100) getRed:&red green:&green blue:&blue alpha:&alpha];  // wider by half, half as dense, between red and green, with blue on top
  NEAR(alpha, .5, .05);
  CHECK(red > .1 && fabs(red - green) < .05 && blue > .1);
  DOT(at(1.999), 100, 100, UIColor.clearColor);
  // Weights that are not there, or whose numbers are in another place.
  for (NSString *weights in @[@"#nothing", @"#k-t"]) {
    NSString *odd = [all stringByReplacingOccurrencesOfString:@"semantic='MORPH_WEIGHT' source='#k-w'" withString:[NSString stringWithFormat:@"semantic='MORPH_WEIGHT' source='%@'", weights]];
    odd = [odd stringByReplacingOccurrencesOfString:@"k-w(0)" withString:@"k-none(0)"];  // nor is there anything that moves them
    CHECK(![odd isEqual:all] && [[SCNSceneSource sceneSourceWithData:[odd dataUsingEncoding:NSUTF8StringEncoding] options:nil] sceneWithOptions:nil error:&e]);
  }
  // Damaged files are read or refused, but do no harm: a few characters of each are others.
  NSArray<NSString *> *words = @[@"-1", @"9", @"99999999", @"0", @"'", @"<", @"nan", @"/", @"(", @".", @" ", @"BEZIER", @"#fy", @"#g"];
  uint32_t seed = 7;
  int read = 0;
  for (int i = 0; i < 300; i++) @autoreleasepool {
    NSMutableString *bad = [all mutableCopy];
    for (int k = 0; k <= i % 4; k++) {
      seed = seed * 1103515245 + 12345;
      NSUInteger where = (seed >> 8) % (bad.length - 8);
      while (where < bad.length - 8 && !strchr("0123456789", [bad characterAtIndex:where]) && i % 3) where++;
      seed = seed * 1103515245 + 12345;
      [bad replaceCharactersInRange:NSMakeRange(where, 1) withString:words[(seed >> 8) % words.count]];
    }
    SCNScene *t = [[SCNSceneSource sceneSourceWithData:[bad dataUsingEncoding:NSUTF8StringEncoding] options:nil] sceneWithOptions:nil error:&e];
    read += t != nil;
    r.scene = t, r.pointOfView = nil;
    if (t && i % 10 == 0) [r snapshotAtTime:1 withSize:CGSizeMake(20, 20) antialiasingMode:SCNAntialiasingModeNone];
  }
  CHECK(read > 50 && read < 300);
}
static void archives(void) {
  SCNNode *eye;
  SCNScene *s = flat(&eye);
  SCNNode *n = lit([SCNBox boxWithWidth:2 height:2 length:2 chamferRadius:0], UIColor.redColor);
  n.name = @"box", n.position = SCNVector3Make(1, 0, 0), n.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
  n.physicsBody = [SCNPhysicsBody dynamicBody], n.physicsBody.mass = 3, n.physicsBody.velocity = SCNVector3Make(0, 1, 0);
  [s.rootNode addChildNode:n];
  SCNNode *own = plain([SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:(SCNVector3[]){{-4, 0, 0}, {-2, 0, 0}, {-2, 2, 0}} count:3]]
                                              elements:@[[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:(uint8_t[]){0, 1, 2} length:3] primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:1 bytesPerIndex:1]]], UIColor.greenColor);
  [s.rootNode addChildNode:own];
  s.physicsWorld.gravity = SCNVector3Make(0, -1, 0);
  NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"kept.scn"]];
  __block float progress = 0;
  CHECK([s writeToURL:u options:nil delegate:nil progressHandler:^(float p, NSError *e, BOOL *stop) { progress = p; if (e) NSLog(@"%@", e); }]);
  NEAR(progress, 1, 0);
  NSError *e = nil;
  SCNScene *t = [SCNScene sceneWithURL:u options:nil error:&e];
  if (!t) NSLog(@"%@", e);
  NEED(t != nil);
  SCNNode *m = [t.rootNode childNodeWithName:@"box" recursively:YES];
  AT(m.position, 1, 0, 0, 0), AT(t.physicsWorld.gravity, 0, -1, 0, 0), AT(m.physicsBody.velocity, 0, 1, 0, 1e-6);
  CHECK([m.geometry isKindOfClass:SCNBox.class] && m.physicsBody.mass == 3);
  UIImage *p = taken(t, 0);
  DOT(p, 120, 100, UIColor.redColor), DOT(p, 50, 95, UIColor.greenColor), DOT(p, 90, 60, UIColor.clearColor);
}
void files(void) {
  wavefront(), exchange();
  @autoreleasepool { moving(); }  // its camera moves for ever
  archives();
}
