#import <UIKit/UIKit.h>
#import "Bench.h"

@interface Dashboard : UITableViewController
@end

@implementation Dashboard {
  NSMutableDictionary<NSString *, Bench *> *_results;
  NSMutableArray<Class> *_queue;
  Bench *_running;
  UILabel *_verdict;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Hammer";
  self.tableView.rowHeight = UITableViewAutomaticDimension;
  self.tableView.estimatedRowHeight = 60;
  _results = [NSMutableDictionary dictionary];
  _queue = [NSMutableArray array];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Run all" style:UIBarButtonItemStyleDone target:self action:@selector(runAll)];
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Copy" style:UIBarButtonItemStylePlain target:self action:@selector(copyReport)];
  _verdict = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
  _verdict.textAlignment = NSTextAlignmentCenter;
  _verdict.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium];
  _verdict.text = @"Not run yet";
  self.tableView.tableHeaderView = _verdict;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(becameActive) name:UIApplicationDidBecomeActiveNotification object:nil];
}

- (void)becameActive { [self.tableView flashScrollIndicators]; }

- (void)runAll {
  if (_running) return;
  [_results removeAllObjects];
  [_queue setArray:Bench.all];
  [self next];
}

- (void)next {
  Class cls = _queue.firstObject;
  if (!cls) {
    _running = nil;
    [self show];
    return;
  }
  [_queue removeObjectAtIndex:0];
  _running = [cls new];
  _running.host = self;
  [self show];
  // Let the screen show what runs before it blocks the main thread.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    [self->_running startWithCompletion:^{
      NSAssert(NSThread.isMainThread, @"a bench ends on the main thread");
      Bench *bench = self->_running;
      self->_results[[bench.class title]] = bench;
      NSLog(@"%@: %@", [bench.class title], bench.summary);
      dispatch_async(dispatch_get_main_queue(), ^{ [self next]; });
    }];
  });
}

- (void)show {
  NSUInteger passed = [[_results.allValues filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"failed == NO"]] count];
  _verdict.text = _running ? [NSString stringWithFormat:@"Running %lu of %lu", (unsigned long)_results.count + 1, (unsigned long)Bench.all.count]
                           : [NSString stringWithFormat:@"%lu of %lu passed", (unsigned long)passed, (unsigned long)_results.count];
  _verdict.textColor = !_running && passed < _results.count ? UIColor.systemRedColor : UIColor.labelColor;
  [self.tableView reloadData];
}

- (void)copyReport {
  NSMutableArray *lines = [NSMutableArray array];
  for (Class cls in Bench.all) {
    Bench *bench = _results[[cls title]];
    [lines addObject:[NSString stringWithFormat:@"%@: %@", [cls title], !bench ? @"not run" : bench.failed ? bench.summary : @"ok"]];
  }
  UIPasteboard.generalPasteboard.string = [lines componentsJoinedByString:@", "];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return Bench.all.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"bench"]
                              ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"bench"];
  NSString *title = [Bench.all[path.row] title];
  Bench *bench = _results[title];
  BOOL running = _running && !bench && [[_running.class title] isEqualToString:title];
  cell.textLabel.text = title;
  cell.detailTextLabel.numberOfLines = 0;
  cell.detailTextLabel.text = running ? @"…" : bench ? bench.summary : @"–";
  cell.detailTextLabel.textColor = bench.failed ? UIColor.systemRedColor : UIColor.secondaryLabelColor;
  cell.accessoryType = bench && !bench.failed ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  cell.selectionStyle = UITableViewCellSelectionStyleNone;
  return cell;
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[Dashboard new]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); }
}
