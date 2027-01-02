// An app around a menu behind its screens (SWRevealViewController): a carousel in three dimensions, a calendar that
// folds to a week, and a screen with a drawer on either side (MMDrawerController). PureLayout places what is on them.
@import UIKit;
#import <FSCalendar/FSCalendar.h>
#import <MMDrawerController/MMDrawerController.h>
#import <MMDrawerController/MMDrawerVisualState.h>
#import <MMDrawerController/UIViewController+MMDrawerController.h>
#import <PureLayout/PureLayout.h>
#import <SWRevealViewController/SWRevealViewController.h>
#import <iCarousel/iCarousel.h>

#define EVENT(...) NSLog(@"ev: %@", [NSString stringWithFormat:__VA_ARGS__])

static UILabel *label(NSString *text, UIView *in) {
  UILabel *l = [UILabel newAutoLayoutView];
  l.text = text;
  l.textAlignment = NSTextAlignmentCenter;
  [in addSubview:l];
  return l;
}

// ---- A carousel of every type ----

@interface Cards : UIViewController <iCarouselDataSource, iCarouselDelegate>
@end
@implementation Cards {
  iCarousel *_carousel;
  UILabel *_current;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Cards";
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _carousel = [iCarousel newAutoLayoutView];
  _carousel.type = iCarouselTypeCoverFlow2;
  _carousel.dataSource = self;
  _carousel.delegate = self;
  _carousel.clipsToBounds = YES;
  [self.view addSubview:_carousel];
  [_carousel autoPinEdgesToSuperviewSafeAreaWithInsets:UIEdgeInsetsMake(20, 0, 0, 0) excludingEdge:ALEdgeBottom];
  [_carousel autoSetDimension:ALDimensionHeight toSize:300];
  _current = label(@"Card 0", self.view);
  [_current autoPinEdge:ALEdgeTop toEdge:ALEdgeBottom ofView:_carousel withOffset:10];
  [_current autoAlignAxisToSuperviewAxis:ALAxisVertical];
  NSArray *names = @[ @"Line", @"Ring", @"Drum", @"Wheel", @"Flow", @"Time" ];
  UISegmentedControl *types = [[UISegmentedControl alloc] initWithItems:names];
  types.selectedSegmentIndex = 4;
  [types addTarget:self action:@selector(type:) forControlEvents:UIControlEventValueChanged];
  [self.view addSubview:types];
  [types autoPinEdge:ALEdgeTop toEdge:ALEdgeBottom ofView:_current withOffset:20];
  [types autoPinEdgeToSuperviewEdge:ALEdgeLeft withInset:10];
  [types autoPinEdgeToSuperviewEdge:ALEdgeRight withInset:10];
  UIButton *drop = [UIButton buttonWithType:UIButtonTypeSystem], *add = [UIButton buttonWithType:UIButtonTypeSystem];
  [drop setTitle:@"Take away" forState:UIControlStateNormal];
  [add setTitle:@"Go to 7" forState:UIControlStateNormal];
  [drop addTarget:self action:@selector(drop) forControlEvents:UIControlEventTouchUpInside];
  [add addTarget:self action:@selector(seven) forControlEvents:UIControlEventTouchUpInside];
  for (UIView *v in @[ drop, add ]) {
    [self.view addSubview:v];
    [v autoPinEdge:ALEdgeTop toEdge:ALEdgeBottom ofView:types withOffset:20];
  }
  [@[ drop, add ] autoDistributeViewsAlongAxis:ALAxisHorizontal alignedTo:ALAttributeTop withFixedSpacing:10];
}
static NSInteger _count = 12;
- (void)type:(UISegmentedControl *)s {
  static const iCarouselType types[] = {iCarouselTypeLinear, iCarouselTypeRotary,     iCarouselTypeCylinder,
                                        iCarouselTypeWheel,  iCarouselTypeCoverFlow2, iCarouselTypeTimeMachine};
  [UIView animateWithDuration:0.3 animations:^{ self->_carousel.type = types[s.selectedSegmentIndex]; }];
}
- (void)drop {
  NSInteger i = _carousel.currentItemIndex;
  _count--;
  [_carousel removeItemAtIndex:i animated:YES];
}
- (void)seven {
  [_carousel scrollToItemAtIndex:7 animated:YES];
}
- (NSInteger)numberOfItemsInCarousel:(iCarousel *)c {
  return _count;
}
- (UIView *)carousel:(iCarousel *)c viewForItemAtIndex:(NSInteger)i reusingView:(UIView *)view {
  UILabel *l = (UILabel *)view;
  if (!l) {
    l = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 160, 200)];
    l.textAlignment = NSTextAlignmentCenter;
    l.font = [UIFont boldSystemFontOfSize:60];
    l.textColor = UIColor.whiteColor;
    l.layer.borderColor = UIColor.whiteColor.CGColor;
    l.layer.borderWidth = 4;
  }
  l.text = [NSString stringWithFormat:@"%d", (int)i];
  l.backgroundColor = [UIColor colorWithHue:i / 12.0 saturation:0.7 brightness:0.8 alpha:1];
  return l;
}
- (CGFloat)carousel:(iCarousel *)c valueForOption:(iCarouselOption)option withDefault:(CGFloat)value {
  return option == iCarouselOptionSpacing ? value * 1.05 : value;
}
- (void)carouselCurrentItemIndexDidChange:(iCarousel *)c {
  _current.text = [NSString stringWithFormat:@"Card %d", (int)c.currentItemIndex];
}
- (void)carousel:(iCarousel *)c didSelectItemAtIndex:(NSInteger)i {
  EVENT(@"card %d", (int)i);
}
- (void)carouselDidEndScrollingAnimation:(iCarousel *)c {
  EVENT(@"rests at %g", c.scrollOffset);
}
@end

// ---- A calendar above the list of its day ----

@interface Days : UIViewController <FSCalendarDataSource,
                                    FSCalendarDelegate,
                                    FSCalendarDelegateAppearance,
                                    UITableViewDataSource,
                                    UIGestureRecognizerDelegate>
@end
@implementation Days {
  FSCalendar *_calendar;
  UITableView *_list;
  NSLayoutConstraint *_height;
  UIPanGestureRecognizer *_fold;
  NSDateFormatter *_format;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Days";
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _format = [NSDateFormatter new];
  _format.dateFormat = @"yyyy-MM-dd";
  _calendar = [FSCalendar newAutoLayoutView];
  _calendar.dataSource = self;
  _calendar.delegate = self;
  _calendar.today = [_format dateFromString:@"2024-03-14"];
  _calendar.allowsMultipleSelection = NO;
  _calendar.appearance.titleDefaultColor = UIColor.labelColor;
  [self.view addSubview:_calendar];
  [_calendar autoPinEdgesToSuperviewSafeAreaWithInsets:UIEdgeInsetsZero excludingEdge:ALEdgeBottom];
  _height = [_calendar autoSetDimension:ALDimensionHeight toSize:300];
  _list = [[UITableView alloc] initForAutoLayout];
  _list.dataSource = self;
  [self.view addSubview:_list];
  [_list autoPinEdge:ALEdgeTop toEdge:ALEdgeBottom ofView:_calendar];
  [_list autoPinEdgesToSuperviewEdgesWithInsets:UIEdgeInsetsZero excludingEdge:ALEdgeTop];
  _fold = [[UIPanGestureRecognizer alloc] initWithTarget:_calendar action:@selector(handleScopeGesture:)];
  _fold.delegate = self;
  [self.view addGestureRecognizer:_fold];
  [_list.panGestureRecognizer requireGestureRecognizerToFail:_fold];
  [_calendar selectDate:[_format dateFromString:@"2024-03-20"]];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Fold"
                                                                            style:UIBarButtonItemStylePlain
                                                                           target:self
                                                                           action:@selector(fold)];
}
- (void)fold {
  [_calendar setScope:_calendar.scope == FSCalendarScopeMonth ? FSCalendarScopeWeek : FSCalendarScopeMonth
             animated:YES];
}
- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)g {
  if (_list.contentOffset.y > -_list.contentInset.top) return NO;
  double v = [g velocityInView:self.view].y;
  return _calendar.scope == FSCalendarScopeMonth ? v < 0 : v > 0;
}
- (void)calendar:(FSCalendar *)c boundingRectWillChange:(CGRect)bounds animated:(BOOL)animated {
  _height.constant = CGRectGetHeight(bounds);
  [self.view layoutIfNeeded];
}
- (void)calendar:(FSCalendar *)c didSelectDate:(NSDate *)date atMonthPosition:(FSCalendarMonthPosition)p {
  EVENT(@"day %@", [_format stringFromDate:date]);
  if (p != FSCalendarMonthPositionCurrent) [c setCurrentPage:date animated:YES];
  [_list reloadData];
}
- (void)calendarCurrentPageDidChange:(FSCalendar *)c {
  EVENT(@"page %@ %s", [_format stringFromDate:c.currentPage], c.scope == FSCalendarScopeWeek ? "week" : "month");
}
- (NSInteger)calendar:(FSCalendar *)c numberOfEventsForDate:(NSDate *)date {
  return [_format stringFromDate:date].integerValue
             ? [[_format stringFromDate:date] substringFromIndex:8].integerValue % 4
             : 0;
}
- (UIColor *)calendar:(FSCalendar *)c appearance:(FSCalendarAppearance *)a fillDefaultColorForDate:(NSDate *)date {
  return [[_format stringFromDate:date] isEqualToString:@"2024-03-05"] ? UIColor.greenColor : nil;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
  return 20;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c"]
                           ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"c"];
  c.textLabel.text =
      [NSString stringWithFormat:@"%@, %d:00", [_format stringFromDate:_calendar.selectedDate], (int)p.row + 1];
  return c;
}
@end

// ---- Drawers at both sides ----

@interface Side : UITableViewController
@property(copy, nonatomic) NSString *name;
@end
@implementation Side
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  EVENT(@"%@ comes", _name);
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  EVENT(@"%@ is gone", _name);
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
  return 5;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = [NSString stringWithFormat:@"%@ %d", _name, (int)p.row];
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
  UINavigationController *n = (UINavigationController *)self.mm_drawerController.centerViewController;
  n.topViewController.title = [NSString stringWithFormat:@"%@ %d", _name, (int)p.row];
  [self.mm_drawerController closeDrawerAnimated:YES completion:^(BOOL done) { EVENT(@"closed %d", done); }];
}
@end

static MMDrawerController *drawers(id target, SEL close) {
  UIViewController *middle = [UIViewController new];
  middle.title = @"Middle";
  middle.view.backgroundColor = UIColor.systemTealColor;
  middle.navigationItem.leftBarButtonItem =
      [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:target action:close];
  Side *left = [Side new], *right = [Side new];
  left.name = @"Left";
  right.name = @"Right";
  MMDrawerController *d = [[MMDrawerController alloc]
      initWithCenterViewController:[[UINavigationController alloc] initWithRootViewController:middle]
          leftDrawerViewController:left
         rightDrawerViewController:right];
  d.maximumLeftDrawerWidth = 240;
  d.maximumRightDrawerWidth = 200;
  d.openDrawerGestureModeMask = MMOpenDrawerGestureModeAll;
  d.closeDrawerGestureModeMask = MMCloseDrawerGestureModeAll;
  d.modalPresentationStyle = UIModalPresentationFullScreen;
  [d setDrawerVisualStateBlock:^(MMDrawerController *c, MMDrawerSide side, CGFloat shown) {
    (side == MMDrawerSideLeft ? [MMDrawerVisualState swingingDoorVisualStateBlock]
                              : [MMDrawerVisualState parallaxVisualStateBlockWithParallaxFactor:2])(c, side, shown);
  }];
  return d;
}

// ---- The menu behind all that ----

@interface Menu : UITableViewController <SWRevealViewControllerDelegate>
@end
@implementation Menu
static NSString *const kMenu[] = {@"Cards", @"Days", @"Drawers"};
+ (UINavigationController *)front:(int)n {
  UIViewController *c = n ? [Days new] : [Cards new];
  return [[UINavigationController alloc] initWithRootViewController:c];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
  return 3;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = [@"To " stringByAppendingString:kMenu[p.row]];
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
  [t deselectRowAtIndexPath:p animated:YES];
  if (p.row == 2) return [self presentViewController:drawers(self, @selector(close)) animated:YES completion:nil];
  [self.revealViewController pushFrontViewController:[self dressed:[Menu front:(int)p.row]] animated:YES];
}
- (void)close {
  [self dismissViewControllerAnimated:YES completion:^{ EVENT(@"back"); }];
}
- (UINavigationController *)dressed:
    (UINavigationController *)n {  // with the button that opens the menu, and a bar that is dragged to do it
  SWRevealViewController *r = self.revealViewController;
  n.topViewController.navigationItem.leftBarButtonItem =
      [[UIBarButtonItem alloc] initWithTitle:@"Menu"
                                       style:UIBarButtonItemStylePlain
                                      target:r
                                      action:@selector(revealToggle:)];
  [n.navigationBar addGestureRecognizer:r.panGestureRecognizer];
  return n;
}
- (void)revealController:(SWRevealViewController *)r didMoveToPosition:(FrontViewPosition)p {
  EVENT(@"menu %s", p == FrontViewPositionRight ? "open" : p == FrontViewPositionLeft ? "closed" : "elsewhere");
  [r.frontViewController.view removeGestureRecognizer:r.tapGestureRecognizer];
  if (p == FrontViewPositionRight) [r.frontViewController.view addGestureRecognizer:r.tapGestureRecognizer];
}
@end

@interface App : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation App
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  Menu *menu = [Menu new];
  UINavigationController *front = [Menu front:0];
  SWRevealViewController *r = [[SWRevealViewController alloc] initWithRearViewController:menu
                                                                     frontViewController:front];
  r.delegate = menu;
  (void)r.view;
  [menu dressed:front];
  self.window.rootViewController = r;
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([App class]));
  }
}
