#import "Check.h"

typedef UICollectionViewDiffableDataSource<NSString *, NSString *> Data;
typedef NSDiffableDataSourceSnapshot<NSString *, NSString *> Snapshot;
typedef NSDiffableDataSourceSectionSnapshot<NSString *> Outline;

static Snapshot *snapshot(NSDictionary<NSString *, NSArray *> *all) {
  Snapshot *s = [[Snapshot alloc] init];
  for (NSString *name in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    [s appendSectionsWithIdentifiers:@[ name ]];
    [s appendItemsWithIdentifiers:all[name]];
  }
  return s;
}
static UICollectionView *rows(void) {
  UICollectionViewFlowLayout *f = [[UICollectionViewFlowLayout alloc] init];
  f.itemSize = CGSizeMake(320, 40);
  f.minimumLineSpacing = 0;
  return grid(f, CGRectMake(0, 0, 320, 600), nil);
}

static void outlines(void) {
  Outline *o = [[Outline alloc] init];
  [o appendItems:@[ @"fruit", @"nuts" ]];
  [o appendItems:@[ @"apple", @"pear" ] intoParentItem:@"fruit"];
  [o appendItems:@[ @"cox", @"gala" ] intoParentItem:@"apple"];
  [o insertItems:@[ @"roots" ] afterItem:@"fruit"];
  [o insertItems:@[ @"plum" ] beforeItem:@"pear"];
  SAME(o.items, (@[ @"fruit", @"apple", @"cox", @"gala", @"plum", @"pear", @"roots", @"nuts" ]));
  SAME(o.rootItems, (@[ @"fruit", @"roots", @"nuts" ]));
  SAME(o.visibleItems, o.rootItems);
  [o expandItems:@[ @"apple" ]];
  CHECK([o isExpanded:@"apple"] && ![o isVisible:@"apple"] && ![o isVisible:@"cox"]);
  [o expandItems:@[ @"fruit" ]];
  SAME(o.visibleItems, (@[ @"fruit", @"apple", @"cox", @"gala", @"plum", @"pear", @"roots", @"nuts" ]));
  INT([o levelOfItem:@"cox"], 2);
  INT([o indexOfItem:@"roots"], 6);
  INT([o indexOfItem:@"stone"], NSNotFound);
  SAME([o parentOfChildItem:@"cox"], @"apple");
  SAME([o parentOfChildItem:@"nuts"], nil);
  SAME([o snapshotOfParentItem:@"fruit"].rootItems, (@[ @"apple", @"plum", @"pear" ]));
  SAME([o snapshotOfParentItem:@"apple" includingParentItem:YES].items, (@[ @"apple", @"cox", @"gala" ]));
  Outline *copy = [o copy];
  CHECK([copy isEqual:o]);
  [copy deleteItems:@[ @"apple" ]];
  CHECK(![copy containsItem:@"cox"] && [o containsItem:@"cox"]);
  Outline *more = [[Outline alloc] init];
  [more appendItems:@[ @"x", @"y" ]];
  [copy replaceChildrenOfParentItem:@"fruit" withSnapshot:more];
  SAME(copy.items, (@[ @"fruit", @"x", @"y", @"roots", @"nuts" ]));
  more = [[Outline alloc] init];
  [more appendItems:@[ @"p", @"q" ]];
  SAME([copy insertSnapshot:more afterItem:@"roots"], @"q");
  SAME(copy.rootItems, (@[ @"fruit", @"roots", @"p", @"q", @"nuts" ]));
  THROWS([copy appendItems:@[ @"p" ]]);
  THROWS([copy appendItems:@[ @"1" ] intoParentItem:@"nobody"]);
  THROWS([copy expandItems:@[ @"nobody" ]]);
}

static void applying(void) {
  UICollectionView *v = rows();
  __block int made = 0;
  UICollectionViewCellRegistration *cells = [UICollectionViewCellRegistration
      registrationWithCellClass:[Cell class]
           configurationHandler:^(Cell *cell, NSIndexPath *p, NSString *item) {
             made++;
             cell.label.text = item;
           }];
  Data *d = [[Data alloc] initWithCollectionView:v
                                    cellProvider:^(UICollectionView *view, NSIndexPath *p, NSString *item) {
                                      return [view dequeueConfiguredReusableCellWithRegistration:cells
                                                                                    forIndexPath:p
                                                                                            item:item];
                                    }];
  CHECK(v.dataSource == d);
  INT(v.numberOfSections, 0);
  [d applySnapshot:snapshot(@{ @"A" : @[ @"1", @"2", @"3" ], @"B" : @[ @"4", @"5" ] }) animatingDifferences:NO];
  [v layoutIfNeeded];
  SAME(shown(v), (@[ @"1", @"2", @"3", @"4", @"5" ]));
  INT(made, 5);
  SAME([d itemIdentifierForIndexPath:P(1, 0)], @"4");
  SAME([d itemIdentifierForIndexPath:P(1, 2)], nil);
  SAME([d indexPathForItemIdentifier:@"3"], P(0, 2));
  SAME([d indexPathForItemIdentifier:@"9"], nil);
  SAME([d sectionIdentifierForIndex:1], @"B");
  INT([d indexForSectionIdentifier:@"Z"], NSNotFound);

  // Only what is new is made; the others keep their cells.
  UICollectionViewCell *two = [v cellForItemAtIndexPath:P(0, 1)], *four = [v cellForItemAtIndexPath:P(1, 0)];
  [v selectItemAtIndexPath:P(1, 0) animated:NO scrollPosition:0];
  __block BOOL finished = NO;
  [d applySnapshot:snapshot(@{ @"A" : @[ @"4", @"2", @"6" ], @"B" : @[ @"5", @"1" ] }) animatingDifferences:YES
        completion:^{ finished = YES; }];
  SAME(shown(v), (@[ @"4", @"2", @"6", @"5", @"1" ]));
  INT(made, 6);
  CHECK([v cellForItemAtIndexPath:P(0, 1)] == two);
  CHECK([v cellForItemAtIndexPath:P(0, 0)] == four);
  SAME(v.indexPathsForSelectedItems, (@[ P(0, 0) ]));
  CHECK(finished);

  Snapshot *s = [d snapshot];
  [s reconfigureItemsWithIdentifiers:@[ @"2" ]];
  [s deleteItemsWithIdentifiers:@[ @"4" ]];
  [d applySnapshot:s animatingDifferences:NO];
  INT(made, 7);
  CHECK([v cellForItemAtIndexPath:P(0, 0)] == two);
  s = [d snapshot];
  INT(s.reconfiguredItemIdentifiers.count, 0);
  [s reloadItemsWithIdentifiers:@[ @"2" ]];
  [d applySnapshot:s animatingDifferences:NO];
  INT(made, 8);
  [d applySnapshot:[d snapshot] animatingDifferences:YES];
  INT(made, 8);
  [d applySnapshotUsingReloadData:[d snapshot]];
  [v layoutIfNeeded];
  INT(made, 12);

  // Moving, as a finger would. Nothing can be moved until the data source is told what may be.
  CHECK(![v beginInteractiveMovementForItemAtIndexPath:P(0, 0)]);
  __block NSDiffableDataSourceTransaction *told = nil;
  d.reorderingHandlers.canReorderItemHandler = ^(NSString *item) { return (BOOL)![item isEqual:@"5"]; };
  d.reorderingHandlers.didReorderHandler = ^(NSDiffableDataSourceTransaction *t) { told = t; };
  CHECK(![v beginInteractiveMovementForItemAtIndexPath:P(1, 0)]);
  CHECK([v beginInteractiveMovementForItemAtIndexPath:P(0, 0)]);
  [v updateInteractiveMovementTargetPosition:CGPointMake(160, 150)];  // on the second of B
  [v endInteractiveMovement];
  SAME([d snapshot].itemIdentifiers, (@[ @"6", @"5", @"2", @"1" ]));
  SAME(told.initialSnapshot.itemIdentifiers, (@[ @"2", @"6", @"5", @"1" ]));
  SAME(told.finalSnapshot.itemIdentifiers, (@[ @"6", @"5", @"2", @"1" ]));
  INT(told.sectionTransactions.count, 2);
  NSDiffableDataSourceSectionTransaction *second = told.sectionTransactions[1];
  SAME(second.finalSnapshot.items, (@[ @"5", @"2", @"1" ]));
  INT(told.difference.insertions.count, 1);
  SAME(shown(v), (@[ @"6", @"5", @"2", @"1" ]));
  done(v);
}

static void sections(void) {
  UICollectionView *v = rows();
  Data *d = [[Data alloc] initWithCollectionView:v
                                    cellProvider:^(UICollectionView *view, NSIndexPath *p, NSString *item) {
                                      Cell *c = [view dequeueReusableCellWithReuseIdentifier:@"cell" forIndexPath:p];
                                      c.label.text = item;
                                      return c;
                                    }];
  Outline *o = [[Outline alloc] init];
  [o appendItems:@[ @"fruit", @"nuts" ]];
  [o appendItems:@[ @"apple", @"pear" ] intoParentItem:@"fruit"];
  [d applySnapshot:o toSection:@"food" animatingDifferences:NO];
  [v layoutIfNeeded];
  SAME(shown(v), (@[ @"fruit", @"nuts" ]));
  SAME([d snapshot].sectionIdentifiers, (@[ @"food" ]));
  UICollectionViewCell *nuts = [v cellForItemAtIndexPath:P(0, 1)];
  o = [d snapshotForSection:@"food"];
  INT(o.items.count, 4);
  [o expandItems:@[ @"fruit" ]];
  [d applySnapshot:o toSection:@"food" animatingDifferences:YES];
  SAME(shown(v), (@[ @"fruit", @"apple", @"pear", @"nuts" ]));
  CHECK([v cellForItemAtIndexPath:P(0, 3)] == nuts);
  Outline *other = [[Outline alloc] init];
  [other appendItems:@[ @"cup" ]];
  [d applySnapshot:other toSection:@"things" animatingDifferences:YES];
  SAME(shown(v), (@[ @"fruit", @"apple", @"pear", @"nuts", @"cup" ]));
  INT([d snapshotForSection:@"none"].items.count, 0);
  // A snapshot of everything that says something else about the section ends its outline.
  Snapshot *s = [d snapshot];
  [s deleteItemsWithIdentifiers:@[ @"apple" ]];
  [d applySnapshot:s animatingDifferences:NO];
  SAME([d snapshotForSection:@"food"].rootItems, (@[ @"fruit", @"pear", @"nuts" ]));
  done(v);
}

void check_diffable(void) {
  outlines();
  applying();
  sections();
}
