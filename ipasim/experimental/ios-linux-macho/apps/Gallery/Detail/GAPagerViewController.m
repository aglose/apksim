#import "GAPagerViewController.h"
#import "GAInfoViewController.h"
#import "GAPhotoLibrary.h"
#import "GAPixelFilter.h"
#import "GAZoomViewController.h"

@interface GAPagerViewController () <UIPageViewControllerDataSource, UIPageViewControllerDelegate, GAZoomViewControllerDelegate>
@property (nonatomic, copy) NSArray<GAPhoto *> *photos;
@property (nonatomic, strong) GAImageLoader *loader;
@property (nonatomic, strong) GAPhoto *photo;
@property (nonatomic, assign) GAFilter filter;  // for all pages, until the pager is closed
@property (nonatomic, strong) UIPageViewController *pages;
@property (nonatomic, strong) UILabel *zoomLabel;
@property (nonatomic, strong) UIBarButtonItem *filterItem;
@end

@implementation GAPagerViewController

- (instancetype)initWithPhotos:(NSArray<GAPhoto *> *)photos first:(GAPhoto *)first loader:(GAImageLoader *)loader {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _photos = [photos copy];
    _photo = first;
    _loader = loader;

    _zoomLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 160, 30)];
    _zoomLabel.textAlignment = NSTextAlignmentCenter;
    _zoomLabel.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
    _zoomLabel.accessibilityIdentifier = @"zoom";
    _filterItem = [[UIBarButtonItem alloc] initWithTitle:@"Filter" menu:[self filterMenu]];
    UIBarButtonItem *info = [[UIBarButtonItem alloc] initWithTitle:@"Info"
                                                             style:UIBarButtonItemStylePlain
                                                            target:self
                                                            action:@selector(showInfo:)];
    self.toolbarItems = @[
      _filterItem, [UIBarButtonItem flexibleSpaceItem], [[UIBarButtonItem alloc] initWithCustomView:_zoomLabel],
      [UIBarButtonItem flexibleSpaceItem], info
    ];
  }
  return self;
}

- (GAZoomViewController *)pageForPhoto:(GAPhoto *)photo {
  GAZoomViewController *page = [[GAZoomViewController alloc] initWithPhoto:photo loader:self.loader];
  page.filter = self.filter;
  page.delegate = self;
  return page;
}

- (GAZoomViewController *)currentPage {
  return (GAZoomViewController *)self.pages.viewControllers.firstObject;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  self.pages = [[UIPageViewController alloc]
      initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll
        navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                      options:@{UIPageViewControllerOptionInterPageSpacingKey : @20}];
  self.pages.dataSource = self;
  self.pages.delegate = self;
  [self.pages setViewControllers:@[ [self pageForPhoto:self.photo] ]
                       direction:UIPageViewControllerNavigationDirectionForward
                        animated:NO
                      completion:nil];
  [self addChildViewController:self.pages];
  self.pages.view.frame = self.view.bounds;
  self.pages.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:self.pages.view];
  [self.pages didMoveToParentViewController:self];
  [self showNumbers];
}

- (void)showNumbers {
  NSUInteger index = [self.photos indexOfObject:self.photo];
  self.title = self.photo.title;
  self.zoomLabel.text = [NSString stringWithFormat:@"%lu of %lu, %.0f %%", (unsigned long)index + 1,
                                                   (unsigned long)self.photos.count, self.currentPage.relativeZoom * 100];
}

#pragma mark - Pages

- (UIViewController *)pageAtOffset:(NSInteger)offset from:(UIViewController *)viewController {
  NSInteger index = (NSInteger)[self.photos indexOfObject:((GAZoomViewController *)viewController).photo] + offset;
  return index >= 0 && index < (NSInteger)self.photos.count ? [self pageForPhoto:self.photos[(NSUInteger)index]] : nil;
}

- (UIViewController *)pageViewController:(UIPageViewController *)pageViewController
      viewControllerBeforeViewController:(UIViewController *)viewController {
  return [self pageAtOffset:-1 from:viewController];
}

- (UIViewController *)pageViewController:(UIPageViewController *)pageViewController
       viewControllerAfterViewController:(UIViewController *)viewController {
  return [self pageAtOffset:1 from:viewController];
}

- (void)pageViewController:(UIPageViewController *)pageViewController
        didFinishAnimating:(BOOL)finished
   previousViewControllers:(NSArray<UIViewController *> *)previousViewControllers
       transitionCompleted:(BOOL)completed {
  if (!completed) return;
  for (GAZoomViewController *page in previousViewControllers) [page resetZoom];
  self.photo = self.currentPage.photo;
  [self showNumbers];
  [self.pagerDelegate pager:self didShowPhoto:self.photo];
}

- (void)zoomViewControllerDidZoom:(GAZoomViewController *)controller {
  if (controller == self.currentPage) [self showNumbers];
}

#pragma mark - Filter and info

- (UIMenu *)filterMenu {
  NSMutableArray<UIAction *> *actions = [NSMutableArray array];
  for (GAFilter filter = GAFilterNone; filter <= GAFilterBlur; filter++) {
    __weak __typeof(self) weakSelf = self;
    UIAction *action = [UIAction actionWithTitle:[GAPixelFilter nameOfFilter:filter]
                                           image:nil
                                      identifier:nil
                                         handler:^(__kindof UIAction *sender) { [weakSelf useFilter:filter]; }];
    action.state = filter == self.filter ? UIMenuElementStateOn : UIMenuElementStateOff;
    [actions addObject:action];
  }
  return [UIMenu menuWithTitle:@"Filter" image:nil identifier:nil options:UIMenuOptionsSingleSelection children:actions];
}

- (void)useFilter:(GAFilter)filter {
  self.filter = filter;
  self.filterItem.menu = [self filterMenu];
  self.currentPage.filter = filter;
  // The neighbours were made with the old filter: setting the page again makes the pager ask for them.
  [self.pages setViewControllers:@[ self.currentPage ]
                       direction:UIPageViewControllerNavigationDirectionForward
                        animated:NO
                      completion:nil];
}

- (void)showInfo:(id)sender {
  UIImage *image = self.currentPage.image;
  if (!image) return;
  GAInfoViewController *info = [[GAInfoViewController alloc] initWithPhoto:self.photo image:image filter:self.filter];
  UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:info];
  navigation.modalPresentationStyle = UIModalPresentationFormSheet;
  [self presentViewController:navigation animated:YES completion:nil];
}

#pragma mark - Transition

- (CGRect)zoomTransitionFrameInView:(UIView *)view {
  return [self.currentPage imageFrameInView:view];
}

- (UIImage *)zoomTransitionImage {
  return self.currentPage.image;
}

- (void)setZoomTransitionImageHidden:(BOOL)hidden {
  self.currentPage.view.hidden = hidden;
}

@end
