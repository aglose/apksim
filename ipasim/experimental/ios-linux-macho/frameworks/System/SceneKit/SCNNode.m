// Nodes: the tree, their place in it, and what is seen of them.
#import "SceneKit_Private.h"

typedef struct {  // the place of a node, with the angles as they were given last
  V3 position, scale, euler;
  V4 rotation;
  simd_quatf turn;
  M4 pivot;
  BOOL hasPivot, hasEuler, hasRotation, whole;  // whole: the transform was given, and `_apxLocal` is it
} ApxState;
@interface ApxSCNSaved : NSObject {
 @public
  ApxState _s;
  M4 _local;
  double _opacity;
  BOOL _hidden;
}
@end
@implementation ApxSCNSaved
@end

@interface ApxSCNRun : NSObject  // of SCNAction.m
- (BOOL)go:(double)dt on:(SCNNode *)node;  // NO: over
@property(nonatomic, readonly) NSString *key;
@property(nonatomic, readonly) SCNAction *action;
@property(nonatomic, readonly) void (^done)(void);
+ (instancetype)of:(SCNAction *)action key:(NSString *)key done:(void (^)(void))done;
- (void)stop:(SCNNode *)node;
@end

@implementation SCNNode {
  ApxState _s;
  NSArray<SCNConstraint *> *_constraints;
  NSMutableArray<ApxSCNRun *> *_runs;
  NSMutableArray<SCNParticleSystem *> *_particles;
  NSMutableArray<SCNAudioPlayer *> *_players;
  SCNNode *_presentation;
  __weak SCNNode *_owner;  // of one that shows how another is seen
  BOOL _shows;             // it is such a one
  ApxBox _box;
  BOOL _hasBox;
}
APX_ANIMATABLE
+ (instancetype)node { return [self new]; }
+ (SCNNode *)nodeWithGeometry:(SCNGeometry *)geometry {
  SCNNode *n = [self new];
  n.geometry = geometry;
  return n;
}
- (instancetype)init {
  if ((self = [super init])) {
    _s.turn = simd_quaternion((V4){0, 0, 0, 1}), _s.scale = (V3){1, 1, 1}, _s.pivot = matrix_identity_float4x4;
    _apxLocal = _apxShown = matrix_identity_float4x4;
    _opacity = 1, _apxOpacity = -1, _apxHide = -1;
    _categoryBitMask = 1, _castsShadow = YES;
    _apxBelow = [NSMutableArray new];
  }
  return self;
}
- (void)dealloc {
  for (SCNNode *n in _apxBelow) n->_apxAbove = nil;
  [_physicsBody _apxNode:nil];
}

// ---- Place ----
static M4 made(ApxState *s) {
  M4 m = ApxSCNCompose(s->position, s->turn, s->scale);
  return s->hasPivot && fabsf(simd_determinant(s->pivot)) > 0 ? simd_mul(m, simd_inverse(s->pivot)) : m;
}
- (void)_apxPlace { _s.whole = NO, _apxLocal = made(&_s); }
- (id)_apxSaved {
  ApxSCNSaved *k = [ApxSCNSaved new];
  k->_s = _s, k->_local = _apxLocal, k->_opacity = _opacity, k->_hidden = _hidden;
  return k;
}
- (void)_apxShowInsteadOf:(ApxSCNSaved *)k {  // what the properties are now is seen, and they become what they were
  [self _apxShow:_apxLocal];
  _apxOpacity = _opacity, _apxHide = _hidden;
  _s = k->_s, _apxLocal = k->_local, _opacity = k->_opacity, _hidden = k->_hidden;
}
- (SCNVector3)position { return V3To(_s.position); }
- (void)setPosition:(SCNVector3)v {
  ApxSCNWillChange(self, @"position"), _s.position = V3From(v);
  if (_s.whole && !_s.hasPivot) _apxLocal.columns[3].xyz = _s.position;  // a sheared transform keeps its axes
  else [self _apxPlace];
}
- (SCNVector3)scale { return V3To(_s.scale); }
- (void)setScale:(SCNVector3)v { ApxSCNWillChange(self, @"scale"), _s.scale = V3From(v), [self _apxPlace]; }
- (SCNVector4)rotation {
  if (_s.hasRotation) return SCNVector4FromFloat4(_s.rotation);
  float angle = simd_angle(_s.turn);
  if (angle < 1e-6f) return SCNVector4Zero;
  V3 a = simd_axis(_s.turn);
  return (SCNVector4){a.x, a.y, a.z, angle};
}
- (void)setRotation:(SCNVector4)v {
  ApxSCNWillChange(self, @"rotation");
  V3 axis = apx_unit((V3){v.x, v.y, v.z}, (V3){0, 0, 0});
  _s.turn = simd_length_squared(axis) > 0 ? simd_quaternion(v.w, axis) : simd_quaternion((V4){0, 0, 0, 1});
  _s.rotation = SCNVector4ToFloat4(v), _s.hasRotation = YES, _s.hasEuler = NO;
  [self _apxPlace];
}
- (SCNVector3)eulerAngles { return V3To(_s.hasEuler ? _s.euler : ApxSCNEuler(_s.turn)); }
- (void)setEulerAngles:(SCNVector3)v {
  ApxSCNWillChange(self, @"eulerAngles");
  _s.euler = V3From(v), _s.hasEuler = YES, _s.hasRotation = NO, _s.turn = ApxSCNFromEuler(_s.euler);
  [self _apxPlace];
}
- (SCNQuaternion)orientation { return SCNVector4FromFloat4(_s.turn.vector); }
- (void)setOrientation:(SCNQuaternion)v {
  ApxSCNWillChange(self, @"orientation");
  V4 q = SCNVector4ToFloat4(v);
  float l = simd_length(q);
  _s.turn = simd_quaternion(l > 1e-12f ? q / l : (V4){0, 0, 0, 1}), _s.hasEuler = _s.hasRotation = NO;
  [self _apxPlace];
}
- (SCNMatrix4)pivot { return M4To(_s.pivot); }
- (void)setPivot:(SCNMatrix4)v {
  ApxSCNWillChange(self, @"pivot");
  _s.pivot = M4From(v), _s.hasPivot = !SCNMatrix4IsIdentity(v);
  [self _apxPlace];
}
- (SCNMatrix4)transform { return M4To(_apxLocal); }
- (void)setTransform:(SCNMatrix4)v {
  ApxSCNWillChange(self, @"transform");
  M4 m = M4From(v);
  ApxPlace p = ApxSCNParts(_s.hasPivot ? simd_mul(m, _s.pivot) : m);
  _s.position = p.position, _s.turn = p.turn, _s.scale = p.scale, _s.hasEuler = _s.hasRotation = NO, _s.whole = YES;
  _apxLocal = m;
}
- (simd_float4x4)simdTransform { return _apxLocal; }
- (void)setSimdTransform:(simd_float4x4)m { self.transform = M4To(m); }
- (simd_float3)simdPosition { return _s.position; }
- (void)setSimdPosition:(simd_float3)v { self.position = V3To(v); }
- (simd_float4)simdRotation { return SCNVector4ToFloat4(self.rotation); }
- (void)setSimdRotation:(simd_float4)v { self.rotation = SCNVector4FromFloat4(v); }
- (simd_float3)simdEulerAngles { return V3From(self.eulerAngles); }
- (void)setSimdEulerAngles:(simd_float3)v { self.eulerAngles = V3To(v); }
- (simd_quatf)simdOrientation { return _s.turn; }
- (void)setSimdOrientation:(simd_quatf)q { self.orientation = SCNVector4FromFloat4(q.vector); }
- (simd_float3)simdScale { return _s.scale; }
- (void)setSimdScale:(simd_float3)v { self.scale = V3To(v); }
- (simd_float4x4)simdPivot { return _s.pivot; }
- (void)setSimdPivot:(simd_float4x4)m { self.pivot = M4To(m); }

- (SCNNode *)_apxOver { SCNNode *o = _owner; return o ? o->_apxAbove : _apxAbove; }
- (M4)_apxWorld {
  M4 m = _apxLocal;
  for (SCNNode *n = self._apxOver; n; n = n->_apxAbove) m = simd_mul(_shows ? n._apxLocalNow : n->_apxLocal, m);
  return m;
}
- (M4)_apxLocalNow { return _apxMoved ? _apxShown : _apxLocal; }
- (M4)_apxWorldNow {
  M4 m = self._apxLocalNow;
  for (SCNNode *n = self._apxOver; n; n = n->_apxAbove) m = simd_mul(n._apxLocalNow, m);
  return m;
}
- (double)_apxOpacityNow { return _apxOpacity >= 0 ? _apxOpacity : _opacity; }
- (BOOL)_apxHiddenNow { return _apxHide >= 0 ? _apxHide : _hidden; }
- (void)_apxShow:(M4)local { _apxShown = local, _apxMoved = YES; }
- (void)_apxShowWorld:(M4)world {
  SCNNode *over = self._apxOver;
  M4 above = over ? over._apxWorldNow : matrix_identity_float4x4;
  if (fabsf(simd_determinant(above)) > 0) [self _apxShow:simd_mul(simd_inverse(above), world)];
}
- (void)_apxSettle { _apxMoved = NO, _apxOpacity = -1, _apxHide = -1; }
- (SCNMatrix4)worldTransform { return M4To(self._apxWorld); }
- (simd_float4x4)simdWorldTransform { return self._apxWorld; }
- (M4)_apxOut:(M4)world {  // a place in the scene, in the parent's coordinates
  SCNNode *over = self._apxOver;
  M4 above = !over ? matrix_identity_float4x4 : _shows ? over._apxWorldNow : over._apxWorld;
  return fabsf(simd_determinant(above)) > 0 ? simd_mul(simd_inverse(above), world) : world;
}
- (void)setWorldTransform:(SCNMatrix4)m { self.transform = M4To([self _apxOut:M4From(m)]); }
- (void)setSimdWorldTransform:(simd_float4x4)m { self.transform = M4To([self _apxOut:m]); }
- (simd_float3)simdWorldPosition { return self._apxWorld.columns[3].xyz; }
- (void)setSimdWorldPosition:(simd_float3)p {
  M4 m = self._apxWorld;
  m.columns[3].xyz = p;
  M4 local = [self _apxOut:m];
  self.position = V3To(_s.hasPivot ? simd_mul(local, _s.pivot).columns[3].xyz : local.columns[3].xyz);
}
- (SCNVector3)worldPosition { return V3To(self.simdWorldPosition); }
- (void)setWorldPosition:(SCNVector3)p { self.simdWorldPosition = V3From(p); }
- (simd_quatf)simdWorldOrientation {
  simd_quatf q = _s.turn;
  for (SCNNode *n = self._apxOver; n; n = n->_apxAbove) q = simd_mul(_shows ? n.presentationNode->_s.turn : n->_s.turn, q);
  return simd_normalize(q);
}
- (void)setSimdWorldOrientation:(simd_quatf)q {
  SCNNode *over = self._apxOver;
  self.simdOrientation = over ? simd_mul(simd_inverse(_shows ? over.presentationNode.simdWorldOrientation : over.simdWorldOrientation), q) : q;
}
- (SCNQuaternion)worldOrientation { return SCNVector4FromFloat4(self.simdWorldOrientation.vector); }
- (void)setWorldOrientation:(SCNQuaternion)q { self.simdWorldOrientation = simd_quaternion(SCNVector4ToFloat4(q)); }
+ (SCNVector3)localRight { return (SCNVector3){1, 0, 0}; }
+ (SCNVector3)localUp { return (SCNVector3){0, 1, 0}; }
+ (SCNVector3)localFront { return (SCNVector3){0, 0, -1}; }
- (simd_float3)simdWorldRight { return apx_unit(self._apxWorld.columns[0].xyz, (V3){1, 0, 0}); }
- (simd_float3)simdWorldUp { return apx_unit(self._apxWorld.columns[1].xyz, (V3){0, 1, 0}); }
- (simd_float3)simdWorldFront { return apx_unit(-self._apxWorld.columns[2].xyz, (V3){0, 0, -1}); }
- (SCNVector3)worldRight { return V3To(self.simdWorldRight); }
- (SCNVector3)worldUp { return V3To(self.simdWorldUp); }
- (SCNVector3)worldFront { return V3To(self.simdWorldFront); }

- (void)simdRotateBy:(simd_quatf)q aroundTarget:(simd_float3)target {
  M4 m = simd_matrix4x4(simd_normalize(q));
  m.columns[3].xyz = target - simd_act(simd_normalize(q), target);
  self.simdWorldTransform = simd_mul(m, self._apxWorld);
}
- (void)rotateBy:(SCNQuaternion)q aroundTarget:(SCNVector3)target { [self simdRotateBy:simd_quaternion(SCNVector4ToFloat4(q)) aroundTarget:V3From(target)]; }
- (void)localTranslateBy:(SCNVector3)v { self.position = V3To(_s.position + simd_act(_s.turn, V3From(v))); }
- (void)localRotateBy:(SCNQuaternion)q { self.simdOrientation = simd_mul(_s.turn, simd_normalize(simd_quaternion(SCNVector4ToFloat4(q)))); }
- (void)lookAt:(SCNVector3)target { [self lookAt:target up:self.worldUp localFront:SCNNode.localFront]; }
- (void)lookAt:(SCNVector3)target up:(SCNVector3)up localFront:(SCNVector3)front {
  V3 d = V3From(target) - self.simdWorldPosition;
  if (simd_length_squared(d) > 0) self.simdWorldOrientation = ApxSCNLook(d, V3From(up), V3From(front));
}

// From the coordinates of one node to those of another; nil is the scene.
static M4 between(SCNNode *from, SCNNode *to) {
  M4 a = from ? from._apxWorld : matrix_identity_float4x4, b = to ? to._apxWorld : matrix_identity_float4x4;
  return fabsf(simd_determinant(b)) > 0 ? simd_mul(simd_inverse(b), a) : a;
}
- (simd_float3)simdConvertPosition:(simd_float3)p fromNode:(SCNNode *)n { return apx_point(between(n, self), p); }
- (simd_float3)simdConvertPosition:(simd_float3)p toNode:(SCNNode *)n { return apx_point(between(self, n), p); }
- (simd_float3)simdConvertVector:(simd_float3)v fromNode:(SCNNode *)n { return apx_direction(between(n, self), v); }
- (simd_float3)simdConvertVector:(simd_float3)v toNode:(SCNNode *)n { return apx_direction(between(self, n), v); }
- (simd_float4x4)simdConvertTransform:(simd_float4x4)m fromNode:(SCNNode *)n { return simd_mul(between(n, self), m); }
- (simd_float4x4)simdConvertTransform:(simd_float4x4)m toNode:(SCNNode *)n { return simd_mul(between(self, n), m); }
- (SCNVector3)convertPosition:(SCNVector3)p fromNode:(SCNNode *)n { return V3To([self simdConvertPosition:V3From(p) fromNode:n]); }
- (SCNVector3)convertPosition:(SCNVector3)p toNode:(SCNNode *)n { return V3To([self simdConvertPosition:V3From(p) toNode:n]); }
- (SCNVector3)convertVector:(SCNVector3)v fromNode:(SCNNode *)n { return V3To([self simdConvertVector:V3From(v) fromNode:n]); }
- (SCNVector3)convertVector:(SCNVector3)v toNode:(SCNNode *)n { return V3To([self simdConvertVector:V3From(v) toNode:n]); }
- (SCNMatrix4)convertTransform:(SCNMatrix4)m fromNode:(SCNNode *)n { return M4To([self simdConvertTransform:M4From(m) fromNode:n]); }
- (SCNMatrix4)convertTransform:(SCNMatrix4)m toNode:(SCNNode *)n { return M4To([self simdConvertTransform:M4From(m) toNode:n]); }

// ---- What it has ----
- (void)setOpacity:(CGFloat)v { ApxSCNWillChange(self, @"opacity"), _opacity = MIN(1, MAX(0, v)); }
APX_ANIMATED(BOOL, hidden, setHidden)
APX_SHOWN(SCNGeometry *, geometry, setGeometry)
APX_SHOWN(SCNLight *, light, setLight)
APX_SHOWN(SCNCamera *, camera, setCamera)
APX_SHOWN(SCNMorpher *, morpher, setMorpher)
APX_SHOWN(SCNSkinner *, skinner, setSkinner)
APX_SHOWN(NSUInteger, categoryBitMask, setCategoryBitMask)
APX_SHOWN(NSInteger, renderingOrder, setRenderingOrder)
APX_SHOWN(BOOL, castsShadow, setCastsShadow)
APX_SHOWN(BOOL, paused, setPaused)
- (void)setPhysicsField:(SCNPhysicsField *)f { ApxSCNChanged(), _physicsField = f; }
- (void)setConstraints:(NSArray<SCNConstraint *> *)v {
  ApxSCNChanged();
  @synchronized(self) { _constraints = [v copy]; }
}
- (NSArray<SCNConstraint *> *)constraints { @synchronized(self) { return _constraints; } }
- (void)setFilters:(NSArray<CIFilter *> *)filters {
  ApxSCNChanged();
  _filters = [filters copy];
}
- (void)setValue:(id)v forKeyPath:(NSString *)path {  // filters.NAME.KEY
  NSArray<NSString *> *steps = [path hasPrefix:@"filters."] ? [path componentsSeparatedByString:@"."] : nil;
  if (steps.count < 3) return [super setValue:v forKeyPath:path];
  for (CIFilter *f in _filters) {
    if (![f.name isEqual:steps[1]]) continue;
    ApxSCNChanged();
    return [f setValue:v forKeyPath:[[steps subarrayWithRange:NSMakeRange(2, steps.count - 2)] componentsJoinedByString:@"."]];
  }
}
- (void)setRendererDelegate:(id<SCNNodeRendererDelegate>)d { ApxSCNChanged(), _rendererDelegate = d; }
- (void)setPhysicsBody:(SCNPhysicsBody *)body {
  if (body == _physicsBody) return;
  ApxSCNChanged();
  [_physicsBody _apxNode:nil];
  _physicsBody = body;
  [body _apxNode:self];
}

// ---- The tree ----
- (SCNNode *)parentNode { return _apxAbove; }
- (NSArray<SCNNode *> *)childNodes { return self._apxChildren; }
- (NSArray<SCNNode *> *)_apxChildren {
  APX_LOCKED { return [_apxBelow copy]; }
}
- (SCNNode *)_apxTop {
  SCNNode *n = _owner ?: self;
  while (n->_apxAbove) n = n->_apxAbove;
  return n;
}
- (void)insertChildNode:(SCNNode *)child atIndex:(NSUInteger)index {
  if (!child) return;
  for (SCNNode *n = self; n; n = n->_apxAbove)
    if (n == child) [NSException raise:NSInvalidArgumentException format:@"-[SCNNode insertChildNode:atIndex:]: a node cannot be below itself"];
  ApxSCNChanged();
  APX_LOCKED {
    if (child->_apxAbove == self) [_apxBelow removeObjectIdenticalTo:child];
    else [child removeFromParentNode];
    [_apxBelow insertObject:child atIndex:MIN(index, _apxBelow.count)];
    child->_apxAbove = self;
  }
}
- (void)addChildNode:(SCNNode *)child { [self insertChildNode:child atIndex:NSUIntegerMax]; }
- (void)removeFromParentNode {
  __attribute__((objc_precise_lifetime)) SCNNode *me = self;  // the parent may be the last that holds it
  APX_LOCKED {
    SCNNode *above = me->_apxAbove;
    if (!above) return;
    ApxSCNChanged();
    me->_apxAbove = nil;
    [above->_apxBelow removeObjectIdenticalTo:me];
  }
}
- (void)replaceChildNode:(SCNNode *)old with:(SCNNode *)new {
  APX_LOCKED {
    NSUInteger i = old ? [_apxBelow indexOfObjectIdenticalTo:old] : NSNotFound;
    if (i == NSNotFound || !new || old == new) return;
    [self insertChildNode:new atIndex:i];
    [old removeFromParentNode];
  }
}
// Every node below, a node before its children, without recursion: a tree may be deep.
static void walk(SCNNode *top, BOOL own, BOOL deep, void (^block)(SCNNode *n, BOOL *stop)) {
  NSMutableArray<SCNNode *> *left = [NSMutableArray new];
  if (own) [left addObject:top];
  else [left addObjectsFromArray:top._apxChildren.reverseObjectEnumerator.allObjects];
  BOOL stop = NO;
  while (left.count && !stop) {
    SCNNode *n = left.lastObject;
    [left removeLastObject];
    if (deep || own) [left addObjectsFromArray:n._apxChildren.reverseObjectEnumerator.allObjects];
    block(n, &stop);
  }
}
- (void)enumerateChildNodesUsingBlock:(void (^)(SCNNode *, BOOL *))block { walk(self, NO, YES, block); }
- (void)enumerateHierarchyUsingBlock:(void (^)(SCNNode *, BOOL *))block { walk(self, YES, YES, block); }
- (SCNNode *)childNodeWithName:(NSString *)name recursively:(BOOL)deep {
  __block SCNNode *found = nil;
  walk(self, NO, deep, ^(SCNNode *n, BOOL *stop) { if ([n.name isEqualToString:name]) found = n, *stop = YES; });
  return found;
}
- (NSArray<SCNNode *> *)childNodesPassingTest:(BOOL (^)(SCNNode *, BOOL *))test {
  NSMutableArray *a = [NSMutableArray new];
  walk(self, NO, YES, ^(SCNNode *n, BOOL *stop) { if (test(n, stop)) [a addObject:n]; });
  return a;
}

// ---- Copies ----
+ (NSArray *)_apxKeys {
  return @[@"pivot", @"position", @"scale", @"orientation", @"opacity", @"hidden", @"name", @"light", @"camera", @"geometry", @"morpher", @"skinner", @"categoryBitMask", @"constraints", @"paused",
           @"renderingOrder", @"castsShadow", @"movabilityHint", @"focusBehavior", @"physicsBody", @"physicsField"];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone {
  SCNNode *n = [self.class new];
  n->_s = _s, n->_apxLocal = _apxLocal, n->_opacity = _opacity, n->_hidden = _hidden, n->_name = _name, n->_light = _light, n->_camera = _camera, n->_geometry = _geometry;
  n->_morpher = _morpher, n->_skinner = _skinner, n->_categoryBitMask = _categoryBitMask, n->_constraints = _constraints, n->_paused = _paused, n->_renderingOrder = _renderingOrder;
  n->_castsShadow = _castsShadow, n->_movabilityHint = _movabilityHint, n->_focusBehavior = _focusBehavior, n->_box = _box, n->_hasBox = _hasBox;
  n.physicsBody = [_physicsBody copy], n.physicsField = _physicsField;  // a body is at one place only
  for (SCNParticleSystem *p in _particles) [n addParticleSystem:p];
  for (NSString *key in self.animationKeys) [n addAnimationPlayer:[[self animationPlayerForKey:key] copy] forKey:key];
  return n;
}
- (instancetype)clone {
  SCNNode *top = [self copy];
  NSMutableArray<NSArray *> *left = [NSMutableArray arrayWithObject:@[self, top]];
  while (left.count) {
    SCNNode *from = left.lastObject[0], *to = left.lastObject[1];
    [left removeLastObject];
    for (SCNNode *c in from._apxChildren) {
      SCNNode *n = [c copy];
      [to addChildNode:n], [left addObject:@[c, n]];
    }
  }
  return top;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    ApxSCNDecode(self, coder);
    NSData *whole = [coder containsValueForKey:@"whole"] ? [coder decodeObjectOfClass:NSData.class forKey:@"whole"] : nil;
    if (whole.length == sizeof(SCNMatrix4)) {  // a transform that place, turn and scale do not make up
      SCNMatrix4 m;
      memcpy(&m, whole.bytes, sizeof m), self.transform = m;
    }
    NSArray *below = coder.requiresSecureCoding ? [coder decodeObjectOfClasses:ApxSCNClasses() forKey:@"children"] : [coder decodeObjectForKey:@"children"];
    if ([below isKindOfClass:NSArray.class])
      for (SCNNode *n in below) if ([n isKindOfClass:SCNNode.class] && !n->_apxAbove && n != self) [self addChildNode:n];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  ApxSCNEncode(self, coder);
  if (_s.whole) { SCNMatrix4 m = M4To(_apxLocal); [coder encodeObject:[NSData dataWithBytes:&m length:sizeof m] forKey:@"whole"]; }
  [coder encodeObject:self._apxChildren forKey:@"children"];
}
- (instancetype)flattenedClone {  // one node with the triangles of all, by material
  NSMutableArray<SCNMaterial *> *materials = [NSMutableArray new];
  NSMutableArray<NSMutableData *> *indexes = [NSMutableArray new];
  NSMutableData *position = [NSMutableData new], *normal = [NSMutableData new], *uv = [NSMutableData new], *color = [NSMutableData new];
  __block uint32_t base = 0;
  __block BOOL colored = NO;
  M4 back = self._apxWorld;
  back = fabsf(simd_determinant(back)) > 0 ? simd_inverse(back) : matrix_identity_float4x4;
  walk(self, YES, YES, ^(SCNNode *n, BOOL *stop) {
    for (SCNNode *a = n; a && a != self; a = a->_apxAbove) if (a->_hidden) return;
    ApxSCNMesh *mesh = [n->_geometry _apxMade];
    if (!mesh) return;
    M4 m = simd_mul(back, n._apxWorld);
    M3 turn = {{m.columns[0].xyz, m.columns[1].xyz, m.columns[2].xyz}};
    M3 across = fabsf(simd_determinant(turn)) > 0 ? simd_transpose(simd_inverse(turn)) : turn;
    BOOL mirrored = simd_determinant(turn) < 0;
    for (uint32_t i = 0; i < mesh->m.count; i++) {
      SCNVector3 p = V3To(apx_point(m, mesh->m.position[i])), q = V3To(mesh->m.normal ? apx_unit(simd_mul(across, mesh->m.normal[i]), (V3){0, 0, 1}) : (V3){0, 0, 1});
      V4 c = mesh->m.color ? mesh->m.color[i] : (V4){1, 1, 1, 1};
      float t[2] = {mesh->m.uv[0] ? mesh->m.uv[0][i].x : 0, mesh->m.uv[0] ? mesh->m.uv[0][i].y : 0};
      [position appendBytes:&p length:12], [normal appendBytes:&q length:12], [uv appendBytes:t length:8], [color appendBytes:&c length:16];
    }
    colored |= mesh->m.color != NULL;
    NSArray<SCNMaterial *> *own = n->_geometry.materials;
    for (int k = 0; k < mesh->m.parts; k++) {
      ApxPart *part = mesh->m.part + k;
      if (part->kind != APX_TRIANGLES) continue;
      SCNMaterial *material = own.count ? own[k % own.count] : [SCNMaterial material];
      NSUInteger at = [materials indexOfObjectIdenticalTo:material];
      if (at == NSNotFound) at = materials.count, [materials addObject:material], [indexes addObject:[NSMutableData new]];
      for (uint32_t i = 0; i + 2 < part->count; i += 3) {
        if (part->index[i] >= mesh->m.count || part->index[i + 1] >= mesh->m.count || part->index[i + 2] >= mesh->m.count) continue;
        uint32_t t[3] = {base + part->index[i], base + part->index[i + (mirrored ? 2 : 1)], base + part->index[i + (mirrored ? 1 : 2)]};
        [indexes[at] appendBytes:t length:12];
      }
    }
    base += mesh->m.count;
  });
  SCNNode *node = [self copy];
  node.geometry = nil, node.morpher = nil, node.skinner = nil;
  if (!base) return node;
  NSMutableArray *sources = [NSMutableArray arrayWithObjects:
    [SCNGeometrySource geometrySourceWithData:position semantic:SCNGeometrySourceSemanticVertex vectorCount:base floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:0 dataStride:12],
    [SCNGeometrySource geometrySourceWithData:normal semantic:SCNGeometrySourceSemanticNormal vectorCount:base floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:0 dataStride:12],
    [SCNGeometrySource geometrySourceWithData:uv semantic:SCNGeometrySourceSemanticTexcoord vectorCount:base floatComponents:YES componentsPerVector:2 bytesPerComponent:4 dataOffset:0 dataStride:8], nil];
  if (colored) [sources addObject:[SCNGeometrySource geometrySourceWithData:color semantic:SCNGeometrySourceSemanticColor vectorCount:base floatComponents:YES componentsPerVector:4 bytesPerComponent:4 dataOffset:0 dataStride:16]];
  NSMutableArray *elements = [NSMutableArray new];
  for (NSData *d in indexes) [elements addObject:[SCNGeometryElement geometryElementWithData:d primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:d.length / 12 bytesPerIndex:4]];
  node.geometry = [SCNGeometry geometryWithSources:sources elements:elements];
  node.geometry.materials = materials;
  return node;
}

// ---- What is seen ----
- (SCNNode *)presentationNode {
  if (_shows) return self;
  if (!_presentation) _presentation = [self.class.alloc init], _presentation->_owner = self, _presentation->_shows = YES;
  SCNNode *p = _presentation;
  // it has what the node has, at the place where it is seen
  p->_geometry = _geometry, p->_light = _light, p->_camera = _camera, p->_morpher = _morpher, p->_skinner = _skinner, p->_name = _name, p->_categoryBitMask = _categoryBitMask;
  p->_renderingOrder = _renderingOrder, p->_castsShadow = _castsShadow, p->_constraints = _constraints, p->_physicsBody = nil, p->_box = _box, p->_hasBox = _hasBox;
  p->_opacity = self._apxOpacityNow, p->_hidden = self._apxHiddenNow;
  p->_s = _s, p->_apxLocal = _apxLocal;
  if (_apxMoved) {
    M4 m = _apxShown;
    ApxPlace at = ApxSCNParts(_s.hasPivot ? simd_mul(m, _s.pivot) : m);
    BOOL same = fabsf(simd_dot(at.turn.vector, _s.turn.vector)) > 0.9999999f;
    p->_s.position = at.position, p->_s.scale = at.scale, p->_s.whole = YES, p->_apxLocal = m;
    if (!same) p->_s.turn = at.turn, p->_s.hasEuler = p->_s.hasRotation = NO;
  }
  return p;
}
- (ApxBox)_apxBoxOfContents { return _geometry ? _geometry._apxBox : ApxNoBox; }
- (ApxBox)_apxWhole {
  if (_hasBox) return _box;
  __block ApxBox box = ApxNoBox;
  M4 back = self._apxWorld;
  back = fabsf(simd_determinant(back)) > 0 ? simd_inverse(back) : matrix_identity_float4x4;
  walk(self, YES, YES, ^(SCNNode *n, BOOL *stop) {
    ApxBox own = n != self && n->_hasBox ? n->_box : n._apxBoxOfContents;
    if (apx_has_box(own)) box = apx_join(box, n == self ? own : ApxSCNMoved(own, simd_mul(back, n._apxWorld)));
  });
  return box;
}
- (BOOL)getBoundingBoxMin:(SCNVector3 *)min max:(SCNVector3 *)max {
  ApxBox b = self._apxWhole;
  BOOL some = apx_has_box(b);
  if (min) *min = some ? V3To(b.low) : SCNVector3Zero;
  if (max) *max = some ? V3To(b.high) : SCNVector3Zero;
  return some;
}
- (void)setBoundingBoxMin:(SCNVector3 *)min max:(SCNVector3 *)max {
  _hasBox = min && max;
  if (_hasBox) _box = (ApxBox){V3From(*min), V3From(*max)};
}
- (BOOL)getBoundingSphereCenter:(SCNVector3 *)center radius:(CGFloat *)radius {  // around the box; a geometry without children has its own, which is smaller
  if (_geometry && !self._apxChildren.count && !_hasBox) return [_geometry getBoundingSphereCenter:center radius:radius];
  ApxBox b = self._apxWhole;
  BOOL some = apx_has_box(b);
  if (center) *center = some ? V3To((b.low + b.high) / 2) : SCNVector3Zero;
  if (radius) *radius = some ? simd_length(b.high - b.low) / 2 : 0;
  return some;
}
- (SCNGeometry *)_apxGeometryAt:(double)distance pixels:(double)pixels {
  SCNGeometry *best = _geometry;
  double bestRadius = INFINITY, bestDistance = -1;
  for (SCNLevelOfDetail *l in _geometry.levelsOfDetail) {
    if (l.screenSpaceRadius > 0 && pixels < l.screenSpaceRadius && l.screenSpaceRadius < bestRadius) best = l.geometry, bestRadius = l.screenSpaceRadius;
    else if (!(l.screenSpaceRadius > 0) && distance >= l.worldSpaceDistance && l.worldSpaceDistance > bestDistance) best = l.geometry, bestDistance = l.worldSpaceDistance;
  }
  return best;
}
- (NSArray<SCNHitTestResult *> *)hitTestWithSegmentFromPoint:(SCNVector3)a toPoint:(SCNVector3)b options:(NSDictionary<NSString *, id> *)options {
  M4 m = self._apxWorldNow;
  return ApxSCNHits(self, apx_point(m, V3From(a)), apx_point(m, V3From(b)), options, NO, 0, 1);
}

// ---- Actions ----
- (void)runAction:(SCNAction *)action { [self runAction:action forKey:nil completionHandler:nil]; }
- (void)runAction:(SCNAction *)action completionHandler:(void (^)(void))block { [self runAction:action forKey:nil completionHandler:block]; }
- (void)runAction:(SCNAction *)action forKey:(NSString *)key { [self runAction:action forKey:key completionHandler:nil]; }
- (void)runAction:(SCNAction *)action forKey:(NSString *)key completionHandler:(void (^)(void))block {
  if (!action) return;
  if (key) [self removeActionForKey:key];
  APX_LOCKED {
    if (!_runs) _runs = [NSMutableArray new];
    [_runs addObject:[ApxSCNRun of:action key:key done:block]];
  }
  ApxSCNChanged();
}
- (NSArray<ApxSCNRun *> *)_apxRunning { APX_LOCKED { return [_runs copy]; } }
- (BOOL)_apxTakeAway:(ApxSCNRun *)r {  // NO: it was gone already
  APX_LOCKED {
    NSUInteger i = _runs ? [_runs indexOfObjectIdenticalTo:r] : NSNotFound;
    if (i == NSNotFound) return NO;
    [_runs removeObjectAtIndex:i];
    return YES;
  }
}
- (SCNAction *)actionForKey:(NSString *)key {
  for (ApxSCNRun *r in self._apxRunning) if (key && [r.key isEqualToString:key]) return r.action;
  return nil;
}
- (BOOL)hasActions { return self._apxRunning.count > 0; }
- (NSArray<NSString *> *)actionKeys {
  NSMutableArray *a = [NSMutableArray new];
  for (ApxSCNRun *r in self._apxRunning) if (r.key) [a addObject:r.key];
  return a;
}
- (void)removeActionForKey:(NSString *)key {
  for (ApxSCNRun *r in self._apxRunning) if (key && [r.key isEqualToString:key] && [self _apxTakeAway:r]) [r stop:self];
}
- (void)removeAllActions { for (ApxSCNRun *r in self._apxRunning) if ([self _apxTakeAway:r]) [r stop:self]; }
- (BOOL)_apxRuns:(ApxSCNRun *)r {
  NSArray *all = self._apxRunning;
  return all && [all indexOfObjectIdenticalTo:r] != NSNotFound;
}
- (void)_apxAct:(double)dt {  // a tree may be deep: no recursion
  NSMutableArray<SCNNode *> *left = [NSMutableArray arrayWithObject:self];
  while (left.count) {
    SCNNode *n = left.lastObject;
    [left removeLastObject];
    if (n->_paused) continue;
    for (ApxSCNRun *r in n._apxRunning) {
      if (![n _apxRuns:r] || [r go:dt on:n]) continue;  // what ran before it may have taken it away
      if ([n _apxTakeAway:r] && r.done) r.done();
    }
    [left addObjectsFromArray:n._apxChildren.reverseObjectEnumerator.allObjects];
  }
}
- (BOOL)_apxActs {
  NSMutableArray<SCNNode *> *left = [NSMutableArray arrayWithObject:self];
  while (left.count) {
    SCNNode *n = left.lastObject;
    [left removeLastObject];
    if (n->_paused) continue;
    if (n.hasActions) return YES;
    [left addObjectsFromArray:n._apxChildren];
  }
  return NO;
}

// ---- Particles and sound ----
- (NSArray<SCNParticleSystem *> *)particleSystems { APX_LOCKED { return _particles.count ? [_particles copy] : nil; } }
- (void)addParticleSystem:(SCNParticleSystem *)system {
  if (!system) return;
  SCNParticleSystem *own = [system _apxFor:self];
  APX_LOCKED {
    if (!_particles) _particles = [NSMutableArray new];
    [_particles addObject:own];
  }
  ApxSCNChanged();
}
- (void)removeParticleSystem:(SCNParticleSystem *)system { APX_LOCKED { [_particles removeObjectIdenticalTo:system]; } ApxSCNChanged(); }
- (void)removeAllParticleSystems { APX_LOCKED { [_particles removeAllObjects]; } ApxSCNChanged(); }
- (NSArray<SCNAudioPlayer *> *)audioPlayers { APX_LOCKED { return [_players copy] ?: @[]; } }
- (void)addAudioPlayer:(SCNAudioPlayer *)player {
  if (!player) return;
  APX_LOCKED {
    if ([_players containsObject:player]) return;
    if (!_players) _players = [NSMutableArray new];
    [_players addObject:player];
  }
  __weak SCNNode *me = self;
  __weak SCNAudioPlayer *it = player;
  [player _apxStart:^{ [me removeAudioPlayer:it]; }];
}
- (void)removeAudioPlayer:(SCNAudioPlayer *)player {
  if (!player) return;
  APX_LOCKED {
    if (![_players containsObject:player]) return;
    [_players removeObject:player];
  }
  [player _apxStop];
}
- (void)removeAllAudioPlayers { for (SCNAudioPlayer *p in self.audioPlayers) [self removeAudioPlayer:p]; }
@end

@implementation SCNReferenceNode
+ (instancetype)referenceNodeWithURL:(NSURL *)url { return [[self alloc] initWithURL:url]; }
- (instancetype)initWithURL:(NSURL *)url {
  if (!url) return nil;
  if ((self = [super init])) _referenceURL = [url copy];
  return self;
}
- (void)load {
  if (_loaded || !_referenceURL) return;
  // a file may name itself, or one that names it
  NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
  NSArray<NSURL *> *open = thread[@"ApxSCNReferences"] ?: @[];
  NSURL *place = _referenceURL.URLByStandardizingPath ?: _referenceURL;
  if (open.count >= 8 || [open containsObject:place]) return NSLog(@"SCNReferenceNode: %@ is being loaded already", place.lastPathComponent), (void)0;
  NSError *error = nil;
  thread[@"ApxSCNReferences"] = [open arrayByAddingObject:place];
  SCNScene *scene = [SCNScene sceneWithURL:_referenceURL options:nil error:&error];
  thread[@"ApxSCNReferences"] = open.count ? open : nil;
  if (!scene) return NSLog(@"SCNReferenceNode: %@", error.localizedDescription), (void)0;
  for (SCNNode *n in scene.rootNode.childNodes) [self addChildNode:n];
  _loaded = YES;
}
- (void)unload {
  for (SCNNode *n in self.childNodes) [n removeFromParentNode];
  _loaded = NO;
}
- (instancetype)clone {
  SCNReferenceNode *n = [super clone];
  n->_loaded = _loaded;
  return n;
}
- (id)copyWithZone:(NSZone *)zone {
  SCNReferenceNode *n = [super copyWithZone:zone];
  n->_referenceURL = _referenceURL, n->_loadingPolicy = _loadingPolicy;  // its children come with a clone, not with a copy
  return n;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) {
    _referenceURL = [coder decodeObjectOfClass:NSURL.class forKey:@"referenceURL"], _loadingPolicy = [coder decodeIntegerForKey:@"loadingPolicy"];
    _loaded = [coder decodeBoolForKey:@"loaded"];  // then its children are in the archive
    if (_loadingPolicy == SCNReferenceLoadingPolicyImmediate) [self load];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [super encodeWithCoder:coder];
  [coder encodeObject:_referenceURL forKey:@"referenceURL"], [coder encodeInteger:_loadingPolicy forKey:@"loadingPolicy"], [coder encodeBool:_loaded forKey:@"loaded"];
}
@end
