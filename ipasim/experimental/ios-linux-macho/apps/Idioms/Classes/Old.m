// Written as before iOS 6: old names of enums and properties, and UILocalNotification.
#import "Idioms.h"

@interface OldViewController () <UISearchBarDelegate, UITextFieldDelegate, UIPopoverControllerDelegate>
@end
@implementation OldViewController {
  UILabel *_label;
  UITextField *_field;
  UIPopoverController *_popover;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor whiteColor];
  self.wantsFullScreenLayout = NO;
  self.contentSizeForViewInPopover = CGSizeMake(320, 480);
  UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, SCREEN_WIDTH, 56)];
  bar.placeholder = @"In the middle";
  bar.delegate = self;
  [bar setPositionAdjustment:UIOffsetMake(100, 0) forSearchBarIcon:UISearchBarIconSearch];
  bar.searchTextPositionAdjustment = UIOffsetMake(10, 0);
  [self.view addSubview:bar];
  _label = [[UILabel alloc] initWithFrame:CGRectMake(20, 70, SCREEN_WIDTH - 40, 60)];
  _label.textAlignment = UITextAlignmentCenter;
  _label.lineBreakMode = UILineBreakModeWordWrap;
  _label.numberOfLines = 2;
  _label.text = @"old names";
  [self.view addSubview:_label];
  UILabel *small = [[UILabel alloc] initWithFrame:CGRectMake(20, 130, 100, 30)];
  small.text = @"A line that is far too long";
  small.font = [UIFont systemFontOfSize:20];
  small.adjustsFontSizeToFitWidth = YES;
  small.minimumFontSize = 15;
  small.textColor = [UIColor redColor];
  [self.view addSubview:small];
  UIButton *b = [UIButton buttonWithType:UIButtonTypeRoundedRect];
  b.frame = CGRectMake(140, 130, 200, 30);
  b.font = [UIFont boldSystemFontOfSize:12];
  b.titleShadowOffset = CGSizeMake(0, 1);
  b.lineBreakMode = UILineBreakModeTailTruncation;
  [b setTitle:@"In a minute" forState:UIControlStateNormal];
  [b addTarget:self action:@selector(later) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:b];
  _field = [[UITextField alloc] initWithFrame:CGRectMake(20, 170, 200, 40)];
  _field.borderStyle = UITextBorderStyleRoundedRect;
  _field.placeholder = @"No emoji";
  _field.delegate = self;
  [self.view addSubview:_field];
  UITableViewCell *cell = [[UITableViewCell alloc] initWithFrame:CGRectMake(0, 270, SCREEN_WIDTH, 44)
                                                 reuseIdentifier:@"old"];
  cell.text = @"A cell from iOS 2";
  cell.font = [UIFont boldSystemFontOfSize:14];
  cell.textColor = kThemeColor;
  cell.image = disc(kThemeColor, 24);
  [self.view addSubview:cell];
  NSLog(@"cell %@, button %@, size %@, %@", cell.reuseIdentifier, b.font.fontName,
        NSStringFromCGSize(self.preferredContentSize),
        [self shouldAutorotateToInterfaceOrientation:UIInterfaceOrientationLandscapeLeft] ? @"turns" : @"stays");
  if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad)
    _popover = [[UIPopoverController alloc] initWithContentViewController:self];
  NSArray *names = @[ @"Allow it", @"Soon", @"Now", @"Popover", @"Share" ];
  SEL actions[] = {@selector(allow), @selector(soon), @selector(now), @selector(popover), @selector(share)};
  for (int i = 0; i < 5; i++) {
    UIButton *one = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    one.frame = CGRectMake(5 + 76 * i, 220, 76, 40);
    [one setTitle:names[i] forState:UIControlStateNormal];
    [one addTarget:self action:actions[i] forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:one];
  }
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(got:) name:@"local" object:nil];
}
- (void)viewDidUnload {
  _label = nil;
  [super viewDidUnload];
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)got:(NSNotification *)note { _label.text = note.object; }
- (BOOL)textField:(UITextField *)field
    shouldChangeCharactersInRange:(NSRange)range
                replacementString:(NSString *)string {
  NSString *language = [[UITextInputMode currentInputMode] primaryLanguage];
  return language && ![language isEqualToString:@"emoji"] &&
         [field.textInputMode.primaryLanguage isEqualToString:language];
}
- (void)allow {
  UIApplication *app = [UIApplication sharedApplication];
  if ([app respondsToSelector:@selector(registerUserNotificationSettings:)]) {
    UIMutableUserNotificationAction *read = [[UIMutableUserNotificationAction alloc] init];
    read.identifier = @"read";
    read.title = @"Mark as read";
    read.activationMode = UIUserNotificationActivationModeBackground;
    UIMutableUserNotificationCategory *category = [[UIMutableUserNotificationCategory alloc] init];
    category.identifier = @"reminder";
    [category setActions:@[ read ] forContext:UIUserNotificationActionContextDefault];
    [app registerUserNotificationSettings:[UIUserNotificationSettings
                                              settingsForTypes:UIUserNotificationTypeAlert | UIUserNotificationTypeSound
                                                    categories:[NSSet setWithObject:category]]];
    [app registerForRemoteNotifications];
  } else {
    [app registerForRemoteNotificationTypes:UIRemoteNotificationTypeAlert | UIRemoteNotificationTypeBadge |
                                            UIRemoteNotificationTypeSound];
  }
}
- (UILocalNotification *)reminder:(NSTimeInterval)in_ body:(NSString *)body {
  UILocalNotification *n = [[UILocalNotification alloc] init];
  n.fireDate = [NSDate dateWithTimeIntervalSinceNow:in_];
  n.timeZone = [NSTimeZone defaultTimeZone];
  n.alertBody = body;
  n.alertAction = @"Open";
  n.soundName = UILocalNotificationDefaultSoundName;
  n.category = @"reminder";
  n.userInfo = @{@"key" : body};
  return n;
}
- (void)soon {
  UIApplication *app = [UIApplication sharedApplication];
  NSLog(@"scheduled %d before", (int)app.scheduledLocalNotifications.count);
  [app cancelAllLocalNotifications];
  [app scheduleLocalNotification:[self reminder:1 body:@"Water the plants"]];
}
- (void)now {
  [[UIApplication sharedApplication] presentLocalNotificationNow:[self reminder:100 body:@"At once"]];
  // The time of day is all that the app says, so the date is in the year 1.
  NSDateComponents *nine = [[NSDateComponents alloc] init];
  nine.hour = 9;
  UILocalNotification *n = [self reminder:0 body:@"Drink something"];
  n.fireDate = [[NSCalendar currentCalendar] dateFromComponents:nine];
  n.repeatInterval = NSCalendarUnitMinute;
  [[UIApplication sharedApplication] scheduleLocalNotification:n];
}
- (void)later {
  UIApplication *app = [UIApplication sharedApplication];
  UILocalNotification *daily = [self reminder:60 body:@"Each day"];
  daily.repeatInterval = NSCalendarUnitDay;
  [app scheduleLocalNotification:daily];
  [app scheduleLocalNotification:[self reminder:60 body:@"Once"]];
  UILocalNotification *none = nil;
  [app cancelLocalNotification:none];
  NSUInteger before = app.scheduledLocalNotifications.count;
  for (UILocalNotification *n in [app scheduledLocalNotifications])
    if ([n.userInfo[@"key"] isEqualToString:@"Once"]) [app cancelLocalNotification:n];
  UILocalNotification *left = app.scheduledLocalNotifications.lastObject;
  NSLog(@"scheduled %d, then %d: %@ every %d", (int)before, (int)app.scheduledLocalNotifications.count, left.alertBody,
        (int)left.repeatInterval);
  [app cancelAllLocalNotifications];
  NSLog(@"scheduled %d at the end", (int)app.scheduledLocalNotifications.count);
}
- (void)share {
  UITabBar *bar = [[UITabBar alloc] init];
  bar.selectedImageTintColor = [UIColor orangeColor];
  UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[ @"text" ]
                                                                      applicationActivities:nil];
  share.completionHandler = ^(NSString *type, BOOL completed) {
    NSLog(@"shared %d, tint %d", completed, [bar.tintColor isEqual:[UIColor orangeColor]]);
  };
  [self presentViewController:share animated:YES completion:nil];
}
- (void)popover {
  @try {
    _popover = [[UIPopoverController alloc] initWithContentViewController:self];
    _popover.delegate = self;
  } @catch (NSException *e) { NSLog(@"popover: %@", e.name); }
}
@end
