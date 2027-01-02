// What fingers do: check.py drives these and reads the log.
#import "Check.h"

@interface GridDemo : UICollectionViewController
@end
@implementation GridDemo {
  Source *_source;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _source = [Source counts:@[ @60 ]];
  _source.log = nil;
  _source.movable = YES;
  UICollectionView *v = self.collectionView;
  [v registerClass:[Cell class] forCellWithReuseIdentifier:@"cell"];
  v.accessibilityIdentifier = @"grid";
  __weak UICollectionView *weak = v;
  _source.dress = ^(UICollectionViewCell *c, NSIndexPath *p) {
    if (!c.selectedBackgroundView) {
      c.selectedBackgroundView = [[UIView alloc] init];
      c.selectedBackgroundView.backgroundColor = UIColor.systemOrangeColor;
      c.contentView.layer.borderWidth = 1;
    }
    (void)weak;
  };
  v.dataSource = self;
  v.delegate = self;
}
#define SAY(...) printf("%s\n", F(__VA_ARGS__).UTF8String), fflush(stdout)
- (NSInteger)collectionView:(UICollectionView *)v numberOfItemsInSection:(NSInteger)s {
  return _source.sections[s].count;
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)v cellForItemAtIndexPath:(NSIndexPath *)p {
  return [_source collectionView:v cellForItemAtIndexPath:p];
}
- (BOOL)collectionView:(UICollectionView *)v shouldHighlightItemAtIndexPath:(NSIndexPath *)p {
  SAY(@"may light %@", path(p));
  return YES;
}
- (void)collectionView:(UICollectionView *)v didHighlightItemAtIndexPath:(NSIndexPath *)p { SAY(@"lit %@", path(p)); }
- (void)collectionView:(UICollectionView *)v didUnhighlightItemAtIndexPath:(NSIndexPath *)p {
  SAY(@"unlit %@", path(p));
}
- (BOOL)collectionView:(UICollectionView *)v shouldSelectItemAtIndexPath:(NSIndexPath *)p {
  SAY(@"may select %@", path(p));
  return p.item != 2;
}
- (void)collectionView:(UICollectionView *)v didSelectItemAtIndexPath:(NSIndexPath *)p { SAY(@"selected %@", path(p)); }
- (void)collectionView:(UICollectionView *)v didDeselectItemAtIndexPath:(NSIndexPath *)p {
  SAY(@"deselected %@", path(p));
}
- (void)collectionView:(UICollectionView *)v moveItemAtIndexPath:(NSIndexPath *)a toIndexPath:(NSIndexPath *)b {
  [_source collectionView:v moveItemAtIndexPath:a toIndexPath:b];
  SAY(@"moved %@ to %@", path(a), path(b));
}
@end

// A section of cards that scrolls by itself over a grid; three to a row.
@interface PagesDemo : UIViewController
@end
@implementation PagesDemo {
  Source *_source;
  UICollectionView *_view;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _source = [Source counts:@[ @8, @30 ]];
  _source.dress = ^(UICollectionViewCell *c, NSIndexPath *p) {
    c.contentView.backgroundColor = p.section ? UIColor.systemTealColor : UIColor.systemIndigoColor;
    c.contentView.layer.cornerRadius = 8;
  };
  UICollectionViewCompositionalLayout *l = [[UICollectionViewCompositionalLayout alloc]
      initWithSectionProvider:^(NSInteger index, id<NSCollectionLayoutEnvironment> environment) {
        NSCollectionLayoutDimension *all = [NSCollectionLayoutDimension fractionalHeightDimension:1];
        double wide = index ? 1.0 / 3 : 1;
        NSCollectionLayoutItem *item = [NSCollectionLayoutItem
            itemWithLayoutSize:[NSCollectionLayoutSize
                                   sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:wide]
                                          heightDimension:all]];
        item.contentInsets = NSDirectionalEdgeInsetsMake(4, 4, 4, 4);
        NSCollectionLayoutSize *size = [NSCollectionLayoutSize
            sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:index ? 1 : 0.8]
                   heightDimension:[NSCollectionLayoutDimension absoluteDimension:index ? 100 : 160]];
        NSCollectionLayoutSection *s = [NSCollectionLayoutSection
            sectionWithGroup:[NSCollectionLayoutGroup horizontalGroupWithLayoutSize:size subitems:@[ item ]]];
        if (!index)
          s.orthogonalScrollingBehavior = UICollectionLayoutSectionOrthogonalScrollingBehaviorGroupPagingCentered;
        return s;
      }];
  _view = [[UICollectionView alloc] initWithFrame:self.view.bounds collectionViewLayout:l];
  _view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_view registerClass:[Cell class] forCellWithReuseIdentifier:@"cell"];
  _view.dataSource = _source;
  [self.view addSubview:_view];
}
@end

// An outline with swipe actions, a menu and moving rows.
typedef UICollectionViewDiffableDataSource<NSString *, NSString *> Data;
@interface ListDemo : UIViewController <UICollectionViewDelegate>
@end
@implementation ListDemo {
  Data *_data;
  UICollectionView *_view;
}
- (UISwipeActionsConfiguration *)actions:(NSIndexPath *)p leading:(BOOL)leading {
  NSString *item = [_data itemIdentifierForIndexPath:p];
  UIContextualAction *a = [UIContextualAction
      contextualActionWithStyle:leading ? UIContextualActionStyleNormal : UIContextualActionStyleDestructive
                          title:leading ? @"Flag" : @"Delete"
                        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
                          SAY(@"%@ %@", action.title, item);
                          if (!leading) {
                            NSDiffableDataSourceSectionSnapshot *s = [self->_data snapshotForSection:@"list"];
                            [s deleteItems:@[ item ]];
                            [self->_data applySnapshot:s toSection:@"list" animatingDifferences:YES];
                          }
                          done(YES);
                        }];
  if (leading) a.backgroundColor = UIColor.systemOrangeColor;
  return [UISwipeActionsConfiguration configurationWithActions:@[ a ]];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UICollectionLayoutListConfiguration *c =
      [[UICollectionLayoutListConfiguration alloc] initWithAppearance:UICollectionLayoutListAppearanceInsetGrouped];
  __weak ListDemo *weak = self;
  c.trailingSwipeActionsConfigurationProvider = ^(NSIndexPath *p) { return [weak actions:p leading:NO]; };
  c.leadingSwipeActionsConfigurationProvider = ^(NSIndexPath *p) { return [weak actions:p leading:YES]; };
  _view = [[UICollectionView alloc] initWithFrame:self.view.bounds
                             collectionViewLayout:[UICollectionViewCompositionalLayout layoutWithListConfiguration:c]];
  _view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _view.delegate = self;
  [self.view addSubview:_view];
  UICollectionViewCellRegistration *cells = [UICollectionViewCellRegistration
      registrationWithCellClass:[UICollectionViewListCell class]
           configurationHandler:^(UICollectionViewListCell *cell, NSIndexPath *p, NSString *item) {
             UIListContentConfiguration *text = [cell defaultContentConfiguration];
             text.text = item;
             if ([item hasPrefix:@"Pear"]) text.secondaryText = @"Conference, Comice and Williams";
             text.image = [UIImage systemImageNamed:@"star"];
             cell.contentConfiguration = text;
             UICellAccessory *arrow = [item hasPrefix:@"Fruit"] ? [[UICellAccessoryOutlineDisclosure alloc] init]
                                                                : [[UICellAccessoryDisclosureIndicator alloc] init];
             cell.accessories = @[ [[UICellAccessoryDelete alloc] init], arrow, [[UICellAccessoryReorder alloc] init] ];
           }];
  _data = [[Data alloc] initWithCollectionView:_view
                                  cellProvider:^(UICollectionView *view, NSIndexPath *p, NSString *item) {
                                    return [view dequeueConfiguredReusableCellWithRegistration:cells
                                                                                  forIndexPath:p
                                                                                          item:item];
                                  }];
  _data.reorderingHandlers.canReorderItemHandler = ^(NSString *item) { return YES; };
  _data.reorderingHandlers.didReorderHandler = ^(NSDiffableDataSourceTransaction *t) {
    SAY(@"order %@", [t.finalSnapshot.itemIdentifiers componentsJoinedByString:@" "]);
  };
  NSDiffableDataSourceSectionSnapshot *s = [[NSDiffableDataSourceSectionSnapshot alloc] init];
  [s appendItems:@[ @"Fruit", @"Nuts", @"Roots", @"Leaves", @"Seeds" ]];
  [s appendItems:@[ @"Apples", @"Pears" ] intoParentItem:@"Fruit"];
  [_data applySnapshot:s toSection:@"list" animatingDifferences:NO];
  self.navigationItem.rightBarButtonItem = self.editButtonItem;
}
- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
  [super setEditing:editing animated:animated];
  _view.editing = editing;
}
- (void)collectionView:(UICollectionView *)v didSelectItemAtIndexPath:(NSIndexPath *)p {
  SAY(@"chose %@", [_data itemIdentifierForIndexPath:p]);
  [v deselectItemAtIndexPath:p animated:YES];
}
- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)v
    contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)p point:(CGPoint)point {
  NSString *item = [_data itemIdentifierForIndexPath:p];
  return [UIContextMenuConfiguration
      configurationWithIdentifier:item previewProvider:nil
                   actionProvider:^(NSArray *suggested) {
                     return [UIMenu menuWithTitle:item children:@[
                       [UIAction actionWithTitle:@"Eat" image:nil identifier:nil
                                         handler:^(UIAction *a) { SAY(@"ate %@", item); }]
                     ]];
                   }];
}
@end

@implementation Demos
- (void)viewDidLoad {
  [super viewDidLoad];
  UICollectionViewFlowLayout *f = [[UICollectionViewFlowLayout alloc] init];
  f.itemSize = CGSizeMake(90, 60);
  f.sectionInset = UIEdgeInsetsMake(10, 10, 10, 10);
  GridDemo *g = [[GridDemo alloc] initWithCollectionViewLayout:f];
  g.title = @"Grid";
  PagesDemo *p = [[PagesDemo alloc] init];
  p.title = @"Pages";
  ListDemo *l = [[ListDemo alloc] init];
  l.title = @"List";
  self.viewControllers = @[ g, p, [[UINavigationController alloc] initWithRootViewController:l] ];
}
@end
