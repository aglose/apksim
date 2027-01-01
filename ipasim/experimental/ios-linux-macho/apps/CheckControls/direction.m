// From right to left, in other digits and with large text: what goes wrong only for those who do not use a phone as we do.
#import "check.h"
#include <dlfcn.h>

static NSArray<UIView *> *all(UIView *v, Class c) {
  NSMutableArray *found = [NSMutableArray array];
  if ([v isKindOfClass:c]) [found addObject:v];
  for (UIView *s in v.subviews) [found addObjectsFromArray:all(s, c)];
  return found;
}
static NSString *says(UIView *v) {
  return v.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? @"right" : @"left";
}

// A controller's child, and a part of the screen that SwiftUI says it of, have a direction of their own.
static void traits(UIWindow *w) {
  UIViewController *up = w.rootViewController, *child = [[UIViewController alloc] init];
  UIView *in = [[UIView alloc] init];
  [child.view addSubview:in];
  [up addChildViewController:child];
  [up.view addSubview:child.view];
  UITraitCollection *t = [UITraitCollection traitCollectionWithLayoutDirection:UITraitEnvironmentLayoutDirectionRightToLeft];
  [up setOverrideTraitCollection:t forChildViewController:child];
  SAME(says(in), @"right", "a view in a controller whose parent says from right to left");
  SAME(says(up.view), @"left", "and not the parent's own");
  in.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
  SAME(says(in), @"left", "unless the view says otherwise");
  [child.view removeFromSuperview];
  [child removeFromParentViewController];

  void (*set)(UIView *, NSInteger) = dlsym(RTLD_DEFAULT, "ApxViewSetDirection");
  UIView *part = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 200, 50)];
  UIProgressView *bar = [[UIProgressView alloc] initWithFrame:CGRectMake(0, 0, 200, 4)];
  bar.progress = 0.25;
  UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 10, 100, 20)];
  [part addSubview:bar];
  [up.view addSubview:part];
  UILabel *held = [[UILabel alloc] init];
  held.text = @"held", held.translatesAutoresizingMaskIntoConstraints = NO;
  [part addSubview:held];
  [[held.leadingAnchor constraintEqualToAnchor:part.leadingAnchor constant:10] setActive:YES];
  [part layoutIfNeeded];
  NEAR(held.frame.origin.x, 10, 0.01, "after the leading edge");
  set(part, UITraitEnvironmentLayoutDirectionRightToLeft);
  [part addSubview:label];
  [part layoutIfNeeded];
  [bar layoutIfNeeded];
  SAME(says(label), @"right", "what comes later has it too");
  NEAR(CGRectGetMaxX(held.frame), 190, 0.51, "a constraint is worked out again");
  CHECK(all(bar, UIView.class).lastObject.frame.origin.x > 100, "it fills from the right", "%g",
        all(bar, UIView.class).lastObject.frame.origin.x);
  set(part, UITraitEnvironmentLayoutDirectionLeftToRight);
  [part layoutIfNeeded];
  SAME(says(label), @"left", "and back");
  NEAR(held.frame.origin.x, 10, 0.01, "with the constraint");
  part.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
  [part layoutIfNeeded];
  NEAR(CGRectGetMaxX(held.frame), 190, 0.51, "a view that is forced to the other side works it out again too");
  [part removeFromSuperview];
}

static void symbols(void) {
  for (NSString *name in @[ @"chevron.forward", @"arrow.backward", @"arrow.up.forward.app" ])
    CHECK([UIImage systemImageNamed:name].flipsForRightToLeftLayoutDirection, "it points along the text", "%s", name.UTF8String);
  for (NSString *name in @[ @"chevron.right", @"forward.fill", @"chevron.left.forwardslash.chevron.right" ])
    CHECK(![UIImage systemImageNamed:name].flipsForRightToLeftLayoutDirection, "it does not turn", "%s", name.UTF8String);
}

static void search(UIWindow *w) {
  UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 100, 393, 56)];
  bar.showsCancelButton = YES;
  bar.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
  [w.rootViewController.view addSubview:bar];
  [bar layoutIfNeeded];
  UIView *cancel = nil;
  for (UIButton *b in all(bar, UIButton.class))
    if ([b.currentTitle isEqual:@"Cancel"]) cancel = b;
  UIView *field = bar.searchTextField;
  NEAR(cancel.frame.origin.x, 8, 0.01, "Cancel trails, on the left");
  CHECK(field.frame.origin.x > CGRectGetMaxX(cancel.frame), "of the field", "%g", field.frame.origin.x);
  NEAR(CGRectGetMaxX(field.frame), 385, 0.01, "which begins at the right");
  [bar removeFromSuperview];
}

@interface Leaves : NSObject <UIPageViewControllerDataSource>
@property(nonatomic) NSArray<UIViewController *> *pages;
@end
@implementation Leaves
- (UIViewController *)pageViewController:(UIPageViewController *)p viewControllerBeforeViewController:(UIViewController *)vc {
  NSUInteger i = [_pages indexOfObject:vc];
  return i ? _pages[i - 1] : nil;
}
- (UIViewController *)pageViewController:(UIPageViewController *)p viewControllerAfterViewController:(UIViewController *)vc {
  NSUInteger i = [_pages indexOfObject:vc];
  return i + 1 < _pages.count ? _pages[i + 1] : nil;
}
@end
static void pages(UIWindow *w) {
  UIPageViewController *p =
      [[UIPageViewController alloc] initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll
                                      navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                                                    options:nil];
  Leaves *l = [[Leaves alloc] init];
  l.pages = @[ [UIViewController new], [UIViewController new] ];
  p.dataSource = l;
  [p setViewControllers:@[ l.pages[0] ] direction:UIPageViewControllerNavigationDirectionForward animated:NO completion:nil];
  UIViewController *was = w.rootViewController;
  w.rootViewController = p;
  [p.view layoutIfNeeded];
  UIScrollView *s = (id)all(p.view, UIScrollView.class).firstObject;
  double wide = s.bounds.size.width;
  CHECK(s.contentInset.left == -wide && s.contentInset.right == 0, "the next page is on the right", "%g %g",
        s.contentInset.left, s.contentInset.right);
  p.view.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
  [p.view setNeedsLayout];
  [p.view layoutIfNeeded];
  CHECK(s.contentInset.left == 0 && s.contentInset.right == -wide, "or on the left", "%g %g", s.contentInset.left,
        s.contentInset.right);
  w.rootViewController = was;
}

static void digits(UIWindow *w) {
  UIDatePicker *p = [[UIDatePicker alloc] initWithFrame:CGRectMake(0, 100, 393, 380)];
  p.locale = [NSLocale localeWithLocaleIdentifier:@"ar_EG"];
  p.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
  p.date = [NSDate dateWithTimeIntervalSince1970:1709467200];  // March 3rd, 2024
  p.datePickerMode = UIDatePickerModeDate;
  for (NSNumber *style in @[ @(UIDatePickerStyleInline), @(UIDatePickerStyleWheels) ]) {
    p.preferredDatePickerStyle = style.integerValue;
    if (!p.superview) [w.rootViewController.view addSubview:p];
    [p layoutIfNeeded];
    NSMutableString *texts = [NSMutableString string];
    for (UILabel *l in all(p, UILabel.class)) [texts appendFormat:@"%@ ", l.text];
    CHECK([texts containsString:@"٣"], "a day in the digits of the locale", "%s", texts.UTF8String);
    CHECK([texts rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789"]].length == 0,
          "and no others", "%s", texts.UTF8String);
  }
  [p removeFromSuperview];
}

// The menu of a button: from right to left its marks and pictures change sides; with large text its rows grow.
static void menu(UIWindow *w) {
  void (*show)(UIMenu *, UIView *, void (^)(UIAction *)) = dlsym(RTLD_DEFAULT, "apx_show_menu");
  BOOL (*size)(const char *) = dlsym(RTLD_DEFAULT, "ApxSetTextSize");
  UIAction *a = [UIAction actionWithTitle:@"First" image:[UIImage systemImageNamed:@"star"] identifier:nil handler:^(UIAction *x) {}];
  a.state = UIMenuElementStateOn;
  UIView *source = [[UIView alloc] initWithFrame:CGRectMake(100, 100, 50, 50)];
  [w.rootViewController.view addSubview:source];
  void (*set)(UIView *, NSInteger) = dlsym(RTLD_DEFAULT, "ApxViewSetDirection");
  UILabel *(^title)(void) = ^UILabel * {
    show([UIMenu menuWithChildren:@[ a ]], source, nil);
    UIView *popup = w.subviews.lastObject;
    for (UILabel *l in all(popup, UILabel.class))
      if ([l.text isEqual:@"First"]) return l;
    return nil;
  };
  UILabel *l = nil;
  NSArray<UIView *> *pictures = nil;
  // A button puts its picture after the title like this. It says nothing about the menu, which is as those around it.
  source.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
  l = title(), pictures = all(l.superview, UIImageView.class);
  CHECK(pictures.count == 2 && pictures[0].frame.origin.x > CGRectGetMaxX(l.frame) && pictures[1].frame.origin.x < l.frame.origin.x,
        "the picture is right of the title and the mark left", "%s", pictures.description.UTF8String);
  SAME(says(l), @"left", "the title from the left");
  [w.subviews.lastObject removeFromSuperview];
  source.semanticContentAttribute = UISemanticContentAttributeUnspecified;
  // In a part of the screen that is from right to left.
  set(source, UITraitEnvironmentLayoutDirectionRightToLeft);
  l = title(), pictures = all(l.superview, UIImageView.class);
  SAME(says(l), @"right", "the title from the right, beside its mark");
  CHECK(pictures.count == 2 && pictures[0].frame.origin.x < l.frame.origin.x && pictures[1].frame.origin.x > CGRectGetMaxX(l.frame),
        "the picture is left of the title and the mark right", "%s", pictures.description.UTF8String);
  NEAR(l.superview.frame.size.height, 44, 0.01, "a row");
  [w.subviews.lastObject removeFromSuperview];
  CHECK(size("accessibility-extra-extra-extra-large"), "a text size", "no");
  l = title();
  double needs = [l sizeThatFits:CGSizeMake(l.frame.size.width, 1e4)].height;
  CHECK(needs > 50 && l.frame.size.height >= needs && l.superview.frame.size.height >= needs, "a row has room for large text",
        "%g of %g in %g", l.frame.size.height, needs, l.superview.frame.size.height);
  [w.subviews.lastObject removeFromSuperview];
  size("large");
  SAME(UIApplication.sharedApplication.preferredContentSizeCategory, UIContentSizeCategoryLarge, "back");
  [source removeFromSuperview];
}

// A table: the signs of its rows while they are edited, and the letters at its side.
@interface Names : NSObject <UITableViewDataSource>
@end
@implementation Names
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 2; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = @"Name";
  return c;
}
- (NSArray<NSString *> *)sectionIndexTitlesForTableView:(UITableView *)t { return @[ @"A", @"B" ]; }
- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)path { return YES; }
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)a toIndexPath:(NSIndexPath *)b {}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)s forRowAtIndexPath:(NSIndexPath *)p {}
@end
static void rows(UIWindow *w) {
  void (*set)(UIView *, NSInteger) = dlsym(RTLD_DEFAULT, "ApxViewSetDirection");
  Names *names = [[Names alloc] init];
  UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, 320, 400) style:UITableViewStylePlain];
  t.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  set(t, UITraitEnvironmentLayoutDirectionRightToLeft);
  t.dataSource = names;
  [w.rootViewController.view addSubview:t];
  [t layoutIfNeeded];
  UIView *letters = all(t, NSClassFromString(@"ApxTableIndex")).firstObject;
  CHECK(letters && letters.frame.origin.x == 0, "the letters are on the left", "%g", letters.frame.origin.x);
  t.editing = YES;
  [t layoutIfNeeded];
  UITableViewCell *c = [t cellForRowAtIndexPath:PATH(0, 0)];
  [c layoutIfNeeded];
  UIView *minus = all(c, NSClassFromString(@"UITableViewCellEditControl")).firstObject,
         *grip = all(c, NSClassFromString(@"UITableViewCellReorderControl")).firstObject;
  CHECK(minus && CGRectGetMidX(minus.frame) > CGRectGetMaxX(c.contentView.frame), "the sign to remove is before the row's content",
        "%g %g", minus.frame.origin.x, CGRectGetMaxX(c.contentView.frame));
  CHECK(grip && CGRectGetMidX(grip.frame) < c.contentView.frame.origin.x, "the grip after it", "%g %g",
        CGRectGetMaxX(grip.frame), c.contentView.frame.origin.x);
  [t removeFromSuperview];
}

void direction(UIWindow *w) {
  rows(w);
  menu(w);
  traits(w);
  symbols();
  search(w);
  pages(w);
  digits(w);
}
