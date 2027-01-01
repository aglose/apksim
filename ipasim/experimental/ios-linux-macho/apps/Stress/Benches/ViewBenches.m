#import "Bench.h"

@interface TableBench : Bench <UITableViewDataSource, UITableViewDelegate>
@end

@interface CountedCell : UITableViewCell
@property (nonatomic) NSInteger reused;
@property (class, nonatomic) NSInteger created;
@end

@implementation CountedCell
static NSInteger sCreated;
+ (NSInteger)created { return sCreated; }
+ (void)setCreated:(NSInteger)created { sCreated = created; }
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
  if ((self = [super initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:identifier])) sCreated++;
  return self;
}
- (void)prepareForReuse {
  [super prepareForReuse];
  self.reused++;
}
@end

@implementation TableBench {
  UITableViewController *_page;
  UITableView *_table;
  NSInteger _step, _asked, _reuses;
  NSMutableArray<NSNumber *> *_times;
  void (^_completion)(void);
  CADisplayLink *_link;
}

+ (NSString *)title { return @"Table of 10000 rows"; }

- (void)startWithCompletion:(void (^)(void))completion {
  _completion = [completion copy];
  _times = [NSMutableArray array];
  CountedCell.created = 0;
  _page = [[UITableViewController alloc] initWithStyle:UITableViewStylePlain];
  _table = _page.tableView;
  _table.dataSource = self;
  _table.delegate = self;
  _table.rowHeight = 44;
  _table.estimatedRowHeight = 0;
  [_table registerClass:CountedCell.class forCellReuseIdentifier:@"row"];
  [self.host.navigationController pushViewController:_page animated:NO];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{ [self begin]; });
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 10000; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
  _asked++;
  CountedCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row" forIndexPath:path];
  if (cell.reused) _reuses++;
  cell.textLabel.text = [NSString stringWithFormat:@"Row %ld", (long)path.row];
  cell.detailTextLabel.text = path.row % 2 ? @"odd" : @"even";
  cell.tag = path.row;
  return cell;
}

- (void)begin {
  EXPECT_EQUAL(@(_table.contentSize.height), @440000);
  EXPECT(_table.visibleCells.count > 5);
  _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)];
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

// One jump of a few rows each frame, then far ones.
- (void)frame:(CADisplayLink *)link {
  CGFloat top = -_table.adjustedContentInset.top;
  CGFloat y = top + (_step < 80 ? _step * 131 : (_step * 7919 % 9900) * 44);
  [_times addObject:@(Milliseconds(^{
    [self->_table setContentOffset:CGPointMake(0, y) animated:NO];
    [self->_table layoutIfNeeded];
  }))];
  [self verify];
  if (++_step == 120) {
    [_link invalidate];
    [self ends];
  }
}

- (void)verify {
  NSArray<NSIndexPath *> *paths = _table.indexPathsForVisibleRows;
  CGFloat top = _table.contentOffset.y + _table.adjustedContentInset.top;
  EXPECT(paths.firstObject.row <= (NSInteger)(top / 44) && paths.lastObject.row >= (NSInteger)((_table.contentOffset.y + _table.bounds.size.height - 1) / 44),
         @"rows %ld to %ld at %.0f", (long)paths.firstObject.row, (long)paths.lastObject.row, top);
  NSMutableSet *cells = [NSMutableSet set];
  for (NSIndexPath *path in paths) {
    CountedCell *cell = [_table cellForRowAtIndexPath:path];
    NSString *text = [NSString stringWithFormat:@"Row %ld", (long)path.row];
    if (!cell || cell.tag != path.row || ![cell.textLabel.text isEqualToString:text] || cell.frame.origin.y != path.row * 44) {
      EXPECT(NO, @"row %ld shows %@ at %.0f", (long)path.row, cell.textLabel.text, cell.frame.origin.y);
    }
    if (cell) [cells addObject:cell];
  }
  EXPECT(cells.count == paths.count, @"a cell is shown twice");
}

- (void)ends {
  [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:9999 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:NO];
  [_table layoutIfNeeded];
  EXPECT_EQUAL(@(_table.indexPathsForVisibleRows.lastObject.row), @9999);
  EXPECT([_table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]] == nil);
  EXPECT(CountedCell.created < 60, @"%ld cells for %ld rows", (long)CountedCell.created, (long)_asked);
  EXPECT(_reuses > 400 && _asked > 700, @"%ld of %ld", (long)_reuses, (long)_asked);
  NSArray *sorted = [_times sortedArrayUsingSelector:@selector(compare:)];
  self.numbers = [NSString stringWithFormat:@"%ld rows shown by %ld cells, %.2f ms a frame, worst %.2f ms", (long)_asked, (long)CountedCell.created,
                                            [[_times valueForKeyPath:@"@avg.self"] doubleValue], [sorted.lastObject doubleValue]];
  [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:5000 inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:YES];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    EXPECT_EQUAL(@([self->_table indexPathForRowAtPoint:CGPointMake(10, self->_table.contentOffset.y + self->_table.adjustedContentInset.top + 1)].row), @5000);
    [self.host.navigationController popViewControllerAnimated:NO];
    self->_completion();
  });
}

@end

@interface LayoutBench : Bench
@end

@implementation LayoutBench

+ (NSString *)title { return @"Auto Layout"; }

- (void)run {
  // 250 rows of eight views each: an icon with a dot in it, two labels, a badge, a line and a background.
  UIView *root = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 800)];
  NSMutableArray<UIView *> *rows = [NSMutableArray array];
  __block NSUInteger views = 0;
  double creating = Milliseconds(^{
    UIView *above = nil;
    for (int i = 0; i < 250; i++) {
      UIView *row = [UIView new], *icon = [UIView new], *badge = [UIView new], *line = [UIView new], *inner = [UIView new];
      UILabel *title = [UILabel new], *detail = [UILabel new];
      title.text = [NSString stringWithFormat:@"Row %d", i];
      detail.text = i % 2 ? @"Odd" : @"Even, and with a longer text";
      detail.font = [UIFont systemFontOfSize:12];
      for (UIView *view in @[ icon, title, detail, badge, line, inner ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [row addSubview:view];
      }
      UIView *dot = [UIView new];
      dot.translatesAutoresizingMaskIntoConstraints = NO;
      [icon addSubview:dot];
      row.translatesAutoresizingMaskIntoConstraints = NO;
      [root addSubview:row];
      NSDictionary *names = NSDictionaryOfVariableBindings(icon, title, detail, badge, line, inner);
      NSMutableArray *constraints = [NSMutableArray array];
      for (NSString *format in @[ @"H:|-16-[icon(24)]-8-[title]-(>=8)-[badge(40)]-16-|", @"V:|-4-[title][detail]", @"H:[icon]-8-[detail]-(>=8)-[badge]",
                                  @"V:[line(1)]|", @"H:|-16-[line]|", @"V:|-10-[icon(24)]", @"V:|-12-[badge(20)]", @"H:|[inner]|", @"V:|[inner]|" ]) {
        [constraints addObjectsFromArray:[NSLayoutConstraint constraintsWithVisualFormat:format options:0 metrics:nil views:names]];
      }
      [constraints addObjectsFromArray:@[
        [dot.centerXAnchor constraintEqualToAnchor:icon.centerXAnchor], [dot.centerYAnchor constraintEqualToAnchor:icon.centerYAnchor],
        [dot.widthAnchor constraintEqualToAnchor:icon.widthAnchor multiplier:0.5], [dot.heightAnchor constraintEqualToAnchor:dot.widthAnchor],
        [row.leadingAnchor constraintEqualToAnchor:root.leadingAnchor], [row.widthAnchor constraintEqualToAnchor:root.widthAnchor],
        [row.heightAnchor constraintEqualToConstant:44], [row.topAnchor constraintEqualToAnchor:above ? above.bottomAnchor : root.topAnchor],
      ]];
      [NSLayoutConstraint activateConstraints:constraints];
      above = row;
      [rows addObject:row];
      views += 8;
    }
  });
  EXPECT_EQUAL(@(views), @2000);
  double first = Milliseconds(^{ [root layoutIfNeeded]; });
  [self verify:rows width:390];
  double again = Milliseconds(^{
    root.bounds = CGRectMake(0, 0, 844, 390);
    [root layoutIfNeeded];
  });
  [self verify:rows width:844];
  // One row grows, those below it move.
  for (NSLayoutConstraint *constraint in rows[10].constraints) {
    if (constraint.firstItem == rows[10] && constraint.firstAttribute == NSLayoutAttributeHeight) constraint.constant = 64;
  }
  double one = Milliseconds(^{ [root layoutIfNeeded]; });
  EXPECT_EQUAL(@(rows[10].frame.size.height), @64);
  EXPECT_EQUAL(@(rows[249].frame.origin.y), @(249 * 44 + 20));
  self.numbers = [NSString stringWithFormat:@"%lu views: made in %.0f ms, laid out in %.0f ms, again in %.0f ms, one change %.1f ms", (unsigned long)views, creating,
                                            first, again, one];
}

- (void)verify:(NSArray<UIView *> *)rows width:(CGFloat)width {
  for (NSUInteger i = 0; i < rows.count; i++) {
    UIView *row = rows[i], *icon = row.subviews[0], *title = row.subviews[1], *detail = row.subviews[2], *badge = row.subviews[3], *line = row.subviews[4];
    BOOL right = CGRectEqualToRect(row.frame, CGRectMake(0, i * 44, width, 44)) && CGRectEqualToRect(icon.frame, CGRectMake(16, 10, 24, 24)) &&
                 CGRectEqualToRect(icon.subviews[0].frame, CGRectMake(6, 6, 12, 12)) && CGRectEqualToRect(badge.frame, CGRectMake(width - 56, 12, 40, 20)) &&
                 CGRectEqualToRect(line.frame, CGRectMake(16, 43, width - 16, 1)) && title.frame.origin.x == 48 && title.frame.origin.y == 4 &&
                 fabs(detail.frame.origin.y - CGRectGetMaxY(title.frame)) < 0.4 && fabs(title.frame.size.width - title.intrinsicContentSize.width) < 1;
    if (!right) {
      EXPECT(NO, @"row %lu of width %.0f: %@ %@", (unsigned long)i, width, NSStringFromCGRect(row.frame), [row.subviews valueForKey:@"frame"]);
      return;
    }
  }
}

@end
