#import "Managed_Private.h"
#include <pthread.h>

id NSErrorMergePolicy, NSMergeByPropertyObjectTrumpMergePolicy, NSMergeByPropertyStoreTrumpMergePolicy,
   NSOverwriteMergePolicy, NSRollbackMergePolicy;

@interface NSManagedObjectContext (ApxSettle)
- (void)_apxSettle:(NSManagedObject *)o policy:(NSMergePolicyType)policy;
@end

static BOOL conflicts(NSError **error, NSInteger code, NSArray *list, NSString *text) {
  if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code
                                      userInfo:@{NSPersistentStoreSaveConflictsErrorKey:list, NSLocalizedDescriptionKey:text}];
  return NO;
}

@implementation NSMergeConflict
- (instancetype)initWithSource:(NSManagedObject *)source newVersion:(NSUInteger)newVersion oldVersion:(NSUInteger)oldVersion
                cachedSnapshot:(NSDictionary *)cached persistedSnapshot:(NSDictionary *)persisted {
  if ((self = [super init])) {
    _sourceObject = source;
    _objectSnapshot = [source committedValuesForKeys:nil];
    _cachedSnapshot = cached;
    _persistedSnapshot = persisted;
    _newVersionNumber = newVersion;
    _oldVersionNumber = oldVersion;
  }
  return self;
}
@end

@implementation NSMergePolicy
- (instancetype)initWithMergeType:(NSMergePolicyType)type {
  if ((self = [super init])) _mergeType = type;
  return self;
}
- (BOOL)resolveConflicts:(NSArray *)list error:(NSError **)error {
  NSMutableArray *constraints = [NSMutableArray array], *versions = [NSMutableArray array];
  for (id c in list) [[c isKindOfClass:NSConstraintConflict.class] ? constraints : versions addObject:c];
  return (!versions.count || [self resolveOptimisticLockingVersionConflicts:versions error:error]) &&
         (!constraints.count || [self resolveConstraintConflicts:constraints error:error]);
}
// For a policy of the app's own, which may go on with the merged objects. The save itself merges for the other ones.
- (BOOL)resolveOptimisticLockingVersionConflicts:(NSArray<NSMergeConflict *> *)list error:(NSError **)error {
  if (_mergeType == NSErrorMergePolicyType) return conflicts(error, NSManagedObjectMergeError, list, @"Another context changed this object.");
  for (NSMergeConflict *c in list) [c.sourceObject.managedObjectContext _apxSettle:c.sourceObject policy:_mergeType];
  return YES;
}
// Where the object in memory wins, the one of the store is deleted, and loses its relationships. GUESS, from what open-source
// apps write merge policies for: only which of the two survives is documented.
- (BOOL)resolveConstraintConflicts:(NSArray<NSConstraintConflict *> *)list error:(NSError **)error {
  if (_mergeType == NSErrorMergePolicyType)
    return conflicts(error, NSManagedObjectConstraintMergeError, list, @"Two objects have the same value for a constraint.");
  BOOL store = _mergeType == NSMergeByPropertyStoreTrumpMergePolicyType || _mergeType == NSRollbackMergePolicyType;
  for (NSConstraintConflict *c in list) {
    NSMutableArray<NSManagedObject *> *losers = [c.conflictingObjects mutableCopy];
    if (store) { if (!c.databaseObject) [losers removeObjectAtIndex:0]; }
    else {
      [losers removeLastObject];
      if (c.databaseObject) [losers addObject:c.databaseObject];
    }
    for (NSManagedObject *o in losers) {
      // Resolving a conflict also changes inverse relationships. None of
      // those changes are user edits to replay on the next undo.
      NSManagedObjectContext *context = o.managedObjectContext;
      NSUndoManager *manager = context.undoManager;
      [manager disableUndoRegistration];
      @try {
        if (store && o.updated) [context _apxRevert:o keys:_mergeType == NSRollbackMergePolicyType ? nil : c.constraint];
        else [context _apxDrop:o];
      } @finally {
        [manager enableUndoRegistration];
      }
    }
  }
  return YES;
}
+ (NSMergePolicy *)errorMergePolicy { return NSErrorMergePolicy; }
+ (NSMergePolicy *)mergeByPropertyObjectTrumpMergePolicy { return NSMergeByPropertyObjectTrumpMergePolicy; }
+ (NSMergePolicy *)mergeByPropertyStoreTrumpMergePolicy { return NSMergeByPropertyStoreTrumpMergePolicy; }
+ (NSMergePolicy *)overwriteMergePolicy { return NSOverwriteMergePolicy; }
+ (NSMergePolicy *)rollbackMergePolicy { return NSRollbackMergePolicy; }
@end

__attribute__((constructor)) static void policies(void) {
  NSErrorMergePolicy = [[NSMergePolicy alloc] initWithMergeType:NSErrorMergePolicyType];
  NSMergeByPropertyObjectTrumpMergePolicy = [[NSMergePolicy alloc] initWithMergeType:NSMergeByPropertyObjectTrumpMergePolicyType];
  NSMergeByPropertyStoreTrumpMergePolicy = [[NSMergePolicy alloc] initWithMergeType:NSMergeByPropertyStoreTrumpMergePolicyType];
  NSOverwriteMergePolicy = [[NSMergePolicy alloc] initWithMergeType:NSOverwriteMergePolicyType];
  NSRollbackMergePolicy = [[NSMergePolicy alloc] initWithMergeType:NSRollbackMergePolicyType];
}

@implementation NSFetchRequest
+ (instancetype)fetchRequestWithEntityName:(NSString *)name { return [[self alloc] initWithEntityName:name]; }
- (instancetype)init { return [self initWithEntityName:nil]; }
- (instancetype)initWithEntityName:(NSString *)name {
  if ((self = [super init])) {
    _entityName = [name copy];
    _returnsObjectsAsFaults = _includesSubentities = _includesPropertyValues = _includesPendingChanges = YES;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSFetchRequest *r = [[NSFetchRequest alloc] initWithEntityName:_entityName];
  r.affectedStores = self.affectedStores;
  r.entity = _entity;
  r.predicate = _predicate;
  r.sortDescriptors = _sortDescriptors;
  r.fetchLimit = _fetchLimit;
  r.fetchOffset = _fetchOffset;
  r.fetchBatchSize = _fetchBatchSize;
  r.resultType = _resultType;
  r.propertiesToFetch = _propertiesToFetch;
  r.returnsObjectsAsFaults = _returnsObjectsAsFaults;
  r.includesSubentities = _includesSubentities;
  r.includesPropertyValues = _includesPropertyValues;
  r.includesPendingChanges = _includesPendingChanges;
  r.returnsDistinctResults = _returnsDistinctResults;
  r.shouldRefreshRefetchedObjects = _shouldRefreshRefetchedObjects;
  r.relationshipKeyPathsForPrefetching = _relationshipKeyPathsForPrefetching;
  r.propertiesToGroupBy = _propertiesToGroupBy;
  r.havingPredicate = _havingPredicate;
  return r;
}
- (NSArray *)execute:(NSError **)error {
  NSManagedObjectContext *context = ApxCurrentContext();
  if (!context) [NSException raise:NSInternalInconsistencyException format:@"-execute: needs a block of a managed object context."];
  return [context executeFetchRequest:self error:error];
}
@end

static BOOL same(id a, id b) { return a == b || [a isEqual:b]; }
static NSArray *membership(NSArray *base, NSArray *local, NSArray *stored) {
  if (same(local, base)) return stored;
  if (same(stored, base)) return local;
  NSMutableArray *all = [NSMutableArray arrayWithArray:stored ?: @[]];
  for (id key in base) if (![local containsObject:key]) [all removeObject:key];
  for (id key in local) if (![base containsObject:key] && ![all containsObject:key]) [all addObject:key];
  return all;
}
// The row to save for an object that changed in the store too; nil deletes it. Members that two contexts gave to one
// relationship are all kept and are no conflict: the other end says the same. (GUESS: not said for a relationship in the
// documentation.) `conflict` is what an error policy fails on.
static NSDictionary *merge(NSEntityDescription *entity, NSDictionary *base, NSDictionary *local, NSDictionary *stored,
                           NSMergePolicyType policy, BOOL *conflict) {
  *conflict = NO;
  if (same(base, stored) || (!local && !stored)) return local;
  BOOL ours = policy == NSMergeByPropertyObjectTrumpMergePolicyType || policy == NSOverwriteMergePolicyType;
  NSMutableSet *keys = [NSMutableSet setWithArray:local.allKeys];
  [keys addObjectsFromArray:base.allKeys];
  [keys addObjectsFromArray:stored.allKeys];
  for (NSString *key in keys)
    if (!stored || (!same(base[key], stored[key]) && ![entity.relationshipsByName[key] isToMany])) *conflict = YES;
  if (!stored || !local) return ours || (!*conflict && !local) ? local : stored;
  if (*conflict && policy == NSRollbackMergePolicyType) return stored;
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  for (NSString *key in keys) {
    NSRelationshipDescription *r = entity.relationshipsByName[key];
    if (r.toMany) values[key] = membership(base[key], local[key], stored[key]);
    else if (policy == NSOverwriteMergePolicyType) values[key] = local[key];
    else values[key] = same(base[key], local[key]) || (!ours && !same(stored[key], base[key])) ? stored[key] : local[key];
    if (r.toMany && !r.ordered) values[key] = [values[key] sortedArrayUsingSelector:@selector(compare:)];
  }
  return [values copy];
}

static NSDictionary *changes(NSSet *inserted, NSSet *updated, NSSet *deleted) {
  return @{NSInsertedObjectsKey:inserted, NSUpdatedObjectsKey:updated, NSDeletedObjectsKey:deleted,
           NSInsertedObjectIDsKey:[inserted valueForKey:@"objectID"], NSUpdatedObjectIDsKey:[updated valueForKey:@"objectID"],
           NSDeletedObjectIDsKey:[deleted valueForKey:@"objectID"]};
}
static NSDictionary *storedValues(NSEntityDescription *entity, NSDictionary *live) {
  NSMutableDictionary *values = [live mutableCopy];
  for (NSPropertyDescription *p in entity.properties)
    if (p.transient) [values removeObjectForKey:p.name];
  return [values copy];
}
static id row(NSManagedObject *o) {
  return @{@"entity":o.entity.name, @"values":storedValues(o.entity, o._apxValues)};
}
// The values with the transient ones that the object has.
static NSDictionary *withTransients(NSManagedObject *o, NSDictionary *values) {
  NSMutableDictionary *live = [values mutableCopy];
  for (NSPropertyDescription *p in o.entity.properties)
    if (p.transient) live[p.name] = o._apxValues[p.name];
  return [live copy];
}

// ---- Queues ----
typedef struct Held { void *queue; __unsafe_unretained NSManagedObjectContext *context; const struct Held *up; } Held;
static pthread_key_t heldKey;
__attribute__((constructor)) static void makeKey(void) { pthread_key_create(&heldKey, NULL); }
static void within(Held now, NS_NOESCAPE void (^block)(void)) {
  const void *before = pthread_getspecific(heldKey);
  pthread_setspecific(heldKey, &now);
  @try { block(); } @finally { pthread_setspecific(heldKey, before); }
}
static void *mainQueue(void) { return (__bridge void *)dispatch_get_main_queue(); }
void ApxEnter(void *queue, dispatch_queue_t run, NSManagedObjectContext *context, NS_NOESCAPE void (^block)(void)) {
  const Held *mine = pthread_getspecific(heldKey);
  BOOL onMain = NSThread.isMainThread, inside = queue == mainQueue() && onMain;
  for (const Held *h = mine; h && !inside; h = h->up) inside = h->queue == queue;
  if (inside) { within((Held){queue, context, mine}, block); return; }
  const Held main = {mainQueue(), nil, mine}, *up = onMain ? &main : mine;
  dispatch_sync(run, ^{ within((Held){queue, context, up}, block); });
}
void (^ApxHolding(void *queue, NSManagedObjectContext *context, void (^block)(void)))(void) {
  return ^{ @autoreleasepool { within((Held){queue, context, NULL}, block); } };
}
NSManagedObjectContext *ApxCurrentContext(void) {
  for (const Held *h = pthread_getspecific(heldKey); h; h = h->up) if (h->context) return h->context;
  return nil;
}

@interface NSManagedObjectContext (ApxBatch)
- (NSPersistentStoreResult *)_apxBatch:(NSPersistentStoreRequest *)request error:(NSError **)error;
@end

@interface NSQueryGenerationToken ()
@property (readonly) NSString *_apxIdentifier;
@property (readonly) NSDictionary *_apxRows;
@end
@implementation NSQueryGenerationToken
+ (NSQueryGenerationToken *)currentQueryGenerationToken {
  static NSQueryGenerationToken *current;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ current = [NSQueryGenerationToken new]; });
  return current;
}
- (instancetype)initApxStores:(NSPersistentStoreCoordinator *)stores {
  if ((self = [super init])) {
    __apxIdentifier = stores._apxIdentifier;
    __apxRows = stores._apxRows;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation NSManagedObjectContext {
  dispatch_queue_t _queue;
  NSMutableDictionary<NSString *, NSManagedObject *> *_objects;
  NSMutableSet *_inserted, *_updated, *_deleted;
  NSMutableSet *_pendingInserts, *_pendingUpdates, *_pendingDeletes, *_pendingRefreshes;
  BOOL _drainScheduled;
  NSMutableDictionary *_userInfo;
  NSUndoManager *_undo;
  NSMutableOrderedSet<NSManagedObject *> *_unpropagated;  // deleted, with their delete rules left to the save
  NSMutableSet<NSManagedObject *> *_inaccessible;  // of the deleted, those that had no row: a save takes them away here and nowhere else
  NSMutableSet<NSString *> *_told;  // the keys that an incremental store knows to be in use here
  NSMutableSet<NSManagedObject *> *_watched;  // unchanged objects whose conflicts matter to the next save
  BOOL _plain;
}
- (BOOL)_apxPlain { return _plain; }
- (void)set_apxPlain:(BOOL)plain { _plain = plain; }
- (NSMutableDictionary *)userInfo { return _userInfo ?: (_userInfo = [NSMutableDictionary dictionary]); }
- (NSUndoManager *)undoManager { return _undo; }
- (void)setUndoManager:(NSUndoManager *)undo {
  if (undo == _undo) return;
  [_undo removeAllActionsWithTarget:self];
  _undo = undo;
}
- (void)undo { [_undo undo]; }
- (void)redo { [_undo redo]; }
- (void)detectConflictsForObject:(NSManagedObject *)object {
  if (object.managedObjectContext == self) [_watched addObject:object];
}
// The object is as good as deleted, or an exception says so. One that is new here, or whose store is not there, isn't meant.
- (void)_apxInaccessible:(NSManagedObject *)object {
  if (!self._apxStores || object.objectID.temporaryID || [_inserted containsObject:object] || [_deleted containsObject:object]) return;
  if (!_shouldDeleteInaccessibleFaults)
    [NSException raise:NSObjectInaccessibleException format:@"The store has no values for the object %@.", object.objectID.URIRepresentation];
  object._apxCommitted = @{};
  [_updated removeObject:object];
  [_deleted addObject:object];
  [_inaccessible addObject:object];
}
- (void)assignObject:(id)object toPersistentStore:(NSPersistentStore *)store {
  if (![self._apxStores.persistentStores containsObject:store])
    [NSException raise:NSInvalidArgumentException format:@"The store isn't one of this context's."];
  NSManagedObject *o = object;
  if (![store _apxTakes:o.entity])
    [NSException raise:NSInvalidArgumentException format:@"Can't assign an object to a store that does not contain the object's entity."];
  if (o.objectID.temporaryID) o.objectID.persistentStore = store;
}
- (BOOL)obtainPermanentIDsForObjects:(NSArray<NSManagedObject *> *)objects error:(NSError **)error {
  if (!self._apxStores) return ApxDataError(error, NSPersistentStoreOpenError, @"No persistent store.");
  if (![self _apxObtain:objects error:error]) return NO;
  for (NSManagedObject *o in objects) o.objectID.temporaryID = NO;
  return YES;
}
// Stores of the app's own name the objects themselves, those of a child context as well.
- (BOOL)_apxObtain:(NSArray<NSManagedObject *> *)objects error:(NSError **)error {
  NSMapTable<NSPersistentStore *, NSMutableArray *> *parts = [NSMapTable strongToStrongObjectsMapTable];
  for (NSManagedObject *o in objects) {
    [self _apxPlace:o];
    NSPersistentStore *s = o.objectID.persistentStore;
    if (!s._apxOwn || [s _apxHasName:o.objectID._apxKey]) continue;
    o.objectID.temporaryID = YES;
    if (![parts objectForKey:s]) [parts setObject:[NSMutableArray array] forKey:s];
    [[parts objectForKey:s] addObject:o];
  }
  for (NSPersistentStore *s in parts) if (![s _apxObtain:[parts objectForKey:s] error:error]) return NO;
  return YES;
}
- (instancetype)initWithConcurrencyType:(NSManagedObjectContextConcurrencyType)type {
  if ((self = [super init])) {
    _mergePolicy = NSErrorMergePolicy;
    _concurrencyType = type;
    _shouldDeleteInaccessibleFaults = _propagatesDeletesAtEndOfEvent = YES;
    _stalenessInterval = -1;
    _queue = type == NSMainQueueConcurrencyType ? dispatch_get_main_queue() : dispatch_queue_create("NSManagedObjectContext", NULL);
    _objects = [NSMutableDictionary dictionary];
    _inserted = [NSMutableSet set];
    _updated = [NSMutableSet set];
    _deleted = [NSMutableSet set];
    _unpropagated = [NSMutableOrderedSet orderedSet];
    _watched = [NSMutableSet set];
    _inaccessible = [NSMutableSet set];
    _told = [NSMutableSet set];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxSaved:)
                                               name:NSManagedObjectContextDidSaveNotification object:nil];
  }
  return self;
}
- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
  for (NSManagedObject *o in _objects.allValues) [o _apxForget];  // what they fetched may be themselves
  [self _apxUse:_objects.allKeys on:NO];
}
// An incremental store hears which objects a context has: of each once, and no end of what it never heard of.
- (void)_apxUse:(NSArray<NSString *> *)keys on:(BOOL)on {
  NSPersistentStoreCoordinator *stores = self._apxStores;
  if (!stores._apxAsks) return;
  NSMapTable<NSPersistentStore *, NSMutableArray *> *parts = [NSMapTable strongToStrongObjectsMapTable];
  for (NSString *key in keys) {
    NSPersistentStore *s = [_told containsObject:key] == on ? nil : on ? [stores _apxAsking:key] : [stores _apxAsked:key];
    if (!s) continue;
    if (on) [_told addObject:key]; else [_told removeObject:key];
    if (![parts objectForKey:s]) [parts setObject:[NSMutableArray array] forKey:s];
    [[parts objectForKey:s] addObject:key];
  }
  for (NSPersistentStore *s in parts) [s _apxUses:[parts objectForKey:s] on:on];
}
- (instancetype)init { return [self initWithConcurrencyType:NSPrivateQueueConcurrencyType]; }
- (NSSet *)insertedObjects { return [_inserted copy]; }
- (NSSet *)updatedObjects { return [_updated copy]; }
- (NSSet *)deletedObjects { return [_deleted copy]; }
- (NSSet *)registeredObjects { return [NSSet setWithArray:_objects.allValues]; }
- (BOOL)hasChanges { return _inserted.count || _updated.count || _deleted.count; }
- (BOOL)_apxHas:(NSManagedObject *)o in:(ApxChange)change {
  return [change == ApxInserted ? _inserted : change == ApxUpdated ? _updated : _deleted containsObject:o];
}
- (NSMergePolicyType)_apxPolicy { return [(NSMergePolicy *)_mergePolicy mergeType]; }
- (void)performBlock:(void (^)(void))block { dispatch_async(_queue, ApxHolding((__bridge void *)_queue, self, block)); }
- (void)performBlockAndWait:(NS_NOESCAPE void (^)(void))block { ApxEnter((__bridge void *)_queue, _queue, self, block); }
- (NSManagedObjectModel *)_apxModel {
  return _parentContext ? _parentContext._apxModel : _persistentStoreCoordinator.managedObjectModel;
}
- (NSPersistentStoreCoordinator *)_apxStores {  // nil without a store
  if (_parentContext) return _parentContext._apxStores;
  return _persistentStoreCoordinator.persistentStores.count ? _persistentStoreCoordinator : nil;
}
- (void)_apxPlace:(NSManagedObject *)o {
  if (![self._apxStores.persistentStores containsObject:o.objectID.persistentStore]) o.objectID.persistentStore = [self._apxStores _apxStoreOf:o.objectID._apxKey entity:o.entity];
}
- (BOOL)setQueryGenerationFromToken:(NSQueryGenerationToken *)generation error:(NSError **)error {
  if (generation && (_parentContext || !self._apxStores))
    return ApxDataError(error, NSCoreDataError, @"A generation needs a root context with a loaded store.");
  if (generation == NSQueryGenerationToken.currentQueryGenerationToken)
    generation = [[NSQueryGenerationToken alloc] initApxStores:self._apxStores];
  if (generation && ![generation._apxIdentifier isEqual:self._apxStores._apxIdentifier])
    return ApxDataError(error, NSCoreDataError, @"The generation belongs to a different store.");
  _queryGenerationToken = generation;
  return YES;
}
- (NSDictionary *)_apxSource {
  // A fetch before the first store opens can already see pending inserts.
  // Saves still require a loaded store through _apxStores.
  if (!_parentContext) return _queryGenerationToken._apxRows ?: _persistentStoreCoordinator._apxRows;
  __block NSDictionary *snapshot;
  [_parentContext performBlockAndWait:^{ snapshot = self->_parentContext._apxSnapshot; }];
  return snapshot;
}
- (NSDictionary *)_apxStored:(NSString *)key {
  if (!_parentContext) {
    NSPersistentStore *s = _queryGenerationToken ? nil : [_persistentStoreCoordinator _apxAsking:key];
    return s ? [s _apxRow:key context:self] : self._apxSource[key];
  }
  __block NSDictionary *record;
  [_parentContext performBlockAndWait:^{ record = [self->_parentContext _apxCurrent:key]; }];
  return record;
}
- (NSDictionary *)_apxCurrent:(NSString *)key {
  NSManagedObject *o = _objects[key];
  if (o && [_deleted containsObject:o]) return nil;
  return o && ([_inserted containsObject:o] || [_updated containsObject:o]) ? row(o) : [self _apxStored:key];
}
- (NSDictionary *)_apxSnapshot {
  NSMutableDictionary *rows = [self._apxSource mutableCopy];
  for (NSManagedObject *o in _inserted) rows[o.objectID._apxKey] = row(o);
  for (NSManagedObject *o in _updated) rows[o.objectID._apxKey] = row(o);
  for (NSManagedObject *o in _deleted) [rows removeObjectForKey:o.objectID._apxKey];
  return [rows copy];
}
// A delegate must not see an insertion half way through initializing its attributes.
// These sets cover one turn of the context queue, independently of the unsaved changes.
- (void)_apxNotify:(NSDictionary *)info {
  if (!_pendingInserts) {
    _pendingInserts = [NSMutableSet set];
    _pendingUpdates = [NSMutableSet set];
    _pendingDeletes = [NSMutableSet set];
    _pendingRefreshes = [NSMutableSet set];
  }
  for (id object in info[NSInsertedObjectsKey]) {
    if ([_pendingDeletes containsObject:object]) {
      [_pendingDeletes removeObject:object];
      [_pendingUpdates addObject:object];
    } else [_pendingInserts addObject:object];
  }
  for (id object in info[NSUpdatedObjectsKey])
    if (![_pendingInserts containsObject:object] && ![_pendingDeletes containsObject:object])
      [_pendingUpdates addObject:object];
  for (id object in info[NSRefreshedObjectsKey]) [_pendingRefreshes addObject:object];
  for (id object in info[NSDeletedObjectsKey]) {
    [_pendingUpdates removeObject:object];
    [_pendingRefreshes removeObject:object];
    if ([_pendingInserts containsObject:object]) [_pendingInserts removeObject:object];
    else [_pendingDeletes addObject:object];
  }
  // A migration's contexts are used on the thread that migrates, and not in their queue: their changes wait for the save.
  if (_drainScheduled || _plain) return;
  _drainScheduled = YES;
  __weak NSManagedObjectContext *weak = self;
  [self performBlock:^{
    NSManagedObjectContext *context = weak;
    if (!context) return;
    context->_drainScheduled = NO;
    [context processPendingChanges];
  }];
}
- (void)processPendingChanges {
  if (!_pendingInserts.count && !_pendingUpdates.count && !_pendingDeletes.count && !_pendingRefreshes.count) return;
  NSMutableDictionary *info = [changes([_pendingInserts copy], [_pendingUpdates copy], [_pendingDeletes copy]) mutableCopy];
  if (_pendingRefreshes.count) info[NSRefreshedObjectsKey] = [_pendingRefreshes copy];
  for (NSSet *objects in @[_pendingInserts, _pendingUpdates]) for (NSManagedObject *o in objects) [o _apxEventOver];
  _pendingInserts = _pendingUpdates = _pendingDeletes = _pendingRefreshes = nil;
  [NSNotificationCenter.defaultCenter postNotificationName:NSManagedObjectContextObjectsDidChangeNotification
                                                     object:self userInfo:info];
}
- (void)_apxChanged:(NSManagedObject *)object {
  if (![_inserted containsObject:object] && ![_deleted containsObject:object]) {
    if ([object._apxValues isEqual:object._apxCommitted]) [_updated removeObject:object];
    else [_updated addObject:object];
  }
  [self _apxNotify:@{NSUpdatedObjectsKey:[NSSet setWithObject:object]}];
}
- (void)insertObject:(NSManagedObject *)object {
  if (object.managedObjectContext && object.managedObjectContext != self)
    [NSException raise:NSInvalidArgumentException format:@"The object already belongs to a different context."];
  if (object.managedObjectContext == self) return;
  object.managedObjectContext = self;
  _objects[object.objectID._apxKey] = object;
  [_inserted addObject:object];
  [_undo registerUndoWithTarget:self selector:@selector(deleteObject:) object:object];
  [object awakeFromInsert];
  [self _apxNotify:@{NSInsertedObjectsKey:[NSSet setWithObject:object]}];
}
- (void)_apxDetach:(NSManagedObject *)o {
  [self _apxUse:@[o.objectID._apxKey] on:NO];
  [_objects removeObjectForKey:o.objectID._apxKey];
  [o _apxForget];
  o.managedObjectContext = nil;
}
// The delete's relationship changes have their own undo actions. Reattach
// this object first so that the inverses can point back to it.
- (void)_apxRestoreDeletion:(NSManagedObject *)object {
  if (!object.managedObjectContext) {
    object.managedObjectContext = self;
    _objects[object.objectID._apxKey] = object;
    object._apxCommitted = nil;
    [_inserted addObject:object];
  } else if ([_deleted containsObject:object]) {
    [_deleted removeObject:object];
    [_unpropagated removeObject:object];
    if (!same(object._apxValues, object._apxCommitted)) [_updated addObject:object];
  } else return;
  [_undo registerUndoWithTarget:self selector:@selector(deleteObject:) object:object];
  [self _apxNotify:@{NSInsertedObjectsKey:[NSSet setWithObject:object]}];
}
- (void)deleteObject:(NSManagedObject *)object {
  if (object.managedObjectContext != self || [_deleted containsObject:object]) return;
  if (_undo.undoRegistrationEnabled || self._apxStores._apxAsks) [object _apxWake];  // the save compares its values
  if ([_deleted containsObject:object]) return;  // the store has it no more
  [object _apxWillChange];
  [_deleted addObject:object];
  [_updated removeObject:object];
  [object prepareForDeletion];
  // UNDOCUMENTED: an object that was never saved leaves at once, and so do its relationships.
  if (_propagatesDeletesAtEndOfEvent || [_inserted containsObject:object]) [self _apxPropagate:object];
  else [_unpropagated addObject:object];
  if ([_inserted containsObject:object]) {
    [_inserted removeObject:object];
    [_deleted removeObject:object];
    [self _apxDetach:object];
  }
  [_undo registerUndoWithTarget:self selector:@selector(_apxRestoreDeletion:) object:object];
  [self _apxNotify:@{NSDeletedObjectsKey:[NSSet setWithObject:object]}];
}
- (void)_apxPropagate:(NSManagedObject *)object {
  for (NSRelationshipDescription *r in object.entity.relationshipsByName.allValues) {
    if (r.deleteRule == NSCascadeDeleteRule) {
      id value = [object valueForKey:r.name];
      if (r.toMany) { for (NSManagedObject *o in value) [self deleteObject:o]; }
      else if (value) [self deleteObject:value];
    }
    if (r.deleteRule == NSCascadeDeleteRule || r.deleteRule == NSNullifyDeleteRule)
      [object setValue:nil forKey:r.name];
  }
}
// Takes an object out without the delete rules: it lost against another one with the same unique values.
- (void)_apxDrop:(NSManagedObject *)object {
  for (NSString *name in object.entity.relationshipsByName) [object setValue:nil forKey:name];
  [_updated removeObject:object];
  if ([_inserted containsObject:object]) {
    [_inserted removeObject:object];
    [self _apxDetach:object];
  } else [_deleted addObject:object];
  [self _apxNotify:@{NSDeletedObjectsKey:[NSSet setWithObject:object]}];
}
- (void)_apxRevert:(NSManagedObject *)object keys:(NSArray *)keys {
  NSDictionary *committed = [object committedValuesForKeys:keys];
  for (NSString *key in committed) [object setValue:committed[key] == NSNull.null ? nil : committed[key] forKey:key];
}
- (void)reset {
  [_undo removeAllActionsWithTarget:self];
  NSSet *gone = self.registeredObjects;
  for (NSManagedObject *o in gone) {
    [o _apxForget];
    o.managedObjectContext = nil;
  }
  [self _apxUse:_objects.allKeys on:NO];
  [_objects removeAllObjects];
  [_inserted removeAllObjects];
  [_updated removeAllObjects];
  [_deleted removeAllObjects];
  [_unpropagated removeAllObjects];
  [_inaccessible removeAllObjects];
  [_watched removeAllObjects];
  if (_queryGenerationToken) _queryGenerationToken = [[NSQueryGenerationToken alloc] initApxStores:self._apxStores];
  [self _apxNotify:@{NSDeletedObjectsKey:gone}];
}
- (void)rollback {
  [_undo removeAllActionsWithTarget:self];
  NSSet *gone = self.insertedObjects, *restored = self.deletedObjects, *changed = self.updatedObjects;
  for (NSManagedObject *o in gone) [self _apxDetach:o];
  for (NSManagedObject *o in [restored setByAddingObjectsFromSet:changed]) {
    [o _apxWillChange];
    o._apxValues = o._apxCommitted;
  }
  [_inserted removeAllObjects];
  [_updated removeAllObjects];
  [_deleted removeAllObjects];
  [_unpropagated removeAllObjects];
  [_inaccessible removeAllObjects];
  [self _apxNotify:changes(restored, changed, gone)];
}
- (NSManagedObject *)_apxObject:(NSString *)key row:(NSDictionary *)record {
  NSManagedObject *o = _objects[key];
  if (!o && record) {
    NSEntityDescription *e = self._apxModel.entitiesByName[record[@"entity"]];
    o = [[_plain ? NSManagedObject.class : e._apxClass alloc] initWithEntity:e insertIntoManagedObjectContext:nil];
    o.managedObjectContext = self;
    o.objectID._apxKey = key;
    o.objectID.temporaryID = NO;
    [self _apxPlace:o];
    o._apxCommitted = record[@"values"];
    o.fault = YES;
    _objects[key] = o;
    [self _apxUse:@[key] on:YES];
  }
  return o;
}
// An incremental store is not asked before somebody reads a value.
- (NSManagedObject *)_apxObject:(NSString *)key {
  if (_objects[key]) return _objects[key];
  NSString *reference = [[self._apxStores _apxAsking:key] _apxReferenceOf:key];
  if (reference) return [self _apxObject:key row:@{@"entity":[reference componentsSeparatedByString:@"."].firstObject, @"values":@{}}];
  return [self _apxObject:key row:[self _apxStored:key]];
}
- (NSManagedObject *)objectRegisteredForID:(NSManagedObjectID *)oid { return _objects[oid._apxKey]; }
// Always an object, as documented: whether the store has it shows when a value is read.
- (NSManagedObject *)objectWithID:(NSManagedObjectID *)oid {
  return [self _apxObject:oid._apxKey] ?: [self _apxObject:oid._apxKey row:@{@"entity":oid.entity.name, @"values":@{}}];
}
- (NSManagedObject *)existingObjectWithID:(NSManagedObjectID *)oid error:(NSError **)error {
  NSManagedObject *o = [self _apxObject:oid._apxKey];
  if (!o || [_deleted containsObject:o] || (o.fault && ![self _apxStored:oid._apxKey])) {
    ApxDataError(error, NSCoreDataError, @"The managed object does not exist.");
    return nil;
  }
  return o;
}
- (NSArray *)executeFetchRequest:(NSFetchRequest *)request error:(NSError **)error {
  NSManagedObjectModel *model = self._apxModel;
  NSEntityDescription *entity = request.entity ?: (request.entityName ? model.entitiesByName[request.entityName] : nil);
  if (!model || !entity) {
    NSString *reason = !model ? @"Fetch requires a managed object model." : !request.entityName ? @"Fetch requires an entity." :
        [NSString stringWithFormat:@"The model has no entity named '%@'.", request.entityName];
    ApxDataError(error, NSCoreDataError, reason);
    return nil;
  }
  if (self._apxStores._apxAsks && !_queryGenerationToken && model.entitiesByName[entity.name] == entity) {
    NSMutableArray<NSPersistentStore *> *stores = [NSMutableArray array];
    BOOL asks = NO;
    for (NSPersistentStore *s in request.affectedStores ?: self._apxStores.persistentStores)
      if ([s _apxTakes:entity]) { [stores addObject:s]; asks = asks || s._apxAsks; }
    if (asks) return [self _apxAsk:request entity:entity stores:stores error:error];
  }
  NSDictionary *rows = request.includesPendingChanges ? self._apxSnapshot : self._apxSource;
  if (!rows) {
    ApxDataError(error, NSCoreDataError, @"Fetch requires a loaded store.");
    return nil;
  }
  if (model.entitiesByName[entity.name] != entity) {
    ApxDataError(error, NSCoreDataError, @"The fetch entity belongs to another model.");
    return nil;
  }
  request.entity = entity;
  NSMutableSet *names = [NSMutableSet setWithObject:entity.name];
  if (request.includesSubentities)
    for (NSEntityDescription *e in self._apxModel.entities) if ([e isKindOfEntity:entity]) [names addObject:e.name];
  NSMutableArray *matches = [NSMutableArray array];
  // The store decides with its own values, whatever a registered object shows, and a fault stays one. So the objects that
  // have other values, or none, get those of the store until the request is answered.
  NSMutableArray<NSManagedObject *> *lent = [NSMutableArray array];
  NSMutableArray *kept = [NSMutableArray array];  // their own values, null for a fault
  BOOL needs = request.predicate || request.sortDescriptors.count || request.resultType == NSDictionaryResultType;
  NSMutableArray *keys = [NSMutableArray array];
  for (NSString *key in rows)
    if ([names containsObject:rows[key][@"entity"]] &&
        (!request.affectedStores || [request.affectedStores containsObject:[self._apxStores _apxStoreOf:key entity:self._apxModel.entitiesByName[rows[key][@"entity"]]]]))
      [keys addObject:key];
  // Without an order of its own a request gives the objects in the order they were made, the same in every run.
  [keys sortUsingSelector:@selector(compare:)];
  for (NSString *key in keys) {
    BOOL fresh = !_objects[key];
    NSManagedObject *o = [self _apxObject:key row:rows[key]];
    NSDictionary *values = rows[key][@"values"];
    if (o.fault && ![_deleted containsObject:o]) o._apxCommitted = values;
    if (needs && (o.fault || !request.includesPendingChanges || !o.hasChanges)) {
      NSDictionary *own = o.fault ? nil : o._apxValues;
      if (own != values && (!own || ![storedValues(o.entity, own) isEqual:values])) {
        [lent addObject:o];
        [kept addObject:own ?: NSNull.null];
        o._apxValues = own ? withTransients(o, values) : values;
        o.fault = NO;
      }
    }
    if (!request.predicate || [request.predicate evaluateWithObject:o]) [matches addObject:o];
    else if (fresh) {
      if (lent.lastObject == o) { [lent removeLastObject]; [kept removeLastObject]; o.fault = YES; }
      [_objects removeObjectForKey:key];
      o.managedObjectContext = nil;
    }
  }
  NSArray *result = [self _apxAnswer:request of:matches error:error];
  for (NSUInteger i = 0; i < lent.count; i++) {
    lent[i].fault = kept[i] == NSNull.null;
    if (kept[i] != NSNull.null) lent[i]._apxValues = kept[i];
  }
  [self _apxFinish:request with:result];
  return result;
}
- (void)_apxFinish:(NSFetchRequest *)request with:(NSArray *)result {
  if (request.resultType != NSManagedObjectResultType) return;
  if (request.shouldRefreshRefetchedObjects)
    for (NSManagedObject *o in result) if (!o.fault) [self refreshObject:o mergeChanges:YES];
  if (!request.returnsObjectsAsFaults) for (NSManagedObject *o in result) [o _apxWake];
}
// Sorted, cut and in the form that the request wants.
- (NSArray *)_apxAnswer:(NSFetchRequest *)request of:(NSMutableArray *)matches error:(NSError **)error {
  if (request.sortDescriptors.count) [matches sortUsingDescriptors:request.sortDescriptors];
  NSUInteger start = MIN(matches.count, request.fetchOffset);
  NSUInteger count = matches.count - start;
  if (request.fetchLimit) count = MIN(count, request.fetchLimit);
  NSArray *result = [matches subarrayWithRange:NSMakeRange(start, count)];
  if (request.resultType == NSCountResultType) result = @[@(count)];
  else if (request.resultType == NSManagedObjectIDResultType) result = [result valueForKey:@"objectID"];
  else if (request.resultType == NSDictionaryResultType) {
    // Limits are for the dictionaries, which can be fewer than the objects.
    BOOL fewer = request.propertiesToGroupBy.count || request.returnsDistinctResults;
    result = ApxDictionaries(request, fewer ? matches : result, error);
    if (fewer && result) {
      start = MIN(result.count, request.fetchOffset);
      count = result.count - start;
      if (request.fetchLimit) count = MIN(count, request.fetchLimit);
      result = [result subarrayWithRange:NSMakeRange(start, count)];
    }
  }
  return result;
}
// A fetch that an incremental store takes part in. Alone, and without changes here that matter, its answer is the answer: it has matched,
// sorted and cut it. Else every store gives all its matches, and the rest happens here. UNDOCUMENTED: how Core Data shares this work.
- (NSArray *)_apxAsk:(NSFetchRequest *)request entity:(NSEntityDescription *)entity stores:(NSArray<NSPersistentStore *> *)stores error:(NSError **)error {
  request.entity = entity;
  BOOL (^fits)(NSManagedObject *) = ^BOOL(NSManagedObject *o) { return o.entity == entity || (request.includesSubentities && [o.entity isKindOfEntity:entity]); };
  BOOL pending = NO;
  if (request.includesPendingChanges)
    for (NSSet *set in @[_inserted, _updated, _deleted]) for (NSManagedObject *o in set) pending = pending || fits(o);
  NSFetchRequest *ask = [request copy];
  BOOL whole = !pending && !_parentContext && stores.count == 1;
  if (!whole) {
    ask.fetchLimit = ask.fetchOffset = 0, ask.resultType = NSManagedObjectResultType;
    ask.propertiesToFetch = ask.propertiesToGroupBy = nil, ask.havingPredicate = nil, ask.returnsDistinctResults = NO, ask.returnsObjectsAsFaults = YES;
  }
  NSError *wrong = nil;
  NSMutableOrderedSet *found = [NSMutableOrderedSet orderedSet];
  if (_parentContext) {
    __block NSArray<NSManagedObjectID *> *ids;
    __block NSError *failure = nil;
    [_parentContext performBlockAndWait:^{ ids = [[self->_parentContext executeFetchRequest:ask error:&failure] valueForKey:@"objectID"]; }];
    if (!ids) { if (error) *error = failure; return nil; }
    for (NSManagedObjectID *oid in ids) [found addObject:[self objectWithID:oid]];
  } else for (NSPersistentStore *s in stores) {
    ask.affectedStores = @[s];
    if (!s._apxAsks) ask.includesPendingChanges = NO;
    NSArray *part = s._apxAsks ? [(NSIncrementalStore *)s executeRequest:ask withContext:self error:&wrong] : [self executeFetchRequest:ask error:&wrong];
    ask.includesPendingChanges = request.includesPendingChanges;
    if (![part isKindOfClass:NSArray.class]) {
      if (!wrong) ApxDataError(&wrong, NSCoreDataError, @"The store did not answer the request.");
      if (error) *error = wrong;
      return nil;
    }
    if (whole && ask.resultType != NSManagedObjectResultType) return [part copy];
    NSMutableArray *stale = [NSMutableArray array];
    for (NSManagedObject *o in part) {
      if (![o isKindOfClass:NSManagedObject.class] || o.managedObjectContext != self) continue;
      [found addObject:o];
      if (o.fault) [stale addObject:o.objectID._apxKey];
    }
    [s _apxForget:stale];  // what they are now is asked for when somebody reads them
    if (whole) {
      [self _apxFinish:request with:found.array];
      return [found.array copy];
    }
  }
  if (pending) {
    [found minusSet:_deleted];
    for (NSSet *set in @[_updated, _inserted])
      for (NSManagedObject *o in [set.allObjects sortedArrayUsingComparator:^(NSManagedObject *a, NSManagedObject *b) { return [a.objectID._apxKey compare:b.objectID._apxKey]; }]) {
        if (!fits(o) || (request.affectedStores && ![request.affectedStores containsObject:o.objectID.persistentStore ?: [self._apxStores _apxStoreOf:o.objectID._apxKey entity:o.entity]])) continue;
        if (!request.predicate || [request.predicate evaluateWithObject:o]) [found addObject:o]; else [found removeObject:o];
      }
  }
  NSArray *result = [self _apxAnswer:request of:[found.array mutableCopy] error:error];
  [self _apxFinish:request with:result];
  return result;
}
- (NSUInteger)countForFetchRequest:(NSFetchRequest *)request error:(NSError **)error {
  NSFetchRequest *copy = [request copy];
  copy.resultType = NSCountResultType;
  NSArray *answer = [self executeFetchRequest:copy error:error];
  return answer ? [answer.firstObject unsignedIntegerValue] : NSNotFound;
}
// A child cannot read the parent's transient state. Pass only the transient
// edits up the queue boundary and combine them with the parent's live values.
static NSDictionary *parentValues(NSManagedObject *object, NSDictionary *stored, NSDictionary *edits) {
  NSMutableDictionary *live = [stored mutableCopy];
  NSDictionary *previous = object.fault ? object._apxCommitted : object._apxValues;
  for (NSPropertyDescription *p in object.entity.properties) {
    if (!p.transient) continue;
    id value = edits[p.name] ?: previous[p.name];
    live[p.name] = value == NSNull.null ? nil : value;
  }
  return [live copy];
}
- (void)_apxApply:(NSDictionary *)rows keys:(NSSet *)keys childEdits:(NSDictionary *)edits {
  BOOL child = edits != nil;
  NSMutableSet *inserted = [NSMutableSet set], *updated = [NSMutableSet set], *deleted = [NSMutableSet set];
  for (NSString *key in keys) {
    NSManagedObject *o = _objects[key];
    NSDictionary *record = rows[key];
    if (!child && o && [_inserted containsObject:o]) continue;
    if (!record) {
      if (!o) continue;
      [o _apxWillChange];
      [deleted addObject:o];
      [_updated removeObject:o];
      if (child && ![_inserted containsObject:o]) [_deleted addObject:o];
      else {
        [_inserted removeObject:o];
        [_deleted removeObject:o];
        [self _apxDetach:o];
      }
    } else if (!child && o && [_deleted containsObject:o]) {
      o._apxCommitted = record[@"values"];
    } else if (!child && o.fault) {
      o._apxCommitted = record[@"values"];
      [updated addObject:o];
    } else if (!o) {
      o = [self _apxObject:key row:record];
      [inserted addObject:o];
      if (child) {
        NSPersistentStore *s = o.objectID.persistentStore;
        o.objectID.temporaryID = s._apxOwn && ![s _apxReferenceOf:key];  // such a store names it when this context saves
        [_inserted addObject:o];
        o.fault = NO;
        o._apxValues = parentValues(o, record[@"values"], edits[key]);
        o._apxCommitted = nil;
      }
    } else {
      [o _apxWillChange];
      if (child) {
        if (![_inserted containsObject:o]) [_updated addObject:o];
        o._apxValues = parentValues(o, record[@"values"], edits[key]);
        o.fault = NO;
      } else [self _apxRebase:o on:record[@"values"]];
      [updated addObject:o];
    }
  }
  if (inserted.count || updated.count || deleted.count) [self _apxNotify:changes(inserted, updated, deleted)];
  // Explicit merges finish delivering the change set on the destination queue.
  if (!child) [self processPendingChanges];
}
// New values of the store under the changes that were made here, which stay.
- (void)_apxRebase:(NSManagedObject *)o on:(NSDictionary *)stored {
  BOOL conflict;
  NSDictionary *base = storedValues(o.entity, o._apxCommitted ?: @{}), *local = storedValues(o.entity, o._apxValues);
  NSDictionary *merged = merge(o.entity, base, local, stored, NSMergeByPropertyObjectTrumpMergePolicyType, &conflict);
  BOOL transient = !same(withTransients(o, base), o._apxCommitted ?: base);
  NSDictionary *before = o._apxCommitted;
  o._apxValues = withTransients(o, merged);
  NSMutableDictionary *committed = [stored mutableCopy];
  for (NSPropertyDescription *p in o.entity.properties) if (p.transient) committed[p.name] = before[p.name];
  o._apxCommitted = [committed copy];
  if (same(merged, stored) && !transient) [_updated removeObject:o];
  else if (![_inserted containsObject:o] && ![_deleted containsObject:o]) [_updated addObject:o];
}
- (NSPersistentStoreResult *)executeRequest:(NSPersistentStoreRequest *)request error:(NSError **)error {
  if ([request isKindOfClass:NSPersistentHistoryChangeRequest.class]) return ApxExecuteHistory(self, (id)request, error);
  if ([request isKindOfClass:NSAsynchronousFetchRequest.class]) return ApxLater(self, (id)request);
  if ([request isKindOfClass:NSPersistentCloudKitContainerEventRequest.class]) return ApxCloudEvents((id)request);
  return [self _apxBatch:request error:error];
}
+ (void)mergeChangesFromRemoteContextSave:(NSDictionary *)changes intoContexts:(NSArray *)contexts {
  NSMutableSet *keys = [NSMutableSet set];
  for (NSString *field in @[NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey,
                             NSInsertedObjectIDsKey, NSUpdatedObjectIDsKey, NSDeletedObjectIDsKey])
    for (id oid in changes[field])
      if ([oid isKindOfClass:NSManagedObjectID.class]) {
        [keys addObject:[oid _apxKey]];
        [[(NSManagedObjectID *)oid persistentStore] _apxForget:@[[oid _apxKey]]];
      }
  for (NSManagedObjectContext *context in contexts)
    [context performBlockAndWait:^{
      [context _apxFill:keys];
      if (context.queryGenerationToken)
        [context setQueryGenerationFromToken:NSQueryGenerationToken.currentQueryGenerationToken error:NULL];
      [context _apxApply:context._apxSource keys:keys childEdits:nil];
    }];
}
- (void)_apxSaved:(NSNotification *)note {
  NSManagedObjectContext *source = note.object;
  if (source == self || !self.automaticallyMergesChangesFromParent ||
      !(source == self.parentContext || (source.persistentStoreCoordinator && source.persistentStoreCoordinator == self.persistentStoreCoordinator))) return;
  [self performBlock:^{ [self mergeChangesFromContextDidSaveNotification:note]; }];
}
- (void)mergeChangesFromContextDidSaveNotification:(NSNotification *)note {
  NSMutableSet *keys = [NSMutableSet set];
  for (NSString *field in @[NSInsertedObjectIDsKey, NSUpdatedObjectIDsKey, NSDeletedObjectIDsKey])
    for (NSManagedObjectID *oid in note.userInfo[field]) [keys addObject:oid._apxKey];
  if (_queryGenerationToken) _queryGenerationToken = [[NSQueryGenerationToken alloc] initApxStores:self._apxStores];
  [self _apxFill:keys];
  [self _apxApply:self._apxSource keys:keys childEdits:nil];
}
// The rows of these objects are there afterwards, if the store has them.
- (void)_apxFill:(id<NSFastEnumeration>)keys {
  NSPersistentStoreCoordinator *stores = self._apxStores;
  if (stores._apxAsks) for (NSString *key in keys) if ([stores _apxAsking:key]) [self _apxStored:key];
}
- (void)refreshObject:(NSManagedObject *)o mergeChanges:(BOOL)flag {
  NSPersistentStore *asking = [self._apxStores _apxAsking:o.objectID._apxKey];
  if (asking) [asking _apxForget:@[o.objectID._apxKey]];
  NSDictionary *stored = asking && (!flag || o.fault) ? o._apxCommitted : [self _apxStored:o.objectID._apxKey][@"values"];
  if (!stored || [_inserted containsObject:o]) return;
  [o _apxWillChange];
  [o _apxForget];
  if (flag && !o.fault) [self _apxRebase:o on:stored];
  else {
    if (!o.fault) [o willTurnIntoFault];
    o._apxValues = o._apxCommitted = stored;
    [_updated removeObject:o];
    BOOL fault = o.fault;
    o.fault = YES;
    if (!fault) [o didTurnIntoFault];
  }
  [self _apxNotify:@{NSRefreshedObjectsKey:[NSSet setWithObject:o]}];
}
- (void)refreshAllObjects { for (NSManagedObject *o in _objects.allValues) [self refreshObject:o mergeChanges:YES]; }

// ---- Saving ----
// Merges an object that the store has with other values by now, as a policy says; after that it has no conflict.
- (void)_apxSettle:(NSManagedObject *)o policy:(NSMergePolicyType)policy {
  NSDictionary *stored = [self _apxNow][o.objectID._apxKey][@"values"];
  BOOL gone = [_deleted containsObject:o], conflict;
  NSDictionary *values = merge(o.entity, storedValues(o.entity, o._apxCommitted ?: @{}), gone ? nil : storedValues(o.entity, o._apxValues ?: @{}),
                               stored, policy, &conflict);
  [o _apxWillChange];
  if (!values) {  // deleted there or here
    [_updated removeObject:o];
    if (stored) o._apxCommitted = stored;
    else { [_deleted removeObject:o]; [_unpropagated removeObject:o]; [self _apxDetach:o]; }
    return;
  }
  if (gone) { [_deleted removeObject:o]; [_unpropagated removeObject:o]; }
  o.fault = NO;
  o._apxValues = withTransients(o, values);
  if (!stored) {  // it goes into the store again
    [_updated removeObject:o];
    [_inserted addObject:o];
    o._apxCommitted = nil;
  } else {
    o._apxCommitted = withTransients(o, stored);
    if (same(values, stored)) [_updated removeObject:o]; else [_updated addObject:o];
  }
  [self _apxNotify:@{NSRefreshedObjectsKey:[NSSet setWithObject:o]}];
}
- (NSDictionary *)_apxNow { return _parentContext ? self._apxSource : self._apxStores._apxRows; }
// What a conflict shows of the store's side: values as an object has them, and the IDs of related objects.
- (NSDictionary *)_apxShown:(NSDictionary *)row of:(NSEntityDescription *)entity {
  if (!row) return nil;
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *key in row) {
    NSRelationshipDescription *r = entity.relationshipsByName[key];
    NSMutableArray *ids = [NSMutableArray array];
    if (!r) { all[key] = ApxLiveValue(entity.attributesByName[key], row[key]) ?: NSNull.null; continue; }
    for (NSString *other in r.toMany ? row[key] : @[row[key]])
      [ids addObject:ApxObjectID(other, r.destinationEntity, [self._apxStores _apxStoreOf:other entity:r.destinationEntity])];
    all[key] = r.toMany ? ids : ids.firstObject;
  }
  for (NSString *key in entity.attributesByName) if (!all[key] && ![entity.attributesByName[key] isTransient]) all[key] = NSNull.null;
  return [all copy];
}
- (BOOL)_apxValidateAll:(NSError **)error {
  NSMutableArray *errors = [NSMutableArray array];
  NSManagedObject *any;
  for (NSSet *set in @[self.insertedObjects, self.updatedObjects, self.deletedObjects])
    for (NSManagedObject *o in set) {
      NSError *problem = nil;
      BOOL ok = o.deleted ? [o validateForDelete:&problem] : o.inserted ? [o validateForInsert:&problem] : [o validateForUpdate:&problem];
      if (ok) continue;
      any = o;
      if (!problem) ApxDataError(&problem, NSManagedObjectValidationError, @"The object is not valid.");
      // Not a list inside a list.
      if (problem.code == NSValidationMultipleErrorsError && problem.userInfo[NSDetailedErrorsKey]) [errors addObjectsFromArray:problem.userInfo[NSDetailedErrorsKey]];
      else [errors addObject:problem];
    }
  if (errors.count && error) *error = [any _apxInvalid:errors];
  return !errors.count;
}
// Objects to be saved that have the same values as others where the model wants them unique. The merge policy settles that,
// which changes the objects of this context.
- (NSArray<NSConstraintConflict *> *)_apxDuplicates:(NSDictionary *)old {
  NSMutableArray *found = [NSMutableArray array];
  for (NSEntityDescription *entity in self._apxModel.entities) {
    if (!entity.uniquenessConstraints.count) continue;
    NSMutableDictionary<NSString *, NSManagedObject *> *local = [NSMutableDictionary dictionary];
    for (NSSet *set in @[_inserted, _updated])
      for (NSManagedObject *o in set) if ([o.entity isKindOfEntity:entity]) local[o.objectID._apxKey] = o;
    if (!local.count) continue;
    for (NSArray *names in entity._apxUnique) {
      NSArray *(^tuple)(NSDictionary *) = ^NSArray *(NSDictionary *values) {
        NSMutableArray *all = [NSMutableArray array];
        for (NSString *name in names) { if (!values[name]) return nil; [all addObject:values[name]]; }
        return all;
      };
      NSMutableDictionary<NSArray *, NSMutableArray *> *groups = [NSMutableDictionary dictionary];
      for (NSString *key in [local.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSManagedObject *o = local[key];
        NSArray *value = tuple(o._apxValues);
        if (!value) continue;
        if (!groups[value]) groups[value] = [NSMutableArray array];
        [groups[value] addObject:o];
      }
      NSMutableDictionary<NSArray *, NSString *> *owners = [NSMutableDictionary dictionary];
      for (NSString *key in old) {
        NSEntityDescription *e = self._apxModel.entitiesByName[old[key][@"entity"]];
        if (![e isKindOfEntity:entity] || local[key] || (_objects[key] && [_deleted containsObject:_objects[key]])) continue;
        NSArray *value = tuple(old[key][@"values"]);
        if (value && groups[value]) owners[value] = key;
      }
      for (NSArray *value in groups) {
        NSArray *objects = groups[value];
        NSString *owner = owners[value];
        if (!owner && objects.count < 2) continue;
        NSManagedObject *stored = owner ? [self _apxObject:owner row:old[owner]] : nil;
        if (stored && !stored.fault) [self _apxRebase:stored on:old[owner][@"values"]];
        NSMutableArray *snapshots = [NSMutableArray array];
        for (NSManagedObject *o in objects) [snapshots addObject:[o dictionaryWithValuesForKeys:names]];
        [found addObject:[[NSConstraintConflict alloc] initWithConstraint:names databaseObject:stored
            databaseSnapshot:[stored dictionaryWithValuesForKeys:names] conflictingObjects:objects conflictingSnapshots:snapshots]];
      }
    }
  }
  return found;
}
- (BOOL)_apxSettleDuplicates:(NSDictionary *)old error:(NSError **)error {
  for (int round = 0;; round++) {
    NSArray *list = [self _apxDuplicates:old];
    if (!list.count) return YES;
    if (round > 8) return conflicts(error, NSManagedObjectConstraintMergeError, list, @"The merge policy left objects with the same unique values.");
    if (![_mergePolicy resolveConstraintConflicts:list error:error]) return NO;
  }
}
// A store of the app's own reads the objects themselves: while it saves they have the values that the merge gave them.
- (BOOL)_apxCommit:(NSDictionary *)rows replacing:(NSDictionary *)old of:(NSSet<NSManagedObject *> *)affected moved:(BOOL *)moved error:(NSError **)error {
  NSMapTable<NSManagedObject *, NSDictionary *> *before = [NSMapTable strongToStrongObjectsMapTable];
  NSMutableArray *again = [NSMutableArray array];  // deleted there, and saved here all the same
  for (NSManagedObject *o in affected) {
    NSString *key = o.objectID._apxKey;
    if (!o.objectID.persistentStore._apxOwn || !rows[key] || [_deleted containsObject:o]) continue;
    if (!old[key]) [again addObject:o];  // a merge policy may have made it one of the inserted; those that have their name keep it
    NSDictionary *values = withTransients(o, rows[key][@"values"]);
    if (!same(values, o._apxValues)) [before setObject:values forKey:o];
  }
  if (again.count && ![self _apxObtain:again error:error]) return NO;
  for (NSManagedObject *o in before.keyEnumerator.allObjects) {
    NSDictionary *own = o._apxValues ?: @{};
    o._apxValues = [before objectForKey:o];
    [before setObject:own forKey:o];
  }
  @try {
    return [self._apxStores _apxCommit:rows replacing:old context:self moved:moved error:error];
  } @finally {
    for (NSManagedObject *o in before) o._apxValues = [before objectForKey:o];  // save: tells of the change
  }
}
- (BOOL)save:(NSError **)error {
  if (!self._apxStores) return ApxDataError(error, NSPersistentStoreOpenError, @"No persistent store.");
  [NSNotificationCenter.defaultCenter postNotificationName:NSManagedObjectContextWillSaveNotification object:self];
  // The rules may delete further objects, whose own rules are then left to this loop.
  while (_unpropagated.count) {
    NSManagedObject *o = _unpropagated.firstObject;
    [_unpropagated removeObjectAtIndex:0];
    [self _apxPropagate:o];
  }
  // What an object changes in willSave is saved too, and those objects are asked as well.
  NSMutableSet *told = [NSMutableSet set];
  for (NSUInteger before = NSNotFound; before != told.count;) {
    before = told.count;
    for (NSSet *set in @[self.insertedObjects, self.updatedObjects, self.deletedObjects])
      for (NSManagedObject *o in set) if (![told containsObject:o]) { [told addObject:o]; [o willSave]; }
  }
  [self processPendingChanges];
  ApxDerive([self.insertedObjects setByAddingObjectsFromSet:self.updatedObjects]);
  if (![self _apxValidateAll:error]) return NO;
  if (!_parentContext && ![self _apxObtain:_inserted.allObjects error:error]) return NO;
  NSSet *inserted, *updated, *deleted, *affected;
  NSMutableDictionary *rows;
  // Another context may save while this one gets ready. Only when it touched the same objects is that a conflict.
  for (int settled = 0;;) {
    // Pins constrain reads. A root save must preserve unrelated changes made
    // since then (including batch writes), and compare touched rows against
    // their committed values below. The store checks for races during commit.
    if (self._apxStores._apxAsks)
      for (NSSet *set in @[_updated, _deleted, _watched]) [self _apxFill:[[set valueForKey:@"objectID"] valueForKey:@"_apxKey"]];
    NSDictionary *old = self._apxNow;
    if (!_parentContext && ![self _apxSettleDuplicates:old error:error]) return NO;
    inserted = self.insertedObjects; updated = self.updatedObjects; deleted = self.deletedObjects;
    affected = [[inserted setByAddingObjectsFromSet:updated] setByAddingObjectsFromSet:deleted];
    rows = [old mutableCopy];
    NSMutableSet *keys = [NSMutableSet set];
    NSMutableArray *clashes = [NSMutableArray array];
    NSMutableDictionary *childEdits = _parentContext ? [NSMutableDictionary dictionary] : nil;
    for (NSManagedObject *o in affected) {
      if ([_inaccessible containsObject:o]) continue;  // somebody may have saved a row for it since
      NSString *key = o.objectID._apxKey;
      [keys addObject:key];
      NSDictionary *stored = old[key][@"values"], *values = [deleted containsObject:o] ? nil : row(o)[@"values"];
      NSDictionary *base = storedValues(o.entity, o._apxCommitted);
      if (![inserted containsObject:o] && !same(stored, base)) {
        BOOL conflict;
        values = merge(o.entity, base, values, stored, self._apxPolicy, &conflict);
        if (conflict) [clashes addObject:[[NSMergeConflict alloc] initWithSource:o newVersion:stored ? 2 : 0 oldVersion:1
                                                                  cachedSnapshot:[self _apxShown:stored of:o.entity] persistedSnapshot:nil]];
      }
      if (childEdits && values) {
        for (NSPropertyDescription *p in o.entity.properties) {
          if (!p.transient || same(o._apxValues[p.name], o._apxCommitted[p.name])) continue;
          if (!childEdits[key]) childEdits[key] = [NSMutableDictionary dictionary];
          childEdits[key][p.name] = o._apxValues[p.name] ?: NSNull.null;
        }
      }
      rows[key] = values ? @{@"entity":o.entity.name, @"values":values} : nil;
    }
    // Those that did not change here, but have to be as they were read.
    for (NSManagedObject *o in _watched) {
      NSDictionary *stored = old[o.objectID._apxKey][@"values"];
      if (o.managedObjectContext == self && ![affected containsObject:o] && !same(stored, storedValues(o.entity, o._apxCommitted)))
        [clashes addObject:[[NSMergeConflict alloc] initWithSource:o newVersion:stored ? 2 : 0 oldVersion:1
                                                    cachedSnapshot:[self _apxShown:stored of:o.entity] persistedSnapshot:nil]];
    }
    if (clashes.count) {
      SEL own = @selector(resolveOptimisticLockingVersionConflicts:error:), all = @selector(resolveConflicts:error:);
      if ([_mergePolicy methodForSelector:own] != [NSMergePolicy instanceMethodForSelector:own] ||
          [_mergePolicy methodForSelector:all] != [NSMergePolicy instanceMethodForSelector:all]) {
        if (settled++ > 8) return conflicts(error, NSManagedObjectMergeError, clashes, @"The merge policy left objects in conflict.");
        if (![_mergePolicy resolveConflicts:clashes error:error]) return NO;
        // UNDOCUMENTED: what the policy left as it was is saved as it is here.
        for (NSMergeConflict *c in clashes) {
          NSManagedObject *o = c.sourceObject;
          NSDictionary *base = storedValues(o.entity, o._apxCommitted ?: @{});
          if (o.managedObjectContext == self && ![_inserted containsObject:o] && !same(old[o.objectID._apxKey][@"values"], base))
            [self _apxSettle:o policy:[affected containsObject:o] ? NSOverwriteMergePolicyType : NSRollbackMergePolicyType];
        }
        continue;
      }
      if (self._apxPolicy == NSErrorMergePolicyType)
        return conflicts(error, NSManagedObjectMergeError, clashes, @"Another context changed this object.");
    }
    BOOL moved = NO;
    if (_parentContext) {
      __block BOOL stale = NO;
      [_parentContext performBlockAndWait:^{
        // The parent may have serviced another queued request during validation.
        for (NSString *key in keys) if (!same([self->_parentContext _apxCurrent:key], old[key])) { stale = YES; return; }
        // An updated or deleted row may never have been registered in the parent.
        for (NSString *key in keys) if (old[key]) [self->_parentContext _apxObject:key row:old[key]];
        [self->_parentContext _apxApply:rows keys:keys childEdits:childEdits];
      }];
      if (!stale) break;
    } else if (!keys.count || [self _apxCommit:rows replacing:old of:affected moved:&moved error:error]) break;
    else if (!moved) return NO;
  }
  if (_queryGenerationToken) _queryGenerationToken = [[NSQueryGenerationToken alloc] initApxStores:self._apxStores];
  [_inserted removeAllObjects];
  [_updated removeAllObjects];
  [_deleted removeAllObjects];
  [_watched removeAllObjects];
  NSMutableSet *merged = [NSMutableSet set];
  for (NSManagedObject *o in affected) {
    NSDictionary *values = [_inaccessible containsObject:o] ? nil : rows[o.objectID._apxKey][@"values"];
    if (!values) { [self _apxDetach:o]; continue; }
    o.objectID.temporaryID = NO;
    [self _apxPlace:o];
    if ([inserted containsObject:o]) [self _apxUse:@[o.objectID._apxKey] on:YES];
    // Transient values belong to the registered object. Keep them in its
    // rollback image but never include them in a store or parent snapshot.
    NSDictionary *live = withTransients(o, values);
    if (!o.fault && !same(live, o._apxValues)) { [merged addObject:o]; [o _apxWillChange]; }
    o._apxValues = o._apxCommitted = live;
  }
  [_inaccessible removeAllObjects];
  for (NSManagedObject *o in affected) [o didSave];
  if (merged.count) {
    [self _apxNotify:@{NSRefreshedObjectsKey:merged}];
    [self processPendingChanges];
  }
  if (error) *error = nil;
  [NSNotificationCenter.defaultCenter postNotificationName:NSManagedObjectContextDidSaveNotification object:self
                                                 userInfo:changes(inserted, updated, deleted)];
  return YES;
}
@end
