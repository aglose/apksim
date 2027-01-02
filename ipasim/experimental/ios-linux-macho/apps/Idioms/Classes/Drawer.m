// A menu behind the screen that a pan uncovers, and pages of child controllers below a row of titles.
#import "Idioms.h"

@interface ChildPage : UIViewController
@end
@implementation ChildPage
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor whiteColor];
  UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, 20, 300, 30)];
  label.text = [@"Page of " stringByAppendingString:self.title];
  [self.view addSubview:label];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; NSLog(@"%@ will appear", self.title); }
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; NSLog(@"%@ did appear", self.title); }
- (void)viewDidDisappear:(BOOL)a { [super viewDidDisappear:a]; NSLog(@"%@ did disappear", self.title); }
@end

@implementation DrawerViewController {
  UIView *_menu, *_front, *_line, *_cover;
  UIViewController *_current;
  NSMutableArray *_titles;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor whiteColor];
  _menu = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 240, self.view.bounds.size.height)];
  _menu.backgroundColor = RGB(40, 40, 60);
  UIButton *entry = [UIButton buttonWithType:UIButtonTypeSystem];
  entry.frame = CGRectMake(20, 60, 160, 44);
  [entry setTitle:@"Menu entry" forState:UIControlStateNormal];
  [entry addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
  [_menu addSubview:entry];
  [self.view addSubview:_menu];
  _front = [[UIView alloc] initWithFrame:self.view.bounds];
  _front.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _front.backgroundColor = [UIColor whiteColor];
  _front.layer.shadowColor = [UIColor blackColor].CGColor;
  _front.layer.shadowOpacity = 0.5;
  _front.layer.shadowOffset = CGSizeMake(-3, 0);
  _front.layer.shadowPath = [UIBezierPath bezierPathWithRect:_front.bounds].CGPath;
  [self.view addSubview:_front];
  [_front addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)]];

  _titles = [NSMutableArray array];
  NSArray *names = @[ @"News", @"Sport", @"Music" ];
  for (int i = 0; i < 3; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(SCREEN_WIDTH / 3 * i, 0, SCREEN_WIDTH / 3, 40);
    b.tag = 100 + i;
    [b setTitle:names[i] forState:UIControlStateNormal];
    [b setTitleColor:[UIColor darkGrayColor] forState:UIControlStateNormal];
    [b setTitleColor:kThemeColor forState:UIControlStateSelected];
    [b addTarget:self action:@selector(chosen:) forControlEvents:UIControlEventTouchDown];
    [_front addSubview:b];
    [_titles addObject:b];
    ChildPage *page = [ChildPage new];
    page.title = names[i];
    [self addChildViewController:page];
    [page didMoveToParentViewController:self];
  }
  _line = [[UIView alloc] initWithFrame:CGRectMake(0, 38, SCREEN_WIDTH / 3, 2)];
  _line.backgroundColor = kThemeColor;
  [_front addSubview:_line];
  _current = self.childViewControllers[0];
  _current.view.frame = CGRectMake(0, 40, SCREEN_WIDTH, 400);
  [_front addSubview:_current.view];
  [_titles[0] setSelected:YES];
}
- (void)chosen:(UIButton *)button {
  UIViewController *to = self.childViewControllers[button.tag - 100];
  if (to == _current) return;
  for (UIButton *b in _titles) b.selected = b == button;
  to.view.frame = _current.view.frame;
  [self transitionFromViewController:_current
      toViewController:to
      duration:0.3
      options:UIViewAnimationOptionTransitionCrossDissolve
      animations:^{ self->_line.center = CGPointMake(button.center.x, self->_line.center.y); }
      completion:^(BOOL done) {
        self->_current = to;
        NSLog(@"moved to %@, finished %d", to.title, done);
      }];
}
- (void)panned:(UIPanGestureRecognizer *)pan {
  CGPoint by = [pan translationInView:self.view];
  if (pan.state == UIGestureRecognizerStateChanged) {
    CGFloat x = MIN(MAX(_front.transform.tx + by.x, 0), 240);
    _front.transform = CGAffineTransformMakeTranslation(x, 0);
    [pan setTranslation:CGPointZero inView:self.view];
  } else if (pan.state == UIGestureRecognizerStateEnded) {
    BOOL open = [pan velocityInView:self.view].x > 0 || _front.transform.tx > 200;
    [UIView animateWithDuration:0.3
        delay:0
        usingSpringWithDamping:0.8
        initialSpringVelocity:0.5
        options:UIViewAnimationOptionCurveEaseOut
        animations:^{
          self->_front.transform = open ? CGAffineTransformMakeTranslation(240, 0) : CGAffineTransformIdentity;
        }
        completion:^(BOOL done) {
          if (!open || self->_cover) return;
          self->_cover = [[UIView alloc] initWithFrame:self->_front.bounds];
          [self->_cover addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                                     action:@selector(close)]];
          [self->_front addSubview:self->_cover];
        }];
  }
}
- (void)close {
  [_cover removeFromSuperview];
  _cover = nil;
  [UIView beginAnimations:nil context:nil];
  [UIView setAnimationDuration:0.25];
  [UIView setAnimationDelegate:self];
  [UIView setAnimationDidStopSelector:@selector(closed)];
  _front.transform = CGAffineTransformIdentity;
  [UIView commitAnimations];
}
- (void)closed { NSLog(@"menu closed"); }
@end
