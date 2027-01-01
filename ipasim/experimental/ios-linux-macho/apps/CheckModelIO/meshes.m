// Descriptors, submeshes, and what a mesh does with its points.
#import "Check.h"

static MDLMesh *cube(void) {  // eight points that its faces share, without normals
  float p[24];
  for (int i = 0; i < 8; i++) p[i * 3] = i & 1, p[i * 3 + 1] = i >> 1 & 1, p[i * 3 + 2] = i >> 2;
  uint8_t f[] = {0, 2, 3, 1, 4, 5, 7, 6, 0, 1, 5, 4, 2, 6, 7, 3, 0, 4, 6, 2, 1, 3, 7, 5};
  MDLMeshBufferDataAllocator *a = [MDLMeshBufferDataAllocator new];
  MDLVertexDescriptor *d = [MDLVertexDescriptor new];
  d.attributes[0] = [[MDLVertexAttribute alloc] initWithName:MDLVertexAttributePosition format:MDLVertexFormatFloat3 offset:0 bufferIndex:0];
  d.layouts[0] = [[MDLVertexBufferLayout alloc] initWithStride:12];
  MDLSubmesh *s = [[MDLSubmesh alloc] initWithName:@"six" indexBuffer:[a newBufferWithData:[NSData dataWithBytes:f length:24] type:MDLMeshBufferTypeIndex] indexCount:24 indexType:MDLIndexBitDepthUInt8 geometryType:MDLGeometryTypeQuads material:nil];
  return [[MDLMesh alloc] initWithVertexBuffer:[a newBufferWithData:[NSData dataWithBytes:p length:sizeof p] type:MDLMeshBufferTypeVertex] vertexCount:8 descriptor:d submeshes:@[s]];
}
void meshes(void) {
  MDLVertexDescriptor *d = [MDLVertexDescriptor new];
  [d addOrReplaceAttribute:[[MDLVertexAttribute alloc] initWithName:MDLVertexAttributePosition format:MDLVertexFormatFloat3 offset:0 bufferIndex:0]];
  [d addOrReplaceAttribute:[[MDLVertexAttribute alloc] initWithName:MDLVertexAttributeColor format:MDLVertexFormatUChar4Normalized offset:0 bufferIndex:0]];
  [d addOrReplaceAttribute:[[MDLVertexAttribute alloc] initWithName:MDLVertexAttributeTextureCoordinate format:MDLVertexFormatHalf2 offset:0 bufferIndex:1]];
  [d setPackedOffsets], [d setPackedStrides];
  CHECK([d attributeNamed:MDLVertexAttributeColor].offset == 12 && [d attributeNamed:MDLVertexAttributeTextureCoordinate].offset == 0);
  CHECK(d.layouts[0].stride == 16 && d.layouts[1].stride == 4 && ![d attributeNamed:@"other"]);
  MDLVertexDescriptor *e = [d copy];
  [e attributeNamed:MDLVertexAttributeColor].offset = 99;
  CHECK([d attributeNamed:MDLVertexAttributeColor].offset == 12 && [[d copy] isEqual:d] && ![e isEqual:d]);
  [e removeAttributeNamed:MDLVertexAttributeColor];
  CHECK(![e attributeNamed:MDLVertexAttributeColor]);

  // ---- Submeshes in other shapes and sizes ----
  MDLMesh *box = cube();
  NEAR(volume(box, NULL, NULL), 1, 1e-5);
  MDLSubmesh *s = box.submeshes[0], *t = [[MDLSubmesh alloc] initWithMDLSubmesh:s indexType:MDLIndexBitDepthUInt16 geometryType:MDLGeometryTypeTriangles];
  CHECK(t.indexCount == 36 && t.indexType == MDLIndexBitDepthUInt16 && t.indexBuffer.length >= 72 && indexAt(t, 0) == 0);
  CHECK(![[MDLSubmesh alloc] initWithMDLSubmesh:t indexType:MDLIndexBitDepthUInt16 geometryType:MDLGeometryTypeVariableTopology] || t.indexCount == 36);
  id<MDLMeshBuffer> wide = [s indexBufferAsIndexType:MDLIndexBitDepthUInt32];
  CHECK(wide.length == 96 && ((const uint32_t *)wide.map.bytes)[1] == 2);
  uint16_t strip[] = {0, 1, 2, 3};
  MDLSubmesh *r = [[MDLSubmesh alloc] initWithIndexBuffer:[[MDLMeshBufferData alloc] initWithType:MDLMeshBufferTypeIndex data:[NSData dataWithBytes:strip length:8]] indexCount:4 indexType:MDLIndexBitDepthUInt16 geometryType:MDLGeometryTypeTriangleStrips material:nil];
  r = [[MDLSubmesh alloc] initWithMDLSubmesh:r indexType:MDLIndexBitDepthUInt32 geometryType:MDLGeometryTypeTriangles];
  CHECK(r.indexCount == 6 && indexAt(r, 3) != indexAt(r, 4) && indexAt(r, 3) + indexAt(r, 4) + indexAt(r, 5) == 6);

  // Strips show the same faces from the same side: some that share a side, and some that share nothing, after an even and an odd number.
  uint32_t faces[] = {0, 1, 2, 2, 1, 3, 4, 5, 6, 7, 8, 9, 9, 8, 10};
  for (int n = 1; n <= 5; n++) {
    MDLSubmesh *each = [[MDLSubmesh alloc] initWithIndexBuffer:[[MDLMeshBufferData alloc] initWithType:MDLMeshBufferTypeIndex data:[NSData dataWithBytes:faces length:n * 12]] indexCount:n * 3 indexType:MDLIndexBitDepthUInt32 geometryType:MDLGeometryTypeTriangles material:nil];
    MDLSubmesh *joined = [[MDLSubmesh alloc] initWithMDLSubmesh:each indexType:MDLIndexBitDepthUInt32 geometryType:MDLGeometryTypeTriangleStrips];
    if (n == 2) CHECK(joined.indexCount == 4);
    NSMutableArray *seen = [NSMutableArray new], *wanted = [NSMutableArray new];
    for (NSUInteger k = 0; k + 2 < joined.indexCount; k++) {  // as OpenGL and Metal take a strip apart
      uint32_t p[3] = {indexAt(joined, k), indexAt(joined, k + 1 + (k & 1)), indexAt(joined, k + 2 - (k & 1))};
      int low = p[0] < p[1] && p[0] < p[2] ? 0 : p[1] < p[2] ? 1 : 2;
      if (p[0] != p[1] && p[1] != p[2] && p[2] != p[0]) [seen addObject:@[@(p[low]), @(p[(low + 1) % 3]), @(p[(low + 2) % 3])]];
    }
    for (int k = 0; k < n; k++) { uint32_t *p = faces + k * 3; int low = p[0] < p[1] && p[0] < p[2] ? 0 : p[1] < p[2] ? 1 : 2; [wanted addObject:@[@(p[low]), @(p[(low + 1) % 3]), @(p[(low + 2) % 3])]]; }
    SAME(seen, wanted);
  }

  // ---- Normals ----
  MDLMesh *round = cube();
  [round addNormalsWithAttributeNamed:nil creaseThreshold:0];
  CHECK(round.vertexCount == 8);
  AT(value(round, MDLVertexAttributeNormal, 7).xyz, .57735, .57735, .57735, .01);
  MDLMesh *sharp = cube();
  [sharp addNormalsWithAttributeNamed:MDLVertexAttributeNormal creaseThreshold:.5];
  double agree;
  NEAR(volume(sharp, NULL, &agree), 1, 1e-5);
  CHECK(sharp.vertexCount == 24), NEAR(agree, 1, 1e-4);

  // ---- Tangents: along the texture's u, at right angles to the normal ----
  MDLMesh *plane = [[MDLMesh alloc] initPlaneWithExtent:(V3){2, 0, 2} segments:(vector_uint2){2, 2} geometryType:MDLGeometryTypeTriangles allocator:nil];
  [plane addTangentBasisForTextureCoordinateAttributeNamed:MDLVertexAttributeTextureCoordinate normalAttributeNamed:MDLVertexAttributeNormal tangentAttributeNamed:MDLVertexAttributeTangent];
  V4 g = value(plane, MDLVertexAttributeTangent, 4), a = value(plane, MDLVertexAttributePosition, 0), b = value(plane, MDLVertexAttributePosition, 1), u = value(plane, MDLVertexAttributeTextureCoordinate, 0), w = value(plane, MDLVertexAttributeTextureCoordinate, 1);
  NEAR(simd_length(g.xyz), 1, 1e-4), NEAR(fabs(g.w), 1, 1e-4), NEAR(simd_dot(g.xyz, (V3){0, 1, 0}), 0, 1e-4);
  if (fabs(u.x - w.x) > .01) NEAR(simd_dot(simd_normalize(b.xyz - a.xyz), g.xyz) * (w.x > u.x ? 1 : -1), 1, 1e-3);
  [plane addTangentBasisForTextureCoordinateAttributeNamed:MDLVertexAttributeTextureCoordinate tangentAttributeNamed:MDLVertexAttributeTangent bitangentAttributeNamed:MDLVertexAttributeBitangent];
  NEAR(fabs(simd_dot(value(plane, MDLVertexAttributeBitangent, 4).xyz, value(plane, MDLVertexAttributeTangent, 4).xyz)), 0, 1e-3);

  // ---- Attributes ----
  V4 before = value(plane, MDLVertexAttributeTextureCoordinate, 1);
  [plane flipTextureCoordinatesInAttributeNamed:MDLVertexAttributeTextureCoordinate];
  NEAR(value(plane, MDLVertexAttributeTextureCoordinate, 1).y, 1 - before.y, 1e-5);
  float marks[9] = {0, 1, 2, 3, 4, 5, 6, 7, 8};
  [plane addAttributeWithName:@"mark" format:MDLVertexFormatFloat type:@"" data:[NSData dataWithBytes:marks length:36] stride:4];
  CHECK([plane vertexAttributeDataForAttributeNamed:@"mark"].format == MDLVertexFormatFloat && value(plane, @"mark", 5).x == 5);
  [plane removeAttributeNamed:@"mark"];
  CHECK(![plane vertexAttributeDataForAttributeNamed:@"mark"]);
  [plane addAttributeWithName:MDLVertexAttributeOcclusionValue format:MDLVertexFormatFloat];
  CHECK([plane vertexAttributeDataForAttributeNamed:MDLVertexAttributeOcclusionValue] != nil);
  // What takes the place of an attribute takes that of its memory too.
  NSUInteger had = plane.vertexBuffers.count;
  float grown[9];
  for (int i = 0; i < 9; i++) grown[i] = i / 10.f;
  for (int k = 0; k < 5; k++) [plane replaceAttributeNamed:MDLVertexAttributeOcclusionValue withData:({ MDLVertexAttributeData *v = [MDLVertexAttributeData new]; v.dataStart = grown, v.stride = 4, v.format = MDLVertexFormatFloat, v.bufferSize = 36; v; })];
  CHECK(plane.vertexBuffers.count <= had), NEAR(value(plane, MDLVertexAttributeOcclusionValue, 8).x, .8, 1e-6);
  [plane replaceAttributeNamed:MDLVertexAttributeOcclusionValue withData:[plane vertexAttributeDataForAttributeNamed:MDLVertexAttributeOcclusionValue]];
  NEAR(value(plane, MDLVertexAttributeOcclusionValue, 8).x, .8, 1e-6);
  // Two that take turns, more often than there can be buffers.
  [plane addAttributeWithName:@"mark" format:MDLVertexFormatFloat type:@"" data:[NSData dataWithBytes:marks length:36] stride:4];
  had = plane.vertexBuffers.count;
  for (int k = 0; k < 600; k++) {
    MDLVertexAttributeData *v = [MDLVertexAttributeData new];
    v.dataStart = k % 2 ? marks : grown, v.stride = 4, v.format = MDLVertexFormatFloat, v.bufferSize = 36;
    [plane replaceAttributeNamed:k % 2 ? @"mark" : MDLVertexAttributeOcclusionValue withData:v];
  }
  CHECK(plane.vertexBuffers.count <= had);
  NEAR(value(plane, MDLVertexAttributeOcclusionValue, 8).x, .8, 1e-6), NEAR(value(plane, @"mark", 5).x, 5, 1e-6);
  [plane removeAttributeNamed:@"mark"];
  // Another layout moves the bytes; what is new in it is there with its first value.
  d = [MDLVertexDescriptor new];
  [d addOrReplaceAttribute:[[MDLVertexAttribute alloc] initWithName:MDLVertexAttributeNormal format:MDLVertexFormatChar4Normalized offset:0 bufferIndex:0]];
  [d addOrReplaceAttribute:[[MDLVertexAttribute alloc] initWithName:MDLVertexAttributePosition format:MDLVertexFormatFloat4 offset:0 bufferIndex:1]];
  MDLVertexAttribute *paint = [[MDLVertexAttribute alloc] initWithName:MDLVertexAttributeColor format:MDLVertexFormatFloat4 offset:0 bufferIndex:0];
  paint.initializationValue = (V4){.25, .5, .75, 1};
  [d addOrReplaceAttribute:paint], [d setPackedOffsets], [d setPackedStrides];
  V4 place = value(plane, MDLVertexAttributePosition, 7);
  plane.vertexDescriptor = d;
  CHECK(plane.vertexBuffers.count == 2 && plane.vertexBuffers[0].length >= 9 * 20 && plane.vertexBuffers[1].length >= 9 * 16);
  AT(value(plane, MDLVertexAttributePosition, 7).xyz, place.x, place.y, place.z, 1e-5), AT(value(plane, MDLVertexAttributeNormal, 3).xyz, 0, 1, 0, .01);
  IS4(value(plane, MDLVertexAttributeColor, 2), .25, .5, .75, 1, 1e-5);

  // ---- Unique points, unwrapping ----
  NSError *error = nil;
  CHECK([box makeVerticesUniqueAndReturnError:&error] && !error);
  CHECK(box.vertexCount == 24), NEAR(volume(box, NULL, NULL), 1, 1e-5);
  MDLMesh *ball = [[MDLMesh alloc] initSphereWithExtent:(V3){1, 1, 1} segments:(vector_uint2){8, 6} inwardNormals:NO geometryType:MDLGeometryTypeTriangles allocator:nil];
  double was = volume(ball, NULL, NULL);
  [ball addUnwrappedTextureCoordinatesForAttributeNamed:@"light"];
  NEAR(volume(ball, NULL, NULL), was, 1e-4);
  BOOL within = [ball vertexAttributeDataForAttributeNamed:@"light"] != nil;
  for (NSUInteger i = 0; i < ball.vertexCount; i++) { V4 v = value(ball, @"light", i); within &= v.x >= 0 && v.x <= 1 && v.y >= 0 && v.y <= 1; }
  CHECK(within);

  // Points without faces stay as they are.
  MDLMesh *points = cube();
  [points.submeshes removeAllObjects];
  CHECK([points makeVerticesUniqueAndReturnError:&error] && points.vertexCount == 8 && value(points, MDLVertexAttributePosition, 7).x == 1);
  // A layout without a stride: the points are close together.
  MDLMesh *tight = cube();
  d = [tight.vertexDescriptor copy], d.layouts[0].stride = 0;
  tight = [[MDLMesh alloc] initWithVertexBuffer:tight.vertexBuffers[0] vertexCount:8 descriptor:d submeshes:tight.submeshes];
  NEAR(volume(tight, NULL, NULL), 1, 1e-5);
  tight = [MDLMesh newSubdividedMesh:tight submeshIndex:0 subdivisionLevels:1];
  CHECK(volume(tight, NULL, NULL) > .3);

  // ---- What does not fit together ----
  MDLMesh *odd = cube();
  odd.vertexCount = 1 << 30;  // more than its buffer has
  volume(odd, NULL, NULL), [odd addNormalsWithAttributeNamed:nil creaseThreshold:.5], [odd addUnwrappedTextureCoordinatesForAttributeNamed:@"t"], (void)odd.boundingBox;
  uint32_t far[] = {0, 1, 5000000, 2, UINT32_MAX, 3};
  MDLSubmesh *wild = [[MDLSubmesh alloc] initWithIndexBuffer:[[MDLMeshBufferData alloc] initWithType:MDLMeshBufferTypeIndex data:[NSData dataWithBytes:far length:24]] indexCount:600 indexType:MDLIndexBitDepthUInt32 geometryType:MDLGeometryTypeTriangles material:nil];
  odd = cube(), [odd.submeshes addObject:wild];
  [odd addNormalsWithAttributeNamed:nil creaseThreshold:.9], [odd makeVerticesUniqueAndReturnError:NULL], [odd addUnwrappedTextureCoordinatesForAttributeNamed:@"t"];
  BOOL refused = NO;
  @try { [odd addTangentBasisForTextureCoordinateAttributeNamed:@"none" tangentAttributeNamed:MDLVertexAttributeTangent bitangentAttributeNamed:nil]; } @catch (NSException *x) { refused = YES; }
  CHECK(refused);
  (void)[MDLMesh newSubdividedMesh:odd submeshIndex:1 subdivisionLevels:3];
  MDLMesh *empty = [[MDLMesh alloc] initWithBufferAllocator:nil];
  [empty addNormalsWithAttributeNamed:nil creaseThreshold:0], [empty makeVerticesUniqueAndReturnError:NULL], (void)empty.boundingBox, (void)[empty vertexAttributeDataForAttributeNamed:MDLVertexAttributePosition];
  CHECK(empty.vertexCount == 0);
}
