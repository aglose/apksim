// What apps reach of UIKit by name: properties of categories, key paths that no header shows but many public projects use,
// class names that they look for, and the old menus and controllers.
#import "check.h"
#import <WebKit/WebKit.h>
#import <UIKit/UIShape.h>
#include <objc/message.h>
#include <objc/runtime.h>

static void category_properties(void) {
  // Categories of UIView declare these; class_getProperty knows them like the class's own.
  for (NSString *name in @[ @"center", @"bounds", @"alpha", @"constraints", @"gestureRecognizers", @"contentMode" ])
    CHECK(class_getProperty(UIView.class, name.UTF8String), "class_getProperty", "no %s", name.UTF8String);
  objc_property_t center = class_getProperty(UIView.class, "center");
  CHECK(center && strstr(property_getAttributes(center), "T{CGPoint=dd}") == property_getAttributes(center), "attributes of center", "%s", center ? property_getAttributes(center) : "none");
}

// Shapes in a rectangle of 100 x 40 at (10, 20): only a pointer would ask for them, so the private context is made here.
@interface UIShapeResolutionContext (Private)
+ (UIShapeResolutionContext *)_apxContextOfRect:(CGRect)rect;
@end
@interface LeftHalf : NSObject <UIShapeProvider>
@end
@implementation LeftHalf
- (UIResolvedShape *)resolvedShapeInContext:(UIShapeResolutionContext *)c {
  return [c.contentShape shapeByApplyingInsets:UIEdgeInsetsMake(0, 0, 0, c.contentShape.boundingRect.size.width / 2)];
}
@end
static void shapes(void) {
  UIShapeResolutionContext *c = [UIShapeResolutionContext _apxContextOfRect:CGRectMake(10, 20, 100, 40)];
#define BOUNDS(s, X, Y, W, H, name) \
  do { \
    CGRect b_ = [(s) resolvedShapeInContext:c].boundingRect, p_ = [(s) resolvedShapeInContext:c].path.bounds; \
    CHECK(CGRectEqualToRect(b_, CGRectMake(X, Y, W, H)), name, "%s", NSStringFromCGRect(b_).UTF8String); \
    CHECK(fabs(p_.origin.x - b_.origin.x) < 0.01 && fabs(p_.size.width - b_.size.width) < 0.01, name " path", "%s", NSStringFromCGRect(p_).UTF8String); \
  } while (0)
  BOUNDS(UIShape.rectShape, 10, 20, 100, 40, "a rectangle");
  BOUNDS(UIShape.circleShape, 40, 20, 40, 40, "a circle");
  BOUNDS([UIShape.capsuleShape shapeByApplyingInset:5], 15, 25, 90, 30, "a capsule with insets");
  BOUNDS([UIShape fixedRectShapeWithRect:CGRectMake(1, 2, 3, 4)], 1, 2, 3, 4, "a fixed rectangle");
  BOUNDS([UIShape shapeWithProvider:[LeftHalf new]], 10, 20, 50, 40, "a provider");
  BOUNDS([[UIShape shapeWithBezierPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 20, 10)]] shapeByApplyingInset:2], 2, 2, 16, 6, "a path with insets");
  UIBezierPath *capsule = [UIShape.capsuleShape resolvedShapeInContext:c].path;
  CHECK(![capsule containsPoint:CGPointMake(12, 22)] && [capsule containsPoint:CGPointMake(12, 40)], "the corners of a capsule", "not round");
  UIBezierPath *one = [[UIShape rectShapeWithCornerRadius:15 cornerCurve:UICornerCurveCircular maskedCorners:UIRectCornerTopLeft] resolvedShapeInContext:c].path;
  CHECK(![one containsPoint:CGPointMake(11, 21)] && [one containsPoint:CGPointMake(109, 59)], "one round corner", "wrong corners");
}

// The views below this one of a class, itself first.
static NSArray *inside(UIView *view, Class kind) {
  NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:view];
  for (NSUInteger i = 0; i < views.count; i++) [views addObjectsFromArray:views[i].subviews];
  [views filterUsingPredicate:[NSPredicate predicateWithBlock:^(id v, NSDictionary *bindings) { return [v isKindOfClass:kind]; }]];
  return views;
}

// A pan that says what it is told to.
@interface Finger : UIPanGestureRecognizer
@property(nonatomic) UIGestureRecognizerState now;
@property(nonatomic) double x;
@end
@implementation Finger
- (UIGestureRecognizerState)state { return _now; }
- (CGPoint)translationInView:(UIView *)view { return CGPointMake(_x, 0); }
- (CGPoint)velocityInView:(UIView *)view { return CGPointZero; }
@end
static void bars(void) {
  UITabBarController *tabs = [[UITabBarController alloc] init];
  UITabBar *mine = [[UITabBar alloc] init];
  [tabs setValue:mine forKey:@"tabBar"];
  CHECK(tabs.tabBar == mine, "a tab bar of the app's own", "not taken");
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[UIViewController alloc] init]];
  UINavigationBar *bar = [[UINavigationBar alloc] init];
  [nav setValue:bar forKey:@"navigationBar"];
  CHECK(nav.navigationBar == bar, "a navigation bar of the app's own", "not taken");
  UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithTitle:@"Done" style:UIBarButtonItemStylePlain target:nil action:nil];
  nav.topViewController.navigationItem.rightBarButtonItem = item;
  tabs.viewControllers = @[ nav, [[UIViewController alloc] init] ];
  UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  window.rootViewController = tabs;
  window.hidden = NO;
  [window layoutIfNeeded];
  UIView *button = [item valueForKey:@"view"], *tab = [nav.tabBarItem valueForKey:@"view"];
  CHECK([button isDescendantOfView:bar], "the view of a bar button", "%s", button.description.UTF8String);
  CHECK([tab isDescendantOfView:mine] && [tab isKindOfClass:NSClassFromString(@"UITabBarButton")], "the view of a tab", "%s", tab.description.UTF8String);
  // The background, which apps fade or make as high as they like.
  for (UIView *each in @[ bar, mine, nav.toolbar ]) {
    __block UIView *back = nil;
    SAME(raised(^{ back = [each valueForKey:@"_backgroundView"]; }), nil, "_backgroundView");
    CHECK(back.superview == each && [back isKindOfClass:NSClassFromString(@"_UIBarBackground")], "the background of a bar", "%s of %s", back.description.UTF8String, each.description.UTF8String);
  }
  // A search bar has a background of its own, but not in a navigation bar.
  UISearchBar *search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 56)];
  UIView *back = [inside(search, NSClassFromString(@"UISearchBarBackground")) firstObject];
  [search layoutIfNeeded];
  CHECK(back.backgroundColor, "the background of a search bar", "is clear");
  nav.topViewController.navigationItem.titleView = search;
  [window layoutIfNeeded];
  CHECK([search isDescendantOfView:bar] && search.frame.size.width > 200, "a search bar as the title", "%s", search.description.UTF8String);
  CHECK(!back.backgroundColor, "its background", "%s", back.backgroundColor.description.UTF8String);
  nav.topViewController.navigationItem.titleView = nil;
  // A gesture anywhere on the page that goes back: it gets the target of the system's own, or its delegate, and the action.
  UIGestureRecognizer *system = nav.interactivePopGestureRecognizer;
  id targets[] = {[[[system valueForKey:@"targets"] firstObject] valueForKey:@"target"], system.delegate};
  SEL action = NSSelectorFromString(@"handleNavigationTransition:");
  for (int i = 0; i < 2; i++) {
    id target = targets[i];
    CHECK([target respondsToSelector:action], "the target of the gesture that goes back", "%s", [target description].UTF8String);
    if (![target respondsToSelector:action]) continue;
    [nav pushViewController:[[UIViewController alloc] init] animated:NO];
    CHECK(until(^{ return (BOOL)(nav.topViewController.viewIfLoaded.window && !nav.transitionCoordinator); }), "the page pushed", "not there");
    Finger *finger = [[Finger alloc] initWithTarget:target action:action];
    void (^now)(UIGestureRecognizerState, double) = ^(UIGestureRecognizerState state, double x) {
      finger.now = state, finger.x = x;
      ((void (*)(id, SEL, id))objc_msgSend)(target, action, finger);
    };
    now(UIGestureRecognizerStateBegan, 0);
    now(UIGestureRecognizerStateChanged, 100);
    CHECK(nav.transitionCoordinator.interactive, "the pop follows the finger", "%s", [nav.transitionCoordinator description].UTF8String);
    now(UIGestureRecognizerStateEnded, window.bounds.size.width);
    CHECK(until(^{ return (BOOL)(nav.viewControllers.count == 1 && !nav.transitionCoordinator); }), "the pop under a finger", "%lu pages", nav.viewControllers.count);
  }
  window.hidden = YES;
}

static void fields(void) {
  UISearchBar *search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 56)];
  CHECK([search valueForKey:@"searchField"] == search.searchTextField, "searchField", "another");
  search.showsCancelButton = YES;
  [search setValue:@"Stop" forKey:@"cancelButtonText"];
  [search layoutIfNeeded];
  UIButton *cancel = [search valueForKey:@"cancelButton"];
  SAME([cancel titleForState:UIControlStateNormal], @"Stop", "the search bar's button");
  UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 200, 30)];
  field.placeholder = @"Name";
  UILabel *hint = [field valueForKey:@"placeholderLabel"];
  CHECK([hint isKindOfClass:UILabel.class], "placeholderLabel", "%s", hint.description.UTF8String);
  SAME(hint.text, @"Name", "its text");
  CHECK([[field valueForKey:@"clearButton"] isKindOfClass:UIButton.class], "clearButton", "none");
  // A text view shows such a label while it is empty.
  UITextView *text = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 200, 100)];
  UILabel *label = [[UILabel alloc] init];
  label.text = @"Write something";
  [text addSubview:label];
  [text setValue:label forKey:@"_placeholderLabel"];
  [text layoutIfNeeded];
  CHECK(!label.hidden && label.frame.size.width > 20, "the placeholder of an empty text view", "%s", label.description.UTF8String);
  text.text = @"x";
  [text layoutIfNeeded];
  CHECK(label.hidden, "the placeholder of a text view", "shown beside its text");
  UIDatePicker *date = [[UIDatePicker alloc] init];
  [date setValue:UIColor.redColor forKey:@"textColor"];
  SAME([date valueForKey:@"textColor"], UIColor.redColor, "a date picker's textColor");
  // Set when the wheels are there already, it is seen on them and on the names of the units beside them.
  for (NSNumber *mode in @[ @(UIDatePickerModeTime), @(UIDatePickerModeCountDownTimer) ]) {
    UIDatePicker *wheels = [[UIDatePicker alloc] init];
    wheels.datePickerMode = mode.integerValue;
    wheels.preferredDatePickerStyle = UIDatePickerStyleWheels;
    wheels.frame = CGRectMake(0, 0, 320, 216);
    [wheels layoutIfNeeded];
    [wheels setValue:UIColor.redColor forKey:@"textColor"];
    [wheels layoutIfNeeded];
    int red = 0, other = 0;
    for (UILabel *each in inside(wheels, UILabel.class))
      if (each.text.length) [each.textColor isEqual:UIColor.redColor] ? red++ : other++;
    CHECK(red > 4 && !other, "the colour of a date picker's texts", "%d of %d in mode %ld", red, red + other, mode.integerValue);
  }
}

static void alerts(void) {
  UIAlertAction *action = [UIAlertAction actionWithTitle:@"Star" style:UIAlertActionStyleDefault handler:nil];
  UIImage *star = [UIImage systemImageNamed:@"star"];
  [action setValue:star forKey:@"image"];
  [action setValue:@YES forKey:@"checked"];
  [action setValue:@(NSTextAlignmentLeft) forKey:@"titleTextAlignment"];
  SAME([action valueForKey:@"image"], star, "an action's image");
  SAME([action valueForKey:@"checked"], @YES, "a checked action");
  __block id got = nil;
  SAME(raised(^{ [action setValue:@"s" forKey:@"keyCommandInput"], got = [action valueForKey:@"keyCommandInput"]; }), nil, "keyCommandInput");
  SAME(got, @"s", "an action's key");
  for (NSString *name in @[ @"image", @"keyCommandInput", @"_isPreferred", @"_alertController" ])  // what FLEX lists
    CHECK(class_getProperty(UIAlertAction.class, name.UTF8String), "class_getProperty", "no %s", name.UTF8String);
  UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Rate" message:nil preferredStyle:UIAlertControllerStyleAlert];
  SAME(raised(^{ [alert setValue:star forKey:@"image"], got = [alert valueForKey:@"image"]; }), nil, "image");
  SAME(got, star, "an alert's image");
  WKWebViewConfiguration *web = [[WKWebViewConfiguration alloc] init];
  [web.preferences setValue:@YES forKey:@"allowFileAccessFromFileURLs"];
  [web.preferences setValue:@YES forKey:@"developerExtrasEnabled"];
  [web setValue:@YES forKey:@"allowUniversalAccessFromFileURLs"];
  SAME([web.preferences valueForKey:@"developerExtrasEnabled"], @YES, "developerExtrasEnabled");
}

// A list whose rows have the menu that a long press shows.
@interface Lines : UITableViewController
@end
@implementation Lines
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return 2; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  cell.textLabel.text = @"Line";
  return cell;
}
- (BOOL)tableView:(UITableView *)table shouldShowMenuForRowAtIndexPath:(NSIndexPath *)path { return YES; }
- (BOOL)tableView:(UITableView *)table canPerformAction:(SEL)action forRowAtIndexPath:(NSIndexPath *)path withSender:(id)sender { return action == @selector(copy:); }
- (void)tableView:(UITableView *)table performAction:(SEL)action forRowAtIndexPath:(NSIndexPath *)path withSender:(id)sender {}
@end
// The menu, which there is one of, keeps nothing of the page that showed it.
static void row_menu(void) {
  __weak UIViewController *page;
  UIMenuController *menu = UIMenuController.sharedMenuController;
  @autoreleasepool {
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    Lines *lines = [[Lines alloc] init];
    page = lines;
    window.rootViewController = lines;
    window.hidden = NO;
    [window layoutIfNeeded];
    for (UIGestureRecognizer *press in lines.tableView.gestureRecognizers)
      if ([NSStringFromClass(press.class) isEqual:@"ApxCellPress"]) {
        [press setValue:lines.tableView.visibleCells[0] forKey:@"cell"];
        [press setValue:@(UIGestureRecognizerStateBegan) forKey:@"_state"];
        ((void (*)(id, SEL))objc_msgSend)(press, NSSelectorFromString(@"_apxPressed"));
      }
    CHECK(menu.menuVisible, "the menu of a row", "is not visible");
    [menu hideMenu];
    window.hidden = YES;
    window.rootViewController = nil;
  }
  CHECK(until(^{ return (BOOL)(page == nil); }), "the page of a menu that was closed", "is still there");
}

// The buttons of an alert are in the window's tint, and so are their pictures.
static void alert_tint(void) {
  UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  window.tintColor = UIColor.purpleColor;
  window.rootViewController = [[UIViewController alloc] init];
  window.hidden = NO;
  UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Rate" message:nil preferredStyle:UIAlertControllerStyleAlert];
  UIAlertAction *star = [UIAlertAction actionWithTitle:@"Star" style:UIAlertActionStyleDefault handler:nil];
  [star setValue:[UIImage systemImageNamed:@"star"] forKey:@"image"];
  [alert addAction:star];
  [alert loadViewIfNeeded];  // before it is in the window
  [window.rootViewController presentViewController:alert animated:NO completion:nil];
  CHECK(until(^{ return (BOOL)(alert.view.window != nil); }), "an alert", "is not shown");
  UILabel *label = nil;
  UIImageView *picture = nil;
  for (UILabel *each in inside(alert.view, UILabel.class)) if ([each.text isEqual:@"Star"]) label = each;
  for (UIImageView *each in inside(alert.view, UIImageView.class)) if (each.image) picture = each;
  SAME(label.textColor, UIColor.purpleColor, "an alert button's colour");
  SAME(picture.tintColor, UIColor.purpleColor, "its picture's");
  // The rest of what an app can set is seen at once as well.
  [star setValue:@YES forKey:@"checked"];
  [star setValue:@(NSTextAlignmentLeft) forKey:@"titleTextAlignment"];
  int pictures = 0;
  for (UIImageView *each in inside(alert.view, UIImageView.class)) pictures += each.image && !each.hidden;
  CHECK(pictures == 2, "the check mark of an action that is shown", "%d pictures", pictures);
  CHECK(label.textAlignment == NSTextAlignmentLeft, "the alignment of an action that is shown", "%ld", label.textAlignment);
  [window.rootViewController dismissViewControllerAnimated:NO completion:nil];
  window.hidden = YES;
}

@interface Card : UILabel
@end
@implementation Card
- (BOOL)canBecomeFirstResponder { return YES; }
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender { return action == @selector(copy:) || action == @selector(pin:); }
- (void)copy:(id)sender {}
- (void)pin:(id)sender {}
@end
static void menus(UIWindow *window) {
  Card *card = [[Card alloc] initWithFrame:CGRectMake(100, 300, 100, 40)];
  [window addSubview:card];
  UIMenuController *menu = UIMenuController.sharedMenuController;
  menu.menuItems = @[ [[UIMenuItem alloc] initWithTitle:@"Pin" action:@selector(pin:)] ];
  __block int shown = 0, hidden = 0;
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  id one = [center addObserverForName:UIMenuControllerDidShowMenuNotification object:nil queue:nil usingBlock:^(NSNotification *n) { shown++; }],
     two = [center addObserverForName:UIMenuControllerDidHideMenuNotification object:nil queue:nil usingBlock:^(NSNotification *n) { hidden++; }];
  CHECK([card becomeFirstResponder], "a label that can become first responder", "does not");
  [menu showMenuFromView:card rect:card.bounds];
  CHECK(menu.menuVisible, "the menu", "is not visible");
  CHECK(until(^{ return (BOOL)(shown == 1); }), "UIMenuControllerDidShowMenuNotification", "%d", shown);
  [menu hideMenu];
  CHECK(!menu.menuVisible, "the menu", "is still visible");
  CHECK(until(^{ return (BOOL)(hidden == 1); }), "UIMenuControllerDidHideMenuNotification", "%d", hidden);
  menu.menuItems = nil;
  [center removeObserver:one];
  [center removeObserver:two];
  [card removeFromSuperview];
}

@interface Provider : UIActivityItemProvider
@end
@implementation Provider
- (id)item { return [@"made for " stringByAppendingString:self.activityType ?: @"nobody"]; }
@end
// Shows a document in its window's root, and writes down what it is told.
@interface Reading : NSObject <UIDocumentInteractionControllerDelegate>
@property(nonatomic, strong) UIViewController *root;
@property(nonatomic, strong) NSMutableString *said;
@end
@implementation Reading
- (UIViewController *)documentInteractionControllerViewControllerForPreview:(UIDocumentInteractionController *)c { return _root; }
- (void)documentInteractionControllerWillBeginPreview:(UIDocumentInteractionController *)c { [_said appendString:@"begin "]; }
- (void)documentInteractionControllerDidEndPreview:(UIDocumentInteractionController *)c { [_said appendString:@"end "]; }
- (void)documentInteractionControllerWillPresentOptionsMenu:(UIDocumentInteractionController *)c { [_said appendString:@"menu "]; }
- (void)documentInteractionControllerDidDismissOptionsMenu:(UIDocumentInteractionController *)c { [_said appendString:@"closed "]; }
@end
static void document_shown(UIDocumentInteractionController *document) {
  UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  Reading *reading = [[Reading alloc] init];
  reading.said = [NSMutableString string];
  reading.root = window.rootViewController = [[UIViewController alloc] init];
  window.hidden = NO;
  document.delegate = reading;
  CHECK([document presentPreviewAnimated:NO], "a preview", "is not shown");
  UINavigationController *shown = (UINavigationController *)reading.root.presentedViewController;
  CHECK(until(^{ return (BOOL)(shown.topViewController.viewIfLoaded.window != nil); }), "the preview's view", "%s", shown.description.UTF8String);
  SAME(shown.topViewController.title, @"note.txt", "its title");
  [document dismissPreviewAnimated:YES];
  CHECK(until(^{ return (BOOL)(!reading.root.presentedViewController && [reading.said isEqual:@"begin end "]); }), "the end of the preview", "%s", reading.said.UTF8String);
  [reading.said setString:@""];
  CHECK([document presentOptionsMenuFromRect:CGRectMake(10, 10, 10, 10) inView:reading.root.view animated:NO], "a document's menu", "is not shown");
  CHECK([reading.root.presentedViewController isKindOfClass:UIActivityViewController.class], "its sheet", "%s", reading.root.presentedViewController.description.UTF8String);
  [document dismissMenuAnimated:NO];
  CHECK(until(^{ return (BOOL)(!reading.root.presentedViewController && [reading.said isEqual:@"menu closed "]); }), "the end of the menu", "%s", reading.said.UTF8String);
  window.hidden = YES;
}
static void old_controllers(void) {
  Provider *provider = [[Provider alloc] initWithPlaceholderItem:@"text"];
  SAME(provider.placeholderItem, @"text", "placeholderItem");
  [provider main];
  UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[ provider ] applicationActivities:nil];
  SAME([share valueForKey:@"activityItems"], @[ provider ], "activityItems");
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"note.txt"]];
  [@"note" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  UIDocumentInteractionController *document = [UIDocumentInteractionController interactionControllerWithURL:url];
  SAME(document.name, @"note.txt", "a document's name");
  document_shown(document);
}

void private_names(UIWindow *window) {
  shapes();
  category_properties();
  bars();
  fields();
  alerts();
  alert_tint();
  menus(window);
  row_menu();
  old_controllers();
}
