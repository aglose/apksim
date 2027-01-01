// Noise: a value for each place in space, from -1 to 1, that is the same for the same seed; and maps of a slice of it.
#import "GameplayKit_Private.h"

typedef double (^Field)(double x, double y, double z);
typedef NSDictionary<NSNumber *, UIColor *> *(^Ramp)(double x, double y, double z);

// ---- Coherent noise: random slopes at the whole numbers, smoothly joined (Perlin's published method) ----
static uint32_t scramble(int32_t x, int32_t y, int32_t z, uint32_t seed) {
  uint32_t h = (uint32_t)x * 0x8DA6B343u ^ (uint32_t)y * 0xD8163841u ^ (uint32_t)z * 0xCB1AB31Fu ^ seed * 0x9E3779B1u;
  h = (h ^ h >> 15) * 0x2C1B3C6Du;
  h = (h ^ h >> 12) * 0x297A2D39u;
  return h ^ h >> 15;
}
static double slope(uint32_t h, double x, double y, double z) {  // along one of the twelve edges of a cube
  double u = (h & 15) < 8 ? x : y, v = (h & 15) < 4 ? y : (h & 15) == 12 || (h & 15) == 14 ? x : z;
  return (h & 1 ? -u : u) + (h & 2 ? -v : v);
}
static int32_t whole(double v) { return v > -2e9 && v < 2e9 ? (int32_t)v : 0; }
static double gradient(double x, double y, double z, uint32_t seed) {
  double fx = floor(x), fy = floor(y), fz = floor(z), dx = x - fx, dy = y - fy, dz = z - fz, all = 0;
  double u = dx * dx * dx * (dx * (dx * 6 - 15) + 10), v = dy * dy * dy * (dy * (dy * 6 - 15) + 10), w = dz * dz * dz * (dz * (dz * 6 - 15) + 10);
  int32_t ix = whole(fx), iy = whole(fy), iz = whole(fz);
  for (int i = 0; i < 8; i++) {
    int a = i & 1, b = i >> 1 & 1, c = i >> 2;
    all += slope(scramble(ix + a, iy + b, iz + c, seed), dx - a, dy - b, dz - c) * (a ? u : 1 - u) * (b ? v : 1 - v) * (c ? w : 1 - w);
  }
  return MAX(-1, MIN(1, all));
}

@interface GKNoiseSource ()
- (Field)_apxField;
@end
@implementation GKNoiseSource
- (Field)_apxField { return ^(double x, double y, double z) { return 0.; }; }
@end
@implementation GKCoherentNoiseSource
- (instancetype)init {
  if ((self = [super init])) _frequency = 1, _octaveCount = 6, _lacunarity = 2;
  return self;
}
// All octaves, `shape` making a value of each; divided by the sum of their strengths, so that it stays between -1 and 1.
- (Field)_apxSum:(double)persistence shape:(double (^)(double))shape {
  double f0 = _frequency, l = _lacunarity;
  int octaves = (int)MAX(1, MIN(30, _octaveCount));
  uint32_t seed = _seed;
  return ^(double x, double y, double z) {
    double all = 0, sum = 0, k = 1, f = f0;
    for (int i = 0; i < octaves; i++, k *= persistence, f *= l) all += k * shape(gradient(x * f, y * f, z * f, seed + i)), sum += fabs(k);
    return sum > 0 ? all / sum : 0;
  };
}
@end
#define FRACTAL(class, made, line) \
  @implementation class \
  - (instancetype)init { return [self initWithFrequency:1 octaveCount:6 persistence:0.5 lacunarity:2 seed:0]; } \
  - (instancetype)initWithFrequency:(double)f octaveCount:(NSInteger)n persistence:(double)p lacunarity:(double)l seed:(int32_t)seed { \
    if ((self = [super init])) self.frequency = f, self.octaveCount = n, self.lacunarity = l, self.seed = seed, _persistence = p; \
    return self; \
  } \
  + (instancetype)made:(double)f octaveCount:(NSInteger)n persistence:(double)p lacunarity:(double)l seed:(int32_t)seed { \
    return [[self alloc] initWithFrequency:f octaveCount:n persistence:p lacunarity:l seed:seed]; \
  } \
  - (Field)_apxField { return [self _apxSum:_persistence shape:^(double v) { return line; }]; } \
  @end
FRACTAL(GKPerlinNoiseSource, perlinNoiseSourceWithFrequency, v)
FRACTAL(GKBillowNoiseSource, billowNoiseSourceWithFrequency, 2 * fabs(v) - 1)
@implementation GKRidgedNoiseSource
- (instancetype)initWithFrequency:(double)f octaveCount:(NSInteger)n lacunarity:(double)l seed:(int32_t)seed {
  if ((self = [super init])) self.frequency = f, self.octaveCount = n, self.lacunarity = l, self.seed = seed;
  return self;
}
+ (instancetype)ridgedNoiseSourceWithFrequency:(double)f octaveCount:(NSInteger)n lacunarity:(double)l seed:(int32_t)seed { return [[self alloc] initWithFrequency:f octaveCount:n lacunarity:l seed:seed]; }
- (Field)_apxField { return [self _apxSum:0.5 shape:^(double v) { double r = 1 - fabs(v); return 2 * r * r - 1; }]; }  // sharp where the noise is zero
@end
@implementation GKVoronoiNoiseSource
- (instancetype)init { return [self initWithFrequency:1 displacement:1 distanceEnabled:NO seed:0]; }
- (instancetype)initWithFrequency:(double)f displacement:(double)d distanceEnabled:(BOOL)on seed:(int32_t)seed {
  if ((self = [super init])) _frequency = f, _displacement = d, _distanceEnabled = on, _seed = seed;
  return self;
}
+ (instancetype)voronoiNoiseWithFrequency:(double)f displacement:(double)d distanceEnabled:(BOOL)on seed:(int32_t)seed { return [[self alloc] initWithFrequency:f displacement:d distanceEnabled:on seed:seed]; }
- (Field)_apxField {
  double f = _frequency, by = _displacement;
  BOOL far = _distanceEnabled;
  uint32_t seed = _seed;
  return ^(double x, double y, double z) {  // one point in each cube of the grid; the nearest one is near by
    x *= f, y *= f, z *= f;
    int32_t ix = whole(floor(x)), iy = whole(floor(y)), iz = whole(floor(z));
    double least = INFINITY, value = 0;
    for (int i = 0; i < 125; i++) {
      int32_t a = ix + i % 5 - 2, b = iy + i / 5 % 5 - 2, c = iz + i / 25 - 2;
      double p = a + scramble(a, b, c, seed) / (double)UINT32_MAX - x, q = b + scramble(a, b, c, seed + 1) / (double)UINT32_MAX - y, r = c + scramble(a, b, c, seed + 2) / (double)UINT32_MAX - z;
      double d = p * p + q * q + r * r;
      if (d < least) least = d, value = scramble(a, b, c, seed + 3) / (double)UINT32_MAX * 2 - 1;
    }
    return value * by + (far ? sqrt(least) : 0);
  };
}
@end
static double shell(double r) {  // 1 on each shell, -1 between two
  double d = r - floor(r);
  return 1 - 4 * MIN(d, 1 - d);
}
#define SHELLS(class, made, radius) \
  @implementation class \
  - (instancetype)initWithFrequency:(double)f { if ((self = [super init])) _frequency = f; return self; } \
  - (instancetype)init { return [self initWithFrequency:1]; } \
  + (instancetype)made:(double)f { return [[self alloc] initWithFrequency:f]; } \
  - (Field)_apxField { double f = _frequency; return ^(double x, double y, double z) { return shell(radius * f); }; } \
  @end
SHELLS(GKCylindersNoiseSource, cylindersNoiseWithFrequency, hypot(x, z))  // UNDOCUMENTED: they stand along the y axis
SHELLS(GKSpheresNoiseSource, spheresNoiseWithFrequency, sqrt(x * x + y * y + z * z))
@implementation GKCheckerboardNoiseSource
- (instancetype)initWithSquareSize:(double)size {
  if ((self = [super init])) _squareSize = size;
  return self;
}
- (instancetype)init { return [self initWithSquareSize:1]; }
+ (instancetype)checkerboardNoiseWithSquareSize:(double)size { return [[self alloc] initWithSquareSize:size]; }
- (Field)_apxField {
  double s = _squareSize ?: 1;
  return ^(double x, double y, double z) { return (whole(floor(x / s)) ^ whole(floor(y / s)) ^ whole(floor(z / s))) & 1 ? -1. : 1.; };
}
@end
@implementation GKConstantNoiseSource
- (instancetype)initWithValue:(double)v {
  if ((self = [super init])) _value = v;
  return self;
}
+ (instancetype)constantNoiseWithValue:(double)v { return [[self alloc] initWithValue:v]; }
- (Field)_apxField {
  double v = _value;
  return ^(double x, double y, double z) { return v; };
}
@end

// ---- Noise that is worked on: each step wraps the field that was there ----
@interface GKNoise () {
 @package
  Field _field;
  Ramp _ramp;
}
@end
@implementation GKNoise
- (instancetype)initWithNoiseSource:(GKNoiseSource *)source gradientColors:(NSDictionary *)colors {
  if ((self = [super init])) {
    _field = [source _apxField] ?: ^(double x, double y, double z) { return 0.; };
    self.gradientColors = colors;
  }
  return self;
}
- (instancetype)initWithNoiseSource:(GKNoiseSource *)source { return [self initWithNoiseSource:source gradientColors:@{@-1: UIColor.blackColor, @1: UIColor.whiteColor}]; }
- (instancetype)init { return [self initWithNoiseSource:[GKConstantNoiseSource new]]; }
+ (instancetype)noiseWithNoiseSource:(GKNoiseSource *)source { return [[self alloc] initWithNoiseSource:source]; }
+ (instancetype)noiseWithNoiseSource:(GKNoiseSource *)source gradientColors:(NSDictionary *)colors { return [[self alloc] initWithNoiseSource:source gradientColors:colors]; }
- (void)setGradientColors:(NSDictionary<NSNumber *, UIColor *> *)colors {
  NSDictionary *c = _gradientColors = [colors copy];
  _ramp = ^(double x, double y, double z) { return c; };
}
static Field fieldOf(GKNoise *n) { return n ? n->_field : ^double(double x, double y, double z) { return 0; }; }  // no noise is a silent one
+ (instancetype)noiseWithComponentNoises:(NSArray<GKNoise *> *)noises selectionNoise:(GKNoise *)selection {
  NSMutableArray *limits = [NSMutableArray new], *blends = [NSMutableArray new];
  for (NSUInteger i = 1; i < noises.count; i++) [limits addObject:@(-1 + 2. * i / noises.count)], [blends addObject:@0];
  return [self noiseWithComponentNoises:noises selectionNoise:selection componentBoundaries:limits boundaryBlendDistances:blends];
}
+ (instancetype)noiseWithComponentNoises:(NSArray<GKNoise *> *)noises selectionNoise:(GKNoise *)selection componentBoundaries:(NSArray<NSNumber *> *)limits boundaryBlendDistances:(NSArray<NSNumber *> *)blends {
  NSUInteger n = noises.count;
  if (!n || limits.count != n - 1 || blends.count != n - 1) [NSException raise:NSInvalidArgumentException format:@"%lu noises need one boundary and one distance less", (unsigned long)n];
  GKNoise *all = [self new];
  NSMutableArray<Field> *fields = [NSMutableArray new];
  NSMutableArray<Ramp> *ramps = [NSMutableArray new];
  for (GKNoise *k in noises) [fields addObject:k->_field], [ramps addObject:k->_ramp];
  Field select = fieldOf(selection);
  NSArray<NSNumber *> *at = [limits copy], *wide = [blends copy];
  all->_field = ^(double x, double y, double z) {
    double s = select(x, y, z), v = fields[0](x, y, z);
    for (NSUInteger i = 0; i + 1 < n; i++) {
      double half = MAX(0, wide[i].doubleValue) / 2, b = at[i].doubleValue;
      if (s < b - half) break;
      double k = half > 0 && s < b + half ? (s - b + half) / (2 * half) : 1;
      v += (fields[i + 1](x, y, z) - v) * k * k * (3 - 2 * k);
    }
    return v;
  };
  all->_ramp = ^(double x, double y, double z) {
    double s = select(x, y, z);
    NSUInteger i = 0;
    while (i + 1 < n && s >= at[i].doubleValue) i++;
    return ramps[i](x, y, z);
  };
  return all;
}
#define EACH(...) Field old = _field; _field = ^double(double x, double y, double z) { double v = old(x, y, z); return __VA_ARGS__; }
- (void)applyAbsoluteValue { EACH(fabs(v)); }
- (void)invert { EACH(-v); }
- (void)raiseToPower:(double)power { EACH(isfinite(pow(v, power)) ? pow(v, power) : 0); }
- (void)clampWithLowerBound:(double)low upperBound:(double)high { EACH(MAX(low, MIN(high, v))); }
#define BOTH(...) Field other = fieldOf(noise); EACH(({ double w = other(x, y, z); __VA_ARGS__; }))
- (void)addWithNoise:(GKNoise *)noise { BOTH(v + w); }
- (void)multiplyWithNoise:(GKNoise *)noise { BOTH(v * w); }
- (void)raiseToPowerWithNoise:(GKNoise *)noise { BOTH(isfinite(pow(v, w)) ? pow(v, w) : 0); }
- (void)maximumWithNoise:(GKNoise *)noise { BOTH(MAX(v, w)); }
- (void)minimumWithNoise:(GKNoise *)noise { BOTH(MIN(v, w)); }
// A curve through the points: each piece leaves a point in the direction from the one before to the one after.
- (void)remapValuesToCurveWithControlPoints:(NSDictionary<NSNumber *, NSNumber *> *)points {
  NSArray<NSNumber *> *keys = [points.allKeys sortedArrayUsingSelector:@selector(compare:)];
  NSUInteger n = keys.count;
  if (!n) return;
  NSMutableData *data = [NSMutableData dataWithLength:n * 2 * sizeof(double)];
  double *p = data.mutableBytes;
  for (NSUInteger i = 0; i < n; i++) p[2 * i] = keys[i].doubleValue, p[2 * i + 1] = points[keys[i]].doubleValue;
  EACH(({
    const double *q = data.bytes;
    NSUInteger i = 0;
    double r;
    while (i < n && q[2 * i] <= v) i++;
    if (!i || i == n) r = q[2 * (i ? n - 1 : 0) + 1];
    else {
      double a = q[2 * i - 1], b = q[2 * i + 1], before = i > 1 ? q[2 * i - 3] : a, after = i + 1 < n ? q[2 * i + 3] : b, t = (v - q[2 * i - 2]) / (q[2 * i] - q[2 * i - 2]);
      r = a + 0.5 * t * (b - before + t * (2 * before - 5 * a + 4 * b - after + t * (3 * (a - b) + after - before)));
    }
    r;
  }));
}
- (void)remapValuesToTerracesWithPeaks:(NSArray<NSNumber *> *)peaks terracesInverted:(BOOL)inverted {
  NSArray<NSNumber *> *at = [peaks sortedArrayUsingSelector:@selector(compare:)];
  NSUInteger n = at.count;
  if (n < 2) return;
  EACH(({
    NSUInteger i = 1;
    while (i + 1 < n && at[i].doubleValue <= v) i++;
    double a = at[i - 1].doubleValue, b = at[i].doubleValue, t = b > a ? MAX(0, MIN(1, (v - a) / (b - a))) : 0;
    a + (b - a) * (inverted ? t * t : 1 - (1 - t) * (1 - t));  // first slow, or first quick
  }));
}
- (void)_apxMove:(void (^)(double *x, double *y, double *z))move {  // where the value of a place comes from
  Field old = _field;
  Ramp ramp = _ramp;
  _field = ^(double x, double y, double z) { move(&x, &y, &z); return old(x, y, z); };
  _ramp = ^(double x, double y, double z) { move(&x, &y, &z); return ramp(x, y, z); };
}
- (void)displaceXWithNoise:(GKNoise *)a yWithNoise:(GKNoise *)b zWithNoise:(GKNoise *)c {
  Field fx = fieldOf(a), fy = fieldOf(b), fz = fieldOf(c);
  [self _apxMove:^(double *x, double *y, double *z) {
    double dx = fx(*x, *y, *z), dy = fy(*x, *y, *z), dz = fz(*x, *y, *z);
    *x += dx, *y += dy, *z += dz;
  }];
}
- (void)applyTurbulenceWithFrequency:(double)f power:(double)power roughness:(int)roughness seed:(int32_t)seed {
  NSMutableArray *by = [NSMutableArray new];
  for (int i = 0; i < 3; i++) {
    GKNoise *n = [GKNoise noiseWithNoiseSource:[GKPerlinNoiseSource perlinNoiseSourceWithFrequency:f octaveCount:roughness persistence:0.5 lacunarity:2 seed:(int32_t)((uint32_t)seed + 101 * i)]];
    [n multiplyWithNoise:[GKNoise noiseWithNoiseSource:[GKConstantNoiseSource constantNoiseWithValue:power]]];
    [by addObject:n];
  }
  [self displaceXWithNoise:by[0] yWithNoise:by[1] zWithNoise:by[2]];
}
- (void)moveBy:(vector_double3)d {
  double dx = d.x, dy = d.y, dz = d.z;
  [self _apxMove:^(double *x, double *y, double *z) { *x -= dx, *y -= dy, *z -= dz; }];
}
- (void)scaleBy:(vector_double3)k {
  double kx = k.x ?: 1, ky = k.y ?: 1, kz = k.z ?: 1;
  [self _apxMove:^(double *x, double *y, double *z) { *x /= kx, *y /= ky, *z /= kz; }];
}
static void turn(double *a, double *b, double by) {
  double c = cos(by), s = sin(by), p = *a, q = *b;
  *a = p * c - q * s, *b = p * s + q * c;
}
- (void)rotateBy:(vector_double3)r {  // about x, then y, then z: so back about z first
  double rx = r.x, ry = r.y, rz = r.z;
  [self _apxMove:^(double *x, double *y, double *z) { turn(x, y, -rz), turn(z, x, -ry), turn(y, z, -rx); }];
}
- (float)valueAtPosition:(vector_float2)p { return _field(p.x, p.y, 0); }
@end

// ---- Maps ----
@implementation GKNoiseMap {
  NSMutableData *_values;  // row by row, the lowest y first
  Ramp _ramp;
}
- (instancetype)initWithNoise:(GKNoise *)noise size:(vector_double2)size origin:(vector_double2)origin sampleCount:(vector_int2)count seamless:(BOOL)seamless {
  if (count.x < 1 || count.y < 1 || (long)count.x * count.y > 1 << 26) [NSException raise:NSInvalidArgumentException format:@"A map cannot have %d by %d values", count.x, count.y];
  if (!(self = [super init])) return nil;
  _size = size, _origin = origin, _sampleCount = count, _seamless = seamless;
  _values = [NSMutableData dataWithLength:(size_t)count.x * count.y * sizeof(float)];
  if (!noise) noise = [GKNoise new];
  _ramp = noise->_ramp;
  float *v = _values.mutableBytes;
  Field f = noise->_field;
  for (int j = 0; j < count.y; j++)
    for (int i = 0; i < count.x; i++) {
      double a = (double)i / count.x, b = (double)j / count.y, x = origin.x + a * size.x, y = origin.y + b * size.y;
      // Without seams: near the end it becomes what lies before the beginning.
      *v++ = !seamless ? f(x, y, 0) : (f(x, y, 0) * (1 - a) + f(x - size.x, y, 0) * a) * (1 - b) + (f(x, y - size.y, 0) * (1 - a) + f(x - size.x, y - size.y, 0) * a) * b;
    }
  return self;
}
- (instancetype)initWithNoise:(GKNoise *)noise { return [self initWithNoise:noise size:(vector_double2){1, 1} origin:(vector_double2){0, 0} sampleCount:(vector_int2){100, 100} seamless:NO]; }
- (instancetype)init { return [self initWithNoise:[GKNoise new]]; }
+ (instancetype)noiseMapWithNoise:(GKNoise *)noise { return [[self alloc] initWithNoise:noise]; }
+ (instancetype)noiseMapWithNoise:(GKNoise *)noise size:(vector_double2)size origin:(vector_double2)origin sampleCount:(vector_int2)count seamless:(BOOL)seamless {
  return [[self alloc] initWithNoise:noise size:size origin:origin sampleCount:count seamless:seamless];
}
- (float *)_apxAt:(vector_int2)p {
  int x = MAX(0, MIN(_sampleCount.x - 1, p.x)), y = MAX(0, MIN(_sampleCount.y - 1, p.y));
  return (float *)_values.mutableBytes + (size_t)y * _sampleCount.x + x;
}
- (float)valueAtPosition:(vector_int2)p { return *[self _apxAt:p]; }
- (void)setValue:(float)v atPosition:(vector_int2)p { if (p.x >= 0 && p.y >= 0 && p.x < _sampleCount.x && p.y < _sampleCount.y) *[self _apxAt:p] = v; }
- (float)interpolatedValueAtPosition:(vector_float2)p {
  double x = _size.x ? (p.x - _origin.x) / _size.x * _sampleCount.x : 0, y = _size.y ? (p.y - _origin.y) / _size.y * _sampleCount.y : 0;
  x = MAX(0, MIN(_sampleCount.x - 1, x)), y = MAX(0, MIN(_sampleCount.y - 1, y));
  int i = x, j = y;
  double u = x - i, v = y - j;
  return ([self valueAtPosition:(vector_int2){i, j}] * (1 - u) + [self valueAtPosition:(vector_int2){i + 1, j}] * u) * (1 - v) +
         ([self valueAtPosition:(vector_int2){i, j + 1}] * (1 - u) + [self valueAtPosition:(vector_int2){i + 1, j + 1}] * u) * v;
}
// For SKTexture: four bytes for each value, coloured as the noise says.
- (NSData *)_apxPixels {
  NSMutableData *data = [NSMutableData dataWithLength:(size_t)_sampleCount.x * _sampleCount.y * 4];
  uint8_t *q = data.mutableBytes;
  const float *v = _values.bytes;
  NSDictionary<NSNumber *, UIColor *> *known = nil;
  double at[64], colour[64][4];
  int n = 0;
  for (int j = 0; j < _sampleCount.y; j++)
    for (int i = 0; i < _sampleCount.x; i++, v++, q += 4) {
      NSDictionary *ramp = _ramp(_origin.x + _size.x * i / _sampleCount.x, _origin.y + _size.y * j / _sampleCount.y, 0);
      if (ramp != known) {
        known = ramp, n = 0;
        for (NSNumber *k in [known.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
          if (n == 64) break;
          CGFloat c[4] = {0};
          [known[k] getRed:c green:c + 1 blue:c + 2 alpha:c + 3];
          for (int m = 0; m < 4; m++) colour[n][m] = c[m];
          at[n++] = k.doubleValue;
        }
      }
      if (!n) continue;
      int k = 0;
      while (k < n && at[k] <= *v) k++;
      int a = k ? k - 1 : 0, b = k < n ? k : n - 1;
      double t = at[b] > at[a] ? (*v - at[a]) / (at[b] - at[a]) : 0, c[4];
      for (int m = 0; m < 4; m++) c[m] = colour[a][m] + (colour[b][m] - colour[a][m]) * t;
      for (int m = 0; m < 3; m++) q[m] = (uint8_t)lround(255 * c[m] * c[3]);
      q[3] = (uint8_t)lround(255 * c[3]);
    }
  return data;
}
@end
