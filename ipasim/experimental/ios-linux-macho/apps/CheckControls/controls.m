// What controls say and do when code, not a finger, works them.
#import "check.h"

@interface Counter : NSObject
@property(nonatomic) int calls;
@property(nonatomic, strong) id sender;
@end
@implementation Counter
- (void)called:(id)sender { _calls++, _sender = sender; }
@end

static void switches(void) {
  UISwitch *s = [[UISwitch alloc] initWithFrame:CGRectMake(10, 20, 300, 5)];
  FRAME(s, 10, 20, 51, 31, "a switch keeps its size");
  Counter *c = [[Counter alloc] init];
  [s addTarget:c action:@selector(called:) forControlEvents:UIControlEventValueChanged];
  CHECK(!s.on, "off at first", "on");
  [s setOn:YES animated:NO];
  CHECK(s.on && c.calls == 0, "code changes it without telling its targets", "%d calls", c.calls);
  [s sendActionsForControlEvents:UIControlEventValueChanged];
  CHECK(c.calls == 1 && c.sender == s, "sendActionsForControlEvents:", "%d calls", c.calls);
  SAME([s actionsForTarget:c forControlEvent:UIControlEventValueChanged], @[ @"called:" ], "actionsForTarget:");
  CHECK(s.allTargets.count == 1 && s.allControlEvents == UIControlEventValueChanged, "allTargets", "differ");
  [s removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
  [s sendActionsForControlEvents:UIControlEventValueChanged];
  CHECK(c.calls == 1, "removed targets are not called", "%d calls", c.calls);
}

static void sliders(void) {
  UISlider *s = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 200, 31)];
  CHECK(s.minimumValue == 0 && s.maximumValue == 1 && s.value == 0, "a slider's defaults", "%g", s.value);
  s.value = 7;
  NEAR(s.value, 1, 0, "not above the maximum");
  s.maximumValue = 100;
  s.value = 40;
  s.maximumValue = 30;
  NEAR(s.value, 30, 0, "a lower maximum takes the value along");
  s.minimumValue = 35;
  CHECK(s.value >= 35, "a higher minimum too", "%g", s.value);

  UIStepper *p = [[UIStepper alloc] init];
  CHECK(p.bounds.size.width == 94 && p.bounds.size.height == 32, "a stepper's size", "%g", p.bounds.size.width);
  CHECK(p.minimumValue == 0 && p.maximumValue == 100 && p.stepValue == 1, "a stepper's defaults", "%g", p.maximumValue);
  p.value = 200;
  NEAR(p.value, 100, 0, "a stepper stays in its range");
  SAME(raised(^{ p.stepValue = 0; }), NSInvalidArgumentException, "a step of 0");

  UIProgressView *g = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
  g.progress = 1.5;
  NEAR(g.progress, 1, 0, "progress up to 1");
  g.progress = -1;
  NEAR(g.progress, 0, 0, "and from 0");

  UIPageControl *d = [[UIPageControl alloc] init];
  d.numberOfPages = 3;
  d.currentPage = 9;
  CHECK(d.currentPage == 2, "the last page at most", "%ld", (long)d.currentPage);
  d.numberOfPages = 2;
  CHECK(d.currentPage == 1, "fewer pages", "%ld", (long)d.currentPage);
}

static void segments(void) {
  UISegmentedControl *s = [[UISegmentedControl alloc] initWithItems:@[ @"One", @"Two", @"Three" ]];
  CHECK(s.numberOfSegments == 3 && s.selectedSegmentIndex == UISegmentedControlNoSegment, "nothing selected at first",
        "%ld", (long)s.selectedSegmentIndex);
  CHECK(s.bounds.size.height == 32 && s.intrinsicContentSize.height == 31, "its height: a point more than it asks for",
        "%g, %g", s.bounds.size.height, s.intrinsicContentSize.height);
  s.selectedSegmentIndex = 1;
  [s insertSegmentWithTitle:@"Zero" atIndex:0 animated:NO];
  SAME([s titleForSegmentAtIndex:0], @"Zero", "inserted in front");
  SAME([s titleForSegmentAtIndex:s.selectedSegmentIndex], @"Two", "the selection stays with its segment");
  [s removeSegmentAtIndex:s.selectedSegmentIndex animated:NO];
  CHECK(s.selectedSegmentIndex == UISegmentedControlNoSegment, "removing the selected one", "%ld",
        (long)s.selectedSegmentIndex);
  [s setTitle:@"Drei" forSegmentAtIndex:2];
  SAME([s titleForSegmentAtIndex:2], @"Drei", "a changed title");
  [s setEnabled:NO forSegmentAtIndex:2];
  CHECK(![s isEnabledForSegmentAtIndex:2] && [s isEnabledForSegmentAtIndex:0], "one disabled", "no");
  [s removeAllSegments];
  CHECK(s.numberOfSegments == 0, "all removed", "%lu", (unsigned long)s.numberOfSegments);
}

static void buttons(void) {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
  [b setTitle:@"Normal" forState:UIControlStateNormal];
  [b setTitle:@"Off" forState:UIControlStateDisabled];
  [b setTitleColor:UIColor.redColor forState:UIControlStateNormal];
  SAME(b.currentTitle, @"Normal", "the title");
  b.enabled = NO;
  SAME(b.currentTitle, @"Off", "of a disabled button");
  SAME(b.currentTitleColor, UIColor.redColor, "what is not set for a state is that of the normal one");
  b.enabled = YES;
  b.selected = YES;
  SAME(b.currentTitle, @"Normal", "selected without a title of its own");
  CHECK([b titleForState:UIControlStateSelected] == nil || [[b titleForState:UIControlStateSelected] isEqual:@"Normal"],
        "titleForState:", "%s", [b titleForState:UIControlStateSelected].UTF8String);
  CGSize one = b.intrinsicContentSize;
  b.contentEdgeInsets = UIEdgeInsetsMake(5, 10, 5, 10);
  NEAR(b.intrinsicContentSize.width - one.width, 20, 1, "insets make it wider");
  [b setTitle:@"Normal and longer" forState:UIControlStateNormal];
  CHECK(b.intrinsicContentSize.width > one.width + 40, "and so does a longer title", "%g",
        b.intrinsicContentSize.width);

  __block int runs = 0;
  UIAction *a = [UIAction actionWithTitle:@"Act" image:nil identifier:nil handler:^(UIAction *x) { runs++; }];
  SAME([UIButton buttonWithType:UIButtonTypeClose].accessibilityLabel, @"Close", "a close button says so");
  SAME([UIButton buttonWithType:UIButtonTypeDetailDisclosure].accessibilityLabel, @"More Info", "and one for details");
  UIButton *c = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:a];
  SAME(c.currentTitle, @"Act", "titled by its action");
  [c sendActionsForControlEvents:UIControlEventTouchUpInside];
  [c sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
  CHECK(runs == 1, "a primary action runs for the primary event", "%d", runs);
  UIButtonConfiguration *k = [UIButtonConfiguration filledButtonConfiguration];
  k.title = @"Filled";
  k.subtitle = @"below";
  UIButton *f = [UIButton buttonWithConfiguration:k primaryAction:nil];
  CGSize big = f.intrinsicContentSize;
  k.subtitle = nil;
  f.configuration = k;
  CHECK(big.height > f.intrinsicContentSize.height + 8, "a subtitle takes a line", "%g and %g", big.height,
        f.intrinsicContentSize.height);
  SAME(f.configuration.title, @"Filled", "the configuration comes back");
}

static UIImageView *showing(UIImage *image, UIView *v) {
  if ([v isKindOfClass:[UIImageView class]] && ((UIImageView *)v).image == image) return (UIImageView *)v;
  for (UIView *s in v.subviews) {
    UIImageView *found = showing(image, s);
    if (found) return found;
  }
  return nil;
}
// The same background behind whatever can have one.
static void backgrounds(void) {
  UIImage *picture = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 4)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [UIColor.redColor setFill];
    UIRectFill(CGRectMake(0, 0, 8, 4));
  }];
  UIBackgroundConfiguration *b = [UIBackgroundConfiguration clearConfiguration];
  CHECK(b.imageContentMode == UIViewContentModeScaleToFill, "a background's picture fills it", "%d", (int)b.imageContentMode);
  b.image = picture;
  b.imageContentMode = UIViewContentModeScaleAspectFit;
  UIView *custom = b.customView = [[UIView alloc] init];
  b.visualEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleLight];
  UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
  UITableViewCell *row = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  UICollectionViewCell *cell = [[UICollectionViewCell alloc] init];
  UITableViewHeaderFooterView *header = [[UITableViewHeaderFooterView alloc] initWithReuseIdentifier:nil];
  UIContentUnavailableConfiguration *page = [UIContentUnavailableConfiguration emptyConfiguration];
  page.background = b;
  UIContentUnavailableView *none = [[UIContentUnavailableView alloc]
      initWithConfiguration:[UIContentUnavailableConfiguration emptyConfiguration]];
  for (UIView *v in @[ button, row, header, cell, none ]) {
    const char *name = class_getName(v.class);
    v.frame = CGRectMake(0, 0, 60, 40);
    UIButtonConfiguration *k = [UIButtonConfiguration plainButtonConfiguration];
    k.background = b;
    if (v == button) button.configuration = k;
    if (v == row) row.backgroundConfiguration = b;
    if (v == cell) cell.backgroundConfiguration = b;
    if (v == header) header.backgroundConfiguration = b;
    if (v == none) none.configuration = page;
    [v layoutIfNeeded];
    UIImageView *shown = showing(picture, v);
    CHECK(shown && CGSizeEqualToSize(shown.bounds.size, v.bounds.size) && shown.contentMode == b.imageContentMode, name, "its background's picture: %s",
          shown.description.UTF8String ?: "none");
    CHECK([custom isDescendantOfView:v] && CGSizeEqualToSize(custom.bounds.size, v.bounds.size), name, "its background's view: %s", custom.description.UTF8String);
    CHECK([shown.superview.subviews.firstObject isKindOfClass:[UIVisualEffectView class]], name, "its background has no effect");
    [custom removeFromSuperview];
  }
  button.configuration = [UIButtonConfiguration plainButtonConfiguration];
  CHECK(!showing(picture, button), "a background without a picture", "still there");

  // The app's own picture as the custom view, then another background, then the first again.
  UIImageView *own = [[UIImageView alloc] init];
  UIBackgroundConfiguration *first = [UIBackgroundConfiguration clearConfiguration], *second = [first copy];
  first.customView = own, second.image = picture;
  for (UIView *v in @[ button, cell ]) {
    for (UIBackgroundConfiguration *c in @[ first, second, first ]) {
      UIButtonConfiguration *k = [UIButtonConfiguration plainButtonConfiguration];
      k.background = c;
      if (v == button) button.configuration = k;
      else cell.backgroundConfiguration = c;
      [v layoutIfNeeded];
    }
    CHECK(!own.image && !showing(picture, v), class_getName(v.class), "an app's own view got the background's picture");
  }
  // A custom view that constraints would place, in a view that gets another size.
  own.translatesAutoresizingMaskIntoConstraints = NO;
  row.backgroundConfiguration = header.backgroundConfiguration = nil;
  for (UIView *v in @[ row, header ]) {
    if (v == row) row.backgroundConfiguration = first;
    else header.backgroundConfiguration = first;
    for (int h = 40; h < 200; h += 50) {
      v.frame = CGRectMake(0, 0, 60, h);
      [v layoutIfNeeded];
      CHECK(CGRectEqualToRect([own convertRect:own.bounds toView:v], v.bounds), class_getName(v.class), "%d high, its background's view: %s", h, own.description.UTF8String);
    }
  }
}

@interface FieldLog : NSObject <UITextFieldDelegate>
@property(nonatomic, strong) NSMutableArray *log;
@end
@implementation FieldLog
- (BOOL)textFieldShouldBeginEditing:(UITextField *)f { [_log addObject:@"should"]; return YES; }
- (void)textFieldDidBeginEditing:(UITextField *)f { [_log addObject:@"did"]; }
- (BOOL)textFieldShouldEndEditing:(UITextField *)f { [_log addObject:@"shouldEnd"]; return YES; }
- (void)textFieldDidEndEditing:(UITextField *)f reason:(UITextFieldDidEndEditingReason)r { [_log addObject:@"end"]; }
@end

// Shows its own keys, from a controller.
@interface Keys : UIView
@end
@implementation Keys {
  UIInputViewController *_keys;
}
- (BOOL)canBecomeFirstResponder { return YES; }
- (UIInputViewController *)inputViewController {
  if (!_keys) {
    _keys = [[UIInputViewController alloc] init];
    _keys.view.frame = CGRectMake(0, 0, 100, 180);
  }
  return _keys;
}
@end

static void fields(UIWindow *w) {
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(20, 100, 200, 34)];
  SAME(f.text, @"", "an empty field's text is not nil");
  f.text = nil;
  SAME(f.text, @"", "nor after nil");
  FieldLog *d = [[FieldLog alloc] init];
  d.log = [NSMutableArray array];
  f.delegate = d;
  Counter *c = [[Counter alloc] init];
  [f addTarget:c action:@selector(called:) forControlEvents:UIControlEventEditingChanged];
  CHECK(![f becomeFirstResponder], "no first responder outside a window", "it is");
  UIView *later = [[UIView alloc] initWithFrame:w.bounds];
  [later addSubview:f];
  [d.log removeAllObjects];
  [w.rootViewController.view addSubview:later];
  CHECK(f.editing && f.isFirstResponder, "a field that asked in viewDidLoad edits when it comes into the window",
        "not");
  SAME([d.log componentsJoinedByString:@" "], @"should did", "what the delegate hears then");
  [f resignFirstResponder];
  [later removeFromSuperview];
  // Of two that asked the last one edits, and the other does not the next time.
  UITextField *early = [[UITextField alloc] initWithFrame:CGRectMake(0, 60, 100, 30)];
  [later addSubview:early];
  [early becomeFirstResponder];
  [f becomeFirstResponder];
  [w.rootViewController.view addSubview:later];
  CHECK(f.isFirstResponder, "the last field that asked edits", "it does not");
  [f resignFirstResponder];
  [later removeFromSuperview];
  [w.rootViewController.view addSubview:later];
  CHECK(!f.isFirstResponder && !early.isFirstResponder, "nobody edits when the view comes again", "%s",
        f.isFirstResponder ? "the last" : "the first");
  [w.rootViewController.view addSubview:f];
  [later removeFromSuperview];
  CHECK(!f.isFirstResponder, "a field that has resigned does not", "it edits");
  [d.log removeAllObjects];
  CHECK([f becomeFirstResponder] && f.editing && f.isFirstResponder, "editing", "not");
  SAME([d.log componentsJoinedByString:@" "], @"should did", "what the delegate hears at the start");
  [f insertText:@"hello"];
  CHECK([f.text isEqual:@"hello"] && c.calls == 1, "typed text", "%s, %d calls", f.text.UTF8String, c.calls);
  f.text = @"set";
  CHECK(c.calls == 1, "text from code sends no event", "%d calls", c.calls);
  [f deleteBackward];
  SAME(f.text, @"se", "the caret is at the end");
  UITextPosition *from = f.beginningOfDocument, *to = [f positionFromPosition:from offset:1];
  f.selectedTextRange = [f textRangeFromPosition:from toPosition:to];
  SAME([f textInRange:f.selectedTextRange], @"s", "a selection");
  [f insertText:@"th"];
  SAME(f.text, @"the", "typing replaces it");
  NEAR([f offsetFromPosition:from toPosition:f.selectedTextRange.start], 2, 0, "the caret after it");
  [d.log removeAllObjects];
  CHECK([w endEditing:NO] && !f.editing, "endEditing:", "still editing");
  SAME([d.log componentsJoinedByString:@" "], @"shouldEnd end", "what the delegate hears at the end");

  // An input view is as high the third time as the first, and so is an accessory that is as high as its contents.
  UITextField *other = [[UITextField alloc] initWithFrame:CGRectMake(20, 150, 200, 34)];
  [w.rootViewController.view addSubview:other];
  UIPickerView *picker = [[UIPickerView alloc] init];
  UIView *above = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 10)], *in = [[UIView alloc] init];
  above.autoresizingMask = UIViewAutoresizingFlexibleHeight;
  in.translatesAutoresizingMaskIntoConstraints = NO;
  [above addSubview:in];
  [NSLayoutConstraint activateConstraints:@[
    [in.heightAnchor constraintEqualToConstant:40], [in.topAnchor constraintEqualToAnchor:above.topAnchor],
    [in.bottomAnchor constraintEqualToAnchor:above.bottomAnchor], [in.leadingAnchor constraintEqualToAnchor:above.leadingAnchor],
  ]];
  f.inputView = picker;
  f.inputAccessoryView = above;
  [f becomeFirstResponder];
  double first = picker.bounds.size.height;
  CHECK(first > 200 && above.bounds.size.height == 40, "an input view and an accessory", "%g and %g high", first, above.bounds.size.height);
  for (int i = 0; i < 2; i++) {
    [other becomeFirstResponder];
    CHECK(!picker.window && !above.window, "they go with their field", "still there");
    [f becomeFirstResponder];
  }
  CHECK(picker.bounds.size.height == first, "the input view again", "%g high, was %g", picker.bounds.size.height, first);
  in.constraints.firstObject.constant = 60;
  [f reloadInputViews];
  CHECK(above.bounds.size.height == 60 && above.autoresizingMask != 0, "the accessory again, with more in it", "%g high", above.bounds.size.height);
  // One that sizes itself, and a controller's in place of the keyboard.
  UIInputView *bar = [[UIInputView alloc] initWithFrame:CGRectZero inputViewStyle:UIInputViewStyleKeyboard];
  CHECK(bar.inputViewStyle == UIInputViewStyleKeyboard && bar.backgroundColor, "looks like the keyboard", "%d", (int)bar.inputViewStyle);
  bar.allowsSelfSizing = YES;
  UILabel *label = [[UILabel alloc] init];
  label.text = @"Next";
  label.translatesAutoresizingMaskIntoConstraints = NO;
  [bar addSubview:label];
  [NSLayoutConstraint activateConstraints:@[
    [label.topAnchor constraintEqualToAnchor:bar.topAnchor constant:8], [label.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor],
    [bar.bottomAnchor constraintEqualToAnchor:label.bottomAnchor constant:8], [label.heightAnchor constraintEqualToConstant:30],
  ]];
  f.inputAccessoryView = bar;
  [f reloadInputViews];
  CHECK(bar.window && bar.bounds.size.height == 46 && !above.window, "an accessory that sizes itself", "%g high", bar.bounds.size.height);
  [w endEditing:YES];
  Keys *keys = [[Keys alloc] initWithFrame:CGRectMake(20, 150, 100, 30)];
  [w.rootViewController.view addSubview:keys];
  CHECK([keys becomeFirstResponder] && keys.inputViewController.view.window && keys.inputViewController.view.bounds.size.height == 180,
        "a controller's view in place of the keyboard", "%g high", keys.inputViewController.view.bounds.size.height);
  CHECK(!bar.window, "without the accessory of the field before", "still there");
  [keys.inputViewController dismissKeyboard];
  CHECK(!keys.isFirstResponder, "dismissKeyboard", "still first responder");
  [keys removeFromSuperview];
  [other removeFromSuperview];
  [f removeFromSuperview];
}

static void labels(void) {
  UILabel *l = [[UILabel alloc] init];
  CHECK(CGSizeEqualToSize(l.intrinsicContentSize, CGSizeZero), "an empty label has no size", "%g",
        l.intrinsicContentSize.height);
  l.text = @"one two three four five six seven eight nine ten";
  CGSize one = l.intrinsicContentSize;
  NEAR(one.height, 20.5, 0.51, "one line of 17 points");
  l.numberOfLines = 0;
  CGSize fit = [l sizeThatFits:CGSizeMake(100, 1000)];
  CHECK(fit.width <= 100 && fit.height > one.height * 3, "wrapped", "%g x %g", fit.width, fit.height);
  l.numberOfLines = 2;
  NEAR([l sizeThatFits:CGSizeMake(100, 1000)].height, 40.67, 0.7, "two lines at most");
  l.attributedText = [[NSAttributedString alloc] initWithString:@"rich" attributes:@{
    NSFontAttributeName : [UIFont systemFontOfSize:30]
  }];
  SAME(l.text, @"rich", "the text of an attributed text");
  CHECK(l.intrinsicContentSize.height > 30, "sized by its own font", "%g", l.intrinsicContentSize.height);
  // The colour of the first word becomes the label's, and the rest, which has none, stays as it was.
  NSMutableAttributedString *partly = [[NSMutableAttributedString alloc] initWithString:@"red then not"];
  [partly addAttribute:NSForegroundColorAttributeName value:UIColor.redColor range:NSMakeRange(0, 3)];
  l.textColor = UIColor.blueColor;
  l.attributedText = partly;
  SAME(l.textColor, UIColor.redColor, "the label's colour is its first character's");
  SAME([l.attributedText attribute:NSForegroundColorAttributeName atIndex:5 effectiveRange:NULL], UIColor.blueColor,
       "of a text that is partly red the rest keeps the label's colour");

  UIGraphicsBeginImageContextWithOptions(CGSizeMake(12, 7), NO, 2);
  UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  UIImageView *v = [[UIImageView alloc] initWithImage:image];
  FRAME(v, 0, 0, 12, 7, "an image view as big as its image");
  CHECK(!v.userInteractionEnabled, "which takes no touches", "it does");
  v.image = nil;
  CHECK(v.intrinsicContentSize.width == UIViewNoIntrinsicMetric, "no image, no size", "%g",
        v.intrinsicContentSize.width);
}

static NSString *look(UIListContentView *v) {
  NSMutableString *all = [NSMutableString string];
  for (UIView *s in v.subviews) {
    if (s.hidden) continue;
    if ([s isKindOfClass:[UIImageView class]]) {
      UIColor *tint = s.tintColor;
      [all appendFormat:@"image %@ radius %g\n", [tint isEqual:v.tintColor] ? @"as around it" : tint.description,
                        s.layer.cornerRadius];
      continue;
    }
    UILabel *l = (UILabel *)s;
    [all appendFormat:@"%@ lines %ld break %ld align %ld fits %d %g\n", l.attributedText, (long)l.numberOfLines,
                      (long)l.lineBreakMode, (long)l.textAlignment, l.adjustsFontSizeToFitWidth, l.minimumScaleFactor];
  }
  return all;
}
// A cell used again shows nothing of the configuration before.
static void contents(void) {
  UIListContentConfiguration *plain = [UIListContentConfiguration subtitleCellConfiguration];
  plain.text = @"plain";
  plain.secondaryText = @"below";
  plain.image = [UIImage systemImageNamed:@"star"];
  NSString *want = look((id)[plain makeContentView]);
  UIListContentConfiguration *odd = [plain copy], *rich = [plain copy];
  odd.imageProperties.tintColor = UIColor.redColor;
  odd.imageProperties.cornerRadius = 5;
  for (UIListContentTextProperties *p in @[ odd.textProperties, odd.secondaryTextProperties ]) {
    p.font = [UIFont boldSystemFontOfSize:30];
    p.color = UIColor.greenColor;
    p.alignment = UIListContentTextAlignmentCenter;
    p.lineBreakMode = NSLineBreakByTruncatingHead;
    p.numberOfLines = 3;
    p.adjustsFontSizeToFitWidth = YES;
    p.minimumScaleFactor = 0.5;
    p.transform = UIListContentTextTransformUppercase;
  }
  rich.attributedText = rich.secondaryAttributedText = [[NSAttributedString alloc] initWithString:@"rich" attributes:@{
    NSFontAttributeName : [UIFont boldSystemFontOfSize:30], NSForegroundColorAttributeName : UIColor.redColor,
    NSUnderlineStyleAttributeName : @1
  }];
  for (UIListContentConfiguration *before in @[ odd, rich ]) {
    UIListContentView *v = (id)[before makeContentView];
    CHECK(![look(v) isEqual:want], "a configuration shows", "it does not");
    v.configuration = plain;
    SAME(look(v), want, "a content view used again");
  }
}

// The colour, as RRGGBBAA, at a point of what a view and its subviews draw.
static unsigned color(UIView *v, double x, double y) {
  [v layoutIfNeeded];
  unsigned char p[4] = {0};
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  CGContextTranslateCTM(c, 0, 1);
  CGContextScaleCTM(c, 1, -1);
  CGContextTranslateCTM(c, -x, -y);
  [v.layer renderInContext:c];
  CGContextRelease(c);
  return (unsigned)p[0] << 24 | (unsigned)p[1] << 16 | (unsigned)p[2] << 8 | p[3];
}
static UIImage *filled(UIColor *c, double width) {
  UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(width, 4)];
  return [r imageWithActions:^(UIGraphicsImageRendererContext *x) {
    [c setFill];
    [x fillRect:CGRectMake(0, 0, width, 4)];
  }];
}
#define COLOR(view, x, y, want, name) \
  do { \
    unsigned c_ = color(view, x, y); \
    CHECK(c_ == (want), name, "got %08x", c_); \
  } while (0)

// The images that apps gave controls before iOS 13 had appearances.
// The frames of an image run by themselves in a view that is already on the screen, and end with the image.
static void frames(UIWindow *w) {
  UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 4, 4)];
  [w addSubview:v];
  UIImage *red = filled(UIColor.redColor, 4), *blue = filled(UIColor.blueColor, 4);
  v.image = [UIImage animatedImageWithImages:@[ red, blue ] duration:0.1];
  CHECK(v.isAnimating, "an animated image runs", "it does not");
  unsigned seen = 0;
  NSDate *end = [NSDate dateWithTimeIntervalSinceNow:10];
  while (seen != 3 && end.timeIntervalSinceNow > 0) {
    seen |= color(v, 2, 2) == 0xff0000ff ? 1 : color(v, 2, 2) == 0x0000ffff ? 2 : 0;
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  }
  CHECK(seen == 3, "both frames are seen", "%u", seen);
  v.image = blue;
  CHECK(!v.isAnimating && color(v, 2, 2) == 0x0000ffff, "until another image is set", "%x", color(v, 2, 2));
  [v removeFromSuperview];
}
#define REFUSED(object, key)                                                                     \
  do {                                                                                            \
    NSString *got_ = @"nothing";                                                                   \
    @try { [object valueForKey:@key]; } @catch (NSException *e) { got_ = e.name; }                 \
    SAME(got_, NSGenericException, key);                                                           \
  } while (0)
static void skins(UIWindow *w) {
  UISegmentedControl *s = [[UISegmentedControl alloc] initWithItems:@[ @"", @"", @"" ]];
  s.frame = CGRectMake(0, 0, 300, 30);
  s.selectedSegmentIndex = 1;
  [s setBackgroundImage:filled(UIColor.redColor, 4) forState:UIControlStateNormal barMetrics:UIBarMetricsDefault];
  [s setBackgroundImage:filled(UIColor.greenColor, 4) forState:UIControlStateSelected barMetrics:UIBarMetricsDefault];
  [s setDividerImage:filled(UIColor.blueColor, 4) forLeftSegmentState:UIControlStateNormal
      rightSegmentState:UIControlStateNormal barMetrics:UIBarMetricsDefault];
  COLOR(s, 50, 1, 0xff0000ff, "the image of a segment");
  COLOR(s, 150, 1, 0x00ff00ff, "of the selected one");
  COLOR(s, 100, 15, 0x0000ffff, "and between two");
  COLOR(s, 0, 0, 0xff0000ff, "no round corners");
  CHECK([s backgroundImageForState:UIControlStateSelected barMetrics:UIBarMetricsDefault] != nil, "can be read", "no");
  UIImage *dot = [filled(UIColor.whiteColor, 10) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
  for (NSUInteger i = 0; i < 3; i++) [s setImage:dot forSegmentAtIndex:i];
  [s setContentPositionAdjustment:UIOffsetMake(30, 0) forSegmentType:UISegmentedControlSegmentAny
                       barMetrics:UIBarMetricsDefault];
  [s setContentPositionAdjustment:UIOffsetMake(0, -8) forSegmentType:UISegmentedControlSegmentRight
                       barMetrics:UIBarMetricsDefault];
  COLOR(s, 80, 15, 0xffffffff, "the content of a segment is moved");
  COLOR(s, 50, 15, 0xff0000ff, "away from its middle");
  COLOR(s, 180, 15, 0xffffffff, "that of the next one too");
  COLOR(s, 250, 7, 0xffffffff, "the last one has a place of its own");
  UIOffset last = [s contentPositionAdjustmentForSegmentType:UISegmentedControlSegmentRight
                                                  barMetrics:UIBarMetricsDefault];
  CHECK(last.vertical == -8, "which can be read", "%g", last.vertical);

  UINavigationBar *bar = [[UINavigationBar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
  UINavigationItem *first = [[UINavigationItem alloc] initWithTitle:@"First"],
                   *second = [[UINavigationItem alloc] initWithTitle:@"Second"];
  UIBarButtonItem *right = [[UIBarButtonItem alloc] initWithTitle:@"Right" style:UIBarButtonItemStylePlain target:nil
                                                           action:NULL];
  [right setBackgroundImage:filled(UIColor.greenColor, 4) forState:UIControlStateNormal barMetrics:UIBarMetricsDefault];
  [right setBackButtonTitlePositionAdjustment:UIOffsetMake(-1000, 0) forBarMetrics:UIBarMetricsDefault];
  UIBarButtonItem *back = [[UIBarButtonItem alloc] initWithTitle:@"Behind" style:UIBarButtonItemStylePlain target:nil
                                                          action:NULL];
  [back setBackButtonBackgroundImage:filled(UIColor.redColor, 4) forState:UIControlStateNormal
                          barMetrics:UIBarMetricsDefault];
  second.rightBarButtonItem = right;
  first.backBarButtonItem = back;
  bar.items = @[ first, second ];
  [w.rootViewController.view addSubview:bar];
  [bar layoutIfNeeded];
  UIView *r = [right valueForKey:@"view"];
  CGRect f = [r convertRect:r.bounds toView:bar];
  CHECK(r != nil && f.size.width > 20, "an item's view", "%g wide", f.size.width);
  COLOR(bar, f.origin.x + 1, CGRectGetMinY(f) + 1, 0x00ff00ff, "behind an item");
  SAME(right.title, @"Right", "a moved title of back buttons leaves other items alone");
  __block UIButton *behind = nil;
  void (^look)(UIView *) = ^(UIView *v) {
    for (UIView *b in v.subviews)
      if ([b isKindOfClass:[UIButton class]] && [b.accessibilityLabel isEqual:@"Behind"]) behind = (UIButton *)b;
  };
  look(bar);
  for (UIView *v in bar.subviews) look(v);
  SAME(behind.currentAttributedTitle.string, @"Behind", "the back button's title");
  f = [behind convertRect:behind.bounds toView:bar];
  COLOR(bar, CGRectGetMaxX(f) - 1, CGRectGetMinY(f) + 1, 0xff0000ff, "behind the back button");
  [back setBackButtonTitlePositionAdjustment:UIOffsetMake(-1000, 0) forBarMetrics:UIBarMetricsDefault];
  [bar layoutIfNeeded];
  CHECK(!behind.currentAttributedTitle.length, "its title moved out of sight", "%s",
        behind.currentAttributedTitle.string.UTF8String);
  [right setTitlePositionAdjustment:UIOffsetMake(3, 5) forBarMetrics:UIBarMetricsDefault];
  [right setBackgroundVerticalPositionAdjustment:-4 forBarMetrics:UIBarMetricsDefault];
  [bar layoutIfNeeded];
  UIButton *moved = [right valueForKey:@"view"];
  CHECK(moved.titleEdgeInsets.top == 5 && moved.titleEdgeInsets.left == 3, "an item's title is moved", "%g",
        moved.titleEdgeInsets.top);
  CHECK([moved backgroundRectForBounds:CGRectMake(0, 0, 9, 9)].origin.y == -4, "and what is behind it", "it is not");
  CHECK([right titlePositionAdjustmentForBarMetrics:UIBarMetricsDefault].vertical == 5 &&
            [right backgroundVerticalPositionAdjustmentForBarMetrics:UIBarMetricsDefault] == -4,
        "both can be read", "no");
  [right setBackgroundImage:filled(UIColor.blueColor, 4) forState:UIControlStateNormal style:UIBarButtonItemStylePlain
                 barMetrics:UIBarMetricsDefault];
  [right setBackgroundImage:filled(UIColor.blackColor, 4) forState:UIControlStateNormal style:UIBarButtonItemStyleDone
                 barMetrics:UIBarMetricsDefault];
  [right setBackgroundVerticalPositionAdjustment:0 forBarMetrics:UIBarMetricsDefault];
  [bar layoutIfNeeded];
  r = [right valueForKey:@"view"];
  f = [r convertRect:r.bounds toView:bar];
  COLOR(bar, f.origin.x + 1, CGRectGetMinY(f) + 1, 0x0000ffff, "the background for its style goes before the other");
  [bar removeFromSuperview];

  // The view that holds a bar's items: its margins are theirs.
  bar = [[UINavigationBar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
  UINavigationItem *only = [[UINavigationItem alloc] initWithTitle:@"Only"];
  UIView *own = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 30, 30)];
  only.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:own];
  bar.items = @[ only ];
  [w.rootViewController.view addSubview:bar];
  [bar layoutIfNeeded];
  NEAR(CGRectGetMaxX([own convertRect:own.bounds toView:bar]), 304, 0.01, "an item is 16 points from the edge");
  for (UIView *v in bar.subviews)
    if ([NSStringFromClass(v.class) isEqualToString:@"_UINavigationBarContentView"]) v.layoutMargins = UIEdgeInsetsZero;
  [bar layoutIfNeeded];
  NEAR(CGRectGetMaxX([own convertRect:own.bounds toView:bar]), 320, 0.01, "or as far as the app says");
  [bar removeFromSuperview];

  // iOS 5's images of a tab, which are not tinted.
  UITabBarItem *tab = [[UITabBarItem alloc] initWithTitle:@"Tab" image:nil tag:0];
  [tab setFinishedSelectedImage:filled(UIColor.greenColor, 20) withFinishedUnselectedImage:filled(UIColor.redColor, 20)];
  UITabBar *tabs = [[UITabBar alloc] initWithFrame:CGRectMake(0, 0, 320, 49)];
  tabs.items = @[ tab ];
  [w.rootViewController.view addSubview:tabs];
  [tabs layoutIfNeeded];
  COLOR(tabs, 160, 17, 0xff0000ff, "a tab's finished image");
  tabs.selectedItem = tab;
  [tabs layoutIfNeeded];
  COLOR(tabs, 160, 17, 0x00ff00ff, "and the selected one");
  UIView *button = [tab valueForKey:@"view"];
  CHECK([button isKindOfClass:UIControl.class] && [button isDescendantOfView:tabs], "a tab's view", "none");
  button.transform = CGAffineTransformMakeScale(0.5, 0.5);
  button.hidden = YES;
  [tabs setNeedsLayout];
  [tabs layoutIfNeeded];
  CHECK(button.hidden && button.transform.a == 0.5, "is left as the app made it", "it is not");
  [tabs removeFromSuperview];

  // Names of UIKit's own that apps ask for with key-value coding, and those that iOS 13 and later refuse.
  UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 200, 40)];
  field.placeholder = @"Name";
  field.font = [UIFont systemFontOfSize:30];
  NEAR([[field valueForKeyPath:@"placeholderLabel.font.pointSize"] doubleValue], 30, 0.01, "a placeholder has the field's font");
  REFUSED(field, "_placeholderLabel");
  UISearchBar *search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 56)];
  REFUSED(search, "_searchField");
  REFUSED(search, "_cancelButton");
  REFUSED(search, "_cancelButtonText");
  SAME([search valueForKey:@"searchField"], search.searchTextField, "a search bar's field");
  [search setValue:@"Enough" forKey:@"cancelButtonText"];
  search.showsCancelButton = YES;
  [search layoutIfNeeded];
  SAME([[search valueForKey:@"cancelButton"] currentTitle], @"Enough", "and its button");
  [[field valueForKey:@"textInputTraits"] setValue:UIColor.greenColor forKey:@"insertionPointColor"];
  [w.rootViewController.view addSubview:field];
  [field becomeFirstResponder];
  CGRect caret = [field caretRectForPosition:field.beginningOfDocument];
  COLOR(field, CGRectGetMidX(caret), CGRectGetMidY(caret), 0x00ff00ff, "the caret's own colour");
  [field removeFromSuperview];
  NSString *refused = nil;
  @try {
    (void)[[UISearchDisplayController alloc] initWithSearchBar:search contentsController:w.rootViewController];
  } @catch (NSException *e) { refused = e.name; }
  SAME(refused, NSGenericException, "UISearchDisplayController");
  UITextView *text = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, 200, 100)];
  UILabel *hint = [[UILabel alloc] init];
  hint.text = @"Say something";
  [text addSubview:hint];
  [text setValue:hint forKey:@"_placeholderLabel"];
  [text layoutIfNeeded];
  CHECK(!hint.hidden && hint.frame.origin.y == 8, "a text view's placeholder", "at %g", hint.frame.origin.y);
  text.text = @"Hello";
  [text layoutIfNeeded];
  CHECK(hint.hidden, "goes when there is text", "it is there");

  UIPageControl *d = [[UIPageControl alloc] initWithFrame:CGRectMake(0, 0, 100, 26)];
  d.numberOfPages = 1;
  [d setIndicatorImage:[filled(UIColor.redColor, 8) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal]
               forPage:0];
  COLOR(d, 50, 13, 0xff0000ff, "the image of a page");
}

// The tokens of a search field: with many of them there is still room to type, and they stay in the field.
@interface Clears : NSObject <UITextFieldDelegate>
@property(nonatomic) BOOL agrees;
@property(nonatomic) int asked, told;
@end
@implementation Clears
- (BOOL)textFieldShouldClear:(UITextField *)f {
  _asked++;
  return _agrees;
}
- (void)changed:(UITextField *)f { _told++; }
@end
static void find(UIView *v, NSString *title, UIView **found) {
  if ([v isKindOfClass:UIButton.class] && [((UIButton *)v).currentTitle isEqual:title]) *found = v;
  for (UIView *s in v.subviews) find(s, title, found);
}
static void tokens(UIWindow *w) {
  UISearchTextField *f = [[UISearchTextField alloc] initWithFrame:CGRectMake(16, 100, 361, 36)];
  f.clearButtonMode = UITextFieldViewModeAlways;
  [w.rootViewController.view addSubview:f];
  f.text = @"with the clear button";
  double free = [f editingRectForBounds:f.bounds].size.width;
  f.text = nil;
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < 4; i++) {
    [all addObject:[UISearchToken tokenWithIcon:nil text:[NSString stringWithFormat:@"%d Wide Token", i]]];
    if (i == 0) {
      f.tokens = all;
      [f layoutIfNeeded];
      UIView *chip = nil;
      find(f, @"0 Wide Token", &chip);
      CGRect r = [chip convertRect:chip.bounds toView:f], text = [f editingRectForBounds:f.bounds];
      NEAR(CGRectGetMaxX(r) + 4, text.origin.x, 0.01, "the text begins after the only token");
      NEAR(text.size.width, free - r.size.width - 4, 0.01, "and has the rest");
    }
  }
  for (NSNumber *side in @[ @(UISemanticContentAttributeForceLeftToRight), @(UISemanticContentAttributeForceRightToLeft) ]) {
    f.semanticContentAttribute = side.integerValue;
    f.tokens = all;
    [f setNeedsLayout];
    [f layoutIfNeeded];
    BOOL rtl = side.integerValue == UISemanticContentAttributeForceRightToLeft;
    CGRect text = [f editingRectForBounds:f.bounds];
    CHECK(text.size.width >= free / 4, "room for the text beside four tokens", "%g of %g", text.size.width, free);
    CHECK([f textRectForBounds:f.bounds].size.width >= free / 4, "also while it is not edited", "%g", [f textRectForBounds:f.bounds].size.width);
    UIView *last = nil, *first = nil;
    find(f, @"3 Wide Token", &last);
    find(f, @"0 Wide Token", &first);
    CGRect r = [last convertRect:last.bounds toView:f];
    NEAR(rtl ? r.origin.x - 4 : CGRectGetMaxX(r) + 4, rtl ? CGRectGetMaxX(text) : text.origin.x, 0.01, "the last token is beside the text");
    // What is outside of a view that clips is not seen.
    r = [first convertRect:first.bounds toView:f];
    for (UIView *v = first.superview; v != f; v = v.superview)
      if (v.clipsToBounds) r = CGRectIntersection(r, [v convertRect:v.bounds toView:f]);
    CHECK(CGRectIsEmpty(r) || CGRectContainsRect(CGRectInset(f.bounds, 4, 0), r), "the first one is not outside of the field", "%s",
          NSStringFromCGRect(r).UTF8String);
  }
  f.semanticContentAttribute = UISemanticContentAttributeUnspecified;

  Clears *d = [[Clears alloc] init];
  f.delegate = d;
  [f addTarget:d action:@selector(changed:) forControlEvents:UIControlEventEditingChanged];
  f.text = @"typed";
  [f layoutIfNeeded];
  UIButton *clear = [f valueForKey:@"_clearButton"];
  [clear sendActionsForControlEvents:UIControlEventTouchUpInside];
  CHECK(d.asked == 1 && d.told == 0 && f.tokens.count == 4 && [f.text isEqual:@"typed"], "a delegate that does not let it be cleared",
        "asked %d, told %d, %d tokens, %s", d.asked, d.told, (int)f.tokens.count, f.text.UTF8String);
  d.agrees = YES;
  [clear sendActionsForControlEvents:UIControlEventTouchUpInside];
  CHECK(d.asked == 2 && d.told == 1 && f.tokens.count == 0 && !f.text.length, "one that does", "asked %d, told %d, %d tokens, %s", d.asked,
        d.told, (int)f.tokens.count, f.text.UTF8String);
  [f removeFromSuperview];
}

void controls(UIWindow *w) {
  switches();
  sliders();
  segments();
  buttons();
  fields(w);
  labels();
  backgrounds();
  frames(w);
  contents();
  skins(w);
  tokens(w);
}
