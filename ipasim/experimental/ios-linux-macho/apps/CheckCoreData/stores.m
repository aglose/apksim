// Several contexts, coordinators and queues on one store.
#import <CoreData/CoreData.h>
#import <UIKit/UIKit.h>
#import "stores.h"

static int failures;
#define EXPECT(expr) do { if (!(expr)) { failures++; fprintf(stderr, "stores failed at %d: %s\n", __LINE__, #expr); } } while (0)

static NSAttributeDescription *column(NSString *name, NSAttributeType type, id value) {
  NSAttributeDescription *a = [NSAttributeDescription new];
  a.name = name;
  a.attributeType = type;
  a.defaultValue = value;
  return a;
}
static NSEntityDescription *entityNamed(NSString *name, NSArray *properties) {
  NSEntityDescription *e = [NSEntityDescription new];
  e.name = name;
  e.properties = properties;
  return e;
}
static NSManagedObjectModel *modelWith(NSArray *entities) {
  NSManagedObjectModel *model = [NSManagedObjectModel new];
  model.entities = entities;
  return model;
}
static NSManagedObjectModel *people(void) {
  return modelWith(@[entityNamed(@"Person", @[column(@"name", NSStringAttributeType, @"?"), column(@"age", NSInteger64AttributeType, @0),
                                             column(@"city", NSStringAttributeType, nil)])]);
}
static NSURL *newURL(void) {
  return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
}
static NSPersistentContainer *openStore(NSManagedObjectModel *model, NSURL *url, NSError **error) {
  NSPersistentContainer *c = [NSPersistentContainer persistentContainerWithName:@"Stores" managedObjectModel:model];
  c.persistentStoreDescriptions = @[[NSPersistentStoreDescription persistentStoreDescriptionWithURL:url]];
  __block NSError *failure;
  [c loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *d, NSError *e) { failure = e; }];
  if (error) *error = failure;
  return failure ? nil : c;
}
static NSManagedObject *add(NSManagedObjectContext *ctx, NSString *entity, NSString *name) {
  NSManagedObject *o = [NSEntityDescription insertNewObjectForEntityForName:entity inManagedObjectContext:ctx];
  [o setValue:name forKey:@"name"];
  return o;
}
static NSUInteger count(NSManagedObjectContext *ctx, NSString *entity) {
  return [ctx countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:entity] error:NULL];
}

// Saves of different objects at the same time all succeed.
static void parallelSaves(void) {
  NSPersistentContainer *c = openStore(people(), newURL(), NULL);
  __block int32_t failed = 0;
  dispatch_group_t group = dispatch_group_create();
  for (int i = 0; i < 4; i++) {
    NSManagedObjectContext *ctx = [c newBackgroundContext];
    dispatch_group_enter(group);
    [ctx performBlock:^{
      for (int n = 0; n < 15; n++) {
        add(ctx, @"Person", [NSString stringWithFormat:@"%d-%d", i, n]);
        NSError *error;
        if (![ctx save:&error]) { @synchronized (c) { if (!failed++) NSLog(@"parallel save: %@", error); } }
      }
      dispatch_group_leave(group);
    }];
  }
  dispatch_group_enter(group);
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSManagedObjectContext *ctx = [c newBackgroundContext];
    for (int n = 0; n < 15; n++) {
      [ctx performBlockAndWait:^{
        NSBatchInsertRequest *insert = [[NSBatchInsertRequest alloc] initWithEntityName:@"Person" objects:@[@{@"name":@"batch"}]];
        if (![ctx executeRequest:insert error:NULL]) { @synchronized (c) { failed++; } }
      }];
    }
    dispatch_group_leave(group);
  });
  dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
  EXPECT(failed == 0);
  EXPECT(count(c.viewContext, @"Person") == 75);
}

// Merging another context's save moves the snapshot under local edits and keeps those.
static void mergeUnderEdits(void) {
  NSPersistentContainer *c = openStore(people(), newURL(), NULL);
  NSManagedObjectContext *ctx = c.viewContext, *other = [c newBackgroundContext];
  NSManagedObject *ann = add(ctx, @"Person", @"Ann"), *bob = add(ctx, @"Person", @"Bob"), *cid = add(ctx, @"Person", @"Cid");
  EXPECT([ctx save:NULL]);
  __block NSNotification *note;
  id token = [NSNotificationCenter.defaultCenter addObserverForName:NSManagedObjectContextDidSaveNotification object:other queue:nil
                                                         usingBlock:^(NSNotification *n) { note = n; }];
  [ann setValue:@30 forKey:@"age"];
  [bob setValue:@"Oslo" forKey:@"city"];
  [cid setValue:@"Rome" forKey:@"city"];
  NSArray *ids = @[ann.objectID, bob.objectID, cid.objectID];
  [other performBlockAndWait:^{
    [[other objectWithID:ids[0]] setValue:@"Anna" forKey:@"name"];
    [[other objectWithID:ids[1]] setValue:@"Oslo" forKey:@"city"];
    [other deleteObject:[other objectWithID:ids[2]]];
    [other save:NULL];
  }];
  [NSNotificationCenter.defaultCenter removeObserver:token];
  [ctx mergeChangesFromContextDidSaveNotification:note];
  EXPECT([[ann valueForKey:@"name"] isEqual:@"Anna"] && [[ann valueForKey:@"age"] isEqual:@30] && ann.isUpdated);
  EXPECT(([[ann.changedValues allKeys] isEqual:@[@"age"]]));
  EXPECT(!bob.hasChanges);
  EXPECT(!cid.managedObjectContext);
  NSError *error = nil;
  EXPECT([ctx save:&error] && !error);
  NSManagedObjectContext *reader = [c newBackgroundContext];
  [reader performBlockAndWait:^{
    NSManagedObject *copy = [reader objectWithID:ids[0]];
    EXPECT([[copy valueForKey:@"name"] isEqual:@"Anna"] && [[copy valueForKey:@"age"] isEqual:@30]);
  }];
  EXPECT(count(ctx, @"Person") == 2);
}

// Two coordinators on one file see each other's saves, and only the same object conflicts.
static void twoCoordinators(void) {
  NSURL *url = newURL();
  NSPersistentContainer *one = openStore(people(), url, NULL), *two = openStore(people(), url, NULL);
  add(one.viewContext, @"Person", @"Ann");
  EXPECT([one.viewContext save:NULL]);
  EXPECT(count(two.viewContext, @"Person") == 1);
  add(two.viewContext, @"Person", @"Bob");
  EXPECT([two.viewContext save:NULL]);
  add(one.viewContext, @"Person", @"Cid");
  EXPECT([one.viewContext save:NULL]);
  EXPECT(count(two.viewContext, @"Person") == 3);
}

// A context on whose queue the caller waits is entered again from below.
static void nestedQueues(void) {
  NSPersistentContainer *c = openStore(people(), newURL(), NULL);
  NSManagedObjectContext *parent = [c newBackgroundContext];
  __block BOOL saved = NO, seen = NO;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  [parent performBlock:^{
    NSManagedObjectContext *child = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    child.parentContext = parent;
    [child performBlockAndWait:^{
      add(child, @"Person", @"Dan");
      saved = [child save:NULL];
      [parent performBlockAndWait:^{ seen = parent.insertedObjects.count == 1; }];
    }];
    dispatch_semaphore_signal(done);
  }];
  EXPECT(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC)));
  EXPECT(saved && seen);
  // The same with the main queue between them.
  NSManagedObjectContext *child = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  child.parentContext = c.viewContext;
  [child performBlockAndWait:^{ add(child, @"Person", @"Eve"); saved = [child save:NULL]; }];
  EXPECT(saved && c.viewContext.insertedObjects.count == 1);
}

static void manyInserts(void) {
  NSPersistentContainer *c = openStore(people(), newURL(), NULL);
  NSManagedObjectContext *ctx = c.viewContext;
  NSDate *start = NSDate.date;
  NSManagedObject *last;
  for (int i = 0; i < 10000; i++) {
    @autoreleasepool {
      last = add(ctx, @"Person", @"x");
      [last setValue:@(i) forKey:@"age"];
      if (!last.isInserted || last.isDeleted) failures++;
    }
  }
  NSTimeInterval inserted = -start.timeIntervalSinceNow;
  EXPECT([ctx save:NULL]);
  NSLog(@"10,000 inserts: %.1f s, with the save %.1f s", inserted, -start.timeIntervalSinceNow);
  EXPECT(-start.timeIntervalSinceNow < 60);  // seconds under emulation, a fraction of one on arm64
  EXPECT(count(ctx, @"Person") == 10000);
}

static void failingBatch(void) {
  NSPersistentContainer *c = openStore(people(), newURL(), NULL);
  add(c.viewContext, @"Person", @"Ann");
  EXPECT([c.viewContext save:NULL]);
  NSBatchUpdateRequest *update = [NSBatchUpdateRequest batchUpdateRequestWithEntityName:@"Person"];
  update.propertiesToUpdate = @{@"nothing":@1};
  NSError *error = nil;
  EXPECT(![c.viewContext executeRequest:update error:&error] && error);
}

@interface SnapshotObserver : NSObject <NSFetchedResultsControllerDelegate>
@property NSDiffableDataSourceSnapshot *snapshot;
@property NSInteger calls, others;
@end
@implementation SnapshotObserver
- (void)controller:(NSFetchedResultsController *)controller didChangeContentWithSnapshot:(NSDiffableDataSourceSnapshot *)snapshot {
  self.snapshot = snapshot;
  self.calls++;
}
- (void)controllerDidChangeContent:(NSFetchedResultsController *)controller { self.others++; }
@end
@interface DifferenceObserver : NSObject <NSFetchedResultsControllerDelegate>
@property NSOrderedCollectionDifference *difference;
@end
@implementation DifferenceObserver
- (void)controller:(NSFetchedResultsController *)controller didChangeContentWithDifference:(NSOrderedCollectionDifference *)difference {
  self.difference = difference;
}
@end

static void snapshots(void) {
  NSPersistentContainer *c = openStore(people(), newURL(), NULL);
  NSManagedObjectContext *ctx = c.viewContext;
  NSManagedObject *ann = add(ctx, @"Person", @"Ann"), *bob = add(ctx, @"Person", @"Bob");
  [ann setValue:@"Oslo" forKey:@"city"];
  [bob setValue:@"Rome" forKey:@"city"];
  EXPECT([ctx save:NULL]);
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"Person"];
  fetch.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"city" ascending:YES], [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]];
  NSFetchedResultsController *sectioned = [[NSFetchedResultsController alloc] initWithFetchRequest:fetch managedObjectContext:ctx
                                                                               sectionNameKeyPath:@"city" cacheName:nil];
  NSFetchedResultsController *flat = [[NSFetchedResultsController alloc] initWithFetchRequest:fetch managedObjectContext:ctx
                                                                          sectionNameKeyPath:nil cacheName:nil];
  SnapshotObserver *observer = [SnapshotObserver new];
  DifferenceObserver *differences = [DifferenceObserver new];
  sectioned.delegate = observer;
  flat.delegate = differences;
  EXPECT([sectioned performFetch:NULL] && [flat performFetch:NULL]);
  EXPECT(observer.calls == 1 && ([observer.snapshot.sectionIdentifiers isEqual:@[@"Oslo", @"Rome"]]));
  NSManagedObject *cid = add(ctx, @"Person", @"Cid");
  [cid setValue:@"Oslo" forKey:@"city"];
  [ctx deleteObject:bob];
  [ann setValue:@4 forKey:@"age"];
  EXPECT([ctx save:NULL]);
  EXPECT(observer.calls == 2 && !observer.others);
  EXPECT(([observer.snapshot.sectionIdentifiers isEqual:@[@"Oslo"]]));
  EXPECT(([observer.snapshot.itemIdentifiers isEqual:@[ann.objectID, cid.objectID]]));
  EXPECT(([observer.snapshot.reloadedItemIdentifiers isEqual:@[ann.objectID]]));
  EXPECT(differences.difference.insertions.count == 1 && differences.difference.removals.count == 1);
  EXPECT([[differences.difference.insertions.firstObject object] isEqual:cid.objectID]);
}

// ---- What a model and a store can say ----
static NSPersistentContainer *uniqueStore(NSManagedObjectContext **first) {
  NSManagedObjectModel *model = people();
  model.entities.firstObject.uniquenessConstraints = @[@[@"name"]];
  NSPersistentContainer *c = openStore(model, newURL(), NULL);
  *first = c.viewContext;
  NSManagedObject *ann = add(*first, @"Person", @"Ann");
  [ann setValue:@30 forKey:@"age"];
  [ann setValue:@"Oslo" forKey:@"city"];
  EXPECT([*first save:NULL]);
  return c;
}
static NSManagedObject *only(NSManagedObjectContext *ctx) {
  NSArray *all = [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Person"] error:NULL];
  EXPECT(all.count == 1);
  return all.firstObject;
}
static void constraints(void) {
  NSManagedObjectContext *ctx;
  NSPersistentContainer *c = uniqueStore(&ctx);
  NSManagedObject *twin = add(ctx, @"Person", @"Ann");
  [twin setValue:@31 forKey:@"age"];
  NSError *error;
  EXPECT(![ctx save:&error] && error.code == NSManagedObjectConstraintMergeError);
  NSConstraintConflict *conflict = [error.userInfo[NSPersistentStoreSaveConflictsErrorKey] firstObject];
  EXPECT([conflict.constraint isEqual:@[@"name"]] && conflict.conflictingObjects.firstObject == twin && conflict.databaseObject);
  ctx.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
  EXPECT([ctx save:&error]);
  EXPECT([[only(ctx) valueForKey:@"age"] isEqual:@31]);

  ctx.mergePolicy = NSMergeByPropertyStoreTrumpMergePolicy;
  [add(ctx, @"Person", @"Ann") setValue:@32 forKey:@"age"];
  EXPECT([ctx save:&error] && [[only(ctx) valueForKey:@"age"] isEqual:@31]);
  // Two new ones, and one that is changed into another.
  ctx.mergePolicy = NSErrorMergePolicy;
  NSManagedObject *a = add(ctx, @"Person", @"Bob"), *b = add(ctx, @"Person", @"Bob");
  EXPECT(![ctx save:&error] && error.code == NSManagedObjectConstraintMergeError);
  [b setValue:@"Cid" forKey:@"name"];
  EXPECT([ctx save:&error]);
  [b setValue:@"Bob" forKey:@"name"];
  EXPECT(![ctx save:&error]);
  [ctx deleteObject:a];
  EXPECT([ctx save:&error] && count(ctx, @"Person") == 2);
  // Any number may have no value.
  c = nil;
  NSManagedObjectModel *model = people();
  model.entities.firstObject.uniquenessConstraints = @[@[@"city"]];
  c = openStore(model, newURL(), NULL);
  add(c.viewContext, @"Person", @"Ann");
  add(c.viewContext, @"Person", @"Bob");
  EXPECT([c.viewContext save:NULL] && count(c.viewContext, @"Person") == 2);
  // A batch.
  NSBatchInsertRequest *insert = [[NSBatchInsertRequest alloc] initWithEntityName:@"Person"
      objects:@[@{@"name":@"Dan", @"city":@"Oslo"}, @{@"name":@"Eve", @"city":@"Oslo"}]];
  EXPECT(![c.viewContext executeRequest:insert error:&error] && error);
  c.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
  EXPECT([c.viewContext executeRequest:insert error:&error] && count(c.viewContext, @"Person") == 3);
}

static NSManagedObjectModel *shapes(void) {
  NSEntityDescription *shape = entityNamed(@"Shape", @[column(@"name", NSStringAttributeType, nil)]);
  NSEntityDescription *circle = entityNamed(@"Circle", @[column(@"radius", NSDoubleAttributeType, @1)]);
  shape.abstract = YES;
  shape.subentities = @[circle];
  return modelWith(@[shape, circle]);
}
static void inheritance(void) {
  NSPersistentContainer *c = openStore(shapes(), newURL(), NULL);
  NSManagedObjectContext *ctx = c.viewContext;
  NSManagedObject *o = add(ctx, @"Circle", @"unit");
  EXPECT([o.entity isKindOfEntity:c.managedObjectModel.entitiesByName[@"Shape"]] && o.entity.superentity.isAbstract);
  EXPECT([ctx save:NULL] && count(ctx, @"Shape") == 1);
  NSFetchRequest *exact = [NSFetchRequest fetchRequestWithEntityName:@"Shape"];
  exact.includesSubentities = NO;
  EXPECT([ctx countForFetchRequest:exact error:NULL] == 0);
  exact.includesSubentities = YES;
  EXPECT([[[ctx executeFetchRequest:exact error:NULL].firstObject valueForKey:@"radius"] isEqual:@1]);
}

static void validation(void) {
  NSManagedObjectModel *model = people();
  NSPropertyDescription *age = model.entities.firstObject.propertiesByName[@"age"];
  [age setValidationPredicates:@[[NSPredicate predicateWithFormat:@"SELF >= 0"], [NSPredicate predicateWithFormat:@"SELF <= 150"]]
        withValidationWarnings:@[@(NSValidationNumberTooSmallError), @(NSValidationNumberTooLargeError)]];
  NSManagedObjectContext *ctx = openStore(model, newURL(), NULL).viewContext;
  NSManagedObject *old = add(ctx, @"Person", @"Old");
  [old setValue:@200 forKey:@"age"];
  NSError *error;
  EXPECT(![ctx save:&error] && error.code == NSValidationNumberTooLargeError);
  EXPECT([error.userInfo[NSValidationKeyErrorKey] isEqual:@"age"] && error.userInfo[NSValidationObjectErrorKey] == old);
  [add(ctx, @"Person", @"Young") setValue:@-1 forKey:@"age"];
  EXPECT(![ctx save:&error] && error.code == NSValidationMultipleErrorsError && [error.userInfo[NSDetailedErrorsKey] count] == 2);
  [ctx rollback];
  EXPECT(!ctx.hasChanges && [ctx save:NULL]);
}

static void transformed(void) {
  NSAttributeDescription *tags = column(@"tags", NSTransformableAttributeType, nil);
  NSManagedObjectModel *model = modelWith(@[entityNamed(@"Item", @[column(@"name", NSStringAttributeType, nil), tags])]);
  NSURL *url = newURL();
  @autoreleasepool {
    NSManagedObjectContext *ctx = openStore(model, url, NULL).viewContext;
    [add(ctx, @"Item", @"one") setValue:@{@"color":@"red", @"sizes":@[@1, @2]} forKey:@"tags"];
    EXPECT([ctx save:NULL]);
  }
  NSManagedObjectContext *ctx = openStore(model, url, NULL).viewContext;
  NSManagedObject *item = [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Item"] error:NULL].firstObject;
  EXPECT([[item valueForKey:@"tags"] isEqual:(@{@"color":@"red", @"sizes":@[@1, @2]})]);
}

static void grouping(void) {
  NSManagedObjectContext *ctx = openStore(people(), newURL(), NULL).viewContext;
  int i = 0;
  for (NSString *city in @[@"Oslo", @"Rome", @"Oslo", @"Oslo", @"Paris"]) {
    NSManagedObject *o = add(ctx, @"Person", @"P");
    [o setValue:city forKey:@"city"];
    [o setValue:@(++i) forKey:@"age"];
  }
  EXPECT([ctx save:NULL]);
  NSExpressionDescription *sum = [NSExpressionDescription new];
  sum.name = @"total";
  sum.expression = [NSExpression expressionForFunction:@"sum:" arguments:@[[NSExpression expressionForKeyPath:@"age"]]];
  sum.expressionResultType = NSInteger64AttributeType;
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"Person"];
  fetch.resultType = NSDictionaryResultType;
  fetch.propertiesToFetch = @[(id)@"city", sum];
  fetch.propertiesToGroupBy = @[@"city"];
  fetch.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"city" ascending:YES]];
  EXPECT(([[ctx executeFetchRequest:fetch error:NULL] isEqual:@[@{@"city":@"Oslo", @"total":@8}, @{@"city":@"Paris", @"total":@5}, @{@"city":@"Rome", @"total":@2}]]));
  fetch.havingPredicate = [NSPredicate predicateWithFormat:@"total > 4"];
  EXPECT([ctx executeFetchRequest:fetch error:NULL].count == 2);
  fetch.havingPredicate = nil;
  fetch.propertiesToGroupBy = nil;
  fetch.propertiesToFetch = @[@"city"];
  EXPECT([ctx executeFetchRequest:fetch error:NULL].count == 5);
  fetch.returnsDistinctResults = YES;
  EXPECT([ctx executeFetchRequest:fetch error:NULL].count == 3);
}

static void migrations(void) {
  NSURL *url = newURL();
  @autoreleasepool {
    NSManagedObjectContext *ctx = openStore(people(), url, NULL).viewContext;
    [add(ctx, @"Person", @"Ann") setValue:@30 forKey:@"age"];
    EXPECT([ctx save:NULL]);
  }
  // `city` gone, `age` under a new name, one new property with a default and one that is optional.
  NSAttributeDescription *years = column(@"years", NSInteger64AttributeType, @0), *rank = column(@"rank", NSInteger64AttributeType, @7);
  years.renamingIdentifier = @"age";
  rank.optional = NO;
  NSManagedObjectModel *next = modelWith(@[entityNamed(@"Person", @[column(@"name", NSStringAttributeType, @"?"), years, rank,
                                                                   column(@"note", NSStringAttributeType, nil)])]);
  NSError *error;
  NSManagedObject *ann = only(openStore(next, url, &error).viewContext);
  EXPECT(!error && [[ann valueForKey:@"years"] isEqual:@30] && [[ann valueForKey:@"rank"] isEqual:@7] && ![ann valueForKey:@"note"]);
}

static void undoEdits(void) {
  NSPersistentContainer *c = openStore(people(), newURL(), NULL);
  NSManagedObjectContext *ctx = c.viewContext;
  NSUndoManager *manager = [NSUndoManager new];
  ctx.undoManager = manager;
  NSManagedObject *ann = add(ctx, @"Person", @"Ann");
  [ctx undo];
  EXPECT(!ctx.hasChanges && !ann.managedObjectContext && count(ctx, @"Person") == 0);
  [ctx redo];
  EXPECT(ann.inserted && [[ann valueForKey:@"name"] isEqual:@"Ann"] && count(ctx, @"Person") == 1);
  EXPECT([ctx save:NULL]);
  [manager removeAllActions];
  [manager disableUndoRegistration];
  [ann setValue:@"York" forKey:@"city"];
  [manager enableUndoRegistration];
  [ann setValue:@"Ann" forKey:@"name"];
  [ann willChangeValueForKey:@"name"];
  [ann setPrimitiveValue:@"Ann" forKey:@"name"];
  [ann didChangeValueForKey:@"name"];
  EXPECT(!manager.canUndo);
  [ann setValue:@20 forKey:@"age"];
  [ann setValue:@"Anne" forKey:@"name"];
  [ctx undo];
  EXPECT([[ann valueForKey:@"age"] isEqual:@0] && [[ann valueForKey:@"name"] isEqual:@"Ann"]);
  EXPECT([[ann valueForKey:@"city"] isEqual:@"York"] && ann.updated);
  [ctx redo];
  EXPECT([[ann valueForKey:@"age"] isEqual:@20] && [[ann valueForKey:@"name"] isEqual:@"Anne"]);
  [ctx deleteObject:ann];
  EXPECT(ann.deleted);
  [ctx undo];
  EXPECT(!ann.deleted && ann.updated && [[ann valueForKey:@"name"] isEqual:@"Anne"]);
  [ctx redo];
  EXPECT(ann.deleted && [ctx save:NULL] && count(ctx, @"Person") == 0);
  [ctx undo];
  EXPECT(ann.inserted && [ctx save:NULL] && count(ctx, @"Person") == 1);
  [ann setValue:@"A" forKey:@"name"];
  [ctx rollback];
  EXPECT(!manager.canUndo && !manager.canRedo && [[ann valueForKey:@"name"] isEqual:@"Anne"]);
  [ann setValue:@"B" forKey:@"name"];
  [ctx reset];
  EXPECT(!manager.canUndo && !ann.managedObjectContext);
}

@interface CustomDirectory : NSPersistentContainer
@end
@implementation CustomDirectory
+ (NSURL *)defaultDirectoryURL { return [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]; }
@end

static void versionHashes(void) {
  NSManagedObjectModel *model = people();
  NSPersistentContainer *c = [CustomDirectory persistentContainerWithName:NSUUID.UUID.UUIDString managedObjectModel:model];
  NSURL *url = c.persistentStoreDescriptions.firstObject.URL;
  EXPECT([url.path isEqual:[[CustomDirectory.defaultDirectoryURL URLByAppendingPathComponent:[c.name stringByAppendingString:@".sqlite"]] path]]);
  NSFetchRequest *fetch = [NSFetchRequest fetchRequestWithEntityName:@"Person"];
  NSError *error = nil;
  EXPECT([[c.viewContext executeFetchRequest:fetch error:&error] isEqual:@[]] && !error);
  NSManagedObject *pending = add(c.viewContext, @"Person", @"Pending");
  EXPECT([[c.viewContext executeFetchRequest:fetch error:NULL] isEqual:@[pending]]);
  fetch.includesPendingChanges = NO;
  EXPECT([[c.viewContext executeFetchRequest:fetch error:NULL] isEqual:@[]]);
  EXPECT(![c.viewContext save:&error] && error.code == NSPersistentStoreOpenError);
  [c.viewContext rollback];
  fetch.includesPendingChanges = YES;
  [c loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *d, NSError *e) { EXPECT(!e); }];
  EXPECT([[c.viewContext executeFetchRequest:fetch error:NULL] isEqual:@[]]);
  NSFetchRequest *missing = [NSFetchRequest fetchRequestWithEntityName:@"Missing"];
  EXPECT(![c.viewContext executeFetchRequest:missing error:&error] && [error.localizedDescription containsString:@"Missing"]);
  NSPersistentStore *store = c.persistentStoreCoordinator.persistentStores.firstObject;
  NSDictionary *hashes = model.entityVersionHashesByName;
  EXPECT([hashes[@"Person"] isKindOfClass:NSData.class] && [hashes[@"Person"] length] > 0);
  EXPECT([hashes[@"Person"] isEqual:model.entitiesByName[@"Person"].versionHash]);
  EXPECT([hashes isEqual:store.metadata[NSStoreModelVersionHashesKey]]);
  NSDictionary *peek = [NSPersistentStoreCoordinator metadataForPersistentStoreOfType:NSSQLiteStoreType URL:url options:nil error:NULL];
  EXPECT([hashes isEqual:peek[NSStoreModelVersionHashesKey]]);
  NSDictionary *info = @{NSStoreModelVersionHashesKey:hashes};
  NSManagedObjectModel *copy = people();
  NSEntityDescription *person = copy.entitiesByName[@"Person"];
  person.properties = person.properties.reverseObjectEnumerator.allObjects;
  EXPECT([copy isConfiguration:nil compatibleWithStoreMetadata:info]);
  person.attributesByName[@"age"].attributeType = NSStringAttributeType;
  EXPECT(![copy isConfiguration:nil compatibleWithStoreMetadata:info]);
  EXPECT(![copy isConfiguration:nil compatibleWithStoreMetadata:peek]);
}

static void files(void) {
  NSURL *url = newURL();
  NSPersistentContainer *c = openStore(people(), url, NULL);
  NSManagedObjectContext *ctx = c.viewContext;
  NSManagedObject *ann = add(ctx, @"Person", @"Ann");
  EXPECT([ctx save:NULL]);
  NSURL *uri = ann.objectID.URIRepresentation;
  NSManagedObjectID *found = [c.persistentStoreCoordinator managedObjectIDForURIRepresentation:uri];
  EXPECT([found isEqual:ann.objectID] && [ctx existingObjectWithID:found error:NULL] == ann);
  EXPECT(![c.persistentStoreCoordinator managedObjectIDForURIRepresentation:[NSURL URLWithString:@"x-coredata://other/Person/p1"]]);
  NSPersistentStore *store = c.persistentStoreCoordinator.persistentStores.firstObject;
  EXPECT([[NSPersistentStoreCoordinator metadataForPersistentStoreOfType:NSSQLiteStoreType URL:url options:nil error:NULL][NSStoreUUIDKey] isEqual:store.identifier]);
  EXPECT([c.persistentStoreCoordinator removePersistentStore:store error:NULL] && !c.persistentStoreCoordinator.persistentStores.count);
  NSError *error;
  EXPECT(![ctx save:&error] || !ctx.hasChanges);
  EXPECT([c.persistentStoreCoordinator destroyPersistentStoreAtURL:url withType:NSSQLiteStoreType options:nil error:NULL]);
  EXPECT(count(openStore(people(), url, NULL).viewContext, @"Person") == 0);

  // Another coordinator's save is told to a store that asks for it.
  NSURL *shared = newURL();
  NSPersistentContainer *listening = [NSPersistentContainer persistentContainerWithName:@"Stores" managedObjectModel:people()];
  NSPersistentStoreDescription *d = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:shared];
  [d setOption:@YES forKey:NSPersistentStoreRemoteChangeNotificationPostOptionKey];
  listening.persistentStoreDescriptions = @[d];
  [listening loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *x, NSError *e) { EXPECT(!e); }];
  dispatch_semaphore_t told = dispatch_semaphore_create(0);
  id token = [NSNotificationCenter.defaultCenter addObserverForName:NSPersistentStoreRemoteChangeNotification
      object:listening.persistentStoreCoordinator queue:nil usingBlock:^(NSNotification *n) { dispatch_semaphore_signal(told); }];
  NSPersistentContainer *writer = openStore(people(), shared, NULL);
  add(writer.viewContext, @"Person", @"Ann");
  EXPECT([writer.viewContext save:NULL]);
  EXPECT(dispatch_semaphore_wait(told, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0);
  EXPECT(count(listening.viewContext, @"Person") == 1);
  [NSNotificationCenter.defaultCenter removeObserver:token];
}

static NSArray<NSEntityDescription *> *peopleAndPets(void) {
  NSRelationshipDescription *pets = [NSRelationshipDescription new], *owner = [NSRelationshipDescription new];
  pets.name = @"pets";
  owner.name = @"owner";
  NSEntityDescription *person = entityNamed(@"Person", @[column(@"name", NSStringAttributeType, @"?"), pets]);
  NSEntityDescription *pet = entityNamed(@"Pet", @[column(@"name", NSStringAttributeType, @"?"), owner]);
  pets.destinationEntity = pet;
  owner.destinationEntity = person;
  pets.inverseRelationship = owner;
  owner.inverseRelationship = pets;
  owner.maxCount = 1;
  pets.optional = NO;
  return @[person, pet];
}

static void undoAfterMerge(void) {
  NSArray<NSEntityDescription *> *entities = peopleAndPets();
  entities.firstObject.uniquenessConstraints = @[@[@"name"]];
  NSPersistentContainer *c = openStore(modelWith(entities), newURL(), NULL);
  NSManagedObjectContext *ctx = c.viewContext, *other = [c newBackgroundContext];
  NSManagedObject *ann = add(ctx, @"Person", @"Ann"), *bob = add(ctx, @"Person", @"Bob");
  NSManagedObject *rex = add(ctx, @"Pet", @"Rex"), *max = add(ctx, @"Pet", @"Max"), *kit = add(ctx, @"Pet", @"Kit");
  [rex setValue:ann forKey:@"owner"];
  [max setValue:bob forKey:@"owner"];
  [kit setValue:bob forKey:@"owner"];
  EXPECT([ctx save:NULL]);
  ctx.undoManager = [NSUndoManager new];
  [rex setValue:bob forKey:@"owner"];

  // Rex's previous owner and one member of Bob's previous pets disappear.
  __block NSNotification *note;
  id token = [NSNotificationCenter.defaultCenter addObserverForName:NSManagedObjectContextDidSaveNotification object:other queue:nil
                                                         usingBlock:^(NSNotification *n) { note = n; }];
  NSArray *ids = @[ann.objectID, max.objectID];
  [other performBlockAndWait:^{
    for (NSManagedObjectID *oid in ids) [other deleteObject:[other objectWithID:oid]];
    EXPECT([other save:NULL]);
  }];
  [NSNotificationCenter.defaultCenter removeObserver:token];
  [ctx mergeChangesFromContextDidSaveNotification:note];
  EXPECT(!ann.managedObjectContext && !max.managedObjectContext);
  [ctx undo];
  EXPECT(![rex valueForKey:@"owner"] && [[bob valueForKey:@"pets"] isEqual:[NSSet setWithObject:kit]]);
  [ctx redo];
  EXPECT([rex valueForKey:@"owner"] == bob && [[bob valueForKey:@"pets"] containsObject:rex]);
  [rex setValue:nil forKey:@"owner"];
  EXPECT([ctx save:NULL]);

  // Dropping a duplicate must not register undo on the inverse. Reverting
  // a conflicting name must not offer to restore that name, either.
  ctx.mergePolicy = NSMergeByPropertyStoreTrumpMergePolicy;
  NSManagedObject *twin = add(ctx, @"Person", @"Bob");
  [rex setValue:twin forKey:@"owner"];
  [ctx.undoManager removeAllActions];
  EXPECT([ctx save:NULL] && !twin.managedObjectContext && ![rex valueForKey:@"owner"]);
  EXPECT(!ctx.undoManager.canUndo && ctx.undoManager.undoRegistrationEnabled);
  NSManagedObject *cid = add(ctx, @"Person", @"Cid");
  EXPECT([ctx save:NULL]);
  [cid setValue:@"Bob" forKey:@"name"];
  [ctx.undoManager removeAllActions];
  EXPECT([ctx save:NULL] && [[cid valueForKey:@"name"] isEqual:@"Cid"]);
  EXPECT(!ctx.undoManager.canUndo && ctx.undoManager.undoRegistrationEnabled);
}

// A store for each configuration, as an app has that keeps some objects apart.
static void configurations(void) {
  NSManagedObjectModel *(^model)(void) = ^{
    NSArray *entities = peopleAndPets();
    NSEntityDescription *person = entities[0], *pet = entities[1];
    NSEntityDescription *score = entityNamed(@"Score", @[column(@"name", NSStringAttributeType, @"?")]);
    NSEntityDescription *note = entityNamed(@"Note", @[column(@"name", NSStringAttributeType, @"?")]);
    NSManagedObjectModel *m = modelWith(@[person, pet, score, note]);
    [m setEntities:@[person, pet, note] forConfiguration:@"Cloud"];
    [m setEntities:@[score, note] forConfiguration:@"Local"];
    return m;
  };
  NSURL *cloud = newURL(), *local = newURL();
  NSPersistentContainer *(^both)(NSManagedObjectModel *) = ^(NSManagedObjectModel *m) {
    NSPersistentContainer *c = [NSPersistentContainer persistentContainerWithName:@"Stores" managedObjectModel:m];
    NSPersistentStoreDescription *a = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:cloud];
    NSPersistentStoreDescription *b = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:local];
    a.configuration = @"Cloud";
    b.configuration = @"Local";
    c.persistentStoreDescriptions = @[a, b];
    __block int loaded = 0;
    [c loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *d, NSError *e) { if (!e) loaded++; else NSLog(@"%@", e); }];
    EXPECT(loaded == 2);
    return c;
  };
  NSPersistentContainer *c = both(model());
  NSPersistentStoreCoordinator *psc = c.persistentStoreCoordinator;
  NSPersistentStore *first = [psc persistentStoreForURL:cloud], *second = [psc persistentStoreForURL:local];
  EXPECT([first.configurationName isEqual:@"Cloud"] && [second.configurationName isEqual:@"Local"] && psc.persistentStores.count == 2);
  NSDictionary *hashes = first.metadata[NSStoreModelVersionHashesKey];
  EXPECT(hashes.count == 3 && !hashes[@"Score"] && [hashes[@"Person"] isEqual:c.managedObjectModel.entityVersionHashesByName[@"Person"]]);
  EXPECT([c.managedObjectModel isConfiguration:@"Cloud" compatibleWithStoreMetadata:first.metadata]);
  EXPECT(![c.managedObjectModel isConfiguration:@"Local" compatibleWithStoreMetadata:first.metadata]);
  NSManagedObjectContext *ctx = c.viewContext;
  // Without pets, though they are not optional: the least count is zero.
  NSManagedObject *ann = add(ctx, @"Person", @"Ann"), *score = add(ctx, @"Score", @"high");
  NSManagedObject *here = add(ctx, @"Note", @"here"), *there = add(ctx, @"Note", @"there");
  [ctx assignObject:there toPersistentStore:second];
  NSError *error;
  BOOL saved = [ctx save:&error];
  if (!saved) NSLog(@"%@", error);
  EXPECT(saved);
  EXPECT(ann.objectID.persistentStore == first && score.objectID.persistentStore == second);
  EXPECT(here.objectID.persistentStore == first && there.objectID.persistentStore == second);
  EXPECT([[psc managedObjectIDForURIRepresentation:score.objectID.URIRepresentation] isEqual:score.objectID]);
  @try { [ctx assignObject:score toPersistentStore:first]; EXPECT(!"an entity in the wrong store"); } @catch (NSException *e) {}
  NSManagedObject *rex = add(ctx, @"Pet", @"Rex");
  ctx.undoManager = [NSUndoManager new];
  [rex setValue:ann forKey:@"owner"];
  [ctx undo];
  EXPECT(![rex valueForKey:@"owner"] && ![[ann valueForKey:@"pets"] containsObject:rex]);
  [ctx redo];
  EXPECT([rex valueForKey:@"owner"] == ann && [[ann valueForKey:@"pets"] containsObject:rex]);
  [ctx undo];
  EXPECT(!ctx.undoManager.canUndo && ![rex valueForKey:@"owner"]);
  [ctx redo];
  ctx.undoManager = nil;
  [score setValue:@"higher" forKey:@"name"];
  [ctx deleteObject:here];
  EXPECT([ctx save:NULL] && count(ctx, @"Note") == 1 && count(ctx, @"Score") == 1);
  NSFetchRequest *notes = [NSFetchRequest fetchRequestWithEntityName:@"Note"];
  notes.affectedStores = @[first];
  EXPECT([ctx countForFetchRequest:notes error:NULL] == 0);
  notes.affectedStores = @[second];
  EXPECT([ctx countForFetchRequest:notes error:NULL] == 1);
  NSBatchInsertRequest *insert = [[NSBatchInsertRequest alloc] initWithEntityName:@"Score" objects:@[@{@"name":@"low"}, @{@"name":@"lower"}]];
  EXPECT([ctx executeRequest:insert error:NULL] && count(ctx, @"Score") == 3);
  EXPECT(![psc addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:local options:nil error:&error] && error);

  c = both(model());
  ctx = c.viewContext;
  NSManagedObject *again = [ctx executeFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Person"] error:NULL].firstObject;
  EXPECT([[[again valueForKey:@"pets"] valueForKey:@"name"] isEqual:[NSSet setWithObject:@"Rex"]] && count(ctx, @"Score") == 3);
  psc = c.persistentStoreCoordinator;
  EXPECT([psc removePersistentStore:[psc persistentStoreForURL:local] error:NULL] && psc.persistentStores.count == 1);
  EXPECT(count([c newBackgroundContext], @"Score") == 0 && count([c newBackgroundContext], @"Person") == 1);
}

int stores(void) {
  undoEdits();
  undoAfterMerge();
  versionHashes();
  configurations();
  constraints();
  inheritance();
  validation();
  transformed();
  grouping();
  migrations();
  files();
  parallelSaves();
  mergeUnderEdits();
  twoCoordinators();
  manyInserts();
  failingBatch();
  snapshots();
  nestedQueues();
  return failures;
}
