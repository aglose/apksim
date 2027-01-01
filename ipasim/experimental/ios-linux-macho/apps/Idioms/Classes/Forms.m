// A login form with everything set through attributes and notifications, a popup that a view controller presents over
// its own screen, a transition of the app's own from a button, and boxes that are moved by their frames.
#import "Idioms.h"

@interface UIView (Frame)
@property(nonatomic) CGFloat x, y, width, height;
@end
@implementation UIView (Frame)
- (CGFloat)x { return self.frame.origin.x; }
- (void)setX:(CGFloat)x { CGRect f = self.frame; f.origin.x = x; self.frame = f; }
- (CGFloat)y { return self.frame.origin.y; }
- (void)setY:(CGFloat)y { CGRect f = self.frame; f.origin.y = y; self.frame = f; }
- (CGFloat)width { return self.frame.size.width; }
- (void)setWidth:(CGFloat)w { CGRect f = self.frame; f.size.width = w; self.frame = f; }
- (CGFloat)height { return self.frame.size.height; }
- (void)setHeight:(CGFloat)h { CGRect f = self.frame; f.size.height = h; self.frame = f; }
@end

// A card in the middle over the screen that presents it, which shows through.
@interface PopupViewController : UIViewController
@property(nonatomic, copy) void (^picked)(NSString *);
@end
@implementation PopupViewController {
  UIView *_card;
}
- (instancetype)init {
  if ((self = [super init])) {
    self.modalPresentationStyle = UIModalPresentationOverCurrentContext;
    self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  }
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.4];
  _card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 260, 160)];
  _card.center = self.view.center;
  _card.backgroundColor = [UIColor whiteColor];
  _card.layer.cornerRadius = 10;
  _card.clipsToBounds = YES;
  [self.view addSubview:_card];
  NSArray *names = @[ @"First", @"Second", @"Third" ];
  for (int i = 0; i < 3; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    b.frame = CGRectMake(0, 10 + 45 * i, 260, 45);
    [b setTitle:names[i] forState:UIControlStateNormal];
    [b addTarget:self action:@selector(pick:) forControlEvents:UIControlEventTouchUpInside];
    [_card addSubview:b];
  }
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
  pop.duration = 0.3;
  pop.values = @[
    [NSValue valueWithCATransform3D:CATransform3DMakeScale(0.8, 0.8, 1)],
    [NSValue valueWithCATransform3D:CATransform3DMakeScale(1.1, 1.1, 1)],
    [NSValue valueWithCATransform3D:CATransform3DIdentity]
  ];
  [_card.layer addAnimation:pop forKey:nil];
}
- (void)pick:(UIButton *)b {
  [self dismissViewControllerAnimated:YES completion:^{ if (self.picked) self.picked(b.currentTitle); }];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  CGPoint p = [touches.anyObject locationInView:self.view];
  if (!CGRectContainsPoint(_card.frame, p)) [self dismissViewControllerAnimated:YES completion:nil];
}
@end

// The next screen opens as a circle from where the button is.
@interface CircleTransition : NSObject <UIViewControllerAnimatedTransitioning, CAAnimationDelegate>
@property(nonatomic) BOOL closing;
@property(nonatomic) CGRect from;
@end
@implementation CircleTransition {
  id<UIViewControllerContextTransitioning> _context;
}
- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)context { return 0.3; }
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
  _context = context;
  UIView *container = [context containerView];
  UIViewController *to = [context viewControllerForKey:UITransitionContextToViewControllerKey],
                   *from = [context viewControllerForKey:UITransitionContextFromViewControllerKey];
  UIView *view = _closing ? from.view : to.view;
  if (!_closing) [container addSubview:to.view];
  UIBezierPath *small = [UIBezierPath bezierPathWithOvalInRect:_from],
               *large = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(_from, -1000, -1000)];
  CAShapeLayer *mask = [CAShapeLayer layer];
  mask.path = _closing ? small.CGPath : large.CGPath;
  view.layer.mask = mask;
  CABasicAnimation *grow = [CABasicAnimation animationWithKeyPath:@"path"];
  grow.fromValue = (__bridge id)(_closing ? large.CGPath : small.CGPath);
  grow.toValue = (__bridge id)(_closing ? small.CGPath : large.CGPath);
  grow.duration = [self transitionDuration:context];
  grow.delegate = self;
  [grow setValue:view forKey:@"view"];
  [mask addAnimation:grow forKey:@"path"];
}
- (void)animationDidStop:(CAAnimation *)animation finished:(BOOL)finished {
  UIView *view = [animation valueForKey:@"view"];
  view.layer.mask = nil;
  [_context completeTransition:![_context transitionWasCancelled]];
  _context = nil;
  NSLog(@"circle %@", _closing ? @"closed" : @"open");
}
@end

@interface FormViewController () <UITextFieldDelegate, UIViewControllerTransitioningDelegate>
@end
@implementation FormViewController {
  UITextField *_user, *_password;
  UIButton *_login, *_agree, *_circle;
  UILabel *_state;
  UIView *_box;
}
- (UITextField *)field:(NSString *)placeholder at:(CGFloat)y {
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(20, y, SCREEN_WIDTH - 40, 44)];
  f.attributedPlaceholder =
      [[NSAttributedString alloc] initWithString:placeholder
                                      attributes:@{NSForegroundColorAttributeName : RGB(150, 150, 255)}];
  UILabel *left = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 40, 44)];
  left.text = @" @";
  f.leftView = left;
  f.leftViewMode = UITextFieldViewModeAlways;
  f.delegate = self;
  f.returnKeyType = UIReturnKeyNext;
  CALayer *line = [CALayer layer];
  line.frame = CGRectMake(0, 43, f.width, 1);
  line.backgroundColor = [UIColor lightGrayColor].CGColor;
  [f.layer addSublayer:line];
  [self.view addSubview:f];
  return f;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor whiteColor];
  self.definesPresentationContext = YES;
  _user = [self field:@"Phone number" at:20];
  _user.keyboardType = UIKeyboardTypeNumberPad;
  _password = [self field:@"Password" at:70];
  _password.secureTextEntry = YES;
  _password.returnKeyType = UIReturnKeyDone;
  _login = [UIButton buttonWithType:UIButtonTypeCustom];
  _login.frame = CGRectMake(20, 140, SCREEN_WIDTH - 40, 44);
  [_login setTitle:@"Log in now" forState:UIControlStateNormal];
  [_login setBackgroundImage:[[self gradient] stretchableImageWithLeftCapWidth:5 topCapHeight:5]
                    forState:UIControlStateNormal];
  [_login setBackgroundImage:imageOfColor([UIColor lightGrayColor], CGSizeMake(1, 1)) forState:UIControlStateDisabled];
  _login.layer.cornerRadius = 22;
  _login.layer.masksToBounds = YES;
  _login.enabled = NO;
  [_login addTarget:self action:@selector(login) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:_login];
  _agree = [UIButton buttonWithType:UIButtonTypeCustom];
  _agree.frame = CGRectMake(20, 195, 220, 30);
  [_agree setImage:disc([UIColor lightGrayColor], 16) forState:UIControlStateNormal];
  [_agree setImage:disc(RGB(0, 160, 90), 16) forState:UIControlStateSelected];
  _agree.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
  _agree.titleEdgeInsets = UIEdgeInsetsMake(0, 8, 0, -8);
  NSMutableAttributedString *terms =
      [[NSMutableAttributedString alloc] initWithString:@"I agree to the terms"
                                             attributes:@{NSFontAttributeName : [UIFont systemFontOfSize:14]}];
  NSRange range = [terms.string rangeOfString:@"terms"];
  [terms addAttributes:@{
    NSForegroundColorAttributeName : kThemeColor,
    NSUnderlineStyleAttributeName : @(NSUnderlineStyleSingle)
  }
                 range:range];
  [_agree setAttributedTitle:terms forState:UIControlStateNormal];
  [_agree addTarget:self action:@selector(agree:) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:_agree];
  _state = [[UILabel alloc] initWithFrame:CGRectMake(20, 235, SCREEN_WIDTH - 40, 30)];
  [self.view addSubview:_state];
  NSArray *names = @[ @"Popup", @"Circle", @"Move" ];
  for (int i = 0; i < 3; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(20 + 90 * i, 280, 80, 40);
    [b setTitle:names[i] forState:UIControlStateNormal];
    [b addTarget:self
                  action:NSSelectorFromString([names[i] lowercaseString])
        forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:b];
    if (i == 1) _circle = b;
  }
  _box = [[UIView alloc] initWithFrame:CGRectMake(20, 340, 60, 60)];
  _box.backgroundColor = RGB(60, 60, 160);
  [self.view addSubview:_box];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  [center addObserver:self selector:@selector(changed:) name:UITextFieldTextDidChangeNotification object:nil];
  [center addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillShowNotification object:nil];
  [center addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillHideNotification object:nil];
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (UIImage *)gradient {
  CAGradientLayer *layer = [CAGradientLayer layer];
  layer.frame = CGRectMake(0, 0, 100, 44);
  layer.colors = @[ (id)RGB(255, 140, 0).CGColor, (id)RGB(220, 60, 40).CGColor ];
  layer.startPoint = CGPointMake(0, 0.5);
  layer.endPoint = CGPointMake(1, 0.5);
  UIGraphicsBeginImageContext(layer.frame.size);
  [layer renderInContext:UIGraphicsGetCurrentContext()];
  UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return image;
}
- (void)changed:(NSNotification *)note {
  UITextField *field = note.object;
  if (!field.markedTextRange && field == _user && field.text.length > 11) field.text = [field.text substringToIndex:11];
  _login.enabled = _user.text.length >= 3 && _password.text.length >= 3 && _agree.selected;
}
- (void)agree:(UIButton *)b {
  b.selected = !b.selected;
  [self changed:nil];
}
- (void)keyboard:(NSNotification *)note {
  CGRect end = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
  NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
  UIViewAnimationCurve curve = [note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
  CGRect bounds = [note.userInfo[UIKeyboardBoundsUserInfoKey] CGRectValue];
  BOOL same = bounds.size.height == end.size.height && bounds.origin.y == 0;
  NSLog(@"keyboard %@ in %d ms%@", end.origin.y < SCREEN_HEIGHT ? @"comes" : @"goes", (int)(duration * 1000),
        same ? @"" : @", bounds wrong");
  [UIView beginAnimations:nil context:NULL];
  [UIView setAnimationDuration:duration];
  [UIView setAnimationCurve:curve];
  _box.y = end.origin.y < SCREEN_HEIGHT ? 300 : 340;
  [UIView commitAnimations];
}
- (BOOL)textField:(UITextField *)field
    shouldChangeCharactersInRange:(NSRange)range
                replacementString:(NSString *)string {
  if (field != _user) return YES;
  NSCharacterSet *others = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
  return [string isEqualToString:[[string componentsSeparatedByCharactersInSet:others] componentsJoinedByString:@""]];
}
- (BOOL)textFieldShouldReturn:(UITextField *)field {
  if (field == _user) [_password becomeFirstResponder];
  else [field resignFirstResponder];
  return YES;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self.view endEditing:YES]; }
- (void)login {
  [self.view endEditing:YES];
  _state.text = [NSString stringWithFormat:@"hello %@", _user.text];
  CAKeyframeAnimation *shake = [CAKeyframeAnimation animationWithKeyPath:@"position.x"];
  CGFloat x = _login.layer.position.x;
  shake.values = @[ @(x - 8), @(x + 8), @(x - 8), @(x) ];
  shake.duration = 0.2;
  [_login.layer addAnimation:shake forKey:@"shake"];
}
- (void)popup {
  PopupViewController *popup = [PopupViewController new];
  popup.picked = ^(NSString *name) { self->_state.text = [@"picked " stringByAppendingString:name]; };
  [self presentViewController:popup animated:YES completion:nil];
}
- (void)circle {
  UIViewController *next = [UIViewController new];
  next.view.backgroundColor = RGB(0, 160, 90);
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.frame = CGRectMake(20, 100, 120, 44);
  [b setTitle:@"Shrink" forState:UIControlStateNormal];
  [b addTarget:self action:@selector(shrink) forControlEvents:UIControlEventTouchUpInside];
  [next.view addSubview:b];
  next.transitioningDelegate = self;
  next.modalPresentationStyle = UIModalPresentationCustom;
  [self presentViewController:next animated:YES completion:nil];
}
- (void)shrink { [self dismissViewControllerAnimated:YES completion:nil]; }
- (CircleTransition *)transition:(BOOL)closing {
  CircleTransition *t = [CircleTransition new];
  t.closing = closing;
  t.from = [_circle convertRect:_circle.bounds toView:nil];
  return t;
}
- (id<UIViewControllerAnimatedTransitioning>)animationControllerForPresentedController:(UIViewController *)a
                                                                  presentingController:(UIViewController *)b
                                                                      sourceController:(UIViewController *)c {
  return [self transition:NO];
}
- (id<UIViewControllerAnimatedTransitioning>)animationControllerForDismissedController:(UIViewController *)a {
  return [self transition:YES];
}
- (void)move {
  [UIView animateWithDuration:0.2
      delay:0
      options:UIViewAnimationOptionCurveEaseInOut
      animations:^{ self->_box.x = 200; }
      completion:^(BOOL done) {
        [UIView animateWithDuration:0.2
            animations:^{ self->_box.transform = CGAffineTransformMakeRotation(M_PI_4); }
            completion:^(BOOL also) {
              [UIView transitionWithView:self->_box
                  duration:0.2
                  options:UIViewAnimationOptionTransitionFlipFromLeft
                  animations:^{ self->_box.backgroundColor = RGB(0, 160, 90); }
                  completion:^(BOOL at) {
                    self->_state.text = [NSString stringWithFormat:@"moved to %d", (int)self->_box.center.x];
                  }];
            }];
      }];
}
@end
