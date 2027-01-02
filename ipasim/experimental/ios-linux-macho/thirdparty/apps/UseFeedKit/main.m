// A news feed of the kind that many apps start with: pull to refresh, endless loading, a carousel of banners that never
// ends, a strip of channels, an empty state, toasts and progress. The banners come over HTTP.
@import UIKit;
#import <HMSegmentedControl/HMSegmentedControl.h>
#import <MJRefresh/MJRefresh.h>
#import <SDCycleScrollView/SDCycleScrollView.h>
#import <SVProgressHUD/SVProgressHUD.h>
#import <Toast/UIView+Toast.h>

static NSString *base;

#define EVENT(...) NSLog(@"ev: %@", [NSString stringWithFormat:__VA_ARGS__])

// ---- The feed ----

@interface Feed : UITableViewController <SDCycleScrollViewDelegate>
@end
@implementation Feed {
  NSMutableArray<NSString *> *_rows;
  HMSegmentedControl *_channels;
  SDCycleScrollView *_banners;
  int _refreshes;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Feed";
  self.navigationItem.rightBarButtonItems = @[
    [[UIBarButtonItem alloc] initWithTitle:@"HUD" style:UIBarButtonItemStylePlain target:self action:@selector(hud)],
    [[UIBarButtonItem alloc] initWithTitle:@"Strips"
                                     style:UIBarButtonItemStylePlain
                                    target:self
                                    action:@selector(strips)]
  ];
  _rows = [NSMutableArray array];
  [self more:12];

  _banners = [SDCycleScrollView cycleScrollViewWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 180)
                                                delegate:self
                                        placeholderImage:nil];
  _banners.imageURLStringsGroup = @[
    [base stringByAppendingString:@"/0.png"], [base stringByAppendingString:@"/1.png"],
    [base stringByAppendingString:@"/2.png"]
  ];
  _banners.titlesGroup = @[ @"Banner zero", @"Banner one", @"Banner two" ];
  _banners.pageControlAliment = SDCycleScrollViewPageContolAlimentRight;
  _banners.currentPageDotColor = UIColor.yellowColor;
  _banners.autoScroll = NO;
  _banners.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  self.tableView.tableHeaderView = _banners;

  _channels = [[HMSegmentedControl alloc]
      initWithSectionTitles:@[ @"News", @"Weather", @"Sports", @"Politics", @"Science", @"Nothing yet", @"Travel" ]];
  _channels.segmentWidthStyle = HMSegmentedControlSegmentWidthStyleDynamic;
  _channels.segmentEdgeInset = UIEdgeInsetsMake(0, 12, 0, 12);
  _channels.selectionStyle = HMSegmentedControlSelectionStyleFullWidthStripe;
  _channels.selectionIndicatorLocation = HMSegmentedControlSelectionIndicatorLocationBottom;
  _channels.selectionIndicatorHeight = 3;
  _channels.selectionIndicatorColor = UIColor.redColor;
  _channels.backgroundColor = UIColor.secondarySystemBackgroundColor;
  _channels.titleTextAttributes =
      @{NSForegroundColorAttributeName : UIColor.labelColor, NSFontAttributeName : [UIFont systemFontOfSize:15]};
  _channels.selectedTitleTextAttributes = @{NSForegroundColorAttributeName : UIColor.redColor};
  _channels.frame = CGRectMake(0, 0, self.view.bounds.size.width, 44);
  [_channels addTarget:self action:@selector(channel:) forControlEvents:UIControlEventValueChanged];

  __weak Feed *weak = self;
  self.tableView.mj_header = [MJRefreshNormalHeader headerWithRefreshingBlock:^{
    EVENT(@"refresh");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(),
                   ^{ [weak refreshed]; });
  }];
  self.tableView.mj_footer = [MJRefreshAutoNormalFooter footerWithRefreshingBlock:^{
    EVENT(@"more");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ [weak loaded]; });
  }];
}
- (void)more:(int)n {
  for (int i = 0; i < n; i++) [_rows addObject:[NSString stringWithFormat:@"Story %d", (int)_rows.count]];
}
- (void)refreshed {
  [_rows removeAllObjects];
  [self more:12];
  _rows[0] = [NSString stringWithFormat:@"Refreshed %d", ++_refreshes];
  [self.tableView reloadData];
  [self.tableView.mj_header endRefreshing];
  [self.tableView.mj_footer resetNoMoreData];
}
- (void)loaded {
  [self more:12];
  [self.tableView reloadData];
  if (_rows.count >= 36)
    [self.tableView.mj_footer endRefreshingWithNoMoreData];
  else
    [self.tableView.mj_footer endRefreshing];
}
- (void)channel:(HMSegmentedControl *)c {
  EVENT(@"channel %d", (int)c.selectedSegmentIndex);
  BOOL nothing = c.selectedSegmentIndex == 5;
  if (nothing) {
    [_rows removeAllObjects];
    UILabel *empty = [UILabel new];
    empty.text = @"Nothing here yet";
    empty.textAlignment = NSTextAlignmentCenter;
    self.tableView.backgroundView = empty;
  } else {
    if (!_rows.count) [self more:12];
    self.tableView.backgroundView = nil;
  }
  self.tableView.mj_footer.hidden = nothing;
  [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
  return _rows.count;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"row"]
                           ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                     reuseIdentifier:@"row"];
  c.textLabel.text = _rows[p.row];
  c.detailTextLabel.text = @"One line about it";
  return c;
}
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s {
  return 44;
}
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s {
  return _channels;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
  [t deselectRowAtIndexPath:p animated:YES];
  if (p.row % 3 == 0)
    [self.navigationController.view makeToast:[@"You chose " stringByAppendingString:_rows[p.row]]];
  else if (p.row % 3 == 1)
    [self.navigationController.view makeToast:@"It opens in a moment, once all of it is here"
                                     duration:1
                                     position:CSToastPositionTop
                                        title:_rows[p.row]
                                        image:[UIImage systemImageNamed:@"star.fill"]
                                        style:nil
                                   completion:^(BOOL tapped) { EVENT(@"toast gone %d", tapped); }];
  else
    [self.navigationController.view makeToastActivity:CSToastPositionCenter];
}
- (void)cycleScrollView:(SDCycleScrollView *)v didSelectItemAtIndex:(NSInteger)i {
  EVENT(@"banner %d", (int)i);
}
- (void)cycleScrollView:(SDCycleScrollView *)v didScrollToIndex:(NSInteger)i {
  EVENT(@"at banner %d", (int)i);
}
- (void)strips {
  [self.navigationController pushViewController:[NSClassFromString(@"Strips") new] animated:YES];
}
- (void)hud {
  [self.navigationController pushViewController:[NSClassFromString(@"Hud") new] animated:YES];
}
@end

// ---- Strips of every style, and banners that move by themselves ----

@interface Strips : UIViewController
@end
@implementation Strips
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Strips";
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  double y = 110;
  for (int i = 0; i < 6; i++) {
    HMSegmentedControl *c;
    if (i == 4 || i == 5) {
      NSMutableArray *plain = [NSMutableArray array], *chosen = [NSMutableArray array];
      for (NSString *name in @[ @"star", @"heart", @"bell" ]) {
        [plain addObject:[UIImage systemImageNamed:name]];
        [chosen addObject:[UIImage systemImageNamed:[name stringByAppendingString:@".fill"]]];
      }
      c = i == 4 ? [[HMSegmentedControl alloc] initWithSectionImages:plain sectionSelectedImages:chosen]
                 : [[HMSegmentedControl alloc] initWithSectionImages:plain
                                               sectionSelectedImages:chosen
                                                   titlesForSections:@[ @"Star", @"Heart", @"Bell" ]];
      c.imagePosition = HMSegmentedControlImagePositionAboveText;
    } else {
      c = [[HMSegmentedControl alloc] initWithSectionTitles:@[ @"One", @"Two", @"Three", @"Four" ]];
    }
    c.selectionStyle = i < 4 ? (HMSegmentedControlSelectionStyle)i : HMSegmentedControlSelectionStyleFullWidthStripe;
    c.selectionIndicatorLocation =
        i % 2 ? HMSegmentedControlSelectionIndicatorLocationTop : HMSegmentedControlSelectionIndicatorLocationBottom;
    if (i == 1) c.verticalDividerEnabled = YES, c.verticalDividerColor = UIColor.blackColor;
    if (i == 2) c.borderType = HMSegmentedControlBorderTypeTop | HMSegmentedControlBorderTypeBottom;
    if (i == 3)
      c.titleFormatter =
          ^NSAttributedString *(HMSegmentedControl *all, NSString *title, NSUInteger index, BOOL selected) {
            return [[NSAttributedString alloc]
                initWithString:title
                    attributes:@{NSForegroundColorAttributeName : selected ? UIColor.purpleColor : UIColor.grayColor}];
          };
    c.frame = CGRectMake(0, y, self.view.bounds.size.width, i == 5 ? 60 : 44);
    c.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    c.indexChangeBlock = ^(NSUInteger index) { EVENT(@"strip %d: %d", i, (int)index); };
    [self.view addSubview:c];
    y += i == 5 ? 70 : 54;
  }
  SDCycleScrollView *moving =
      [SDCycleScrollView cycleScrollViewWithFrame:CGRectMake(20, y, self.view.bounds.size.width - 40, 60)
                                         delegate:nil
                                 placeholderImage:nil];
  moving.onlyDisplayText = YES;
  moving.scrollDirection = UICollectionViewScrollDirectionVertical;
  moving.titlesGroup = @[ @"First headline", @"Second headline", @"Third headline" ];
  moving.autoScrollTimeInterval = 1;
  __block int moves = 0;
  moving.itemDidScrollOperationBlock = ^(NSInteger i) {
    if (moves++ < 40) EVENT(@"headline %d", (int)i);
  };
  [self.view addSubview:moving];
}
@end

// ---- Progress ----

@interface Hud : UITableViewController
@end
@implementation Hud {
  NSTimer *_timer;
}
static NSString *const kHud[] = {@"Loading", @"Success", @"Info", @"Failure", @"Progress", @"Dark, dimmed"};
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"HUD";
  for (NSNotificationName name in @[
         SVProgressHUDDidAppearNotification, SVProgressHUDDidDisappearNotification,
         SVProgressHUDDidReceiveTouchEventNotification
       ])
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(told:) name:name object:nil];
}
- (void)told:(NSNotification *)n {
  EVENT(@"%@ %@", [n.name substringWithRange:NSMakeRange(13, n.name.length - 25)],
        n.userInfo[SVProgressHUDStatusUserInfoKey]);
  if ([n.name isEqualToString:SVProgressHUDDidReceiveTouchEventNotification]) [SVProgressHUD dismiss];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
  return 6;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = kHud[p.row];
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
  [t deselectRowAtIndexPath:p animated:YES];
  [SVProgressHUD setDefaultStyle:p.row == 5 ? SVProgressHUDStyleDark : SVProgressHUDStyleLight];
  [SVProgressHUD setDefaultMaskType:p.row == 5 ? SVProgressHUDMaskTypeGradient : SVProgressHUDMaskTypeNone];
  __block float done = 0;
  switch (p.row) {
    case 0:
    case 5:
      return [SVProgressHUD showWithStatus:p.row ? @"In the dark" : @"One moment"];
    case 1:
      return [SVProgressHUD showSuccessWithStatus:@"All is well"];
    case 2:
      return [SVProgressHUD showInfoWithStatus:@"By the way"];
    case 3:
      return [SVProgressHUD showErrorWithStatus:@"That went wrong"];
    default:
      [SVProgressHUD showProgress:0 status:@"0 of 4"];
      _timer =
          [NSTimer scheduledTimerWithTimeInterval:1
                                          repeats:YES
                                            block:^(NSTimer *timer) {
                                              done += 0.25;
                                              if (done > 1) return [timer invalidate], [SVProgressHUD dismiss];
                                              [SVProgressHUD
                                                  showProgress:done
                                                        status:[NSString stringWithFormat:@"%d of 4", (int)(done * 4)]];
                                            }];
  }
}
@end

@interface App : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation App
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  base = NSProcessInfo.processInfo.environment[@"FEED"] ?: @"";
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[Feed new]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([App class]));
  }
}
