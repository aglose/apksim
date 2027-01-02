// What changed in the address book lately, for an app that keeps a token and asks what is new since then. A file of its own beside those of the store,
// under the store's lock.
#import "Contacts_Private.h"

enum { kMostHistory = 20000 };
static NSArray<NSDictionary *> *gHistory;  // n, what (as CNSaveRequest has it), id, maybe group (that it came into or left), isGroup, author; the oldest are forgotten at some time
static long long gLast;                    // the number of the last change
static NSString *gBook;                    // whose tokens are good here

void ApxContactHistoryLoad(void) {
  NSDictionary *kept = ApxStoreRead(@"contact-history");
  if (![kept isKindOfClass:[NSDictionary class]]) kept = @{};
  NSMutableArray *good = [NSMutableArray array];
  if ([kept[@"changes"] isKindOfClass:[NSArray class]])
    for (NSDictionary *r in kept[@"changes"]) {
      if (![r isKindOfClass:[NSDictionary class]] || good.count >= kMostHistory || ![r[@"n"] isKindOfClass:[NSNumber class]]) continue;
      if ([r[@"id"] isKindOfClass:[NSString class]] && [r[@"what"] isKindOfClass:[NSString class]] && (!r[@"group"] || [r[@"group"] isKindOfClass:[NSString class]])) [good addObject:r];
    }
  gHistory = good;
  gLast = [kept[@"last"] isKindOfClass:[NSNumber class]] ? [kept[@"last"] longLongValue] : 0;
  gBook = [kept[@"book"] isKindOfClass:[NSString class]] ? kept[@"book"] : NSUUID.UUID.UUIDString;
}
static BOOL write_down(NSArray *history, long long last) { return ApxStoreWrite(@"contact-history", @{@"changes" : history, @"last" : @(last), @"book" : gBook}); }
// Before the store itself is written: what is told of a change that then failed is the state as it is.
BOOL ApxContactHistoryAdd(NSArray<NSArray *> *changes, NSString *author) {
  NSMutableArray *history = [gHistory mutableCopy];
  long long last = gLast;
  for (NSArray *change in changes) {
    NSMutableDictionary *r = [@{@"n" : @(++last), @"what" : change[0], @"id" : [change[1] identifier]} mutableCopy];
    if ([change[1] isKindOfClass:[CNGroup class]]) r[@"isGroup"] = @YES;
    if (change.count > 2) r[@"group"] = [change[2] identifier];
    r[@"author"] = [author copy];
    [history addObject:r];
  }
  if (history.count > kMostHistory) [history removeObjectsInRange:NSMakeRange(0, history.count - kMostHistory)];
  if (!write_down(history, last)) return NO;
  gHistory = history, gLast = last;
  return YES;
}

@implementation CNFetchResult
- (instancetype)_apxInitWith:(id)value token:(NSData *)token __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _value = value, _currentHistoryToken = [token copy];
  return self;
}
@end

@implementation CNContactStore (History)
- (NSData *)currentHistoryToken {
  if ([CNContactStore authorizationStatusForEntityType:CNEntityTypeContacts] != CNAuthorizationStatusAuthorized) return nil;
  __block NSString *token;
  ApxContactsLocked(^(NSArray *contacts, NSDictionary *groups) {
    if (!gLast) write_down(gHistory, 0);  // so that the book has its name at the next start too
    token = [NSString stringWithFormat:@"%@ %lld", gBook, gLast];
  });
  return [token dataUsingEncoding:NSUTF8StringEncoding];
}
- (CNFetchResult *)enumeratorForContactFetchRequest:(CNContactFetchRequest *)request error:(NSError **)error {
  NSMutableArray *found = [NSMutableArray array];
  NSData *token = self.currentHistoryToken;
  if (![self enumerateContactsWithFetchRequest:request error:error usingBlock:^(CNContact *c, BOOL *stop) { [found addObject:c]; }]) return nil;
  return [[CNFetchResult alloc] _apxInitWith:found.objectEnumerator token:token];
}
// The last state of what was touched counts: who was added and changed was added, who came and went is not told of. A token that is
// too old, or of another book, gets all there is, after an event that says to forget everything. So does no token at all (UNDOCUMENTED).
- (CNFetchResult *)enumeratorForChangeHistoryFetchRequest:(CNChangeHistoryFetchRequest *)request error:(NSError **)error {
  if (![self unifiedContactsMatchingPredicate:[NSPredicate predicateWithValue:NO] keysToFetch:@[] error:error]) return nil;  // not allowed
  __block NSArray<CNContact *> *all;
  __block NSDictionary<NSString *, NSDictionary *> *groups;
  __block NSArray<NSDictionary *> *history;
  __block NSString *book;
  __block long long last;
  ApxContactsLocked(^(NSArray *c, NSDictionary *g) {
    if (!gLast) write_down(gHistory, 0);
    all = c, groups = g, history = gHistory, book = gBook, last = gLast;
  });
  NSData *now = [[NSString stringWithFormat:@"%@ %lld", book, last] dataUsingEncoding:NSUTF8StringEncoding];
  NSString *said = request.startingToken ? [[NSString alloc] initWithData:request.startingToken encoding:NSUTF8StringEncoding] : nil;
  NSArray<NSString *> *parts = [said componentsSeparatedByString:@" "];
  long long from = parts.count == 2 && [parts[0] isEqual:book] ? parts[1].longLongValue : -1;
  if (from < 0 || from > last || from < last - (long long)history.count) from = -1;
  NSSet *keys = ApxContactKeys(request.additionalContactKeyDescriptors);
  Class contacts = request.mutableObjects ? [CNMutableContact class] : [CNContact class], sorts = request.mutableObjects ? [CNMutableGroup class] : [CNGroup class];
  NSMutableDictionary *found = [NSMutableDictionary dictionary], *foundGroups = [NSMutableDictionary dictionary];
  for (CNContact *c in all) found[c.identifier] = c;
  for (NSString *key in groups) foundGroups[key] = [[CNGroup _apxNamed:groups[key][@"name"] identifier:key] _apxAs:sorts];
  id (^contact)(NSString *) = ^(NSString *identifier) { return [found[identifier] _apxWithKeys:keys as:contacts]; };
  NSMutableArray *events = [NSMutableArray array];
  void (^event)(Class, NSDictionary *) = ^(Class type, NSDictionary *values) {
    CNChangeHistoryEvent *e = [type new];
    [e setValuesForKeysWithDictionary:values];
    [events addObject:e];
  };
  if (from < 0) {
    event([CNChangeHistoryDropEverythingEvent class], @{});
    for (CNContact *c in all) event([CNChangeHistoryAddContactEvent class], @{@"contact" : contact(c.identifier), @"containerIdentifier" : ApxContactContainer});
    if (request.includeGroupChanges) {
      for (NSString *g in groups) event([CNChangeHistoryAddGroupEvent class], @{@"group" : foundGroups[g], @"containerIdentifier" : ApxContactContainer});
      for (NSString *g in groups) {
        for (NSString *member in groups[g][@"members"]) if (found[member]) event([CNChangeHistoryAddMemberToGroupEvent class], @{@"member" : contact(member), @"group" : foundGroups[g]});
        for (NSString *below in groups[g][@"groups"]) if (foundGroups[below]) event([CNChangeHistoryAddSubgroupToGroupEvent class], @{@"subgroup" : foundGroups[below], @"group" : foundGroups[g]});
      }
    }
    return [[CNFetchResult alloc] _apxInitWith:events.objectEnumerator token:now];
  }
  NSMutableOrderedSet<NSArray *> *touched = [NSMutableOrderedSet orderedSet];  // whether it is a group, the identifier, and the group that it came into or left
  NSMutableSet *added = [NSMutableSet set];
  for (NSDictionary *r in history) {
    if ([r[@"n"] longLongValue] <= from || (r[@"author"] && [request.excludedTransactionAuthors containsObject:r[@"author"]])) continue;
    if ((r[@"group"] || r[@"isGroup"]) && !request.includeGroupChanges) continue;
    NSArray *one = @[ @(r[@"isGroup"] != nil), r[@"id"] ];
    if (r[@"group"]) one = [one arrayByAddingObject:r[@"group"]];
    else if ([r[@"what"] isEqual:@"add"] && ![touched containsObject:one]) [added addObject:r[@"id"]];
    [touched addObject:one];
  }
  for (NSArray *one in touched) {
    BOOL group = [one[0] boolValue], new = [added containsObject:one[1]];
    NSString *who = one[1], *into = one.count > 2 ? one[2] : nil;
    id it = group ? foundGroups[who] : found[who] ? contact(who) : nil;
    if (into) {
      if (!it || !foundGroups[into]) continue;
      BOOL has = [groups[into][group ? @"groups" : @"members"] containsObject:who];
      Class type = group ? (has ? [CNChangeHistoryAddSubgroupToGroupEvent class] : [CNChangeHistoryRemoveSubgroupFromGroupEvent class])
                         : (has ? [CNChangeHistoryAddMemberToGroupEvent class] : [CNChangeHistoryRemoveMemberFromGroupEvent class]);
      event(type, @{group ? @"subgroup" : @"member" : it, @"group" : foundGroups[into]});
    } else if (!it) {
      if (!new) event(group ? [CNChangeHistoryDeleteGroupEvent class] : [CNChangeHistoryDeleteContactEvent class], @{group ? @"groupIdentifier" : @"contactIdentifier" : who});
    } else {
      NSMutableDictionary *values = [NSMutableDictionary dictionaryWithObject:it forKey:group ? @"group" : @"contact"];
      if (new) values[@"containerIdentifier"] = ApxContactContainer;
      event(group ? (new ? [CNChangeHistoryAddGroupEvent class] : [CNChangeHistoryUpdateGroupEvent class]) : (new ? [CNChangeHistoryAddContactEvent class] : [CNChangeHistoryUpdateContactEvent class]), values);
    }
  }
  return [[CNFetchResult alloc] _apxInitWith:events.objectEnumerator token:now];
}
@end
