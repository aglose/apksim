// Particles: many small pictures that are born, fly and die.
#import "SceneKit_Private.h"

typedef struct {
  V3 position, velocity, axis, from;  // from: where it was in the step before
  V4 color;                           // sRGB, not multiplied by its alpha
  float opacity, angle, spin, size, life, span, frame, rate, mass, charge, bounce, friction, intensity, at[2];
  BOOL hit;
} Particle;
static const int kMost = 20000;  // particles of a system

@interface ApxSCNHandler : NSObject {
 @public
  NSArray<SCNParticleProperty> *_properties;
  id _block;
  NSInteger _when;
}
@end
@implementation ApxSCNHandler
@end

@implementation SCNParticlePropertyController
- (instancetype)init {
  if ((self = [super init])) _inputScale = 1;
  return self;
}
+ (instancetype)controllerWithAnimation:(CAAnimation *)a { SCNParticlePropertyController *c = [self new]; c->_animation = a; return c; }
APX_VALUE(@"animation", @"inputMode", @"inputBias", @"inputScale", @"inputOrigin", @"inputProperty")
@end

@implementation SCNParticleSystem {
  Particle *_all;
  int _count, _room;
  double _clock, _owed, _emits, _idles, _rate;  // of the period that runs: since its start, what is to be born, its lengths
  BOOL _begun, _finished, _passive;             // passive: others say when a particle is born
  __weak SCNNode *_home;
  M4 _place;
  NSMutableArray<ApxSCNHandler *> *_handlers, *_modifiers;
  NSMapTable<SCNParticleSystem *, SCNParticleSystem *> *_spawned;
  NSMutableData *_triangles;  // how large each of the emitter is, added up
  ApxSCNMesh *_measured;
}
APX_ANIMATABLE
+ (instancetype)particleSystem { return [self new]; }
+ (instancetype)particleSystemNamed:(NSString *)name inDirectory:(NSString *)directory {
  apx_gap("SceneKit: particle system files (.scnp) are not read");
  return nil;
}
- (instancetype)init {
  if ((self = [super init])) {
    _emissionDuration = _birthRate = _particleLifeSpan = _particleSize = _particleMass = _particleFriction = _speedFactor = _fresnelExponent = _particleIntensity = 1, _loops = YES, _particleBounce = 0.7;
    _emittingDirection = (SCNVector3){0, 0, 1}, _particleColor = UIColor.whiteColor, _imageSequenceRowCount = _imageSequenceColumnCount = 1, _orientationDirection = (SCNVector3){0, 0, 1};
  }
  return self;
}
- (void)dealloc { free(_all); }
#define LIVE(name, set) - (void)set:(CGFloat)v { ApxSCNWillChange(self, @#name), _##name = v; }
LIVE(birthRate, setBirthRate) LIVE(emissionDuration, setEmissionDuration) LIVE(idleDuration, setIdleDuration) LIVE(spreadingAngle, setSpreadingAngle) LIVE(particleAngle, setParticleAngle)
LIVE(particleVelocity, setParticleVelocity) LIVE(particleAngularVelocity, setParticleAngularVelocity) LIVE(particleLifeSpan, setParticleLifeSpan) LIVE(particleSize, setParticleSize)
LIVE(dampingFactor, setDampingFactor) LIVE(particleMass, setParticleMass) LIVE(particleCharge, setParticleCharge) LIVE(particleBounce, setParticleBounce) LIVE(particleFriction, setParticleFriction)
LIVE(speedFactor, setSpeedFactor) LIVE(particleIntensity, setParticleIntensity) LIVE(stretchFactor, setStretchFactor)
APX_ANIMATED(UIColor *, particleColor, setParticleColor) APX_ANIMATED(SCNVector3, acceleration, setAcceleration) APX_ANIMATED(SCNVector3, emittingDirection, setEmittingDirection)
- (void)setBlackPassEnabled:(BOOL)on { _blackPassEnabled = on; if (on) apx_gap("SceneKit: particles have no black pass"); }

// ---- Birth ----
static float around(double middle, double variation) { return middle + (ApxSCNRandom() - 0.5) * variation; }
static V3 anywhere(void) {  // a direction
  float z = 2 * ApxSCNRandom() - 1, a = 2 * M_PI * ApxSCNRandom(), r = sqrtf(fmaxf(0, 1 - z * z));
  return (V3){r * cosf(a), r * sinf(a), z};
}
- (void)_apxEmitterAt:(V3 *)at normal:(V3 *)normal {
  *at = (V3){0, 0, 0}, *normal = apx_unit(V3From(_emittingDirection), (V3){0, 0, 1});
  ApxSCNMesh *mesh = _emitterShape._apxMade;
  const ApxMesh *m = mesh ? &mesh->m : NULL;
  if (!m || !m->count) return;
  if (_birthLocation == SCNParticleBirthLocationVertex) {
    uint32_t i = MIN(m->count - 1, (uint32_t)(ApxSCNRandom() * m->count));
    *at = m->position[i];
    if (m->normal) *normal = m->normal[i];
    return;
  }
  if (_measured != mesh) {  // place by the size of the triangles
    _measured = mesh, _triangles = [NSMutableData new];
    float sum = 0;
    for (int k = 0; k < m->parts; k++)
      for (uint32_t i = 0; m->part[k].kind == APX_TRIANGLES && i + 2 < m->part[k].count; i += 3) {
        const uint32_t *c = m->part[k].index + i;
        if (c[0] < m->count && c[1] < m->count && c[2] < m->count) sum += simd_length(simd_cross(m->position[c[1]] - m->position[c[0]], m->position[c[2]] - m->position[c[0]]));
        [_triangles appendBytes:&sum length:4];
      }
  }
  const float *sums = _triangles.bytes;
  size_t n = _triangles.length / 4, low = 0, high = n;
  if (!n || !(sums[n - 1] > 0)) return;
  float want = ApxSCNRandom() * sums[n - 1];
  while (low + 1 < high) { size_t mid = (low + high) / 2; if (sums[mid - 1] <= want) low = mid; else high = mid; }
  for (int k = 0; k < m->parts; k++) {
    if (m->part[k].kind != APX_TRIANGLES) continue;
    size_t here = m->part[k].count / 3;
    if (low >= here) { low -= here; continue; }
    const uint32_t *c = m->part[k].index + 3 * low;
    if (c[0] >= m->count || c[1] >= m->count || c[2] >= m->count) return;
    float u = sqrtf(ApxSCNRandom()), v = ApxSCNRandom(), w[3] = {1 - u, u * (1 - v), u * v};
    V3 p = m->position[c[0]] * w[0] + m->position[c[1]] * w[1] + m->position[c[2]] * w[2];
    *normal = apx_unit(m->normal ? m->normal[c[0]] * w[0] + m->normal[c[1]] * w[1] + m->normal[c[2]] * w[2] : simd_cross(m->position[c[1]] - m->position[c[0]], m->position[c[2]] - m->position[c[0]]), *normal);
    if (_birthLocation == SCNParticleBirthLocationVolume) {  // UNDOCUMENTED: between the middle and the surface, which is all of it for shapes without hollows
      V3 center = (m->box.low + m->box.high) / 2;
      p = center + (p - center) * cbrtf(ApxSCNRandom());
    }
    *at = p;
    return;
  }
}
- (Particle *)_apxBirthAt:(M4)place {
  if (_count >= kMost) { apx_gap("SceneKit: a particle system has 20000 particles at most"); return NULL; }
  if (_count == _room) {
    int room = MAX(64, 2 * _room);
    Particle *new = NULL;
    if (posix_memalign((void **)&new, 16, room * sizeof *new)) return NULL;
    if (_all) memcpy(new, _all, _count * sizeof *new);
    free(_all), _all = new, _room = room;
  }
  Particle *p = _all + _count++;
  memset(p, 0, sizeof *p);
  V3 at, normal, way = apx_unit(V3From(_emittingDirection), (V3){0, 0, 1});
  [self _apxEmitterAt:&at normal:&normal];
  if (_emitterShape && _birthDirection == SCNParticleBirthDirectionSurfaceNormal) way = normal;
  if (_birthDirection == SCNParticleBirthDirectionRandom) way = anywhere();
  if (_spreadingAngle > 0) {  // anywhere in a cone
    float c = cosf(MIN(180, _spreadingAngle) * M_PI / 180), z = 1 - ApxSCNRandom() * (1 - c), a = 2 * M_PI * ApxSCNRandom(), r = sqrtf(fmaxf(0, 1 - z * z));
    V3 x = apx_unit(simd_cross(way, fabsf(way.x) < 0.9f ? (V3){1, 0, 0} : (V3){0, 1, 0}), (V3){1, 0, 0}), y = simd_cross(way, x);
    way = way * z + x * (r * cosf(a)) + y * (r * sinf(a));
  }
  if (!_local) at = apx_point(place, at), way = apx_unit(apx_direction(place, way), way);
  p->position = p->from = at, p->velocity = way * around(_particleVelocity, _particleVelocityVariation);
  p->axis = _orientationMode == SCNParticleOrientationModeFree ? apx_unit(anywhere(), (V3){0, 0, 1}) : (V3){0, 0, 1};
  p->angle = around(_particleAngle, _particleAngleVariation) * M_PI / 180, p->spin = around(_particleAngularVelocity, _particleAngularVelocityVariation) * M_PI / 180;
  p->size = MAX(0, around(_particleSize, _particleSizeVariation)), p->life = p->span = MAX(0, around(_particleLifeSpan, _particleLifeSpanVariation));
  p->mass = around(_particleMass, _particleMassVariation), p->charge = around(_particleCharge, _particleChargeVariation), p->bounce = around(_particleBounce, _particleBounceVariation);
  p->friction = around(_particleFriction, _particleFrictionVariation), p->intensity = around(_particleIntensity, _particleIntensityVariation);
  p->frame = around(_imageSequenceInitialFrame, _imageSequenceInitialFrameVariation), p->rate = around(_imageSequenceFrameRate, _imageSequenceFrameRateVariation);
  CGFloat h = 0, s = 0, b = 1, a = 1, r = 1, g = 1, bl = 1;
  UIColor *color = _particleColor ?: UIColor.whiteColor;
  SCNVector4 v = _particleColorVariation;
  if ((v.x || v.y || v.z || v.w) && [color getHue:&h saturation:&s brightness:&b alpha:&a]) {
    h = around(h, 2 * v.x), h -= floor(h);  // the documentation's examples give the whole range to each side
    color = [UIColor colorWithHue:h saturation:MIN(1, MAX(0, around(s, v.y))) brightness:MIN(1, MAX(0, around(b, v.z))) alpha:MIN(1, MAX(0, around(a, v.w)))];
  }
  [color getRed:&r green:&g blue:&bl alpha:&a];
  p->color = (V4){r, g, bl, 1}, p->opacity = a;
  return p;
}

// ---- What an app reads and changes ----
static float *field(Particle *p, NSString *name, int *count) {
  *count = 1;
#define F(property, what, n) if ([name isEqual:SCNParticleProperty##property]) return *count = n, (float *)&p->what;
  F(Position, position, 3) F(Velocity, velocity, 3) F(Color, color, 4) F(Opacity, opacity, 1) F(Size, size, 1) F(Life, life, 1) F(Angle, angle, 1) F(AngularVelocity, spin, 1) F(RotationAxis, axis, 3)
  F(Frame, frame, 1) F(FrameRate, rate, 1) F(Bounce, bounce, 1) F(Charge, charge, 1) F(Friction, friction, 1) F(ContactPoint, from, 3) F(ContactNormal, axis, 3)
#undef F
  return NULL;
}
- (void)handleEvent:(SCNParticleEvent)event forProperties:(NSArray<SCNParticleProperty> *)properties withBlock:(SCNParticleEventBlock)block { [self _apxAdd:block for:properties at:event to:&_handlers]; }
- (void)addModifierForProperties:(NSArray<SCNParticleProperty> *)properties atStage:(SCNParticleModifierStage)stage withBlock:(SCNParticleModifierBlock)block { [self _apxAdd:block for:properties at:stage to:&_modifiers]; }
- (void)_apxAdd:(id)block for:(NSArray *)properties at:(NSInteger)when to:(NSMutableArray<ApxSCNHandler *> *__strong *)list {
  if (!block || !properties.count) return;
  ApxSCNHandler *h = [ApxSCNHandler new];
  h->_block = [block copy], h->_properties = [properties copy], h->_when = when;
  if (!*list) *list = [NSMutableArray new];
  [*list addObject:h];
}
- (void)removeModifiersOfStage:(SCNParticleModifierStage)stage { [_modifiers removeObjectsAtIndexes:[_modifiers indexesOfObjectsPassingTest:^BOOL(ApxSCNHandler *h, NSUInteger i, BOOL *stop) { return h->_when == stage; }]]; }
- (void)removeAllModifiers { [_modifiers removeAllObjects]; }
- (void)_apxTell:(SCNParticleEvent)event about:(uint32_t *)which count:(int)count contacts:(const V3 *)contacts {
  if (!count) return;
  for (ApxSCNHandler *h in _handlers) {
    NSUInteger n = h->_properties.count;
    if (h->_when != event || n > 32) continue;
    void *data[32];
    size_t stride[32];
    for (NSUInteger i = 0; i < n; i++) {
      int c;
      NSString *name = h->_properties[i];
      data[i] = field(_all, name, &c), stride[i] = sizeof(Particle);
      if (contacts && [name isEqual:SCNParticlePropertyContactPoint]) data[i] = (void *)contacts, stride[i] = 2 * sizeof(V3);  // by the place in the list of indexes, as it is one collision
      if (contacts && [name isEqual:SCNParticlePropertyContactNormal]) data[i] = (void *)(contacts + 1), stride[i] = 2 * sizeof(V3);
    }
    ((SCNParticleEventBlock)h->_block)(data, stride, which, count);
  }
}
- (void)_apxModify:(SCNParticleModifierStage)stage step:(double)dt {
  if (!_count) return;
  for (ApxSCNHandler *h in _modifiers) {
    NSUInteger n = h->_properties.count;
    if (h->_when != stage || n > 32) continue;
    void *data[32];
    size_t stride[32];
    for (NSUInteger i = 0; i < n; i++) { int c; data[i] = field(_all, h->_properties[i], &c), stride[i] = sizeof(Particle); }
    ((SCNParticleModifierBlock)h->_block)(data, stride, 0, _count, dt);
  }
}
- (void)_apxControl:(Particle *)p out:(Particle *)out {  // what the controllers make of a particle; the particle itself keeps its values, except for its place and speed
  *out = *p;
  [_propertyControllers enumerateKeysAndObjectsUsingBlock:^(NSString *name, SCNParticlePropertyController *c, BOOL *stop) {
    int count, n;
    float *f = field(out, name, &count);
    if (!f || !c.animation) return;
    double t = p->span > 0 ? 1 - p->life / p->span : 1;
    if (c.inputMode == SCNParticleInputModeOverDistance) {
      if (!c.inputOrigin) return;
      V3 at = self->_local ? apx_point(self->_place, p->position) : p->position;
      t = simd_length(at - c.inputOrigin._apxWorldNow.columns[3].xyz);
    } else if (c.inputMode == SCNParticleInputModeOverOtherProperty) {
      float *g = c.inputProperty ? field(p, c.inputProperty, &n) : NULL;
      if (!g) return;
      double sum = 0;
      for (int i = 0; i < n; i++) sum += g[i] * g[i];
      t = n == 1 ? g[0] : sqrt(sum);
    }
    t = MIN(1, MAX(0, (t - c.inputBias) * c.inputScale));
    id v = ApxSCNAnimated(c.animation, t, count == 1 ? @(f[0]) : nil);
    if (count == 4 && v && ([v isKindOfClass:UIColor.class] || CFGetTypeID((__bridge CFTypeRef)v) == CGColorGetTypeID())) {
      CGFloat k[4] = {1, 1, 1, 1};
      [[v isKindOfClass:UIColor.class] ? v : [UIColor colorWithCGColor:(__bridge CGColorRef)v] getRed:k green:k + 1 blue:k + 2 alpha:k + 3];
      for (int i = 0; i < 4; i++) f[i] = k[i];
    } else if (count == 1 && [v isKindOfClass:NSNumber.class]) f[0] = [v floatValue];
    else if (count == 3 && [v isKindOfClass:NSValue.class] && !strcmp([v objCType], @encode(SCNVector3))) { SCNVector3 k = [v SCNVector3Value]; f[0] = k.x, f[1] = k.y, f[2] = k.z; }
    else if (count == 4 && [v isKindOfClass:NSValue.class] && !strcmp([v objCType], @encode(SCNVector4))) { SCNVector4 k = [v SCNVector4Value]; f[0] = k.x, f[1] = k.y, f[2] = k.z, f[3] = k.w; }
  }];
}

// ---- Time ----
- (SCNParticleSystem *)_apxFor:(SCNNode *)node {
  SCNNode *home = _home;
  if (home && home != node && [home.particleSystems containsObject:self]) return [[self copy] _apxFor:node];
  _home = node, _finished = NO;
  return self;
}
- (void)reset {
  _count = 0, _clock = _owed = 0, _begun = _finished = NO, _spawned = nil;
  ApxSCNChanged();
}
- (BOOL)_apxLives {
  if (_count || (!_finished && !_passive && (_birthRate > 0 || _birthRateVariation > 0))) return YES;
  for (SCNParticleSystem *s in _spawned.objectEnumerator) if (s._apxLives) return YES;
  return NO;
}
- (NSArray<SCNParticleSystem *> *)_apxAll {
  if (!_spawned.count) return @[self];
  NSMutableArray *a = [NSMutableArray arrayWithObject:self];
  for (SCNParticleSystem *s in _spawned.objectEnumerator) [a addObject:s];
  return a;
}
- (void)_apxSpawn:(SCNParticleSystem *)system at:(V3)at count:(double)count {  // UNDOCUMENTED: as many as are born in one of its periods, all at once
  if (!system || _passive) return;  // those of the spawned spawn no more
  if (!_spawned) _spawned = [NSMapTable strongToStrongObjectsMapTable];
  SCNParticleSystem *s = [_spawned objectForKey:system];
  if (!s) s = [system copy], s->_passive = YES, s->_local = NO, [_spawned setObject:s forKey:system];
  M4 place = _place;
  place.columns[3].xyz = _local ? apx_point(_place, at) : at;
  s->_owed += count;
  uint32_t first = s->_count;
  for (; s->_owed >= 1; s->_owed--) if (![s _apxBirthAt:place]) { s->_owed = 0; break; }
  [s _apxBorn:first];
}
- (void)_apxBorn:(uint32_t)first {
  int n = _count - (int)first;
  if (n <= 0 || !_handlers.count) return;
  uint32_t *which = malloc(n * sizeof *which);
  for (int i = 0; which && i < n; i++) which[i] = first + i;
  if (which) [self _apxTell:SCNParticleEventBirth about:which count:n contacts:NULL];
  free(which);
}
- (void)_apxEmit:(double)dt {
  if (_passive || _finished) return;
  uint32_t first = _count;
  for (int turn = 0; turn < 100; turn++) {
    if (!_begun) _begun = YES, _emits = MAX(0, around(_emissionDuration, _emissionDurationVariation)), _idles = MAX(0, around(_idleDuration, _idleDurationVariation)), _rate = _birthRateVariation ? MAX(0, around(0, _birthRateVariation)) : 0;
    double number = MAX(0, _birthRate + (_birthRateVariation ? _rate : 0)), left = _emits - _clock;
    if (_emits <= 0) {
      if (_clock == 0) _owed += number;
      left = 0;
    } else if (left > 0) _owed += number * MIN(dt, left) / _emits;
    if (_clock + dt < _emits + _idles || (_emits + _idles <= 0 && _loops && _clock == 0 && dt == 0)) { _clock += MAX(dt, 1e-9); break; }
    if (!_loops) { _finished = YES; break; }
    dt -= MAX(0, _emits + _idles - _clock), _clock = 0, _begun = NO;
    if (!(dt > 0)) break;
    if (_emits + _idles < 1e-3) break;  // once in each frame is often enough
  }
  for (; _owed >= 1; _owed--) if (![self _apxBirthAt:_place]) { _owed = 0; break; }
  [self _apxBorn:first];
}
- (void)_apxMove:(double)dt world:(SCNPhysicsWorld *)physics {
  double time = physics._apxTime;
  [self _apxModify:SCNParticleModifierStagePreDynamics step:dt];
  V3 push = V3From(_acceleration), gravity = _affectedByGravity ? V3From(physics.gravity) : (V3){0, 0, 0};
  M4 in = _local && fabsf(simd_determinant(_place)) > 0 ? simd_inverse(_place) : matrix_identity_float4x4;
  if (_local) gravity = apx_direction(in, gravity);
  float keep = pow(1 - MIN(1, MAX(0, _dampingFactor)), dt);
  uint32_t *dead = NULL;
  int deaths = 0;
  for (int i = 0; i < _count; i++) {
    Particle *p = _all + i;
    p->from = p->position, p->hit = NO;
    V3 a = push + gravity;
    if (_affectedByPhysicsFields && physics && p->mass > 0) {
      BOOL any = NO;
      V3 f = [physics _apxForceAt:_local ? apx_point(_place, p->position) : p->position velocity:_local ? apx_direction(_place, p->velocity) : p->velocity mass:p->mass charge:p->charge mask:~(NSUInteger)0 time:time drag:&any];
      a += (_local ? apx_direction(in, f) : f) / p->mass;
    }
    p->velocity = (p->velocity + a * (float)dt) * keep, p->position += p->velocity * (float)dt;
    p->angle += p->spin * dt, p->frame += p->rate * dt, p->life -= dt;
  }
  [self _apxModify:SCNParticleModifierStagePostDynamics step:dt];
  [self _apxModify:SCNParticleModifierStagePreCollision step:dt];
  if (_colliderNodes.count) [self _apxCollide];
  [self _apxModify:SCNParticleModifierStagePostCollision step:dt];
  for (int i = 0; i < _count; i++) {
    if (_all[i].life > 0) continue;
    if (!dead && !(dead = malloc(_count * sizeof *dead))) return;
    dead[deaths++] = i;
  }
  if (deaths) {
    [self _apxTell:SCNParticleEventDeath about:dead count:deaths contacts:NULL];
    for (int i = 0; i < deaths && _systemSpawnedOnDying; i++) [self _apxSpawn:_systemSpawnedOnDying at:_all[dead[i]].position count:_systemSpawnedOnDying.birthRate];
    int to = 0;
    for (int i = 0; i < _count; i++) if (_all[i].life > 0) _all[to++] = _all[i];
    _count = to;
  }
  free(dead);
  if (_systemSpawnedOnLiving) for (int i = 0; i < _count; i++) [self _apxSpawn:_systemSpawnedOnLiving at:_all[i].position count:_systemSpawnedOnLiving.birthRate * dt / MAX(1e-3, _systemSpawnedOnLiving.emissionDuration)];
}
- (void)_apxCollide {
  for (SCNNode *n in _colliderNodes) {
    __attribute__((objc_precise_lifetime)) ApxSCNMesh *mesh = n.geometry._apxMade;
    M4 out = n._apxWorldNow;
    if (!mesh || !mesh->m.count || !(fabsf(simd_determinant(out)) > 0)) continue;
    M4 in = simd_inverse(out);
    if (_local) in = simd_mul(in, _place), out = simd_inverse(in);
    M3 turn = simd_transpose((M3){{in.columns[0].xyz, in.columns[1].xyz, in.columns[2].xyz}});
    for (int i = 0; i < _count; i++) {
      Particle *p = _all + i;
      if (p->hit) continue;
      V3 a = apx_point(in, p->from), step = apx_point(in, p->position) - a;
      ApxMeshHit h;
      ApxBox b = {apx_min(a, a + step), apx_max(a, a + step)}, c = mesh->m.box;
      if (b.low.x > c.high.x || b.low.y > c.high.y || b.low.z > c.high.z || b.high.x < c.low.x || b.high.y < c.low.y || b.high.z < c.low.z) continue;
      a -= step * 0.01f;  // one that lies on the surface is not through it
      if (!ApxSCNRay(&mesh->m, a, step * 1.01f, 1, NO, &h, 1) || h.t < 0 || h.t > 1) {
        // the nearest may be behind: ask for one that is on the way
        ApxMeshHit few[8], *some = few;
        int count = ApxSCNRay(&mesh->m, a, step * 1.01f, 1, YES, some, 8), best = -1;
        if (count > 8) {
          some = malloc(count * sizeof *some);
          if (!some) continue;
          ApxSCNRay(&mesh->m, a, step * 1.01f, 1, YES, some, count);
        }
        for (int k = 0; k < count; k++) if (some[k].t >= 0 && some[k].t <= 1 && (best < 0 || some[k].t < some[best].t)) best = k;
        if (best >= 0) h = some[best];
        if (some != few) free(some);
        if (best < 0) continue;
      }
      const uint32_t *t = mesh->m.part[h.part].index + 3 * (size_t)h.triangle;
      V3 normal = apx_unit(simd_mul(turn, simd_cross(mesh->m.position[t[1]] - mesh->m.position[t[0]], mesh->m.position[t[2]] - mesh->m.position[t[0]])), (V3){0, 1, 0});
      V3 contact[2] = {apx_point(out, a + step * 1.01f * h.t), normal};
      float into = simd_dot(p->velocity, normal);
      p->hit = YES;
      p->position = contact[0] + normal * 1e-3f;
      p->velocity = (p->velocity - normal * into) * MIN(1, MAX(0, p->friction)) - normal * (into * MAX(0, p->bounce));
      if (_local) contact[0] = apx_point(_place, contact[0]), contact[1] = apx_unit(apx_direction(_place, normal), normal);
      uint32_t which = i;
      [self _apxTell:SCNParticleEventCollision about:&which count:1 contacts:contact];
      if (_systemSpawnedOnCollision) [self _apxSpawn:_systemSpawnedOnCollision at:p->position count:_systemSpawnedOnCollision.birthRate];
      if (_particleDiesOnCollision) p->life = 0;
    }
  }
}
- (void)_apxStep:(double)dt node:(SCNNode *)node at:(M4)world world:(SCNPhysicsWorld *)physics {
  if (!_passive && node != _home) return;
  BOOL first = !_begun && !_clock && !_count;
  _place = world, dt *= MAX(0, _speedFactor);
  if (first && _warmupDuration > 0)
    for (double left = MIN(_warmupDuration, 60), step = MAX(1 / 30., left / 300); left > 0; left -= step) [self _apxEmit:MIN(step, left)], [self _apxMove:MIN(step, left) world:physics];
  if (!(dt > 0)) { if (first) [self _apxEmit:0]; }
  else
    for (int parts = MIN(10, MAX(1, ceil(dt * 20))), i = 0; i < parts; i++) [self _apxMove:dt / parts world:physics], [self _apxEmit:dt / parts];
  for (SCNParticleSystem *s in _spawned.objectEnumerator) [s _apxStep:dt node:nil at:world world:physics];
}

// ---- Pictures ----
- (void)_apxDraw:(ApxItem *)item camera:(M4)view keep:(NSMutableArray *)keep {
  static SCNMaterial *plain;
  if (!plain) plain = [SCNMaterial material];
  if (!_count) return;
  int n = _count;
  V3 *position = NULL, *normal = NULL;
  V4 *color = NULL;
  V2 *uv = NULL;
  ApxMaterial *m = NULL;
  uint32_t *index = malloc(6 * (size_t)n * sizeof *index);
  struct Far { float far; int i; } *order = malloc(n * sizeof *order);
  posix_memalign((void **)&position, 16, 4 * (size_t)n * sizeof *position), posix_memalign((void **)&normal, 16, 4 * (size_t)n * sizeof *normal), posix_memalign((void **)&color, 16, 4 * (size_t)n * sizeof *color);
  posix_memalign((void **)&uv, 16, 4 * (size_t)n * sizeof *uv), posix_memalign((void **)&m, 16, sizeof *m);
  if (!index || !order || !position || !normal || !color || !uv || !m) { free(index), free(order), free(position), free(normal), free(color), free(uv), free(m); return; }
  void *all[] = {index, position, normal, color, uv, m};
  for (int i = 0; i < 6; i++) [keep addObject:[NSData dataWithBytesNoCopy:all[i] length:1 freeWhenDone:YES]];
  [plain _apxFill:m keep:keep];
  ApxSCNPicture *picture = [_particleImage isKindOfClass:NSArray.class] ? nil : [ApxSCNPicture of:_particleImage];
  if ([_particleImage isKindOfClass:NSArray.class]) apx_gap("SceneKit: particles that mirror six pictures are drawn as squares");
  m->diffuse.color = (V4){1, 1, 1, 1};
  if (picture) [keep addObject:picture], m->diffuse.image = &picture->image;
  static const uint8_t blends[] = {APX_ADD, APX_SUBTRACT, APX_MULTIPLY, APX_SCREEN, APX_ALPHA, APX_REPLACE};
  m->model = _lightingEnabled ? APX_LAMBERT : APX_CONSTANT, m->blend = blends[MIN(5, MAX(0, _blendMode))], m->writes_depth = _writesToDepthBuffer;
  M4 eye = simd_inverse(view);
  V3 right = eye.columns[0].xyz, up = eye.columns[1].xyz, front = eye.columns[2].xyz;
  for (int i = 0; i < n; i++) {
    V3 at = _local ? apx_point(_place, _all[i].position) : _all[i].position;
    float key = 0;
    if (_sortingMode == SCNParticleSortingModeProjectedDepth) key = simd_dot(at, front);
    else if (_sortingMode == SCNParticleSortingModeDistance) key = -simd_length_squared(at - eye.columns[3].xyz);
    else if (_sortingMode == SCNParticleSortingModeOldestFirst) key = _all[i].life - _all[i].span;
    else if (_sortingMode == SCNParticleSortingModeYoungestFirst) key = _all[i].span - _all[i].life;
    order[i] = (struct Far){key, i};
  }
  if (_sortingMode != SCNParticleSortingModeNone) qsort_b(order, n, sizeof *order, ^int(const void *a, const void *b) { float x = ((const struct Far *)a)->far, y = ((const struct Far *)b)->far; return x < y ? -1 : x > y; });
  int rows = (int)MIN(1000, MAX(1, _imageSequenceRowCount)), columns = (int)MIN(1000, MAX(1, _imageSequenceColumnCount)), frames = rows * columns;
  BOOL controls = _propertyControllers.count > 0;
  for (int k = 0; k < n; k++) {
    Particle p = _all[order[k].i];
    if (controls) [self _apxControl:_all + order[k].i out:&p];
    V3 at = _local ? apx_point(_place, p.position) : p.position, x = right, y = up, z = front, v = _local ? apx_direction(_place, p.velocity) : p.velocity;
    if (_orientationMode == SCNParticleOrientationModeBillboardViewAligned) z = apx_unit(eye.columns[3].xyz - at, front), x = apx_unit(simd_cross(up, z), right), y = simd_cross(z, x);
    else if (_orientationMode == SCNParticleOrientationModeBillboardYAligned) y = (V3){0, 1, 0}, x = apx_unit(simd_cross(y, front), right), z = simd_cross(x, y);
    else if (_orientationMode == SCNParticleOrientationModeFree) z = p.axis, x = apx_unit(simd_cross(fabsf(z.y) < 0.9f ? (V3){0, 1, 0} : (V3){1, 0, 0}, z), (V3){1, 0, 0}), y = simd_cross(z, x);
    float half = p.size / 2, tall = half;
    if (_stretchFactor > 0 && simd_length_squared(v) > 0) {  // UNDOCUMENTED: longer by the factor times the speed
      V3 along = v - z * simd_dot(v, z);
      if (simd_length_squared(along) > 1e-10f) y = simd_normalize(along), x = simd_cross(y, z);
      tall *= 1 + _stretchFactor * simd_length(v);
    } else if (p.angle) { float c = cosf(p.angle), s = sinf(p.angle); V3 t = x * c + y * s; y = y * c - x * s, x = t; }
    int frame = (int)floorf(p.frame);
    if (frames > 1) {
      if (_imageSequenceAnimationMode == SCNParticleImageSequenceAnimationModeClamp) frame = MIN(frames - 1, MAX(0, frame));
      else if (_imageSequenceAnimationMode == SCNParticleImageSequenceAnimationModeAutoReverse) { int round = 2 * frames - 2; frame = ((frame % round) + round) % round; if (frame >= frames) frame = round - frame; }
      else frame = ((frame % frames) + frames) % frames;
    } else frame = 0;
    float u0 = (float)(frame % columns) / columns, v0 = (float)(frame / columns) / rows;
    V4 c = {apx_linear(p.color.x) * p.intensity, apx_linear(p.color.y) * p.intensity, apx_linear(p.color.z) * p.intensity, MIN(1, MAX(0, p.opacity * p.color.w))};
    for (int j = 0; j < 4; j++) {
      int a = 4 * k + j, sx = j == 1 || j == 2, sy = j >= 2;
      position[a] = at + x * (sx ? half : -half) + y * (sy ? tall : -tall), normal[a] = z, color[a] = c, uv[a] = (V2){u0 + (float)sx / columns, v0 + (float)(1 - sy) / rows};
    }
    static const uint32_t corner[6] = {0, 1, 2, 0, 2, 3};
    for (int j = 0; j < 6; j++) index[6 * k + j] = 4 * k + corner[j];
  }
  free(order);
  item->position = position, item->normal = normal, item->color = color, item->uv[0] = item->uv[1] = uv, item->index = index, item->vertices = 4 * n, item->indices = 6 * n, item->kind = APX_TRIANGLES, item->material = m;
}
APX_VALUE(@"emissionDuration", @"emissionDurationVariation", @"idleDuration", @"idleDurationVariation", @"loops", @"warmupDuration", @"birthRate", @"birthRateVariation", @"emitterShape", @"birthLocation", @"birthDirection",
          @"emittingDirection", @"spreadingAngle", @"particleAngle", @"particleAngleVariation", @"particleVelocity", @"particleVelocityVariation", @"particleAngularVelocity", @"particleAngularVelocityVariation",
          @"particleLifeSpan", @"particleLifeSpanVariation", @"particleSize", @"particleSizeVariation", @"particleColor", @"particleColorVariation", @"particleImage", @"fresnelExponent", @"stretchFactor",
          @"imageSequenceRowCount", @"imageSequenceColumnCount", @"imageSequenceInitialFrame", @"imageSequenceInitialFrameVariation", @"imageSequenceFrameRate", @"imageSequenceFrameRateVariation",
          @"imageSequenceAnimationMode", @"affectedByGravity", @"affectedByPhysicsFields", @"colliderNodes", @"particleDiesOnCollision", @"acceleration", @"dampingFactor", @"particleMass", @"particleMassVariation",
          @"particleCharge", @"particleChargeVariation", @"particleBounce", @"particleBounceVariation", @"particleFriction", @"particleFrictionVariation", @"systemSpawnedOnCollision", @"systemSpawnedOnDying",
          @"systemSpawnedOnLiving", @"blendMode", @"orientationMode", @"sortingMode", @"lightingEnabled", @"local", @"speedFactor", @"propertyControllers", @"orientationDirection", @"particleIntensity",
          @"particleIntensityVariation", @"writesToDepthBuffer")
@end
