// A batch works on the committed store snapshot. No object is registered,
// refreshed, saved or deleted in the caller's context. Like a remote save,
// the IDs in a result can be used to explicitly merge its changes.
#import "Managed_Private.h"

@implementation NSPersistentStoreRequest
- (NSPersistentStoreRequestType)requestType {
  if ([self isKindOfClass:NSFetchRequest.class] || [self isKindOfClass:NSAsynchronousFetchRequest.class]) return NSFetchRequestType;
  if ([self isKindOfClass:NSSaveChangesRequest.class]) return NSSaveRequestType;
  if ([self isKindOfClass:NSBatchInsertRequest.class]) return NSBatchInsertRequestType;
  if ([self isKindOfClass:NSBatchUpdateRequest.class]) return NSBatchUpdateRequestType;
  if ([self isKindOfClass:NSBatchDeleteRequest.class]) return NSBatchDeleteRequestType;
  [NSException raise:NSInvalidArgumentException format:@"Unsupported persistent store request."];
  return 0;
}
- (id)copyWithZone:(NSZone *)zone {
  NSPersistentStoreRequest *copy = [[self.class alloc] init];
  copy.affectedStores = self.affectedStores;
  return copy;
}
@end
@implementation NSPersistentStoreResult
@end

@implementation NSBatchInsertRequest
+ (instancetype)batchInsertRequestWithEntityName:(NSString *)name objects:(NSArray *)objects {
  return [[self alloc] initWithEntityName:name objects:objects];
}
- (instancetype)initWithEntityName:(NSString *)name objects:(NSArray *)objects {
  if ((self = [super init])) {
    _entityName = [name copy];
    _objectsToInsert = [objects copy];
  }
  return self;
}
- (instancetype)initWithEntity:(NSEntityDescription *)e objects:(NSArray *)objects {
  if ((self = [self initWithEntityName:e.name objects:objects])) _entity = e;
  return self;
}
+ (instancetype)batchInsertRequestWithEntityName:(NSString *)name dictionaryHandler:(BOOL (^)(NSMutableDictionary<NSString *, id> *))handler {
  return [[self alloc] initWithEntityName:name dictionaryHandler:handler];
}
+ (instancetype)batchInsertRequestWithEntityName:(NSString *)name managedObjectHandler:(BOOL (^)(NSManagedObject *))handler {
  return [[self alloc] initWithEntityName:name managedObjectHandler:handler];
}
- (instancetype)initWithEntityName:(NSString *)name dictionaryHandler:(BOOL (^)(NSMutableDictionary<NSString *, id> *))handler {
  if ((self = [super init])) {
    _entityName = [name copy];
    _dictionaryHandler = [handler copy];
  }
  return self;
}
- (instancetype)initWithEntityName:(NSString *)name managedObjectHandler:(BOOL (^)(NSManagedObject *))handler {
  if ((self = [super init])) {
    _entityName = [name copy];
    _managedObjectHandler = [handler copy];
  }
  return self;
}
- (instancetype)initWithEntity:(NSEntityDescription *)e dictionaryHandler:(BOOL (^)(NSMutableDictionary<NSString *, id> *))handler {
  if ((self = [self initWithEntityName:e.name dictionaryHandler:handler])) _entity = e;
  return self;
}
- (instancetype)initWithEntity:(NSEntityDescription *)e managedObjectHandler:(BOOL (^)(NSManagedObject *))handler {
  if ((self = [self initWithEntityName:e.name managedObjectHandler:handler])) _entity = e;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSBatchInsertRequest *copy = [super copyWithZone:zone];
  copy->_entity = _entity;
  copy->_entityName = _entityName;
  copy.objectsToInsert = self.objectsToInsert;
  copy.dictionaryHandler = self.dictionaryHandler;
  copy.managedObjectHandler = self.managedObjectHandler;
  copy.resultType = self.resultType;
  return copy;
}
@end

@implementation NSBatchUpdateRequest
+ (instancetype)batchUpdateRequestWithEntityName:(NSString *)name { return [[self alloc] initWithEntityName:name]; }
- (instancetype)initWithEntityName:(NSString *)name {
  if ((self = [super init])) {
    _entityName = [name copy];
    _includesSubentities = YES;
  }
  return self;
}
- (instancetype)initWithEntity:(NSEntityDescription *)e {
  if ((self = [self initWithEntityName:e.name])) _entity = e;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSBatchUpdateRequest *copy = [super copyWithZone:zone];
  copy->_entity = _entity;
  copy->_entityName = _entityName;
  copy.includesSubentities = self.includesSubentities;
  copy.predicate = self.predicate;
  copy.propertiesToUpdate = self.propertiesToUpdate;
  copy.resultType = self.resultType;
  return copy;
}
@end

@interface NSBatchDeleteRequest ()
@property (nonatomic, copy) NSArray *_apxIDs;
@end
@implementation NSBatchDeleteRequest
- (instancetype)initWithFetchRequest:(NSFetchRequest *)fetch {
  if ((self = [super init])) _fetchRequest = [fetch copy];
  return self;
}
- (instancetype)initWithObjectIDs:(NSArray<NSManagedObjectID *> *)ids {
  if (!ids.count) [NSException raise:NSInvalidArgumentException format:@"A batch delete needs at least one object ID."];
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:ids.firstObject.entity.name];
  fetch.predicate = [NSPredicate predicateWithFormat:@"SELF IN %@", ids];
  if ((self = [self initWithFetchRequest:fetch])) self._apxIDs = ids;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSBatchDeleteRequest *copy = [super copyWithZone:zone];
  copy->_fetchRequest = [_fetchRequest copy];
  copy._apxIDs = self._apxIDs;
  copy.resultType = self.resultType;
  return copy;
}
@end

#define BATCH_RESULT(Name) \
@implementation NSBatch##Name##Result \
- (instancetype)_initApxResult:(id)value type:(NSBatch##Name##RequestResultType)type { \
  if ((self = [super init])) { _result = value; _resultType = type; } \
  return self; \
} \
@end
BATCH_RESULT(Insert)
BATCH_RESULT(Update)
BATCH_RESULT(Delete)

// Takes an object out of the rows as its delete rules say. In what remains nothing refers to it.
static void removeRow(NSMutableDictionary *rows, NSManagedObjectModel *model, NSString *key) {
  NSDictionary *gone = rows[key];
  if (!gone) return;
  [rows removeObjectForKey:key];
  for (NSRelationshipDescription *r in [model.entitiesByName[gone[@"entity"]] relationshipsByName].allValues) {
    id value = gone[@"values"][r.name];
    for (NSString *other in !value ? @[] : r.toMany ? value : @[value]) {
      if (r.deleteRule == NSCascadeDeleteRule) { removeRow(rows, model, other); continue; }
      NSRelationshipDescription *back = r.inverseRelationship;
      NSMutableDictionary *record = [rows[other] mutableCopy];
      if (!back || !record) continue;
      NSMutableDictionary *values = [record[@"values"] mutableCopy];
      if (back.toMany) {
        NSMutableArray *members = [values[back.name] mutableCopy];
        [members removeObject:key];
        values[back.name] = members;
      } else [values removeObjectForKey:back.name];
      record[@"values"] = values;
      rows[other] = record;
    }
  }
}
// Inserted rows that repeat the unique values of others: as the context's merge policy says, the earlier row takes the new
// attributes or stays as it is.
BOOL ApxUniqueRows(NSMutableDictionary *rows, NSMutableArray<NSManagedObjectID *> *inserted, NSEntityDescription *entity,
                   NSMergePolicyType policy, NSError **error) {
  for (NSArray *names in entity._apxUnique) {
    NSArray *(^tuple)(NSString *) = ^NSArray *(NSString *key) {
      NSMutableArray *all = [NSMutableArray array];
      for (NSString *name in names) {
        id value = rows[key][@"values"][name];
        if (!value) return nil;
        [all addObject:value];
      }
      return all;
    };
    NSSet *new = [NSSet setWithArray:[inserted valueForKey:@"_apxKey"]];
    NSMutableDictionary<NSArray *, NSString *> *owners = [NSMutableDictionary dictionary];
    for (NSString *key in rows)
      if (![new containsObject:key] && [rows[key][@"entity"] isEqual:entity.name]) { NSArray *t = tuple(key); if (t) owners[t] = key; }
    for (NSManagedObjectID *oid in [inserted copy]) {
      NSArray *t = tuple(oid._apxKey);
      NSString *owner = t ? owners[t] : nil;
      if (!t) continue;
      if (!owner) { owners[t] = oid._apxKey; continue; }
      if (policy == NSErrorMergePolicyType)
        return ApxDataError(error, NSManagedObjectConstraintMergeError, @"A batch insert repeats the values of a uniqueness constraint.");
      if (policy == NSMergeByPropertyObjectTrumpMergePolicyType || policy == NSOverwriteMergePolicyType) {
        NSMutableDictionary *values = [rows[owner][@"values"] mutableCopy];
        [values addEntriesFromDictionary:rows[oid._apxKey][@"values"]];
        rows[owner] = @{@"entity":entity.name, @"values":[values copy]};
      }
      [rows removeObjectForKey:oid._apxKey];
      [inserted removeObject:oid];
    }
  }
  return YES;
}

// `object` is the row that an update changes, for the expressions of its new values.
static BOOL batchValues(NSEntityDescription *entity, NSDictionary *fields, NSManagedObject *object, NSMutableDictionary *values, NSError **error) {
  if (![fields isKindOfClass:NSDictionary.class])
    return ApxDataError(error, NSManagedObjectValidationError, @"Expected a dictionary of attributes.");
  for (id property in fields) {
    NSString *key = [property isKindOfClass:NSAttributeDescription.class] ? [property name] : property;
    NSAttributeDescription *a = entity.attributesByName[key];
    if (!a || a.transient) return ApxDataError(error, NSManagedObjectValidationError, @"Expected a stored attribute.");
    id value = fields[property];
    if ([value isKindOfClass:NSExpression.class]) {
      if ([value expressionType] != NSConstantValueExpressionType && !object)
        return ApxDataError(error, NSCoreDataError, @"The expressions of a batch insert must be constant.");
      @try { value = [value expressionValueWithObject:object context:nil]; }
      @catch (NSException *e) { return ApxDataError(error, NSCoreDataError, [NSString stringWithFormat:@"%@: %@", key, e.reason]); }
      if ([value isKindOfClass:NSNumber.class] && (a.attributeType == NSInteger16AttributeType ||
          a.attributeType == NSInteger32AttributeType || a.attributeType == NSInteger64AttributeType)) value = @([value longLongValue]);
    }
    if (value == NSNull.null) value = nil;
    if (value && ((a.attributeType == NSUUIDAttributeType && ![value isKindOfClass:NSUUID.class]) ||
                  (a.attributeType == NSURIAttributeType && ![value isKindOfClass:NSURL.class]) ||
                  (a.attributeType == NSDecimalAttributeType && ![value isKindOfClass:NSNumber.class])))
      return ApxDataError(error, NSManagedObjectValidationError, @"Invalid batch attribute type.");
    values[key] = ApxStoredValue(a, value);
  }
  for (NSAttributeDescription *a in entity.attributesByName.allValues)
    if (!a.transient && !a.optional && !values[a.name])
      return ApxDataError(error, NSValidationMissingMandatoryPropertyError, @"A required attribute is missing.");
  return YES;
}

@implementation NSManagedObjectContext (ApxBatch)
- (NSPersistentStoreResult *)_apxBatch:(NSPersistentStoreRequest *)request error:(NSError **)error {
  NSBatchInsertRequest *insert = [request isKindOfClass:NSBatchInsertRequest.class] ? (id)request : nil;
  NSBatchUpdateRequest *update = [request isKindOfClass:NSBatchUpdateRequest.class] ? (id)request : nil;
  NSBatchDeleteRequest *remove = [request isKindOfClass:NSBatchDeleteRequest.class] ? (id)request : nil;
  NSFetchRequest *fetch = remove.fetchRequest;
  NSString *name = insert.entityName ?: update.entityName ?: fetch.entity.name ?: fetch.entityName;
  NSEntityDescription *entity = name ? self._apxModel.entitiesByName[name] : nil;
  NSEntityDescription *specified = insert.entity ?: update.entity ?: fetch.entity;
  NSMutableArray<NSPersistentStore *> *stores = [NSMutableArray array];  // each on its own; what is inserted goes to the first
  for (NSPersistentStore *s in request.affectedStores ?: self.persistentStoreCoordinator.persistentStores)
    if ([self.persistentStoreCoordinator.persistentStores containsObject:s] && [s _apxTakes:entity] && !(insert && stores.count)) [stores addObject:s];
  NSUInteger type = insert ? insert.resultType : update ? update.resultType : remove.resultType;
  if (!stores.count || !entity || (specified && entity != specified) ||
      (insert && !insert.objectsToInsert && !insert.dictionaryHandler && !insert.managedObjectHandler) || (update && !update.propertiesToUpdate.count) || type > 2) {
    ApxDataError(error, NSCoreDataError, @"Invalid batch request, entity or store.");
    return nil;
  }
  for (NSPersistentStore *s in stores)
    if (![s.type isEqual:NSSQLiteStoreType]) {  // as documented, only that one runs them
      ApxDataError(error, NSCoreDataError, @"Batch requests need a SQLite store.");
      return nil;
    }
  for (NSManagedObjectID *oid in remove._apxIDs)
    if (![oid.entity isKindOfEntity:entity] || ![stores containsObject:oid.persistentStore] || oid.temporaryID) {
      ApxDataError(error, NSCoreDataError, @"Batch delete needs permanent IDs in the same entity and store.");
      return nil;
    }
  // What the handlers give is asked for once, even if the rows are built again after another context's save.
  NSMutableArray *objects;
  if (insert.dictionaryHandler) {
    objects = [NSMutableArray array];
    for (;;) {
      NSMutableDictionary *fields = [NSMutableDictionary dictionary];
      if (insert.dictionaryHandler(fields)) break;
      [objects addObject:fields];
    }
  } else if (insert.managedObjectHandler) {
    objects = [NSMutableArray array];
    for (;;) {
      NSManagedObject *o = [[entity._apxClass alloc] initWithEntity:entity insertIntoManagedObjectContext:nil];
      if (insert.managedObjectHandler(o)) break;
      [objects addObject:o._apxValues];
    }
  }
  NSMutableArray<NSManagedObjectID *> *every = [NSMutableArray array], *ids;
  for (NSPersistentStore *store in stores) {
    for (;;) {
      NSDictionary *old = store._apxRows;
      NSMutableDictionary *rows = [old mutableCopy];
      ids = [NSMutableArray array];
      if (insert) {
        for (NSDictionary *fields in objects ?: insert.objectsToInsert) {
          NSMutableDictionary *values = [entity._apxDefaults mutableCopy];
          if (insert.managedObjectHandler) [values addEntriesFromDictionary:fields];  // stored values already
          else if (!batchValues(entity, fields, nil, values, error)) return nil;
          for (NSRelationshipDescription *r in entity.relationshipsByName.allValues)
            if (!r.optional) {
              ApxDataError(error, NSValidationMissingMandatoryPropertyError, @"A batch insert cannot set a required relationship.");
              return nil;
            }
          NSManagedObjectID *oid = ApxObjectID(ApxNewKey(), entity, store);
          rows[oid._apxKey] = @{@"entity":name, @"values":[values copy]};
          [ids addObject:oid];
        }
        if (!ApxUniqueRows(rows, ids, entity, self._apxPolicy, error)) return nil;
      } else if (remove._apxIDs) {
        for (NSManagedObjectID *oid in remove._apxIDs) {
          if (oid.persistentStore == store && rows[oid._apxKey]) {
            [ids addObject:oid];
            removeRow(rows, self._apxModel, oid._apxKey);
          }
        }
      } else {
        // Match committed data in a separate context. If somebody saves in between, the commit says so.
        NSManagedObjectContext *reader = [NSManagedObjectContext new];
        reader.persistentStoreCoordinator = self.persistentStoreCoordinator;
        NSFetchRequest *selection = fetch ? [fetch copy] : [NSFetchRequest fetchRequestWithEntityName:name];
        if (update) {
          selection.predicate = update.predicate;
          selection.includesSubentities = update.includesSubentities;
        }
        selection.resultType = NSManagedObjectIDResultType;
        selection.affectedStores = @[store];
        __block NSArray *matches;
        __block NSError *failure;
        NSMutableDictionary<NSString *, NSDictionary *> *next = [NSMutableDictionary dictionary];
        [reader performBlockAndWait:^{
          matches = [reader executeFetchRequest:selection error:&failure];
          for (NSManagedObjectID *oid in update ? matches : nil) {
            NSMutableDictionary *values = [old[oid._apxKey][@"values"] mutableCopy];
            if (!values) continue;
            NSError *wrong = nil;
            if (!batchValues(entity, update.propertiesToUpdate, [reader _apxObject:oid._apxKey], values, &wrong)) { failure = wrong; matches = nil; return; }
            next[oid._apxKey] = @{@"entity":old[oid._apxKey][@"entity"], @"values":[values copy]};
          }
        }];
        if (!matches) {
          if (error) *error = failure;
          return nil;
        }
        for (NSManagedObjectID *oid in matches) {
          NSString *key = oid._apxKey;
          if (!old[key]) continue;  // newer than `old`, so the commit will not take
          if (update) rows[key] = next[key];
          else removeRow(rows, self._apxModel, key);
          [ids addObject:oid];
        }
      }
      BOOL moved = NO;
      if ([rows isEqual:old] || [store _apxCommit:rows replacing:old context:self moved:&moved error:error]) break;
      if (!moved) return nil;
    }
    [every addObjectsFromArray:ids];
  }
  if (error) *error = nil;
  id value = type == 0 ? @YES : type == 1 ? [every copy] : @(every.count);
  if (insert) return [[NSBatchInsertResult alloc] _initApxResult:value type:type];
  if (update) return [[NSBatchUpdateResult alloc] _initApxResult:value type:type];
  return [[NSBatchDeleteResult alloc] _initApxResult:value type:type];
}
@end
