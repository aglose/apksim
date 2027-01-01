#import "Managed_Private.h"
#import "Net_Private.h" // __APXArchiverUID
#include <CommonCrypto/CommonDigest.h>

@interface NSPropertyDescription ()
@property (readwrite, weak) NSEntityDescription *entity;
@end
@implementation NSPropertyDescription
- (instancetype)init {
  if ((self = [super init])) {
    _optional = YES;
    _validationPredicates = _validationWarnings = @[];
  }
  return self;
}
- (void)setValidationPredicates:(NSArray *)predicates withValidationWarnings:(NSArray *)warnings {
  if (predicates.count != warnings.count)
    [NSException raise:NSInvalidArgumentException format:@"Each validation predicate of %@ needs a warning.", self.name];
  _validationPredicates = [predicates copy] ?: @[];
  _validationWarnings = [warnings copy] ?: @[];
}
@end
@implementation NSAttributeDescription
@synthesize attributeValueClassName = _attributeValueClassName;
- (void)setAttributeValueClassName:(NSString *)name { _attributeValueClassName = [name copy]; }
- (NSString *)attributeValueClassName {
  if (_attributeValueClassName) return _attributeValueClassName;
  switch (_attributeType) {
    case NSInteger16AttributeType: case NSInteger32AttributeType: case NSInteger64AttributeType:
    case NSDoubleAttributeType: case NSFloatAttributeType: case NSBooleanAttributeType: return @"NSNumber";
    case NSDecimalAttributeType: return @"NSDecimalNumber";
    case NSStringAttributeType: return @"NSString";
    case NSDateAttributeType: return @"NSDate";
    case NSBinaryDataAttributeType: return @"NSData";
    case NSUUIDAttributeType: return @"NSUUID";
    case NSURIAttributeType: return @"NSURL";
    case NSCompositeAttributeType: return @"NSDictionary";
    default: return nil;
  }
}
@end
@implementation NSCompositeAttributeDescription
- (instancetype)init {
  if ((self = [super init])) {
    self.attributeType = NSCompositeAttributeType;
    _elements = @[];
  }
  return self;
}
@end
@implementation NSRelationshipDescription
- (BOOL)isToMany { return _maxCount != 1; }
@end

// UNDOCUMENTED: a fingerprint of the runner's stored columns, independent of
// declaration order. Like the snapshots, these hashes are local to this format.
static NSData *versionHash(NSString *name, NSDictionary *columns) {
  NSData *data = [NSJSONSerialization dataWithJSONObject:@[name ?: @"", columns] options:NSJSONWritingSortedKeys error:NULL];
  unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(data.bytes, (CC_LONG)data.length, bytes);
  return [NSData dataWithBytes:bytes length:sizeof bytes];
}
NSDictionary *ApxVersionHashes(NSDictionary *schema) {
  NSMutableDictionary *hashes = [NSMutableDictionary dictionary];
  for (NSString *name in schema) hashes[name] = versionHash(name, schema[name]);
  return [hashes copy];
}

@interface NSFetchIndexDescription ()
@property (nonatomic, readwrite, weak) NSEntityDescription *entity;
@end
@interface NSFetchIndexElementDescription ()
@property (nonatomic, readwrite, weak) NSFetchIndexDescription *indexDescription;
@end
@implementation NSFetchIndexElementDescription
- (instancetype)initWithProperty:(NSPropertyDescription *)property collationType:(NSFetchIndexElementType)type {
  if ((self = [super init])) _property = property, _collationType = type, _ascending = YES;
  return self;
}
- (NSString *)propertyName { return _property.name; }
- (id)copyWithZone:(NSZone *)zone {
  NSFetchIndexElementDescription *e = [[NSFetchIndexElementDescription alloc] initWithProperty:_property collationType:_collationType];
  e.ascending = _ascending;
  return e;
}
@end
@implementation NSFetchIndexDescription
@synthesize elements = _elements;
- (instancetype)initWithName:(NSString *)name elements:(NSArray *)elements {
  if ((self = [super init])) _name = [name copy], self.elements = elements;
  return self;
}
- (NSArray *)elements { return _elements; }
- (void)setElements:(NSArray *)elements {
  _elements = [elements copy] ?: @[];
  for (NSFetchIndexElementDescription *e in _elements) e.indexDescription = self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSFetchIndexDescription *i = [[NSFetchIndexDescription alloc] initWithName:_name elements:[[NSArray alloc] initWithArray:_elements copyItems:YES]];
  i.partialIndexPredicate = _partialIndexPredicate;
  return i;
}
@end
@implementation NSDerivedAttributeDescription
@end
@interface NSEntityDescription ()
@property (readwrite, weak) NSEntityDescription *superentity;
@end
@implementation NSEntityDescription {
  NSArray *_own;  // the properties without those of the superentity
}
- (instancetype)init {
  if ((self = [super init])) {
    _managedObjectClassName = @"NSManagedObject";
    _subentities = @[];
    _uniquenessConstraints = @[];
    _indexes = @[];
    self.properties = @[];
  }
  return self;
}
@synthesize properties = _properties;
- (void)setIndexes:(NSArray<NSFetchIndexDescription *> *)indexes {
  _indexes = [indexes copy] ?: @[];
  for (NSFetchIndexDescription *i in _indexes) i.entity = self;
}
- (NSData *)versionHash { return versionHash(self.name, ApxEntitySchema(self)); }
- (void)setSubentities:(NSArray *)subentities {
  _subentities = [subentities copy];
  for (NSEntityDescription *e in _subentities) e.superentity = self;
  [self _apxInherit];
}
- (NSDictionary *)subentitiesByName {
  return [NSDictionary dictionaryWithObjects:_subentities forKeys:[_subentities valueForKey:@"name"]];
}
- (BOOL)isKindOfEntity:(NSEntityDescription *)entity {
  for (NSEntityDescription *e = self; e; e = e.superentity) if (e == entity) return YES;
  return NO;
}
- (NSArray *)relationshipsWithDestinationEntity:(NSEntityDescription *)entity {
  NSMutableArray *found = [NSMutableArray array];
  for (NSRelationshipDescription *r in _relationshipsByName.allValues) if (r.destinationEntity == entity) [found addObject:r];
  return found;
}
- (NSArray *)_apxUnique {
  NSMutableArray *all = [NSMutableArray array];
  for (NSEntityDescription *e = self; e; e = e.superentity)
    for (NSArray *constraint in e.uniquenessConstraints) {
      NSMutableArray *names = [NSMutableArray array];
      for (id item in constraint) [names addObject:[item isKindOfClass:NSString.class] ? item : [item name]];
      if (names.count) [all addObject:names];
    }
  return all;
}
- (void)setProperties:(NSArray *)properties {
  _own = [properties copy];
  [self _apxInherit];
}
- (void)_apxInherit {
  NSMutableArray *every = [NSMutableArray array];
  NSSet *names = [NSSet setWithArray:[_own valueForKey:@"name"]];
  for (NSPropertyDescription *p in self.superentity.properties) if (![names containsObject:p.name]) [every addObject:p];
  [every addObjectsFromArray:_own];
  _properties = [every copy];
  [self _apxIndex];
  for (NSEntityDescription *e in _subentities) [e _apxInherit];
}
- (void)_apxIndex {
  NSMutableDictionary *attrs = [NSMutableDictionary dictionary], *rels = [NSMutableDictionary dictionary];
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSPropertyDescription *p in _properties) {
    if ([_own indexOfObjectIdenticalTo:p] != NSNotFound) p.entity = self;
    if (!p.name) continue;
    all[p.name] = p;
    if ([p isKindOfClass:NSAttributeDescription.class]) attrs[p.name] = p;
    if ([p isKindOfClass:NSRelationshipDescription.class]) rels[p.name] = p;
  }
  _propertiesByName = [all copy];
  _attributesByName = [attrs copy];
  _relationshipsByName = [rels copy];
}
- (Class)_apxClass {
  Class cls = NSClassFromString(self.managedObjectClassName ?: @"NSManagedObject");
  if (![cls isSubclassOfClass:NSManagedObject.class]) {
    apx_gap("Core Data: model class not found, using NSManagedObject");
    return NSManagedObject.class;
  }
  return cls;
}
- (NSDictionary *)_apxDefaults {
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  for (NSAttributeDescription *p in _attributesByName.allValues)
    if (!p.transient && p.defaultValue) values[p.name] = ApxStoredValue(p, p.defaultValue);
  return values;
}
+ (NSEntityDescription *)entityForName:(NSString *)name inManagedObjectContext:(NSManagedObjectContext *)context {
  return context._apxModel.entitiesByName[name];
}
+ (NSManagedObject *)insertNewObjectForEntityForName:(NSString *)name
                              inManagedObjectContext:(NSManagedObjectContext *)context {
  NSEntityDescription *entity = [self entityForName:name inManagedObjectContext:context];
  if (!entity) [NSException raise:NSInvalidArgumentException format:@"No entity named '%@' in this model.", name];
  return [[context._apxPlain ? NSManagedObject.class : entity._apxClass alloc] initWithEntity:entity insertIntoManagedObjectContext:context];
}
@end

// The keys below are those of CheckCoreData's own Inventory.xcdatamodel,
// compiled with momc. Read only the records we understand, never instantiate
// the classes named by an archive. Two passes for cyclic relationships.
static id ref(NSArray *objects, __APXArchiverUID *uid) {
  return [uid isKindOfClass:__APXArchiverUID.class] && uid->_value && uid->_value < objects.count
      ? objects[uid->_value] : nil;
}
// Whatever a record says beyond what we know of must not be ignored silently: a rule of validation, for example.
static void leftOver(NSArray *objects, NSDictionary *record, NSSet *known, NSString *owner) {
  for (NSString *key in record) {
    if ([known containsObject:key]) continue;
    id value = [record[key] isKindOfClass:__APXArchiverUID.class] ? ref(objects, record[key]) : record[key];
    if ([value isKindOfClass:NSDictionary.class] && value[@"NS.objects"]) value = [value[@"NS.objects"] count] ? value : nil;
    if (!value || [value isEqual:@NO] || [value isEqual:@""]) continue;
    apx_gap([NSString stringWithFormat:@"Core Data: %@ of %@ in a compiled model", key, owner].UTF8String);
  }
}
// GUESS: no compiled model of ours has constraints. The key is what the gaps of other models named; taken are lists of lists of names
// of attributes, or of attributes; anything else is a gap.
static NSArray *constraints(NSArray *objects, id list, NSString *owner) {
  NSMutableArray *all = [NSMutableArray array];
  NSArray *groups = [list isKindOfClass:NSDictionary.class] ? list[@"NS.objects"] : nil;
  for (id group in groups) {
    NSDictionary *members = ref(objects, group);
    NSMutableArray *names = [NSMutableArray array];
    for (id item in [members isKindOfClass:NSDictionary.class] ? members[@"NS.objects"] : nil) {
      id value = ref(objects, item);
      if ([value isKindOfClass:NSDictionary.class]) value = ref(objects, value[@"NSPropertyName"]);
      if ([value isKindOfClass:NSString.class]) [names addObject:value];
    }
    if (!names.count || names.count != [members[@"NS.objects"] count]) {
      apx_gap([NSString stringWithFormat:@"Core Data: uniqueness constraints of %@ in a compiled model", owner].UTF8String);
      return @[];
    }
    [all addObject:names];
  }
  return all;
}
static NSDictionary *userInfo(NSArray *objects, id uid) {
  NSDictionary *record = ref(objects, uid);
  if (![record isKindOfClass:NSDictionary.class]) return nil;
  NSArray *keys = record[@"NS.keys"], *values = record[@"NS.objects"];
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  for (NSUInteger i = 0; i < MIN(keys.count, values.count); i++) {
    id key = ref(objects, keys[i]), value = ref(objects, values[i]);
    if ([key isKindOfClass:NSString.class] && [value isKindOfClass:NSString.class]) info[key] = value;
  }
  return info;
}
// GUESS: no compiled model of ours has configurations either. Taken is a dictionary of lists of entities, or of their names.
static NSDictionary *configurations(NSArray *objects, id record, NSDictionary *entities) {
  if (!record) return @{};
  NSArray *names = [record isKindOfClass:NSDictionary.class] ? record[@"NS.keys"] : nil, *lists = names ? record[@"NS.objects"] : nil;
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSUInteger i = 0; i < names.count && i < lists.count; i++) {
    NSString *name = ref(objects, names[i]);
    NSDictionary *list = ref(objects, lists[i]);
    NSArray *members = [list isKindOfClass:NSDictionary.class] ? list[@"NS.objects"] : nil;
    NSMutableArray *found = [NSMutableArray array];
    for (id member in members) {
      id value = ref(objects, member);
      if ([value isKindOfClass:NSDictionary.class]) value = ref(objects, value[@"NSEntityName"]);
      if ([value isKindOfClass:NSString.class] && entities[value]) [found addObject:entities[value]];
    }
    if ([name isKindOfClass:NSString.class] && members && found.count == members.count) all[name] = found;
  }
  if (!names || all.count != names.count) apx_gap("Core Data: configurations in a compiled model");
  return all;
}
static NSArray *readModel(NSData *data, NSDictionary **named) {
  NSDictionary *archive = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
  NSArray *objects = archive[@"$objects"];
  NSDictionary *root = ref(objects, archive[@"$top"][@"root"]);
  NSArray *records = ref(objects, root[@"NSEntities"])[@"NS.objects"];
  NSSet *rootKeys = [NSSet setWithArray:@[@"NSEntities", @"CDMCompilerToolVersion", @"CDMCompilerXcodeVersion", @"NSVersionIdentifiers", @"NSConfigurations", @"$class"]];
  leftOver(objects, root, rootKeys, @"the model");
  // Fetch indexes make a store faster, not different.
  NSSet *entityKeys = [NSSet setWithArray:@[@"NSEntityName", @"$class", @"NSClassNameForEntity", @"NSUserInfo", @"NSSubentities",
      @"NSVersionHashModifier", @"NSProperties", @"NSRenamingIdentifier", @"NSManagedObjectModel", @"NSSuperentity",
      @"NSFetchIndexDescriptions", @"NSUniqueTuples", @"NSUniquenessConstraints", @"NSIsAbstract", @"_P"]];
  NSSet *propertyKeys = [NSSet setWithArray:@[@"_P", @"NSDestinationEntity", @"NSEntity", @"NSDeleteRule", @"$class", @"NSInverseRelationship",
      @"_NSInverseRelationshipName", @"NSIsOptional", @"NSMaxCount", @"NSPropertyName", @"NSRenamingIdentifier", @"NSMinCount",
      @"_NSDestinationEntityName", @"NSIsOrdered", @"NSFlagsKey", @"NSAttributeType", @"NSDefaultValue", @"NSValueTransformerName",
      @"NSIsTransient", @"NSAttributeValueClassName", @"NSUserInfo", @"NSVersionHashModifier"]];
  NSMutableDictionary *entities = [NSMutableDictionary dictionary], *supers = [NSMutableDictionary dictionary];
  NSMutableDictionary *relations = [NSMutableDictionary dictionary];
  for (id record in records) {
    NSDictionary *info = ref(objects, record);
    NSEntityDescription *entity = [NSEntityDescription new];
    entity.name = ref(objects, info[@"NSEntityName"]);
    if (!entity.name.length) return nil;
    leftOver(objects, info, entityKeys, entity.name);
    NSString *super = ref(objects, info[@"NSSuperentity"])[@"NSEntityName"] ? ref(objects, ref(objects, info[@"NSSuperentity"])[@"NSEntityName"]) : nil;
    if (super) supers[entity.name] = super;
    entity.abstract = [info[@"NSIsAbstract"] boolValue];
    entity.managedObjectClassName = ref(objects, info[@"NSClassNameForEntity"]) ?: @"NSManagedObject";
    entity.renamingIdentifier = ref(objects, info[@"NSRenamingIdentifier"]);
    entity.userInfo = userInfo(objects, info[@"NSUserInfo"]);
    entity.uniquenessConstraints = constraints(objects, ref(objects, info[@"NSUniqueTuples"] ?: info[@"NSUniquenessConstraints"]), entity.name);
    entities[entity.name] = entity;
    NSMutableArray *properties = [NSMutableArray array];
    for (__APXArchiverUID *uid in ref(objects, info[@"NSProperties"])[@"NS.objects"]) {
      NSDictionary *p = ref(objects, uid);
      NSString *kind = ref(objects, p[@"$class"])[@"$classname"];
      NSPropertyDescription *property;
      NSString *name = ref(objects, p[@"NSPropertyName"]);
      if (!name.length) return nil;
      if ([kind isEqual:@"NSAttributeDescription"]) {
        NSAttributeDescription *a = [NSAttributeDescription new];
        a.attributeType = [p[@"NSAttributeType"] unsignedIntegerValue];
        a.valueTransformerName = ref(objects, p[@"NSValueTransformerName"]);
        a.attributeValueClassName = ref(objects, p[@"NSAttributeValueClassName"]);
        id value = ref(objects, p[@"NSDefaultValue"]);
        if ([value isKindOfClass:NSDictionary.class]) {
          // A date, a UUID, a URL or a decimal number: our own unarchiver makes these, and nothing else is asked of it.
          NSDictionary *one = @{@"$archiver":@"NSKeyedArchiver", @"$version":@100000, @"$objects":objects, @"$top":@{@"root":p[@"NSDefaultValue"]}};
          NSData *bytes = [NSPropertyListSerialization dataWithPropertyList:one format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
          NSSet *classes = [NSSet setWithArray:@[NSDate.class, NSUUID.class, NSURL.class, NSDecimalNumber.class, NSData.class]];
          value = bytes ? [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:bytes error:NULL] : nil;
          if (!value) apx_gap([NSString stringWithFormat:@"Core Data: default value of %@.%@ in a compiled model (%@)", entity.name, name,
                                  ref(objects, ref(objects, p[@"NSDefaultValue"])[@"$class"])[@"$classname"]].UTF8String);
        }
        a.defaultValue = value;
        property = a;
      } else if ([kind isEqual:@"NSRelationshipDescription"]) {
        NSRelationshipDescription *r = [NSRelationshipDescription new];
        r.ordered = [p[@"NSIsOrdered"] boolValue];
        r.minCount = [p[@"NSMinCount"] unsignedIntegerValue];
        r.maxCount = [p[@"NSMaxCount"] unsignedIntegerValue];
        r.deleteRule = [p[@"NSDeleteRule"] unsignedIntegerValue];
        relations[@(uid->_value)] = r;
        property = r;
      } else {
        apx_gap([NSString stringWithFormat:@"Core Data: %@ %@.%@ in a compiled model", kind, entity.name, name].UTF8String);
        continue;
      }
      leftOver(objects, p, propertyKeys, [NSString stringWithFormat:@"%@.%@", entity.name, name]);
      property.name = name;
      property.optional = [p[@"NSIsOptional"] boolValue];
      property.transient = [p[@"NSIsTransient"] boolValue];
      property.renamingIdentifier = ref(objects, p[@"NSRenamingIdentifier"]);
      property.userInfo = userInfo(objects, p[@"NSUserInfo"]);
      [properties addObject:property];
    }
    entity.properties = properties;
    for (NSArray *names in entity.uniquenessConstraints)
      for (NSString *name in names)
        if (!entity.attributesByName[name] && !entity.relationshipsByName[name] && !super)
          apx_gap([NSString stringWithFormat:@"Core Data: uniqueness constraints of %@ in a compiled model (%@)", entity.name, name].UTF8String);
  }
  for (NSString *name in supers) {
    NSEntityDescription *super = entities[supers[name]];
    if (!super) return nil;
    super.subentities = [super.subentities arrayByAddingObject:entities[name]];
  }
  for (NSNumber *i in relations) {
    NSDictionary *p = objects[i.unsignedIntegerValue];
    NSRelationshipDescription *r = relations[i];
    r.destinationEntity = entities[ref(objects, p[@"_NSDestinationEntityName"])];
    if (!r.destinationEntity) return nil;
    NSString *inverse = ref(objects, p[@"_NSInverseRelationshipName"]);
    if (inverse) r.inverseRelationship = r.destinationEntity.relationshipsByName[inverse];
  }
  *named = configurations(objects, ref(objects, root[@"NSConfigurations"]), entities);
  return entities.count ? entities.allValues : nil;
}

@implementation NSManagedObjectModel {
  NSMutableDictionary<NSString *, NSArray *> *_byConfiguration;
  NSMutableDictionary<NSString *, NSFetchRequest *> *_templates;
  NSString *_checksum;  // as Xcode wrote it down, nil: a model of code
}
- (NSString *)versionChecksum {
  if (_checksum) return _checksum;
  NSMutableData *all = [NSMutableData data];
  NSDictionary<NSString *, NSData *> *hashes = self.entityVersionHashesByName;
  for (NSString *name in [hashes.allKeys sortedArrayUsingSelector:@selector(compare:)]) [all appendData:hashes[name]];
  unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(all.bytes, (CC_LONG)all.length, bytes);
  return [[NSData dataWithBytes:bytes length:16] base64EncodedStringWithOptions:0];
}
- (NSDictionary *)entityVersionHashesByName { return ApxVersionHashes([self _apxSchema:nil]); }
- (BOOL)isConfiguration:(NSString *)configuration compatibleWithStoreMetadata:(NSDictionary *)metadata {
  if (configuration && ![self entitiesForConfiguration:configuration]) return NO;
  NSDictionary *schema = [self _apxSchema:configuration];
  if (metadata[NSStoreModelVersionHashesKey])
    return [ApxVersionHashes(schema) isEqual:metadata[NSStoreModelVersionHashesKey]];
  return [schema isEqual:metadata[@"apxSchema"]];
}
- (instancetype)init {
  if ((self = [super init])) {
    _byConfiguration = [NSMutableDictionary dictionary];
    _templates = [NSMutableDictionary dictionary];
    _versionIdentifiers = [NSSet set];
    self.entities = @[];
  }
  return self;
}
+ (NSManagedObjectModel *)modelByMergingModels:(NSArray *)models {
  NSMutableArray *entities = [NSMutableArray array];
  for (NSManagedObjectModel *m in models) [entities addObjectsFromArray:m.entities];
  if (!models.count) return nil;
  NSManagedObjectModel *model = [self new];
  model.entities = entities;
  for (NSManagedObjectModel *m in models)
    for (NSString *name in m->_byConfiguration)
      model->_byConfiguration[name] = [model->_byConfiguration[name] ?: @[] arrayByAddingObjectsFromArray:m->_byConfiguration[name]];
  return model;
}
- (NSArray *)configurations { return _byConfiguration.allKeys; }
- (NSArray *)entitiesForConfiguration:(NSString *)name { return name ? _byConfiguration[name] : _entities; }
- (void)setEntities:(NSArray *)entities forConfiguration:(NSString *)name {
  for (id e in entities) if ([_entities indexOfObjectIdenticalTo:e] == NSNotFound)
    [NSException raise:NSInvalidArgumentException format:@"An entity of configuration %@ is not in the model.", name];
  _byConfiguration[name] = [entities copy];
}
- (NSDictionary *)fetchRequestTemplatesByName { return [_templates copy]; }
- (NSFetchRequest *)fetchRequestTemplateForName:(NSString *)name { return _templates[name]; }
- (void)setFetchRequestTemplate:(NSFetchRequest *)request forName:(NSString *)name { _templates[name] = request; }
- (NSFetchRequest *)fetchRequestFromTemplateWithName:(NSString *)name substitutionVariables:(NSDictionary *)variables {
  NSFetchRequest *copy = [_templates[name] copy];
  if (copy.predicate) copy.predicate = [copy.predicate predicateWithSubstitutionVariables:variables];
  return copy;
}
- (id)copyWithZone:(NSZone *)zone {
  NSManagedObjectModel *copy = [NSManagedObjectModel modelByMergingModels:@[self]];
  copy->_checksum = _checksum;
  return copy;
}
@synthesize entities = _entities;
- (void)setEntities:(NSArray *)entities {
  _entities = [entities copy];
  NSMutableDictionary *byName = [NSMutableDictionary dictionary];
  for (NSEntityDescription *e in _entities) {
    if (e.name) byName[e.name] = e;
    ApxRegisterEntity(e);
  }
  _entitiesByName = [byName copy];
}
// Every version in the bundles, one after the other: that which made a store.
+ (NSManagedObjectModel *)mergedModelFromBundles:(NSArray *)bundles forStoreMetadata:(NSDictionary *)metadata {
  for (NSBundle *bundle in bundles ?: @[NSBundle.mainBundle]) {
    NSMutableArray<NSURL *> *files = [NSMutableArray arrayWithArray:[bundle URLsForResourcesWithExtension:@"mom" subdirectory:nil] ?: @[]];
    for (NSURL *folder in [bundle URLsForResourcesWithExtension:@"momd" subdirectory:nil])
      for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder.path error:NULL])
        if ([file.pathExtension isEqual:@"mom"]) [files addObject:[folder URLByAppendingPathComponent:file]];
    for (NSURL *url in files) {
      NSManagedObjectModel *m = [[self alloc] initWithContentsOfURL:url];
      if ([m isConfiguration:nil compatibleWithStoreMetadata:metadata]) return m;
    }
  }
  NSManagedObjectModel *all = [self mergedModelFromBundles:bundles];
  return [all isConfiguration:nil compatibleWithStoreMetadata:metadata] ? all : nil;
}
+ (NSManagedObjectModel *)mergedModelFromBundles:(NSArray *)bundles {
  NSMutableArray *models = [NSMutableArray array];
  for (NSBundle *bundle in bundles ?: @[NSBundle.mainBundle])
    for (NSString *ext in @[@"momd", @"mom"])
      for (NSURL *url in [bundle URLsForResourcesWithExtension:ext subdirectory:nil]) {
        NSManagedObjectModel *m = [[self alloc] initWithContentsOfURL:url];
        if (!m) return nil;
        [models addObject:m];
      }
  return [self modelByMergingModels:models];
}
- (instancetype)initWithContentsOfURL:(NSURL *)url {
  if (!(self = [self init])) return nil;
  @try {
    if ([url.pathExtension isEqual:@"momd"]) {
      NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[url URLByAppendingPathComponent:@"VersionInfo.plist"]];
      NSString *version = info[@"NSManagedObjectModel_CurrentVersionName"];
      if (version) url = [url URLByAppendingPathComponent:[version stringByAppendingPathExtension:@"mom"]];
      else {
        NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:url.path error:NULL];
        NSMutableArray *models = [NSMutableArray array];
        for (NSString *file in files) if ([file.pathExtension isEqual:@"mom"]) [models addObject:file];
        if (models.count != 1) return nil;
        url = [url URLByAppendingPathComponent:models.firstObject];
      }
    }
    NSData *data = [NSData dataWithContentsOfURL:url];
    NSDictionary *named;
    NSArray *entities = data ? readModel(data, &named) : nil;
    if (entities) {
      self.entities = entities;
      _checksum = ApxModelChecksum(url);
      [_byConfiguration addEntriesFromDictionary:named];
      return self;
    }
  } @catch (NSException *e) { /* invalid model */ }
  apx_gap("Core Data: unreadable or unsupported compiled model");
  return nil;
}
@end
