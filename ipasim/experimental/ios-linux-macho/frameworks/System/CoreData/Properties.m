#import "Managed_Private.h"

@implementation NSExpressionDescription
@end
@implementation NSFetchedPropertyDescription
- (instancetype)init {
  if ((self = [super init])) self.transient = YES;
  return self;
}
@end
@implementation NSConstraintConflict
- (instancetype)initWithConstraint:(NSArray *)constraint databaseObject:(NSManagedObject *)object
                 databaseSnapshot:(NSDictionary *)snapshot conflictingObjects:(NSArray *)objects
             conflictingSnapshots:(NSArray *)snapshots {
  if ((self = [super init])) {
    _constraint = [constraint copy];
    _databaseObject = object;
    _databaseSnapshot = [snapshot copy];
    _conflictingObjects = [objects copy];
    _conflictingSnapshots = [snapshots copy];
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSString *key in constraint) {
      id source = snapshot ?: object ?: snapshots.firstObject ?: objects.firstObject;
      values[key] = [source valueForKey:key] ?: NSNull.null;
    }
    _constraintValues = [values copy];
  }
  return self;
}
@end

static BOOL aggregate(id property) {
  if (![property isKindOfClass:NSExpressionDescription.class]) return NO;
  NSExpression *expression = [property expression];
  return expression.expressionType == NSFunctionExpressionType &&
         [@[@"sum:", @"count:", @"average:", @"max:", @"min:"] containsObject:expression.function];
}

// Grouped rows answer for the first object of their group, and for the group where a field is an aggregate.
@interface ApxGroup : NSObject
@property (nonatomic, strong) NSArray *objects;
@property (nonatomic, strong) NSDictionary *values;
@end
@implementation ApxGroup
- (id)valueForUndefinedKey:(NSString *)key { return self.values[key] ?: [self.objects.firstObject valueForKey:key]; }
- (id)valueForKey:(NSString *)key {
  id value = self.values[key] ?: [self.objects.firstObject valueForKey:key];
  return value == NSNull.null ? nil : value;
}
@end
static NSString *fieldName(id field) { return [field isKindOfClass:NSString.class] ? field : [field name]; }

NSArray *ApxDictionaries(NSFetchRequest *request, NSArray *objects, NSError **error) {
  NSArray *fields = request.propertiesToFetch ?: request.entity.attributesByName.allKeys, *by = request.propertiesToGroupBy;
  BOOL reduce = NO;
  for (id field in fields) if (aggregate(field)) reduce = YES;
  NSMutableArray<NSArray *> *groups = [NSMutableArray array];
  if (by.count) {
    NSMutableDictionary<NSArray *, NSMutableArray *> *found = [NSMutableDictionary dictionary];
    for (id object in objects) {
      NSMutableArray *key = [NSMutableArray array];
      for (id field in by) [key addObject:[object valueForKeyPath:fieldName(field)] ?: NSNull.null];
      if (!found[key]) [groups addObject:found[key] = [NSMutableArray array]];
      [found[key] addObject:object];
    }
  } else if (reduce) [groups addObject:objects];
  NSMutableArray *results = [NSMutableArray array];
  BOOL grouped = by.count || reduce;
  for (id object in grouped ? groups : objects) {
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (id field in fields) {
      NSString *key = fieldName(field);
      if (!key.length || (reduce && !by.count && !aggregate(field))) {
        ApxDataError(error, NSCoreDataError, @"An aggregate fetch needs only named aggregate expressions.");
        return nil;
      }
      if ([field isKindOfClass:NSExpressionDescription.class]) {
        NSExpression *expr = [field expression];
        if (!expr) { ApxDataError(error, NSCoreDataError, @"Missing expression."); return nil; }
        id source = grouped && !aggregate(field) ? [object firstObject] : object;
        values[key] = [expr expressionValueWithObject:source context:nil] ?: NSNull.null;
      } else values[key] = [grouped ? [object firstObject] : object valueForKeyPath:key];
    }
    if (request.havingPredicate) {
      ApxGroup *group = [ApxGroup new];
      group.objects = grouped ? object : @[object];
      group.values = values;
      if (![request.havingPredicate evaluateWithObject:group]) continue;
    }
    [results addObject:[values copy]];
  }
  return request.returnsDistinctResults ? [NSOrderedSet orderedSetWithArray:results].array : results;
}
