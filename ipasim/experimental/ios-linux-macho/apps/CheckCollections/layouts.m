// The contract between the view and a layout of the app's own.
#import "Check.h"

@interface Badge : UICollectionReusableView
@end
@implementation Badge
@end
@interface TiltAttributes : UICollectionViewLayoutAttributes
@property(nonatomic) double tilt;
@end
@implementation TiltAttributes
- (id)copyWithZone:(NSZone *)zone {
  TiltAttributes *a = [super copyWithZone:zone];
  a.tilt = _tilt;
  return a;
}
- (BOOL)isEqual:(id)other { return [super isEqual:other] && ((TiltAttributes *)other).tilt == _tilt; }
@end
@interface TiltCell : Cell
@property(nonatomic) double tilt;
@property(nonatomic) int applied;
@end
@implementation TiltCell
- (void)applyLayoutAttributes:(TiltAttributes *)a {
  [super applyLayoutAttributes:a];
  if ([a isKindOfClass:[TiltAttributes class]]) _tilt = a.tilt;
  _applied++;
}
@end

// Items on a stair, with a badge behind the first.
@interface Stair : UICollectionViewLayout
@property(nonatomic) NSMutableArray<NSString *> *log;
@property(nonatomic) BOOL follows, keeps;
@property(nonatomic) CGSize seen;
@end
@implementation Stair {
  NSMutableArray<TiltAttributes *> *_items;
}
+ (Class)layoutAttributesClass { return [TiltAttributes class]; }
- (void)prepareLayout {
  [super prepareLayout];
  [_log addObject:@"prepare"];
  _seen = self.collectionView.bounds.size;
  if (_keeps) return;
  _items = [NSMutableArray array];
  for (NSInteger i = 0; i < [self.collectionView numberOfItemsInSection:0]; i++) {
    TiltAttributes *a = [TiltAttributes layoutAttributesForCellWithIndexPath:P(0, i)];
    a.frame = CGRectMake(20 * i, 100 * i, 80, 80);
    a.tilt = i;
    a.zIndex = -i;
    a.alpha = i == 1 ? 0.5 : 1;
    if (i == 2) a.transform = CGAffineTransformMakeScale(0.5, 0.5);
    [_items addObject:a];
  }
}
- (CGSize)collectionViewContentSize {
  [_log addObject:@"size"];
  return CGSizeMake(320, 100 * _items.count);
}
- (NSArray *)layoutAttributesForElementsInRect:(CGRect)rect {
  [_log addObject:F(@"in %g-%g", rect.origin.y, CGRectGetMaxY(rect))];
  NSMutableArray *all = [NSMutableArray array];
  for (TiltAttributes *a in _items)
    if (CGRectIntersectsRect(a.frame, rect)) [all addObject:a];
  [all addObject:[self layoutAttributesForDecorationViewOfKind:@"badge" atIndexPath:P(0, 0)]];
  return all;
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)p { return _items[p.item]; }
- (UICollectionViewLayoutAttributes *)layoutAttributesForDecorationViewOfKind:(NSString *)kind
                                                                  atIndexPath:(NSIndexPath *)p {
  UICollectionViewLayoutAttributes *a = [UICollectionViewLayoutAttributes layoutAttributesForDecorationViewOfKind:kind
                                                                                                   withIndexPath:p];
  a.frame = CGRectMake(0, 0, 100, 100);
  a.zIndex = -100;
  return a;
}
- (BOOL)shouldInvalidateLayoutForBoundsChange:(CGRect)b {
  [_log addObject:F(@"bounds %g>%g", self.collectionView.bounds.origin.y, b.origin.y)];
  return _follows;
}
- (void)prepareForCollectionViewUpdates:(NSArray<UICollectionViewUpdateItem *> *)items {
  [super prepareForCollectionViewUpdates:items];
  for (UICollectionViewUpdateItem *i in items)
    [_log addObject:F(@"update %ld %@ %@", (long)i.updateAction, path(i.indexPathBeforeUpdate),
                      path(i.indexPathAfterUpdate))];
}
- (void)finalizeCollectionViewUpdates {
  [super finalizeCollectionViewUpdates];
  [_log addObject:@"finalize"];
}
- (NSArray *)take {
  NSArray *all = [_log copy];
  [_log removeAllObjects];
  return all;
}
@end

void check_layouts(void) {
  UICollectionViewLayoutAttributes *a = [UICollectionViewLayoutAttributes layoutAttributesForCellWithIndexPath:P(1, 2)];
  a.frame = CGRectMake(10, 20, 30, 40);
  CHECK(CGPointEqualToPoint(a.center, CGPointMake(25, 40)));
  RECT(a.bounds, 0, 0, 30, 40);
  a.transform = CGAffineTransformMakeScale(2, 2);
  RECT(a.frame, -5, 0, 60, 80);
  CHECK([a isEqual:[a copy]]);
  UICollectionViewLayoutAttributes *b = [a copy];
  b.zIndex = 4;
  CHECK(![a isEqual:b]);
  INT(a.representedElementCategory, UICollectionElementCategoryCell);
  SAME(a.representedElementKind, nil);
  REAL(a.alpha, 1);

  Stair *l = [[Stair alloc] init];
  l.log = [NSMutableArray array];
  [l registerClass:[Badge class] forDecorationViewOfKind:@"badge"];
  Source *s = [Source counts:@[ @10 ]];
  UICollectionView *v = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 0, 320, 300) collectionViewLayout:l];
  CHECK(l.collectionView == v);
  [v registerClass:[TiltCell class] forCellWithReuseIdentifier:@"cell"];
  v.dataSource = s;
  [UIApplication.sharedApplication.keyWindow.rootViewController.view addSubview:v];
  v.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  [l.log removeAllObjects];
  [v layoutIfNeeded];
  NSArray *calls = l.take;
  SAME([calls subarrayWithRange:NSMakeRange(0, MIN(3, calls.count))], (@[ @"prepare", @"size", @"in 0-300" ]));
  TiltCell *c = (TiltCell *)[v cellForItemAtIndexPath:P(0, 2)];
  REAL(c.tilt, 2);
  RECT(c.frame, 60, 220, 40, 40);
  REAL([v cellForItemAtIndexPath:P(0, 1)].alpha, 0.5);
  // The lower zIndex is behind: the badge, then the items from the last.
  CHECK([v.subviews.firstObject isKindOfClass:[Badge class]]);
  CHECK([v.subviews indexOfObject:c] < [v.subviews indexOfObject:[v cellForItemAtIndexPath:P(0, 0)]]);

  // Scrolling asks about the bounds first, while the view still has the old ones, and prepares only when told to.
  int applied = c.applied;
  v.contentOffset = CGPointMake(0, 40);
  [v layoutIfNeeded];
  calls = l.take;
  SAME(calls.firstObject, @"bounds 0>40");
  CHECK(![calls containsObject:@"prepare"]);
  INT(c.applied, applied);
  l.follows = YES;
  v.contentOffset = CGPointMake(0, 60);
  [v layoutIfNeeded];
  CHECK([l.take containsObject:@"prepare"]);
  l.follows = NO;

  [l invalidateLayout];
  [l invalidateLayout];
  INT(l.take.count, 0);  // only the next pass does something
  [v layoutIfNeeded];
  int prepared = 0;
  for (NSString *line in l.take) prepared += [line isEqual:@"prepare"];
  INT(prepared, 1);

  [s.sections[0] removeObjectAtIndex:1];
  [s.sections[0] addObject:@"end"];
  [v performBatchUpdates:^{
    [v deleteItemsAtIndexPaths:@[ P(0, 1) ]];
    [v insertItemsAtIndexPaths:@[ P(0, 9) ]];
  } completion:nil];
  calls = l.take;
  CHECK([calls containsObject:@"update 1 0.1 none"]);
  CHECK([calls containsObject:@"update 0 none 0.9"]);
  CHECK([calls indexOfObject:@"prepare"] < [calls indexOfObject:@"update 1 0.1 none"]);
  CHECK([calls indexOfObject:@"finalize"] != NSNotFound);

  // The same attributes, changed in place.
  TiltAttributes *mine = (TiltAttributes *)[l layoutAttributesForItemAtIndexPath:P(0, 0)];
  l.keeps = YES;
  mine.center = CGPointMake(60, 70);
  [l invalidateLayout];
  [v layoutIfNeeded];
  REAL([v cellForItemAtIndexPath:P(0, 0)].center.y, 70);
  l.keeps = NO;

  // Another layout for the same items.
  UICollectionViewFlowLayout *f = [[UICollectionViewFlowLayout alloc] init];
  f.itemSize = CGSizeMake(320, 30);
  f.minimumLineSpacing = 0;
  c = (TiltCell *)[v cellForItemAtIndexPath:P(0, 0)];
  __block BOOL over = NO;
  [v setCollectionViewLayout:f animated:YES completion:^(BOOL ok) { over = YES; }];
  [v layoutIfNeeded];
  CHECK(over);
  CHECK(v.collectionViewLayout == f);
  SAME(l.collectionView, nil);
  INT(v.visibleCells.count, 10);
  CHECK([v cellForItemAtIndexPath:P(0, 0)] == c);
  int badges = 0;
  for (UIView *w in v.subviews) badges += [w isKindOfClass:[Badge class]];
  INT(badges, 0);
  RECT([v cellForItemAtIndexPath:P(0, 3)].frame, 0, 90, 320, 30);
  REAL([v cellForItemAtIndexPath:P(0, 1)].alpha, 1);
  done(v);
}
