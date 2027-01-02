// Particles. Each one's place, size and colour follow from what it got when it was born, so the picture is right for
// any moment it is drawn at; stepping only adds the particles born since and drops the dead ones. z
// counts where depth is preserved, and for the order from back to front.
#import "QuartzCore_Private.h"
#include <math.h>
#include <stdlib.h>

#define MOST 5000  // particles of one layer

CAEmitterLayerEmitterShape const kCAEmitterLayerPoint = @"point", kCAEmitterLayerLine = @"line",
                                 kCAEmitterLayerRectangle = @"rectangle", kCAEmitterLayerCuboid = @"cuboid",
                                 kCAEmitterLayerCircle = @"circle", kCAEmitterLayerSphere = @"sphere";
CAEmitterLayerEmitterMode const kCAEmitterLayerPoints = @"points", kCAEmitterLayerOutline = @"outline",
                                kCAEmitterLayerSurface = @"surface", kCAEmitterLayerVolume = @"volume";
CAEmitterLayerRenderMode const kCAEmitterLayerUnordered = @"unordered", kCAEmitterLayerOldestFirst = @"oldestFirst",
                               kCAEmitterLayerOldestLast = @"oldestLast", kCAEmitterLayerBackToFront = @"backToFront",
                               kCAEmitterLayerAdditive = @"additive";

// ---- CAEmitterCell ----
@implementation CAEmitterCell {
 @package
  CGColorRef _color;
}
@synthesize beginTime = _beginTime, duration = _duration, timeOffset = _timeOffset, repeatDuration = _repeatDuration,
            speed = _speed, repeatCount = _repeatCount, autoreverses = _autoreverses, fillMode = _fillMode;
+ (instancetype)emitterCell {
  return [[self alloc] init];
}
+ (BOOL)supportsSecureCoding {
  return YES;
}
- (instancetype)init {
  if ((self = [super init])) {
    _enabled = YES;
    _scale = _contentsScale = _speed = 1;
    _contentsRect = CGRectMake(0, 0, 1, 1);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    _color = CGColorCreate(space, (CGFloat[]){1, 1, 1, 1});
    CGColorSpaceRelease(space);
  }
  return self;
}
- (void)dealloc {
  CGColorRelease(_color);
}
- (CGColorRef)color {
  return _color;
}
- (void)setColor:(CGColorRef)c {
  CGColorRef old = _color;
  _color = CGColorRetain(c);
  CGColorRelease(old);
}
- (void)setValue:(id)value forKey:(NSString *)key {
  if ([key isEqualToString:@"color"]) self.color = (__bridge CGColorRef)value;
  else [super setValue:value forKey:key];
}
- (id)valueForKey:(NSString *)key {
  return [key isEqualToString:@"color"] ? (__bridge id)_color : [super valueForKey:key];
}
// For a presentation layer, whose animations change cells of its own.
- (CAEmitterCell *)_apxCopy {
  CAEmitterCell *c = [[[self class] alloc] init];
#define TAKE(x) c->x = x
  TAKE(_name), TAKE(_enabled), TAKE(_birthRate), TAKE(_lifetime), TAKE(_lifetimeRange), TAKE(_emissionLatitude);
  TAKE(_emissionLongitude), TAKE(_emissionRange), TAKE(_velocity), TAKE(_velocityRange), TAKE(_xAcceleration);
  TAKE(_yAcceleration), TAKE(_zAcceleration), TAKE(_scale), TAKE(_scaleRange), TAKE(_scaleSpeed), TAKE(_spin);
  TAKE(_spinRange), TAKE(_redRange), TAKE(_greenRange), TAKE(_blueRange), TAKE(_alphaRange), TAKE(_redSpeed);
  TAKE(_greenSpeed), TAKE(_blueSpeed), TAKE(_alphaSpeed), TAKE(_contents), TAKE(_contentsRect), TAKE(_contentsScale);
  TAKE(_beginTime), TAKE(_duration), TAKE(_timeOffset), TAKE(_repeatDuration), TAKE(_speed), TAKE(_repeatCount);
  c.color = _color;
  c->_emitterCells = [CAEmitterCell _apxCopies:_emitterCells];
  return c;
}
+ (NSArray<CAEmitterCell *> *)_apxCopies:(NSArray<CAEmitterCell *> *)cells {
  NSMutableArray *copies = cells ? [NSMutableArray arrayWithCapacity:cells.count] : nil;
  for (CAEmitterCell *c in cells) [copies addObject:[c _apxCopy]];
  return copies;
}
@end

static double longest(NSArray<CAEmitterCell *> *cells) {
  double most = 0;
  for (CAEmitterCell *c in cells) most = fmax(most, c.lifetime + fabsf(c.lifetimeRange) + longest(c.emitterCells));
  return fmin(most, 60);
}

// ---- One particle ----
@interface ApxParticle : NSObject {
 @package
  CAEmitterCell *_cell;
  double _born, _life, _x, _y, _z, _vx, _vy, _vz, _spin, _size, _color[4];
  double _stepped, *_owed;  // for the cells it emits itself: until when, and the part of the next one of each
}
@end
@implementation ApxParticle
- (void)dealloc {
  free(_owed);
}
@end
static CGPoint placeOf(ApxParticle *p, double t) {
  double s = t - p->_born;
  return CGPointMake(p->_x + s * (p->_vx + s * p->_cell.xAcceleration / 2),
                     p->_y + s * (p->_vy + s * p->_cell.yAcceleration / 2));
}
static double depthOf(ApxParticle *p, double t) {
  double s = t - p->_born;
  return p->_z + s * (p->_vz + s * p->_cell.zAcceleration / 2);
}
static double sizeOf(ApxParticle *p, double t) { return p->_size + p->_cell.scaleSpeed * (t - p->_born); }

// ---- CAEmitterLayer ----
static NSHashTable<CAEmitterLayer *> *gEmitters;  // the main thread's

@implementation CAEmitterLayer {
  NSArray<CAEmitterCell *> *_emitterCells;
  float _birthRate, _lifetime, _velocity, _scale, _spin;
  CGPoint _emitterPosition;
  CGSize _emitterSize;
  CGFloat _emitterZPosition, _emitterDepth;
  BOOL _preservesDepth, _ownCells;
  // The state is the model layer's.
  NSMutableArray<ApxParticle *> *_particles;
  double *_owed, _stepped;
  NSUInteger _owedCount;
  BOOL _started, _emits, _unmet;
  uint64_t _random;
}
- (instancetype)init {
  if ((self = [super init])) {
    _birthRate = _lifetime = _velocity = _scale = _spin = 1;
    _emitterShape = kCAEmitterLayerPoint;
    _emitterMode = kCAEmitterLayerVolume;
    _renderMode = kCAEmitterLayerUnordered;
  }
  return self;
}
- (instancetype)initWithLayer:(id)layer {
  if ((self = [super initWithLayer:layer]) && [layer isKindOfClass:[CAEmitterLayer class]]) {
    CAEmitterLayer *o = layer;
    _emitterCells = o->_emitterCells;
    _birthRate = o->_birthRate, _lifetime = o->_lifetime, _velocity = o->_velocity, _scale = o->_scale;
    _spin = o->_spin, _seed = o->_seed, _preservesDepth = o->_preservesDepth;
    _emitterPosition = o->_emitterPosition, _emitterZPosition = o->_emitterZPosition;
    _emitterSize = o->_emitterSize, _emitterDepth = o->_emitterDepth;
    _emitterShape = o->_emitterShape, _emitterMode = o->_emitterMode, _renderMode = o->_renderMode;
  }
  return self;
}
- (void)dealloc {
  if (_unmet) ApxCACountUnmet(-1);
  free(_owed);
}

// What was emitted until now was so with the old values.
#define SET(type, name, Name, same)                              \
  -(type)name {                                                  \
    return _##name;                                              \
  }                                                              \
  -(void)set##Name : (type)value {                               \
    type old = _##name;                                          \
    if (same) return;                                            \
    [self _apxStep];                                             \
    id<CAAction> action = ApxLayerWillChange(self, @ #name);     \
    _##name = value;                                             \
    ApxLayerDidChange(self, @ #name, action);                    \
  }
SET(float, birthRate, BirthRate, old == value)
SET(float, lifetime, Lifetime, old == value)
SET(float, velocity, Velocity, old == value)
SET(float, scale, Scale, old == value)
SET(float, spin, Spin, old == value)
SET(CGPoint, emitterPosition, EmitterPosition, CGPointEqualToPoint(old, value))
SET(CGFloat, emitterZPosition, EmitterZPosition, old == value)
SET(CGSize, emitterSize, EmitterSize, CGSizeEqualToSize(old, value))
SET(CGFloat, emitterDepth, EmitterDepth, old == value)
- (BOOL)preservesDepth {
  return _preservesDepth;
}
- (void)setPreservesDepth:(BOOL)on {
  _preservesDepth = on;
  ApxCASetDirty();
}
- (NSArray<CAEmitterCell *> *)emitterCells {
  return _emitterCells;
}
- (void)setEmitterCells:(NSArray<CAEmitterCell *> *)cells {
  [self _apxStep];
  _emitterCells = [cells copy];
  if (_model) return;
  if (cells.count && !_unmet) {
    _unmet = YES;
    ApxCACountUnmet(1);
  }
  if (apx_is_main_thread()) [self _apxMet];
  ApxCASetDirty();
}
- (void)_apxMet {
  [super _apxMet];
  if (!_unmet) return;
  _unmet = NO;
  ApxCACountUnmet(-1);
  if (!gEmitters) gEmitters = [NSHashTable weakObjectsHashTable];
  [gEmitters addObject:self];
}

// ---- "emitterCells.NAME.birthRate" ----
- (CAEmitterCell *)_apxCellIn:(NSString *__strong *)path {
  NSString *left = *path;
  NSArray<CAEmitterCell *> *cells = _emitterCells;
  CAEmitterCell *found = nil;
  while ([left hasPrefix:@"emitterCells."]) {
    left = [left substringFromIndex:13];
    CAEmitterCell *here = nil;
    for (CAEmitterCell *c in cells) {
      if (c.name.length && [left hasPrefix:[c.name stringByAppendingString:@"."]]) here = c;
    }
    if (!here) return nil;
    found = here;
    left = [left substringFromIndex:here.name.length + 1];
    cells = here.emitterCells;
  }
  *path = left;
  return found;
}
- (id)valueForKeyPath:(NSString *)path {
  CAEmitterCell *c = [self _apxCellIn:&path];
  return c ? [c valueForKeyPath:path] : [super valueForKeyPath:path];
}
- (void)setValue:(id)value forKeyPath:(NSString *)path {
  if (_model && !_ownCells && [path hasPrefix:@"emitterCells."]) {
    _emitterCells = [CAEmitterCell _apxCopies:_emitterCells];
    _ownCells = YES;
  }
  CAEmitterCell *c = [self _apxCellIn:&path];
  if (!c) {
    [super setValue:value forKeyPath:path];
    return;
  }
  [self _apxStep];
  [c setValue:value forKeyPath:path];
  if (!_model) ApxCASetDirty();
}

// ---- Birth ----
static double chance(CAEmitterLayer *l) {  // 0..1
  uint64_t z = l->_random += 0x9E3779B97F4A7C15u;
  z = (z ^ z >> 30) * 0xBF58476D1CE4E5B9u;
  z = (z ^ z >> 27) * 0x94D049BB133111EBu;
  return (double)((z ^ z >> 31) >> 11) / 9007199254740992.0;
}
static double around(CAEmitterLayer *l, double mean, double range) { return mean + range * (2 * chance(l) - 1); }

// A place on the emitter's shape, and the direction an emission longitude of 0 has there: along x, up from a line, and
// outwards from the edge of a circle.
static CGPoint placeOn(CAEmitterLayer *l, CAEmitterLayer *look, double *direction, double *z) {
  CGPoint c = look->_emitterPosition;
  CGSize s = look->_emitterSize;
  NSString *shape = look->_emitterShape, *mode = look->_emitterMode;
  BOOL edge = [mode isEqualToString:kCAEmitterLayerOutline] || [mode isEqualToString:kCAEmitterLayerPoints];
  *direction = 0;
  *z = look->_emitterZPosition;
  if ([shape isEqualToString:kCAEmitterLayerLine]) {
    *direction = -M_PI / 2;
    return CGPointMake(c.x + s.width * (chance(l) - 0.5), c.y);
  }
  if ([shape isEqualToString:kCAEmitterLayerRectangle] || [shape isEqualToString:kCAEmitterLayerCuboid]) {
    double u = chance(l) - 0.5, v = chance(l) - 0.5;
    if ([shape isEqualToString:kCAEmitterLayerCuboid]) *z += look->_emitterDepth * (chance(l) - 0.5);
    if ([mode isEqualToString:kCAEmitterLayerPoints]) {
      u = u < 0 ? -0.5 : 0.5, v = v < 0 ? -0.5 : 0.5;
    } else if (edge) {
      double at = chance(l) * (s.width + s.height);
      if (at < s.width) v = v < 0 ? -0.5 : 0.5;
      else u = u < 0 ? -0.5 : 0.5;
    }
    return CGPointMake(c.x + s.width * u, c.y + s.height * v);
  }
  if ([shape isEqualToString:kCAEmitterLayerCircle] || [shape isEqualToString:kCAEmitterLayerSphere]) {
    double angle = 2 * M_PI * chance(l), r = s.width * (edge ? 1 : sqrt(chance(l)));
    if ([shape isEqualToString:kCAEmitterLayerSphere]) {
      double up = 2 * chance(l) - 1;
      if (edge) *z += r * up, r *= sqrt(1 - up * up);
      else *z += up * sqrt(fmax(0, s.width * s.width - r * r));
    }
    *direction = angle;
    return CGPointMake(c.x + r * cos(angle), c.y + r * sin(angle));
  }
  return c;
}
static void give(CAEmitterLayer *l, CAEmitterLayer *look, CAEmitterCell *cell, double at, CGPoint p, double z, double direction) {
  if (l->_particles.count >= MOST) return;
  double life = around(l, cell.lifetime, cell.lifetimeRange) * look->_lifetime;
  if (!(life > 0)) return;
  ApxParticle *n = [ApxParticle new];
  n->_cell = cell;
  n->_born = n->_stepped = at;
  n->_life = life;
  n->_x = p.x, n->_y = p.y, n->_z = z;
  double angle = around(l, direction + cell.emissionLongitude, cell.emissionRange / 2);
  double speed = around(l, cell.velocity, cell.velocityRange) * look->_velocity;
  n->_vz = speed * sin(cell.emissionLatitude);
  speed *= cos(cell.emissionLatitude);
  n->_vx = speed * cos(angle), n->_vy = speed * sin(angle);
  n->_spin = around(l, cell.spin, cell.spinRange) * look->_spin;
  n->_size = around(l, cell.scale, cell.scaleRange) * look->_scale;
  CGFloat c[4] = {1, 1, 1, 1};
  if (cell.color) ApxCGColorGetRGBA(cell.color, c);
  const double range[4] = {cell.redRange, cell.greenRange, cell.blueRange, cell.alphaRange};
  for (int i = 0; i < 4; i++) n->_color[i] = around(l, c[i], range[i]);
  if (cell.emitterCells.count) n->_owed = calloc(cell.emitterCells.count, sizeof(double));
  [l->_particles addObject:n];
}
// The births of one cell between two moments. `zero` is what its beginTime counts from.
static void births(CAEmitterCell *cell, double *owed, double from, double to, double zero, double rate,
                   void (^born)(double at)) {
  double start = zero + cell.beginTime;
  if (!cell.enabled || !(rate > 0)) return;
  if (cell.duration > 0) to = fmin(to, start + cell.duration);
  from = fmax(from, start);
  if (to <= from) return;
  double before = *owed, now = before + rate * (to - from);
  int n = (int)fmin(floor(now), MOST);
  for (int i = 1; i <= n; i++) born(from + (i - before) / rate);
  *owed = now - floor(now);
}
- (void)_apxStep {
  if (_model || !_emitterCells.count || (!_started && !ApxLayerRoot(self)->_isRoot)) return;
  double now = apx_now(), t = ApxLayerTime(self, now);
  CAEmitterLayer *look = (CAEmitterLayer *)ApxLayerForRender(self, now);
  NSArray<CAEmitterCell *> *cells = look->_emitterCells;
  if (_owedCount != cells.count) {
    free(_owed);
    _owed = calloc(_owedCount = cells.count, sizeof(double));
  }
  if (!_started) {
    // It has been emitting since the time of the layer was 0: apps set beginTime to start with an empty screen.
    _started = YES;
    _stepped = 0;
    _random = _seed;
    _particles = [NSMutableArray array];
  }
  double from = fmax(_stepped, t - longest(cells) * look->_lifetime);
  _emits = NO;
  for (NSUInteger i = 0; i < cells.count; i++) {
    CAEmitterCell *c = cells[i];
    births(c, &_owed[i], from, t, 0, c.birthRate * look->_birthRate, ^(double at) {
      double direction, z;
      CGPoint p = placeOn(self, look, &direction, &z);
      give(self, look, c, at, p, z, direction);
    });
    _emits |= c.enabled && c.birthRate * look->_birthRate > 0 && look->_lifetime > 0 &&
              !(c.duration > 0 && t >= c.beginTime + c.duration);
  }
  _stepped = fmax(_stepped, t);
  // Particles that emit: their own are added behind them, and come up here in turn.
  for (NSUInteger i = 0; i < _particles.count; i++) {
    ApxParticle *p = _particles[i];
    if (!p->_owed) continue;
    double until = fmin(t, p->_born + p->_life);
    NSArray<CAEmitterCell *> *own = p->_cell.emitterCells;
    for (NSUInteger j = 0; j < own.count; j++) {
      births(own[j], &p->_owed[j], p->_stepped, until, p->_born, own[j].birthRate * look->_birthRate,
             ^(double at) { give(self, look, own[j], at, placeOf(p, at), depthOf(p, at), 0); });
    }
    p->_stepped = fmax(p->_stepped, until);
  }
  NSIndexSet *dead = [_particles indexesOfObjectsPassingTest:^BOOL(ApxParticle *p, NSUInteger i, BOOL *stop) {
    return t >= p->_born + p->_life;
  }];
  if (dead.count) [_particles removeObjectsAtIndexes:dead];
}

// ---- Drawing ----
// Depth: a layer is drawn flat, and that picture goes where the layer's matrix M puts its plane. So a particle in front of the plane is
// drawn where the line from the eye through it meets the plane. In homogeneous coordinates, without the z that comes out, a point
// is x r1 + y r2 + z r3 + r4 of M's rows; r3 as a sum of the other three says what z adds to x, y and w in the plane.
static CATransform3D depthInPlane(CAEmitterLayer *l) {
  CATransform3D k = CATransform3DIdentity;
  if (!l->_preservesDepth) return k;
  CATransform3D m = ApxLayerDeepToParent(l), flat = m;
  flat.m13 = flat.m23 = flat.m43 = flat.m31 = flat.m32 = flat.m34 = 0;
  flat.m33 = 1;
  double det = m.m11 * (m.m22 * m.m44 - m.m24 * m.m42) - m.m12 * (m.m21 * m.m44 - m.m24 * m.m41) + m.m14 * (m.m21 * m.m42 - m.m22 * m.m41);
  if (fabs(det) < 1e-9) return k;  // seen from its edge: nothing is drawn
  CATransform3D n = CATransform3DInvert(flat);
  k.m31 = m.m31 * n.m11 + m.m32 * n.m21 + m.m34 * n.m41;
  k.m32 = m.m31 * n.m12 + m.m32 * n.m22 + m.m34 * n.m42;
  k.m34 = m.m31 * n.m14 + m.m32 * n.m24 + m.m34 * n.m44;
  return k;
}
- (BOOL)_apxHasOwnContent {
  return _emitterCells.count > 0;
}
- (CGRect)_apxContentReach {
  CAEmitterLayer *model = (CAEmitterLayer *)_model ?: self;
  [model _apxStep];
  double t = ApxLayerTime(model, apx_now());
  CGRect all = self.bounds;
  CATransform3D deep = depthInPlane(self);
  for (ApxParticle *p in model->_particles) {
    CGImageRef image = (__bridge CGImageRef)p->_cell.contents;
    if (!image) continue;
    CGPoint c = placeOf(p, t);
    double k = fabs(sizeOf(p, t)) / (p->_cell.contentsScale ?: 1);
    double r = k * hypot(CGImageGetWidth(image), CGImageGetHeight(image)) / 2, z = depthOf(p, t), w = 1 + z * deep.m34;
    if (w < 1e-3) continue;  // behind the eye
    c = CGPointMake((c.x + z * deep.m31) / w, (c.y + z * deep.m32) / w);
    r /= w;
    all = CGRectUnion(all, CGRectMake(c.x - r, c.y - r, 2 * r, 2 * r));
  }
  return all;
}
// The part of its contents that a cell shows, as premultiplied ARGB, +1.
static cairo_surface_t *pictureOf(CAEmitterCell *cell) {
  id contents = cell.contents;
  if (!contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID()) return NULL;
  cairo_surface_t *s = ApxCGImageGetSurface((__bridge CGImageRef)contents);
  if (!s) return NULL;
  CGRect r = cell.contentsRect;
  double w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
  if (CGRectEqualToRect(r, CGRectMake(0, 0, 1, 1)) && cairo_image_surface_get_format(s) == CAIRO_FORMAT_ARGB32) {
    return cairo_surface_reference(s);
  }
  int pw = (int)lround(w * r.size.width), ph = (int)lround(h * r.size.height);
  if (pw <= 0 || ph <= 0 || pw > 8192 || ph > 8192) return NULL;
  cairo_surface_t *part = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, pw, ph);
  cairo_t *cr = cairo_create(part);
  cairo_set_source_surface(cr, s, -round(w * r.origin.x), -round(h * r.origin.y));
  cairo_paint(cr);
  cairo_destroy(cr);
  cairo_surface_flush(part);
  return part;
}
- (void)_apxDrawContentInCairo:(cairo_t *)cr alpha:(double)alpha {
  CAEmitterLayer *model = (CAEmitterLayer *)_model ?: self;
  [model _apxStep];
  NSArray<ApxParticle *> *particles = model->_particles;
  if (!particles.count) return;
  double t = ApxLayerTime(model, apx_now()), x0, y0, x1, y1;
  cairo_matrix_t c;
  cairo_get_matrix(cr, &c);
  CATransform3D toDevice = CATransform3DMakeAffineTransform((CGAffineTransform){c.xx, c.yx, c.xy, c.yy, c.x0, c.y0});
  cairo_save(cr);
  cairo_identity_matrix(cr);
  cairo_clip_extents(cr, &x0, &y0, &x1, &y1);
  x0 = floor(x0), y0 = floor(y0);
  int w = (int)(ceil(x1) - x0), h = (int)(ceil(y1) - y0);
  if (w > 0 && h > 0) {
    BOOL add = [_renderMode isEqualToString:kCAEmitterLayerAdditive];
    cairo_surface_t *all = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    toDevice = CATransform3DConcat(toDevice, CATransform3DMakeTranslation(-x0, -y0, 0));
    CAEmitterCell *last = nil;
    cairo_surface_t *picture = NULL;
    BOOL turned = [_renderMode isEqualToString:kCAEmitterLayerOldestLast];
    id order = turned ? (id)particles.reverseObjectEnumerator : particles;
    if ([_renderMode isEqualToString:kCAEmitterLayerBackToFront]) {
      order = [particles sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(ApxParticle *a, ApxParticle *b) {
        double y = depthOf(a, t), z = depthOf(b, t);
        return y < z ? NSOrderedAscending : y > z ? NSOrderedDescending : NSOrderedSame;
      }];
    }
    CATransform3D deep = depthInPlane(self);
    for (ApxParticle *p in order) {
      CAEmitterCell *cell = p->_cell;
      double s = t - p->_born, k = sizeOf(p, t) / (cell.contentsScale ?: 1);
      if (s < 0 || k <= 0) continue;
      if (cell != last) {
        if (picture) cairo_surface_destroy(picture);
        picture = pictureOf(cell);
        last = cell;
      }
      if (!picture) continue;
      const double speed[4] = {cell.redSpeed, cell.greenSpeed, cell.blueSpeed, cell.alphaSpeed};
      double color[4];
      for (int i = 0; i < 4; i++) color[i] = fmin(1, fmax(0, p->_color[i] + speed[i] * s));
      if (color[3] <= 0) continue;
      CGPoint at = placeOf(p, t);
      CATransform3D m = CATransform3DMakeTranslation(-cairo_image_surface_get_width(picture) / 2.0,
                                                     -cairo_image_surface_get_height(picture) / 2.0, 0);
      m = CATransform3DConcat(m, CATransform3DMakeScale(k, k, 1));
      m = CATransform3DConcat(m, CATransform3DMakeRotation(p->_spin * s, 0, 0, 1));
      double z = depthOf(p, t);
      if (1 + z * deep.m34 < 1e-3) continue;  // behind the eye
      m = CATransform3DConcat(m, CATransform3DMakeTranslation(at.x, at.y, z));
      m = CATransform3DConcat(CATransform3DConcat(m, deep), toDevice);
      m.m13 = m.m23 = m.m43 = m.m31 = m.m32 = m.m34 = 0;
      m.m33 = 1;
      ApxCAPaintThrough(picture, all, m, color, add);
    }
    if (picture) cairo_surface_destroy(picture);
    if (add) cairo_set_operator(cr, CAIRO_OPERATOR_ADD);
    cairo_set_source_surface(cr, all, x0, y0);
    cairo_paint_with_alpha(cr, alpha);
    cairo_surface_destroy(all);
  }
  cairo_restore(cr);
}

int ApxEmittersState(void) {
  int state = 0;
  for (CAEmitterLayer *l in gEmitters.allObjects) {
    if (!ApxLayerRoot(l)->_isRoot) continue;
    [l _apxStep];
    BOOL shown = YES;
    for (CALayer *up = l; up; up = up->_superlayer) shown &= !up->_v.hidden && up->_v.speed != 0;
    if (!shown) continue;
    if (l->_emits) state = MAX(state, 1);
    else if (l->_particles.count) state = 2;
  }
  return state;
}
@end
