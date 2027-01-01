#import "Deal.h"
#import <UIKit/UIKit.h>
#import "DYObserving.h"

NSString *DealStageName(DealStage stage) {
  static NSString *const names[DealStageCount] = {
      [DealStageLead] = @"Lead", [DealStageProposal] = @"Proposal", [DealStageNegotiation] = @"Negotiation", [DealStageWon] = @"Won"};
  return stage >= 0 && stage < DealStageCount ? names[stage] : @"?";
}

@implementation Person
@end

@implementation Deal

@synthesize stage = _stage;

- (instancetype)init {
  if ((self = [super init])) {
    _title = @"Untitled";
    _tags = @[];
  }
  return self;
}

- (double)weighted { return self.amount * self.probability; }
+ (NSSet<NSString *> *)keyPathsForValuesAffectingWeighted { return [NSSet setWithObjects:@"amount", @"probability", nil]; }

- (NSString *)summary { return [NSString stringWithFormat:@"%@ – %@", self.title, self.owner.name ?: @"nobody"]; }
+ (NSSet<NSString *> *)keyPathsForValuesAffectingValueForKey:(NSString *)key {
  NSSet *paths = [super keyPathsForValuesAffectingValueForKey:key];
  return [key isEqualToString:@"summary"] ? [paths setByAddingObjectsFromArray:@[ @"title", @"owner.name" ]] : paths;
}

+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
  return ![key isEqualToString:@"stage"] && [super automaticallyNotifiesObserversForKey:key];
}

- (DealStage)stage { return _stage; }
- (void)setStage:(DealStage)stage {
  if (stage == _stage) return;  // no notification without a change
  [self willChangeValueForKey:@"stage"];
  _stage = stage;
  [self didChangeValueForKey:@"stage"];
}

#pragma mark - DYModel

+ (DYTransformer)stageTransformer {
  return ^id(id value) {
    NSUInteger index = [@[ @"lead", @"proposal", @"negotiation", @"won" ] indexOfObject:value];
    return index == NSNotFound ? value : @(index);
  };
}

+ (DYTransformer)pinTransformer {
  return ^id(NSDictionary *value) { return [NSValue valueWithCGPoint:CGPointMake([value[@"x"] doubleValue], [value[@"y"] doubleValue])]; };
}

- (BOOL)validateProbability:(id *)value error:(NSError **)error {
  double probability = [*value doubleValue];
  if (probability >= 0 && probability <= 1) return YES;
  if (probability > 1 && probability <= 100) {  // typed as a percentage
    *value = @(probability / 100);
    return YES;
  }
  if (error) {
    *error = [NSError errorWithDomain:DYModelErrorDomain
                                 code:DYModelErrorInvalidValue
                             userInfo:@{NSLocalizedDescriptionKey : @"The probability must lie between 0 and 100 %."}];
  }
  return NO;
}

- (BOOL)validateTitle:(id *)value error:(NSError **)error {
  NSString *title = [*value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (title.length) {
    *value = title;
    return YES;
  }
  if (error) {
    *error = [NSError errorWithDomain:DYModelErrorDomain
                                 code:DYModelErrorInvalidValue
                             userInfo:@{NSLocalizedDescriptionKey : @"A deal needs a title."}];
  }
  return NO;
}

@end

static void *PipelineContext = &PipelineContext;

@implementation Pipeline {
  NSMutableArray<Deal *> *_deals;
}

- (instancetype)initWithDeals:(NSArray<Deal *> *)deals {
  if ((self = [super init])) {
    _deals = [NSMutableArray array];
    for (Deal *deal in deals) [self insertObject:deal inDealsAtIndex:_deals.count];
  }
  return self;
}

- (void)dealloc {
  for (Deal *deal in _deals) [deal removeObserver:self forKeyPath:@"weighted" context:PipelineContext];
}

- (NSArray<Deal *> *)deals { return [_deals copy]; }
- (NSUInteger)countOfDeals { return _deals.count; }
- (Deal *)objectInDealsAtIndex:(NSUInteger)index { return _deals[index]; }

- (void)insertObject:(Deal *)deal inDealsAtIndex:(NSUInteger)index {
  [self willChangeValueForKey:@"weightedTotal"];
  [_deals insertObject:deal atIndex:index];
  [deal addObserver:self forKeyPath:@"weighted" options:0 context:PipelineContext];
  [self didChangeValueForKey:@"weightedTotal"];
}

- (void)removeObjectFromDealsAtIndex:(NSUInteger)index {
  [self willChangeValueForKey:@"weightedTotal"];
  [_deals[index] removeObserver:self forKeyPath:@"weighted" context:PipelineContext];
  [_deals removeObjectAtIndex:index];
  [self didChangeValueForKey:@"weightedTotal"];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  if (context == PipelineContext) {
    [self willChangeValueForKey:@"weightedTotal"];
    [self didChangeValueForKey:@"weightedTotal"];
  } else {
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
  }
}

- (double)weightedTotal { return [[_deals valueForKeyPath:@"@sum.weighted"] doubleValue]; }

- (NSArray<Deal *> *)dealsInStage:(DealStage)stage {
  NSArray *found = [_deals filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"stage == %d", (int)stage]];
  return [found sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"amount" ascending:NO] ]];
}

@end
