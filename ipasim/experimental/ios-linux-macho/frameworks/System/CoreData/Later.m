// Fetches that come later, migrations in stages, objects that Core Spotlight finds, and a container for iCloud without any.
#import "Managed_Private.h"
#import <CoreSpotlight/CoreSpotlight.h>
#import <objc/runtime.h>

NSString *const NSPersistentStoreStagedMigrationManagerOptionKey = @"NSPersistentStoreStagedMigrationManagerOptionKey",
         *const NSPersistentStoreDeferredLightweightMigrationOptionKey = @"NSPersistentStoreDeferredLightweightMigrationOptionKey",
         *const NSPersistentStoreModelVersionChecksumKey = @"NSPersistentStoreModelVersionChecksumKey",
         *const NSCoreDataCoreSpotlightExporter = @"NSCoreDataCoreSpotlightExporter",
         *const NSPersistentCloudKitContainerEventUserInfoKey = @"event";
NSNotificationName const NSCoreDataCoreSpotlightDelegateIndexDidUpdateNotification = @"NSCoreDataCoreSpotlightDelegateIndexDidUpdateNotification",
                         NSPersistentCloudKitContainerEventChangedNotification = @"NSPersistentCloudKitContainerEventChangedNotification";

// ---- Derived attributes ----
// The documentation has them reach the object with the save and a refresh: here they are in both with the save.
void ApxDerive(NSSet<NSManagedObject *> *objects) {
  for (NSManagedObject *o in objects)
    for (NSDerivedAttributeDescription *a in o.entity.attributesByName.allValues) {
      if (![a isKindOfClass:NSDerivedAttributeDescription.class] || !a.derivationExpression) continue;
      NSExpression *e = a.derivationExpression;
      id value;
      // "canonical:" is a word of these expressions alone: without case and accents.
      if (e.expressionType == NSFunctionExpressionType && [e.function isEqual:@"canonical:"])
        value = [[e.arguments.firstObject expressionValueWithObject:o context:nil]
            stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
      else value = [e expressionValueWithObject:o context:nil];
      id now = [o valueForKey:a.name];
      if (value != now && ![value isEqual:now]) [o setValue:value forKey:a.name];
    }
}

// ---- Fetches that come later ----
@implementation NSPersistentStoreAsynchronousResult {
 @package
  NSError *_operationError;
  BOOL _cancelled;
}
@synthesize operationError = _operationError;
- (instancetype)_apxInitIn:(NSManagedObjectContext *)context units:(NSInteger)units __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _managedObjectContext = context;
    _progress = [NSProgress progressWithTotalUnitCount:MAX(units, 1)];
    __weak NSPersistentStoreAsynchronousResult *me = self;
    _progress.cancellationHandler = ^{ [me cancel]; };
  }
  return self;
}
- (void)cancel { @synchronized (self) { _cancelled = YES; } }
@end
@implementation NSAsynchronousFetchRequest
- (instancetype)initWithFetchRequest:(NSFetchRequest *)request completionBlock:(void (^)(NSAsynchronousFetchResult *))block {
  if ((self = [super init])) _fetchRequest = request, _completionBlock = [block copy];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSAsynchronousFetchRequest *copy = [[NSAsynchronousFetchRequest alloc] initWithFetchRequest:_fetchRequest completionBlock:_completionBlock];
  copy.affectedStores = self.affectedStores;
  copy.estimatedResultCount = _estimatedResultCount;
  return copy;
}
@end
@interface NSAsynchronousFetchResult ()
@property (strong, readwrite) NSArray *finalResult;
@property (strong, readwrite) NSAsynchronousFetchRequest *fetchRequest;
@end
@implementation NSAsynchronousFetchResult
@end
// The result is handed out at once and is filled on the context's queue, where the block hears of it too.
NSPersistentStoreResult *ApxLater(NSManagedObjectContext *context, NSAsynchronousFetchRequest *request) {
  NSAsynchronousFetchResult *result = [[NSAsynchronousFetchResult alloc] _apxInitIn:context units:request.estimatedResultCount];
  result.fetchRequest = request;
  [context performBlock:^{
    NSError *error = nil;
    BOOL cancelled;
    @synchronized (result) { cancelled = result->_cancelled; }
    if (cancelled) ApxDataError(&error, NSUserCancelledError, @"The fetch was cancelled.");
    else {
      if (request.affectedStores && !request.fetchRequest.affectedStores) request.fetchRequest.affectedStores = request.affectedStores;
      result.finalResult = [context executeFetchRequest:request.fetchRequest error:&error];
    }
    if (!result.finalResult) result->_operationError = error;
    result.progress.completedUnitCount = result.progress.totalUnitCount;
    if (request.completionBlock) request.completionBlock(result);
  }];
  return result;
}
@implementation NSSaveChangesRequest
- (instancetype)initWithInsertedObjects:(NSSet *)inserted updatedObjects:(NSSet *)updated deletedObjects:(NSSet *)deleted lockedObjects:(NSSet *)locked {
  if ((self = [super init])) _insertedObjects = inserted, _updatedObjects = updated, _deletedObjects = deleted, _lockedObjects = locked;
  return self;
}
@end

// ---- Migration in stages ----
// The documentation says that VersionInfo.plist has the checksum, 16 bytes in Base64, but not where: it is taken from the entry that has the
// version's name.
static NSString *checksumIn(NSDictionary *d, NSString *version, int depth) {
  id v = d[version];
  if ([v isKindOfClass:NSString.class] && [[NSData alloc] initWithBase64EncodedString:v options:0].length == 16) return v;
  if (depth < 4)
    for (id one in d.allValues)
      if ([one isKindOfClass:NSDictionary.class] && (v = checksumIn(one, version, depth + 1))) return v;
  return nil;
}
NSString *ApxModelChecksum(NSURL *file) {
  NSURL *folder = file.URLByDeletingLastPathComponent;
  if (![folder.pathExtension isEqual:@"momd"]) return nil;
  NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[folder URLByAppendingPathComponent:@"VersionInfo.plist"]];
  return info ? checksumIn(info, file.lastPathComponent.stringByDeletingPathExtension, 0) : nil;
}
static NSArray<NSManagedObjectModel *> *versionsIn(NSBundle *bundle) {
  NSMutableArray *all = [NSMutableArray array];
  for (NSURL *folder in [bundle ?: NSBundle.mainBundle URLsForResourcesWithExtension:@"momd" subdirectory:nil])
    for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder.path error:NULL]) {
      if (![file.pathExtension isEqual:@"mom"]) continue;
      NSManagedObjectModel *m = [[NSManagedObjectModel alloc] initWithContentsOfURL:[folder URLByAppendingPathComponent:file]];
      if (m) [all addObject:m];
    }
  return all;
}
@implementation NSManagedObjectModelReference {
  NSManagedObjectModel * (^_find)(void);
}
@synthesize resolvedModel = _resolvedModel;
- (instancetype)_apxInitWith:(NSManagedObjectModel * (^)(void))find checksum:(NSString *)checksum __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _find = [find copy], _versionChecksum = [checksum copy];
  return self;
}
- (instancetype)initWithModel:(NSManagedObjectModel *)model versionChecksum:(NSString *)checksum {
  return [self _apxInitWith:^{ return model; } checksum:checksum];
}
- (instancetype)initWithFileURL:(NSURL *)url versionChecksum:(NSString *)checksum {
  return [self _apxInitWith:^{ return [[NSManagedObjectModel alloc] initWithContentsOfURL:url]; } checksum:checksum];
}
- (instancetype)initWithEntityVersionHashes:(NSDictionary *)hashes inBundle:(NSBundle *)bundle versionChecksum:(NSString *)checksum {
  return [self _apxInitWith:^NSManagedObjectModel * {
    NSArray *versions = versionsIn(bundle);
    for (NSManagedObjectModel *m in versions) if ([m.entityVersionHashesByName isEqual:hashes]) return m;
    for (NSManagedObjectModel *m in versions) if ([m.versionChecksum isEqual:checksum]) return m;
    return nil;
  } checksum:checksum];
}
- (instancetype)initWithName:(NSString *)name inBundle:(NSBundle *)bundle versionChecksum:(NSString *)checksum {
  return [self _apxInitWith:^NSManagedObjectModel * {
    NSBundle *b = bundle ?: NSBundle.mainBundle;
    NSURL *url = [b URLForResource:name withExtension:@"mom"];
    for (NSURL *folder in [b URLsForResourcesWithExtension:@"momd" subdirectory:nil]) {
      if (url) break;
      NSURL *inside = [folder URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"mom"]];
      if ([NSFileManager.defaultManager fileExistsAtPath:inside.path]) url = inside;
    }
    url = url ?: [b URLForResource:name withExtension:@"momd"];
    return url ? [[NSManagedObjectModel alloc] initWithContentsOfURL:url] : nil;
  } checksum:checksum];
}
- (NSManagedObjectModel *)resolvedModel {
  @synchronized (self) {
    if (!_resolvedModel) _resolvedModel = _find();
    if (!_resolvedModel) [NSException raise:NSInvalidArgumentException format:@"There is no model for the version %@.", _versionChecksum];
    return _resolvedModel;
  }
}
@end
@implementation NSMigrationStage
- (NSString *)label { return _label ?: NSStringFromClass(self.class); }
@end
@implementation NSLightweightMigrationStage
- (instancetype)initWithVersionChecksums:(NSArray *)checksums {
  if ((self = [super init])) _versionChecksums = [checksums copy];
  return self;
}
@end
@implementation NSCustomMigrationStage
- (instancetype)initWithCurrentModelReference:(NSManagedObjectModelReference *)current nextModelReference:(NSManagedObjectModelReference *)next {
  if ((self = [super init])) _currentModel = current, _nextModel = next;
  return self;
}
@end

@implementation NSStagedMigrationManager {
  NSPersistentContainer *_container;
}
@synthesize container = _container;
- (instancetype)initWithMigrationStages:(NSArray *)stages {
  if ((self = [super init])) _stages = [stages copy];
  return self;
}
// Opens the store with a model, which takes it there when it can be inferred, and has the handler run while it is open.
- (BOOL)_apxAt:(NSManagedObjectModel *)model description:(NSPersistentStoreDescription *)d
         stage:(NSCustomMigrationStage *)stage handler:(BOOL (^)(NSStagedMigrationManager *, NSCustomMigrationStage *, NSError **))handler error:(NSError **)error {
  NSPersistentContainer *c = [[NSPersistentContainer alloc] initWithName:d.URL.lastPathComponent.stringByDeletingPathExtension managedObjectModel:model];
  c.persistentStoreDescriptions = @[d];
  __block NSError *why = nil;
  [c loadPersistentStoresWithCompletionHandler:^(NSPersistentStoreDescription *one, NSError *e) { why = e; }];
  BOOL ok = !why;
  if (ok && handler) {
    _container = c;
    ok = handler(self, stage, &why);
    _container = nil;
    if (!ok && !why) ApxDataError(&why, NSMigrationError, [NSString stringWithFormat:@"The handler of the stage “%@” failed.", stage.label]);
  }
  for (NSPersistentStore *s in c.persistentStoreCoordinator.persistentStores.copy) [c.persistentStoreCoordinator removePersistentStore:s error:NULL];
  if (!ok && error) *error = why;
  return ok;
}
// UNDOCUMENTED: the first stage is the one that begins with the store's version; before a stage of the app's the store is brought to the
// version that this begins with, and after the last one adding the store does the rest.
- (BOOL)_apxRun:(NSManagedObjectModel *)model type:(NSString *)type configuration:(NSString *)configuration URL:(NSURL *)url
        options:(NSDictionary *)options error:(NSError **)error {
  NSDictionary *metadata = [NSPersistentStoreCoordinator metadataForPersistentStoreOfType:type URL:url options:nil error:NULL];
  if (!metadata || [model isConfiguration:configuration compatibleWithStoreMetadata:metadata]) return YES;
  NSUInteger first = NSNotFound;
  NSString *checksum = nil;
  for (NSManagedObjectModel *m in versionsIn(nil))
    if ([m isConfiguration:configuration compatibleWithStoreMetadata:metadata]) checksum = m.versionChecksum;
  for (NSUInteger i = 0; i < _stages.count && first == NSNotFound; i++) {
    NSCustomMigrationStage *s = _stages[i];
    if ([s isKindOfClass:NSLightweightMigrationStage.class]) {
      if (checksum && [[(NSLightweightMigrationStage *)s versionChecksums] containsObject:checksum]) first = i;
    } else if ([s.currentModel.resolvedModel isConfiguration:configuration compatibleWithStoreMetadata:metadata]) first = i;
    else if ([s.nextModel.resolvedModel isConfiguration:configuration compatibleWithStoreMetadata:metadata]) first = i + 1;
  }
  if (first == NSNotFound && [_stages.firstObject isKindOfClass:NSLightweightMigrationStage.class]) first = 0;
  if (first == NSNotFound) return ApxDataError(error, NSMigrationError, @"No stage of the migration begins with the version of the store.");
  NSPersistentStoreDescription *d = [NSPersistentStoreDescription persistentStoreDescriptionWithURL:url];
  d.type = type;
  d.configuration = configuration;
  for (NSString *key in options) if (![key isEqual:NSPersistentStoreStagedMigrationManagerOptionKey]) [d setOption:options[key] forKey:key];
  for (NSUInteger i = first; i < _stages.count; i++) {
    NSCustomMigrationStage *s = _stages[i];
    if (![s isKindOfClass:NSCustomMigrationStage.class]) continue;
    if (![self _apxAt:s.currentModel.resolvedModel description:d stage:s handler:s.willMigrateHandler error:error] ||
        ![self _apxAt:s.nextModel.resolvedModel description:d stage:s handler:s.didMigrateHandler error:error]) return NO;
  }
  return YES;
}
@end

// ---- Core Spotlight ----
@implementation NSCoreDataCoreSpotlightDelegate {
  NSPersistentStoreDescription *_description;
  __weak NSPersistentStoreCoordinator *_coordinator;
  CSSearchableIndex *_index;
  id _watch;
}
- (instancetype)initForStoreWithDescription:(NSPersistentStoreDescription *)d coordinator:(NSPersistentStoreCoordinator *)c {
  if ((self = [super init])) _description = d, _coordinator = c;
  return self;
}
- (instancetype)initForStoreWithDescription:(NSPersistentStoreDescription *)d model:(NSManagedObjectModel *)model {
  return [self initForStoreWithDescription:d coordinator:nil];  // UNDOCUMENTED: it finds its objects when it is told of a coordinator
}
- (void)dealloc { [self stopSpotlightIndexing]; }
- (NSString *)domainIdentifier { return _description.URL.lastPathComponent.stringByDeletingPathExtension ?: @"CoreData"; }
- (NSString *)indexName { return nil; }
- (CSSearchableIndex *)_apxIndex {
  if (!_index) _index = self.indexName ? [[CSSearchableIndex alloc] initWithName:self.indexName] : CSSearchableIndex.defaultSearchableIndex;
  return _index;
}
- (CSSearchableItemAttributeSet *)attributeSetForObject:(NSManagedObject *)o {
  CSSearchableItemAttributeSet *set = nil;
  NSString *name = [o.entity.coreSpotlightDisplayNameExpression expressionValueWithObject:o context:nil];
  NSMutableArray *texts = [NSMutableArray array];
  for (NSPropertyDescription *p in o.entity.properties) {
    id v = p.indexedBySpotlight ? [o valueForKeyPath:p.name] : nil;
    if ([v isKindOfClass:NSString.class]) [texts addObject:v];
  }
  if (!name && !texts.count) return nil;
  set = [[CSSearchableItemAttributeSet alloc] initWithItemContentType:@"public.item"];
  set.displayName = set.title = [name description];
  set.textContent = texts.count ? [texts componentsJoinedByString:@" "] : nil;
  return set;
}
- (void)_apxIndexed:(NSArray<NSManagedObject *> *)objects gone:(NSArray<NSManagedObjectID *> *)gone done:(void (^)(void))done {
  NSMutableArray *items = [NSMutableArray array];
  for (NSManagedObject *o in objects) {
    CSSearchableItemAttributeSet *set = [self attributeSetForObject:o];
    if (set) [items addObject:[[CSSearchableItem alloc] initWithUniqueIdentifier:o.objectID.URIRepresentation.absoluteString
                                                                 domainIdentifier:self.domainIdentifier attributeSet:set]];
  }
  NSMutableArray *names = [NSMutableArray array];
  for (NSManagedObjectID *one in gone) [names addObject:one.URIRepresentation.absoluteString];
  CSSearchableIndex *index = [self _apxIndex];
  void (^add)(NSError *) = ^(NSError *e) {
    [index indexSearchableItems:items completionHandler:^(NSError *error) {
      [NSNotificationCenter.defaultCenter postNotificationName:NSCoreDataCoreSpotlightDelegateIndexDidUpdateNotification object:self
                                                      userInfo:@{NSStoreUUIDKey:self->_coordinator.persistentStores.firstObject.identifier ?: @""}];
      if (done) done();
    }];
  };
  if (names.count) [index deleteSearchableItemsWithIdentifiers:names completionHandler:add];
  else add(nil);
}
- (void)_apxAll:(NSSet<NSString *> *)only done:(void (^)(void))done {
  NSPersistentStoreCoordinator *c = _coordinator;
  if (!c) { if (done) done(); return; }
  NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  context.persistentStoreCoordinator = c;
  [context performBlock:^{
    NSMutableArray *all = [NSMutableArray array];
    for (NSEntityDescription *e in c.managedObjectModel.entities) {
      if (e.superentity) continue;
      NSFetchRequest *r = [NSFetchRequest fetchRequestWithEntityName:e.name];
      for (NSManagedObject *o in [context executeFetchRequest:r error:NULL])
        if (!only || [only containsObject:o.objectID.URIRepresentation.absoluteString]) [all addObject:o];
    }
    [self _apxIndexed:all gone:@[] done:done];
  }];
}
- (void)startSpotlightIndexing {
  if (_indexingEnabled) return;
  _indexingEnabled = YES;
  __weak NSCoreDataCoreSpotlightDelegate *me = self;
  _watch = [NSNotificationCenter.defaultCenter addObserverForName:NSManagedObjectContextDidSaveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
    NSCoreDataCoreSpotlightDelegate *d = me;
    NSManagedObjectContext *context = n.object;
    if (!d || !d->_coordinator || context.persistentStoreCoordinator != d->_coordinator || context.parentContext) return;
    NSMutableArray *changed = [NSMutableArray arrayWithArray:[n.userInfo[NSInsertedObjectsKey] allObjects] ?: @[]];
    [changed addObjectsFromArray:[n.userInfo[NSUpdatedObjectsKey] allObjects] ?: @[]];
    [d _apxIndexed:changed gone:[[n.userInfo[NSDeletedObjectsKey] allObjects] valueForKey:@"objectID"] ?: @[] done:nil];
  }];
  [self _apxAll:nil done:nil];
}
- (void)stopSpotlightIndexing {
  if (_watch) [NSNotificationCenter.defaultCenter removeObserver:_watch];
  _watch = nil;
  _indexingEnabled = NO;
}
- (void)deleteSpotlightIndexWithCompletionHandler:(void (^)(NSError *))done {
  [[self _apxIndex] deleteSearchableItemsWithDomainIdentifiers:@[self.domainIdentifier] completionHandler:done];
}
- (void)searchableIndex:(CSSearchableIndex *)index reindexAllSearchableItemsWithAcknowledgementHandler:(void (^)(void))done { [self _apxAll:nil done:done]; }
- (void)searchableIndex:(CSSearchableIndex *)index reindexSearchableItemsWithIdentifiers:(NSArray *)identifiers acknowledgementHandler:(void (^)(void))done {
  [self _apxAll:[NSSet setWithArray:identifiers] done:done];
}
@end

// ---- iCloud ----
@implementation NSPersistentCloudKitContainerOptions
- (instancetype)initWithContainerIdentifier:(NSString *)identifier {
  if ((self = [super init])) _containerIdentifier = [identifier copy], _databaseScope = 2;  // the private one
  return self;
}
@end
@implementation NSPersistentStoreDescription (NSPersistentCloudKitContainerAdditions)
static const char kCloud;
- (NSPersistentCloudKitContainerOptions *)cloudKitContainerOptions { return objc_getAssociatedObject(self, &kCloud); }
- (void)setCloudKitContainerOptions:(NSPersistentCloudKitContainerOptions *)o { objc_setAssociatedObject(self, &kCloud, o, OBJC_ASSOCIATION_RETAIN); }
@end
@implementation NSPersistentCloudKitContainer
static BOOL noCloud(NSError **error) { return ApxDataError(error, NSCoreDataError, @"There is no iCloud account."); }
- (BOOL)initializeCloudKitSchemaWithOptions:(NSPersistentCloudKitContainerSchemaInitializationOptions)options error:(NSError **)error { return noCloud(error); }
- (id)recordForManagedObjectID:(NSManagedObjectID *)oid { return nil; }
- (NSDictionary *)recordsForManagedObjectIDs:(NSArray *)ids { return @{}; }
- (id)recordIDForManagedObjectID:(NSManagedObjectID *)oid { return nil; }
- (NSDictionary *)recordIDsForManagedObjectIDs:(NSArray *)ids { return @{}; }
- (BOOL)canUpdateRecordForManagedObjectWithID:(NSManagedObjectID *)oid { return YES; }  // as documented for what is in no share
- (BOOL)canDeleteRecordForManagedObjectWithID:(NSManagedObjectID *)oid { return YES; }
- (BOOL)canModifyManagedObjectsInStore:(NSPersistentStore *)store { return !store.readOnly; }
- (NSArray *)fetchSharesInPersistentStore:(NSPersistentStore *)store error:(NSError **)error { return @[]; }
- (NSDictionary *)fetchSharesMatchingObjectIDs:(NSArray *)ids error:(NSError **)error { return @{}; }
@end
@implementation NSPersistentCloudKitContainerEvent
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation NSPersistentCloudKitContainerEventResult {
 @package
  NSPersistentCloudKitContainerEventResultType _type;
}
- (NSPersistentCloudKitContainerEventResultType)resultType { return _type; }
- (id)result { return _type == NSPersistentCloudKitContainerEventResultTypeCountEvents ? @[@0] : @[]; }
@end
@implementation NSPersistentCloudKitContainerEventRequest
+ (instancetype)fetchEventsAfterDate:(NSDate *)date { return [self new]; }
+ (instancetype)fetchEventsAfterEvent:(NSPersistentCloudKitContainerEvent *)event { return [self new]; }
+ (instancetype)fetchEventsMatchingFetchRequest:(NSFetchRequest *)request { return [self new]; }
+ (NSFetchRequest *)fetchRequestForEvents { return [NSFetchRequest new]; }
@end
NSPersistentStoreResult *ApxCloudEvents(NSPersistentCloudKitContainerEventRequest *request) {
  NSPersistentCloudKitContainerEventResult *r = [NSPersistentCloudKitContainerEventResult new];
  r->_type = request.resultType;
  return r;
}
