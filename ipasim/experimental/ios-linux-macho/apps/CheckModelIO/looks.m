// Materials, textures, lights, cameras, and light that is baked into them.
#import "Check.h"

static UIImage *halves(void) {  // left red, right blue; above, it is all green
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 8) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [UIColor.redColor setFill], UIRectFill(CGRectMake(0, 0, 4, 8)), [UIColor.blueColor setFill], UIRectFill(CGRectMake(4, 0, 4, 8)), [UIColor.greenColor setFill], UIRectFill(CGRectMake(0, 0, 8, 2));
  }];
}
void looks(void) {
  CGColorRef red = UIColor.redColor.CGColor;
  MDLMaterial *m = [[MDLMaterial alloc] initWithName:@"m" scatteringFunction:[MDLPhysicallyPlausibleScatteringFunction new]];
  NSUInteger had = m.count;
  MDLMaterialProperty *p = [[MDLMaterialProperty alloc] initWithName:@"paint" semantic:MDLMaterialSemanticBaseColor color:red];
  CHECK(p.type == MDLMaterialPropertyTypeColor && CGColorEqualToColor(p.color, red));
  [m setProperty:p];
  CHECK(m.count >= had && [m propertyNamed:@"paint"] == p && m[@"paint"] == p && [m propertyWithSemantic:MDLMaterialSemanticBaseColor] == p && ![m propertyNamed:@"other"]);
  int seen = 0;
  for (MDLMaterialProperty *q in m) seen += q == p;
  CHECK(seen == 1);
  [m removeProperty:p];
  CHECK(![m propertyNamed:@"paint"]);
  p.float3Value = (V3){1, 1, 1};
  CHECK(p.type == MDLMaterialPropertyTypeFloat3), NEAR(p.luminance, 1, 1e-3);
  MDLMaterialProperty *two = [[MDLMaterialProperty alloc] initWithName:@"x" semantic:MDLMaterialSemanticRoughness float:.25], *out = [[MDLMaterialProperty alloc] initWithName:@"o" semantic:MDLMaterialSemanticUserDefined float:0];
  MDLMaterialProperty *into = [[MDLMaterialProperty alloc] initWithName:@"i" semantic:MDLMaterialSemanticUserDefined float:0], *end = [[MDLMaterialProperty alloc] initWithName:@"e" semantic:MDLMaterialSemanticRoughness float:0];
  MDLMaterialPropertyNode *twice = [[MDLMaterialPropertyNode alloc] initWithInputs:@[two] outputs:@[out] evaluationFunction:^(MDLMaterialPropertyNode *n) { n.outputs[0].floatValue = n.inputs[0].floatValue * 2; }];
  MDLMaterialPropertyNode *more = [[MDLMaterialPropertyNode alloc] initWithInputs:@[into] outputs:@[end] evaluationFunction:^(MDLMaterialPropertyNode *n) { n.outputs[0].floatValue = n.inputs[0].floatValue + 1; }];
  MDLMaterialPropertyConnection *wire = [[MDLMaterialPropertyConnection alloc] initWithOutput:out input:into];
  [[[MDLMaterialPropertyGraph alloc] initWithNodes:@[more, twice] connections:@[wire]] evaluate];
  NEAR(end.floatValue, 1.5, 1e-6);

  // ---- Textures ----
  NSURL *u = file(@"halves.png", UIImagePNGRepresentation(halves()));
  MDLURLTexture *t = [[MDLURLTexture alloc] initWithURL:u name:@"halves"];
  CHECK(t.dimensions.x == 8 && t.dimensions.y == 8 && t.channelCount == 4 && t.channelEncoding == MDLTextureChannelEncodingUInt8);
  const uint8_t *top = t.texelDataWithTopLeftOrigin.bytes, *low = t.texelDataWithBottomLeftOrigin.bytes;
  NEED(top && low);
  CHECK(top[1] == 255 && top[0] == 0 && low[0] == 255 && low[1] == 0 && low[7 * 4 + 2] == 255);
  CGImageRef image = [t imageFromTexture];
  CHECK(image && CGImageGetWidth(image) == 8);
  NSData *half = [t texelDataWithTopLeftOriginAtMipLevel:1 create:YES];
  CHECK(half.length == 4 * 4 * 4 && t.mipLevelCount == 1 && ((const uint8_t *)half.bytes)[5] == 255);
  CHECK([t writeToURL:file(@"again.png", nil)] && [UIImage imageWithContentsOfFile:file(@"again.jpg", nil).path] == nil);
  MDLTexture *back = [MDLTexture textureNamed:@"again.png" assetResolver:[[MDLPathAssetResolver alloc] initWithPath:NSTemporaryDirectory()]];
  CHECK(back.dimensions.x == 8);
  MDLCheckerboardTexture *board = [[MDLCheckerboardTexture alloc] initWithDivisions:2 name:@"b" dimensions:(vector_int2){8, 8} channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 color1:red color2:UIColor.whiteColor.CGColor];
  const uint8_t *b = board.texelDataWithTopLeftOrigin.bytes;
  NEED(b);
  CHECK(b[0] == 255 && b[1] != b[4 * 4 + 1] && b[1] == b[(4 * 8 + 4) * 4 + 1]);
  MDLNoiseTexture *noise = [[MDLNoiseTexture alloc] initScalarNoiseWithSmoothness:.5 name:nil textureDimensions:(vector_int2){16, 16} channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 grayscale:YES];
  NSData *grain = noise.texelDataWithTopLeftOrigin;
  CHECK(grain.length == 1024 && ((const uint8_t *)grain.bytes)[0] == ((const uint8_t *)grain.bytes)[1]);
  MDLTexture *flat = [[MDLTexture alloc] initWithData:[NSMutableData dataWithLength:64 * 4] topLeftOrigin:YES name:nil dimensions:(vector_int2){8, 8} rowStride:32 channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 isCube:NO];
  const uint8_t *n = [[MDLNormalMapTexture alloc] initByGeneratingNormalMapWithTexture:flat name:nil smoothness:0 contrast:1].texelDataWithTopLeftOrigin.bytes;
  NEED(n);
  CHECK(abs(n[0] - 128) < 2 && abs(n[1] - 128) < 2 && n[2] > 250);
  MDLSkyCubeTexture *sky = [[MDLSkyCubeTexture alloc] initWithName:nil channelEncoding:MDLTextureChannelEncodingFloat16 textureDimensions:(vector_int2){16, 16} turbidity:.2 sunElevation:.8 upperAtmosphereScattering:.2 groundAlbedo:.3];
  CHECK(sky.isCube && sky.texelDataWithTopLeftOrigin.length == 16 * 16 * 6 * 8);
  MDLTexture *soft = [MDLTexture irradianceTextureCubeWithTexture:sky name:nil dimensions:(vector_int2){4, 4}];
  CHECK(soft.isCube && soft.texelDataWithTopLeftOrigin.length > 0);
  MDLTexture *bad = [[MDLURLTexture alloc] initWithURL:file(@"bad.png", @"no picture") name:nil];
  CHECK(!bad.texelDataWithTopLeftOrigin && !bad.imageFromTexture);
  [[MDLTexture alloc] initWithData:[NSData dataWithBytes:"abc" length:3] topLeftOrigin:YES name:nil dimensions:(vector_int2){100000, 100000} rowStride:4 channelCount:4 channelEncoding:MDLTextureChannelEncodingFloat32 isCube:YES].imageFromTexture;
  // Data for no points at all: there is no picture.
  bad = [[MDLTexture alloc] initWithData:NSData.data topLeftOrigin:YES name:nil dimensions:(vector_int2){64, 0} rowStride:0 channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 isCube:NO];
  CHECK(!bad.imageFromTexture && !bad.texelDataWithTopLeftOrigin && !bad.texelDataWithBottomLeftOrigin);
  // Several threads want the same one, that nobody has asked for yet.
  __block int without = 0;
  for (int k = 0; k < 20; k++) {
    MDLTexture *late = [[MDLNoiseTexture alloc] initScalarNoiseWithSmoothness:.5 name:nil textureDimensions:(vector_int2){64, 64} channelCount:4 channelEncoding:MDLTextureChannelEncodingUInt8 grayscale:YES];
    dispatch_apply(4, dispatch_get_global_queue(0, 0), ^(size_t i) { if (!(i & 1 ? late.texelDataWithTopLeftOrigin : late.texelDataWithBottomLeftOrigin)) __atomic_add_fetch(&without, 1, __ATOMIC_RELAXED); });
  }
  CHECK(without == 0);

  // ---- Cameras ----
  MDLCamera *c = [MDLCamera new];
  [c lookAt:(V3){0, 0, 0} from:(V3){0, 0, 10}];
  AT(c.transform.matrix.columns[3].xyz, 0, 0, 10, 1e-4), AT(-c.transform.matrix.columns[2].xyz, 0, 0, -1, 1e-4);
  V3 ray = [c rayTo:(vector_int2){50, 50} forViewPort:(vector_int2){100, 100}];
  AT(ray, 0, 0, 9, .02);
  c.fieldOfView = 90;
  NEAR(c.projectionMatrix.columns[1].y, 1, 1e-3);
  [c frameBoundingBox:(MDLAxisAlignedBoundingBox){{1, 1, 1}, {-1, -1, -1}} setNearAndFar:YES];
  float away = simd_length(c.transform.matrix.columns[3].xyz);
  CHECK(away > 1.7 && away < 10 && c.nearVisibilityDistance < away && c.farVisibilityDistance > away);

  // ---- Lights ----
  MDLPhysicallyPlausibleLight *l = [MDLPhysicallyPlausibleLight new];
  l.lightType = MDLLightTypePoint, l.attenuationEndDistance = 20;
  const CGFloat *near = CGColorGetComponents([l irradianceAtPoint:(V3){0, 0, 1}]);
  CGFloat at1 = near ? near[0] : 0;
  const CGFloat *far = CGColorGetComponents([l irradianceAtPoint:(V3){0, 0, 2}]);
  CHECK(at1 > 0 && far && far[0] < at1);
  [l setColorByTemperature:2000];
  const CGFloat *warm = CGColorGetComponents(l.color);
  CHECK(warm && warm[0] > warm[2] + .2);
  MDLPhotometricLight *lone = [MDLPhotometricLight new];  // of no file: the same to all sides
  lone.attenuationEndDistance = 20;
  const CGFloat *side = CGColorGetComponents([lone irradianceAtPoint:(V3){1, 0, 0}]);
  CGFloat beside = side ? side[0] : 0;
  const CGFloat *above = CGColorGetComponents([lone irradianceAtPoint:(V3){0, 1, 0}]);
  CHECK(beside > 0 && above && fabs(above[0] - beside) < 1e-4);
  [lone generateSphericalHarmonicsFromLight:2], [lone generateCubemapFromLight:8];
  // ---- Baking: the ground is darker right under a box, and lighter under a lamp ----
  MDLMesh *ground = [[MDLMesh alloc] initPlaneWithExtent:(V3){10, 0, 10} segments:(vector_uint2){10, 10} geometryType:MDLGeometryTypeTriangles allocator:nil], *box = [[MDLMesh alloc] initBoxWithExtent:(V3){2, 1, 2} segments:(vector_uint3){1, 1, 1} inwardNormals:NO geometryType:MDLGeometryTypeTriangles allocator:nil];
  M4 up = matrix_identity_float4x4;
  up.columns[3].y = .7, box.transform = [[MDLTransform alloc] initWithMatrix:up];
  CHECK([ground generateAmbientOcclusionVertexColorsWithRaysPerSample:64 attenuationFactor:.9 objectsToConsider:@[box] vertexAttributeNamed:MDLVertexAttributeOcclusionValue]);
  NSUInteger middle = 0, corner = 0;
  for (NSUInteger i = 0; i < ground.vertexCount; i++) {
    V3 q = value(ground, MDLVertexAttributePosition, i).xyz;
    if (simd_length(q) < .1) middle = i;
    if (q.x > 4.9 && q.z > 4.9) corner = i;
  }
  CHECK(middle != corner && value(ground, MDLVertexAttributeOcclusionValue, middle).x < value(ground, MDLVertexAttributeOcclusionValue, corner).x - .2);
  l.color = UIColor.whiteColor.CGColor, up.columns[3].y = 3, l.transform = [[MDLTransform alloc] initWithMatrix:up];
  CHECK([ground generateLightMapVertexColorsWithLightsToConsider:@[l] objectsToConsider:@[] vertexAttributeNamed:MDLVertexAttributeColor]);
  CHECK(value(ground, MDLVertexAttributeColor, middle).x > value(ground, MDLVertexAttributeColor, corner).x);
  ground.submeshes[0].material = m;
  [ground addUnwrappedTextureCoordinatesForAttributeNamed:@"light"];
  CHECK([ground generateAmbientOcclusionTextureWithSize:(vector_int2){32, 32} raysPerSample:16 attenuationFactor:.9 objectsToConsider:@[box] vertexAttributeNamed:@"light" materialPropertyNamed:@"shade"]);
  MDLTexture *shade = [ground.submeshes[0].material propertyNamed:@"shade"].textureSamplerValue.texture;
  CHECK(shade.dimensions.x == 32 && shade.texelDataWithTopLeftOrigin.length > 0);
}
