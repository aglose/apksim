#import "BrowseViewController.h"
#import "BannerView.h"
#import "ProductCell.h"
#import "ProductPresentation.h"
#import "ProductViewController.h"
#import "ShopStore.h"

static NSString *const kBannerKind = @"banner", *const kCountKind = @"count";
static NSString *const kChips = @"chips", *const kProducts = @"products", *const kAll = @"all";

UIColor *ColorFromHex(NSString *hex) {
  unsigned int rgb = 0;
  [[NSScanner scannerWithString:hex] scanHexInt:&rgb];
  return [UIColor colorWithRed:(rgb >> 16 & 255) / 255.0 green:(rgb >> 8 & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
}

@interface BrowseViewController () <UICollectionViewDelegate>
@end

@implementation BrowseViewController {
  UICollectionView *_collection;
  UICollectionViewDiffableDataSource<NSString *, NSString *> *_source;
  UIBarButtonItem *_sortItem;
  ProductPresentation *_presentation;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
  _collection = [[UICollectionView alloc] initWithFrame:self.view.bounds collectionViewLayout:[self makeLayout]];
  _collection.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _collection.backgroundColor = UIColor.clearColor;
  _collection.delegate = self;
  _collection.accessibilityIdentifier = @"browse";
  [self.view addSubview:_collection];
  [_collection registerClass:ProductCell.class forCellWithReuseIdentifier:@"product"];
  [_collection registerClass:ChipCell.class forCellWithReuseIdentifier:@"chip"];
  [_collection registerClass:BannerView.class forSupplementaryViewOfKind:kBannerKind withReuseIdentifier:kBannerKind];
  [_collection registerClass:CountHeader.class forSupplementaryViewOfKind:kCountKind withReuseIdentifier:kCountKind];

  _source = [[UICollectionViewDiffableDataSource alloc]
      initWithCollectionView:_collection
                cellProvider:^UICollectionViewCell *(UICollectionView *view, NSIndexPath *path, NSString *item) {
                  if (path.section == 0) {
                    ChipCell *chip = [view dequeueReusableCellWithReuseIdentifier:@"chip" forIndexPath:path];
                    chip.label.text = NSLocalizedString([@"category." stringByAppendingString:item], nil);
                    return chip;
                  }
                  ProductCell *cell = [view dequeueReusableCellWithReuseIdentifier:@"product" forIndexPath:path];
                  [cell showProduct:[Catalog.shared productWithIdentifier:item]
                          favourite:[ShopStore.shared.state.favourites containsObject:item]];
                  return cell;
                }];
  __weak typeof(self) weakSelf = self;
  _source.supplementaryViewProvider = ^UICollectionReusableView *(UICollectionView *view, NSString *kind, NSIndexPath *path) {
    UICollectionReusableView *header = [view dequeueReusableSupplementaryViewOfKind:kind withReuseIdentifier:kind forIndexPath:path];
    if ([kind isEqualToString:kCountKind]) [weakSelf updateCount:(CountHeader *)header];
    return header;
  };

  _sortItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
  self.navigationItem.rightBarButtonItem = _sortItem;
  [ShopStore.shared subscribe:self block:^(ShopState *state, ShopState *previous) { [weakSelf show:state previous:previous]; }];
}

- (UICollectionViewLayout *)makeLayout {
  UICollectionViewCompositionalLayoutConfiguration *configuration = [UICollectionViewCompositionalLayoutConfiguration new];
  NSCollectionLayoutSize *bannerSize = [NSCollectionLayoutSize sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
                                                                      heightDimension:[NSCollectionLayoutDimension absoluteDimension:176]];
  NSCollectionLayoutBoundarySupplementaryItem *banner =
      [NSCollectionLayoutBoundarySupplementaryItem boundarySupplementaryItemWithLayoutSize:bannerSize
                                                                               elementKind:kBannerKind
                                                                                 alignment:NSRectAlignmentTop];
  banner.contentInsets = NSDirectionalEdgeInsetsMake(0, 16, 0, 16);
  configuration.boundarySupplementaryItems = @[ banner ];
  return [[UICollectionViewCompositionalLayout alloc]
      initWithSectionProvider:^NSCollectionLayoutSection *(NSInteger section, id<NSCollectionLayoutEnvironment> environment) {
        return section == 0 ? [self chipSection] : [self productSection:environment];
      }
                configuration:configuration];
}

- (NSCollectionLayoutSection *)chipSection {
  NSCollectionLayoutSize *size = [NSCollectionLayoutSize sizeWithWidthDimension:[NSCollectionLayoutDimension estimatedDimension:80]
                                                                heightDimension:[NSCollectionLayoutDimension absoluteDimension:34]];
  NSCollectionLayoutItem *item = [NSCollectionLayoutItem itemWithLayoutSize:size];
  NSCollectionLayoutGroup *group = [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:size subitems:@[ item ]];
  NSCollectionLayoutSection *section = [NSCollectionLayoutSection sectionWithGroup:group];
  section.interGroupSpacing = 8;
  section.contentInsets = NSDirectionalEdgeInsetsMake(8, 16, 8, 16);
  section.orthogonalScrollingBehavior = UICollectionLayoutSectionOrthogonalScrollingBehaviorContinuous;
  return section;
}

- (NSCollectionLayoutSection *)productSection:(id<NSCollectionLayoutEnvironment>)environment {
  NSInteger columns = environment.container.effectiveContentSize.width > 600 ? 4 : 2;
  NSCollectionLayoutDimension *height = [NSCollectionLayoutDimension estimatedDimension:200];
  NSCollectionLayoutItem *item = [NSCollectionLayoutItem
      itemWithLayoutSize:[NSCollectionLayoutSize sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1.0 / columns]
                                                        heightDimension:height]];
  NSCollectionLayoutSize *groupSize = [NSCollectionLayoutSize sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
                                                                     heightDimension:height];
  NSCollectionLayoutGroup *group = [NSCollectionLayoutGroup horizontalGroupWithLayoutSize:groupSize subitem:item count:columns];
  group.interItemSpacing = [NSCollectionLayoutSpacing fixedSpacing:12];
  NSCollectionLayoutSection *section = [NSCollectionLayoutSection sectionWithGroup:group];
  section.interGroupSpacing = 12;
  section.contentInsets = NSDirectionalEdgeInsetsMake(4, 16, 24, 16);
  NSCollectionLayoutSize *headerSize = [NSCollectionLayoutSize sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
                                                                      heightDimension:[NSCollectionLayoutDimension absoluteDimension:28]];
  section.boundarySupplementaryItems = @[
    [NSCollectionLayoutBoundarySupplementaryItem boundarySupplementaryItemWithLayoutSize:headerSize
                                                                             elementKind:kCountKind
                                                                               alignment:NSRectAlignmentTop]
  ];
  return section;
}

#pragma mark - State

- (void)show:(ShopState *)state previous:(ShopState *)previous {
  BOOL listChanged = !previous || state.sort != previous.sort || state.category != previous.category;
  if (listChanged) {
    NSArray<Product *> *products = Catalog.shared.products;
    if (state.category) products = [products filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"category == %@", state.category]];
    if (state.sort != SortFeatured) {
      NSString *key = state.sort == SortPrice ? @"price" : @"rating";
      products = [products sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:key ascending:state.sort == SortPrice] ]];
    }
    NSDiffableDataSourceSnapshot *snapshot = [NSDiffableDataSourceSnapshot new];
    [snapshot appendSectionsWithIdentifiers:@[ kChips, kProducts ]];
    [snapshot appendItemsWithIdentifiers:[@[ kAll ] arrayByAddingObjectsFromArray:Catalog.shared.categories] intoSectionWithIdentifier:kChips];
    [snapshot appendItemsWithIdentifiers:[products valueForKey:@"identifier"] intoSectionWithIdentifier:kProducts];
    __weak typeof(self) weakSelf = self;
    [_source applySnapshot:snapshot animatingDifferences:previous != nil completion:^{ [weakSelf snapshotApplied]; }];
    _sortItem.title = @[ L(@"sort.featured"), L(@"sort.price"), L(@"sort.rating") ][state.sort];
    _sortItem.menu = [self sortMenu:state.sort];
  } else if (![state.favourites isEqualToSet:previous.favourites]) {
    for (NSIndexPath *path in _collection.indexPathsForVisibleItems) {
      if (path.section != 1) continue;
      NSString *item = [_source itemIdentifierForIndexPath:path];
      [(ProductCell *)[_collection cellForItemAtIndexPath:path] showProduct:[Catalog.shared productWithIdentifier:item]
                                                                  favourite:[state.favourites containsObject:item]];
    }
  }
}

- (void)snapshotApplied {
  NSIndexPath *chip = [_source indexPathForItemIdentifier:ShopStore.shared.state.category ?: kAll];
  [_collection selectItemAtIndexPath:chip animated:NO scrollPosition:UICollectionViewScrollPositionNone];
  for (UIView *header in [_collection visibleSupplementaryViewsOfKind:kCountKind]) [self updateCount:(CountHeader *)header];
}

- (void)updateCount:(CountHeader *)header {
  NSInteger count = [_source.snapshot numberOfItemsInSection:kProducts];
  header.label.text = [NSString localizedStringWithFormat:L(@"cart.items"), (long)count];
}

- (UIMenu *)sortMenu:(SortOrder)current {
  NSMutableArray *actions = [NSMutableArray array];
  NSArray *titles = @[ L(@"sort.featured"), L(@"sort.price"), L(@"sort.rating") ];
  for (NSInteger order = SortFeatured; order <= SortRating; order++) {
    UIAction *action = [UIAction actionWithTitle:titles[order] image:nil identifier:nil handler:^(UIAction *_) {
      [ShopStore.shared dispatch:[ShopAction sortBy:order]];
    }];
    action.state = order == current ? UIMenuElementStateOn : UIMenuElementStateOff;
    [actions addObject:action];
  }
  return [UIMenu menuWithTitle:@"" children:actions];
}

- (void)scrollToTop {
  [_collection setContentOffset:CGPointMake(0, -_collection.adjustedContentInset.top) animated:YES];
}

#pragma mark - Collection view

- (BOOL)collectionView:(UICollectionView *)view shouldDeselectItemAtIndexPath:(NSIndexPath *)path { return path.section != 0; }

- (void)collectionView:(UICollectionView *)view didSelectItemAtIndexPath:(NSIndexPath *)path {
  NSString *item = [_source itemIdentifierForIndexPath:path];
  if (path.section == 0) {
    [ShopStore.shared dispatch:[ShopAction selectCategory:[item isEqualToString:kAll] ? nil : item]];
    return;
  }
  [view deselectItemAtIndexPath:path animated:NO];
  [view selectItemAtIndexPath:[_source indexPathForItemIdentifier:ShopStore.shared.state.category ?: kAll] animated:NO scrollPosition:0];
  ProductCell *cell = (ProductCell *)[view cellForItemAtIndexPath:path];
  ProductViewController *detail = [[ProductViewController alloc] initWithProduct:[Catalog.shared productWithIdentifier:item]];
  _presentation = [[ProductPresentation alloc] initWithSource:cell.swatch];
  detail.modalPresentationStyle = UIModalPresentationCustom;
  detail.transitioningDelegate = _presentation;
  [_presentation attachTo:detail];
  [self presentViewController:detail animated:YES completion:nil];
}

- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)view
    contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)path
                                         point:(CGPoint)point {
  if (path.section == 0) return nil;
  Product *product = [Catalog.shared productWithIdentifier:[_source itemIdentifierForIndexPath:path]];
  BOOL favourite = [ShopStore.shared.state.favourites containsObject:product.identifier];
  return [UIContextMenuConfiguration
      configurationWithIdentifier:product.identifier
                  previewProvider:nil
                   actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
                     UIAction *add = [UIAction actionWithTitle:L(@"product.add") image:[UIImage systemImageNamed:@"cart"] identifier:nil
                                                       handler:^(UIAction *_) {
                                                         [ShopStore.shared dispatch:[ShopAction add:1 ofLine:LineKey(product, product.sizes[0])]];
                                                       }];
                     UIAction *heart = [UIAction actionWithTitle:favourite ? @"Remove favourite" : @"Favourite"
                                                           image:[UIImage systemImageNamed:@"heart"]
                                                      identifier:nil
                                                         handler:^(UIAction *_) {
                                                           [ShopStore.shared dispatch:[ShopAction toggleFavourite:product.identifier]];
                                                         }];
                     if (favourite) heart.attributes = UIMenuElementAttributesDestructive;
                     return [UIMenu menuWithTitle:product.name children:@[ add, heart ]];
                   }];
}

@end
