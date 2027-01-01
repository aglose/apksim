#import "GAGridViewController.h"
#import "GAImageLoader.h"
#import "GAPagerViewController.h"
#import "GAPhotoCell.h"
#import "GAPhotoLibrary.h"

static const CGFloat kSpacing = 2;

@interface GAGridViewController () <UICollectionViewDataSourcePrefetching, UICollectionViewDelegateFlowLayout,
                                    GAPagerViewControllerDelegate>
@property (nonatomic, strong) GAPhotoLibrary *library;
@property (nonatomic, strong, nullable) GAImageLoader *loader;
@property (nonatomic, strong, nullable) GAPhoto *openPhoto;
@end

@implementation GAGridViewController

- (instancetype)initWithLibrary:(GAPhotoLibrary *)library {
  UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
  layout.minimumInteritemSpacing = kSpacing;
  layout.minimumLineSpacing = kSpacing;
  layout.headerReferenceSize = CGSizeMake(0, 56);
  layout.sectionInsetReference = UICollectionViewFlowLayoutSectionInsetFromSafeArea;
  if ((self = [super initWithCollectionViewLayout:layout])) {
    _library = library;
    self.title = @"Gallery";
  }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.collectionView.backgroundColor = UIColor.systemBackgroundColor;
  self.collectionView.prefetchDataSource = self;
  self.collectionView.accessibilityIdentifier = @"grid";
  [self.collectionView registerClass:GAPhotoCell.class forCellWithReuseIdentifier:GAPhotoCell.reuseIdentifier];
  [self.collectionView registerClass:GAAlbumHeader.class
          forSupplementaryViewOfKind:UICollectionElementKindSectionHeader
                 withReuseIdentifier:GAAlbumHeader.reuseIdentifier];
}

- (CGFloat)sideForWidth:(CGFloat)width {
  NSInteger columns = width > 600 ? 6 : 3;
  return floor((width - kSpacing * (columns - 1)) / columns);
}

- (void)viewWillLayoutSubviews {
  [super viewWillLayoutSubviews];
  UICollectionViewFlowLayout *layout = (UICollectionViewFlowLayout *)self.collectionViewLayout;
  CGFloat width = CGRectGetWidth(UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets));
  CGFloat side = [self sideForWidth:width];
  if (side > 0 && side != layout.itemSize.width) {
    layout.itemSize = CGSizeMake(side, side);
  }
  if (!self.loader && side > 0) {
    self.loader = [[GAImageLoader alloc] initWithThumbnailSide:side scale:UIScreen.mainScreen.scale];
  }
}

- (GAPhoto *)photoAtIndexPath:(NSIndexPath *)indexPath {
  return self.library.albums[(NSUInteger)indexPath.section].photos[(NSUInteger)indexPath.item];
}

#pragma mark - Data source

- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)collectionView {
  return (NSInteger)self.library.albums.count;
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
  return (NSInteger)self.library.albums[(NSUInteger)section].photos.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView
                  cellForItemAtIndexPath:(NSIndexPath *)indexPath {
  GAPhotoCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:GAPhotoCell.reuseIdentifier
                                                                forIndexPath:indexPath];
  GAPhoto *photo = [self photoAtIndexPath:indexPath];
  cell.accessibilityLabel = photo.title;
  UIImage *cached = [self.loader cachedThumbnailOfPhoto:photo];
  if (cached) {
    [cell setImage:cached animated:NO];
    return cell;
  }
  cell.photoIdentifier = photo.identifier;
  __weak GAPhotoCell *weakCell = cell;
  [self.loader loadThumbnailOfPhoto:photo handler:^(GAPhoto *loaded, UIImage *image) {
    // The cell may show another photo by now.
    if ([weakCell.photoIdentifier isEqualToString:loaded.identifier]) {
      [weakCell setImage:image animated:YES];
    }
  }];
  return cell;
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView
           viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)indexPath {
  GAAlbumHeader *header = [collectionView dequeueReusableSupplementaryViewOfKind:kind
                                                             withReuseIdentifier:GAAlbumHeader.reuseIdentifier
                                                                    forIndexPath:indexPath];
  GAAlbum *album = self.library.albums[(NSUInteger)indexPath.section];
  header.titleLabel.text = album.title;
  header.countLabel.text = [NSString stringWithFormat:@"%lu photos", (unsigned long)album.photos.count];
  return header;
}

- (void)collectionView:(UICollectionView *)collectionView prefetchItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
  for (NSIndexPath *path in indexPaths) [self.loader loadThumbnailOfPhoto:[self photoAtIndexPath:path] handler:nil];
}

- (void)collectionView:(UICollectionView *)collectionView
    cancelPrefetchingForItemsAtIndexPaths:(NSArray<NSIndexPath *> *)indexPaths {
  for (NSIndexPath *path in indexPaths) [self.loader cancelThumbnailOfPhoto:[self photoAtIndexPath:path]];
}

#pragma mark - Opening a photo

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
  self.openPhoto = [self photoAtIndexPath:indexPath];
  GAPagerViewController *pager = [[GAPagerViewController alloc] initWithPhotos:self.library.allPhotos
                                                                         first:self.openPhoto
                                                                        loader:self.loader];
  pager.pagerDelegate = self;
  [self.navigationController pushViewController:pager animated:YES];
}

- (void)pager:(GAPagerViewController *)pager didShowPhoto:(GAPhoto *)photo {
  self.openPhoto = photo;
}

- (CGRect)zoomTransitionFrameInView:(UIView *)view {
  NSIndexPath *path = self.openPhoto ? [self.library indexPathOfPhoto:self.openPhoto] : nil;
  if (!path) return CGRectNull;
  if (![self.collectionView.indexPathsForVisibleItems containsObject:path]) {
    [self.collectionView scrollToItemAtIndexPath:path atScrollPosition:UICollectionViewScrollPositionCenteredVertically animated:NO];
    [self.collectionView layoutIfNeeded];
  }
  UICollectionViewLayoutAttributes *attributes = [self.collectionView layoutAttributesForItemAtIndexPath:path];
  return attributes ? [self.collectionView convertRect:attributes.frame toView:view] : CGRectNull;
}

- (UIImage *)zoomTransitionImage {
  return self.openPhoto ? [self.loader cachedThumbnailOfPhoto:self.openPhoto] : nil;
}

- (void)setZoomTransitionImageHidden:(BOOL)hidden {
  NSIndexPath *path = self.openPhoto ? [self.library indexPathOfPhoto:self.openPhoto] : nil;
  if (path) [self.collectionView cellForItemAtIndexPath:path].hidden = hidden;
}

@end
