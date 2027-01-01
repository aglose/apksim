// .obj with its materials, .stl and .ply, read and written; and damaged ones.
#import "Check.h"

static MDLAsset *read_(NSURL *u, NSError **error) { return [[MDLAsset alloc] initWithURL:u vertexDescriptor:nil bufferAllocator:nil preserveTopology:YES error:error]; }
static NSData *made(NSUInteger seed, NSData *from) {  // some bytes changed, cut out or doubled; the same for each seed
  __block uint64_t r = seed * 6364136223846793005ull + 1442695040888963407ull;
  uint32_t (^next)(uint32_t) = ^uint32_t(uint32_t most) { r ^= r << 13, r ^= r >> 7, r ^= r << 17; return (uint32_t)((r >> 16) % most); };
  NSMutableData *d = [from mutableCopy];
  for (uint32_t n = 1 + next(5); n && d.length > 8; n--) {
    uint32_t at = next((uint32_t)d.length), length = 1 + next(20);
    length = MIN(length, (uint32_t)d.length - at);
    switch (next(5)) {
      case 0: ((uint8_t *)d.mutableBytes)[at] ^= 1 << next(8); break;
      case 1: [d replaceBytesInRange:NSMakeRange(at, length) withBytes:NULL length:0]; break;
      case 2: { NSData *p = [d subdataWithRange:NSMakeRange(at, length)]; [d replaceBytesInRange:NSMakeRange(next((uint32_t)d.length), 0) withBytes:p.bytes length:length]; break; }
      case 3: { static const char *odd[] = {"-1", "0", "4294967295", "9999999999999999999", "nan", "1e999", "/", "//", "\n", "\xff\xfe", "-", "inf", " ", "\\\r", "\\\r\n", "\\\n"}; const char *o = odd[next(16)]; [d replaceBytesInRange:NSMakeRange(at, MIN(length, 3)) withBytes:o length:strlen(o)]; break; }
      default: d.length = at; break;
    }
  }
  return d;
}
void files(void) {
  CHECK([MDLAsset canImportFileExtension:@"obj"] && [MDLAsset canImportFileExtension:@"stl"] && [MDLAsset canImportFileExtension:@"ply"] && [MDLAsset canImportFileExtension:@"usdz"] && ![MDLAsset canImportFileExtension:@"txt"]);
  CHECK([MDLAsset canExportFileExtension:@"obj"] && ![MDLAsset canExportFileExtension:@"jpg"]);
  // ---- .obj ----
  file(@"paint.mtl", @"newmtl red\nKd 1 0 0\nKs .5 .5 .5\nNs 32\nd .5\nnewmtl board\nKd 1 1 1\nmap_Kd board.png\n");
  NSString *obj = @"# a house\nmtllib paint.mtl\no wall\nv 0 0 0\nv 2 0 0\nv 2 1 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 1 1\nvt 0 1\nvn 0 0 1\nusemtl red\nf 1/1/1 2/2/1 3/3/1 4/4/1\nusemtl board\nf -4//1 -3//1 \\\n -2//1\no roof\nv 0 1 0\nv 2 1 0\nv 1 2 0\nf 5 6 7\n";
  NSURL *u = file(@"house.obj", obj);
  MDLAsset *a = [[MDLAsset alloc] initWithURL:u];
  SAME(a.URL, u);
  NSArray<MDLMesh *> *all = (id)[a childObjectsOfClass:MDLMesh.class];
  NEED(all.count == 2);
  SAME(all[0].name, @"wall"), SAME(all[1].name, @"roof");
  CHECK(all[0].submeshes.count == 2 && all[0].submeshes[0].geometryType == MDLGeometryTypeTriangles && all[0].submeshes[0].indexCount == 6);
  AT(all[0].boundingBox.maxBounds, 2, 1, 0, 1e-6), AT(a.boundingBox.maxBounds, 2, 2, 0, 1e-6);
  double area;
  volume(all[0], &area, NULL), NEAR(area, 3, 1e-5);
  MDLMaterial *red = all[0].submeshes[0].material, *board = all[0].submeshes[1].material;
  SAME(red.name, @"red"), SAME(board.name, @"board");
  AT([red propertyWithSemantic:MDLMaterialSemanticBaseColor].float3Value, 1, 0, 0, 1e-5);
  NEAR([red propertyWithSemantic:MDLMaterialSemanticSpecularExponent].floatValue, 32, 0), NEAR([red propertyWithSemantic:MDLMaterialSemanticOpacity].floatValue, .5, 1e-5);
  MDLMaterialProperty *map = [board propertyWithSemantic:MDLMaterialSemanticBaseColor];
  CHECK(map.type == MDLMaterialPropertyTypeURL || map.type == MDLMaterialPropertyTypeTexture || map.type == MDLMaterialPropertyTypeString);
  NSError *error = nil;
  a = read_(u, &error);
  CHECK(!error && first(a).submeshes[0].geometryType == MDLGeometryTypeQuads && first(a).submeshes[0].indexCount == 4);
  MDLVertexDescriptor *d = [MDLVertexDescriptor new];
  [d addOrReplaceAttribute:[[MDLVertexAttribute alloc] initWithName:MDLVertexAttributePosition format:MDLVertexFormatFloat3 offset:0 bufferIndex:0]];
  [d addOrReplaceAttribute:[[MDLVertexAttribute alloc] initWithName:MDLVertexAttributeNormal format:MDLVertexFormatFloat3 offset:12 bufferIndex:0]];
  d.layouts[0].stride = 24;
  a = [[MDLAsset alloc] initWithURL:u vertexDescriptor:d bufferAllocator:nil];
  CHECK([first(a).vertexDescriptor isEqual:d] && first(a).vertexBuffers[0].length >= first(a).vertexCount * 24);

  // ---- Out and in again ----
  MDLMesh *ball = [[MDLMesh alloc] initSphereWithExtent:(V3){2, 4, 2} segments:(vector_uint2){16, 12} inwardNormals:NO geometryType:MDLGeometryTypeTriangles allocator:nil];
  ball.name = @"ball", ball.submeshes[0].material = red;
  MDLObject *shelf = [MDLObject new];
  M4 up = matrix_identity_float4x4;
  up.columns[3].y = 10, shelf.transform = [[MDLTransform alloc] initWithMatrix:up];
  [shelf addChild:ball];
  MDLAsset *out = [MDLAsset new];
  [out addObject:shelf];
  double inside = volume(ball, NULL, NULL);
  for (NSString *kind in @[@"obj", @"stl", @"ply"]) {
    u = file([@"out." stringByAppendingString:kind], nil);
    error = nil;
    check([out exportAssetToURL:u error:&error] && !error, __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"writing .%@: %@", kind, error]);
    MDLMesh *m = first([[MDLAsset alloc] initWithURL:u]);
    double agree = 0;
    NEAR(volume(m, NULL, &agree), inside, 1e-2);
    CHECK(agree > .5);
    AT(m.boundingBox.minBounds, -1, 8, -1, 1e-4);
    if ([kind isEqual:@"obj"]) { SAME(m.name, @"ball"); AT([m.submeshes[0].material propertyWithSemantic:MDLMaterialSemanticBaseColor].float3Value, 1, 0, 0, 1e-3); }
  }
  error = nil;
  CHECK(![out exportAssetToURL:file(@"out.xyz", nil) error:&error] && error);
  // A material that says nothing about light of its own does not shine after that; one that does, does.
  NSString *(^paint)(MDLMaterial *) = ^(MDLMaterial *m) {
    ball.submeshes[0].material = m;
    NSURL *to = file(@"glow.obj", nil);
    [out exportAssetToURL:to error:NULL];
    return [NSString stringWithContentsOfURL:[to.URLByDeletingPathExtension URLByAppendingPathExtension:@"mtl"] encoding:NSUTF8StringEncoding error:NULL];
  };
  NSString *dull = paint([[MDLMaterial alloc] initWithName:@"dull" scatteringFunction:[MDLScatteringFunction new]]);
  CHECK([dull containsString:@"newmtl dull"] && ![dull containsString:@"Ke"]);
  MDLMaterial *lamp = [[MDLMaterial alloc] initWithName:@"lamp" scatteringFunction:[MDLScatteringFunction new]];
  lamp.scatteringFunction.emission.float3Value = (V3){1, 0, 0};
  CHECK([paint(lamp) containsString:@"Ke 1 0 0"]);
  // The layout names normals, texture coordinates and colors, but there is no memory for them.
  float corners[9] = {0, 0, 0, 1, 0, 0, 0, 1, 0};
  d = [MDLVertexDescriptor new];
  d.attributes[0] = [[MDLVertexAttribute alloc] initWithName:MDLVertexAttributePosition format:MDLVertexFormatFloat3 offset:0 bufferIndex:0];
  int next = 1;
  for (NSString *name in @[MDLVertexAttributeNormal, MDLVertexAttributeTextureCoordinate, MDLVertexAttributeColor]) d.attributes[next] = [[MDLVertexAttribute alloc] initWithName:name format:MDLVertexFormatFloat4 offset:0 bufferIndex:next], next++;
  d.layouts[0] = [[MDLVertexBufferLayout alloc] initWithStride:12];
  MDLMesh *bare = [[MDLMesh alloc] initWithVertexBuffer:[[MDLMeshBufferData alloc] initWithType:MDLMeshBufferTypeVertex data:[NSData dataWithBytes:corners length:36]] vertexCount:3 descriptor:d submeshes:@[]];
  MDLAsset *little = [MDLAsset new];
  [little addObject:bare];
  for (NSString *kind in @[@"ply", @"obj", @"stl"]) [little exportAssetToURL:file([@"bare." stringByAppendingString:kind], nil) error:NULL];
  // ---- .stl and .ply by hand ----
  MDLMesh *m = first([[MDLAsset alloc] initWithURL:file(@"one.stl", @"solid one\n facet normal 0 0 1\n outer loop\n vertex 0 0 0\n vertex 1 0 0\n vertex 0 1 0\n endloop\n endfacet\nendsolid one\n")]);
  volume(m, &area, NULL), NEAR(area, .5, 1e-6);
  AT(value(m, MDLVertexAttributeNormal, 0).xyz, 0, 0, 1, 1e-6);
  m = first(read_(file(@"one.ply", @"ply\nformat ascii 1.0\ncomment by hand\nelement vertex 4\nproperty float x\nproperty float y\nproperty float z\nproperty uchar red\nproperty uchar green\nproperty uchar blue\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0 255 0 0\n1 0 0 0 255 0\n1 1 0 0 0 255\n0 1 0 255 255 255\n4 0 1 2 3\n"), NULL));
  volume(m, &area, NULL), NEAR(area, 1, 1e-6);
  AT(value(m, MDLVertexAttributeColor, 1).xyz, 0, 1, 0, 1e-3);
  NSMutableData *big = [[@"ply\nformat binary_big_endian 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar ushort vertex_indices\nend_header\n" dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
  float p[] = {0, 0, 0, 3, 0, 0, 0, 2, 0};
  for (int i = 0; i < 9; i++) { uint32_t w; memcpy(&w, p + i, 4), w = CFSwapInt32HostToBig(w), [big appendBytes:&w length:4]; }
  [big appendBytes:"\3\0\0\0\1\0\2" length:7];
  volume(first([[MDLAsset alloc] initWithURL:file(@"big.ply", big)]), &area, NULL), NEAR(area, 3, 1e-5);

  // ---- Damaged ----
  // A backslash joins lines only right before the end of one.
  for (NSString *end in @[@"\\\r", @"\\\rX", @"\\", @"\\X", @"\\\r\r\n", @"\\\r\n", @"\\\n"]) {
    file(@"joined.mtl", [NSString stringWithFormat:@"newmtl a\nKd 1 0 0 %@\nmap_Kd -s 1 %@", end, end]);
    [[MDLAsset alloc] initWithURL:file(@"joined.obj", [NSString stringWithFormat:@"mtllib joined.mtl %@\nv 0 0 0\nv 1 0 0\nv 1 1 0\nusemtl a\nf 1 2 3 %@", end, end])];
    [[MDLAsset alloc] initWithURL:file(@"joined.stl", [NSString stringWithFormat:@"solid a\n%@ facet normal 0 0 1\n outer loop\n vertex 0 0 0 %@", end, end])];
    [[MDLAsset alloc] initWithURL:file(@"joined.ply", [NSString stringWithFormat:@"ply\nformat ascii 1.0 %@\nelement vertex 1\nproperty float x %@\nend_header\n%@", end, end, end])];
  }
  m = first(read_(file(@"joined.obj", @"v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf 1 2 \\\r\n3 \\\n4\n"), NULL));
  CHECK(m.submeshes[0].indexCount == 4);
  error = nil;
  a = read_(file(@"none.obj", nil), &error);
  CHECK(error && a.count == 0);
  error = nil;
  a = read_(file(@"bad.ply", @"ply\nformat ascii 1.0\nelement vertex 99999999999\nproperty float x\nend_header\n"), &error);
  CHECK(error && a.count == 0);
  CHECK([[MDLAsset alloc] initWithURL:file(@"empty.stl", NSData.data)].count == 0);
  int rounds = getenv("CHECK_ROUNDS") ? atoi(getenv("CHECK_ROUNDS")) : 300, from_ = getenv("CHECK_SEED") ? atoi(getenv("CHECK_SEED")) * 1000003 : 0;
  NSDictionary *good = @{@"obj" : [obj dataUsingEncoding:NSUTF8StringEncoding], @"ply" : big, @"stl" : [NSData dataWithContentsOfURL:[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"one.stl"]]],
                         @"mtl" : [@"newmtl red\nKd 1 0 0\nmap_Kd -s 2 2 a.png\nNs 32\nillum 2\nnewmtl b\nPm 1\nKe 1 1 1\nmap_bump -bm 2 b.png\n" dataUsingEncoding:NSUTF8StringEncoding]};
  NSString *ascii = @"ply\nformat ascii 1.0\nelement vertex 3\nproperty double x\nproperty double y\nproperty double z\nproperty list uchar float more\nelement face 2\nproperty list int int vertex_index\nend_header\n0 0 0 1 5\n1 0 0 2 5 5\n0 1 0 0\n3 0 1 2\n3 2 1 0\n";
  NSMutableData *facets = [NSMutableData dataWithLength:84 + 3 * 50];  // the same kind of file in bytes
  *(uint32_t *)((char *)facets.mutableBytes + 80) = 3;
  for (int i = 0; i < 3; i++) memcpy((char *)facets.mutableBytes + 84 + i * 50, (float[]){0, 0, 1, i, 0, 0, i + 1, 0, 0, i, 1, 0}, 48);
  CHECK(first([[MDLAsset alloc] initWithURL:file(@"three.stl", facets)]).submeshes[0].indexCount == 9);
  for (int i = 0; i < rounds; i++) @autoreleasepool {
    for (NSString *kind in good) {
      BOOL paint = [kind isEqual:@"mtl"];
      NSData *from = !(i & 1) ? good[kind] : [kind isEqual:@"ply"] ? [ascii dataUsingEncoding:NSUTF8StringEncoding] : [kind isEqual:@"stl"] ? facets : good[kind];
      NSURL *f = file([@"damaged." stringByAppendingString:kind], made((NSUInteger)(from_ + i) * 7 + kind.hash % 7, from));
      if (paint) f = file(@"painted.obj", @"mtllib damaged.mtl\nv 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl red\nf 1 2 3\n");
      MDLAsset *b = [[MDLAsset alloc] initWithURL:f];
      for (MDLMesh *n in [b childObjectsOfClass:MDLMesh.class]) (void)n.boundingBox, [n addNormalsWithAttributeNamed:nil creaseThreshold:.5];
      if (i % 10 == 0) for (NSString *to in @[@"obj", @"stl", @"ply"]) [b exportAssetToURL:file([@"again." stringByAppendingString:to], nil) error:NULL];
    }
  }
}
