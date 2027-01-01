#import <UIKit/UIKit.h>
#include <limits.h>
#include "engine.h"
#import "TerminalView.h"

@interface TetraController : UIViewController <TerminalViewDelegate>
@property (nonatomic) Game *game;
- (void)save;
@end

@implementation TetraController {
  TerminalView *_terminal;
  UILabel *_status;
  Saver *_saver;
}

static void output(void *context, const char *utf8, TetraStyle style) {
  TerminalView *terminal = (__bridge TerminalView *)context;
  screen_append(terminal.screen, utf8, style);
  [terminal changed];
}

static void saved(void *context, int saves) {
  UILabel *status = (__bridge UILabel *)context;
  status.text = [NSString stringWithFormat:@"saved %d×", saves];
}

static void failure(void *context, const char *text) {
  NSLog(@"FAIL %s", text);
  output(context, text, kStyleError);
}

- (NSString *)savePath {
  return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"tetra.save"];
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor colorWithRed:0.05 green:0.09 blue:0.07 alpha:1];
  _terminal = [[TerminalView alloc] initWithFrame:CGRectZero];
  _terminal.delegate = self;
  _terminal.translatesAutoresizingMaskIntoConstraints = NO;
  UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
  bar.barStyle = UIBarStyleBlack;
  NSMutableArray *items = [NSMutableArray array];
  for (NSString *command in @[ @"look", @"inventory", @"score" ]) {
    [items addObject:[[UIBarButtonItem alloc] initWithTitle:command style:UIBarButtonItemStylePlain target:self action:@selector(quick:)]];
    [items addObject:[UIBarButtonItem flexibleSpaceItem]];
  }
  [items addObject:[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:_terminal action:@selector(resignFirstResponder)]];
  bar.items = items;
  _terminal.inputAccessoryView = bar;
  _status = [UILabel new];
  _status.font = [UIFont fontWithName:@"Menlo-Regular" size:11];
  _status.textColor = [UIColor colorWithWhite:1 alpha:0.6];
  _status.text = @"new game";
  _status.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:_terminal];
  [self.view addSubview:_status];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [_terminal.topAnchor constraintEqualToAnchor:safe.topAnchor], [_terminal.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
    [_terminal.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
    [_terminal.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
    [_status.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-10],
    [_status.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
  ]];

  const char *error = NULL;
  char path[PATH_MAX];
  CFURLRef url = CFBundleCopyResourceURL(CFBundleGetMainBundle(), CFSTR("world"), CFSTR("txt"), NULL);
  if (!url || !CFURLGetFileSystemRepresentation(url, true, (UInt8 *)path, sizeof path)) error = "world.txt is not in the bundle";
  if (url) CFRelease(url);
  if (!error) self.game = game_create(path, &error);
  if (!self.game) {
    output((__bridge void *)_terminal, error, kStyleError);
    return;
  }
  bool restored = save_restore(self.game, self.savePath.fileSystemRepresentation);
  if (restored) _status.text = @"restored";
  _saver = saver_start(self.savePath.fileSystemRepresentation, saved, (__bridge void *)_status);
  screen_set_title(_terminal.screen, self.game->title);
  game_set_output(self.game, output, (__bridge void *)_terminal);
  game_say(self.game, kStylePlain, restored ? "Where were we?" : "Type help for what you can do.");
  game_run(self.game, "look");
  self.game->turns--;
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [_terminal becomeFirstResponder];
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

- (void)quick:(UIBarButtonItem *)item {
  _terminal.line = item.title;
  [_terminal submit];
}

- (void)save { if (_saver) saver_save(_saver, self.game); }

- (void)terminalView:(TerminalView *)view didEnterLine:(NSString *)line {
  void *terminal = (__bridge void *)view;
  output(terminal, [@"> " stringByAppendingString:line].UTF8String, kStyleEcho);
  if (!self.game) return;
  int number = 0;
  if ([line isEqualToString:@"selftest"]) {
    NSUInteger before = view.drawCount;
    int checks = selftest_run(failure, terminal, NSTemporaryDirectory().fileSystemRepresentation);
    output(terminal, [NSString stringWithFormat:@"selftest: %d checks done", checks].UTF8String, kStyleTitle);
    NSCAssert(before == view.drawCount, @"drew while it was running");
  } else if (sscanf(line.UTF8String, "flood %d", &number) == 1) {
    // As many lines as wanted, one drawing.
    NSUInteger before = view.drawCount;
    for (int i = 1; i <= number; i++) game_say(self.game, kStylePlain, "%04d %s", i, i % 2 ? "tick" : "tock");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_main_queue(), ^{
      game_say(self.game, kStyleTitle, "%d lines, %lu drawings, %ld kept", number, (unsigned long)(view.drawCount - before), screen_line_count(view.screen));
    });
  } else {
    game_run(self.game, line.UTF8String);
    [self save];
  }
}

- (void)dealloc {
  if (_saver) saver_stop(_saver);
  game_free(_game);
}

@end

@interface TetraDelegate : NSObject <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation TetraDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [TetraController new];
  [self.window makeKeyAndVisible];
  return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application { [(TetraController *)self.window.rootViewController save]; }

@end
