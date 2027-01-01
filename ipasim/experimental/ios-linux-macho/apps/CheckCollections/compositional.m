#import "Check.h"

#define WIDE(f) [NSCollectionLayoutDimension fractionalWidthDimension:f]
#define HIGH(f) [NSCollectionLayoutDimension fractionalHeightDimension:f]
#define EXACT(v) [NSCollectionLayoutDimension absoluteDimension:v]
#define ABOUT(v) [NSCollectionLayoutDimension estimatedDimension:v]
@interface OwnBadge : Header
@end
@implementation OwnBadge
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)a {
  a = [a copy];
  a.size = CGSizeMake(40, 16);
  return a;
}
@end

static NSCollectionLayoutSize *size(NSCollectionLayoutDimension *w, NSCollectionLayoutDimension *h) {
  return [NSCollectionLayoutSize sizeWithWidthDimension:w heightDimension:h];
}
static NSCollectionLayoutItem *item(NSCollectionLayoutDimension *w, NSCollectionLayoutDimension *h) {
  return [NSCollectionLayoutItem itemWithLayoutSize:size(w, h)];
}
static NSCollectionLayoutGroup *across(NSCollectionLayoutDimension *w, NSCollectionLayoutDimension *h, NSArray *items) {
  return [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:size(w, h) subitems:items];
}
static UICollectionView *show(NSCollectionLayoutSection *section, Source *s) {
  return grid([[UICollectionViewCompositionalLayout alloc] initWithSection:section], CGRectMake(0, 0, 320, 400), s);
}
static NSCollectionLayoutBoundarySupplementaryItem *edge(double height, NSString *kind, NSRectAlignment alignment) {
  return
      [NSCollectionLayoutBoundarySupplementaryItem boundarySupplementaryItemWithLayoutSize:size(WIDE(1), EXACT(height))
                                                                               elementKind:kind
                                                                                 alignment:alignment];
}
static CGRect extra(UICollectionView *v, NSString *kind, NSIndexPath *p) {
  return [v layoutAttributesForSupplementaryElementOfKind:kind atIndexPath:p].frame;
}
static UIScrollView *sideways(UICollectionView *v) {
  for (UIView *w in v.subviews)
    if ([w isKindOfClass:[UIScrollView class]]) return (UIScrollView *)w;
  return nil;
}

@interface Backdrop : UICollectionReusableView
@end
@implementation Backdrop
@end

void check_compositional(void) {
  NSString *const head = UICollectionElementKindSectionHeader, *const foot = UICollectionElementKindSectionFooter;
  // Three to a line: 300 inside the section's insets, 100 for each, 90 without the item's own insets.
  NSCollectionLayoutItem *i = item(WIDE(1.0 / 3), HIGH(1));
  i.contentInsets = NSDirectionalEdgeInsetsMake(5, 5, 5, 5);
  NSCollectionLayoutSection *s = [NSCollectionLayoutSection sectionWithGroup:across(WIDE(1), EXACT(100), @[ i ])];
  s.contentInsets = NSDirectionalEdgeInsetsMake(10, 10, 10, 10);
  s.interGroupSpacing = 8;
  s.boundarySupplementaryItems = @[ edge(30, head, NSRectAlignmentTop) ];
  UICollectionView *v = show(s, [Source counts:@[ @7 ]]);
  RECT(extra(v, head, P(0, 0)), 10, 0, 300, 30);
  RECT(at(v, 0, 0), 15, 45, 90, 90);
  RECT(at(v, 0, 1), 115, 45, 90, 90);
  RECT(at(v, 0, 2), 215, 45, 90, 90);
  RECT(at(v, 0, 3), 15, 153, 90, 90);
  RECT(at(v, 0, 6), 15, 261, 90, 90);
  REAL(v.contentSize.height, 366);  // 30 + 10 + 3 * 100 + 2 * 8 + 10
  INT(v.visibleCells.count, 7);
  SAME(((Header *)[v supplementaryViewForElementKind:head atIndexPath:P(0, 0)]).label.text, F(@"%@ 0", head));
  s = [s copy];
  s.supplementariesFollowContentInsets = NO;
  [v setCollectionViewLayout:[[UICollectionViewCompositionalLayout alloc] initWithSection:s] animated:NO];
  [v layoutIfNeeded];
  RECT(extra(v, head, P(0, 0)), 0, 0, 320, 30);
  done(v);

  // A large one beside two small ones in a group of 0.4 of the height: 224 wide, and 96 by 80 each.
  NSCollectionLayoutGroup *two = [NSCollectionLayoutGroup verticalGroupWithLayoutSize:size(WIDE(0.3), HIGH(1))
                                                                              subitem:item(WIDE(1), HIGH(0.3)) count:2];
  s = [NSCollectionLayoutSection sectionWithGroup:across(WIDE(1), HIGH(0.4), @[ item(WIDE(0.7), HIGH(1)), two ])];
  v = show(s, [Source counts:@[ @8 ]]);
  RECT(at(v, 0, 0), 0, 0, 224, 160);
  RECT(at(v, 0, 1), 224, 0, 96, 80);
  RECT(at(v, 0, 2), 224, 80, 96, 80);
  RECT(at(v, 0, 3), 0, 160, 224, 160);
  RECT(at(v, 0, 7), 224, 320, 96, 80);
  REAL(v.contentSize.height, 480);
  done(v);

  // A count shares the width, whatever the item says: (320 - 10) / 2. Repeating keeps the item's own.
  NSCollectionLayoutGroup *g = [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:size(WIDE(1), EXACT(50))
                                                                              subitem:item(EXACT(20), HIGH(1)) count:2];
  g.interItemSpacing = [NSCollectionLayoutSpacing fixedSpacing:10];
  v = show([NSCollectionLayoutSection sectionWithGroup:g], [Source counts:@[ @3 ]]);
  RECT(at(v, 0, 0), 0, 0, 155, 50);
  RECT(at(v, 0, 1), 165, 0, 155, 50);
  RECT(at(v, 0, 2), 0, 50, 155, 50);
  done(v);
  g = [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:size(WIDE(1), EXACT(50))
                                            repeatingSubitem:item(EXACT(20), HIGH(1)) count:2];
  v = show([NSCollectionLayoutSection sectionWithGroup:g], [Source counts:@[ @3 ]]);
  RECT(at(v, 0, 1), 20, 0, 20, 50);
  RECT(at(v, 0, 2), 0, 50, 20, 50);
  done(v);

  // Flexible space: three of 80 with at least 10 between them, 60 left for two gaps: 40 each.
  g = across(WIDE(1), EXACT(50), @[ item(EXACT(80), HIGH(1)) ]);
  g.interItemSpacing = [NSCollectionLayoutSpacing flexibleSpacing:10];
  v = show([NSCollectionLayoutSection sectionWithGroup:g], [Source counts:@[ @4 ]]);
  RECT(at(v, 0, 1), 120, 0, 80, 50);
  RECT(at(v, 0, 2), 240, 0, 80, 50);
  RECT(at(v, 0, 3), 0, 50, 80, 50);
  done(v);
  // Space on both sides of an item puts it in the middle.
  i = item(EXACT(200), EXACT(30));
  NSCollectionLayoutSpacing *any = [NSCollectionLayoutSpacing flexibleSpacing:0];
  i.edgeSpacing = [NSCollectionLayoutEdgeSpacing spacingForLeading:any top:[NSCollectionLayoutSpacing fixedSpacing:6]
                                                          trailing:any bottom:nil];
  v = show([NSCollectionLayoutSection sectionWithGroup:across(WIDE(1), EXACT(50), @[ i ])], [Source counts:@[ @2 ]]);
  RECT(at(v, 0, 0), 60, 6, 200, 30);
  RECT(at(v, 0, 1), 60, 56, 200, 30);
  done(v);

  // Heights the cells decide.
  Source *sized = [Source counts:@[ @40 ]];
  sized.cellIdentifier = @"sized";
  sized.dress = ^(SizedCell *c, NSIndexPath *p) { [c wantWidth:0 height:30 + 10 * (p.item % 4)]; };
  s = [NSCollectionLayoutSection sectionWithGroup:[NSCollectionLayoutGroup
                                                      verticalGroupWithLayoutSize:size(WIDE(1), ABOUT(44))
                                                                         subitems:@[ item(WIDE(1), ABOUT(44)) ]]];
  s.interGroupSpacing = 5;
  v = show(s, sized);
  RECT(at(v, 0, 0), 0, 0, 320, 30);
  RECT(at(v, 0, 1), 0, 35, 320, 40);
  RECT(at(v, 0, 2), 0, 80, 320, 50);
  RECT(at(v, 0, 3), 0, 135, 320, 60);
  RECT([v cellForItemAtIndexPath:P(0, 4)].frame, 0, 200, 320, 30);
  // To the last one: the way there is an estimate until the cells near it have been measured.
  [v scrollToItemAtIndexPath:P(0, 39) atScrollPosition:UICollectionViewScrollPositionBottom animated:NO];
  [v layoutIfNeeded];
  REAL(v.contentOffset.y, v.contentSize.height - 400);
  CHECK([v cellForItemAtIndexPath:P(0, 39)] != nil);
  RECT([v cellForItemAtIndexPath:P(0, 39)].bounds, 0, 0, 320, 60);
  // Upwards: rows that turn out larger than estimated push nothing down.
  for (int k = 0; k < 6; k++) {
    NSIndexPath *top = [v.indexPathsForVisibleItems sortedArrayUsingSelector:@selector(compare:)][2];
    double y = [v cellForItemAtIndexPath:top].frame.origin.y - v.contentOffset.y;
    v.contentOffset = CGPointMake(0, v.contentOffset.y - 60);
    [v layoutIfNeeded];
    REAL([v cellForItemAtIndexPath:top].frame.origin.y - v.contentOffset.y, y + 60);
  }
  done(v);
  // Two to a line: the line is as high as the higher one, and with uniform dimensions both are.
  for (int uniform = 0; uniform < 2; uniform++) {
    NSCollectionLayoutDimension *h =
        uniform ? [NSCollectionLayoutDimension uniformAcrossSiblingsWithEstimate:44] : ABOUT(44);
    g = [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:size(WIDE(1), ABOUT(44))
                                                       subitem:item(WIDE(0.5), h)
                                                         count:2];
    v = show([NSCollectionLayoutSection sectionWithGroup:g], sized);
    RECT(at(v, 0, 0), 0, 0, 160, uniform ? 40 : 30);
    RECT(at(v, 0, 1), 160, 0, 160, 40);
    RECT(at(v, 0, 2), 0, 40, 160, uniform ? 60 : 50);
    RECT(at(v, 0, 5), 160, 100, 160, 40);
    done(v);
  }
  // A list's text in an estimate that is too narrow for it stays on one line.
  Source *words = [Source counts:@[ @2 ]];
  words.dress = ^(UICollectionViewCell *c, NSIndexPath *p) {
    UIListContentConfiguration *text = [UIListContentConfiguration cellConfiguration];
    text.text = p.item ? @"i" : @"New & Updated";
    c.contentConfiguration = text;
  };
  v = show([NSCollectionLayoutSection sectionWithGroup:across(WIDE(1), ABOUT(40), @[ item(ABOUT(75), ABOUT(40)) ])], words);
  UICollectionViewCell *wordy = [v cellForItemAtIndexPath:P(0, 0)];
  CHECK(wordy.frame.size.width > 120 && wordy.frame.size.height < 60);
  REAL([v cellForItemAtIndexPath:P(0, 1)].frame.size.width, 75);
  done(v);
  // Tags: widths of 60, 110 and 160 in lines, 10 apart: 60 and 110 make 180, and 160 does not fit; then 160 and 60,
  // 230; then 110 and 160, 280.
  Source *tags = [Source counts:@[ @6 ]];
  tags.cellIdentifier = @"sized";
  tags.dress = ^(SizedCell *c, NSIndexPath *p) { [c wantWidth:60 + 50 * (p.item % 3) height:24]; };
  g = across(WIDE(1), EXACT(24), @[ item(ABOUT(90), EXACT(24)) ]);
  g.interItemSpacing = [NSCollectionLayoutSpacing fixedSpacing:10];
  s = [NSCollectionLayoutSection sectionWithGroup:g];
  s.interGroupSpacing = 6;
  v = show(s, tags);
  RECT(at(v, 0, 0), 0, 0, 60, 24);
  RECT(at(v, 0, 1), 70, 0, 110, 24);
  RECT(at(v, 0, 2), 0, 30, 160, 24);
  RECT(at(v, 0, 3), 170, 30, 60, 24);
  RECT(at(v, 0, 4), 0, 60, 110, 24);
  RECT(at(v, 0, 5), 120, 60, 160, 24);
  REAL(v.contentSize.height, 84);
  done(v);

  // A section that scrolls by itself, and one below it.
  __block int handled = 0;
  __block double offset = -1;
  __block NSString *seen = nil;
  UICollectionViewCompositionalLayout *l = [[UICollectionViewCompositionalLayout alloc]
      initWithSectionProvider:^NSCollectionLayoutSection *(NSInteger n, id<NSCollectionLayoutEnvironment> e) {
        CHECK(CGSizeEqualToSize(e.container.contentSize, CGSizeMake(320, 400)));
        NSCollectionLayoutSection *s = [NSCollectionLayoutSection
            sectionWithGroup:n ? across(WIDE(1), EXACT(50), @[ item(WIDE(1), HIGH(1)) ])
                               : across(EXACT(100), EXACT(80), @[ item(WIDE(1), HIGH(1)) ])];
        if (n) return s;
        s.interGroupSpacing = 10;
        s.contentInsets = NSDirectionalEdgeInsetsMake(5, 20, 15, 20);
        s.orthogonalScrollingBehavior = UICollectionLayoutSectionOrthogonalScrollingBehaviorGroupPaging;
        s.visibleItemsInvalidationHandler = ^(NSArray<id<NSCollectionLayoutVisibleItem>> *items, CGPoint p,
                                              id<NSCollectionLayoutEnvironment> e) {
          handled++;
          offset = p.x;
          NSMutableArray *all = [NSMutableArray array];
          for (id<NSCollectionLayoutVisibleItem> i in items) {
            [all addObject:F(@"%ld:%g", (long)i.indexPath.item, i.frame.origin.x)];
            i.alpha = i.indexPath.item == 1 ? 0.5 : 1;
          }
          seen = [all componentsJoinedByString:@" "];
        };
        return s;
      }];
  v = grid(l, CGRectMake(0, 0, 320, 400), [Source counts:@[ @10, @3 ]]);
  RECT(at(v, 0, 0), 20, 5, 100, 80);
  RECT(at(v, 0, 1), 130, 5, 100, 80);
  RECT(at(v, 1, 0), 0, 100, 320, 50);
  REAL(v.contentSize.height, 250);
  UIScrollView *inner = sideways(v);
  CHECK(inner != nil);
  RECT(inner.frame, 0, 5, 320, 80);
  REAL(inner.contentSize.width, 1130);  // 20 + 1000 + 90 + 20
  CHECK([v cellForItemAtIndexPath:P(0, 0)].superview == inner);
  SAME(paths(v.indexPathsForVisibleItems), @"0.0 0.1 0.2 1.0 1.1 1.2");
  SAME(seen, @"0:20 1:130 2:240");
  REAL([v cellForItemAtIndexPath:P(0, 1)].alpha, 0.5);
  handled = 0;
  inner.contentOffset = CGPointMake(110, 0);
  [v layoutIfNeeded];
  CHECK(handled > 0);
  REAL(offset, 110);
  RECT(at(v, 0, 1), 20, 5, 100, 80);
  RECT([v cellForItemAtIndexPath:P(0, 1)].frame, 130, 0, 100, 80);  // in the scroll view
  SAME(paths(v.indexPathsForVisibleItems), @"0.0 0.1 0.2 0.3 1.0 1.1 1.2");
  SAME(path([v indexPathForItemAtPoint:CGPointMake(30, 40)]), @"0.1");
  [v scrollToItemAtIndexPath:P(0, 5) atScrollPosition:UICollectionViewScrollPositionLeft animated:NO];
  REAL(inner.contentOffset.x, 570);
  [v scrollToItemAtIndexPath:P(0, 9) atScrollPosition:UICollectionViewScrollPositionLeft animated:NO];
  REAL(inner.contentOffset.x, 810);  // no further than its end
  done(v);

  // Headers that stay, footers, a header of the whole, space between sections and a background.
  s = [NSCollectionLayoutSection sectionWithGroup:across(WIDE(1), EXACT(50), @[ item(WIDE(1), HIGH(1)) ])];
  s.contentInsets = NSDirectionalEdgeInsetsMake(5, 0, 5, 0);
  NSCollectionLayoutBoundarySupplementaryItem *pinned = edge(30, head, NSRectAlignmentTop);
  pinned.pinToVisibleBounds = YES;
  s.boundarySupplementaryItems = @[ pinned, edge(20, foot, NSRectAlignmentBottom) ];
  NSCollectionLayoutDecorationItem *back =
      [NSCollectionLayoutDecorationItem backgroundDecorationItemWithElementKind:@"back"];
  back.contentInsets = NSDirectionalEdgeInsetsMake(30, 0, 0, 0);
  s.decorationItems = @[ back ];
  UICollectionViewCompositionalLayoutConfiguration *c = [[UICollectionViewCompositionalLayoutConfiguration alloc] init];
  c.interSectionSpacing = 12;
  c.boundarySupplementaryItems = @[ edge(40, @"top", NSRectAlignmentTop) ];
  l = [[UICollectionViewCompositionalLayout alloc] initWithSection:s configuration:c];
  [l registerClass:[Backdrop class] forDecorationViewOfKind:@"back"];
  Source *source = [Source counts:@[ @4, @4 ]];
  v = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 0, 320, 300) collectionViewLayout:l];
  [v registerClass:[Header class] forSupplementaryViewOfKind:@"top" withReuseIdentifier:@"header"];
  [v registerClass:[Header class] forSupplementaryViewOfKind:head withReuseIdentifier:@"header"];
  [v registerClass:[Header class] forSupplementaryViewOfKind:foot withReuseIdentifier:@"header"];
  [v registerClass:[Cell class] forCellWithReuseIdentifier:@"cell"];
  v.dataSource = source;
  [v layoutIfNeeded];
  RECT([v supplementaryViewForElementKind:@"top" atIndexPath:P(0, 0)].frame, 0, 0, 320, 40);
  RECT(extra(v, head, P(0, 0)), 0, 40, 320, 30);
  RECT(at(v, 0, 0), 0, 75, 320, 50);
  RECT(extra(v, foot, P(0, 0)), 0, 280, 320, 20);
  RECT(extra(v, head, P(1, 0)), 0, 312, 320, 30);
  RECT(at(v, 1, 0), 0, 347, 320, 50);
  REAL(v.contentSize.height, 572);
  RECT([l layoutAttributesForDecorationViewOfKind:@"back" atIndexPath:P(0, 0)].frame, 0, 70, 320, 230);
  CHECK([v.subviews.firstObject isKindOfClass:[Backdrop class]]);
  v.contentOffset = CGPointMake(0, 100);
  [v layoutIfNeeded];
  RECT([v supplementaryViewForElementKind:head atIndexPath:P(0, 0)].frame, 0, 100, 320, 30);
  v.contentOffset = CGPointMake(0, 272);
  [v layoutIfNeeded];
  RECT([v supplementaryViewForElementKind:head atIndexPath:P(0, 0)].frame, 0, 270, 320, 30);

  // A badge at a corner: half its size out of it.
  NSCollectionLayoutAnchor *corner =
      [NSCollectionLayoutAnchor layoutAnchorWithEdges:NSDirectionalRectEdgeTop | NSDirectionalRectEdgeTrailing
                                     fractionalOffset:CGPointMake(0.5, -0.5)];
  NSCollectionLayoutSupplementaryItem *badge =
      [NSCollectionLayoutSupplementaryItem supplementaryItemWithLayoutSize:size(EXACT(20), EXACT(20)) elementKind:head
                                                           containerAnchor:corner];
  i = [NSCollectionLayoutItem itemWithLayoutSize:size(EXACT(100), EXACT(100)) supplementaryItems:@[ badge ]];
  v = show([NSCollectionLayoutSection sectionWithGroup:across(WIDE(1), EXACT(100), @[ i ])], [Source counts:@[ @5 ]]);
  RECT(extra(v, head, P(0, 0)), 90, -10, 20, 20);
  RECT(extra(v, head, P(0, 4)), 190, 90, 20, 20);
  INT([v visibleSupplementaryViewsOfKind:head].count, 5);
  done(v);

  // One that says how big it is keeps its middle on the corner.
  badge = [NSCollectionLayoutSupplementaryItem supplementaryItemWithLayoutSize:size(ABOUT(20), ABOUT(20))
                                                                   elementKind:head
                                                               containerAnchor:corner];
  i = [NSCollectionLayoutItem itemWithLayoutSize:size(EXACT(100), EXACT(100)) supplementaryItems:@[ badge ]];
  s = [NSCollectionLayoutSection sectionWithGroup:across(WIDE(1), EXACT(100), @[ i ])];
  v = show(s, nil);
  [v registerClass:[OwnBadge class] forSupplementaryViewOfKind:head withReuseIdentifier:@"header"];
  Source *five = [Source counts:@[ @5 ]];
  v.dataSource = five;
  [v layoutIfNeeded];
  RECT([v supplementaryViewForElementKind:head atIndexPath:P(0, 0)].frame, 80, -8, 40, 16);
  RECT([v supplementaryViewForElementKind:head atIndexPath:P(0, 4)].frame, 180, 92, 40, 16);
  done(v);

  // Frames of the app's own.
  g = [NSCollectionLayoutGroup
      customGroupWithLayoutSize:size(WIDE(1), EXACT(100))
                   itemProvider:^NSArray<NSCollectionLayoutGroupCustomItem *> *(id<NSCollectionLayoutEnvironment> e) {
                     double w = e.container.contentSize.width;
                     return @[
                       [NSCollectionLayoutGroupCustomItem customItemWithFrame:CGRectMake(0, 0, w / 2, 60)],
                       [NSCollectionLayoutGroupCustomItem customItemWithFrame:CGRectMake(w / 4, 40, w / 2, 60) zIndex:3]
                     ];
                   }];
  v = show([NSCollectionLayoutSection sectionWithGroup:g], [Source counts:@[ @3 ]]);
  RECT(at(v, 0, 1), 80, 40, 160, 60);
  INT([v layoutAttributesForItemAtIndexPath:P(0, 1)].zIndex, 3);
  RECT(at(v, 0, 2), 0, 100, 160, 60);
  done(v);

  // Sideways as a whole: groups follow each other to the right.
  c = [[UICollectionViewCompositionalLayoutConfiguration alloc] init];
  c.scrollDirection = UICollectionViewScrollDirectionHorizontal;
  c.contentInsetsReference = UIContentInsetsReferenceNone;  // the view lies under the status bar
  s = [NSCollectionLayoutSection
      sectionWithGroup:[NSCollectionLayoutGroup verticalGroupWithLayoutSize:size(EXACT(120), HIGH(1))
                                                                    subitem:item(WIDE(1), HIGH(1))
                                                                      count:4]];
  s.interGroupSpacing = 10;
  v = grid([[UICollectionViewCompositionalLayout alloc] initWithSection:s configuration:c], CGRectMake(0, 0, 320, 400),
           [Source counts:@[ @9 ]]);
  RECT(at(v, 0, 3), 0, 300, 120, 100);
  RECT(at(v, 0, 4), 130, 0, 120, 100);
  CHECK(CGSizeEqualToSize(v.contentSize, CGSizeMake(380, 400)));
  done(v);

  // From right to left everything is mirrored, and a section begins at its right end.
  g = across(EXACT(100), EXACT(80), @[ item(WIDE(1), HIGH(1)) ]);
  s = [NSCollectionLayoutSection sectionWithGroup:g];
  s.contentInsets = NSDirectionalEdgeInsetsMake(0, 20, 0, 0);
  s.orthogonalScrollingBehavior = UICollectionLayoutSectionOrthogonalScrollingBehaviorContinuous;
  v = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 0, 320, 400)
                         collectionViewLayout:[[UICollectionViewCompositionalLayout alloc] initWithSection:s]];
  v.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
  [v registerClass:[Cell class] forCellWithReuseIdentifier:@"cell"];
  source = [Source counts:@[ @10 ]];
  v.dataSource = source;
  [v layoutIfNeeded];
  RECT(at(v, 0, 0), 200, 0, 100, 80);
  RECT(at(v, 0, 1), 100, 0, 100, 80);
  inner = sideways(v);
  REAL(inner.contentOffset.x, 700);  // 1020 - 320
  RECT([v cellForItemAtIndexPath:P(0, 0)].frame, 900, 0, 100, 80);
  inner.contentOffset = CGPointMake(600, 0);
  RECT(at(v, 0, 0), 300, 0, 100, 80);
  done(v);

  // Centred pages: 256 wide in 320, so the first begins at 32 and the last ends 32 before the end.
  g = across(WIDE(0.8), EXACT(80), @[ item(WIDE(1), HIGH(1)) ]);
  s = [NSCollectionLayoutSection sectionWithGroup:g];
  s.orthogonalScrollingBehavior = UICollectionLayoutSectionOrthogonalScrollingBehaviorGroupPagingCentered;
  v = grid([[UICollectionViewCompositionalLayout alloc] initWithSection:s], CGRectMake(0, 0, 320, 400),
           [Source counts:@[ @4 ]]);
  RECT(at(v, 0, 0), 32, 0, 256, 80);
  RECT(at(v, 0, 1), 288, 0, 256, 80);
  REAL(sideways(v).contentSize.width, 32 + 4 * 256 + 32);
  done(v);
}
