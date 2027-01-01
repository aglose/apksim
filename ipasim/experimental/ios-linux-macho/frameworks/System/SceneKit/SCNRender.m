// From a scene to a picture: what is seen from the camera becomes lists of triangles, materials and lights for Raster.c.
#import "SceneKit_Private.h"
#import "Shader_Private.h"
#import <objc/message.h>
#include <float.h>

M4 ApxSCNEyeNow = {{{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0, 0, 0, 1}}};
int ApxSCNSamples(SCNAntialiasingMode mode) { return mode == SCNAntialiasingModeNone ? 1 : mode == SCNAntialiasingModeMultisampling2X ? 2 : mode == SCNAntialiasingModeMultisampling4X ? 4 : mode == SCNAntialiasingModeMultisampling8X ? 8 : 16; }
ApxSCNMesh *ApxSCNSeen(SCNNode *n, SCNGeometry *g) {
  ApxSCNMesh *mesh = [g _apxMade];
  if (n.morpher) mesh = [n.morpher _apxMorph:mesh of:g];
  if (n.skinner) mesh = [n.skinner _apxBend:mesh world:n._apxWorldNow];
  return mesh;
}
ApxBox ApxSCNBoxOf(SCNNode *root) {
  ApxBox box = ApxNoBox;
  NSMutableArray<SCNNode *> *left = [NSMutableArray new];
  if (root) [left addObject:root];
  while (left.count) {
    SCNNode *n = left.lastObject;
    [left removeLastObject];
    if (n._apxHiddenNow) continue;
    [left addObjectsFromArray:n._apxChildren];
    ApxBox own = n.geometry ? n.geometry._apxBox : ApxNoBox;
    if (apx_has_box(own)) box = apx_join(box, ApxSCNMoved(own, n._apxWorldNow));
  }
  return box;
}

@implementation ApxSCNList
- (void)dealloc { free(_all); }
@end
static void *more(ApxSCNList *l, size_t size) {
  if (l->_count == l->_room) {
    uint32_t room = l->_room ? 2 * l->_room : 64;
    void *new = realloc(l->_all, room * size);
    if (!new) return NULL;
    l->_all = new, l->_room = room;
  }
  void *p = (char *)l->_all + size * l->_count++;
  memset(p, 0, size);
  return p;
}
typedef struct { ApxItem item; int64_t order; float far; uint32_t number; int material; BOOL casts, floor; ApxBox bounds; NSUInteger categories; __unsafe_unretained id owner; __unsafe_unretained ApxSCNDraw *draw; __unsafe_unretained SCNNode *asks, *node, *within, *filters; __unsafe_unretained NSArray<CIFilter *> *changes; } Listed;  // draw, asks: not for Raster.c; within: the node whose filters change it; filters: the place in the order of all that is within that node, and what its filters were when this was listed (an animation shows its values only then)
static int before(const void *x, const void *y) {
  const Listed *a = x, *b = y;
  if (a->order != b->order) return a->order < b->order ? -1 : 1;
  if (a->item.transparent != b->item.transparent) return a->item.transparent ? 1 : -1;
  if (a->far != b->far) return (a->far < b->far) == !a->item.transparent ? -1 : 1;  // solid things from the nearest, the others from the furthest
  return a->number < b->number ? -1 : a->number > b->number;
}

@implementation ApxSCNRender {
  ApxSCNList *_list, *_materials, *_lights;
  NSMutableArray *_keep;  // what the lists point to
  NSMapTable<SCNMaterial *, NSNumber *> *_known;
  NSMutableArray<SCNLight *> *_keptLights;
  NSMutableArray *_keptProfiles;
  NSMutableArray<SCNNode *> *_lightNodes;
  V3 _ambient;
  // while a picture is drawn
  int _phase, _shape[4];  // 1: before the scene, 2: the scene, 3: after it; the pixels and the samples of each
  NSThread *_thread;
  ApxSCNMetal *_metal;    // if something but Raster.c draws in it
  ApxSCNShot *_shot, *_done;
  double _time;
  float _random;
  ApxSCNDraw *(^_with)(const ApxMesh *, const ApxItem *, SCNNode *, SCNMaterial *, const ApxShaderFrame *);
  NSMutableDictionary *_written;  // by the app into buffers of its programs
  NSMutableArray<SCNNode *> *_probes;  // those that saw something
  BOOL _probing;
  NSMapTable<SCNNode *, NSData *> *_places;  // where the nodes were in the last picture, for what moves too fast to be sharp
  M4 _seenBefore, _viewBefore;
  double _drawn;
  // while one scene takes the place of another
  ApxSCNRender *_leaving;
  ApxSKPassage *_passage;
  double _since;
  void (^_passed)(void);
}
- (instancetype)init {
  if ((self = [super init])) _loops = YES, _exposure = NAN;
  return self;
}

// ---- The point of view ----
static SCNNode *firstWith(SCNNode *root, BOOL (^test)(SCNNode *)) {
  __block SCNNode *found = nil;
  [root enumerateHierarchyUsingBlock:^(SCNNode *n, BOOL *stop) { if (test(n)) found = n, *stop = YES; }];
  return found;
}
- (void)look:(SCNNode *)eye at:(ApxBox)box {
  V3 center = apx_has_box(box) ? (box.low + box.high) / 2 : (V3){0, 0, 0};
  float r = apx_has_box(box) ? fmaxf(simd_length(box.high - box.low) / 2, 1e-3f) : 5;
  double half = MIN(85, MAX(1, eye.camera ? eye.camera.fieldOfView / 2 : 30)) * M_PI / 180;
  V3 back = eye ? -eye.simdWorldFront : (V3){0, 0, 1};
  float away = r / sin(half);
  eye.simdWorldPosition = center + back * away;
  if (eye.camera && !eye.camera.automaticallyAdjustsZRange) eye.camera.zNear = MAX(away / 1000, (away - r) / 2), eye.camera.zFar = MAX(100, away * 10);
}
- (SCNNode *)eye {  // UNDOCUMENTED: without a point of view the first camera of the scene, and without one a camera that sees everything
  if (_pointOfView) return _pointOfView;
  SCNNode *n = firstWith(_scene.rootNode, ^BOOL(SCNNode *n) { return n.camera != nil; });
  if (n) return n;
  if (!_ownCamera) {
    ApxBox box = ApxSCNBoxOf(_scene.rootNode);
    __block SCNNode *own;
    ApxSCNQuietly(^{
      own = [SCNNode node], own.camera = [SCNCamera camera];
      [self look:own at:box];
    });
    if (!apx_has_box(box)) return own;  // looks again when there is something
    _ownCamera = own;
  }
  return _ownCamera;
}
static M4 viewOf(SCNNode *eye) {  // a camera has no size
  ApxPlace p = ApxSCNParts(eye ? eye._apxWorldNow : matrix_identity_float4x4);
  return simd_inverse(ApxSCNCompose(p.position, p.turn, (V3){1, 1, 1}));
}
- (M4)projectionOf:(SCNNode *)eye size:(CGSize)size {
  __block SCNCamera *c = eye.camera;
  if (!c) ApxSCNQuietly(^{
    c = [SCNCamera camera];
    if ([eye.light.type isEqual:SCNLightTypeSpot]) c.fieldOfView = MAX(1, eye.light.spotInnerAngle), c.zNear = eye.light.zNear, c.zFar = eye.light.zFar;
  });
  if (!c.automaticallyAdjustsZRange) return [c _apxProjection:size];
  ApxBox box = ApxSCNBoxOf(_scene.rootNode);
  double near = c.zNear, far = c.zFar;
  if (apx_has_box(box)) {
    box = ApxSCNMoved(box, viewOf(eye));
    far = MAX(1e-3, -box.low.z * 1.01), near = MAX(far / 10000, -box.high.z * 0.99);
    if (c.usesOrthographicProjection) near = -box.high.z - 1e-3;
  }
  __block SCNCamera *own;
  ApxSCNQuietly(^{ own = [c copy], own.zNear = near, own.zFar = MAX(far, near + 1e-3); });
  return [own _apxProjection:size];
}
- (M4)view { return viewOf(self.eye); }
- (M4)projection:(CGSize)size { return [self projectionOf:self.eye size:size]; }
- (V3)project:(V3)p size:(CGSize)size {
  V4 c = simd_mul([self projection:size], simd_mul(self.view, simd_make_float4(p, 1)));
  if (c.w == 0) return (V3){0, 0, 0};
  c /= c.w;
  return (V3){(c.x * 0.5f + 0.5f) * size.width, (0.5f - c.y * 0.5f) * size.height, c.z * 0.5f + 0.5f};
}
- (V3)unproject:(V3)p size:(CGSize)size {
  M4 m = simd_mul([self projection:size], self.view);
  if (!(size.width > 0) || !(size.height > 0) || simd_determinant(m) == 0) return (V3){0, 0, 0};
  V4 c = simd_mul(simd_inverse(m), (V4){2 * p.x / size.width - 1, 1 - 2 * p.y / size.height, 2 * p.z - 1, 1});
  return c.w != 0 ? c.xyz / c.w : c.xyz;
}
- (NSArray<SCNHitTestResult *> *)hit:(CGPoint)at size:(CGSize)size options:(NSDictionary *)options {
  if (!_scene || !(size.width > 0) || !(size.height > 0)) return @[];
  V3 a = [self unproject:(V3){at.x, at.y, 0} size:size], b = [self unproject:(V3){at.x, at.y, 1} size:size];
  float low = 0, high = 1;
  if (options[SCNHitTestClipToZRangeKey] && ![options[SCNHitTestClipToZRangeKey] boolValue]) {
    low = -INFINITY, high = INFINITY;
    if (!self.eye.camera.usesOrthographicProjection) low = -simd_length(a - simd_inverse(self.view).columns[3].xyz) / fmaxf(1e-12f, simd_length(b - a));  // not behind the camera
  }
  return ApxSCNHits(_scene.rootNode, a, b, options, YES, low, high);
}
static BOOL inside(ApxBox b, M4 m) {  // NO: all of it is beyond one side of what is seen
  int out[6] = {0};
  for (int i = 0; i < 8; i++) {
    V4 c = simd_mul(m, (V4){i & 1 ? b.high.x : b.low.x, i & 2 ? b.high.y : b.low.y, i & 4 ? b.high.z : b.low.z, 1});
    for (int k = 0; k < 3; k++) out[2 * k] += c[k] < -c.w, out[2 * k + 1] += c[k] > c.w;
  }
  for (int k = 0; k < 6; k++) if (out[k] == 8) return NO;
  return YES;
}
- (BOOL)sees:(SCNNode *)node from:(SCNNode *)eye size:(CGSize)size {
  ApxBox own = node.geometry ? node.geometry._apxBox : ApxNoBox;
  if (node.geometry && !apx_has_box(own)) return node.geometry._apxMade->m.count > 0;  // a floor without an end
  if (!node.geometry) { SCNVector3 a, b; if (![node getBoundingBoxMin:&a max:&b]) return NO; own = (ApxBox){V3From(a), V3From(b)}; }
  return inside(own, simd_mul([self projectionOf:eye size:size], simd_mul(viewOf(eye), node._apxWorldNow)));
}
- (void)prepare:(id)object {
  if ([object isKindOfClass:SCNScene.class]) object = [object rootNode];
  NSMutableArray *keep = [NSMutableArray new];
  void (^material)(SCNMaterial *) = ^(SCNMaterial *m) { ApxMaterial *made = NULL; if (!posix_memalign((void **)&made, 16, sizeof *made)) [m _apxFill:made keep:keep], free(made); };
  void (^geometry)(SCNGeometry *) = ^(SCNGeometry *g) { [g _apxMade]; for (SCNMaterial *m in g.materials) material(m); };
  if ([object isKindOfClass:SCNNode.class]) [object enumerateHierarchyUsingBlock:^(SCNNode *n, BOOL *stop) { if (n.geometry) geometry(n.geometry); }];
  else if ([object isKindOfClass:SCNGeometry.class]) geometry(object);
  else if ([object isKindOfClass:SCNMaterial.class]) material(object);
}

// ---- A frame before it is drawn ----
#define TELL(name, call) if ([d respondsToSelector:@selector(name)]) [d call]
- (BOOL)constrain:(double)dt {
  SCNNode *eye = self.eye;
  NSMutableArray<SCNNode *> *all = [NSMutableArray new];
  for (SCNNode *n = eye; n; n = n->_apxAbove) if (n.constraints.count) [all insertObject:n atIndex:0];
  NSUInteger first = all.count;
  [_scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n, BOOL *stop) { if (n.constraints.count && [all indexOfObjectIdenticalTo:n inRange:NSMakeRange(0, first)] == NSNotFound) [all addObject:n]; }];
  BOOL moves = NO;
  ApxSCNEyeNow = simd_inverse(viewOf(eye));
  for (NSUInteger i = 0; i < all.count; i++) {
    if (i == first) ApxSCNEyeNow = simd_inverse(viewOf(eye));
    SCNNode *n = all[i];
    M4 world = n._apxWorldNow;
    for (SCNConstraint *c in n.constraints) {
      double part = [c isKindOfClass:SCNTransformConstraint.class] ? 1 : MIN(1, MAX(0, c.influenceFactor));
      if (!c.enabled || part == 0) continue;
      M4 from = (part < 1 || c.incremental) && n->_apxHasLast ? n->_apxLast : world, to = [c _apxPlace:n from:c.incremental ? from : world step:dt];
      if (part < 1) {
        ApxPlace a = ApxSCNParts(from), b = ApxSCNParts(to);
        to = ApxSCNCompose(simd_mix(a.position, b.position, (V3){part, part, part}), simd_slerp(a.turn, b.turn, part), simd_mix(a.scale, b.scale, (V3){part, part, part}));
      }
      if ((part < 1 || c.incremental || [c isKindOfClass:SCNAccelerationConstraint.class]) && n->_apxHasLast) {
        for (int k = 0; k < 4; k++) moves |= simd_length_squared(to.columns[k] - n->_apxLast.columns[k]) > 1e-10f;
      }
      world = to;
      [n _apxShowWorld:world];
    }
    n->_apxLast = world, n->_apxHasLast = YES;
  }
  return moves;
}
- (void)present:(SCNScene *)scene with:(ApxSKPassage *)passage eye:(SCNNode *)eye done:(void (^)(void))done {
  if (_passage) [self passOver];
  if (passage && _scene && scene && scene != _scene && passage._apxSeconds > 0) {
    ApxSCNRender *old = [ApxSCNRender new];
    old->_owner = _owner, old->_scene = _scene, old->_pointOfView = _pointOfView, old->_ownCamera = _ownCamera, old->_defaultLight = _defaultLight, old->_playing = _playing, old->_loops = _loops, old->_clamps = _clamps;
    old->_sceneTime = _sceneTime, old->_background = _background, old->_overlay = _overlay, old->_first = _first, old->_exposure = _exposure;
    _leaving = old, _passage = passage, _since = NAN, _passed = [done copy], done = nil;
    // Nothing draws a view that is hidden or in no window: its transition ends all the same. One of a renderer that is asked for pictures follows their times.
    BOOL view = [(id)_owner isKindOfClass:SCNView.class];
    __weak ApxSCNRender *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((MIN(3600, passage._apxSeconds) + 0.25) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      ApxSCNRender *me = weak;
      if (me && me->_passage == passage && (view || isnan(me->_since))) [me passOver];
    });
  }
  _owner.scene = scene, _owner.pointOfView = eye;
  if (done) dispatch_async(dispatch_get_main_queue(), done);
}
- (void)passOver {  // the other scene is there
  void (^done)(void) = _passed;
  _leaving = nil, _passage = nil, _passed = nil;
  if (done) dispatch_async(dispatch_get_main_queue(), done);
}
- (BOOL)step:(double)now {
  if (!_passage) return [self stepNow:now] || _live || _adapting;
  if (isnan(_since)) _since = now;
  if (now - _since >= _passage._apxSeconds) return [self passOver], [self stepNow:now], YES;
  if (!_passage.pausesOutgoingScene) [_leaving stepNow:now];
  if (!_passage.pausesIncomingScene) [self stepNow:now];
  return YES;
}
- (BOOL)stepNow:(double)now {
  id<SCNSceneRendererDelegate> d = _delegate;
  id<SCNSceneRenderer> me = _owner;
  TELL(renderer:updateAtTime:, renderer:me updateAtTime:now);
  SCNScene *scene = _scene;
  if (!scene) return NO;
  double dt = scene->_apxTime ? MAX(0, now - scene->_apxTime) : 0;
  if (_clamps) dt = MIN(0.1, dt);
  scene->_apxTime = now, scene->_apxFrame++;
  if (_playing && !scene.paused) {
    double own = _last ? MIN(_clamps ? 0.1 : 1e9, MAX(0, now - _last)) : 0;
    _sceneTime += _reverse ? -own : own;
    if (_endOfScene > 0 && _sceneTime > _endOfScene) {
      if (_loops) _sceneTime = fmod(_sceneTime, _endOfScene);
      else _sceneTime = _endOfScene, _playing = NO;
    }
  }
  _last = now;
  NSMutableArray<SCNNode *> *sources = [NSMutableArray new];  // of particles
  [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n, BOOL *stop) {
    if (n->_apxMoved || n->_apxOpacity >= 0 || n->_apxHide >= 0) [n _apxSettle];
    if (n.particleSystems) [sources addObject:n];
  }];
  [scene _apxAddParticlesTo:sources];
  BOOL moves = NO;
  if (!scene.paused) [scene.rootNode _apxAct:dt];
  moves |= [ApxSCNStage animate:scene at:now sceneTime:_sceneTime] || _playing;
  TELL(renderer:didApplyAnimationsAtTime:, renderer:me didApplyAnimationsAtTime:now);
  [scene.physicsWorld _apxStep:scene.paused ? 0 : dt time:now];
  TELL(renderer:didSimulatePhysicsAtTime:, renderer:me didSimulatePhysicsAtTime:now);
  if (!scene.paused) {
    moves |= [scene.rootNode _apxActs] || [scene.physicsWorld _apxMoves];
    for (SCNNode *n in sources) {
      if (n._apxHiddenNow) continue;
      M4 at = n._apxWorldNow;
      for (SCNParticleSystem *p in n.particleSystems) {
        [p _apxStep:dt node:n at:at world:scene.physicsWorld];
        if (p._apxLives) moves = YES;
        else if (!p.loops) [scene removeParticleSystem:p], [n removeParticleSystem:p];  // the scene looks for it at its nodes
      }
    }
  }
  moves |= [self constrain:dt];
  TELL(renderer:didApplyConstraintsAtTime:, renderer:me didApplyConstraintsAtTime:now);
  SCNNode *ear = _ear ?: self.eye;
  M4 heard = ear ? ear._apxWorldNow : matrix_identity_float4x4;
  [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n, BOOL *stop) { for (SCNAudioPlayer *p in n.audioPlayers) [p _apxFrom:n._apxWorldNow to:heard]; }];
  return _moving = moves;
}

// ---- What is drawn ----
- (int)material:(SCNMaterial *)m {
  NSNumber *known = [_known objectForKey:m];
  if (known) return known.intValue;
  ApxMaterial *made = more(_materials, sizeof *made);
  if (!made) return -1;
  [m _apxFill:made keep:_keep];
  int i = _materials->_count - 1;
  [_known setObject:@(i) forKey:m];
  return i;
}
static uint32_t *edges(const ApxPart *p, uint32_t *count) {
  uint32_t *out = malloc((size_t)p->count * 2 * sizeof *out), n = 0;
  for (uint32_t i = 0; out && i + 2 < p->count; i += 3)
    for (int k = 0; k < 3; k++) out[n++] = p->index[i + k], out[n++] = p->index[i + (k + 1) % 3];
  *count = n;
  return out;
}
- (void)lines:(const V3 *)points count:(uint32_t)count index:(uint32_t *)index indices:(uint32_t)indices model:(M4)model color:(UIColor *)color {  // for debugging; takes over the index
  if (!index) return;
  Listed *l = more(_list, sizeof *l);
  [_keep addObject:[NSData dataWithBytesNoCopy:index length:indices * 4 freeWhenDone:YES]];
  if (!l) return;
  SCNMaterial *m = [SCNMaterial material];
  m.lightingModelName = SCNLightingModelConstant, m.diffuse.contents = color;
  [_keep addObject:m];
  l->item = (ApxItem){.position = points, .index = index, .vertices = count, .indices = indices, .kind = APX_LINES, .faces = 3, .transparent = 1, .model = model, .opacity = 1};
  l->material = [self material:m], l->order = INT64_MAX / 2, l->number = _list->_count;
}
- (BOOL)bends:(SCNGeometry *)g {  // a shader moves its points: nobody knows where to
  if (g.shaderModifiers[SCNShaderModifierEntryPointGeometry]) return YES;
  for (SCNMaterial *m in g.materials) if (m.shaderModifiers[SCNShaderModifierEntryPointGeometry]) return YES;
  return NO;
}
- (void)collect:(M4)view projection:(M4)projection size:(CGSize)size include:(NSUInteger)include exclude:(NSUInteger)exclude under:(SCNNode *)under {
  _list = [ApxSCNList new], _materials = [ApxSCNList new], _keep = [NSMutableArray new], _known = [NSMapTable strongToStrongObjectsMapTable];
  _items = _triangles = 0;
  M4 whole = simd_mul(projection, view);
  float pixels = projection.columns[1].y * size.height / 2;
  BOOL flat = projection.columns[3].w == 1;
  // each node with what it has from those above it
  typedef struct { M4 world; float opacity; __unsafe_unretained SCNNode *within; } Above;
  NSMutableArray<SCNNode *> *nodes = [NSMutableArray arrayWithObject:under ?: _scene.rootNode];
  NSMutableArray<SCNNode *> *loose = [NSMutableArray new];
  if (!under) [_scene _apxAddParticlesTo:loose];
  ApxSCNList *above = [ApxSCNList new];
  Above *top = more(above, sizeof *top);
  if (!top) return;
  *top = (Above){under._apxOver ? under._apxOver._apxWorldNow : matrix_identity_float4x4, 1, nil};
  for (SCNNode *n in loose) {
    if (!(top = more(above, sizeof *top))) return;
    *top = (Above){matrix_identity_float4x4, 1, nil};
    [nodes addObject:n];
  }
  while (nodes.count) {
    SCNNode *n = nodes.lastObject;
    Above a = ((Above *)above->_all)[--above->_count];
    [nodes removeLastObject];
    if (n._apxHiddenNow) continue;
    a.opacity *= n._apxOpacityNow;
    if (a.opacity <= 0.001f) continue;
    a.world = simd_mul(a.world, n._apxLocalNow);
    if (n.filters.count && !_with) {
      Listed *l = more(_list, sizeof *l);
      if (!l) return;
      float far = simd_length(apx_point(view, a.world.columns[3].xyz));
      l->item = (ApxItem){.model = a.world, .transparent = 1, .faces = 3}, l->order = n.renderingOrder, l->far = far, l->number = _list->_count, l->material = -1, l->bounds = ApxNoBox, l->filters = n, l->within = a.within, a.within = n;
      NSMutableArray<CIFilter *> *changes = [NSMutableArray new];
      for (CIFilter *f in n.filters) if ([f isKindOfClass:CIFilter.class] && f.enabled && [f.inputKeys containsObject:kCIInputImageKey]) [changes addObject:[f copy]];
      l->changes = changes, [_keep addObject:n], [_keep addObject:changes];
    }
    for (SCNNode *c in n._apxChildren) {
      Above *b = more(above, sizeof *b);
      if (!b) return;
      *b = a, [nodes addObject:c];
    }
    if (!(n.categoryBitMask & include) || (n.categoryBitMask & exclude)) continue;
    V3 at = apx_point(view, a.world.columns[3].xyz);
    if (_debug & ~(SCNDebugOptions)(SCNDebugOptionShowWireframe | SCNDebugOptionRenderAsWireframe | SCNDebugOptionShowBoundingBoxes))
      ApxSCNOutlines(n, _debug, a.world, self.eye, ^(NSData *points, UIColor *color) {
        uint32_t count = (uint32_t)MIN(points.length / sizeof(V3), 1 << 24), *index = malloc(count * 4);
        V3 *p = NULL;
        if (!index || posix_memalign((void **)&p, 16, count * sizeof *p)) return free(index);
        memcpy(p, points.bytes, count * sizeof *p);
        for (uint32_t i = 0; i < count; i++) index[i] = i;
        [_keep addObject:[NSData dataWithBytesNoCopy:p length:count * sizeof *p freeWhenDone:YES]];
        [self lines:p count:count index:index indices:count model:matrix_identity_float4x4 color:color];
      });
    if (n.rendererDelegate) {  // UNDOCUMENTED: after what is solid, with what lets something through
      Listed *l = _with ? NULL : more(_list, sizeof *l);
      if (l) l->item = (ApxItem){.model = a.world, .transparent = 1}, l->order = n.renderingOrder, l->far = flat ? -at.z : simd_length(at), l->number = _list->_count, l->material = -1, l->asks = n, l->within = a.within, l->bounds = ApxNoBox, [_keep addObject:n];
      continue;
    }
    for (SCNParticleSystem *top in n.particleSystems) for (SCNParticleSystem *p in top._apxAll) {
      Listed *l = more(_list, sizeof *l);
      if (!l) return;
      l->item = (ApxItem){.model = matrix_identity_float4x4, .opacity = a.opacity, .faces = 3, .transparent = 1, .lights = ~0ull};
      l->order = n.renderingOrder, l->bounds = ApxNoBox, l->categories = n.categoryBitMask, l->far = -at.z, l->number = _list->_count, l->material = -2, l->within = a.within;
      [p _apxDraw:&l->item camera:view keep:_keep];
      if (!l->item.indices || !l->item.material) _list->_count--;
    }
    SCNGeometry *g = n.geometry;
    if (!g) continue;
    ApxBox box = [g _apxBox];
    BOOL some = apx_has_box(box), seen = !some || n.skinner || n.morpher || [self bends:g] || g._apxFines || inside(box, simd_mul(whole, a.world));
    if (some && g.levelsOfDetail.count) {
      V3 c = apx_point(view, apx_point(a.world, (box.low + box.high) / 2));
      float grow = cbrtf(fabsf(simd_determinant(a.world))), r = simd_length(box.high - box.low) / 2 * grow;
      g = [n _apxGeometryAt:simd_length(c) pixels:flat ? r * pixels : c.z < 0 ? r * pixels / -c.z : INFINITY];
      if (!g) continue;
    }
    if (!seen && !n.castsShadow) continue;
    ApxSCNMesh *mesh = ApxSCNSeen(n, g);
    if (!mesh->m.count) continue;
    if (g._apxFines) mesh = [g _apxFine:mesh pixels:cbrtf(fabsf(simd_determinant(a.world))) * pixels / (flat ? 1 : MAX(1e-6, simd_length(at))) keep:_keep];
    [_keep addObject:mesh];
    NSArray<SCNMaterial *> *materials = g.materials;
    BOOL mirrored = simd_determinant(a.world) < 0, isFloor = [g isKindOfClass:SCNFloor.class];
    const ApxMesh *m = &mesh->m;
    if (!(_debug & SCNDebugOptionRenderAsWireframe))
      for (int k = 0; k < m->parts; k++) {
        const ApxPart *part = m->part + k;
        if (!part->count) continue;
        SCNMaterial *material = materials.count ? materials[k % materials.count] : nil;
        if (!material) { static SCNMaterial *plain; if (!plain) plain = [SCNMaterial material]; material = plain; }
        int made = [self material:material];
        Listed *l = made < 0 ? NULL : more(_list, sizeof *l);
        if (!l) return;
        const ApxMaterial *filled = (const ApxMaterial *)_materials->_all + made;
        ApxSCNModified *modified = material.program || g.program || _with ? nil : [ApxSCNModified geometry:g material:material time:_time - _first random:_random box:m->box];
        const ApxMesh *own = m;
        if (modified) {
          [_keep addObject:modified];
          if (modified->bends) { ApxSCNMesh *bent = [modified bend:mesh frame:&_shot->f model:a.world]; [_keep addObject:bent], own = &bent->m; }
        }
        int faces = material.doubleSided ? 3 : (material.cullMode == SCNCullModeFront) != mirrored ? 2 : 1;
        l->item = (ApxItem){.position = own->position, .normal = own->normal, .uv = {own->uv[0], own->uv[1]}, .color = own->color, .index = part->index, .vertices = m->count, .indices = part->count, .kind = part->kind, .faces = faces,
                            .point_size = part->size, .point_least = part->least, .point_most = part->most, .model = a.world, .opacity = a.opacity};
        l->item.transparent = a.opacity < 1 || [material _apxLetsThrough:filled];
        if (m->color && !l->item.transparent)
          for (uint32_t i = 0; i < m->count; i++) if (m->color[i].w < 1) { l->item.transparent = 1; break; }
        if (modified) {
          l->item.stages = modified->stages, l->item.quads = modified->quads, l->item.modify = ApxSCNModify, l->item.modifies = (__bridge void *)modified;
          if (modified->transparent) l->item.transparent = 1;
          else if (modified->opaque) l->item.transparent = 0;
        }
        if (material.fillMode == SCNFillModeLines && part->kind == APX_TRIANGLES) {
          uint32_t count, *index = edges(part, &count);
          if (!index) return;
          [_keep addObject:[NSData dataWithBytesNoCopy:index length:count * 4 freeWhenDone:YES]];
          l->item.index = index, l->item.indices = count, l->item.kind = APX_LINES;
        }
        V3 middle = some ? apx_point(view, apx_point(a.world, (m->box.low + m->box.high) / 2)) : at;
        l->material = made, l->order = n.renderingOrder, l->far = flat ? -middle.z : simd_length(middle), l->number = _list->_count, l->casts = n.castsShadow && !(isFloor && !some), l->floor = isFloor;
        l->bounds = some ? own->box : ApxNoBox, l->categories = n.categoryBitMask, l->owner = g, l->node = n, l->within = a.within;
        if (_probes.count) [self probes:&l->item at:apx_point(a.world, some ? (m->box.low + m->box.high) / 2 : (V3){0, 0, 0})];
        if (!seen) l->item.faces |= 128;  // it only casts a shadow
        for (uint32_t i = 0; i < _lights->_count; i++) if (_keptLights[i].categoryBitMask & n.categoryBitMask) l->item.lights |= 1ull << i;
        SCNProgram *program = material.program ?: g.program;
        ApxSCNDraw *draw = nil;  // the list does not keep it
        if (program && seen && !_with) {
          l->item.transparent = !program._apxOpaque, l->item.material = filled;
          draw = ApxSCNProgramDraw(program, material.program ? (id)material : g, n, m, &l->item, &_shot->shader, _owner, _written);
        } else if (_with && seen) l->item.material = filled, draw = _with(m, &l->item, n, material, &_shot->shader);
        l = (Listed *)_list->_all + _list->_count - 1, l->draw = draw;
        if (draw) [_keep addObject:draw];
        _items += seen, _triangles += seen && part->kind == APX_TRIANGLES ? part->count / 3 : 0;
      }
    if (!seen) continue;
    if (_debug & (SCNDebugOptionShowWireframe | SCNDebugOptionRenderAsWireframe))
      for (int k = 0; k < m->parts; k++) {
        uint32_t count = 0, *index = m->part[k].kind == APX_TRIANGLES ? edges(m->part + k, &count) : NULL;
        [self lines:m->position count:m->count index:index indices:count model:a.world color:UIColor.whiteColor];
      }
    if (_debug & SCNDebugOptionShowBoundingBoxes && some) {
      V3 *p = NULL;
      if (posix_memalign((void **)&p, 16, 8 * sizeof *p)) continue;
      [_keep addObject:[NSData dataWithBytesNoCopy:p length:8 * sizeof *p freeWhenDone:YES]];
      for (int i = 0; i < 8; i++) p[i] = (V3){i & 1 ? m->box.high.x : m->box.low.x, i & 2 ? m->box.high.y : m->box.low.y, i & 4 ? m->box.high.z : m->box.low.z};
      static const uint32_t sides[24] = {0, 1, 1, 3, 3, 2, 2, 0, 4, 5, 5, 7, 7, 6, 6, 4, 0, 4, 1, 5, 2, 6, 3, 7};
      uint32_t *index = malloc(sizeof sides);
      if (index) memcpy(index, sides, sizeof sides);
      [self lines:p count:8 index:index indices:24 model:a.world color:UIColor.orangeColor];
    }
  }
}

// The light that the probes around a place saw, the more of each the nearer it is. UNDOCUMENTED: four at most; one of the other kind is mirrored by what is in its box.
- (void)probes:(ApxItem *)item at:(V3)place {
  struct { float far; __unsafe_unretained SCNLight *light; } near[5];
  int count = 0;
  float nearest = INFINITY;
  for (SCNNode *n in _probes) {
    SCNLight *l = n.light;
    M4 at = n._apxWorldNow;
    float far = simd_length_squared(apx_point(at, l.probeOffset) - place);
    if (l.probeType == SCNLightProbeTypeRadiance) {
      V3 p = simd_abs(simd_determinant(at) != 0 ? apx_point(simd_inverse(at), place) - l.probeOffset : (V3){INFINITY, 0, 0}), half = l.probeExtents / 2;
      ApxSCNAround *around = far < nearest && p.x <= half.x && p.y <= half.y && p.z <= half.z ? [ApxSCNAround of:l.probeEnvironment] : nil;
      if (around) around->s.intensity *= simd_reduce_add(l._apxLinear) / 3, [_keep addObject:around], item->mirrored = &around->s, nearest = far;
      continue;
    }
    int i = count < 4 ? count++ : 4;
    for (; i > 0 && near[i - 1].far > far; i--) near[i] = near[i - 1];
    near[i].far = far, near[i].light = l;
  }
  if (!count) return;
  ApxSurroundings *s = NULL;
  if (posix_memalign((void **)&s, 16, sizeof *s)) return;
  memset(s, 0, sizeof *s), s->intensity = 1;
  float all = 0;
  static const float weaker[9] = {1, 2 / 3.f, 2 / 3.f, 2 / 3.f, 0.25f, 0.25f, 0.25f, 0.25f, 0.25f};  // as a matte surface turns light from everywhere into its own
  for (int i = 0; i < count; i++) all += 1 / (near[i].far + 1e-6f);
  for (int i = 0; i < count; i++) {
    V3 color = near[i].light._apxLinear;  // it can be dimmed like other lights
    for (int k = 0; k < 9; k++) s->light[k] += near[i].light->_apxSeen->light[k] * color * (weaker[k] / (near[i].far + 1e-6f) / all);
  }
  [_keep addObject:[NSData dataWithBytesNoCopy:s length:sizeof *s freeWhenDone:YES]];
  item->probes = s, item->probes_replace = 1;
}
- (void)updateProbes:(NSArray<SCNNode *> *)nodes at:(double)time {  // what the app draws itself is not in them, nor the light of other probes
  if (!_scene || _probing || _phase || !nodes.count) return;
  _probing = YES;
  if (!_first) _first = time;
  _time = time;
  [ApxSCNStage apply:^{
    for (SCNNode *n in nodes) {
      SCNLight *l = n.light;
      if (![l.type isEqual:SCNLightTypeProbe]) continue;
      BOOL mirrors = l.probeType == SCNLightProbeTypeRadiance;
      int size = mirrors ? 128 : 16;
      V3 at = apx_point(n._apxWorldNow, l.probeOffset);
      V4 *pixels = NULL;
      if (posix_memalign((void **)&pixels, 16, (size_t)size * size * sizeof *pixels)) break;
      ApxSCNGlow *seen = [ApxSCNGlow new];
      NSMutableArray *six = mirrors ? [NSMutableArray new] : nil;
      BOOL done = YES;
      for (int face = 0; face < 6 && done; face++) {
        __block SCNNode *eye;
        ApxSCNQuietly(^{
          eye = [SCNNode node], eye.camera = [SCNCamera camera], eye.camera.fieldOfView = 90, eye.camera.automaticallyAdjustsZRange = YES;
          eye.simdWorldTransform = [ApxSCNGlow eye:face at:at];
        });
        ApxSCNShot *shot = [self shotFrom:eye size:CGSizeMake(size, size) width:size height:size include:~(NSUInteger)0 exclude:0 under:nil with:nil];
        uint32_t count;
        ApxItem *items = [shot items:&count];
        shot->f.items = items, shot->f.item_count = count, shot->f.samples_x = shot->f.samples_y = 1;
        done = items && apx_raster(&shot->f, NULL, 0, (float *)pixels, NULL);
        free(items), shot->f.items = NULL;
        if (!done) break;
        [seen add:pixels face:face size:size];
        UIImage *i = mirrors ? ApxSCNImage(pixels, size) : nil;
        if (i) [six addObject:i];
      }
      free(pixels);
      if (done) [l _apxSees:seen around:six.count == 6 ? six : nil];
    }
  }];
  _probing = NO;
}
- (void)collectLights:(M4)eye {
  _probes = [NSMutableArray new], _keptProfiles = [NSMutableArray new];
  _lights = [ApxSCNList new], _keptLights = [NSMutableArray new], _lightNodes = [NSMutableArray new], _ambient = (V3){0, 0, 0};
  NSMutableArray<SCNNode *> *left = [NSMutableArray arrayWithObject:_scene.rootNode];
  while (left.count) {
    SCNNode *n = left.lastObject;
    [left removeLastObject];
    if (n._apxHiddenNow) continue;
    [left addObjectsFromArray:n._apxChildren];
    SCNLight *light = n.light;
    if (!light) continue;
    if ([light.type isEqual:SCNLightTypeProbe]) { if (light->_apxSeen && !_probing) [_probes addObject:n]; continue; }
    V3 color = [light _apxLinear];
    if ([light.type isEqual:SCNLightTypeAmbient]) { _ambient += color; continue; }
    if (_lights->_count >= 64) { apx_gap("SceneKit: 64 lights shine at once at most"); continue; }
    ApxLight *l = more(_lights, sizeof *l);
    if (!l) return;
    M4 m = n._apxWorldNow;
    [_keptLights addObject:light], [_lightNodes addObject:n];
    NSString *t = light.type;
    l->type = [t isEqual:SCNLightTypeDirectional] ? APX_DIRECTIONAL : [t isEqual:SCNLightTypeSpot] ? APX_SPOT : [t isEqual:SCNLightTypeArea] ? APX_AREA : APX_OMNI;
    l->color = color, l->position = m.columns[3].xyz, l->direction = apx_unit(-m.columns[2].xyz, (V3){0, 0, -1}), l->right = apx_unit(m.columns[0].xyz, (V3){1, 0, 0}), l->up = apx_unit(m.columns[1].xyz, (V3){0, 1, 0});
    l->start = light.attenuationStartDistance, l->end = light.attenuationEndDistance, l->falloff = light.attenuationFalloffExponent;
    double outer = MIN(179, MAX(0, light.spotOuterAngle)), inner = MIN(outer, MAX(0, light.spotInnerAngle));
    l->inner = cos(inner * M_PI / 360), l->outer = cos(outer * M_PI / 360), l->width = light.areaExtents.x, l->height = light.areaExtents.y;
    if (l->inner <= l->outer) l->inner = l->outer + 1e-5f;
    ApxSCNProfile *profile = [t isEqual:SCNLightTypeIES] ? [ApxSCNProfile of:light.IESProfileURL] : nil;
    if (profile) [_keptProfiles addObject:profile], l->profile = profile->values[0], l->profile_high = ApxProfileHigh, l->profile_round = ApxProfileRound;  // UNDOCUMENTED: what is straight down in the file is where other lights shine
  }
  if (!_lights->_count && _defaultLight) {  // where the camera is
    ApxLight *l = more(_lights, sizeof *l);
    if (!l) return;
    l->type = APX_OMNI, l->color = (V3){1, 1, 1}, l->position = eye.columns[3].xyz, l->direction = (V3){0, 0, -1};
    [_keptLights addObject:[SCNLight light]], [_lightNodes addObject:_scene.rootNode];
  }
}
// What each light that casts shadows sees, as distances.
- (void)shade {
  Listed *all = _list->_all;
  for (uint32_t i = 0; i < _lights->_count; i++) {
    ApxLight *l = (ApxLight *)_lights->_all + i;
    SCNLight *light = _keptLights[i];
    if (!light.castsShadow && !(light.gobo->_apxSet && l->type == APX_SPOT)) continue;
    if (l->type != APX_SPOT && l->type != APX_DIRECTIONAL) continue;
    ApxPlace place = ApxSCNParts(_lightNodes[i]._apxWorldNow);
    M4 view = simd_inverse(ApxSCNCompose(place.position, place.turn, (V3){1, 1, 1}));
    ApxItem *items = NULL;
    uint32_t count = 0;
    if (posix_memalign((void **)&items, 16, (_list->_count + 1) * sizeof *items)) return;
    ApxBox box = ApxNoBox;  // of what casts a shadow, as the light sees it
    for (uint32_t k = 0; k < _list->_count; k++) {
      Listed *o = all + k;
      const ApxMaterial *m = o->item.material;
      if (!o->casts || !(o->item.lights >> i & 1) || o->item.kind != APX_TRIANGLES || (o->item.opacity < 0.5f) || (m && (m->model == APX_SHADOW_ONLY || m->transparency < 0.5f))) continue;
      items[count] = o->item, items[count].faces = 3, items[count].transparent = 0, count++;
      box = apx_join(box, ApxSCNMoved(o->bounds, simd_mul(view, o->item.model)));
    }
    double near = light.zNear, far = light.zFar;
    int size = light.shadowMapSize.width > 0 ? MIN(4096, MAX(16, light.shadowMapSize.width)) : 1024, high = light.shadowMapSize.height > 0 ? MIN(4096, MAX(16, light.shadowMapSize.height)) : size;
    SCNCamera *camera = [SCNCamera camera];
    M4 projection;
    double texel, middle = 1;
    if (l->type == APX_DIRECTIONAL) {
      if (light.automaticallyAdjustsShadowProjection && apx_has_box(box)) {
        V3 center = (box.low + box.high) / 2, half = (box.high - box.low) / 2 * 1.02f + 1e-4f;
        float deep = half.z * 2 + 1e-3f;
        M4 shift = matrix_identity_float4x4;
        shift.columns[3].xyz = -(V3){center.x, center.y, 0};
        view = simd_mul(shift, view);
        near = -box.high.z - 0.01 * deep, far = MAX(-box.low.z + 0.01 * deep, near + 1e-3);
        projection = (M4){{{1 / half.x, 0, 0, 0}, {0, 1 / half.y, 0, 0}, {0, 0, -2 / (float)(far - near), 0}, {0, 0, -(float)((far + near) / (far - near)), 1}}};
        texel = 2 * MAX(half.x / size, half.y / high);
      } else {
        camera.usesOrthographicProjection = YES, camera.orthographicScale = light.orthographicScale, camera.zNear = near, camera.zFar = far;
        projection = [camera _apxProjection:CGSizeMake(size, high)], texel = 2 * light.orthographicScale / high;
      }
    } else {
      if (light.automaticallyAdjustsShadowProjection && apx_has_box(box) && -box.low.z > 0) far = MIN(far, -box.low.z * 1.05), near = MAX(far / 1000, -box.high.z * 0.95);
      camera.fieldOfView = MIN(178, MAX(1, light.spotOuterAngle)), camera.zNear = near, camera.zFar = far;
      projection = [camera _apxProjection:CGSizeMake(size, high)], middle = sqrt(MAX(1e-6, near) * MAX(1e-6, far)), texel = 2 * middle * tan(camera.fieldOfView * M_PI / 360) / high;
    }
    l->to_map = simd_mul(projection, view);
    if (light.gobo->_apxSet && light.gobo.contents && l->type == APX_SPOT) {
      ApxMap *map = NULL;
      if (!posix_memalign((void **)&map, 16, sizeof *map)) *map = [light.gobo _apxMapRaw:NO keep:_keep], l->gobo = map, [_keep addObject:[NSData dataWithBytesNoCopy:map length:sizeof *map freeWhenDone:YES]];
    }
    float *map = light.castsShadow && count ? malloc((size_t)size * high * sizeof *map) : NULL;
    if (map) {
      ApxFrame f = {.width = size, .height = high, .samples_x = 1, .samples_y = 1, .view = view, .projection = projection, .eye = l->position, .perspective = l->type == APX_SPOT, .items = items, .item_count = count};
      if (apx_raster(&f, NULL, 0, NULL, map)) {
        // from what the renderer compares to depths from -1 to 1
        double a = (far + near) / (far - near), b = 2 * far * near / (far - near);
        for (size_t k = 0; k < (size_t)size * high; k++) map[k] = map[k] == -FLT_MAX ? INFINITY : l->type == APX_SPOT ? a - b * map[k] : -map[k];
        l->map = map, l->map_width = size, l->map_height = high, l->casts = 1;
        V4 dark = ApxSCNColor(light.shadowColor);
        l->shadow = dark, l->samples = light.shadowSampleCount ? (int)MIN(32, light.shadowSampleCount) : light.shadowRadius > 0 ? 8 : 1, l->spread = MIN(64, light.shadowRadius);
        l->bias = light.shadowBias * texel * (1 + 0.3 * l->spread) * (l->type == APX_SPOT ? b / (middle * middle) : 2 / (far - near));
        [_keep addObject:[NSData dataWithBytesNoCopy:map length:(size_t)size * high * 4 freeWhenDone:YES]];
      } else free(map);
    }
    free(items);
  }
}
- (ApxItem *)itemsWithout:(BOOL (^)(Listed *))skip count:(uint32_t *)count {
  ApxItem *items = NULL;
  *count = 0;
  if (posix_memalign((void **)&items, 16, (_list->_count + 1) * sizeof *items)) return NULL;
  for (uint32_t i = 0; i < _list->_count; i++) {
    Listed *l = (Listed *)_list->_all + i;
    if (!(l->item.faces & 128) && !l->draw && !l->asks && !l->filters && !skip(l)) items[(*count)++] = l->item;
  }
  return items;
}
// ---- A picture ----
- (ApxSCNShot *)shotFrom:(SCNNode *)eye size:(CGSize)size width:(int)w height:(int)h include:(NSUInteger)include exclude:(NSUInteger)exclude under:(SCNNode *)under with:(ApxSCNDraw *(^)(const ApxMesh *, const ApxItem *, SCNNode *, SCNMaterial *, const ApxShaderFrame *))with {
  SCNCamera *camera = eye.camera;
  M4 view = viewOf(eye), projection = [self projectionOf:eye size:size], place = simd_inverse(view);
  ApxSCNShot *shot = [ApxSCNShot new];
  SCNScene *scene = _scene;
  [self collectLights:place];
  shot->f = (ApxFrame){.width = w, .height = h, .samples_x = 1, .samples_y = 1, .view = view, .projection = projection, .eye = place.columns[3].xyz, .perspective = projection.columns[3].w == 0, .lights = _lights->_all,
                       .light_count = _lights->_count, .ambient = _ambient, .exposure = 1, .white = 1, .saturation = 1, .vignette_power = 1};
  ApxFrame *f = &shot->f;
  if (scene.fogEndDistance > 0) {
    V4 fog = ApxSCNColor(scene.fogColor);
    f->fog_start = scene.fogStartDistance, f->fog_end = scene.fogEndDistance, f->fog_exponent = scene.fogDensityExponent, f->fog = fog.xyz * fog.w;
  }
  ApxSCNFillFrame(&shot->shader, f, _time - _first, _random);
  _shot = shot, _with = with, _written = [NSMutableDictionary new];
  [self collect:view projection:projection size:CGSizeMake(w, h) include:include & (camera ? camera.categoryBitMask : ~(NSUInteger)0) exclude:exclude under:under];
  _shot = nil, _with = nil, _written = nil;
  [_keep addObject:_keptLights], [_keep addObject:_keptProfiles];
  for (uint32_t i = 0; i < _list->_count; i++) {
    Listed *l = (Listed *)_list->_all + i;
    if (l->material >= 0) l->item.material = (ApxMaterial *)_materials->_all + l->material;
    shot->mixed |= l->draw || l->asks || l->filters;
  }
  if (_list->_count) qsort(_list->_all, _list->_count, sizeof(Listed), before);
  [self shade];
  V4 behind = _background ? ApxSCNColor(_background) : (V4){0, 0, 0, 0};
  f->background = simd_make_float4(behind.xyz * behind.w, behind.w);
  SCNMaterialProperty *back = scene.background, *around = scene.lightingEnvironment;
  if (back->_apxSet && back.contents) {
    ApxSCNAround *a = back._apxIsAround ? [ApxSCNAround of:back] : nil;
    if (a) [_keep addObject:a], f->background_sphere = &a->s;
    else {
      shot->map = [back _apxMapRaw:NO keep:_keep];
      if (shot->map.image) f->background_map = &shot->map;
      else f->background = shot->map.color * shot->map.intensity + f->background * (1 - shot->map.color.w);
    }
  }
  if (around->_apxSet && around.contents) {
    ApxSCNAround *a = [ApxSCNAround of:around];
    if (a) [_keep addObject:a], f->surroundings = &a->s;
  }
  if (camera) {
    f->contrast = camera.contrast, f->saturation = camera.saturation, f->vignette = camera.vignettingIntensity, f->vignette_power = MAX(0.01, camera.vignettingPower);
    if (camera.wantsHDR)
      f->bloom = camera.bloomIntensity, f->bloom_threshold = camera.bloomThreshold,
      f->bloom_radius = camera.bloomBlurRadius * h / MAX(1e-3, size.height);
    f->develops = camera.wantsHDR || f->contrast != 0 || f->saturation != 1 || f->vignette != 0;
  }
  [self mirror:shot];
  shot->list = _list, shot->materials = _materials, shot->lights = _lights, shot->keep = _keep;
  _keep = nil, _list = _materials = _lights = nil, _known = nil;
  return shot;
}
- (void)mirror:(ApxSCNShot *)shot {  // a floor that mirrors: the scene from below it, first. What the app's own Metal functions draw is not in it
  const ApxFrame f = shot->f;
  for (uint32_t i = 0; i < _list->_count; i++) {
    Listed *l = (Listed *)_list->_all + i;
    SCNFloor *floor = l->floor ? l->owner : nil;
    if (!floor || !(floor.reflectivity > 0) || (l->item.faces & 128)) continue;
    M4 m = l->item.model;
    V3 up = apx_unit(simd_cross(m.columns[2].xyz, m.columns[0].xyz), (V3){0, 1, 0}), at = m.columns[3].xyz;
    float d = simd_dot(up, at);
    if (simd_dot(up, f.eye) <= d) continue;  // seen from below
    M4 flip = matrix_identity_float4x4;
    for (int c = 0; c < 3; c++) flip.columns[c].xyz -= 2 * up[c] * up;
    flip.columns[3].xyz = 2 * d * up;
    ApxFrame r = f;
    double part = MIN(1, MAX(0.1, floor.reflectionResolutionScaleFactor));
    r.width = MAX(1, f.width * part), r.height = MAX(1, f.height * part);
    r.view = simd_mul(f.view, flip), r.eye = apx_point(flip, f.eye), r.develops = 0, r.bloom = 0, r.background_map = NULL;
    if (!f.background_sphere) r.background = (V4){0, 0, 0, 0};
    uint32_t count;
    NSUInteger mask = floor.reflectionCategoryBitMask;
    ApxItem *items = [self itemsWithout:^BOOL(Listed *o) {
      if (o->floor || !(o->categories & mask)) return YES;
      if (!apx_has_box(o->bounds)) return NO;
      float top = -INFINITY;
      for (int k = 0; k < 8; k++) top = fmaxf(top, simd_dot(up, apx_point(o->item.model, (V3){k & 1 ? o->bounds.high.x : o->bounds.low.x, k & 2 ? o->bounds.high.y : o->bounds.low.y, k & 4 ? o->bounds.high.z : o->bounds.low.z})));
      return top <= d;  // all of it is below
    } count:&count];
    for (uint32_t k = 0; items && k < count; k++) if (items[k].faces != 3) items[k].faces ^= 3;  // left and right are swapped, so are front and back
    r.items = items, r.item_count = count;
    if (items && !posix_memalign((void **)&shot->mirror, 16, (size_t)r.width * r.height * 16) && apx_raster(&r, NULL, 0, shot->mirror, NULL)) {
      shot->f.reflection = shot->mirror, shot->f.reflection_width = r.width, shot->f.reflection_height = r.height;
      l->item.mirror = 1, l->item.reflectivity = floor.reflectivity, l->item.mirror_start = floor.reflectionFalloffStart, l->item.mirror_end = floor.reflectionFalloffEnd;
    }
    free(items);
    break;
  }
}
// What the camera does to the picture besides drawing it.
- (void)effects:(ApxSCNShot *)shot eye:(SCNNode *)eye time:(double)time {
  SCNCamera *camera = eye.camera;
  if (!camera) return;
  ApxFrame *f = &shot->f;
  ApxEffects *e = &shot->effects;
  BOOL some = [camera _apxEffects:e height:f->height time:time keep:shot->keep];
  double dt = _drawn ? MIN(1, MAX(0, time - _drawn)) : 0;
  if (camera.wantsHDR) {
    f->white = camera.whitePoint;
    // UNDOCUMENTED: the mean of what is seen, or the number for it that the app gives, becomes a gray of 0.18; the speeds are parts of the way in a fifth of a second
    if (camera.wantsExposureAdaptation) {
      e->exposure = &_exposure, e->adapting = &_adapting, e->exposure_least = camera.minimumExposure, e->exposure_most = MAX(camera.minimumExposure, camera.maximumExposure), some = YES;
      e->follows_up = camera.exposureAdaptationBrighteningSpeedFactor > 0, e->follows_down = camera.exposureAdaptationDarkeningSpeedFactor > 0;
      e->brightens = 1 - exp(-dt * 5 * MAX(0, camera.exposureAdaptationBrighteningSpeedFactor)), e->darkens = 1 - exp(-dt * 5 * MAX(0, camera.exposureAdaptationDarkeningSpeedFactor));
      f->exposure = exp2(camera.exposureOffset);
    } else f->exposure = exp2(camera.exposureOffset + MIN(camera.maximumExposure, MAX(camera.minimumExposure, log2(0.18 / MAX(1e-6, camera.averageGray)))));
  }
  if (!e->exposure) _adapting = 0, _exposure = NAN;
  if (camera.motionBlurIntensity > 0) some |= [self motion:shot by:MIN(1, camera.motionBlurIntensity) after:dt];
  else _places = nil;
  _drawn = time;
  if (some) f->effects = e, f->develops |= e->balances || e->grading || e->grain > 0;
  ApxOcclusion o;
  if (![camera _apxOcclusion:&o]) return;
  ApxFrame g = *f;
  double part = MIN(1, 640. / MAX(f->width, f->height));
  uint32_t count;
  ApxItem *items = [shot items:&count];
  g.width = MAX(1, f->width * part), g.height = MAX(1, f->height * part), g.samples_x = g.samples_y = 1, g.items = items, g.item_count = 0;
  for (uint32_t i = 0; items && i < count; i++) if (!items[i].transparent) items[g.item_count++] = items[i];
  float *depth = malloc((size_t)g.width * g.height * 4), *open = malloc((size_t)g.width * g.height * 4);
  if (items && depth && open && apx_raster(&g, NULL, 0, NULL, depth) && apx_occlude(&g, depth, &o, open)) shot->occlusion = open, open = NULL, f->occlusion = shot->occlusion, f->occlusion_width = g.width, f->occlusion_height = g.height;
  free(items), free(depth), free(open);
}
// What the picture has of itself in the physically based materials: it is drawn once before, smaller. UNDOCUMENTED: other materials mirror only what they are
// told to; bumps of a normal map are left out.
- (void)mirrors:(ApxSCNShot *)shot {
  SCNScene *scene = _scene;
  ApxFrame *f = &shot->f, g = *f;
  double part = MIN(1, 640. / MAX(f->width, f->height));
  g.width = MAX(1, f->width * part), g.height = MAX(1, f->height * part), g.samples_x = g.samples_y = 1, g.effects = NULL, g.develops = 0, g.bloom = 0;
  size_t size = (size_t)g.width * g.height;
  NSMutableArray *keep = [NSMutableArray new];
  uint32_t count, solid = 0;
  ApxItem *items = [shot items:&count], *shape = NULL;
  ApxMaterial *plain = NULL;
  V4 *picture = NULL, *normals = NULL, *out = NULL;
  float *depth = malloc(size * 4);
  BOOL ready = items && depth && !posix_memalign((void **)&shape, 16, (count + 1) * sizeof *shape) && !posix_memalign((void **)&plain, 16, sizeof *plain) &&
               !posix_memalign((void **)&picture, 16, size * 16) && !posix_memalign((void **)&normals, 16, size * 16) && !posix_memalign((void **)&out, 16, size * 16), some = NO;
  if (ready) [[SCNMaterial material] _apxFill:plain keep:keep], plain->model = APX_CONSTANT, plain->diffuse = (ApxMap){.color = {1, 1, 1, 1}, .intensity = 1};
  for (uint32_t i = 0; ready && i < count; i++) {
    if (items[i].transparent) continue;
    ApxItem *o = shape + solid++;
    *o = items[i];
    const ApxMaterial *m = o->material;
    const ApxMap *r = &m->roughness;
    float rough = r->color.x;
    if (r->image) rough = r->image->level[r->image->levels - 1][0] / 255.f * r->intensity;  // of all of it
    BOOL mirrors = m->model == APX_PHYSICAL && o->kind == APX_TRIANGLES && rough < 0.7f;
    V4 *color = NULL;
    if (posix_memalign((void **)&color, 16, (o->vertices + 1) * sizeof *color)) { ready = NO; break; }
    [keep addObject:[NSData dataWithBytesNoCopy:color length:(o->vertices + 1) * sizeof *color freeWhenDone:YES]];
    M3 a = {{o->model.columns[0].xyz, o->model.columns[1].xyz, o->model.columns[2].xyz}}, turn = simd_determinant(a) != 0 ? simd_transpose(simd_inverse(a)) : a;
    for (uint32_t k = 0; k < o->vertices; k++) {
      V3 n = o->normal ? apx_unit(simd_mul(turn, o->normal[k]), (V3){0, 0, 0}) : (V3){0, 0, 0};
      color[k] = simd_make_float4(mirrors ? n * (1 + MIN(1, MAX(0, rough))) : (V3){0, 0, 9}, 1);
    }
    some |= mirrors;
    o->color = color, o->material = plain, o->normal = NULL, o->uv[0] = o->uv[1] = NULL, o->opacity = 1, o->mirror = 0, o->lights = 0, o->probes = o->mirrored = NULL, o->stages = 0;
  }
  if (ready && some) {
    ApxTrace how = {.furthest = MAX(0, scene.screenSpaceReflectionMaximumDistance), .stride = MAX(1, scene.screenSpaceReflectionStride), .samples = (int)MIN(1024, MAX(0, scene.screenSpaceReflectionSampleCount))};
    ApxFrame n = {.width = g.width, .height = g.height, .samples_x = 1, .samples_y = 1, .view = f->view, .projection = f->projection, .eye = f->eye, .perspective = f->perspective, .items = shape, .item_count = solid, .exposure = 1};
    g.items = items, g.item_count = count;
    if (apx_raster(&g, NULL, 0, (float *)picture, NULL) && apx_raster(&n, NULL, 0, (float *)normals, NULL) && apx_raster(&n, NULL, 0, NULL, depth) && apx_trace(&n, depth, picture, normals, &how, out))
      shot->screen = out, out = NULL, f->screen = shot->screen, f->screen_width = g.width, f->screen_height = g.height;
  }
  free(items), free(shape), free(plain), free(picture), free(normals), free(out), free(depth);
}
// How far everything moved since the last picture, drawn like a picture whose colors are distances.
- (BOOL)motion:(ApxSCNShot *)shot by:(double)amount after:(double)dt {
  ApxFrame *f = &shot->f;
  M4 now = simd_mul(f->projection, f->view), was = _seenBefore;
  NSMapTable *places = [NSMapTable weakToStrongObjectsMapTable], *old = dt > 0 && dt < 0.5 ? _places : nil;
  ApxItem *items = NULL;
  ApxMaterial *plain = NULL;
  NSMutableArray *keep = [NSMutableArray new];
  uint32_t count = 0;
  BOOL moves = NO, camera = old && !simd_almost_equal_elements(now, was, 1e-6f);
  if (posix_memalign((void **)&items, 16, (shot->list->_count + 1) * sizeof *items) || posix_memalign((void **)&plain, 16, sizeof *plain)) return free(items), NO;
  [[SCNMaterial material] _apxFill:plain keep:keep];
  plain->model = APX_CONSTANT, plain->diffuse = (ApxMap){.color = {1, 1, 1, 1}, .intensity = 1};
  V2 half = {f->width / 2.f * amount, -f->height / 2.f * amount};
  for (uint32_t i = 0; i < shot->list->_count; i++) {
    Listed *l = (Listed *)shot->list->_all + i;
    if (!l->node || l->draw || l->asks || l->filters) continue;
    [places setObject:[NSData dataWithBytes:&l->item.model length:sizeof(M4)] forKey:l->node];
    NSData *d = [old objectForKey:l->node];
    if (!old || (l->item.faces & 128) || l->item.kind != APX_TRIANGLES) continue;
    M4 before = l->item.model;
    if (d) memcpy(&before, d.bytes, sizeof before);
    BOOL still = !camera && simd_almost_equal_elements(before, l->item.model, 1e-6f);
    M4 from = simd_mul(was, before), to = simd_mul(now, l->item.model);
    V4 *color = NULL;
    if (posix_memalign((void **)&color, 16, (l->item.vertices + 1) * sizeof *color)) break;
    [keep addObject:[NSData dataWithBytesNoCopy:color length:(l->item.vertices + 1) * sizeof *color freeWhenDone:YES]];
    for (uint32_t k = 0; k < l->item.vertices; k++) {
      V4 p = simd_make_float4(l->item.position[k], 1), a = simd_mul(from, p), b = simd_mul(to, p);
      V2 by = still || !(a.w > 0) || !(b.w > 0) ? (V2){0, 0} : (b.xy / b.w - a.xy / a.w) * half;
      color[k] = (V4){by.x, by.y, 0, 1};
    }
    moves |= !still;
    items[count] = l->item;
    ApxItem *o = items + count++;
    o->color = color, o->material = plain, o->normal = NULL, o->uv[0] = o->uv[1] = NULL, o->opacity = 1, o->transparent = 0, o->mirror = 0, o->lights = 0, o->probes = o->mirrored = NULL, o->stages = 0;
  }
  _places = places, _seenBefore = now;
  if (moves || camera) {
    ApxFrame g = {.width = MAX(1, f->width / 3), .height = MAX(1, f->height / 3), .samples_x = 1, .samples_y = 1, .view = f->view, .projection = f->projection, .eye = f->eye, .perspective = f->perspective, .items = items, .item_count = count, .exposure = 1};
    size_t size = (size_t)g.width * g.height;
    V4 *drawn = NULL;
    V2 *motion = malloc(size * sizeof *motion);
    if (motion && !posix_memalign((void **)&drawn, 16, size * sizeof *drawn) && apx_raster(&g, NULL, 0, (float *)drawn, NULL)) {
      M4 a = _viewBefore, b = f->view;  // the background is so far away that only turns of the camera move it
      a.columns[3] = b.columns[3] = (V4){0, 0, 0, 1};
      M4 back = simd_mul(simd_mul(simd_mul(was, simd_inverse(_viewBefore)), a), simd_inverse(simd_mul(f->projection, b)));
      for (int y = 0; y < g.height; y++)
        for (int x = 0; x < g.width; x++) {
          V4 c = drawn[(size_t)y * g.width + x];
          V2 at = {2 * (x + 0.5f) / g.width - 1, 1 - 2 * (y + 0.5f) / g.height}, by = c.xy;
          if (c.w < 0.5f && f->perspective) {
            V4 p = simd_mul(back, (V4){at.x, at.y, 1, 1});
            by = p.w > 0 ? (at - p.xy / p.w) * half : (V2){0, 0};
          }
          motion[(size_t)y * g.width + x] = by;
        }
      shot->motion = motion, shot->effects.motion = motion, shot->effects.motion_width = g.width, shot->effects.motion_height = g.height, motion = NULL;
    }
    free(motion), free(drawn);
  }
  _viewBefore = f->view;
  free(items), free(plain);
  return shot->motion != NULL;
}
// The samples of a picture that is drawn in parts: as many as were asked for, unless that takes too much memory.
- (ApxSCNMetal *)samples {
  int sx = _shape[2], sy = _shape[3];
  while (sx * sy > 1 && (double)_shape[0] * _shape[1] * sx * sy * 20 > 200e6) if (sx >= sy) sx /= 2; else sy /= 2;
  id<MTLCommandQueue> queue = _owner.commandQueue;
  ApxSCNMetal *m = [ApxSCNMetal of:queue width:_shape[0] * sx height:_shape[1] * sy];
  if (m) m->samples_x = sx, m->samples_y = sy, m->projection = [self projectionOf:self.eye size:_size];
  return m;
}
- (ApxSCNMetal *)metal {
  if (!_phase) return nil;
  if (!_metal && (_metal = [self samples]) && _phase == 3) [_done into:_metal owner:self];  // drawn once more, now to go on with it
  return _metal;
}
- (void)using:(ApxSCNMetal *)target do:(void (^)(void))block {
  ApxSCNMetal *own = _metal;
  _metal = target;
  block();
  [target close], _metal = own;
}
- (id<MTLRenderCommandEncoder>)encoder { return [NSThread.currentThread isEqual:_thread] ? [[self metal] encoder] : nil; }
- (MTLRenderPassDescriptor *)pass { return [NSThread.currentThread isEqual:_thread] ? [[self metal] pass] : nil; }
- (BOOL)draw:(CGSize)size scale:(double)scale samples:(int)samples into:(uint8_t *)bgra row:(size_t)row at:(double)time {
  if (!_passage) return [self drawNow:size scale:scale samples:samples into:bgra row:row at:time];
  int w = lround(size.width * scale), h = lround(size.height * scale);
  ApxSKPassage *passage = _passage;
  CGImageRef old = [_leaving picture:size scale:scale samples:samples at:time];
  BOOL done = [self drawNow:size scale:scale samples:samples into:bgra row:row at:time];
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(bgra, w, h, 8, row, rgb, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(rgb);
  CGImageRef new = done && c ? CGBitmapContextCreateImage(c) : NULL;
  if (new) {
    CGContextClearRect(c, CGRectMake(0, 0, w, h)), CGContextScaleCTM(c, scale, scale);
    [passage _apxDraw:c from:old to:new at:isnan(_since) ? 0 : MIN(1, MAX(0, (time - _since) / passage._apxSeconds)) size:size];
  }
  CGImageRelease(old), CGImageRelease(new), CGContextRelease(c);
  return done;
}
- (BOOL)drawNow:(CGSize)size scale:(double)scale samples:(int)samples into:(uint8_t *)bgra row:(size_t)row at:(double)time {
  int w = lround(size.width * scale), h = lround(size.height * scale);
  if (!_scene || w < 1 || h < 1 || _phase) return NO;
  if (!_first) _first = time;
  _time = time, _size = size, _random = ApxSCNRandom(), _thread = NSThread.currentThread;
  _shape[0] = w, _shape[1] = h, _shape[2] = samples >= 8 ? 4 : samples >= 2 ? 2 : 1, _shape[3] = samples >= 16 ? 4 : samples >= 4 ? 2 : 1;
  NSMutableArray<SCNNode *> *watch = [NSMutableArray new];  // probes that see every picture anew
  [_scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n, BOOL *stop) { if (n.light.probeUpdateType == SCNLightProbeUpdateTypeRealtime && [n.light.type isEqual:SCNLightTypeProbe]) [watch addObject:n]; }];
  ApxSCNQuietly(^{ [self updateProbes:watch at:time]; });
  id<SCNSceneRendererDelegate> d = _delegate;
  id<SCNSceneRenderer> me = _owner;
  _phase = 1, ApxSCNVideoRuns = NO;
  if ([d respondsToSelector:@selector(renderer:willRenderScene:atTime:)]) [d renderer:me willRenderScene:_scene atTime:time];
  [_metal close];
  if (_metal && !_metal->used) _metal = nil;
  _phase = 2;
  __block ApxSCNShot *shot = nil;
  NSMutableArray<SCNTechnique *> *techniques = [NSMutableArray new];
  SCNNode *eye = self.eye;
  [ApxSCNStage apply:^{
    shot = [self shotFrom:eye size:size width:w height:h include:~(NSUInteger)0 exclude:0 under:nil with:nil];
    [self effects:shot eye:eye time:time];
    if (_scene.wantsScreenSpaceReflection) [self mirrors:shot];
    // UNDOCUMENTED: that of the camera comes first
    if (eye.camera.technique) [techniques addObject:eye.camera.technique];
    id<SCNTechniqueSupport> own = (id<SCNTechniqueSupport>)me;
    if (own.technique) [techniques addObject:own.technique];
  }];
  shot->f.samples_x = _shape[2], shot->f.samples_y = _shape[3], _live = ApxSCNVideoRuns, _smeared = shot->motion != NULL;
  BOOL done;
  if (_metal || shot->mixed || techniques.count) {
    if (!_metal) _metal = [self samples];
    done = _metal && [shot into:_metal owner:self];
    for (SCNTechnique *t in techniques) if (done) _metal = [t _apxRun:_metal shot:shot render:self eye:eye scale:scale] ?: _metal;
  } else {
    uint32_t count;
    ApxItem *items = [shot items:&count];
    shot->f.items = items, shot->f.item_count = count;
    done = items && apx_raster(&shot->f, bgra, row, NULL, NULL);
    free(items), shot->f.items = NULL;
  }
  _done = shot, _phase = 3;
  if ([d respondsToSelector:@selector(renderer:didRenderScene:atTime:)]) [d renderer:me didRenderScene:_scene atTime:time];
  [_metal close];
  if (_metal && done) done = [shot develop:_metal into:bgra row:row];
  _phase = 0, _metal = nil, _done = nil, _thread = nil;
  if (done && _overlay) {  // the 2D scene in front
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(bgra, w, h, 8, row, rgb, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(rgb);
    SEL draw = NSSelectorFromString(@"_apxDraw:over:");
    if (c && [(id)_overlay respondsToSelector:draw]) CGContextScaleCTM(c, scale, scale), ((void (*)(id, SEL, CGContextRef, CGSize))objc_msgSend)(_overlay, draw, c, size);
    CGContextRelease(c);
  }
  return done;
}
- (CGImageRef)picture:(CGSize)size scale:(double)scale samples:(int)samples at:(double)time {
  int w = lround(size.width * scale), h = lround(size.height * scale);
  if (w < 1 || h < 1 || w > 8192 || h > 8192) return NULL;
  size_t row = (size_t)w * 4;
  NSMutableData *d = [NSMutableData dataWithLength:row * h];
  @synchronized(self) {
    if (![self draw:size scale:scale samples:samples into:d.mutableBytes row:row at:time] && _background) {  // no scene
      V4 c = ApxSCNColor(_background);
      uint8_t p[4] = {apx_srgb(c.z) * c.w * 255 + 0.5f, apx_srgb(c.y) * c.w * 255 + 0.5f, apx_srgb(c.x) * c.w * 255 + 0.5f, c.w * 255 + 0.5f};
      memset_pattern4(d.mutableBytes, p, d.length);
    }
  }
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)d);
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGImageRef image = CGImageCreate(w, h, 8, 32, row, rgb, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, from, NULL, true, kCGRenderingIntentDefault);
  CGColorSpaceRelease(rgb), CGDataProviderRelease(from);
  return image;
}
@end

@implementation ApxSCNShot
- (void)dealloc { free(mirror), free(motion), free(occlusion), free(screen); }
- (ApxItem *)items:(uint32_t *)count {
  ApxItem *items = NULL;
  *count = 0;
  if (posix_memalign((void **)&items, 16, (list->_count + 1) * sizeof *items)) return NULL;
  for (uint32_t i = 0; i < list->_count; i++) {
    Listed *l = (Listed *)list->_all + i;
    if (!(l->item.faces & 128) && !l->draw && !l->asks && !l->filters) items[(*count)++] = l->item;
  }
  return items;
}
// All of it, in its order: some by Raster.c, some by Metal.
- (BOOL)into:(ApxSCNMetal *)m owner:(ApxSCNRender *)owner { return [self into:m owner:owner onTop:NO]; }
- (BOOL)into:(ApxSCNMetal *)m owner:(ApxSCNRender *)owner onTop:(BOOL)onTop { return [self into:m owner:owner onTop:onTop within:nil]; }
- (BOOL)into:(ApxSCNMetal *)m owner:(ApxSCNRender *)owner onTop:(BOOL)onTop within:(SCNNode *)within {
  [m close];
  size_t samples = (size_t)m->width * m->height;
  V4 *before = NULL;
  float *deep = NULL;
  ApxFrame g = f;
  g.width = m->width / m->samples_x, g.height = m->height / m->samples_y, g.samples_x = m->samples_x, g.samples_y = m->samples_y, g.samples = m->color, g.depths = m->depth, g.goes_on = onTop;
  if (m->used && !onTop) {  // the delegate drew before the scene: that goes over the background
    if (posix_memalign((void **)&before, 16, samples * 16) || !(deep = malloc(samples * 4))) return free(before), NO;
    memcpy(before, m->color, samples * 16), memcpy(deep, m->depth, samples * 4);
    BOOL done = apx_raster(&g, NULL, 0, NULL, NULL);
    for (size_t i = 0; i < samples; i++) m->color[i] = before[i] + m->color[i] * (1 - before[i].w), m->depth[i] = deep[i];
    free(before), free(deep);
    if (!done) return NO;
    g.goes_on = 1;
  }
  m->projection = f.projection;
  ApxItem *items = NULL;
  if (posix_memalign((void **)&items, 16, (list->_count + 1) * sizeof *items)) return NO;
  uint32_t count = 0;
  BOOL done = YES;
  for (uint32_t i = 0; i <= list->_count && done; i++) {
    Listed *l = i < list->_count ? (Listed *)list->_all + i : NULL;
    if (l && ((l->item.faces & 128) || l->within != within)) continue;
    if (l && !l->draw && !l->asks && !l->filters) { items[count++] = l->item; continue; }
    if (count || !g.goes_on) {
      [m close];
      g.items = items, g.item_count = count;
      done = apx_raster(&g, NULL, 0, NULL, NULL), g.goes_on = 1, count = 0;
    }
    if (!l || !done) continue;
    if (l->filters) done = [self filter:l->filters with:l->changes into:m owner:owner];
    else if (l->draw) [l->draw drawIn:m.encoder];
    else [owner using:m do:^{ [self ask:l->asks owner:owner]; }];
  }
  [m close];
  free(items);
  return done;
}
// What is within a node goes into a picture of its own, over nothing but behind what is before it; the filters change that, and it goes over the other one.
// UNDOCUMENTED: the filters get linear colors, and their places and distances are in pixels from the lower left corner of the picture.
- (BOOL)filter:(SCNNode *)n with:(NSArray<CIFilter *> *)changes into:(ApxSCNMetal *)m owner:(ApxSCNRender *)owner {
  [m close];
  ApxSCNMetal *own = [ApxSCNMetal of:owner->_owner.commandQueue width:m->width height:m->height];
  if (!own) return NO;
  int sx = m->samples_x, sy = m->samples_y, w = m->width / sx, h = m->height / sy;
  own->samples_x = sx, own->samples_y = sy;
  memcpy(own->depth, m->depth, (size_t)m->width * m->height * 4);
  if (![self into:own owner:owner onTop:YES within:n]) return NO;
  NSMutableData *d = [NSMutableData dataWithLength:(size_t)w * h * sizeof(V4)];
  V4 *p = d.mutableBytes;
  if (!p) return NO;
  for (int y = 0; y < m->height; y++)
    for (int x = 0; x < m->width; x++) p[(size_t)(y / sy) * w + x / sx] += own->color[(size_t)y * m->width + x] / (sx * sy);
  // What only adds light covers nothing. A picture without alpha has no color to a filter, so it gets as good as none.
  for (size_t i = 0; i < (size_t)w * h; i++) if (p[i].w <= 0 && simd_reduce_max(p[i].xyz) > 0) p[i].w = 1e-6f;
  CGColorSpaceRef linear = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB) ?: CGColorSpaceCreateDeviceRGB();
  CIImage *image = [CIImage imageWithBitmapData:d bytesPerRow:w * sizeof(V4) size:CGSizeMake(w, h) format:kCIFormatRGBAf colorSpace:linear];
  @try {
    for (CIFilter *one in changes) {
      CIFilter *c = [one copy];  // it may be drawn more than once
      [c setValue:image forKey:kCIInputImageKey];
      if (c.outputImage) image = c.outputImage;
    }
    static CIContext *context;
    @synchronized(ApxSCNShot.class) { if (!context) context = [CIContext contextWithOptions:nil]; }
    NSMutableData *out = [NSMutableData dataWithLength:d.length];
    [context render:image toBitmap:out.mutableBytes rowBytes:w * (ptrdiff_t)sizeof(V4) bounds:CGRectMake(0, 0, w, h) format:kCIFormatRGBAf colorSpace:linear];
    d = out, p = out.mutableBytes;
  } @catch (NSException *e) { NSLog(@"SceneKit: the filters of a node were left out: %@", e.reason); }
  CGColorSpaceRelease(linear);
  for (int y = 0; y < m->height; y++)
    for (int x = 0; x < m->width; x++) {
      size_t i = (size_t)y * m->width + x;
      V4 c = p[(size_t)(y / sy) * w + x / sx];
      if (c.w > 0) c.w = MIN(1, c.w), m->color[i] = c + m->color[i] * (1 - c.w);
      m->depth[i] = own->depth[i];
    }
  return YES;
}
- (void)drawIn:(id<MTLRenderCommandEncoder>)e {
  for (uint32_t i = 0; i < list->_count; i++) {
    Listed *l = (Listed *)list->_all + i;
    if (l->draw && !(l->item.faces & 128)) [l->draw drawIn:e];
  }
}
- (void)ask:(SCNNode *)n owner:(ApxSCNRender *)owner {
  id<SCNNodeRendererDelegate> d = n.rendererDelegate;
  if (![d respondsToSelector:@selector(renderNode:renderer:arguments:)]) return;
  ApxShaderNode s;
  ApxSCNFillNode(&s, &shader, n._apxWorldNow, ApxNoBox);
  NSValue *(^of)(M4) = ^NSValue *(M4 m) { return [NSValue valueWithSCNMatrix4:M4To(m)]; };
  [d renderNode:n renderer:(SCNRenderer *)owner->_owner arguments:@{SCNModelTransform : of(s.modelTransform), SCNViewTransform : of(shader.viewTransform), SCNProjectionTransform : of(shader.projectionTransform),
    SCNNormalTransform : of(s.normalTransform), SCNModelViewTransform : of(s.modelViewTransform), SCNModelViewProjectionTransform : of(s.modelViewProjectionTransform)}];
}
- (BOOL)develop:(ApxSCNMetal *)m into:(uint8_t *)bgra row:(size_t)row {
  ApxFrame g = f;
  g.samples_x = m->samples_x, g.samples_y = m->samples_y, g.samples = m->color, g.depths = m->depth, g.goes_on = 1, g.items = NULL, g.item_count = 0;
  return apx_raster(&g, bgra, row, NULL, NULL);
}
- (ApxSCNMetal *)joined:(ApxSCNMetal *)m queue:(id<MTLCommandQueue>)queue {  // one sample for each pixel: the mean color and the nearest distance
  if (m->samples_x * m->samples_y == 1) return m;
  ApxSCNMetal *to = [ApxSCNMetal of:queue width:f.width height:f.height];
  if (!to) return nil;
  ApxFrame g = f;
  g.samples_x = m->samples_x, g.samples_y = m->samples_y, g.samples = m->color, g.depths = m->depth, g.goes_on = 1, g.items = NULL, g.item_count = 0;
  if (!apx_raster(&g, NULL, 0, (float *)to->color, NULL)) return nil;
  for (int y = 0; y < m->height; y++)
    for (int x = 0; x < m->width; x++) {
      float *d = to->depth + (size_t)(y / m->samples_y) * f.width + x / m->samples_x;
      *d = fmaxf(*d, m->depth[(size_t)y * m->width + x]);
    }
  to->samples_x = to->samples_y = 1, to->projection = m->projection;
  return to;
}
@end
