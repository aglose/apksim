#import "ProductViewController.h"
#import "BrowseViewController.h"
#import "ShopStore.h"

@interface SizeListController : UITableViewController
@property (nonatomic, copy) NSArray<NSString *> *sizes;
@property (nonatomic, copy) NSString *selected;
@property (nonatomic, copy) void (^onSelect)(NSString *size);
@end

@implementation SizeListController

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Size";
  [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:@"size"];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.sizes.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"size" forIndexPath:path];
  UIListContentConfiguration *content = cell.defaultContentConfiguration;
  content.text = [@"Size " stringByAppendingString:self.sizes[path.row]];
  cell.contentConfiguration = content;
  cell.accessoryType = [self.sizes[path.row] isEqualToString:self.selected] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
  NSString *size = self.sizes[path.row];
  void (^done)(NSString *) = self.onSelect;
  [self dismissViewControllerAnimated:YES completion:^{ done(size); }];
}

@end

@interface ProductViewController () <UIPopoverPresentationControllerDelegate>
@end

@implementation ProductViewController {
  Product *_product;
  NSString *_size;
  NSInteger _quantity;
  UIButton *_sizeButton, *_addButton;
  UILabel *_quantityLabel;
}

- (instancetype)initWithProduct:(Product *)product {
  if ((self = [super init])) {
    _product = product;
    _size = product.sizes.firstObject;
    _quantity = 1;
    self.title = product.name;
  }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  self.view.layer.cornerRadius = 20;
  self.view.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
  self.view.clipsToBounds = YES;

  UIView *swatch = [UIView new];
  swatch.backgroundColor = ColorFromHex(_product.colorHex);
  UILabel *name = [self label:_product.name font:[UIFont preferredFontForTextStyle:UIFontTextStyleTitle2]];
  UILabel *price = [self label:[Catalog.shared priceText:_product.price] font:[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]];
  [price setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
  [price setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
  UILabel *blurb = [self label:_product.blurb font:[UIFont preferredFontForTextStyle:UIFontTextStyleBody]];
  blurb.textColor = UIColor.secondaryLabelColor;
  UIStackView *heading = [[UIStackView alloc] initWithArrangedSubviews:@[ name, price ]];
  heading.alignment = UIStackViewAlignmentFirstBaseline;
  heading.spacing = 12;

  _sizeButton = [UIButton buttonWithType:UIButtonTypeSystem];
  [_sizeButton addTarget:self action:@selector(chooseSize) forControlEvents:UIControlEventTouchUpInside];
  UIButton *guide = [UIButton buttonWithType:UIButtonTypeSystem];
  [guide setTitle:L(@"product.guide") forState:UIControlStateNormal];
  [guide addTarget:self action:@selector(showGuide:) forControlEvents:UIControlEventTouchUpInside];
  UIStackView *sizes = [[UIStackView alloc] initWithArrangedSubviews:@[ _sizeButton, guide ]];
  sizes.distribution = UIStackViewDistributionEqualSpacing;

  UIStepper *stepper = [UIStepper new];
  stepper.minimumValue = 1;
  stepper.maximumValue = 5;
  stepper.value = 1;
  [stepper addTarget:self action:@selector(stepped:) forControlEvents:UIControlEventValueChanged];
  _quantityLabel = [self label:@"" font:[UIFont preferredFontForTextStyle:UIFontTextStyleBody]];
  UIStackView *quantity = [[UIStackView alloc] initWithArrangedSubviews:@[ _quantityLabel, stepper ]];
  quantity.alignment = UIStackViewAlignmentCenter;

  __weak typeof(self) weakSelf = self;
  UIButtonConfiguration *filled = [UIButtonConfiguration filledButtonConfiguration];
  filled.title = L(@"product.add");
  filled.buttonSize = UIButtonConfigurationSizeLarge;
  filled.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
  _addButton = [UIButton buttonWithConfiguration:filled primaryAction:[UIAction actionWithHandler:^(UIAction *action) { [weakSelf add]; }]];

  UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ heading, blurb, sizes, quantity, _addButton ]];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.spacing = 16;
  [stack setCustomSpacing:28 afterView:quantity];
  swatch.translatesAutoresizingMaskIntoConstraints = stack.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:swatch];
  [self.view addSubview:stack];
  UILayoutGuide *margins = self.view.layoutMarginsGuide;
  [NSLayoutConstraint activateConstraints:@[
    [swatch.topAnchor constraintEqualToAnchor:self.view.topAnchor], [swatch.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
    [swatch.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
    [swatch.heightAnchor constraintEqualToAnchor:self.view.heightAnchor multiplier:0.3],
    [stack.topAnchor constraintEqualToAnchor:swatch.bottomAnchor constant:20],
    [stack.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor], [stack.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
  ]];
  [self update];
}

- (UILabel *)label:(NSString *)text font:(UIFont *)font {
  UILabel *label = [UILabel new];
  label.text = text;
  label.font = font;
  label.numberOfLines = 0;
  return label;
}

- (void)update {
  [_sizeButton setTitle:[NSString stringWithFormat:@"Size %@", _size] forState:UIControlStateNormal];
  _quantityLabel.text = [NSString localizedStringWithFormat:L(@"cart.items"), (long)_quantity];
}

- (void)stepped:(UIStepper *)stepper {
  _quantity = (NSInteger)stepper.value;
  [self update];
}

- (void)add {
  [ShopStore.shared dispatch:[ShopAction add:_quantity ofLine:LineKey(_product, _size)]];
  [self dismissViewControllerAnimated:YES completion:nil];
}

// A sheet at half height that can be pulled up.
- (void)chooseSize {
  SizeListController *list = [SizeListController new];
  list.sizes = _product.sizes;
  list.selected = _size;
  __weak typeof(self) weakSelf = self;
  list.onSelect = ^(NSString *size) {
    typeof(self) me = weakSelf;
    if (!me) return;
    me->_size = size;
    [me update];
  };
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:list];
  UISheetPresentationController *sheet = nav.sheetPresentationController;
  sheet.detents = @[ UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent ];
  sheet.prefersGrabberVisible = YES;
  sheet.preferredCornerRadius = 24;
  [self presentViewController:nav animated:YES completion:nil];
}

// A popover on the phone as well.
- (void)showGuide:(UIButton *)sender {
  UIViewController *guide = [UIViewController new];
  UILabel *text = [self label:@"S 12 cm · M 18 cm · L 26 cm" font:[UIFont systemFontOfSize:15]];
  text.textAlignment = NSTextAlignmentCenter;
  guide.view = text;
  guide.preferredContentSize = CGSizeMake(260, 60);
  guide.modalPresentationStyle = UIModalPresentationPopover;
  guide.popoverPresentationController.sourceView = sender;
  guide.popoverPresentationController.sourceRect = sender.bounds;
  guide.popoverPresentationController.permittedArrowDirections = UIPopoverArrowDirectionAny;
  guide.popoverPresentationController.delegate = self;
  [self presentViewController:guide animated:YES completion:nil];
}

- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller
                                                               traitCollection:(UITraitCollection *)traits {
  return UIModalPresentationNone;
}

@end
