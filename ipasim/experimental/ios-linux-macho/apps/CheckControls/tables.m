#import "check.h"

NSString *paths(NSArray<NSIndexPath *> *all) {
  NSMutableArray *out = [NSMutableArray array];
  for (NSIndexPath *p in all) [out addObject:[NSString stringWithFormat:@"%ld.%ld", (long)p.section, (long)p.row]];
  return [out componentsJoinedByString:@" "];
}

@implementation List
+ (instancetype)list:(NSArray<NSArray<NSString *> *> *)sections {
  List *l = [[self alloc] init];
  l.sections = [NSMutableArray array];
  for (NSArray *s in sections) [l.sections addObject:[s mutableCopy]];
  l.log = [NSMutableArray array];
  return l;
}
- (NSString *)take {
  NSString *all = [_log componentsJoinedByString:@" "];
  [_log removeAllObjects];
  return all;
}
- (void)note:(NSString *)what at:(NSIndexPath *)p {
  [_log addObject:[NSString stringWithFormat:@"%@%ld.%ld", what, (long)p.section, (long)p.row]];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _sections.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _sections[s].count; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
  return s < (NSInteger)_headers.count ? _headers[s] : nil;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
  return s < (NSInteger)_footers.count ? _footers[s] : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"row"];
  if (!c) {
    c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"row"];
    _made++;
  }
  _configured++;
  c.textLabel.text = _sections[p.section][p.row];
  c.textLabel.numberOfLines = _wrap ? 0 : 1;
  return c;
}
- (void)tableView:(UITableView *)t willDisplayCell:(UITableViewCell *)c forRowAtIndexPath:(NSIndexPath *)p {
  [self note:@"+" at:p];
}
- (void)tableView:(UITableView *)t didEndDisplayingCell:(UITableViewCell *)c forRowAtIndexPath:(NSIndexPath *)p {
  [self note:@"-" at:p];
}
@end

static NSArray<NSString *> *many(int n) {
  NSMutableArray *rows = [NSMutableArray array];
  for (int i = 0; i < n; i++) [rows addObject:[NSString stringWithFormat:@"Row %d", i]];
  return rows;
}
static UITableView *table(UIWindow *w, List *l, UITableViewStyle style, double width, double height) {
  UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, width, height) style:style];
  t.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  t.rowHeight = 50;
  t.dataSource = l;
  t.delegate = l;
  [w.rootViewController.view addSubview:t];
  [t layoutIfNeeded];
  return t;
}
static NSString *text(UITableView *t, NSInteger s, NSInteger r) {
  return [t cellForRowAtIndexPath:PATH(s, r)].textLabel.text;
}

static void rows(UIWindow *w) {
  List *l = [List list:@[ many(1000) ]];
  UITableView *t = table(w, l, UITableViewStylePlain, 320, 400);
  SAME(paths(t.indexPathsForVisibleRows), @"0.0 0.1 0.2 0.3 0.4 0.5 0.6 0.7", "the rows on the screen");
  CHECK(l.made == 8, "only those have cells", "%d made", l.made);
  NEAR(t.contentSize.height, 50000, 0, "content height");
  SAME([l take], @"+0.0 +0.1 +0.2 +0.3 +0.4 +0.5 +0.6 +0.7", "willDisplay");
  FRAME([t cellForRowAtIndexPath:PATH(0, 3)], 0, 150, 320, 50, "a row's frame");
  CHECK([t cellForRowAtIndexPath:PATH(0, 8)] == nil, "no cell for a row out of sight", "there is one");
  t.contentOffset = CGPointMake(0, 125);
  [t layoutIfNeeded];
  SAME(paths(t.indexPathsForVisibleRows), @"0.2 0.3 0.4 0.5 0.6 0.7 0.8 0.9 0.10", "after scrolling");
  SAME([l take], @"-0.0 -0.1 +0.8 +0.9 +0.10", "what left and what came");
  CHECK(l.made == 9, "cells are used again", "%d made", l.made);
  t.contentOffset = CGPointMake(0, 30000);
  [t layoutIfNeeded];
  CHECK(l.made == 9, "a jump makes no cells", "%d made", l.made);
  SAME(text(t, 0, 600), @"Row 600", "far down");
  SAME([t indexPathForCell:[t cellForRowAtIndexPath:PATH(0, 601)]], PATH(0, 601), "the path of a cell");
  SAME([t indexPathForRowAtPoint:CGPointMake(10, 30149)], PATH(0, 602), "the path at a point");
  SAME(paths([t indexPathsForRowsInRect:CGRectMake(0, 99, 10, 52)]), @"0.1 0.2 0.3", "the paths in a rectangle");
  [t scrollToRowAtIndexPath:PATH(0, 10) atScrollPosition:UITableViewScrollPositionTop animated:NO];
  NEAR(t.contentOffset.y, 500, 0, "scrolled to the top");
  [t scrollToRowAtIndexPath:PATH(0, 20) atScrollPosition:UITableViewScrollPositionNone animated:NO];
  NEAR(t.contentOffset.y, 21 * 50 - 400, 0, "scrolled as little as needed");
  [t scrollToRowAtIndexPath:PATH(0, 100) atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
  NEAR(t.contentOffset.y, 5025 - 200, 0, "scrolled to the middle");
  [t scrollToRowAtIndexPath:PATH(0, 999) atScrollPosition:UITableViewScrollPositionTop animated:NO];
  NEAR(t.contentOffset.y, 50000 - 400, 0, "not past the end");
  SAME(raised(^{ [t scrollToRowAtIndexPath:PATH(0, 1000) atScrollPosition:UITableViewScrollPositionTop animated:NO]; }),
       NSRangeException, "a row that is not there");
  [t removeFromSuperview];
}

// Self-sizing: rows with more text are taller, and heights follow the width.
static void sizes(UIWindow *w) {
  NSString *words = @"one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen";
  List *l = [List list:@[ @[ @"short", words, @"short" ] ]];
  l.wrap = YES;
  UITableView *t = table(w, l, UITableViewStylePlain, 320, 600);
  t.rowHeight = UITableViewAutomaticDimension;
  [t layoutIfNeeded];
  double one = [t rectForRowAtIndexPath:PATH(0, 0)].size.height, two = [t rectForRowAtIndexPath:PATH(0, 1)].size.height;
  CHECK(one >= 43.5 && one <= 45, "one line", "%g", one);
  CHECK(two > one + 15, "more lines are taller", "%g", two);
  NEAR([t rectForRowAtIndexPath:PATH(0, 2)].origin.y, one + two, 0.01, "rows follow each other");
  NEAR(t.contentSize.height, one * 2 + two, 0.01, "the content fits them");
  t.frame = CGRectMake(0, 0, 160, 600);
  [t layoutIfNeeded];
  double narrow = [t rectForRowAtIndexPath:PATH(0, 1)].size.height;
  CHECK(narrow > two + 15, "narrower is taller", "%g, was %g", narrow, two);
  [t removeFromSuperview];
}

static void sections(UIWindow *w) {
  List *l = [List list:@[ many(10), many(10), many(10) ]];
  l.headers = @[ @"A", @"B", @"C" ];
  UITableView *t = table(w, l, UITableViewStylePlain, 320, 400);
  t.sectionHeaderTopPadding = 0;
  [t layoutIfNeeded];
  NEAR([t rectForHeaderInSection:0].size.height, 28, 0, "a plain header");
  NEAR([t rectForRowAtIndexPath:PATH(1, 0)].origin.y, 28 * 2 + 500, 0, "below two headers");
  NEAR([t rectForSection:1].size.height, 528, 0, "a section");
  SAME([t headerViewForSection:0].textLabel.text, @"A", "its title");
  t.contentOffset = CGPointMake(0, 200);
  [t layoutIfNeeded];
  NEAR([t headerViewForSection:0].frame.origin.y, 200, 0, "a pinned header");
  t.contentOffset = CGPointMake(0, 510);
  [t layoutIfNeeded];
  NEAR([t headerViewForSection:0].frame.origin.y, 500, 0, "pushed out by the next section");
  NEAR([t headerViewForSection:1].frame.origin.y, 528, 0, "which is not pinned yet");
  [t removeFromSuperview];

  // Beside a cutout: the content of rows, headers and footers keeps clear of it, their backgrounds do not.
  l.footers = @[ @"end" ];
  t = table(w, l, UITableViewStylePlain, 390, 400);
  t.sectionHeaderTopPadding = 0;
  [t layoutIfNeeded];
  UIView *title = [t headerViewForSection:0].contentView;
  FRAME(title, 0, 0, 390, 28, "a header's content without a cutout");
  w.rootViewController.additionalSafeAreaInsets = UIEdgeInsetsMake(0, 59, 0, 30);
  t.frame = CGRectMake(0, 0, w.bounds.size.width, 700);
  [t layoutIfNeeded];
  NEAR(t.safeAreaInsets.left, 59, 0, "the table's safe area");
  double clear = w.bounds.size.width - 59 - 30;
  FRAME([t headerViewForSection:0], 0, 0, w.bounds.size.width, 28, "a header is as wide as the table");
  FRAME(title, 59, 0, clear, 28, "a header's content beside a cutout");
  FRAME([t footerViewForSection:0].contentView, 59, 0, clear, [t footerViewForSection:0].bounds.size.height,
        "a footer's");
  NEAR([t cellForRowAtIndexPath:PATH(0, 0)].contentView.frame.origin.x, 59, 0, "a row's");
  t.insetsContentViewsToSafeArea = NO;
  [t layoutIfNeeded];
  FRAME(title, 0, 0, w.bounds.size.width, 28, "unless the table does not want it");
  w.rootViewController.additionalSafeAreaInsets = UIEdgeInsetsZero;
  [t removeFromSuperview];

  List *g = [List list:@[ many(2), many(1) ]];
  t = table(w, g, UITableViewStyleInsetGrouped, 390, 600);
  FRAME([t cellForRowAtIndexPath:PATH(0, 0)], 16, 35, 358, 50, "inset rows below the first gap");
  t.tableHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 80)];
  t.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 30)];
  [t layoutIfNeeded];
  FRAME(t.tableHeaderView, 0, 0, 390, 80, "a table header");
  NEAR(CGRectGetMaxY(t.tableFooterView.frame), t.contentSize.height, 0.01, "the table's footer at the end");
  [t removeFromSuperview];
}

// Where the line below the first row begins, and how far from the right edge it ends.
static UIEdgeInsets separator(UITableView *t) {
  [t layoutIfNeeded];
  UITableViewCell *c = [t cellForRowAtIndexPath:PATH(0, 0)];
  [c setNeedsLayout];
  [c layoutIfNeeded];
  for (UIView *v in c.subviews)
    if ([v.backgroundColor isEqual:t.separatorColor])
      return UIEdgeInsetsMake(0, v.frame.origin.x, 0, c.bounds.size.width - CGRectGetMaxX(v.frame));
  return UIEdgeInsetsMake(0, -1, 0, -1);
}
static void separators(UIWindow *w) {
  List *l = [List list:@[ many(3) ]];
  UITableView *t = table(w, l, UITableViewStylePlain, 320, 400);
  t.separatorColor = UIColor.redColor;
  [t reloadData];
  UIEdgeInsets i = separator(t);
  CHECK(i.left == 16 && i.right == 0, "a separator is inset where the text begins", "%g, %g", i.left, i.right);
  [t cellForRowAtIndexPath:PATH(0, 0)].semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
  i = separator(t);
  CHECK(i.left == 0 && i.right == 16, "on the right in a right-to-left cell", "%g, %g", i.left, i.right);
  [t removeFromSuperview];
}

@interface Reused : UITableViewCell
@property(nonatomic) int prepared;
@end
@implementation Reused
- (void)prepareForReuse {
  [super prepareForReuse];
  _prepared++;
}
@end
@interface ReusedList : List
@property(nonatomic) BOOL byPath;
@end
@implementation ReusedList
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = _byPath ? [t dequeueReusableCellWithIdentifier:@"reused" forIndexPath:p]
                               : [t dequeueReusableCellWithIdentifier:@"reused"];
  c.textLabel.text = self.sections[p.section][p.row];
  return c;
}
@end
// A row that is configured again keeps its cell as it is; one that is reloaded gets a cell prepared for it.
static void reconfiguring(UIWindow *w) {
  for (int byPath = 0; byPath < 2; byPath++) {
    ReusedList *l = [ReusedList list:@[ @[ @"a", @"b", @"c" ] ]];
    l.byPath = byPath;
    UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, 320, 600) style:UITableViewStylePlain];
    [t registerClass:[Reused class] forCellReuseIdentifier:@"reused"];
    t.dataSource = l;
    [w.rootViewController.view addSubview:t];
    [t layoutIfNeeded];
    Reused *c = [t cellForRowAtIndexPath:PATH(0, 1)];
    int before = c.prepared;
    l.sections[0][1] = @"B";
    [t reconfigureRowsAtIndexPaths:@[ PATH(0, 1) ]];
    CHECK([t cellForRowAtIndexPath:PATH(0, 1)] == c, "reconfiguring a row keeps its cell", "another one");
    SAME(text(t, 0, 1), @"B", "a reconfigured row");
    CHECK(c.prepared == before, "which is not prepared for reuse", "%d times", c.prepared - before);
    for (int i = 0; i < 2; i++) {
      l.sections[0][1] = @"reloaded";
      [t reloadRowsAtIndexPaths:@[ PATH(0, 1) ] withRowAnimation:UITableViewRowAnimationNone];
      [t layoutIfNeeded];
    }
    SAME(text(t, 0, 1), @"reloaded", "a reloaded row");
    CHECK(((Reused *)[t cellForRowAtIndexPath:PATH(0, 1)]).prepared > 0, "a cell used again for it is prepared", "no");
    [t removeFromSuperview];
  }
}

static void updates(UIWindow *w) {
  List *l = [List list:@[ @[ @"a", @"b", @"c", @"d" ], @[ @"x", @"y" ] ]];
  UITableView *t = table(w, l, UITableViewStylePlain, 320, 600);
  UITableViewCell *c = [t cellForRowAtIndexPath:PATH(0, 2)];
  int before = l.configured;
  [l.sections[0] removeObjectAtIndex:1];
  [t deleteRowsAtIndexPaths:@[ PATH(0, 1) ] withRowAnimation:UITableViewRowAnimationFade];
  CHECK([t cellForRowAtIndexPath:PATH(0, 1)] == c, "the row after a deleted one keeps its cell", "no");
  CHECK(l.configured == before, "and is not asked for again", "%d", l.configured - before);
  NEAR(t.contentSize.height, 250, 0, "one row less");
  [l.sections[0] insertObject:@"new" atIndex:0];
  [t insertRowsAtIndexPaths:@[ PATH(0, 0) ] withRowAnimation:UITableViewRowAnimationAutomatic];
  SAME(text(t, 0, 0), @"new", "inserted");
  SAME(text(t, 0, 2), @"c", "moved down");
  CHECK(l.configured == before + 1, "one cell for one row", "%d", l.configured - before);

  // Deletions and reloads count from before the updates, insertions from after them.
  [t beginUpdates];
  [l.sections[0] removeObjectAtIndex:0];
  [l.sections[0] addObject:@"last"];
  [l.sections[1] replaceObjectAtIndex:1 withObject:@"Y"];
  [t insertRowsAtIndexPaths:@[ PATH(0, 3) ] withRowAnimation:UITableViewRowAnimationNone];
  [t deleteRowsAtIndexPaths:@[ PATH(0, 0) ] withRowAnimation:UITableViewRowAnimationNone];
  [t reloadRowsAtIndexPaths:@[ PATH(1, 1) ] withRowAnimation:UITableViewRowAnimationNone];
  [t endUpdates];
  SAME(text(t, 0, 0), @"a", "a batch: first");
  SAME(text(t, 0, 3), @"last", "a batch: last");
  SAME(text(t, 1, 1), @"Y", "a batch: reloaded");
  NSString *moved = l.sections[0][0];
  [l.sections[0] removeObjectAtIndex:0];
  [l.sections[1] addObject:moved];
  c = [t cellForRowAtIndexPath:PATH(0, 0)];
  [t selectRowAtIndexPath:PATH(0, 0) animated:NO scrollPosition:UITableViewScrollPositionNone];
  [t moveRowAtIndexPath:PATH(0, 0) toIndexPath:PATH(1, 2)];
  CHECK([t cellForRowAtIndexPath:PATH(1, 2)] == c && c.selected, "a moved row keeps its cell and selection", "no");
  SAME([t indexPathForSelectedRow], PATH(1, 2), "the selection moves along");
  [l.sections insertObject:[@[ @"s" ] mutableCopy] atIndex:0];
  [t insertSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationTop];
  SAME([t indexPathForSelectedRow], PATH(2, 2), "a new section above");
  CHECK(t.numberOfSections == 3 && [t numberOfRowsInSection:2] == 3, "counts", "%ld", (long)t.numberOfSections);

  NSString *why = nil;
  @try {
    [t deleteRowsAtIndexPaths:@[ PATH(1, 0) ] withRowAnimation:UITableViewRowAnimationNone];
  } @catch (NSException *e) {
    SAME(e.name, NSInternalInconsistencyException, "a wrong count raises");
    why = e.reason;
  }
  CHECK([why hasPrefix:@"Invalid update: invalid number of rows in section 1."], "and says why", "%s", why.UTF8String);
  [t removeFromSuperview];

  reconfiguring(w);

  // An update right after reloadData, with the data already changed: no cell of the old rows is asked for.
  l = [[List alloc] init];
  l.sections = [@[ [@[ @"a", @"b", @"c" ] mutableCopy] ] mutableCopy];
  t = table(w, l, UITableViewStylePlain, 300, 400);
  [t layoutIfNeeded];
  [t reloadData];
  [l.sections[0] removeAllObjects];
  SAME(raised(^{
         [t deleteRowsAtIndexPaths:@[ PATH(0, 0), PATH(0, 1), PATH(0, 2) ]
                  withRowAnimation:UITableViewRowAnimationNone];
       }), nil, "an update right after reloadData");
  CHECK([t numberOfRowsInSection:0] == 0, "no rows left", "%ld", (long)[t numberOfRowsInSection:0]);
  [t removeFromSuperview];
}

static void choosing(UIWindow *w) {
  List *l = [List list:@[ many(5) ]];
  UITableView *t = table(w, l, UITableViewStylePlain, 320, 600);
  CHECK(t.indexPathForSelectedRow == nil && t.indexPathsForSelectedRows == nil, "nothing selected", "something is");
  [t selectRowAtIndexPath:PATH(0, 1) animated:NO scrollPosition:UITableViewScrollPositionNone];
  [t selectRowAtIndexPath:PATH(0, 2) animated:NO scrollPosition:UITableViewScrollPositionNone];
  SAME(paths(t.indexPathsForSelectedRows), @"0.2", "one at a time");
  CHECK(![t cellForRowAtIndexPath:PATH(0, 1)].selected && [t cellForRowAtIndexPath:PATH(0, 2)].selected,
        "the cells show it", "no");
  t.allowsMultipleSelection = YES;
  [t selectRowAtIndexPath:PATH(0, 0) animated:NO scrollPosition:UITableViewScrollPositionNone];
  CHECK(t.indexPathsForSelectedRows.count == 2, "several", "%s", paths(t.indexPathsForSelectedRows).UTF8String);
  [t deselectRowAtIndexPath:PATH(0, 2) animated:NO];
  SAME(paths(t.indexPathsForSelectedRows), @"0.0", "deselected");
  [t reloadData];
  CHECK(t.indexPathsForSelectedRows == nil, "reloadData clears the selection", "%s",
        paths(t.indexPathsForSelectedRows).UTF8String);
  [t registerClass:[UITableViewCell class] forCellReuseIdentifier:@"known"];
  CHECK([t dequeueReusableCellWithIdentifier:@"known"] != nil, "a registered class makes cells", "nil");
  CHECK([t dequeueReusableCellWithIdentifier:@"unknown"] == nil, "nothing registered, nothing to use again", "a cell");
  SAME(raised(^{ (void)[t dequeueReusableCellWithIdentifier:@"unknown" forIndexPath:PATH(0, 0)]; }),
       NSInternalInconsistencyException, "which raises with an index path");
  [t removeFromSuperview];
}

static void editing(UIWindow *w) {
  List *l = [List list:@[ many(6) ]];
  UITableView *t = table(w, l, UITableViewStylePlain, 300, 400);
  [t selectRowAtIndexPath:PATH(0, 1) animated:NO scrollPosition:UITableViewScrollPositionNone];
  t.allowsMultipleSelectionDuringEditing = YES;
  [t setEditing:YES animated:NO];
  CHECK(t.editing && !t.indexPathsForSelectedRows.count, "editing starts with nothing selected", "%lu",
        (unsigned long)t.indexPathsForSelectedRows.count);
  UITableViewCell *c = [t cellForRowAtIndexPath:PATH(0, 0)];
  [t layoutIfNeeded];
  CHECK(c.editing && c.contentView.frame.origin.x > 30, "rows make room for the circles", "%g",
        c.contentView.frame.origin.x);
  for (int i = 4; i > 1; i--)
    [t selectRowAtIndexPath:PATH(0, i) animated:NO scrollPosition:UITableViewScrollPositionNone];
  SAME(t.indexPathsForSelectedRows, (@[ PATH(0, 4), PATH(0, 3), PATH(0, 2) ]),
       "several, in the order they were selected");
  [t deselectRowAtIndexPath:PATH(0, 3) animated:NO];
  CHECK(t.indexPathsForSelectedRows.count == 2, "one less", "%lu", (unsigned long)t.indexPathsForSelectedRows.count);
  NSArray *chosen = t.indexPathsForSelectedRows;
  [l.sections[0] removeObjectAtIndex:4];
  [l.sections[0] removeObjectAtIndex:2];
  [t deleteRowsAtIndexPaths:chosen withRowAnimation:UITableViewRowAnimationNone];
  CHECK(!t.indexPathsForSelectedRows.count && [t numberOfRowsInSection:0] == 4, "deleted together", "%ld",
        (long)[t numberOfRowsInSection:0]);
  SAME(text(t, 0, 2), @"Row 3", "the rest stays");
  [t setEditing:NO animated:NO];
  [t layoutIfNeeded];
  NEAR([t cellForRowAtIndexPath:PATH(0, 0)].contentView.frame.origin.x, 0, 0, "and back");
  [t removeFromSuperview];
}

static void diffable(UIWindow *w) {
  UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, 320, 600) style:UITableViewStylePlain];
  t.rowHeight = 50;
  [w.rootViewController.view addSubview:t];
  [t registerClass:[UITableViewCell class] forCellReuseIdentifier:@"item"];
  __block int configured = 0;
  UITableViewDiffableDataSource<NSString *, NSString *> *source = [[UITableViewDiffableDataSource alloc]
      initWithTableView:t
           cellProvider:^UITableViewCell *(UITableView *table, NSIndexPath *p, NSString *item) {
             UITableViewCell *c = [table dequeueReusableCellWithIdentifier:@"item" forIndexPath:p];
             c.textLabel.text = item;
             configured++;
             return c;
           }];
  NSDiffableDataSourceSnapshot<NSString *, NSString *> *s = [[NSDiffableDataSourceSnapshot alloc] init];
  [s appendSectionsWithIdentifiers:@[ @"one", @"two" ]];
  [s appendItemsWithIdentifiers:@[ @"a", @"b", @"c" ] intoSectionWithIdentifier:@"one"];
  [s appendItemsWithIdentifiers:@[ @"x" ] intoSectionWithIdentifier:@"two"];
  [source applySnapshot:s animatingDifferences:NO];
  [t layoutIfNeeded];
  CHECK(configured == 4 && t.numberOfSections == 2, "the first snapshot", "%d cells", configured);
  SAME(text(t, 0, 2), @"c", "its rows");
  SAME([source indexPathForItemIdentifier:@"x"], PATH(1, 0), "where an item is");
  SAME([source itemIdentifierForIndexPath:PATH(0, 1)], @"b", "what is there");
  CHECK([source itemIdentifierForIndexPath:PATH(4, 1)] == nil, "nothing is there", "something");

  UITableViewCell *c = [t cellForRowAtIndexPath:PATH(0, 2)];
  s = source.snapshot;
  [s deleteItemsWithIdentifiers:@[ @"a" ]];
  [s appendItemsWithIdentifiers:@[ @"y" ] intoSectionWithIdentifier:@"two"];
  [s moveItemWithIdentifier:@"c" beforeItemWithIdentifier:@"b"];
  SAME([source itemIdentifierForIndexPath:PATH(0, 0)], @"a", "a snapshot is a copy");
  [source applySnapshot:s animatingDifferences:YES];
  CHECK(configured == 5, "only the new row gets a cell", "%d", configured - 4);
  CHECK([t cellForRowAtIndexPath:PATH(0, 0)] == c, "a moved row keeps its cell", "no");
  SAME(text(t, 0, 1), @"b", "the rows after a change");
  SAME(text(t, 1, 1), @"y", "the new row");

  s = source.snapshot;
  c = [t cellForRowAtIndexPath:PATH(0, 0)];
  [s reconfigureItemsWithIdentifiers:@[ @"c" ]];
  [source applySnapshot:s animatingDifferences:NO];
  CHECK(configured == 6 && [t cellForRowAtIndexPath:PATH(0, 0)] == c, "configured again in the same cell", "%d",
        configured);
  s = source.snapshot;
  [s deleteSectionsWithIdentifiers:@[ @"one" ]];
  [s appendSectionsWithIdentifiers:@[ @"three" ]];
  [s appendItemsWithIdentifiers:@[ @"z" ]];
  [source applySnapshot:s animatingDifferences:YES];
  CHECK(t.numberOfSections == 2, "sections come and go", "%ld", (long)t.numberOfSections);
  SAME(text(t, 0, 1), @"y", "the section that stays");
  SAME(text(t, 1, 0), @"z", "the new section");
  [t removeFromSuperview];
}

void tables(UIWindow *w) {
  rows(w);
  sizes(w);
  sections(w);
  separators(w);
  updates(w);
  choosing(w);
  editing(w);
  diffable(w);
}
