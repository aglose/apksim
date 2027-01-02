#import "Check.h"
#import "Pages.h"

static UILabel *log_label;
void event(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
  va_end(args);
  log_label.text = log_label.text.length ? [NSString stringWithFormat:@"%@ | %@", log_label.text, line] : line;
}

@implementation CTPagesController {
  UIStackView *_names;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _names = [[UIStackView alloc] init];
  _names.axis = UILayoutConstraintAxisVertical;
  _names.distribution = UIStackViewDistributionFillEqually;
  UIStackView *line = nil;
  for (NSString *name in @[
         @"Unit", @"Editor", @"Composer", @"Links", @"Fruit", @"Wheels", @"Compact", @"Inline", @"Old", @"Dock",
         @"Menu", @"Rows", @"Newer", @"Preview", @"Find"
       ]) {
    if (!line || line.arrangedSubviews.count == 5) {
      line = [[UIStackView alloc] init];
      line.distribution = UIStackViewDistributionFillEqually;
      [_names addArrangedSubview:line];
    }
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.titleLabel.font = [UIFont systemFontOfSize:13];
    [b setTitle:name forState:UIControlStateNormal];
    [b addTarget:self action:@selector(open:) forControlEvents:UIControlEventTouchUpInside];
    [line addArrangedSubview:b];
  }
  log_label = [[UILabel alloc] init];
  log_label.font = [UIFont systemFontOfSize:9];
  log_label.numberOfLines = 3;
  log_label.accessibilityIdentifier = @"events";
  log_label.userInteractionEnabled = YES;
  [log_label addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(clear)]];
  _page = [[UIView alloc] init];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  for (UIView *v in @[ _names, log_label, _page ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:v];
    [v.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor].active = YES;
    [v.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor].active = YES;
  }
  [NSLayoutConstraint activateConstraints:@[
    [_names.topAnchor constraintEqualToAnchor:safe.topAnchor],
    [_names.heightAnchor constraintEqualToConstant:75],
    [log_label.topAnchor constraintEqualToAnchor:_names.bottomAnchor],
    [log_label.heightAnchor constraintEqualToConstant:36],
    [_page.topAnchor constraintEqualToAnchor:log_label.bottomAnchor],
    [_page.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
  ]];
}
- (BOOL)canBecomeFirstResponder { return _dock != nil; }
- (UIView *)inputAccessoryView { return _dock; }
- (void)clear { log_label.text = @""; }
- (void)open:(UIButton *)button {
  [self.view endEditing:YES];
  [self resignFirstResponder];
  self.dock = nil;
  for (UIView *v in _page.subviews) [v removeFromSuperview];
  [self clear];
  [self.view layoutIfNeeded];
  SEL show = NSSelectorFromString([@"show" stringByAppendingString:button.currentTitle]);
  ((void (*)(id, SEL))[self methodForSelector:show])(self, show);
}
- (void)showUnit {
  passed = failed = 0;
  UIView *place = [[UIView alloc] initWithFrame:_page.bounds];
  [_page addSubview:place];
  check_textkit();
  check_text_view(place);
  check_pickers(place);
  for (UIView *v in place.subviews) [v removeFromSuperview];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 20, 300, 30)];
  l.text = [NSString stringWithFormat:@"%d passed, %d failed", passed, failed];
  [place addSubview:l];
}
@end
