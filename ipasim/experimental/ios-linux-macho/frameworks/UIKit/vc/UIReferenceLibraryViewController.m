// No dictionary is on the device: the screen says so.
#import <UIKit/UIKit.h>
#import <UIKit/UIReferenceLibraryViewController.h>
#import "UIKit/controls/Controls_Private.h"

@implementation UIReferenceLibraryViewController {
  NSString *_term;
}
+ (BOOL)dictionaryHasDefinitionForTerm:(NSString *)term { return NO; }
- (instancetype)initWithTerm:(NSString *)term {
  if ((self = [super initWithNibName:nil bundle:nil])) _term = [term copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  UILabel *none = [[UILabel alloc] init];
  none.text = @"No definition found.";
  none.textColor = UIColor.secondaryLabelColor;
  none.accessibilityHint = _term;
  UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
  [done setTitle:apx_kit_string(@"Done") forState:UIControlStateNormal];
  [done addTarget:self action:@selector(_apxDone) forControlEvents:UIControlEventTouchUpInside];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  for (UIView *v in @[ none, done ]) {
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:v];
  }
  [NSLayoutConstraint activateConstraints:@[
    [none.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
    [none.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
    [done.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
    [done.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
  ]];
}
- (void)_apxDone { [self dismissViewControllerAnimated:YES completion:nil]; }
@end
