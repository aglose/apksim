// MBProgressHUD as apps show it: over a table, while something loads, with progress, with a message that goes by itself.
@import UIKit;
#import <MBProgressHUD/MBProgressHUD.h>

@interface HudsViewController : UITableViewController <MBProgressHUDDelegate>
@end

@implementation HudsViewController {
  NSArray<NSArray<NSString *> *> *_rows;
  UILabel *_state;
  BOOL _stop;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Work";
  _rows = @[ @[ @"Load", @"load" ], @[ @"Message", @"message" ], @[ @"Pie", @"pie" ], @[ @"Ring", @"ring" ], @[ @"Bar", @"bar" ], @[ @"Done", @"done" ],
             @[ @"Cancel", @"cancelable" ], @[ @"Quick Work", @"quick" ], @[ @"Short Work", @"brief" ], @[ @"Colors", @"colors" ] ];
  _state = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 50)];
  _state.textAlignment = NSTextAlignmentCenter;
  _state.text = @"idle";
  self.tableView.tableHeaderView = _state;
  self.tableView.rowHeight = 40;
}
- (void)say:(NSString *)text { _state.text = text; }
- (void)hudWasHidden:(MBProgressHUD *)hud { NSLog(@"delegate: hidden %@", hud.label.text); }

- (void)load {
  MBProgressHUD *hud = [MBProgressHUD showHUDAddedTo:self.navigationController.view animated:YES];
  hud.label.text = @"Loading";
  hud.detailsLabel.text = @"Parsing data\n(1/1)";
  hud.delegate = self;
  hud.completionBlock = ^{ [self say:@"loaded"]; };
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    [NSThread sleepForTimeInterval:1.5];
    dispatch_async(dispatch_get_main_queue(), ^{ [MBProgressHUD hideHUDForView:self.navigationController.view animated:YES]; });
  });
}
- (void)message {
  MBProgressHUD *hud = [MBProgressHUD showHUDAddedTo:self.view animated:YES];
  hud.mode = MBProgressHUDModeText;
  hud.label.text = @"Message here!";
  hud.offset = CGPointMake(0, MBProgressMaxOffset);
  hud.completionBlock = ^{ [self say:@"message gone"]; };
  [hud hideAnimated:YES afterDelay:1.5];
}
- (void)progressIn:(MBProgressHUDMode)mode named:(NSString *)name {
  MBProgressHUD *hud = [MBProgressHUD showHUDAddedTo:self.navigationController.view animated:YES];
  hud.mode = mode;
  hud.label.text = name;
  hud.contentColor = UIColor.redColor;
  hud.bezelView.style = MBProgressHUDBackgroundStyleSolidColor;
  hud.bezelView.color = UIColor.whiteColor;
  NSProgress *progress = [NSProgress progressWithTotalUnitCount:100];
  hud.progressObject = progress;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    for (int i = 0; i < 100; i++) {
      [NSThread sleepForTimeInterval:i == 75 ? 2 : 0.005];
      [progress becomeCurrentWithPendingUnitCount:1];
      [progress resignCurrent];
      if (progress.completedUnitCount < i + 1) progress.completedUnitCount = i + 1;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      [hud hideAnimated:YES];
      [self say:[NSString stringWithFormat:@"%@ at %.2f", name, progress.fractionCompleted]];
    });
  });
}
- (void)pie { [self progressIn:MBProgressHUDModeDeterminate named:@"Pie Chart"]; }
- (void)ring { [self progressIn:MBProgressHUDModeAnnularDeterminate named:@"Ring Chart"]; }
- (void)bar { [self progressIn:MBProgressHUDModeDeterminateHorizontalBar named:@"Bar Chart"]; }
- (void)done {
  MBProgressHUD *hud = [MBProgressHUD showHUDAddedTo:self.navigationController.view animated:YES];
  hud.mode = MBProgressHUDModeCustomView;
  UIImage *mark = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(37, 37)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(4, 20)];
    [p addLineToPoint:CGPointMake(14, 30)];
    [p addLineToPoint:CGPointMake(33, 6)];
    p.lineWidth = 4;
    [p stroke];
  }];
  hud.customView = [[UIImageView alloc] initWithImage:[mark imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]];
  hud.square = YES;
  hud.label.text = @"Saved";
  hud.completionBlock = ^{ [self say:@"saved"]; };
  [hud hideAnimated:YES afterDelay:1.5];
}
- (void)cancelable {
  _stop = NO;
  MBProgressHUD *hud = [MBProgressHUD showHUDAddedTo:self.navigationController.view animated:YES];
  hud.label.text = @"Endless";
  [hud.button setTitle:@"Stop" forState:UIControlStateNormal];
  [hud.button addTarget:self action:@selector(stop) forControlEvents:UIControlEventTouchUpInside];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    while (!self->_stop) usleep(20000);
    dispatch_async(dispatch_get_main_queue(), ^{
      [hud hideAnimated:YES];
      [self say:@"stopped"];
    });
  });
}
- (void)stop { _stop = YES; }
- (void)quick {  // over before the grace time is: never seen
  MBProgressHUD *hud = [[MBProgressHUD alloc] initWithView:self.navigationController.view];
  hud.removeFromSuperViewOnHide = YES;
  hud.graceTime = 0.5;
  hud.label.text = @"Never seen";
  [self.navigationController.view addSubview:hud];
  [hud showAnimated:YES];
  dispatch_async(dispatch_get_main_queue(), ^{
    BOOL seen = hud.alpha > 0;
    [hud hideAnimated:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      [self say:!seen && hud.alpha == 0 && !hud.superview ? @"quick: not shown" : @"quick: shown"];
    });
  });
}
- (void)brief {  // over at once, but seen for the least time
  CFTimeInterval start = CACurrentMediaTime();
  MBProgressHUD *hud = [MBProgressHUD showHUDAddedTo:self.navigationController.view animated:NO];
  hud.minShowTime = 1;
  hud.completionBlock = ^{ [self say:CACurrentMediaTime() - start >= 0.95 ? @"brief: stayed" : @"brief: went too early"]; };
  [hud hideAnimated:NO];
}
- (void)colors {
  MBProgressHUD.appearance.minSize = CGSizeMake(180, 120);
  MBProgressHUD *hud = [MBProgressHUD showHUDAddedTo:self.navigationController.view animated:NO];
  hud.backgroundView.style = MBProgressHUDBackgroundStyleSolidColor;
  hud.backgroundView.color = [UIColor colorWithRed:0 green:0 blue:1 alpha:0.5];
  hud.animationType = MBProgressHUDAnimationZoomOut;
  hud.label.text = @"Wide";
  [hud layoutIfNeeded];
  [self say:[NSString stringWithFormat:@"bezel %.0fx%.0f, %lu huds", hud.bezelView.frame.size.width, hud.bezelView.frame.size.height,
                                       (unsigned long)([MBProgressHUD HUDForView:self.navigationController.view] == hud)]];
  [hud hideAnimated:YES afterDelay:2];
  MBProgressHUD.appearance.minSize = CGSizeZero;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return (NSInteger)_rows.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"r"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"r"];
  cell.textLabel.text = _rows[(NSUInteger)path.row][0];
  return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)path {
  [t deselectRowAtIndexPath:path animated:NO];
  SEL action = NSSelectorFromString(_rows[(NSUInteger)path.row][1]);
  ((void (*)(id, SEL))[self methodForSelector:action])(self, action);
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:[[HudsViewController alloc] initWithStyle:UITableViewStylePlain]];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class])); }
}
