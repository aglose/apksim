// Light that does not change, worked out ahead: how open each place of a mesh is, and how bright lights make it.
#import "ModelIO_Private.h"

// ---- Rays ----
typedef struct { V3 low, high; uint32_t first, count; } Box;  // count 0: two more boxes, at first
typedef struct { V3 *points; Box *boxes; uint32_t triangles, used; } Solid;  // three points for each triangle
static void split(Solid *s, uint32_t at, int depth) {
  Box *b = s->boxes + at;
  V3 low = {INFINITY, INFINITY, INFINITY}, high = -low, a = low, z = high;
  for (uint32_t i = b->first; i < b->first + b->count; i++) {
    V3 *p = s->points + (size_t)i * 3, c = (p[0] + p[1] + p[2]) / 3;
    for (int k = 0; k < 3; k++) low = simd_min(low, p[k]), high = simd_max(high, p[k]);
    a = simd_min(a, c), z = simd_max(z, c);
  }
  b->low = low, b->high = high;
  if (b->count <= 4 || depth > 48) return;
  V3 wide = z - a;
  int axis = wide.x >= wide.y && wide.x >= wide.z ? 0 : wide.y >= wide.z ? 1 : 2;
  float middle = (a[axis] + z[axis]) / 2;
  uint32_t i = b->first, j = b->first + b->count;
  while (i < j) {
    V3 *p = s->points + (size_t)i * 3;
    if ((p[0][axis] + p[1][axis] + p[2][axis]) / 3 < middle) i++;
    else { j--; V3 *q = s->points + (size_t)j * 3; for (int k = 0; k < 3; k++) { V3 t = p[k]; p[k] = q[k], q[k] = t; } }
  }
  if (i == b->first || i == b->first + b->count) return;
  uint32_t left = s->used, first = b->first, count = b->count;
  s->used += 2;
  s->boxes[left] = (Box){.first = first, .count = i - first}, s->boxes[left + 1] = (Box){.first = i, .count = first + count - i};
  b->first = left, b->count = 0;
  split(s, left, depth + 1), split(s, left + 1, depth + 1);
}
static BOOL blocked(const Solid *s, V3 from, V3 to, float most) {
  if (!s->triangles) return NO;
  uint32_t stack[128];
  int n = 0;
  V3 one = 1 / to;
  stack[n++] = 0;
  while (n) {
    const Box *b = s->boxes + stack[--n];
    V3 a = (b->low - from) * one, z = (b->high - from) * one, near = simd_min(a, z), far = simd_max(a, z);
    if (MAX(MAX(near.x, near.y), MAX(near.z, 0)) > MIN(MIN(far.x, far.y), MIN(far.z, most))) continue;
    if (!b->count) { if (n < 126) stack[n++] = b->first, stack[n++] = b->first + 1; continue; }
    for (uint32_t i = b->first; i < b->first + b->count; i++) {
      const V3 *p = s->points + (size_t)i * 3;
      V3 e = p[1] - p[0], f = p[2] - p[0], h = simd_cross(to, f);
      float d = simd_dot(e, h);
      if (fabsf(d) < 1e-20f) continue;
      V3 o = from - p[0], q = simd_cross(o, e);
      float u = simd_dot(o, h) / d, v = simd_dot(to, q) / d, t = simd_dot(f, q) / d;
      if (u >= 0 && v >= 0 && u + v <= 1 && t > 0 && t < most) return YES;
    }
  }
  return NO;
}

@implementation MDLMesh (LightBaking)
- (BOOL)_apxSolid:(Solid *)s with:(NSArray<MDLObject *> *)others {
  NSMutableData *all = [NSMutableData new];
  NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
  void (^take)(MDLObject *) = ^(MDLObject *o) {
    if (![o isKindOfClass:MDLMesh.class] || [seen containsObject:o]) return;
    [seen addObject:o];
    MDLMesh *mesh = (MDLMesh *)o;
    M4 m = [MDLTransform globalTransformWithObject:mesh atTime:0];
    NSData *ps = [mesh _apxValues:MDLVertexAttributePosition];
    const V4 *p = ps.bytes;
    if (p) for (NSData *d in [mesh _apxTriangles]) for (NSUInteger k = 0; k < d.length / 4; k++) { V3 q = apx_point(m, p[((const uint32_t *)d.bytes)[k]].xyz); [all appendBytes:&q length:sizeof q]; }
  };
  take(self);
  for (MDLObject *o in others) { BOOL stop = NO; [o enumerateChildObjectsOfClass:MDLMesh.class root:o usingBlock:^(MDLObject *f, BOOL *e) { take(f); } stopPointer:&stop]; }
  size_t n = all.length / sizeof(V3) / 3;
  *s = (Solid){0};
  if (!n || n > 1 << 26) return NO;
  s->points = ApxMDLRoom(n * 3, sizeof(V3)), s->boxes = ApxMDLRoom(n * 2, sizeof(Box));
  if (!s->points || !s->boxes) { free(s->points), free(s->boxes); return NO; }
  memcpy(s->points, all.bytes, n * 3 * sizeof(V3));
  s->triangles = (uint32_t)n, s->used = 1, s->boxes[0] = (Box){.first = 0, .count = (uint32_t)n};
  split(s, 0, 0);
  return YES;
}
// The value of a place (in the world) and its normal, at every point or at every texel.
- (BOOL)_apxPoints:(NSString *)name format:(MDLVertexFormat)format value:(V4 (^)(V3 at, V3 normal))value {
  if (![self.vertexDescriptor attributeNamed:MDLVertexAttributeNormal]) [self addNormalsWithAttributeNamed:nil creaseThreshold:.5];
  NSData *ps = [self _apxValues:MDLVertexAttributePosition], *ns = [self _apxValues:MDLVertexAttributeNormal];
  if (!ps || !ns || !name) return NO;
  M4 m = [MDLTransform globalTransformWithObject:self atTime:0], turned = simd_transpose(simd_inverse(m));
  NSMutableData *d = [NSMutableData dataWithLength:ps.length];
  for (NSUInteger i = 0; i < self.vertexCount; i++) ((V4 *)d.mutableBytes)[i] = value(apx_point(m, ((const V4 *)ps.bytes)[i].xyz), apx_unit(apx_direction(turned, ((const V4 *)ns.bytes)[i].xyz), (V3){0, 1, 0}));
  [self _apxSet:name values:d.bytes format:format];
  return YES;
}
- (BOOL)_apxTexels:(NSString *)name size:(vector_int2)size property:(NSString *)property semantic:(MDLMaterialSemantic)semantic encoding:(MDLTextureChannelEncoding)encoding value:(V4 (^)(V3 at, V3 normal))value {
  if (size.x < 1 || size.y < 1 || size.x > 8192 || size.y > 8192 || !name || !property || ![self _apxValues:MDLVertexAttributePosition]) return NO;
  if (![self.vertexDescriptor attributeNamed:MDLVertexAttributeNormal]) [self addNormalsWithAttributeNamed:nil creaseThreshold:.5];
  [self addUnwrappedTextureCoordinatesForAttributeNamed:name];
  NSData *ps = [self _apxValues:MDLVertexAttributePosition], *ns = [self _apxValues:MDLVertexAttributeNormal], *ts = [self _apxValues:name];
  if (!ps || !ns || !ts) return NO;
  const V4 *p = ps.bytes, *n = ns.bytes, *t = ts.bytes;
  M4 m = [MDLTransform globalTransformWithObject:self atTime:0], turned = simd_transpose(simd_inverse(m));
  int w = size.x, h = size.y;
  NSMutableData *all = [NSMutableData dataWithLength:(size_t)w * h * 16];
  V4 *c = all.mutableBytes;  // w 0: nothing yet
  for (NSData *d in [self _apxTriangles]) for (NSUInteger k = 0; k < d.length / 12; k++) {
    const uint32_t *i = (const uint32_t *)d.bytes + k * 3;
    V2 q[3];
    for (int j = 0; j < 3; j++) q[j] = (V2){t[i[j]].x * w - .5f, (1 - t[i[j]].y) * h - .5f};
    float area = (q[1].x - q[0].x) * (q[2].y - q[0].y) - (q[2].x - q[0].x) * (q[1].y - q[0].y);
    if (!isfinite(area) || fabsf(area) < 1e-12f) continue;
    int x0 = MAX(0, (int)floorf(MIN(MIN(q[0].x, q[1].x), q[2].x))), x1 = MIN(w - 1, (int)ceilf(MAX(MAX(q[0].x, q[1].x), q[2].x))), y0 = MAX(0, (int)floorf(MIN(MIN(q[0].y, q[1].y), q[2].y))), y1 = MIN(h - 1, (int)ceilf(MAX(MAX(q[0].y, q[1].y), q[2].y)));
    for (int y = y0; y <= y1; y++) for (int x = x0; x <= x1; x++) {
      V3 b;
      b.y = ((x - q[0].x) * (q[2].y - q[0].y) - (q[2].x - q[0].x) * (y - q[0].y)) / area, b.z = ((q[1].x - q[0].x) * (y - q[0].y) - (x - q[0].x) * (q[1].y - q[0].y)) / area, b.x = 1 - b.y - b.z;
      if (MIN(MIN(b.x, b.y), b.z) < -1e-4f || c[(size_t)y * w + x].w) continue;
      V3 at = p[i[0]].xyz * b.x + p[i[1]].xyz * b.y + p[i[2]].xyz * b.z, normal = n[i[0]].xyz * b.x + n[i[1]].xyz * b.y + n[i[2]].xyz * b.z;
      V4 v = value(apx_point(m, at), apx_unit(apx_direction(turned, normal), (V3){0, 1, 0}));
      v.w = 1, c[(size_t)y * w + x] = v;
    }
  }
  for (int pass = 0; pass < 4; pass++) {  // over the edges, for what lies between texels
    NSData *before = [all copy];
    const V4 *o = before.bytes;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
      if (o[(size_t)y * w + x].w) continue;
      V4 sum = {0, 0, 0, 0};
      for (int j = MAX(0, y - 1); j <= MIN(h - 1, y + 1); j++) for (int i = MAX(0, x - 1); i <= MIN(w - 1, x + 1); i++) sum += o[(size_t)j * w + i];
      if (sum.w) c[(size_t)y * w + x] = sum / sum.w;
    }
  }
  MDLTexture *texture = [[MDLTexture alloc] initWithData:nil topLeftOrigin:YES name:property dimensions:size rowStride:0 channelCount:4 channelEncoding:encoding isCube:NO];
  texture->_tried = YES;
  [texture _apxFill:^(int x, int y, float *f) { V4 v = c[(size_t)y * w + x]; v.w = 1; memcpy(f, &v, 16); }];
  for (MDLSubmesh *s in self.submeshes) {
    if (!s.material) s.material = [[MDLMaterial alloc] initWithName:@"" scatteringFunction:[MDLPhysicallyPlausibleScatteringFunction new]];
    MDLTextureSampler *k = [MDLTextureSampler new];
    k.texture = texture, k.hardwareFilter = [MDLTextureFilter new], k.hardwareFilter.sWrapMode = k.hardwareFilter.tWrapMode = MDLMaterialTextureWrapModeClamp;
    [s.material setProperty:[[MDLMaterialProperty alloc] initWithName:property semantic:semantic textureSampler:k]];
  }
  return YES;
}
// The value of a place is 1 where nothing is above it, and less by the factor where something is. UNDOCUMENTED: what is further away than the mesh is wide does not count.
- (BOOL)_apxOpen:(NSArray<MDLObject *> *)others rays:(NSInteger)rays factor:(float)factor with:(BOOL (^)(V4 (^)(V3, V3)))make {
  Solid s;
  if (![self _apxSolid:&s with:others]) return NO;
  MDLAxisAlignedBoundingBox b = ApxMDLMoved(self.boundingBox, [MDLTransform globalTransformWithObject:self atTime:0]);
  float far = MAX(simd_distance(b.minBounds, b.maxBounds), 1e-6f), off = far * 1e-4f;
  int n = (int)MAX(1, MIN(65536, rays));
  factor = isfinite(factor) ? MAX(0, MIN(1, factor)) : 1;
  NSMutableData *room = [NSMutableData dataWithLength:n * sizeof(V3)];
  V3 *way = room.mutableBytes;
  for (int i = 0; i < n; i++) { float r = sqrtf((i + .5f) / n), a = i * 2.3999632f; way[i] = (V3){r * cosf(a), r * sinf(a), sqrtf(MAX(0, 1 - r * r))}; }  // more of them straight up, as light counts there
  BOOL fine = make(^V4(V3 at, V3 normal) {
    V3 x = apx_across(normal), y = simd_cross(normal, x), from = at + normal * off;
    int hit = 0;
    for (int i = 0; i < n; i++) hit += blocked(&s, from, x * way[i].x + y * way[i].y + normal * way[i].z, far);
    float v = 1 - factor * hit / n;
    return (V4){v, v, v, 1};
  });
  free(s.points), free(s.boxes);
  return fine;
}
static int rays_for(float q) { return 16 + (int)(MAX(0, MIN(1, q)) * 240); }
static vector_int2 size_for(float q) { int n = 1 << (6 + (int)rintf(MAX(0, MIN(1, q)) * 4)); return (vector_int2){n, n}; }  // 64 to 1024
- (BOOL)generateAmbientOcclusionTextureWithSize:(vector_int2)size raysPerSample:(NSInteger)rays attenuationFactor:(float)factor objectsToConsider:(NSArray<MDLObject *> *)others vertexAttributeNamed:(NSString *)name materialPropertyNamed:(NSString *)property {
  return [self _apxOpen:others rays:rays factor:factor with:^BOOL(V4 (^value)(V3, V3)) { return [self _apxTexels:name size:size property:property semantic:MDLMaterialSemanticAmbientOcclusion encoding:MDLTextureChannelEncodingUInt8 value:value]; }];
}
- (BOOL)generateAmbientOcclusionTextureWithQuality:(float)q attenuationFactor:(float)factor objectsToConsider:(NSArray<MDLObject *> *)others vertexAttributeNamed:(NSString *)name materialPropertyNamed:(NSString *)property {
  return [self generateAmbientOcclusionTextureWithSize:size_for(q) raysPerSample:rays_for(q) attenuationFactor:factor objectsToConsider:others vertexAttributeNamed:name materialPropertyNamed:property];
}
- (BOOL)generateAmbientOcclusionVertexColorsWithRaysPerSample:(NSInteger)rays attenuationFactor:(float)factor objectsToConsider:(NSArray<MDLObject *> *)others vertexAttributeNamed:(NSString *)name {
  return [self _apxOpen:others rays:rays factor:factor with:^BOOL(V4 (^value)(V3, V3)) { return [self _apxPoints:name format:[name isEqual:MDLVertexAttributeOcclusionValue] ? MDLVertexFormatFloat : MDLVertexFormatFloat4 value:value]; }];
}
- (BOOL)generateAmbientOcclusionVertexColorsWithQuality:(float)q attenuationFactor:(float)factor objectsToConsider:(NSArray<MDLObject *> *)others vertexAttributeNamed:(NSString *)name {
  return [self generateAmbientOcclusionVertexColorsWithRaysPerSample:rays_for(q) attenuationFactor:factor objectsToConsider:others vertexAttributeNamed:name];
}
- (BOOL)_apxLit:(NSArray<MDLLight *> *)lights others:(NSArray<MDLObject *> *)others with:(BOOL (^)(V4 (^)(V3, V3)))make {
  Solid s;
  if (![self _apxSolid:&s with:others]) return NO;
  MDLAxisAlignedBoundingBox b = ApxMDLMoved(self.boundingBox, [MDLTransform globalTransformWithObject:self atTime:0]);
  float off = MAX(simd_distance(b.minBounds, b.maxBounds), 1e-6f) * 1e-4f;
  BOOL fine = make(^V4(V3 at, V3 normal) {
    V3 sum = {0, 0, 0}, from = at + normal * off;
    for (MDLLight *l in lights) {
      M4 m = [MDLTransform globalTransformWithObject:l atTime:0];
      MDLLightType type = l.lightType;
      V3 to = m.columns[3].xyz - at;
      float far = simd_length(to), slope = 1;
      if (type == MDLLightTypeDirectional) to = apx_unit(m.columns[2].xyz, (V3){0, 1, 0}), far = INFINITY;  // it shines along -z
      if (type != MDLLightTypeAmbient && type != MDLLightTypeProbe && type != MDLLightTypeEnvironment) {
        to = apx_unit(to, normal), slope = simd_dot(to, normal);
        if (slope <= 0 || blocked(&s, from, to, far - off)) continue;
      }
      sum += [l _apxAt:at] * slope;
    }
    return simd_make_float4(sum, 1);
  });
  free(s.points), free(s.boxes);
  return fine;
}
- (BOOL)generateLightMapTextureWithTextureSize:(vector_int2)size lightsToConsider:(NSArray<MDLLight *> *)lights objectsToConsider:(NSArray<MDLObject *> *)others vertexAttributeNamed:(NSString *)name materialPropertyNamed:(NSString *)property {
  return [self _apxLit:lights others:others with:^BOOL(V4 (^value)(V3, V3)) { return [self _apxTexels:name size:size property:property semantic:MDLMaterialSemanticUserDefined encoding:MDLTextureChannelEncodingFloat16 value:value]; }];
}
- (BOOL)generateLightMapTextureWithQuality:(float)q lightsToConsider:(NSArray<MDLLight *> *)lights objectsToConsider:(NSArray<MDLObject *> *)others vertexAttributeNamed:(NSString *)name materialPropertyNamed:(NSString *)property {
  return [self generateLightMapTextureWithTextureSize:size_for(q) lightsToConsider:lights objectsToConsider:others vertexAttributeNamed:name materialPropertyNamed:property];
}
- (BOOL)generateLightMapVertexColorsWithLightsToConsider:(NSArray<MDLLight *> *)lights objectsToConsider:(NSArray<MDLObject *> *)others vertexAttributeNamed:(NSString *)name {
  return [self _apxLit:lights others:others with:^BOOL(V4 (^value)(V3, V3)) { return [self _apxPoints:name format:MDLVertexFormatFloat4 value:value]; }];
}
@end
