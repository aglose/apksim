// The app's address book: a file in its container with every contact as an archive, and one with the groups.
#import "Contacts_Private.h"

enum { kMostContacts = 20000, kMostBytes = 64 << 20, kMostGroups = 5000 };
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static NSArray<CNContact *> *gAll;  // as they were added; replaced as a whole, never changed
// The groups by their identifiers: "name", "members" and "groups", identifiers of contacts and of the groups in it. The same holds for them.
static NSDictionary<NSString *, NSDictionary *> *gGroups;
static NSArray<NSString *> *texts(id v) {
  if (![v isKindOfClass:[NSArray class]]) return @[];
  return [v filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id one, NSDictionary *b) { return [one isKindOfClass:[NSString class]]; }]];
}

// With the lock held.
static void load(void) {
  NSMutableArray *all = [NSMutableArray array];
  NSArray *kept = ApxStoreRead(@"contacts");
  if ([kept isKindOfClass:[NSArray class]])
    for (NSData *d in kept) {
      if (![d isKindOfClass:[NSData class]] || all.count >= kMostContacts) continue;
      CNContact *c = [NSKeyedUnarchiver unarchivedObjectOfClass:[CNContact class] fromData:d error:NULL];
      if (c) [all addObject:c];
    }
  gAll = all;
  NSMutableDictionary *groups = [NSMutableDictionary dictionary];
  NSDictionary *had = ApxStoreRead(@"contact-groups");
  if ([had isKindOfClass:[NSDictionary class]])
    for (NSString *key in had) {
      NSDictionary *g = had[key];
      if (![key isKindOfClass:[NSString class]] || ![g isKindOfClass:[NSDictionary class]] || groups.count >= kMostGroups) continue;
      groups[key] = @{@"name" : [g[@"name"] isKindOfClass:[NSString class]] ? g[@"name"] : @"", @"members" : texts(g[@"members"]), @"groups" : texts(g[@"groups"])};
    }
  gGroups = groups;
  ApxContactHistoryLoad();
}
__attribute__((constructor)) static void keep(void) { ApxStoreKeep(&gLock, load); }
NSArray<CNContact *> *ApxContactsAll(void) {
  os_unfair_lock_lock(&gLock);
  if (!gAll) load();
  NSArray *all = gAll;
  os_unfair_lock_unlock(&gLock);
  return all;
}

static NSDictionary<NSString *, NSDictionary *> *groups(void) {
  ApxContactsAll();
  os_unfair_lock_lock(&gLock);
  NSDictionary *all = gGroups;
  os_unfair_lock_unlock(&gLock);
  return all;
}
NSDictionary<NSString *, NSDictionary *> *ApxContactGroups(void) { return groups(); }
void ApxContactsLocked(void (NS_NOESCAPE ^with)(NSArray<CNContact *> *, NSDictionary<NSString *, NSDictionary *> *)) {
  ApxContactsAll();
  os_unfair_lock_lock(&gLock);
  with(gAll, gGroups);
  os_unfair_lock_unlock(&gLock);
}

static BOOL refuse(NSError **error, CNErrorCode code, NSString *why, NSArray *records) {
  NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:why forKey:NSLocalizedDescriptionKey];
  if (records) {
    info[CNErrorUserInfoAffectedRecordsKey] = records;
    info[CNErrorUserInfoAffectedRecordIdentifiersKey] = [records valueForKey:@"identifier"];
  }
  if (error) *error = [NSError errorWithDomain:CNErrorDomain code:code userInfo:info];
  return NO;
}

@implementation CNContainer
- (NSString *)identifier { return ApxContactContainer; }
- (NSString *)name { return @""; }
- (CNContainerType)type { return CNContainerTypeLocal; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[CNContainer class]]; }
- (NSUInteger)hash { return 1; }
+ (NSPredicate *)predicateForContainersWithIdentifiers:(NSArray *)identifiers {
  return [NSPredicate predicateWithValue:[identifiers containsObject:ApxContactContainer]];
}
+ (NSPredicate *)predicateForContainerOfContactWithIdentifier:(NSString *)identifier {
  return [NSPredicate predicateWithBlock:^BOOL(id container, NSDictionary *bindings) {
    return [[ApxContactsAll() valueForKey:@"identifier"] containsObject:identifier];
  }];
}
+ (NSPredicate *)predicateForContainerOfGroupWithIdentifier:(NSString *)identifier {
  return [NSPredicate predicateWithBlock:^BOOL(id container, NSDictionary *bindings) { return identifier && groups()[identifier]; }];
}
@end

@implementation CNGroup
- (instancetype)init {
  if ((self = [super init])) _identifier = [NSUUID UUID].UUIDString, _name = @"";
  return self;
}
- (id)_apxAs:(Class)type {
  CNGroup *g = [type new];
  g->_identifier = _identifier, g->_name = _name;
  return g;
}
+ (CNGroup *)_apxNamed:(NSString *)name identifier:(NSString *)identifier {
  CNGroup *g = [CNGroup new];
  g->_identifier = identifier, g->_name = name;
  return g;
}
- (id)copyWithZone:(NSZone *)zone { return [self _apxAs:[CNGroup class]]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [self _apxAs:[CNMutableGroup class]]; }
- (BOOL)isEqual:(id)o { return o == self || ([o isKindOfClass:[CNGroup class]] && [((CNGroup *)o)->_identifier isEqual:_identifier] && [((CNGroup *)o)->_name isEqual:_name]); }
- (NSUInteger)hash { return _identifier.hash; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_identifier forKey:@"identifier"];
  [c encodeObject:_name forKey:@"name"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [self init])) return nil;
  _identifier = [c decodeObjectOfClass:[NSString class] forKey:@"identifier"] ?: _identifier;
  _name = [c decodeObjectOfClass:[NSString class] forKey:@"name"] ?: @"";
  return self;
}
static NSPredicate *those(BOOL (^test)(CNGroup *)) {
  return [NSPredicate predicateWithBlock:^BOOL(id g, NSDictionary *bindings) { return [g isKindOfClass:[CNGroup class]] && test(g); }];
}
+ (NSPredicate *)predicateForGroupsWithIdentifiers:(NSArray *)identifiers {
  NSSet *all = [NSSet setWithArray:identifiers ?: @[]];
  return those(^BOOL(CNGroup *g) { return [all containsObject:g.identifier]; });
}
+ (NSPredicate *)predicateForSubgroupsInGroupWithIdentifier:(NSString *)parent {
  return those(^BOOL(CNGroup *g) { return parent && [groups()[parent][@"groups"] containsObject:g.identifier]; });
}
+ (NSPredicate *)predicateForGroupsInContainerWithIdentifier:(NSString *)identifier { return [NSPredicate predicateWithValue:[identifier isEqual:ApxContactContainer]]; }
@end
@implementation CNMutableGroup
@dynamic name;
- (void)setName:(NSString *)name { _name = [name copy] ?: @""; }
@end

@implementation CNSaveRequest {
 @package
  NSMutableArray<NSArray *> *_changes;  // a word and a contact or a group, and the group that it comes into or leaves
}
- (instancetype)init {
  if ((self = [super init])) _changes = [NSMutableArray array];
  return self;
}
- (void)addContact:(CNMutableContact *)contact toContainerWithIdentifier:(NSString *)identifier {
  // The only other containers that there could be are those of accounts.
  if (contact) [_changes addObject:@[ !identifier || [identifier isEqual:ApxContactContainer] ? @"add" : @"lost", contact ]];
}
- (void)updateContact:(CNMutableContact *)contact { if (contact) [_changes addObject:@[ @"update", contact ]]; }
- (void)deleteContact:(CNMutableContact *)contact { if (contact) [_changes addObject:@[ @"delete", contact ]]; }
- (void)addGroup:(CNMutableGroup *)group toContainerWithIdentifier:(NSString *)identifier {
  if (group) [_changes addObject:@[ !identifier || [identifier isEqual:ApxContactContainer] ? @"add" : @"lost", group ]];
}
- (void)updateGroup:(CNMutableGroup *)group { if (group) [_changes addObject:@[ @"update", group ]]; }
- (void)deleteGroup:(CNMutableGroup *)group { if (group) [_changes addObject:@[ @"delete", group ]]; }
- (void)addSubgroup:(CNGroup *)subgroup toGroup:(CNGroup *)group { if (subgroup && group) [_changes addObject:@[ @"into", subgroup, group ]]; }
- (void)removeSubgroup:(CNGroup *)subgroup fromGroup:(CNGroup *)group { if (subgroup && group) [_changes addObject:@[ @"out", subgroup, group ]]; }
- (void)addMember:(CNContact *)contact toGroup:(CNGroup *)group { if (contact && group) [_changes addObject:@[ @"into", contact, group ]]; }
- (void)removeMember:(CNContact *)contact fromGroup:(CNGroup *)group { if (contact && group) [_changes addObject:@[ @"out", contact, group ]]; }
@end

@implementation CNContactStore
+ (CNAuthorizationStatus)authorizationStatusForEntityType:(CNEntityType)type {
  NSInteger a = ApxPermission(@"contacts");
  return !a      ? CNAuthorizationStatusNotDetermined
         : a > 0 ? CNAuthorizationStatusAuthorized
                 : CNAuthorizationStatusDenied;
}
- (void)requestAccessForEntityType:(CNEntityType)type completionHandler:(void (^)(BOOL, NSError *))handler {
  ApxPermissionAskSimple(@"contacts", @"NSContactsUsageDescription", @"Access Your Contacts", ^(NSInteger a) {
    NSError *error = nil;
    if (a <= 0) refuse(&error, CNErrorCodeAuthorizationDenied, @"Access Denied", nil);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ if (handler) handler(a > 0, error); });
  });
}
- (BOOL)_apxAllowed:(NSError **)error {
  if ([CNContactStore authorizationStatusForEntityType:CNEntityTypeContacts] == CNAuthorizationStatusAuthorized)
    return YES;
  return refuse(error, CNErrorCodeAuthorizationDenied, @"Access Denied", nil);
}
- (NSArray *)unifiedContactsMatchingPredicate:(NSPredicate *)predicate
                                  keysToFetch:(NSArray *)keys
                                        error:(NSError **)error {
  if (![self _apxAllowed:error]) return nil;
  NSMutableArray *found = [NSMutableArray array];
  NSSet *names = ApxContactKeys(keys);
  for (CNContact *c in ApxContactsAll())
    if (!predicate || [predicate evaluateWithObject:c]) [found addObject:[c _apxWithKeys:names as:[CNContact class]]];
  return found;
}
- (CNContact *)unifiedContactWithIdentifier:(NSString *)identifier keysToFetch:(NSArray *)keys error:(NSError **)error {
  if (![self _apxAllowed:error]) return nil;
  for (CNContact *c in ApxContactsAll())
    if ([c.identifier isEqual:identifier]) return [c _apxWithKeys:ApxContactKeys(keys) as:[CNContact class]];
  refuse(error, CNErrorCodeRecordDoesNotExist, @"Updated Record Does Not Exist", nil);
  return nil;
}
- (BOOL)enumerateContactsWithFetchRequest:(CNContactFetchRequest *)request
                                    error:(NSError **)error
                               usingBlock:(void (^)(CNContact *, BOOL *))block {
  if (![self _apxAllowed:error]) return NO;
  NSArray<CNContact *> *all = ApxContactsAll();
  if (request.sortOrder != CNContactSortOrderNone)
    all = [all sortedArrayWithOptions:NSSortStable usingComparator:[CNContact comparatorForNameSortOrder:request.sortOrder]];
  NSSet *names = ApxContactKeys(request.keysToFetch);
  Class type = request.mutableObjects ? [CNMutableContact class] : [CNContact class];
  BOOL stop = NO;
  for (CNContact *c in all) {
    if (request.predicate && ![request.predicate evaluateWithObject:c]) continue;
    @autoreleasepool { block([c _apxWithKeys:names as:type], &stop); }
    if (stop) break;
  }
  return YES;
}
- (NSArray *)containersMatchingPredicate:(NSPredicate *)predicate error:(NSError **)error {
  if (![self _apxAllowed:error]) return nil;
  CNContainer *only = [CNContainer new];
  return !predicate || [predicate evaluateWithObject:only] ? @[ only ] : @[];
}
- (NSString *)defaultContainerIdentifier { return ApxContactContainer; }
- (NSArray *)groupsMatchingPredicate:(NSPredicate *)predicate error:(NSError **)error {
  if (![self _apxAllowed:error]) return nil;
  NSMutableArray<CNGroup *> *found = [NSMutableArray array];
  NSDictionary<NSString *, NSDictionary *> *all = groups();
  for (NSString *key in all) {
    CNGroup *g = [CNGroup _apxNamed:all[key][@"name"] identifier:key];
    if (!predicate || [predicate evaluateWithObject:g]) [found addObject:g];
  }
  return [found sortedArrayUsingComparator:^NSComparisonResult(CNGroup *a, CNGroup *b) { return [a.name localizedCaseInsensitiveCompare:b.name] ?: [a.identifier compare:b.identifier]; }];
}
// One change of the groups; `all` is what will be kept. 0, or why not. `member`: whether there is such a contact.
static CNErrorCode change_groups(NSMutableDictionary<NSString *, NSDictionary *> *all, NSArray *change, BOOL member, NSString **why) {
  NSString *what = change[0], *who = [change[1] identifier], *into = change.count > 2 ? [change[2] identifier] : nil;
  BOOL group = [change[1] isKindOfClass:[CNGroup class]];
  if (into) {
    NSMutableDictionary *g = [all[into] mutableCopy];
    *why = g ? @"There is no such record." : @"There is no such group.";
    if (!g || !(group ? all[who] != nil : member)) return CNErrorCodeRecordDoesNotExist;
    NSString *kind = group ? @"groups" : @"members";
    NSMutableArray *list = [g[kind] mutableCopy];
    [list removeObject:who];
    if ([what isEqual:@"into"]) [list addObject:who];
    g[kind] = list;
    all[into] = g;
    // No group may be in itself, by however many others.
    NSMutableSet *below = [NSMutableSet set];
    NSMutableArray *open = [NSMutableArray arrayWithObject:who];
    while (group && [what isEqual:@"into"] && open.count) {
      NSString *one = open.lastObject;
      [open removeLastObject];
      *why = @"A group cannot be in itself.";
      if ([one isEqual:into]) return CNErrorCodeContainmentCycle;
      if (![below containsObject:one]) [below addObject:one], [open addObjectsFromArray:all[one][@"groups"] ?: @[]];
    }
    return 0;
  }
  if ([what isEqual:@"add"]) {
    *why = all[who] ? @"The group is already there." : @"There are too many groups.";
    if (all[who]) return CNErrorCodeInsertedRecordAlreadyExists;
    if (all.count >= kMostGroups) return CNErrorCodePolicyViolation;
    all[who] = @{@"name" : [change[1] name], @"members" : @[], @"groups" : @[]};
    return 0;
  }
  *why = @"Updated Record Does Not Exist";
  if (!all[who]) return CNErrorCodeRecordDoesNotExist;
  NSMutableDictionary *g = [all[who] mutableCopy];
  if ([what isEqual:@"update"]) g[@"name"] = [change[1] name];
  all[who] = [what isEqual:@"delete"] ? nil : g;
  return 0;
}
// Nothing is kept of who is gone.
static void without(NSMutableDictionary<NSString *, NSDictionary *> *all, NSString *who, NSString *kind) {
  for (NSString *key in all.allKeys) {
    if (![all[key][kind] containsObject:who]) continue;
    NSMutableDictionary *g = [all[key] mutableCopy];
    NSMutableArray *list = [g[kind] mutableCopy];
    [list removeObject:who];
    g[kind] = list;
    all[key] = g;
  }
}

// All of the request or nothing.
- (BOOL)executeSaveRequest:(CNSaveRequest *)request error:(NSError **)error {
  if (![self _apxAllowed:error]) return NO;
  if (!request || !request->_changes.count) return YES;
  ApxContactsAll();
  os_unfair_lock_lock(&gLock);
  NSMutableArray<CNContact *> *all = [gAll mutableCopy];
  NSMutableDictionary<NSString *, NSNumber *> *places = [NSMutableDictionary dictionary];
  for (NSUInteger i = 0; i < all.count; i++) places[all[i].identifier] = @(i);
  NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
  NSMutableDictionary<NSString *, NSDictionary *> *groupsNow = [gGroups mutableCopy];
  CNErrorCode code = 0;
  NSString *why;
  id who;
  for (NSArray *change in request->_changes) {
    CNContact *c = change[1];
    NSString *what = change[0];
    NSNumber *place = places[c.identifier];
    who = c;
    if ([what isEqual:@"lost"]) code = CNErrorCodeRecordDoesNotExist, why = @"There is no such container.";
    else if (change.count > 2 || [c isKindOfClass:[CNGroup class]]) {
      code = change_groups(groupsNow, change, place != nil, &why);
      if (!code && [what isEqual:@"delete"]) without(groupsNow, c.identifier, @"groups");
    }
    else if ([what isEqual:@"add"]) {
      if (place) code = CNErrorCodeInsertedRecordAlreadyExists, why = @"The contact is already there.";
      else if (all.count >= kMostContacts) code = CNErrorCodePolicyViolation, why = @"There are too many contacts.";
      else {
        places[c.identifier] = @(all.count);
        [all addObject:[c _apxWhole]];
      }
    } else if (!place) code = CNErrorCodeRecordDoesNotExist, why = @"Updated Record Does Not Exist";
    else if ([what isEqual:@"update"]) all[place.unsignedIntegerValue] = [all[place.unsignedIntegerValue] _apxChangedBy:c];
    else {
      [gone addIndex:place.unsignedIntegerValue];
      places[c.identifier] = nil;
      without(groupsNow, c.identifier, @"members");
    }
    if (code) break;
  }
  [all removeObjectsAtIndexes:gone];
  NSMutableArray *kept = [NSMutableArray array];
  NSUInteger bytes = 0;
  if (!code)
    for (CNContact *c in all) {
      NSData *d = [NSKeyedArchiver archivedDataWithRootObject:c requiringSecureCoding:YES error:NULL];
      bytes += d.length;
      if (!d || bytes > kMostBytes) {
        code = d ? CNErrorCodePolicyViolation : CNErrorCodeDataAccessError, who = c;
        why = d ? @"The contacts take too much room." : @"The contact has a value that cannot be saved.";
        break;
      }
      [kept addObject:d];
    }
  if (!code) {  // two files, but all of a request is saved or nothing
    BOOL two = ![groupsNow isEqual:gGroups];
    id before = two ? ApxStoreRead(@"contacts") : nil;
    BOOL saved = ApxContactHistoryAdd(request->_changes, request.transactionAuthor) && ApxStoreWrite(@"contacts", kept);
    if (saved && two && !ApxStoreWrite(@"contact-groups", groupsNow)) ApxStoreWrite(@"contacts", before), saved = NO;
    if (!saved) code = CNErrorCodeDataAccessError, why = @"The contacts could not be saved.";
  }
  if (!code) gAll = all, gGroups = groupsNow;
  os_unfair_lock_unlock(&gLock);
  if (code) return refuse(error, code, why, @[ who ]);
  ApxOnMain(^{ [NSNotificationCenter.defaultCenter postNotificationName:CNContactStoreDidChangeNotification object:nil]; });
  return YES;
}
@end
