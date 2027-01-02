#import "Managed_Private.h"
#import <sqlite3.h>

NSString *const NSSQLiteStoreType = @"SQLite", *const NSBinaryStoreType = @"Binary",
                *const NSInMemoryStoreType = @"InMemory";
NSString *const NSMigratePersistentStoresAutomaticallyOption = @"NSMigratePersistentStoresAutomaticallyOption",
         *const NSInferMappingModelAutomaticallyOption = @"NSInferMappingModelAutomaticallyOption";
NSNotificationName const NSManagedObjectContextDidSaveNotification = @"NSManagingContextDidSaveChangesNotification",
                         NSManagedObjectContextWillSaveNotification = @"NSManagedObjectContextWillSaveNotification",
                         NSManagedObjectContextObjectsDidChangeNotification =
                             @"NSObjectsChangedInManagingContextNotification",
                         NSPersistentStoreRemoteChangeNotification = @"NSPersistentStoreRemoteChangeNotification";
NSString *const NSPersistentStoreURLKey = @"storeURL", *const NSPersistentHistoryTokenKey = @"historyToken";
NSString *const NSStoreTypeKey = @"NSStoreType", *const NSStoreUUIDKey = @"NSStoreUUID",
                *const NSStoreModelVersionHashesKey = @"NSStoreModelVersionHashes",
                *const NSReadOnlyPersistentStoreOption = @"NSReadOnlyPersistentStoreOption",
                *const NSPersistentStoreFileProtectionKey = @"NSPersistentStoreFileProtectionKey",
                *const NSPersistentStoreTimeoutOption = @"NSPersistentStoreTimeoutOption",
                *const NSPersistentStoreForceDestroyOption = @"NSPersistentStoreForceDestroyOption",
                *const NSSQLiteAnalyzeOption = @"NSSQLiteAnalyzeOption",
                *const NSSQLiteManualVacuumOption = @"NSSQLiteManualVacuumOption";
NSString *const NSInsertedObjectsKey = @"inserted", *const NSUpdatedObjectsKey = @"updated",
                *const NSDeletedObjectsKey = @"deleted", *const NSRefreshedObjectsKey = @"refreshed";
NSString *const NSValidationObjectErrorKey = @"NSValidationErrorObject", *const NSValidationKeyErrorKey = @"NSValidationErrorKey",
                *const NSValidationPredicateErrorKey = @"NSValidationErrorPredicate", *const NSValidationValueErrorKey = @"NSValidationErrorValue",
                *const NSAffectedStoresErrorKey = @"NSAffectedStoresErrorKey", *const NSAffectedObjectsErrorKey = @"NSAffectedObjectsErrorKey",
                *const NSPersistentStoreSaveConflictsErrorKey = @"conflictList", *const NSDetailedErrorsKey = @"NSDetailedErrors";
NSString *const NSInsertedObjectIDsKey = @"inserted_objectIDs", *const NSUpdatedObjectIDsKey = @"updated_objectIDs",
         *const NSDeletedObjectIDsKey = @"deleted_objectIDs", *const NSPersistentHistoryTrackingKey = @"NSPersistentHistoryTrackingKey",
         *const NSPersistentStoreRemoteChangeNotificationPostOptionKey = @"NSPersistentStoreRemoteChangeNotificationPostOptionKey",
         *const NSSQLitePragmasOption = @"NSSQLitePragmasOption";
@implementation NSPersistentStoreDescription
- (instancetype)init { return [self initWithURL:nil]; }
+ (instancetype)persistentStoreDescriptionWithURL:(NSURL *)url { return [[self alloc] initWithURL:url]; }
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [super init])) {
    _options = @{};
    _URL = [url copy];
    _type = NSSQLiteStoreType;
    _shouldMigrateStoreAutomatically = _shouldInferMappingModelAutomatically = YES;
  }
  return self;
}
- (void)setOption:(NSObject *)option forKey:(NSString *)key {
  NSMutableDictionary *options = [_options mutableCopy];
  options[key] = option;
  _options = [options copy];
}
- (id)copyWithZone:(NSZone *)zone {
  NSPersistentStoreDescription *d = [[NSPersistentStoreDescription alloc] initWithURL:_URL];
  d.type = _type;
  d.configuration = _configuration;
  d->_options = _options;
  d.shouldAddStoreAsynchronously = _shouldAddStoreAsynchronously;
  d.shouldMigrateStoreAutomatically = _shouldMigrateStoreAutomatically;
  d.shouldInferMappingModelAutomatically = _shouldInferMappingModelAutomatically;
  return d;
}
@end
@implementation NSPersistentContainer
+ (instancetype)persistentContainerWithName:(NSString *)name { return [[self alloc] initWithName:name]; }
+ (instancetype)persistentContainerWithName:(NSString *)name managedObjectModel:(NSManagedObjectModel *)model {
  return [[self alloc] initWithName:name managedObjectModel:model];
}
+ (NSURL *)defaultDirectoryURL {
  NSString *path =
      NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
  return [NSURL fileURLWithPath:path isDirectory:YES];
}
- (instancetype)initWithName:(NSString *)name {
  NSURL *url = [NSBundle.mainBundle URLForResource:name withExtension:@"momd"] ?: [NSBundle.mainBundle URLForResource:name withExtension:@"mom"];
  return [self initWithName:name managedObjectModel:url ? [[NSManagedObjectModel alloc] initWithContentsOfURL:url]
                                                        : [NSManagedObjectModel new]];
}
- (instancetype)initWithName:(NSString *)name managedObjectModel:(NSManagedObjectModel *)model {
  if ((self = [super init])) {
    _name = [name copy];
    _managedObjectModel = model;
    _persistentStoreCoordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    _viewContext = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    _viewContext.persistentStoreCoordinator = _persistentStoreCoordinator;
    NSURL *url = [[self.class defaultDirectoryURL]
        URLByAppendingPathComponent:[name stringByAppendingString:@".sqlite"]];
    _persistentStoreDescriptions = @[ [NSPersistentStoreDescription persistentStoreDescriptionWithURL:url] ];
  }
  return self;
}
- (void)loadPersistentStoresWithCompletionHandler:(void (^)(NSPersistentStoreDescription *, NSError *))block {
  for (NSPersistentStoreDescription *d in self.persistentStoreDescriptions)
    [self.persistentStoreCoordinator addPersistentStoreWithDescription:d completionHandler:block];
}
- (NSManagedObjectContext *)newBackgroundContext {
  NSManagedObjectContext *c = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
  c.persistentStoreCoordinator = _persistentStoreCoordinator;
  return c;
}
- (void)performBackgroundTask:(void (^)(NSManagedObjectContext *))block {
  NSManagedObjectContext *c = [self newBackgroundContext];
  [c performBlock:^{ block(c); }];
}
@end

BOOL ApxDataError(NSError **error, NSInteger code, NSString *message) {
  if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:message}];
  return NO;
}

// Schema records describe the stored values only. A change of class or property
// order needs no migration. Never interpret a different SQLite format as ours.
static NSArray *attributeSchema(NSAttributeDescription *a) {  // of a composite one with its elements
  if (![a isKindOfClass:NSCompositeAttributeDescription.class]) return @[@(a.attributeType), @(a.optional)];
  NSMutableDictionary *elements = [NSMutableDictionary dictionary];
  for (NSAttributeDescription *one in [(NSCompositeAttributeDescription *)a elements]) if (one.name) elements[one.name] = attributeSchema(one);
  return @[@(a.attributeType), @(a.optional), elements];
}
NSDictionary *ApxEntitySchema(NSEntityDescription *e) {
  NSMutableDictionary *columns = [NSMutableDictionary dictionary];
  for (NSPropertyDescription *p in e.properties) {
    if (p.transient || !p.name) continue;
    if ([p isKindOfClass:NSAttributeDescription.class])
      columns[p.name] = attributeSchema((NSAttributeDescription *)p);
    else {
      NSRelationshipDescription *r = e.relationshipsByName[p.name];
      columns[p.name] = @[r.destinationEntity.name ?: @"", @(r.toMany), @(r.ordered), @(p.optional), @(r.minCount), @(r.maxCount)];
    }
  }
  return [columns copy];
}
// A store of a configuration has only the entities that are in it.
static NSDictionary *schema(NSManagedObjectModel *model, NSString *configuration) {
  NSMutableDictionary *entities = [NSMutableDictionary dictionary];
  for (NSEntityDescription *e in [model entitiesForConfiguration:configuration]) entities[e.name] = ApxEntitySchema(e);
  return [entities copy];
}

// Reject a damaged archive before interpreting its keys, or migrating and
// overwriting it. The SQLite header alone does not identify a valid snapshot.
static BOOL wellFormed(NSDictionary *rows, NSDictionary *schema) {
  for (NSString *name in schema) {
    if (![name isKindOfClass:NSString.class] || ![schema[name] isKindOfClass:NSDictionary.class]) return NO;
    for (NSString *key in schema[name]) {
      NSArray *field = schema[name][key];
      if (![field isKindOfClass:NSArray.class] || (field.count != 2 && field.count != 3 && field.count != 6) ||
          (field.count == 3 && ![field[2] isKindOfClass:NSDictionary.class])) return NO;
    }
  }
  for (NSString *key in rows) {
    NSDictionary *record = rows[key];
    if (![key isKindOfClass:NSString.class] || ![record isKindOfClass:NSDictionary.class] ||
        ![record[@"entity"] isKindOfClass:NSString.class] || ![record[@"values"] isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *columns = schema[record[@"entity"]];
    if (!columns) return NO;
    for (NSString *name in record[@"values"]) {
      NSArray *type = columns[name];
      if (!type) return NO;
      id value = record[@"values"][name];
      if (type.count == 6) {
        if (![type[1] isKindOfClass:NSNumber.class]) return NO;
        if ([type[1] boolValue]) {
          if (![value isKindOfClass:NSArray.class]) return NO;
          for (id uuid in value) if (![uuid isKindOfClass:NSString.class]) return NO;
        } else if (![value isKindOfClass:NSString.class]) return NO;
      } else {
        if (![type[0] isKindOfClass:NSNumber.class]) return NO;
        Class cls;
        switch ([type[0] unsignedIntegerValue]) {
          case NSStringAttributeType: case NSUUIDAttributeType: case NSURIAttributeType:
          case NSDecimalAttributeType: cls = NSString.class; break;
          case NSDateAttributeType: cls = NSDate.class; break;
          case NSCompositeAttributeType: cls = NSDictionary.class; break;
          case NSTransformableAttributeType:
          case NSBinaryDataAttributeType: cls = NSData.class; break;
          case NSInteger16AttributeType: case NSInteger32AttributeType: case NSInteger64AttributeType:
          case NSDoubleAttributeType: case NSFloatAttributeType: case NSBooleanAttributeType: cls = NSNumber.class; break;
          default: apx_gap("Core Data: unsupported stored attribute type"); return NO;
        }
        if (![value isKindOfClass:cls]) return NO;
      }
    }
  }
  return YES;
}

// The changes that need no mapping model: properties and entities that are new, gone or renamed, and other cardinalities.
static BOOL converts(NSArray *from, NSArray *to) {
  if (![from isKindOfClass:NSArray.class] || from.count != to.count || from.count < 2) return NO;
  if (from.count == 3)  // UNDOCUMENTED: a composite attribute may get more elements
    for (NSString *name in from[2]) if (!to[2][name] || !converts(from[2][name], to[2][name])) return NO;
  return [from[0] isEqual:to[0]] && (from.count != 6 || [to[1] boolValue] || ![from[1] boolValue]);  // to-many to to-one drops objects
}
NSString *ApxSourceEntity(NSEntityDescription *e, NSDictionary *old) {
  if (old[e.name]) return e.name;
  return e.renamingIdentifier && old[e.renamingIdentifier] ? e.renamingIdentifier : nil;
}
NSString *ApxSourceField(NSPropertyDescription *p, NSDictionary *columns) {
  if (columns[p.name]) return p.name;
  return p.renamingIdentifier && columns[p.renamingIdentifier] ? p.renamingIdentifier : nil;
}
static NSArray *renamedType(NSArray *type, NSManagedObjectModel *model, NSDictionary *old) {
  if (type.count != 6) return type;
  for (NSEntityDescription *e in model.entities)
    if ([e.name isEqual:type[0]]) {
      NSMutableArray *source = [type mutableCopy];
      source[0] = ApxSourceEntity(e, old) ?: type[0];
      return source;
    }
  return type;
}
BOOL ApxInfers(NSEntityDescription *e, NSString *field, NSString *from, NSDictionary *columns, NSManagedObjectModel *model, NSDictionary *old) {
  NSPropertyDescription *p = e.propertiesByName[field];
  return from ? converts(columns[from], renamedType(ApxEntitySchema(e)[field], model, old))
              : p.optional || e._apxDefaults[field] || e.relationshipsByName[field].toMany;
}
// Nil when the change needs a mapping model of its own.
static NSDictionary *migrate(NSDictionary *rows, NSDictionary *old, NSDictionary *current, NSManagedObjectModel *model) {
  NSMutableDictionary<NSString *, NSEntityDescription *> *targets = [NSMutableDictionary dictionary];
  for (NSEntityDescription *e in model.entities) if (ApxSourceEntity(e, old)) targets[ApxSourceEntity(e, old)] = e;
  NSMutableDictionary *result = [NSMutableDictionary dictionary];
  for (NSString *key in rows) {
    NSString *source = rows[key][@"entity"];
    NSEntityDescription *e = targets[source];
    if (!current[e.name]) continue;  // nor when the configuration has it no more
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSString *field in current[e.name]) {
      NSPropertyDescription *p = e.propertiesByName[field];
      NSString *name = ApxSourceField(p, old[source]);
      NSArray *type = name ? old[source][name] : nil;
      if (type && !converts(type, renamedType(current[e.name][field], model, old))) return nil;
      id v = type ? rows[key][@"values"][name] : nil;
      NSRelationshipDescription *r = e.relationshipsByName[field];
      if (r && v) {
        NSMutableArray *kept = [NSMutableArray array];
        for (NSString *uuid in [type[1] boolValue] ? v : @[v]) if (rows[uuid] && targets[rows[uuid][@"entity"]]) [kept addObject:uuid];
        v = r.toMany ? kept : kept.firstObject;
      }
      if (!v) v = e._apxDefaults[field];
      if (!v && !p.optional && !r.toMany) return nil;
      if (v) values[field] = v;
    }
    result[key] = @{@"entity":e.name, @"values":values};
  }
  return result;
}

static NSHashTable<NSPersistentStore *> *opened;  // under a lock on NSPersistentStore's class

@interface NSPersistentStore ()
@property (nonatomic, readwrite, weak) NSPersistentStoreCoordinator *persistentStoreCoordinator;
@end
@implementation NSPersistentStore {
  sqlite3 *_db;
  sqlite3_stmt *_version;
  int64_t _seen;  // SQLite's count of the changes that others made to the file
  NSDictionary *_rows, *_schema;
  NSString *_configuration;  // nil for the default one, of all entities
  sqlite3_int64 _revision;
  NSArray *_history;
  NSMutableDictionary *_extra;  // what the app put into the metadata
  BOOL _tracking, _announces, _lost;
  // Of an app's own store:
  int _number;
  NSMutableDictionary<NSString *, NSString *> *_keys, *_references;  // of the objects that were made here, both ways
}
- (instancetype)initWithPersistentStoreCoordinator:(NSPersistentStoreCoordinator *)root configurationName:(NSString *)name URL:(NSURL *)url options:(NSDictionary *)options {
  if (!(self = [super init])) return nil;
  static _Atomic int numbers;
  _number = ++numbers;
  _persistentStoreCoordinator = root, _URL = [url copy], _options = [options copy];
  _configuration = [name isEqual:@"PF_DEFAULT_CONFIGURATION_NAME"] ? nil : [name copy];
  _readOnly = [options[NSReadOnlyPersistentStoreOption] boolValue];
  _rows = @{}, _history = @[], _keys = [NSMutableDictionary dictionary], _references = [NSMutableDictionary dictionary];
  _identifier = NSUUID.UUID.UUIDString;
  _schema = schema(root.managedObjectModel, _configuration);
  return self;
}
// The kit's own stores, which _apxOpen: sets up.
- (instancetype)_apxInitPlain __attribute__((objc_method_family(init))) { return [super init]; }
- (void)setIdentifier:(NSString *)identifier { @synchronized (self) { _identifier = [identifier copy] ?: NSUUID.UUID.UUIDString; } }
- (BOOL)_apxOwn { return _keys != nil; }
- (BOOL)_apxAsks { return NO; }
- (NSString *)_apxKeyNow:(NSString *)key {
  if (!_keys || !key) return key;
  @synchronized (_keys) { return _keys[key] ?: key; }
}
- (NSString *)_apxReferenceOf:(NSString *)key {
  if (!_keys || !key) return nil;
  NSString *end = [NSString stringWithFormat:@"@%d", _number];
  @synchronized (_keys) { return _references[key] ?: [key hasSuffix:end] ? [key substringToIndex:key.length - end.length] : nil; }
}
// Letters and digits only, as it is a part of a path.
static NSString *referenceText(NSEntityDescription *entity, id reference) {
  if ([reference isKindOfClass:NSNumber.class]) {  // integers in their order
    NSString *n = [reference stringValue];
    BOOL whole = n.length < 20 && [n rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
    return [NSString stringWithFormat:@"%@.n%@%@", entity.name, whole ? [@"" stringByPaddingToLength:20 - n.length withString:@"0" startingAtIndex:0] : @"", n];
  }
  NSMutableString *all = [NSMutableString stringWithFormat:@"%@.s", entity.name];
  for (const unsigned char *c = (const unsigned char *)([reference UTF8String] ?: ""); *c; c++)
    if (isalnum(*c) || *c == '-') [all appendFormat:@"%c", *c]; else [all appendFormat:@"_%02x", *c];
  return all;
}
static id referenceIn(NSString *text) {
  NSUInteger dot = [text rangeOfString:@"."].location;
  if (dot == NSNotFound || dot + 1 >= text.length) return nil;
  NSString *value = [text substringFromIndex:dot + 2];
  if ([text characterAtIndex:dot + 1] == 'n')
    return [value rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@".e"]].location == NSNotFound ? @(value.longLongValue) : @(value.doubleValue);
  NSMutableData *bytes = [NSMutableData data];
  for (const char *c = value.UTF8String; *c; c++) {
    unsigned byte = (unsigned char)*c;
    if (*c == '_') { if (!isxdigit(c[1]) || !isxdigit(c[2]) || sscanf(c + 1, "%2x", &byte) != 1) return nil; c += 2; }
    [bytes appendBytes:&(unsigned char){(unsigned char)byte} length:1];
  }
  return [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
}
- (NSManagedObjectID *)_apxIDOf:(NSEntityDescription *)entity reference:(id)reference {
  if (![reference isKindOfClass:NSString.class] && ![reference isKindOfClass:NSNumber.class])
    [NSException raise:NSInvalidArgumentException format:@"The reference of an object has to be a string or a number."];
  return ApxObjectID([NSString stringWithFormat:@"%@@%d", referenceText(entity, reference), _number], entity, self);
}
- (id)_apxReferenceIn:(NSManagedObjectID *)oid {
  NSString *text = oid.persistentStore == self ? [self _apxReferenceOf:oid._apxKey] : nil;
  if (!text) [NSException raise:NSInvalidArgumentException format:@"The object ID %@ is not one of this store.", oid];
  return referenceIn(text);
}
- (BOOL)_apxName:(NSArray<NSManagedObject *> *)objects references:(NSArray *)references error:(NSError **)error {
  if (references.count != objects.count) return ApxDataError(error, NSCoreDataError, @"The store has not given every object an ID.");
  for (NSUInteger i = 0; i < objects.count; i++) {
    NSManagedObjectID *oid = objects[i].objectID;
    NSString *text = referenceText(objects[i].entity, references[i]), *key = [NSString stringWithFormat:@"%@@%d", text, _number], *mine = oid._apxKey;
    @synchronized (_keys) {
      if (_keys[key] || [self _apxKnows:key]) return ApxDataError(error, NSCoreDataError, @"The store gave the same reference to two objects.");
      _keys[key] = mine, _references[mine] = text;
    }
    oid.temporaryID = NO;
  }
  return YES;
}
// The object is deleted. Its ID still says what its reference was, which may be given to another one.
- (void)_apxUnname:(NSString *)key {
  @synchronized (_keys) {
    NSString *full = [NSString stringWithFormat:@"%@@%d", _references[key], _number];
    if (_references[key] && [_keys[full] isEqual:key]) [_keys removeObjectForKey:full];
  }
}
- (BOOL)_apxHasName:(NSString *)key {
  if (!_keys || !key) return NO;
  @synchronized (_keys) {
    if (!_references[key]) return [self _apxReferenceOf:key] != nil;
    NSString *full = [NSString stringWithFormat:@"%@@%d", _references[key], _number];
    if (!_keys[full] && ![self _apxKnows:full]) _keys[full] = key;  // it was deleted, and nobody else got its reference
    return [_keys[full] isEqual:key];
  }
}
- (BOOL)_apxHadName:(NSString *)key {
  if (!_keys || !key) return NO;
  @synchronized (_keys) { return _references[key] && ![_keys[[NSString stringWithFormat:@"%@@%d", _references[key], _number]] isEqual:key]; }
}
// What the file was made with is in the metadata, if the app keeps all of them there.
- (NSDictionary<NSString *, NSArray<NSString *> *> *)_apxAdded {
  NSDictionary *old, *hashes;
  @synchronized (self) { old = _extra[@"apxSchema"], hashes = _extra[NSStoreModelVersionHashesKey]; }
  if (![old isKindOfClass:NSDictionary.class] || !wellFormed(@{}, old) || ![NSJSONSerialization isValidJSONObject:old] || ![ApxVersionHashes(old) isEqual:hashes]) return nil;
  NSManagedObjectModel *model = self.persistentStoreCoordinator.managedObjectModel;
  NSMutableDictionary *added = [NSMutableDictionary dictionary];
  for (NSString *name in old) {
    NSEntityDescription *e = _schema[name] ? model.entitiesByName[name] : nil;
    if (!e) return nil;
    for (NSString *field in old[name]) if (![old[name][field] isEqual:_schema[name][field]]) return nil;
    NSMutableArray *fields = [NSMutableArray array];
    for (NSString *field in _schema[name]) {
      if (old[name][field]) continue;
      if (!ApxInfers(e, field, nil, old[name], model, old)) return nil;
      if (self._apxAsks && !e.propertiesByName[field].optional && !e.relationshipsByName[field].toMany) return nil;  // its rows stay as they are
      [fields addObject:field];
    }
    added[name] = fields;
  }
  return added;
}
- (void)_apxFillIn:(NSDictionary<NSString *, NSArray<NSString *> *> *)added {}
- (void)_apxEnd {}
- (void)_apxOpened { @synchronized (self) { [_extra removeObjectForKey:NSStoreModelVersionHashesKey]; } }  // it is saved with this model from now on
- (BOOL)_apxKnows:(NSString *)key { return _rows[key] != nil; }
- (BOOL)_apxObtain:(NSArray<NSManagedObject *> *)objects error:(NSError **)error { return YES; }
- (BOOL)_apxStart:(NSError **)error { return YES; }
- (NSDictionary *)_apxRow:(NSString *)key context:(NSManagedObjectContext *)context { return self._apxRows[key]; }
- (void)_apxForget:(NSArray<NSString *> *)keys {}
- (void)_apxUses:(NSArray<NSString *> *)keys on:(BOOL)on {}
- (void)_apxSetRows:(NSDictionary *)rows { @synchronized (self) { _rows = [rows copy]; } }
- (void)didAddToPersistentStoreCoordinator:(NSPersistentStoreCoordinator *)coordinator {}
- (void)willRemoveFromPersistentStoreCoordinator:(NSPersistentStoreCoordinator *)coordinator {}
- (BOOL)loadMetadata:(NSError **)error { return YES; }
+ (Class)migrationManagerClass { return NSMigrationManager.class; }
+ (NSDictionary *)metadataForPersistentStoreWithURL:(NSURL *)url error:(NSError **)error {
  return [NSPersistentStoreCoordinator metadataForPersistentStoreOfType:NSSQLiteStoreType URL:url options:nil error:error];
}
+ (BOOL)setMetadata:(NSDictionary *)metadata forPersistentStoreWithURL:(NSURL *)url error:(NSError **)error {
  NSPersistentStore *store = [[NSPersistentStore alloc] _apxInitPlain];
  if (![store _apxPeek:url error:error]) return NO;
  sqlite3_finalize(store->_version), store->_version = NULL;
  sqlite3_close(store->_db), store->_db = NULL;
  if (sqlite3_open_v2(url.path.fileSystemRepresentation, &store->_db, SQLITE_OPEN_READWRITE, NULL) != SQLITE_OK)
    return ApxDataError(error, NSPersistentStoreOpenError, @"Could not open the SQLite store.");
  NSMutableDictionary *extra = [NSMutableDictionary dictionaryWithDictionary:metadata ?: @{}];
  [extra removeObjectsForKeys:@[NSStoreTypeKey, NSStoreUUIDKey, NSStoreModelVersionHashesKey, @"apxSchema"]];
  store->_extra = extra;
  return [store _apxWrite:store->_rows history:store->_history moved:NULL error:error];
}
- (void)dealloc {
  sqlite3_finalize(_version);
  if (_db) sqlite3_close(_db);
}
- (NSString *)configurationName { return _configuration ?: @"PF_DEFAULT_CONFIGURATION_NAME"; }
- (BOOL)_apxTakes:(NSEntityDescription *)entity { return _schema[entity.name] != nil; }
- (NSDictionary *)_apxRows { @synchronized (self) { [self _apxCatchUp]; return _rows; } }
- (NSArray *)_apxHistory { @synchronized (self) { [self _apxCatchUp]; return _tracking ? _history : nil; } }
- (NSDictionary *)metadata {
  @synchronized (self) {
    NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:_extra ?: @{}];
    all[NSStoreTypeKey] = self.type;
    all[NSStoreUUIDKey] = self.identifier;
    // An app's store may have read those of the model that its file was saved with.
    if (!_keys || ![all[NSStoreModelVersionHashesKey] isKindOfClass:NSDictionary.class]) all[NSStoreModelVersionHashesKey] = ApxVersionHashes(_schema);
    all[@"apxSchema"] = _schema;
    return [all copy];
  }
}
- (void)setMetadata:(NSDictionary *)metadata {
  @synchronized (self) {
    _extra = [metadata mutableCopy];
    if (_keys) {  // an app's store keeps them itself, and gives its identifier with them
      if ([metadata[NSStoreUUIDKey] isKindOfClass:NSString.class]) _identifier = [metadata[NSStoreUUIDKey] copy];
      return;
    }
    [_extra removeObjectsForKeys:@[NSStoreTypeKey, NSStoreUUIDKey, NSStoreModelVersionHashesKey, @"apxSchema"]];
    [self _apxCatchUp];
    NSError *error;
    if (![self _apxWrite:_rows history:_history moved:NULL error:&error]) NSLog(@"The metadata of the store was not saved: %@", error);
  }
}
// Another coordinator, or another process, may have written to the file since.
- (void)_apxCatchUp {
  if (!_db || !_revision || _lost) return;
  if (!_version && sqlite3_prepare_v2(_db, "PRAGMA data_version", -1, &_version, NULL) != SQLITE_OK) return;
  int64_t seen = sqlite3_step(_version) == SQLITE_ROW ? sqlite3_column_int64(_version, 0) : _seen;
  sqlite3_reset(_version);
  if (seen == _seen) return;
  _seen = seen;
  sqlite3_int64 revision = 0;
  NSDictionary *snapshot = [self _apxRead:&revision];
  if (revision == _revision) return;
  if (!snapshot || ![_schema isEqual:snapshot[@"schema"]] || ![_identifier isEqual:snapshot[@"id"]]) {
    _lost = YES;  // the saves of this coordinator fail from here on, as the revision tells
    apx_gap("Core Data: another coordinator migrated or replaced a store that is open");
    return;
  }
  [self _apxTake:snapshot revision:revision];
}
- (void)_apxTake:(NSDictionary *)snapshot revision:(sqlite3_int64)revision {
  _identifier = snapshot[@"id"];
  _rows = snapshot[@"rows"];
  _history = snapshot[@"history"] ?: @[];
  _extra = [snapshot[@"metadata"] mutableCopy];
  _revision = revision;
}
// Nil for a file without a snapshot (revision 0) and for a damaged one.
- (NSDictionary *)_apxRead:(sqlite3_int64 *)revision {
  sqlite3_stmt *stmt = NULL;
  NSData *data = nil;
  *revision = -1;
  if (sqlite3_prepare_v2(_db, "SELECT data,revision FROM apx_coredata WHERE id=1", -1, &stmt, NULL) != SQLITE_OK) return nil;
  int status = sqlite3_step(stmt);
  if (status == SQLITE_ROW) {
    data = [NSData dataWithBytes:sqlite3_column_blob(stmt, 0) length:sqlite3_column_bytes(stmt, 0)];
    *revision = sqlite3_column_int64(stmt, 1);
  } else if (status == SQLITE_DONE) *revision = 0;
  sqlite3_finalize(stmt);
  NSDictionary *snapshot = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
  if (![snapshot isKindOfClass:NSDictionary.class] || ![snapshot[@"rows"] isKindOfClass:NSDictionary.class] ||
      ![snapshot[@"id"] isKindOfClass:NSString.class] || ![snapshot[@"schema"] isKindOfClass:NSDictionary.class] || *revision < 1 ||
      !wellFormed(snapshot[@"rows"], snapshot[@"schema"]) ||
      (snapshot[@"metadata"] && ![snapshot[@"metadata"] isKindOfClass:NSDictionary.class]) ||
      (snapshot[@"history"] && !ApxValidHistory(snapshot[@"history"], *revision))) return nil;
  return snapshot;
}
- (BOOL)_apxPrune:(NSArray *)records replacing:(NSArray *)previous error:(NSError **)error {
  @synchronized (self) {
    [self _apxCatchUp];
    if (_history != previous) return ApxDataError(error, NSCoreDataError, @"History changed during prune.");
    return [self _apxWrite:_rows history:records moved:NULL error:error];
  }
}
// The store is one atomic snapshot. Whoever built the next one on an older snapshot is told so and builds it again; only
// the caller knows which objects matter to it.
- (BOOL)_apxCommit:(NSDictionary *)rows replacing:(NSDictionary *)old context:(NSManagedObjectContext *)context
             moved:(BOOL *)moved error:(NSError **)error {
  if (moved) *moved = NO;
  @synchronized (self) {
    if (_readOnly) return ApxDataError(error, NSPersistentStoreSaveError, @"The store is read only.");
    [self _apxCatchUp];
    if (_rows != old) {
      if (moved) *moved = YES;
      return ApxDataError(error, NSManagedObjectMergeError, @"The store changed during the save.");
    }
    if (!wellFormed(rows, _schema))
      return ApxDataError(error, NSManagedObjectValidationError, @"Invalid value for the store's schema.");
    NSArray *next = _history;
    if (_tracking && context) {
      NSDictionary *record = ApxTransaction(old, rows, _revision + 1, context);
      if (record) next = [_history arrayByAddingObject:record];
    }
    if (![self _apxWrite:rows history:next moved:moved error:error]) return NO;
  }
  [self _apxAnnounce];
  return YES;
}
// Publish both parts only after the same compare-and-swap SQLite write succeeds.
- (BOOL)_apxWrite:(NSDictionary *)rows history:(NSArray *)history moved:(BOOL *)moved error:(NSError **)error {
  if (_db) {
    NSDictionary *snapshot = @{@"rows":rows, @"schema":_schema, @"id":_identifier, @"history":history, @"metadata":_extra ?: @{}};
    NSData *bytes = [NSPropertyListSerialization dataWithPropertyList:snapshot format:NSPropertyListBinaryFormat_v1_0
                                                             options:0 error:error];
    if (!bytes) return NO;
    if (bytes.length > INT_MAX) return ApxDataError(error, NSPersistentStoreSaveError, @"The store is too large.");
    const char *sql = _revision ? "UPDATE apx_coredata SET data=?1, revision=revision+1 WHERE revision=?2 AND id=1"
                                : "INSERT OR IGNORE INTO apx_coredata(id,data,revision) VALUES(1,?1,1)";
    sqlite3_stmt *stmt = NULL;
    BOOL ok = sqlite3_prepare_v2(_db, sql, -1, &stmt, NULL) == SQLITE_OK &&
              sqlite3_bind_blob(stmt, 1, bytes.bytes, (int)bytes.length, SQLITE_TRANSIENT) == SQLITE_OK &&
              (!_revision || sqlite3_bind_int64(stmt, 2, _revision) == SQLITE_OK) &&
              sqlite3_step(stmt) == SQLITE_DONE;
    sqlite3_finalize(stmt);
    if (!ok) return ApxDataError(error, NSPersistentStoreSaveError,
                                 [NSString stringWithFormat:@"Could not write the store: %s.", sqlite3_errmsg(_db)]);
    if (sqlite3_changes(_db) != 1) {
      if (moved) *moved = !_lost;
      return ApxDataError(error, NSManagedObjectMergeError, @"Somebody else changed the store.");
    }
  }
  _revision++;
  _history = [history copy];
  _rows = [rows copy];
  return YES;
}
// To every coordinator in this process that has the file open and asked for it.
- (void)_apxAnnounce {
  NSArray *stores;
  @synchronized (NSPersistentStore.class) { stores = opened.allObjects; }
  for (NSPersistentStore *s in stores) {
    if (!s->_announces || (s != self && !(_db && s->_db && [s->_URL.path isEqual:_URL.path]))) continue;
    NSPersistentStoreCoordinator *coordinator = s.persistentStoreCoordinator;
    if (!coordinator) continue;
    NSMutableDictionary *info = [@{NSStoreUUIDKey:_identifier} mutableCopy];
    info[NSPersistentStoreURLKey] = s->_URL;
    info[NSPersistentHistoryTokenKey] = ApxHistoryToken(_identifier, [[s _apxHistory].lastObject[@"number"] longLongValue]);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      [NSNotificationCenter.defaultCenter postNotificationName:NSPersistentStoreRemoteChangeNotification object:coordinator userInfo:info];
    });
  }
}
- (BOOL)_apxOpen:(NSString *)type configuration:(NSString *)configuration url:(NSURL *)url model:(NSManagedObjectModel *)model
         options:(NSDictionary *)options error:(NSError **)error {
  _type = [type copy];
  _configuration = [configuration copy];
  _URL = [url copy];
  _options = [options copy];
  _readOnly = [options[NSReadOnlyPersistentStoreOption] boolValue];
  _rows = @{};
  _tracking = [options[NSPersistentHistoryTrackingKey] boolValue];
  _announces = [options[NSPersistentStoreRemoteChangeNotificationPostOptionKey] boolValue];
  _history = @[];
  _identifier = NSUUID.UUID.UUIDString;
  _schema = schema(model, _configuration);
  @synchronized (NSPersistentStore.class) {
    if (!opened) opened = [NSHashTable weakObjectsHashTable];
    [opened addObject:self];
  }
  if ([type isEqual:NSInMemoryStoreType] || ([type isEqual:NSSQLiteStoreType] && [url.path isEqual:@"/dev/null"])) return YES;
  if (![type isEqual:NSSQLiteStoreType] || !url.isFileURL || !url.path.length) {
    apx_gap("Core Data: only SQLite file and in-memory stores are supported");
    return ApxDataError(error, NSPersistentStoreInvalidTypeError, @"Unsupported store type or URL.");
  }
  if (![NSFileManager.defaultManager createDirectoryAtPath:url.path.stringByDeletingLastPathComponent
                              withIntermediateDirectories:YES attributes:nil error:error]) return NO;
  if (sqlite3_open(url.path.fileSystemRepresentation, &_db) != SQLITE_OK)
    return ApxDataError(error, NSPersistentStoreOpenError, @"Could not open the SQLite store.");
  sqlite3_busy_timeout(_db, 10000);
  BOOL empty = ![NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL].fileSize;
  if (empty && sqlite3_exec(_db, "CREATE TABLE IF NOT EXISTS apx_coredata(id INTEGER PRIMARY KEY,data BLOB,revision INTEGER)",
                            NULL, NULL, NULL) != SQLITE_OK)
    return ApxDataError(error, NSPersistentStoreOpenError, @"Could not create the SQLite store.");
  for (;;) {
    sqlite3_int64 revision;
    NSDictionary *snapshot = [self _apxRead:&revision];
    if (revision < 0) {
      if (!empty) apx_gap("Core Data: a SQLite store that this runner did not write");
      return ApxDataError(error, NSPersistentStoreOpenError, @"This isn't an apksim Core Data store.");
    }
    if (revision && !snapshot) return ApxDataError(error, NSPersistentStoreOpenError, @"Damaged Core Data store.");
    BOOL moved = NO;
    if (!revision) {
      if ([self _apxWrite:_rows history:_history moved:&moved error:error]) return YES;
      if (!moved) return NO;
      continue;  // another coordinator was first
    }
    [self _apxTake:snapshot revision:revision];
    if ([_schema isEqual:snapshot[@"schema"]]) return YES;
    if (![options[NSMigratePersistentStoresAutomaticallyOption] boolValue] || ![options[NSInferMappingModelAutomaticallyOption] boolValue])
      return ApxDataError(error, NSPersistentStoreIncompatibleVersionHashError, @"The model used to open the store is incompatible with the one used to create the store.");
    NSDictionary *next = migrate(_rows, snapshot[@"schema"], _schema, model);
    if (!next) {
      apx_gap("Core Data: migration that needs a mapping model");
      return ApxDataError(error, NSMigrationError, @"The change of the model needs a mapping model.");
    }
    if ([self _apxWrite:next history:_history moved:&moved error:error]) return YES;
    if (!moved) return NO;
  }
}
// For its metadata only: neither a model nor a migration.
- (BOOL)_apxPeek:(NSURL *)url error:(NSError **)error {
  _type = NSSQLiteStoreType;
  _URL = [url copy];
  sqlite3_int64 revision = -1;
  NSDictionary *snapshot = sqlite3_open_v2(url.path.fileSystemRepresentation, &_db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK
      ? [self _apxRead:&revision] : nil;
  if (!snapshot) return ApxDataError(error, NSPersistentStoreOpenError, @"This isn't an apksim Core Data store.");
  [self _apxTake:snapshot revision:revision];
  _schema = snapshot[@"schema"];
  return YES;
}
@end

NSManagedObjectID *ApxObjectID(NSString *key, NSEntityDescription *entity, NSPersistentStore *store) {
  NSManagedObjectID *oid = [NSManagedObjectID new];
  oid._apxKey = store ? [store _apxKeyNow:key] : key;  // for good, also when the object is deleted later
  oid.entity = entity;
  oid.persistentStore = store;
  return oid;
}

static Class ApxStoreClass(NSString *type);
@implementation NSPersistentStoreCoordinator {
  dispatch_queue_t _queue;
  BOOL _asks;
  NSArray<NSDictionary *> *_parts;  // the rows of each store that _merged was made from
  NSDictionary *_merged;
}
- (instancetype)initWithManagedObjectModel:(NSManagedObjectModel *)model {
  if ((self = [super init])) {
    _queue = dispatch_queue_create("NSPersistentStoreCoordinator", NULL);
    _managedObjectModel = model;
    _persistentStores = @[];
  }
  return self;
}
- (void)dealloc { for (NSPersistentStore *s in _persistentStores) [s _apxEnd]; }
- (NSPersistentStore *)addPersistentStoreWithType:(NSString *)type configuration:(NSString *)configuration
                                             URL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error {
  @synchronized (self) {
    if (!_managedObjectModel.entities.count) {
      apx_gap("Core Data (stores do not load, fetches and saves fail)");
      ApxDataError(error, NSPersistentStoreOpenError, @"No managed object model was found.");
      return nil;
    }
    if ([configuration isEqual:@"PF_DEFAULT_CONFIGURATION_NAME"]) configuration = nil;
    if (configuration && ![_managedObjectModel entitiesForConfiguration:configuration])
      [NSException raise:NSInvalidArgumentException format:@"Unsupported configuration name '%@'.", configuration];
    if (url && [self persistentStoreForURL:url]) {
      ApxDataError(error, NSPersistentStoreOpenError, @"The coordinator has a store at this URL already.");
      return nil;
    }
    if (ApxStoreClass(type)) return [self _apxAdd:ApxStoreClass(type) configuration:configuration URL:url options:options error:error];
    NSSet *known = [NSSet setWithArray:@[NSPersistentHistoryTrackingKey, NSPersistentStoreRemoteChangeNotificationPostOptionKey,
        NSMigratePersistentStoresAutomaticallyOption, NSInferMappingModelAutomaticallyOption, NSReadOnlyPersistentStoreOption,
        NSPersistentStoreFileProtectionKey, NSPersistentStoreTimeoutOption, NSSQLiteAnalyzeOption, NSSQLiteManualVacuumOption,
        NSPersistentStoreStagedMigrationManagerOptionKey, NSPersistentStoreDeferredLightweightMigrationOptionKey]];
    for (NSString *key in options) {
      if ([known containsObject:key]) continue;  // protection, analysis and vacuum make no difference to this store
      apx_gap([NSString stringWithFormat:@"Core Data: store option %@", key].UTF8String);
    }
    NSStagedMigrationManager *stages = options[NSPersistentStoreStagedMigrationManagerOptionKey];
    if (stages && [type isEqual:NSSQLiteStoreType] &&
        ![stages _apxRun:_managedObjectModel type:type configuration:configuration URL:url options:options error:error]) return nil;
    NSPersistentStore *store = [[NSPersistentStore alloc] _apxInitPlain];
    if (![store _apxOpen:type configuration:configuration url:url model:_managedObjectModel options:options error:error]) return nil;
    store.persistentStoreCoordinator = self;
    _persistentStores = [_persistentStores arrayByAddingObject:store];
    return store;
  }
}
// A store of a class of the app: first its metadata, then its data.
- (NSPersistentStore *)_apxAdd:(Class)class configuration:(NSString *)configuration URL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error {
  if (!url) return ApxDataError(error, NSPersistentStoreOpenError, @"The store needs a URL."), nil;
  NSPersistentStore *store = [[class alloc] initWithPersistentStoreCoordinator:self configurationName:configuration URL:url options:options];
  NSError *wrong = nil;
  if (!store || ![store loadMetadata:&wrong]) {
    if (!wrong) ApxDataError(&wrong, NSPersistentStoreOpenError, @"The store could not be opened.");
    if (error) *error = wrong;
    return nil;
  }
  NSDictionary *hashes = store.metadata[NSStoreModelVersionHashesKey];
  NSDictionary *added = nil;
  if (hashes.count && ![_managedObjectModel isConfiguration:configuration compatibleWithStoreMetadata:store.metadata]) {
    BOOL migrates = [options[NSMigratePersistentStoresAutomaticallyOption] boolValue];
    if (migrates && [options[NSInferMappingModelAutomaticallyOption] boolValue]) added = store._apxAdded;
    if (migrates && !added) apx_gap("Core Data: migrating a store of the app's own");
    if (!added) return ApxDataError(error, NSPersistentStoreIncompatibleVersionHashError, @"The model used to open the store is incompatible with the one used to create the store."), nil;
  }
  [store didAddToPersistentStoreCoordinator:self];
  if (![store _apxStart:&wrong]) {
    [store _apxEnd];
    if (!wrong) ApxDataError(&wrong, NSPersistentStoreOpenError, @"The store could not be read.");
    if (error) *error = wrong;
    return nil;
  }
  if (added) [store _apxFillIn:added];
  [store _apxOpened];
  _persistentStores = [_persistentStores arrayByAddingObject:store];
  _asks = _asks || store._apxAsks;
  return store;
}
- (BOOL)_apxAsks { return _asks; }
- (NSPersistentStore *)_apxAsking:(NSString *)key {
  if (_asks) for (NSPersistentStore *s in self.persistentStores) if (s._apxAsks && [s _apxReferenceOf:key] && ![s _apxHadName:key]) return s;
  return nil;
}
- (NSPersistentStore *)_apxAsked:(NSString *)key {
  if (_asks) for (NSPersistentStore *s in self.persistentStores) if (s._apxAsks && [s _apxReferenceOf:key]) return s;
  return nil;
}
static NSMutableDictionary<NSString *, Class> *storeClasses(void) {
  static NSMutableDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [@{NSSQLiteStoreType:NSPersistentStore.class, NSInMemoryStoreType:NSPersistentStore.class} mutableCopy]; });
  return all;
}
static Class ApxStoreClass(NSString *type) {  // nil for the types that are here
  NSMutableDictionary *all = storeClasses();
  Class class;
  @synchronized (all) { class = type ? all[type] : nil; }
  return class == NSPersistentStore.class ? nil : class;
}
+ (NSDictionary<NSString *, NSValue *> *)registeredStoreTypes {  // UNDOCUMENTED: how a class is in the NSValue
  NSMutableDictionary *all = storeClasses(), *result = [NSMutableDictionary dictionary];
  @synchronized (all) { for (NSString *type in all) result[type] = [NSValue valueWithNonretainedObject:all[type]]; }
  return result;
}
+ (void)registerStoreClass:(Class)storeClass forStoreType:(NSString *)type {
  if (storeClass && ![storeClass isSubclassOfClass:NSAtomicStore.class] && ![storeClass isSubclassOfClass:NSIncrementalStore.class])
    [NSException raise:NSInvalidArgumentException format:@"A store class has to inherit from NSAtomicStore or NSIncrementalStore."];
  NSMutableDictionary *all = storeClasses();
  @synchronized (all) { all[type] = storeClass; }  // nil takes the type away, as documented
}
- (void)addPersistentStoreWithDescription:(NSPersistentStoreDescription *)d
                        completionHandler:(void (^)(NSPersistentStoreDescription *, NSError *))block {
  void (^load)(void) = ^{
    NSError *error = nil;
    NSMutableDictionary *options = [d.options mutableCopy];
    if (!options[NSMigratePersistentStoresAutomaticallyOption])
      options[NSMigratePersistentStoresAutomaticallyOption] = @(d.shouldMigrateStoreAutomatically);
    if (!options[NSInferMappingModelAutomaticallyOption])
      options[NSInferMappingModelAutomaticallyOption] = @(d.shouldInferMappingModelAutomatically);
    [self addPersistentStoreWithType:d.type configuration:d.configuration URL:d.URL options:options error:&error];
    block(d, error);
  };
  if (d.shouldAddStoreAsynchronously) dispatch_async(dispatch_get_global_queue(0, 0), load);
  else load();
}
- (BOOL)removePersistentStore:(NSPersistentStore *)store error:(NSError **)error {
  @synchronized (self) {
    if (![_persistentStores containsObject:store]) return ApxDataError(error, NSCoreDataError, @"The store isn't one of this coordinator's.");
    [store willRemoveFromPersistentStoreCoordinator:self];
    _persistentStores = [self _apxStoresBut:store];
    store.persistentStoreCoordinator = nil;
    [store _apxEnd];
    return YES;
  }
}
- (NSArray *)_apxStoresBut:(NSPersistentStore *)store {
  NSMutableArray *left = [_persistentStores mutableCopy];
  [left removeObject:store];
  return [left copy];
}
- (NSPersistentStore *)_apxStoreOf:(NSString *)key entity:(NSEntityDescription *)entity {
  NSArray<NSPersistentStore *> *stores = self.persistentStores;
  if (stores.count < 2) return stores.firstObject;
  for (NSPersistentStore *s in stores) if (s._apxAsks ? [s _apxReferenceOf:key] != nil : s._apxRows[key] != nil) return s;
  for (NSPersistentStore *s in stores) if ([s _apxTakes:entity]) return s;  // the first that can have it, as documented
  return nil;
}
- (NSString *)_apxIdentifier { return [[self.persistentStores valueForKey:@"identifier"] componentsJoinedByString:@" "]; }
// The rows of several stores are one dictionary, which is another object only when one of theirs is.
- (NSDictionary *)_apxRows {
  @synchronized (self) {
    if (!_persistentStores.count) return @{};
    if (_persistentStores.count == 1) return ((NSPersistentStore *)_persistentStores.firstObject)._apxRows;
    BOOL same = _parts.count == _persistentStores.count;
    NSMutableArray *parts = [NSMutableArray array];
    for (NSPersistentStore *s in _persistentStores) {
      NSDictionary *rows = s._apxRows;
      same = same && _parts[parts.count] == rows;
      [parts addObject:rows];
    }
    if (same) return _merged;
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSDictionary *rows in parts) [all addEntriesFromDictionary:rows];
    _parts = parts;
    return _merged = [all copy];
  }
}
// Each store is written on its own: should somebody else write to the second one in between, the save is built again on what is there
// by then, with the first part saved.
- (BOOL)_apxCommit:(NSDictionary *)rows replacing:(NSDictionary *)old context:(NSManagedObjectContext *)context
             moved:(BOOL *)moved error:(NSError **)error {
  @synchronized (self) {
    if (_persistentStores.count < 2)
      return [(NSPersistentStore *)_persistentStores.firstObject _apxCommit:rows replacing:old context:context moved:moved error:error];
    if (moved) *moved = NO;
    if (self._apxRows != old) {
      if (moved) *moved = YES;
      return ApxDataError(error, NSManagedObjectMergeError, @"The store changed during the save.");
    }
    NSArray<NSPersistentStore *> *stores = _persistentStores;
    NSArray<NSDictionary *> *was = _parts;
    NSMutableArray<NSMutableDictionary *> *next = [NSMutableArray array];
    for (NSUInteger i = 0; i < stores.count; i++) [next addObject:[NSMutableDictionary dictionary]];
    for (NSString *key in rows) {
      NSUInteger i = 0;
      while (i < stores.count && !was[i][key]) i++;
      if (i == stores.count) {
        NSEntityDescription *entity = _managedObjectModel.entitiesByName[rows[key][@"entity"]];
        NSPersistentStore *s = [context objectRegisteredForID:ApxObjectID(key, entity, nil)].objectID.persistentStore;
        for (i = 0; i < stores.count && (s ? stores[i] != s : ![stores[i] _apxTakes:entity]);) i++;
        if (i == stores.count)
          return ApxDataError(error, NSPersistentStoreSaveError, [NSString stringWithFormat:@"No store has the entity %@.", entity.name]);
      }
      next[i][key] = rows[key];
    }
    for (NSUInteger i = 0; i < stores.count; i++)
      if (![next[i] isEqual:was[i]] && ![stores[i] _apxCommit:next[i] replacing:was[i] context:context moved:moved error:error]) return NO;
    return YES;
  }
}
- (NSPersistentStore *)persistentStoreForURL:(NSURL *)url {
  for (NSPersistentStore *s in _persistentStores) if ([s.URL.path isEqual:url.path]) return s;
  return nil;
}
- (NSPersistentHistoryToken *)currentPersistentHistoryTokenFromStores:(NSArray *)stores {
  NSMutableDictionary *numbers = [NSMutableDictionary dictionary];
  for (NSPersistentStore *s in stores.count ? stores : self.persistentStores)
    if (s._apxHistory) numbers[s.identifier] = s._apxHistory.lastObject[@"number"] ?: @0;  // 0: all that is still to come
  return ApxHistoryTokenOf(numbers);
}
- (NSURL *)URLForPersistentStore:(NSPersistentStore *)store { return store.URL; }
- (BOOL)setURL:(NSURL *)url forPersistentStore:(NSPersistentStore *)store {  // a SQLite store has its file open and stays with it
  if (!store._apxOwn) return NO;
  store.URL = url;
  return YES;
}
+ (BOOL)setMetadata:(NSDictionary *)metadata forPersistentStoreOfType:(NSString *)type URL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error {
  return [ApxStoreClass(type) ?: NSPersistentStore.class setMetadata:metadata forPersistentStoreWithURL:url error:error];
}
- (void)setMetadata:(NSDictionary *)metadata forPersistentStore:(NSPersistentStore *)store { store.metadata = metadata; }
- (NSDictionary *)metadataForPersistentStore:(NSPersistentStore *)store { return store.metadata; }
- (NSManagedObjectID *)managedObjectIDForURIRepresentation:(NSURL *)url {
  NSArray *parts = url.path.pathComponents;  // "/", the entity, "p" and the key
  NSPersistentStore *store = nil;
  for (NSPersistentStore *s in _persistentStores) if ([url.host caseInsensitiveCompare:s.identifier] == NSOrderedSame) store = s;
  NSEntityDescription *entity = parts.count == 3 ? _managedObjectModel.entitiesByName[parts[1]] : nil;
  if (![url.scheme isEqual:@"x-coredata"] || !entity || !store ||
      ![parts[2] hasPrefix:@"p"]) return nil;
  if (store._apxOwn) {  // the reference
    id reference = [parts[2] hasPrefix:[NSString stringWithFormat:@"p%@.", entity.name]] ? referenceIn([parts[2] substringFromIndex:1]) : nil;
    return reference ? [store _apxIDOf:entity reference:reference] : nil;
  }
  return ApxObjectID([parts[2] substringFromIndex:1], entity, store);
}
+ (NSPersistentStore *)_apxPeek:(NSURL *)url error:(NSError **)error {
  NSPersistentStore *store = [[NSPersistentStore alloc] _apxInitPlain];
  if (![NSFileManager.defaultManager attributesOfItemAtPath:url.path error:error].fileSize) {
    ApxDataError(error, NSPersistentStoreOpenError, @"There is no store at this URL.");
    return nil;
  }
  return [store _apxPeek:url error:error] ? store : nil;
}
+ (NSDictionary *)metadataForPersistentStoreOfType:(NSString *)type URL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error {
  if (ApxStoreClass(type)) return [ApxStoreClass(type) metadataForPersistentStoreWithURL:url error:error];
  return [self _apxPeek:url error:error].metadata;
}
- (BOOL)destroyPersistentStoreAtURL:(NSURL *)url withType:(NSString *)type options:(NSDictionary *)options error:(NSError **)error {
  if (![type isEqual:NSSQLiteStoreType]) return YES;
  // GUESS: a phone may leave an empty file. Adding a store at the URL starts anew either way.
  NSFileManager *files = NSFileManager.defaultManager;
  if (![files fileExistsAtPath:url.path]) return YES;
  for (NSString *suffix in @[@"-wal", @"-shm", @"-journal"]) [files removeItemAtPath:[url.path stringByAppendingString:suffix] error:NULL];
  return [files removeItemAtPath:url.path error:error];
}
- (BOOL)replacePersistentStoreAtURL:(NSURL *)destination destinationOptions:(NSDictionary *)destinationOptions
         withPersistentStoreFromURL:(NSURL *)source sourceOptions:(NSDictionary *)sourceOptions
                          storeType:(NSString *)type error:(NSError **)error {
  if (![NSPersistentStoreCoordinator _apxPeek:source error:error] ||
      ![self destroyPersistentStoreAtURL:destination withType:type options:destinationOptions error:error]) return NO;
  NSFileManager *files = NSFileManager.defaultManager;
  return [files createDirectoryAtURL:destination.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error] &&
         [files copyItemAtURL:source toURL:destination error:error];
}
- (NSPersistentStore *)migratePersistentStore:(NSPersistentStore *)store toURL:(NSURL *)url options:(NSDictionary *)options
                                     withType:(NSString *)type error:(NSError **)error {
  @synchronized (self) {
    if (![_persistentStores containsObject:store]) { ApxDataError(error, NSCoreDataError, @"The store isn't one of this coordinator's."); return nil; }
    if (store._apxAsks || ApxStoreClass(type)) {  // the one does not say all that it has, the other takes objects of a context only
      apx_gap("Core Data: moving objects from an incremental store, or to a store of the app's own");
      ApxDataError(error, NSMigrationError, @"These stores cannot be migrated.");
      return nil;
    }
    NSArray *all = _persistentStores;
    _persistentStores = [self _apxStoresBut:store];
    NSString *configuration = store.configurationName;
    NSPersistentStore *copy = [self addPersistentStoreWithType:type configuration:configuration URL:url options:options error:error];
    if (copy && ![copy _apxCommit:store._apxRows replacing:copy._apxRows context:nil moved:NULL error:error]) copy = nil;
    if (copy) store.persistentStoreCoordinator = nil, [store _apxEnd];
    else _persistentStores = all;
    return copy;
  }
}
- (void)performBlock:(void (^)(void))block { dispatch_async(_queue, ApxHolding((__bridge void *)_queue, nil, block)); }
- (void)performBlockAndWait:(NS_NOESCAPE void (^)(void))block { ApxEnter((__bridge void *)_queue, _queue, nil, block); }
@end

@implementation NSManagedObjectModel (ApxCompatible)
- (NSDictionary *)_apxSchema:(NSString *)configuration { return schema(self, configuration); }
@end
