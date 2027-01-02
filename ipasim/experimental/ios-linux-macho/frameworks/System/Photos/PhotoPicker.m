// The pictures as a grid, and the two pickers that show it: PHPickerViewController here, UIImagePickerController in UIKit.
#import "Photos_Private.h"

@interface PHPickerConfiguration ()
- (BOOL)_apxNames;
@end
@interface PHPickerResult ()
- (instancetype)_apxInitWith:(PHAsset *)asset named:(BOOL)named __attribute__((objc_method_family(init)));
@end

@interface ApxPhotoCell : UICollectionViewCell
@property (nonatomic) UIImageView *picture;
@property (nonatomic) UILabel *mark, *length;
@property (nonatomic) NSString *shown;
@end
@implementation ApxPhotoCell
- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.contentView.backgroundColor = UIColor.secondarySystemBackgroundColor;
  self.contentView.clipsToBounds = YES;
  _picture = [[UIImageView alloc] initWithFrame:self.contentView.bounds];
  _picture.contentMode = UIViewContentModeScaleAspectFill;
  _picture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _mark = [[UILabel alloc] initWithFrame:CGRectMake(frame.size.width - 28, 4, 24, 24)];
  _mark.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
  _mark.textAlignment = NSTextAlignmentCenter;
  _mark.textColor = UIColor.whiteColor;
  _mark.font = [UIFont boldSystemFontOfSize:13];
  _mark.backgroundColor = UIColor.systemBlueColor;
  _mark.layer.cornerRadius = 12;
  _mark.clipsToBounds = YES;
  _length = [[UILabel alloc] initWithFrame:CGRectMake(4, frame.size.height - 20, frame.size.width - 8, 16)];
  _length.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleWidth;
  _length.textAlignment = NSTextAlignmentRight;
  _length.font = [UIFont systemFontOfSize:12];
  for (UIView *v in @[ _picture, _mark, _length ]) [self.contentView addSubview:v];
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitButton | UIAccessibilityTraitImage;
  return self;
}
@end

@interface ApxPhotoGrid () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@end
@implementation ApxPhotoGrid {
  UICollectionView *_grid;
  NSArray<PHAsset *> *_all;
  NSMutableArray<PHAsset *> *_picked;
  NSInteger _limit;
  void (^_changed)(void);
}
- (instancetype)initWithLimit:(NSInteger)limit chosen:(NSArray<NSString *> *)identifiers
                        takes:(BOOL (^)(PHAsset *))takes changed:(void (^)(void))changed {
  if (!(self = [super initWithFrame:CGRectMake(0, 0, 320, 480)])) return nil;
  _limit = limit;
  _changed = [changed copy];
  _picked = [NSMutableArray array];
  NSMutableArray *all = [NSMutableArray array];
  for (NSDictionary *r in ApxPhotos()[@"assets"].reverseObjectEnumerator) {
    PHAsset *a = [PHAsset _apxWith:r];
    if (!a.hidden && takes(a)) [all addObject:a];
  }
  _all = all;
  for (NSString *one in identifiers)
    for (PHAsset *a in all) if ([a.localIdentifier isEqual:one] && ![_picked containsObject:a]) [_picked addObject:a];
  if (!all.count) {
    UILabel *l = [[UILabel alloc] initWithFrame:self.bounds];
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    l.text = @"No Photos";
    l.textAlignment = NSTextAlignmentCenter;
    l.textColor = UIColor.secondaryLabelColor;
    [self addSubview:l];
    return self;
  }
  UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
  layout.minimumInteritemSpacing = layout.minimumLineSpacing = 2;
  _grid = [[UICollectionView alloc] initWithFrame:self.bounds collectionViewLayout:layout];
  _grid.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _grid.backgroundColor = UIColor.systemBackgroundColor;
  _grid.dataSource = self;
  _grid.delegate = self;
  [_grid registerClass:[ApxPhotoCell class] forCellWithReuseIdentifier:@"photo"];
  [self addSubview:_grid];
  return self;
}
- (BOOL)empty { return !_all.count; }
- (NSArray *)chosen { return [_picked copy]; }
- (NSInteger)collectionView:(UICollectionView *)view numberOfItemsInSection:(NSInteger)section { return (NSInteger)_all.count; }
- (CGSize)collectionView:(UICollectionView *)view layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
  CGFloat side = floor((view.bounds.size.width - 4) / 3);
  return CGSizeMake(side, side);
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)view cellForItemAtIndexPath:(NSIndexPath *)path {
  ApxPhotoCell *cell = [view dequeueReusableCellWithReuseIdentifier:@"photo" forIndexPath:path];
  PHAsset *a = _all[(NSUInteger)path.item];
  BOOL video = a.mediaType == PHAssetMediaTypeVideo;
  NSUInteger place = [_picked indexOfObject:a];
  cell.mark.hidden = place == NSNotFound;
  cell.mark.text = [NSString stringWithFormat:@"%lu", (unsigned long)place + 1];
  cell.length.hidden = !video;
  cell.length.text = video ? [NSString stringWithFormat:@"%d:%02d", (int)a.duration / 60, (int)a.duration % 60] : nil;
  cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", video ? @"Video" : @"Photo",
      [NSDateFormatter localizedStringFromDate:a.creationDate ?: [NSDate date] dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterShortStyle]];
  if ([cell.shown isEqual:a.localIdentifier]) return cell;
  cell.shown = a.localIdentifier;
  cell.picture.image = nil;
  CGFloat side = 140 * UIScreen.mainScreen.scale;
  [PHImageManager.defaultManager requestImageForAsset:a targetSize:CGSizeMake(side, side) contentMode:PHImageContentModeAspectFill
                                              options:nil resultHandler:^(UIImage *image, NSDictionary *info) {
    if ([cell.shown isEqual:a.localIdentifier]) cell.picture.image = image;
  }];
  return cell;
}
- (void)collectionView:(UICollectionView *)view didSelectItemAtIndexPath:(NSIndexPath *)path {
  PHAsset *a = _all[(NSUInteger)path.item];
  [view deselectItemAtIndexPath:path animated:NO];
  if ([_picked containsObject:a]) [_picked removeObject:a];
  else if (_limit == 1) [_picked setArray:@[ a ]];
  else if (_limit > 0 && (NSInteger)_picked.count >= _limit) return;
  else [_picked addObject:a];
  [view reloadData];
  _changed();
}
@end

// ---- The picker ----
@implementation PHPickerFilter {
  NSString *_name;
  PHAssetMediaType _type;  // what it takes, unless it is one of several
  NSArray<PHPickerFilter *> *_any;
}
- (BOOL)_apxTakes:(PHAsset *)asset {
  if (!_any) return asset.mediaType == _type;
  for (PHPickerFilter *f in _any) if ([f _apxTakes:asset]) return YES;
  return NO;
}
+ (PHPickerFilter *)_apxNamed:(NSString *)name type:(PHAssetMediaType)type {
  PHPickerFilter *f = [self new];
  f->_name = name;
  f->_type = type;
  return f;
}
+ (PHPickerFilter *)imagesFilter { return [self _apxNamed:@"images" type:PHAssetMediaTypeImage]; }
+ (PHPickerFilter *)videosFilter { return [self _apxNamed:@"videos" type:PHAssetMediaTypeVideo]; }
+ (PHPickerFilter *)livePhotosFilter { return [self _apxNamed:@"live photos" type:PHAssetMediaTypeUnknown]; }  // there are none
+ (PHPickerFilter *)anyFilterMatchingSubfilters:(NSArray *)filters {
  PHPickerFilter *f = [self _apxNamed:[[filters valueForKey:@"description"] componentsJoinedByString:@", "] type:PHAssetMediaTypeUnknown];
  f->_any = [filters copy];
  return f;
}
- (NSString *)description { return _name; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation PHPickerConfiguration {
  PHPhotoLibrary *_library;  // as documented only with it a result says which asset it is
}
- (instancetype)init {
  if ((self = [super init])) {
    _selectionLimit = 1;
    _preselectedAssetIdentifiers = @[];
  }
  return self;
}
- (instancetype)initWithPhotoLibrary:(PHPhotoLibrary *)library {
  if ((self = [self init])) _library = library;
  return self;
}
- (BOOL)_apxNames { return _library != nil; }
- (id)copyWithZone:(NSZone *)zone {
  PHPickerConfiguration *c = [PHPickerConfiguration new];
  c.preferredAssetRepresentationMode = _preferredAssetRepresentationMode;
  c.selectionLimit = _selectionLimit;
  c.filter = _filter;
  c.preselectedAssetIdentifiers = _preselectedAssetIdentifiers;
  c->_library = _library;
  return c;
}
@end
@implementation PHPickerResult
- (instancetype)_apxInitWith:(PHAsset *)asset named:(BOOL)named {
  if (!(self = [super init])) return nil;
  NSURL *url = [asset _apxURL];
  NSString *type = [asset _apxRecord][@"uti"];
  _assetIdentifier = named ? asset.localIdentifier : nil;
  _itemProvider = [NSItemProvider new];
  _itemProvider.suggestedName = [[asset _apxRecord][@"name"] stringByDeletingPathExtension];
  [_itemProvider registerFileRepresentationForTypeIdentifier:type fileOptions:0 visibility:NSItemProviderRepresentationVisibilityAll
                                                 loadHandler:^NSProgress *(void (^done)(NSURL *, BOOL, NSError *)) {
    done(url, NO, nil);
    return nil;
  }];
  return self;
}
@end
@implementation PHPickerViewController {
  ApxPhotoGrid *_grid;
  UIBarButtonItem *_add;
}
- (instancetype)initWithConfiguration:(PHPickerConfiguration *)configuration {
  if ((self = [super initWithNibName:nil bundle:nil])) _configuration = [configuration copy];
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak PHPickerViewController *weak = self;
  PHPickerFilter *filter = _configuration.filter;
  _grid = [[ApxPhotoGrid alloc] initWithLimit:_configuration.selectionLimit chosen:_configuration.preselectedAssetIdentifiers
                                        takes:^BOOL(PHAsset *a) { return !filter || [filter _apxTakes:a]; }
                                      changed:^{ [weak _apxChanged]; }];
  UINavigationItem *bar = ApxPlaceholder(self, @"Photos", @"Cancel", _grid, nil, ^{ [weak.delegate picker:weak didFinishPicking:@[]]; });
  if (_configuration.selectionLimit == 1 || _grid.empty) return;
  _add = [[UIBarButtonItem alloc] initWithTitle:@"Add" style:UIBarButtonItemStyleDone target:self action:@selector(_apxDone)];
  _add.enabled = _grid.chosen.count > 0;
  bar.rightBarButtonItem = _add;
}
- (void)_apxChanged {
  _add.enabled = _grid.chosen.count > 0 || _configuration.preselectedAssetIdentifiers.count > 0;
  if (_configuration.selectionLimit == 1) [self _apxDone];
}
- (void)_apxDone {
  NSMutableArray *results = [NSMutableArray array];
  for (PHAsset *a in _grid.chosen) [results addObject:[[PHPickerResult alloc] _apxInitWith:a named:[_configuration _apxNames]]];
  [_delegate picker:self didFinishPicking:results];
}
@end
