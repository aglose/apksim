// Generated shapes, finer meshes, and texture coordinates for meshes that have none.
// UNDOCUMENTED: a shape has one buffer with position, normal and texture coordinates; those have 0, 0 at the lower left, as .obj files do;
// an extent is the whole size, as it is of a box and as the page of newEllipsoid says.
#import "ModelIO_Private.h"

static int part(NSUInteger n, int least) { return (int)MAX((NSUInteger)least, MIN(n, (NSUInteger)1024)); }  // a million faces are the most
// A sheet of columns and rows; the point at u, v is told by the block, u to the right and v up as one looks at its front.
static void sheet(ApxMDLMaker *m, int columns, int rows, BOOL inward, void (^at)(float u, float v, V3 *p, V3 *n)) {
  uint32_t first = (uint32_t)(m->_position.length / 16);
  for (int r = 0; r <= rows; r++) for (int c = 0; c <= columns; c++) {
    V3 p = {0, 0, 0}, n = {0, 1, 0};
    at((float)c / columns, (float)r / rows, &p, &n);
    n = apx_unit(n, (V3){0, 1, 0});
    [m point:p normal:inward ? -n : n uv:(V2){(float)c / columns, (float)r / rows}];
  }
  for (int r = 0; r < rows; r++) for (int c = 0; c < columns; c++) {
    uint32_t a = first + r * (columns + 1) + c, q[4] = {a, a + 1, a + columns + 2, a + columns + 1}, face[4];
    const V4 *p = m->_position.bytes;
    int n = 0;
    for (int k = 0; k < 4; k++) if (simd_distance_squared(p[q[k]], p[q[(k + 1) % 4]]) > 1e-14f) face[n++] = q[k];  // a pole has no side
    if (inward) for (int k = 0; k < n / 2; k++) { uint32_t t = face[k]; face[k] = face[n - 1 - k], face[n - 1 - k] = t; }
    if (n > 2) [m face:face count:n];
  }
}
static void disc(ApxMDLMaker *m, int around, V3 radii, float y, BOOL up, BOOL inward) {
  V3 n = {0, up != inward ? 1 : -1, 0};
  uint32_t middle = [m point:(V3){0, y, 0} normal:n uv:(V2){.5, .5}];
  for (int i = 0; i <= around; i++) {
    float a = 2 * M_PI * i / around;
    [m point:(V3){sinf(a) * radii.x, y, cosf(a) * radii.z} normal:n uv:(V2){.5f + sinf(a) / 2, .5f + (up ? -1 : 1) * cosf(a) / 2}];
    uint32_t f[3] = {middle, middle + i + (up == inward), middle + i + (up != inward)};
    if (i) [m face:f count:3];
  }
}
// Around the y axis: at height v of 0 to 1 the block tells the radius (of 1), the y, and how much the normal leans up.
static void turned(ApxMDLMaker *m, int around, int rows, V3 radii, BOOL inward, void (^at)(float v, float *radius, float *y, V2 *normal)) {
  sheet(m, around, rows, inward, ^(float u, float v, V3 *p, V3 *n) {
    float r = 0, y = 0, a = u >= 1 ? 0 : 2 * M_PI * u;
    V2 lean = {1, 0};
    at(v, &r, &y, &lean);
    *p = (V3){sinf(a) * r * radii.x, y, cosf(a) * r * radii.z}, *n = (V3){sinf(a) * lean.x / MAX(radii.x, 1e-6f), lean.y, cosf(a) * lean.x / MAX(radii.z, 1e-6f)};
  });
}
static void dome(ApxMDLMaker *m, int around, int rows, V3 radii, float from, float to, float lift, BOOL inward) {  // parts of an ellipsoid, by the angle over the ground
  turned(m, around, rows, radii, inward, ^(float v, float *r, float *y, V2 *n) {
    float a = from + (to - from) * v, c = v >= 1 && to > 1.57f ? 0 : v <= 0 && from < -1.57f ? 0 : cosf(a);
    *r = c, *y = lift + sinf(a) * radii.y, *n = (V2){c, sinf(a) / MAX(radii.y, 1e-6f)};
  });
}

@implementation MDLMesh (Generators)
- (instancetype)_initApxMade:(void (^)(ApxMDLMaker *m))make type:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)allocator {
  if ((self = [self initWithBufferAllocator:allocator])) {
    ApxMDLMaker *m = [ApxMDLMaker new];
    make(m);
    [m into:self type:type name:@"" material:nil];
  }
  return self;
}
- (instancetype)initBoxWithExtent:(V3)e segments:(vector_uint3)s inwardNormals:(BOOL)in geometryType:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)allocator {
  return [self _initApxMade:^(ApxMDLMaker *m) {
    static const V3 out[] = {{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}, right[] = {{0, 0, -1}, {0, 0, 1}, {1, 0, 0}, {1, 0, 0}, {1, 0, 0}, {-1, 0, 0}};
    for (int f = 0; f < 6; f++) {
      V3 n = out[f], r = right[f], up = simd_cross(n, r), size = {part(s.x, 1), part(s.y, 1), part(s.z, 1)};
      sheet(m, (int)simd_dot(simd_abs(r), size), (int)simd_dot(simd_abs(up), size), in, ^(float u, float v, V3 *p, V3 *normal) { *p = (n * .5f + r * (u - .5f) + up * (v - .5f)) * e, *normal = n; });
    }
  } type:type allocator:allocator];
}
- (instancetype)initSphereWithExtent:(V3)e segments:(vector_uint2)s inwardNormals:(BOOL)in geometryType:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)allocator {
  return [self _initApxMade:^(ApxMDLMaker *m) { dome(m, part(s.x, 3), part(s.y, 2), e / 2, -M_PI_2, M_PI_2, 0, in); } type:type allocator:allocator];
}
- (instancetype)initHemisphereWithExtent:(V3)e segments:(vector_uint2)s inwardNormals:(BOOL)in cap:(BOOL)cap geometryType:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)allocator {
  return [self _initApxMade:^(ApxMDLMaker *m) {  // UNDOCUMENTED: the upper half of the sphere that this extent makes
    dome(m, part(s.x, 3), part(s.y, 1), e / 2, 0, M_PI_2, 0, in);
    if (cap) disc(m, part(s.x, 3), e / 2, 0, NO, in);
  } type:type allocator:allocator];
}
- (instancetype)initCylinderWithExtent:(V3)e segments:(vector_uint2)s inwardNormals:(BOOL)in topCap:(BOOL)top bottomCap:(BOOL)bottom geometryType:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)allocator {
  return [self _initApxMade:^(ApxMDLMaker *m) {
    turned(m, part(s.x, 3), part(s.y, 1), e / 2, in, ^(float v, float *r, float *y, V2 *n) { *r = 1, *y = (v - .5f) * e.y; });
    if (top) disc(m, part(s.x, 3), e / 2, e.y / 2, YES, in);
    if (bottom) disc(m, part(s.x, 3), e / 2, -e.y / 2, NO, in);
  } type:type allocator:allocator];
}
// UNDOCUMENTED: the height is that of the whole; the round ends are as high as the smaller radius, or as there is room for.
- (instancetype)initCapsuleWithExtent:(V3)e cylinderSegments:(vector_uint2)s hemisphereSegments:(int)round inwardNormals:(BOOL)in geometryType:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)allocator {
  return [self _initApxMade:^(ApxMDLMaker *m) {
    V3 radii = {e.x / 2, MIN(MIN(e.x, e.z), e.y) / 2, e.z / 2};
    float half = e.y / 2 - radii.y;
    int around = part(s.x, 3), rows = part(MAX(round, 0), 1);
    dome(m, around, rows, radii, -M_PI_2, 0, -half, in);
    if (half > 0) turned(m, around, part(s.y, 1), radii, in, ^(float v, float *r, float *y, V2 *n) { *r = 1, *y = (v * 2 - 1) * half; });
    dome(m, around, rows, radii, 0, M_PI_2, half, in);
  } type:type allocator:allocator];
}
- (instancetype)initConeWithExtent:(V3)e segments:(vector_uint2)s inwardNormals:(BOOL)in cap:(BOOL)cap geometryType:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)allocator {
  return [self _initApxMade:^(ApxMDLMaker *m) {  // documented: the point is at the origin, and the body goes down
    turned(m, part(s.x, 3), part(s.y, 1), e / 2, in, ^(float v, float *r, float *y, V2 *n) { *r = v >= 1 ? 0 : 1 - v, *y = (v - 1) * e.y, *n = (V2){1, 1 / MAX(e.y, 1e-6f)}; });
    if (cap) disc(m, part(s.x, 3), e / 2, -e.y, NO, in);
  } type:type allocator:allocator];
}
- (instancetype)initPlaneWithExtent:(V3)e segments:(vector_uint2)s geometryType:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)allocator {
  return [self _initApxMade:^(ApxMDLMaker *m) {
    // UNDOCUMENTED: an extent with y and without z stands upright and looks along z.
    V3 up = e.z == 0 && e.y != 0 ? (V3){0, e.y, 0} : (V3){0, 0, -e.z}, n = e.z == 0 && e.y != 0 ? (V3){0, 0, 1} : (V3){0, 1, 0};
    sheet(m, part(s.x, 1), part(s.y, 1), NO, ^(float u, float v, V3 *p, V3 *normal) { *p = (V3){(u - .5f) * e.x, 0, 0} + up * (v - .5f), *normal = n; });
  } type:type allocator:allocator];
}
- (instancetype)initIcosahedronWithExtent:(V3)e inwardNormals:(BOOL)in geometryType:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)allocator {
  return [self _initApxMade:^(ApxMDLMaker *m) {
    // A point above and one below, and between them two rings of five; the faces are found by the length of a side.
    V3 p[12] = {{0, 1, 0}, {0, -1, 0}};
    for (int i = 0; i < 10; i++) { float a = M_PI / 5 * i, y = (i & 1 ? -1 : 1) / sqrtf(5); p[i + 2] = (V3){sinf(a) * 2 / sqrtf(5), y, cosf(a) * 2 / sqrtf(5)}; }
    for (int i = 0; i < 12; i++) {
      V3 n = apx_unit(p[i] / simd_max(e, (V3){1e-6f, 1e-6f, 1e-6f}), p[i]);
      [m point:p[i] * e / 2 normal:in ? -n : n uv:(V2){i < 2 ? .5f : (i - 2) / 10.f, .5f + asinf(p[i].y) / (float)M_PI}];
    }
    for (uint32_t a = 0; a < 12; a++) for (uint32_t b = a + 1; b < 12; b++) for (uint32_t c = b + 1; c < 12; c++) {
      if (simd_distance(p[a], p[b]) > 1.1f || simd_distance(p[b], p[c]) > 1.1f || simd_distance(p[a], p[c]) > 1.1f) continue;
      BOOL out = simd_dot(simd_cross(p[b] - p[a], p[c] - p[a]), p[a]) > 0;
      uint32_t f[3] = {a, out != in ? b : c, out != in ? c : b};
      [m face:f count:3];
    }
  } type:type allocator:allocator];
}
+ (instancetype)newBoxWithDimensions:(V3)d segments:(vector_uint3)s geometryType:(MDLGeometryType)type inwardNormals:(BOOL)in allocator:(id<MDLMeshBufferAllocator>)a { return [[self alloc] initBoxWithExtent:d segments:s inwardNormals:in geometryType:type allocator:a]; }
+ (instancetype)newEllipsoidWithRadii:(V3)r radialSegments:(NSUInteger)around verticalSegments:(NSUInteger)rows geometryType:(MDLGeometryType)type inwardNormals:(BOOL)in hemisphere:(BOOL)half allocator:(id<MDLMeshBufferAllocator>)a {
  vector_uint2 s = {part(around, 3), part(rows, 1)};
  return half ? [[self alloc] initHemisphereWithExtent:r segments:s inwardNormals:in cap:NO geometryType:type allocator:a] : [[self alloc] initSphereWithExtent:r segments:s inwardNormals:in geometryType:type allocator:a];
}
+ (instancetype)newCylinderWithHeight:(float)h radii:(V2)r radialSegments:(NSUInteger)around verticalSegments:(NSUInteger)rows geometryType:(MDLGeometryType)type inwardNormals:(BOOL)in allocator:(id<MDLMeshBufferAllocator>)a {
  return [[self alloc] initCylinderWithExtent:(V3){r.x * 2, h, r.y * 2} segments:(vector_uint2){part(around, 3), part(rows, 1)} inwardNormals:in topCap:YES bottomCap:YES geometryType:type allocator:a];
}
+ (instancetype)newCapsuleWithHeight:(float)h radii:(V2)r radialSegments:(NSUInteger)around verticalSegments:(NSUInteger)rows hemisphereSegments:(NSUInteger)round geometryType:(MDLGeometryType)type inwardNormals:(BOOL)in allocator:(id<MDLMeshBufferAllocator>)a {
  return [[self alloc] initCapsuleWithExtent:(V3){r.x * 2, h, r.y * 2} cylinderSegments:(vector_uint2){part(around, 3), part(rows, 1)} hemisphereSegments:part(round, 1) inwardNormals:in geometryType:type allocator:a];
}
+ (instancetype)newEllipticalConeWithHeight:(float)h radii:(V2)r radialSegments:(NSUInteger)around verticalSegments:(NSUInteger)rows geometryType:(MDLGeometryType)type inwardNormals:(BOOL)in allocator:(id<MDLMeshBufferAllocator>)a {
  return [[self alloc] initConeWithExtent:(V3){r.x * 2, h, r.y * 2} segments:(vector_uint2){part(around, 3), part(rows, 1)} inwardNormals:in cap:YES geometryType:type allocator:a];
}
+ (instancetype)newPlaneWithDimensions:(V2)d segments:(vector_uint2)s geometryType:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)a { return [[self alloc] initPlaneWithExtent:(V3){d.x, 0, d.y} segments:s geometryType:type allocator:a]; }
+ (instancetype)newIcosahedronWithRadius:(float)r inwardNormals:(BOOL)in geometryType:(MDLGeometryType)type allocator:(id<MDLMeshBufferAllocator>)a { return [[self alloc] initIcosahedronWithExtent:(V3){r, r, r} * 2 inwardNormals:in geometryType:type allocator:a]; }
+ (instancetype)newIcosahedronWithRadius:(float)r inwardNormals:(BOOL)in allocator:(id<MDLMeshBufferAllocator>)a { return [self newIcosahedronWithRadius:r inwardNormals:in geometryType:MDLGeometryTypeTriangles allocator:a]; }
+ (instancetype)newSubdividedMesh:(MDLMesh *)mesh submeshIndex:(NSUInteger)index subdivisionLevels:(NSUInteger)levels {
  return [[self alloc] initMeshBySubdividingMesh:mesh submeshIndex:(int)MIN(index, (NSUInteger)INT_MAX) subdivisionLevels:(unsigned)MIN(levels, (NSUInteger)100) allocator:mesh.allocator];
}

// Documented: every face is split into four, and the new points are moved along the normals. The points there were stay where they are.
// UNDOCUMENTED, how far they are moved: onto the curve that leaves both ends of an edge at right angles to their normals; a crease of 1 keeps the
// edge straight. The normals are the average of all faces at a place, so that a shape stays closed. Other values are the averages of their neighbours.
- (instancetype)initMeshBySubdividingMesh:(MDLMesh *)mesh submeshIndex:(int)index subdivisionLevels:(unsigned)levels allocator:(id<MDLMeshBufferAllocator>)allocator {
  MDLSubmesh *from = index >= 0 && index < (NSInteger)mesh.submeshes.count ? mesh.submeshes[index] : nil;
  NSData *counts, *index0 = [from _apxFaces:&counts], *position = [mesh _apxValues:MDLVertexAttributePosition];
  NSUInteger points = mesh.vertexCount;
  BOOL solid = from.geometryType != MDLGeometryTypePoints && from.geometryType != MDLGeometryTypeLines;
  if (!position || !index0.length || !solid || levels > 12 || (index0.length / 4) << (2 * levels) > (NSUInteger)1 << 24) return nil;
  for (NSUInteger i = 0; i < index0.length / 4; i++) if (((const uint32_t *)index0.bytes)[i] >= points) return nil;

  uint32_t places = 0, *found = ApxMDLPlaces(position.bytes, points, &places);
  if (!found) return nil;
  NSMutableData *where = [NSMutableData dataWithBytes:found length:points * 4], *normals = [NSMutableData dataWithLength:(NSUInteger)places * 16];
  free(found);
  NSMutableArray<NSString *> *names = [NSMutableArray new];
  NSMutableArray<NSMutableData *> *values = [NSMutableArray new];
  for (MDLVertexAttribute *a in mesh.vertexDescriptor.attributes) { NSMutableData *v = ApxMDLSize(a.format) ? [mesh _apxValues:a.name] : nil; if (v) [names addObject:a.name], [values addObject:v]; }
  NSUInteger place = [names indexOfObject:MDLVertexAttributePosition];

  NSMutableData *faces = [index0 mutableCopy], *sides = [counts mutableCopy];
  MDLSubmeshTopology *t = from.topology;
  if (t.holeCount) {  // faces that are holes are left out
    NSMutableIndexSet *holes = [NSMutableIndexSet new];
    const uint32_t *h = [t.holes map].bytes;
    for (NSUInteger i = 0; h && i < MIN(t.holeCount, t.holes.length / 4); i++) [holes addIndex:h[i]];
    faces.length = 0, sides.length = 0;
    const uint32_t *i = index0.bytes, *c = counts.bytes;
    for (NSUInteger f = 0; f < counts.length / 4; i += c[f++]) if (![holes containsIndex:f]) [faces appendBytes:i length:c[f] * 4], [sides appendBytes:c + f length:4];
  }
  {
    const V4 *p = position.bytes;
    const uint32_t *i = faces.bytes, *c = sides.bytes, *w = where.bytes;
    V4 *n = normals.mutableBytes;
    for (NSUInteger f = 0; f < sides.length / 4; i += c[f++]) for (uint32_t k = 0; k < c[f]; k++) {
      V3 a = p[i[k]].xyz, x = apx_unit(p[i[(k + 1) % c[f]]].xyz - a, (V3){0, 0, 0}), y = apx_unit(p[i[(k + c[f] - 1) % c[f]]].xyz - a, (V3){0, 0, 0});
      n[w[i[k]]].xyz += apx_unit(simd_cross(x, y), (V3){0, 0, 0}) * acosf(MAX(-1, MIN(1, simd_dot(x, y))));  // by the angle, so that it does not matter how a face is cut
    }
    for (uint32_t k = 0; k < places; k++) n[k] = simd_make_float4(apx_unit(n[k].xyz, (V3){0, 0, 0}), 0);
  }
  ApxPairs creases = {0};
  NSMutableData *sharp = [NSMutableData new], *corners = [NSMutableData dataWithLength:(NSUInteger)places * 4];
  {
    const uint32_t *e = [t.edgeCreaseIndices map].bytes, *v = [t.vertexCreaseIndices map].bytes, *w = where.bytes;
    const float *es = [t.edgeCreases map].bytes, *vs = [t.vertexCreases map].bytes;
    for (NSUInteger i = 0; e && es && i < MIN(t.edgeCreaseCount, MIN(t.edgeCreaseIndices.length / 8, t.edgeCreases.length / 4)); i++) {
      uint32_t *at = e[i * 2] < points && e[i * 2 + 1] < points ? ApxPairsAt(&creases, apx_pair(w[e[i * 2]], w[e[i * 2 + 1]])) : NULL;
      if (at) *at = (uint32_t)(sharp.length / 4), [sharp appendBytes:es + i length:4];
    }
    for (NSUInteger i = 0; v && vs && i < MIN(t.vertexCreaseCount, MIN(t.vertexCreaseIndices.length / 4, t.vertexCreases.length / 4)); i++) if (v[i] < points) ((float *)corners.mutableBytes)[w[v[i]]] = MAX(0, MIN(1, vs[i]));
  }
  BOOL failed = NO;
  for (unsigned level = 0; level < levels && !failed; level++) {
    ApxPairs edges = {0}, middles = {0}, finer = {0};  // points of an edge; places of one; creases of the next level
    NSMutableData *next = [NSMutableData new], *nextSides = [NSMutableData new], *finerSharp = [NSMutableData new];
    NSUInteger face = 0, start = 0, all = sides.length / 4;
    for (; face < all && !failed; face++) {
      uint32_t n = ((const uint32_t *)sides.bytes)[face], mids[256];
      const uint32_t *f = (const uint32_t *)faces.bytes + start;
      start += n;
      if (n < 3 || n > 255) continue;
      for (uint32_t k = 0; k < n; k++) {
        uint32_t a = f[k], b = f[(k + 1) % n], wa = ((const uint32_t *)where.bytes)[a], wb = ((const uint32_t *)where.bytes)[b];
        uint32_t *e = ApxPairsAt(&edges, apx_pair(a, b));
        if (!e) { failed = YES; break; }
        if (*e != UINT32_MAX) { mids[k] = *e; continue; }
        if (wa > wb) { uint32_t s = a; a = b, b = s, s = wa, wa = wb, wb = s; }
        mids[k] = *e = (uint32_t)(where.length / 4);
        const V4 *p = values[place].bytes, *wn = normals.bytes;
        V3 pa = p[a].xyz, pb = p[b].xyz, na = wn[wa].xyz, nb = wn[wb].xyz, edge = pb - pa;
        uint32_t *crease = creases.used ? ApxPairsAt(&creases, apx_pair(wa, wb)) : NULL, *middle = ApxPairsAt(&middles, apx_pair(wa, wb));
        float length = simd_length(edge), hard = crease && *crease != UINT32_MAX ? MAX(0, MIN(1, ((const float *)sharp.bytes)[*crease])) : 0;
        if (!middle) { failed = YES; break; }
        V3 leave = edge - na * simd_dot(edge, na), arrive = edge - nb * simd_dot(edge, nb);
        leave = simd_mix(apx_unit(leave, (V3){0, 0, 0}) * length, edge, (V3){1, 1, 1} * ((const float *)corners.bytes)[wa]), arrive = simd_mix(apx_unit(arrive, (V3){0, 0, 0}) * length, edge, (V3){1, 1, 1} * ((const float *)corners.bytes)[wb]);
        V4 moved = simd_make_float4((pa + pb) / 2 + (leave - arrive) / 8 * (1 - hard), 1);
        if (*middle == UINT32_MAX) {
          *middle = (uint32_t)(normals.length / 16);
          V4 nm = simd_make_float4(apx_unit(na + nb, na), 0);
          float none = 0;
          [normals appendBytes:&nm length:16], [corners appendBytes:&none length:4];
          if (hard > 0) for (int h = 0; h < 2; h++) { uint32_t *c = ApxPairsAt(&finer, apx_pair(h ? wb : wa, *middle)); if (c) *c = (uint32_t)(finerSharp.length / 4), [finerSharp appendBytes:&hard length:4]; }
        }
        uint32_t w = *middle;
        [where appendBytes:&w length:4];
        for (NSUInteger i = 0; i < values.count; i++) { V4 v = i == place ? moved : (((const V4 *)values[i].bytes)[a] + ((const V4 *)values[i].bytes)[b]) / 2; [values[i] appendBytes:&v length:16]; }
      }
      if (failed) break;
      if (n == 3) {
        uint32_t four[12] = {f[0], mids[0], mids[2], mids[0], f[1], mids[1], mids[2], mids[1], f[2], mids[0], mids[1], mids[2]}, three[4] = {3, 3, 3, 3};
        [next appendBytes:four length:48], [nextSides appendBytes:three length:16];
        continue;
      }
      uint32_t middle = (uint32_t)(where.length / 4), w = (uint32_t)(normals.length / 16);
      [where appendBytes:&w length:4];
      V4 nm = {0, 0, 0, 0};
      for (uint32_t k = 0; k < n; k++) nm += ((const V4 *)normals.bytes)[((const uint32_t *)where.bytes)[f[k]]];
      nm = simd_make_float4(apx_unit(nm.xyz, (V3){0, 0, 0}), 0);
      float none = 0;
      [normals appendBytes:&nm length:16], [corners appendBytes:&none length:4];
      for (NSUInteger i = 0; i < values.count; i++) {  // between the edges, which are curved
        const V4 *v = values[i].bytes;
        V4 edge = {0, 0, 0, 0}, corner = edge;
        for (uint32_t k = 0; k < n; k++) edge += v[mids[k]] / n, corner += v[f[k]] / n;
        V4 all = i == place ? edge * 2 - corner : corner;
        [values[i] appendBytes:&all length:16];
      }
      for (uint32_t k = 0; k < n; k++) { uint32_t q[4] = {f[k], mids[k], middle, mids[(k + n - 1) % n]}, four = 4; [next appendBytes:q length:16], [nextSides appendBytes:&four length:4]; }
    }
    free(edges.key), free(edges.value), free(middles.key), free(middles.value), free(creases.key), free(creases.value);
    creases = finer, sharp = finerSharp, faces = next, sides = nextSides;
  }
  free(creases.key), free(creases.value);
  if (failed || !(self = [self initWithBufferAllocator:allocator])) return nil;
  self.name = mesh.name;
  NSUInteger n = where.length / 4;
  // Memory laid out as the mesh had it.
  MDLVertexDescriptor *layout = [[MDLVertexDescriptor alloc] initWithVertexDescriptor:mesh.vertexDescriptor];
  NSMutableArray *buffers = [NSMutableArray new];
  while (layout.layouts.count < mesh.vertexBuffers.count) [layout.layouts addObject:[MDLVertexBufferLayout new]];
  for (NSUInteger i = 0; i < layout.layouts.count; i++) if (!layout.layouts[i].stride) layout.layouts[i].stride = [layout _apxEnd:i];  // points close together
  for (NSUInteger i = 0; i < mesh.vertexBuffers.count; i++) [buffers addObject:[self.allocator newBuffer:n * layout.layouts[i].stride type:MDLMeshBufferTypeVertex]];
  self.vertexBuffers = buffers, self.vertexCount = n;
  self.vertexDescriptor = nil;
  self.vertexBuffers = @[], self.vertexDescriptor = layout, self.vertexBuffers = buffers;
  for (NSUInteger i = 0; i < names.count; i++) {
    if (levels && [names[i] isEqual:MDLVertexAttributeNormal]) {
      const uint32_t *w = where.bytes;
      BOOL split = t.edgeCreaseCount || t.vertexCreaseCount;
      const V4 *of = normals.bytes;
      V4 *v = values[i].mutableBytes;
      if (!split) for (NSUInteger k = 0; k < n; k++) v[k] = of[w[k]];
    }
    [self _apxSet:names[i] values:values[i].bytes format:MDLVertexFormatFloat3];
  }
  MDLGeometryType type = from.geometryType == MDLGeometryTypeTriangleStrips ? MDLGeometryTypeTriangles : levels && from.geometryType == MDLGeometryTypeVariableTopology ? MDLGeometryTypeVariableTopology : from.geometryType;
  MDLSubmesh *made = ApxMDLSubmesh(from.name, faces, n, type, from.material, sides, self.allocator);
  self.submeshes = made ? [NSMutableArray arrayWithObject:made] : nil;
  if (levels && t.edgeCreaseCount && [names containsObject:MDLVertexAttributeNormal]) [self addNormalsWithAttributeNamed:MDLVertexAttributeNormal creaseThreshold:.5];
  return self;
}
@end

@implementation MDLMesh (ApxUnwrap)
// UNDOCUMENTED: every face lies by itself in a square of a grid, in its own shape, with some room around it.
- (void)addUnwrappedTextureCoordinatesForAttributeNamed:(NSString *)name {
  if (![self _apxValues:MDLVertexAttributePosition]) { if (!self.vertexCount || [self.vertexDescriptor attributeNamed:MDLVertexAttributePosition]) return; [NSException raise:NSInvalidArgumentException format:@"MDLMesh: texture coordinates need positions"]; }
  if (!name || ![self makeVerticesUniqueAndReturnError:NULL]) return;
  NSData *position = [self _apxValues:MDLVertexAttributePosition];
  const V4 *p = position.bytes;
  NSMutableArray<NSArray<NSData *> *> *all = [NSMutableArray new];
  NSUInteger faces = 0, cell = 0;
  for (MDLSubmesh *s in self.submeshes) { NSData *c, *i = [s _apxFaces:&c]; [all addObject:@[i, c]], faces += c.length / 4; }
  NSMutableData *uv = [NSMutableData dataWithLength:self.vertexCount * 16];
  V4 *to = uv.mutableBytes;
  int wide = MAX(1, (int)ceil(sqrt(faces)));
  for (NSArray<NSData *> *a in all) {
    const uint32_t *i = a[0].bytes, *c = a[1].bytes;
    for (NSUInteger f = 0; f < a[1].length / 4; i += c[f++], cell++) {
      V3 n = {0, 0, 0};
      BOOL fine = c[f] > 0;
      for (uint32_t k = 0; k < c[f]; k++) if (i[k] >= self.vertexCount) fine = NO;
      if (!fine) continue;
      for (uint32_t k = 2; k < c[f]; k++) n += simd_cross(p[i[k - 1]].xyz - p[i[0]].xyz, p[i[k]].xyz - p[i[0]].xyz);
      n = apx_unit(n, (V3){0, 0, 1});
      V3 x = c[f] > 1 ? apx_unit(p[i[1]].xyz - p[i[0]].xyz, apx_across(n)) : apx_across(n), y = simd_cross(n, x);
      V2 low = {INFINITY, INFINITY}, high = -low;
      for (uint32_t k = 0; k < c[f]; k++) { V3 d = p[i[k]].xyz - p[i[0]].xyz; V2 q = {simd_dot(d, x), simd_dot(d, y)}; low = simd_min(low, q), high = simd_max(high, q); }
      float size = MAX(MAX(high.x - low.x, high.y - low.y), 1e-20f);
      for (uint32_t k = 0; k < c[f]; k++) {
        V3 d = p[i[k]].xyz - p[i[0]].xyz;
        V2 q = ((V2){simd_dot(d, x), simd_dot(d, y)} - low) / size * .9f + .05f + (V2){cell % wide, cell / wide};
        to[i[k]] = (V4){q.x / wide, q.y / wide, 0, 1};
      }
    }
  }
  [self _apxSet:name values:to format:MDLVertexFormatFloat2];
}
@end
