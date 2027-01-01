#import "Check.h"

static UICollectionViewFlowLayout *rows(double height) {
  UICollectionViewFlowLayout *f = [[UICollectionViewFlowLayout alloc] init];
  f.itemSize = CGSizeMake(320, height);
  f.minimumLineSpacing = 0;
  return f;
}

void check_view(void) {
  Source *s = [Source counts:@[ @30 ]];
  UICollectionView *v = grid(rows(100), CGRectMake(0, 0, 320, 400), s);
  SAME(shown(v), (@[ @"a0", @"a1", @"a2", @"a3" ]));
  INT(v.numberOfSections, 1);
  INT([v numberOfItemsInSection:0], 30);
  REAL(v.contentSize.height, 3000);
  SAME(path([v indexPathForItemAtPoint:CGPointMake(10, 250)]), @"0.2");
  SAME([v indexPathForItemAtPoint:CGPointMake(10, 3500)], nil);
  Cell *first = (Cell *)[v cellForItemAtIndexPath:P(0, 0)];
  SAME(path([v indexPathForCell:first]), @"0.0");
  SAME(first.reuseIdentifier, @"cell");
  CHECK(first.superview == v);
  SAME([v cellForItemAtIndexPath:P(0, 9)], nil);

  // Scrolling: who comes, who goes, and that views come back.
  s.log = [NSMutableArray array];
  v.contentOffset = CGPointMake(0, 150);
  [v layoutIfNeeded];
  SAME(shown(v), (@[ @"a1", @"a2", @"a3", @"a4", @"a5" ]));
  SAME(s.take, (@[ @"gone 0.0", @"cell a4", @"will show 0.4", @"cell a5", @"will show 0.5" ]));
  CHECK([v cellForItemAtIndexPath:P(0, 4)] == first);
  INT(first.reused, 1);
  SAME([v indexPathForCell:[[Cell alloc] initWithFrame:CGRectZero]], nil);
  s.log = nil;
  for (int y = 150; y <= 2600; y += 50) {
    v.contentOffset = CGPointMake(0, y);
    [v layoutIfNeeded];
  }
  SAME(shown(v), (@[ @"a26", @"a27", @"a28", @"a29" ]));
  int cells = 0;
  for (UIView *w in v.subviews) cells += [w isKindOfClass:[Cell class]];
  INT(cells, 4);  // what is not in sight is not in the view

  // Scrolling to an item.
  [v scrollToItemAtIndexPath:P(0, 10) atScrollPosition:UICollectionViewScrollPositionTop animated:NO];
  REAL(v.contentOffset.y, 1000);
  [v scrollToItemAtIndexPath:P(0, 10) atScrollPosition:UICollectionViewScrollPositionCenteredVertically animated:NO];
  REAL(v.contentOffset.y, 850);
  [v scrollToItemAtIndexPath:P(0, 10) atScrollPosition:UICollectionViewScrollPositionBottom animated:NO];
  REAL(v.contentOffset.y, 700);
  [v scrollToItemAtIndexPath:P(0, 29) atScrollPosition:UICollectionViewScrollPositionTop animated:NO];
  REAL(v.contentOffset.y, 2600);
  [v scrollToItemAtIndexPath:P(0, 28) atScrollPosition:UICollectionViewScrollPositionNone animated:NO];
  REAL(v.contentOffset.y, 2600);
  THROWS([v scrollToItemAtIndexPath:P(0, 30) atScrollPosition:UICollectionViewScrollPositionTop animated:NO]);
  THROWS([v numberOfItemsInSection:3]);

  // Selection by the program: nobody is told.
  [v scrollToItemAtIndexPath:P(0, 0) atScrollPosition:UICollectionViewScrollPositionTop animated:NO];
  [v layoutIfNeeded];
  s.log = [NSMutableArray array];
  [v selectItemAtIndexPath:P(0, 1) animated:NO scrollPosition:UICollectionViewScrollPositionNone];
  SAME(paths(v.indexPathsForSelectedItems), @"0.1");
  CHECK([v cellForItemAtIndexPath:P(0, 1)].selected);
  [v selectItemAtIndexPath:P(0, 20) animated:NO scrollPosition:UICollectionViewScrollPositionTop];
  SAME(paths(v.indexPathsForSelectedItems), @"0.20");
  CHECK(![v cellForItemAtIndexPath:P(0, 1)].selected);
  REAL(v.contentOffset.y, 2000);
  [v layoutIfNeeded];
  CHECK([v cellForItemAtIndexPath:P(0, 20)].selected);
  v.contentOffset = CGPointZero;
  [v layoutIfNeeded];
  int lit = 0;
  for (Cell *c in v.visibleCells) lit += c.selected;
  INT(lit, 0);
  [v deselectItemAtIndexPath:P(0, 20) animated:NO];
  INT(v.indexPathsForSelectedItems.count, 0);
  v.allowsMultipleSelection = YES;
  [v selectItemAtIndexPath:P(0, 1) animated:NO scrollPosition:0];
  [v selectItemAtIndexPath:P(0, 2) animated:NO scrollPosition:0];
  SAME(paths(v.indexPathsForSelectedItems), @"0.1 0.2");
  [v selectItemAtIndexPath:nil animated:NO scrollPosition:0];
  INT(v.indexPathsForSelectedItems.count, 0);
  for (NSString *line in s.take) CHECK(![line containsString:@"select"]);

  // A reload forgets the selection and gives the first cells to the first items again.
  s.log = nil;
  [v selectItemAtIndexPath:P(0, 1) animated:NO scrollPosition:0];
  first = (Cell *)[v cellForItemAtIndexPath:P(0, 0)];
  s.sections = [NSMutableArray arrayWithObjects:[@[ @"x", @"y" ] mutableCopy], nil];
  [v reloadData];
  INT(v.indexPathsForSelectedItems.count, 0);
  INT([v numberOfItemsInSection:0], 2);
  [v selectItemAtIndexPath:P(0, 1) animated:NO scrollPosition:0];
  [v layoutIfNeeded];
  SAME(shown(v), (@[ @"x", @"y" ]));
  CHECK([v cellForItemAtIndexPath:P(0, 0)] == first);
  CHECK([v cellForItemAtIndexPath:P(0, 1)].selected);
  REAL(v.contentSize.height, 200);
  done(v);

  // What a data source may not do.
  v = grid(rows(100), CGRectMake(0, 0, 320, 400), [Source counts:@[ @1 ]]);
  THROWS([v dequeueReusableCellWithReuseIdentifier:@"unknown" forIndexPath:P(0, 0)]);
  s = [Source counts:@[ @1 ]];
  s.cellIdentifier = @"unknown";
  v.dataSource = s;
  THROWS([v layoutIfNeeded]);
  done(v);

  // Registrations.
  __block int configured = 0;
  UICollectionViewCellRegistration *r =
      [UICollectionViewCellRegistration registrationWithCellClass:[Cell class]
                                             configurationHandler:^(Cell *c, NSIndexPath *p, NSString *item) {
                                               c.label.text = item;
                                               configured++;
                                             }];
  v = grid(rows(100), CGRectMake(0, 0, 320, 400), [Source counts:@[ @1 ]]);
  Cell *c = [v dequeueConfiguredReusableCellWithRegistration:r forIndexPath:P(0, 0) item:@"made"];
  SAME(c.label.text, @"made");
  INT(configured, 1);
  done(v);

  // Configurations of cells.
  UICollectionViewCell *cell = [[UICollectionViewCell alloc] initWithFrame:CGRectMake(0, 0, 300, 50)];
  __block int updates = 0;
  __block BOOL wasSelected = NO;
  cell.configurationUpdateHandler = ^(UICollectionViewCell *cell, UICellConfigurationState *state) {
    updates++;
    wasSelected = state.selected;
  };
  [cell layoutIfNeeded];
  INT(updates, 1);
  cell.selected = YES;
  cell.highlighted = YES;
  INT(updates, 1);
  [cell layoutIfNeeded];
  INT(updates, 2);
  CHECK(wasSelected);
  UIView *back = [[UIView alloc] init];
  cell.selectedBackgroundView = back;
  CHECK(back.superview == cell);
  CHECK([cell.subviews indexOfObject:back] < [cell.subviews indexOfObject:cell.contentView]);
  RECT(back.frame, 0, 0, 300, 50);
}
