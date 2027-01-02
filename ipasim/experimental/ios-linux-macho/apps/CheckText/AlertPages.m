#import "Check.h"
#import "Pages.h"

@interface CTPagesController (AlertDelegates) <UIAlertViewDelegate, UIActionSheetDelegate>
@end

@implementation CTPagesController (Alerts)
- (void)button:(NSString *)title at:(CGFloat)y does:(void (^)(void))action {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.frame = CGRectMake(20, y, 240, 40);
  [b setTitle:title forState:UIControlStateNormal];
  [b addAction:[UIAction actionWithHandler:^(UIAction *a) { action(); }] forControlEvents:UIControlEventTouchUpInside];
  [self.page addSubview:b];
}
- (void)showOld {
  __weak CTPagesController *weak = self;
  [self button:@"Ask" at:10 does:^{
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"Sure?" message:@"It cannot be undone." delegate:weak
                                      cancelButtonTitle:@"No" otherButtonTitles:@"Yes", @"Later", nil];
    CHECK(a.numberOfButtons == 3 && a.cancelButtonIndex == 0 && a.firstOtherButtonIndex == 1 && !a.visible);
    [a show];
    CHECK(a.visible && weak.presentedViewController == nil);
    SAME([a buttonTitleAtIndex:2], @"Later");
  }];
  [self button:@"Sign in" at:60 does:^{
    UIAlertView *a = [[UIAlertView alloc] initWithTitle:@"Sign in" message:nil delegate:weak
                                      cancelButtonTitle:@"Cancel" otherButtonTitles:@"OK", nil];
    a.alertViewStyle = UIAlertViewStyleLoginAndPasswordInput;
    CHECK([a textFieldAtIndex:1].secureTextEntry && ![a textFieldAtIndex:0].secureTextEntry);
    [a show];
  }];
  [self button:@"Wait" at:110 does:^{
    UIAlertView *a = [[UIAlertView alloc] init];
    a.title = @"Working…";
    a.delegate = weak;
    CHECK(a.cancelButtonIndex == -1 && a.numberOfButtons == 0);
    [a show];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      [a dismissWithClickedButtonIndex:-1 animated:YES];
    });
  }];
  [self button:@"Choose" at:160 does:^{
    UIActionSheet *s = [[UIActionSheet alloc] initWithTitle:@"Photo" delegate:weak cancelButtonTitle:@"Cancel"
                                     destructiveButtonTitle:@"Remove" otherButtonTitles:@"Camera", @"Library", nil];
    CHECK(s.destructiveButtonIndex == 0 && s.firstOtherButtonIndex == 1 && s.cancelButtonIndex == 3 &&
          s.numberOfButtons == 4);
    [s showInView:weak.page];
  }];
  [self button:@"Modal" at:210 does:^{
    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(20, 100, 200, 40);
    [b setTitle:@"Close it" forState:UIControlStateNormal];
    __weak UIViewController *shown = vc;
    [b addAction:[UIAction actionWithHandler:^(UIAction *a) { [shown dismissModalViewControllerAnimated:YES]; }]
        forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:b];
    [weak presentModalViewController:vc animated:YES];
    event(@"%d", weak.modalViewController == vc);
  }];
}
- (void)willPresentAlertView:(UIAlertView *)a { event(@"will present"); }
- (void)didPresentAlertView:(UIAlertView *)a { event(@"presented"); }
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)i {
  event(@"clicked %ld", (long)i);
  [a dismissWithClickedButtonIndex:i animated:NO];  // needless, and seen in apps
  if (a.alertViewStyle == UIAlertViewStyleLoginAndPasswordInput)
    event(@"%@/%@", [a textFieldAtIndex:0].text, [a textFieldAtIndex:1].text);
}
- (void)alertView:(UIAlertView *)a willDismissWithButtonIndex:(NSInteger)i { event(@"will dismiss %ld", (long)i); }
- (void)alertView:(UIAlertView *)a didDismissWithButtonIndex:(NSInteger)i {
  event(@"dismissed %ld %d", (long)i, a.visible);
}
- (BOOL)alertViewShouldEnableFirstOtherButton:(UIAlertView *)a {
  return a.alertViewStyle != UIAlertViewStyleLoginAndPasswordInput || [a textFieldAtIndex:0].text.length > 0;
}
- (void)willPresentActionSheet:(UIActionSheet *)s { event(@"will present"); }
- (void)didPresentActionSheet:(UIActionSheet *)s { event(@"presented"); }
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)i { event(@"clicked %ld", (long)i); }
- (void)actionSheet:(UIActionSheet *)s willDismissWithButtonIndex:(NSInteger)i { event(@"will dismiss %ld", (long)i); }
- (void)actionSheet:(UIActionSheet *)s didDismissWithButtonIndex:(NSInteger)i { event(@"dismissed %ld", (long)i); }
@end
