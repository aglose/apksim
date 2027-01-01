// Real multi-screen iOS UIKit app compiled with Xcode iphoneos arm64 SDK.
// Exercises: UINavigationController (push/pop), UITextField, NSMutableArray, UIScrollView,
// UISwitch, NSUserDefaults persistence, and UIAlertController with Objective-C capturing blocks.
#import <UIKit/UIKit.h>

@interface SettingsViewController : UIViewController {
  UISwitch *_notifSwitch;
  UILabel *_summaryLabel;
  UILabel *_savedCountLabel;
}
@end

@implementation SettingsViewController

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Settings";
  self.view.backgroundColor = [UIColor systemBackgroundColor];

  UIView *card = [[UIView alloc] initWithFrame:CGRectMake(20, 112, 353, 150)];
  card.backgroundColor = [UIColor secondarySystemBackgroundColor];
  card.layer.cornerRadius = 16.0;
  [self.view addSubview:card];

  UILabel *rowLabel = [[UILabel alloc] initWithFrame:CGRectMake(18, 22, 230, 32)];
  rowLabel.text = @"Push Notifications";
  rowLabel.textColor = [UIColor labelColor];
  rowLabel.font = [UIFont boldSystemFontOfSize:18.0];
  [card addSubview:rowLabel];

  BOOL savedNotif = [[NSUserDefaults standardUserDefaults] boolForKey:@"notif_enabled"];
  _notifSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(282, 22, 51, 31)];
  [_notifSwitch setOn:savedNotif animated:NO];
  [_notifSwitch addTarget:self action:@selector(onToggleNotif:) forControlEvents:UIControlEventValueChanged];
  [card addSubview:_notifSwitch];

  _summaryLabel = [[UILabel alloc] initWithFrame:CGRectMake(18, 72, 317, 28)];
  _summaryLabel.text = savedNotif ? @"Notifications: Enabled" : @"Notifications: Disabled";
  _summaryLabel.textColor = [UIColor secondaryLabelColor];
  _summaryLabel.font = [UIFont systemFontOfSize:15.0];
  [card addSubview:_summaryLabel];

  NSInteger totalAdded = [[NSUserDefaults standardUserDefaults] integerForKey:@"total_added"];
  _savedCountLabel = [[UILabel alloc] initWithFrame:CGRectMake(18, 106, 317, 28)];
  _savedCountLabel.text = [NSString stringWithFormat:@"Persisted Total Added: %ld", (long)totalAdded];
  _savedCountLabel.textColor = [UIColor systemGreenColor];
  _savedCountLabel.font = [UIFont boldSystemFontOfSize:15.0];
  [card addSubview:_savedCountLabel];
}

- (void)onToggleNotif:(UISwitch *)sender {
  BOOL on = [sender isOn];
  [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"notif_enabled"];
  [[NSUserDefaults standardUserDefaults] synchronize];
  _summaryLabel.text = on ? @"Notifications: Enabled" : @"Notifications: Disabled";
}

@end

@interface TasksViewController : UIViewController {
  UITextField *_inputField;
  UIScrollView *_listScroll;
  UILabel *_countLabel;
  NSMutableArray *_tasks;
}
@end

@implementation TasksViewController

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Tasks (iOS on Linux)";
  self.view.backgroundColor = [UIColor systemBackgroundColor];

  _tasks = [NSMutableArray array];
  [_tasks addObject:@"Load ARM64 Mach-O"];
  [_tasks addObject:@"Run ObjC Blocks"];

  _inputField = [[UITextField alloc] initWithFrame:CGRectMake(20, 108, 250, 44)];
  _inputField.placeholder = @"New task title...";
  _inputField.borderStyle = UITextBorderStyleRoundedRect;
  _inputField.font = [UIFont systemFontOfSize:16.0];
  [self.view addSubview:_inputField];

  UIButton *addBtn = [UIButton buttonWithType:UIButtonTypeSystem];
  addBtn.frame = CGRectMake(280, 108, 93, 44);
  addBtn.backgroundColor = [UIColor systemBlueColor];
  [addBtn setTitle:@"Add" forState:UIControlStateNormal];
  [addBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  addBtn.layer.cornerRadius = 10.0;
  [addBtn addTarget:self action:@selector(onAddTask:) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:addBtn];

  _countLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 164, 353, 28)];
  _countLabel.textColor = [UIColor secondaryLabelColor];
  _countLabel.font = [UIFont boldSystemFontOfSize:15.0];
  [self.view addSubview:_countLabel];

  _listScroll = [[UIScrollView alloc] initWithFrame:CGRectMake(20, 200, 353, 470)];
  _listScroll.backgroundColor = [UIColor secondarySystemBackgroundColor];
  _listScroll.layer.cornerRadius = 16.0;
  [self.view addSubview:_listScroll];

  UIButton *settingsBtn = [UIButton buttonWithType:UIButtonTypeSystem];
  settingsBtn.frame = CGRectMake(20, 694, 170, 50);
  settingsBtn.backgroundColor = [UIColor systemGreenColor];
  [settingsBtn setTitle:@"Open Settings" forState:UIControlStateNormal];
  [settingsBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  settingsBtn.layer.cornerRadius = 12.0;
  [settingsBtn addTarget:self action:@selector(onOpenSettings:) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:settingsBtn];

  UIButton *clearBtn = [UIButton buttonWithType:UIButtonTypeSystem];
  clearBtn.frame = CGRectMake(203, 694, 170, 50);
  clearBtn.backgroundColor = [UIColor systemRedColor];
  [clearBtn setTitle:@"Clear All" forState:UIControlStateNormal];
  [clearBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  clearBtn.layer.cornerRadius = 12.0;
  [clearBtn addTarget:self action:@selector(onClearPrompt:) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:clearBtn];

  [self rebuildList];
}

- (void)rebuildList {
  NSArray *old = [_listScroll subviews];
  for (NSUInteger i = 0; i < [old count]; i++) {
    [(UIView *)old[i] removeFromSuperview];
  }
  NSUInteger n = [_tasks count];
  _countLabel.text = [NSString stringWithFormat:@"Tasks: %lu", (unsigned long)n];
  for (NSUInteger i = 0; i < n; i++) {
    UIView *row = [[UIView alloc] initWithFrame:CGRectMake(12, 12 + (CGFloat)i * 62.0, 329, 52)];
    row.backgroundColor = [UIColor colorWithRed:0.18 green:0.22 blue:0.32 alpha:1.0];
    row.layer.cornerRadius = 10.0;
    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, 300, 32)];
    lbl.text = [NSString stringWithFormat:@"%lu. %@", (unsigned long)(i + 1), _tasks[i]];
    lbl.textColor = [UIColor whiteColor];
    lbl.font = [UIFont systemFontOfSize:16.0];
    [row addSubview:lbl];
    [_listScroll addSubview:row];
  }
  _listScroll.contentSize = CGSizeMake(353, 24 + (CGFloat)n * 62.0);
}

- (void)onAddTask:(id)sender {
  NSString *txt = _inputField.text;
  if ([txt length] == 0) return;
  [_tasks addObject:txt];
  _inputField.text = @"";
  NSInteger total = [[NSUserDefaults standardUserDefaults] integerForKey:@"total_added"] + 1;
  [[NSUserDefaults standardUserDefaults] setInteger:total forKey:@"total_added"];
  [[NSUserDefaults standardUserDefaults] synchronize];
  [self rebuildList];
}

- (void)onOpenSettings:(id)sender {
  SettingsViewController *svc = [[SettingsViewController alloc] init];
  [self.navigationController pushViewController:svc animated:YES];
}

- (void)onClearPrompt:(id)sender {
  UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Clear Tasks?"
                                                                 message:@"Remove all tasks from the list?"
                                                          preferredStyle:UIAlertControllerStyleAlert];
  [alert addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                            style:UIAlertActionStyleCancel
                                          handler:^(UIAlertAction *a) {}]];
  [alert addAction:[UIAlertAction actionWithTitle:@"Confirm Clear"
                                            style:UIAlertActionStyleDestructive
                                          handler:^(UIAlertAction *a) {
                                            [self->_tasks removeAllObjects];
                                            [self rebuildList];
                                          }]];
  [self presentViewController:alert animated:YES completion:nil];
}

@end

@interface MultiAppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation MultiAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
  TasksViewController *root = [[TasksViewController alloc] init];
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
  self.window.rootViewController = nav;
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([MultiAppDelegate class]));
  }
}
