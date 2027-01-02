// Particles: sparks, smoke, snow.
#import "SpriteKit_Private.h"

typedef struct {
  double x, y, vx, vy, age, life, turn, size, scale, tall, alpha, blend, colour[4];  // tall: how much higher than wide it was made
} Particle;
enum { kMost = 4000 };

@implementation SKEmitterNode {
  NSMutableData *_all;  // the oldest first
  double _due;
  NSUInteger _born;
  CGRect _box;
  NSMutableDictionary<NSNumber *, id> *_tints;
  NSMutableArray<SKSpriteNode *> *_actors;  // with an action, one for each particle: what the action works on
  NSMutableArray *_runs;                    // the action of each on its way, NSNull when it is over
  SKNode *_stage;                           // where they stand; a particle that is taken away from it is gone
}
+ (NSArray *)_apxKeys {
  return [@[@"particleBirthRate", @"numParticlesToEmit", @"particleRenderOrder", @"particleLifetime", @"particleLifetimeRange", @"particlePosition", @"particlePositionRange",
            @"particleZPosition", @"particleSpeed", @"particleSpeedRange", @"emissionAngle", @"emissionAngleRange", @"xAcceleration", @"yAcceleration", @"particleRotation",
            @"particleRotationRange", @"particleRotationSpeed", @"particleScale", @"particleScaleRange", @"particleScaleSpeed", @"particleScaleSequence", @"particleTexture",
            @"particleSize", @"particleColorSequence", @"particleColor", @"particleColorAlphaRange", @"particleColorBlueRange", @"particleColorGreenRange", @"particleColorRedRange",
            @"particleColorAlphaSpeed", @"particleColorBlueSpeed", @"particleColorGreenSpeed", @"particleColorRedSpeed", @"particleColorBlendFactorSequence",
            @"particleColorBlendFactor", @"particleColorBlendFactorRange", @"particleColorBlendFactorSpeed", @"particleBlendMode", @"particleAlphaSequence", @"particleAlpha",
            @"particleAlphaRange", @"particleAlphaSpeed", @"particleAction"] arrayByAddingObjectsFromArray:[super _apxKeys]];
}
- (instancetype)init {
  if ((self = [super init])) {
    _all = [NSMutableData new];
    _particleScale = _particleAlpha = 1;
    _particleColor = UIColor.clearColor;
    _box = CGRectNull;
  }
  return self;
}
- (void)setShader:(SKShader *)shader {
  _shader = shader, CHANGED();
}
- (void)setParticleAction:(SKAction *)action {
  _particleAction = [action copy];  // for those that are born from now on
}
- (void)setParticleTexture:(SKTexture *)t { _particleTexture = t, _tints = nil, CHANGED(); }

static double vary(double value, double range) { return range ? value + (ApxSKRandom() - 0.5) * range : value; }
- (void)_apxBear:(double)age {
  CGT out = CGAffineTransformIdentity;  // from here to where the particles live
  SKNode *target = _targetNode;
  if (target) {
    CGT to = ApxSKToScene(target);
    if (to.a * to.d - to.b * to.c) out = CGAffineTransformConcat(ApxSKToScene(self), CGAffineTransformInvert(to));
  }
  CGPoint at = CGPointApplyAffineTransform(CGPointMake(vary(_particlePosition.x, _particlePositionRange.dx), vary(_particlePosition.y, _particlePositionRange.dy)), out);
  double way = vary(_emissionAngle, _emissionAngleRange), speed = vary(_particleSpeed, _particleSpeedRange), size = target ? hypot(out.a, out.b) : 1;
  double vx = cos(way) * speed, vy = sin(way) * speed;
  CGFloat c[4] = {0};
  [_particleColor getRed:c green:c + 1 blue:c + 2 alpha:c + 3];
  Particle p = {at.x, at.y, vx * out.a + vy * out.c, vx * out.b + vy * out.d, age, vary(_particleLifetime, _particleLifetimeRange),
                vary(_particleRotation, _particleRotationRange) + (target ? atan2(out.b, out.a) : 0), size, vary(_particleScale, _particleScaleRange), 1,
                vary(_particleAlpha, _particleAlphaRange), vary(_particleColorBlendFactor, _particleColorBlendFactorRange),
                {vary(c[0], _particleColorRedRange), vary(c[1], _particleColorGreenRange), vary(c[2], _particleColorBlueRange), vary(c[3], _particleColorAlphaRange)}};
  _born++;
  if (!(p.life > age)) return;
  [_all appendBytes:&p length:sizeof p];
  if (!_particleAction && !_actors) return;
  if (!_actors) {  // those that were there before have none
    _actors = [NSMutableArray new], _runs = [NSMutableArray new], _stage = [SKNode new];
  }
  while (_actors.count < _all.length / sizeof p) {
    SKSpriteNode *actor = [SKSpriteNode spriteNodeWithTexture:_particleTexture size:[self _apxSize]];
    [_stage addChild:actor], [_actors addObject:actor], [_runs addObject:NSNull.null];
  }
  if (_particleAction) _runs[_runs.count - 1] = [[ApxRun alloc] initWith:_particleAction];
  if (_particleAction) [self _apxAct:(Particle *)_all.mutableBytes + _all.length / sizeof p - 1 with:_actors.count - 1 by:age];
}
// The action sees a sprite like the particle, and the particle becomes what the action made of it. NO: it was taken away.
- (BOOL)_apxAct:(Particle *)q with:(NSUInteger)i by:(double)dt {
  ApxRun *run = _runs[i];
  SKSpriteNode *a = _actors[i];
  if (run == (id)NSNull.null || !a.parent) return a.parent != nil;
  a.position = CGPointMake(q->x, q->y), a.zRotation = q->turn, a.xScale = q->scale, a.yScale = q->scale * q->tall, a.alpha = q->alpha, a.colorBlendFactor = q->blend;
  UIColor *was = [UIColor colorWithRed:q->colour[0] green:q->colour[1] blue:q->colour[2] alpha:q->colour[3]];
  a.color = was;
  if (!a.paused && [run go:dt * a.speed on:a] >= 0) _runs[i] = NSNull.null;
  if (!a.parent) return NO;
  q->x = a.position.x, q->y = a.position.y, q->turn = a.zRotation, q->scale = a.xScale, q->alpha = a.alpha, q->blend = a.colorBlendFactor;
  if (a.xScale) q->tall = a.yScale / a.xScale;
  if (a.color != was) {
    CGFloat c[4] = {0};
    [a.color getRed:c green:c + 1 blue:c + 2 alpha:c + 3];
    for (int k = 0; k < 4; k++) q->colour[k] = c[k];
  }
  return YES;
}
- (void)_apxStep:(double)dt {
  Particle *p = _all.mutableBytes;
  NSUInteger n = _all.length / sizeof *p, kept = 0;
  double faster[4] = {_particleColorRedSpeed, _particleColorGreenSpeed, _particleColorBlueSpeed, _particleColorAlphaSpeed};
  SKPhysicsWorld *world = _fieldBitMask && n ? self.scene.physicsWorld : nil;
  CGT to = ApxSKToScene(_targetNode ?: self);
  if (!(to.a * to.d - to.b * to.c)) world = nil;
  [world _apxGather];
  for (NSUInteger i = 0; i < n; i++) {
    Particle q = p[i];
    if ((q.age += dt) >= q.life) continue;
    if (world) {  // UNDOCUMENTED: a particle has a mass and a charge of 1
      CGAffineTransform only = {to.a, to.b, to.c, to.d, 0, 0};
      CGPoint v = CGPointApplyAffineTransform(CGPointMake(q.vx, q.vy), only);
      vector_float3 f = [world _apxForceAt:CGPointApplyAffineTransform(CGPointMake(q.x, q.y), to) speed:CGVectorMake(v.x, v.y) mass:1 charge:1 mask:_fieldBitMask dt:dt];
      CGPoint own = CGPointApplyAffineTransform(CGPointMake(f.x, f.y), CGAffineTransformInvert(only));
      q.vx += own.x * dt, q.vy += own.y * dt;
    }
    q.x += q.vx * dt + _xAcceleration * dt * dt / 2, q.y += q.vy * dt + _yAcceleration * dt * dt / 2;
    q.vx += _xAcceleration * dt, q.vy += _yAcceleration * dt;
    q.turn += _particleRotationSpeed * dt, q.scale += _particleScaleSpeed * dt, q.alpha += _particleAlphaSpeed * dt, q.blend += _particleColorBlendFactorSpeed * dt;
    for (int k = 0; k < 4; k++) q.colour[k] += faster[k] * dt;
    if (i < _actors.count && ![self _apxAct:&q with:i by:dt]) continue;
    if (kept < i && i < _actors.count) [_actors exchangeObjectAtIndex:kept withObjectAtIndex:i], [_runs exchangeObjectAtIndex:kept withObjectAtIndex:i];  // those that end go to the back
    p[kept++] = q;
  }
  for (NSUInteger i = kept; i < _actors.count; i++) [_actors[i] removeFromParent];
  if (_actors.count > kept) { NSRange over = NSMakeRange(kept, _actors.count - kept); [_actors removeObjectsInRange:over], [_runs removeObjectsInRange:over]; }
  if (!kept) _actors = nil, _runs = nil, _stage = nil;
  _all.length = kept * sizeof *p;
  if (!(_particleBirthRate > 0) || (_numParticlesToEmit && _born >= _numParticlesToEmit)) return;
  _due += _particleBirthRate * dt;
  for (; _due >= 1; _due--) {
    if (_all.length / sizeof(Particle) >= kMost || (_numParticlesToEmit && _born >= _numParticlesToEmit)) { _due = 0; break; }
    [self _apxBear:(_due - 1) / _particleBirthRate];
  }
}
- (void)_apxTick:(double)dt {
  if (_all.length || _particleBirthRate > 0) {
    [self _apxStep:dt];
    CHANGED();
  }
  [self _apxMeasure];
}
- (void)advanceSimulationTime:(NSTimeInterval)sec {
  // What was born longer ago than a particle lives is gone in any case.
  if (sec > 60) sec = 60;
  for (int i = 0, n = (int)ceil(sec * 30); i < n; i++) [self _apxStep:sec / n];
  [self _apxMeasure];
  CHANGED();
}
- (void)resetSimulation { _all.length = 0, _actors = nil, _runs = nil, _stage = nil, _due = 0, _born = 0, _box = CGRectNull, CHANGED(); }

- (CGSize)_apxSize { return _particleSize.width > 0 && _particleSize.height > 0 ? _particleSize : _particleTexture ? _particleTexture.size : CGSizeZero; }
- (double)_apxScale:(const Particle *)p { return _particleScaleSequence.count ? [[_particleScaleSequence sampleAtTime:p->age / p->life] doubleValue] : p->scale; }
- (CGT)_apxBack {  // from where the particles live to here
  CGT to = ApxSKToScene(self);
  return _targetNode && to.a * to.d - to.b * to.c ? CGAffineTransformConcat(ApxSKToScene(_targetNode), CGAffineTransformInvert(to)) : CGAffineTransformIdentity;
}
- (void)_apxMeasure {
  const Particle *p = _all.bytes;
  CGSize s = [self _apxSize];
  double same = hypot(s.width, s.height) / 2, l = HUGE_VAL, r = -HUGE_VAL, b = HUGE_VAL, t = -HUGE_VAL;
  for (NSUInteger i = 0; i < _all.length / sizeof *p; i++) {
    CGSize own = i < _actors.count ? _actors[i].size : s;
    double by = (i < _actors.count ? hypot(own.width, own.height) / 2 : same) * fabs([self _apxScale:&p[i]]) * p[i].size * MAX(1, fabs(p[i].tall));
    l = fmin(l, p[i].x - by), r = fmax(r, p[i].x + by), b = fmin(b, p[i].y - by), t = fmax(t, p[i].y + by);
  }
  _box = r >= l && isfinite(r - l + t - b) ? CGRectApplyAffineTransform(CGRectMake(l, b, r - l, t - b), [self _apxBack]) : CGRectNull;
}
- (CGRect)_apxBounds { return _box; }
- (SKBlendMode)_apxBlend { return _particleBlendMode; }
- (CGImageRef)_apxTexture:(const double *)rgb by:(double)f of:(SKTexture *)texture {
  if (texture != _particleTexture) return f > 0 ? [texture _apxTinted:[UIColor colorWithRed:rgb[0] green:rgb[1] blue:rgb[2] alpha:1] by:f] : texture.CGImage;
  uint32_t key = 0;
  double c[3];
  for (int i = 0; i < 3; i++) {  // a few steps for each channel are enough, and few pictures
    int step = (int)lround(15 * MAX(0, MIN(1, 1 + (rgb[i] - 1) * MAX(0, MIN(1, f)))));
    key = key << 4 | step, c[i] = step / 15.;
  }
  if (key == 0xfff) return _particleTexture.CGImage;
  id had = _tints[@(key)];
  if (had) return (__bridge CGImageRef)had;
  CGImageRef made = [_particleTexture _apxTinted:[UIColor colorWithRed:c[0] green:c[1] blue:c[2] alpha:1] by:1];
  if (!made) return NULL;
  if (!_tints || _tints.count > 128) _tints = [NSMutableDictionary new];
  _tints[@(key)] = (__bridge id)made;
  return made;
}
- (void)_apxDraw:(CGContextRef)c {
  const Particle *p = _all.bytes;
  NSUInteger n = _all.length / sizeof *p;
  CGSize s = [self _apxSize];
  if ((!s.width || !s.height) && !_actors) return;
  CGFloat above = ApxSKAlpha;
  ApxSKPixels *pixels = _shader ? _particleTexture._apxTexels : nil;
  CGContextConcatCTM(c, [self _apxBack]);
  CGContextSetInterpolationQuality(c, kCGInterpolationLow);
  for (NSUInteger i = 0; i < n; i++) {
    NSUInteger which = _particleRenderOrder == SKParticleRenderOrderOldestLast ? n - 1 - i : i;
    const Particle *q = &p[which];
    SKSpriteNode *actor = which < _actors.count ? _actors[which] : nil;
    if (actor.hidden) continue;
    if (actor) s = actor.size;
    SKTexture *texture = actor ? actor.texture : _particleTexture;
    double when = q->age / q->life, scale = [self _apxScale:q] * q->size, colour[4], blend = q->blend, alpha = q->alpha;
    memcpy(colour, q->colour, sizeof colour);
    if (_particleColorSequence.count) {
      CGFloat v[4] = {0};
      [[_particleColorSequence sampleAtTime:when] getRed:v green:v + 1 blue:v + 2 alpha:v + 3];
      for (int k = 0; k < 4; k++) colour[k] = v[k];
    }
    if (_particleColorBlendFactorSequence.count) blend = [[_particleColorBlendFactorSequence sampleAtTime:when] doubleValue];
    if (_particleAlphaSequence.count) alpha = [[_particleAlphaSequence sampleAtTime:when] doubleValue];
    if (alpha <= 0 || !scale) continue;
    CGContextSaveGState(c);
    CGContextSetAlpha(c, above * MIN(1, alpha));
    CGContextTranslateCTM(c, q->x, q->y);
    CGContextRotateCTM(c, q->turn);
    CGRect r = CGRectStandardize(CGRectMake(-s.width * scale / 2, -s.height * scale * q->tall / 2, s.width * scale, s.height * scale * q->tall));
    ApxSKPaint paint = {.area = r, .texture = actor && _shader ? texture._apxTexels : pixels, .alpha = above * MIN(1, alpha), .most = 4096};
    for (int k = 0; _shader && k < 4; k++) paint.mix[k] = MAX(0, MIN(1, texture ? k < 3 ? 1 + (colour[k] - 1) * blend : 1 : colour[k]));
    ApxSKAlpha = paint.alpha;
    CGFloat red = MAX(0, MIN(1, colour[0])), green = MAX(0, MIN(1, colour[1])), blue = MAX(0, MIN(1, colour[2])), solid = MAX(0, MIN(1, colour[3]));
    const ApxSKPaint *painted = &paint;
    CGImageRef image = texture ? [self _apxTexture:colour by:blend of:texture] : NULL;
    ApxSKBlended(c, _particleBlendMode, r, ^(CGContextRef d) {
      if (self->_shader && ApxSKShade(d, self->_shader, self, painted)) return;
      if (texture) CGContextDrawImage(d, r, image);
      else CGContextSetRGBFillColor(d, red, green, blue, solid), CGContextFillRect(d, r);
    });
    ApxSKAlpha = above;
    CGContextRestoreGState(c);
  }
}
@end
