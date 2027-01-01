// The two kinds of store that an app can write itself. An atomic one gives all its objects when it opens and takes all of them when it
// saves; an incremental one is asked for what somebody needs. Both know an object by a reference of theirs; what these are to the
// contexts is in CoreData.m, and what a context does otherwise for an incremental store in Context.m.
#import "Managed_Private.h"

// ---- Atomic ----
@implementation NSAtomicStoreCacheNode
- (instancetype)initWithObjectID:(NSManagedObjectID *)moid {
  if (!moid) return nil;
  if ((self = [super init])) _objectID = moid;
  return self;
}
- (id)valueForKey:(NSString *)key { return _objectID.entity.propertiesByName[key] ? _propertyCache[key] : [super valueForKey:key]; }
- (void)setValue:(id)value forKey:(NSString *)key {
  if (!_objectID.entity.propertiesByName[key]) { [super setValue:value forKey:key]; return; }
  if (value && !_propertyCache) _propertyCache = [NSMutableDictionary dictionary];
  _propertyCache[key] = value;
}
@end

@implementation NSAtomicStore {
  NSMutableDictionary<NSString *, NSAtomicStoreCacheNode *> *_nodes;
  BOOL _saves;  // the nodes change with the rows, and not the other way round
}
- (instancetype)initWithPersistentStoreCoordinator:(NSPersistentStoreCoordinator *)root configurationName:(NSString *)name URL:(NSURL *)url options:(NSDictionary *)options {
  if ((self = [super initWithPersistentStoreCoordinator:root configurationName:name URL:url options:options])) _nodes = [NSMutableDictionary dictionary];
  return self;
}
static void overridden(id self, SEL method) {
  [NSException raise:NSInvalidArgumentException format:@"%@ has to override -%@.", [self class], NSStringFromSelector(method)];
}
- (BOOL)load:(NSError **)error { overridden(self, _cmd); return NO; }
- (BOOL)save:(NSError **)error { overridden(self, _cmd); return NO; }
- (NSAtomicStoreCacheNode *)newCacheNodeForManagedObject:(NSManagedObject *)object { overridden(self, _cmd); return nil; }
- (void)updateCacheNode:(NSAtomicStoreCacheNode *)node fromManagedObject:(NSManagedObject *)object { overridden(self, _cmd); }
- (id)newReferenceObjectForManagedObject:(NSManagedObject *)object { overridden(self, _cmd); return nil; }
- (NSManagedObjectID *)objectIDForEntity:(NSEntityDescription *)entity referenceObject:(id)data { return [self _apxIDOf:entity reference:data]; }
- (id)referenceObjectForObjectID:(NSManagedObjectID *)oid { return [self _apxReferenceIn:oid]; }
- (NSSet *)cacheNodes { @synchronized (self) { return [NSSet setWithArray:_nodes.allValues]; } }
- (NSAtomicStoreCacheNode *)cacheNodeForObjectID:(NSManagedObjectID *)oid { @synchronized (self) { return oid ? _nodes[oid._apxKey] : nil; } }
- (void)addCacheNodes:(NSSet<NSAtomicStoreCacheNode *> *)nodes {
  @synchronized (self) {
    for (NSAtomicStoreCacheNode *n in nodes) _nodes[n.objectID._apxKey] = n;
    if (!_saves) [self _apxSetRows:[self _apxRowsOfNodes]];
  }
}
- (void)willRemoveCacheNodes:(NSSet<NSAtomicStoreCacheNode *> *)nodes {
  @synchronized (self) { for (NSAtomicStoreCacheNode *n in nodes) [_nodes removeObjectForKey:n.objectID._apxKey]; }
}
// Nodes that are related hold each other, and their IDs hold the store: without their values they go.
- (void)_apxEnd {
  @synchronized (self) {
    for (NSAtomicStoreCacheNode *n in _nodes.allValues) n.propertyCache = nil;
    [_nodes removeAllObjects];
  }
}
static NSArray<NSString *> *keysOf(id nodes) {
  NSMutableArray *keys = [NSMutableArray array];
  if ([nodes conformsToProtocol:@protocol(NSFastEnumeration)])
    for (id n in nodes) if ([n respondsToSelector:@selector(objectID)] && [n objectID]) [keys addObject:[n objectID]._apxKey];
  return keys;
}
- (NSDictionary *)_apxRowsOfNodes {
  NSMutableDictionary *rows = [NSMutableDictionary dictionary];
  for (NSString *key in _nodes) {
    NSAtomicStoreCacheNode *node = _nodes[key];
    NSEntityDescription *entity = node.objectID.entity;
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSPropertyDescription *p in entity.properties) {
      if (p.transient || [p isKindOfClass:NSFetchedPropertyDescription.class]) continue;
      id value = [node valueForKey:p.name];
      if (value == NSNull.null) value = nil;
      NSRelationshipDescription *r = entity.relationshipsByName[p.name];
      if (!r) values[p.name] = value ? ApxStoredValue((NSAttributeDescription *)p, value) : nil;
      else if (r.toMany) values[p.name] = r.ordered ? keysOf(value) : [keysOf(value) sortedArrayUsingSelector:@selector(compare:)];
      else values[p.name] = value ? keysOf(@[value]).firstObject : nil;
    }
    rows[key] = @{@"entity":entity.name, @"values":values};
  }
  return rows;
}
- (BOOL)_apxStart:(NSError **)error {
  _saves = YES;  // the nodes may get their values after they were added
  BOOL loaded = [self load:error];
  _saves = NO;
  if (loaded) @synchronized (self) { [self _apxSetRows:[self _apxRowsOfNodes]]; }
  return loaded;
}
// The nodes get the defaults, so that the next save writes them.
- (void)_apxFillIn:(NSDictionary<NSString *, NSArray<NSString *> *> *)added {
  @synchronized (self) {
    for (NSAtomicStoreCacheNode *n in _nodes.allValues) {
      NSEntityDescription *entity = n.objectID.entity;
      for (NSString *field in added[entity.name]) {
        id value = [n valueForKey:field], stored = entity._apxDefaults[field];
        if (stored && (!value || value == NSNull.null)) [n setValue:ApxLiveValue(entity.attributesByName[field], stored) forKey:field];
      }
    }
    [self _apxSetRows:[self _apxRowsOfNodes]];
  }
}
- (BOOL)_apxObtain:(NSArray<NSManagedObject *> *)objects error:(NSError **)error {
  NSMutableArray *references = [NSMutableArray array];
  for (NSManagedObject *o in objects) {
    id one = [self newReferenceObjectForManagedObject:o];
    if (one) [references addObject:one];
  }
  return [self _apxName:objects references:references error:error];
}
- (BOOL)_apxCommit:(NSDictionary *)rows replacing:(NSDictionary *)old context:(NSManagedObjectContext *)context moved:(BOOL *)moved error:(NSError **)error {
  if (moved) *moved = NO;
  @synchronized (self) {
    if (self.readOnly) return ApxDataError(error, NSPersistentStoreSaveError, @"The store is read only.");
    if (self._apxRows != old) {
      if (moved) *moved = YES;
      return ApxDataError(error, NSManagedObjectMergeError, @"The store changed during the save.");
    }
    NSMutableDictionary<NSString *, NSAtomicStoreCacheNode *> *before = [_nodes mutableCopy];
    NSMapTable<NSAtomicStoreCacheNode *, NSDictionary *> *values = [NSMapTable strongToStrongObjectsMapTable];  // for a save that fails
    NSMutableArray<NSManagedObject *> *new = [NSMutableArray array];
    NSMutableSet *gone = [NSMutableSet set];
    NSMutableArray<NSString *> *lost = [NSMutableArray array];
    NSError *wrong = nil;
    BOOL ok = YES;
    _saves = YES;
    @try {
      for (NSString *key in [rows.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if (old[key]) continue;
        NSManagedObject *o = [context _apxObject:key];
        NSAtomicStoreCacheNode *node = o ? [self newCacheNodeForManagedObject:o] : nil;
        if (!node) { ok = ApxDataError(&wrong, NSPersistentStoreSaveError, @"The store made no node for a new object."); break; }
        [self addCacheNodes:[NSSet setWithObject:node]];
        [new addObject:o];
      }
      // UNDOCUMENTED: a new object whose relationships lead to others that had no node yet gets its values once more.
      if (ok) for (NSManagedObject *o in new) if (new.count > 1 && o.entity.relationshipsByName.count) [self updateCacheNode:_nodes[o.objectID._apxKey] fromManagedObject:o];
      if (ok) for (NSString *key in old) {
        NSAtomicStoreCacheNode *node = _nodes[key];
        if (!rows[key]) { [lost addObject:key]; if (node) [gone addObject:node]; continue; }
        if (!node || [rows[key] isEqual:old[key]]) continue;
        [values setObject:[NSDictionary dictionaryWithDictionary:node.propertyCache] forKey:node];
        [self updateCacheNode:node fromManagedObject:[context _apxObject:key]];
      }
      if (ok) {
        if (gone.count) [self willRemoveCacheNodes:gone];
        [_nodes removeObjectsForKeys:lost];
        ok = [self save:&wrong];
      }
    } @finally {
      _saves = NO;
      if (!ok) for (NSAtomicStoreCacheNode *node in values) node.propertyCache = [[values objectForKey:node] mutableCopy];
      if (!ok) _nodes = before;
    }
    if (!ok) {
      if (!wrong) ApxDataError(&wrong, NSPersistentStoreSaveError, @"The store could not be saved.");
      if (error) *error = wrong;
      return NO;
    }
    for (NSAtomicStoreCacheNode *n in gone) n.propertyCache = nil;
    for (NSString *key in lost) [self _apxUnname:key];
    [self _apxSetRows:rows];
  }
  return YES;
}
@end

// ---- Incremental ----
@implementation NSIncrementalStoreNode {
  NSDictionary *_values;
}
- (instancetype)initWithObjectID:(NSManagedObjectID *)objectID withValues:(NSDictionary *)values version:(uint64_t)version {
  if ((self = [super init])) _objectID = objectID, _values = [values copy], _version = version;
  return self;
}
- (void)updateWithValues:(NSDictionary *)values version:(uint64_t)version { _values = [values copy], _version = version; }
- (id)valueForPropertyDescription:(NSPropertyDescription *)p { return _values[p.name]; }
@end

@implementation NSIncrementalStore {
  NSMutableDictionary<NSString *, NSDictionary *> *_known;
  NSCountedSet<NSString *> *_used;
}
- (instancetype)initWithPersistentStoreCoordinator:(NSPersistentStoreCoordinator *)root configurationName:(NSString *)name URL:(NSURL *)url options:(NSDictionary *)options {
  if ((self = [super initWithPersistentStoreCoordinator:root configurationName:name URL:url options:options]))
    _known = [NSMutableDictionary dictionary], _used = [NSCountedSet set], self.identifier = [self.class identifierForNewStoreAtURL:url];
  return self;
}
+ (id)identifierForNewStoreAtURL:(NSURL *)url { return NSUUID.UUID.UUIDString; }
- (BOOL)loadMetadata:(NSError **)error { overridden(self, _cmd); return NO; }
- (id)executeRequest:(NSPersistentStoreRequest *)request withContext:(NSManagedObjectContext *)context error:(NSError **)error { overridden(self, _cmd); return nil; }
- (NSIncrementalStoreNode *)newValuesForObjectWithID:(NSManagedObjectID *)oid withContext:(NSManagedObjectContext *)context error:(NSError **)error { overridden(self, _cmd); return nil; }
- (id)newValueForRelationship:(NSRelationshipDescription *)r forObjectWithID:(NSManagedObjectID *)oid withContext:(NSManagedObjectContext *)context error:(NSError **)error {
  overridden(self, _cmd);
  return nil;
}
- (NSArray *)obtainPermanentIDsForObjects:(NSArray *)objects error:(NSError **)error { overridden(self, _cmd); return nil; }
- (NSManagedObjectID *)newObjectIDForEntity:(NSEntityDescription *)entity referenceObject:(id)data { return [self _apxIDOf:entity reference:data]; }
- (id)referenceObjectForObjectID:(NSManagedObjectID *)oid { return [self _apxReferenceIn:oid]; }
- (void)managedObjectContextDidRegisterObjectsWithIDs:(NSArray *)ids {}
- (void)managedObjectContextDidUnregisterObjectsWithIDs:(NSArray *)ids {}

- (BOOL)_apxAsks { return YES; }
- (BOOL)_apxKnows:(NSString *)key { @synchronized (self) { return _known[key] != nil; } }
- (NSDictionary *)_apxRows {
  @synchronized (self) {
    NSDictionary *rows = super._apxRows;
    if (rows) return rows;
    [self _apxSetRows:_known];
    return super._apxRows;
  }
}
- (void)_apxForget:(NSArray<NSString *> *)keys {
  @synchronized (self) {
    [_known removeObjectsForKeys:keys];
    if (keys.count) [self _apxSetRows:nil];
  }
}
- (NSManagedObjectID *)_apxID:(NSString *)key {
  NSString *name = [[self _apxReferenceOf:key] componentsSeparatedByString:@"."].firstObject;
  NSEntityDescription *entity = name ? self.persistentStoreCoordinator.managedObjectModel.entitiesByName[name] : nil;
  return entity ? ApxObjectID(key, entity, self) : nil;
}
- (void)_apxUses:(NSArray<NSString *> *)keys on:(BOOL)on {
  NSMutableArray *ids = [NSMutableArray array];
  for (NSString *key in keys) {
    NSManagedObjectID *oid = [self _apxID:key];
    if (oid) [ids addObject:oid];
    @synchronized (self) {
      if (on) { [_used addObject:key]; continue; }
      [_used removeObject:key];
      if (![_used containsObject:key] && _known[key]) { [_known removeObjectForKey:key]; [self _apxSetRows:nil]; }  // nobody has it: it is read anew
    }
  }
  if (!ids.count) return;
  if (on) [self managedObjectContextDidRegisterObjectsWithIDs:ids]; else [self managedObjectContextDidUnregisterObjectsWithIDs:ids];
}
// The app's code runs without the lock: it may wait for a queue that is in here.
- (NSDictionary *)_apxRow:(NSString *)key context:(NSManagedObjectContext *)context {
  NSDictionary *row;
  @synchronized (self) { row = _known[key]; }
  NSManagedObjectID *oid = row ? nil : [self _apxID:key];
  if (!oid) return row;
  NSError *error = nil;
  NSIncrementalStoreNode *node = [self newValuesForObjectWithID:oid withContext:context error:&error];
  if (!node) return nil;
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  for (NSPropertyDescription *p in oid.entity.properties) {
    if (p.transient || [p isKindOfClass:NSFetchedPropertyDescription.class]) continue;
    NSRelationshipDescription *r = oid.entity.relationshipsByName[p.name];
    id value = r.toMany ? nil : [node valueForPropertyDescription:p];
    if (r && !value) {
      value = [self newValueForRelationship:r forObjectWithID:oid withContext:context error:&error];
      if (!value) apx_log([NSString stringWithFormat:@"Core Data: the app's store gave no value for the relationship %@: %@", r.name, error].UTF8String);
    }
    if (value == NSNull.null) value = nil;
    if (!r) { values[p.name] = value ? ApxStoredValue((NSAttributeDescription *)p, value) : nil; continue; }
    NSMutableArray *keys = [NSMutableArray array];
    id<NSFastEnumeration> members = !r.toMany && value ? @[value] : [value conformsToProtocol:@protocol(NSFastEnumeration)] && ![value isKindOfClass:NSDictionary.class] ? value : @[];
    for (id one in members) if ([one isKindOfClass:NSManagedObjectID.class]) [keys addObject:[one _apxKey]];
    if (r.toMany && !r.ordered) [keys sortUsingSelector:@selector(compare:)];
    values[p.name] = r.toMany ? [keys copy] : keys.firstObject;
  }
  row = @{@"entity":oid.entity.name, @"values":[values copy]};
  @synchronized (self) {
    if (_known[key]) return _known[key];
    _known[key] = row;
    [self _apxSetRows:nil];
  }
  return row;
}
- (BOOL)_apxObtain:(NSArray<NSManagedObject *> *)objects error:(NSError **)error {
  NSArray<NSManagedObjectID *> *ids = [self obtainPermanentIDsForObjects:objects error:error];
  if (!ids) return NO;
  NSMutableArray *references = [NSMutableArray array];
  for (NSManagedObjectID *oid in ids) {
    id one = [self _apxReferenceIn:oid];
    if (one) [references addObject:one];
  }
  return [self _apxName:objects references:references error:error];
}
- (BOOL)_apxCommit:(NSDictionary *)rows replacing:(NSDictionary *)old context:(NSManagedObjectContext *)context moved:(BOOL *)moved error:(NSError **)error {
  if (moved) *moved = NO;
  if (self.readOnly) return ApxDataError(error, NSPersistentStoreSaveError, @"The store is read only.");
  @synchronized (self) {
    if (self._apxRows != old) {
      if (moved) *moved = YES;
      return ApxDataError(error, NSManagedObjectMergeError, @"The store changed during the save.");
    }
  }
  NSMutableSet *inserted = [NSMutableSet set], *updated = [NSMutableSet set], *deleted = [NSMutableSet set];
  NSMutableArray<NSString *> *changed = [NSMutableArray array];
  NSMutableSet *all = [NSMutableSet setWithArray:rows.allKeys];
  [all addObjectsFromArray:old.allKeys];
  for (NSString *key in all) {
    if (old[key] == rows[key] || [old[key] isEqual:rows[key]]) continue;
    [changed addObject:key];
    NSManagedObject *o = [context _apxObject:key];
    if (o) [!old[key] ? inserted : !rows[key] ? deleted : updated addObject:o];
  }
  NSSaveChangesRequest *request = [[NSSaveChangesRequest alloc] initWithInsertedObjects:inserted updatedObjects:updated deletedObjects:deleted lockedObjects:[NSSet set]];
  request.affectedStores = @[self];
  NSError *wrong = nil;
  if (changed.count && ![self executeRequest:request withContext:context error:&wrong]) {
    if (!wrong) ApxDataError(&wrong, NSPersistentStoreSaveError, @"The store could not be saved.");
    if (error) *error = wrong;
    return NO;
  }
  @synchronized (self) {
    for (NSString *key in changed) _known[key] = rows[key];
    [self _apxSetRows:nil];
  }
  for (NSString *key in changed) if (!rows[key]) [self _apxUnname:key];
  return YES;
}
@end
