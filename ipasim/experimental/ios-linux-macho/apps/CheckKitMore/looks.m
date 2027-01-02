// The focus of a keyboard, materials, badges, ticks, progress of pages, search suggestions, text items, large content.
#import "more.h"

@interface FocusPage : Page <UITableViewDataSource, UITableViewDelegate>
@end
@interface Spot : UIView
@end
@implementation Spot
- (BOOL)canBecomeFocused { return YES; }
- (void)didUpdateFocusInContext:(UIFocusUpdateContext *)context withAnimationCoordinator:(UIFocusAnimationCoordinator *)coordinator {
  if (context.nextFocusedView != self && context.previouslyFocusedView != self) return;
  UIColor *c = context.nextFocusedView == self ? UIColor.orangeColor : UIColor.grayColor;
  [coordinator addCoordinatedAnimations:^{ self.backgroundColor = c; } completion:^{ say(@"spot %ld animated", self.tag); }];
}
@end
@interface FocusCell : UITableViewCell
@end
@implementation FocusCell
- (void)didUpdateFocusInContext:(UIFocusUpdateContext *)context withAnimationCoordinator:(UIFocusAnimationCoordinator *)coordinator {
  [super didUpdateFocusInContext:context withAnimationCoordinator:coordinator];
  if (context.nextFocusedView == self) say(@"cell of %@ has it", self.textLabel.text);
}
@end
@implementation FocusPage {
  NSInteger _extra;  // rows that were put before the others
  UITableView *_table;
  NSMutableArray<Spot *> *_spots;
  UITextField *_field;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _table = [[UITableView alloc] initWithFrame:CGRectMake(20, 300, 300, 200)];
  _table.dataSource = self, _table.delegate = self;
  [_table registerClass:FocusCell.class forCellReuseIdentifier:@"c"];
  [self.view addSubview:_table];
  _spots = [NSMutableArray array];
  for (int i = 0; i < 3; i++) {
    Spot *s = [[Spot alloc] initWithFrame:CGRectMake(i == 2 ? 500 : 20 + 120 * i, i == 2 ? 180 : 80, 80, 60)];
    s.backgroundColor = UIColor.grayColor, s.tag = i;
    [_spots addObject:s];
    [self.view addSubview:s];
  }
  // Nothing is straight below the first two: a guide there leads to the third.
  UIFocusGuide *guide = [UIFocusGuide new];
  guide.identifier = @"guide";
  guide.preferredFocusEnvironments = @[ _spots[2] ];
  [self.view addLayoutGuide:guide];
  [NSLayoutConstraint activateConstraints:@[
    [guide.leftAnchor constraintEqualToAnchor:self.view.leftAnchor constant:20], [guide.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:180],
    [guide.widthAnchor constraintEqualToConstant:200], [guide.heightAnchor constraintEqualToConstant:60]
  ]];
  _field = [[UITextField alloc] initWithFrame:CGRectMake(20, 520, 200, 40)];
  _field.placeholder = @"field";
  _field.borderStyle = UITextBorderStyleRoundedRect;
  [self.view addSubview:_field];
  __weak FocusPage *weak = self;
  [self button:@"Reload" at:CGRectMake(300, 520, 100, 40) does:^{ [weak loadAgain]; }];
  [self button:@"Insert" at:CGRectMake(420, 520, 100, 40) does:^{ [weak insert]; }];
  [NSNotificationCenter.defaultCenter addObserverForName:UIFocusDidUpdateNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
    UIFocusUpdateContext *c = n.userInfo[UIFocusUpdateContextKey];
    UIView *v = c.nextFocusedView;
    say(@"focus %@ heading %lu", [v isKindOfClass:Spot.class] ? [NSString stringWithFormat:@"spot %ld", v.tag] : [v isKindOfClass:UITableViewCell.class] ? ((UITableViewCell *)v).textLabel.text : NSStringFromClass(v.class), c.focusHeading);
  }];
  [NSNotificationCenter.defaultCenter addObserverForName:UIFocusMovementDidFailNotification object:nil queue:nil usingBlock:^(NSNotification *n) { say(@"focus stays"); }];
  say(@"focus system %d", [UIFocusSystem focusSystemForEnvironment:self] != nil);
}
- (void)loadAgain { [_table reloadData]; }
- (void)insert {
  _extra++;
  [_table insertRowsAtIndexPaths:@[ [NSIndexPath indexPathForRow:0 inSection:0] ] withRowAnimation:UITableViewRowAnimationNone];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 30 + _extra; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c" forIndexPath:p];
  c.textLabel.text = [NSString stringWithFormat:@"row %ld", p.row - _extra];
  return c;
}
- (BOOL)tableView:(UITableView *)t canFocusRowAtIndexPath:(NSIndexPath *)p { return p.row - _extra != 1; }
- (void)tableView:(UITableView *)t didUpdateFocusInContext:(UITableViewFocusUpdateContext *)c withAnimationCoordinator:(UIFocusAnimationCoordinator *)a {
  say(@"table from %ld to %ld", c.previouslyFocusedIndexPath ? c.previouslyFocusedIndexPath.row : -1, c.nextFocusedIndexPath ? c.nextFocusedIndexPath.row : -1);
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p { say(@"chose row %ld", p.row - _extra); }
@end

@interface GlassPage : Page
@end
@implementation GlassPage
- (void)viewDidLoad {
  [super viewDidLoad];
  UIView *red = [[UIView alloc] initWithFrame:CGRectMake(0, 100, 400, 200)];
  red.backgroundColor = UIColor.redColor;
  [self.view addSubview:red];
  UIGlassEffect *tinted = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
  tinted.tintColor = UIColor.blueColor;
  NSArray *effects = @[ [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular], [UIGlassEffect effectWithStyle:UIGlassEffectStyleClear], tinted, [UIColorEffect effectWithColor:UIColor.greenColor] ];
  for (NSUInteger i = 0; i < effects.count; i++) {
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:effects[i]];
    v.frame = CGRectMake(20 + 90 * i, 150, 80, 80);
    v.layer.cornerRadius = 40;
    [self.view addSubview:v];
  }
  // Stripes, which glass and a material blur into one grey.
  for (int i = 0; i < 40; i++) {
    UIView *stripe = [[UIView alloc] initWithFrame:CGRectMake(20 + 8 * i, 310, 4, 80)];
    stripe.backgroundColor = UIColor.blackColor;
    [self.view addSubview:stripe];
  }
  NSArray *over = @[ effects[0], [UIBlurEffect effectWithStyle:UIBlurEffectStyleLight] ];
  for (NSUInteger i = 0; i < 2; i++) {
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:over[i]];
    v.frame = CGRectMake(40 + 100 * i, 320, 80, 60);
    [self.view addSubview:v];
  }
  CHECK([effects[0] isEqual:[UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular]] && ![effects[0] isEqual:effects[1]], "equal effects");
  // Blue at the left of the picture and yellow at its right go on to the edges of the view.
  UIBackgroundExtensionView *e = [[UIBackgroundExtensionView alloc] initWithFrame:CGRectMake(0, 400, 390, 200)];
  e.automaticallyPlacesContentView = NO;
  UIView *picture = [[UIView alloc] initWithFrame:CGRectMake(100, 0, 190, 200)], *half = [[UIView alloc] initWithFrame:CGRectMake(95, 0, 95, 200)];
  picture.backgroundColor = UIColor.blueColor, half.backgroundColor = UIColor.yellowColor;
  [picture addSubview:half];
  e.contentView = picture;
  [self.view addSubview:e];
}
@end

@interface BadgePage : Page
@end
@implementation BadgePage {
  UIBarButtonItem *_mail;
}
+ (UIViewController *)root { return [[UINavigationController alloc] initWithRootViewController:[self new]]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  _mail = [[UIBarButtonItem alloc] initWithTitle:@"Mail" style:UIBarButtonItemStyleProminent target:self action:@selector(clear)];
  _mail.badge = [UIBarButtonItemBadge badgeWithCount:7];
  self.navigationItem.rightBarButtonItem = _mail;
  UIScrollView *s = [[UIScrollView alloc] initWithFrame:self.view.bounds];
  s.contentSize = CGSizeMake(390, 3000);
  UIView *red = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 390, 3000)];
  red.backgroundColor = UIColor.redColor;
  [s addSubview:red];
  [self.view addSubview:s];
  UIView *own = [[UIView alloc] initWithFrame:CGRectMake(0, 600, 390, 100)];
  UIScrollEdgeElementContainerInteraction *i = [UIScrollEdgeElementContainerInteraction new];
  i.scrollView = s, i.edge = UIRectEdgeBottom;
  [own addInteraction:i];
  [self.view addSubview:own];
  [self button:@"hide" at:CGRectMake(20, 300, 100, 40) does:^{ s.bottomEdgeEffect.hidden = YES; }];
}
- (void)clear { _mail.badge = nil; }
@end

@interface TicksPage : Page
@end
@implementation TicksPage
- (void)viewDidLoad {
  [super viewDidLoad];
  UISlider *s = [[UISlider alloc] initWithFrame:CGRectMake(20, 100, 300, 34)];
  s.maximumValue = 100;
  UISliderTrackConfiguration *c = [UISliderTrackConfiguration configurationWithTicks:@[
    [UISliderTick tickWithPosition:0 title:@"low" image:nil], [UISliderTick tickWithPosition:0.5 title:@"mid" image:nil], [UISliderTick tickWithPosition:1 title:@"high" image:nil]
  ]];
  s.trackConfiguration = c;
  s.accessibilityLabel = @"ticks";
  s.value = 40;
  CHECK(s.value == 50, "the nearest tick: %f", s.value);
  c.allowsTickValuesOnly = NO, c.neutralValue = 0.5, c.minimumEnabledValue = 0.2;
  s.trackConfiguration = c;
  s.value = 10;
  CHECK(fabs(s.value - 20) < 0.01, "not below what is enabled: %f", s.value);
  c.allowsTickValuesOnly = YES;
  s.trackConfiguration = c;
  [s addAction:[UIAction actionWithHandler:^(UIAction *a) { say(@"slider %.0f", ((UISlider *)a.sender).value); }] forControlEvents:UIControlEventValueChanged];
  [self.view addSubview:s];
  CHECK([UISliderTrackConfiguration configurationWithNumberOfTicks:5].ticks[1].position == 0.25, "ticks in even steps");
  UISlider *bare = [[UISlider alloc] initWithFrame:CGRectMake(20, 200, 300, 34)];
  bare.sliderStyle = UISliderStyleThumbless, bare.value = 0.5;
  bare.accessibilityLabel = @"bare";
  [self.view addSubview:bare];
  say(@"done Ticks");
}
@end

@interface TurnsPage : Page <UIPageControlTimerProgressDelegate>
@end
@implementation TurnsPage {
  UIPageControlTimerProgress *_timer, *_kept;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UIPageControl *p = [[UIPageControl alloc] initWithFrame:CGRectMake(20, 100, 300, 26)];
  p.numberOfPages = 4;
  p.pageIndicatorTintColor = UIColor.lightGrayColor, p.currentPageIndicatorTintColor = UIColor.blueColor;
  p.accessibilityLabel = @"pages";
  [p addAction:[UIAction actionWithHandler:^(UIAction *a) { say(@"page %ld", ((UIPageControl *)a.sender).currentPage); }] forControlEvents:UIControlEventValueChanged];
  _timer = [[UIPageControlTimerProgress alloc] initWithPreferredDuration:0.3];
  [_timer setDuration:0.1 forPage:1];
  _timer.delegate = self;
  p.progress = _timer;
  CHECK(!_timer.running && _timer.progressVisible && [_timer durationForPage:1] == 0.1 && [_timer durationForPage:0] == 0.3, "before it runs");
  [_timer resumeTimer];
  [self.view addSubview:p];
  UIPageControl *still = [[UIPageControl alloc] initWithFrame:CGRectMake(20, 200, 300, 26)];
  still.numberOfPages = 3, still.currentPage = 1;
  still.pageIndicatorTintColor = UIColor.lightGrayColor, still.currentPageIndicatorTintColor = UIColor.blueColor;
  UIPageControlProgress *half = [UIPageControlProgress new];
  half.currentProgress = 0.5;
  still.progress = half;
  still.accessibilityLabel = @"still";
  [self.view addSubview:still];
  // Controls that go while their timers run: one with its progress, one whose progress the app keeps.
  __weak UIPageControlTimerProgress *lost;
  _kept = [[UIPageControlTimerProgress alloc] initWithPreferredDuration:5];
  @autoreleasepool {
    UIPageControlTimerProgress *progress = [[UIPageControlTimerProgress alloc] initWithPreferredDuration:5];
    lost = progress;
    for (UIPageControlTimerProgress *each in @[ progress, _kept ]) {
      UIPageControl *gone = [UIPageControl new];
      gone.numberOfPages = 2, gone.progress = each;
      [each resumeTimer];
    }
  }
  after(0.3, ^{
    CHECK(!lost, "the timer keeps the progress of a control that is gone");
    CHECK(!self->_kept.running, "the timer runs on without its control");
    say(@"timers looked at");
  });
}
- (BOOL)pageControlTimerProgress:(UIPageControlTimerProgress *)t shouldAdvanceToPage:(NSInteger)page {
  if (page == 3) say(@"stops before %ld", page);
  return page != 3;
}
@end

@interface SuggestPage : Page <UISearchResultsUpdating>
@end
@implementation SuggestPage {
  UISearchController *_search;
}
+ (UIViewController *)root { return [[UINavigationController alloc] initWithRootViewController:[self new]]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  _search = [[UISearchController alloc] initWithSearchResultsController:nil];
  _search.searchResultsUpdater = self;
  self.navigationItem.searchController = _search;
  self.navigationItem.hidesSearchBarWhenScrolling = NO;
  UISearchSuggestionItem *pears = [[UISearchSuggestionItem alloc] initWithLocalizedSuggestion:@"pears" localizedDescription:nil iconImage:[UIImage systemImageNamed:@"magnifyingglass"]];
  pears.representedObject = @42;
  _search.searchSuggestions = @[ [[UISearchSuggestionItem alloc] initWithLocalizedSuggestion:@"apples"], pears ];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)c {}
- (void)updateSearchResultsForSearchController:(UISearchController *)c selectingSearchSuggestion:(id<UISearchSuggestion>)s {
  say(@"suggested %@ %@", s.localizedSuggestion, s.representedObject);
  c.searchSuggestions = nil;
}
@end

@interface MonthsPage : Page <UICalendarViewDelegate>
@end
@implementation MonthsPage
static NSDateComponents *month(NSInteger m) {
  NSDateComponents *c = [NSDateComponents new];
  c.year = 2024, c.month = m, c.day = 1;
  return c;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UICalendarView *v = [[UICalendarView alloc] initWithFrame:CGRectMake(10, 100, 380, 420)];
  v.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  v.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
  v.delegate = self;
  v.visibleDateComponents = month(3);
  [self.view addSubview:v];
}
- (UICalendarViewDecoration *)calendarView:(UICalendarView *)v decorationForDateComponents:(NSDateComponents *)d { return nil; }
- (void)calendarView:(UICalendarView *)v didChangeVisibleDateComponentsFrom:(NSDateComponents *)before {
  NSInteger m = v.visibleDateComponents.month;
  say(@"month %ld after %ld", m, before.month);
  if (m == 4) [v setVisibleDateComponents:month(6) animated:YES];
}
@end

@interface ItemsPage : Page <UITextViewDelegate>
@end
@implementation ItemsPage
- (void)viewDidLoad {
  [super viewDidLoad];
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(20, 100, 340, 300)];
  NSMutableAttributedString *t = [NSMutableAttributedString new];
  UIFont *f = [UIFont systemFontOfSize:24];
  [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"LINK" attributes:@{NSLinkAttributeName : [NSURL URLWithString:@"checkkit://Gone"], NSFontAttributeName : f}]];
  [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n\n" attributes:@{NSFontAttributeName : f}]];
  [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"TAGGED" attributes:@{UITextItemTagAttributeName : @"one", NSFontAttributeName : f}]];
  NSString *broken = @"http://[";
  CHECK(![NSURL URLWithString:broken], "a link without a URL");
  [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n\nPLAIN\n\n" attributes:@{NSFontAttributeName : f}]];
  [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"BROKEN" attributes:@{NSLinkAttributeName : broken, NSFontAttributeName : f}]];
  [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n\n" attributes:@{NSFontAttributeName : f}]];
  [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"SILENT" attributes:@{UITextItemTagAttributeName : @"silent", NSFontAttributeName : f}]];
  v.attributedText = t;
  v.editable = NO, v.delegate = self;
  [self.view addSubview:v];
}
- (UIAction *)textView:(UITextView *)v primaryActionForTextItem:(UITextItem *)i defaultAction:(UIAction *)standard {
  if (i.contentType == UITextItemContentTypeTag) return nil;
  return [UIAction actionWithTitle:@"" image:nil identifier:nil handler:^(UIAction *a) { say(@"primary %@ %@", i.link, NSStringFromRange(i.range)); }];
}
- (UITextItemMenuConfiguration *)textView:(UITextView *)v menuConfigurationForTextItem:(UITextItem *)i defaultMenu:(UIMenu *)menu {
  if ([i.tagIdentifier isEqual:@"silent"]) {
    say(@"no menu");
    return nil;
  }
  NSMutableArray *all = [menu.children mutableCopy];
  [all addObject:[UIAction actionWithTitle:i.tagIdentifier ?: @"Mine" image:nil identifier:nil handler:^(UIAction *a) { say(@"mine %@", i.tagIdentifier); }]];
  menu = [menu menuByReplacingChildren:all];
  return i.tagIdentifier ? [UITextItemMenuConfiguration configurationWithPreview:nil menu:menu] : [UITextItemMenuConfiguration configurationWithMenu:menu];
}
- (void)textView:(UITextView *)v textItemMenuWillDisplayForTextItem:(UITextItem *)i animator:(id<UIContextMenuInteractionAnimating>)a { [a addCompletion:^{ say(@"menu is there"); }]; }
- (void)textView:(UITextView *)v textItemMenuWillEndForTextItem:(UITextItem *)i animator:(id<UIContextMenuInteractionAnimating>)a { say(@"menu goes"); }
@end

@interface LargePage : Page <UILargeContentViewerInteractionDelegate>
@end
@implementation LargePage
- (void)viewDidLoad {
  [super viewDidLoad];
  UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(20, 100, 300, 50)];
  for (int i = 0; i < 2; i++) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(150 * i, 0, 140, 50)];
    v.backgroundColor = i ? UIColor.greenColor : UIColor.orangeColor;
    v.showsLargeContentViewer = YES, v.scalesLargeContentImage = YES;
    v.largeContentTitle = i ? @"Second item" : @"First item";
    v.largeContentImage = [UIImage systemImageNamed:@"star"];
    [bar addSubview:v];
  }
  [bar addInteraction:[[UILargeContentViewerInteraction alloc] initWithDelegate:self]];
  [self.view addSubview:bar];
  say(@"large %d", UILargeContentViewerInteraction.enabled);
  [NSNotificationCenter.defaultCenter addObserverForName:UILargeContentViewerInteractionEnabledStatusDidChangeNotification object:nil queue:nil
                                              usingBlock:^(NSNotification *n) { say(@"large now %d", UILargeContentViewerInteraction.enabled); }];
}
- (void)largeContentViewerInteraction:(UILargeContentViewerInteraction *)i didEndOnItem:(id<UILargeContentViewerItem>)item atPoint:(CGPoint)p { say(@"ended on %@", item.largeContentTitle); }
@end
