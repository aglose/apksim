#import "Snapshot_Private.h"
#import "UICollectionView_Private.h"

@implementation UICollectionViewDiffableDataSourceReorderingHandlers
- (id)copyWithZone:(NSZone *)zone {
  UICollectionViewDiffableDataSourceReorderingHandlers *h = [[[self class] alloc] init];
  h->_canReorderItemHandler = _canReorderItemHandler;
  h->_willReorderHandler = _willReorderHandler, h->_didReorderHandler = _didReorderHandler;
  return h;
}
@end
@implementation UICollectionViewDiffableDataSourceSectionSnapshotHandlers
- (id)copyWithZone:(NSZone *)zone {
  UICollectionViewDiffableDataSourceSectionSnapshotHandlers *h = [[[self class] alloc] init];
  h->_shouldExpandItemHandler = _shouldExpandItemHandler, h->_willExpandItemHandler = _willExpandItemHandler;
  h->_shouldCollapseItemHandler = _shouldCollapseItemHandler, h->_willCollapseItemHandler = _willCollapseItemHandler;
  h->_snapshotForExpandingParentItemHandler = _snapshotForExpandingParentItemHandler;
  return h;
}
@end

@implementation NSDiffableDataSourceSectionTransaction {
 @public
  id _section;
  NSDiffableDataSourceSectionSnapshot *_initial, *_final;
}
- (id)sectionIdentifier { return _section; }
- (NSDiffableDataSourceSectionSnapshot *)initialSnapshot { return _initial; }
- (NSDiffableDataSourceSectionSnapshot *)finalSnapshot { return _final; }
- (NSOrderedCollectionDifference *)difference { return [_final.items differenceFromArray:_initial.items]; }
@end
@implementation NSDiffableDataSourceTransaction {
 @public
  NSDiffableDataSourceSnapshot *_initial, *_final;
  NSArray<NSDiffableDataSourceSectionTransaction *> *_sections;
}
- (NSDiffableDataSourceSnapshot *)initialSnapshot { return _initial; }
- (NSDiffableDataSourceSnapshot *)finalSnapshot { return _final; }
- (NSOrderedCollectionDifference *)difference {
  return [_final.itemIdentifiers differenceFromArray:_initial.itemIdentifiers];
}
- (NSArray<NSDiffableDataSourceSectionTransaction *> *)sectionTransactions { return _sections; }
@end

@implementation UICollectionViewDiffableDataSource {
  __weak UICollectionView *_view;
  UICollectionViewDiffableDataSourceCellProvider _provider;
  NSDiffableDataSourceSnapshot *_now;
  NSMutableDictionary<id, NSDiffableDataSourceSectionSnapshot *> *_outlines;  // by section, where the app gave one
  __weak id<UICollectionViewDataSource> _front;  // the data source of Swift that has this one, which the view asks
}
- (void)_apxSetFront:(id<UICollectionViewDataSource>)front { _front = front; }
- (id<UICollectionViewDataSource>)_apxFront { return _front ?: self; }
- (instancetype)initWithCollectionView:(UICollectionView *)view
                          cellProvider:(UICollectionViewDiffableDataSourceCellProvider)provider {
  if ((self = [super init])) {
    _view = view;
    _provider = [provider copy];
    _now = [[NSDiffableDataSourceSnapshot alloc] init];
    _outlines = [NSMutableDictionary dictionary];
    _reorderingHandlers = [[UICollectionViewDiffableDataSourceReorderingHandlers alloc] init];
    _sectionSnapshotHandlers = [[UICollectionViewDiffableDataSourceSectionSnapshotHandlers alloc] init];
    view.dataSource = self;
  }
  return self;
}
- (NSDiffableDataSourceSnapshot *)snapshot { return [_now copy]; }

// ---- Applying ----

- (void)applySnapshot:(NSDiffableDataSourceSnapshot *)snapshot animatingDifferences:(BOOL)animating {
  [self applySnapshot:snapshot animatingDifferences:animating completion:nil];
}
- (void)applySnapshot:(NSDiffableDataSourceSnapshot *)snapshot animatingDifferences:(BOOL)animating
           completion:(void (^)(void))completion {
  snapshot = [snapshot copy];
  if (!NSThread.isMainThread) {
    dispatch_async(dispatch_get_main_queue(),
                   ^{ [self applySnapshot:snapshot animatingDifferences:animating completion:completion]; });
    return;
  }
  UICollectionView *v = _view;
  NSDiffableDataSourceSnapshot *before = _now;
  if (!before.numberOfSections || v.dataSource != [self _apxFront])
    return [self applySnapshotUsingReloadData:snapshot completion:completion];
  ApxSnapshotDiff *d = [snapshot _apxDiffFrom:before];
  void (^after)(BOOL) = ^(BOOL finished) {
    if (completion) completion();
  };
  if (d.empty) {
    [self _apxKeep:snapshot];
    if (d.reconfiguredItems.count) [v reconfigureItemsAtIndexPaths:d.reconfiguredItems];
    if (completion) dispatch_async(dispatch_get_main_queue(), completion);
    return;
  }
  void (^apply)(void) = ^{
    [v performBatchUpdates:^{
      [self _apxKeep:snapshot];
      if (d.deletedSections.count) [v deleteSections:d.deletedSections];
      if (d.insertedSections.count) [v insertSections:d.insertedSections];
      for (NSArray<NSNumber *> *m in d.movedSections) [v moveSection:m[0].integerValue toSection:m[1].integerValue];
      if (d.reloadedSections.count) [v reloadSections:d.reloadedSections];
      if (d.deletedItems.count) [v deleteItemsAtIndexPaths:d.deletedItems];
      if (d.insertedItems.count) [v insertItemsAtIndexPaths:d.insertedItems];
      for (NSArray<NSIndexPath *> *m in d.movedItems) [v moveItemAtIndexPath:m[0] toIndexPath:m[1]];
      if (d.reloadedItems.count) [v reloadItemsAtIndexPaths:d.reloadedItems];
    } completion:after];
  };
  if (animating) apply();
  else [UIView performWithoutAnimation:apply];
  if (d.reconfiguredItems.count) [v reconfigureItemsAtIndexPaths:d.reconfiguredItems];
}
- (void)applySnapshotUsingReloadData:(NSDiffableDataSourceSnapshot *)snapshot {
  [self applySnapshotUsingReloadData:snapshot completion:nil];
}
- (void)applySnapshotUsingReloadData:(NSDiffableDataSourceSnapshot *)snapshot completion:(void (^)(void))completion {
  [self _apxKeep:snapshot];
  UICollectionView *v = _view;
  if (v.dataSource == [self _apxFront]) [v reloadData];
  if (completion) dispatch_async(dispatch_get_main_queue(), completion);
}
- (void)_apxKeep:(NSDiffableDataSourceSnapshot *)snapshot {
  _now = [snapshot _apxSettled];
  // An outline lasts as long as the section shows what it says.
  for (id section in _outlines.allKeys)
    if ([_now indexOfSectionIdentifier:section] == NSNotFound ||
        ![[_now itemIdentifiersInSectionWithIdentifier:section] isEqualToArray:_outlines[section].visibleItems])
      [_outlines removeObjectForKey:section];
}

// ---- Outlines ----

- (void)applySnapshot:(NSDiffableDataSourceSectionSnapshot *)snapshot
               toSection:(id)section
    animatingDifferences:(BOOL)animating {
  [self applySnapshot:snapshot toSection:section animatingDifferences:animating completion:nil];
}
- (void)applySnapshot:(NSDiffableDataSourceSectionSnapshot *)outline
               toSection:(id)section
    animatingDifferences:(BOOL)animating
              completion:(void (^)(void))completion {
  NSDiffableDataSourceSnapshot *next = [_now copy];
  if ([next indexOfSectionIdentifier:section] == NSNotFound) [next appendSectionsWithIdentifiers:@[ section ]];
  else [next deleteItemsWithIdentifiers:[next itemIdentifiersInSectionWithIdentifier:section]];
  [next appendItemsWithIdentifiers:outline.visibleItems intoSectionWithIdentifier:section];
  NSDiffableDataSourceSectionSnapshot *old = _outlines[section];
  _outlines[section] = [outline copy];
  [self applySnapshot:next animatingDifferences:animating completion:completion];
  [self _apxDressSection:section unlike:old];
}
- (NSDiffableDataSourceSectionSnapshot *)snapshotForSection:(id)section {
  if (_outlines[section]) return [_outlines[section] copy];
  NSDiffableDataSourceSectionSnapshot *s = [[NSDiffableDataSourceSectionSnapshot alloc] init];
  if ([_now indexOfSectionIdentifier:section] != NSNotFound)
    [s appendItems:[_now itemIdentifiersInSectionWithIdentifier:section]];
  return s;
}
- (void)_apxDress:(UICollectionViewCell *)cell item:(id)item outline:(NSDiffableDataSourceSectionSnapshot *)o {
  if (!o || ![cell isKindOfClass:[UICollectionViewListCell class]] || ![o containsItem:item]) return;
  ((UICollectionViewListCell *)cell).indentationLevel = [o levelOfItem:item];
  [cell _apxSetExpanded:[o isExpanded:item]];
}
- (void)_apxDressSection:(id)section unlike:(NSDiffableDataSourceSectionSnapshot *)old {
  UICollectionView *v = _view;
  NSInteger s = [_now indexOfSectionIdentifier:section];
  for (NSIndexPath *p in v.indexPathsForVisibleItems)
    if (p.section == s)
      [self _apxDress:[v cellForItemAtIndexPath:p] item:[_now _apxItemAt:p] outline:_outlines[section]];
}
- (BOOL)_apxToggle:(NSIndexPath *)path {
  id section = [_now _apxSectionAt:path.section], item = [_now _apxItemAt:path];
  NSDiffableDataSourceSectionSnapshot *o = [_outlines[section] copy];
  if (!item || !o) return NO;
  UICollectionViewDiffableDataSourceSectionSnapshotHandlers *h = _sectionSnapshotHandlers;
  if ([o isExpanded:item]) {
    if (h.shouldCollapseItemHandler && !h.shouldCollapseItemHandler(item)) return YES;
    if (h.willCollapseItemHandler) h.willCollapseItemHandler(item);
    [o collapseItems:@[ item ]];
  } else {
    if (h.shouldExpandItemHandler && !h.shouldExpandItemHandler(item)) return YES;
    if (h.willExpandItemHandler) h.willExpandItemHandler(item);
    if (h.snapshotForExpandingParentItemHandler) {
      NSDiffableDataSourceSectionSnapshot *children =
          h.snapshotForExpandingParentItemHandler(item, [o snapshotOfParentItem:item]);
      if (children) [o replaceChildrenOfParentItem:item withSnapshot:children];
    }
    [o expandItems:@[ item ]];
  }
  [self applySnapshot:o toSection:section animatingDifferences:YES];
  return YES;
}

// ---- Looking up ----

- (id)itemIdentifierForIndexPath:(NSIndexPath *)path { return path ? [_now _apxItemAt:path] : nil; }
- (NSIndexPath *)indexPathForItemIdentifier:(id)item { return item ? [_now _apxPathOfItem:item] : nil; }
- (id)sectionIdentifierForIndex:(NSInteger)index { return [_now _apxSectionAt:index]; }
- (NSInteger)indexForSectionIdentifier:(id)section { return [_now indexOfSectionIdentifier:section]; }

// ---- UICollectionViewDataSource ----

- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)view { return _now.numberOfSections; }
- (NSInteger)collectionView:(UICollectionView *)view numberOfItemsInSection:(NSInteger)section {
  return [_now _apxCountOfSection:section];
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)view cellForItemAtIndexPath:(NSIndexPath *)path {
  id item = [_now _apxItemAt:path];
  UICollectionViewCell *cell = _provider(view, path, item);
  if (!cell)
    [NSException
         raise:NSInternalInconsistencyException
        format:@"UICollectionViewDiffableDataSource cell provider returned nil for index path %@ with item "
               @"identifier '%@', which is not allowed. You must always return a cell to the collection view: %@",
               path, item, view];
  if (_outlines.count) [self _apxDress:cell item:item outline:_outlines[[_now _apxSectionAt:path.section]]];
  return cell;
}
- (UICollectionReusableView *)collectionView:(UICollectionView *)view viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)path {
  return _supplementaryViewProvider ? _supplementaryViewProvider(view, kind, path) : nil;
}
- (BOOL)collectionView:(UICollectionView *)view canMoveItemAtIndexPath:(NSIndexPath *)path {
  id item = [_now _apxItemAt:path];
  return item && _reorderingHandlers.canReorderItemHandler && _reorderingHandlers.canReorderItemHandler(item);
}
- (void)collectionView:(UICollectionView *)view moveItemAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
  id item = [_now _apxItemAt:from], sectionTo = [_now _apxSectionAt:to.section],
     sectionFrom = [_now _apxSectionAt:from.section];
  if (!item || !sectionTo) return;
  NSDiffableDataSourceSnapshot *next = [_now copy];
  [next deleteItemsWithIdentifiers:@[ item ]];
  NSArray *there = [next itemIdentifiersInSectionWithIdentifier:sectionTo];
  if (to.item < (NSInteger)there.count)
    [next insertItemsWithIdentifiers:@[ item ] beforeItemWithIdentifier:there[to.item]];
  else [next appendItemsWithIdentifiers:@[ item ] intoSectionWithIdentifier:sectionTo];

  NSDiffableDataSourceTransaction *t = [[NSDiffableDataSourceTransaction alloc] init];
  t->_initial = [_now copy], t->_final = [next copy];
  NSMutableArray *sections = [NSMutableArray array];
  NSMutableDictionary *outlines = [NSMutableDictionary dictionary];
  for (id section in [sectionFrom isEqual:sectionTo] ? @[ sectionTo ] : @[ sectionFrom, sectionTo ]) {
    NSDiffableDataSourceSectionTransaction *s = [[NSDiffableDataSourceSectionTransaction alloc] init];
    s->_section = section;
    s->_initial = [self snapshotForSection:section];
    s->_final = [self _apxOutline:s->_initial showing:[next itemIdentifiersInSectionWithIdentifier:section] moved:item];
    if (_outlines[section]) outlines[section] = s->_final;
    [sections addObject:s];
  }
  t->_sections = sections;
  if (_reorderingHandlers.willReorderHandler) _reorderingHandlers.willReorderHandler(t);
  [_outlines addEntriesFromDictionary:outlines];
  [self _apxKeep:next];
  if (_reorderingHandlers.didReorderHandler) _reorderingHandlers.didReorderHandler(t);
}
// The outline after one of its items came, went or moved: the item becomes a sibling of the one it stands before.
- (NSDiffableDataSourceSectionSnapshot *)_apxOutline:(NSDiffableDataSourceSectionSnapshot *)old showing:(NSArray *)items
                                               moved:(id)item {
  NSDiffableDataSourceSectionSnapshot *o = [old copy], *own = nil;
  if ([o containsItem:item]) {
    own = [o snapshotOfParentItem:item includingParentItem:YES];
    [o deleteItems:@[ item ]];
  }
  NSUInteger i = [items indexOfObject:item];
  if (i == NSNotFound) return o;
  if (!own) {
    own = [[NSDiffableDataSourceSectionSnapshot alloc] init];
    [own appendItems:@[ item ]];
  }
  if (i + 1 < items.count && [o containsItem:items[i + 1]]) [o insertSnapshot:own beforeItem:items[i + 1]];
  else if (i && [o containsItem:items[i - 1]]) [o insertSnapshot:own afterItem:items[i - 1]];
  else [o appendItems:@[ item ]];
  return o;
}
@end
