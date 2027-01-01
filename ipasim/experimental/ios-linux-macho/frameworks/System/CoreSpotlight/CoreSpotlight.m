// The app's search index: one file in its container.
#import <objc/runtime.h>
#import "Spotlight_Private.h"

enum { kMostItems = 100000, kMostBytes = 64 << 20 };
NSString *const CSSearchableItemActionType = @"com.apple.corespotlightitem";
NSString *const CSSearchableItemActivityIdentifier = @"kCSSearchableItemActivityIdentifier";
NSString *const CSIndexErrorDomain = @"CSIndexErrorDomain";

@implementation CSCustomAttributeKey
- (instancetype)initWithKeyName:(NSString *)name {
  return [self initWithKeyName:name searchable:YES searchableByDefault:NO unique:NO multiValued:NO];
}
// As documented a name is of letters of ASCII, digits and underscores.
- (instancetype)initWithKeyName:(NSString *)name searchable:(BOOL)searchable searchableByDefault:(BOOL)byDefault
                         unique:(BOOL)unique multiValued:(BOOL)multiValued {
  NSCharacterSet *others = [NSCharacterSet characterSetWithCharactersInString:
      @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"].invertedSet;
  if (!name.length || [name rangeOfCharacterFromSet:others].location != NSNotFound) return nil;
  if ((self = [super init])) {
    _keyName = [name copy];
    _searchable = searchable;
    _searchableByDefault = byDefault;
    _unique = unique;
    _multiValued = multiValued;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation CSPerson
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithDisplayName:(NSString *)name handles:(NSArray<NSString *> *)handles handleIdentifier:(NSString *)identifier {
  if ((self = [super init])) _displayName = [name copy], _handles = [handles copy] ?: @[], _handleIdentifier = [identifier copy] ?: @"";
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  self = [self initWithDisplayName:[c decodeObjectOfClass:[NSString class] forKey:@"name"]
                           handles:[c decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [NSString class], nil] forKey:@"handles"]
                  handleIdentifier:[c decodeObjectOfClass:[NSString class] forKey:@"kind"]];
  self.contactIdentifier = [c decodeObjectOfClass:[NSString class] forKey:@"contact"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_displayName forKey:@"name"], [c encodeObject:_handles forKey:@"handles"], [c encodeObject:_handleIdentifier forKey:@"kind"], [c encodeObject:_contactIdentifier forKey:@"contact"];
}
- (id)copyWithZone:(NSZone *)zone {
  CSPerson *p = [[CSPerson alloc] initWithDisplayName:_displayName handles:_handles handleIdentifier:_handleIdentifier];
  p.contactIdentifier = _contactIdentifier;
  return p;
}
- (BOOL)isEqual:(id)o {
  CSPerson *p = o;
  return self == o || ([o isKindOfClass:[CSPerson class]] && (_displayName == p.displayName || [_displayName isEqual:p.displayName]) && [_handles isEqual:p.handles] &&
                       [_handleIdentifier isEqual:p.handleIdentifier] && (_contactIdentifier == p.contactIdentifier || [_contactIdentifier isEqual:p.contactIdentifier]));
}
- (NSUInteger)hash { return _displayName.hash ^ _handles.hash; }
@end

// People are kept twice: as their names and handles, which a query finds, and whole, behind this and the attribute's name.
static NSString *const kPeople = @"people of ";
static NSArray<NSString *> *wordsOf(NSArray *people) {  // nil: these are none
  NSMutableArray *all = [NSMutableArray array];
  for (CSPerson *p in people) {
    if (![p isKindOfClass:[CSPerson class]]) return nil;
    if (p.displayName) [all addObject:p.displayName];
    [all addObjectsFromArray:p.handles];
  }
  return all;
}

@implementation CSSearchableItemAttributeSet {
  NSMutableDictionary<NSString *, id> *_custom;
}
- (instancetype)init {
  if ((self = [super init])) _custom = [NSMutableDictionary dictionary];
  return self;
}
- (instancetype)initWithContentType:(id)type {
  if ((self = [self init])) self.contentType = [type isKindOfClass:[NSString class]] ? type : [type valueForKey:@"identifier"];
  return self;
}
- (instancetype)initWithItemContentType:(NSString *)type { return [self initWithContentType:type]; }
- (void)setValue:(id)value forCustomKey:(CSCustomAttributeKey *)key { _custom[key.keyName] = value; }
- (id)valueForCustomKey:(CSCustomAttributeKey *)key { return _custom[key.keyName]; }
static NSArray<NSString *> *properties(void) {
  static NSArray *names;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableArray *all = [NSMutableArray array];
    unsigned n;
    objc_property_t *list = class_copyPropertyList([CSSearchableItemAttributeSet class], &n);
    for (unsigned i = 0; i < n; i++) [all addObject:@(property_getName(list[i]))];
    free(list);
    names = all;
  });
  return names;
}
static BOOL listable(id v) {
  if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSNumber class]] || [v isKindOfClass:[NSDate class]] || [v isKindOfClass:[NSData class]]) return YES;
  if (![v isKindOfClass:[NSArray class]]) return NO;
  for (id one in v) if ([one isKindOfClass:[NSArray class]] || !listable(one)) return NO;
  return YES;
}
- (NSDictionary *)_apxAttributes {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *name in properties()) {
    id v = [self valueForKey:name];
    if ([v isKindOfClass:[NSURL class]]) v = [v absoluteString];
    if ([v isKindOfClass:[NSArray class]] && [v count] && [v[0] isKindOfClass:[CSPerson class]]) {
      all[[kPeople stringByAppendingString:name]] = [NSKeyedArchiver archivedDataWithRootObject:v requiringSecureCoding:YES error:NULL];
      v = wordsOf(v);
    }
    if (v && listable(v)) all[name] = v;
  }
  for (NSString *name in _custom) if (listable(_custom[name])) all[name] = _custom[name];
  return all;
}
- (void)_apxTake:(NSDictionary *)attributes only:(NSSet *)names {
  for (NSString *name in attributes) {
    if ([name hasPrefix:kPeople] || (names && ![names containsObject:name])) continue;
    id v = attributes[name];
    if ([attributes[[kPeople stringByAppendingString:name]] isKindOfClass:[NSData class]])
      v = [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithObjects:[NSArray class], [CSPerson class], nil] fromData:attributes[[kPeople stringByAppendingString:name]] error:NULL];
    if (![properties() containsObject:name]) _custom[name] = v;
    else [self setValue:[name hasSuffix:@"URL"] && [v isKindOfClass:[NSString class]] ? [NSURL URLWithString:v] : v forKey:name];
  }
}
- (id)copyWithZone:(NSZone *)zone {
  CSSearchableItemAttributeSet *a = [CSSearchableItemAttributeSet new];
  for (NSString *name in properties()) [a setValue:[self valueForKey:name] forKey:name];
  [a->_custom setDictionary:_custom];
  return a;
}
@end
@implementation CSSearchableItem
- (instancetype)initWithUniqueIdentifier:(NSString *)identifier domainIdentifier:(NSString *)domain
                           attributeSet:(CSSearchableItemAttributeSet *)attributes {
  if ((self = [super init])) {
    _uniqueIdentifier = [identifier copy] ?: NSUUID.UUID.UUIDString;
    _domainIdentifier = [domain copy];
    _attributeSet = attributes;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  CSSearchableItem *i = [[CSSearchableItem alloc] initWithUniqueIdentifier:_uniqueIdentifier domainIdentifier:_domainIdentifier attributeSet:[_attributeSet copy]];
  i.expirationDate = _expirationDate;
  return i;
}
@end

// ---- What is kept ----
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSDictionary *> *gItems;  // by index and identifier
static NSMutableDictionary<NSString *, NSData *> *gStates;       // the client's, by index
static NSUInteger gBytes;                                        // about how much the texts and data of all items take
static NSString *keyOf(NSString *index, NSString *identifier) { return [NSString stringWithFormat:@"%lu %@ %@", (unsigned long)index.length, index, identifier]; }
static NSUInteger bytesOf(id v) {
  if ([v isKindOfClass:[NSString class]]) return [v length] * 2;
  if ([v isKindOfClass:[NSData class]]) return [v length];
  NSUInteger n = 16;
  if ([v isKindOfClass:[NSArray class]]) for (id one in v) n += bytesOf(one);
  if ([v isKindOfClass:[NSDictionary class]]) for (id key in v) n += bytesOf(v[key]);
  return n;
}
static void load(void) {  // with the lock held
  gItems = [NSMutableDictionary dictionary];
  gStates = [NSMutableDictionary dictionary];
  gBytes = 0;
  NSDictionary *kept = ApxStoreRead(@"spotlight");
  if (![kept isKindOfClass:[NSDictionary class]]) return;
  if ([kept[@"items"] isKindOfClass:[NSArray class]])
    for (NSDictionary *r in kept[@"items"])
      if ([r isKindOfClass:[NSDictionary class]] && [r[@"id"] isKindOfClass:[NSString class]] && [r[@"index"] isKindOfClass:[NSString class]] &&
          [r[@"attributes"] isKindOfClass:[NSDictionary class]]) {
        gItems[keyOf(r[@"index"], r[@"id"])] = r;
        gBytes += bytesOf(r);
      }
  if ([kept[@"states"] isKindOfClass:[NSDictionary class]])
    for (NSString *name in kept[@"states"]) if ([kept[@"states"][name] isKindOfClass:[NSData class]]) gStates[name] = kept[@"states"][name];
}
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&gLock, load); }
static BOOL expired(NSDictionary *r) { return [r[@"expires"] isKindOfClass:[NSDate class]] && [r[@"expires"] timeIntervalSinceNow] < 0; }
static BOOL save(void) {  // with the lock held
  return ApxStoreWrite(@"spotlight", @{@"items" : gItems.allValues, @"states" : gStates});
}
NSArray<NSDictionary *> *ApxIndexed(void) {
  os_unfair_lock_lock(&gLock);
  if (!gItems) load();
  NSArray *all = gItems.allValues;
  os_unfair_lock_unlock(&gLock);
  return [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id r, NSDictionary *b) { return !expired(r); }]];
}
CSSearchableItem *ApxIndexedItem(NSDictionary *r, NSSet<NSString *> *names) {
  CSSearchableItemAttributeSet *a = [CSSearchableItemAttributeSet new];
  [a _apxTake:r[@"attributes"] only:names];
  CSSearchableItem *item = [[CSSearchableItem alloc] initWithUniqueIdentifier:r[@"id"] domainIdentifier:r[@"domain"] attributeSet:a];
  item.expirationDate = r[@"expires"];
  return item;
}

@implementation CSSearchableIndex {
  NSString *_name;
  NSMutableArray<BOOL (^)(void)> *_batch;  // changes that wait for the end of a batch, under @synchronized
}
+ (instancetype)defaultSearchableIndex {
  static CSSearchableIndex *index;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ index = [[self alloc] initWithName:@""]; });
  return index;
}
+ (BOOL)isIndexingAvailable { return YES; }
- (instancetype)init { return [self initWithName:@""]; }
- (instancetype)initWithName:(NSString *)name { return [self initWithName:name protectionClass:nil]; }
- (instancetype)initWithName:(NSString *)name protectionClass:(NSFileProtectionType)protection {
  if ((self = [super init])) {
    _name = [name copy] ?: @"";
    _protectionClass = [protection copy];
  }
  return self;
}
// `change` runs with the lock held and says whether there is room for what it adds; if not all is as it was.
static NSError *perform(NSArray<BOOL (^)(void)> *changes, NSString *state, NSData *data) {
  os_unfair_lock_lock(&gLock);
  if (!gItems) load();
  NSMutableDictionary *before = [gItems mutableCopy];
  NSUInteger bytes = gBytes;
  NSData *was = state ? gStates[state] : nil;
  BOOL fine = YES;
  for (BOOL (^change)(void) in changes) fine = fine && change();
  CSIndexErrorCode code = fine ? 0 : CSIndexErrorCodeQuotaExceeded;
  if (fine && state) gStates[state] = data;
  if (fine && !save()) code = CSIndexErrorCodeIndexUnavailableError;
  if (code) {
    gItems = before;
    gBytes = bytes;
    if (state) gStates[state] = was;
  }
  os_unfair_lock_unlock(&gLock);
  return code ? [NSError errorWithDomain:CSIndexErrorDomain code:code userInfo:nil] : nil;
}
- (void)_apxChange:(BOOL (^)(void))change done:(ApxIndexCompletion)done {
  @synchronized(self) {
    if (_batch) {
      [_batch addObject:change];
      if (done) ApxOnMain(^{ done(nil); });
      return;
    }
  }
  NSError *error = perform(@[ change ], nil, nil);
  if (done) ApxOnMain(^{ done(error); });
}
static void removeItems(BOOL (^test)(NSDictionary *record)) {
  for (NSString *key in gItems.allKeys)
    if (test(gItems[key])) {
      gBytes -= MIN(gBytes, bytesOf(gItems[key]));
      gItems[key] = nil;
    }
}
- (void)indexSearchableItems:(NSArray<CSSearchableItem *> *)items completionHandler:(ApxIndexCompletion)done {
  NSMutableArray<NSDictionary *> *records = [NSMutableArray array];
  for (CSSearchableItem *i in items) {
    NSMutableDictionary *r = [@{@"index" : _name, @"id" : i.uniqueIdentifier, @"attributes" : [i.attributeSet _apxAttributes] ?: @{}} mutableCopy];
    r[@"domain"] = i.domainIdentifier;
    r[@"expires"] = i.expirationDate ?: [NSDate dateWithTimeIntervalSinceNow:30 * 86400];  // UNDOCUMENTED: a month, if the app says nothing
    [records addObject:r];
  }
  [self _apxChange:^BOOL {
    removeItems(^BOOL(NSDictionary *r) { return expired(r); });
    for (NSDictionary *r in records) {
      NSString *key = keyOf(r[@"index"], r[@"id"]);
      gBytes += bytesOf(r);
      gBytes -= MIN(gBytes, gItems[key] ? bytesOf(gItems[key]) : 0);
      gItems[key] = r;
    }
    return gItems.count <= kMostItems && gBytes <= kMostBytes;
  } done:done];
}
- (void)deleteSearchableItemsWithIdentifiers:(NSArray *)identifiers completionHandler:(ApxIndexCompletion)done {
  NSSet *gone = [NSSet setWithArray:identifiers ?: @[]];
  NSString *name = _name;
  [self _apxChange:^BOOL {
    removeItems(^BOOL(NSDictionary *r) { return [r[@"index"] isEqual:name] && [gone containsObject:r[@"id"]]; });
    return YES;
  } done:done];
}
// As documented a domain stands for those below it as well: "a.b" for "a.b.c".
- (void)deleteSearchableItemsWithDomainIdentifiers:(NSArray *)domains completionHandler:(ApxIndexCompletion)done {
  NSString *name = _name;
  NSArray *all = [domains copy];
  [self _apxChange:^BOOL {
    removeItems(^BOOL(NSDictionary *r) {
      if (![r[@"index"] isEqual:name] || !r[@"domain"]) return NO;
      for (NSString *d in all)
        if ([r[@"domain"] isEqual:d] || [r[@"domain"] hasPrefix:[d stringByAppendingString:@"."]]) return YES;
      return NO;
    });
    return YES;
  } done:done];
}
- (void)deleteAllSearchableItemsWithCompletionHandler:(ApxIndexCompletion)done {
  NSString *name = _name;
  [self _apxChange:^BOOL {
    removeItems(^BOOL(NSDictionary *r) { return [r[@"index"] isEqual:name]; });
    return YES;
  } done:done];
}
- (void)beginIndexBatch { @synchronized(self) { if (!_batch) _batch = [NSMutableArray array]; } }
- (void)endIndexBatchWithClientState:(NSData *)state completionHandler:(ApxIndexCompletion)done {
  NSArray *changes;
  @synchronized(self) {
    changes = _batch;
    _batch = nil;
  }
  // As documented the state is no longer than 250 bytes.
  NSError *error = !changes || state.length > 250 ? [NSError errorWithDomain:CSIndexErrorDomain code:CSIndexErrorCodeInvalidClientStateError userInfo:nil]
                                                  : perform(changes, _name, [state copy]);
  if (done) ApxOnMain(^{ done(error); });
}
- (void)fetchLastClientStateWithCompletionHandler:(void (^)(NSData *, NSError *))done {
  os_unfair_lock_lock(&gLock);
  if (!gItems) load();
  NSData *state = gStates[_name];
  os_unfair_lock_unlock(&gLock);
  ApxOnMain(^{ done(state, nil); });
}
@end
