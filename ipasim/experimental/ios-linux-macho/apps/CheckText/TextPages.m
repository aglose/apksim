#import "Pages.h"
#import <objc/runtime.h>

@interface CTEditor : NSObject <UITextViewDelegate>
@property (nonatomic) BOOL sends;  // return is not text
@end
@implementation CTEditor
- (BOOL)textViewShouldBeginEditing:(UITextView *)v { return event(@"should-begin"), YES; }
- (void)textViewDidBeginEditing:(UITextView *)v { event(@"began"); }
- (void)textViewDidEndEditing:(UITextView *)v { event(@"ended"); }
- (BOOL)textView:(UITextView *)v shouldChangeTextInRange:(NSRange)r replacementText:(NSString *)t {
  if (_sends && [t isEqualToString:@"\n"]) {
    event(@"send %@", v.text);
    v.text = @"";
    return NO;
  }
  event(@"{%lu,%lu}%@", (unsigned long)r.location, (unsigned long)r.length, [t isEqualToString:@"\n"] ? @"return" : t);
  return ![t isEqualToString:@"#"];
}
- (void)textViewDidChange:(UITextView *)v { event(@"changed"); }
- (void)textViewDidChangeSelection:(UITextView *)v {
  event(@"at %lu,%lu", (unsigned long)v.selectedRange.location, (unsigned long)v.selectedRange.length);
}
- (BOOL)textView:(UITextView *)v
    shouldInteractWithURL:(NSURL *)url
                  inRange:(NSRange)r
              interaction:(UITextItemInteraction)i {
  event(@"link %@ %@", url.absoluteString, [v.text substringWithRange:r]);
  return NO;
}
@end

static void keep(UIView *view, id object) { objc_setAssociatedObject(view, "kept", object, OBJC_ASSOCIATION_RETAIN); }

@implementation CTPagesController (Text)
- (void)showEditor {
  CTEditor *d = [[CTEditor alloc] init];
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(10, 10, self.page.bounds.size.width - 20, 200)];
  v.font = [UIFont systemFontOfSize:17];
  v.accessibilityIdentifier = @"editor";
  v.layer.borderWidth = 1;
  UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
  bar.items = @[ [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                               target:v
                                                               action:@selector(resignFirstResponder)] ];
  v.inputAccessoryView = bar;
  v.delegate = d;
  keep(v, d);
  [self.page addSubview:v];
}
- (void)showComposer {
  CTEditor *d = [[CTEditor alloc] init];
  d.sends = YES;
  UITextView *v = [[UITextView alloc] init];
  v.font = [UIFont systemFontOfSize:17];
  v.scrollEnabled = NO;
  v.backgroundColor = UIColor.secondarySystemBackgroundColor;
  v.layer.cornerRadius = 16;
  v.accessibilityIdentifier = @"composer";
  v.delegate = d;
  keep(v, d);
  v.translatesAutoresizingMaskIntoConstraints = NO;
  [self.page addSubview:v];
  [NSLayoutConstraint activateConstraints:@[
    [v.leadingAnchor constraintEqualToAnchor:self.page.leadingAnchor constant:20],
    [v.widthAnchor constraintEqualToConstant:200],
    [v.bottomAnchor constraintEqualToAnchor:self.page.keyboardLayoutGuide.topAnchor constant:-8],
  ]];
}
// A chat's composer: the accessory of the controller itself, as high as the text in it.
- (void)showDock {
  UIView *dock = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 50)];
  dock.autoresizingMask = UIViewAutoresizingFlexibleHeight;
  dock.backgroundColor = UIColor.secondarySystemBackgroundColor;
  dock.accessibilityIdentifier = @"dock";
  UITextView *v = [[UITextView alloc] init];
  v.font = [UIFont systemFontOfSize:17];
  v.scrollEnabled = NO;
  v.accessibilityIdentifier = @"docked";
  v.translatesAutoresizingMaskIntoConstraints = NO;
  CTEditor *d = [[CTEditor alloc] init];
  v.delegate = d;
  keep(v, d);
  [dock addSubview:v];
  UILayoutGuide *safe = dock.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [v.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
    [v.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
    [v.topAnchor constraintEqualToAnchor:dock.topAnchor constant:8],
    [v.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],
  ]];
  self.dock = dock;
  [self becomeFirstResponder];
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.frame = CGRectMake(20, 20, 200, 40);
  [b setTitle:@"Present" forState:UIControlStateNormal];
  __weak CTPagesController *weak = self;
  [b addAction:[UIAction actionWithHandler:^(UIAction *a) {
       UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Above" message:nil
                                                               preferredStyle:UIAlertControllerStyleActionSheet];
       [alert addAction:[UIAlertAction actionWithTitle:@"Fine" style:UIAlertActionStyleCancel handler:nil]];
       [weak presentViewController:alert animated:YES completion:nil];
     }]
      forControlEvents:UIControlEventTouchUpInside];
  [self.page addSubview:b];
}
- (void)showLinks {
  CTEditor *d = [[CTEditor alloc] init];
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectInset(self.page.bounds, 16, 16)];
  UIFont *font = [UIFont systemFontOfSize:17];
  NSMutableParagraphStyle *centre = [[NSMutableParagraphStyle alloc] init];
  centre.alignment = NSTextAlignmentCenter;
  centre.paragraphSpacing = 12;
  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"A Title\n"
      attributes:@{NSFontAttributeName : [UIFont boldSystemFontOfSize:28], NSParagraphStyleAttributeName : centre}];
  NSDictionary *plain = @{NSFontAttributeName : font, NSForegroundColorAttributeName : UIColor.labelColor};
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"Read the " attributes:plain]];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"terms of use" attributes:@{
    NSFontAttributeName : font, NSLinkAttributeName : [NSURL URLWithString:@"https://example.com/terms"]}]];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@" and " attributes:plain]];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"highlighted" attributes:@{
    NSFontAttributeName : font, NSBackgroundColorAttributeName : UIColor.systemYellowColor}]];
  NSTextAttachment *image = [[NSTextAttachment alloc] init];
  image.image = [UIImage systemImageNamed:@"star.fill"];
  image.bounds = CGRectMake(0, -4, 24, 24);
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@" words with a star " attributes:plain]];
  [s appendAttributedString:[NSAttributedString attributedStringWithAttachment:image]];
  NSMutableString *more = [NSMutableString string];
  for (int i = 1; i <= 60; i++) [more appendFormat:@"\nLine %d of a long text%@", i, i == 60 ? @"\n" : @""];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:more attributes:plain]];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"the end" attributes:@{
    NSFontAttributeName : font, NSLinkAttributeName : @"https://example.com/end"}]];
  v.attributedText = s;
  v.editable = NO;
  v.accessibilityIdentifier = @"page";
  v.delegate = d;
  keep(v, d);
  [self.page addSubview:v];
}

- (void)showFind {
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(10, 0, self.page.bounds.size.width - 20, self.page.bounds.size.height - 10)];
  v.font = [UIFont systemFontOfSize:17];
  NSMutableString *s = [NSMutableString stringWithString:@"A tree, a street and a Tree."];
  for (int i = 0; i < 60; i++) [s appendFormat:@"\nline %d", i];
  [s appendString:@"\nthe last tree"];
  v.text = s;
  v.accessibilityIdentifier = @"wood";
  v.selectedRange = NSMakeRange(4, 0);
  v.findInteractionEnabled = YES;
  CTEditor *d = [[CTEditor alloc] init];
  v.delegate = d;
  keep(v, d);
  [self.page addSubview:v];
  [v becomeFirstResponder];
}
@end
