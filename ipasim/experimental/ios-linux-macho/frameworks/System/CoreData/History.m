#import "Managed_Private.h"

// Append only object identities and changed field names. The history must not
// keep live objects or the contents of deleted rows alive.
NSDictionary *ApxTransaction(NSDictionary *old, NSDictionary *rows, int64_t revision, NSManagedObjectContext *context) {
  NSMutableSet *keys = [NSMutableSet setWithArray:old.allKeys];
  [keys addObjectsFromArray:rows.allKeys];
  NSMutableArray *changes = [NSMutableArray array];
  for (NSString *key in keys) {
    NSDictionary *before = old[key], *after = rows[key];
    if ([before isEqual:after]) continue;
    NSMutableArray *fields = [NSMutableArray array];
    if (before && after) {
      NSMutableSet *names = [NSMutableSet setWithArray:[before[@"values"] allKeys]];
      [names addObjectsFromArray:[after[@"values"] allKeys]];
      for (NSString *name in names)
        if (![before[@"values"][name] isEqual:after[@"values"][name]]) [fields addObject:name];
    }
    [changes addObject:@{@"id":key, @"entity":(before ?: after)[@"entity"], @"fields":fields,
                         @"type":@(!before ? NSPersistentHistoryChangeTypeInsert :
                                   !after ? NSPersistentHistoryChangeTypeDelete : NSPersistentHistoryChangeTypeUpdate)}];
  }
  if (!changes.count) return nil;
  NSMutableDictionary *entry = [@{@"number":@(revision), @"time":NSDate.date, @"changes":changes,
      @"bundle":NSBundle.mainBundle.bundleIdentifier ?: @"", @"process":NSProcessInfo.processInfo.processName} mutableCopy];
  entry[@"name"] = context.name;
  entry[@"author"] = context.transactionAuthor;
  return [entry copy];
}

BOOL ApxValidHistory(NSArray *history, int64_t revision) {
  if (![history isKindOfClass:NSArray.class]) return NO;
  int64_t previous = 0;
  for (NSDictionary *entry in history) {
    if (![entry isKindOfClass:NSDictionary.class] || ![entry[@"number"] isKindOfClass:NSNumber.class] ||
        ![entry[@"time"] isKindOfClass:NSDate.class] || ![entry[@"changes"] isKindOfClass:NSArray.class] ||
        ![entry[@"bundle"] isKindOfClass:NSString.class] || ![entry[@"process"] isKindOfClass:NSString.class] ||
        (entry[@"name"] && ![entry[@"name"] isKindOfClass:NSString.class]) ||
        (entry[@"author"] && ![entry[@"author"] isKindOfClass:NSString.class])) return NO;
    int64_t number = [entry[@"number"] longLongValue];
    if (number <= previous || number > revision) return NO;
    previous = number;
    for (NSDictionary *item in entry[@"changes"]) {
      if (![item isKindOfClass:NSDictionary.class] || ![item[@"id"] isKindOfClass:NSString.class] ||
          ![item[@"entity"] isKindOfClass:NSString.class] || ![item[@"fields"] isKindOfClass:NSArray.class] ||
          ![item[@"type"] isKindOfClass:NSNumber.class] || [item[@"type"] unsignedIntegerValue] > 2) return NO;
      for (id field in item[@"fields"]) if (![field isKindOfClass:NSString.class]) return NO;
    }
  }
  return YES;
}

// How far each store's history has been read, by the store's identifier.
@interface NSPersistentHistoryToken ()
@property (readonly) NSDictionary<NSString *, NSNumber *> *_apxNumbers;
@end
@implementation NSPersistentHistoryToken
- (instancetype)initApxNumbers:(NSDictionary *)numbers {
  if ((self = [super init])) __apxNumbers = [numbers copy];
  return self;
}
- (BOOL)isEqual:(NSPersistentHistoryToken *)other {
  return [other isKindOfClass:NSPersistentHistoryToken.class] && [__apxNumbers isEqual:other._apxNumbers];
}
- (NSUInteger)hash { return __apxNumbers.hash; }
- (id)copyWithZone:(NSZone *)zone { return self; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:__apxNumbers forKey:@"stores"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSSet *classes = [NSSet setWithArray:@[NSDictionary.class, NSString.class, NSNumber.class]];
  NSDictionary *numbers = [coder decodeObjectOfClasses:classes forKey:@"stores"];
  if (![numbers isKindOfClass:NSDictionary.class] || !numbers.count) return nil;
  for (NSString *store in numbers)
    if (![store isKindOfClass:NSString.class] || ![numbers[store] isKindOfClass:NSNumber.class] || [numbers[store] longLongValue] < 0) return nil;
  return [self initApxNumbers:numbers];
}
@end

NSPersistentHistoryToken *ApxHistoryTokenOf(NSDictionary *numbers) {
  return numbers.count ? [[NSPersistentHistoryToken alloc] initApxNumbers:numbers] : nil;
}
NSPersistentHistoryToken *ApxHistoryToken(NSString *store, int64_t number) {
  return number > 0 ? ApxHistoryTokenOf(@{store:@(number)}) : nil;
}

@interface NSPersistentHistoryChange ()
@property NSPersistentHistoryTransaction *_apxOwner;
@end
@implementation NSPersistentHistoryChange
+ (NSFetchRequest *)fetchRequest { return [NSFetchRequest fetchRequestWithEntityName:@"Change"]; }
- (instancetype)initApxRecord:(NSDictionary *)record id:(NSManagedObjectID *)oid
                      number:(int64_t)number transaction:(NSPersistentHistoryTransaction *)transaction {
  if ((self = [super init])) {
    _changeID = number;
    _changedObjectID = oid;
    _transaction = transaction;
    _changeType = [record[@"type"] integerValue];
    if (_changeType == NSPersistentHistoryChangeTypeUpdate) {
      NSMutableSet *fields = [NSMutableSet set];
      for (NSString *name in record[@"fields"]) {
        NSPropertyDescription *p = oid.entity.propertiesByName[name];
        if (!p) {
          p = [NSPropertyDescription new];
          p.name = name;
        }
        [fields addObject:p];
      }
      _updatedProperties = [fields copy];
    }
  }
  return self;
}
@end

static void addIDs(NSMutableDictionary *info, NSArray *changes) {
  NSArray *keys = @[NSInsertedObjectIDsKey, NSUpdatedObjectIDsKey, NSDeletedObjectIDsKey];
  for (NSPersistentHistoryChange *change in changes) {
    NSString *key = keys[change.changeType];
    if (!info[key]) info[key] = [NSMutableSet set];
    [info[key] addObject:change.changedObjectID];
  }
}

@implementation NSPersistentHistoryTransaction
+ (NSFetchRequest *)fetchRequest { return [NSFetchRequest fetchRequestWithEntityName:@"Transaction"]; }
- (instancetype)initApxRecord:(NSDictionary *)record store:(NSPersistentStore *)store
                        model:(NSManagedObjectModel *)model includeChanges:(BOOL)include {
  if ((self = [super init])) {
    _storeID = store.identifier;
    _transactionNumber = [record[@"number"] longLongValue];
    _author = record[@"author"];
    _contextName = record[@"name"];
    _timestamp = record[@"time"];
    _bundleID = record[@"bundle"];
    _processID = record[@"process"];
    _token = ApxHistoryToken(_storeID, _transactionNumber);
    if (include) {
      NSMutableArray *changes = [NSMutableArray array];
      for (NSDictionary *item in record[@"changes"]) {
        NSManagedObjectID *oid = [NSManagedObjectID new];
        oid._apxKey = item[@"id"];
        oid.persistentStore = store;
        oid.entity = model.entitiesByName[item[@"entity"]];
        if (!oid.entity) {
          // Automatic migration can drop an empty entity. Its past IDs still
          // need the original name for URI representation and filtering.
          NSEntityDescription *historical = [NSEntityDescription new];
          historical.name = item[@"entity"];
          oid.entity = historical;
        }
        int64_t number = (int64_t)(((uint64_t)_transactionNumber << 32) | (changes.count + 1));
        [changes addObject:[[NSPersistentHistoryChange alloc] initApxRecord:item id:oid number:number transaction:self]];
      }
      _changes = [changes copy];
    }
  }
  return self;
}
// Standalone change results need transaction metadata for predicates and
// later reads. Reverse the ownership so we do not create a retain cycle.
- (NSArray *)_apxDetachChanges {
  NSArray *items = _changes;
  _changes = nil;
  for (NSPersistentHistoryChange *change in items) change._apxOwner = self;
  return items;
}
// The changes among these that are its own; it owns them again, and they it no more.
- (void)_apxKeep:(NSArray<NSPersistentHistoryChange *> *)changes {
  NSMutableArray *own = [NSMutableArray array];
  for (NSPersistentHistoryChange *change in changes) if (change.transaction == self) [own addObject:change];
  _changes = [own copy];
  for (NSPersistentHistoryChange *change in own) change._apxOwner = nil;
}
- (void)_apxReached:(NSDictionary *)numbers { _token = ApxHistoryTokenOf(numbers); }
- (NSNotification *)objectIDNotification {
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  addIDs(info, _changes);
  return [NSNotification notificationWithName:NSManagedObjectContextDidSaveNotification object:nil userInfo:info];
}
@end

@interface NSPersistentHistoryChangeRequest ()
@property NSDate *_apxDate;
@property BOOL _apxDelete;
@end
@implementation NSPersistentHistoryChangeRequest
- (NSPersistentStoreRequestType)requestType { return NSPersistentHistoryRequestType; }
+ (instancetype)fetchHistoryAfterToken:(NSPersistentHistoryToken *)token {
  NSPersistentHistoryChangeRequest *request = [self new];
  request->_token = token;
  request.resultType = NSPersistentHistoryResultTypeTransactionsAndChanges;
  return request;
}
+ (instancetype)fetchHistoryAfterTransaction:(NSPersistentHistoryTransaction *)t { return [self fetchHistoryAfterToken:t.token]; }
+ (instancetype)fetchHistoryAfterDate:(NSDate *)date {
  NSPersistentHistoryChangeRequest *r = [self fetchHistoryAfterToken:nil];
  r._apxDate = date;
  return r;
}
+ (instancetype)fetchHistoryWithFetchRequest:(NSFetchRequest *)request {
  NSPersistentHistoryChangeRequest *r = [self fetchHistoryAfterToken:nil];
  r.fetchRequest = request;
  if ([request.entityName isEqual:@"Change"]) r.resultType = NSPersistentHistoryResultTypeChangesOnly;
  return r;
}
+ (instancetype)deleteHistoryBeforeToken:(NSPersistentHistoryToken *)token {
  NSPersistentHistoryChangeRequest *r = [self fetchHistoryAfterToken:token];
  r._apxDelete = YES;
  r.resultType = NSPersistentHistoryResultTypeStatusOnly;
  return r;
}
+ (instancetype)deleteHistoryBeforeTransaction:(NSPersistentHistoryTransaction *)t { return [self deleteHistoryBeforeToken:t.token]; }
+ (instancetype)deleteHistoryBeforeDate:(NSDate *)date {
  NSPersistentHistoryChangeRequest *r = [self deleteHistoryBeforeToken:nil];
  r._apxDate = date;
  return r;
}
- (id)copyWithZone:(NSZone *)zone {
  NSPersistentHistoryChangeRequest *r = [super copyWithZone:zone];
  r->_token = _token;
  r._apxDate = __apxDate;
  r._apxDelete = __apxDelete;
  r.resultType = _resultType;
  r.fetchRequest = [_fetchRequest copy];
  return r;
}
@end

@implementation NSPersistentHistoryResult
- (instancetype)initApxResult:(id)result type:(NSPersistentHistoryResultType)type {
  if ((self = [super init])) { _resultType = type; _result = result; }
  return self;
}
@end

// One store's part of a request: what a token says of that store alone.
static NSComparisonResult against(NSDictionary *entry, NSPersistentHistoryChangeRequest *request, NSPersistentStore *store) {
  if (request.token) return [entry[@"number"] compare:request.token._apxNumbers[store.identifier] ?: @0];
  return request._apxDate ? [entry[@"time"] compare:request._apxDate] : NSOrderedDescending;
}
NSPersistentHistoryResult *ApxExecuteHistory(NSManagedObjectContext *context, NSPersistentHistoryChangeRequest *request, NSError **error) {
  NSMutableArray<NSPersistentStore *> *stores = [NSMutableArray array];
  NSArray *known = context.persistentStoreCoordinator.persistentStores;
  // UNDOCUMENTED: a token leaves out the stores that it says nothing of.
  for (NSPersistentStore *s in request.affectedStores ?: known)
    if ([known containsObject:s] && s._apxHistory && (!request.token || request.token._apxNumbers[s.identifier])) [stores addObject:s];
  if (!stores.count) {
    ApxDataError(error, NSCoreDataError, @"A history request needs a matching store with history tracking enabled.");
    return nil;
  }
  NSPersistentHistoryResultType type = request.resultType;
  if (request._apxDelete) {
    for (NSPersistentStore *s in stores) {
      NSArray *history = s._apxHistory;
      NSMutableArray *kept = [NSMutableArray array];
      for (NSDictionary *entry in history)
        if ((request.token || request._apxDate) && against(entry, request, s) != NSOrderedAscending) [kept addObject:entry];
      if (kept.count != history.count && ![s _apxPrune:kept replacing:history error:error]) return nil;
    }
    // Only a status is documented to come of a deletion.
    return [[NSPersistentHistoryResult alloc] initApxResult:@YES type:NSPersistentHistoryResultTypeStatusOnly];
  }
  NSFetchRequest *fetch = request.fetchRequest;
  NSString *name = fetch.entityName ?: fetch.entity.name;
  BOOL byChange = [name isEqual:@"Change"];
  if ((fetch && !byChange && ![name isEqual:@"Transaction"]) || type < 0 || type > NSPersistentHistoryResultTypeTransactionsAndChanges) {
    ApxDataError(error, NSCoreDataError, @"A history request fetches transactions or changes.");
    return nil;
  }
  BOOL whole = type != NSPersistentHistoryResultTypeTransactionsOnly || byChange;
  NSMutableArray<NSPersistentHistoryTransaction *> *transactions = [NSMutableArray array];
  for (NSPersistentStore *s in stores)
    for (NSDictionary *entry in s._apxHistory)
      if (against(entry, request, s) == NSOrderedDescending)
        [transactions addObject:[[NSPersistentHistoryTransaction alloc] initApxRecord:entry store:s model:context._apxModel includeChanges:whole]];
  if (stores.count > 1) {
    // In the order they were made. The token of each says how far every store was by then, so that reading on from the last
    // one misses none.
    [transactions sortWithOptions:NSSortStable usingComparator:^(NSPersistentHistoryTransaction *a, NSPersistentHistoryTransaction *b) {
      return [a.timestamp compare:b.timestamp];
    }];
    NSMutableDictionary *reached = [NSMutableDictionary dictionary];
    for (NSPersistentStore *s in stores) reached[s.identifier] = request.token._apxNumbers[s.identifier] ?: @0;
    for (NSPersistentHistoryTransaction *t in transactions) {
      reached[t.storeID] = @(t.transactionNumber);
      [t _apxReached:reached];
    }
  }
  NSMutableArray *items = transactions;
  BOOL loose = byChange || type == NSPersistentHistoryResultTypeChangesOnly;
  if (byChange) {
    items = [NSMutableArray array];
    for (NSPersistentHistoryTransaction *t in transactions) [items addObjectsFromArray:[t _apxDetachChanges]];
  }
  if (fetch.predicate) [items filterUsingPredicate:fetch.predicate];
  if (fetch.sortDescriptors.count) [items sortUsingDescriptors:fetch.sortDescriptors];
  NSUInteger start = MIN(fetch.fetchOffset, items.count), count = items.count - start;
  if (fetch.fetchLimit) count = MIN(count, fetch.fetchLimit);
  NSArray *selected = [items subarrayWithRange:NSMakeRange(start, count)];
  NSMutableArray *changes = [NSMutableArray array];
  if (byChange) [changes addObjectsFromArray:selected];
  else for (NSPersistentHistoryTransaction *t in selected) [changes addObjectsFromArray:loose ? [t _apxDetachChanges] : t.changes ?: @[]];
  id result = selected;
  switch (type) {
    case NSPersistentHistoryResultTypeStatusOnly: result = @YES; break;
    case NSPersistentHistoryResultTypeCount: result = @(selected.count); break;
    case NSPersistentHistoryResultTypeChangesOnly: result = [changes copy]; break;
    case NSPersistentHistoryResultTypeObjectIDs: {
      NSMutableDictionary *ids = [NSMutableDictionary dictionary];
      addIDs(ids, changes);
      result = [ids copy];
      break;
    }
    default:
      // UNDOCUMENTED: changes were asked for and transactions wanted. Those that made them.
      if (byChange) result = [NSOrderedSet orderedSetWithArray:[changes valueForKey:@"transaction"]].array;
      if (byChange && type == NSPersistentHistoryResultTypeTransactionsAndChanges)
        for (NSPersistentHistoryTransaction *t in result) [t _apxKeep:changes];
  }
  return [[NSPersistentHistoryResult alloc] initApxResult:result type:type];
}
