#import "Format_Private.h"
#import "Units.h"

@interface NSUnit () {
 @package
  NSString *_symbol;
}
@end
@interface NSDimension () {
 @package
  NSUnitConverter *_converter;
  const char *_cldr;
}
@end

@implementation NSUnitConverter
- (double)baseUnitValueFromValue:(double)value { return value; }
- (double)valueFromBaseUnitValue:(double)value { return value; }
@end
@implementation NSUnitConverterLinear
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoefficient:(double)coefficient constant:(double)constant {
  if (!(self = [super init])) return nil;
  _coefficient = coefficient, _constant = constant;
  return self;
}
- (instancetype)initWithCoefficient:(double)coefficient { return [self initWithCoefficient:coefficient constant:0]; }
- (instancetype)init { return [self initWithCoefficient:1 constant:0]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithCoefficient:[coder decodeDoubleForKey:@"NS.coefficient"]
                          constant:[coder decodeDoubleForKey:@"NS.constant"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeDouble:_coefficient forKey:@"NS.coefficient"];
  [coder encodeDouble:_constant forKey:@"NS.constant"];
}
- (double)baseUnitValueFromValue:(double)value { return value * _coefficient + _constant; }
- (double)valueFromBaseUnitValue:(double)value { return (value - _constant) / _coefficient; }
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[NSUnitConverterLinear class]]) return NO;
  NSUnitConverterLinear *o = object;
  return o->_coefficient == _coefficient && o->_constant == _constant;
}
- (NSUInteger)hash { return @(_coefficient).hash ^ @(_constant).hash; }
@end

// Fuel: litres for a distance against distance for a volume, one the reciprocal of the other.
@interface NSUnitConverterReciprocal : NSUnitConverter <NSSecureCoding>
@property double reciprocal;
@end
@implementation NSUnitConverterReciprocal
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) _reciprocal = [coder decodeDoubleForKey:@"NS.reciprocal"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeDouble:_reciprocal forKey:@"NS.reciprocal"]; }
- (double)baseUnitValueFromValue:(double)value { return _reciprocal / value; }
- (double)valueFromBaseUnitValue:(double)value { return _reciprocal / value; }
- (BOOL)isEqual:(id)object {
  return [object isKindOfClass:[NSUnitConverterReciprocal class]] &&
         ((NSUnitConverterReciprocal *)object)->_reciprocal == _reciprocal;
}
- (NSUInteger)hash { return @(_reciprocal).hash; }
@end

@implementation NSUnit
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithSymbol:(NSString *)symbol {
  if (!(self = [super init])) return nil;
  _symbol = [symbol copy];
  return self;
}
- (NSString *)symbol { return _symbol; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithSymbol:[coder decodeObjectOfClass:[NSString class] forKey:@"NS.symbol"]];
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_symbol forKey:@"NS.symbol"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)object {
  return object == self ||
         ([object isKindOfClass:[NSUnit class]] && [((NSUnit *)object)->_symbol isEqualToString:_symbol]);
}
- (NSUInteger)hash { return _symbol.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p> %@", [self class], self, _symbol]; }
@end

static const char *name_of(NSDimension *unit);
@implementation NSDimension
- (instancetype)initWithSymbol:(NSString *)symbol converter:(NSUnitConverter *)converter {
  if (!(self = [super initWithSymbol:symbol])) return nil;
  _converter = converter;
  return self;
}
- (instancetype)initWithSymbol:(NSString *)symbol {
  return [self initWithSymbol:symbol converter:[[NSUnitConverterLinear alloc] initWithCoefficient:1]];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  self = [self initWithSymbol:[coder decodeObjectOfClass:[NSString class] forKey:@"NS.symbol"]
                    converter:[coder decodeObjectOfClass:[NSUnitConverter class] forKey:@"NS.converter"]];
  if (self) _cldr = name_of(self);
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [super encodeWithCoder:coder];
  [coder encodeObject:_converter forKey:@"NS.converter"];
}
- (NSUnitConverter *)converter { return _converter; }
+ (instancetype)baseUnit {
  APXRaise(NSInvalidArgumentException, @"*** You must override baseUnit in your class %@ to define its base unit.",
           self);
}
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[NSDimension class]]) return NO;
  NSDimension *o = object;
  return [o->_symbol isEqualToString:_symbol] && [o->_converter isEqual:_converter];
}
- (NSUInteger)hash { return _symbol.hash; }
@end

static NSUnitConverter *converter_for(Class cls, double factor, double constant) {
  if (cls != [NSUnitFuelEfficiency class] || factor == 1)
    return [[NSUnitConverterLinear alloc] initWithCoefficient:factor constant:constant];
  NSUnitConverterReciprocal *r = [NSUnitConverterReciprocal new];
  r.reciprocal = factor;
  return r;
}
static id apx_unit(Class cls, NSString *symbol, double factor, double constant, const char *cldr) {
  NSDimension *unit = [[cls alloc] initWithSymbol:symbol converter:converter_for(cls, factor, constant)];
  unit->_cldr = cldr;
  return unit;
}
#define UNIT(cls, name, symbol, factor, constant, cldr) \
  +(cls *)name { \
    static cls *unit; \
    static dispatch_once_t once; \
    dispatch_once(&once, ^{ unit = apx_unit([cls class], symbol, factor, constant, cldr); }); \
    return unit; \
  }
typedef struct {
  NSString *__unsafe_unretained cls, *__unsafe_unretained symbol;
  double factor, constant;
  const char *cldr;
} NamedUnit;
#include "Units.inc"
// The CLDR name of a unit that equals one of Foundation's. An app's own unit may have the same symbol, but another
// converter.
static const char *name_of(NSDimension *unit) {
  Class cls = [unit class];
  NSString *name = NSStringFromClass(cls);
  for (size_t i = 0; i < sizeof named_units / sizeof *named_units; i++) {
    const NamedUnit *u = &named_units[i];
    if ([u->symbol isEqualToString:unit->_symbol] && [u->cls isEqualToString:name] &&
        [converter_for(cls, u->factor, u->constant) isEqual:unit->_converter])
      return u->cldr;
  }
  BOOL millimoles = cls == [NSUnitConcentrationMass class] && [unit->_symbol isEqualToString:@"mmol/L"];
  return millimoles ? "millimole-per-liter" : NULL;  // whose factor depends on the substance
}

const char *APXUnitName(NSUnit *unit) {
  return [unit isKindOfClass:[NSDimension class]] ? ((NSDimension *)unit)->_cldr : NULL;
}

@implementation NSMeasurement {
  NSUnit *_unit;
  double _value;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithDoubleValue:(double)value unit:(NSUnit *)unit {
  if (!(self = [super init])) return nil;
  _value = value, _unit = [unit copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithDoubleValue:[coder decodeDoubleForKey:@"NS.value"]
                              unit:[coder decodeObjectOfClass:[NSUnit class] forKey:@"NS.unit"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeDouble:_value forKey:@"NS.value"];
  [coder encodeObject:_unit forKey:@"NS.unit"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUnit *)unit { return _unit; }
- (double)doubleValue { return _value; }

// The class whose units convert into each other: the one right under NSDimension.
static Class dimension(NSUnit *unit) {
  if (![unit isKindOfClass:[NSDimension class]]) return Nil;
  Class c = [unit class];
  while ([c superclass] != [NSDimension class] && [c superclass]) c = [c superclass];
  return c;
}
- (BOOL)canBeConvertedToUnit:(NSUnit *)unit {
  Class mine = dimension(_unit);
  return mine ? dimension(unit) == mine : [unit isEqual:_unit];
}
static double base_value(NSMeasurement *m) {
  return [((NSDimension *)m->_unit).converter baseUnitValueFromValue:m->_value];
}
- (NSMeasurement *)measurementByConvertingToUnit:(NSUnit *)unit {
  if ([unit isEqual:_unit]) return [[NSMeasurement alloc] initWithDoubleValue:_value unit:unit];
  if (![self canBeConvertedToUnit:unit])
    APXRaise(NSInvalidArgumentException, @"Cannot convert measurements of differing unit types! self: %@ unit: %@",
             [_unit class], [unit class]);
  return [[NSMeasurement alloc]
      initWithDoubleValue:[((NSDimension *)unit).converter valueFromBaseUnitValue:base_value(self)]
                     unit:unit];
}
- (NSMeasurement *)apx_add:(NSMeasurement *)other sign:(int)sign {
  if ([other->_unit isEqual:_unit])
    return [[NSMeasurement alloc] initWithDoubleValue:_value + sign * other->_value unit:_unit];
  if (![self canBeConvertedToUnit:other->_unit])
    APXRaise(NSInvalidArgumentException, @"Cannot %@ measurements of differing unit types! self: %@ measurement: %@",
             sign > 0 ? @"add" : @"subtract", [_unit class], [other->_unit class]);
  return [[NSMeasurement alloc] initWithDoubleValue:base_value(self) + sign * base_value(other)
                                               unit:[dimension(_unit) baseUnit]];
}
- (NSMeasurement *)measurementByAddingMeasurement:(NSMeasurement *)other { return [self apx_add:other sign:1]; }
- (NSMeasurement *)measurementBySubtractingMeasurement:(NSMeasurement *)other { return [self apx_add:other sign:-1]; }
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[NSMeasurement class]]) return NO;
  NSMeasurement *o = object;
  if ([o->_unit isEqual:_unit]) return o->_value == _value;
  return [self canBeConvertedToUnit:o->_unit] && base_value(self) == base_value(o);
}
- (NSUInteger)hash { return dimension(_unit) ? @(base_value(self)).hash : @(_value).hash; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p> value: %f unit: %@", [self class], self, _value, _unit.symbol];
}
@end
