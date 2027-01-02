// Snapshots share their contents until one of them is changed, because apps ask a data source for its snapshot often.
#import "Snapshot_Private.h"
#include <stdlib.h>

@interface ApxSnapshotSection : NSObject {
 @public
  id _identifier;
  NSMutableArray *_items;
  NSInteger _index;  // valid while the contents' lookup is
}
@end
@implementation ApxSnapshotSection
@end

@interface ApxSnapshotContents : NSObject {
 @public
  NSMutableArray<ApxSnapshotSection *> *_sections;
  NSMapTable<id, ApxSnapshotSection *> *_byIdentifier, *_sectionOf;
  NSMutableOrderedSet *_reloadedSections, *_reloaded, *_reconfigured;
}
@property(atomic, strong) NSMapTable<id, NSIndexPath *> *paths;  // built when asked for, dropped by a change
@end
@implementation ApxSnapshotContents
- (instancetype)init {
  if ((self = [super init])) {
    _sections = [NSMutableArray array];
    _byIdentifier = [NSMapTable strongToStrongObjectsMapTable];
    _sectionOf = [NSMapTable strongToStrongObjectsMapTable];
    _reloadedSections = [NSMutableOrderedSet orderedSet];
    _reloaded = [NSMutableOrderedSet orderedSet];
    _reconfigured = [NSMutableOrderedSet orderedSet];
  }
  return self;
}
- (ApxSnapshotContents *)duplicate {
  ApxSnapshotContents *c = [[ApxSnapshotContents alloc] init];
  for (ApxSnapshotSection *s in _sections) {
    ApxSnapshotSection *t = [[ApxSnapshotSection alloc] init];
    t->_identifier = s->_identifier;
    t->_items = [s->_items mutableCopy];
    [c->_sections addObject:t];
    [c->_byIdentifier setObject:t forKey:t->_identifier];
    for (id item in t->_items) [c->_sectionOf setObject:t forKey:item];
  }
  c->_reloadedSections = [_reloadedSections mutableCopy];
  c->_reloaded = [_reloaded mutableCopy];
  c->_reconfigured = [_reconfigured mutableCopy];
  c.paths = self.paths;
  return c;
}
- (NSMapTable *)lookup {
  NSMapTable *paths = self.paths;
  if (paths) return paths;
  paths = [NSMapTable strongToStrongObjectsMapTable];
  NSInteger s = 0;
  for (ApxSnapshotSection *section in _sections) {
    NSInteger i = 0;
    for (id item in section->_items) [paths setObject:[NSIndexPath indexPathForItem:i++ inSection:s] forKey:item];
    s++;
  }
  self.paths = paths;
  return paths;
}
@end

@interface ApxSnapshotDiff () {
 @package
  NSMutableIndexSet *_gone, *_came, *_again;
  NSMutableArray *_movedSections, *_deleted, *_inserted, *_reloaded, *_moved, *_reconfigured;
}
@end
@implementation ApxSnapshotDiff
- (instancetype)init {
  if ((self = [super init])) {
    _gone = [NSMutableIndexSet indexSet], _came = [NSMutableIndexSet indexSet], _again = [NSMutableIndexSet indexSet];
    _movedSections = [NSMutableArray array], _deleted = [NSMutableArray array], _inserted = [NSMutableArray array];
    _reloaded = [NSMutableArray array], _moved = [NSMutableArray array], _reconfigured = [NSMutableArray array];
  }
  return self;
}
- (NSIndexSet *)deletedSections { return _gone; }
- (NSIndexSet *)insertedSections { return _came; }
- (NSIndexSet *)reloadedSections { return _again; }
- (NSArray *)movedSections { return _movedSections; }
- (NSArray *)deletedItems { return _deleted; }
- (NSArray *)insertedItems { return _inserted; }
- (NSArray *)reloadedItems { return _reloaded; }
- (NSArray *)movedItems { return _moved; }
- (NSArray *)reconfiguredItems { return _reconfigured; }
- (BOOL)empty {
  return !_gone.count && !_came.count && !_again.count && !_movedSections.count && !_deleted.count &&
         !_inserted.count && !_reloaded.count && !_moved.count;
}
@end

void apx_longest_rising(const NSInteger *values, NSInteger n, BOOL *keep) {
  // best[k]: where the run of length k + 1 with the smallest end ends; before[i]: what precedes i in its run.
  NSInteger *best = malloc((n + 1) * sizeof *best), *before = malloc((n + 1) * sizeof *before), length = 0;
  for (NSInteger i = 0; i < n; i++) {
    keep[i] = NO;
    if (values[i] == NSNotFound) continue;
    NSInteger low = 0, high = length;
    while (low < high) {
      NSInteger mid = (low + high) / 2;
      if (values[best[mid]] < values[i]) low = mid + 1;
      else high = mid;
    }
    before[i] = low ? best[low - 1] : -1;
    best[low] = i;
    if (low == length) length++;
  }
  for (NSInteger i = length ? best[length - 1] : -1; i >= 0; i = before[i]) keep[i] = YES;
  free(best);
  free(before);
}

static void fail(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  [NSException raise:NSInternalInconsistencyException format:format arguments:args];
  va_end(args);
}
static void requireUnique(NSArray *identifiers, NSString *what) {
  if (identifiers.count < 2) return;
  NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory];
  NSMutableSet *twice = [NSMutableSet set];
  for (id i in identifiers) {
    if ([seen containsObject:i]) [twice addObject:i];
    else [seen addObject:i];
  }
  if (twice.count) fail(@"Fatal: supplied %@ identifiers are not unique. Duplicate identifiers: %@", what, twice);
}

@implementation NSDiffableDataSourceSnapshot {
  ApxSnapshotContents *_contents;
  BOOL _shared;
}
- (instancetype)init {
  if ((self = [super init])) _contents = [[ApxSnapshotContents alloc] init];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSDiffableDataSourceSnapshot *s = [[[self class] alloc] init];
  s->_contents = _contents;
  s->_shared = _shared = YES;
  return s;
}
- (ApxSnapshotContents *)_apxToChange {
  if (_shared) _contents = [_contents duplicate];
  _shared = NO;
  _contents.paths = nil;
  return _contents;
}
- (BOOL)isEqual:(id)other {
  if (self == other) return YES;
  if (![other isKindOfClass:[NSDiffableDataSourceSnapshot class]]) return NO;
  ApxSnapshotContents *a = _contents, *b = ((NSDiffableDataSourceSnapshot *)other)->_contents;
  if (a == b) return YES;
  if (a->_sections.count != b->_sections.count) return NO;
  for (NSUInteger i = 0; i < a->_sections.count; i++) {
    if (![a->_sections[i]->_identifier isEqual:b->_sections[i]->_identifier]) return NO;
    if (![a->_sections[i]->_items isEqual:b->_sections[i]->_items]) return NO;
  }
  return YES;
}
- (NSUInteger)hash { return self.numberOfItems * 31 + self.numberOfSections; }
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithFormat:@"<%@: %p> sections=[", [self class], self];
  for (ApxSnapshotSection *section in _contents->_sections)
    [s appendFormat:@"\n  %@: %@", section->_identifier, [section->_items componentsJoinedByString:@", "]];
  [s appendString:@"]"];
  return s;
}

// ---- Looking ----
- (NSInteger)numberOfItems { return _contents->_sectionOf.count; }
- (NSInteger)numberOfSections { return _contents->_sections.count; }
- (NSArray *)sectionIdentifiers {
  NSMutableArray *a = [NSMutableArray arrayWithCapacity:_contents->_sections.count];
  for (ApxSnapshotSection *s in _contents->_sections) [a addObject:s->_identifier];
  return a;
}
- (NSArray *)itemIdentifiers {
  NSMutableArray *a = [NSMutableArray array];
  for (ApxSnapshotSection *s in _contents->_sections) [a addObjectsFromArray:s->_items];
  return a;
}
- (NSArray *)reloadedSectionIdentifiers { return _contents->_reloadedSections.array; }
- (NSArray *)reloadedItemIdentifiers { return _contents->_reloaded.array; }
- (NSArray *)reconfiguredItemIdentifiers { return _contents->_reconfigured.array; }
- (ApxSnapshotSection *)_apxSection:(id)identifier {
  ApxSnapshotSection *s = identifier ? [_contents->_byIdentifier objectForKey:identifier] : nil;
  if (!s) fail(@"Invalid parameter not satisfying: sectionIndex != NSNotFound");
  return s;
}
- (NSInteger)numberOfItemsInSection:(id)section { return [self _apxSection:section]->_items.count; }
- (NSArray *)itemIdentifiersInSectionWithIdentifier:(id)section { return [[self _apxSection:section]->_items copy]; }
- (id)sectionIdentifierForSectionContainingItemIdentifier:(id)item {
  ApxSnapshotSection *s = item ? [_contents->_sectionOf objectForKey:item] : nil;
  return s ? s->_identifier : nil;
}
- (NSInteger)indexOfItemIdentifier:(id)item {
  NSIndexPath *p = [self _apxPathOfItem:item];
  if (!p) return NSNotFound;
  NSInteger index = p.item;
  for (NSInteger s = 0; s < p.section; s++) index += _contents->_sections[s]->_items.count;
  return index;
}
- (NSInteger)indexOfSectionIdentifier:(id)section {
  ApxSnapshotSection *s = section ? [_contents->_byIdentifier objectForKey:section] : nil;
  return s ? (NSInteger)[_contents->_sections indexOfObjectIdenticalTo:s] : NSNotFound;
}
- (NSIndexPath *)_apxPathOfItem:(id)item { return item ? [[_contents lookup] objectForKey:item] : nil; }
- (id)_apxItemAt:(NSIndexPath *)path {
  if (!path || path.length != 2 || path.section < 0 || path.section >= (NSInteger)_contents->_sections.count)
    return nil;
  NSArray *items = _contents->_sections[path.section]->_items;
  return path.item >= 0 && path.item < (NSInteger)items.count ? items[path.item] : nil;
}
- (id)_apxSectionAt:(NSInteger)index {
  return index >= 0 && index < (NSInteger)_contents->_sections.count ? _contents->_sections[index]->_identifier : nil;
}
- (NSInteger)_apxCountOfSection:(NSInteger)index { return _contents->_sections[index]->_items.count; }

// ---- Items ----
// Identifiers that are here already move to the new place, which iOS does too, with a complaint in the log.
- (void)_apxTakeOut:(NSArray *)identifiers except:(id)anchor from:(ApxSnapshotContents *)c {
  NSMutableArray *here = [NSMutableArray array];
  for (id i in identifiers) {
    if (![c->_sectionOf objectForKey:i]) continue;
    if (anchor && [anchor isEqual:i])
      fail(@"Invalid update: destination for insertion operation [%@] is in the insertion identifier list for update",
           anchor);
    [here addObject:i];
  }
  if (!here.count) return;
  NSLog(
      @"Diffable data source detected an attempt to insert or append %lu item identifier%@ that already exist%@ in the "
      @"snapshot. The existing item identifier%@ will be moved into place instead, but this operation will be more "
      @"expensive. For best performance, inserted item identifiers should always be unique. Item identifier%@ that "
      @"already exist%@: %@",
      (unsigned long)here.count, here.count == 1 ? @"" : @"s", here.count == 1 ? @"s" : @"",
      here.count == 1 ? @"" : @"s", here.count == 1 ? @"" : @"s", here.count == 1 ? @"s" : @"",
      [here componentsJoinedByString:@", "]);
  [self _apxRemove:here from:c];
}
- (void)_apxRemove:(NSArray *)identifiers from:(ApxSnapshotContents *)c {
  if (identifiers.count == 1) {
    ApxSnapshotSection *s = [c->_sectionOf objectForKey:identifiers[0]];
    if (s) [s->_items removeObject:identifiers[0]];
    [c->_sectionOf removeObjectForKey:identifiers[0]];
    return;
  }
  NSMapTable<ApxSnapshotSection *, NSHashTable *> *touched = [NSMapTable strongToStrongObjectsMapTable];
  for (id i in identifiers) {
    ApxSnapshotSection *s = [c->_sectionOf objectForKey:i];
    if (!s) continue;
    NSHashTable *gone = [touched objectForKey:s];
    if (!gone) [touched setObject:gone = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory] forKey:s];
    [gone addObject:i];
    [c->_sectionOf removeObjectForKey:i];
  }
  for (ApxSnapshotSection *s in touched) {
    NSHashTable *gone = [touched objectForKey:s];
    NSMutableArray *left = [NSMutableArray arrayWithCapacity:s->_items.count];
    for (id i in s->_items)
      if (![gone containsObject:i]) [left addObject:i];
    s->_items = left;
  }
}
- (void)_apxPut:(NSArray *)identifiers into:(ApxSnapshotSection *)s at:(NSInteger)index of:(ApxSnapshotContents *)c {
  [s->_items insertObjects:identifiers
                 atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(index, identifiers.count)]];
  for (id i in identifiers) [c->_sectionOf setObject:s forKey:i];
}
- (void)appendItemsWithIdentifiers:(NSArray *)identifiers {
  if (!_contents->_sections.count)
    fail(@"There are currently no sections in the data source. Please add a section first.");
  [self appendItemsWithIdentifiers:identifiers intoSectionWithIdentifier:_contents->_sections.lastObject->_identifier];
}
- (void)appendItemsWithIdentifiers:(NSArray *)identifiers intoSectionWithIdentifier:(id)section {
  if (!section || ![_contents->_byIdentifier objectForKey:section])
    fail(@"Invalid parameter not satisfying: section != NSNotFound");
  if (!identifiers.count) return;
  requireUnique(identifiers, @"item");
  ApxSnapshotContents *c = [self _apxToChange];
  ApxSnapshotSection *s = [c->_byIdentifier objectForKey:section];
  [self _apxTakeOut:identifiers except:nil from:c];
  [self _apxPut:identifiers into:s at:s->_items.count of:c];
}
- (void)_apxInsert:(NSArray *)identifiers at:(id)anchor after:(BOOL)after {
  if (!anchor || ![_contents->_sectionOf objectForKey:anchor])
    fail(@"Invalid parameter not satisfying: insertIndex != NSNotFound");
  if (!identifiers.count) return;
  requireUnique(identifiers, @"item");
  ApxSnapshotContents *c = [self _apxToChange];
  [self _apxTakeOut:identifiers except:anchor from:c];
  ApxSnapshotSection *s = [c->_sectionOf objectForKey:anchor];
  [self _apxPut:identifiers into:s at:[s->_items indexOfObject:anchor] + (after ? 1 : 0) of:c];
}
- (void)insertItemsWithIdentifiers:(NSArray *)identifiers beforeItemWithIdentifier:(id)item {
  [self _apxInsert:identifiers at:item after:NO];
}
- (void)insertItemsWithIdentifiers:(NSArray *)identifiers afterItemWithIdentifier:(id)item {
  [self _apxInsert:identifiers at:item after:YES];
}
- (void)deleteItemsWithIdentifiers:(NSArray *)identifiers {
  if (!identifiers.count) return;
  ApxSnapshotContents *c = [self _apxToChange];
  [self _apxRemove:identifiers from:c];
  [c->_reloaded removeObjectsInArray:identifiers];
  [c->_reconfigured removeObjectsInArray:identifiers];
}
- (void)deleteAllItems {
  _contents = [[ApxSnapshotContents alloc] init];
  _shared = NO;
}
- (void)_apxMove:(id)from to:(id)to after:(BOOL)after {
  if (!from || ![_contents->_sectionOf objectForKey:from])
    fail(@"Invalid parameter not satisfying: fromIndex != NSNotFound");
  if (!to || ![_contents->_sectionOf objectForKey:to]) fail(@"Invalid parameter not satisfying: toIndex != NSNotFound");
  if ([from isEqual:to]) fail(@"Invalid parameter not satisfying: fromIndex != toIndex");
  ApxSnapshotContents *c = [self _apxToChange];
  [self _apxRemove:@[ from ] from:c];
  ApxSnapshotSection *s = [c->_sectionOf objectForKey:to];
  [self _apxPut:@[ from ] into:s at:[s->_items indexOfObject:to] + (after ? 1 : 0) of:c];
}
- (void)moveItemWithIdentifier:(id)from beforeItemWithIdentifier:(id)to { [self _apxMove:from to:to after:NO]; }
- (void)moveItemWithIdentifier:(id)from afterItemWithIdentifier:(id)to { [self _apxMove:from to:to after:YES]; }
- (void)reloadItemsWithIdentifiers:(NSArray *)identifiers {
  for (id i in identifiers)
    if (![_contents->_sectionOf objectForKey:i])
      fail(@"Attempted to reload item identifier that does not exist in the snapshot: %@", i);
  if (identifiers.count) [[self _apxToChange]->_reloaded addObjectsFromArray:identifiers];
}
- (void)reconfigureItemsWithIdentifiers:(NSArray *)identifiers {
  for (id i in identifiers)
    if (![_contents->_sectionOf objectForKey:i])
      fail(@"Attempted to reconfigure item identifier that does not exist in the snapshot: %@", i);
  if (identifiers.count) [[self _apxToChange]->_reconfigured addObjectsFromArray:identifiers];
}

// ---- Sections ----
- (void)_apxInsertSections:(NSArray *)identifiers at:(NSInteger)index {
  if (!identifiers.count) return;
  requireUnique(identifiers, @"section");
  NSMutableArray *here = [NSMutableArray array];
  for (id i in identifiers)
    if ([_contents->_byIdentifier objectForKey:i]) [here addObject:i];
  if (here.count)
    fail(@"Fatal: supplied section identifiers are not unique. Duplicate identifiers: %@", [NSSet setWithArray:here]);
  ApxSnapshotContents *c = [self _apxToChange];
  for (id i in identifiers) {
    ApxSnapshotSection *s = [[ApxSnapshotSection alloc] init];
    s->_identifier = i;
    s->_items = [NSMutableArray array];
    [c->_sections insertObject:s atIndex:index++];
    [c->_byIdentifier setObject:s forKey:i];
  }
}
- (NSInteger)_apxIndexOfSection:(id)identifier what:(NSString *)what {
  NSInteger i = [self indexOfSectionIdentifier:identifier];
  if (i == NSNotFound) fail(@"Invalid parameter not satisfying: %@ != NSNotFound", what);
  return i;
}
- (void)appendSectionsWithIdentifiers:(NSArray *)identifiers {
  [self _apxInsertSections:identifiers at:_contents->_sections.count];
}
- (void)insertSectionsWithIdentifiers:(NSArray *)identifiers beforeSectionWithIdentifier:(id)section {
  [self _apxInsertSections:identifiers at:[self _apxIndexOfSection:section what:@"insertIndex"]];
}
- (void)insertSectionsWithIdentifiers:(NSArray *)identifiers afterSectionWithIdentifier:(id)section {
  [self _apxInsertSections:identifiers at:[self _apxIndexOfSection:section what:@"insertIndex"] + 1];
}
- (void)deleteSectionsWithIdentifiers:(NSArray *)identifiers {
  if (!identifiers.count) return;
  ApxSnapshotContents *c = [self _apxToChange];
  for (id i in identifiers) {
    ApxSnapshotSection *s = [c->_byIdentifier objectForKey:i];
    if (!s) continue;
    for (id item in s->_items) {
      [c->_sectionOf removeObjectForKey:item];
      [c->_reloaded removeObject:item];
      [c->_reconfigured removeObject:item];
    }
    [c->_byIdentifier removeObjectForKey:i];
    [c->_sections removeObjectIdenticalTo:s];
    [c->_reloadedSections removeObject:i];
  }
}
- (void)_apxMoveSection:(id)from to:(id)to after:(BOOL)after {
  NSInteger a = [self _apxIndexOfSection:from what:@"fromIndex"], b = [self _apxIndexOfSection:to what:@"toIndex"];
  if (a == b) fail(@"Invalid parameter not satisfying: fromIndex != toIndex");
  ApxSnapshotContents *c = [self _apxToChange];
  ApxSnapshotSection *s = c->_sections[a];
  [c->_sections removeObjectAtIndex:a];
  if (a < b) b--;
  [c->_sections insertObject:s atIndex:b + (after ? 1 : 0)];
}
- (void)moveSectionWithIdentifier:(id)from beforeSectionWithIdentifier:(id)to {
  [self _apxMoveSection:from to:to after:NO];
}
- (void)moveSectionWithIdentifier:(id)from afterSectionWithIdentifier:(id)to {
  [self _apxMoveSection:from to:to after:YES];
}
- (void)reloadSectionsWithIdentifiers:(NSArray *)identifiers {
  for (id i in identifiers)
    if (![_contents->_byIdentifier objectForKey:i])
      fail(@"Attempted to reload section identifier that does not exist in the snapshot: %@", i);
  if (identifiers.count) [[self _apxToChange]->_reloadedSections addObjectsFromArray:identifiers];
}

// ---- Applying ----
- (NSDiffableDataSourceSnapshot *)_apxSettled {
  NSDiffableDataSourceSnapshot *s = [self copy];
  if (!_contents->_reloaded.count && !_contents->_reconfigured.count && !_contents->_reloadedSections.count) return s;
  NSMapTable *paths = _contents.paths;
  ApxSnapshotContents *c = [s _apxToChange];
  c.paths = paths;
  [c->_reloaded removeAllObjects], [c->_reconfigured removeAllObjects], [c->_reloadedSections removeAllObjects];
  return s;
}
- (ApxSnapshotDiff *)_apxDiffFrom:(NSDiffableDataSourceSnapshot *)before {
  ApxSnapshotDiff *d = [[ApxSnapshotDiff alloc] init];
  ApxSnapshotContents *a = before->_contents, *b = _contents;
  NSInteger old = a->_sections.count, now = b->_sections.count;
  NSInteger *to = malloc((old + 1) * sizeof *to);
  BOOL *stays = malloc((old + 1) * sizeof *stays);
  for (NSInteger i = 0; i < now; i++) {
    b->_sections[i]->_index = i;
    if (![a->_byIdentifier objectForKey:b->_sections[i]->_identifier]) [d->_came addIndex:i];
  }
  for (NSInteger i = 0; i < old; i++) {
    ApxSnapshotSection *s = [b->_byIdentifier objectForKey:a->_sections[i]->_identifier];
    to[i] = s ? s->_index : NSNotFound;
    if (!s) [d->_gone addIndex:i];
    else if ([b->_reloadedSections containsObject:s->_identifier]) [d->_again addIndex:i];
  }
  apx_longest_rising(to, old, stays);
  for (NSInteger i = 0; i < old; i++)
    if (to[i] != NSNotFound && !stays[i]) [d->_movedSections addObject:@[ @(i), @(to[i]) ]];

  if (a != b) {
    NSMapTable<id, NSIndexPath *> *was = [a lookup], *is = [b lookup];
    for (NSInteger i = 0; i < old; i++) {
      NSArray *items = a->_sections[i]->_items;
      NSInteger n = items.count;
      BOOL again = [d->_again containsIndex:i];
      if (to[i] != NSNotFound && !again && [items isEqual:b->_sections[to[i]]->_items]) continue;
      NSInteger *place = malloc((n + 1) * sizeof *place);
      BOOL *keep = malloc((n + 1) * sizeof *keep);
      for (NSInteger k = 0; k < n; k++) {
        NSIndexPath *p = [is objectForKey:items[k]];
        place[k] = p && p.section == to[i] ? p.item : NSNotFound;
      }
      apx_longest_rising(place, n, keep);
      for (NSInteger k = 0; k < n; k++) {
        if (keep[k] || (again && place[k] != NSNotFound)) continue;
        NSIndexPath *p = [is objectForKey:items[k]];
        // The reload of a section takes care of what leaves it and of what comes into it.
        BOOL target = p && [b->_reloadedSections containsObject:b->_sections[p.section]->_identifier] &&
                      ![d->_came containsIndex:p.section];
        if (p && !again && !target) [d->_moved addObject:@[ [NSIndexPath indexPathForItem:k inSection:i], p ]];
        else if (p && again && !target && ![d->_came containsIndex:p.section]) [d->_inserted addObject:p];
        else if (!again && to[i] != NSNotFound) [d->_deleted addObject:[NSIndexPath indexPathForItem:k inSection:i]];
      }
      free(place);
      free(keep);
    }
    for (NSInteger i = 0; i < now; i++) {
      ApxSnapshotSection *s = b->_sections[i];
      if ([d->_came containsIndex:i] || [b->_reloadedSections containsObject:s->_identifier]) continue;
      NSInteger k = 0;
      for (id item in s->_items) {
        if (![was objectForKey:item]) [d->_inserted addObject:[NSIndexPath indexPathForItem:k inSection:i]];
        k++;
      }
    }
    for (id item in b->_reloaded) {
      NSIndexPath *p = [was objectForKey:item];
      if (p && ![d->_again containsIndex:p.section] && to[p.section] != NSNotFound) [d->_reloaded addObject:p];
    }
  } else {
    for (id item in b->_reloaded) [d->_reloaded addObject:[before _apxPathOfItem:item]];
  }
  for (id item in b->_reconfigured) {
    if ([b->_reloaded containsObject:item] || ![a->_sectionOf objectForKey:item]) continue;
    [d->_reconfigured addObject:[self _apxPathOfItem:item]];
  }
  free(to);
  free(stays);
  return d;
}
@end
