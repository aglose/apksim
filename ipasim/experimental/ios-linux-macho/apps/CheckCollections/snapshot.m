#import "Check.h"

static NSDiffableDataSourceSnapshot *two(void) {
  NSDiffableDataSourceSnapshot *s = [[NSDiffableDataSourceSnapshot alloc] init];
  [s appendSectionsWithIdentifiers:@[ @"A", @"B" ]];
  [s appendItemsWithIdentifiers:@[ @1, @2, @3 ] intoSectionWithIdentifier:@"A"];
  [s appendItemsWithIdentifiers:@[ @4, @5 ]];  // the last section
  return s;
}
static NSString *text(NSDiffableDataSourceSnapshot *s) {
  NSMutableArray *all = [NSMutableArray array];
  for (id section in s.sectionIdentifiers)
    [all addObject:F(@"%@:%@", section,
                     [[s itemIdentifiersInSectionWithIdentifier:section] componentsJoinedByString:@","])];
  return [all componentsJoinedByString:@" "];
}

void check_snapshot(void) {
  NSDiffableDataSourceSnapshot *s = two();
  SAME(text(s), @"A:1,2,3 B:4,5");
  INT(s.numberOfItems, 5);
  INT(s.numberOfSections, 2);
  INT([s numberOfItemsInSection:@"A"], 3);
  INT([s indexOfItemIdentifier:@4], 3);  // among all items
  INT([s indexOfItemIdentifier:@9], NSNotFound);
  INT([s indexOfSectionIdentifier:@"B"], 1);
  INT([s indexOfSectionIdentifier:@"C"], NSNotFound);
  SAME([s sectionIdentifierForSectionContainingItemIdentifier:@5], @"B");
  SAME([s sectionIdentifierForSectionContainingItemIdentifier:@9], nil);

  [s insertItemsWithIdentifiers:@[ @10, @11 ] beforeItemWithIdentifier:@2];
  SAME(text(s), @"A:1,10,11,2,3 B:4,5");
  [s insertItemsWithIdentifiers:@[ @12 ] afterItemWithIdentifier:@5];
  [s deleteItemsWithIdentifiers:@[ @1, @4, @99 ]];
  SAME(text(s), @"A:10,11,2,3 B:5,12");
  [s moveItemWithIdentifier:@12 beforeItemWithIdentifier:@10];
  [s moveItemWithIdentifier:@11 afterItemWithIdentifier:@5];
  SAME(text(s), @"A:12,10,2,3 B:5,11");
  [s insertSectionsWithIdentifiers:@[ @"C" ] beforeSectionWithIdentifier:@"A"];
  [s insertSectionsWithIdentifiers:@[ @"D" ] afterSectionWithIdentifier:@"A"];
  SAME(text(s), @"C: A:12,10,2,3 D: B:5,11");
  [s moveSectionWithIdentifier:@"B" beforeSectionWithIdentifier:@"C"];
  [s moveSectionWithIdentifier:@"C" afterSectionWithIdentifier:@"D"];
  SAME(text(s), @"B:5,11 A:12,10,2,3 D: C:");
  [s deleteSectionsWithIdentifiers:@[ @"A", @"D" ]];
  SAME(text(s), @"B:5,11 C:");
  INT([s indexOfItemIdentifier:@12], NSNotFound);

  // Copies are values.
  NSDiffableDataSourceSnapshot *c = [s copy];
  CHECK([c isEqual:s]);
  [c appendItemsWithIdentifiers:@[ @7 ] intoSectionWithIdentifier:@"C"];
  SAME(text(s), @"B:5,11 C:");
  SAME(text(c), @"B:5,11 C:7");
  [c reloadItemsWithIdentifiers:@[ @7 ]];
  [c reconfigureItemsWithIdentifiers:@[ @5 ]];
  [c reloadSectionsWithIdentifiers:@[ @"B" ]];
  SAME(c.reloadedItemIdentifiers, @[ @7 ]);
  SAME(c.reconfiguredItemIdentifiers, @[ @5 ]);
  SAME(c.reloadedSectionIdentifiers, @[ @"B" ]);
  [s deleteAllItems];
  INT(s.numberOfSections, 0);
  INT(s.numberOfItems, 0);

  // Items that are there already move to the end.
  s = two();
  [s appendItemsWithIdentifiers:@[ @1 ] intoSectionWithIdentifier:@"B"];
  SAME(text(s), @"A:2,3 B:4,5,1");

  s = [[NSDiffableDataSourceSnapshot alloc] init];
  THROWS([s appendItemsWithIdentifiers:@[ @1 ]]);
  s = two();
  THROWS([s appendItemsWithIdentifiers:@[ @8 ] intoSectionWithIdentifier:@"Z"]);
  THROWS([s appendSectionsWithIdentifiers:@[ @"A" ]]);
  THROWS([s appendItemsWithIdentifiers:@[ @8, @8 ]]);
  THROWS([s insertItemsWithIdentifiers:@[ @8 ] beforeItemWithIdentifier:@99]);
  THROWS([s moveItemWithIdentifier:@1 afterItemWithIdentifier:@99]);
  THROWS([s moveSectionWithIdentifier:@"Z" afterSectionWithIdentifier:@"A"]);
  THROWS([s reloadItemsWithIdentifiers:@[ @99 ]]);
  THROWS([s reconfigureItemsWithIdentifiers:@[ @99 ]]);
  THROWS([s reloadSectionsWithIdentifiers:@[ @"Z" ]]);
  THROWS([s itemIdentifiersInSectionWithIdentifier:@"Z"]);
  THROWS([s numberOfItemsInSection:@"Z"]);

  // Many items: each mutation is about what it touches, and finding an index is quick.
  s = [[NSDiffableDataSourceSnapshot alloc] init];
  // The time for one index is compared with that in a small snapshot, as nobody knows how fast the machine is.
  [s appendSectionsWithIdentifiers:@[ @"A" ]];
  double few = 0, much = 0;
  for (int n = 500; n <= 8000; n *= 16) {
    NSMutableArray *many = [NSMutableArray array];
    for (int i = (int)s.numberOfItems; i < n; i++) [many addObject:@(i)];
    [s appendItemsWithIdentifiers:many];
    double best = INFINITY;
    for (int again = 0; again < 5; again++) {
      NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
      long sum = 0;
      for (int i = 0; i < n; i++) sum += [s indexOfItemIdentifier:@(i)];
      best = MIN(best, (NSProcessInfo.processInfo.systemUptime - start) / n);
      INT(sum, (long)n * (n - 1) / 2);
    }
    if (n == 500) few = best; else much = best;
  }
  report(much < 5 * few, __FILE__, __LINE__, "8000 indexes", F(@"%.2f us for one of 500, %.2f us for one of 8000", few * 1e6, much * 1e6));
}
