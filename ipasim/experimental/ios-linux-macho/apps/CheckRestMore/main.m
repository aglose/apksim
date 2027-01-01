// What was the rest of the gaps of text, pickers, popovers, pages of the web and layers. Checked in the process; the page has buttons for what the
// test drives: the picker of fonts, and a popover that the app draws.
#import "Check.h"

static int passed, failed;
void check(BOOL ok, const char *file, int line, NSString *what) {
  if (ok) passed++;
  else failed++, NSLog(@"FAIL %s:%d: %@", file, line, what);
}

// A popover's own look: green, with an arrow twice as long as the kit's.
@interface Bubble : UIPopoverBackgroundView
@end
@implementation Bubble {
  CGFloat _offset;
  UIPopoverArrowDirection _direction;
}
+ (CGFloat)arrowBase { return 30; }
+ (CGFloat)arrowHeight { return 26; }
+ (UIEdgeInsets)contentViewInsets { return UIEdgeInsetsMake(20, 10, 10, 10); }
- (instancetype)initWithFrame:(CGRect)f {
  if ((self = [super initWithFrame:f])) self.accessibilityIdentifier = @"bubble", self.backgroundColor = UIColor.clearColor;
  return self;
}
- (CGFloat)arrowOffset { return _offset; }
- (void)setArrowOffset:(CGFloat)o { _offset = o, [self setNeedsDisplay]; }
- (UIPopoverArrowDirection)arrowDirection { return _direction; }
- (void)setArrowDirection:(UIPopoverArrowDirection)d { _direction = d, [self setNeedsDisplay]; }
- (void)drawRect:(CGRect)r {
  CGRect b = self.bounds;
  [UIColor.greenColor setFill];
  UIRectFill(CGRectMake(0, _direction == UIPopoverArrowDirectionUp ? 26 : 0, b.size.width, b.size.height - 26));
  UIRectFill(CGRectMake(CGRectGetMidX(b) + _offset - 15, _direction == UIPopoverArrowDirectionUp ? 0 : b.size.height - 26, 30, 26));
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate, UIPopoverPresentationControllerDelegate, UIFontPickerViewControllerDelegate, UITextFormattingViewControllerDelegate, UITextViewDelegate>
@property(strong, nonatomic) UIWindow *window;
@property(strong, nonatomic) UILabel *said;
@property(strong, nonatomic) UIViewController *page;
@end
@implementation AppDelegate
- (void)say:(NSString *)s { self.said.text = s; }
- (void)fontPickerViewControllerDidCancel:(UIFontPickerViewController *)p { [self say:@"no font"]; }
- (void)fontPickerViewControllerDidPickFont:(UIFontPickerViewController *)p {
  UIFont *f = [UIFont fontWithDescriptor:p.selectedFontDescriptor size:20];
  [self say:[NSString stringWithFormat:@"picked %@ %@", f.fontName, p.selectedFontDescriptor.fontAttributes[UIFontDescriptorSizeAttribute] ?: @"without a size"]];
}
- (void)textFormattingViewController:(UITextFormattingViewController *)c didChangeValue:(UITextFormattingViewControllerChangeValue *)v {
  if ([v.changeType isEqual:UITextFormattingViewControllerFontChangeType]) [self say:[NSString stringWithFormat:@"font %@ %g", v.font.familyName, v.font.pointSize]];
}
- (BOOL)textFormattingViewController:(UITextFormattingViewController *)c shouldPresentFontPicker:(UIFontPickerViewController *)p { return p.configuration.filteredTraits == UIFontDescriptorTraitMonoSpace; }
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)c traitCollection:(UITraitCollection *)t { return UIModalPresentationNone; }
- (BOOL)textView:(UITextView *)t shouldInteractWithURL:(NSURL *)url inRange:(NSRange)range interaction:(UITextItemInteraction)i {
  [self say:url.absoluteString];
  return NO;
}
- (void)button:(NSString *)title at:(int)i does:(void (^)(UIView *b))does {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *a) { does(a.sender); }]];
  b.frame = CGRectMake(20 + 180 * (i % 2), 140 + 44 * (i / 2), 170, 40);
  [self.page.view addSubview:b];
}
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  UIViewController *page = self.page = [UIViewController new];
  page.view.backgroundColor = UIColor.whiteColor;
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = page;
  [self.window makeKeyAndVisible];
  self.said = [[UILabel alloc] initWithFrame:CGRectMake(20, 100, 340, 40)];
  self.said.adjustsFontSizeToFitWidth = YES;
  self.said.text = @"nothing yet";
  [page.view addSubview:self.said];
  __weak AppDelegate *me = self;
  [self button:@"Families" at:0 does:^(UIView *b) {
    UIFontPickerViewController *p = [[UIFontPickerViewController alloc] init];
    p.delegate = me;
    [page presentViewController:p animated:NO completion:nil];
  }];
  [self button:@"Russian faces" at:1 does:^(UIView *b) {
    UIFontPickerViewControllerConfiguration *c = [[UIFontPickerViewControllerConfiguration alloc] init];
    c.includeFaces = YES;
    c.filteredTraits = UIFontDescriptorTraitBold;
    c.filteredLanguagesPredicate = [UIFontPickerViewControllerConfiguration filterPredicateForFilteredLanguages:@[ @"ru" ]];
    UIFontPickerViewController *p = [[UIFontPickerViewController alloc] initWithConfiguration:c];
    p.delegate = me;
    [page presentViewController:p animated:NO completion:nil];
  }];
  [self button:@"Formatting" at:2 does:^(UIView *b) {
    UITextFormattingViewControllerComponent *one = [[UITextFormattingViewControllerComponent alloc] initWithComponentKey:UITextFormattingViewControllerFontPickerComponentKey preferredSize:UITextFormattingViewControllerComponentSizeAutomatic];
    UITextFormattingViewControllerConfiguration *c = [[UITextFormattingViewControllerConfiguration alloc] initWithGroups:@[ [[UITextFormattingViewControllerComponentGroup alloc] initWithComponents:@[ one ]] ]];
    c.fontPickerConfiguration = [[UIFontPickerViewControllerConfiguration alloc] init];
    c.fontPickerConfiguration.filteredTraits = UIFontDescriptorTraitMonoSpace;
    UITextFormattingViewController *f = [[UITextFormattingViewController alloc] initWithConfiguration:c];
    f.formattingDescriptor = [[UITextFormattingViewControllerFormattingDescriptor alloc] initWithAttributes:@{NSFontAttributeName : [UIFont fontWithName:@"Helvetica" size:31]}];
    f.delegate = me;
    [page presentViewController:f animated:NO completion:nil];
  }];
  [self button:@"Popover" at:3 does:^(UIView *b) {
    UIViewController *c = [UIViewController new];
    c.view.backgroundColor = UIColor.redColor;
    c.view.accessibilityIdentifier = @"inside";
    c.preferredContentSize = CGSizeMake(200, 100);
    c.modalPresentationStyle = UIModalPresentationPopover;
    c.popoverPresentationController.delegate = me;
    c.popoverPresentationController.sourceView = b;
    c.popoverPresentationController.popoverBackgroundViewClass = Bubble.class;
    [page presentViewController:c animated:NO completion:nil];
  }];
  [self button:@"Pencil" at:4 does:^(UIView *b) { [page presentViewController:pencilPage() animated:NO completion:nil]; }];
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(20, 280, 340, 160)];
  v.font = [UIFont systemFontOfSize:17];
  v.editable = NO;
  v.dataDetectorTypes = UIDataDetectorTypeAll;
  v.delegate = self;
  v.text = @"On 2031-02-03 at 5pm\ntake flight LH 400 to\n7 High Street, Oxford OX1 4AA\nwith 1Z999AA10123456784";
  [page.view addSubview:v];
  [NSTimer scheduledTimerWithTimeInterval:.1 repeats:NO block:^(NSTimer *t) {  // no block of the main queue: checks run the loop
    symbols(page.view);
    detectors();
    documents();
    pencil();
    columns();
    pdfs();
    layers(page.view);
    metal(page.view);
    @try {
      (void)[UIPopoverBackgroundView arrowHeight];
      CHECK(NO);
    } @catch (NSException *e) { CHECK([e.reason containsString:@"arrowHeight"]); }
    NSLog(@"CheckRestMore: %d passed, %d failed", passed, failed);
  }];
  return YES;
}
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
