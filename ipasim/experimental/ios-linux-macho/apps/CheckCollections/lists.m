#import "Check.h"
#import <objc/runtime.h>

typedef UICollectionViewDiffableDataSource<NSString *, NSString *> Data;
typedef NSDiffableDataSourceSectionSnapshot<NSString *> Outline;

@interface Refuses : NSObject <UICollectionViewDelegate>
@end
@implementation Refuses
- (BOOL)collectionView:(UICollectionView *)v canEditItemAtIndexPath:(NSIndexPath *)p { return p.item != 2; }
@end

static UICollectionView *list(UICollectionLayoutListConfiguration *c, NSArray *counts,
                              void (^dress)(UICollectionViewListCell *cell, NSIndexPath *p)) {
  Source *s = [Source counts:counts];
  s.cellIdentifier = @"list";
  UICollectionView *v =
      grid([UICollectionViewCompositionalLayout layoutWithListConfiguration:c], CGRectMake(0, 0, 320, 500), nil);
  [v registerClass:[UICollectionViewListCell class] forCellWithReuseIdentifier:@"list"];
  for (NSString *kind in @[ UICollectionElementKindSectionHeader, UICollectionElementKindSectionFooter ])
    [v registerClass:[Header class] forSupplementaryViewOfKind:kind withReuseIdentifier:@"header"];
  __weak Source *weak = s;
  s.dress = ^(UICollectionViewCell *cell, NSIndexPath *p) {
    UICollectionViewListCell *l = (UICollectionViewListCell *)cell;
    UIListContentConfiguration *text = [l defaultContentConfiguration];
    text.text = weak.sections[p.section][p.item];
    l.contentConfiguration = text;
    if (dress) dress(l, p);
  };
  v.dataSource = s;
  objc_setAssociatedObject(v, "list", s, OBJC_ASSOCIATION_RETAIN);
  [v layoutIfNeeded];
  return v;
}
static UICollectionLayoutListConfiguration *style(UICollectionLayoutListAppearance a) {
  return [[UICollectionLayoutListConfiguration alloc] initWithAppearance:a];
}
static UICollectionViewListCell *cell(UICollectionView *v, NSInteger s, NSInteger i) {
  UICollectionViewListCell *c = (UICollectionViewListCell *)[v cellForItemAtIndexPath:P(s, i)];
  [c layoutIfNeeded];
  return c;
}
// The lines a cell draws, as "from-to" along it, from the top.
static NSString *lines(UICollectionView *v, NSInteger s, NSInteger i) {
  NSMutableArray *all = [NSMutableArray array];
  UICollectionViewListCell *c = cell(v, s, i);
  for (UIView *l in c.subviews)
    if (l.frame.size.height < 1 && l.frame.size.width > 0 && !l.hidden)
      [all addObject:F(@"%@%g-%g", l.frame.origin.y < 1 ? @"top " : @"", l.frame.origin.x, CGRectGetMaxX(l.frame))];
  return [[all sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "];
}
static UIView *view_of(UIView *in, Class kind) {
  for (UIView *v in in.subviews)
    if ([v isMemberOfClass:kind]) return v;
  return nil;
}

static void looks(void) {
  // Cards: 16 from the sides, 35 above each section; rows are at least 44 high.
  UICollectionView *v = list(style(UICollectionLayoutListAppearanceInsetGrouped), @[ @3, @1 ], nil);
  RECT(at(v, 0, 0), 16, 35, 288, 44);
  RECT(at(v, 0, 2), 16, 123, 288, 44);
  RECT(at(v, 1, 0), 16, 202, 288, 44);
  REAL(v.contentSize.height, 246);
  SAME(v.backgroundColor, UIColor.systemGroupedBackgroundColor);
  UICollectionViewListCell *c = cell(v, 0, 0);
  REAL(c.layer.cornerRadius, 10);
  INT(c.layer.maskedCorners, kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
  REAL(cell(v, 0, 1).layer.cornerRadius, 0);
  INT(cell(v, 1, 0).layer.maskedCorners, 15);
  // Between rows only, from the text (16 in) to the edge.
  SAME(lines(v, 0, 0), @"16-288");
  SAME(lines(v, 0, 2), @"");
  RECT(c.contentView.frame, 0, 0, 288, 44);
  done(v);

  v = list(style(UICollectionLayoutListAppearanceGrouped), @[ @2 ], nil);
  RECT(at(v, 0, 1), 0, 79, 320, 44);
  SAME(lines(v, 0, 0), @"16-320, top 0-320");
  SAME(lines(v, 0, 1), @"0-320");
  done(v);

  v = list(style(UICollectionLayoutListAppearancePlain), @[ @2 ], nil);
  RECT(at(v, 0, 0), 0, 0, 320, 44);
  SAME(lines(v, 0, 1), @"16-320");
  done(v);

  UICollectionLayoutListConfiguration *own = style(UICollectionLayoutListAppearancePlain);
  own.backgroundColor = UIColor.redColor;
  own.itemSeparatorHandler = ^(NSIndexPath *p, UIListSeparatorConfiguration *c) {
    if (p.item == 0) c.bottomSeparatorVisibility = UIListSeparatorVisibilityHidden;
    if (p.item == 1) c.bottomSeparatorInsets = NSDirectionalEdgeInsetsMake(0, 40, 0, 10);
    if (p.item == 2) c.topSeparatorVisibility = UIListSeparatorVisibilityVisible;
    return c;
  };
  v = list(own, @[ @3 ], nil);
  SAME(v.backgroundColor, UIColor.redColor);
  SAME(lines(v, 0, 0), @"");
  SAME(lines(v, 0, 1), @"40-310");
  SAME(lines(v, 0, 2), @"16-320, top 16-320");
  done(v);

  v = list(style(UICollectionLayoutListAppearanceSidebar), @[ @2 ], nil);
  RECT(at(v, 0, 1), 16, 44, 288, 44);
  SAME(lines(v, 0, 0), @"");
  done(v);
}

static void headers(void) {
  UICollectionLayoutListConfiguration *c = style(UICollectionLayoutListAppearancePlain);
  c.headerMode = UICollectionLayoutListHeaderModeSupplementary;
  c.footerMode = UICollectionLayoutListFooterModeSupplementary;
  UICollectionView *v = list(c, @[ @20, @3 ], nil);
  // Header has no size of its own, so the estimate of 44 stays; 22 above it.
  NSString *head = UICollectionElementKindSectionHeader, *foot = UICollectionElementKindSectionFooter;
  RECT([v layoutAttributesForSupplementaryElementOfKind:head atIndexPath:P(0, 0)].frame, 0, 22, 320, 44);
  RECT(at(v, 0, 0), 0, 66, 320, 44);
  v.contentOffset = CGPointMake(0, 100);
  [v layoutIfNeeded];
  RECT([v layoutAttributesForSupplementaryElementOfKind:head atIndexPath:P(0, 0)].frame, 0, 100, 320, 44);
  RECT([v layoutAttributesForSupplementaryElementOfKind:foot atIndexPath:P(0, 0)].frame, 0, 556, 320, 44);
  done(v);

  c = style(UICollectionLayoutListAppearanceInsetGrouped);
  c.headerMode = UICollectionLayoutListHeaderModeFirstItemInSection;
  v = list(c, @[ @3 ], nil);
  UICollectionViewListCell *first = cell(v, 0, 0);
  SAME([first defaultContentConfiguration].textProperties.color, UIColor.secondaryLabelColor);
  REAL(first.layer.cornerRadius, 0);
  REAL(cell(v, 0, 1).layer.cornerRadius, 10);
  SAME(lines(v, 0, 0), @"");
  done(v);
}

static void accessories(void) {
  UICollectionView *v =
      list(style(UICollectionLayoutListAppearancePlain), @[ @3 ], ^(UICollectionViewListCell *c, NSIndexPath *p) {
        UICellAccessoryLabel *label = [[UICellAccessoryLabel alloc] initWithText:@"12"];
        UICellAccessoryCustomView *own =
            [[UICellAccessoryCustomView alloc] initWithCustomView:[[UISwitch alloc] init]
                                                        placement:UICellAccessoryPlacementTrailing];
        own.position = UICellAccessoryPositionBeforeAccessoryOfClass([UICellAccessoryDisclosureIndicator class]);
        NSArray *kinds[] = {
          @[ [[UICellAccessoryDisclosureIndicator alloc] init] ],
          @[ label, [[UICellAccessoryDisclosureIndicator alloc] init], own ],
          @[
            [[UICellAccessoryDelete alloc] init], [[UICellAccessoryMultiselect alloc] init],
            [[UICellAccessoryReorder alloc] init], [[UICellAccessoryCheckmark alloc] init]
          ],
        };
        c.accessories = kinds[p.item];
      });
  // An arrow 12 wide, 16 from the edge; the text has the rest, with 8 before the arrow.
  UICollectionViewListCell *c = cell(v, 0, 0);
  RECT(view_of(c, [UIImageView class]).frame, 292, 11, 12, 22);
  RECT(c.contentView.frame, 0, 0, 292, 44);
  // The order is that of the array, except for a view with a position: 51 of switch before the arrow, 10 between.
  c = cell(v, 0, 1);
  RECT(view_of(c, [UIImageView class]).frame, 292, 11, 12, 22);
  REAL(CGRectGetMaxX(view_of(c, [UISwitch class]).frame), 282);
  REAL(CGRectGetMaxX(view_of(c, [UILabel class]).frame), 282 - view_of(c, [UISwitch class]).frame.size.width - 10);
  // Those for editing are away until then: a check mark 18 wide is left.
  c = cell(v, 0, 2);
  RECT(c.contentView.frame, 0, 0, 286, 44);
  v.editing = YES;
  [v layoutIfNeeded];
  c = cell(v, 0, 2);
  // 16, 22, 16, 22 | content | 28 for moving, 10, 18, 16
  RECT(c.contentView.frame, 76, 0, 172, 44);
  SAME(lines(v, 0, 2), @"92-320");
  CHECK(c.configurationState.editing);
  Refuses *no = [[Refuses alloc] init];
  v.editing = NO;
  v.delegate = no;
  v.editing = YES;
  [v layoutIfNeeded];
  CHECK(cell(v, 0, 1).configurationState.editing && !cell(v, 0, 2).configurationState.editing);
  RECT(cell(v, 0, 2).contentView.frame, 0, 0, 286, 44);
  v.delegate = nil;
  v.editing = NO;
  [v layoutIfNeeded];
  RECT(cell(v, 0, 2).contentView.frame, 0, 0, 286, 44);
  // Indented by two levels of 10.
  c = cell(v, 0, 0);
  c.indentationLevel = 2;
  [c layoutIfNeeded];
  SAME(lines(v, 0, 0), @"36-320");
  done(v);
}

static void outline(void) {
  UICollectionView *v = list(style(UICollectionLayoutListAppearanceSidebar), @[], nil);
  __block int asked = 0;
  UICollectionViewCellRegistration *cells = [UICollectionViewCellRegistration
      registrationWithCellClass:[UICollectionViewListCell class]
           configurationHandler:^(UICollectionViewListCell *cell, NSIndexPath *p, NSString *item) {
             UIListContentConfiguration *c = [cell defaultContentConfiguration];
             c.text = item;
             cell.contentConfiguration = c;
             cell.accessories = @[ [[UICellAccessoryOutlineDisclosure alloc] init] ];
           }];
  Data *d = [[Data alloc] initWithCollectionView:v
                                    cellProvider:^(UICollectionView *view, NSIndexPath *p, NSString *item) {
                                      return [view dequeueConfiguredReusableCellWithRegistration:cells
                                                                                    forIndexPath:p
                                                                                            item:item];
                                    }];
  d.sectionSnapshotHandlers.shouldExpandItemHandler = ^(NSString *item) {
    asked++;
    return YES;
  };
  Outline *o = [[Outline alloc] init];
  [o appendItems:@[ @"fruit", @"nuts" ]];
  [o appendItems:@[ @"apple" ] intoParentItem:@"fruit"];
  [d applySnapshot:o toSection:@"food" animatingDifferences:NO];
  [v layoutIfNeeded];
  UICollectionViewListCell *fruit = cell(v, 0, 0);
  CHECK(!fruit.configurationState.expanded);
  [o expandItems:@[ @"fruit" ]];
  [d applySnapshot:o toSection:@"food" animatingDifferences:NO];
  [v layoutIfNeeded];
  INT([v numberOfItemsInSection:0], 3);
  CHECK(cell(v, 0, 0) == fruit);
  CHECK(fruit.configurationState.expanded);
  INT(cell(v, 0, 1).indentationLevel, 1);
  INT(cell(v, 0, 2).indentationLevel, 0);
  INT(asked, 0);  // only fingers ask
  done(v);
}

void check_lists(void) {
  looks();
  headers();
  accessories();
  outline();
}
