// Pages that curl.
#import "more.h"

@interface Leaf : UIViewController
@property (nonatomic) int number;
@end
@implementation Leaf
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = hue(_number * 0.23);
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 200, 160, 40)];
  l.text = [NSString stringWithFormat:@"leaf %d", _number];
  [self.view addSubview:l];
}
- (void)viewDidAppear:(BOOL)animated { [super viewDidAppear:animated]; say(@"leaf %d appears", _number); }
- (void)viewDidDisappear:(BOOL)animated { [super viewDidDisappear:animated]; say(@"leaf %d disappears", _number); }
@end

@interface BookPage : UIPageViewController <UIPageViewControllerDataSource, UIPageViewControllerDelegate>
@end
@implementation BookPage {
  BOOL _wide;
}
static Leaf *leaf(int n) {
  if (n < 0 || n > 5) return nil;
  Leaf *l = [Leaf new];
  l.number = n;
  return l;
}
- (instancetype)init { return [self initWithSpine:UIPageViewControllerSpineLocationMin]; }
- (instancetype)initWithSpine:(UIPageViewControllerSpineLocation)spine {
  self = [super initWithTransitionStyle:UIPageViewControllerTransitionStylePageCurl
                  navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                                options:@{ UIPageViewControllerOptionSpineLocationKey : @(spine) }];
  self.dataSource = self;
  self.delegate = self;
  [self set:0 forward:YES animated:NO];
  return self;
}
- (void)set:(int)n forward:(BOOL)forward animated:(BOOL)animated {
  NSArray *pages = self.spineLocation == UIPageViewControllerSpineLocationMid || _wide ? @[ leaf(n), leaf(n + 1) ] : @[ leaf(n) ];
  [self setViewControllers:pages direction:forward ? UIPageViewControllerNavigationDirectionForward : UIPageViewControllerNavigationDirectionReverse
                  animated:animated completion:^(BOOL finished) { say(@"set %d", n); }];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UIButton *b = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:@"Turn" image:nil identifier:nil handler:^(UIAction *a) {
    [self set:4 forward:YES animated:YES];
  }]];
  b.frame = CGRectMake(150, 500, 80, 40);
  [self.view addSubview:b];
}
- (UIViewController *)pageViewController:(UIPageViewController *)p viewControllerBeforeViewController:(Leaf *)l { return leaf(l.number - 1); }
- (UIViewController *)pageViewController:(UIPageViewController *)p viewControllerAfterViewController:(Leaf *)l { return leaf(l.number + 1); }
static NSString *numbers(NSArray *a) { return [[a valueForKey:@"number"] componentsJoinedByString:@" "]; }
- (void)pageViewController:(UIPageViewController *)p willTransitionToViewControllers:(NSArray *)to { say(@"will %@", numbers(to)); }
- (void)pageViewController:(UIPageViewController *)p didFinishAnimating:(BOOL)f previousViewControllers:(NSArray *)before transitionCompleted:(BOOL)done {
  say(@"did %d from %@ now %@ children %d", done, numbers(before), numbers(p.viewControllers), (int)p.childViewControllers.count);
}
- (UIPageViewControllerSpineLocation)pageViewController:(UIPageViewController *)p spineLocationForInterfaceOrientation:(UIInterfaceOrientation)to {
  _wide = UIInterfaceOrientationIsLandscape(to);
  int n = [self.viewControllers[0] number];
  if (_wide) [self set:n / 2 * 2 forward:YES animated:NO];
  self.doubleSided = _wide;
  return _wide ? UIPageViewControllerSpineLocationMid : UIPageViewControllerSpineLocationMin;
}
@end

@interface CurlPage : Page
@end
@implementation CurlPage {
  __weak UIViewController *_under;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(50, 100, 200, 300)];
  v.backgroundColor = UIColor.redColor;
  [self.view addSubview:v];
  void (^curl)(UIViewAnimationOptions, UIColor *) = ^(UIViewAnimationOptions how, UIColor *to) {
    [UIView transitionWithView:v duration:1 options:how | UIViewAnimationOptionCurveLinear animations:^{ v.backgroundColor = to; }
                    completion:^(BOOL finished) { say(@"curled"); }];
  };
  [self button:@"Up" at:CGRectMake(20, 500, 80, 40) does:^{ curl(UIViewAnimationOptionTransitionCurlUp, UIColor.blueColor); }];
  [self button:@"Down" at:CGRectMake(120, 500, 80, 40) does:^{ curl(UIViewAnimationOptionTransitionCurlDown, UIColor.greenColor); }];
  [self button:@"Partly" at:CGRectMake(220, 500, 80, 40) does:^{
    UIViewController *under = [UIViewController new];
    under.view.backgroundColor = UIColor.yellowColor;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 600, 200, 40)];
    l.text = @"beneath";
    [under.view addSubview:l];
    under.modalPresentationStyle = UIModalPresentationFullScreen;
    under.modalTransitionStyle = UIModalTransitionStylePartialCurl;
    self->_under = under;
    [self presentViewController:under animated:YES completion:^{ say(@"curled"); }];
  }];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  say(@"curl page appears");
  after(1, ^{ say(@"beneath it %d", self->_under != nil); });
}
@end
