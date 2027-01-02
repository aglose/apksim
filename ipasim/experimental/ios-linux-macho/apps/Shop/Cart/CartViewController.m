#import "CartViewController.h"
#import "BrowseViewController.h"
#import "CheckoutViewController.h"
#import "ShopStore.h"

@interface CartCell : UITableViewCell
@property (nonatomic, copy) NSString *line;
@end

@implementation CartCell {
  UIView *_swatch;
  UILabel *_name, *_detail, *_count;
  UIStepper *_stepper;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
  if (!(self = [super initWithStyle:style reuseIdentifier:identifier])) return nil;
  self.selectionStyle = UITableViewCellSelectionStyleNone;
  _swatch = [UIView new];
  _swatch.layer.cornerRadius = 6;
  _name = [UILabel new];
  _name.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  _name.numberOfLines = 0;
  _detail = [UILabel new];
  _detail.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
  _detail.textColor = UIColor.secondaryLabelColor;
  _count = [UILabel new];
  _count.font = [UIFont monospacedDigitSystemFontOfSize:17 weight:UIFontWeightRegular];
  _stepper = [UIStepper new];
  _stepper.maximumValue = 99;
  [_stepper addTarget:self action:@selector(stepped) forControlEvents:UIControlEventValueChanged];
  UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[ _name, _detail ]];
  texts.axis = UILayoutConstraintAxisVertical;
  texts.spacing = 2;
  UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ _swatch, texts, _count, _stepper ]];
  row.alignment = UIStackViewAlignmentCenter;
  row.spacing = 12;
  row.translatesAutoresizingMaskIntoConstraints = NO;
  [_count setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
  [_count setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
  [self.contentView addSubview:row];
  UILayoutGuide *margins = self.contentView.layoutMarginsGuide;
  [NSLayoutConstraint activateConstraints:@[
    [_swatch.widthAnchor constraintEqualToConstant:44], [_swatch.heightAnchor constraintEqualToConstant:44],
    [row.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor], [row.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
    [row.topAnchor constraintEqualToAnchor:margins.topAnchor], [row.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor],
  ]];
  return self;
}

- (void)setLine:(NSString *)line {
  _line = [line copy];
  Product *product = LineProduct(line);
  NSInteger quantity = ShopStore.shared.state.quantities[line].integerValue;
  _swatch.backgroundColor = ColorFromHex(product.colorHex);
  _name.text = product.name;
  _detail.text = [NSString stringWithFormat:@"%@ · %@", LineSize(line), [Catalog.shared priceText:product.price * quantity]];
  _count.text = @(quantity).stringValue;
  _stepper.value = quantity;
}

- (void)stepped { [ShopStore.shared dispatch:[ShopAction setQuantity:(NSInteger)_stepper.value ofLine:self.line]]; }

@end

@interface CartViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation CartViewController {
  UITableView *_table;
  UILabel *_empty, *_total;
  UIButton *_checkout;
  UIView *_footer;
  NSArray<NSString *> *_lines;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
  _table.dataSource = self;
  _table.delegate = self;
  [_table registerClass:CartCell.class forCellReuseIdentifier:@"line"];
  _empty = [UILabel new];
  _empty.text = L(@"cart.empty");
  _empty.textColor = UIColor.secondaryLabelColor;
  _empty.textAlignment = NSTextAlignmentCenter;
  _table.backgroundView = _empty;

  UILabel *caption = [UILabel new];
  caption.text = L(@"cart.total");
  caption.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  _total = [UILabel new];
  _total.font = caption.font;
  _total.textAlignment = NSTextAlignmentNatural;
  _total.accessibilityIdentifier = @"total";
  [_total setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
  UIStackView *sum = [[UIStackView alloc] initWithArrangedSubviews:@[ caption, _total ]];
  _checkout = [UIButton buttonWithType:UIButtonTypeSystem];
  [_checkout setTitle:L(@"cart.checkout") forState:UIControlStateNormal];
  [_checkout setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
  _checkout.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
  _checkout.backgroundColor = [UIColor colorWithRed:0.24 green:0.49 blue:0.35 alpha:1];
  _checkout.layer.cornerRadius = 10;
  [_checkout addTarget:self action:@selector(checkOut) forControlEvents:UIControlEventTouchUpInside];
  UIStackView *footer = [[UIStackView alloc] initWithArrangedSubviews:@[ sum, _checkout ]];
  footer.axis = UILayoutConstraintAxisVertical;
  footer.spacing = 12;
  footer.layoutMarginsRelativeArrangement = YES;
  footer.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(12, 20, 12, 20);
  _footer = footer;

  // With the footer hidden the stack view gives its room to the table.
  UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[ _table, footer ]];
  all.axis = UILayoutConstraintAxisVertical;
  all.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:all];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [all.topAnchor constraintEqualToAnchor:self.view.topAnchor], [all.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
    [all.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor], [all.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
    [_checkout.heightAnchor constraintEqualToConstant:48],
  ]];
  __weak typeof(self) weakSelf = self;
  [ShopStore.shared subscribe:self block:^(ShopState *state, ShopState *previous) { [weakSelf show:state]; }];
}

- (void)show:(ShopState *)state {
  NSArray *old = _lines;
  _lines = state.cartOrder;
  BOOL empty = _lines.count == 0;
  _empty.hidden = !empty;
  _footer.hidden = empty;
  _table.separatorStyle = empty ? UITableViewCellSeparatorStyleNone : UITableViewCellSeparatorStyleSingleLine;
  _total.text = [Catalog.shared priceText:state.total];
  NSUInteger removed = old.count == _lines.count + 1 ? [old indexOfObjectPassingTest:^BOOL(NSString *line, NSUInteger i, BOOL *stop) {
    return ![state.cartOrder containsObject:line];
  }] : NSNotFound;
  if (_table.window && removed != NSNotFound) {
    [_table deleteRowsAtIndexPaths:@[ [NSIndexPath indexPathForRow:removed inSection:0] ] withRowAnimation:UITableViewRowAnimationAutomatic];
  } else {
    [_table reloadData];
  }
}

- (void)checkOut {
  CheckoutViewController *checkout = [CheckoutViewController new];
  checkout.modalPresentationStyle = UIModalPresentationFullScreen;
  checkout.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
  [self presentViewController:checkout animated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _lines.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
  CartCell *cell = [tableView dequeueReusableCellWithIdentifier:@"line" forIndexPath:path];
  cell.line = _lines[path.row];
  return cell;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path {
  NSString *line = _lines[path.row];
  UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                       title:@"Remove"
                                                                     handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
                                                                       [ShopStore.shared dispatch:[ShopAction setQuantity:0 ofLine:line]];
                                                                       done(YES);
                                                                     }];
  return [UISwipeActionsConfiguration configurationWithActions:@[ remove ]];
}

@end
