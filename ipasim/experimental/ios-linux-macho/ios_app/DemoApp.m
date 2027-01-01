#import <UIKit/UIKit.h>

@interface MainViewController : UIViewController {
  NSInteger _count;
  BOOL _dark;
  UILabel *_titleLabel;
  UILabel *_subtitleLabel;
  UILabel *_countLabel;
  UILabel *_statusLabel;
  UIButton *_incButton;
  UIButton *_resetButton;
  UIButton *_themeButton;
}
- (void)onIncrement:(id)sender;
- (void)onReset:(id)sender;
- (void)onToggleTheme:(id)sender;
@end

@implementation MainViewController

- (void)viewDidLoad {
  [super viewDidLoad];
  _count = 0;
  _dark = YES;

  self.view.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.12 alpha:1.0];

  _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(24, 72, 345, 42)];
  _titleLabel.text = @"Real iOS IPA on Linux";
  _titleLabel.textColor = [UIColor whiteColor];
  _titleLabel.font = [UIFont boldSystemFontOfSize:26];
  _titleLabel.textAlignment = NSTextAlignmentCenter;
  [self.view addSubview:_titleLabel];

  _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectMake(24, 118, 345, 28)];
  _subtitleLabel.text = @"Native ARM64 Mach-O in Ubuntu Docker";
  _subtitleLabel.textColor = [UIColor colorWithRed:0.62 green:0.70 blue:0.86 alpha:1.0];
  _subtitleLabel.font = [UIFont systemFontOfSize:14];
  _subtitleLabel.textAlignment = NSTextAlignmentCenter;
  [self.view addSubview:_subtitleLabel];

  UIView *card = [[UIView alloc] initWithFrame:CGRectMake(24, 176, 345, 160)];
  card.backgroundColor = [UIColor colorWithRed:0.12 green:0.15 blue:0.22 alpha:1.0];
  [self.view addSubview:card];

  _countLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 32, 313, 56)];
  _countLabel.text = @"Count: 0";
  _countLabel.textColor = [UIColor colorWithRed:0.36 green:0.85 blue:0.96 alpha:1.0];
  _countLabel.font = [UIFont boldSystemFontOfSize:36];
  _countLabel.textAlignment = NSTextAlignmentCenter;
  [card addSubview:_countLabel];

  _statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 102, 313, 32)];
  _statusLabel.text = @"Status: Ready (ARM64 Mach-O)";
  _statusLabel.textColor = [UIColor colorWithRed:0.65 green:0.90 blue:0.65 alpha:1.0];
  _statusLabel.font = [UIFont systemFontOfSize:15];
  _statusLabel.textAlignment = NSTextAlignmentCenter;
  [card addSubview:_statusLabel];

  _incButton = [UIButton buttonWithType:UIButtonTypeSystem];
  _incButton.frame = CGRectMake(24, 370, 345, 56);
  _incButton.backgroundColor = [UIColor colorWithRed:0.18 green:0.48 blue:0.96 alpha:1.0];
  [_incButton setTitle:@"Increment" forState:UIControlStateNormal];
  [_incButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  [_incButton addTarget:self action:@selector(onIncrement:) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:_incButton];

  _resetButton = [UIButton buttonWithType:UIButtonTypeSystem];
  _resetButton.frame = CGRectMake(24, 444, 164, 52);
  _resetButton.backgroundColor = [UIColor colorWithRed:0.82 green:0.28 blue:0.32 alpha:1.0];
  [_resetButton setTitle:@"Reset" forState:UIControlStateNormal];
  [_resetButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  [_resetButton addTarget:self action:@selector(onReset:) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:_resetButton];

  _themeButton = [UIButton buttonWithType:UIButtonTypeSystem];
  _themeButton.frame = CGRectMake(205, 444, 164, 52);
  _themeButton.backgroundColor = [UIColor colorWithRed:0.24 green:0.66 blue:0.46 alpha:1.0];
  [_themeButton setTitle:@"Toggle Theme" forState:UIControlStateNormal];
  [_themeButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  [_themeButton addTarget:self action:@selector(onToggleTheme:) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:_themeButton];
}

- (void)onIncrement:(id)sender {
  (void)sender;
  _count += 1;
  _countLabel.text = [NSString stringWithFormat:@"Count: %ld", (long)_count];
  _statusLabel.text = [NSString stringWithFormat:@"Status: Tapped %ldx in Linux", (long)_count];
}

- (void)onReset:(id)sender {
  (void)sender;
  _count = 0;
  _countLabel.text = @"Count: 0";
  _statusLabel.text = @"Status: Reset to 0";
}

- (void)onToggleTheme:(id)sender {
  (void)sender;
  _dark = !_dark;
  if (_dark) {
    self.view.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.12 alpha:1.0];
    _titleLabel.textColor = [UIColor whiteColor];
    _statusLabel.text = @"Theme: Dark";
  } else {
    self.view.backgroundColor = [UIColor colorWithRed:0.94 green:0.95 blue:0.98 alpha:1.0];
    _titleLabel.textColor = [UIColor colorWithRed:0.08 green:0.10 blue:0.16 alpha:1.0];
    _statusLabel.text = @"Theme: Light";
  }
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
  (void)application;
  (void)launchOptions;
  self.window = [[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 393, 852)];
  self.window.rootViewController = [[MainViewController alloc] init];
  [self.window makeKeyAndVisible];
  return YES;
}

@end

int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
  }
}
