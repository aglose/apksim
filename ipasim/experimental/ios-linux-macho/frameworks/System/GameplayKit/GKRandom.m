// Chance: sources of numbers that can be repeated from their seed, and distributions that shape them.
#import "GameplayKit_Private.h"

@implementation GKRandomSource
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (id)copyWithZone:(NSZone *)zone { return [self.class new]; }
+ (GKRandomSource *)sharedRandom {
  static GKRandomSource *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [GKRandomSource new]; });
  return shared;
}
- (uint32_t)_apxNext { return arc4random(); }  // of the system: it cannot be repeated
- (NSInteger)nextInt { return (int32_t)[self _apxNext]; }
- (NSUInteger)nextIntWithUpperBound:(NSUInteger)bound {
  if (bound < 2) return 0;
  if (bound > UINT32_MAX) return (((uint64_t)[self _apxNext] << 32) | [self _apxNext]) % bound;
  // The first numbers of the range would come up once more than the others: such a value is thrown again.
  uint32_t few = (uint32_t)(-(uint32_t)bound % (uint32_t)bound), v;
  while ((v = [self _apxNext]) < few) {}
  return v % bound;
}
- (float)nextUniform { return [self _apxNext] / (double)UINT32_MAX; }
- (BOOL)nextBool { return [self _apxNext] >> 31; }
- (NSArray *)arrayByShufflingObjectsInArray:(NSArray *)array {
  NSMutableArray *all = [array mutableCopy];
  for (NSUInteger i = all.count; i > 1; i--) [all exchangeObjectAtIndex:i - 1 withObjectAtIndex:[self nextIntWithUpperBound:i]];
  return all;
}
@end

static uint64_t fresh(void) { return (uint64_t)arc4random() << 32 | arc4random(); }

// The published ARC4: a table of 256 bytes mixed by the seed. UNDOCUMENTED: four of its bytes are a number, the highest first.
@implementation GKARC4RandomSource {
  uint8_t _s[256], _i, _j;
}
- (instancetype)init {
  uint8_t bytes[32];
  arc4random_buf(bytes, sizeof bytes);
  return [self initWithSeed:[NSData dataWithBytes:bytes length:sizeof bytes]];
}
- (instancetype)initWithSeed:(NSData *)seed {
  if ((self = [super init])) self.seed = seed;
  return self;
}
- (void)setSeed:(NSData *)seed {
  _seed = [seed copy];
  const uint8_t *key = _seed.bytes;
  NSUInteger n = _seed.length;
  for (int i = 0; i < 256; i++) _s[i] = i;
  _i = _j = 0;
  for (int i = 0, j = 0; i < 256; i++) {
    j = (j + _s[i] + (n ? key[i % n] : 0)) & 255;
    uint8_t t = _s[i];
    _s[i] = _s[j], _s[j] = t;
  }
}
- (uint8_t)_apxByte {
  uint8_t a = _s[++_i], b = _s[_j += a];
  _s[_i] = b, _s[_j] = a;
  return _s[(uint8_t)(a + b)];
}
- (uint32_t)_apxNext {
  uint32_t v = 0;
  for (int i = 0; i < 4; i++) v = v << 8 | [self _apxByte];
  return v;
}
- (void)dropValuesWithCount:(NSUInteger)count { while (count--) [self _apxNext]; }
- (id)copyWithZone:(NSZone *)zone {
  GKARC4RandomSource *c = [(GKARC4RandomSource *)[self.class alloc] initWithSeed:_seed];
  memcpy(c->_s, _s, sizeof _s), c->_i = _i, c->_j = _j;
  return c;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_seed forKey:@"seed"];
  [coder encodeObject:[NSData dataWithBytes:_s length:256] forKey:@"table"];
  [coder encodeInt:_i << 8 | _j forKey:@"place"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self initWithSeed:[coder decodeObjectOfClass:NSData.class forKey:@"seed"] ?: NSData.data])) {
    NSData *table = [coder decodeObjectOfClass:NSData.class forKey:@"table"];
    if (table.length == 256) memcpy(_s, table.bytes, 256);
    int place = [coder decodeIntForKey:@"place"];
    _i = place >> 8, _j = place;
  }
  return self;
}
@end

// Documented to give the numbers of java.util.Random, whose steps its own documentation describes.
@implementation GKLinearCongruentialRandomSource {
  uint64_t _at;
}
static const uint64_t kTimes = 0x5DEECE66DULL, kMask = (1ULL << 48) - 1;
- (instancetype)init { return [self initWithSeed:fresh()]; }
- (instancetype)initWithSeed:(uint64_t)seed {
  if ((self = [super init])) self.seed = seed;
  return self;
}
- (void)setSeed:(uint64_t)seed { _seed = seed, _at = (seed ^ kTimes) & kMask; }
- (uint32_t)_apxBits:(int)bits {
  _at = (_at * kTimes + 0xB) & kMask;
  return (uint32_t)(_at >> (48 - bits));
}
- (uint32_t)_apxNext { return [self _apxBits:32]; }
- (NSUInteger)nextIntWithUpperBound:(NSUInteger)bound {
  if (bound < 1 || bound > INT32_MAX) return [super nextIntWithUpperBound:bound];
  if (!(bound & (bound - 1))) return (uint64_t)bound * [self _apxBits:31] >> 31;
  int64_t v, r;
  do v = [self _apxBits:31], r = v % (int64_t)bound;
  while (v - r + (int64_t)bound - 1 > INT32_MAX);
  return r;
}
- (float)nextUniform { return [self _apxBits:24] / (float)(1 << 24); }
- (BOOL)nextBool { return [self _apxBits:1]; }
- (id)copyWithZone:(NSZone *)zone {
  GKLinearCongruentialRandomSource *c = [(GKLinearCongruentialRandomSource *)[self.class alloc] initWithSeed:_seed];
  c->_at = _at;
  return c;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeInt64:_seed forKey:@"seed"], [coder encodeInt64:_at forKey:@"at"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self initWithSeed:[coder decodeInt64ForKey:@"seed"]])) _at = [coder decodeInt64ForKey:@"at"] & kMask;
  return self;
}
@end

// The published 64-bit variant. UNDOCUMENTED: the upper half of a value is the number.
@implementation GKMersenneTwisterRandomSource {
  uint64_t _t[312];
  int _at;
}
- (instancetype)init { return [self initWithSeed:fresh()]; }
- (instancetype)initWithSeed:(uint64_t)seed {
  if ((self = [super init])) self.seed = seed;
  return self;
}
- (void)setSeed:(uint64_t)seed {
  _seed = seed;
  _t[0] = seed;
  for (int i = 1; i < 312; i++) _t[i] = 6364136223846793005ULL * (_t[i - 1] ^ _t[i - 1] >> 62) + i;
  _at = 312;
}
- (uint32_t)_apxNext {
  if (_at >= 312) {
    for (int i = 0; i < 312; i++) {
      uint64_t x = (_t[i] & 0xFFFFFFFF80000000ULL) | (_t[(i + 1) % 312] & 0x7FFFFFFFULL);
      _t[i] = _t[(i + 156) % 312] ^ x >> 1 ^ (x & 1 ? 0xB5026F5AA96619E9ULL : 0);
    }
    _at = 0;
  }
  uint64_t x = _t[_at++];
  x ^= x >> 29 & 0x5555555555555555ULL;
  x ^= x << 17 & 0x71D67FFFEDA60000ULL;
  x ^= x << 37 & 0xFFF7EEE000000000ULL;
  return (uint32_t)((x ^ x >> 43) >> 32);
}
- (id)copyWithZone:(NSZone *)zone {
  GKMersenneTwisterRandomSource *c = [(GKMersenneTwisterRandomSource *)[self.class alloc] initWithSeed:_seed];
  memcpy(c->_t, _t, sizeof _t), c->_at = _at;
  return c;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInt64:_seed forKey:@"seed"];
  [coder encodeObject:[NSData dataWithBytes:_t length:sizeof _t] forKey:@"table"];
  [coder encodeInt:_at forKey:@"at"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self initWithSeed:[coder decodeInt64ForKey:@"seed"]])) {
    NSData *table = [coder decodeObjectOfClass:NSData.class forKey:@"table"];
    if (table.length == sizeof _t) memcpy(_t, table.bytes, sizeof _t), _at = MAX(0, MIN(312, [coder decodeIntForKey:@"at"]));
  }
  return self;
}
@end

// ---- Distributions ----
@implementation GKRandomDistribution {
 @package
  id<GKRandom> _source;
}
- (instancetype)initWithRandomSource:(id<GKRandom>)source lowestValue:(NSInteger)low highestValue:(NSInteger)high {
  if ((self = [super init])) {
    _source = source ?: [GKARC4RandomSource new];
    _lowestValue = MIN(low, high), _highestValue = MAX(low, high);
  }
  return self;
}
+ (instancetype)distributionWithLowestValue:(NSInteger)low highestValue:(NSInteger)high { return [[self alloc] initWithRandomSource:nil lowestValue:low highestValue:high]; }
+ (instancetype)distributionForDieWithSideCount:(NSInteger)sides { return [self distributionWithLowestValue:1 highestValue:MAX(1, sides)]; }
+ (instancetype)d6 { return [self distributionForDieWithSideCount:6]; }
+ (instancetype)d20 { return [self distributionForDieWithSideCount:20]; }
- (NSUInteger)numberOfPossibleOutcomes { return (NSUInteger)(_highestValue - _lowestValue) + 1; }
- (NSInteger)_apxUpTo:(NSInteger)high { return _lowestValue + (NSInteger)[_source nextIntWithUpperBound:(NSUInteger)(high - _lowestValue) + 1]; }
- (NSInteger)nextInt { return [self _apxUpTo:_highestValue]; }
- (NSUInteger)nextIntWithUpperBound:(NSUInteger)bound {
  NSInteger high = bound > NSIntegerMax ? _highestValue : MIN(_highestValue, (NSInteger)bound - 1);
  return high < _lowestValue ? 0 : MAX(0, [self _apxUpTo:high]);
}
- (float)nextUniform { return _highestValue ? (double)[self nextInt] / _highestValue : [_source nextUniform]; }
- (BOOL)nextBool { return [_source nextBool]; }
@end

@implementation GKGaussianDistribution
- (instancetype)initWithRandomSource:(id<GKRandom>)source lowestValue:(NSInteger)low highestValue:(NSInteger)high {
  if ((self = [super initWithRandomSource:source lowestValue:low highestValue:high])) _mean = (self.highestValue + self.lowestValue) / 2.f, _deviation = (self.highestValue - self.lowestValue) / 6.f;
  return self;
}
- (instancetype)initWithRandomSource:(id<GKRandom>)source mean:(float)mean deviation:(float)deviation {
  deviation = fabsf(deviation);
  if ((self = [super initWithRandomSource:source lowestValue:(NSInteger)floor(mean - 3 * deviation) highestValue:(NSInteger)ceil(mean + 3 * deviation)])) _mean = mean, _deviation = deviation;
  return self;
}
// Two uniform values make a normal one (Box and Muller); what is farther than three deviations away is thrown again.
- (double)_apxValue {
  double z = 0;
  for (int i = 0; i < 100; i++) {
    double u = MAX(1e-9, [_source nextUniform]), v = [_source nextUniform];
    z = sqrt(-2 * log(u)) * cos(2 * M_PI * v);
    if (fabs(z) <= 3) break;
    z = 0;
  }
  return _mean + z * _deviation;
}
- (NSInteger)nextInt { return MAX(self.lowestValue, MIN(self.highestValue, (NSInteger)llround([self _apxValue]))); }
- (NSUInteger)nextIntWithUpperBound:(NSUInteger)bound {
  if (bound <= (NSUInteger)MAX(0, self.lowestValue)) return 0;
  for (int i = 0; i < 100; i++) {
    NSInteger v = [self nextInt];
    if (v >= 0 && (NSUInteger)v < bound) return v;
  }
  return MAX(0, MIN((NSInteger)bound - 1, self.lowestValue));
}
- (float)nextUniform { return self.highestValue ? [self _apxValue] / self.highestValue : 0; }
- (BOOL)nextBool { return [self _apxValue] > _mean; }
@end

// All values in a random order, then all again. At most this many are kept; a wider range is cut into as many parts.
enum { kMostKept = 1 << 16 };
@implementation GKShuffledDistribution {
  NSMutableArray<NSNumber *> *_left;
  NSNumber *_last;
}
- (NSInteger)nextInt {
  NSUInteger all = self.numberOfPossibleOutcomes, parts = all && all < kMostKept ? all : kMostKept;
  if (!_left.count) {
    _left = [NSMutableArray new];
    for (NSUInteger i = 0; i < parts; i++) [_left addObject:@(i)];
  }
  NSUInteger i = [_source nextIntWithUpperBound:_left.count];
  if (_left.count > 1 && [_left[i] isEqual:_last]) i = (i + 1) % _left.count;  // not twice in a row, where two rounds meet
  _last = _left[i];
  [_left removeObjectAtIndex:i];
  NSUInteger size = parts == all ? 1 : (all ?: NSUIntegerMax) / parts;
  return self.lowestValue + (NSInteger)(_last.unsignedIntegerValue * size + (size > 1 ? [_source nextIntWithUpperBound:size] : 0));
}
- (NSUInteger)nextIntWithUpperBound:(NSUInteger)bound {
  if (bound <= (NSUInteger)MAX(0, self.lowestValue)) return 0;
  for (NSUInteger i = 0; i < kMostKept * 2; i++) {
    NSInteger v = [self nextInt];
    if (v >= 0 && (NSUInteger)v < bound) return v;
  }
  return 0;
}
- (BOOL)nextBool { return ([self nextInt] - self.lowestValue) * 2 >= (NSInteger)self.numberOfPossibleOutcomes; }
@end
