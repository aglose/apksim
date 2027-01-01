#import "Predicate_Private.h"
#include <objc/message.h>

@interface __APXConstantPredicate : NSPredicate {
 @public
  BOOL _constant;
}
@end
@interface __APXBlockPredicate : NSPredicate {
 @public
  BOOL (^_block)(id, NSDictionary *);
}
@end

@implementation NSPredicate
+ (BOOL)supportsSecureCoding { return YES; }
+ (NSPredicate *)predicateWithFormat:(NSString *)f argumentArray:(NSArray *)a { return APXParsePredicate(f, &(APXArguments){.array = a ?: @[]}); }
+ (NSPredicate *)predicateWithFormat:(NSString *)f arguments:(va_list)list {
  va_list copy;
  va_copy(copy, list);
  NSPredicate *p = APXParsePredicate(f, &(APXArguments){.list = &copy});
  va_end(copy);
  return p;
}
+ (NSPredicate *)predicateWithFormat:(NSString *)f, ... {
  va_list list;
  va_start(list, f);
  NSPredicate *p = [self predicateWithFormat:f arguments:list];
  va_end(list);
  return p;
}
+ (NSPredicate *)predicateWithValue:(BOOL)value {
  __APXConstantPredicate *p = [__APXConstantPredicate new];
  p->_constant = value;
  return p;
}
+ (NSPredicate *)predicateWithBlock:(BOOL (^)(id, NSDictionary<NSString *, id> *))block {
  __APXBlockPredicate *p = [__APXBlockPredicate new];
  p->_block = [block copy];
  return p;
}
- (NSString *)predicateFormat { APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd)); }
- (BOOL)_apxEvaluate:(id)object bindings:(NSDictionary *)bindings { return [self evaluateWithObject:object substitutionVariables:bindings]; }
- (NSPredicate *)_apxSubstitute:(NSDictionary *)variables { return self; }
- (BOOL)_apxIsCompound { return NO; }
- (instancetype)predicateWithSubstitutionVariables:(NSDictionary<NSString *, id> *)v { return (id)[self _apxSubstitute:v ?: @{}]; }
- (BOOL)evaluateWithObject:(id)object { return [self evaluateWithObject:object substitutionVariables:nil]; }
- (BOOL)evaluateWithObject:(id)object substitutionVariables:(NSDictionary<NSString *, id> *)bindings {
  if ([self methodForSelector:@selector(_apxEvaluate:bindings:)] == [NSPredicate instanceMethodForSelector:@selector(_apxEvaluate:bindings:)])
    APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
  return [self _apxEvaluate:object bindings:bindings];
}
- (void)allowEvaluation {}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)description { return self.predicateFormat; }
- (BOOL)isEqual:(id)o { return o == self || ([o isMemberOfClass:[self class]] && [self.predicateFormat isEqualToString:[o predicateFormat]]); }
- (NSUInteger)hash { return self.predicateFormat.hash; }
- (void)encodeWithCoder:(NSCoder *)c {}
- (instancetype)initWithCoder:(NSCoder *)c { return [super init]; }
@end

@implementation __APXConstantPredicate
- (NSString *)predicateFormat { return _constant ? @"TRUEPREDICATE" : @"FALSEPREDICATE"; }
- (BOOL)_apxEvaluate:(id)object bindings:(NSDictionary *)bindings { return _constant; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeBool:_constant forKey:@"NSValue"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _constant = [c decodeBoolForKey:@"NSValue"];
  return self;
}
@end
@implementation __APXBlockPredicate
- (NSString *)predicateFormat { return [NSString stringWithFormat:@"BLOCKPREDICATE(%p)", _block]; }
- (BOOL)_apxEvaluate:(id)object bindings:(NSDictionary *)bindings { return _block(object, bindings); }
- (void)encodeWithCoder:(NSCoder *)c { APXRaise(NSInvalidArgumentException, @"NSBlockPredicate doesn't support encoding"); }
@end

@implementation NSCompoundPredicate {
  NSCompoundPredicateType _type;
  NSArray<NSPredicate *> *_parts;
}
- (instancetype)initWithType:(NSCompoundPredicateType)type subpredicates:(NSArray<NSPredicate *> *)parts {
  if ((self = [super init])) {
    _type = type;
    _parts = [parts copy] ?: @[];
  }
  return self;
}
- (instancetype)init { return [self initWithType:NSAndPredicateType subpredicates:@[]]; }
+ (NSCompoundPredicate *)andPredicateWithSubpredicates:(NSArray<NSPredicate *> *)p { return [[self alloc] initWithType:NSAndPredicateType subpredicates:p]; }
+ (NSCompoundPredicate *)orPredicateWithSubpredicates:(NSArray<NSPredicate *> *)p { return [[self alloc] initWithType:NSOrPredicateType subpredicates:p]; }
+ (NSCompoundPredicate *)notPredicateWithSubpredicate:(NSPredicate *)p { return [[self alloc] initWithType:NSNotPredicateType subpredicates:@[p]]; }
- (NSCompoundPredicateType)compoundPredicateType { return _type; }
- (NSArray *)subpredicates { return _parts; }
- (BOOL)_apxIsCompound { return _type != NSNotPredicateType && _parts.count > 1; }
- (BOOL)_apxEvaluate:(id)object bindings:(NSDictionary *)bindings {
  if (_type == NSNotPredicateType) return ![_parts.firstObject _apxEvaluate:object bindings:bindings];
  for (NSPredicate *p in _parts) if ([p _apxEvaluate:object bindings:bindings] == (_type == NSOrPredicateType)) return _type == NSOrPredicateType;
  return _type == NSAndPredicateType;
}
- (NSPredicate *)_apxSubstitute:(NSDictionary *)variables {
  NSMutableArray *all = [NSMutableArray array];
  for (NSPredicate *p in _parts) [all addObject:[p _apxSubstitute:variables]];
  return [[NSCompoundPredicate alloc] initWithType:_type subpredicates:all];
}
- (NSString *)predicateFormat {
  if (!_parts.count) return _type == NSOrPredicateType ? @"FALSEPREDICATE" : @"TRUEPREDICATE";
  NSMutableArray *all = [NSMutableArray array];
  for (NSPredicate *p in _parts) {
    BOOL same = [p isKindOfClass:[NSCompoundPredicate class]] && ((NSCompoundPredicate *)p)->_type == _type;
    [all addObject:[p _apxIsCompound] && !same ? [NSString stringWithFormat:@"(%@)", p.predicateFormat] : p.predicateFormat];
  }
  if (_type == NSNotPredicateType) return [@"NOT " stringByAppendingString:all[0]];
  return [all componentsJoinedByString:_type == NSAndPredicateType ? @" AND " : @" OR "];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeInteger:_type forKey:@"NSCompoundPredicateType"];
  [c encodeObject:_parts forKey:@"NSSubpredicates"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithType:[c decodeIntegerForKey:@"NSCompoundPredicateType"]
              subpredicates:[c decodeArrayOfObjectsOfClass:[NSPredicate class] forKey:@"NSSubpredicates"]];
}
@end

// ---- Comparisons ----
@interface NSComparisonPredicate ()
@property(atomic) NSArray *_apxCompiled;  // the text of the last pattern and its expression
@end
@implementation NSComparisonPredicate {
  NSExpression *_left, *_right;
  NSComparisonPredicateModifier _modifier;
  NSPredicateOperatorType _type;
  NSComparisonPredicateOptions _options;
  SEL _selector;
}
- (instancetype)initWithLeftExpression:(NSExpression *)l rightExpression:(NSExpression *)r modifier:(NSComparisonPredicateModifier)m
                                  type:(NSPredicateOperatorType)t options:(NSComparisonPredicateOptions)o {
  if ((self = [super init])) {
    _left = l;
    _right = r;
    _modifier = m;
    _type = t;
    _options = o;
  }
  return self;
}
- (instancetype)initWithLeftExpression:(NSExpression *)l rightExpression:(NSExpression *)r customSelector:(SEL)s {
  if ((self = [super init])) {
    _left = l;
    _right = r;
    _type = NSCustomSelectorPredicateOperatorType;
    _selector = s;
  }
  return self;
}
- (instancetype)init {
  return [self initWithLeftExpression:NSExpression.expressionForEvaluatedObject rightExpression:NSExpression.expressionForEvaluatedObject modifier:0
                                 type:NSEqualToPredicateOperatorType options:0];
}
+ (NSComparisonPredicate *)predicateWithLeftExpression:(NSExpression *)l rightExpression:(NSExpression *)r modifier:(NSComparisonPredicateModifier)m
                                                  type:(NSPredicateOperatorType)t options:(NSComparisonPredicateOptions)o {
  return [[self alloc] initWithLeftExpression:l rightExpression:r modifier:m type:t options:o];
}
+ (NSComparisonPredicate *)predicateWithLeftExpression:(NSExpression *)l rightExpression:(NSExpression *)r customSelector:(SEL)s {
  return [[self alloc] initWithLeftExpression:l rightExpression:r customSelector:s];
}
- (NSPredicateOperatorType)predicateOperatorType { return _type; }
- (NSComparisonPredicateModifier)comparisonPredicateModifier { return _modifier; }
- (NSExpression *)leftExpression { return _left; }
- (NSExpression *)rightExpression { return _right; }
- (SEL)customSelector { return _selector; }
- (NSComparisonPredicateOptions)options { return _options; }

static NSStringCompareOptions searchOptions(NSComparisonPredicateOptions o) {
  return (o & NSCaseInsensitivePredicateOption ? NSCaseInsensitiveSearch : 0) | (o & NSDiacriticInsensitivePredicateOption ? NSDiacriticInsensitiveSearch : 0);
}
static BOOL isString(id o) { return [o isKindOfClass:[NSString class]]; }
static BOOL equal(id a, id b, NSComparisonPredicateOptions o) {
  if (a == b) return YES;
  if (!a || !b) return NO;
  if (o & 3 && isString(a) && isString(b)) return [a compare:b options:searchOptions(o)] == NSOrderedSame;
  return [a isEqual:b];
}
static BOOL isCollection(id o) {
  return [o isKindOfClass:[NSArray class]] || [o isKindOfClass:[NSSet class]] || [o isKindOfClass:[NSOrderedSet class]] || [o isKindOfClass:[NSDictionary class]];
}
static BOOL contains(id collection, id x, NSComparisonPredicateOptions o, NSString *name) {
  if (!collection) return NO;
  if (isString(collection)) {
    if (!x) return NO;
    if (!isString(x))
      APXRaise(NSInvalidArgumentException, @"Can't look for value (%@) in string (%@); value is not a string", x, collection);
    return [x length] == 0 ? NO : [collection rangeOfString:x options:searchOptions(o)].length > 0;
  }
  if (!isCollection(collection)) APXRaise(NSInvalidArgumentException, @"Can't use in/contains operator with collection %@ (not a collection)", collection);
  if ([collection isKindOfClass:[NSDictionary class]]) collection = [collection allValues];
  if (!x) x = NSNull.null;
  if (!(o & 3) || !isString(x)) return [collection containsObject:x];
  for (id item in collection) if (equal(item, x, o)) return YES;
  return NO;
}
// LIKE's ? and *, with \ before one that means itself
static NSString *patternOfLike(NSString *pattern) {
  NSMutableString *re = [NSMutableString string];
  for (NSUInteger i = 0; i < pattern.length; i++) {
    unichar c = [pattern characterAtIndex:i];
    if (c == '*') [re appendString:@".*"];
    else if (c == '?') [re appendString:@"."];
    else {
      if (c == '\\' && i + 1 < pattern.length) i++;
      [re appendString:[NSRegularExpression escapedPatternForString:[pattern substringWithRange:NSMakeRange(i, 1)]]];
    }
  }
  return re;
}
- (BOOL)_apxMatches:(NSString *)s pattern:(NSString *)given {
  if (_options & NSDiacriticInsensitivePredicateOption) s = [s stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
  // The same pattern for every object, mostly: its expression is kept. Predicates are used by several threads at once.
  NSArray *compiled = self._apxCompiled;
  if (![compiled.firstObject isEqual:given]) {
    BOOL like = _type == NSLikePredicateOperatorType;
    NSString *pattern = like ? patternOfLike(given) : given;
    if (_options & NSDiacriticInsensitivePredicateOption) pattern = [pattern stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    NSRegularExpressionOptions options = like ? NSRegularExpressionDotMatchesLineSeparators : 0;
    if (_options & NSCaseInsensitivePredicateOption) options |= NSRegularExpressionCaseInsensitive;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"\\A(?:%@)\\z", pattern] options:options error:NULL];
    if (!re) APXRaise(NSInvalidArgumentException, @"Can't do regex matching, reason: (Can't open pattern U_REGEX_RULE_SYNTAX (string %@, pattern %@, "
                                                  @"case %d, canon %d))", s, pattern, (int)(_options & 1), (int)(_options >> 1 & 1));
    self._apxCompiled = compiled = @[ [given copy], re ];
  }
  return [compiled[1] firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil;
}
- (BOOL)_apxCompare:(id)a with:(id)b {
  if (a == NSNull.null) a = nil;
  if (b == NSNull.null) b = nil;
  switch (_type) {
    case NSEqualToPredicateOperatorType: return equal(a, b, _options);
    case NSNotEqualToPredicateOperatorType: return !equal(a, b, _options);
    case NSLessThanPredicateOperatorType: case NSLessThanOrEqualToPredicateOperatorType: case NSGreaterThanPredicateOperatorType:
    case NSGreaterThanOrEqualToPredicateOperatorType: {
      if (!a || !b) return !a && !b && (_type == NSLessThanOrEqualToPredicateOperatorType || _type == NSGreaterThanOrEqualToPredicateOperatorType);
      NSComparisonResult r = _options & 3 && isString(a) && isString(b) ? [a compare:b options:searchOptions(_options)] : [a compare:b];
      return _type == NSLessThanPredicateOperatorType ? r < 0 : _type == NSLessThanOrEqualToPredicateOperatorType ? r <= 0
           : _type == NSGreaterThanPredicateOperatorType ? r > 0 : r >= 0;
    }
    case NSMatchesPredicateOperatorType: case NSLikePredicateOperatorType:
      if (!a || !b) return NO;
      if (!isString(a) || !isString(b)) APXRaise(NSInvalidArgumentException, @"Can't do regex matching on object %@.", isString(a) ? b : a);
      return [self _apxMatches:a pattern:b];
    case NSBeginsWithPredicateOperatorType: case NSEndsWithPredicateOperatorType: {
      if (!a || !b) return NO;
      if (!isString(a) || !isString(b))
        APXRaise(NSInvalidArgumentException, @"Can't do a substring operation with something that isn't a string (lhs = %@ rhs = %@)", a, b);
      NSStringCompareOptions back = _type == NSEndsWithPredicateOperatorType ? NSBackwardsSearch : 0;
      return [a rangeOfString:b options:searchOptions(_options) | NSAnchoredSearch | back].length > 0;
    }
    case NSInPredicateOperatorType: return contains(b, a, _options, @"in");
    case NSContainsPredicateOperatorType: return contains(a, b, _options, @"contains");
    case NSBetweenPredicateOperatorType: {
      NSArray *limits = b;
      if (![limits isKindOfClass:[NSArray class]] || limits.count != 2)
        APXRaise(NSInvalidArgumentException, @"BETWEEN takes two values, not %@", b);
      return a && [a compare:limits[0]] != NSOrderedAscending && [a compare:limits[1]] != NSOrderedDescending;
    }
    case NSCustomSelectorPredicateOperatorType: return a && ((BOOL(*)(id, SEL, id))objc_msgSend)(a, _selector, b);
  }
  return NO;
}
- (BOOL)_apxEvaluate:(id)object bindings:(NSDictionary *)bindings {
  id a = [_left _apxValue:object bindings:bindings], b = [_right _apxValue:object bindings:bindings];
  if (_modifier == NSDirectPredicateModifier) return [self _apxCompare:a with:b];
  if (!a) return _modifier == NSAllPredicateModifier;
  if (!isCollection(a))
    APXRaise(NSInvalidArgumentException, @"The left hand side for an ALL or ANY operator must be either an NSArray or an NSSet.");
  if ([a isKindOfClass:[NSDictionary class]]) a = [a allValues];
  BOOL any = _modifier == NSAnyPredicateModifier;
  for (id item in a) if ([self _apxCompare:item with:b] == any) return any;
  return !any;
}
- (NSPredicate *)_apxSubstitute:(NSDictionary *)variables {
  NSComparisonPredicate *p = [[NSComparisonPredicate alloc] initWithLeftExpression:[_left _apxSubstitute:variables]
                                                                   rightExpression:[_right _apxSubstitute:variables] modifier:_modifier type:_type
                                                                           options:_options];
  p->_selector = _selector;
  return p;
}
- (NSString *)predicateFormat {
  static NSString *const names[] = {@"<", @"<=", @">", @">=", @"==", @"!=", @"MATCHES", @"LIKE", @"BEGINSWITH", @"ENDSWITH", @"IN"};
  NSString *name = _type <= NSInPredicateOperatorType ? names[_type] : _type == NSContainsPredicateOperatorType ? @"CONTAINS"
                 : _type == NSBetweenPredicateOperatorType ? @"BETWEEN" : NSStringFromSelector(_selector);
  static NSString *const options[] = {@"", @"[c]", @"[d]", @"[cd]"};
  if (_options & NSNormalizedPredicateOption) name = [name stringByAppendingString:@"[n]"];
  else name = [name stringByAppendingString:options[_options & 3]];
  return [NSString stringWithFormat:@"%@%@ %@ %@", _modifier == NSAnyPredicateModifier ? @"ANY " : _modifier == NSAllPredicateModifier ? @"ALL " : @"",
                                    _left, name, _right];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_left forKey:@"NSLeftExpression"];
  [c encodeObject:_right forKey:@"NSRightExpression"];
  [c encodeInteger:_modifier forKey:@"NSModifier"];
  [c encodeInteger:_type forKey:@"NSOperatorType"];
  [c encodeInteger:_options forKey:@"NSOptions"];
  [c encodeObject:_selector ? NSStringFromSelector(_selector) : nil forKey:@"NSSelectorName"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  Class e = [NSExpression class];
  self = [self initWithLeftExpression:[c decodeObjectOfClass:e forKey:@"NSLeftExpression"] rightExpression:[c decodeObjectOfClass:e forKey:@"NSRightExpression"]
                             modifier:[c decodeIntegerForKey:@"NSModifier"] type:[c decodeIntegerForKey:@"NSOperatorType"]
                              options:[c decodeIntegerForKey:@"NSOptions"]];
  NSString *selector = [c decodeObjectOfClass:[NSString class] forKey:@"NSSelectorName"];
  if (self) _selector = selector ? NSSelectorFromString(selector) : NULL;
  return _left && _right ? self : nil;
}
@end

// ---- Filters ----
static NSArray *passing(id<NSFastEnumeration> all, NSPredicate *p) {
  NSMutableArray *out = [NSMutableArray array];
  for (id o in all) if ([p evaluateWithObject:o]) [out addObject:o];
  return out;
}
@implementation NSArray (NSPredicateSupport)
- (NSArray *)filteredArrayUsingPredicate:(NSPredicate *)p { return passing(self, p); }
@end
@implementation NSMutableArray (NSPredicateSupport)
- (void)filterUsingPredicate:(NSPredicate *)p { [self setArray:passing(self, p)]; }
@end
@implementation NSSet (NSPredicateSupport)
- (NSSet *)filteredSetUsingPredicate:(NSPredicate *)p { return [NSSet setWithArray:passing(self, p)]; }
@end
@implementation NSMutableSet (NSPredicateSupport)
- (void)filterUsingPredicate:(NSPredicate *)p { [self setSet:[NSSet setWithArray:passing(self, p)]]; }
@end
@implementation NSOrderedSet (NSPredicateSupport)
- (NSOrderedSet *)filteredOrderedSetUsingPredicate:(NSPredicate *)p { return [NSOrderedSet orderedSetWithArray:passing(self, p)]; }
@end
@implementation NSMutableOrderedSet (NSPredicateSupport)
- (void)filterUsingPredicate:(NSPredicate *)p {
  NSArray *all = passing(self, p);
  [self removeAllObjects];
  [self addObjectsFromArray:all];
}
@end
