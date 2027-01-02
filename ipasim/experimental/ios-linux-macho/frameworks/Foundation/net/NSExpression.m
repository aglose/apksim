#import "Predicate_Private.h"
#include <math.h>

@implementation NSExpression {
  NSExpressionType _type;
  id _constant;             // the constant, or an aggregate's NSArray of expressions
  NSString *_name;          // key path, function ("sum:") or variable
  NSExpression *_operand, *_second, *_third;
  NSArray *_arguments;
  NSPredicate *_predicate;
  id (^_block)(id, NSArray *, NSMutableDictionary *);
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithExpressionType:(NSExpressionType)type {
  if ((self = [super init])) _type = type;
  return self;
}
- (instancetype)init { return [self initWithExpressionType:NSConstantValueExpressionType]; }
static NSExpression *make(NSExpressionType type, NSString *name, NSExpression *operand, NSArray *arguments) {
  NSExpression *e = [[NSExpression alloc] initWithExpressionType:type];
  e->_name = [name copy];
  e->_operand = operand;
  e->_arguments = [arguments copy];
  return e;
}
+ (NSExpression *)expressionWithFormat:(NSString *)f argumentArray:(NSArray *)a {
  return APXParseExpression(f, &(APXArguments){.array = a ?: @[]});
}
+ (NSExpression *)expressionWithFormat:(NSString *)f arguments:(va_list)list {
  va_list copy;
  va_copy(copy, list);
  NSExpression *e = APXParseExpression(f, &(APXArguments){.list = &copy});
  va_end(copy);
  return e;
}
+ (NSExpression *)expressionWithFormat:(NSString *)f, ... {
  va_list list;
  va_start(list, f);
  NSExpression *e = [self expressionWithFormat:f arguments:list];
  va_end(list);
  return e;
}
+ (NSExpression *)expressionForConstantValue:(id)v {
  NSExpression *e = make(NSConstantValueExpressionType, nil, nil, nil);
  e->_constant = v;
  return e;
}
+ (NSExpression *)expressionForEvaluatedObject { return make(NSEvaluatedObjectExpressionType, nil, nil, nil); }
+ (NSExpression *)expressionForVariable:(NSString *)name { return make(NSVariableExpressionType, name, nil, nil); }
+ (NSExpression *)expressionForKeyPath:(NSString *)path { return make(NSKeyPathExpressionType, path, nil, nil); }
+ (NSExpression *)_apxKeyPath:(NSString *)path of:(NSExpression *)operand {
  if (operand->_type == NSEvaluatedObjectExpressionType) operand = nil;
  if (operand && operand->_type == NSKeyPathExpressionType && !operand->_operand)
    return [self expressionForKeyPath:[NSString stringWithFormat:@"%@.%@", operand->_name, path]];
  return make(NSKeyPathExpressionType, path, operand, nil);
}
+ (NSExpression *)expressionForFunction:(NSString *)name arguments:(NSArray *)a { return make(NSFunctionExpressionType, name, nil, a ?: @[]); }
+ (NSExpression *)expressionForFunction:(NSExpression *)target selectorName:(NSString *)name arguments:(NSArray *)a {
  return make(NSFunctionExpressionType, name, target, a ?: @[]);
}
static NSExpression *pair(NSExpressionType type, NSExpression *a, NSExpression *b) {
  NSExpression *e = make(type, nil, a, nil);
  e->_second = b;
  return e;
}
+ (NSExpression *)expressionForUnionSet:(NSExpression *)a with:(NSExpression *)b { return pair(NSUnionSetExpressionType, a, b); }
+ (NSExpression *)expressionForIntersectSet:(NSExpression *)a with:(NSExpression *)b { return pair(NSIntersectSetExpressionType, a, b); }
+ (NSExpression *)expressionForMinusSet:(NSExpression *)a with:(NSExpression *)b { return pair(NSMinusSetExpressionType, a, b); }
+ (NSExpression *)expressionForSubquery:(NSExpression *)collection usingIteratorVariable:(NSString *)v predicate:(NSPredicate *)p {
  NSExpression *e = make(NSSubqueryExpressionType, v, collection, nil);
  e->_predicate = p;
  return e;
}
+ (NSExpression *)expressionForConditional:(NSPredicate *)p trueExpression:(NSExpression *)a falseExpression:(NSExpression *)b {
  NSExpression *e = pair(NSConditionalExpressionType, nil, a);
  e->_third = b;
  e->_predicate = p;
  return e;
}
+ (NSExpression *)expressionForAnyKey { return make(NSAnyKeyExpressionType, nil, nil, nil); }
+ (NSExpression *)expressionForAggregate:(NSArray *)all {
  NSExpression *e = make(NSAggregateExpressionType, nil, nil, nil);
  e->_constant = [all copy];
  return e;
}
+ (NSExpression *)expressionForBlock:(id (^)(id, NSArray<NSExpression *> *, NSMutableDictionary *))block arguments:(NSArray *)a {
  NSExpression *e = make(NSBlockExpressionType, nil, nil, a);
  e->_block = [block copy];
  return e;
}

- (NSExpressionType)expressionType { return _type; }
- (id)_apxWrong:(SEL)sel {
  APXRaise(NSInvalidArgumentException, @"*** -[NSExpression %s] is not defined for an expression of type %lu", sel_getName(sel), (unsigned long)_type);
}
- (id)constantValue { return _type == NSConstantValueExpressionType ? _constant : [self _apxWrong:_cmd]; }
- (NSString *)keyPath { return _type == NSKeyPathExpressionType ? _name : [self _apxWrong:_cmd]; }
- (NSString *)function { return _type == NSFunctionExpressionType ? _name : [self _apxWrong:_cmd]; }
- (NSString *)variable { return _type == NSVariableExpressionType || _type == NSSubqueryExpressionType ? _name : [self _apxWrong:_cmd]; }
- (NSExpression *)operand { return _operand ?: _type == NSKeyPathExpressionType ? [NSExpression expressionForEvaluatedObject] : [self _apxWrong:_cmd]; }
- (NSArray *)arguments { return _arguments; }
- (id)collection { return _type == NSAggregateExpressionType ? _constant : _type == NSSubqueryExpressionType ? _operand : [self _apxWrong:_cmd]; }
- (NSPredicate *)predicate { return _predicate ?: [self _apxWrong:_cmd]; }
- (NSExpression *)leftExpression { return _type <= NSMinusSetExpressionType && _second ? _operand : [self _apxWrong:_cmd]; }
- (NSExpression *)rightExpression { return _type <= NSMinusSetExpressionType && _second ? _second : [self _apxWrong:_cmd]; }
- (NSExpression *)trueExpression { return _type == NSConditionalExpressionType ? _second : [self _apxWrong:_cmd]; }
- (NSExpression *)falseExpression { return _type == NSConditionalExpressionType ? _third : [self _apxWrong:_cmd]; }
- (id (^)(id, NSArray<NSExpression *> *, NSMutableDictionary *))expressionBlock { return _block; }
- (void)allowEvaluation {}
- (id)copyWithZone:(NSZone *)zone { return self; }

// ---- Values ----
- (id)expressionValueWithObject:(id)object context:(NSMutableDictionary *)context { return [self _apxValue:object bindings:context]; }

static BOOL isInteger(NSNumber *n) {
  long long i;
  unsigned long long u;
  double d;
  return ![n isKindOfClass:[NSDecimalNumber class]] && APXNumberValue(n, &i, &u, &d) != 'd';
}
static double real(id v, NSString *function) {
  if (!v || v == NSNull.null) return NAN;
  if (![v respondsToSelector:@selector(doubleValue)])
    APXRaise(NSInvalidArgumentException, @"*** NSExpression: %@ is no number, for the function %@", v, function);
  return [v doubleValue];
}
static id arithmetic(NSString *name, id a, id b) {
  if (!a || !b || a == NSNull.null || b == NSNull.null) return nil;
  double x = real(a, name), y = real(b, name);
  BOOL whole = [a isKindOfClass:[NSNumber class]] && [b isKindOfClass:[NSNumber class]] && isInteger(a) && isInteger(b);
  long long i = whole ? [a longLongValue] : 0, j = whole ? [b longLongValue] : 0, r;
  unichar op = [name characterAtIndex:0];
  if (op == 'a') return whole && !__builtin_add_overflow(i, j, &r) ? @(r) : @(x + y);                                // add:to:
  if (op == 'f') return whole && !__builtin_sub_overflow(i, j, &r) ? @(r) : @(x - y);                                // from:subtract:
  if ([name hasPrefix:@"mu"]) return whole && !__builtin_mul_overflow(i, j, &r) ? @(r) : @(x * y);                   // multiply:by:
  if (op == 'd') return whole && j && !(j == -1 && i == LLONG_MIN) ? @(i / j) : @(x / y);                            // divide:by:
  if (op == 'm') return whole && j && j != -1 ? @(i % j) : @(fmod(x, y));                                            // modulus:by:
  return @(pow(x, y));                                                                                                // raise:toPower:
}
static NSArray *members(id c) {
  if ([c isKindOfClass:[NSArray class]]) return c;
  if ([c isKindOfClass:[NSSet class]]) return [c allObjects];
  if ([c isKindOfClass:[NSOrderedSet class]]) return [c array];
  if ([c isKindOfClass:[NSDictionary class]]) return [c allValues];
  return nil;
}
static id statistic(NSString *name, NSArray *all) {
  NSUInteger n = all.count;
  if ([name isEqualToString:@"count:"]) return @(n);
  if ([name isEqualToString:@"sum:"]) {
    id sum = @0;
    for (id v in all) sum = arithmetic(@"add:to:", sum, v) ?: sum;
    return sum;
  }
  if (!n) return nil;
  if ([name isEqualToString:@"min:"] || [name isEqualToString:@"max:"]) {
    NSComparisonResult want = [name isEqualToString:@"min:"] ? NSOrderedAscending : NSOrderedDescending;
    id best = nil;
    for (id v in all) if (!best || [v compare:best] == want) best = v;
    return best;
  }
  double sum = 0, squares = 0;
  for (id v in all) sum += real(v, name);
  if ([name isEqualToString:@"average:"]) return @(sum / n);
  for (id v in all) squares += pow(real(v, name) - sum / n, 2);
  if ([name isEqualToString:@"stddev:"]) return @(sqrt(squares / n));
  NSArray *sorted = [all sortedArrayUsingSelector:@selector(compare:)];
  if ([name isEqualToString:@"median:"]) return n % 2 ? sorted[n / 2] : @((real(sorted[n / 2 - 1], name) + real(sorted[n / 2], name)) / 2);
  NSCountedSet *counts = [[NSCountedSet alloc] initWithArray:all];  // mode:
  NSUInteger most = 0;
  for (id v in counts) most = MAX(most, [counts countForObject:v]);
  NSMutableArray *modes = [NSMutableArray array];
  for (id v in counts) if ([counts countForObject:v] == most) [modes addObject:v];
  return modes;
}
static id cast(id v, NSString *type) {
  if ([type isEqualToString:@"NSDate"]) return [v isKindOfClass:[NSNumber class]] ? [NSDate dateWithTimeIntervalSinceReferenceDate:[v doubleValue]] : v;
  if ([type isEqualToString:@"NSString"]) return [v description];
  if ([type isEqualToString:@"NSNumber"] || [type isEqualToString:@"NSDecimalNumber"]) {
    if ([v isKindOfClass:[NSDate class]]) return @([v timeIntervalSinceReferenceDate]);
    return [v isKindOfClass:[NSString class]] ? @([v doubleValue]) : v;
  }
  if ([type isEqualToString:@"NSURL"]) return [v isKindOfClass:[NSString class]] ? [NSURL URLWithString:v] : v;
  if ([type isEqualToString:@"NSUUID"]) return [v isKindOfClass:[NSString class]] ? [[NSUUID alloc] initWithUUIDString:v] : v;
  return v;
}
- (id)_apxCall:(NSArray *)v on:(id)target {  // only the functions NSExpression documents: any other selector is refused, as by iOS 15.2 on
  NSString *f = _name;
  id a = v.firstObject == NSNull.null ? nil : v.firstObject, b = v.count > 1 && v[1] != NSNull.null ? v[1] : nil;
  static NSSet *statistics, *two;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    statistics = [NSSet setWithObjects:@"sum:", @"count:", @"min:", @"max:", @"average:", @"median:", @"mode:", @"stddev:", nil];
    two = [NSSet setWithObjects:@"add:to:", @"from:subtract:", @"multiply:by:", @"divide:by:", @"modulus:by:", @"raise:toPower:", nil];
  });
  if ([statistics containsObject:f]) return statistic(f, v.count == 1 && (members(a) || !a) ? members(a) ?: @[] : v);
  if ([two containsObject:f]) return arithmetic(f, a, b);
  static const struct { const char *name; double (*f)(double); } one[] = {{"sqrt:", sqrt}, {"log:", log10}, {"ln:", log}, {"exp:", exp},
      {"floor:", floor}, {"ceiling:", ceil}, {"abs:", fabs}, {"trunc:", trunc}};
  for (size_t i = 0; i < sizeof one / sizeof *one; i++) {
    if (strcmp(f.UTF8String, one[i].name)) continue;
    double x = one[i].f(real(a, f));
    return !a ? nil : i >= 4 && [a isKindOfClass:[NSNumber class]] && isInteger(a) && fabs(x) < 9e18 ? @((long long)x) : @(x);
  }
  if ([f isEqualToString:@"uppercase:"]) return [a uppercaseString];
  if ([f isEqualToString:@"lowercase:"]) return [a lowercaseString];
  if ([f isEqualToString:@"length:"]) return @([a length]);
  if ([f isEqualToString:@"now"]) return [NSDate date];
  if ([f isEqualToString:@"random"]) return @(arc4random() / 4294967296.0);
  if ([f isEqualToString:@"random:"]) return a && [a longLongValue] > 0 ? @(arc4random_uniform([a unsignedIntValue])) : @0;
  if ([f isEqualToString:@"bitwiseAnd:with:"]) return @([a longLongValue] & [b longLongValue]);
  if ([f isEqualToString:@"bitwiseOr:with:"]) return @([a longLongValue] | [b longLongValue]);
  if ([f isEqualToString:@"bitwiseXor:with:"]) return @([a longLongValue] ^ [b longLongValue]);
  if ([f isEqualToString:@"leftshift:by:"]) return @((long long)([a unsignedLongLongValue] << ([b unsignedIntValue] & 63)));
  if ([f isEqualToString:@"rightshift:by:"]) return @([a longLongValue] >> ([b unsignedIntValue] & 63));
  if ([f isEqualToString:@"onesComplement:"]) return @(~[a longLongValue]);
  if ([f isEqualToString:@"noindex:"]) return a;
  if ([f isEqualToString:@"castObject:toType:"]) return cast(a, b);
  if ([f isEqualToString:@"objectFrom:withIndex:"]) {
    if ([a isKindOfClass:[NSDictionary class]]) return b ? a[b] : nil;
    NSArray *all = members(a);
    if ([b isEqual:@"FIRST"]) return all.firstObject;
    if ([b isEqual:@"LAST"]) return all.lastObject;
    if ([b isEqual:@"SIZE"]) return @(all.count);
    NSUInteger i = [b unsignedLongValue];
    return i < all.count ? all[i] : nil;
  }
  if ([f isEqualToString:@"valueForKey:"] || [f isEqualToString:@"valueForKeyPath:"]) return [target valueForKeyPath:a];
  APXRaise(NSInvalidArgumentException, @"Unable to parse function name '%@' into supported selector (%@)", f, f);
}

- (id)_apxValue:(id)object bindings:(NSDictionary *)bindings {
  switch (_type) {
    case NSConstantValueExpressionType: return _constant;
    case NSEvaluatedObjectExpressionType: return object;
    case NSVariableExpressionType: {
      if ([_name isEqualToString:@"SELF"]) return object;
      id v = bindings[_name];
      if (!v) APXRaise(NSInvalidArgumentException, @"Can't get value for '%@' in bindings %@.", _name, bindings);
      return v == NSNull.null ? nil : v;
    }
    case NSKeyPathExpressionType: return [(_operand ? [_operand _apxValue:object bindings:bindings] : object) valueForKeyPath:_name];
    case NSFunctionExpressionType: case NSBlockExpressionType: {
      if (_block) return _block(object, _arguments, [bindings mutableCopy]);
      NSMutableArray *v = [NSMutableArray array];
      for (NSExpression *e in _arguments) [v addObject:[e _apxValue:object bindings:bindings] ?: NSNull.null];
      return [self _apxCall:v on:[_operand _apxValue:object bindings:bindings]];
    }
    case NSAggregateExpressionType: {
      NSMutableArray *v = [NSMutableArray array];
      for (id e in _constant) [v addObject:([e isKindOfClass:[NSExpression class]] ? [e _apxValue:object bindings:bindings] : e) ?: NSNull.null];
      return v;
    }
    case NSSubqueryExpressionType: {
      NSMutableArray *found = [NSMutableArray array];
      NSMutableDictionary *inner = [NSMutableDictionary dictionaryWithDictionary:bindings ?: @{}];
      for (id item in members([_operand _apxValue:object bindings:bindings])) {
        inner[_name] = item;
        if ([_predicate _apxEvaluate:object bindings:inner]) [found addObject:item];
      }
      return found;
    }
    case NSConditionalExpressionType: return [[_predicate _apxEvaluate:object bindings:bindings] ? _second : _third _apxValue:object bindings:bindings];
    case NSUnionSetExpressionType: case NSIntersectSetExpressionType: case NSMinusSetExpressionType: {
      NSMutableSet *s = [NSMutableSet setWithArray:members([_operand _apxValue:object bindings:bindings]) ?: @[]];
      NSSet *t = [NSSet setWithArray:members([_second _apxValue:object bindings:bindings]) ?: @[]];
      if (_type == NSUnionSetExpressionType) [s unionSet:t];
      else if (_type == NSMinusSetExpressionType) [s minusSet:t];
      else [s intersectSet:t];
      return s;
    }
    case NSAnyKeyExpressionType: return nil;
  }
  return nil;
}
- (NSExpression *)_apxSubstitute:(NSDictionary *)variables {
  if (_type == NSVariableExpressionType) {
    id v = variables[_name];
    return !v ? self : [v isKindOfClass:[NSExpression class]] ? v : [NSExpression expressionForConstantValue:v == NSNull.null ? nil : v];
  }
  NSExpression *e = make(_type, _name, [_operand _apxSubstitute:variables], nil);
  e->_second = [_second _apxSubstitute:variables];
  e->_third = [_third _apxSubstitute:variables];
  e->_predicate = [_predicate _apxSubstitute:variables];
  e->_block = _block;
  e->_constant = _constant;
  if (_arguments) {
    NSMutableArray *all = [NSMutableArray array];
    for (NSExpression *a in _arguments) [all addObject:[a _apxSubstitute:variables]];
    e->_arguments = all;
  }
  if (_type == NSAggregateExpressionType) {
    NSMutableArray *all = [NSMutableArray array];
    for (id a in _constant) [all addObject:[a isKindOfClass:[NSExpression class]] ? [a _apxSubstitute:variables] : a];
    e->_constant = all;
  }
  return e;
}

// ---- Text ----
static NSString *join(NSArray *all) {
  NSMutableArray *out = [NSMutableArray array];
  for (id e in all) [out addObject:[e description]];
  return [out componentsJoinedByString:@", "];
}
static NSString *literal(id v) {
  if (!v || v == NSNull.null) return @"nil";
  if ([v isKindOfClass:[NSString class]]) {
    NSString *s = [v stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    return [NSString stringWithFormat:@"\"%@\"", [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
  }
  if ([v isKindOfClass:[NSDate class]]) return [NSString stringWithFormat:@"CAST(%@, \"NSDate\")", [NSString stringWithFormat:@"%f", [v timeIntervalSinceReferenceDate]]];
  if ([v isKindOfClass:[NSArray class]] || [v isKindOfClass:[NSSet class]]) {
    NSMutableArray *out = [NSMutableArray array];
    for (id item in v) [out addObject:literal(item)];
    return [NSString stringWithFormat:@"{%@}", [out componentsJoinedByString:@", "]];
  }
  return [v description];
}
- (NSString *)description {
  switch (_type) {
    case NSConstantValueExpressionType: return literal(_constant);
    case NSEvaluatedObjectExpressionType: return @"SELF";
    case NSVariableExpressionType: return [@"$" stringByAppendingString:_name];
    case NSKeyPathExpressionType: return _operand ? [NSString stringWithFormat:@"%@.%@", _operand, _name] : _name;
    case NSAggregateExpressionType: return [NSString stringWithFormat:@"{%@}", join(_constant)];
    case NSSubqueryExpressionType: return [NSString stringWithFormat:@"SUBQUERY(%@, $%@, %@)", _operand, _name, _predicate.predicateFormat];
    case NSConditionalExpressionType: return [NSString stringWithFormat:@"TERNARY(%@, %@, %@)", _predicate.predicateFormat, _second, _third];
    case NSUnionSetExpressionType: return [NSString stringWithFormat:@"%@ UNION %@", _operand, _second];
    case NSIntersectSetExpressionType: return [NSString stringWithFormat:@"%@ INTERSECT %@", _operand, _second];
    case NSMinusSetExpressionType: return [NSString stringWithFormat:@"%@ MINUS %@", _operand, _second];
    case NSBlockExpressionType: return [NSString stringWithFormat:@"BLOCK(%p, %@)", _block, join(_arguments ?: @[])];
    case NSAnyKeyExpressionType: return @"ANYKEY";
    case NSFunctionExpressionType: break;
  }
  static NSDictionary *operators;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    operators = @{@"add:to:" : @"+", @"from:subtract:" : @"-", @"multiply:by:" : @"*", @"divide:by:" : @"/", @"raise:toPower:" : @"**"};
  });
  NSString *op = operators[_name];
  if (op && _arguments.count == 2) {
    NSMutableArray *sides = [NSMutableArray array];
    for (NSExpression *e in _arguments) {
      BOOL nested = e->_type == NSFunctionExpressionType && operators[e->_name];
      [sides addObject:nested ? [NSString stringWithFormat:@"(%@)", e] : e.description];
    }
    return [sides componentsJoinedByString:[NSString stringWithFormat:@" %@ ", op]];
  }
  if ([_name isEqualToString:@"castObject:toType:"]) return [NSString stringWithFormat:@"CAST(%@)", join(_arguments)];
  if ([_name isEqualToString:@"objectFrom:withIndex:"] && _arguments.count == 2) {
    NSExpression *index = _arguments[1];
    BOOL word = index->_type == NSConstantValueExpressionType && [@[@"FIRST", @"LAST", @"SIZE"] containsObject:index->_constant ?: @""];
    return [NSString stringWithFormat:@"%@[%@]", _arguments[0], word ? index->_constant : index];
  }
  NSString *name = [_name hasSuffix:@":"] ? [_name substringToIndex:_name.length - 1] : _name;
  return [NSString stringWithFormat:@"%@(%@)", name, join(_arguments)];
}
- (BOOL)isEqual:(id)o { return o == self || ([o isMemberOfClass:[self class]] && _type == [o expressionType] && !_block && [self.description isEqual:[o description]]); }
- (NSUInteger)hash { return self.description.hash; }

- (void)encodeWithCoder:(NSCoder *)c {
  if (_block) APXRaise(NSInvalidArgumentException, @"NSBlockExpression doesn't support encoding");
  [c encodeInteger:_type forKey:@"NSExpressionType"];
  [c encodeObject:_constant forKey:@"NSConstantValue"];
  [c encodeObject:_name forKey:@"NSName"];
  [c encodeObject:_operand forKey:@"NSOperand"];
  [c encodeObject:_second forKey:@"NSSecond"];
  [c encodeObject:_third forKey:@"NSThird"];
  [c encodeObject:_arguments forKey:@"NSArguments"];
  [c encodeObject:_predicate forKey:@"NSPredicate"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
  Class me = [NSExpression class];
  NSSet *values = [NSSet setWithObjects:me, [NSString class], [NSNumber class], [NSDate class], [NSData class], [NSArray class], [NSSet class],
                                        [NSNull class], [NSURL class], [NSUUID class], nil];
  _type = [c decodeIntegerForKey:@"NSExpressionType"];
  _constant = [c decodeObjectOfClasses:values forKey:@"NSConstantValue"];
  _name = [c decodeObjectOfClass:[NSString class] forKey:@"NSName"];
  _operand = [c decodeObjectOfClass:me forKey:@"NSOperand"];
  _second = [c decodeObjectOfClass:me forKey:@"NSSecond"];
  _third = [c decodeObjectOfClass:me forKey:@"NSThird"];
  _arguments = [c decodeArrayOfObjectsOfClass:me forKey:@"NSArguments"];
  _predicate = [c decodeObjectOfClass:[NSPredicate class] forKey:@"NSPredicate"];
  BOOL named = _type == NSVariableExpressionType || _type == NSKeyPathExpressionType || _type == NSFunctionExpressionType ||
               _type == NSSubqueryExpressionType;
  return (named && !_name) || (_type == NSAggregateExpressionType && ![_constant isKindOfClass:[NSArray class]]) ? nil : self;
}
@end
