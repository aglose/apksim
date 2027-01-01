#import "Managed_Private.h"
#import <objc/runtime.h>

@implementation NSManagedObjectID {
  NSUInteger _hash;
}
@synthesize _apxKey = _key;
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)_apxKey { return _persistentStore ? [_persistentStore _apxKeyNow:_key] : _key; }
- (NSString *)_apxName {  // what one sees of it: in a store of the app's own its reference there
  return _temporaryID ? _key : [_persistentStore _apxReferenceOf:self._apxKey] ?: _key;
}
- (void)set_apxKey:(NSString *)key { _key = [key copy], _hash = 0; }
// Never another one for as long as the ID lives, as it may be in a set: the key stays when the object is saved or deleted.
- (NSUInteger)hash {
  if (!_hash) _hash = self._apxKey.hash;
  return _hash;
}
- (BOOL)isEqual:(NSManagedObjectID *)other {
  return self == other || ([other isKindOfClass:NSManagedObjectID.class] && [self._apxKey isEqual:other._apxKey]);
}
- (NSURL *)URIRepresentation {
  // Without a store the host part is empty, as in the temporary identifiers of Core Data.
  return [NSURL URLWithString:[NSString stringWithFormat:@"x-coredata://%@/%@/%@%@", _temporaryID ? @"" : _persistentStore.identifier ?: @"",
                               _entity.name, _temporaryID ? @"t" : @"p", self._apxName]];
}
@end

NSString *ApxNewKey(void) {
  static uint64_t last;
  static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
  uint64_t now = (uint64_t)(NSDate.date.timeIntervalSince1970 * 1e6);
  os_unfair_lock_lock(&lock);
  last = now = MAX(now, last + 1);
  os_unfair_lock_unlock(&lock);
  return [NSString stringWithFormat:@"%016llx-%08x", now, arc4random()];
}

// @NSManaged and @dynamic both leave these selectors for the framework to
// supply. Use the class's property encoding when available: an integer column
// can be exposed as NSNumber as well as a scalar. Float arguments use FP registers.
static NSString *accessor(NSString *prefix, NSString *key, NSString *suffix) {
  return [NSString stringWithFormat:@"%@%@%@%@:", prefix, [key substringToIndex:1].uppercaseString,
          [key substringFromIndex:1], suffix];
}
static NSString *setter(NSString *key) { return accessor(@"set", key, @""); }

// Generated to-many accessors all go through the same setter, including
// inverse maintenance, context ownership checks and change notifications.
static void changeMembers(NSManagedObject *o, SEL sel, id value) {
  NSString *name = NSStringFromSelector(sel);
  BOOL adding = [name hasPrefix:@"add"];
  NSString *prefix = adding ? @"add" : @"remove";
  for (NSRelationshipDescription *r in o.entity.relationshipsByName.allValues) {
    if (!r.toMany) continue;
    BOOL single = [name isEqual:accessor(prefix, r.name, @"Object")];
    if (!single && ![name isEqual:accessor(prefix, r.name, @"")]) continue;
    id changed = [[o valueForKey:r.name] mutableCopy];
    for (id item in single ? @[value] : value) {
      if (adding) [changed addObject:item]; else [changed removeObject:item];
    }
    [o setValue:changed forKey:r.name];
    return;
  }
  [o doesNotRecognizeSelector:sel];
}
// Keep the scalar index and object arguments in the order of the public
// indexed KVC selectors. Bulk replacement may swap two existing members.
typedef NS_ENUM(int, IndexedEdit) { InsertOne, RemoveOne, ReplaceOne, InsertMany, RemoveMany, ReplaceMany };
static NSString *indexedName(NSString *key, IndexedEdit edit) {
  switch (edit) {
    case InsertOne: return accessor(@"insertObject:in", key, @"AtIndex");
    case RemoveOne: return accessor(@"removeObjectFrom", key, @"AtIndex");
    case ReplaceOne: return accessor(@"replaceObjectIn", key, @"AtIndex:withObject");
    case InsertMany: return accessor(@"insert", key, @":atIndexes");
    case RemoveMany: return accessor(@"remove", key, @"AtIndexes");
    case ReplaceMany: {
      NSString *stem = [[key substringToIndex:1].uppercaseString stringByAppendingString:[key substringFromIndex:1]];
      return [NSString stringWithFormat:@"replace%@AtIndexes:with%@:", stem, stem];
    }
  }
}
static void indexedEdit(NSManagedObject *o, SEL sel, IndexedEdit edit, NSUInteger index, NSIndexSet *indexes, id value) {
  NSString *name = NSStringFromSelector(sel);
  for (NSRelationshipDescription *r in o.entity.relationshipsByName.allValues) {
    if (!r.ordered || ![name isEqual:indexedName(r.name, edit)]) continue;
    NSMutableOrderedSet *next = [[o valueForKey:r.name] mutableCopy];
    switch (edit) {
      case InsertOne: [next insertObject:value atIndex:index]; break;
      case RemoveOne: [next removeObjectAtIndex:index]; break;
      case ReplaceOne: [next replaceObjectAtIndex:index withObject:value]; break;
      case InsertMany: [next insertObjects:value atIndexes:indexes]; break;
      case RemoveMany: [next removeObjectsAtIndexes:indexes]; break;
      case ReplaceMany: {
        NSMutableArray *items = [next.array mutableCopy];
        [items replaceObjectsAtIndexes:indexes withObjects:value];
        next = [NSMutableOrderedSet orderedSetWithArray:items];
        break;
      }
    }
    [o setValue:next forKey:r.name];
    return;
  }
  [o doesNotRecognizeSelector:sel];
}
static void insertOne(NSManagedObject *o, SEL s, id v, NSUInteger i) { indexedEdit(o, s, InsertOne, i, nil, v); }
static void removeOne(NSManagedObject *o, SEL s, NSUInteger i) { indexedEdit(o, s, RemoveOne, i, nil, nil); }
static void replaceOne(NSManagedObject *o, SEL s, NSUInteger i, id v) { indexedEdit(o, s, ReplaceOne, i, nil, v); }
static void insertMany(NSManagedObject *o, SEL s, NSArray *a, NSIndexSet *i) { indexedEdit(o, s, InsertMany, 0, i, a); }
static void removeMany(NSManagedObject *o, SEL s, NSIndexSet *i) { indexedEdit(o, s, RemoveMany, 0, i, nil); }
static void replaceMany(NSManagedObject *o, SEL s, id first, id second) {
  // The public KVC convention takes indexes first. Our macOS Core Data
  // client also needed to pass them second for the generated method.
  if ([second isKindOfClass:NSIndexSet.class]) indexedEdit(o, s, ReplaceMany, 0, second, first);
  else indexedEdit(o, s, ReplaceMany, 0, first, second);
}

static void setObject(NSManagedObject *o, SEL sel, id v) {
  NSString *name = NSStringFromSelector(sel);
  for (NSString *key in o.entity.propertiesByName) {
    if ([name isEqual:setter(key)]) { [o setValue:v forKey:key]; return; }
    if ([name isEqual:accessor(@"setPrimitive", key, @"")]) { [o setPrimitiveValue:v forKey:key]; return; }
  }
  [o doesNotRecognizeSelector:sel];
}
static id getObject(NSManagedObject *o, SEL sel) {
  NSString *name = NSStringFromSelector(sel);
  if (o.entity.propertiesByName[name]) return [o valueForKey:name];
  for (NSString *key in o.entity.propertiesByName)
    if ([accessor(@"primitive", key, @"") isEqual:[name stringByAppendingString:@":"]]) return [o primitiveValueForKey:key];
  [o doesNotRecognizeSelector:sel];
  return nil;
}
#define SCALAR(T, suffix, accessor) \
  static T get##suffix(NSManagedObject *o, SEL s) { return [getObject(o, s) accessor]; } \
  static void set##suffix(NSManagedObject *o, SEL s, T v) { setObject(o, s, @(v)); }
SCALAR(BOOL, Bool, boolValue)
SCALAR(short, Short, shortValue)
SCALAR(int, Int, intValue)
SCALAR(long long, Long, longLongValue)
SCALAR(double, Double, doubleValue)
SCALAR(float, Float, floatValue)

static NSHashTable *known;
void ApxRegisterEntity(NSEntityDescription *entity) {
  @synchronized (NSManagedObject.class) {
    if (!known) known = [NSHashTable weakObjectsHashTable];
    [known addObject:entity];
  }
}
@interface NSEntityDescription (ApxAccessors)
@property (nonatomic) Class _apxReady;
@end
@implementation NSEntityDescription (ApxAccessors)
static char readyKey;
- (Class)_apxReady { return objc_getAssociatedObject(self, &readyKey); }
- (void)set_apxReady:(Class)cls { objc_setAssociatedObject(self, &readyKey, cls, OBJC_ASSOCIATION_ASSIGN); }
@end
static void installPair(Class cls, NSEntityDescription *entity, NSString *key, NSString *name);
static void installAccessors(Class cls, NSEntityDescription *entity) {
  if (cls == NSManagedObject.class || entity._apxReady == cls) return; // different entities share this class and use KVC
  entity._apxReady = cls;
  for (NSString *key in entity.propertiesByName) {
    if (!key.length) continue;
    NSRelationshipDescription *r = entity.relationshipsByName[key];
    if (r.toMany && r.ordered) {
      static const struct { IndexedEdit edit; IMP imp; const char *encoding; } methods[] = {
        {InsertOne, (IMP)insertOne, "v@:@Q"}, {RemoveOne, (IMP)removeOne, "v@:Q"},
        {ReplaceOne, (IMP)replaceOne, "v@:Q@"}, {InsertMany, (IMP)insertMany, "v@:@@"},
        {RemoveMany, (IMP)removeMany, "v@:@"}, {ReplaceMany, (IMP)replaceMany, "v@:@@"}
      };
      for (size_t i = 0; i < sizeof methods / sizeof *methods; i++) {
        SEL sel = NSSelectorFromString(indexedName(key, methods[i].edit));
        if (!class_getInstanceMethod(cls, sel)) class_addMethod(cls, sel, methods[i].imp, methods[i].encoding);
      }
    }
    if (r.toMany) {
      for (NSString *prefix in @[@"add", @"remove"]) for (NSString *suffix in @[@"Object", @""]) {
        SEL sel = NSSelectorFromString(accessor(prefix, key, suffix));
        if (!class_getInstanceMethod(cls, sel)) class_addMethod(cls, sel, (IMP)changeMembers, "v@:@");
      }
    }
    // `primitiveKey`, which custom accessors use.
    NSString *primitive = accessor(@"primitive", key, @"");
    primitive = [primitive substringToIndex:primitive.length - 1];
    installPair(cls, entity, key, primitive);
    installPair(cls, entity, key, key);
  }
}
static void installPair(Class cls, NSEntityDescription *entity, NSString *key, NSString *name) {
  {
    SEL read = NSSelectorFromString(name), write = NSSelectorFromString(setter(name));
    if (class_getInstanceMethod(cls, read) && class_getInstanceMethod(cls, write)) return;
    objc_property_t prop = class_getProperty(cls, name.UTF8String);
    const char *encoding = prop ? property_getAttributes(prop) : NULL;
    char type = encoding && *encoding == 'T' ? encoding[1] : '@';
    if (!encoding && name == key) {
      switch (entity.attributesByName[key].attributeType) {
        case NSBooleanAttributeType: type = 'B'; break;
        case NSInteger16AttributeType: type = 's'; break;
        case NSInteger32AttributeType: type = 'i'; break;
        case NSInteger64AttributeType: type = 'q'; break;
        case NSFloatAttributeType: type = 'f'; break;
        case NSDoubleAttributeType: type = 'd'; break;
        default: break;
      }
    }
#define INSTALL(code, suffix) \
    do { if (!class_getInstanceMethod(cls, read)) class_addMethod(cls, read, (IMP)get##suffix, code "@:"); \
         if (!class_getInstanceMethod(cls, write)) class_addMethod(cls, write, (IMP)set##suffix, "v@:" code); } while (0)
    switch (type) {
      case 'B': case 'c': INSTALL("B", Bool); break;
      case 's': INSTALL("s", Short); break;
      case 'i': INSTALL("i", Int); break;
      case 'q': INSTALL("q", Long); break;
      case 'd': INSTALL("d", Double); break;
      case 'f': INSTALL("f", Float); break;
      case '@': INSTALL("@", Object); break;
      default: apx_gap("Core Data: unsupported managed property encoding"); break;
    }
  }
}

// The transformers that read archives do so in their forward direction, as their names say; an app's own ones make the
// data in that direction.
static id transformed(NSAttributeDescription *a, id value, BOOL store) {
  NSString *name = a.valueTransformerName;
  if (!name.length) name = NSKeyedUnarchiveFromDataTransformerName;
  NSValueTransformer *t = [NSValueTransformer valueTransformerForName:name];
  if (!t) [NSException raise:NSInvalidArgumentException format:@"No value transformer named %@ for the attribute %@.", name, a.name];
  BOOL reads = [t isKindOfClass:NSSecureUnarchiveFromDataTransformer.class] || [name isEqual:NSKeyedUnarchiveFromDataTransformerName] ||
               [name isEqual:NSUnarchiveFromDataTransformerName];
  id result = store == reads ? [t reverseTransformedValue:value] : [t transformedValue:value];
  if (store && ![result isKindOfClass:NSData.class])
    [NSException raise:NSInvalidArgumentException format:@"The transformer %@ gave no data for the attribute %@.", name, a.name];
  return result;
}
// The dictionary of a composite attribute, with each value as its element has it.
static NSDictionary *composite(NSAttributeDescription *a, NSDictionary *values, id (*convert)(NSAttributeDescription *, id)) {
  if (![values isKindOfClass:NSDictionary.class])
    [NSException raise:NSInvalidArgumentException format:@"The composite attribute %@ takes a dictionary, not %@.", a.name, values];
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSAttributeDescription *e in [a isKindOfClass:NSCompositeAttributeDescription.class] ? [(NSCompositeAttributeDescription *)a elements] : @[]) {
    id value = values[e.name];
    if (e.name && value && value != NSNull.null) all[e.name] = convert(e, value);
  }
  return [all copy];
}
id ApxLiveValue(NSAttributeDescription *attribute, id v) {
  if (!v) return nil;
  switch (attribute.attributeType) {
    case NSUUIDAttributeType: return [[NSUUID alloc] initWithUUIDString:v];
    case NSURIAttributeType: return [NSURL URLWithString:v];
    case NSDecimalAttributeType: return [NSDecimalNumber decimalNumberWithString:v];
    case NSTransformableAttributeType: return attribute.transient ? v : transformed(attribute, v, NO);
    case NSCompositeAttributeType: return composite(attribute, v, ApxLiveValue);
    default: return v;
  }
}
id ApxStoredValue(NSAttributeDescription *attribute, id value) {
  if (!value) return nil;
  if (attribute.transient && attribute.attributeType <= NSUndefinedAttributeType) return value;
  switch (attribute.attributeType) {
    case NSTransformableAttributeType: return attribute.transient ? value : transformed(attribute, value, YES);
    case NSCompositeAttributeType: return composite(attribute, value, ApxStoredValue);
    case NSUUIDAttributeType: return [value UUIDString];
    case NSURIAttributeType: return [value absoluteString];
    case NSDecimalAttributeType: return [value stringValue];
    default: return [value copy];
  }
}
static NSArray *members(NSRelationshipDescription *r, id value) {
  if (!value) return @[];
  return !r.toMany ? @[value] : r.ordered ? [value array] : [value allObjects];
}

// A merge can detach a previous member after the edit was recorded. Undo
// can only restore members still in this context, in their original order.
static id undoValue(NSRelationshipDescription *r, id previous, NSManagedObjectContext *context) {
  if (!r) return previous;
  if (!r.toMany) return [previous managedObjectContext] == context ? previous : nil;
  id kept = [previous mutableCopy];
  for (NSManagedObject *item in previous)
    if (item.managedObjectContext != context) [kept removeObject:item];
  return kept;
}

@interface NSManagedObject (ApxCombine)
- (void)_apxManagedObjectWillChange;
@end
@implementation NSManagedObject {
  NSMutableDictionary *_before;  // the members of a relationship between willChange and didChange
  NSMutableDictionary *_undoBefore;  // pending changes from custom primitive accessors too
  NSDictionary *_event;  // the values when the current event began
  NSMutableDictionary<NSString *, NSArray *> *_fetched;  // of fetched properties, until the object is a fault again
}
+ (NSEntityDescription *)entity {
  @synchronized (NSManagedObject.class) {
    for (NSEntityDescription *e in known.allObjects) if (e._apxClass == self) return e;
  }
  [NSException raise:NSInvalidArgumentException format:@"No entity for %@", NSStringFromClass(self)];
  return nil;
}
+ (NSFetchRequest *)fetchRequest { return [NSFetchRequest fetchRequestWithEntityName:self.entity.name]; }
- (instancetype)initWithContext:(NSManagedObjectContext *)context {
  for (NSEntityDescription *entity in context._apxModel.entities)
    if (entity._apxClass == self.class) return [self initWithEntity:entity insertIntoManagedObjectContext:context];
  [NSException raise:NSInvalidArgumentException format:@"No entity for %@", NSStringFromClass(self.class)];
  return nil;
}
- (instancetype)initWithEntity:(NSEntityDescription *)entity insertIntoManagedObjectContext:(NSManagedObjectContext *)context {
  if (entity.abstract) [NSException raise:NSInvalidArgumentException format:@"The entity %@ is abstract.", entity.name];
  if ((self = [super init])) {
    _entity = entity;
    installAccessors(self.class, entity);
    _objectID = [NSManagedObjectID new];
    _objectID.entity = entity;
    _objectID.temporaryID = YES;
    _objectID._apxKey = ApxNewKey();
    NSMutableDictionary *defaults = [entity._apxDefaults mutableCopy];
    for (NSAttributeDescription *a in entity.attributesByName.allValues)
      if (a.transient && a.defaultValue) defaults[a.name] = ApxStoredValue(a, a.defaultValue);
    self._apxValues = defaults;
    if (context) [context insertObject:self];
  }
  return self;
}
- (BOOL)isInserted { return [self.managedObjectContext _apxHas:self in:ApxInserted]; }
- (BOOL)isDeleted { return [self.managedObjectContext _apxHas:self in:ApxDeleted]; }
- (BOOL)isUpdated { return [self.managedObjectContext _apxHas:self in:ApxUpdated]; }
- (BOOL)hasChanges { return self.inserted || self.updated || self.deleted; }
- (BOOL)hasPersistentChangedValues {
  for (NSString *key in self.changedValues) if (![_entity.propertiesByName[key] isTransient]) return YES;
  return NO;
}
- (NSUInteger)faultingState { return self.fault ? 1 : 0; }
- (void)willAccessValueForKey:(NSString *)key { [self _apxWake]; }
- (void)didAccessValueForKey:(NSString *)key {}
- (void)willTurnIntoFault {}
- (void)didTurnIntoFault {}
- (void)awakeFromInsert {}
- (void)awakeFromFetch {}
- (void)prepareForDeletion {}
- (void)willSave {}
- (void)didSave {}
- (void)_apxWillChange {
  if ([self respondsToSelector:@selector(_apxManagedObjectWillChange)]) [self _apxManagedObjectWillChange];
}
// Reads what the store has now, not what it had when the fault was made.
- (void)_apxWake {
  if (!self.fault) return;
  NSDictionary *row = [self.managedObjectContext _apxStored:self.objectID._apxKey];
  if (row) self._apxCommitted = row[@"values"];
  else [self.managedObjectContext _apxInaccessible:self];
  self.fault = NO;
  self._apxValues = self._apxCommitted;
  [self awakeFromFetch];
}
- (void)_apxForget { _fetched = nil; }
- (id)primitiveValueForKey:(NSString *)key {
  [self _apxWake];
  NSPropertyDescription *property = _entity.propertiesByName[key];
  if ([property isKindOfClass:NSFetchedPropertyDescription.class]) {
    if (_fetched[key]) return _fetched[key];
    NSFetchRequest *request = [[(NSFetchedPropertyDescription *)property fetchRequest] copy];
    if (!request || !self.managedObjectContext) return nil;
    request.predicate = [request.predicate predicateWithSubstitutionVariables:@{@"FETCH_SOURCE":self, @"FETCHED_PROPERTY":property}];
    NSArray *result = [self.managedObjectContext executeFetchRequest:request error:NULL];
    if (!result) apx_gap("Core Data: failed to evaluate fetched property");
    else if (!_fetched) _fetched = [NSMutableDictionary dictionary];
    _fetched[key] = result;
    return result;
  }
  id v = self._apxValues[key];
  NSRelationshipDescription *r = _entity.relationshipsByName[key];
  if (r) {
    if (!r.toMany) return v ? [self.managedObjectContext _apxObject:v] : nil;
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *uuid in v) {
      id item = [self.managedObjectContext _apxObject:uuid];
      if (item) [items addObject:item];
    }
    // Mutable, as accessors that Xcode once generated change the primitive value in place.
    return r.ordered ? [NSMutableOrderedSet orderedSetWithArray:items] : [NSMutableSet setWithArray:items];
  }
  return ApxLiveValue(_entity.attributesByName[key], v);
}
- (BOOL)hasFaultForRelationshipNamed:(NSString *)key {
  NSRelationshipDescription *r = _entity.relationshipsByName[key];
  if (!r) [NSException raise:NSInvalidArgumentException format:@"%@ has no relationship %@.", _entity.name, key];
  return self.fault;
}
- (NSArray *)objectIDsForRelationshipNamed:(NSString *)key {
  id value = [self valueForKey:key];
  return [members(_entity.relationshipsByName[key], value) valueForKey:@"objectID"];
}
- (void)setPrimitiveValue:(id)value forKey:(NSString *)key {
  if (self.fault) [self primitiveValueForKey:key];
  NSRelationshipDescription *r = _entity.relationshipsByName[key];
  NSMutableDictionary *values = [self._apxValues mutableCopy];
  if (r) {
    NSMutableArray *ids = [NSMutableArray array];
    for (NSManagedObject *item in members(r, value)) {
      if (item.managedObjectContext != self.managedObjectContext || ![item.entity isKindOfEntity:r.destinationEntity])
        [NSException raise:NSInvalidArgumentException format:@"Invalid object assigned to relationship %@", key];
      [ids addObject:item.objectID._apxKey];
    }
    if (!r.ordered) [ids sortUsingSelector:@selector(compare:)];
    values[key] = r.toMany ? [ids copy] : ids.firstObject;
  } else values[key] = ApxStoredValue(_entity.attributesByName[key], value);
  self._apxValues = values;
}
- (id)valueForKey:(NSString *)key {
  NSPropertyDescription *p = _entity.propertiesByName[key];
  if (!p) return [super valueForKey:key];
  id value = [self primitiveValueForKey:key];
  return [_entity.relationshipsByName[key] isToMany] ? [value copy] : value;
}
- (void)setValue:(id)v forUndefinedKey:(NSString *)key {
  if (_entity.propertiesByName[key]) [self setValue:v forKey:key];
  else [super setValue:v forUndefinedKey:key];
}
- (void)_apxLink:(NSManagedObject *)other via:(NSRelationshipDescription *)r add:(BOOL)add {
  id old = [self valueForKey:r.name];
  if (r.toMany) {
    if ([old containsObject:other] == add) return;
    id next = [old mutableCopy];
    if (add) [next addObject:other]; else [next removeObject:other];
    [self setValue:next forKey:r.name];
  } else if (add || old == other) [self setValue:add ? other : nil forKey:r.name];
}
- (void)setValue:(id)value forKey:(NSString *)key {
  if (!_entity.propertiesByName[key]) { [super setValue:value forKey:key]; return; }
  if ([_entity.propertiesByName[key] isKindOfClass:NSFetchedPropertyDescription.class])
    [NSException raise:NSInvalidArgumentException format:@"Fetched property %@ is read only.", key];
  id old = [self primitiveValueForKey:key];
  if (old == value || [old isEqual:value]) return;
  [self willChangeValueForKey:key];
  [self setPrimitiveValue:value forKey:key];
  [self didChangeValueForKey:key];
}
// An app's own accessor wraps a change of the primitive value in these two. Both ways the inverse follows and the object
// counts as changed.
- (void)willChangeValueForKey:(NSString *)key {
  NSPropertyDescription *p = _entity.propertiesByName[key];
  if (p) {
    [self _apxWake];
    [self _apxWillChange];
    if (self.managedObjectContext.undoManager.undoRegistrationEnabled) {
      if (!_undoBefore) _undoBefore = [NSMutableDictionary dictionary];
      _undoBefore[key] = self._apxValues ?: @{};
    }
    if (!_event) _event = self._apxValues ?: @{};
    if (_entity.relationshipsByName[key].inverseRelationship) {
      if (!_before) _before = [NSMutableDictionary dictionary];
      _before[key] = members(_entity.relationshipsByName[key], [self primitiveValueForKey:key]);
    }
  }
  [super willChangeValueForKey:key];
}
- (void)didChangeValueForKey:(NSString *)key {
  NSRelationshipDescription *r = _entity.relationshipsByName[key];
  NSDictionary *prior = _undoBefore[key];
  if (prior) {
    [_undoBefore removeObjectForKey:key];
    id old = prior[key], new = self._apxValues[key];
    NSManagedObjectContext *context = self.managedObjectContext;
    if (old != new && ![old isEqual:new] && context.undoManager.undoRegistrationEnabled) {
      id previous = [self _apxLive:key of:prior];
      // The undo manager holds its target weakly. Capture the managed
      // object, whose reference to the context is also weak.
      [context.undoManager registerUndoWithTarget:context handler:^(NSManagedObjectContext *target) {
        if (self.managedObjectContext == target) [self setValue:undoValue(r, previous, target) forKey:key];
      }];
    }
  }
  NSArray *before = _before[key];
  if (before) {
    [_before removeObjectForKey:key];
    NSArray *after = members(r, [self primitiveValueForKey:key]);
    NSSet *old = [NSSet setWithArray:before], *new = [NSSet setWithArray:after];
    for (NSManagedObject *o in before)
      if (![new containsObject:o]) [o _apxLink:self via:r.inverseRelationship add:NO];
    for (NSManagedObject *o in after)
      if (![old containsObject:o]) [o _apxLink:self via:r.inverseRelationship add:YES];
  }
  [super didChangeValueForKey:key];
  if (_entity.propertiesByName[key]) [self.managedObjectContext _apxChanged:self];
}
// Accessors that Xcode generated before iOS 10 announce the change of a set and then make it in the primitive value,
// which is a copy here.
- (void)willChangeValueForKey:(NSString *)key withSetMutation:(NSKeyValueSetMutationKind)kind usingObjects:(NSSet *)objects {
  if (_entity.relationshipsByName[key]) [self willChangeValueForKey:key];
  else [super willChangeValueForKey:key withSetMutation:kind usingObjects:objects];
}
- (void)didChangeValueForKey:(NSString *)key withSetMutation:(NSKeyValueSetMutationKind)kind usingObjects:(NSSet *)objects {
  if (!_entity.relationshipsByName[key]) { [super didChangeValueForKey:key withSetMutation:kind usingObjects:objects]; return; }
  NSMutableSet *next = [self primitiveValueForKey:key];
  switch (kind) {
    case NSKeyValueUnionSetMutation: [next unionSet:objects]; break;
    case NSKeyValueMinusSetMutation: [next minusSet:objects]; break;
    case NSKeyValueIntersectSetMutation: [next intersectSet:objects]; break;
    case NSKeyValueSetSetMutation: [next setSet:objects]; break;
  }
  [self setPrimitiveValue:next forKey:key];
  [self didChangeValueForKey:key];
}

- (void)willChange:(NSKeyValueChange)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key {
  if (_entity.relationshipsByName[key]) [self willChangeValueForKey:key];
  else [super willChange:kind valuesAtIndexes:indexes forKey:key];
}
- (void)didChange:(NSKeyValueChange)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key {
  if (_entity.relationshipsByName[key]) [self didChangeValueForKey:key];
  else [super didChange:kind valuesAtIndexes:indexes forKey:key];
}
// The accessors of modelled properties tell observers themselves.
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
  @synchronized (NSManagedObject.class) {
    for (NSEntityDescription *e in known.allObjects) if (e.propertiesByName[key] && [self isSubclassOfClass:e._apxClass]) return NO;
  }
  return [super automaticallyNotifiesObserversForKey:key];
}

// ---- Validation ----
static NSError *invalid(NSManagedObject *o, NSString *key, id value, NSInteger code, NSString *text) {
  NSMutableDictionary *info = [@{NSValidationObjectErrorKey:o, NSValidationKeyErrorKey:key,
      NSLocalizedDescriptionKey:[NSString stringWithFormat:@"%@.%@: %@", o.entity.name, key, text]} mutableCopy];
  info[NSValidationValueErrorKey] = value;
  return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
}
- (BOOL)validateValue:(id *)value forKey:(NSString *)key error:(NSError **)error {
  NSPropertyDescription *p = _entity.propertiesByName[key];
  if (!p) return [super validateValue:value forKey:key error:error];
  if (![super validateValue:value forKey:key error:error]) return NO;  // the app's own validateKey:error:
  id v = *value == NSNull.null ? nil : *value;
  NSRelationshipDescription *r = _entity.relationshipsByName[key];
  NSError *problem = nil;
  NSUInteger count = r.toMany ? [v count] : v != nil;
  // GUESS: an empty to-many relationship that is not optional is as good as its least count, as published apps save such objects.
  if (!count && !p.optional && !(r.toMany && !r.minCount)) problem = invalid(self, key, v, NSValidationMissingMandatoryPropertyError, @"a value is required.");
  else if (r && count && count < r.minCount)
    problem = invalid(self, key, v, NSValidationRelationshipLacksMinimumCountError, @"too few objects.");
  else if (r && r.maxCount && count > r.maxCount)
    problem = invalid(self, key, v, NSValidationRelationshipExceedsMaximumCountError, @"too many objects.");
  else if (!r && v) {
    Class cls = NSClassFromString([(NSAttributeDescription *)p attributeValueClassName]);
    NSAttributeType type = [(NSAttributeDescription *)p attributeType];
    if (type == NSDecimalAttributeType) cls = NSNumber.class;
    if (cls && type != NSTransformableAttributeType && ![v isKindOfClass:cls])
      problem = invalid(self, key, v, NSManagedObjectValidationError,
                        [NSString stringWithFormat:@"%@ expected, not %@.", NSStringFromClass(cls), NSStringFromClass([v class])]);
  }
  NSArray *rules = p.validationPredicates, *warnings = p.validationWarnings;
  for (NSUInteger i = 0; v && !problem && i < rules.count; i++) {
    if ([rules[i] evaluateWithObject:v]) continue;
    BOOL number = [warnings[i] isKindOfClass:NSNumber.class];
    NSMutableDictionary *info = [invalid(self, key, v, 0, number ? @"the value breaks a rule." : warnings[i]).userInfo mutableCopy];
    info[NSValidationPredicateErrorKey] = rules[i];
    problem = [NSError errorWithDomain:NSCocoaErrorDomain code:number ? [warnings[i] integerValue] : NSManagedObjectValidationError userInfo:info];
  }
  if (problem && error) *error = problem;
  return !problem;
}
- (NSError *)_apxInvalid:(NSArray<NSError *> *)errors {
  if (errors.count < 2) return errors.firstObject;
  return [NSError errorWithDomain:NSCocoaErrorDomain code:NSValidationMultipleErrorsError
                         userInfo:@{NSDetailedErrorsKey:errors, NSLocalizedDescriptionKey:@"Several values are not valid."}];
}
- (BOOL)_apxValidate:(NSError **)error {
  NSMutableArray *errors = [NSMutableArray array];
  for (NSPropertyDescription *p in _entity.properties) {
    if (p.transient || [p isKindOfClass:NSFetchedPropertyDescription.class]) continue;
    id value = [self valueForKey:p.name], before = value;
    NSError *problem = nil;
    if (![self validateValue:&value forKey:p.name error:&problem])
      [errors addObject:problem ?: invalid(self, p.name, value, NSManagedObjectValidationError, @"not valid.")];
    else if (value != before) [self setValue:value forKey:p.name];
  }
  if (errors.count && error) *error = [self _apxInvalid:errors];
  return !errors.count;
}
- (BOOL)validateForInsert:(NSError **)error { return [self _apxValidate:error]; }
- (BOOL)validateForUpdate:(NSError **)error { return [self _apxValidate:error]; }
- (BOOL)validateForDelete:(NSError **)error {
  for (NSRelationshipDescription *r in _entity.relationshipsByName.allValues) {
    if (r.deleteRule != NSDenyDeleteRule || !members(r, [self valueForKey:r.name]).count) continue;
    if (error) *error = invalid(self, r.name, nil, NSValidationRelationshipDeniedDeleteError, @"the relationship denies deletion.");
    return NO;
  }
  return YES;
}
- (void)_apxEventOver { _event = nil; }
- (id)_apxLive:(NSString *)key of:(NSDictionary *)values {
  NSDictionary *now = self._apxValues;
  self._apxValues = values;
  id value = [self valueForKey:key];
  self._apxValues = now;
  return value;
}
- (NSDictionary *)committedValuesForKeys:(NSArray *)keys {
  [self _apxWake];
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  for (NSString *key in keys ?: _entity.propertiesByName.allKeys)
    if (![_entity.propertiesByName[key] isKindOfClass:NSFetchedPropertyDescription.class])
      values[key] = [self _apxLive:key of:self._apxCommitted ?: @{}] ?: NSNull.null;
  return values;
}
- (NSDictionary *)changedValuesForCurrentEvent {
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  if (_event) for (NSString *key in _entity.propertiesByName) {
    id current = self._apxValues[key], old = _event[key];
    if (current != old && ![current isEqual:old]) values[key] = [self _apxLive:key of:_event] ?: NSNull.null;
  }
  return values;
}
- (NSDictionary *)changedValues {
  NSMutableDictionary *changes = [NSMutableDictionary dictionary];
  if (!self.fault) for (NSString *key in _entity.propertiesByName) {
    id current = self._apxValues[key], old = self._apxCommitted[key];
    if (current != old && ![current isEqual:old]) changes[key] = [self valueForKey:key] ?: NSNull.null;
  }
  return changes;
}
@end
