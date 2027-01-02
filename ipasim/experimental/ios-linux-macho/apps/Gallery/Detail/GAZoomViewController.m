#import "GAZoomViewController.h"
#import "GAImageLoader.h"
#import "GAPhotoLibrary.h"

static const CGFloat kMaximumZoom = 4, kDoubleTapZoom = 2.5;

@interface GAZoomViewController () <UIScrollViewDelegate>
@property (nonatomic, strong) GAImageLoader *loader;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong, nullable) UIImage *original;
@end

@implementation GAZoomViewController {
  CGSize _laidOutFor;
}

- (instancetype)initWithPhoto:(GAPhoto *)photo loader:(GAImageLoader *)loader {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _photo = photo;
    _loader = loader;
  }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.scrollView = [[UIScrollView alloc] initWithFrame:self.view.bounds];
  self.scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  self.scrollView.delegate = self;
  self.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  self.scrollView.showsHorizontalScrollIndicator = NO;
  self.scrollView.showsVerticalScrollIndicator = NO;
  self.scrollView.decelerationRate = UIScrollViewDecelerationRateFast;
  [self.view addSubview:self.scrollView];

  // At its size in points, a pixel a point; the scroll view's zoom makes it fit.
  self.imageView = [[UIImageView alloc] initWithFrame:(CGRect){CGPointZero, self.photo.pixelSize}];
  self.imageView.isAccessibilityElement = YES;
  self.imageView.accessibilityLabel = self.photo.title;
  self.imageView.accessibilityIdentifier = @"photo";
  [self.scrollView addSubview:self.imageView];
  self.scrollView.contentSize = self.photo.pixelSize;

  self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
  self.spinner.center = self.view.center;
  self.spinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                                  UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
  [self.view addSubview:self.spinner];
  [self.spinner startAnimating];

  UITapGestureRecognizer *twice = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tappedTwice:)];
  twice.numberOfTapsRequired = 2;
  [self.scrollView addGestureRecognizer:twice];
  UITapGestureRecognizer *once = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tappedOnce:)];
  [once requireGestureRecognizerToFail:twice];
  [self.scrollView addGestureRecognizer:once];

  __weak __typeof(self) weakSelf = self;
  [self.loader loadImageOfPhoto:self.photo handler:^(GAPhoto *photo, UIImage *image) {
    weakSelf.original = image;
    [weakSelf applyFilter];
  }];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGSize size = self.scrollView.bounds.size;
  if (CGSizeEqualToSize(size, _laidOutFor) || size.width <= 0) return;
  _laidOutFor = size;
  CGFloat fit = MIN(size.width / self.photo.pixelSize.width, size.height / self.photo.pixelSize.height);
  self.scrollView.minimumZoomScale = fit;
  self.scrollView.maximumZoomScale = fit * kMaximumZoom;
  self.scrollView.zoomScale = fit;
  [self centerImage];
  [self.delegate zoomViewControllerDidZoom:self];
}

#pragma mark - Image

- (UIImage *)image {
  return self.imageView.image;
}

- (void)setFilter:(GAFilter)filter {
  if (_filter == filter) return;
  _filter = filter;
  if (self.original) [self applyFilter];
}

- (void)applyFilter {
  GAFilter filter = self.filter;
  UIImage *original = self.original;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    UIImage *result = [GAPixelFilter imageByApplyingFilter:filter toImage:original];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (filter != self.filter) return;  // another one was chosen meanwhile
      [self.spinner stopAnimating];
      self.imageView.image = result;
    });
  });
}

#pragma mark - Zoom

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
  return self.imageView;
}

- (void)scrollViewDidZoom:(UIScrollView *)scrollView {
  [self centerImage];
  [self.delegate zoomViewControllerDidZoom:self];
}

- (void)centerImage {
  CGSize content = self.scrollView.contentSize, room = self.scrollView.bounds.size;
  CGFloat x = MAX(0, (room.width - content.width) / 2), y = MAX(0, (room.height - content.height) / 2);
  self.scrollView.contentInset = UIEdgeInsetsMake(y, x, y, x);
}

- (CGFloat)relativeZoom {
  return self.scrollView && self.scrollView.minimumZoomScale > 0 ? self.scrollView.zoomScale / self.scrollView.minimumZoomScale : 1;
}

- (void)resetZoom {
  [self.scrollView setZoomScale:self.scrollView.minimumZoomScale animated:NO];
}

- (void)tappedOnce:(UITapGestureRecognizer *)tap {
  BOOL hide = !self.navigationController.navigationBarHidden;
  [self.navigationController setNavigationBarHidden:hide animated:YES];
  [self.navigationController setToolbarHidden:hide animated:YES];
}

- (void)tappedTwice:(UITapGestureRecognizer *)tap {
  if (self.relativeZoom > 1.01) {
    [self.scrollView setZoomScale:self.scrollView.minimumZoomScale animated:YES];
    return;
  }
  CGFloat scale = self.scrollView.minimumZoomScale * kDoubleTapZoom;
  CGPoint middle = [tap locationInView:self.imageView];
  CGSize size = CGSizeMake(self.scrollView.bounds.size.width / scale, self.scrollView.bounds.size.height / scale);
  [self.scrollView zoomToRect:(CGRect){{middle.x - size.width / 2, middle.y - size.height / 2}, size} animated:YES];
}

- (CGRect)imageFrameInView:(UIView *)view {
  [self.view layoutIfNeeded];
  return [self.imageView convertRect:self.imageView.bounds toView:view];
}

@end
