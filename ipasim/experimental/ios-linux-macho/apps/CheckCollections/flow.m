#import "Check.h"

static UICollectionViewFlowLayout *flow(double w, double h, double line, double between) {
  UICollectionViewFlowLayout *f = [[UICollectionViewFlowLayout alloc] init];
  f.itemSize = CGSizeMake(w, h);
  f.minimumLineSpacing = line;
  f.minimumInteritemSpacing = between;
  return f;
}
static CGRect header(UICollectionView *v, NSInteger section, NSString *kind) {
  return [v layoutAttributesForSupplementaryElementOfKind:kind atIndexPath:P(section, 0)].frame;
}

// Knows its sizes only once the class above has prepared itself, and goes on with what that computed.
@interface Halves : UICollectionViewFlowLayout
@property(nonatomic) CGRect second;
@end
@implementation Halves
- (void)prepareLayout {
  [super prepareLayout];
  self.itemSize = CGSizeMake(self.collectionView.bounds.size.width / 2, 40);
  _second = [super layoutAttributesForItemAtIndexPath:P(0, 1)].frame;
  self.sectionInset = UIEdgeInsetsMake(30, 0, 0, 0);
}
@end

void check_flow(void) {
  UICollectionViewFlowLayout *f = [[UICollectionViewFlowLayout alloc] init];
  CHECK(CGSizeEqualToSize(f.itemSize, CGSizeMake(50, 50)));
  REAL(f.minimumLineSpacing, 10);
  REAL(f.minimumInteritemSpacing, 10);
  INT(f.scrollDirection, UICollectionViewScrollDirectionVertical);
  CHECK(CGSizeEqualToSize(f.estimatedItemSize, CGSizeZero));

  // Five of 50 with 10 between them fit in 320; the other 70 points go into the four gaps: 17.5 each.
  Source *s = [Source counts:@[ @17 ]];
  UICollectionView *v = grid(f, CGRectMake(0, 0, 320, 400), s);
  RECT(at(v, 0, 0), 0, 0, 50, 50);
  RECT(at(v, 0, 1), 67.5, 0, 50, 50);
  RECT(at(v, 0, 4), 270, 0, 50, 50);
  RECT(at(v, 0, 5), 0, 60, 50, 50);
  RECT(at(v, 0, 16), 67.5, 180, 50, 50);  // the last line keeps the gaps of a full one
  CHECK(CGSizeEqualToSize(v.contentSize, CGSizeMake(320, 230)));
  INT(v.visibleCells.count, 17);
  RECT([v cellForItemAtIndexPath:P(0, 6)].frame, 67.5, 60, 50, 50);
  // Another width: (200 + 10) / 60 = 3 in a line, (200 - 150) / 2 = 25 between them.
  v.frame = CGRectMake(0, 0, 200, 400);
  [v layoutIfNeeded];
  RECT(at(v, 0, 1), 75, 0, 50, 50);
  RECT(at(v, 0, 3), 0, 60, 50, 50);
  done(v);

  // One to a line stands in the middle; a single small one at the start.
  v = grid(flow(200, 40, 5, 10), CGRectMake(0, 0, 320, 400), [Source counts:@[ @2 ]]);
  RECT(at(v, 0, 0), 60, 0, 200, 40);
  RECT(at(v, 0, 1), 60, 45, 200, 40);
  done(v);
  v = grid(flow(50, 50, 5, 10), CGRectMake(0, 0, 320, 400), [Source counts:@[ @1 ]]);
  RECT(at(v, 0, 0), 0, 0, 50, 50);
  done(v);

  // Insets, header and footer. 320 - 10 - 20 = 290 for five: (290 - 250) / 4 = 10 between them.
  f = flow(50, 50, 10, 10);
  f.sectionInset = UIEdgeInsetsMake(5, 10, 15, 20);
  f.headerReferenceSize = CGSizeMake(77, 40);  // the width is the view's
  f.footerReferenceSize = CGSizeMake(0, 20);
  v = grid(f, CGRectMake(0, 0, 320, 400), [Source counts:@[ @7, @0, @1 ]]);
  RECT(header(v, 0, UICollectionElementKindSectionHeader), 0, 0, 320, 40);
  RECT(at(v, 0, 0), 10, 45, 50, 50);
  RECT(at(v, 0, 4), 250, 45, 50, 50);
  RECT(at(v, 0, 6), 70, 105, 50, 50);
  RECT(header(v, 0, UICollectionElementKindSectionFooter), 0, 170, 320, 20);  // 45 + 110 + 15
  RECT(header(v, 1, UICollectionElementKindSectionHeader), 0, 190, 320, 40);
  RECT(header(v, 1, UICollectionElementKindSectionFooter), 0, 250, 320, 20);  // an empty section keeps its insets
  RECT(header(v, 2, UICollectionElementKindSectionHeader), 0, 270, 320, 40);
  RECT(at(v, 2, 0), 10, 315, 50, 50);
  REAL(v.contentSize.height, 400);
  INT([v visibleSupplementaryViewsOfKind:UICollectionElementKindSectionHeader].count, 3);
  SAME(((Header *)[v supplementaryViewForElementKind:UICollectionElementKindSectionHeader atIndexPath:P(2, 0)])
           .label.text,
       @"UICollectionElementKindSectionHeader 2");
  done(v);

  // Sizes of their own: a line breaks where the next item does not fit, and its items are centred in its height.
  // 100 + 10 + 120 + 10 + 60 = 300 fits; the 20 over are shared by two gaps. The next line holds 300 alone.
  s = [Source counts:@[ @5 ]];
  s.size = ^CGSize(NSIndexPath *p) {
    double w[] = {100, 120, 60, 300, 100}, h[] = {40, 60, 20, 30, 30};
    return CGSizeMake(w[p.item], h[p.item]);
  };
  v = grid(flow(50, 50, 10, 10), CGRectMake(0, 0, 320, 400), s);
  RECT(at(v, 0, 0), 0, 10, 100, 40);
  RECT(at(v, 0, 1), 120, 0, 120, 60);
  RECT(at(v, 0, 2), 260, 20, 60, 20);
  RECT(at(v, 0, 3), 10, 70, 300, 30);
  RECT(at(v, 0, 4), 0, 110, 100, 30);
  REAL(v.contentSize.height, 140);
  done(v);

  // Sideways: lines are columns. Three of 50 fit in 200; (200 - 150) / 2 = 25 between them.
  f = flow(50, 50, 10, 10);
  f.scrollDirection = UICollectionViewScrollDirectionHorizontal;
  f.headerReferenceSize = CGSizeMake(30, 99);
  f.sectionInset = UIEdgeInsetsMake(0, 5, 0, 5);
  v = grid(f, CGRectMake(0, 0, 320, 200), [Source counts:@[ @20 ]]);
  RECT(header(v, 0, UICollectionElementKindSectionHeader), 0, 0, 30, 200);
  RECT(at(v, 0, 0), 35, 0, 50, 50);
  RECT(at(v, 0, 1), 35, 75, 50, 50);
  RECT(at(v, 0, 3), 95, 0, 50, 50);
  CHECK(CGSizeEqualToSize(v.contentSize, CGSizeMake(30 + 5 + 7 * 60 - 10 + 5, 200)));
  done(v);

  // Headers that stay in sight, and leave with their section.
  f = flow(320, 100, 0, 0);
  f.headerReferenceSize = CGSizeMake(0, 40);
  f.sectionHeadersPinToVisibleBounds = YES;
  v = grid(f, CGRectMake(0, 0, 320, 400), [Source counts:@[ @5, @8 ]]);
  v.contentOffset = CGPointMake(0, 150);
  [v layoutIfNeeded];
  UIView *h = [v supplementaryViewForElementKind:UICollectionElementKindSectionHeader atIndexPath:P(0, 0)];
  RECT(h.frame, 0, 150, 320, 40);
  CHECK([v.subviews indexOfObject:h] > [v.subviews indexOfObject:[v cellForItemAtIndexPath:P(0, 1)]]);
  v.contentOffset = CGPointMake(0, 520);  // the section ends at 540
  [v layoutIfNeeded];
  RECT([v supplementaryViewForElementKind:UICollectionElementKindSectionHeader atIndexPath:P(0, 0)].frame, 0, 500, 320,
       40);
  RECT([v supplementaryViewForElementKind:UICollectionElementKindSectionHeader atIndexPath:P(1, 0)].frame, 0, 540, 320,
       40);
  v.contentOffset = CGPointZero;
  [v layoutIfNeeded];
  RECT([v supplementaryViewForElementKind:UICollectionElementKindSectionHeader atIndexPath:P(0, 0)].frame, 0, 0, 320,
       40);
  done(v);

  // Cells that say how large they are.
  f = flow(50, 50, 10, 10);
  f.estimatedItemSize = UICollectionViewFlowLayoutAutomaticSize;
  s = [Source counts:@[ @6 ]];
  s.cellIdentifier = @"sized";
  s.dress = ^(SizedCell *c, NSIndexPath *p) { [c wantWidth:100 height:30 + 10 * p.item]; };
  v = grid(f, CGRectMake(0, 0, 320, 400), s);
  RECT(at(v, 0, 0), 0, 10, 100, 30);  // 30, 40, 50 high; 320 - 300 = 20, 10 for each gap
  RECT(at(v, 0, 1), 110, 5, 100, 40);
  RECT(at(v, 0, 2), 220, 0, 100, 50);
  RECT(at(v, 0, 3), 0, 70, 100, 60);
  RECT([v cellForItemAtIndexPath:P(0, 5)].frame, 220, 60, 100, 80);
  REAL(v.contentSize.height, 140);
  done(v);

  // A flow layout that arranges itself when it is prepared.
  f = flow(100, 100, 0, 0);
  v = grid(f, CGRectMake(0, 0, 320, 300), [Source counts:@[ @40 ]]);
  f.itemSize = CGSizeMake(160, 50);
  [v layoutIfNeeded];
  RECT([v cellForItemAtIndexPath:P(0, 3)].frame, 160, 50, 160, 50);
  RECT(at(v, 0, 39), 160, 950, 160, 50);
  done(v);
  Halves *halves = [[Halves alloc] init];
  halves.minimumLineSpacing = halves.minimumInteritemSpacing = 0;
  v = grid(halves, CGRectMake(0, 0, 320, 300), [Source counts:@[ @40 ]]);
  RECT(halves.second, 160, 0, 160, 40);
  RECT([v cellForItemAtIndexPath:P(0, 3)].frame, 160, 70, 160, 40);
  REAL(v.contentSize.height, 830);
  done(v);

  // One that is in no view has nothing to say, and a delegate may ask the layout while it is asked itself.
  f = flow(50, 50, 0, 0);
  CHECK(CGSizeEqualToSize(f.collectionViewContentSize, CGSizeZero) && ![f layoutAttributesForItemAtIndexPath:P(0, 0)] &&
        ![f layoutAttributesForElementsInRect:CGRectMake(0, 0, 100, 100)].count);
  s = [Source counts:@[ @4 ]];
  s.size = ^(NSIndexPath *path) { return CGSizeMake(160, 40 + f.collectionViewContentSize.height); };
  v = grid(f, CGRectMake(0, 0, 320, 300), s);
  RECT(at(v, 0, 3), 160, 40, 160, 40);
  done(v);
}
