// The menu in front of the document picker: the app's own options, the one place there is, and Cancel.
#import "../controls/Controls_Private.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface ApxDocumentOption : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, copy) void (^handler)(void);
@end
@implementation ApxDocumentOption
@end

@implementation UIDocumentMenuViewController {
  NSArray<NSString *> *_types;
  NSURL *_url;
  UIDocumentPickerMode _mode;
  NSMutableArray<ApxDocumentOption *> *_first, *_last;
  UIStackView *_stack;
  void (^_said)(void);  // what happens once the menu is gone
}
- (instancetype)_apxInitWithTypes:(NSArray<NSString *> *)types url:(NSURL *)url mode:(UIDocumentPickerMode)mode __attribute__((objc_method_family(init))) {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _types = [types copy], _url = url, _mode = mode;
    _first = [NSMutableArray array], _last = [NSMutableArray array];
    self.modalPresentationStyle = UIModalPresentationPageSheet;
    self.sheetPresentationController.detents = @[ UISheetPresentationControllerDetent.mediumDetent ];
  }
  return self;
}
- (instancetype)initWithDocumentTypes:(NSArray<NSString *> *)types inMode:(UIDocumentPickerMode)mode {
  if (mode != UIDocumentPickerModeImport && mode != UIDocumentPickerModeOpen)
    [NSException raise:NSInvalidArgumentException format:@"UIDocumentMenuViewController: this mode needs a URL, not document types"];
  return [self _apxInitWithTypes:types url:nil mode:mode];
}
- (instancetype)initWithURL:(NSURL *)url inMode:(UIDocumentPickerMode)mode {
  if (mode != UIDocumentPickerModeExportToService && mode != UIDocumentPickerModeMoveToService)
    [NSException raise:NSInvalidArgumentException format:@"UIDocumentMenuViewController: this mode needs document types, not a URL"];
  return [self _apxInitWithTypes:nil url:url mode:mode];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _types = @[ UTTypeItem.identifier ], _mode = UIDocumentPickerModeImport, _first = [NSMutableArray array], _last = [NSMutableArray array];
  return self;
}
- (void)addOptionWithTitle:(NSString *)title image:(UIImage *)image order:(UIDocumentMenuOrder)order handler:(void (^)(void))handler {
  ApxDocumentOption *o = [ApxDocumentOption new];
  o.title = title, o.image = image, o.handler = handler;
  if (order == UIDocumentMenuOrderFirst) [_first insertObject:o atIndex:0];  // UNDOCUMENTED: the last one added is the first
  else [_last addObject:o];
  if (_stack) [self _apxFill];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _stack = [[UIStackView alloc] init];
  _stack.axis = UILayoutConstraintAxisVertical;
  _stack.spacing = 12;
  _stack.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:_stack];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[ [_stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:24], [_stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
                                             [_stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20] ]];
  [self _apxFill];
}
- (void)_apxFill {
  for (UIView *v in _stack.arrangedSubviews) [v removeFromSuperview];
  __weak UIDocumentMenuViewController *weak = self;
  void (^add)(NSString *, UIImage *, void (^)(void)) = ^(NSString *title, UIImage *image, void (^then)(void)) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithTitle:title ?: @"" image:image identifier:nil handler:^(UIAction *a) { [weak _apxEnd:then]; }]];
    [self->_stack addArrangedSubview:b];
  };
  for (ApxDocumentOption *o in _first) add(o.title, o.image, o.handler);
  add(apx_kit_string(@"Files"), nil, ^{ [weak _apxPick]; });
  for (ApxDocumentOption *o in _last) add(o.title, o.image, o.handler);
  add(apx_kit_string(@"Cancel"), nil, ^{ [weak _apxCancel]; });
}
- (void)_apxPick {
  UIDocumentPickerViewController *p = _url ? [[UIDocumentPickerViewController alloc] initWithURL:_url inMode:_mode] : [[UIDocumentPickerViewController alloc] initWithDocumentTypes:_types inMode:_mode];
  [_delegate documentMenu:self didPickDocumentPicker:p];
}
- (void)_apxCancel {
  if ([_delegate respondsToSelector:@selector(documentMenuWasCancelled:)]) [_delegate documentMenuWasCancelled:self];
}
// The menu is gone before the delegate or an option is told, so that they can present something.
- (void)_apxEnd:(void (^)(void))then {
  if (_said) return;
  _said = then ?: ^{};
  if (self.presentingViewController && !self.beingDismissed) [self dismissViewControllerAnimated:YES completion:_said];
  else _said();
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  _said = nil;  // an app may show the same one again
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (_said || !self.beingDismissed) return;  // else swiped down
  _said = ^{};
  [self _apxCancel];
}
@end
