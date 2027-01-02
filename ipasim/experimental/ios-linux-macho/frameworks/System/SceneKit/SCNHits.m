// What a line through the scene meets.
#import "SceneKit_Private.h"

@implementation SCNHitTestResult {
  CGPoint _uv[2];
}
@synthesize _apxDistance = _apxDistance;
- (instancetype)_apxInitWithNode:(SCNNode *)node part:(int)part face:(int)face at:(V3)at normal:(V3)normal mesh:(ApxSCNMesh *)mesh corners:(const uint32_t *)c weights:(V3)w distance:(float)t {
  if ((self = [super init])) {
    _node = node, _geometryIndex = part, _faceIndex = face, _apxDistance = t, _localCoordinates = V3To(at), _localNormal = V3To(normal);
    M4 m = node._apxWorldNow;
    M3 a = {{m.columns[0].xyz, m.columns[1].xyz, m.columns[2].xyz}};
    _modelTransform = M4To(m), _worldCoordinates = V3To(apx_point(m, at));
    _worldNormal = V3To(apx_unit(fabsf(simd_determinant(a)) > 0 ? simd_mul(simd_transpose(simd_inverse(a)), normal) : normal, (V3){0, 0, 1}));
    for (int i = 0; i < 2 && mesh && c; i++) {
      const V2 *uv = mesh->m.uv[i];
      if (uv) { V2 p = uv[c[0]] * w.x + uv[c[1]] * w.y + uv[c[2]] * w.z; _uv[i] = CGPointMake(p.x, p.y); }
    }
  }
  return self;
}
- (CGPoint)textureCoordinatesWithMappingChannel:(NSInteger)channel { return channel == 0 || channel == 1 ? _uv[channel] : CGPointZero; }
- (SCNNode *)boneNode { return nil; }
- (simd_float4x4)simdModelTransform { return M4From(_modelTransform); }
- (simd_float3)simdWorldCoordinates { return V3From(_worldCoordinates); }
- (simd_float3)simdWorldNormal { return V3From(_worldNormal); }
@end

static BOOL meets(ApxBox b, V3 from, V3 step, float *low, float *high) {
  for (int i = 0; i < 3; i++) {
    if (step[i] == 0) { if (from[i] < b.low[i] || from[i] > b.high[i]) return NO; continue; }
    float a = (b.low[i] - from[i]) / step[i], c = (b.high[i] - from[i]) / step[i];
    *low = fmaxf(*low, fminf(a, c)), *high = fminf(*high, fmaxf(a, c));
  }
  return *low <= *high;
}
// Returns how many there are, which may be more than there is room for.
int ApxSCNRay(const ApxMesh *m, V3 from, V3 step, int faces, BOOL all, ApxMeshHit *hits, int room) {
  int count = 0;
  for (int p = 0; p < m->parts; p++) {
    const ApxPart *part = m->part + p;
    if (part->kind != APX_TRIANGLES) continue;
    for (uint32_t i = 0; i + 2 < part->count; i += 3) {
      uint32_t a = part->index[i], b = part->index[i + 1], c = part->index[i + 2];
      if (a >= m->count || b >= m->count || c >= m->count) continue;
      V3 e1 = m->position[b] - m->position[a], e2 = m->position[c] - m->position[a], h = simd_cross(step, e2);
      float d = simd_dot(e1, h);
      if (d == 0 || !(faces & (d > 0 ? 1 : 2))) continue;
      V3 s = from - m->position[a];
      float u = simd_dot(s, h) / d;
      if (!(u >= 0 && u <= 1)) continue;
      V3 q = simd_cross(s, e1);
      float v = simd_dot(step, q) / d, t = simd_dot(e2, q) / d;
      if (!(v >= 0 && u + v <= 1)) continue;
      ApxMeshHit hit = {t, p, i / 3, {1 - u - v, u, v}};
      if (all) { if (count < room) hits[count] = hit; count++; }
      else if (!count) hits[0] = hit, count = 1;
      else if (t < hits[0].t) hits[0] = hit;
    }
  }
  return count;
}

NSArray<SCNHitTestResult *> *ApxSCNHits(SCNNode *root, V3 from, V3 to, NSDictionary *o, BOOL screen, float nearest, float furthest) {
  BOOL (^flag)(NSString *, BOOL) = ^BOOL(NSString *key, BOOL otherwise) { return o[key] ? [o[key] boolValue] : otherwise; };
  BOOL culls = flag(SCNHitTestBackFaceCullingKey, YES), boxes = flag(SCNHitTestBoundingBoxOnlyKey, NO), first = flag(SCNHitTestFirstFoundOnlyKey, NO), hidden = !flag(SCNHitTestIgnoreHiddenNodesKey, YES);
  BOOL alone = flag(SCNHitTestIgnoreChildNodesKey, NO), sorts = flag(SCNHitTestSortResultsKey, YES);
  NSInteger mode = -1;
  if (o[SCNHitTestOptionSearchMode]) mode = [o[SCNHitTestOptionSearchMode] integerValue], first = mode == SCNHitTestSearchModeAny, sorts = YES;
  NSUInteger mask = o[SCNHitTestOptionCategoryBitMask] ? [o[SCNHitTestOptionCategoryBitMask] unsignedIntegerValue] : ~(NSUInteger)0;
  if ([o[SCNHitTestRootNodeKey] isKindOfClass:SCNNode.class]) root = o[SCNHitTestRootNodeKey];
  if (!root) return @[];
  NSMutableArray<SCNHitTestResult *> *found = [NSMutableArray new];
  NSMutableArray<SCNNode *> *left = [NSMutableArray arrayWithObject:root];
  int room = 256;
  ApxMeshHit *hits = malloc(room * sizeof *hits);
  while (hits && left.count && !(first && found.count)) {
    SCNNode *n = left.lastObject;
    [left removeLastObject];
    if (n._apxHiddenNow && !hidden) continue;
    if (!alone) [left addObjectsFromArray:n._apxChildren];
    SCNGeometry *g = n.geometry;
    if (!g || !(n.categoryBitMask & mask)) continue;
    M4 m = n._apxWorldNow;
    if (!(fabsf(simd_determinant(m)) > 0)) continue;
    BOOL mirrored = simd_determinant(m) < 0;
    m = simd_inverse(m);
    ApxSCNMesh *mesh = ApxSCNSeen(n, g);
    V3 a = apx_point(m, from), step = apx_point(m, to) - a;
    float low = nearest, high = furthest;
    if (!mesh->m.count || !meets(mesh->m.box, a, step, &low, &high)) continue;
    if (boxes) {
      V3 at = a + step * low, normal = {0, 0, 0}, half = (mesh->m.box.high - mesh->m.box.low) / 2, d = at - mesh->m.box.low - half;
      int k = 0;
      for (int i = 1; i < 3; i++) if (fabsf(d[i]) * half[k] > fabsf(d[k]) * half[i]) k = i;
      normal[k] = d[k] < 0 ? -1 : 1;
      [found addObject:[[SCNHitTestResult alloc] _apxInitWithNode:n part:0 face:0 at:at normal:normal mesh:nil corners:NULL weights:(V3){0, 0, 0} distance:low]];
      continue;
    }
    // the materials say which sides there are; the nearest hit of a node, or all of them
    NSArray<SCNMaterial *> *materials = g.materials;
    int count = ApxSCNRay(&mesh->m, a, step, 3, YES, hits, room), best = -1;
    if (count > room) {  // no more than the mesh has triangles
      ApxMeshHit *more = realloc(hits, count * sizeof *hits);
      if (more) hits = more, room = count, ApxSCNRay(&mesh->m, a, step, 3, YES, hits, room);
      else count = room;
    }
    for (int i = 0; i < count; i++) {
      ApxMeshHit *h = hits + i;
      const ApxPart *part = mesh->m.part + h->part;
      const uint32_t *c = part->index + 3 * (size_t)h->triangle;
      SCNMaterial *material = materials.count ? materials[h->part % materials.count] : nil;
      BOOL front = simd_dot(simd_cross(mesh->m.position[c[1]] - mesh->m.position[c[0]], mesh->m.position[c[2]] - mesh->m.position[c[0]]), step) < 0;
      if (mirrored) front = !front;
      if (h->t < nearest || h->t > furthest || (culls && !material.doubleSided && front != (material.cullMode == SCNCullModeBack))) { h->t = INFINITY; continue; }
      if (best < 0 || h->t < hits[best].t) best = i;
    }
    for (int i = 0; i < count; i++) {
      ApxMeshHit *h = hits + i;
      if (h->t == INFINITY || (mode != SCNHitTestSearchModeAll && i != best)) continue;
      const uint32_t *c = mesh->m.part[h->part].index + 3 * (size_t)h->triangle;
      V3 w = h->weights, flat = simd_cross(mesh->m.position[c[1]] - mesh->m.position[c[0]], mesh->m.position[c[2]] - mesh->m.position[c[0]]);
      V3 normal = mesh->m.normal ? mesh->m.normal[c[0]] * w.x + mesh->m.normal[c[1]] * w.y + mesh->m.normal[c[2]] * w.z : flat;
      int face = mesh->m.face && mesh->m.face[h->part] ? mesh->m.face[h->part][h->triangle] : h->triangle;
      [found addObject:[[SCNHitTestResult alloc] _apxInitWithNode:n part:h->part face:face at:a + step * h->t normal:apx_unit(normal, (V3){0, 0, 1}) mesh:mesh corners:c weights:w distance:h->t]];
      if (first) break;
    }
  }
  free(hits);
  if (sorts) [found sortUsingComparator:^NSComparisonResult(SCNHitTestResult *a, SCNHitTestResult *b) { return a._apxDistance < b._apxDistance ? NSOrderedAscending : a._apxDistance > b._apxDistance ? NSOrderedDescending : NSOrderedSame; }];
  if (mode == SCNHitTestSearchModeClosest && found.count > 1) return @[found[0]];
  return found;
}
