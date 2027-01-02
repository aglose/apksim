#import "Check.h"
#import <CoreLocation/CoreLocation.h>
#import <UserNotifications/UserNotifications.h>
#import <UserNotificationsUI/UserNotificationsUI.h>

@interface Center : NSObject <UNUserNotificationCenterDelegate>
@end
@implementation Center
- (void)userNotificationCenter:(UNUserNotificationCenter *)center willPresentNotification:(UNNotification *)n
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))done {
  CHECK(NSThread.isMainThread);
  fprintf(stderr, "will present %s\n", n.request.identifier.UTF8String);
  done(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionBadge |
       UNNotificationPresentationOptionList);
}
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
    didReceiveNotificationResponse:(UNNotificationResponse *)r
             withCompletionHandler:(void (^)(void))done {
  CHECK(NSThread.isMainThread);
  NSString *text =
      [r isKindOfClass:[UNTextInputNotificationResponse class]] ? ((UNTextInputNotificationResponse *)r).userText : @"";
  NSString *action =
      [r.actionIdentifier isEqual:UNNotificationDefaultActionIdentifier] ? @"default" : r.actionIdentifier;
  fprintf(stderr, "did receive %s\n", action.UTF8String);
  status(F(@"%@ %@ %@ badge %ld", action, r.notification.request.content.userInfo[@"key"], text,
           (long)UIApplication.sharedApplication.applicationIconBadgeNumber));
  done();
}
@end

static UNNotificationSettings *settings(void) {
  __block UNNotificationSettings *out;
  dispatch_semaphore_t s = dispatch_semaphore_create(0);  // the answer must not need the main thread
  [UNUserNotificationCenter.currentNotificationCenter
      getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *x) {
        CHECK(!NSThread.isMainThread);
        out = x;
        dispatch_semaphore_signal(s);
      }];
  INT(dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)), 0);
  return out;
}
static NSArray<UNNotificationRequest *> *pending(void) {
  __block NSArray *out;
  dispatch_semaphore_t s = dispatch_semaphore_create(0);
  [UNUserNotificationCenter.currentNotificationCenter
      getPendingNotificationRequestsWithCompletionHandler:^(NSArray *x) {
        out = x;
        dispatch_semaphore_signal(s);
      }];
  dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
  return out;
}
static NSUInteger delivered(void) {
  __block NSUInteger out = 99;
  dispatch_semaphore_t s = dispatch_semaphore_create(0);
  [UNUserNotificationCenter.currentNotificationCenter getDeliveredNotificationsWithCompletionHandler:^(NSArray *x) {
    out = x.count;
    dispatch_semaphore_signal(s);
  }];
  dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
  return out;
}
static NSError *add(NSString *identifier, UNNotificationContent *content, UNNotificationTrigger *trigger) {
  __block NSError *out;
  dispatch_semaphore_t s = dispatch_semaphore_create(0);
  [UNUserNotificationCenter.currentNotificationCenter
      addNotificationRequest:[UNNotificationRequest requestWithIdentifier:identifier content:content trigger:trigger]
       withCompletionHandler:^(NSError *e) {
         out = e;
         dispatch_semaphore_signal(s);
       }];
  dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
  return out;
}
static UNMutableNotificationContent *content(NSString *title) {
  UNMutableNotificationContent *c = [UNMutableNotificationContent new];
  c.title = title;
  c.body = @"It is time";
  c.badge = @3;
  c.sound = UNNotificationSound.defaultSound;
  c.categoryIdentifier = @"MEETING";
  c.userInfo = @{@"key" : @"value"};
  return c;
}
static NSDateComponents *components(NSInteger year, NSInteger hour) {
  NSDateComponents *c = [NSDateComponents new];
  if (year) c.year = year, c.month = 1, c.day = 2;
  c.hour = hour;
  c.minute = 30;
  return c;
}

// The controller of two notification content extensions, Resources/PlugIns. Those have no program of their own, as build.py
// makes none: their class is here. Card.appex has all options, Plain.appex only a category.
@interface CardController : UIViewController <UNNotificationContentExtension>
@end
@implementation CardController {
  UILabel *_label;
  int _received;
}
- (BOOL)isCard { return [self.title isEqual:@"Card title"]; }
- (void)say:(NSString *)text {
  _label.text = text;
  fprintf(stderr, "card: %s\n", text.UTF8String);
}
- (void)press:(NSString *)title at:(double)x action:(SEL)action {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setTitle:title forState:UIControlStateNormal];
  b.frame = CGRectMake(x, 60, 80, 40);
  [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:b];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  CHECK(self.extensionContext != nil);
  UIViewController *child = [UIViewController new];
  CHECK(child.extensionContext == nil);
  [self addChildViewController:child];
  CHECK(child.extensionContext == self.extensionContext);  // of the nearest parent that has one
  [child removeFromParentViewController];
  _label = [[UILabel alloc] initWithFrame:CGRectMake(16, 10, 300, 40)];
  [self.view addSubview:_label];
  [self press:@"Bigger" at:10 action:@selector(bigger)];
  [self press:@"Open" at:100 action:@selector(open)];
  [self press:@"Leave" at:190 action:@selector(leave)];
  [self press:@"Again" at:280 action:@selector(again)];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  fprintf(stderr, "card: appears\n");
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  fprintf(stderr, "card: disappears\n");
}
- (void)didReceiveNotification:(UNNotification *)n {
  CHECK(NSThread.isMainThread);
  CHECK(self.viewLoaded);
  UNNotificationContent *c = n.request.content;
  BOOL card = [c.categoryIdentifier isEqual:@"CARD"];
  if (card) self.title = @"Card title";
  CGSize size = self.view.bounds.size;
  if (!_received) NEAR(size.height / size.width, card ? 0.5 : 1, 0.01);
  NSExtensionItem *item = self.extensionContext.inputItems.firstObject;
  SAME(item.userInfo, c.userInfo);
  SAME([self.extensionContext.notificationActions valueForKey:@"identifier"],
       (card ? @[ @"STAY", @"CLOSE", @"ANSWER" ] : @[ @"PASS" ]));
  [self say:F(@"%@ %d", c.title, ++_received)];
}
- (BOOL)respondsToSelector:(SEL)s {  // Plain leaves the actions to the app
  if (s == @selector(didReceiveNotificationResponse:completionHandler:)) return self.isCard;
  return [super respondsToSelector:s];
}
- (void)didReceiveNotificationResponse:(UNNotificationResponse *)r
                     completionHandler:(void (^)(UNNotificationContentExtensionResponseOption))done {
  CHECK(NSThread.isMainThread);
  SAME(r.notification.request.content.categoryIdentifier, @"CARD");
  BOOL typed = [r isKindOfClass:[UNTextInputNotificationResponse class]];
  INT(typed, [r.actionIdentifier isEqual:@"ANSWER"]);
  NSString *text = typed ? ((UNTextInputNotificationResponse *)r).userText : @"";
  [self say:typed ? F(@"%@ %@", r.actionIdentifier, text) : r.actionIdentifier];
  if ([r.actionIdentifier isEqual:@"STAY"]) {
    self.extensionContext.notificationActions =
        @[ [UNNotificationAction actionWithIdentifier:@"LATER" title:@"Later" options:UNNotificationActionOptionForeground] ];
    done(UNNotificationContentExtensionResponseOptionDoNotDismiss);
  } else if ([r.actionIdentifier isEqual:@"LATER"]) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{  // from any thread, and only the first time counts
      done(UNNotificationContentExtensionResponseOptionDismissAndForwardAction);
      done(UNNotificationContentExtensionResponseOptionDismissAndForwardAction);
    });
  } else if ([text isEqual:@"more"]) {
    done(UNNotificationContentExtensionResponseOptionDoNotDismiss);
  } else {
    done(typed ? UNNotificationContentExtensionResponseOptionDismissAndForwardAction
               : UNNotificationContentExtensionResponseOptionDismiss);
  }
}
- (UNNotificationContentExtensionMediaPlayPauseButtonType)mediaPlayPauseButtonType {
  return self.isCard ? UNNotificationContentExtensionMediaPlayPauseButtonTypeOverlay
                     : UNNotificationContentExtensionMediaPlayPauseButtonTypeNone;
}
- (CGRect)mediaPlayPauseButtonFrame { return CGRectMake(10, 110, 44, 44); }
- (UIColor *)mediaPlayPauseButtonTintColor { return UIColor.systemRedColor; }
- (void)mediaPlay {
  fprintf(stderr, "card: plays\n");
  [self.extensionContext mediaPlayingStarted];
}
- (void)mediaPause {
  fprintf(stderr, "card: pauses\n");
  [self.extensionContext mediaPlayingPaused];
}
- (void)bigger {
  self.preferredContentSize = CGSizeMake(0, 300);
  INT(self.view.bounds.size.height, 300);
  [self say:@"bigger"];
}
- (void)open { [self.extensionContext performNotificationDefaultAction]; }
- (void)again {  // a second one while the first is on the screen
  UNMutableNotificationContent *second = content(@"More news");
  second.categoryIdentifier = @"CARD";
  SAME(add(@"again", second, nil), nil);
}
- (void)leave { [self.extensionContext dismissNotificationContentExtension]; }
@end

void check_notifications(void) {
  static Center *delegate;
  UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
  CHECK(center == UNUserNotificationCenter.currentNotificationCenter);
  center.delegate = delegate = [Center new];
  UNNotificationAction *snooze = [UNNotificationAction actionWithIdentifier:@"SNOOZE" title:@"Snooze" options:0];
  UNNotificationAction *reply = [UNTextInputNotificationAction actionWithIdentifier:@"REPLY" title:@"Reply" options:0
                                                               textInputButtonTitle:@"Send"
                                                               textInputPlaceholder:@"Message"];
  UNNotificationCategory * (^category)(NSString *, NSArray *) = ^(NSString *name, NSArray *actions) {
    return [UNNotificationCategory categoryWithIdentifier:name actions:actions intentIdentifiers:@[] options:0];
  };
  UNNotificationAction *answer = [UNTextInputNotificationAction actionWithIdentifier:@"ANSWER" title:@"Answer" options:0
                                                                textInputButtonTitle:@"Send"
                                                                textInputPlaceholder:@"Message"];
  UNNotificationAction *stay = [UNNotificationAction actionWithIdentifier:@"STAY" title:@"Stay" options:0],
                       *close = [UNNotificationAction actionWithIdentifier:@"CLOSE" title:@"Shut" options:0],
                       *pass = [UNNotificationAction actionWithIdentifier:@"PASS" title:@"Pass" options:0];
  [center setNotificationCategories:[NSSet setWithObjects:category(@"MEETING", @[ snooze, reply ]),
                                                          category(@"CARD", @[ stay, close, answer ]),
                                                          category(@"PLAIN", @[ pass ]), nil]];

  SAME(root().extensionContext, nil);  // this is an app
  NSExtensionContext *context = [NSExtensionContext new];
  SAME(context.notificationActions, @[]);
  context.notificationActions = @[ snooze ];
  SAME(context.notificationActions, @[ snooze ]);

  UNMutableNotificationContent *c = [UNMutableNotificationContent new];
  SAME(c.title, @"");
  SAME(c.userInfo, @{});
  SAME(c.sound, nil);
  c.title = @"A";
  UNNotificationContent *copy = [c copy];
  c.title = @"B";
  SAME(copy.title, @"A");
  CHECK(![copy isKindOfClass:[UNMutableNotificationContent class]]);
  CHECK([[copy mutableCopy] isKindOfClass:[UNMutableNotificationContent class]]);
  SAME(UNNotificationSound.defaultSound, UNNotificationSound.defaultSound);

  SAME(thrown(^{ [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:0 repeats:NO]; }),
       NSInternalInconsistencyException);
  SAME(thrown(^{ [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:59 repeats:YES]; }),
       NSInternalInconsistencyException);
  UNTimeIntervalNotificationTrigger *t = [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:90 repeats:YES];
  CHECK(t.repeats);
  NEAR(t.nextTriggerDate.timeIntervalSinceNow, 90, 2);
  UNCalendarNotificationTrigger *daily =
      [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:components(0, 9) repeats:YES];
  double wait = daily.nextTriggerDate.timeIntervalSinceNow;
  CHECK(wait > 0 && wait <= 25 * 3600);
  NSDateComponents *at =
      [NSCalendar.currentCalendar components:NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond
                                    fromDate:daily.nextTriggerDate];
  INT(at.hour * 10000 + at.minute * 100 + at.second, 93000);
  SAME([UNCalendarNotificationTrigger triggerWithDateMatchingComponents:components(2001, 9) repeats:NO].nextTriggerDate,
       nil);
  UNCalendarNotificationTrigger *future =
      [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:components(2099, 9) repeats:NO];
  SAME([NSCalendar.currentCalendar dateFromComponents:components(2099, 9)], future.nextTriggerDate);

  CLCircularRegion *shop = [[CLCircularRegion alloc] initWithCenter:CLLocationCoordinate2DMake(1.5, -2.5) radius:80
                                                         identifier:@"shop"];
  shop.notifyOnExit = NO;
  UNLocationNotificationTrigger *near = [UNLocationNotificationTrigger triggerWithRegion:shop repeats:YES];
  void (^same)(UNNotificationTrigger *) = ^(UNNotificationTrigger *read) {
    CLCircularRegion *r = [read isKindOfClass:[UNLocationNotificationTrigger class]]
                              ? (CLCircularRegion *)((UNLocationNotificationTrigger *)read).region : nil;
    SAME(r.identifier, @"shop");
    NEAR(r.center.longitude, -2.5, 0);
    NEAR(r.radius, 80, 0);
    CHECK(r.notifyOnEntry && !r.notifyOnExit && read.repeats);
  };
  NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:near requiringSecureCoding:YES error:NULL];
  same([NSKeyedUnarchiver unarchivedObjectOfClass:[UNLocationNotificationTrigger class] fromData:archive error:NULL]);

  if ([NSUserDefaults.standardUserDefaults boolForKey:@"second"]) {  // after check.py's relaunch
    INT(settings().authorizationStatus, UNAuthorizationStatusAuthorized);
    NSArray<UNNotificationRequest *> *all = pending();
    SAME([all valueForKey:@"identifier"], (@[ @"far", @"daily" ]));
    SAME(all.firstObject.content, content(@"Far"));
    SAME(((UNCalendarNotificationTrigger *)all.firstObject.trigger).dateComponents, components(2099, 9));
    INT(delivered(), 1);  // "missed", which was due while the app did not run
    [center removePendingNotificationRequestsWithIdentifiers:@[ @"far", @"nothing" ]];
    INT(pending().count, 1);
    [center removeAllPendingNotificationRequests];
    INT(pending().count, 0);
    [center removeAllDeliveredNotifications];
    INT(delivered(), 0);
  } else {
    INT(settings().authorizationStatus, UNAuthorizationStatusNotDetermined);
    NSError *e = add(@"x", content(@"X"), nil);
    SAME(e.domain, UNErrorDomain);
    INT(e.code, UNErrorCodeNotificationsNotAllowed);
  }

  button(@"Ask", ^{
    [center requestAuthorizationWithOptions:7 completionHandler:^(BOOL granted, NSError *error) {
      CHECK(!NSThread.isMainThread);
      SAME(error, nil);
      status(granted ? @"granted" : @"refused");
    }];
  });
  button(@"Schedule", ^{
    UNNotificationSettings *s = settings();
    INT(s.authorizationStatus, UNAuthorizationStatusAuthorized);
    INT(s.alertSetting, UNNotificationSettingEnabled);
    SAME(add(@"far", content(@"Far"), future), nil);
    SAME(add(@"daily", content(@"Old"), daily), nil);
    SAME(add(@"daily", content(@"Daily"), daily), nil);  // replaces the one before
    INT(add(@"past", content(@"Past"),
            [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:components(2001, 9) repeats:NO])
            .code,
        UNErrorCodeNotificationInvalidNoDate);
    SAME([pending() valueForKeyPath:@"content.title"], (@[ @"Far", @"Daily" ]));
    SAME(add(@"near", content(@"Near"), near), nil);
    same(pending().lastObject.trigger);
    [center removePendingNotificationRequestsWithIdentifiers:@[ @"near" ]];
    status(@"scheduled");
  });
  button(@"Soon", ^{
    SAME(add(@"soon", content(@"Meeting"), [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:1 repeats:NO]),
         nil);
    INT(pending().count, 3);
  });
  button(@"Drop", ^{  // goes while its answer is being written
    SAME(add(@"soon", content(@"Meeting"), [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:1 repeats:NO]),
         nil);
    static BOOL dropped;  // one button, pressed once
    NSNotificationCenter *all = NSNotificationCenter.defaultCenter;
    __block id showObserver = nil, hideObserver = nil;
    showObserver = [all addObserverForName:UIKeyboardDidShowNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
      if (!dropped) [center removeAllDeliveredNotifications];
      dropped = YES;
      if (showObserver) { [all removeObserver:showObserver]; showObserver = nil; }
    }];
    hideObserver = [all addObserverForName:UIKeyboardDidHideNotification object:nil queue:nil
                 usingBlock:^(NSNotification *n) {
      status(@"keyboard gone");
      if (hideObserver) { [all removeObserver:hideObserver]; hideObserver = nil; }
    }];
  });
  for (NSString *name in @[ @"Card", @"Plain" ])
    button(name, ^{
      UNMutableNotificationContent *shown = content([name stringByAppendingString:@" news"]);
      shown.categoryIdentifier = name.uppercaseString;
      SAME(add(name, shown, nil), nil);
    });
  button(@"Miss", ^{
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"second"];
    INT(pending().count, 2);
    [center removeAllDeliveredNotifications];
    SAME(add(@"missed", content(@"Missed"), [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:1.5 repeats:NO]),
         nil);
    status(@"leave now");
  });
}
