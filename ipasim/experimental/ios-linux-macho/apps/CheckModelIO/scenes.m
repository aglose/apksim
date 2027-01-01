// SceneKit's scenes from models, and models from its scenes; and OpenUSD, whose reader is SceneKit's.
#import "Check.h"
#import <SceneKit/SceneKit.h>
#import <SceneKit/ModelIO.h>

static UIImage *taken(SCNScene *s) {
  SCNRenderer *r = [SCNRenderer rendererWithDevice:nil options:nil];
  r.scene = s;
  return [r snapshotAtTime:0 withSize:CGSizeMake(100, 100) antialiasingMode:SCNAntialiasingModeNone];
}
static void dot(UIImage *image, int x, int y, uint8_t p[4]) {
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, rgb, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  CGContextDrawImage(c, CGRectMake(-x, y - image.size.height + 1, image.size.width, image.size.height), image.CGImage);
  CGContextRelease(c);
}
void scenes(void) {
  MDLMesh *box = [[MDLMesh alloc] initBoxWithExtent:(V3){2, 2, 2} segments:(vector_uint3){1, 1, 1} inwardNormals:NO geometryType:MDLGeometryTypeQuads allocator:nil];
  SCNGeometry *g = [SCNGeometry geometryWithMDLMesh:box];
  NEED(g.geometryElements.count == 1);
  CHECK(g.geometryElements[0].primitiveType == SCNGeometryPrimitiveTypePolygon && g.geometryElements[0].primitiveCount == 6 && g.materials.count == 1);
  CHECK([g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.vectorCount == (NSInteger)box.vertexCount && [g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].count == 1);
  SCNVector3 low, high;
  CHECK([g getBoundingBoxMin:&low max:&high] && fabs(low.x + 1) < 1e-5 && fabs(high.z - 1) < 1e-5);
  // And back: the volume, the sides of the faces, and the texture the right way up.
  MDLMesh *again = [MDLMesh meshWithSCNGeometry:g];
  double agree;
  NEAR(volume(again, NULL, &agree), 8, 1e-4), NEAR(agree, 1, 1e-4);
  CHECK(again.submeshes[0].geometryType == MDLGeometryTypeQuads);
  V4 t = value(box, MDLVertexAttributeTextureCoordinate, 1), u = value(again, MDLVertexAttributeTextureCoordinate, 1);
  CHECK(simd_distance(t.xy, u.xy) < 1e-5);
  for (SCNGeometry *made in @[[SCNSphere sphereWithRadius:1], [SCNBox boxWithWidth:1 height:2 length:3 chamferRadius:0], [SCNTorus torusWithRingRadius:2 pipeRadius:.5], [SCNCylinder cylinderWithRadius:1 height:1]]) {
    double v = volume([MDLMesh meshWithSCNGeometry:made], NULL, &agree), want = [made isKindOfClass:SCNSphere.class] ? 4.19 : [made isKindOfClass:SCNBox.class] ? 6 : [made isKindOfClass:SCNTorus.class] ? 9.87 : 3.14;
    check(fabs(v - want) < want * .06 && agree > .5, __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%@ holds %g, not %g; its normals agree by %g", made.class, v, want, agree]);
  }

  // ---- Materials ----
  MDLMaterial *m = [[MDLMaterial alloc] initWithName:@"gold" scatteringFunction:[MDLPhysicallyPlausibleScatteringFunction new]];
  [m setProperty:[[MDLMaterialProperty alloc] initWithName:@"c" semantic:MDLMaterialSemanticBaseColor float3:(V3){1, .5, 0}]], [m setProperty:[[MDLMaterialProperty alloc] initWithName:@"m" semantic:MDLMaterialSemanticMetallic float:1]];
  [m setProperty:[[MDLMaterialProperty alloc] initWithName:@"o" semantic:MDLMaterialSemanticOpacity float:.5]];
  m.materialFace = MDLMaterialFaceDoubleSided;
  SCNMaterial *n = [SCNMaterial materialWithMDLMaterial:m];
  SAME(n.name, @"gold"), SAME(n.lightingModelName, SCNLightingModelPhysicallyBased), SAME(n.metalness.contents, @1);
  CGFloat r = 0, green = 0, b = 0, a = 0;
  [n.diffuse.contents getRed:&r green:&green blue:&b alpha:&a];
  CHECK(n.doubleSided && r > .99 && fabs(green - .5) < .01 && b < .01), NEAR(n.transparency, .5, 1e-5);
  MDLMaterial *o = [MDLMaterial materialWithSCNMaterial:n];
  AT([o propertyWithSemantic:MDLMaterialSemanticBaseColor].float3Value, 1, .5, 0, .01);
  CHECK([o propertyWithSemantic:MDLMaterialSemanticMetallic].floatValue == 1 && o.materialFace == MDLMaterialFaceDoubleSided && [o.scatteringFunction isKindOfClass:MDLPhysicallyPlausibleScatteringFunction.class]);
  SCNMaterial *none = [SCNMaterial materialWithMDLMaterial:[[MDLMaterial alloc] initWithName:@"" scatteringFunction:[MDLScatteringFunction new]]];
  [none.emission.contents isKindOfClass:UIColor.class] ? [none.emission.contents getRed:&r green:&green blue:&b alpha:&a] : (void)(r = 0);
  CHECK(r == 0);  // what nobody set does not shine

  // ---- A picture on a plane, the right way up ----
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1;
  UIImage *two = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 8) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) { [UIColor.redColor setFill], UIRectFill(CGRectMake(0, 0, 8, 4)), [UIColor.blueColor setFill], UIRectFill(CGRectMake(0, 4, 8, 4)); }];
  MDLURLTexture *picture = [[MDLURLTexture alloc] initWithURL:file(@"two.png", UIImagePNGRepresentation(two)) name:nil];
  MDLTexture *held = [[MDLTexture alloc] initWithData:picture.texelDataWithTopLeftOrigin topLeftOrigin:YES name:nil dimensions:picture.dimensions rowStride:picture.rowStride channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 isCube:NO];
  for (MDLTexture *shown in @[picture, held]) {
    MDLMaterial *paint = [[MDLMaterial alloc] initWithName:@"p" scatteringFunction:[MDLScatteringFunction new]];
    MDLTextureSampler *s = [MDLTextureSampler new];
    s.texture = shown;
    [paint setProperty:[[MDLMaterialProperty alloc] initWithName:@"b" semantic:MDLMaterialSemanticBaseColor textureSampler:s]];
    MDLMesh *plane = [[MDLMesh alloc] initPlaneWithExtent:(V3){4, 4, 0} segments:(vector_uint2){1, 1} geometryType:MDLGeometryTypeTriangles allocator:nil];
    plane.submeshes[0].material = paint;
    MDLAsset *asset = [MDLAsset new];
    [asset addObject:plane];
    MDLCamera *c = [MDLCamera new];
    c.fieldOfView = 60;
    [c lookAt:(V3){0, 0, 0} from:(V3){0, 0, 6}], [asset addObject:c];
    SCNScene *scene = [SCNScene sceneWithMDLAsset:asset];
    NEED(scene.rootNode.childNodes.count == 2);
    SCNNode *p = scene.rootNode.childNodes[0];
    p.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
    UIImage *image = taken(scene);
    uint8_t top[4] = {0}, bottom[4] = {0};
    dot(image, 50, 35, top), dot(image, 50, 65, bottom);
    check(top[0] > 200 && top[2] < 50 && bottom[2] > 200 && bottom[0] < 50, __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%@ on a plane: %d %d %d above, %d %d %d below", shown.class, top[0], top[1], top[2], bottom[0], bottom[1], bottom[2]]);
  }

  // ---- Lights and cameras ----
  SCNLight *l = [SCNLight light];
  l.type = SCNLightTypeSpot, l.spotOuterAngle = 60, l.spotInnerAngle = 20, l.intensity = 500, l.color = UIColor.redColor;
  MDLPhysicallyPlausibleLight *k = (id)[MDLLight lightWithSCNLight:l];
  CHECK(k.lightType == MDLLightTypeSpot && k.lumens == 500 && k.outerConeAngle == 30 && CGColorGetComponents(k.color)[0] == 1);
  SCNLight *l2 = [SCNLight lightWithMDLLight:k];
  CHECK([l2.type isEqual:SCNLightTypeSpot] && l2.spotOuterAngle == 60 && l2.spotInnerAngle == 20 && l2.intensity == 500);
  SCNCamera *c = [SCNCamera camera];
  c.zNear = 2, c.zFar = 50, c.fieldOfView = 40;
  MDLCamera *mc = [MDLCamera cameraWithSCNCamera:c];
  NEAR(mc.nearVisibilityDistance, 2, 0), NEAR(mc.fieldOfView, 40, .01);
  c = [SCNCamera cameraWithMDLCamera:mc];
  NEAR(c.zFar, 50, 0), NEAR(c.fieldOfView, 40, .01);

  // ---- A tree, with what is shared and what moves ----
  SCNScene *s = [SCNScene scene];
  SCNNode *arm = [SCNNode node], *hand = [SCNNode nodeWithGeometry:g], *other = [SCNNode nodeWithGeometry:g];
  arm.name = @"arm", hand.name = @"hand", other.name = @"other", arm.position = SCNVector3Make(1, 0, 0), hand.position = SCNVector3Make(0, 3, 0), hand.pivot = SCNMatrix4MakeTranslation(0, 1, 0);
  [s.rootNode addChildNode:arm], [arm addChildNode:hand], [arm addChildNode:other];
  CAKeyframeAnimation *move = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
  move.values = @[[NSValue valueWithSCNMatrix4:SCNMatrix4MakeTranslation(0, 0, 0)], [NSValue valueWithSCNMatrix4:SCNMatrix4MakeTranslation(0, 0, 8)]], move.keyTimes = @[@0, @1], move.duration = 2;
  [other addAnimation:[SCNAnimation animationWithCAAnimation:move] forKey:@"m"];
  MDLAsset *asset = [MDLAsset assetWithSCNScene:s];
  MDLObject *there = [asset objectAtPath:@"/arm/hand"], *moves = [asset objectAtPath:@"/arm/other"];
  NEED([there isKindOfClass:MDLMesh.class] && moves);
  AT([MDLTransform globalTransformWithObject:there atTime:0].columns[3].xyz, 1, 2, 0, 1e-5);  // less by its pivot
  AT([moves.transform localTransformAtTime:1].columns[3].xyz, 0, 0, 4, 1e-4), NEAR(asset.endTime, 2, 1e-6);
  s = [SCNScene sceneWithMDLAsset:asset];
  hand = [s.rootNode childNodeWithName:@"hand" recursively:YES], other = [s.rootNode childNodeWithName:@"other" recursively:YES];
  CHECK(hand.worldPosition.x == 1 && hand.worldPosition.y == 2 && other.animationKeys.count == 1);

  // ---- OpenUSD, with a skeleton ----
  NSString *usd = @"#usda 1.0\n(\n defaultPrim = \"Top\"\n upAxis = \"Y\"\n startTimeCode = 0\n endTimeCode = 24\n timeCodesPerSecond = 24\n)\ndef SkelRoot \"Top\" {\n"
    " def Mesh \"Skin\" (prepend apiSchemas = [\"SkelBindingAPI\"]) {\n  int[] faceVertexCounts = [4]\n  int[] faceVertexIndices = [0, 1, 2, 3]\n  point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 2, 0), (0, 2, 0)]\n  uniform token subdivisionScheme = \"none\"\n"
    "  int[] primvars:skel:jointIndices = [0, 0, 1, 1] (elementSize = 1 interpolation = \"vertex\")\n  float[] primvars:skel:jointWeights = [1, 1, 1, 1] (elementSize = 1 interpolation = \"vertex\")\n  rel skel:skeleton = </Top/Bones>\n }\n"
    " def Skeleton \"Bones\" (prepend apiSchemas = [\"SkelBindingAPI\"]) {\n  uniform token[] joints = [\"Root\", \"Root/Tip\"]\n  uniform matrix4d[] bindTransforms = [((1,0,0,0),(0,1,0,0),(0,0,1,0),(0,0,0,1)), ((1,0,0,0),(0,1,0,0),(0,0,1,0),(0,1,0,1))]\n"
    "  uniform matrix4d[] restTransforms = [((1,0,0,0),(0,1,0,0),(0,0,1,0),(0,0,0,1)), ((1,0,0,0),(0,1,0,0),(0,0,1,0),(0,1,0,1))]\n }\n}\n";
  NSError *error = nil;
  MDLAsset *skin = [[MDLAsset alloc] initWithURL:file(@"skin.usda", usd) vertexDescriptor:nil bufferAllocator:nil preserveTopology:YES error:&error];
  SAME(error, nil);
  MDLMesh *mesh = first(skin);
  NEED(mesh != nil);
  double area;
  volume(mesh, &area, NULL), NEAR(area, 2, 1e-5);
  MDLAnimationBindComponent *bind = (id)[mesh componentConformingToProtocol:@protocol(MDLComponent)];
  NEED([bind isKindOfClass:MDLAnimationBindComponent.class]);
  CHECK(bind.skeleton.jointPaths.count == 2 && [bind.skeleton.jointPaths[1] hasSuffix:@"/Tip"] && [bind.skeleton.jointPaths[1].stringByDeletingLastPathComponent isEqual:bind.skeleton.jointPaths[0]]);
  M4 all[2];
  CHECK([bind.skeleton.jointBindTransforms getFloat4x4Array:all maxCount:2] == 2);
  AT(all[1].columns[3].xyz, 0, 1, 0, 1e-5);
  NEAR(value(mesh, MDLVertexAttributeJointWeights, 2).x, 1, 1e-5);
  SCNNode *worn = nil;
  for (SCNNode *q in [[SCNScene sceneWithMDLAsset:skin].rootNode childNodesPassingTest:^BOOL(SCNNode *x, BOOL *stop) { return x.skinner != nil; }]) worn = q;
  CHECK(worn.skinner.bones.count == 2 && [worn.skinner.bones[1].name isEqual:@"Tip"] && worn.skinner.bones[1].parentNode == worn.skinner.bones[0]);
  error = nil;
  CHECK([[MDLAsset alloc] initWithURL:file(@"bad.usda", @"#usda 1.0\ndef {{{") vertexDescriptor:nil bufferAllocator:nil preserveTopology:NO error:&error].count == 0 && error);
}
