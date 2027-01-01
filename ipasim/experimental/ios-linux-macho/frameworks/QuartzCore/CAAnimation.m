#import "QuartzCore_Private.h"
#include <math.h>

CAAnimationCalculationMode const kCAAnimationLinear = @"linear", kCAAnimationDiscrete = @"discrete",
                                 kCAAnimationPaced = @"paced", kCAAnimationCubic = @"cubic",
                                 kCAAnimationCubicPaced = @"cubicPaced";
CAAnimationRotationMode const kCAAnimationRotateAuto = @"auto", kCAAnimationRotateAutoReverse = @"autoReverse";
CATransitionType const kCATransitionFade = @"fade", kCATransitionMoveIn = @"moveIn", kCATransitionPush = @"push",
                       kCATransitionReveal = @"reveal";
CATransitionSubtype const kCATransitionFromRight = @"fromRight", kCATransitionFromLeft = @"fromLeft",
                          kCATransitionFromTop = @"fromTop", kCATransitionFromBottom = @"fromBottom";
CAValueFunctionName const kCAValueFunctionRotateX = @"rotateX", kCAValueFunctionRotateY = @"rotateY",
                          kCAValueFunctionRotateZ = @"rotateZ", kCAValueFunctionScale = @"scale",
                          kCAValueFunctionScaleX = @"scaleX", kCAValueFunctionScaleY = @"scaleY",
                          kCAValueFunctionScaleZ = @"scaleZ", kCAValueFunctionTranslate = @"translate",
                          kCAValueFunctionTranslateX = @"translateX", kCAValueFunctionTranslateY = @"translateY",
                          kCAValueFunctionTranslateZ = @"translateZ";
const CAFrameRateRange CAFrameRateRangeDefault = {0, 0, 0};
CAFrameRateRange CAFrameRateRangeMake(float minimum, float maximum, float preferred) {
  return (CAFrameRateRange){minimum, maximum, preferred};
}
BOOL CAFrameRateRangeIsEqualToRange(CAFrameRateRange a, CAFrameRateRange b) {
  return a.minimum == b.minimum && a.maximum == b.maximum && a.preferred == b.preferred;
}

@implementation CAAnimation
@synthesize beginTime = _beginTime, duration = _duration, timeOffset = _timeOffset, repeatDuration = _repeatDuration,
            speed = _speed, repeatCount = _repeatCount, autoreverses = _autoreverses, fillMode = _fillMode,
            removedOnCompletion = _removedOnCompletion, timingFunction = _timingFunction, delegate = _delegate,
            preferredFrameRateRange = _frameRange;
+ (instancetype)animation {
  return [[self alloc] init];
}
+ (BOOL)supportsSecureCoding {
  return YES;
}
+ (id)defaultValueForKey:(NSString *)key {
  if ([key isEqualToString:@"speed"]) return @1;
  if ([key isEqualToString:@"removedOnCompletion"]) return @YES;
  if ([key isEqualToString:@"fillMode"]) return kCAFillModeRemoved;
  return nil;
}
- (instancetype)init {
  if ((self = [super init])) {
    _speed = 1;
    _removedOnCompletion = YES;
    _fillMode = kCAFillModeRemoved;
  }
  return self;
}
- (BOOL)shouldArchiveValueForKey:(NSString *)key {
  return YES;
}
- (id)copyWithZone:(NSZone *)zone {
  CAAnimation *c = [[[self class] alloc] init];
  c->_beginTime = _beginTime;
  c->_duration = _duration;
  c->_timeOffset = _timeOffset;
  c->_repeatDuration = _repeatDuration;
  c->_speed = _speed;
  c->_repeatCount = _repeatCount;
  c->_autoreverses = _autoreverses;
  c->_removedOnCompletion = _removedOnCompletion;
  c->_fillMode = _fillMode;
  c->_timingFunction = _timingFunction;
  c->_delegate = _delegate;
  c->_frameRange = _frameRange;
  c->_extra = [_extra mutableCopy];
  c->_apxDone = _apxDone;
  c->_apxClock = _apxClock;
  c->_apxTouchThrough = _apxTouchThrough;
  c->_apxDelay = _apxDelay;
  return c;
}
- (void)runActionForKey:(NSString *)event object:(id)object arguments:(NSDictionary *)dict {
  if ([object isKindOfClass:[CALayer class]]) [(CALayer *)object addAnimation:self forKey:event];
}
- (id)valueForUndefinedKey:(NSString *)key {
  return _extra[key];
}
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {
  if (!_extra) _extra = [NSMutableDictionary dictionary];
  _extra[key] = value;
}
@end

@implementation CAValueFunction {
  NSString *_name;
}
@synthesize name = _name;
+ (instancetype)functionWithName:(CAValueFunctionName)name {
  CAValueFunction *f = [[self alloc] init];
  f->_name = [name copy];
  return f;
}
+ (BOOL)supportsSecureCoding {
  return YES;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) _name = [[coder decodeObjectOfClass:[NSString class] forKey:@"name"] copy];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_name forKey:@"name"];
}
@end

@implementation CAPropertyAnimation
@synthesize keyPath = _keyPath, additive = _additive, cumulative = _cumulative, valueFunction = _valueFunction;
+ (instancetype)animationWithKeyPath:(NSString *)path {
  CAPropertyAnimation *a = [[self alloc] init];
  a.keyPath = path;
  return a;
}
- (id)copyWithZone:(NSZone *)zone {
  CAPropertyAnimation *c = [super copyWithZone:zone];
  c->_keyPath = _keyPath;
  c->_additive = _additive;
  c->_cumulative = _cumulative;
  c->_valueFunction = _valueFunction;
  return c;
}
- (void)runActionForKey:(NSString *)event object:(id)object arguments:(NSDictionary *)dict {
  if (!_keyPath) self.keyPath = event;
  [super runActionForKey:event object:object arguments:dict];
}
@end

@implementation CABasicAnimation
@synthesize fromValue = _fromValue, toValue = _toValue, byValue = _byValue;
- (id)copyWithZone:(NSZone *)zone {
  CABasicAnimation *c = [super copyWithZone:zone];
  c->_fromValue = _fromValue;
  c->_toValue = _toValue;
  c->_byValue = _byValue;
  return c;
}
@end

@implementation CAKeyframeAnimation {
  CGPathRef _path;
}
@synthesize values = _values, keyTimes = _keyTimes, timingFunctions = _timingFunctions,
            calculationMode = _calculationMode, tensionValues = _tensionValues, continuityValues = _continuityValues,
            biasValues = _biasValues, rotationMode = _rotationMode;
- (instancetype)init {
  if ((self = [super init])) _calculationMode = kCAAnimationLinear;
  return self;
}
- (CGPathRef)path {
  return _path;
}
- (void)setPath:(CGPathRef)path {
  CGPathRef copy = path ? CGPathCreateCopy(path) : NULL;
  CGPathRelease(_path);
  _path = copy;
}
- (void)dealloc {
  CGPathRelease(_path);
}
- (id)copyWithZone:(NSZone *)zone {
  CAKeyframeAnimation *c = [super copyWithZone:zone];
  c.path = _path;
  c->_values = _values;
  c->_keyTimes = _keyTimes;
  c->_timingFunctions = _timingFunctions;
  c->_calculationMode = _calculationMode;
  c->_tensionValues = _tensionValues;
  c->_continuityValues = _continuityValues;
  c->_biasValues = _biasValues;
  c->_rotationMode = _rotationMode;
  return c;
}
@end

// How long an oscillator starting one unit away takes to stay within 0.07 % of its rest position.
CFTimeInterval ApxSpringSettling(double mass, double stiffness, double damping, double velocity) {
  if (mass <= 0 || stiffness <= 0 || damping <= 0) return HUGE_VAL;
  double w = sqrt(stiffness / mass), z = damping / (2 * sqrt(stiffness * mass)), rest = 0.000732;
  if (z < 1) {
    double wd = w * sqrt(1 - z * z), k = (z * w - velocity) / wd;
    return log(sqrt(1 + k * k) / rest) / (z * w);
  }
  double lo = 0, hi = 1 / w;
  while ((1 + fabs(w - velocity) * hi) * exp(-w * hi) > rest && hi < 1e4) hi *= 2;
  for (int i = 0; i < 40; i++) {
    double t = (lo + hi) / 2;
    if ((1 + fabs(w - velocity) * t) * exp(-w * t) > rest) lo = t;
    else hi = t;
  }
  return hi;
}

@implementation CASpringAnimation
@synthesize mass = _mass, stiffness = _stiffness, damping = _damping, initialVelocity = _initialVelocity,
            allowsOverdamping = _allowsOverdamping;
- (instancetype)init {
  if ((self = [super init])) {
    _mass = 1;
    _stiffness = 100;
    _damping = 10;
  }
  return self;
}
- (instancetype)initWithPerceptualDuration:(CFTimeInterval)d bounce:(CGFloat)bounce {
  if ((self = [self init])) {
    double w = 2 * M_PI / MAX(d, 1e-3), z = bounce >= 0 ? 1 - MIN(bounce, 0.999) : 1 / (1 + MAX(bounce, -0.999));
    _stiffness = w * w;
    _damping = 2 * z * w;
    _allowsOverdamping = z > 1;
    _duration = self.settlingDuration;
  }
  return self;
}
- (CFTimeInterval)perceptualDuration {
  return 2 * M_PI / sqrt(_stiffness / _mass);
}
- (CGFloat)bounce {
  double z = _damping / (2 * sqrt(_stiffness * _mass));
  return z <= 1 ? 1 - z : 1 / z - 1;
}
- (CFTimeInterval)settlingDuration {
  return ApxSpringSettling(_mass, _stiffness, _damping, _initialVelocity);
}
- (id)copyWithZone:(NSZone *)zone {
  CASpringAnimation *c = [super copyWithZone:zone];
  c->_mass = _mass;
  c->_stiffness = _stiffness;
  c->_damping = _damping;
  c->_initialVelocity = _initialVelocity;
  c->_allowsOverdamping = _allowsOverdamping;
  return c;
}
- (double)_apxValueAt:(double)t {
  double w = sqrt(_stiffness / _mass), z = _damping / (2 * sqrt(_stiffness * _mass)), v = _initialVelocity;
  if (z < 1) {
    double wd = w * sqrt(1 - z * z);
    return 1 - exp(-z * w * t) * (cos(wd * t) + (z * w - v) / wd * sin(wd * t));
  }
  if (z == 1 || !_allowsOverdamping) return 1 - exp(-w * t) * (1 + (w - v) * t);
  double r = w * sqrt(z * z - 1), a = -z * w + r, b = -z * w - r, c1 = (-v - b) / (a - b);
  return 1 - (c1 * exp(a * t) + (1 - c1) * exp(b * t));
}
@end

@implementation CATransition
@synthesize type = _type, subtype = _subtype, startProgress = _startProgress, endProgress = _endProgress;
- (instancetype)init {
  if ((self = [super init])) {
    _type = kCATransitionFade;
    _endProgress = 1;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  CATransition *c = [super copyWithZone:zone];
  c->_type = _type;
  c->_subtype = _subtype;
  c->_startProgress = _startProgress;
  c->_endProgress = _endProgress;
  c->_apxFrom = _apxFrom;
  c->_apxFlip = _apxFlip;
  c->_apxCurl = _apxCurl;
  c->_apxBack = _apxBack;
  return c;
}
@end

@implementation CAAnimationGroup
@synthesize animations = _animations;
- (id)copyWithZone:(NSZone *)zone {
  CAAnimationGroup *c = [super copyWithZone:zone];
  if (_animations) c->_animations = [[NSArray alloc] initWithArray:_animations copyItems:YES];
  return c;
}
@end
