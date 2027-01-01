// The shapes it makes: closed, of the right size, seen from outside, with normals that agree with their faces.
#import "Check.h"

#define SHAPE(X, Y, Z, inside, by, ...) ({ \
  MDLMesh *m_ = (__VA_ARGS__); double agree_, v_ = volume(m_, NULL, &agree_); V3 size_ = m_.boundingBox.maxBounds - m_.boundingBox.minBounds; \
  AT(size_, X, Y, Z, 1e-4); check(fabs(v_ - (inside)) <= (by), __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%s holds %g, not %s", #__VA_ARGS__, v_, #inside]); \
  check(agree_ > .5, __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"the normals of %s agree by %g", #__VA_ARGS__, agree_]); m_; })
void shapes(void) {
  MDLGeometryType tri = MDLGeometryTypeTriangles, quad = MDLGeometryTypeQuads;
  MDLMesh *box = SHAPE(1, 2, 3, 6, 1e-4, [[MDLMesh alloc] initBoxWithExtent:(V3){1, 2, 3} segments:(vector_uint3){1, 2, 3} inwardNormals:NO geometryType:quad allocator:nil]);
  CHECK(box.submeshes.count == 1 && box.submeshes[0].geometryType == quad && box.submeshes[0].indexCount == 4 * 2 * (2 + 3 + 6));
  double agree, inside = volume([[MDLMesh alloc] initBoxWithExtent:(V3){1, 1, 1} segments:(vector_uint3){1, 1, 1} inwardNormals:YES geometryType:tri allocator:nil], NULL, &agree);
  NEAR(inside, -1, 1e-4), NEAR(agree, 1, 1e-4);
  double ball = 4 / 3. * M_PI;
  SHAPE(2, 2, 2, ball, .04, [[MDLMesh alloc] initSphereWithExtent:(V3){2, 2, 2} segments:(vector_uint2){48, 24} inwardNormals:NO geometryType:tri allocator:nil]);
  SHAPE(1, 2, 3, ball * 6 / 8, .04, [MDLMesh newEllipsoidWithRadii:(V3){1, 2, 3} radialSegments:48 verticalSegments:24 geometryType:quad inwardNormals:NO hemisphere:NO allocator:nil]);
  SHAPE(2, 1, 2, ball / 2, .03, [[MDLMesh alloc] initHemisphereWithExtent:(V3){2, 2, 2} segments:(vector_uint2){48, 12} inwardNormals:NO cap:YES geometryType:tri allocator:nil]);
  SHAPE(2, 3, 2, M_PI * 3, .03, [[MDLMesh alloc] initCylinderWithExtent:(V3){2, 3, 2} segments:(vector_uint2){64, 2} inwardNormals:NO topCap:YES bottomCap:YES geometryType:tri allocator:nil]);
  SHAPE(2, 1, 4, M_PI * 2, .03, [MDLMesh newCylinderWithHeight:1 radii:(V2){1, 2} radialSegments:64 verticalSegments:1 geometryType:quad inwardNormals:NO allocator:nil]);
  SHAPE(2, 3, 2, M_PI, .03, [[MDLMesh alloc] initConeWithExtent:(V3){2, 3, 2} segments:(vector_uint2){64, 3} inwardNormals:NO cap:YES geometryType:tri allocator:nil]);
  SHAPE(2, 4, 2, ball + 2 * M_PI, .08, [[MDLMesh alloc] initCapsuleWithExtent:(V3){2, 4, 2} cylinderSegments:(vector_uint2){48, 1} hemisphereSegments:12 inwardNormals:NO geometryType:tri allocator:nil]);
  MDLMesh *twenty = [MDLMesh newIcosahedronWithRadius:1 inwardNormals:NO allocator:nil];
  double area;
  NEAR(volume(twenty, &area, &agree), 2.536, .01), NEAR(area, 9.574, .01);
  CHECK(agree > .5);
  MDLMesh *plane = [[MDLMesh alloc] initPlaneWithExtent:(V3){4, 0, 2} segments:(vector_uint2){2, 2} geometryType:tri allocator:nil];
  volume(plane, &area, &agree);
  NEAR(area, 8, 1e-4), NEAR(agree, 1, 1e-4);
  CHECK(plane.vertexCount == 9 && plane.submeshes[0].indexCount == 24);
  AT(value(plane, MDLVertexAttributeNormal, 4).xyz, 0, 1, 0, 1e-5);
  // Every point of a sphere looks away from its middle, and its texture coordinates are between 0 and 1.
  MDLMesh *s = [[MDLMesh alloc] initSphereWithExtent:(V3){2, 2, 2} segments:(vector_uint2){12, 8} inwardNormals:NO geometryType:tri allocator:nil];
  BOOL away = YES, within = YES;
  for (NSUInteger i = 0; i < s.vertexCount; i++) {
    away &= simd_distance(value(s, MDLVertexAttributePosition, i).xyz, value(s, MDLVertexAttributeNormal, i).xyz) < 1e-4;
    V4 t = value(s, MDLVertexAttributeTextureCoordinate, i);
    within &= t.x >= 0 && t.x <= 1 && t.y >= 0 && t.y <= 1;
  }
  CHECK(away), CHECK(within);
  // Nothing sensible asked for: something small, or nothing, but no crash.
  for (int i = 0; i < 6; i++) {
    MDLGeometryType type = (MDLGeometryType)i;
    (void)[[MDLMesh alloc] initBoxWithExtent:(V3){0, NAN, -1} segments:(vector_uint3){0, 0, 0} inwardNormals:NO geometryType:type allocator:nil];
    (void)[[MDLMesh alloc] initSphereWithExtent:(V3){1, 1, 1} segments:(vector_uint2){0, 0} inwardNormals:NO geometryType:type allocator:nil];
    (void)[[MDLMesh alloc] initPlaneWithExtent:(V3){1, 1, 0} segments:(vector_uint2){i == 2 ? UINT32_MAX : 200, 200} geometryType:type allocator:nil];
    (void)[[MDLMesh alloc] initCapsuleWithExtent:(V3){1, 1, 1} cylinderSegments:(vector_uint2){1, 1} hemisphereSegments:-4 inwardNormals:NO geometryType:type allocator:nil];
    (void)[[MDLMesh alloc] initConeWithExtent:(V3){1, 1, 1} segments:(vector_uint2){2, 1} inwardNormals:NO cap:YES geometryType:type allocator:nil];
  }
  // Subdivided: rounder and with four faces for each. The first mesh stays.
  MDLMesh *fine = [MDLMesh newSubdividedMesh:twenty submeshIndex:0 subdivisionLevels:2];
  CHECK(fine.submeshes[0].indexCount == twenty.submeshes[0].indexCount * 16 && twenty.submeshes[0].indexCount == 60);
  CHECK(volume(fine, NULL, &agree) > 2.6);
  CHECK(![MDLMesh newSubdividedMesh:twenty submeshIndex:5 subdivisionLevels:1]);
}
