// Rules that look at a state and claim facts, each with a grade between 0 and 1.
#import "GameplayKit_Private.h"

@implementation GKRule {
  BOOL (^_test)(GKRuleSystem *);
  void (^_act)(GKRuleSystem *);
}
+ (instancetype)ruleWithBlockPredicate:(BOOL (^)(GKRuleSystem *))test action:(void (^)(GKRuleSystem *))act {
  GKRule *r = [GKRule new];
  r->_test = [test copy], r->_act = [act copy];
  return r;
}
- (BOOL)evaluatePredicateWithSystem:(GKRuleSystem *)s { return _test ? _test(s) : NO; }
- (void)performActionWithSystem:(GKRuleSystem *)s { if (_act) _act(s); }
@end
@implementation GKNSPredicateRule
- (instancetype)initWithPredicate:(NSPredicate *)p {
  if ((self = [super init])) _predicate = p;
  return self;
}
// The state's keys are the predicate's variables ($health); the system itself is its object (state.health).
- (BOOL)evaluatePredicateWithSystem:(GKRuleSystem *)s {
  @try {
    return [_predicate evaluateWithObject:s substitutionVariables:s.state];
  } @catch (NSException *e) {  // a variable that the state does not have
    return NO;
  }
}
@end
@interface ApxFactRule : GKNSPredicateRule <NSSecureCoding>
@end
@implementation ApxFactRule {
 @package
  id _fact;
  float _grade;
  BOOL _retracts;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)performActionWithSystem:(GKRuleSystem *)s { _retracts ? [s retractFact:_fact grade:_grade] : [s assertFact:_fact grade:_grade]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithPredicate:[coder decodeObjectOfClass:NSPredicate.class forKey:@"predicate"]])) {
    [self.predicate allowEvaluation];
    _fact = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSString.class, NSNumber.class, NSArray.class, NSDictionary.class, NSDate.class, nil] forKey:@"fact"];
    _grade = [coder decodeFloatForKey:@"grade"], _retracts = [coder decodeBoolForKey:@"retracts"], self.salience = [coder decodeIntegerForKey:@"salience"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:self.predicate forKey:@"predicate"], [coder encodeObject:_fact forKey:@"fact"], [coder encodeFloat:_grade forKey:@"grade"];
  [coder encodeBool:_retracts forKey:@"retracts"], [coder encodeInteger:self.salience forKey:@"salience"];
}
@end
@implementation GKRule (Facts)
static id factRule(NSPredicate *p, id fact, float grade, BOOL retracts) {
  ApxFactRule *r = [[ApxFactRule alloc] initWithPredicate:p];
  r->_fact = fact, r->_grade = grade, r->_retracts = retracts;
  return r;
}
+ (instancetype)ruleWithPredicate:(NSPredicate *)p assertingFact:(id<NSObject>)fact grade:(float)grade { return factRule(p, fact, grade, NO); }
+ (instancetype)ruleWithPredicate:(NSPredicate *)p retractingFact:(id<NSObject>)fact grade:(float)grade { return factRule(p, fact, grade, YES); }
@end

@implementation GKRuleSystem {
  NSMutableArray<GKRule *> *_rules, *_agenda, *_executed;
  NSMutableArray *_facts;
  NSMutableArray<NSNumber *> *_grades;
  BOOL _busy, _again;
}
- (instancetype)init {
  if ((self = [super init])) {
    _state = [NSMutableDictionary new];
    _rules = [NSMutableArray new], _agenda = [NSMutableArray new], _executed = [NSMutableArray new], _facts = [NSMutableArray new], _grades = [NSMutableArray new];
  }
  return self;
}
- (NSArray *)rules { return [_rules copy]; }
- (NSArray *)agenda { return [_agenda copy]; }
- (NSArray *)executed { return [_executed copy]; }
- (NSArray *)facts { return [_facts copy]; }
- (void)_apxPlan:(GKRule *)r {  // the more salient first, then in the order in which they came
  NSUInteger i = _agenda.count;
  while (i && _agenda[i - 1].salience < r.salience) i--;
  [_agenda insertObject:r atIndex:i];
}
- (void)addRule:(GKRule *)r { [_rules addObject:r], [self _apxPlan:r]; }
- (void)addRulesFromArray:(NSArray<GKRule *> *)rules { for (GKRule *r in rules) [self addRule:r]; }
- (void)removeAllRules { [_rules removeAllObjects], [_agenda removeAllObjects], [_executed removeAllObjects]; }
- (void)reset {
  [_agenda removeAllObjects], [_executed removeAllObjects], [_facts removeAllObjects], [_grades removeAllObjects];
  for (GKRule *r in _rules) [self _apxPlan:r];
}
// Each rule acts once at most, so this ends. What acts may change facts: then all that are left are asked again.
- (void)evaluate {
  _again = YES;
  if (_busy) return;
  _busy = YES;
  while (_again) {
    _again = NO;
    for (GKRule *r in [_agenda copy]) {
      if ([_agenda indexOfObjectIdenticalTo:r] == NSNotFound || ![r evaluatePredicateWithSystem:self]) continue;
      [_agenda removeObjectIdenticalTo:r];
      [_executed addObject:r];
      [r performActionWithSystem:self];
      if (_again) break;
    }
  }
  _busy = NO;
}
- (void)_apxFact:(id)fact by:(float)by {
  if (!fact || isnan(by)) return;
  NSUInteger i = [_facts indexOfObject:fact];
  float grade = MIN(1, (i == NSNotFound ? 0 : _grades[i].floatValue) + by);
  if (i == NSNotFound) {
    if (grade < 0 || by <= 0) return;
    [_facts addObject:fact], [_grades addObject:@(grade)];
  } else if (grade <= 0) [_facts removeObjectAtIndex:i], [_grades removeObjectAtIndex:i];
  else _grades[i] = @(grade);
  [self evaluate];
}
- (void)assertFact:(id<NSObject>)f grade:(float)g { [self _apxFact:f by:g]; }
- (void)assertFact:(id<NSObject>)f { [self _apxFact:f by:1]; }
- (void)retractFact:(id<NSObject>)f grade:(float)g { [self _apxFact:f by:-g]; }
- (void)retractFact:(id<NSObject>)f { [self _apxFact:f by:-1]; }
- (float)gradeForFact:(id<NSObject>)f {
  NSUInteger i = f ? [_facts indexOfObject:f] : NSNotFound;
  return i == NSNotFound ? 0 : _grades[i].floatValue;
}
- (float)minimumGradeForFacts:(NSArray *)facts {
  float least = facts.count ? 1 : 0;
  for (id f in facts) least = MIN(least, [self gradeForFact:f]);
  return least;
}
- (float)maximumGradeForFacts:(NSArray *)facts {
  float most = 0;
  for (id f in facts) most = MAX(most, [self gradeForFact:f]);
  return most;
}
@end
