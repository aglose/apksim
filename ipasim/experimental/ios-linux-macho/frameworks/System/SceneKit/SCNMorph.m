// Geometry that changes its form: by the weights of other geometries, or by the bones of a skeleton.
#import "SceneKit_Private.h"

ApxSCNMesh *ApxSCNLike(ApxSCNMesh *from) {  // a copy whose points can be changed
  ApxSCNMesh *to = [ApxSCNMesh new];
  const ApxMesh *a = &from->m;
  ApxMesh *b = &to->m;
  size_t n = MAX(1, a->count);
#define SAME(field) if (a->field) { b->field = malloc(n * sizeof *a->field); if (!b->field) return nil; memcpy(b->field, a->field, a->count * sizeof *a->field); }
  SAME(position) SAME(normal) SAME(color) SAME(uv[0]) SAME(uv[1])
#undef SAME
  b->part = calloc(a->parts + 1, sizeof *b->part), b->face = calloc(a->parts + 1, sizeof *b->face);
  if (!b->part || !b->face || !b->position) return nil;
  b->count = a->count;
  for (int i = 0; i < a->parts; i++) {
    b->part[i] = a->part[i], b->part[i].index = malloc(MAX(1, a->part[i].count) * sizeof(uint32_t));
    b->parts = i + 1;
    if (!b->part[i].index) return b->part[i].count = 0, nil;
    memcpy(b->part[i].index, a->part[i].index, a->part[i].count * sizeof(uint32_t));
    if (a->face && a->face[i] && (b->face[i] = malloc(MAX(1, a->part[i].count / 3) * sizeof(uint32_t)))) memcpy(b->face[i], a->face[i], a->part[i].count / 3 * sizeof(uint32_t));
  }
  return to;
}

@implementation SCNMorpher {
  NSMutableArray<NSNumber *> *_values;
}
APX_ANIMATABLE
APX_SHOWN(SCNMorpherCalculationMode, calculationMode, setCalculationMode)
- (void)setTargets:(NSArray<SCNGeometry *> *)v { _targets = [v copy], ApxSCNChanged(); }
- (NSArray<NSNumber *> *)weights {
  NSMutableArray *a = [NSMutableArray new];
  for (NSUInteger i = 0; i < _targets.count; i++) [a addObject:i < _values.count ? _values[i] : @0];
  return a;
}
- (void)setWeights:(NSArray<NSNumber *> *)v { ApxSCNWillChange(self, @"weights"), _values = [v mutableCopy]; }
- (CGFloat)weightForTargetAtIndex:(NSUInteger)i { return i < _values.count ? _values[i].doubleValue : 0; }
- (void)setWeight:(CGFloat)w forTargetAtIndex:(NSUInteger)i {
  if (i >= _targets.count) return;
  NSMutableArray *a = [self.weights mutableCopy];
  a[i] = @(w), self.weights = a;
}
- (NSUInteger)_apxNamed:(NSString *)name { return [_targets indexOfObjectPassingTest:^BOOL(SCNGeometry *g, NSUInteger i, BOOL *stop) { return name && [g.name isEqualToString:name]; }]; }
- (void)setWeight:(CGFloat)w forTargetNamed:(NSString *)name { [self setWeight:w forTargetAtIndex:[self _apxNamed:name]]; }
- (CGFloat)weightForTargetNamed:(NSString *)name { return [self weightForTargetAtIndex:[self _apxNamed:name]]; }
- (ApxSCNMesh *)_apxMorph:(ApxSCNMesh *)base of:(SCNGeometry *)geometry {
  float all = 0;
  BOOL some = NO;
  for (NSUInteger i = 0; i < _targets.count; i++) all += [self weightForTargetAtIndex:i], some |= [self weightForTargetAtIndex:i] != 0;
  if (!some || !base->m.count) return base;
  ApxSCNMesh *mesh = ApxSCNLike(base);
  if (!mesh) return base;
  float own = _calculationMode == SCNMorpherCalculationModeNormalized ? 1 - all : 1;
  ApxMesh *m = &mesh->m;
  for (uint32_t i = 0; i < m->count; i++) m->position[i] *= own;
  if (m->normal) for (uint32_t i = 0; i < m->count; i++) m->normal[i] *= own;
  for (NSUInteger k = 0; k < _targets.count; k++) {
    float w = [self weightForTargetAtIndex:k];
    if (w == 0) continue;
    ApxSCNMesh *t = _targets[k]._apxMade;
    if (t->m.count != m->count) { apx_gap("SceneKit: a morpher's target with another number of points has no effect"); continue; }
    for (uint32_t i = 0; i < m->count; i++) m->position[i] += w * t->m.position[i];
    const V3 *n = t->m.normal ?: base->m.normal;
    if (m->normal) for (uint32_t i = 0; i < m->count; i++) m->normal[i] += w * n[i];
  }
  if (m->normal) for (uint32_t i = 0; i < m->count; i++) m->normal[i] = apx_unit(m->normal[i], base->m.normal[i]);
  [mesh measure];
  return mesh;
}
APX_CODED(@"targets", @"weights", @"calculationMode", @"unifiesNormals")
@end

@interface SCNGeometrySource (Apx)
- (BOOL)_apxRead:(NSInteger)i into:(float[4])v;
@end
@implementation SCNSkinner
+ (instancetype)skinnerWithBaseGeometry:(SCNGeometry *)geometry bones:(NSArray<SCNNode *> *)bones boneInverseBindTransforms:(NSArray<NSValue *> *)inverse boneWeights:(SCNGeometrySource *)weights boneIndices:(SCNGeometrySource *)indices {
  SCNSkinner *s = [self new];
  s->_baseGeometry = geometry, s->_bones = [bones copy] ?: @[], s->_boneInverseBindTransforms = [inverse copy], s->_boneWeights = weights, s->_boneIndices = indices, s->_skeleton = bones.firstObject;
  if (weights.componentsPerVector > 4) apx_gap("SceneKit: only four bones move a point");
  return s;
}
- (instancetype)init {
  if ((self = [super init])) _baseGeometryBindTransform = SCNMatrix4Identity;
  return self;
}
APX_SHOWN(SCNGeometry *, baseGeometry, setBaseGeometry) APX_SHOWN(SCNMatrix4, baseGeometryBindTransform, setBaseGeometryBindTransform)
- (void)setSkeleton:(SCNNode *)new {  // the bones are the nodes at the same places in the other skeleton
  SCNNode *old = _skeleton;
  if (new == old) return;
  _skeleton = new, ApxSCNChanged();
  if (!new || !old) return;
  NSMutableArray *bones = [NSMutableArray new];
  for (SCNNode *b in _bones) {
    SCNNode *found = b == old ? new : b.name.length ? [new childNodeWithName:b.name recursively:YES] : nil;
    if (!found) {
      NSMutableArray<NSNumber *> *way = [NSMutableArray new];
      SCNNode *n = b;
      for (; n && n != old && n->_apxAbove; n = n->_apxAbove) [way addObject:@([n->_apxAbove._apxChildren indexOfObjectIdenticalTo:n])];
      if (n == old)
        for (found = new; way.count && found; [way removeLastObject]) {
          NSArray<SCNNode *> *below = found._apxChildren;
          NSUInteger i = way.lastObject.unsignedIntegerValue;
          found = i < below.count ? below[i] : nil;
        }
    }
    [bones addObject:found ?: b];
  }
  _bones = bones;
}
- (ApxSCNMesh *)_apxBend:(ApxSCNMesh *)base world:(M4)world {
  NSUInteger count = _bones.count;
  if (!count || !_boneWeights || !_boneIndices || !(fabsf(simd_determinant(world)) > 0)) return base;
  ApxSCNMesh *mesh = ApxSCNLike(base);
  M4 *bone = NULL;
  if (!mesh || posix_memalign((void **)&bone, 16, count * sizeof *bone)) return base;
  M4 back = simd_inverse(world), bind = M4From(_baseGeometryBindTransform);  // the points are in the scene after the bones, and the node is applied to them once more
  for (NSUInteger i = 0; i < count; i++) {
    M4 in = i < _boneInverseBindTransforms.count ? M4From(_boneInverseBindTransforms[i].SCNMatrix4Value) : matrix_identity_float4x4;
    bone[i] = simd_mul(back, simd_mul(_bones[i]._apxWorldNow, simd_mul(in, bind)));
  }
  for (uint32_t i = 0; i < mesh->m.count; i++) {
    float w[4] = {0, 0, 0, 0}, k[4] = {0, 0, 0, 0}, all = 0;
    if (![_boneWeights _apxRead:i into:w] || ![_boneIndices _apxRead:i into:k]) continue;
    V3 p = base->m.position[i], n = base->m.normal ? base->m.normal[i] : (V3){0, 0, 1}, to = {0, 0, 0}, turned = {0, 0, 0};
    for (int j = 0; j < 4; j++) {
      if (!(w[j] > 0) || !(k[j] >= 0) || k[j] >= count) continue;
      const M4 *b = bone + (int)k[j];
      to += w[j] * apx_point(*b, p), turned += w[j] * apx_direction(*b, n), all += w[j];
    }
    if (!(all > 0)) continue;
    mesh->m.position[i] = to / all;
    if (mesh->m.normal) mesh->m.normal[i] = apx_unit(turned, n);
  }
  free(bone);
  [mesh measure];
  return mesh;
}
APX_CODED(@"baseGeometry", @"baseGeometryBindTransform", @"bones", @"boneInverseBindTransforms", @"boneWeights", @"boneIndices", @"skeleton")
@end
