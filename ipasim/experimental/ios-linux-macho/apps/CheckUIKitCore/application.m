#import "check.h"

@interface Field : UIView
@property(copy, nonatomic) NSString *name;
@property(nonatomic) BOOL stays;
@end
@implementation Field
- (BOOL)canBecomeFirstResponder { return YES; }
- (BOOL)canResignFirstResponder { return !_stays; }
- (BOOL)becomeFirstResponder {
  BOOL ok = [super becomeFirstResponder];
  [Calls add:[NSString stringWithFormat:@"%@.become%d", _name, ok]];
  return ok;
}
- (BOOL)resignFirstResponder {
  BOOL ok = [super resignFirstResponder];
  [Calls add:[NSString stringWithFormat:@"%@.resign%d", _name, ok]];
  return ok;
}
- (void)save:(id)sender { [Calls add:[NSString stringWithFormat:@"%@.save", _name]]; }
@end
@interface Target : NSObject
@end
@implementation Target
- (void)none { [Calls add:@"none"]; }
- (void)one:(UIControl *)c { [Calls add:[NSString stringWithFormat:@"one%ld", (long)c.tag]]; }
- (void)two:(UIControl *)c event:(UIEvent *)e { [Calls add:e ? @"twoEvent" : @"two"]; }
@end

static void responders(void) {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
  [stage addSubview:v];
  UIViewController *root = window.rootViewController;
  CHECK(v.nextResponder == stage && stage.nextResponder == root.view && root.view.nextResponder == root,
        "chain of views", "wrong");
  CHECK(root.nextResponder == window, "a root controller's next responder", "%s",
        object_getClassName(root.nextResponder));
  UIApplication *app = [UIApplication sharedApplication];
  UIResponder *r = window.nextResponder;
  if (r != app) r = r.nextResponder;  // the scene
  CHECK(r == app && app.nextResponder == (id)app.delegate, "the chain ends at the delegate", "%s",
        object_getClassName(r));

  Field *a = [[Field alloc] initWithFrame:CGRectZero], *b = [[Field alloc] initWithFrame:CGRectZero];
  a.name = @"a";
  b.name = @"b";
  CHECK(![a becomeFirstResponder] || !a.isFirstResponder, "a view in no window cannot be first responder", "it is");
  [a resignFirstResponder];
  [Calls take];
  [v addSubview:a];
  [stage addSubview:b];
  CHECK([a becomeFirstResponder] && a.isFirstResponder, "becomeFirstResponder", "NO");
  SAME([Calls take], @"a.become1", "becoming first responder");
  [b becomeFirstResponder];
  CHECK(!a.isFirstResponder && b.isFirstResponder, "there is one first responder", "two");
  SAME([Calls take], @"a.resign1 b.become1", "the old one resigns first");
  b.stays = YES;
  CHECK(![a becomeFirstResponder] && b.isFirstResponder, "a refusal to resign", "ignored");
  b.stays = NO;
  [Calls take];
  [app sendAction:@selector(save:) to:nil from:nil forEvent:nil];
  SAME([Calls take], @"b.save", "an action without a target goes to the first responder");
  CHECK(![app sendAction:@selector(one:) to:nil from:nil forEvent:nil], "an action nobody has", "YES");
  CHECK([stage endEditing:YES] && !b.isFirstResponder, "endEditing:", "it still is");
  [a becomeFirstResponder];
  [v removeFromSuperview];
  CHECK(!a.isFirstResponder, "leaving the window resigns", "it still is");
  [Calls take];
}

static void controls(void) {
  UIControl *c = [[UIControl alloc] initWithFrame:CGRectMake(0, 0, 100, 40)];
  [stage addSubview:c];
  c.tag = 5;
  Target *t = [Target new];
  CHECK(c.state == UIControlStateNormal && c.enabled && !c.selected && !c.highlighted, "a new control", "wrong");
  [c addTarget:t action:@selector(none) forControlEvents:UIControlEventTouchUpInside];
  [c addTarget:t action:@selector(one:) forControlEvents:UIControlEventTouchUpInside | UIControlEventValueChanged];
  [c addTarget:t action:@selector(two:event:) forControlEvents:UIControlEventValueChanged];
  [c addTarget:t action:@selector(none) forControlEvents:UIControlEventTouchUpInside];  // again: once
  [c sendActionsForControlEvents:UIControlEventTouchUpInside];
  SAME([Calls take], @"none one5", "sendActionsForControlEvents:");
  [c sendActionsForControlEvents:UIControlEventValueChanged];
  SAME([Calls take], @"one5 two", "several targets");
  SAME([c actionsForTarget:t forControlEvent:UIControlEventTouchUpInside], (@[ @"none", @"one:" ]),
       "actionsForTarget:");
  CHECK([c actionsForTarget:t forControlEvent:UIControlEventTouchDown] == nil, "no actions", "not nil");
  CHECK(c.allTargets.count == 1 && c.allControlEvents == (UIControlEventTouchUpInside | UIControlEventValueChanged),
        "allTargets and allControlEvents", "%lx", (unsigned long)c.allControlEvents);
  [c removeTarget:t action:@selector(one:) forControlEvents:UIControlEventTouchUpInside];
  [c sendActionsForControlEvents:UIControlEventTouchUpInside | UIControlEventValueChanged];
  SAME([Calls take], @"none one5 two", "removeTarget: from one event");
  [c removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
  [c sendActionsForControlEvents:UIControlEventAllEvents];
  SAME([Calls take], @"", "removing everything");
  UIAction *a = [UIAction actionWithTitle:@"" image:nil identifier:@"x"
                                  handler:^(UIAction *x) { [Calls add:@"block"]; }];
  UIAction *b = [UIAction actionWithTitle:@"" image:nil identifier:@"x"
                                  handler:^(UIAction *x) { [Calls add:@"block2"]; }];
  [c addAction:a forControlEvents:UIControlEventTouchDown];
  [c addAction:b forControlEvents:UIControlEventTouchDown];
  [c sendActionsForControlEvents:UIControlEventTouchDown];
  SAME([Calls take], @"block2", "an action with the same identifier replaces");
  c.enabled = NO;
  c.selected = YES;
  CHECK(c.state == (UIControlStateDisabled | UIControlStateSelected), "state", "%lx", (unsigned long)c.state);
}

@interface Watched : UIWindow
@property(copy, nonatomic) NSString *name;
@end
@implementation Watched
- (void)becomeKeyWindow {
  [super becomeKeyWindow];
  [Calls add:[_name stringByAppendingString:@".key"]];
}
- (void)resignKeyWindow {
  [super resignKeyWindow];
  [Calls add:[_name stringByAppendingString:@".noKey"]];
}
@end
static void windows(void) {
  CHECK(window.isKeyWindow && window.windowLevel == UIWindowLevelNormal, "the main window", "wrong");
  Watched *w = [[Watched alloc] initWithFrame:[UIScreen mainScreen].bounds];
  w.name = @"w";
  CHECK(w.hidden && !w.isKeyWindow, "a new window is hidden", "it shows");
  UIViewController *vc = [UIViewController new];
  w.rootViewController = vc;
  w.windowLevel = UIWindowLevelAlert;
  [w makeKeyAndVisible];
  CHECK(w.isKeyWindow && !window.isKeyWindow && !w.hidden, "makeKeyAndVisible", "not key");
  SAME([Calls take], @"w.key", "becomeKeyWindow");
  RECT(vc.view.frame, 0, 0, 393, 852, "the root view fills the window");
  CHECK(vc.view.window == w && vc.view.superview != nil, "the root view is in the window", "no");
  [window makeKeyWindow];
  SAME([Calls take], @"w.noKey", "resignKeyWindow");
  w.hidden = YES;
  CHECK(window.isKeyWindow, "the key window stays", "no");
}

@interface PasteTarget : UIResponder
@property (nonatomic) NSArray<NSItemProvider *> *got;
@end
@implementation PasteTarget
- (void)pasteItemProviders:(NSArray<NSItemProvider *> *)providers { self.got = providers; }
@end
@protocol PasteboardListener
+ (id)beginListeningToPasteboardChangeNotifications;
@end
static void pasteboardChanges(UIPasteboard *board, UIPasteboard *slot) {
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  __block int changes = 0;
  id token = [center addObserverForName:@"com.apple.pasteboard.changed" object:nil queue:nil usingBlock:^(NSNotification *n) {
    CHECK(!n.object && !n.userInfo, "pasteboard change", "unexpected payload");
    changes++;
  }];
  board.string = @"before";
  CHECK(changes == 0, "pasteboard changes before listening", "%d", changes);
  NSBundle *bundle = [NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/Pasteboard.framework"];
  CHECK([bundle load] && bundle.loaded, "pasteboard framework", "not loaded");
  CHECK(![NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/Missing.framework"], "unknown private framework", "found");
  Class connection = NSClassFromString(@"PBServerConnection");
  CHECK([bundle classNamed:@"PBServerConnection"] == connection, "pasteboard class", "wrong bundle");
  CHECK([connection respondsToSelector:@selector(beginListeningToPasteboardChangeNotifications)], "pasteboard listener", "missing");
  for (int i = 0; i < 2; i++) [connection performSelector:@selector(beginListeningToPasteboardChangeNotifications)];
  slot.string = @"private";
  CHECK(changes == 0, "named pasteboard changes", "%d", changes);
  board.string = @"after";
  CHECK(changes == 1, "one event after repeated registration", "%d", changes);
  board.items = @[];
  CHECK(changes == 2, "clearing the general pasteboard", "%d", changes);
  [center removeObserver:token];
}

static void device(void) {
  UIScreen *s = [UIScreen mainScreen];
  RECT(s.bounds, 0, 0, 393, 852, "UIScreen.bounds");
  RECT(s.nativeBounds, 0, 0, 786, 1704, "UIScreen.nativeBounds");
  CHECK(s.scale == 2 && s.nativeScale == 2, "UIScreen.scale", "%g", s.scale);
  UIDevice *d = [UIDevice currentDevice];
  SAME(d.model, @"iPhone", "UIDevice.model");
  SAME(d.systemName, @"iOS", "UIDevice.systemName");
  SAME([d valueForKey:@"_feedbackSupportLevel"], @0, "no haptic hardware");
  CHECK(
      d.systemVersion.integerValue >= 15 && d.userInterfaceIdiom == UIUserInterfaceIdiomPhone && d.identifierForVendor,
      "UIDevice", "%s", d.systemVersion.UTF8String);
  UIApplication *app = [UIApplication sharedApplication];
  CHECK(app.applicationState == UIApplicationStateActive && [app.delegate respondsToSelector:@selector(window)],
        "UIApplication", "%ld", (long)app.applicationState);
  CHECK([app canOpenURL:[NSURL URLWithString:@"checkcore://x"]], "canOpenURL: of its own scheme", "NO");
  UIBackgroundTaskIdentifier task = [app beginBackgroundTaskWithExpirationHandler:nil];
  CHECK(task != UIBackgroundTaskInvalid, "beginBackgroundTask", "invalid");
  [app endBackgroundTask:task];

  UIPasteboard *board = [UIPasteboard generalPasteboard];
  NSInteger count = board.changeCount;
  board.string = @"one";
  CHECK(board.changeCount > count && board.hasStrings && !board.hasImages, "UIPasteboard.changeCount", "wrong");
  SAME(board.string, @"one", "UIPasteboard.string");
  board.strings = @[ @"a", @"b" ];
  CHECK(board.numberOfItems == 2 && [board.string isEqualToString:@"a"], "UIPasteboard.strings", "%ld",
        (long)board.numberOfItems);
  board.items = @[];
  CHECK(!board.hasStrings && !board.string, "an empty pasteboard", "it is not");
  UITextView *text = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 100, 40)];
  UIPasteControl *paste = [[UIPasteControl alloc] initWithConfiguration:[UIPasteControlConfiguration new]];
  UIButton *button = paste.subviews.firstObject;
  CHECK(!button.enabled && paste.intrinsicContentSize.width > 40, "a paste button without a target", "it is enabled or has no size");
  paste.target = text;
  CHECK(!button.enabled, "a paste button with nothing to paste", "it is enabled");
  board.string = @"pasted";
  CHECK(button.enabled, "a paste button with text to paste", "it is not enabled");
  [button sendActionsForControlEvents:UIControlEventTouchUpInside];
  SAME(text.text, @"pasted", "what a paste button pastes");
  PasteTarget *own = [PasteTarget new];
  own.pasteConfiguration = [[UIPasteConfiguration alloc] initWithTypeIdentifiersForAcceptingClass:[UIImage class]];
  paste.target = own;
  CHECK(!button.enabled, "a paste button whose target wants an image", "it takes text");
  own.pasteConfiguration = [[UIPasteConfiguration alloc] initWithTypeIdentifiersForAcceptingClass:[NSString class]];
  paste.target = own;
  [button sendActionsForControlEvents:UIControlEventTouchUpInside];
  CHECK(own.got.count == 1 && [own.got[0] canLoadObjectOfClass:[NSString class]], "-pasteItemProviders:", "%d", (int)own.got.count);
  board.itemProviders = own.got;
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:5];
  while (!board.string && until.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  SAME(board.string, @"pasted", "what item providers put on a pasteboard");
  board.items = @[];
  // How old apps keep an identifier: on a pasteboard of their own that is to stay.
  CHECK(![UIPasteboard pasteboardWithName:@"slot" create:NO], "a pasteboard that nobody has made", "it is there");
  UIPasteboard *slot = [UIPasteboard pasteboardWithName:@"slot" create:YES];
  [slot setPersistent:YES];
  [slot setData:[NSKeyedArchiver archivedDataWithRootObject:@{@"id" : @"1234"}] forPasteboardType:@"org.example.id"];
  NSData *kept = [[UIPasteboard pasteboardWithName:@"slot" create:NO] dataForPasteboardType:@"org.example.id"];
  SAME(([NSKeyedUnarchiver unarchiveObjectWithData:kept][@"id"]), @"1234", "what is kept on one");
  pasteboardChanges(board, slot);
  [UIPasteboard removePasteboardWithName:@"slot"];
}

static void accessibility(void) {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(10, 20, 30, 40)];
  [stage addSubview:v];
  CHECK(!v.isAccessibilityElement && v.accessibilityLabel == nil && v.accessibilityTraits == 0, "a plain view",
        "wrong");
  RECT(v.accessibilityFrame, 10, 20, 30, 40, "accessibilityFrame");
  v.accessibilityIdentifier = @"id";
  v.accessibilityLabel = @"label";
  SAME(v.accessibilityIdentifier, @"id", "accessibilityIdentifier");
  SAME(v.accessibilityLabel, @"label", "accessibilityLabel");
  UILabel *l = [UILabel new];
  l.text = @"text";
  SAME(l.accessibilityLabel, @"text", "a label's label is its text");
  CHECK(l.isAccessibilityElement && l.accessibilityTraits & UIAccessibilityTraitStaticText, "a label's traits",
        "wrong");
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  CHECK(b.isAccessibilityElement && b.accessibilityTraits & UIAccessibilityTraitButton, "a button's traits", "wrong");
  UIAccessibilityElement *e = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:v];
  e.accessibilityFrameInContainerSpace = CGRectMake(1, 2, 3, 4);
  RECT(e.accessibilityFrame, 11, 22, 3, 4, "accessibilityFrameInContainerSpace");
  v.accessibilityElements = @[ e ];
  CHECK(v.accessibilityElementCount == 1 && [v accessibilityElementAtIndex:0] == e &&
            [v indexOfAccessibilityElement:e] == 0,
        "accessibilityElements", "wrong");
  CHECK(!v.automationElements, "no automationElements", "some");
  v.automationElements = @[ v, e ];
  CHECK(v.automationElements.count == 2 && v.accessibilityElements.count == 1, "automationElements", "wrong");
}

// Old apps name their screens for a restoration that they never see here: nothing was saved.
static void restoration(void) {
  UIViewController *c = [UIViewController new];
  CHECK(!c.restorationIdentifier && !c.restorationClass, "no restoration identifier", "%s",
        c.restorationIdentifier.UTF8String);
  c.restorationIdentifier = @"screen";
  c.restorationClass = (Class)[Target class];
  CHECK([c.restorationIdentifier isEqualToString:@"screen"] && c.restorationClass == (Class)[Target class],
        "restorationIdentifier", "%s", c.restorationIdentifier.UTF8String);
}

void application(void) {
  responders();
  controls();
  windows();
  device();
  accessibility();
  restoration();
}
