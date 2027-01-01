// Lottie's own example screens, frames of its animations at known times, and pop's springs, decays and own properties.
@import UIKit;
#import <Lottie/Lottie.h>
#import <pop/POP.h>
#import "LottieRootViewController.h"

@interface Screen : UIViewController
@property(nonatomic, readonly) UILabel *state;
@end
@implementation Screen
- (UIButton *)button:(NSString *)title at:(CGRect)frame does:(void (^)(void))block {
  UIButton *b = [UIButton systemButtonWithPrimaryAction:[UIAction actionWithTitle:title image:nil identifier:nil
                                                                          handler:^(UIAction *a) { block(); }]];
  b.frame = frame;
  [self.view addSubview:b];
  return b;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  self.edgesForExtendedLayout = UIRectEdgeNone;
  _state = [[UILabel alloc] initWithFrame:CGRectMake(16, 8, 360, 44)];
  _state.numberOfLines = 2;
  _state.text = @"idle";
  [self.view addSubview:_state];
}
@end

// ---- Lottie ----

@interface FramesScreen : Screen
@end
@implementation FramesScreen {
  LOTAnimationView *_shape, *_logo;
  LOTColorValueCallback *_green;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Frames";
  _shape = [LOTAnimationView animationNamed:@"setValueTest"];
  _shape.frame = CGRectMake(20, 60, 300, 300);
  _shape.backgroundColor = UIColor.blackColor;
  _shape.isAccessibilityElement = YES;
  _shape.accessibilityLabel = @"shape";
  [self.view addSubview:_shape];
  [self button:@"Step" at:CGRectMake(10, 370, 70, 40) does:^{
    double frame = self->_shape.animationProgress * 49 + 12;
    [self show:frame > 48 ? 0 : frame];
  }];
  [self button:@"Green" at:CGRectMake(90, 370, 70, 40) does:^{
    self->_green = [LOTColorValueCallback withCGColor:UIColor.greenColor.CGColor];
    LOTKeypath *path = [LOTKeypath keypathWithString:@"Shape Layer 1.**.Fill 1.Color"];
    [self->_shape setValueDelegate:self->_green forKeypath:path];
    self.state.text = [NSString stringWithFormat:@"%@", [self->_shape keysForKeyPath:path].firstObject];
  }];
  [self button:@"Play" at:CGRectMake(170, 370, 70, 40) does:^{
    CFTimeInterval start = CACurrentMediaTime();
    self->_shape.animationSpeed = 2;
    self->_shape.animationProgress = 0;  // it goes on from where it is
    [self->_shape playFromProgress:0 toProgress:1 withCompletion:^(BOOL finished) {
      double took = CACurrentMediaTime() - start, is = self->_shape.animationDuration / 2;
      NSLog(@"played for %.2f s of %.2f", took, is);
      self.state.text = [NSString stringWithFormat:@"played %d, too short %d", finished, took < is - 0.1];
    }];
  }];
  [self button:@"Logo" at:CGRectMake(250, 370, 70, 40) does:^{
    self->_logo = [LOTAnimationView animationNamed:@"LottieLogo1"];
    self->_logo.frame = CGRectMake(60, 420, 270, 270);
    self->_logo.contentMode = UIViewContentModeScaleAspectFill;
    self->_logo.clipsToBounds = YES;
    [self.view addSubview:self->_logo];
    [self->_logo setProgressWithFrame:@110];
    self.state.text = @"logo";
  }];
  [self show:0];
}
- (void)show:(double)frame {
  [_shape setProgressWithFrame:@(frame)];
  self.state.text = [NSString stringWithFormat:@"frame %g", frame];
}
@end

// ---- pop ----

@interface PopScreen : Screen <POPAnimationDelegate>
@end
@implementation PopScreen {
  UIView *_box;
  CGPoint _held;  // where the box was when the finger took it
  UILabel *_count;
  CGFloat _highest;
  NSMutableArray *_events;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Pop";
  _events = [NSMutableArray array];
  _box = [[UIView alloc] initWithFrame:CGRectMake(20, 200, 80, 80)];
  _box.backgroundColor = UIColor.redColor;
  _box.isAccessibilityElement = YES;
  _box.accessibilityLabel = @"box";
  [_box addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
  [self.view addSubview:_box];
  _count = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, 200, 30)];
  _count.text = @"0 points";
  [self.view addSubview:_count];
  [self button:@"Spring" at:CGRectMake(10, 60, 70, 40) does:^{ [self spring]; }];
  [self button:@"Colour" at:CGRectMake(85, 60, 70, 40) does:^{ [self colour]; }];
  [self button:@"Count" at:CGRectMake(160, 60, 70, 40) does:^{ [self count]; }];
  [self button:@"Shrink" at:CGRectMake(235, 60, 70, 40) does:^{ [self shrink]; }];
  [self button:@"Home" at:CGRectMake(310, 60, 70, 40) does:^{ [self home]; }];
}
- (void)spring {
  POPSpringAnimation *a = [POPSpringAnimation animationWithPropertyNamed:kPOPViewCenter];
  a.toValue = [NSValue valueWithCGPoint:CGPointMake(300, 240)];
  a.springBounciness = 16;
  a.springSpeed = 8;
  a.delegate = self;
  _highest = 0;
  __weak PopScreen *me = self;
  a.animationDidApplyBlock = ^(POPAnimation *x) {
    PopScreen *s = me;
    if (s) s->_highest = MAX(s->_highest, s->_box.center.x);
  };
  a.completionBlock = ^(POPAnimation *x, BOOL finished) {
    PopScreen *s = me;
    [s->_events addObject:@"block"];
    s.state.text = [NSString stringWithFormat:@"sprang to %g, over it %d, %@", s->_box.center.x, s->_highest > 305,
                                              [s->_events componentsJoinedByString:@" "]];
  };
  [_events removeAllObjects];
  [_box pop_addAnimation:a forKey:@"move"];
}
- (void)pop_animationDidStart:(POPAnimation *)a { [_events addObject:@"start"]; }
- (void)pop_animationDidReachToValue:(POPAnimation *)a {
  if (![_events containsObject:@"reach"]) [_events addObject:@"reach"];
}
- (void)pop_animationDidStop:(POPAnimation *)a finished:(BOOL)finished { [_events addObject:@"stop"]; }
- (void)colour {
  POPBasicAnimation *a = [POPBasicAnimation easeInEaseOutAnimation];
  a.property = [POPAnimatableProperty propertyWithName:kPOPViewBackgroundColor];
  a.toValue = UIColor.blueColor;
  a.duration = 0.3;
  a.completionBlock = ^(POPAnimation *x, BOOL finished) { self.state.text = @"coloured"; };
  [_box pop_addAnimation:a forKey:@"colour"];
  POPBasicAnimation *round = [POPBasicAnimation animationWithPropertyNamed:kPOPLayerCornerRadius];
  round.toValue = @40;
  [_box.layer pop_addAnimation:round forKey:@"round"];
}
// A property of our own, as the README shows it for a label that counts.
- (void)count {
  POPBasicAnimation *a = [POPBasicAnimation linearAnimation];
  a.property = [POPAnimatableProperty propertyWithName:@"dev.apksim.points"
                                           initializer:^(POPMutableAnimatableProperty *p) {
                                             p.readBlock = ^(UILabel *l, CGFloat values[]) {
                                               values[0] = l.text.doubleValue;
                                             };
                                             p.writeBlock = ^(UILabel *l, const CGFloat values[]) {
                                               l.text = [NSString stringWithFormat:@"%.0f points", values[0]];
                                             };
                                             p.threshold = 1;
                                           }];
  a.fromValue = @0;
  a.toValue = @500;
  a.duration = 0.5;
  a.completionBlock = ^(POPAnimation *x, BOOL finished) { self.state.text = @"counted"; };
  [_count pop_addAnimation:a forKey:@"count"];
}
- (void)shrink {
  POPSpringAnimation *a = [POPSpringAnimation animationWithPropertyNamed:kPOPLayerScaleXY];
  a.toValue = [NSValue valueWithCGSize:CGSizeMake(0.5, 0.5)];
  a.velocity = [NSValue valueWithCGSize:CGSizeMake(-2, -2)];
  a.completionBlock = ^(POPAnimation *x, BOOL finished) {
    self.state.text = [NSString stringWithFormat:@"shrunk to %.2f", self->_box.layer.affineTransform.a];
  };
  [_box.layer pop_addAnimation:a forKey:@"size"];
}
- (void)home {
  [_box pop_removeAllAnimations];
  [_box.layer pop_removeAllAnimations];
  _box.layer.transform = CATransform3DIdentity;
  _box.center = CGPointMake(60, 240);
  self.state.text = @"home";
}
- (void)drag:(UIPanGestureRecognizer *)g {
  if (g.state == UIGestureRecognizerStateBegan) {
    [_box.layer pop_removeAllAnimations];
    _held = _box.center;
  }
  CGPoint by = [g translationInView:self.view];
  _box.center = CGPointMake(_held.x + by.x, _held.y + by.y);
  if (g.state != UIGestureRecognizerStateEnded) return;
  CGFloat from = _box.center.x;
  POPDecayAnimation *a = [POPDecayAnimation animationWithPropertyNamed:kPOPLayerPositionX];
  a.velocity = @([g velocityInView:self.view].x);
  a.deceleration = 0.99;
  a.completionBlock = ^(POPAnimation *x, BOOL finished) {
    self.state.text = [NSString stringWithFormat:@"rolled on %d", self->_box.center.x > from + 5];
  };
  [_box.layer pop_addAnimation:a forKey:@"roll"];
}
@end

@interface RootScreen : UITableViewController
@end
@implementation RootScreen
- (NSArray *)rows {
  return @[
    @[ @"Lottie's example", LottieRootViewController.class ], @[ @"Frames", FramesScreen.class ],
    @[ @"Pop", PopScreen.class ]
  ];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.rows.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = self.rows[i.row][0];
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [self.navigationController pushViewController:[[self.rows[i.row][1] alloc] init] animated:YES];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  RootScreen *root = [[RootScreen alloc] init];
  root.title = @"Motion";
  self.window.backgroundColor = UIColor.whiteColor;
  self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:root];
  [self.window makeKeyAndVisible];
  return YES;
}
@end
int main(int argc, char *argv[]) {
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
  }
}
