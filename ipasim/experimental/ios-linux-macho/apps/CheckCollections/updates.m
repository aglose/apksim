#import "Check.h"

static UICollectionView *list(Source *s, double height) {
  UICollectionViewFlowLayout *f = [[UICollectionViewFlowLayout alloc] init];
  f.itemSize = CGSizeMake(320, 50);
  f.minimumLineSpacing = 0;
  return grid(f, CGRectMake(0, 0, 320, height), s);
}

void check_updates(void) {
  Source *s = [Source counts:@[ @3, @2 ]];
  UICollectionView *v = list(s, 400);
  Cell *a1 = (Cell *)[v cellForItemAtIndexPath:P(0, 1)], *b0 = (Cell *)[v cellForItemAtIndexPath:P(1, 0)];
  s.log = [NSMutableArray array];
  __block int finished = 0;
  // Deletions and moves from are about what was, insertions and moves to about what will be.
  [v performBatchUpdates:^{
    [s.sections[0] removeObjectAtIndex:0];
    [s.sections[0] insertObject:@"new" atIndex:1];
    [s.sections[1] exchangeObjectAtIndex:0 withObjectAtIndex:1];
    [v insertItemsAtIndexPaths:@[ P(0, 1) ]];
    [v deleteItemsAtIndexPaths:@[ P(0, 0) ]];
    [v moveItemAtIndexPath:P(1, 1) toIndexPath:P(1, 0)];
    INT([v numberOfItemsInSection:0], 3);
  } completion:^(BOOL ok) { finished++; }];
  INT(finished, 1);
  SAME(shown(v), (@[ @"a1", @"new", @"a2", @"b1", @"b0" ]));
  CHECK([v cellForItemAtIndexPath:P(0, 0)] == a1);
  CHECK([v cellForItemAtIndexPath:P(1, 1)] == b0);
  RECT(a1.frame, 0, 0, 320, 50);
  RECT(b0.frame, 0, 200, 320, 50);
  SAME(s.take, (@[ @"cell new", @"will show 0.1", @"gone 0.0" ]));  // only the new item was asked for

  // The selection follows its item; a reloaded or deleted one loses it.
  v.allowsMultipleSelection = YES;
  [v selectItemAtIndexPath:P(0, 2) animated:NO scrollPosition:0];
  [v selectItemAtIndexPath:P(1, 0) animated:NO scrollPosition:0];
  [v performBatchUpdates:^{
    [s.sections insertObject:[@[ @"z0" ] mutableCopy] atIndex:0];
    [v insertSections:[NSIndexSet indexSetWithIndex:0]];
  } completion:nil];
  SAME(paths(v.indexPathsForSelectedItems), @"1.2 2.0");
  SAME(shown(v), (@[ @"z0", @"a1", @"new", @"a2", @"b1", @"b0" ]));
  [v reloadItemsAtIndexPaths:@[ P(1, 2) ]];
  SAME(paths(v.indexPathsForSelectedItems), @"2.0");
  [s.sections removeObjectAtIndex:2];
  [v deleteSections:[NSIndexSet indexSetWithIndex:2]];
  INT(v.indexPathsForSelectedItems.count, 0);
  [s.sections exchangeObjectAtIndex:0 withObjectAtIndex:1];
  [v moveSection:1 toSection:0];
  SAME(shown(v), (@[ @"a1", @"new", @"a2", @"z0" ]));
  CHECK([v cellForItemAtIndexPath:P(0, 0)] == a1);

  // Reloading gives another cell, reconfiguring the same.
  Cell *z = (Cell *)[v cellForItemAtIndexPath:P(1, 0)];
  int reused = z.reused;
  s.sections[1][0] = @"z1";
  [v reconfigureItemsAtIndexPaths:@[ P(1, 0) ]];
  SAME(z.label.text, @"z1");
  CHECK([v cellForItemAtIndexPath:P(1, 0)] == z);
  INT(z.reused, reused);
  s.sections[1][0] = @"z2";
  [v reloadItemsAtIndexPaths:@[ P(1, 0) ]];
  SAME(shown(v), (@[ @"a1", @"new", @"a2", @"z2" ]));

  // Counts that do not add up.
  THROWS([v deleteItemsAtIndexPaths:@[ P(0, 0) ]]);
  done(v);
  s = [Source counts:@[ @3 ]];
  v = list(s, 400);
  THROWS([v performBatchUpdates:^{ [v insertItemsAtIndexPaths:@[ P(0, 9) ]]; } completion:nil]);
  done(v);

  // Nested updates are one; without a window everything happens as well.
  s = [Source counts:@[ @30 ]];
  v = list(s, 200);
  [v removeFromSuperview];
  [v performBatchUpdates:^{
    [s.sections[0] removeObjectsInRange:NSMakeRange(0, 10)];
    [v performBatchUpdates:^{
      NSMutableArray *gone = [NSMutableArray array];
      for (int i = 0; i < 10; i++) [gone addObject:P(0, i)];
      [v deleteItemsAtIndexPaths:gone];
    } completion:nil];
  } completion:nil];
  [v layoutIfNeeded];
  SAME(shown(v), (@[ @"a10", @"a11", @"a12", @"a13" ]));

  // The end of a list that got shorter.
  v = list(s, 200);
  [v scrollToItemAtIndexPath:P(0, 19) atScrollPosition:UICollectionViewScrollPositionBottom animated:NO];
  REAL(v.contentOffset.y, 800);
  [v layoutIfNeeded];
  [s.sections[0] removeObjectsInRange:NSMakeRange(6, 14)];
  [v reloadData];
  [v layoutIfNeeded];
  REAL(v.contentOffset.y, 100);
  SAME(shown(v), (@[ @"a12", @"a13", @"a14", @"a15" ]));
  done(v);

  // An item under a finger: the data source hears of it at the end.
  s = [Source counts:@[ @5, @2 ]];
  s.movable = YES;
  s.log = [NSMutableArray array];
  v = list(s, 400);
  [s take];
  Cell *moving = (Cell *)[v cellForItemAtIndexPath:P(0, 1)];
  CHECK([v beginInteractiveMovementForItemAtIndexPath:P(0, 1)]);
  CHECK(![v beginInteractiveMovementForItemAtIndexPath:P(0, 2)]);
  [v updateInteractiveMovementTargetPosition:CGPointMake(160, 170)];
  REAL(moving.center.y, 170);
  RECT([v cellForItemAtIndexPath:P(0, 1)].frame, 0, 50, 320, 50);  // a2 made room
  SAME(((Cell *)[v cellForItemAtIndexPath:P(0, 1)]).label.text, @"a2");
  SAME(s.sections[0], (@[ @"a0", @"a1", @"a2", @"a3", @"a4" ]));
  [v updateInteractiveMovementTargetPosition:CGPointMake(160, 270)];  // over the first of the other section
  INT([v numberOfItemsInSection:1], 3);
  [v endInteractiveMovement];
  SAME(s.sections[0], (@[ @"a0", @"a2", @"a3", @"a4" ]));
  SAME(s.sections[1], (@[ @"a1", @"b0", @"b1" ]));
  SAME(shown(v), (@[ @"a0", @"a2", @"a3", @"a4", @"a1", @"b0", @"b1" ]));
  CHECK([v cellForItemAtIndexPath:P(1, 0)] == moving);
  RECT(moving.frame, 0, 200, 320, 50);
  SAME(s.take, (@[ @"moved 0.1 to 1.0" ]));
  [v beginInteractiveMovementForItemAtIndexPath:P(0, 0)];
  [v updateInteractiveMovementTargetPosition:CGPointMake(160, 170)];
  [v cancelInteractiveMovement];
  SAME(shown(v), (@[ @"a0", @"a2", @"a3", @"a4", @"a1", @"b0", @"b1" ]));
  RECT([v cellForItemAtIndexPath:P(0, 0)].frame, 0, 0, 320, 50);
  done(v);
}
