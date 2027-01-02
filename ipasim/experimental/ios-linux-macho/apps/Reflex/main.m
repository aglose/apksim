// A game that is played sideways, as its Info.plist says: a dot is somewhere for a moment, and wants to be hit.
#import <UIKit/UIKit.h>

@interface Dot : UIControl
@end
@implementation Dot
- (void)drawRect:(CGRect)rect {
  [self.tintColor setFill];
  [[UIBezierPath bezierPathWithOvalInRect:self.bounds] fill];
}
@end

@interface GameController : UIViewController <UIAlertViewDelegate>
@end
@implementation GameController {
  UILabel *_score, *_best;
  Dot *_dot;
  NSInteger _hits, _shown;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor colorWithRed:0.1 green:0.12 blue:0.2 alpha:1];
  CGSize size = self.view.bounds.size;
  _score = [self label:CGRectMake(70, 10, 200, 30) alignment:NSTextAlignmentLeft];
  _best = [self label:CGRectMake(size.width - 270, 10, 200, 30) alignment:NSTextAlignmentRight];
  _dot = [[Dot alloc] initWithFrame:CGRectMake(0, 0, 60, 60)];
  _dot.tintColor = [UIColor orangeColor];
  _dot.opaque = NO;
  _dot.accessibilityLabel = @"Dot";
  [_dot addTarget:self action:@selector(hit) forControlEvents:UIControlEventTouchDown];
  [self.view addSubview:_dot];
  NSLog(@"game of %gx%g on a screen of %gx%g", size.width, size.height, UIScreen.mainScreen.bounds.size.width,
        UIScreen.mainScreen.bounds.size.height);
  [self begin];
}
- (BOOL)prefersStatusBarHidden { return YES; }
- (UILabel *)label:(CGRect)frame alignment:(NSTextAlignment)alignment {
  UILabel *l = [[UILabel alloc] initWithFrame:frame];
  l.textColor = [UIColor whiteColor];
  l.font = [UIFont boldSystemFontOfSize:20];
  l.textAlignment = alignment;
  [self.view addSubview:l];
  return l;
}
- (void)begin {
  _hits = _shown = 0;
  [self move];
}
- (void)move {
  // The corners of the field and its middle, one after the other.
  CGSize s = self.view.bounds.size;
  double right = s.width - 100, bottom = s.height - 60;
  const CGPoint at[] = {{100, 80}, {right, 80}, {right, bottom}, {100, bottom}, {s.width / 2, s.height / 2}};
  _dot.center = at[_shown++ % 5];
  _score.text = [NSString stringWithFormat:@"Hits: %ld", (long)_hits];
  NSInteger best = [[NSUserDefaults standardUserDefaults] integerForKey:@"best"];
  _best.text = [NSString stringWithFormat:@"Best: %ld", (long)best];
}
- (void)hit {
  _hits++;
  [self move];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {  // beside the dot
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  if (_hits > [defaults integerForKey:@"best"]) [defaults setInteger:_hits forKey:@"best"];
  [[[UIAlertView alloc] initWithTitle:@"Missed"
                              message:[NSString stringWithFormat:@"after %ld", (long)_hits]
                             delegate:self
                    cancelButtonTitle:@"Again"
                    otherButtonTitles:nil] show];
}
- (void)alertView:(UIAlertView *)alertView didDismissWithButtonIndex:(NSInteger)index { [self begin]; }
@end

@interface ReflexDelegate : NSObject <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation ReflexDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
  self.window.rootViewController = [[GameController alloc] init];
  [self.window makeKeyAndVisible];
  return YES;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([ReflexDelegate class]));
  }
}
