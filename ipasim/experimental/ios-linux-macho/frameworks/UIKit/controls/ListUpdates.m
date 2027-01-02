#import "ListUpdates_Private.h"
#include <stdlib.h>

@implementation ApxListUpdates {
  __unsafe_unretained UIView *_owner;
  NSString *_noun, *_view;
  NSMutableIndexSet *_insertedSections, *_deletedSections, *_reloadedSections;
  NSMutableDictionary<NSNumber *, NSNumber *> *_movedSections;
  NSMutableSet<NSIndexPath *> *_inserted, *_deleted, *_reloaded;
  NSMutableDictionary<NSIndexPath *, NSIndexPath *> *_moved;
  NSArray<NSNumber *> *_before, *_after;
  NSInteger *_sections;   // old section to new, NSNotFound when deleted
  NSInteger **_items;     // by old section: old item to new; built when first asked for
}
- (instancetype)initWithOwner:(UIView *)owner noun:(NSString *)noun view:(NSString *)view {
  if ((self = [super init])) {
    _owner = owner, _noun = noun, _view = view;
    _insertedSections = [NSMutableIndexSet indexSet];
    _deletedSections = [NSMutableIndexSet indexSet];
    _reloadedSections = [NSMutableIndexSet indexSet];
    _movedSections = [NSMutableDictionary dictionary];
    _inserted = [NSMutableSet set], _deleted = [NSMutableSet set], _reloaded = [NSMutableSet set];
    _moved = [NSMutableDictionary dictionary];
  }
  return self;
}
- (void)dealloc {
  for (NSUInteger i = 0; _items && i < _before.count; i++) free(_items[i]);
  free(_items);
  free(_sections);
}
- (void)insertSections:(NSIndexSet *)s { [_insertedSections addIndexes:s]; }
- (void)deleteSections:(NSIndexSet *)s { [_deletedSections addIndexes:s]; }
- (void)reloadSections:(NSIndexSet *)s { [_reloadedSections addIndexes:s]; }
- (void)moveSection:(NSInteger)from to:(NSInteger)to { _movedSections[@(from)] = @(to); }
- (void)insertItems:(NSArray<NSIndexPath *> *)p { [_inserted addObjectsFromArray:p]; }
- (void)deleteItems:(NSArray<NSIndexPath *> *)p { [_deleted addObjectsFromArray:p]; }
- (void)reloadItems:(NSArray<NSIndexPath *> *)p { [_reloaded addObjectsFromArray:p]; }
- (void)moveItem:(NSIndexPath *)from to:(NSIndexPath *)to { _moved[from] = to; }
- (BOOL)empty {
  return !_insertedSections.count && !_deletedSections.count && !_reloadedSections.count && !_movedSections.count &&
         !_inserted.count && !_deleted.count && !_reloaded.count && !_moved.count;
}

- (void)_fail:(NSString *)why {
  [NSException raise:NSInternalInconsistencyException format:@"%@", why];
}
- (void)_checkSection:(NSInteger)s verb:(NSString *)verb count:(NSInteger)count when:(NSString *)when {
  if (s < 0 || s >= count)
    [self _fail:[NSString stringWithFormat:@"attempt to %@ section %ld, but there are only %ld sections %@ the update",
                                           verb, (long)s, (long)count, when]];
}
- (void)_checkItem:(NSIndexPath *)p verb:(NSString *)verb in:(NSArray<NSNumber *> *)counts before:(BOOL)before {
  NSString *when = before ? @"before" : @"after", *to = before ? @"from" : @"into";
  if (p.section < 0 || p.section >= (NSInteger)counts.count)
    [self _fail:[NSString stringWithFormat:@"attempt to %@ %@ %ld %@ section %ld, but there are only %ld sections %@ "
                                           @"the update", verb, _noun, (long)p.item, to, (long)p.section,
                                           (long)counts.count, when]];
  long n = counts[p.section].integerValue;
  if (p.item >= 0 && p.item < n) return;
  if (before)
    [self _fail:[NSString stringWithFormat:@"attempt to %@ %@ %ld from section %ld which only contains %ld %@s before "
                                           @"the update", verb, _noun, (long)p.item, (long)p.section, n, _noun]];
  [self
      _fail:[NSString stringWithFormat:@"attempt to %@ %@ %ld into section %ld, but there are only %ld %@s in section "
                                       @"%ld after the update",
                                       verb, _noun, (long)p.item, (long)p.section, n, _noun, (long)p.section]];
}

- (void)resolveFrom:(NSArray<NSNumber *> *)before to:(NSArray<NSNumber *> *)after {
  _before = [before copy], _after = [after copy];
  NSInteger old = before.count, now = after.count;
  [_deletedSections enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
    [self _checkSection:i verb:@"delete" count:old when:@"before"];
  }];
  [_reloadedSections enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
    [self _checkSection:i verb:@"reload" count:old when:@"before"];
  }];
  [_movedSections enumerateKeysAndObjectsUsingBlock:^(NSNumber *a, NSNumber *b, BOOL *stop) {
    [self _checkSection:a.integerValue verb:@"move" count:old when:@"before"];
  }];
  for (NSIndexPath *p in _deleted) [self _checkItem:p verb:@"delete" in:before before:YES];
  for (NSIndexPath *p in _reloaded) {
    [self _checkItem:p verb:@"reload" in:before before:YES];
    if ([_deleted containsObject:p]) [self _fail:@"attempt to delete and reload the same index path"];
  }
  for (NSIndexPath *p in _moved) {
    [self _checkItem:p verb:@"move" in:before before:YES];
    if ([_deleted containsObject:p])
      [self _fail:@"attempt to perform a delete and a move from the same index path"];
  }
  NSInteger in = _insertedSections.count, out = _deletedSections.count;
  if (now != old + in - out)
    [self
        _fail:
            [NSString
                stringWithFormat:
                    @"Invalid update: invalid number of sections. The number of sections contained in the %@ after the "
                    @"update (%ld) must be equal to the number of sections contained in the %@ before the update "
                    @"(%ld), plus or minus the number of sections inserted or deleted (%ld inserted, %ld deleted).",
                    _view, (long)now, _view, (long)old, (long)in, (long)out]];
  [_insertedSections enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
    [self _checkSection:i verb:@"insert" count:now when:@"after"];
  }];
  [_movedSections enumerateKeysAndObjectsUsingBlock:^(NSNumber *a, NSNumber *b, BOOL *stop) {
    [self _checkSection:b.integerValue verb:@"move to" count:now when:@"after"];
  }];

  _sections = calloc(old + 1, sizeof *_sections);
  _items = calloc(old + 1, sizeof *_items);
  NSMutableIndexSet *taken = [_insertedSections mutableCopy];
  for (NSNumber *a in _movedSections) [taken addIndex:_movedSections[a].unsignedIntegerValue];
  NSInteger next = 0;
  for (NSInteger i = 0; i < old; i++) {
    NSNumber *moved = _movedSections[@(i)];
    if ([_deletedSections containsIndex:i]) {
      _sections[i] = NSNotFound;
      continue;
    }
    if (moved) {
      _sections[i] = moved.integerValue;
      continue;
    }
    while ([taken containsIndex:next]) next++;
    _sections[i] = next++;
  }

  // Items of every section that is there before and after.
  NSInteger *gone = calloc(old + 1, sizeof *gone), *left = calloc(old + 1, sizeof *left);
  NSInteger *come = calloc(now + 1, sizeof *come), *entered = calloc(now + 1, sizeof *entered);
  for (NSIndexPath *p in _deleted) gone[p.section]++;
  for (NSIndexPath *p in _moved) {
    NSIndexPath *to = _moved[p];
    left[p.section]++;
    if (to.section >= 0 && to.section < now) entered[to.section]++;
  }
  for (NSIndexPath *p in _inserted)
    if (p.section >= 0 && p.section < now) come[p.section]++;
  NSString *wrong = nil;
  for (NSInteger i = 0; i < old && !wrong; i++) {
    NSInteger s = _sections[i];
    if (s == NSNotFound || s >= now || [_reloadedSections containsIndex:i]) continue;
    long was = before[i].integerValue, is = after[s].integerValue;
    if (is == was - gone[i] - left[i] + come[s] + entered[s]) continue;
    wrong = [NSString
        stringWithFormat:
            @"Invalid update: invalid number of %@s in section %ld. The number of %@s contained in an existing "
            @"section after the update (%ld) must be equal to the number of %@s contained in that section "
            @"before the update (%ld), plus or minus the number of %@s inserted or deleted from that section "
            @"(%ld inserted, %ld deleted) and plus or minus the number of %@s moved into or out of that "
            @"section (%ld moved in, %ld moved out).",
            _noun, (long)s, _noun, is, _noun, was, _noun, (long)come[s], (long)gone[i], _noun, (long)entered[s],
            (long)left[i]];
  }
  free(gone), free(left), free(come), free(entered);
  // A place that does not exist is the clearer message, but only when the numbers agree does iOS get that far.
  if (wrong) [self _fail:wrong];
  for (NSIndexPath *p in _inserted) [self _checkItem:p verb:@"insert" in:after before:NO];
  for (NSIndexPath *p in _moved) [self _checkItem:_moved[p] verb:@"move" in:after before:NO];
}

- (NSInteger)sectionAfter:(NSInteger)before {
  return before >= 0 && before < (NSInteger)_before.count ? _sections[before] : NSNotFound;
}
- (BOOL)reloadsSection:(NSInteger)before { return [_reloadedSections containsIndex:before]; }
- (BOOL)reloads:(NSIndexPath *)before {
  return [_reloaded containsObject:before] || [_reloadedSections containsIndex:before.section];
}
- (NSInteger *)_itemsOf:(NSInteger)section {
  if (_items[section]) return _items[section];
  NSInteger n = _before[section].integerValue, now = _sections[section], next = 0;
  NSInteger *map = calloc(n + 1, sizeof *map);
  NSMutableIndexSet *taken = [NSMutableIndexSet indexSet];
  for (NSIndexPath *p in _inserted)
    if (p.section == now) [taken addIndex:p.item];
  for (NSIndexPath *p in _moved)
    if (_moved[p].section == now) [taken addIndex:_moved[p].item];
  NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
  for (NSIndexPath *p in _deleted)
    if (p.section == section) [gone addIndex:p.item];
  for (NSIndexPath *p in _moved)
    if (p.section == section) [gone addIndex:p.item];
  BOOL plain = !taken.count && !gone.count;
  for (NSInteger i = 0; i < n; i++) {
    if (plain) {
      map[i] = i;
      continue;
    }
    if ([gone containsIndex:i]) {
      map[i] = NSNotFound;
      continue;
    }
    while ([taken containsIndex:next]) next++;
    map[i] = next++;
  }
  return _items[section] = map;
}
- (NSIndexPath *)pathAfter:(NSIndexPath *)before {
  NSIndexPath *moved = _moved[before];
  if (moved) return moved;
  NSInteger s = before.section;
  if (s < 0 || s >= (NSInteger)_before.count || _sections[s] == NSNotFound) return nil;
  if (before.item < 0 || before.item >= _before[s].integerValue) return nil;
  if ([_reloadedSections containsIndex:s])  // whatever is at its place now
    return before.item < _after[_sections[s]].integerValue ? [NSIndexPath indexPathForItem:before.item
                                                                                 inSection:_sections[s]] : nil;
  NSInteger i = [self _itemsOf:s][before.item];
  if (i == NSNotFound) return nil;
  return i == before.item && s == _sections[s] ? before : [NSIndexPath indexPathForItem:i inSection:_sections[s]];
}
- (void)eachItem:(void (^)(NSIndexPath *, NSIndexPath *, NSInteger))block {
  [_deletedSections enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
    block([NSIndexPath indexPathForItem:NSNotFound inSection:i], nil, 1);
  }];
  [_insertedSections enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
    block(nil, [NSIndexPath indexPathForItem:NSNotFound inSection:i], 0);
  }];
  for (NSIndexPath *p in [_deleted.allObjects sortedArrayUsingSelector:@selector(compare:)]) block(p, nil, 1);
  for (NSIndexPath *p in [_reloaded.allObjects sortedArrayUsingSelector:@selector(compare:)])
    block(p, [self pathAfter:p], 2);
  for (NSIndexPath *p in [_moved.allKeys sortedArrayUsingSelector:@selector(compare:)]) block(p, _moved[p], 3);
  for (NSIndexPath *p in [_inserted.allObjects sortedArrayUsingSelector:@selector(compare:)]) block(nil, p, 0);
}
@end
