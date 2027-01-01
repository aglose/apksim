// Copying a store into one of another model: each entity mapping in turn makes the objects, then their relationships, then what is
// new is validated and saved. Mapping models are made in code or inferred; the compiled ones of Xcode have a form of their own.
#import "Managed_Private.h"
#include <objc/message.h>

NSString *const NSMigrationManagerKey = @"manager", *const NSMigrationSourceObjectKey = @"source",
         *const NSMigrationDestinationObjectKey = @"destination", *const NSMigrationEntityMappingKey = @"entityMapping",
         *const NSMigrationPropertyMappingKey = @"propertyMapping", *const NSMigrationEntityPolicyKey = @"entityPolicy";

@implementation NSPropertyMapping
@end
@implementation NSEntityMapping
@synthesize name = _name;
- (void)setName:(NSString *)name { _name = [name copy]; }
- (NSString *)name { return _name ?: [NSString stringWithFormat:@"%@To%@", _sourceEntityName ?: @"", _destinationEntityName ?: @""]; }
@end

static NSArray *listed(id value) {
  if (!value || value == NSNull.null) return @[];
  if ([value isKindOfClass:NSArray.class]) return value;
  if ([value isKindOfClass:NSSet.class]) return [value allObjects];
  if ([value isKindOfClass:NSOrderedSet.class]) return [value array];
  return @[value];
}

@implementation NSMappingModel
@synthesize entityMappings = _entityMappings;
- (void)setEntityMappings:(NSArray *)mappings { _entityMappings = [mappings copy]; }
- (NSArray *)entityMappings { return _entityMappings ?: @[]; }
- (NSDictionary *)entityMappingsByName {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSEntityMapping *m in _entityMappings) all[m.name] = m;
  return [all copy];
}
- (instancetype)initWithContentsOfURL:(NSURL *)url {
  apx_gap("Core Data: a compiled mapping model (.cdm)");
  return nil;
}
+ (NSMappingModel *)mappingModelFromBundles:(NSArray *)bundles forSourceModel:(NSManagedObjectModel *)source
                           destinationModel:(NSManagedObjectModel *)destination {
  for (NSBundle *bundle in bundles ?: @[NSBundle.mainBundle])
    if ([bundle URLsForResourcesWithExtension:@"cdm" subdirectory:nil].count) return [[self alloc] initWithContentsOfURL:nil];
  return nil;
}
// UNDOCUMENTED: the names of the mappings, and that they are in the order of the entities, with those that go at the end.
+ (instancetype)inferredMappingModelForSourceModel:(NSManagedObjectModel *)source
    destinationModel:(NSManagedObjectModel *)destination error:(NSError **)error {
  NSDictionary *old = [source _apxSchema:nil];
  NSMutableArray *mappings = [NSMutableArray array];
  NSMutableSet *gone = [NSMutableSet setWithArray:old.allKeys];
  NSExpression *manager = [NSExpression expressionForVariable:NSMigrationManagerKey];
  NSExpression *object = [NSExpression expressionForVariable:NSMigrationSourceObjectKey];
  for (NSEntityDescription *entity in destination.entities) {
    NSString *name = ApxSourceEntity(entity, old);
    NSEntityMapping *m = [NSEntityMapping new];
    m.destinationEntityName = entity.name;
    m.destinationEntityVersionHash = entity.versionHash;
    m.sourceEntityName = name;
    m.sourceEntityVersionHash = [source.entitiesByName[name ?: @""] versionHash];
    m.mappingType = !name ? NSAddEntityMappingType : [m.sourceEntityVersionHash isEqual:m.destinationEntityVersionHash]
        ? NSCopyEntityMappingType : NSTransformEntityMappingType;
    NSMutableArray *attributes = [NSMutableArray array], *relationships = [NSMutableArray array];
    if (name) [gone removeObject:name];
    for (NSString *field in [ApxEntitySchema(entity).allKeys sortedArrayUsingSelector:@selector(compare:)]) {
      if (!name) break;
      NSString *from = ApxSourceField(entity.propertiesByName[field], old[name]);
      if (!ApxInfers(entity, field, from, old[name], destination, old)) {
        ApxDataError(error, NSPersistentStoreIncompatibleVersionHashError,
                     [NSString stringWithFormat:@"%@.%@ needs a mapping of its own.", entity.name, field]);
        return nil;
      }
      NSPropertyMapping *p = [NSPropertyMapping new];
      p.name = field;
      BOOL relationship = entity.relationshipsByName[field] != nil;
      if (from) {
        NSExpression *value = [NSExpression expressionForFunction:object selectorName:@"valueForKeyPath:"
                                                        arguments:@[[NSExpression expressionForConstantValue:from]]];
        p.valueExpression = !relationship ? value : [NSExpression expressionForFunction:manager selectorName:@"_apxDestinationsOf:" arguments:@[value]];
      }
      [relationship ? relationships : attributes addObject:p];
    }
    m.attributeMappings = attributes;
    m.relationshipMappings = relationships;
    [mappings addObject:m];
  }
  for (NSString *name in [gone.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
    NSEntityMapping *m = [NSEntityMapping new];
    m.sourceEntityName = name;
    m.sourceEntityVersionHash = [source.entitiesByName[name] versionHash];
    m.mappingType = NSRemoveEntityMappingType;
    [mappings addObject:m];
  }
  NSMappingModel *model = [self new];
  model.entityMappings = mappings;
  return model;
}
@end

// `expressionForFetch:` of a predicate string is FETCH(request, context, countOnly).
@interface NSExpression (ApxFetch)
- (id)_apxValue:(id)object bindings:(NSDictionary *)bindings;
- (NSExpression *)_apxSubstitute:(NSDictionary *)variables;
@end
@implementation NSFetchRequestExpression
+ (NSExpression *)expressionForFetch:(NSExpression *)fetch context:(NSExpression *)context countOnly:(BOOL)count {
  NSFetchRequestExpression *e = [[self alloc] initWithExpressionType:NSFetchRequestExpressionType];
  e->_requestExpression = fetch;
  e->_contextExpression = context;
  e->_countOnlyRequest = count;
  return e;
}
- (id)_apxValue:(id)object bindings:(NSDictionary *)bindings {
  NSFetchRequest *request = [_requestExpression _apxValue:object bindings:bindings];
  NSManagedObjectContext *context = [_contextExpression _apxValue:object bindings:bindings];
  if (![request isKindOfClass:NSFetchRequest.class] || ![context isKindOfClass:NSManagedObjectContext.class])
    [NSException raise:NSInvalidArgumentException format:@"%@ needs a fetch request and a context.", self];
  if (_countOnlyRequest) return @([context countForFetchRequest:request error:NULL]);
  return [context executeFetchRequest:request error:NULL];
}
- (NSExpression *)_apxSubstitute:(NSDictionary *)variables {
  return [NSFetchRequestExpression expressionForFetch:[_requestExpression _apxSubstitute:variables]
                                              context:[_contextExpression _apxSubstitute:variables] countOnly:_countOnlyRequest];
}
- (NSString *)description { return [NSString stringWithFormat:@"FETCH(%@, %@, %@)", _requestExpression, _contextExpression, _countOnlyRequest ? @"YES" : @"NO"]; }
@end

@interface NSMigrationManager ()
- (NSArray *)_apxDestinationsOf:(id)sources;
@end

// The value of a mapping's expression. An ordinary expression calls no methods, but one of a mapping may ask the manager for
// migrated objects, as Xcode's do, and its own policy for anything.
static id evaluated(NSExpression *e, NSMutableDictionary *bindings) {
  NSString *name = e.expressionType == NSFunctionExpressionType ? e.function : nil;
  // An argument that is a call itself has its value before the outer function runs.
  BOOL calls = NO;
  NSMutableArray *arguments = [NSMutableArray array];
  for (NSExpression *a in name ? e.arguments : nil) {
    BOOL function = a.expressionType == NSFunctionExpressionType;
    calls = calls || function;
    [arguments addObject:function ? [NSExpression expressionForConstantValue:evaluated(a, bindings)] : a];
  }
  NSExpression *operand = nil;
  if (name) @try { operand = e.operand; } @catch (NSException *none) { /* a plain function has none */ }
  NSString *on = operand.expressionType == NSVariableExpressionType ? operand.variable : nil;
  NSMigrationManager *manager = bindings[NSMigrationManagerKey];
  if ([on isEqual:NSMigrationManagerKey]) {
    NSMutableArray *values = [NSMutableArray array];
    for (NSExpression *a in arguments) [values addObject:[a expressionValueWithObject:nil context:bindings] ?: NSNull.null];
    if ([name isEqual:@"_apxDestinationsOf:"] && values.count == 1) return [manager _apxDestinationsOf:values[0]];
    // No objects, and not all of them, for a relationship without any.
    if ([name isEqual:@"destinationInstancesForEntityMappingNamed:sourceInstances:"] && values.count == 2)
      return [manager destinationInstancesForEntityMappingNamed:values[0] sourceInstances:listed(values[1])];
    if ([name isEqual:@"sourceInstancesForEntityMappingNamed:destinationInstances:"] && values.count == 2)
      return [manager sourceInstancesForEntityMappingNamed:values[0] destinationInstances:listed(values[1])];
  } else if ([on isEqual:NSMigrationEntityPolicyKey]) {
    id policy = bindings[NSMigrationEntityPolicyKey];
    SEL sel = NSSelectorFromString(name);
    NSMethodSignature *signature = [policy methodSignatureForSelector:sel];
    BOOL objects = signature && signature.numberOfArguments == arguments.count + 2 && *signature.methodReturnType == '@';
    for (NSUInteger i = 0; objects && i < arguments.count; i++) objects = *[signature getArgumentTypeAtIndex:i + 2] == '@';
    if (!objects) [NSException raise:NSInvalidArgumentException format:@"%@ has no method %@ of %lu objects that returns one.",
                                     [policy class], name, (unsigned long)arguments.count];
    NSInvocation *call = [NSInvocation invocationWithMethodSignature:signature];
    call.selector = sel;
    NSMutableArray *kept = [NSMutableArray array];
    for (NSUInteger i = 0; i < arguments.count; i++) {
      id value = [arguments[i] expressionValueWithObject:nil context:bindings];
      if (value) [kept addObject:value];
      __unsafe_unretained id raw = value;
      [call setArgument:&raw atIndex:i + 2];
    }
    [call invokeWithTarget:policy];
    __unsafe_unretained id result = nil;
    [call getReturnValue:&result];
    return result;
  }
  if (calls) e = operand ? [NSExpression expressionForFunction:operand selectorName:name arguments:arguments]
                         : [NSExpression expressionForFunction:name arguments:arguments];
  return [e expressionValueWithObject:nil context:bindings];
}

@implementation NSEntityMigrationPolicy
static NSMutableDictionary *bindings(NSEntityMigrationPolicy *policy, NSEntityMapping *mapping, NSMigrationManager *manager,
                                     NSManagedObject *source, NSManagedObject *destination) {
  return [@{NSMigrationManagerKey:manager, NSMigrationEntityMappingKey:mapping, NSMigrationEntityPolicyKey:policy,
            NSMigrationSourceObjectKey:source ?: NSNull.null, NSMigrationDestinationObjectKey:destination ?: NSNull.null} mutableCopy];
}
- (BOOL)beginEntityMapping:(NSEntityMapping *)mapping manager:(NSMigrationManager *)manager error:(NSError **)error { return YES; }
- (BOOL)createDestinationInstancesForSourceInstance:(NSManagedObject *)source entityMapping:(NSEntityMapping *)mapping
                                           manager:(NSMigrationManager *)manager error:(NSError **)error {
  NSEntityDescription *entity = [manager destinationEntityForEntityMapping:mapping];
  if (!entity) return YES;
  if (entity.abstract) return ApxDataError(error, NSMigrationError, [NSString stringWithFormat:@"%@ is abstract.", entity.name]);
  NSManagedObject *made = [[NSManagedObject alloc] initWithEntity:entity insertIntoManagedObjectContext:manager.destinationContext];
  NSMutableDictionary *values = bindings(self, mapping, manager, source, made);
  for (NSPropertyMapping *p in mapping.attributeMappings) {
    NSAttributeDescription *a = entity.attributesByName[p.name ?: @""];
    if (!a) return ApxDataError(error, NSMigrationError, [NSString stringWithFormat:@"%@ has no attribute %@.", entity.name, p.name]);
    if (!p.valueExpression) continue;  // the default value
    values[NSMigrationPropertyMappingKey] = p;
    id value = evaluated(p.valueExpression, values);
    if (value == NSNull.null) value = nil;
    if (value || a.optional || !a.defaultValue) [made setValue:value forKey:p.name];
  }
  [manager associateSourceInstance:source withDestinationInstance:made forEntityMapping:mapping];
  return YES;
}
- (BOOL)endInstanceCreationForEntityMapping:(NSEntityMapping *)mapping manager:(NSMigrationManager *)manager error:(NSError **)error { return YES; }
- (BOOL)createRelationshipsForDestinationInstance:(NSManagedObject *)object entityMapping:(NSEntityMapping *)mapping
                                         manager:(NSMigrationManager *)manager error:(NSError **)error {
  NSManagedObject *source = [manager sourceInstancesForEntityMappingNamed:mapping.name destinationInstances:@[object]].firstObject;
  NSMutableDictionary *values = bindings(self, mapping, manager, source, object);
  for (NSPropertyMapping *p in mapping.relationshipMappings) {
    NSRelationshipDescription *r = object.entity.relationshipsByName[p.name ?: @""];
    if (!r) return ApxDataError(error, NSMigrationError, [NSString stringWithFormat:@"%@ has no relationship %@.", object.entity.name, p.name]);
    if (!p.valueExpression) continue;
    values[NSMigrationPropertyMappingKey] = p;
    NSArray *targets = listed(evaluated(p.valueExpression, values));
    [object setValue:!r.toMany ? targets.firstObject : r.ordered ? [NSOrderedSet orderedSetWithArray:targets] : [NSSet setWithArray:targets]
              forKey:p.name];
  }
  return YES;
}
- (BOOL)endRelationshipCreationForEntityMapping:(NSEntityMapping *)mapping manager:(NSMigrationManager *)manager error:(NSError **)error { return YES; }
- (BOOL)performCustomValidationForEntityMapping:(NSEntityMapping *)mapping manager:(NSMigrationManager *)manager error:(NSError **)error { return YES; }
- (BOOL)endEntityMapping:(NSEntityMapping *)mapping manager:(NSMigrationManager *)manager error:(NSError **)error { return YES; }
@end

// What came of what in one entity mapping.
@interface ApxAssociations : NSObject {
 @public
  NSMutableOrderedSet *sources, *destinations;
  NSMapTable<id, NSMutableOrderedSet *> *made, *from;
}
@end
@implementation ApxAssociations
- (instancetype)init {
  if ((self = [super init])) {
    sources = [NSMutableOrderedSet orderedSet];
    destinations = [NSMutableOrderedSet orderedSet];
    made = [NSMapTable strongToStrongObjectsMapTable];
    from = [NSMapTable strongToStrongObjectsMapTable];
  }
  return self;
}
@end
static void associate(NSMapTable *table, id key, id value) {
  NSMutableOrderedSet *all = [table objectForKey:key];
  if (!all) [table setObject:all = [NSMutableOrderedSet orderedSet] forKey:key];
  [all addObject:value];
}
static NSArray *associated(NSMapTable *table, NSArray *keys) {
  NSMutableOrderedSet *all = [NSMutableOrderedSet orderedSet];
  for (id key in keys) if ([table objectForKey:key]) [all unionOrderedSet:[table objectForKey:key]];
  return all.array;
}

@implementation NSMigrationManager {
  NSError *_cancelled;
  NSMutableDictionary<NSString *, ApxAssociations *> *_associations;
}
- (instancetype)initWithSourceModel:(NSManagedObjectModel *)sourceModel destinationModel:(NSManagedObjectModel *)destinationModel {
  if ((self = [super init])) {
    _sourceModel = sourceModel;
    _destinationModel = destinationModel;
    _usesStoreSpecificMigrationManager = YES;  // no store has one of its own here
  }
  return self;
}
- (void)reset {
  _mappingModel = nil;
  _migrationProgress = 0;
  [self _apxClear];
  @synchronized (self) { _cancelled = nil; }
}
- (void)_apxClear {
  _associations = nil;
  _currentEntityMapping = nil;
  _sourceContext = _destinationContext = nil;
}
- (void)cancelMigrationWithError:(NSError *)error { @synchronized (self) { _cancelled = error; } }
- (BOOL)_apxGoesOn:(NSError **)error {
  @synchronized (self) {
    if (!_cancelled) return YES;
    if (error) *error = _cancelled;
    _cancelled = nil;
    return NO;
  }
}
- (NSEntityDescription *)sourceEntityForEntityMapping:(NSEntityMapping *)mapping { return _sourceModel.entitiesByName[mapping.sourceEntityName ?: @""]; }
- (NSEntityDescription *)destinationEntityForEntityMapping:(NSEntityMapping *)mapping {
  return _destinationModel.entitiesByName[mapping.destinationEntityName ?: @""];
}
- (ApxAssociations *)_apxNamed:(NSString *)name {
  if (!_mappingModel.entityMappingsByName[name ?: @""])
    [NSException raise:NSInvalidArgumentException format:@"The mapping model has no entity mapping named %@.", name];
  if (!_associations[name]) _associations[name] = [ApxAssociations new];
  return _associations[name];
}
- (void)associateSourceInstance:(NSManagedObject *)source withDestinationInstance:(NSManagedObject *)destination
               forEntityMapping:(NSEntityMapping *)mapping {
  ApxAssociations *all = [self _apxNamed:mapping.name];
  if (source) [all->sources addObject:source];
  if (destination) [all->destinations addObject:destination];
  if (!source || !destination) return;
  associate(all->made, source, destination);
  associate(all->from, destination, source);
}
- (NSArray *)destinationInstancesForEntityMappingNamed:(NSString *)name sourceInstances:(NSArray *)sources {
  ApxAssociations *all = [self _apxNamed:name];
  return sources ? associated(all->made, listed(sources)) : [all->destinations.array copy];
}
- (NSArray *)sourceInstancesForEntityMappingNamed:(NSString *)name destinationInstances:(NSArray *)destinations {
  ApxAssociations *all = [self _apxNamed:name];
  return destinations ? associated(all->from, listed(destinations)) : [all->sources.array copy];
}
// Whichever mapping made them: a relationship's objects may be of entities below its destination.
- (NSArray *)_apxDestinationsOf:(id)sources {
  NSMutableArray *found = [NSMutableArray array];
  for (id source in listed(sources))
    for (NSEntityMapping *m in _mappingModel.entityMappings)
      if (_associations[m.name]) [found addObjectsFromArray:associated(_associations[m.name]->made, @[source])];
  return found;
}
- (NSArray *)_apxSourcesOf:(NSEntityMapping *)mapping policy:(NSEntityMigrationPolicy *)policy error:(NSError **)error {
  if (mapping.sourceExpression) return listed(evaluated(mapping.sourceExpression, bindings(policy, mapping, self, nil, nil)));
  if (!mapping.sourceEntityName || mapping.mappingType == NSRemoveEntityMappingType || mapping.mappingType == NSAddEntityMappingType) return @[];
  // UNDOCUMENTED: those of the entities below have mappings of their own.
  NSFetchRequest *all = [NSFetchRequest fetchRequestWithEntityName:mapping.sourceEntityName];
  all.includesSubentities = NO;
  return [_sourceContext executeFetchRequest:all error:error];
}
- (BOOL)_apxCopy:(NSError **)error {
  NSArray<NSEntityMapping *> *mappings = _mappingModel.entityMappings;
  NSMutableArray<NSEntityMigrationPolicy *> *policies = [NSMutableArray array];
  for (NSEntityMapping *m in mappings) {
    Class cls = m.entityMigrationPolicyClassName.length ? NSClassFromString(m.entityMigrationPolicyClassName) : NSEntityMigrationPolicy.class;
    if (![cls isSubclassOfClass:NSEntityMigrationPolicy.class])
      return ApxDataError(error, NSMigrationError, [NSString stringWithFormat:@"%@ is no migration policy.", m.entityMigrationPolicyClassName]);
    if ((m.sourceEntityName && ![self sourceEntityForEntityMapping:m]) || (m.destinationEntityName && ![self destinationEntityForEntityMapping:m]))
      return ApxDataError(error, NSCoreDataError, [NSString stringWithFormat:@"The entity mapping %@ is of other models.", m.name]);
    [policies addObject:[cls new]];
  }
  float steps = MAX(mappings.count, 1u) * 3 + 1, done = 0;
  for (int stage = 0; stage < 3; stage++)
    for (NSUInteger i = 0; i < mappings.count; i++) {
      NSEntityMapping *m = _currentEntityMapping = mappings[i];
      NSEntityMigrationPolicy *policy = policies[i];
      if (stage == 0) {
        NSArray *sources = [policy beginEntityMapping:m manager:self error:error] ? [self _apxSourcesOf:m policy:policy error:error] : nil;
        if (!sources) return NO;
        for (NSManagedObject *o in sources) {
          if (![self _apxGoesOn:error] || ![policy createDestinationInstancesForSourceInstance:o entityMapping:m manager:self error:error]) return NO;
        }
        if (![policy endInstanceCreationForEntityMapping:m manager:self error:error]) return NO;
      } else if (stage == 1) {
        for (NSManagedObject *o in [self destinationInstancesForEntityMappingNamed:m.name sourceInstances:nil]) {
          if (![self _apxGoesOn:error] || ![policy createRelationshipsForDestinationInstance:o entityMapping:m manager:self error:error]) return NO;
        }
        if (![policy endRelationshipCreationForEntityMapping:m manager:self error:error]) return NO;
      } else if (![policy performCustomValidationForEntityMapping:m manager:self error:error] ||
                 ![policy endEntityMapping:m manager:self error:error]) return NO;
      _migrationProgress = ++done / steps;
    }
  return [self _apxGoesOn:error] && [_destinationContext save:error];
}
static NSManagedObjectContext *migrating(NSPersistentStoreCoordinator *stores) {
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = stores;
  context._apxPlain = YES;
  return context;
}
- (BOOL)migrateStoreFromURL:(NSURL *)sourceURL type:(NSString *)sourceType options:(NSDictionary *)sourceOptions
           withMappingModel:(NSMappingModel *)mapping toDestinationURL:(NSURL *)destinationURL
            destinationType:(NSString *)destinationType destinationOptions:(NSDictionary *)destinationOptions error:(NSError **)error {
  _migrationProgress = 0;
  if (![self _apxGoesOn:error]) return NO;
  NSFileManager *files = NSFileManager.defaultManager;
  if (!sourceURL.isFileURL || !destinationURL.isFileURL || ![sourceType isEqual:NSSQLiteStoreType] ||
      ![destinationType isEqual:NSSQLiteStoreType] || ![files attributesOfItemAtPath:sourceURL.path error:NULL].fileSize ||
      [files fileExistsAtPath:destinationURL.path]) {
    return ApxDataError(error, NSPersistentStoreOpenError, @"Migration needs an existing SQLite source and a new file URL.");
  }
  if (!mapping) return ApxDataError(error, NSMigrationError, @"Migration needs a mapping model.");
  if (mapping.entityMappingsByName.count != mapping.entityMappings.count)
    return ApxDataError(error, NSMigrationError, @"Two entity mappings have the same name.");
  _mappingModel = mapping;
  _associations = [NSMutableDictionary dictionary];
  NSMutableDictionary *options = [sourceOptions mutableCopy] ?: [NSMutableDictionary dictionary];
  options[NSMigratePersistentStoresAutomaticallyOption] = @NO;
  options[NSReadOnlyPersistentStoreOption] = @YES;
  NSURL *temp = [destinationURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
  NSPersistentStoreCoordinator *input = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:_sourceModel];
  NSPersistentStoreCoordinator *output = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:_destinationModel];
  BOOL ok = NO;
  @try {
    ok = [input addPersistentStoreWithType:sourceType configuration:nil URL:sourceURL options:options error:error] &&
         [output addPersistentStoreWithType:destinationType configuration:nil URL:temp options:destinationOptions error:error];
    if (ok) {
      _sourceContext = migrating(input);
      _destinationContext = migrating(output);
      __block BOOL copied = NO;
      __block NSError *why = nil;
      // On the queues of both: what a context puts off to its queue must not run in the middle of this.
      [_sourceContext performBlockAndWait:^{
        [self->_destinationContext performBlockAndWait:^{
          NSError *e = nil;
          copied = [self _apxCopy:&e], why = e;
        }];
      }];
      if (!copied && error) *error = why;
      ok = copied && [self _apxGoesOn:error] && [files moveItemAtURL:temp toURL:destinationURL error:error];
    }
  } @finally {
    if (!ok) [files removeItemAtURL:temp error:NULL];
    [self _apxClear];
  }
  if (ok) _migrationProgress = 1;
  return ok;
}
@end
