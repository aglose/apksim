// Controls for check.py to work with a finger; what they tell their targets shows at the top.
#import "check.h"

// A table with a row that check.py swipes open, and leaves open when it goes back.
@interface Opened : UITableView
@end
@implementation Opened
- (void)dealloc {
  printf("opened table gone\n");
  fflush(stdout);
}
@end
@interface Opener : UIViewController <UITableViewDataSource>
@end
@implementation Opener
- (void)loadView {
  Opened *t = [[Opened alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
  t.dataSource = self;
  self.view = t;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 3; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = [NSString stringWithFormat:@"Open %ld", (long)p.row];
  return c;
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)style
    forRowAtIndexPath:(NSIndexPath *)p {
}
@end

@interface Panel : UIViewController <UITextFieldDelegate, UIGestureRecognizerDelegate>
@end
@implementation Panel {
  UILabel *_status, *_life;
  UIStackView *_stack;
}
- (void)say:(NSString *)what { _status.text = what; }
- (void)add:(UIControl *)c named:(NSString *)name event:(UIControlEvents)event value:(NSString * (^)(void))value {
  c.accessibilityLabel = name;
  __weak Panel *me = self;
  [c addAction:[UIAction actionWithHandler:^(UIAction *a) {
       [me say:[NSString stringWithFormat:@"%@ %@", name, value()]];
     }] forControlEvents:event];
  [_stack addArrangedSubview:c];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Controls";
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _status = [[UILabel alloc] init];
  _status.text = @"nothing yet";
  __weak Panel *weak = self;
  UIAction *open = [UIAction actionWithTitle:@"Rows to open" image:nil identifier:nil handler:^(UIAction *a) {
    [weak.navigationController pushViewController:[[Opener alloc] init] animated:YES];
  }];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:open];
  _stack = [[UIStackView alloc] initWithArrangedSubviews:@[ _status ]];
  _stack.axis = UILayoutConstraintAxisVertical;
  _stack.alignment = UIStackViewAlignmentLeading;
  _stack.spacing = 16;
  _stack.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:_stack];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [_stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
    [_stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:24],
    [_stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-24],
  ]];

  UISwitch *power = [[UISwitch alloc] init];
  [self add:power named:@"power" event:UIControlEventValueChanged value:^{ return power.on ? @"on" : @"off"; }];
  UISlider *level = [[UISlider alloc] init];
  level.maximumValue = 10;
  [level.widthAnchor constraintEqualToConstant:200].active = YES;
  [self add:level named:@"level" event:UIControlEventValueChanged value:^{
    return [NSString stringWithFormat:@"%.0f", level.value];
  }];
  UIStepper *count = [[UIStepper alloc] init];
  [self add:count named:@"count" event:UIControlEventValueChanged value:^{
    return [NSString stringWithFormat:@"%.0f", count.value];
  }];
  UISegmentedControl *size = [[UISegmentedControl alloc] initWithItems:@[ @"Small", @"Medium", @"Large" ]];
  [self add:size named:@"size" event:UIControlEventValueChanged value:^{
    return [size titleForSegmentAtIndex:size.selectedSegmentIndex];
  }];
  UIPageControl *page = [[UIPageControl alloc] init];
  page.numberOfPages = 3;
  page.pageIndicatorTintColor = UIColor.lightGrayColor;
  page.currentPageIndicatorTintColor = UIColor.blackColor;
  [self add:page named:@"page" event:UIControlEventValueChanged value:^{ return @(page.currentPage).description; }];

  UIButton *press = [UIButton buttonWithType:UIButtonTypeSystem];
  [press setTitle:@"Press" forState:UIControlStateNormal];
  __block int presses = 0;
  [self add:press named:@"Press" event:UIControlEventTouchUpInside value:^{ return @(++presses).description; }];
  UIButton *menu = [UIButton buttonWithType:UIButtonTypeSystem];
  [menu setTitle:@"Menu" forState:UIControlStateNormal];
  menu.showsMenuAsPrimaryAction = YES;
  __weak Panel *me = self;
  UIAction *first = [UIAction actionWithTitle:@"First"
                                        image:nil
                                   identifier:nil
                                      handler:^(UIAction *a) {
                                        [me say:@"first"];
                                      }];
  UIAction *second = [UIAction actionWithTitle:@"Second" image:nil identifier:nil
                                       handler:^(UIAction *a) { [me say:@"second"]; }];
  menu.menu = [UIMenu menuWithTitle:@"" children:@[ first, second ]];
  [_stack addArrangedSubview:menu];
  UIButton *alert = [UIButton buttonWithType:UIButtonTypeSystem];
  [alert setTitle:@"Many" forState:UIControlStateNormal];
  [alert addTarget:self action:@selector(many) forControlEvents:UIControlEventTouchUpInside];
  [_stack addArrangedSubview:alert];

  UIButton *seven = [UIButton buttonWithType:UIButtonTypeSystem];
  [seven setTitle:@"Tabs" forState:UIControlStateNormal];
  [seven addTarget:self action:@selector(seven) forControlEvents:UIControlEventTouchUpInside];
  [_stack addArrangedSubview:seven];

  UITextField *name = [[UITextField alloc] init];
  name.borderStyle = UITextBorderStyleRoundedRect;
  name.placeholder = @"Name";
  name.delegate = self;
  name.returnKeyType = UIReturnKeyDone;
  [name.widthAnchor constraintEqualToConstant:200].active = YES;
  [_stack addArrangedSubview:name];
}
- (void)seven {
  UITabBarController *t = tabs();
  t.modalPresentationStyle = UIModalPresentationFullScreen;
  __weak UIViewController *weak = t;
  UIAction *done = [UIAction actionWithTitle:@"Leave" image:nil identifier:nil handler:^(UIAction *a) {
    [weak dismissViewControllerAnimated:YES completion:nil];
  }];
  t.moreNavigationController.topViewController.navigationItem.leftBarButtonItem =
      [[UIBarButtonItem alloc] initWithPrimaryAction:done];
  [self presentViewController:t animated:YES completion:nil];
}
- (void)many {
  UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Many" message:nil
                                                      preferredStyle:UIAlertControllerStyleActionSheet];
  for (int i = 1; i <= 20; i++)
    [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Choice %d", i]
                                          style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *x) {
                                          [self say:[@"chose " stringByAppendingString:x.title]];
                                        }]];
  [a addAction:[UIAlertAction actionWithTitle:@"Never mind" style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:a animated:YES completion:nil];
}
// At most five letters, all of them shown as capitals.
- (BOOL)textField:(UITextField *)f shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string {
  NSString *text = [f.text stringByReplacingCharactersInRange:range withString:string.uppercaseString];
  if (text.length <= 5) f.text = text;
  return NO;
}
- (BOOL)textFieldShouldReturn:(UITextField *)f {
  [self say:[@"name " stringByAppendingString:f.text]];
  [f resignFirstResponder];
  return YES;
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  printf("panel gone\n");
  fflush(stdout);
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  printf("panel here\n");
  fflush(stdout);
}
@end

UIViewController *panel(void) { return [[Panel alloc] init]; }
