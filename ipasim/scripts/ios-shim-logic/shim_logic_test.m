// Runs shim_input.m and shim_tree.m against mini_uikit: scripts/ios-shim-logic-check.py. argv[1] is a directory for
// the replies the script reads with crawl.py's and mcp.py's parsers.
#import "mini_uikit.h"
#import "shim_input.h"
#import "shim_tree.h"
#include <stdio.h>
#include <unistd.h>

static int gFailures, gChecks;
#define CHECK(cond, ...) do { \
  gChecks++; \
  if (!(cond)) { gFailures++; fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, \
                                      [[NSString stringWithFormat:__VA_ARGS__] UTF8String]); } \
} while (0)

static UIWindowScene *gScene;
static UIWindow *gWindow;
static UIView *gRoot;

static UIWindow *add_window(CGRect frame, CGFloat level, NSString *name) {
  UIWindow *w = [[UIWindow alloc] initWithFrame:frame];
  w.windowLevel = level;
  w.windowScene = gScene;
  w.accessibilityIdentifier = name;
  [gScene.windows addObject:w];
  return w;
}

// A new app: one key window (393x852 points, 786x1704 pixels) with an empty root view.
static void fresh_app(void) {
  UIApplication *app = [UIApplication sharedApplication];
  gScene = [UIWindowScene new];
  gScene.windows = [NSMutableArray array];
  app.connectedScenes = [NSMutableSet setWithObject:gScene];
  [app->log removeAllObjects];
  gWindow = add_window(CGRectMake(0, 0, 393, 852), 0, @"main");
  gWindow.keyWindow = YES;
  gRoot = [[UIView alloc] initWithFrame:gWindow.bounds];
  UIViewController *vc = [UIViewController new];
  vc.view = gRoot;
  gWindow.rootViewController = vc;
  [gWindow addSubview:gRoot];
}

static UIButton *add_button(UIView *parent, CGRect frame, NSString *title) {
  UIButton *b = [[UIButton alloc] initWithFrame:frame];
  b.currentTitle = title;
  [parent addSubview:b];
  return b;
}

static UILabel *add_label(UIView *parent, CGRect frame, NSString *text) {
  UILabel *l = [[UILabel alloc] initWithFrame:frame];
  l.text = text;
  [parent addSubview:l];
  return l;
}

static NSUInteger events(NSString *line) {
  NSUInteger n = 0;
  for (NSString *l in [UIApplication sharedApplication]->log) n += [l isEqualToString:line];
  return n;
}

static void save(NSString *dir, NSString *name, NSString *reply) {
  [reply writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

// ---- the tree ----

static void test_replies(NSString *dir) {
  fresh_app();
  UILabel *l = add_label(gRoot, CGRectMake(10, 20, 100, 30), @"say \"hi\"\tto\nC:\\dir \x1e; text=\"x\"");
  l.accessibilityIdentifier = @"greeting";
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(10, 60, 100, 30)];
  f.text = @"hunter2";
  f.secureTextEntry = YES;
  f.placeholder = @"Password";
  [gRoot addSubview:f];
  UISwitch *s = [[UISwitch alloc] initWithFrame:CGRectMake(10, 100, 50, 30)];
  s.on = YES;
  s.enabled = NO;
  [gRoot addSubview:s];
  UIView *box = [[UIView alloc] initWithFrame:CGRectMake(10, 140, 0, 0)];  // Empty, with a child that shows.
  [gRoot addSubview:box];
  add_button(box, CGRectMake(0, 0, 80, 40), @"Inside");
  add_button(gRoot, CGRectMake(10, 2000, 80, 40), @"Below the fold");
  save(dir, @"nodes-tree", apksim_shim_tree_nodes(YES, NO, YES));
  save(dir, @"nodes", apksim_shim_tree_nodes(NO, NO, NO));
  NSString *file = [dir stringByAppendingPathComponent:@"viewtree"];
  l.accessibilityIdentifier = @"two\nlines";
  NSString *reply = apksim_shim_tree_viewtree(file);
  NSString *text = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:NULL];
  NSUInteger lines = [text componentsSeparatedByString:@"\n"].count - 1;
  // window, the window's view, root, 6 views, the count
  CHECK(lines == 10, @"viewtree has %lu lines, one per view:\n%@", (unsigned long)lines, text);
  NSString *want = [NSString stringWithFormat:@"ok, %lu lines in %@", (unsigned long)lines, file];
  CHECK([reply isEqualToString:want], @"%@", reply);
  CHECK([text rangeOfString:@"hunter2"].location == NSNotFound, @"viewtree shows a password");
  CHECK([apksim_shim_tree_viewtree_lines() isEqualToString:text], @"the lines are not those of viewtree FILE");
  CHECK([apksim_shim_tree_viewtree(nil) rangeOfString:@"\n"].location == NSNotFound, @"the reply is not one line");
}

static void test_deep_and_cyclic(void) {
  fresh_app();
  UIView *at = gRoot;
  for (int i = 0; i < 80; i++) {  // React Native nests this deep.
    UIView *v = [[UIView alloc] initWithFrame:gRoot.bounds];
    [at addSubview:v];
    at = v;
  }
  UIButton *b = add_button(at, CGRectMake(100, 100, 100, 40), @"Deep");
  CHECK([apksim_shim_tree_nodes(NO, NO, NO) rangeOfString:@"text=\"Deep\""].location != NSNotFound, @"nodes stops above 80 views");
  NSString *r = apksim_shim_tree_tap_text(@"deep");
  CHECK([r isEqualToString:@"tapped 300,240"] && b.taps == 1, @"tap-text under 80 views: %@, %d taps", r, b.taps);

  fresh_app();
  UIAccessibilityElement *p = [UIAccessibilityElement new], *c = [UIAccessibilityElement new];
  p.label = @"parent";
  c.label = @"child";
  p.children = @[c];
  c.children = @[p, c];
  gRoot.elements = @[p, p];
  NSString *n = apksim_shim_tree_nodes(NO, NO, NO);
  CHECK([n componentsSeparatedByString:@"text=\"child\""].count == 2, @"a cycle of elements: %@", n);
}

static void test_tap_text(void) {
  fresh_app();
  UIButton *offscreen = add_button(gRoot, CGRectMake(20, 3000, 100, 40), @"Save");
  NSString *r = apksim_shim_tree_tap_text(@"Save");
  CHECK([r isEqualToString:@"not found: Save"] && offscreen.taps == 0, @"an off-screen button: %@", r);
  UIButton *shown = add_button(gRoot, CGRectMake(20, 200, 100, 40), @"Save");
  r = apksim_shim_tree_tap_text(@"Save");
  CHECK([r isEqualToString:@"tapped 140,440"] && shown.taps == 1, @"the one on screen: %@, %d taps", r, shown.taps);

  // An alert asks "Delete?" over the screen whose Delete button opened it.
  fresh_app();
  UIButton *under = add_button(gRoot, CGRectMake(20, 100, 100, 40), @"Delete");
  UIView *alert = [[UIView alloc] initWithFrame:gWindow.bounds];
  [gWindow addSubview:alert];
  UIButton *over = add_button(alert, CGRectMake(150, 500, 100, 40), @"Delete");
  r = apksim_shim_tree_tap_text(@"Delete");
  CHECK(over.taps == 1 && under.taps == 0, @"the alert's button: %@, over %d under %d", r, over.taps, under.taps);
}

@interface UITextEffectsWindow : UIWindow
@end
@implementation UITextEffectsWindow
@end

static void test_windows(void) {
  // An alert in a window of its own above the key window.
  fresh_app();
  UIButton *under = add_button(gRoot, CGRectMake(100, 400, 200, 60), @"Under");
  UIWindow *aw = add_window(CGRectMake(0, 0, 393, 852), 2000, @"alert");
  UIView *panel = [[UIView alloc] initWithFrame:aw.bounds];
  [aw addSubview:panel];
  UIButton *ok = add_button(panel, CGRectMake(100, 400, 200, 60), @"OK");
  CHECK(apksim_shim_input_tap(400, 860), @"tap");
  CHECK(ok.taps == 1 && under.taps == 0, @"tap over an alert window: OK %d, under %d", ok.taps, under.taps);
  NSString *r = apksim_shim_tree_tap_text(@"OK");
  CHECK(ok.taps == 2, @"tap-text in an alert window: %@, %d taps", r, ok.taps);

  // A small window (a floating button) is drawn at its frame: its nodes are there, and so are its touches.
  fresh_app();
  under = add_button(gRoot, gRoot.bounds, @"Under");
  UIWindow *small = add_window(CGRectMake(300, 600, 60, 60), 10, @"small");
  UIButton *fab = add_button(small, CGRectMake(0, 0, 60, 60), @"Fab");
  CHECK([apksim_shim_tree_nodes(NO, NO, NO) rangeOfString:@"[600,1200,720,1320] clickable text=\"Fab\""].location != NSNotFound,
        @"a small window's nodes: %@", apksim_shim_tree_nodes(NO, NO, NO));
  apksim_shim_input_tap(660, 1260);
  CHECK(fab.taps == 1 && under.taps == 0, @"a small window: fab %d, under %d", fab.taps, under.taps);
  apksim_shim_input_tap(100, 100);
  CHECK(under.taps == 1, @"beside it: under %d", under.taps);

  // UIKit's text effects window covers the screen and is not the target.
  fresh_app();
  under = add_button(gRoot, gRoot.bounds, @"Under");
  UIWindow *system = [[UITextEffectsWindow alloc] initWithFrame:gWindow.bounds];
  system.windowLevel = 10;
  system.windowScene = gScene;
  [system addSubview:[[UIView alloc] initWithFrame:system.bounds]];
  [gScene.windows addObject:system];
  apksim_shim_input_tap(100, 100);
  CHECK(under.taps == 1, @"under the text effects window: %d taps", under.taps);
}

@interface MiniSwiftUIHostingView : UIView
@end
@implementation MiniSwiftUIHostingView
@end

static MiniSwiftUIAccessibilityNode *add_hosting(UIView *parent, UIAccessibilityTraits traits, NSString *label) {
  UIView *host = [[MiniSwiftUIHostingView alloc] initWithFrame:parent.bounds];
  MiniSwiftUIAccessibilityNode *n = [MiniSwiftUIAccessibilityNode new];
  n.label = label;
  n.traits = traits;
  n.accessibilityFrameInContainerSpace = CGRectMake(100, 400, 200, 60);
  host.elements = @[n];
  UIViewController *vc = [UIViewController new];
  vc.view = host;
  [parent addSubview:host];
  return n;
}

static void test_swiftui_sheet(void) {
  fresh_app();
  MiniSwiftUIAccessibilityNode *covered = add_hosting(gRoot, UIAccessibilityTraitButton, @"Buy");
  apksim_shim_input_tap(400, 860);
  CHECK(covered.activations == 1, @"a SwiftUI button: %d activations", covered.activations);
  UIView *sheet = [[UIView alloc] initWithFrame:gWindow.bounds];
  [gWindow addSubview:sheet];
  (void)add_hosting(sheet, UIAccessibilityTraitStaticText, @"Terms");
  apksim_shim_input_tap(400, 860);
  apksim_shim_input_touch(@"down", 400, 860);
  apksim_shim_input_touch(@"up", 400, 860);
  CHECK(covered.activations == 1, @"tapping a sheet's text pressed the covered button: %d activations", covered.activations);
}

// ---- touches ----

static void test_touch_state(void) {
  fresh_app();
  UIButton *b = add_button(gRoot, CGRectMake(100, 100, 100, 100), @"B");
  apksim_shim_input_touch(@"up", 300, 300);
  CHECK(b.taps == 0, @"an up with no down pressed the button: %d", b.taps);
  apksim_shim_input_touch(@"move", 300, 300);
  CHECK([UIApplication sharedApplication]->log.count == 0, @"a move with no down: %@", [UIApplication sharedApplication]->log);

  apksim_shim_input_touch(@"down", 300, 300);
  apksim_shim_input_touch(@"down", 320, 300);
  CHECK(events(@"cancelled main 150,150") == 1, @"a second down cancels the first: %@", [UIApplication sharedApplication]->log);
  apksim_shim_input_touch(@"up", 320, 300);
  CHECK(b.taps == 1, @"then it is a tap: %d", b.taps);
  apksim_shim_input_touch(@"down", 300, 300);
  apksim_shim_input_touch(@"cancel", 300, 300);
  apksim_shim_input_touch(@"up", 300, 300);
  CHECK(b.taps == 1, @"a cancelled touch: %d", b.taps);

  // A window that comes up under the finger does not take the touch over.
  [[UIApplication sharedApplication]->log removeAllObjects];
  apksim_shim_input_touch(@"down", 300, 300);
  UIWindow *toast = add_window(CGRectMake(100, 100, 200, 200), 2000, @"toast");
  (void)add_button(toast, toast.bounds, @"T");
  apksim_shim_input_touch(@"move", 310, 300);
  apksim_shim_input_touch(@"up", 310, 300);
  CHECK(events(@"moved main 155,150") == 1 && events(@"ended main 155,150") == 1, @"%@", [UIApplication sharedApplication]->log);

  // A swipe in a window that is not at the origin moves by the distance asked for.
  [[UIApplication sharedApplication]->log removeAllObjects];
  apksim_shim_input_swipe(300, 300, 300, 260, 32);
  CHECK(events(@"began toast 50,50") == 1 && events(@"ended toast 50,30") == 1, @"%@", [UIApplication sharedApplication]->log);
}

static void test_wheel(void) {
  fresh_app();
  UIScrollView *list = [[UIScrollView alloc] initWithFrame:gRoot.bounds];
  list.contentSize = CGSizeMake(393, 4000);
  [gRoot addSubview:list];
  UIScrollView *carousel = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 100, 393, 200)];
  carousel.contentSize = CGSizeMake(2000, 200);
  [list addSubview:carousel];
  CHECK(apksim_shim_input_wheel(300, 300, -2), @"wheel");
  CHECK(list.contentOffset.y == 80 && carousel.contentOffset.y == 0, @"a wheel over a carousel scrolls the list: %g", list.contentOffset.y);
  apksim_shim_input_wheel(300, 1000, 1);
  CHECK(list.contentOffset.y == 40, @"a positive amount scrolls up: %g", list.contentOffset.y);
}

// ---- text ----

@interface Limit : NSObject <UITextFieldDelegate, UITextViewDelegate> {
 @public
  NSUInteger max, returns;
  NSMutableArray<NSString *> *asked;
}
@end
@implementation Limit
- (instancetype)init { if ((self = [super init])) { max = 99; asked = [NSMutableArray new]; } return self; }
- (BOOL)textField:(UITextField *)f shouldChangeCharactersInRange:(NSRange)r replacementString:(NSString *)s {
  [asked addObject:[NSString stringWithFormat:@"%lu+%lu %@", (unsigned long)r.location, (unsigned long)r.length, s]];
  return f.text.length - r.length + s.length <= max;
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { (void)f; returns++; return YES; }
- (BOOL)textView:(UITextView *)v shouldChangeTextInRange:(NSRange)r replacementText:(NSString *)s {
  (void)r;
  if ([s isEqualToString:@"\n"]) { [v resignFirstResponder]; return NO; }
  return YES;
}
@end

// One box of a code entry: a digit moves the focus to the next box.
@interface CodeBox : UITextField {
  CodeBox *next;
}
@property (assign) CodeBox *next;
@end
@implementation CodeBox
@synthesize next;
- (void)insertText:(NSString *)s { [super insertText:s]; if (next) [next becomeFirstResponder]; }
@end

static void test_text(void) {
  fresh_app();
  CHECK(!apksim_shim_input_type(@"x"), @"typing with nothing focused is not ok");
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 100, 30)];
  [gRoot addSubview:f];
  Limit *d = [Limit new];
  f.delegate = d;
  [f becomeFirstResponder];
  d->max = 4;
  CHECK(apksim_shim_input_type(@"123456"), @"type");
  CHECK([f.text isEqualToString:@"1234"], @"a field that takes 4 characters has %@", f.text);

  d->max = 99;
  f.text = @"";
  f.selection = NSMakeRange(0, 0);
  [d->asked removeAllObjects];
  NSString *family = @"\U0001F44D\U0001F3FDe\u0301z";  // A thumb with a skin tone, an e with its accent, z.
  apksim_shim_input_type(family);
  CHECK([f.text isEqualToString:family], @"emoji and combining marks: %@", f.text);
  CHECK([d->asked containsObject:@"4+0 e\u0301"] || [d->asked containsObject:@"0+0 \U0001F44D"], @"characters whole: %@", d->asked);

  f.text = @"ab\U0001F44D";
  f.selection = NSMakeRange(4, 0);
  [d->asked removeAllObjects];
  apksim_shim_input_key(@"DEL", 1, @[]);
  CHECK([f.text isEqualToString:@"ab"] && [d->asked isEqualToArray:@[@"2+2 "]], @"DEL: %@, asked %@", f.text, d->asked);
  apksim_shim_input_key(@"B", 1, @[@"ctrl"]);
  CHECK([f.text isEqualToString:@"ab"], @"a shortcut typed: %@", f.text);
  apksim_shim_input_key(@"B", 1, @[@"shift"]);
  CHECK([f.text isEqualToString:@"abB"], @"shift+b: %@", f.text);
  apksim_shim_input_key(@"ENTER", 1, @[]);
  CHECK(d->returns == 1 && (f.events & UIControlEventEditingDidEndOnExit), @"ENTER: %lu, events %lx",
        (unsigned long)d->returns, (unsigned long)f.events);
  [UIPasteboard generalPasteboard].string = @"pasted";
  d->max = 5;
  CHECK(apksim_shim_input_paste() && [f.text isEqualToString:@"abB"], @"a paste the field refuses: %@", f.text);

  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(0, 50, 100, 100)];
  v.editable = YES;
  v.delegate = d;
  [gRoot addSubview:v];
  [v becomeFirstResponder];
  apksim_shim_input_type(@"note");
  apksim_shim_input_key(@"ENTER", 1, @[]);
  CHECK([v.text isEqualToString:@"note"] && ![v isFirstResponder], @"a text view that ends on Return: %@", v.text);

  CodeBox *a = [[CodeBox alloc] initWithFrame:CGRectMake(0, 200, 30, 30)];
  CodeBox *b = [[CodeBox alloc] initWithFrame:CGRectMake(40, 200, 30, 30)];
  a.next = b;
  [gRoot addSubview:a];
  [gRoot addSubview:b];
  [a becomeFirstResponder];
  apksim_shim_input_type(@"42");
  CHECK([a.text isEqualToString:@"4"] && [b.text isEqualToString:@"2"], @"one digit per box: %@ %@", a.text, b.text);
}

int main(int argc, char **argv) {
  @autoreleasepool {
    NSString *dir = [NSString stringWithUTF8String:argc > 1 ? argv[1] : "."];
    test_replies(dir);
    test_deep_and_cyclic();
    test_tap_text();
    test_windows();
    test_swiftui_sheet();
    test_touch_state();
    test_wheel();
    test_text();
    printf("%d checks, %d failed\n", gChecks, gFailures);
    fflush(stdout);
    _exit(gFailures ? 1 : 0);
  }
}
