// Chance, entities and states, rules.
#import "Check.h"

static id copied(id o, Class class) {  // through an archive
  NSError *e = nil;
  id c = [NSKeyedUnarchiver unarchivedObjectOfClass:class fromData:[NSKeyedArchiver archivedDataWithRootObject:o requiringSecureCoding:YES error:&e] error:&e];
  if (e) NSLog(@"%@", e);
  return c;
}
void chances(void) {
  NSArray *sources = @[[[GKARC4RandomSource alloc] initWithSeed:[@"seed" dataUsingEncoding:NSUTF8StringEncoding]], [[GKLinearCongruentialRandomSource alloc] initWithSeed:42], [[GKMersenneTwisterRandomSource alloc] initWithSeed:5489]];
  CHECK([[sources[1] copy] nextInt] == -1170105035);                                  // what java.util.Random gives for 42
  CHECK((uint32_t)[[sources[2] copy] nextInt] == 14514284786278117030ull >> 32);  // the first of the published 64-bit generator
  for (GKRandomSource *s in sources) {
    GKRandomSource *same = [s copy], *stored = copied(s, s.class);
    int low = 0, heads = 0;
    BOOL equal = YES, in = YES;
    for (int i = 0; i < 1000; i++) {
      NSInteger v = [s nextInt];
      equal &= v == [same nextInt] && v == [stored nextInt] && v >= INT32_MIN && v <= INT32_MAX;
    }
    for (int i = 0; i < 2000; i++) {
      float u = [s nextUniform];
      in &= u >= 0 && u <= 1 && [s nextIntWithUpperBound:7] < 7;
      low += u < .5, heads += [s nextBool];
    }
    CHECK(equal), CHECK(in);
    NEAR(low, 1000, 150), NEAR(heads, 1000, 150);
    CHECK([[s copy] nextInt] == [s nextInt]);  // a copy goes on from where the original is
  }
  GKARC4RandomSource *a = [[GKARC4RandomSource alloc] initWithSeed:[NSData dataWithBytes:"ab" length:2]], *b = [a copy];
  [a dropValuesWithCount:3];
  for (int i = 0; i < 3; i++) [b nextInt];
  CHECK([a nextInt] == [b nextInt]);
  NSArray *cards = @[@1, @2, @3, @4, @5, @6, @7, @8], *mixed = [[[GKLinearCongruentialRandomSource alloc] initWithSeed:1] arrayByShufflingObjectsInArray:cards];
  SAME([NSSet setWithArray:mixed], [NSSet setWithArray:cards]);
  CHECK(![mixed isEqual:cards]);
  SAME([[[GKLinearCongruentialRandomSource alloc] initWithSeed:1] arrayByShufflingObjectsInArray:cards], mixed);
  CHECK(GKRandomSource.sharedRandom == GKRandomSource.sharedRandom);

  GKRandomDistribution *d6 = [[GKRandomDistribution alloc] initWithRandomSource:sources[2] lowestValue:1 highestValue:6];
  NSCountedSet *thrown = [NSCountedSet new];
  for (int i = 0; i < 6000; i++) [thrown addObject:@([d6 nextInt])];
  CHECK(thrown.count == 6 && d6.numberOfPossibleOutcomes == 6);
  for (int i = 1; i <= 6; i++) NEAR([thrown countForObject:@(i)], 1000, 200);
  CHECK(GKRandomDistribution.d20.highestValue == 20 && GKRandomDistribution.d6.lowestValue == 1);
  GKShuffledDistribution *fair = [[GKShuffledDistribution alloc] initWithRandomSource:sources[1] lowestValue:1 highestValue:5];
  NSMutableArray *drawn = [NSMutableArray new];
  for (int i = 0; i < 10; i++) [drawn addObject:@([fair nextInt])];
  CHECK([NSSet setWithArray:[drawn subarrayWithRange:NSMakeRange(0, 5)]].count == 5 && [NSSet setWithArray:[drawn subarrayWithRange:NSMakeRange(5, 5)]].count == 5);
  GKGaussianDistribution *bell = [[GKGaussianDistribution alloc] initWithRandomSource:sources[2] lowestValue:0 highestValue:100];
  double sum = 0, square = 0;
  for (int i = 0; i < 4000; i++) {
    NSInteger v = [bell nextInt];
    CHECK(v >= 0 && v <= 100);
    sum += v, square += v * v;
  }
  NEAR(bell.mean, 50, .01), NEAR(bell.deviation, 100 / 6., .01);
  NEAR(sum / 4000, 50, 1.5), NEAR(sqrt(square / 4000 - sum / 4000 * sum / 4000), 100 / 6., 1.5);
}

@interface Health : GKComponent {
 @public
  int _left, _ticks, _added, _removed;
}
@end
@implementation Health
- (void)didAddToEntity { _added += self.entity != nil; }
- (void)willRemoveFromEntity { _removed += self.entity != nil; }
- (void)updateWithDeltaTime:(NSTimeInterval)t { _ticks++; }
- (id)copyWithZone:(NSZone *)zone {
  Health *h = [super copyWithZone:zone];
  h->_left = _left;
  return h;
}
@end
@interface Armour : GKComponent
@end
@implementation Armour
@end
static NSMutableString *story;
@interface Idle : GKState
@end
@implementation Idle
- (BOOL)isValidNextState:(Class)c { return c != NSClassFromString(@"Dead"); }
- (void)didEnterWithPreviousState:(GKState *)s { [story appendFormat:@"+Idle(%@)", s.class ?: @"-"]; }
- (void)willExitWithNextState:(GKState *)s { [story appendFormat:@"-Idle(%@)", s.class]; }
- (void)updateWithDeltaTime:(NSTimeInterval)t { [story appendFormat:@"%g", t]; }
@end
@interface Chase : Idle
@end
@implementation Chase
- (BOOL)isValidNextState:(Class)c { return YES; }
- (void)didEnterWithPreviousState:(GKState *)s { [story appendFormat:@"+Chase(%@)", s.class]; }
- (void)willExitWithNextState:(GKState *)s { }
@end
@interface Dead : GKState
@end
@implementation Dead
@end
void entities(void) {
  GKEntity *e = [GKEntity entity];
  Health *h = [Health new];
  h->_left = 7;
  [e addComponent:h];
  CHECK(h.entity == e && h->_added == 1 && e.components.count == 1);
  CHECK([e componentForClass:Health.class] == h && ![e componentForClass:Armour.class]);
  [e addComponent:[Armour new]];
  [e updateWithDeltaTime:.1];
  CHECK(h->_ticks == 1);
  GKEntity *twin = [e copy];
  Health *other = (Health *)[twin componentForClass:Health.class];
  CHECK(twin.components.count == 2 && other != h && other->_left == 7 && other.entity == twin);
  GKComponentSystem<Health *> *all = [[GKComponentSystem alloc] initWithComponentClass:Health.class];
  [all addComponentWithEntity:e], [all addComponentWithEntity:twin];
  CHECK(all.components.count == 2 && all[1] == other);
  int n = 0;
  for (Health *k in all) n += k->_left;
  CHECK(n == 14);
  [all updateWithDeltaTime:.1];
  CHECK(h->_ticks == 2 && other->_ticks == 1);
  [all removeComponentWithEntity:e];
  CHECK(all.components.count == 1);
  BOOL refused = NO;
  @try { [(GKComponentSystem *)all addComponent:[Armour new]]; } @catch (NSException *x) { refused = YES; }
  CHECK(refused);
  Health *new = [Health new];
  [e addComponent:new];  // one of each class: the old one goes
  CHECK(e.components.count == 2 && h->_removed == 1 && !h.entity && [e componentForClass:Health.class] == new);
  [e removeComponentForClass:Health.class];
  CHECK(e.components.count == 1 && new->_removed == 1);
  SKNode *node = [SKNode node];
  GKSKNodeComponent *look = [GKSKNodeComponent componentWithNode:node];
  [e addComponent:look];
  CHECK(look.node == node && node.entity == e);
  GKScene *scene = [GKScene new];
  [scene addEntity:e], [scene addGraph:[GKGraph graphWithNodes:@[]] name:@"ways"];
  CHECK(scene.entities.count == 1 && scene.graphs[@"ways"]);

  story = [NSMutableString new];
  GKStateMachine *m = [GKStateMachine stateMachineWithStates:@[[Idle state], [Chase state], [Dead state]]];
  CHECK(!m.currentState && [m stateForClass:Dead.class].stateMachine == m);
  CHECK([m enterState:Idle.class] && ![m canEnterState:Dead.class] && ![m enterState:Dead.class]);
  [m updateWithDeltaTime:.5];
  CHECK([m enterState:Chase.class] && [m enterState:Dead.class] && [m.currentState isKindOfClass:Dead.class]);
  SAME(story, @"+Idle(-)0.5-Idle(Chase)+Chase(Idle)");
}

void rules(void) {
  GKRuleSystem *s = [GKRuleSystem new];
  s.state[@"distance"] = @5, s.state[@"health"] = @20;
  GKRule *near = [GKRule ruleWithPredicate:[NSPredicate predicateWithFormat:@"$distance < 10"] assertingFact:@"near" grade:.5];
  GKRule *weak = [GKRule ruleWithPredicate:[NSPredicate predicateWithFormat:@"$health < 50"] assertingFact:@"weak" grade:.8];
  __block int fled = 0;
  GKRule *flee = [GKRule ruleWithBlockPredicate:^(GKRuleSystem *r) { return (BOOL)([r minimumGradeForFacts:@[@"near", @"weak"]] >= .5); } action:^(GKRuleSystem *r) { fled++, [r assertFact:@"flee"]; }];
  GKRule *never = [GKRule ruleWithPredicate:[NSPredicate predicateWithFormat:@"$missing > 1"] assertingFact:@"never" grade:1];
  flee.salience = 5;  // looked at first, and again when facts change
  [s addRulesFromArray:@[near, weak, flee, never]];
  SAME(s.agenda.firstObject, flee);
  [s evaluate];
  CHECK(fled == 1 && [s gradeForFact:@"flee"] == 1 && s.executed.count == 3 && s.agenda.count == 1);
  SAME([NSSet setWithArray:s.facts], ([NSSet setWithArray:@[@"near", @"weak", @"flee"]]));
  NSArray *both = @[@"near", @"weak"];
  NEAR([s minimumGradeForFacts:both], .5, 1e-6), NEAR([s maximumGradeForFacts:both], .8, 1e-6);
  [s assertFact:@"near" grade:.9];
  NEAR([s gradeForFact:@"near"], 1, 1e-6);  // no more than 1
  [s retractFact:@"near" grade:.25];
  NEAR([s gradeForFact:@"near"], .75, 1e-6);
  [s retractFact:@"near"];
  CHECK([s gradeForFact:@"near"] == 0 && ![s.facts containsObject:@"near"]);
  [s reset];
  CHECK(!s.facts.count && !s.executed.count && s.agenda.count == 4 && s.state.count == 2);
}
