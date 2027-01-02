// Two stores that an app writes itself: an atomic one that keeps its objects in a property list, and an incremental one in front of a
// "server", which is a dictionary here and counts what it is asked.
#import <CoreData/CoreData.h>
#import "more.h"

static NSAttributeDescription *column(NSString *name, NSAttributeType type) {
  NSAttributeDescription *a = [NSAttributeDescription new];
  a.name = name, a.attributeType = type, a.optional = YES;
  return a;
}
// Authors with books. In version 1 a book has a language, in 2 it must have a number of copies, too, which is 3 by itself, and in 3 a place.
static NSManagedObjectModel *newModel(int version) {
  NSEntityDescription *author = [NSEntityDescription new], *book = [NSEntityDescription new];
  author.name = @"Author", book.name = @"Book";
  NSRelationshipDescription *books = [NSRelationshipDescription new], *by = [NSRelationshipDescription new];
  books.name = @"books", books.destinationEntity = book, books.minCount = books.maxCount = 0, books.optional = YES, books.deleteRule = NSCascadeDeleteRule;
  by.name = @"author", by.destinationEntity = author, by.minCount = 0, by.maxCount = 1, by.optional = YES, by.deleteRule = NSNullifyDeleteRule;
  books.inverseRelationship = by, by.inverseRelationship = books;
  author.properties = @[column(@"name", NSStringAttributeType), column(@"born", NSDateAttributeType), books];
  NSAttributeDescription *copies = column(@"copies", NSInteger64AttributeType), *place = column(@"place", NSStringAttributeType);
  copies.optional = place.optional = NO, copies.defaultValue = @3;
  NSMutableArray *all = [@[column(@"title", NSStringAttributeType), column(@"pages", NSInteger64AttributeType), by] mutableCopy];
  [all addObjectsFromArray:[@[column(@"language", NSStringAttributeType), copies, place] subarrayWithRange:NSMakeRange(0, (NSUInteger)version)]];
  book.properties = all;
  NSManagedObjectModel *model = [NSManagedObjectModel new];
  model.entities = @[author, book];
  return model;
}
static NSManagedObjectModel *library(void) { return newModel(0); }
static NSURL *newURL(void) { return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]]; }
static NSManagedObject *add(NSManagedObjectContext *c, NSString *entity, NSDictionary *values) {
  NSManagedObject *o = [NSEntityDescription insertNewObjectForEntityForName:entity inManagedObjectContext:c];
  [o setValuesForKeysWithDictionary:values];
  return o;
}
static NSArray *fetch(NSManagedObjectContext *c, NSString *entity, NSString *format, NSString *sort) {
  NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:entity];
  if (format) r.predicate = [NSPredicate predicateWithFormat:format];
  if (sort) r.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:sort ascending:YES]];
  NSError *e = nil;
  NSArray *all = [c executeFetchRequest:r error:&e];
  if (!all) NSLog(@"fetch: %@", e);
  return all;
}

// ---- Atomic: {id: "...", rows: [{entity, ref, values, books or author}]} ----
static BOOL refuses;
@interface ListStore : NSAtomicStore
@end
@implementation ListStore {
  NSUInteger _next;
}
- (NSString *)type { return @"ListStore"; }
+ (NSDictionary *)metadataForPersistentStoreWithURL:(NSURL *)url error:(NSError **)error { return [NSDictionary dictionaryWithContentsOfURL:url][@"metadata"]; }
- (BOOL)loadMetadata:(NSError **)error {
  NSDictionary *file = [NSDictionary dictionaryWithContentsOfURL:self.URL];
  if (file) self.metadata = file[@"metadata"];
  return YES;
}
- (BOOL)load:(NSError **)error {
  NSDictionary *file = [NSDictionary dictionaryWithContentsOfURL:self.URL];
  NSDictionary *entities = self.persistentStoreCoordinator.managedObjectModel.entitiesByName;
  NSMutableDictionary *nodes = [NSMutableDictionary dictionary];
  for (NSDictionary *row in file[@"rows"]) {
    NSManagedObjectID *oid = [self objectIDForEntity:entities[row[@"entity"]] referenceObject:row[@"ref"]];
    NSAtomicStoreCacheNode *n = [[NSAtomicStoreCacheNode alloc] initWithObjectID:oid];
    for (NSString *key in row[@"values"]) [n setValue:row[@"values"][key] forKey:key];
    nodes[row[@"ref"]] = n;
    _next = MAX(_next, [row[@"ref"] unsignedIntegerValue]);
  }
  [self addCacheNodes:[NSSet setWithArray:nodes.allValues]];
  for (NSDictionary *row in file[@"rows"]) {  // the nodes know each other, after they were added
    if (!row[@"author"]) continue;
    NSAtomicStoreCacheNode *book = nodes[row[@"ref"]], *author = nodes[row[@"author"]];
    [book setValue:author forKey:@"author"];
    [author setValue:[[NSSet setWithSet:[author valueForKey:@"books"] ?: [NSSet set]] setByAddingObject:book] forKey:@"books"];
  }
  return YES;
}
- (id)newReferenceObjectForManagedObject:(NSManagedObject *)o {
  CHECK(o.objectID.temporaryID, "a new object has a temporary ID when its reference is asked for");
  return @(++_next);
}
- (NSAtomicStoreCacheNode *)newCacheNodeForManagedObject:(NSManagedObject *)o {
  CHECK(!o.objectID.temporaryID, "a new object has its permanent ID when its node is made");
  NSAtomicStoreCacheNode *n = [[NSAtomicStoreCacheNode alloc] initWithObjectID:o.objectID];
  [self updateCacheNode:n fromManagedObject:o];
  return n;
}
- (void)updateCacheNode:(NSAtomicStoreCacheNode *)n fromManagedObject:(NSManagedObject *)o {
  for (NSString *key in o.entity.attributesByName) [n setValue:[o valueForKey:key] forKey:key];
  for (NSString *key in o.entity.relationshipsByName) {
    id value = [o valueForKey:key];
    if (![value isKindOfClass:NSSet.class]) { [n setValue:value ? [self cacheNodeForObjectID:[value objectID]] : nil forKey:key]; continue; }
    NSMutableSet *all = [NSMutableSet set];
    for (NSManagedObject *one in value) if ([self cacheNodeForObjectID:one.objectID]) [all addObject:[self cacheNodeForObjectID:one.objectID]];
    [n setValue:all forKey:key];
  }
}
- (BOOL)save:(NSError **)error {
  if (refuses) {
    *error = [NSError errorWithDomain:@"ListStore" code:7 userInfo:nil];
    return NO;
  }
  NSMutableArray *rows = [NSMutableArray array];
  for (NSAtomicStoreCacheNode *n in self.cacheNodes) {
    NSMutableDictionary *values = [NSMutableDictionary dictionary], *row;
    for (NSString *key in n.objectID.entity.attributesByName) values[key] = [n valueForKey:key];
    row = [@{@"entity":n.objectID.entity.name, @"ref":[self referenceObjectForObjectID:n.objectID], @"values":values} mutableCopy];
    if (n.objectID.entity.relationshipsByName[@"author"] && [n valueForKey:@"author"]) row[@"author"] = [self referenceObjectForObjectID:[[n valueForKey:@"author"] objectID]];
    [rows addObject:row];
  }
  return [@{@"metadata":self.metadata, @"rows":rows} writeToURL:self.URL error:error];
}
@end

static NSManagedObjectContext *openedWith(NSDictionary *options, NSString *type, NSURL *url, NSManagedObjectModel *model, NSError **error) {
  NSPersistentStoreCoordinator *p = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
  if (![p addPersistentStoreWithType:type configuration:nil URL:url options:options error:error]) return nil;
  NSManagedObjectContext *c = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
  c.persistentStoreCoordinator = p;
  return c;
}
static NSManagedObjectContext *opened(NSString *type, NSURL *url, NSManagedObjectModel *model, NSError **error) { return openedWith(nil, type, url, model, error); }
static NSDictionary *migrates(void) { return @{NSMigratePersistentStoresAutomaticallyOption:@YES, NSInferMappingModelAutomaticallyOption:@YES}; }
@interface OwnPolicy : NSMergePolicy
@end
@implementation OwnPolicy
- (BOOL)resolveOptimisticLockingVersionConflicts:(NSArray<NSMergeConflict *> *)list error:(NSError **)error { return [super resolveOptimisticLockingVersionConflicts:list error:error]; }
@end
static NSManagedObjectContext *beside(NSManagedObjectContext *c, BOOL below) {  // another context of the same store, or a child
  NSManagedObjectContext *other = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
  if (below) other.parentContext = c; else other.persistentStoreCoordinator = c.persistentStoreCoordinator;
  return other;
}
// Two contexts change one book. What the policy makes of it has to arrive in the store, which reads the objects: `stored` says what is there.
static void merges(NSManagedObjectContext *c, id (^stored)(NSManagedObjectID *, NSString *)) {
  NSError *e = nil;
  NSManagedObjectContext *other = beside(c, NO);
  NSManagedObject *book = add(c, @"Book", @{@"title":@"Mine", @"pages":@1});
  CHECK([c save:&e], "a book to change: %@", e);
  NSManagedObject *theirs = [other objectWithID:book.objectID];
  [theirs setValue:@"Theirs" forKey:@"title"], [book setValue:@111 forKey:@"pages"];
  c.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
  CHECK([other save:&e] && [c save:&e], "both save: %@", e);
  CHECK([stored(book.objectID, @"title") isEqual:@"Theirs"] && [stored(book.objectID, @"pages") isEqual:@111], "the store has the change of each: %@, %@", stored(book.objectID, @"title"), stored(book.objectID, @"pages"));
  CHECK([[book valueForKey:@"title"] isEqual:@"Theirs"] && [[book valueForKey:@"pages"] isEqual:@111], "and so has the object: %@", [book valueForKey:@"title"]);
  [other refreshAllObjects];
  [theirs setValue:@"Theirs again" forKey:@"title"], [book setValue:@"Mine again" forKey:@"title"], [book setValue:@222 forKey:@"pages"];
  c.mergePolicy = NSMergeByPropertyStoreTrumpMergePolicy;
  CHECK([other save:&e] && [c save:&e], "both save: %@", e);
  CHECK([stored(book.objectID, @"title") isEqual:@"Theirs again"] && [stored(book.objectID, @"pages") isEqual:@222], "the store's value stays: %@, %@", stored(book.objectID, @"title"), stored(book.objectID, @"pages"));
  CHECK([[book valueForKey:@"title"] isEqual:@"Theirs again"], "in the object, too: %@", [book valueForKey:@"title"]);
  // Deleted there and changed here: it goes into the store again, under its old reference.
  NSURL *name = book.objectID.URIRepresentation;
  for (NSMergePolicy *policy in @[NSMergeByPropertyObjectTrumpMergePolicy, [[OwnPolicy alloc] initWithMergeType:NSMergeByPropertyObjectTrumpMergePolicyType]]) {
    [other reset];
    [other deleteObject:[other objectWithID:book.objectID]], [book setValue:@([[book valueForKey:@"pages"] intValue] + 1) forKey:@"pages"];
    c.mergePolicy = policy;
    CHECK([other save:&e] && !stored(book.objectID, @"pages"), "it is gone: %@", e);
    CHECK([c save:&e] && [stored(book.objectID, @"pages") isEqual:[book valueForKey:@"pages"]] && [book.objectID.URIRepresentation isEqual:name], "and back: %@ %@", e, book.objectID.URIRepresentation);
    NSManagedObjectID *same = [c.persistentStoreCoordinator managedObjectIDForURIRepresentation:name];
    CHECK(same.hash == book.objectID.hash && [c objectWithID:same] == book, "its URI leads to the same object, with %@", policy.class);
  }
  [other reset];
  [c deleteObject:book];
  CHECK([c save:&e], "and gone for good: %@", e);
  c.mergePolicy = NSErrorMergePolicy;
}
// Objects that a child context made get their reference when the parent saves them.
static void handsUp(NSManagedObjectContext *c, id (^stored)(NSManagedObjectID *, NSString *)) {
  NSError *e = nil;
  NSManagedObjectContext *child = beside(c, YES);
  NSManagedObject *author = add(child, @"Author", @{@"name":@"Cleo"}), *book = add(child, @"Book", @{@"title":@"Of a child", @"author":author});
  CHECK([child save:&e], "a child saves: %@", e);
  NSManagedObject *mine = [c objectWithID:book.objectID];
  CHECK(mine.inserted && mine.objectID.temporaryID, "no store has it yet");
  NSUInteger hash = mine.objectID.hash;
  @try {
    CHECK([c save:&e], "the parent saves: %@", e);
    id store = c.persistentStoreCoordinator.persistentStores.firstObject, reference = [store referenceObjectForObjectID:mine.objectID];
    CHECK(reference && !mine.objectID.temporaryID && [stored(mine.objectID, @"title") isEqual:@"Of a child"], "the store named it: %@", reference);
    CHECK([[store referenceObjectForObjectID:book.objectID] isEqual:reference] && [book.objectID isEqual:mine.objectID] && book.objectID.hash == hash, "for the child as well");
    CHECK([[c.persistentStoreCoordinator managedObjectIDForURIRepresentation:mine.objectID.URIRepresentation] isEqual:book.objectID], "its URI: %@", mine.objectID.URIRepresentation);
    [c deleteObject:[c objectWithID:author.objectID]];
    CHECK([c save:&e] && !stored(book.objectID, @"title"), "and forgets it: %@", e);
  } @catch (NSException *x) { CHECK(NO, "%@", x); }
  [child reset];
}
static id inFile(NSManagedObjectContext *c, NSManagedObjectID *oid, NSString *key) {
  ListStore *store = (ListStore *)c.persistentStoreCoordinator.persistentStores.firstObject;
  for (NSDictionary *row in [NSDictionary dictionaryWithContentsOfURL:store.URL][@"rows"]) if ([row[@"ref"] isEqual:[store referenceObjectForObjectID:oid]]) return row[@"values"][key];
  return nil;
}
// The nodes of an author and of their books hold each other: nothing of them stays when the store goes.
static void nodesGo(NSURL *url) {
  NSError *e = nil;
  __weak NSAtomicStoreCacheNode *deleted;  // one by one: a second name in the same line would be a strong one
  __weak NSAtomicStoreCacheNode *removed;
  __weak NSAtomicStoreCacheNode *dropped;
  @autoreleasepool {
    NSManagedObjectContext *c = opened(@"ListStore", url, library(), &e);
    ListStore *store = (ListStore *)c.persistentStoreCoordinator.persistentStores.firstObject;
    @autoreleasepool {
      NSManagedObject *author = add(c, @"Author", @{@"name":@"Dora"}), *book = add(c, @"Book", @{@"title":@"Short", @"author":author});
      CHECK([c save:&e] && (deleted = [store cacheNodeForObjectID:book.objectID]), "a node: %@", e);
      [c deleteObject:author];
      CHECK([c save:&e] && ![store cacheNodeForObjectID:book.objectID], "deleted: %@", e);
    }
    CHECK(!deleted, "the nodes of deleted objects are released");
    @autoreleasepool { removed = [store.cacheNodes anyObject]; }
    CHECK(removed && [c.persistentStoreCoordinator removePersistentStore:store error:&e], "removed: %@", e);
  }
  CHECK(!removed, "and those of a store that was removed");
  @autoreleasepool { dropped = [((ListStore *)opened(@"ListStore", url, library(), &e).persistentStoreCoordinator.persistentStores.firstObject).cacheNodes anyObject]; }
  CHECK(!dropped, "and of one whose coordinator is gone");
}
static void atomic(void) {
  NSError *e = nil;
  NSURL *url = newURL();
  CHECK(!opened(@"ListStore", url, library(), &e) && e, "a type that nobody registered is refused");
  [NSPersistentStoreCoordinator registerStoreClass:ListStore.class forStoreType:@"ListStore"];
  CHECK(NSPersistentStoreCoordinator.registeredStoreTypes[@"ListStore"].nonretainedObjectValue == ListStore.class, "it is registered");
  e = nil;
  NSManagedObjectContext *c = opened(@"ListStore", url, library(), &e);
  CHECK(c && !e, "the store opens: %@", e);
  NSManagedObject *anna = add(c, @"Author", @{@"name":@"Anna", @"born":[NSDate dateWithTimeIntervalSinceReferenceDate:1000]});
  NSManagedObject *one = add(c, @"Book", @{@"title":@"One", @"pages":@100, @"author":anna}), *two = add(c, @"Book", @{@"title":@"Two", @"pages":@200, @"author":anna});
  NSSet *ids = [NSSet setWithObjects:one.objectID, two.objectID, nil];  // from before the save
  CHECK([c save:&e], "it saves: %@", e);
  CHECK([ids containsObject:one.objectID] && [ids containsObject:two.objectID], "an ID is found again after the save");
  NSURL *name = one.objectID.URIRepresentation;
  CHECK([name.scheme isEqual:@"x-coredata"] && !one.objectID.temporaryID, "%@", name);
  // Another coordinator reads the file.
  NSManagedObjectContext *d = opened(@"ListStore", url, library(), &e);
  NSManagedObject *again = fetch(d, @"Author", nil, nil).firstObject;
  CHECK([[again valueForKey:@"name"] isEqual:@"Anna"] && [[again valueForKey:@"born"] timeIntervalSinceReferenceDate] == 1000, "the author is read: %@", [again valueForKey:@"name"]);
  CHECK([[[again valueForKeyPath:@"books.title"] allObjects] count] == 2, "with both books: %@", [again valueForKeyPath:@"books.title"]);
  CHECK(fetch(d, @"Book", @"pages > 150 AND author.name == 'Anna'", nil).count == 1, "a predicate over a relationship");
  NSManagedObjectID *found = [d.persistentStoreCoordinator managedObjectIDForURIRepresentation:name];
  CHECK([[[d existingObjectWithID:found error:&e] valueForKey:@"title"] isEqual:@"One"], "the URI of an ID leads to the object: %@ %@", found, e);
  CHECK([[NSPersistentStoreCoordinator metadataForPersistentStoreOfType:@"ListStore" URL:url options:nil error:NULL][NSStoreTypeKey] isEqual:@"ListStore"], "its metadata");
  // A save that the store refuses changes nothing there.
  refuses = YES;
  [one setValue:@"Changed" forKey:@"title"];
  [c deleteObject:two];
  CHECK(![c save:&e] && e.code == 7, "the store's error arrives: %@", e);
  ListStore *store = (ListStore *)c.persistentStoreCoordinator.persistentStores.firstObject;
  NSManagedObjectID *second = two.objectID;
  id reference = [store referenceObjectForObjectID:second];
  NSManagedObjectID *same = [store objectIDForEntity:second.entity referenceObject:reference];
  CHECK([same isEqual:second] && same.hash == second.hash && [ids containsObject:same], "the store's own ID of it");
  CHECK(store.cacheNodes.count == 3 && [[[store cacheNodeForObjectID:one.objectID] valueForKey:@"title"] isEqual:@"One"], "a save that fails leaves the nodes");
  refuses = NO;
  CHECK([c save:&e] && store.cacheNodes.count == 2, "the same save works later: %@, %lu nodes", e, store.cacheNodes.count);
  @try {
    CHECK([ids containsObject:second] && [ids containsObject:same] && [second isEqual:same] && [[store referenceObjectForObjectID:second] isEqual:reference], "the ID of a deleted object still says which it was");
  } @catch (NSException *x) { CHECK(NO, "%@", x); }
  d = opened(@"ListStore", url, library(), &e);
  CHECK([[fetch(d, @"Book", nil, nil) valueForKey:@"title"] isEqual:@[@"Changed"]], "what is left");
  NSManagedObject *new = add(d, @"Book", @{@"title":@"Three"});
  CHECK([d save:&e] && new.objectID.URIRepresentation && ![new.objectID isEqual:[fetch(d, @"Book", @"title == 'Changed'", nil).firstObject objectID]], "a new one gets a new reference");
  merges(d, ^(NSManagedObjectID *oid, NSString *key) { return inFile(d, oid, key); });
  handsUp(d, ^(NSManagedObjectID *oid, NSString *key) { return inFile(d, oid, key); });
  nodesGo(url);
  // Asked to migrate, the store loads an older file when books only got more that they can do without, or that has a default.
  @autoreleasepool {
    NSURL *older = newURL();
    [NSFileManager.defaultManager copyItemAtURL:url toURL:older error:NULL];
    e = nil;
    CHECK(!openedWith(migrates(), @"ListStore", older, newModel(3), &e) && e.code == NSPersistentStoreIncompatibleVersionHashError, "books without a place, which they must have: %@", e);
    e = nil;
    NSManagedObjectContext *next = openedWith(migrates(), @"ListStore", older, newModel(2), &e);
    NSManagedObject *book = next ? fetch(next, @"Book", @"title == 'Changed'", nil).firstObject : nil;
    CHECK(book && [[book valueForKey:@"copies"] isEqual:@3] && ![book valueForKey:@"language"], "an older file: %@ %@", [book valueForKey:@"copies"], e);
    if (next) {
      add(next, @"Author", @{@"name":@"Later"});
      CHECK([next save:&e], "it is saved: %@", e);
      next = opened(@"ListStore", older, newModel(2), &e);
      CHECK(next && [[fetch(next, @"Book", @"title == 'Changed'", nil).firstObject valueForKey:@"copies"] isEqual:@3], "and is one of the new version then: %@", e);
    }
  }
  // A file of another version of the model is refused before it is read, and stays as it is.
  NSData *file = [NSData dataWithContentsOfURL:url];
  e = nil;
  CHECK(!opened(@"ListStore", url, newModel(1), &e) && e.code == NSPersistentStoreIncompatibleVersionHashError, "another version of the model: %@", e);
  CHECK([file isEqual:[NSData dataWithContentsOfURL:url]] && opened(@"ListStore", url, library(), &e), "the right one still opens it: %@", e);
  CHECK([library() isConfiguration:nil compatibleWithStoreMetadata:[NSPropertyListSerialization propertyListWithData:file options:0 format:NULL error:NULL][@"metadata"]], "what was saved names the model");
}

// ---- Incremental ----
@interface RemoteStore : NSIncrementalStore
@property (class) NSMutableDictionary<NSString *, NSMutableDictionary *> *server;  // reference: {entity, values, author}
@end
static int reads, fetches, saves;
static long uses;
static BOOL offline;
static NSString *next;  // the reference of the next new object, or nil for one that nobody else has
static NSDictionary *kept;  // the metadata, if they are from before
@implementation RemoteStore
static NSMutableDictionary *gServer;
+ (NSMutableDictionary *)server { return gServer; }
+ (void)setServer:(NSMutableDictionary *)s { gServer = s; }
- (NSString *)type { return @"RemoteStore"; }
- (BOOL)loadMetadata:(NSError **)error {
  self.metadata = kept ?: @{NSStoreTypeKey:@"RemoteStore", NSStoreUUIDKey:@"remote-1"};
  return YES;
}
- (NSManagedObjectID *)idOf:(NSString *)ref {
  return [self newObjectIDForEntity:self.persistentStoreCoordinator.managedObjectModel.entitiesByName[gServer[ref][@"entity"]] referenceObject:ref];
}
- (id)executeRequest:(NSPersistentStoreRequest *)request withContext:(NSManagedObjectContext *)context error:(NSError **)error {
  if (offline) {
    *error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil];
    return nil;
  }
  if (request.requestType == NSSaveRequestType) {
    saves++;
    NSSaveChangesRequest *save = (id)request;
    for (NSManagedObject *o in [save.insertedObjects setByAddingObjectsFromSet:save.updatedObjects]) {
      NSMutableDictionary *row = [@{@"entity":o.entity.name, @"values":[NSMutableDictionary dictionary]} mutableCopy];
      for (NSString *key in o.entity.attributesByName) row[@"values"][key] = [o valueForKey:key];
      if (o.entity.relationshipsByName[@"author"] && [o valueForKey:@"author"]) row[@"author"] = [self referenceObjectForObjectID:[[o valueForKey:@"author"] objectID]];
      gServer[[self referenceObjectForObjectID:o.objectID]] = row;
    }
    for (NSManagedObject *o in save.deletedObjects) [gServer removeObjectForKey:[self referenceObjectForObjectID:o.objectID]];
    return @[];
  }
  fetches++;
  NSFetchRequest *fetch = (id)request;
  NSMutableArray *found = [NSMutableArray array];
  for (NSString *ref in [gServer.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    if (![gServer[ref][@"entity"] isEqual:fetch.entity.name]) continue;
    if (!fetch.predicate || [fetch.predicate evaluateWithObject:gServer[ref][@"values"]]) [found addObject:ref];
  }
  if (fetch.sortDescriptors.count) {
    NSString *key = fetch.sortDescriptors.firstObject.key;
    [found sortUsingComparator:^(NSString *a, NSString *b) { return [gServer[a][@"values"][key] compare:gServer[b][@"values"][key]]; }];
  }
  if (fetch.fetchLimit && found.count > fetch.fetchLimit) [found removeObjectsInRange:NSMakeRange(fetch.fetchLimit, found.count - fetch.fetchLimit)];
  if (fetch.resultType == NSCountResultType) return @[@(found.count)];
  NSMutableArray *objects = [NSMutableArray array];
  for (NSString *ref in found) [objects addObject:fetch.resultType == NSManagedObjectIDResultType ? [self idOf:ref] : [context objectWithID:[self idOf:ref]]];
  return objects;
}
- (NSIncrementalStoreNode *)newValuesForObjectWithID:(NSManagedObjectID *)oid withContext:(NSManagedObjectContext *)context error:(NSError **)error {
  reads++;
  NSDictionary *row = gServer[[self referenceObjectForObjectID:oid]];
  if (!row) return nil;
  NSMutableDictionary *values = [row[@"values"] mutableCopy];
  if (oid.entity.relationshipsByName[@"author"]) values[@"author"] = row[@"author"] ? [self idOf:row[@"author"]] : NSNull.null;
  return [[NSIncrementalStoreNode alloc] initWithObjectID:oid withValues:values version:1];
}
- (id)newValueForRelationship:(NSRelationshipDescription *)r forObjectWithID:(NSManagedObjectID *)oid withContext:(NSManagedObjectContext *)context error:(NSError **)error {
  NSMutableArray *ids = [NSMutableArray array];
  for (NSString *ref in gServer) if ([gServer[ref][@"author"] isEqual:[self referenceObjectForObjectID:oid]]) [ids addObject:[self idOf:ref]];
  return ids;
}
- (NSArray *)obtainPermanentIDsForObjects:(NSArray<NSManagedObject *> *)objects error:(NSError **)error {
  NSMutableArray *ids = [NSMutableArray array];
  for (NSManagedObject *o in objects) [ids addObject:[self newObjectIDForEntity:o.entity referenceObject:next ?: [NSString stringWithFormat:@"new/%@ ü", NSUUID.UUID.UUIDString]]];
  return ids;
}
- (void)managedObjectContextDidRegisterObjectsWithIDs:(NSArray *)ids { uses += ids.count; }
- (void)managedObjectContextDidUnregisterObjectsWithIDs:(NSArray *)ids { uses -= ids.count; }
@end

static NSMutableDictionary *remote(NSString *entity, NSDictionary *values, NSString *author) {
  NSMutableDictionary *row = [@{@"entity":entity, @"values":[values mutableCopy]} mutableCopy];
  row[@"author"] = author;
  return row;
}
static void incremental(void) {
  RemoteStore.server = [NSMutableDictionary dictionary];
  RemoteStore.server[@"a1"] = remote(@"Author", @{@"name":@"Berta"}, nil);
  for (int i = 1; i <= 5; i++) RemoteStore.server[[NSString stringWithFormat:@"b%d", i]] = remote(@"Book", @{@"title":[NSString stringWithFormat:@"Book %d", 6 - i], @"pages":@(i * 10)}, i < 4 ? @"a1" : nil);
  [NSPersistentStoreCoordinator registerStoreClass:RemoteStore.class forStoreType:@"RemoteStore"];
  NSError *e = nil;
  NSManagedObjectModel *model = library();
  @autoreleasepool {
  NSManagedObjectContext *c = opened(@"RemoteStore", newURL(), model, &e);
  CHECK(c, "the incremental store opens: %@", e);
  NSArray *books = fetch(c, @"Book", nil, @"title");
  CHECK(books.count == 5 && fetches == 1 && reads == 0, "a fetch reads no values: %lu found, %d reads", books.count, reads);
  CHECK([[books.firstObject valueForKey:@"title"] isEqual:@"Book 1"] && reads == 1, "a value is read when it is needed: %@, %d reads", [books.firstObject valueForKey:@"title"], reads);
  [books.firstObject valueForKey:@"pages"];
  CHECK(reads == 1, "and once: %d reads", reads);
  CHECK(fetch(c, @"Book", @"pages >= 30", nil).count == 3, "the store has the predicate");
  NSManagedObject *berta = fetch(c, @"Author", nil, nil).firstObject;
  CHECK([[berta valueForKey:@"books"] count] == 3, "a relationship to many: %lu", [[berta valueForKey:@"books"] count]);
  CHECK([[[berta valueForKey:@"books"] anyObject] valueForKey:@"author"] == berta, "and back to one");
  NSFetchRequest *limited = [NSFetchRequest fetchRequestWithEntityName:@"Book"];
  limited.fetchLimit = 2, limited.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES]];
  CHECK([c executeFetchRequest:limited error:NULL].count == 2, "a limit");
  CHECK([c countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Book"] error:NULL] == 5, "a count");
  // Changes that are not saved are in the results.
  NSManagedObject *new = add(c, @"Book", @{@"title":@"Book 0", @"pages":@70, @"author":berta});
  [books[1] setValue:@"Book 9" forKey:@"title"];
  [c deleteObject:books[2]];
  NSArray *titles = [fetch(c, @"Book", nil, @"title") valueForKey:@"title"];
  CHECK([titles isEqual:(@[@"Book 0", @"Book 1", @"Book 4", @"Book 5", @"Book 9"])], "pending changes: %@", [titles componentsJoinedByString:@", "]);
  CHECK([[[c executeFetchRequest:limited error:NULL] valueForKey:@"title"] isEqual:(@[@"Book 0", @"Book 1"])], "with a limit");
  CHECK([c countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Book"] error:NULL] == 5, "and in a count");
  offline = YES;
  CHECK(![c save:&e] && e.code == NSURLErrorNotConnectedToInternet && c.hasChanges, "a save without the server fails: %@", e);
  CHECK(!fetch(c, @"Author", nil, nil), "and so does a fetch");
  offline = NO;
  CHECK([c save:&e] && saves == 1 && !c.hasChanges, "the save works later: %@", e);
  CHECK(RemoteStore.server.count == 6, "the server has them: %lu", RemoteStore.server.count);
  NSString *ref = [(NSIncrementalStore *)c.persistentStoreCoordinator.persistentStores.firstObject referenceObjectForObjectID:new.objectID];
  CHECK([ref hasPrefix:@"new/"] && [ref hasSuffix:@" ü"] && [RemoteStore.server[ref][@"author"] isEqual:@"a1"], "the reference of the new one: %@", ref);
  CHECK([c objectWithID:[c.persistentStoreCoordinator managedObjectIDForURIRepresentation:new.objectID.URIRepresentation]] == new, "its URI leads to it");
  NSUInteger was = [fetch(c, @"Book", @"title == 'Book 0'", nil) indexOfObjectIdenticalTo:new];
  CHECK(was == 0, "the store finds the same object that was inserted");
  // What changes at the server is there after a refresh.
  NSManagedObject *first = books.firstObject;
  RemoteStore.server[@"b5"][@"values"][@"title"] = @"Book 1b";
  CHECK([[first valueForKey:@"title"] isEqual:@"Book 1"], "an object keeps its values");
  [c refreshObject:first mergeChanges:NO];
  CHECK([[first valueForKey:@"title"] isEqual:@"Book 1b"], "until it is refreshed: %@", [first valueForKey:@"title"]);
  // Another one changed what this context changes too.
  [first setValue:@11 forKey:@"pages"];
  NSManagedObjectContext *other = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
  other.persistentStoreCoordinator = c.persistentStoreCoordinator;
  [[other objectWithID:first.objectID] setValue:@12 forKey:@"pages"];
  CHECK([other save:&e], "the other context saves: %@", e);
  CHECK(![c save:&e] && e.code == NSManagedObjectMergeError, "which is a conflict here: %@", e);
  c.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy;
  CHECK([c save:&e] && [RemoteStore.server[@"b5"][@"values"][@"pages"] intValue] == 11, "that a policy settles: %@", e);
  // A child context asks through its parent.
  NSManagedObjectContext *child = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
  child.parentContext = c;
  NSArray *seen = fetch(child, @"Book", @"pages == 11", nil);
  CHECK(seen.count == 1 && [seen.firstObject managedObjectContext] == child && [[seen.firstObject valueForKey:@"title"] isEqual:@"Book 1b"], "a child context: %lu", seen.count);
  [seen.firstObject setValue:@"Child" forKey:@"title"];
  CHECK([child save:&e] && [[first valueForKey:@"title"] isEqual:@"Child"] && [c save:&e] && [RemoteStore.server[@"b5"][@"values"][@"title"] isEqual:@"Child"], "saves through it: %@", e);
  id (^at)(NSManagedObjectID *, NSString *) = ^(NSManagedObjectID *oid, NSString *key) {
    return RemoteStore.server[[(NSIncrementalStore *)c.persistentStoreCoordinator.persistentStores.firstObject referenceObjectForObjectID:oid]][@"values"][key];
  };
  merges(c, at), handsUp(c, at);
  // A reference that is given once more belongs to the new object; the ID of the deleted one leads nowhere.
  next = @"b99";
  NSManagedObject *past = add(c, @"Book", @{@"title":@"Past"});
  CHECK([c save:&e], "a book: %@", e);
  NSManagedObjectID *old = past.objectID;
  [c deleteObject:past];
  CHECK([c save:&e], "deleted: %@", e);
  NSManagedObject *heir = add(c, @"Book", @{@"title":@"Heir"});
  CHECK([c save:&e] && [at(heir.objectID, @"title") isEqual:@"Heir"], "another with its reference: %@", e);
  next = nil, e = nil;
  NSManagedObject *wrong = [c existingObjectWithID:old error:&e];
  CHECK(!wrong && e && ![old isEqual:heir.objectID], "the old ID is not of the new one: %@", wrong ? [wrong valueForKey:@"title"] : e);
  CHECK([[(NSIncrementalStore *)c.persistentStoreCoordinator.persistentStores.firstObject referenceObjectForObjectID:old] isEqual:@"b99"], "it still says what it was");
  [c deleteObject:heir];
  CHECK([c save:&e], "%@", e);
  // An older version: what books can do without is no matter. The rows are not here, so nobody could give them a default for good.
  kept = [c.persistentStoreCoordinator.persistentStores.firstObject metadata];
  CHECK(!opened(@"RemoteStore", newURL(), newModel(1), &e), "another version: %@", e);
  CHECK(openedWith(migrates(), @"RemoteStore", newURL(), newModel(1), &e), "with a language: %@", e);
  CHECK(!openedWith(migrates(), @"RemoteStore", newURL(), newModel(2), &e), "with copies: %@", e);
  kept = nil;
  NSManagedObjectID *gone = [(NSIncrementalStore *)c.persistentStoreCoordinator.persistentStores.firstObject newObjectIDForEntity:model.entitiesByName[@"Book"] referenceObject:@"nowhere"];
  CHECK(![c existingObjectWithID:gone error:&e] && e, "an object that the store has not");
  CHECK(uses > 0, "the store knows what is in use: %ld", uses);
  [child reset], [other reset], [c reset];
  CHECK(uses == 0, "and that nothing is any more: %ld", uses);
  // With a second store beside it.
  CHECK([c.persistentStoreCoordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&e], "a store in memory");
  NSManagedObject *local = [NSEntityDescription insertNewObjectForEntityForName:@"Book" inManagedObjectContext:c];
  [local setValue:@"Book 2 here" forKey:@"title"];
  [c assignObject:local toPersistentStore:c.persistentStoreCoordinator.persistentStores[1]];
  NSUInteger there = RemoteStore.server.count;
  CHECK([c save:&e] && RemoteStore.server.count == there, "an object of the other store: %@", e);
  CHECK(fetch(c, @"Book", nil, @"title").count == 6, "one fetch over both: %lu", fetch(c, @"Book", nil, @"title").count);
  }
}

@interface StoresPage : Page
@end
@implementation StoresPage
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  uses = reads = fetches = saves = 0;
  atomic();
  incremental();
  [self label:@"stores checked" at:CGRectMake(40, 60, 200, 30)];
  NSLog(@"done Stores");
}
@end
