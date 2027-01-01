// Placeholders of drops, and a layout between two others.
#import "more.h"

@interface TextCell : UICollectionViewCell
@property (nonatomic, strong) UILabel *text;
@end
@implementation TextCell
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _text = [[UILabel alloc] initWithFrame:self.contentView.bounds];
    _text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.contentView addSubview:_text];
    self.contentView.backgroundColor = UIColor.yellowColor;
  }
  return self;
}
@end

@interface DropsPage : Page <UITableViewDataSource, UITableViewDelegate, UITableViewDragDelegate, UITableViewDropDelegate, UICollectionViewDataSource,
                             UICollectionViewDelegate, UICollectionViewDragDelegate, UICollectionViewDropDelegate>
@end
@implementation DropsPage {
  UITableView *_table;
  UICollectionView *_items;
  NSMutableArray<NSString *> *_rows, *_cells;
  id _waiting;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _rows = [@[ @"row 0", @"row 1", @"row 2" ] mutableCopy];
  _cells = [@[ @"item 0", @"item 1", @"item 2" ] mutableCopy];
  _table = [[UITableView alloc] initWithFrame:CGRectMake(0, 60, 390, 300)];
  _table.dataSource = self, _table.delegate = self, _table.dragDelegate = self, _table.dropDelegate = self;
  _table.dragInteractionEnabled = YES;
  [_table registerClass:UITableViewCell.class forCellReuseIdentifier:@"row"];
  [_table registerClass:UITableViewCell.class forCellReuseIdentifier:@"holder"];
  [self.view addSubview:_table];
  UICollectionViewFlowLayout *flow = [UICollectionViewFlowLayout new];
  flow.itemSize = CGSizeMake(90, 60);
  _items = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 380, 390, 200) collectionViewLayout:flow];
  _items.dataSource = self, _items.delegate = self, _items.dragDelegate = self, _items.dropDelegate = self;
  _items.dragInteractionEnabled = YES;
  [_items registerClass:TextCell.class forCellWithReuseIdentifier:@"item"];
  [self.view addSubview:_items];
  __weak DropsPage *weak = self;
  [self button:@"Load" at:CGRectMake(40, 620, 100, 40) does:^{ [weak load]; }];
}
- (void)load {
  id waiting = _waiting;
  if ([waiting conformsToProtocol:@protocol(UICollectionViewDropPlaceholderContext)] && _items.hasUncommittedUpdates) {
    CHECK([waiting commitInsertionWithDataSourceUpdates:^(NSIndexPath *path) { [self->_cells insertObject:@"new 2" atIndex:(NSUInteger)path.item]; }], "taken");
    CHECK(!_items.hasUncommittedUpdates && _items.delegate == self, "all as before");
    return;
  }
  CHECK([waiting commitInsertionWithDataSourceUpdates:^(NSIndexPath *path) {
    CHECK(path.row == 1, "where it goes (%ld)", (long)path.row);
    [self->_rows insertObject:@"new 1" atIndex:(NSUInteger)path.row];
  }], "committed");
  CHECK(![waiting deletePlaceholder], "it is gone");
  CHECK(!_table.hasUncommittedUpdates && _table.dataSource == self, "nothing waits");
  say(@"table %ld rows, none waits", (long)[_table numberOfRowsInSection:0]);
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)_rows.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"row" forIndexPath:path];
  cell.textLabel.text = _rows[(NSUInteger)path.row];
  return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)path { say(@"chose %ld %@", (long)path.row, _rows[(NSUInteger)path.row]); }
- (UIDragItem *)item:(NSString *)text {
  say(@"lifted %@", text);
  return [[UIDragItem alloc] initWithItemProvider:[[NSItemProvider alloc] initWithObject:text]];
}
- (NSArray<UIDragItem *> *)tableView:(UITableView *)t itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)path {
  return @[ [self item:_rows[(NSUInteger)path.row]] ];
}
- (void)tableView:(UITableView *)t performDropWithCoordinator:(id<UITableViewDropCoordinator>)c {
  UITableViewDropPlaceholder *p = [[UITableViewDropPlaceholder alloc] initWithInsertionIndexPath:c.destinationIndexPath reuseIdentifier:@"holder" rowHeight:70];
  p.cellUpdateHandler = ^(UITableViewCell *cell) { cell.textLabel.text = @"loading"; };
  _waiting = [c dropItem:c.items.firstObject.dragItem toPlaceholder:p];
  CHECK(t.hasUncommittedUpdates && [t numberOfRowsInSection:0] == 4 && _rows.count == 3, "a row more than there are");
  CHECK([t rectForRowAtIndexPath:c.destinationIndexPath].size.height == 70, "as high as it says");
}
- (NSInteger)collectionView:(UICollectionView *)v numberOfItemsInSection:(NSInteger)s { return (NSInteger)_cells.count; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)v cellForItemAtIndexPath:(NSIndexPath *)path {
  TextCell *cell = [v dequeueReusableCellWithReuseIdentifier:@"item" forIndexPath:path];
  cell.text.text = _cells[(NSUInteger)path.item];
  return cell;
}
- (void)collectionView:(UICollectionView *)v didSelectItemAtIndexPath:(NSIndexPath *)path { say(@"chose item %ld", (long)path.item); }
- (NSArray<UIDragItem *> *)collectionView:(UICollectionView *)v itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)path {
  return @[ [self item:_cells[(NSUInteger)path.item]] ];
}
- (void)collectionView:(UICollectionView *)v performDropWithCoordinator:(id<UICollectionViewDropCoordinator>)c {
  UICollectionViewDropPlaceholder *p = [[UICollectionViewDropPlaceholder alloc] initWithInsertionIndexPath:c.destinationIndexPath reuseIdentifier:@"item"];
  __block NSString *text = @"first";
  p.cellUpdateHandler = ^(TextCell *cell) { cell.text.text = text; };
  id<UICollectionViewDropPlaceholderContext> context = [c dropItem:c.items.firstObject.dragItem toPlaceholder:p];
  [v layoutIfNeeded];
  text = @"…";
  [context setNeedsCellUpdate];
  _waiting = context;
}
@end

@interface LayoutsPage : Page <UICollectionViewDataSource, UICollectionViewDelegate>
@end
@implementation LayoutsPage {
  UICollectionView *_items;
}
static UICollectionViewFlowLayout *flow(double side) {
  UICollectionViewFlowLayout *f = [UICollectionViewFlowLayout new];
  f.itemSize = CGSizeMake(side, side);
  f.minimumInteritemSpacing = f.minimumLineSpacing = 0;
  return f;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  _items = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 100, 300, 300) collectionViewLayout:flow(100)];
  _items.dataSource = self;
  [_items registerClass:TextCell.class forCellWithReuseIdentifier:@"item"];
  [self.view addSubview:_items];
  [_items layoutIfNeeded];
  UICollectionViewLayout *small = _items.collectionViewLayout, *large = flow(300);
  NSIndexPath *second = [NSIndexPath indexPathForItem:1 inSection:0];
  UICollectionViewTransitionLayout *t = [_items startInteractiveTransitionToCollectionViewLayout:large completion:^(BOOL completed, BOOL finished) {
    CHECK(!completed && finished, "given up");
    CHECK(self->_items.collectionViewLayout == small && small.collectionView == self->_items && !large.collectionView, "the old one is back");
    [self again:large];
  }];
  CHECK(_items.collectionViewLayout == t && t.currentLayout == small && t.nextLayout == large, "between the two");
  [_items layoutIfNeeded];
  CHECK(CGRectEqualToRect([_items cellForItemAtIndexPath:second].frame, CGRectMake(100, 0, 100, 100)), "it begins where it was");
  t.transitionProgress = 0.5;
  [t updateValue:3 forAnimatedKey:@"key"];
  [t invalidateLayout];
  [_items layoutIfNeeded];
  CGRect f = [_items cellForItemAtIndexPath:second].frame;
  CHECK(CGRectEqualToRect(f, CGRectMake(50, 150, 200, 200)), "half way (%s)", NSStringFromCGRect(f).UTF8String);
  CHECK([t valueForAnimatedKey:@"key"] == 3 && _items.contentSize.height == 850, "and the content too (%g)", _items.contentSize.height);
  [_items cancelInteractiveTransition];
}
- (void)again:(UICollectionViewLayout *)large {
  UICollectionViewTransitionLayout *t = [_items startInteractiveTransitionToCollectionViewLayout:large completion:^(BOOL completed, BOOL finished) {
    CHECK(completed && self->_items.collectionViewLayout == large, "arrived");
    CHECK([self->_items cellForItemAtIndexPath:[NSIndexPath indexPathForItem:0 inSection:0]].frame.size.width == 300, "in the new places");
    say(@"done Layouts");
  }];
  t.transitionProgress = 0.7;
  [t invalidateLayout];
  after(0.1, ^{ [self->_items finishInteractiveTransition]; });
}
- (NSInteger)collectionView:(UICollectionView *)v numberOfItemsInSection:(NSInteger)s { return 5; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)v cellForItemAtIndexPath:(NSIndexPath *)path {
  TextCell *cell = [v dequeueReusableCellWithReuseIdentifier:@"item" forIndexPath:path];
  cell.text.text = [NSString stringWithFormat:@"%ld", (long)path.item];
  return cell;
}
@end
