// SCREEN=1: AVKit's player inside another view, which check.py lets fill the screen and come back.
#import <AVKit/AVKit.h>
#import "Check.h"
@interface Screen : UIViewController <AVPlayerViewControllerDelegate>
@end
@implementation Screen {
  AVPlayerViewController *_player;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  AVPlayerItem *item = [AVPlayerItem playerItemWithURL:[[NSBundle mainBundle] URLForResource:@"texts" withExtension:@"mp4"]];
  AVMutableMetadataItem *title = [AVMutableMetadataItem metadataItem];
  title.identifier = AVMetadataCommonIdentifierTitle;
  title.value = @"Of Numbers";
  title.extendedLanguageTag = @"und";
  item.externalMetadata = @[ title ];
  _player = [AVPlayerViewController new];
  _player.player = [AVPlayer playerWithPlayerItem:item];
  _player.player.defaultRate = 0.5;
  _player.delegate = self;
  _player.entersFullScreenWhenPlaybackBegins = _player.exitsFullScreenWhenPlaybackEnds = YES;
  [self addChildViewController:_player];
  _player.view.frame = CGRectMake(20, 100, 320, 200);
  [self.view addSubview:_player.view];
  [_player didMoveToParentViewController:self];
}
- (void)playerViewController:(AVPlayerViewController *)p willBeginFullScreenPresentationWithAnimationCoordinator:(id<UIViewControllerTransitionCoordinator>)c {
  NSLog(@"BEGINS %d", c != nil);
  [c animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> x) {
    NSLog(@"THERE");
    if (getenv("COVER")) dispatch_async(dispatch_get_main_queue(), ^{ [self cover:strcmp(getenv("COVER"), "full") != 0]; });
  }];
}
// COVER: something lies over the full screen, and both are dismissed.
- (void)cover:(BOOL)page {
  UIViewController *over = [UIViewController new];
  over.view.backgroundColor = UIColor.yellowColor;
  over.modalPresentationStyle = page ? UIModalPresentationPageSheet : UIModalPresentationFullScreen;
  [self.presentedViewController presentViewController:over animated:NO completion:^{
    [self dismissViewControllerAnimated:NO completion:^{ NSLog(@"UNCOVERED"); }];
  }];
}
- (void)playerViewController:(AVPlayerViewController *)p willEndFullScreenPresentationWithAnimationCoordinator:(id<UIViewControllerTransitionCoordinator>)c {
  NSLog(@"ENDS %d", c != nil);
}
- (void)playerViewController:(AVPlayerViewController *)p restoreUserInterfaceForFullScreenExitWithCompletionHandler:(void (^)(BOOL))handler {
  NSLog(@"RESTORE");
  handler(YES);
}
@end
@interface ScreenApp : UIResponder <UIApplicationDelegate>
@property (nonatomic) UIWindow *window;
@end
@implementation ScreenApp
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [Screen new];
  [self.window makeKeyAndVisible];
  return YES;
}
@end
int checkScreen(int argc, char **argv) { return UIApplicationMain(argc, argv, nil, @"ScreenApp"); }
