// Values over time, transforms, and the tree of objects.
#import "Check.h"

static M4 moved(float x, float y, float z) { M4 m = matrix_identity_float4x4; m.columns[3] = (V4){x, y, z, 1}; return m; }
void values(void) {
  MDLAnimatedScalar *s = [MDLAnimatedScalar new];
  CHECK(!s.isAnimated && s.timeSampleCount == 0 && [s floatAtTime:3] == 0);
  [s setFloat:10 atTime:2], [s setFloat:0 atTime:1], [s setFloat:30 atTime:4];
  SAME(s.keyTimes, (@[@1, @2, @4]));
  CHECK(s.isAnimated && s.minimumTime == 1 && s.maximumTime == 4 && s.precision == MDLDataPrecisionFloat);
  NEAR([s floatAtTime:1.5], 5, 1e-5), NEAR([s floatAtTime:3], 20, 1e-5), NEAR([s floatAtTime:0], 0, 0), NEAR([s floatAtTime:9], 30, 0);
  MDLAnimatedScalar *t = [s copy];
  s.interpolation = MDLAnimatedValueInterpolationConstant;
  NEAR([s floatAtTime:1.9], 0, 0), NEAR([t floatAtTime:1.5], 5, 1e-5);
  [s setFloat:7 atTime:2];
  CHECK(s.timeSampleCount == 3 && [s floatAtTime:2] == 7 && [t floatAtTime:2] == 10);
  double at[2] = {0};
  CHECK([s getTimes:at maxCount:2] == 2 && at[1] == 2);
  [s clear];
  CHECK(s.timeSampleCount == 0);
  double many[] = {1, 2, 3}, times[] = {0, 1, 2}, back[3] = {0};
  [s resetWithDoubleArray:many atTimes:times count:3];
  CHECK(s.precision == MDLDataPrecisionDouble && [s getDoubleArray:back maxCount:3] == 3 && back[2] == 3);

  MDLAnimatedVector3 *v = [MDLAnimatedVector3 new];
  [v setFloat3:(V3){0, 2, 4} atTime:0], [v setFloat3:(V3){2, 2, 0} atTime:1];
  AT([v float3AtTime:.5], 1, 2, 2, 1e-5);
  MDLAnimatedQuaternion *q = [MDLAnimatedQuaternion new];
  [q setFloatQuaternion:simd_quaternion(0.f, (V3){0, 1, 0}) atTime:0], [q setFloatQuaternion:simd_quaternion((float)M_PI_2, (V3){0, 1, 0}) atTime:1];
  NEAR(simd_angle([q floatQuaternionAtTime:.5]), M_PI_4, 1e-4);
  MDLAnimatedVector3Array *a = [[MDLAnimatedVector3Array alloc] initWithElementCount:2];
  V3 pair[] = {{1, 1, 1}, {2, 2, 2}}, later[] = {{3, 3, 3}, {4, 4, 4}}, got[2] = {0};
  [a setFloat3Array:pair count:2 atTime:0], [a setFloat3Array:later count:2 atTime:1];
  CHECK(a.elementCount == 2 && [a getFloat3Array:got maxCount:2 atTime:.5] == 2);
  AT(got[1], 3, 3, 3, 1e-5);
  MDLMatrix4x4Array *m = [[MDLMatrix4x4Array alloc] initWithElementCount:1];
  M4 one = moved(1, 2, 3), none;
  [m setFloat4x4Array:&one count:1];
  CHECK([m getFloat4x4Array:&none maxCount:1] == 1 && none.columns[3].y == 2);

  // ---- Transforms ----
  MDLTransform *f = [MDLTransform new];
  CHECK(simd_equal(f.matrix, matrix_identity_float4x4));
  f.translation = (V3){1, 2, 3}, f.scale = (V3){2, 2, 2}, f.rotation = (V3){0, M_PI_2, 0};
  AT(simd_mul(f.matrix, (V4){1, 0, 0, 1}).xyz, 1, 2, 1, 1e-5);  // twice as large, turned about y, then moved
  MDLTransform *g = [[MDLTransform alloc] initWithMatrix:f.matrix];
  AT(g.translation, 1, 2, 3, 1e-5), AT(g.scale, 2, 2, 2, 1e-5), AT(g.rotation, 0, M_PI_2, 0, 1e-3);
  [f setIdentity], [f setTranslation:(V3){0, 0, 0} forTime:0], [f setTranslation:(V3){4, 0, 0} forTime:2];
  AT([f translationAtTime:1], 2, 0, 0, 1e-5);
  CHECK(f.maximumTime == 2 && f.keyTimes.count == 2);
  AT([f localTransformAtTime:1].columns[3].xyz, 2, 0, 0, 1e-5);
  MDLTransformStack *k = [MDLTransformStack new];
  [[k addTranslateOp:@"move" inverse:false].animatedValue setFloat3:(V3){1, 0, 0} atTime:0];
  [[k addRotateZOp:@"turn" inverse:false].animatedValue setFloat:M_PI_2 atTime:0];
  [[k addTranslateOp:@"back" inverse:true].animatedValue setFloat3:(V3){1, 0, 0} atTime:0];
  CHECK(k.count == 3 && k.transformOps[2].IsInverseOp && [k animatedValueWithName:@"turn"] != nil && ![k animatedValueWithName:@"other"]);
  AT(simd_mul([k float4x4AtTime:0], (V4){1, 0, 0, 1}).xyz, 1, 0, 0, 1e-5);  // the point it turns about
  AT(simd_mul([k float4x4AtTime:0], (V4){2, 0, 0, 1}).xyz, 1, 1, 0, 1e-5);

  // ---- Objects ----
  MDLObject *top = [MDLObject new], *arm = [MDLObject new], *hand = [MDLObject new];
  top.name = @"top", arm.name = @"arm", hand.name = @"hand";
  [top addChild:arm], [arm addChild:hand];
  CHECK(arm.parent == top && top.children.count == 1 && top.children[0] == arm);
  SAME(hand.path, @"/top/arm/hand");
  CHECK([top objectAtPath:@"/top/arm/hand"] == hand);
  arm.transform = [[MDLTransform alloc] initWithMatrix:moved(1, 0, 0)], hand.transform = [[MDLTransform alloc] initWithMatrix:moved(0, 5, 0)];
  AT([MDLTransform globalTransformWithObject:hand atTime:0].columns[3].xyz, 1, 5, 0, 1e-5);
  ((MDLTransform *)hand.transform).resetsTransform = YES;
  AT([MDLTransform globalTransformWithObject:hand atTime:0].columns[3].xyz, 0, 5, 0, 1e-5);
  MDLMesh *box = [[MDLMesh alloc] initBoxWithExtent:(V3){2, 2, 2} segments:(vector_uint3){1, 1, 1} inwardNormals:NO geometryType:MDLGeometryTypeTriangles allocator:nil];
  [hand addChild:box];
  AT([top boundingBoxAtTime:0].maxBounds, 1, 6, 1, 1e-5);
  __block int found = 0;
  BOOL stop = NO;
  [top enumerateChildObjectsOfClass:MDLMesh.class root:top usingBlock:^(MDLObject *o, BOOL *end) { found += o == box, *end = YES; } stopPointer:&stop];
  CHECK(found == 1 && stop);
  MDLAsset *asset = [MDLAsset new];
  [asset addObject:top];
  CHECK(asset.count == 1 && asset[0] == top && [asset objectAtPath:@"/top/arm"] == arm && first(asset) == box);
  AT(asset.boundingBox.minBounds, -1, 4, -1, 1e-5);
  [asset removeObject:top];
  CHECK(asset.count == 0);
  [hand addChild:top];  // a ring must not hang anything
  [top boundingBoxAtTime:0], (void)top.path, (void)[top objectAtPath:@"/no/such"];
  [hand.children removeObject:top];
}
