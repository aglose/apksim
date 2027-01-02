#import <CoreData/CoreData.h>
#import <stdio.h>
#import "stores.h"

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "failed at %d: %s\n", __LINE__, #expr); return 1; } } while (0)

@interface Entry : NSManagedObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic) int64_t cents;
@property (nonatomic) NSDate *date;
@end
@implementation Entry
@dynamic title, cents, date;
@end

@interface InventoryGroup : NSManagedObject
@property (nonatomic, strong) NSSet *items;
@property (nonatomic, strong) NSOrderedSet *featured;
@end
@implementation InventoryGroup
@dynamic items, featured;
@end
@interface InventoryGroup (GeneratedAccessors)
- (void)insertObject:(NSManagedObject *)item inFeaturedAtIndex:(NSUInteger)index;
- (void)removeObjectFromFeaturedAtIndex:(NSUInteger)index;
- (void)replaceObjectInFeaturedAtIndex:(NSUInteger)index withObject:(NSManagedObject *)item;
- (void)insertFeatured:(NSArray *)items atIndexes:(NSIndexSet *)indexes;
- (void)removeFeaturedAtIndexes:(NSIndexSet *)indexes;
- (void)replaceFeaturedAtIndexes:(NSIndexSet *)indexes withFeatured:(NSArray *)items;
- (void)addFeaturedObject:(NSManagedObject *)item;
- (void)removeFeatured:(NSOrderedSet *)items;
- (void)addItemsObject:(NSManagedObject *)item;
- (void)removeItemsObject:(NSManagedObject *)item;
- (void)addItems:(NSSet *)items;
- (void)removeItems:(NSSet *)items;
@end

@interface Observer : NSObject <NSFetchedResultsControllerDelegate>
@property NSInteger changes, updates, badUpdatePaths;
@end
@implementation Observer
- (void)controller:(NSFetchedResultsController *)controller didChangeObject:(id)anObject atIndexPath:(NSIndexPath *)indexPath
     forChangeType:(NSFetchedResultsChangeType)type newIndexPath:(NSIndexPath *)newIndexPath {
  if (type == NSFetchedResultsChangeUpdate) {
    self.updates++;
    if (!indexPath || !newIndexPath || ![indexPath isEqual:newIndexPath]) self.badUpdatePaths++;
  }
}
- (void)controllerDidChangeContent:(NSFetchedResultsController *)controller { self.changes++; }
@end

static NSAttributeDescription *attribute(NSString *key, NSAttributeType type, id value) {
  NSAttributeDescription *a = [NSAttributeDescription new];
  a.name = key;
  a.attributeType = type;
  a.defaultValue = value;
  a.optional = NO;
  return a;
}
static NSPersistentContainer *ledger(BOOL migrate) {
  NSEntityDescription *e = [NSEntityDescription new];
  e.name = @"Entry";
  e.managedObjectClassName = NSStringFromClass(Entry.class);
  e.properties = @[attribute(@"title", NSStringAttributeType, nil), attribute(@"cents", NSInteger64AttributeType, @0),
                   attribute(@"date", NSDateAttributeType, [NSDate dateWithTimeIntervalSince1970:0])];
  NSFetchedPropertyDescription *higher = [NSFetchedPropertyDescription new];
  higher.name = @"higher";
  higher.fetchRequest = [NSFetchRequest fetchRequestWithEntityName:@"Entry"];
  higher.fetchRequest.predicate = [NSPredicate predicateWithFormat:@"cents > $FETCH_SOURCE.cents"];
  e.properties = [e.properties arrayByAddingObject:higher];
  if (migrate) e.properties = [e.properties arrayByAddingObject:attribute(@"category", NSStringAttributeType, @"other")];
  NSManagedObjectModel *model = [NSManagedObjectModel new];
  model.entities = @[e];
  return [NSPersistentContainer persistentContainerWithName:@"Ledger" managedObjectModel:model];
}
static BOOL load(NSPersistentContainer *container) {
  __block BOOL loaded = NO;
  [container loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *d, NSError *e) {
    if (e) NSLog(@"%@", e);
    loaded = e == nil;
  }];
  return loaded;
}

static int inventory(void) {
  CHECK([NSAttributeDescription new].optional && [NSRelationshipDescription new].optional);
  NSPersistentContainer *inventory = [NSPersistentContainer persistentContainerWithName:@"Inventory"];
  inventory.persistentStoreDescriptions.firstObject.type = NSInMemoryStoreType;
  CHECK(load(inventory));
  NSManagedObjectContext *ctx = inventory.viewContext;
  NSManagedObject *item = [NSEntityDescription insertNewObjectForEntityForName:@"Item" inManagedObjectContext:ctx];
  InventoryGroup *group = [NSEntityDescription insertNewObjectForEntityForName:@"Group" inManagedObjectContext:ctx];
  CHECK(group.entity.relationshipsByName[@"featured"].ordered);
  NSManagedObject *other = [NSEntityDescription insertNewObjectForEntityForName:@"Item" inManagedObjectContext:ctx];
  [other setValue:@"second" forKey:@"title"];
  [group addFeaturedObject:other];
  [group insertObject:item inFeaturedAtIndex:0];
  CHECK(([group.featured.array isEqual:@[item, other]]) && [item valueForKey:@"featuredIn"] == group);
  [group removeObjectFromFeaturedAtIndex:1];
  CHECK(![other valueForKey:@"featuredIn"]);
  [group replaceObjectInFeaturedAtIndex:0 withObject:other];
  CHECK(![item valueForKey:@"featuredIn"] && group.featured.firstObject == other);
  [group removeFeatured:[NSOrderedSet orderedSetWithObject:other]];
  NSIndexSet *both = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 2)];
  [group insertFeatured:@[item, other] atIndexes:both];
  [group replaceFeaturedAtIndexes:both withFeatured:@[other, item]];
  CHECK(([group.featured.array isEqual:@[other, item]]));
  CHECK([[item valueForKey:@"quantity"] isEqual:@3]);
  [item setValue:@"not a quantity" forKey:@"quantity"];
  NSError *error = nil;
  CHECK(![ctx save:&error] && error.code == NSManagedObjectValidationError);
  [item setValue:@3 forKey:@"quantity"];
  CHECK(item.entity.attributesByName[@"draft"].transient && !item.entity.attributesByName[@"quantity"].optional);
  [item setValue:@"unsaved draft" forKey:@"draft"];
  [group addItemsObject:item];
  CHECK([item valueForKey:@"group"] == group && [group.items containsObject:item]);
  [group removeItemsObject:item];
  CHECK(![item valueForKey:@"group"] && !group.items.count);
  [group addItems:[NSSet setWithObject:item]];
  CHECK([item valueForKey:@"group"] == group && [group.items containsObject:item]);
  [group removeItems:[NSSet setWithObject:item]];
  CHECK(![item valueForKey:@"group"] && !group.items.count);
  [item setValue:group forKey:@"group"];
  CHECK([[group valueForKey:@"items"] containsObject:item]);
  CHECK([ctx save:NULL]);
  CHECK([[item valueForKey:@"draft"] isEqual:@"unsaved draft"] && !item.changedValues.count);
  [item setValue:@"another draft" forKey:@"draft"];
  [ctx rollback];
  CHECK([[item valueForKey:@"draft"] isEqual:@"unsaved draft"]);
  [item setValue:@7 forKey:@"quantity"];
  CHECK([ctx save:NULL] && [[item valueForKey:@"draft"] isEqual:@"unsaved draft"]);
  NSManagedObjectContext *child = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
  child.parentContext = ctx;
  NSManagedObject *copy = [child existingObjectWithID:item.objectID error:NULL];
  CHECK(copy && ![copy valueForKey:@"draft"]);
  [copy setValue:@8 forKey:@"quantity"];
  CHECK([child save:NULL] && [[item valueForKey:@"quantity"] isEqual:@8]);
  CHECK([[item valueForKey:@"draft"] isEqual:@"unsaved draft"]);
  [copy setValue:@"child draft" forKey:@"draft"];
  CHECK([child save:NULL] && [[item valueForKey:@"draft"] isEqual:@"child draft"]);
  [copy setValue:nil forKey:@"draft"];
  CHECK([child save:NULL] && ![item valueForKey:@"draft"]);
  [copy setValue:@"local" forKey:@"draft"];
  [copy setValue:@7 forKey:@"quantity"];
  CHECK([child save:NULL] && [ctx save:NULL] && [[item valueForKey:@"draft"] isEqual:@"local"]);
  NSManagedObjectID *oid = group.objectID;
  [ctx reset];
  group = [ctx existingObjectWithID:oid error:NULL];
  CHECK(group.fault);
  CHECK([[group valueForKey:@"items"] count] == 1);
  CHECK(!group.fault);
  item = group.items.anyObject;
  CHECK(group.featured.count == 2 && group.featured.lastObject == item);
  other = group.featured.firstObject;
  CHECK([[other valueForKey:@"title"] isEqual:@"second"]);
  [group removeFeaturedAtIndexes:both];
  [group addFeaturedObject:other];
  // Both the documented KVC argument order above and the one accepted by the macOS client.
  [group replaceFeaturedAtIndexes:(id)@[item] withFeatured:(id)[NSIndexSet indexSetWithIndex:0]];
  CHECK(group.featured.firstObject == item && ![other valueForKey:@"featuredIn"]);
  [group removeObjectFromFeaturedAtIndex:0];
  CHECK(!group.featured.count && ![item valueForKey:@"featuredIn"] && ![other valueForKey:@"featuredIn"]);
  [ctx deleteObject:other];
  CHECK([ctx save:NULL]);
  CHECK(![item valueForKey:@"draft"] && [[item valueForKey:@"quantity"] isEqual:@7]);
  [ctx deleteObject:group];
  CHECK(ctx.deletedObjects.count == 2);
  CHECK([ctx save:NULL]);
  CHECK([ctx countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Item"] error:NULL] == 0);
  return 0;
}

static int batches(NSPersistentContainer *container) {
  NSManagedObjectContext *ctx = container.viewContext;
  Entry *pending = [[Entry alloc] initWithContext:ctx];
  pending.title = @"Pending";
  NSBatchInsertRequest *insert = [[NSBatchInsertRequest alloc] initWithEntityName:@"Entry"
      objects:@[@{@"title":@"One", @"cents":@1}, @{@"title":@"Two", @"cents":@2}]];
  insert.resultType = NSBatchInsertRequestResultTypeObjectIDs;
  NSBatchInsertResult *inserted = [ctx executeRequest:[insert copy] error:NULL];
  CHECK([inserted isKindOfClass:NSBatchInsertResult.class] && [inserted.result count] == 2);
  CHECK(ctx.hasChanges && ctx.registeredObjects.count == 1);
  NSArray *ids = inserted.result;
  Entry *one = [ctx existingObjectWithID:ids.firstObject error:NULL];
  CHECK(one.cents == 1 && [one.title isEqual:@"One"]);
  NSBatchUpdateRequest *update = [NSBatchUpdateRequest batchUpdateRequestWithEntityName:@"Entry"];
  update.propertiesToUpdate = @{@"cents":[NSExpression expressionForConstantValue:@42]};
  update.resultType = NSUpdatedObjectsCountResultType;
  NSBatchUpdateResult *updated = [ctx executeRequest:update error:NULL];
  CHECK([updated.result isEqual:@2] && pending.cents == 0 && one.cents == 1);
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  __block NSUInteger changes = 0;
  id listener = [center addObserverForName:NSManagedObjectContextObjectsDidChangeNotification object:ctx queue:nil
                                usingBlock:^(NSNotification *note) { changes++; }];
  [NSManagedObjectContext mergeChangesFromRemoteContextSave:@{NSUpdatedObjectsKey:ids} intoContexts:@[ctx]];
  CHECK(changes == 1);
  CHECK(one.cents == 42 && pending.isInserted);
  update.predicate = [NSPredicate predicateWithFormat:@"title == %@", @"One"];
  update.propertiesToUpdate = @{@"cents":@15};
  update.resultType = NSUpdatedObjectIDsResultType;
  CHECK([[[ctx executeRequest:update error:NULL] result] isEqual:@[one.objectID]]);
  CHECK(one.cents == 42);
  insert.objectsToInsert = @[@{@"title":@"Valid"}, @{@"unknown":@"Invalid"}];
  NSError *error = nil;
  CHECK(![ctx executeRequest:insert error:&error] && error.code == NSManagedObjectValidationError);
  NSFetchRequest *selection = [NSFetchRequest fetchRequestWithEntityName:@"Entry"];
  CHECK([ctx countForFetchRequest:selection error:NULL] == 3);
  selection.predicate = [NSPredicate predicateWithFormat:@"cents == 15"];
  NSBatchDeleteRequest *remove = [[NSBatchDeleteRequest alloc] initWithFetchRequest:selection];
  remove.resultType = NSBatchDeleteResultTypeObjectIDs;
  NSBatchDeleteResult *deleted = [ctx executeRequest:remove error:NULL];
  CHECK([deleted.result isEqual:@[one.objectID]] && one.managedObjectContext == ctx);
  [NSManagedObjectContext mergeChangesFromRemoteContextSave:@{NSDeletedObjectsKey:deleted.result} intoContexts:@[ctx]];
  CHECK(changes == 2);
  [center removeObserver:listener];
  CHECK(!one.managedObjectContext && pending.managedObjectContext == ctx);
  NSBatchDeleteRequest *last = [[NSBatchDeleteRequest alloc] initWithObjectIDs:@[ids.lastObject]];
  CHECK([[[ctx executeRequest:last error:NULL] result] isEqual:@YES]);
  [ctx rollback];
  selection.predicate = nil;
  CHECK(!ctx.hasChanges && [ctx countForFetchRequest:selection error:NULL] == 0);
  return 0;
}

static int projections(NSManagedObjectContext *ctx) {
  NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"Entry"];
  request.resultType = NSDictionaryResultType;
  NSExpressionDescription *total = [NSExpressionDescription new];
  total.name = @"total";
  total.expression = [NSExpression expressionForFunction:@"sum:" arguments:@[[NSExpression expressionForKeyPath:@"cents"]]];
  total.expressionResultType = NSInteger64AttributeType;
  request.propertiesToFetch = @[total];
  NSArray *result = [ctx executeFetchRequest:request error:NULL];
  CHECK(result.count == 1 && [result.firstObject[@"total"] longLongValue] == 4999999660LL);
  request.resultType = NSManagedObjectResultType;
  request.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"cents" ascending:YES]];
  Entry *bread = [ctx executeFetchRequest:request error:NULL].firstObject;
  NSArray *higher = [bread valueForKey:@"higher"];
  CHECK(higher.count == 1 && [[higher.firstObject title] isEqual:@"Sale"]);
  NSConstraintConflict *conflict = [[NSConstraintConflict alloc] initWithConstraint:@[@"title"] databaseObject:bread
      databaseSnapshot:nil conflictingObjects:@[bread] conflictingSnapshots:@[@{@"title":@"Bread"}]];
  CHECK([conflict.constraintValues[@"title"] isEqual:@"Bread"]);
  return 0;
}

static int history(NSManagedObjectContext *ctx, BOOL relaunched) {
  NSPersistentHistoryChangeRequest *all = [NSPersistentHistoryChangeRequest fetchHistoryAfterToken:nil];
  NSPersistentHistoryResult *result = [ctx executeRequest:[all copy] error:NULL];
  NSArray *records = result.result;
  CHECK(records.count >= 5);
  NSPersistentHistoryTransaction *first = records.firstObject, *last = records.lastObject;
  CHECK([first.author isEqual:@"test-writer"] && first.changes.count == 2);
  CHECK(first.changes.firstObject.changeType == NSPersistentHistoryChangeTypeInsert);
  CHECK(last.changes.firstObject.changeType == NSPersistentHistoryChangeTypeDelete);
  CHECK([last.objectIDNotification.userInfo[NSDeletedObjectIDsKey] containsObject:last.changes.firstObject.changedObjectID]);
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:first.token requiringSecureCoding:YES error:NULL];
  NSPersistentHistoryToken *token = [NSKeyedUnarchiver unarchivedObjectOfClass:NSPersistentHistoryToken.class fromData:data error:NULL];
  CHECK(token && [token isEqual:first.token]);
  NSPersistentHistoryChangeRequest *after = [NSPersistentHistoryChangeRequest fetchHistoryAfterToken:token];
  after.resultType = NSPersistentHistoryResultTypeCount;
  result = [ctx executeRequest:after error:NULL];
  CHECK([result.result unsignedIntegerValue] == records.count - 1);
  NSFetchRequest *select = NSPersistentHistoryTransaction.fetchRequest;
  select.predicate = [NSPredicate predicateWithFormat:@"author == %@", @"test-writer"];
  NSPersistentHistoryChangeRequest *filtered = [NSPersistentHistoryChangeRequest fetchHistoryWithFetchRequest:select];
  result = [ctx executeRequest:filtered error:NULL];
  CHECK([result.result count] > 0 && [result.result count] < records.count);
  NSFetchRequest *edits = NSPersistentHistoryChange.fetchRequest;
  edits.predicate = [NSPredicate predicateWithFormat:@"transaction.author == %@", @"test-writer"];
  result = [ctx executeRequest:[NSPersistentHistoryChangeRequest fetchHistoryWithFetchRequest:edits] error:NULL];
  NSPersistentHistoryChange *change = [result.result firstObject];
  CHECK([change.transaction.token isEqual:first.token] && [result.result count] >= 2);
  if (relaunched) {
    NSPersistentHistoryChangeRequest *remove = [NSPersistentHistoryChangeRequest deleteHistoryBeforeTransaction:last];
    result = [ctx executeRequest:remove error:NULL];
    CHECK([result.result boolValue]);
    result = [ctx executeRequest:all error:NULL];
    CHECK([result.result count] == 1 && [[[result.result firstObject] token] isEqual:last.token]);
  }
  return 0;
}

static int generationsAndRemovedEntity(void) {
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
  NSPersistentContainer *source = ledger(NO);
  source.persistentStoreDescriptions.firstObject.URL = url;
  [source.persistentStoreDescriptions.firstObject setOption:@YES forKey:NSPersistentHistoryTrackingKey];
  CHECK(load(source));
  NSManagedObjectContext *ctx = source.viewContext;
  NSFetchRequest *all = [NSFetchRequest fetchRequestWithEntityName:@"Entry"];
  Entry *first = [[Entry alloc] initWithContext:ctx];
  first.title = @"Original";
  CHECK([ctx save:NULL]);
  NSURL *original = first.objectID.URIRepresentation;
  CHECK([ctx setQueryGenerationFromToken:NSQueryGenerationToken.currentQueryGenerationToken error:NULL]);
  CHECK([ctx countForFetchRequest:all error:NULL] == 1);
  NSBatchInsertRequest *batch = [[NSBatchInsertRequest alloc] initWithEntityName:@"Entry" objects:@[@{@"title":@"Batch"}]];
  CHECK([ctx executeRequest:batch error:NULL] && [ctx countForFetchRequest:all error:NULL] == 1);
  CHECK([ctx save:NULL] && [ctx countForFetchRequest:all error:NULL] == 2);
  CHECK([ctx executeRequest:batch error:NULL]);
  Entry *local = [[Entry alloc] initWithContext:ctx];
  local.title = @"Local";
  CHECK([ctx save:NULL] && [ctx countForFetchRequest:all error:NULL] == 4);
  NSBatchUpdateRequest *edit = [NSBatchUpdateRequest batchUpdateRequestWithEntityName:@"Entry"];
  edit.propertiesToUpdate = @{@"cents":@99};
  CHECK([ctx executeRequest:edit error:NULL]);
  first.cents = 10;
  NSError *error = nil;
  CHECK(![ctx save:&error] && error && ctx.hasChanges);
  [ctx reset];
  CHECK(ctx.queryGenerationToken && !ctx.hasChanges);
  Entry *fresh = [ctx executeFetchRequest:all error:NULL].firstObject;
  CHECK(fresh.cents == 99);
  NSBatchDeleteRequest *remove = [[NSBatchDeleteRequest alloc] initWithFetchRequest:all];
  CHECK([ctx executeRequest:remove error:NULL]);
  [ctx reset];
  CHECK([ctx countForFetchRequest:all error:NULL] == 0);

  // The last row went away before the entity was removed from the model.
  NSManagedObjectModel *model = [NSManagedObjectModel new];
  NSEntityDescription *replacement = [NSEntityDescription new];
  replacement.name = @"Replacement";
  model.entities = @[replacement];
  NSPersistentContainer *next = [NSPersistentContainer persistentContainerWithName:@"New" managedObjectModel:model];
  next.persistentStoreDescriptions.firstObject.URL = url;
  [next.persistentStoreDescriptions.firstObject setOption:@YES forKey:NSPersistentHistoryTrackingKey];
  CHECK(load(next));
  NSPersistentHistoryChangeRequest *history = [NSPersistentHistoryChangeRequest fetchHistoryAfterToken:nil];
  NSArray *transactions = [[next.viewContext executeRequest:history error:NULL] result];
  CHECK(transactions.count == 6);
  NSPersistentHistoryTransaction *insert = transactions.firstObject, *update = transactions[4], *deletion = transactions.lastObject;
  CHECK([insert.changes.firstObject.changedObjectID.URIRepresentation isEqual:original]);
  CHECK([[update.changes.firstObject.updatedProperties.anyObject name] isEqual:@"cents"]);
  CHECK(deletion.changes.count == 4 && [deletion.changes.firstObject.changedObjectID.entity.name isEqual:@"Entry"]);
  return 0;
}

static int explicitMigration(NSPersistentContainer *container) {
  NSPersistentContainer *copy = ledger(YES);
  NSURL *target = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
  copy.persistentStoreDescriptions.firstObject.URL = target;
  NSMigrationManager *manager = [[NSMigrationManager alloc] initWithSourceModel:container.managedObjectModel destinationModel:copy.managedObjectModel];
  NSMappingModel *mapping = [NSMappingModel inferredMappingModelForSourceModel:manager.sourceModel destinationModel:manager.destinationModel error:NULL];
  NSError *cancel = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil], *error = nil;
  [manager cancelMigrationWithError:cancel];
  CHECK(![manager migrateStoreFromURL:container.persistentStoreDescriptions.firstObject.URL type:NSSQLiteStoreType options:nil
             withMappingModel:mapping toDestinationURL:target destinationType:NSSQLiteStoreType destinationOptions:nil error:&error]);
  CHECK(error == cancel && ![NSFileManager.defaultManager fileExistsAtPath:target.path]);
  CHECK(mapping && [manager migrateStoreFromURL:container.persistentStoreDescriptions.firstObject.URL type:NSSQLiteStoreType options:nil
             withMappingModel:mapping toDestinationURL:target destinationType:NSSQLiteStoreType destinationOptions:nil error:NULL]);
  CHECK(manager.migrationProgress == 1 && load(copy));
  NSArray *objects = [copy.viewContext executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Entry"] error:NULL];
  CHECK(objects.count == 2 && [[objects.firstObject valueForKey:@"category"] isEqual:@"other"]);
  return 0;
}

int main(void) {
  @autoreleasepool {
    CHECK(inventory() == 0);
    BOOL existing = [NSFileManager.defaultManager fileExistsAtPath:ledger(NO).persistentStoreDescriptions.firstObject.URL.path];
    NSPersistentContainer *container = ledger(existing);
    [container.persistentStoreDescriptions.firstObject setOption:@YES forKey:NSPersistentHistoryTrackingKey];
    CHECK(load(container));
    NSManagedObjectContext *ctx = container.viewContext;
    NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"Entry"];
    fetch.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"cents" ascending:NO]];
    if (existing) {
      NSArray *entries = [ctx executeFetchRequest:fetch error:NULL];
      CHECK(entries.count == 2);
      Entry *sale = entries.firstObject;
      CHECK([sale.title isEqual:@"Sale"] && sale.cents == 5000000000LL);
      CHECK([sale.date timeIntervalSince1970] == 1000);
      CHECK([[sale valueForKey:@"category"] isEqual:@"other"]);
      CHECK([[(Entry *)entries.lastObject title] isEqual:@"Bread"]);
      CHECK(projections(ctx) == 0 && history(ctx, YES) == 0);
      puts("reloaded");
      return 0;
    }

    CHECK(stores() == 0);
    CHECK(generationsAndRemovedEntity() == 0);
    ctx.transactionAuthor = @"test-writer";
    CHECK(batches(container) == 0);
    NSManagedObjectContext *reader = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    reader.persistentStoreCoordinator = container.persistentStoreCoordinator;
    CHECK([reader setQueryGenerationFromToken:NSQueryGenerationToken.currentQueryGenerationToken error:NULL]);
    NSFetchedResultsController *results = [[NSFetchedResultsController alloc] initWithFetchRequest:fetch
        managedObjectContext:ctx sectionNameKeyPath:nil cacheName:nil];
    Observer *observer = [Observer new];
    results.delegate = observer;
    CHECK([results performFetch:NULL]);
    CHECK(results.sections.count == 1 && results.sections.firstObject.numberOfObjects == 0);
    Entry *sale = [[Entry alloc] initWithContext:ctx];
    CHECK(observer.changes == 0);
    CHECK(sale.isInserted && sale.objectID.isTemporaryID);
    NSError *error = nil;
    CHECK(![ctx save:&error] && error.code == NSValidationMissingMandatoryPropertyError && ctx.hasChanges);
    sale.title = @"Sale";
    sale.cents = 5000000000LL;
    sale.date = [NSDate dateWithTimeIntervalSince1970:1000];
    Entry *rent = [[Entry alloc] initWithContext:ctx];
    rent.title = @"Rent";
    rent.cents = -90000;
    NSInteger before = observer.changes;
    [ctx processPendingChanges];
    CHECK(observer.changes == before + 1);
    [ctx processPendingChanges];
    CHECK(observer.changes == before + 1);
    CHECK([ctx save:NULL] && !ctx.hasChanges && !sale.objectID.isTemporaryID);
    CHECK(observer.changes && results.fetchedObjects.count == 2 && results.sections.firstObject.numberOfObjects == 2);
    CHECK([reader countForFetchRequest:fetch error:NULL] == 0);
    CHECK([reader setQueryGenerationFromToken:nil error:NULL] && [reader countForFetchRequest:fetch error:NULL] == 2);
    CHECK([results objectAtIndexPath:[results indexPathForObject:sale]] == sale);
    NSManagedObjectContext *writer = [container newBackgroundContext];
    NSManagedObjectID *rentID = rent.objectID;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    __block NSNotification *savedNote;
    id observerToken = [center addObserverForName:NSManagedObjectContextDidSaveNotification object:writer queue:nil
                                      usingBlock:^(NSNotification *note) { savedNote = note; }];
    [writer performBlockAndWait:^{
      Entry *entry = [writer existingObjectWithID:rentID error:NULL];
      entry.title = @"Temporary";
      [writer save:NULL];
    }];
    [center removeObserver:observerToken];
    CHECK(savedNote);
    before = observer.changes;
    [ctx mergeChangesFromContextDidSaveNotification:savedNote];
    CHECK(observer.changes == before + 1 && [rent.title isEqual:@"Temporary"]);
    CHECK(observer.updates > 0 && observer.badUpdatePaths == 0);
    rent.title = @"Rent";
    CHECK([ctx save:NULL]);
    NSPersistentContainer *stale = ledger(NO);
    CHECK(load(stale));
    NSManagedObjectContext *mergeTarget = [container newBackgroundContext];
    mergeTarget.automaticallyMergesChangesFromParent = YES;
    NSManagedObjectID *saleID = sale.objectID;
    __block Entry *copy;
    [mergeTarget performBlockAndWait:^{ copy = [mergeTarget existingObjectWithID:saleID error:NULL]; }];
    sale.title = @"Sale pending";
    CHECK([ctx save:NULL]);
    __block BOOL merged = NO;
    [mergeTarget performBlockAndWait:^{ merged = [copy.title isEqual:@"Sale pending"]; }];
    CHECK(merged);
    Entry *conflict = [stale.viewContext existingObjectWithID:saleID error:NULL];
    CHECK([conflict.title isEqual:@"Sale pending"]);
    sale.title = @"Sale";
    CHECK([ctx save:NULL]);
    // A separate coordinator must not replace a newer snapshot with stale values.
    conflict.title = @"Lost";
    CHECK(![stale.viewContext save:&error] && stale.viewContext.hasChanges);
    rent.cents = 3;
    CHECK(rent.isUpdated && [rent.changedValues[@"cents"] isEqual:@3]);
    [ctx rollback];
    CHECK(rent.cents == -90000);
    NSManagedObjectContext *child = [NSManagedObjectContext new];
    child.parentContext = ctx;
    __block BOOL saved = NO;
    [child performBlockAndWait:^{
      [child performBlockAndWait:^{
        Entry *bread = [[Entry alloc] initWithContext:child];
        bread.title = @"Bread";
        bread.cents = -340;
        saved = [child save:NULL];
      }];
    }];
    CHECK(saved && ctx.hasChanges && [ctx save:NULL]);
    NSFetchRequest *expenses = [fetch copy];
    expenses.predicate = [NSPredicate predicateWithFormat:@"cents < %d", 0];
    CHECK([ctx countForFetchRequest:expenses error:NULL] == 2);
    expenses.fetchOffset = 1;
    expenses.fetchLimit = 1;
    CHECK([ctx executeFetchRequest:expenses error:NULL].firstObject == rent);
    NSManagedObjectContext *other = [container newBackgroundContext];
    NSManagedObjectID *rid = rent.objectID;
    [other performBlockAndWait:^{
      Entry *remote = [other existingObjectWithID:rid error:NULL];
      remote.title = @"Monthly rent";
      saved = [other save:NULL];
    }];
    CHECK(saved);
    rent.cents = -80000;
    CHECK(![ctx save:NULL]);
    ctx.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
    CHECK([ctx save:NULL] && rent.cents == -80000 && [rent.title isEqual:@"Monthly rent"]);
    [ctx deleteObject:rent];
    CHECK([ctx save:NULL] && results.fetchedObjects.count == 2);
    CHECK(projections(ctx) == 0 && history(ctx, NO) == 0 && explicitMigration(container) == 0);
    puts("created");
    return 0;
  }
}
