// The index of a collection view, and two fingers that select many.
#import "more.h"

@interface IndexPage : Page <UICollectionViewDataSource, UICollectionViewDelegate>
@end
@implementation IndexPage {
  UICollectionView *_list;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UICollectionViewFlowLayout *flow = [UICollectionViewFlowLayout new];
  flow.itemSize = CGSizeMake(80, 80);
  _list = [[UICollectionView alloc] initWithFrame:self.view.bounds collectionViewLayout:flow];
  _list.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_list registerClass:UICollectionViewCell.class forCellWithReuseIdentifier:@"c"];
  _list.dataSource = self;
  _list.delegate = self;
  _list.allowsMultipleSelectionDuringEditing = YES;
  [self.view addSubview:_list];
}
- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)c { return 5; }
- (NSInteger)collectionView:(UICollectionView *)c numberOfItemsInSection:(NSInteger)s { return 30; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)c cellForItemAtIndexPath:(NSIndexPath *)p {
  UICollectionViewCell *cell = [c dequeueReusableCellWithReuseIdentifier:@"c" forIndexPath:p];
  UILabel *l = cell.contentView.subviews.firstObject;
  if (!l) [cell.contentView addSubview:l = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 80, 80)]];
  l.text = [NSString stringWithFormat:@"%c%d", 'A' + (int)p.section, (int)p.item];
  cell.contentView.backgroundColor = hue(p.section * 0.2);
  return cell;
}
- (NSArray<NSString *> *)indexTitlesForCollectionView:(UICollectionView *)c { return @[ @"A", @"B", @"C", @"D", @"E" ]; }
- (NSIndexPath *)collectionView:(UICollectionView *)c indexPathForIndexTitle:(NSString *)title atIndex:(NSInteger)i {
  say(@"index %@ %d", title, (int)i);
  return [NSIndexPath indexPathForItem:0 inSection:i];
}
- (BOOL)collectionView:(UICollectionView *)c shouldBeginMultipleSelectionInteractionAtIndexPath:(NSIndexPath *)p {
  say(@"may begin %d editing %d", (int)p.item, c.editing);
  return p.item != 0;
}
- (void)collectionView:(UICollectionView *)c didBeginMultipleSelectionInteractionAtIndexPath:(NSIndexPath *)p {
  say(@"began %d editing %d", (int)p.item, c.editing);
}
- (void)collectionViewDidEndMultipleSelectionInteraction:(UICollectionView *)c {
  NSArray *all = [[c.indexPathsForSelectedItems valueForKey:@"item"] sortedArrayUsingSelector:@selector(compare:)];
  say(@"ended with %@", [all componentsJoinedByString:@" "]);
}
- (BOOL)collectionView:(UICollectionView *)c shouldSelectItemAtIndexPath:(NSIndexPath *)p { return p.item != 6; }
@end

// The same without a word about two fingers from the delegate: they select nothing.
@interface QuietPage : IndexPage
@end
@implementation QuietPage
- (BOOL)respondsToSelector:(SEL)s { return s != @selector(collectionView:shouldBeginMultipleSelectionInteractionAtIndexPath:) && [super respondsToSelector:s]; }
@end

@interface RowsPage : Page <UITableViewDataSource, UITableViewDelegate>
@end
@implementation RowsPage
- (void)viewDidLoad {
  [super viewDidLoad];
  UITableView *t = [[UITableView alloc] initWithFrame:self.view.bounds];
  t.dataSource = self;
  t.delegate = self;
  t.allowsMultipleSelectionDuringEditing = YES;
  [self.view addSubview:t];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 50; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"c"];
  c.textLabel.text = [NSString stringWithFormat:@"Row %d", (int)p.row];
  return c;
}
- (BOOL)tableView:(UITableView *)t shouldBeginMultipleSelectionInteractionAtIndexPath:(NSIndexPath *)p { return YES; }
- (void)tableView:(UITableView *)t didBeginMultipleSelectionInteractionAtIndexPath:(NSIndexPath *)p { say(@"began %d editing %d", (int)p.row, t.editing); }
- (void)tableViewDidEndMultipleSelectionInteraction:(UITableView *)t {
  NSArray *all = [[t.indexPathsForSelectedRows valueForKey:@"row"] sortedArrayUsingSelector:@selector(compare:)];
  say(@"ended with %d: %@", (int)all.count, all.count < 20 ? [all componentsJoinedByString:@" "] : @"");
}
@end
