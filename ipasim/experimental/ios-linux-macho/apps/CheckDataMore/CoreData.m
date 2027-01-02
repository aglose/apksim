// Core Data: stores copied into another model, policies of the app's own, and what a context does with its conflicts and deletions.
#import "Check.h"
#import <CoreData/CoreData.h>

static NSAttributeDescription *attribute(NSString *name, NSAttributeType type, id value) {
  NSAttributeDescription *a = [NSAttributeDescription new];
  a.name = name;
  a.attributeType = type;
  a.defaultValue = value;
  return a;
}
static NSRelationshipDescription *relationship(NSString *name, NSEntityDescription *to, BOOL many, NSDeleteRule rule) {
  NSRelationshipDescription *r = [NSRelationshipDescription new];
  r.name = name;
  r.destinationEntity = to;
  r.maxCount = many ? 0 : 1;
  r.deleteRule = rule;
  return r;
}
static NSManagedObjectModel *modelOf(NSArray *entities) {
  NSManagedObjectModel *m = [NSManagedObjectModel new];
  m.entities = entities;
  return m;
}
// Version 1: a person has a home town in words, and pets.
static NSManagedObjectModel *version1(void) {
  NSEntityDescription *person = [NSEntityDescription new], *pet = [NSEntityDescription new];
  person.name = @"Person";
  pet.name = @"Pet";
  NSRelationshipDescription *pets = relationship(@"pets", pet, YES, NSCascadeDeleteRule), *owner = relationship(@"owner", person, NO, NSNullifyDeleteRule);
  pets.inverseRelationship = owner;
  owner.inverseRelationship = pets;
  person.properties = @[ attribute(@"name", NSStringAttributeType, nil), attribute(@"cents", NSInteger64AttributeType, @0),
                         attribute(@"town", NSStringAttributeType, nil), pets ];
  pet.properties = @[ attribute(@"name", NSStringAttributeType, nil), owner ];
  return modelOf(@[ person, pet ]);
}
// Version 2: money is a fraction, and towns are objects of their own, one for each name.
static NSManagedObjectModel *version2(void) {
  NSEntityDescription *person = [NSEntityDescription new], *pet = [NSEntityDescription new], *town = [NSEntityDescription new];
  person.name = @"Person";
  pet.name = @"Animal";
  town.name = @"Town";
  NSRelationshipDescription *pets = relationship(@"animals", pet, YES, NSCascadeDeleteRule), *owner = relationship(@"owner", person, NO, NSNullifyDeleteRule);
  NSRelationshipDescription *home = relationship(@"home", town, NO, NSNullifyDeleteRule), *people = relationship(@"people", person, YES, NSNullifyDeleteRule);
  pets.inverseRelationship = owner;
  owner.inverseRelationship = pets;
  home.inverseRelationship = people;
  people.inverseRelationship = home;
  person.properties = @[ attribute(@"name", NSStringAttributeType, nil), attribute(@"euros", NSDoubleAttributeType, @0), pets, home ];
  pet.properties = @[ attribute(@"name", NSStringAttributeType, nil), attribute(@"kind", NSStringAttributeType, @"cat"), owner ];
  town.properties = @[ attribute(@"name", NSStringAttributeType, nil), people ];
  return modelOf(@[ person, pet, town ]);
}
static NSURL *fresh(void) {
  return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".sqlite"]]];
}
static NSPersistentStoreCoordinator *stores(NSManagedObjectModel *model, NSURL *url) {
  NSPersistentStoreCoordinator *c = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
  NSError *error = nil;
  if (![c addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:url options:@{NSPersistentHistoryTrackingKey : @YES} error:&error])
    NSLog(@"no store: %@", error);
  return c;
}
static NSManagedObjectContext *contextOf(NSPersistentStoreCoordinator *c) {
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
  context.persistentStoreCoordinator = c;
  return context;
}
static NSManagedObject *add(NSManagedObjectContext *c, NSString *entity, NSDictionary *values) {
  NSManagedObject *o = [NSEntityDescription insertNewObjectForEntityForName:entity inManagedObjectContext:c];
  [o setValuesForKeysWithDictionary:values];
  return o;
}
static NSArray *all(NSManagedObjectContext *c, NSString *entity) {
  NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:entity];
  r.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES] ];
  return [c executeFetchRequest:r error:NULL];
}

// Makes a town once for each name, in the order that a policy of an app has the stages.
@interface TownPolicy : NSEntityMigrationPolicy
@end
static NSMutableArray *stages;
@implementation TownPolicy
- (BOOL)beginEntityMapping:(NSEntityMapping *)m manager:(NSMigrationManager *)manager error:(NSError **)error {
  [stages addObject:@"begin"];
  manager.userInfo = @{@"towns" : [NSMutableDictionary dictionary]};
  return [super beginEntityMapping:m manager:manager error:error];
}
- (BOOL)createDestinationInstancesForSourceInstance:(NSManagedObject *)source entityMapping:(NSEntityMapping *)m manager:(NSMigrationManager *)manager error:(NSError **)error {
  if (![super createDestinationInstancesForSourceInstance:source entityMapping:m manager:manager error:error]) return NO;
  NSString *name = [source valueForKey:@"town"];
  NSMutableDictionary *towns = manager.userInfo[@"towns"];
  if (name && !towns[name]) towns[name] = add(manager.destinationContext, @"Town", @{@"name" : name});
  return YES;
}
- (BOOL)endInstanceCreationForEntityMapping:(NSEntityMapping *)m manager:(NSMigrationManager *)manager error:(NSError **)error {
  [stages addObject:@"made"];
  return YES;
}
- (BOOL)createRelationshipsForDestinationInstance:(NSManagedObject *)o entityMapping:(NSEntityMapping *)m manager:(NSMigrationManager *)manager error:(NSError **)error {
  if (![super createRelationshipsForDestinationInstance:o entityMapping:m manager:manager error:error]) return NO;
  NSManagedObject *source = [manager sourceInstancesForEntityMappingNamed:m.name destinationInstances:@[ o ]].firstObject;
  NSString *name = [source valueForKey:@"town"];
  if (name) [o setValue:manager.userInfo[@"towns"][name] forKey:@"home"];
  return YES;
}
- (BOOL)performCustomValidationForEntityMapping:(NSEntityMapping *)m manager:(NSMigrationManager *)manager error:(NSError **)error {
  [stages addObject:@"check"];
  if (getenv("DATA_REFUSE")) {
    if (error) *error = [NSError errorWithDomain:@"check" code:7 userInfo:nil];
    return NO;
  }
  return YES;
}
- (BOOL)endEntityMapping:(NSEntityMapping *)m manager:(NSMigrationManager *)manager error:(NSError **)error {
  [stages addObject:@"end"];
  return YES;
}
- (NSString *)greeting:(NSString *)name { return [@"Dr " stringByAppendingString:name]; }
@end
static NSPropertyMapping *from(NSString *name, NSString *expression) {
  NSPropertyMapping *p = [NSPropertyMapping new];
  p.name = name;
  if (expression) p.valueExpression = [NSExpression expressionWithFormat:expression];
  return p;
}
static NSMappingModel *mapping(void) {
  NSEntityMapping *person = [NSEntityMapping new], *pet = [NSEntityMapping new];
  person.sourceEntityName = person.destinationEntityName = @"Person";
  person.mappingType = NSCustomEntityMappingType;
  person.entityMigrationPolicyClassName = @"TownPolicy";
  person.attributeMappings = @[ from(@"name", @"FUNCTION($entityPolicy, 'greeting:', $source.name)"), from(@"euros", @"$source.cents / 100.0") ];
  person.relationshipMappings =
      @[ from(@"animals", @"FUNCTION($manager, 'destinationInstancesForEntityMappingNamed:sourceInstances:', 'PetToAnimal', $source.pets)") ];
  pet.sourceEntityName = @"Pet";
  pet.destinationEntityName = @"Animal";
  pet.mappingType = NSTransformEntityMappingType;
  pet.sourceExpression = [NSExpression expressionWithFormat:@"FETCH(%@, $manager.sourceContext, NO)", ({
    NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Pet"];
    r.predicate = [NSPredicate predicateWithFormat:@"name != 'ghost'"];
    r;
  })];
  pet.attributeMappings = @[ from(@"name", @"$source.name"), from(@"kind", nil) ];
  pet.relationshipMappings = @[];
  NSMappingModel *model = [NSMappingModel new];
  model.entityMappings = @[ person, pet ];
  return model;
}
static BOOL migrate(NSMigrationManager *m, NSURL *source, NSMappingModel *mapping, NSURL *target, NSError **error) {
  return [m migrateStoreFromURL:source type:NSSQLiteStoreType options:nil withMappingModel:mapping toDestinationURL:target
                destinationType:NSSQLiteStoreType destinationOptions:nil error:error];
}
static void migrations(void) {
  NSURL *old = fresh();
  @autoreleasepool {
    NSManagedObjectContext *c = contextOf(stores(version1(), old));
    NSManagedObject *ada = add(c, @"Person", @{@"name" : @"Ada", @"cents" : @1250, @"town" : @"Bern"});
    add(c, @"Person", @{@"name" : @"Bo", @"cents" : @5, @"town" : @"Bern"});
    add(c, @"Person", @{@"name" : @"Cy"});
    add(c, @"Pet", @{@"name" : @"Rex", @"owner" : ada});
    add(c, @"Pet", @{@"name" : @"Tom", @"owner" : ada});
    add(c, @"Pet", @{@"name" : @"ghost", @"owner" : ada});
    CHECK([c save:NULL]);
  }
  stages = [NSMutableArray array];
  NSURL *target = fresh();
  NSError *error = nil;
  NSMigrationManager *manager = [[NSMigrationManager alloc] initWithSourceModel:version1() destinationModel:version2()];
  NSMappingModel *map = mapping();
  SAME(map.entityMappings[1].name, @"PetToAnimal");
  CHECK(migrate(manager, old, map, target, &error));
  SAME(error, nil);
  SAME([stages componentsJoinedByString:@" "], @"begin made check end");
  NEAR(manager.migrationProgress, 1, 0);
  NSManagedObjectContext *c = contextOf(stores(manager.destinationModel, target));
  NSArray *people = all(c, @"Person"), *towns = all(c, @"Town");
  SAME([people valueForKey:@"name"], (@[ @"Dr Ada", @"Dr Bo", @"Dr Cy" ]));
  SAME([people valueForKey:@"euros"], (@[ @12.5, @0.05, @0 ]));
  INT(towns.count, 1);
  INT([[towns.firstObject valueForKey:@"people"] count], 2);
  SAME([people[2] valueForKey:@"home"], nil);
  SAME([[[people[0] valueForKey:@"animals"] valueForKey:@"name"] allObjects].count == 2 ? @"two" : @"other", @"two");
  SAME([all(c, @"Animal").firstObject valueForKey:@"kind"], @"cat");
  SAME([[all(c, @"Animal").firstObject valueForKey:@"owner"] valueForKey:@"name"], @"Dr Ada");

  // A policy's refusal, a class that is none, mappings of other models: an error and no file.
  setenv("DATA_REFUSE", "1", 1);
  target = fresh();
  CHECK(!migrate(manager, old, map, target, &error));
  INT(error.code, 7);
  unsetenv("DATA_REFUSE");
  CHECK(![NSFileManager.defaultManager fileExistsAtPath:target.path]);
  map.entityMappings[1].entityMigrationPolicyClassName = @"NoSuchPolicy";
  CHECK(!migrate(manager, old, map, target, &error));
  map.entityMappings[1].entityMigrationPolicyClassName = nil;
  map.entityMappings[1].destinationEntityName = @"Nothing";
  CHECK(!migrate(manager, old, map, target, &error));
  SAME(thrown(^{ [manager destinationInstancesForEntityMappingNamed:@"No" sourceInstances:nil]; }), NSInvalidArgumentException);

  // Inferred: a new name, a new attribute, an entity that goes; and changed by the app after that.
  NSManagedObjectModel *next = version1();
  NSEntityDescription *person = next.entities[0];
  NSAttributeDescription *title = attribute(@"title", NSStringAttributeType, nil);
  title.renamingIdentifier = @"name";
  person.properties = @[ title, attribute(@"cents", NSInteger64AttributeType, @0), attribute(@"rank", NSInteger16AttributeType, @3) ];
  next.entities = @[ person ];
  NSMappingModel *inferred = [NSMappingModel inferredMappingModelForSourceModel:version1() destinationModel:next error:&error];
  INT(inferred.entityMappings.count, 2);
  INT(inferred.entityMappingsByName[@"PersonToPerson"].mappingType, NSTransformEntityMappingType);
  INT(inferred.entityMappings[1].mappingType, NSRemoveEntityMappingType);
  for (NSPropertyMapping *p in inferred.entityMappings[0].attributeMappings)
    if ([p.name isEqual:@"cents"]) p.valueExpression = [NSExpression expressionWithFormat:@"$source.cents + 1"];
  target = fresh();
  manager = [[NSMigrationManager alloc] initWithSourceModel:version1() destinationModel:next];
  CHECK(migrate(manager, old, inferred, target, &error));
  c = contextOf(stores(next, target));
  NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Person"];
  r.predicate = [NSPredicate predicateWithFormat:@"title == 'Ada' AND cents == 1251 AND rank == 3"];
  INT([c countForFetchRequest:r error:NULL], 1);
  // The same model both ways keeps relationships.
  inferred = [NSMappingModel inferredMappingModelForSourceModel:version1() destinationModel:version1() error:NULL];
  INT(inferred.entityMappings[0].mappingType, NSCopyEntityMappingType);
  target = fresh();
  manager = [[NSMigrationManager alloc] initWithSourceModel:version1() destinationModel:version1()];
  CHECK(migrate(manager, old, inferred, target, NULL));
  c = contextOf(stores(manager.destinationModel, target));
  INT([[all(c, @"Person").firstObject valueForKey:@"pets"] count], 3);
  CHECK(![NSMappingModel inferredMappingModelForSourceModel:version1() destinationModel:({
          NSManagedObjectModel *m = version1();
          [m.entities[0].attributesByName[@"cents"] setAttributeType:NSStringAttributeType];
          m;
        }) error:&error]);
  SAME([NSMappingModel mappingModelFromBundles:nil forSourceModel:version1() destinationModel:next], nil);
}

@interface Summing : NSMergePolicy
@end
@implementation Summing
- (BOOL)resolveOptimisticLockingVersionConflicts:(NSArray<NSMergeConflict *> *)list error:(NSError **)error {
  NSMutableArray *sums = [NSMutableArray array];
  for (NSMergeConflict *c in list)
    [sums addObject:@([[c.sourceObject valueForKey:@"cents"] intValue] + [(c.persistedSnapshot ?: c.cachedSnapshot)[@"cents"] intValue] -
                      [c.objectSnapshot[@"cents"] intValue])];
  if (![super resolveOptimisticLockingVersionConflicts:list error:error]) return NO;
  for (NSUInteger i = 0; i < list.count; i++) [list[i].sourceObject setValue:sums[i] forKey:@"cents"];
  return YES;
}
@end

static void contexts(void) {
  NSPersistentStoreCoordinator *c = stores(version1(), fresh());
  NSManagedObjectContext *a = contextOf(c), *b = contextOf(c);
  NSManagedObject *ada = add(a, @"Person", @{@"name" : @"Ada", @"cents" : @100}), *bo = add(a, @"Person", @{@"name" : @"Bo"});
  add(a, @"Pet", @{@"name" : @"Rex", @"owner" : ada});
  CHECK([a save:NULL]);
  // Both add to the same number.
  NSManagedObject *other = [b existingObjectWithID:ada.objectID error:NULL];
  [other setValue:@130 forKey:@"cents"];
  [other setValue:@"Ada B" forKey:@"name"];
  CHECK([b save:NULL]);
  [ada setValue:@105 forKey:@"cents"];
  a.mergePolicy = [[Summing alloc] initWithMergeType:NSMergeByPropertyObjectTrumpMergePolicyType];
  NSError *error = nil;
  CHECK([a save:&error]);
  INT([[ada valueForKey:@"cents"] intValue], 135);
  SAME([ada valueForKey:@"name"], @"Ada B");
  a.mergePolicy = NSErrorMergePolicy;
  // An object that is only watched.
  [bo valueForKey:@"name"];
  [a detectConflictsForObject:bo];
  other = [b existingObjectWithID:bo.objectID error:NULL];
  [other setValue:@"Bob" forKey:@"name"];
  CHECK([b save:NULL]);
  [ada setValue:@1 forKey:@"cents"];
  CHECK(![a save:&error]);
  INT(error.code, NSManagedObjectMergeError);
  [a refreshObject:bo mergeChanges:YES];
  CHECK([a save:&error]);
  // Delete rules at the save.
  a.propagatesDeletesAtEndOfEvent = NO;
  NSManagedObject *rex = all(a, @"Pet").firstObject;
  [a deleteObject:ada];
  [a processPendingChanges];
  CHECK(ada.deleted && !rex.deleted);
  CHECK([a save:NULL]);
  INT(all(a, @"Pet").count, 0);
  a.propagatesDeletesAtEndOfEvent = YES;
  // Faults without anything in the store.
  NSManagedObject *cy = add(a, @"Person", @{@"name" : @"Cy"}), *di = add(a, @"Person", @{@"name" : @"Di"});
  CHECK([a save:NULL]);
  NSManagedObject *one = [b objectWithID:cy.objectID], *two = [b objectWithID:di.objectID];
  CHECK(one.fault && two.fault);
  [a deleteObject:cy];
  [a deleteObject:di];
  CHECK([a save:NULL]);
  SAME([one valueForKey:@"name"], nil);
  CHECK(one.deleted && [b save:&error]);
  b.shouldDeleteInaccessibleFaults = NO;
  SAME(thrown(^{ [two valueForKey:@"name"]; }), NSObjectInaccessibleException);
  // One that was looked at before it was saved is deleted for this context alone.
  b.shouldDeleteInaccessibleFaults = YES;
  b.mergePolicy = NSOverwriteMergePolicy;
  NSManagedObject *ed = add(a, @"Person", @{@"name" : @"Ed"});
  CHECK([a obtainPermanentIDsForObjects:@[ ed ] error:NULL]);
  NSManagedObject *early = [b objectWithID:ed.objectID];
  SAME([early valueForKey:@"name"], nil);
  CHECK(early.deleted && [b.deletedObjects containsObject:early]);
  CHECK([a save:NULL] && [b save:&error]);
  CHECK(!b.hasChanges && !early.managedObjectContext);
  [a reset];
  CHECK([[all(a, @"Person") valueForKey:@"name"] containsObject:@"Ed"]);
  CHECK([[all(b, @"Person") valueForKey:@"name"] containsObject:@"Ed"]);
}

static void batches(void) {
  NSManagedObjectModel *model = version1();
  NSFetchedPropertyDescription *rich = [NSFetchedPropertyDescription new];
  rich.name = @"richer";
  rich.fetchRequest = [NSFetchRequest fetchRequestWithEntityName:@"Person"];
  rich.fetchRequest.predicate = [NSPredicate predicateWithFormat:@"cents > $FETCH_SOURCE.cents"];
  NSCompositeAttributeDescription *address = [NSCompositeAttributeDescription new];
  address.name = @"address";
  address.elements = @[ attribute(@"street", NSStringAttributeType, nil), attribute(@"key", NSUUIDAttributeType, nil) ];
  NSEntityDescription *person = model.entities[0];
  NSFetchedPropertyDescription *everyone = [NSFetchedPropertyDescription new];
  everyone.name = @"everyone";
  everyone.fetchRequest = [NSFetchRequest fetchRequestWithEntityName:@"Person"];
  person.properties = [person.properties arrayByAddingObjectsFromArray:@[ rich, address, everyone ]];
  NSData *hash = person.versionHash;
  address.elements = @[ attribute(@"street", NSStringAttributeType, nil), attribute(@"key", NSStringAttributeType, nil) ];
  CHECK(![person.versionHash isEqual:hash]);
  address.elements = @[ attribute(@"street", NSStringAttributeType, nil), attribute(@"key", NSUUIDAttributeType, nil) ];
  SAME(person.versionHash, hash);
  [model setEntities:model.entities forConfiguration:@"One"];
  [model setEntities:model.entities forConfiguration:@"Two"];
  NSPersistentStoreCoordinator *c = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
  NSDictionary *tracked = @{NSPersistentHistoryTrackingKey : @YES};
  NSPersistentStore *first = [c addPersistentStoreWithType:NSSQLiteStoreType configuration:@"One" URL:fresh() options:tracked error:NULL];
  NSPersistentStore *second = [c addPersistentStoreWithType:NSSQLiteStoreType configuration:@"Two" URL:fresh() options:tracked error:NULL];
  NSManagedObjectContext *a = contextOf(c);
  NSUUID *key = NSUUID.UUID;
  NSManagedObject *ada = add(a, @"Person", @{@"name" : @"Ada", @"cents" : @7, @"address" : @{@"street" : @"Mill Lane", @"key" : key}});
  CHECK([a save:NULL]);
  NSPersistentHistoryToken *token = [c currentPersistentHistoryTokenFromStores:nil];
  NSManagedObject *bo = add(a, @"Person", @{@"name" : @"Bo", @"cents" : @10});
  [a assignObject:bo toPersistentStore:second];
  CHECK([a save:NULL]);
  CHECK(ada.objectID.persistentStore == first && bo.objectID.persistentStore == second);
  // A composite attribute, by its parts too.
  NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:@"Person"];
  r.predicate = [NSPredicate predicateWithFormat:@"address.street BEGINSWITH 'Mill'"];
  [a reset];
  ada = [a executeFetchRequest:r error:NULL].firstObject;
  SAME([ada valueForKeyPath:@"address.key"], key);
  // A fetched property keeps its answer until the object is refreshed.
  SAME([[ada valueForKey:@"richer"] valueForKey:@"name"], @[ @"Bo" ]);
  add(a, @"Person", @{@"name" : @"Cy", @"cents" : @20});
  INT([[ada valueForKey:@"richer"] count], 1);
  [a refreshObject:ada mergeChanges:YES];
  INT([[ada valueForKey:@"richer"] count], 2);
  [a rollback];
  __weak NSManagedObject *left;
  @autoreleasepool {
    NSManagedObjectContext *brief = contextOf(c);
    NSManagedObject *one = all(brief, @"Person").firstObject;
    CHECK([[one valueForKey:@"everyone"] containsObject:one]);
    left = one;
  }
  CHECK(!left);
  // Values worked out for each row, in both stores.
  NSBatchUpdateRequest *update = [NSBatchUpdateRequest batchUpdateRequestWithEntityName:@"Person"];
  update.propertiesToUpdate = @{@"cents" : [NSExpression expressionWithFormat:@"cents * 3 + 1"], @"town" : [NSExpression expressionForKeyPath:@"name"]};
  update.resultType = NSUpdatedObjectsCountResultType;
  NSError *error = nil;
  INT([[(NSBatchUpdateResult *)[a executeRequest:update error:&error] result] intValue], 2);
  [a reset];
  NSArray *people = all(a, @"Person");
  SAME([people valueForKey:@"cents"], (@[ @22, @31 ]));
  SAME([people valueForKey:@"town"], (@[ @"Ada", @"Bo" ]));
  update.propertiesToUpdate = @{@"cents" : [NSExpression expressionWithFormat:@"nothing + 1"]};
  CHECK(![a executeRequest:update error:&error]);
  // The history of both, in order, and the rest after a token.
  NSArray<NSPersistentHistoryTransaction *> *log = [(NSPersistentHistoryResult *)[a executeRequest:[NSPersistentHistoryChangeRequest fetchHistoryAfterToken:nil] error:NULL] result];
  SAME([log valueForKey:@"storeID"], (@[ first.identifier, second.identifier, first.identifier, second.identifier ]));
  NSPersistentHistoryToken *late = log.lastObject.token;
  SAME(late, [c currentPersistentHistoryTokenFromStores:@[]]);
  NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:late requiringSecureCoding:YES error:NULL];
  SAME([NSKeyedUnarchiver unarchivedObjectOfClass:NSPersistentHistoryToken.class fromData:archive error:NULL], late);
  INT([[(NSPersistentHistoryResult *)[a executeRequest:[NSPersistentHistoryChangeRequest fetchHistoryAfterToken:late] error:NULL] result] count], 0);
  INT([[(NSPersistentHistoryResult *)[a executeRequest:[NSPersistentHistoryChangeRequest fetchHistoryAfterToken:token] error:NULL] result] count], 3);  // the second store was empty then
  NSFetchRequest *changes = NSPersistentHistoryChange.fetchRequest;
  changes.predicate = [NSPredicate predicateWithFormat:@"changeType == %d", NSPersistentHistoryChangeTypeInsert];
  NSPersistentHistoryChangeRequest *inserted = [NSPersistentHistoryChangeRequest fetchHistoryWithFetchRequest:changes];
  inserted.resultType = NSPersistentHistoryResultTypeCount;
  INT([[(NSPersistentHistoryResult *)[a executeRequest:inserted error:NULL] result] intValue], 2);
  inserted.resultType = NSPersistentHistoryResultTypeTransactionsAndChanges;
  log = [(NSPersistentHistoryResult *)[a executeRequest:inserted error:NULL] result];
  CHECK(log.count == 2 && log[0].changes.count == 1);
  CHECK([a executeRequest:[NSPersistentHistoryChangeRequest deleteHistoryBeforeToken:late] error:NULL]);
  INT([[(NSPersistentHistoryResult *)[a executeRequest:[NSPersistentHistoryChangeRequest fetchHistoryAfterToken:nil] error:NULL] result] count], 2);
  NSBatchDeleteRequest *remove = [[NSBatchDeleteRequest alloc] initWithFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Person"]];
  remove.resultType = NSBatchDeleteResultTypeCount;
  INT([[(NSBatchDeleteResult *)[a executeRequest:remove error:NULL] result] intValue], 2);
}
void check_coredata(void) {
  migrations();
  contexts();
  batches();
}
