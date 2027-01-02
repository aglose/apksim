#import "Idioms.h"

// ---- A clear navigation bar that comes with scrolling ----

@implementation FadeViewController {
  UILabel *_header;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.edgesForExtendedLayout = UIRectEdgeAll;
  self.extendedLayoutIncludesOpaqueBars = YES;
  self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  self.tableView.rowHeight = 60;
  _header = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, SCREEN_WIDTH, 240)];
  _header.backgroundColor = RGB(60, 60, 160);
  _header.textColor = [UIColor whiteColor];
  _header.textAlignment = NSTextAlignmentCenter;
  _header.text = @"A picture under the bar";
  self.tableView.tableHeaderView = _header;
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (@available(iOS 15.0, *)) {
    UINavigationBarAppearance *clear = [UINavigationBarAppearance new];
    [clear configureWithTransparentBackground];
    self.navigationController.navigationBar.standardAppearance = clear;
    self.navigationController.navigationBar.scrollEdgeAppearance = clear;
  }
  [self.navigationController.navigationBar setBackgroundImage:[UIImage new] forBarMetrics:UIBarMetricsDefault];
  [self.navigationController.navigationBar setShadowImage:[UIImage new]];
  [self scrollViewDidScroll:self.tableView];
}
- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  self.navigationController.navigationBar.subviews.firstObject.alpha = 1;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 30; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"c"] ?:
      [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
  cell.textLabel.text = [NSString stringWithFormat:@"Row %ld", (long)indexPath.row];
  cell.detailTextLabel.text = @"below the picture";
  return cell;
}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
  CGFloat alpha = MIN(1, MAX(0, scrollView.contentOffset.y / 150));
  UIView *background = self.navigationController.navigationBar.subviews.firstObject;
  background.backgroundColor = kThemeColor;
  background.alpha = alpha;
  // The picture grows when it is pulled.
  if (scrollView.contentOffset.y < 0)
    _header.transform = CGAffineTransformMakeScale(1 - scrollView.contentOffset.y / 240, 1);
}
@end

// ---- Windows ----

@interface FloatingWindow : UIWindow
@end
@implementation FloatingWindow
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.windowLevel = UIWindowLevelAlert + 1;
    self.backgroundColor = [UIColor clearColor];
    self.rootViewController = [UIViewController new];
    self.rootViewController.view.backgroundColor = [UIColor clearColor];
    UIButton *ball = [UIButton buttonWithType:UIButtonTypeCustom];
    ball.frame = CGRectMake(SCREEN_WIDTH - 70, 400, 50, 50);
    ball.backgroundColor = RGB(0, 160, 90);
    ball.layer.cornerRadius = 25;
    ball.accessibilityLabel = @"Ball";
    [ball addTarget:self action:@selector(ballClick) forControlEvents:UIControlEventTouchUpInside];
    [ball addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    [self addSubview:ball];
  }
  return self;
}
- (void)ballClick { NSLog(@"ball tapped, key window is it: %d", [UIApplication sharedApplication].keyWindow == self); }
- (void)drag:(UIPanGestureRecognizer *)pan {
  CGPoint moved = [pan translationInView:self];
  pan.view.center = CGPointMake(pan.view.center.x + moved.x, pan.view.center.y + moved.y);
  [pan setTranslation:CGPointZero inView:self];
}
// Only the ball takes touches; the rest goes to the window below.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
  UIView *hit = [super hitTest:point withEvent:event];
  return hit == self || hit == self.rootViewController.view ? nil : hit;
}
@end

static void toast(NSString *text) {
  UIWindow *window = [UIApplication sharedApplication].windows.lastObject;
  UILabel *label = [UILabel new];
  label.text = text;
  label.textColor = [UIColor whiteColor];
  label.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.8];
  label.textAlignment = NSTextAlignmentCenter;
  label.layer.cornerRadius = 6;
  label.layer.masksToBounds = YES;
  CGSize size = [text boundingRectWithSize:CGSizeMake(260, 200) options:NSStringDrawingUsesLineFragmentOrigin
                                attributes:@{NSFontAttributeName : label.font} context:nil].size;
  label.bounds = CGRectMake(0, 0, size.width + 30, size.height + 20);
  label.center = CGPointMake(window.bounds.size.width / 2, window.bounds.size.height / 2);
  [window addSubview:label];
  [UIView animateWithDuration:0.5 delay:1.5 options:UIViewAnimationOptionCurveEaseIn animations:^{ label.alpha = 0; }
                   completion:^(BOOL finished) { [label removeFromSuperview]; }];
}

@interface LoginViewController : UIViewController
@end
@implementation LoginViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = RGB(240, 230, 200);
  UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
  button.frame = CGRectMake(40, 300, SCREEN_WIDTH - 80, 44);
  [button setTitle:@"Log in" forState:UIControlStateNormal];
  [button addTarget:self action:@selector(logIn) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:button];
}
- (void)logIn {
  UIWindow *window = [UIApplication sharedApplication].delegate.window;
  CATransition *transition = [CATransition animation];
  transition.type = @"cube";  // a private one, that old apps like
  transition.subtype = kCATransitionFromRight;
  transition.duration = 0.4;
  window.rootViewController = [IdiomTabBarController new];
  [window.layer addAnimation:transition forKey:nil];
}
@end

@implementation WindowsViewController {
  FloatingWindow *_floating;
  UILabel *_label;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor whiteColor];
  NSArray *titles = @[ @"Float", @"Sink", @"Toast", @"Cover", @"Log out", @"Turn", @"Turn back" ];
  for (NSUInteger i = 0; i < titles.count; i++) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = CGRectMake(20, 20 + 44 * i, 160, 40);
    [button setTitle:titles[i] forState:UIControlStateNormal];
    button.tag = i;
    [button addTarget:self action:@selector(click:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];
  }
  _label = [[UILabel alloc] initWithFrame:CGRectMake(20, 340, SCREEN_WIDTH - 40, 24)];
  _label.font = [UIFont systemFontOfSize:13];
  [self.view addSubview:_label];
  [self report];
}
- (void)report {
  UIApplication *app = [UIApplication sharedApplication];
  _label.text = [NSString stringWithFormat:@"windows %lu, key is the app's: %d", (unsigned long)app.windows.count,
                                           app.keyWindow == app.delegate.window];
}
- (void)click:(UIButton *)sender {
  switch (sender.tag) {
    case 0:
      _floating = [[FloatingWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
      _floating.hidden = NO;
      break;
    case 1:
      _floating.hidden = YES;
      _floating = nil;
      break;
    case 2: toast(@"Saved"); break;
    case 3: {
      UIView *cover = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
      cover.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.5];
      cover.accessibilityLabel = @"Cover";
      cover.isAccessibilityElement = YES;
      [cover addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(uncover:)]];
      [[UIApplication sharedApplication].keyWindow addSubview:cover];
      break;
    }
    case 4: {
      UIWindow *window = [UIApplication sharedApplication].delegate.window;
      [UIView transitionWithView:window duration:0.4 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        BOOL old = [UIView areAnimationsEnabled];
        [UIView setAnimationsEnabled:NO];
        window.rootViewController = [LoginViewController new];
        [UIView setAnimationsEnabled:old];
      } completion:nil];
      break;
    }
    case 5: [self turn:UIInterfaceOrientationLandscapeRight]; break;
    default: [self turn:UIInterfaceOrientationPortrait];
  }
  [self report];
}
- (void)turn:(UIInterfaceOrientation)orientation {
  [[UIDevice currentDevice] setValue:@(UIDeviceOrientationUnknown) forKey:@"orientation"];
  [[UIDevice currentDevice] setValue:@(orientation) forKey:@"orientation"];
  [UIViewController attemptRotationToDeviceOrientation];
}
- (void)uncover:(UITapGestureRecognizer *)tap {
  [UIView animateWithDuration:0.25
      animations:^{ tap.view.alpha = 0; }
      completion:^(BOOL finished) { [tap.view removeFromSuperview]; }];
}
@end

// ---- Fields ----

@implementation FieldsViewController {
  UITextView *_text;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor whiteColor];
  _text = [[UITextView alloc] initWithFrame:CGRectMake(20, 20, SCREEN_WIDTH - 40, 100)];
  _text.font = [UIFont systemFontOfSize:16];
  _text.layer.borderWidth = 1;
  _text.layer.borderColor = [UIColor lightGrayColor].CGColor;
  UILabel *placeholder = [[UILabel alloc] init];
  placeholder.text = @"Write something";
  placeholder.numberOfLines = 0;
  placeholder.textColor = [UIColor lightGrayColor];
  [placeholder sizeToFit];
  [_text addSubview:placeholder];
  placeholder.font = _text.font;
  [_text setValue:placeholder forKey:@"_placeholderLabel"];
  [self.view addSubview:_text];

  UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 140, SCREEN_WIDTH, 56)];
  bar.placeholder = @"Search it";
  bar.backgroundImage = [UIImage new];
  bar.showsCancelButton = YES;
  UITextField *field = [bar valueForKey:@"searchField"];
  field.backgroundColor = RGB(255, 240, 200);
  field.layer.cornerRadius = 14;
  field.layer.masksToBounds = YES;
  UIButton *cancel = [bar valueForKey:@"cancelButton"];
  [cancel setTitle:@"Enough" forState:UIControlStateNormal];
  [cancel setTitleColor:kThemeColor forState:UIControlStateNormal];
  cancel.enabled = YES;
  [self.view addSubview:bar];
  for (UIView *view in bar.subviews.firstObject.subviews)
    if ([view isKindOfClass:NSClassFromString(@"UISearchBarBackground")]) NSLog(@"found the search bar's background");

  UITextField *name = [[UITextField alloc] initWithFrame:CGRectMake(20, 210, SCREEN_WIDTH - 40, 36)];
  name.borderStyle = UITextBorderStyleRoundedRect;
  name.text = @"with a button";
  name.clearButtonMode = UITextFieldViewModeAlways;
  UIButton *clear = [name valueForKey:@"_clearButton"];
  [clear setImage:disc(kThemeColor, 14) forState:UIControlStateNormal];
  [self.view addSubview:name];

  UIButton *old = [UIButton buttonWithType:UIButtonTypeCustom];
  old.frame = CGRectMake(20, 270, 160, 60);
  [old setTitle:@"Photo" forState:UIControlStateNormal];
  [old setTitleColor:[UIColor darkGrayColor] forState:UIControlStateNormal];
  [old setImage:disc(RGB(0, 120, 200), 24) forState:UIControlStateNormal];
  // The picture above the title.
  CGSize title = old.titleLabel.intrinsicContentSize, image = old.imageView.image.size;
  old.imageEdgeInsets = UIEdgeInsetsMake(-title.height, 0, 0, -title.width);
  old.titleEdgeInsets = UIEdgeInsetsMake(0, -image.width, -image.height, 0);
  [self.view addSubview:old];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self.view endEditing:YES]; }
@end

// ---- Page dots with pictures ----

@implementation PagesViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = RGB(230, 230, 230);
  UIPageControl *dots = [[UIPageControl alloc] initWithFrame:CGRectMake(0, 60, SCREEN_WIDTH, 30)];
  dots.numberOfPages = 4;
  dots.currentPage = 1;
  [dots setValue:disc(RGB(0, 160, 90), 10) forKeyPath:@"_pageImage"];
  [dots setValue:disc(kThemeColor, 10) forKeyPath:@"_currentPageImage"];
  [self.view addSubview:dots];
  UIPageControl *more = [[UIPageControl alloc] initWithFrame:CGRectMake(0, 120, SCREEN_WIDTH, 30)];
  more.numberOfPages = 4;
  [more setValue:disc(RGB(0, 90, 200), 10) forKey:@"pageImage"];
  [more setValue:disc(kThemeColor, 10) forKey:@"currentPageImage"];
  [self.view addSubview:more];
}
@end
