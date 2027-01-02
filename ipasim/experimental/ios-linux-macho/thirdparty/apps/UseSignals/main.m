// Signing up, a search and a clock, driven by signals of ReactiveObjC, with KVOController watching the same objects.
// https://github.com/ReactiveCocoa/ReactiveObjC, https://github.com/facebookarchive/KVOController
@import UIKit;
@import ObjectiveC;
#import <ReactiveObjC/ReactiveObjC.h>
#import "FBKVOController.h"
#import "NSObject+FBKVOController.h"

@interface Account : NSObject
@property(nonatomic, copy) NSString *name, *password;
@property(nonatomic) NSInteger tries;
@property(nonatomic) CGRect frame;
@end
@implementation Account
- (double)scale:(CGSize)size by:(double)factor from:(CGPoint)origin { return size.width * factor + origin.x + size.height * factor + origin.y; }
@end

static UILabel *label(UIView *in, CGFloat y, NSString *name) {
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, y, 350, 24)];
  l.accessibilityIdentifier = name;
  l.font = [UIFont systemFontOfSize:15];
  l.adjustsFontSizeToFitWidth = YES;
  [in addSubview:l];
  return l;
}

@interface SignUpViewController : UIViewController
@property(nonatomic, strong) Account *account;
@property(nonatomic, strong) UITextField *name, *password;
@property(nonatomic, strong) UIButton *create;
@property(nonatomic, strong) UILabel *status, *watched, *moves;
@end
@implementation SignUpViewController
- (UITextField *)field:(NSString *)hint y:(CGFloat)y {
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(20, y, 350, 36)];
  f.borderStyle = UITextBorderStyleRoundedRect;
  f.placeholder = hint;
  f.autocapitalizationType = UITextAutocapitalizationTypeNone;
  f.autocorrectionType = UITextAutocorrectionTypeNo;
  [self.view addSubview:f];
  return f;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  self.edgesForExtendedLayout = UIRectEdgeNone;
  self.account = [[Account alloc] init];
  self.name = [self field:@"Name" y:20];
  self.password = [self field:@"Password" y:66];
  self.password.secureTextEntry = YES;
  self.create = [UIButton buttonWithType:UIButtonTypeSystem];
  self.create.frame = CGRectMake(20, 112, 350, 40);
  [self.create setTitle:@"Create" forState:UIControlStateNormal];
  [self.view addSubview:self.create];
  self.status = label(self.view, 160, @"status");
  self.watched = label(self.view, 188, @"watched");
  self.moves = label(self.view, 216, @"moves");

  RAC(self.account, name) = self.name.rac_textSignal;
  RAC(self.account, password) = self.password.rac_textSignal;
  RACSignal *valid = [RACSignal combineLatest:@[ RACObserve(self.account, name), RACObserve(self.account, password) ]
                                       reduce:^id(NSString *name, NSString *password) { return @(name.length >= 3 && password.length >= 4); }];
  @weakify(self)
  self.create.rac_command = [[RACCommand alloc] initWithEnabled:valid signalBlock:^RACSignal *(id sender) {
    @strongify(self)
    self.account.tries++;
    if ([self.account.name isEqualToString:@"root"]) return [RACSignal error:[NSError errorWithDomain:@"SignUp" code:1 userInfo:@{NSLocalizedDescriptionKey : @"taken"}]];
    return [[RACSignal return:self.account.name] delay:0.3];
  }];
  RACSignal *done = [[self.create.rac_command.executionSignals flatten] map:^id(NSString *name) { return [@"Welcome " stringByAppendingString:name]; }],
            *failed = [self.create.rac_command.errors map:^id(NSError *e) { return [@"Sorry: " stringByAppendingString:e.localizedDescription]; }],
            *busy = [[self.create.rac_command.executing filter:^BOOL(NSNumber *on) { return on.boolValue; }] mapReplace:@"Creating..."];
  RAC(self.status, text, @"Nobody") = [RACSignal merge:@[ done, failed, busy ]];
  RAC(self.status, textColor) = [valid map:^id(NSNumber *ok) { return ok.boolValue ? UIColor.systemGreenColor : UIColor.secondaryLabelColor; }];

  // The same object, watched by KVOController, once by a block and once by a method.
  [self.KVOController observe:self.account keyPaths:@[ @"name", @"tries" ] options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
                        block:^(SignUpViewController *me, Account *account, NSDictionary *change) {
                          me.watched.text = [NSString stringWithFormat:@"%@ %@ of %@", change[FBKVONotificationKeyPathKey], change[NSKeyValueChangeNewKey], NSStringFromClass(account.class)];
                        }];
  [self.KVOController observe:self.view keyPath:@"backgroundColor" options:NSKeyValueObservingOptionNew action:@selector(color:of:)];

  // Methods that a class gets, or has replaced, at run time
  [[self rac_signalForSelector:@selector(viewWillAppear:)] subscribeNext:^(RACTuple *args) { NSLog(@"will appear, animated: %@", args.first); }];
  [[self.account rac_signalForSelector:@selector(scale:by:from:)] subscribeNext:^(RACTuple *args) {
    NSLog(@"scale %@ by %@ from %@", args.first, args.second, args.third);
  }];
  UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] init];
  [self.view addGestureRecognizer:pan];
  RAC(self.moves, text) = [[pan.rac_gestureSignal filter:^BOOL(UIPanGestureRecognizer *p) { return p.state == UIGestureRecognizerStateEnded; }]
      map:^id(UIPanGestureRecognizer *p) { return [p translationInView:p.view].y > 0 ? @"dragged down" : @"dragged up"; }];
}
- (void)color:(NSDictionary *)change of:(UIView *)view { NSLog(@"the colour is new"); }
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  self.view.backgroundColor = UIColor.secondarySystemBackgroundColor;
  double s = [self.account scale:CGSizeMake(2, 3) by:1.5 from:CGPointMake(10, 20)];
  NSLog(@"%g of a %@, a %@", s, self.account.class, [NSStringFromClass(object_getClass(self.account)) hasPrefix:@"Account"] ? @"kind of Account" : @"kept KVO class");
}
@end

static NSArray<NSString *> *kFruit(void) { return @[ @"Apple", @"Apricot", @"Banana", @"Cherry", @"Grape", @"Mango", @"Orange", @"Peach", @"Pear", @"Plum" ]; }
@interface SearchViewController : UITableViewController <UISearchBarDelegate>
@property(nonatomic, copy) NSArray<NSString *> *found;
@end
@implementation SearchViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 56)];
  bar.placeholder = @"Fruit";
  bar.autocorrectionType = UITextAutocorrectionTypeNo;
  self.tableView.tableHeaderView = bar;
  self.found = kFruit();
  @weakify(self)
  // The delegate's method exists only as a signal: neither this class nor another implements it.
  RACSignal *typed = [[self rac_signalForSelector:@selector(searchBar:textDidChange:) fromProtocol:@protocol(UISearchBarDelegate)] reduceEach:^id(UISearchBar *b, NSString *text) { return text; }];
  bar.delegate = self;
  RACSignal *answers = [[[typed throttle:0.2] distinctUntilChanged] map:^RACSignal *(NSString *text) {
    return [RACSignal startEagerlyWithScheduler:[RACScheduler schedulerWithPriority:RACSchedulerPriorityDefault] block:^(id<RACSubscriber> to) {
      [to sendNext:[[kFruit().rac_sequence filter:^BOOL(NSString *f) { return !text.length || [f localizedCaseInsensitiveContainsString:text]; }] array]];
      [to sendCompleted];
    }];
  }];
  RAC(self, found) = [[answers.switchToLatest deliverOnMainThread] startWith:kFruit()];
  [RACObserve(self, found) subscribeNext:^(NSArray *found) {
    @strongify(self)
    self.title = [NSString stringWithFormat:@"%lu found", (unsigned long)found.count];
    [self.tableView reloadData];
  }];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)self.found.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"fruit"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"fruit"];
  cell.textLabel.text = self.found[(NSUInteger)path.row];
  return cell;
}
@end

@interface ControlsViewController : UIViewController
@property(nonatomic) float level;
@property(nonatomic) NSInteger ticks;
@end
@implementation ControlsViewController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  self.edgesForExtendedLayout = UIRectEdgeNone;
  UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(20, 20, 350, 34)];
  UISwitch *on = [[UISwitch alloc] initWithFrame:CGRectMake(20, 64, 60, 32)];
  UISegmentedControl *sizes = [[UISegmentedControl alloc] initWithItems:@[ @"Small", @"Big" ]];
  sizes.frame = CGRectMake(100, 64, 200, 32);
  sizes.selectedSegmentIndex = 0;
  UIStepper *stepper = [[UIStepper alloc] initWithFrame:CGRectMake(20, 110, 94, 32)];
  for (UIView *v in @[ slider, on, sizes, stepper ]) [self.view addSubview:v];
  UILabel *all = label(self.view, 156, @"all"), *clock = label(self.view, 184, @"clock"), *kept = label(self.view, 212, @"kept"), *lifted = label(self.view, 240, @"lifted");

  // The slider and the property follow each other, and so do the stepper and the user's defaults.
  RACChannelTerminal *fromSlider = [slider rac_newValueChannelWithNilValue:@0], *fromLevel = RACChannelTo(self, level, @0);
  [fromSlider subscribe:fromLevel];
  [fromLevel subscribe:fromSlider];
  RACChannelTerminal *steps = [stepper rac_newValueChannelWithNilValue:@0], *defaults = [NSUserDefaults.standardUserDefaults rac_channelTerminalForKey:@"steps"];
  [defaults subscribe:steps];
  [[steps skip:0] subscribe:defaults];
  RAC(kept, text) = [RACObserve(stepper, value) map:^id(NSNumber *n) { return [NSString stringWithFormat:@"%@ steps", n]; }];
  // The channel writes the defaults on a thread of its own, and that is where the notification comes.
  [[[NSNotificationCenter.defaultCenter rac_addObserverForName:NSUserDefaultsDidChangeNotification object:nil] deliverOnMainThread] subscribeNext:^(NSNotification *n) {
    kept.text = [NSString stringWithFormat:@"%ld steps kept", (long)[NSUserDefaults.standardUserDefaults integerForKey:@"steps"]];
  }];
  RAC(all, text) = [RACSignal combineLatest:@[ RACObserve(self, level), [[on rac_newOnChannel] startWith:@NO], [[sizes rac_newSelectedSegmentIndexChannelWithNilValue:@0] startWith:@0] ]
                                     reduce:^id(NSNumber *level, NSNumber *isOn, NSNumber *size) {
                                       return [NSString stringWithFormat:@"%.0f%%, %@, %@", level.floatValue * 100, isOn.boolValue ? @"on" : @"off", size.intValue ? @"big" : @"small"];
                                     }];
  [self rac_liftSelector:@selector(show:in:times:) withSignals:[RACSignal return:@"ab"], [RACSignal return:lifted], [RACObserve(self, ticks) take:3], nil];
  @weakify(self)
  [[[RACSignal interval:0.1 onScheduler:RACScheduler.mainThreadScheduler] take:5] subscribeNext:^(NSDate *now) {
    @strongify(self)
    self.ticks++;
  } completed:^{ clock.text = @"five ticks"; }];
  [self.KVOController observe:self keyPath:@"ticks" options:NSKeyValueObservingOptionNew block:^(ControlsViewController *me, id object, NSDictionary *change) {
    clock.text = [NSString stringWithFormat:@"tick %@", change[NSKeyValueChangeNewKey]];
  }];
  UIBarButtonItem *half = [[UIBarButtonItem alloc] initWithTitle:@"Half" style:UIBarButtonItemStylePlain target:nil action:nil];
  half.rac_command = [[RACCommand alloc] initWithSignalBlock:^RACSignal *(id sender) {
    @strongify(self)
    self.level = 0.5f;
    return [RACSignal empty];
  }];
  UIBarButtonItem *ask = [[UIBarButtonItem alloc] initWithTitle:@"Ask" style:UIBarButtonItemStylePlain target:nil action:nil];
  ask.rac_command = [[RACCommand alloc] initWithSignalBlock:^RACSignal *(id sender) {
    @strongify(self)
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Half?" message:nil preferredStyle:UIAlertControllerStyleAlert];
    RACSubject *answer = [RACReplaySubject subject];
    [alert addAction:[UIAlertAction actionWithTitle:@"Full" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
             [answer sendNext:@1];
             [answer sendCompleted];
           }]];
    [self presentViewController:alert animated:YES completion:nil];
    return [answer doNext:^(NSNumber *n) { self.level = n.floatValue; }];
  }];
  self.navigationItem.rightBarButtonItems = @[ half, ask ];
}
- (void)show:(NSString *)text in:(UILabel *)label times:(NSInteger)times { label.text = [@"" stringByPaddingToLength:text.length * (NSUInteger)times withString:text startingAtIndex:0]; }
- (void)dealloc { NSLog(@"the controls are gone"); }
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.backgroundColor = UIColor.systemBackgroundColor;
  UITabBarController *tabs = [[UITabBarController alloc] init];
  NSMutableArray *all = [NSMutableArray array];
  NSArray *classes = @[ SignUpViewController.class, SearchViewController.class, ControlsViewController.class ], *titles = @[ @"Sign up", @"Search", @"Controls" ],
          *images = @[ @"person", @"magnifyingglass", @"slider.horizontal.3" ];
  [classes enumerateObjectsUsingBlock:^(Class c, NSUInteger i, BOOL *stop) {
    UIViewController *vc = [[c alloc] init];
    vc.title = titles[i];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.tabBarItem = [[UITabBarItem alloc] initWithTitle:titles[i] image:[UIImage systemImageNamed:images[i]] tag:(NSInteger)i];
    [all addObject:nav];
  }];
  tabs.viewControllers = all;
  [[tabs rac_signalForSelector:@selector(setSelectedViewController:)] subscribeNext:^(RACTuple *args) { NSLog(@"selected %@", [args.first tabBarItem].title); }];
  self.window.rootViewController = tabs;
  [self.window makeKeyAndVisible];
  [[self rac_signalForSelector:@selector(applicationDidEnterBackground:) fromProtocol:@protocol(UIApplicationDelegate)] subscribeNext:^(id x) { NSLog(@"in the background"); }];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
