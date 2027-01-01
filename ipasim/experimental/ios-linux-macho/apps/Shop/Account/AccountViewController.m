#import "AccountViewController.h"
#import "AddressForm.h"
#import "ShopStore.h"

@interface AccountViewController () <UIAdaptivePresentationControllerDelegate>
@end

@implementation AccountViewController {
  __weak AddressForm *_form;
  NSString *_lastTransition;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
  [super viewDidLoad];
  __weak typeof(self) weakSelf = self;
  [ShopStore.shared subscribe:self block:^(ShopState *state, ShopState *previous) { [weakSelf.tableView reloadData]; }];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  [self.tableView reloadData];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
  [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
  NSString *kind = size.width > size.height ? @"to landscape" : @"to portrait";
  [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
    self->_lastTransition = kind;
    [self.tableView reloadData];
  }];
}

- (NSArray<NSArray<NSString *> *> *)rows {
  ShopState *state = ShopStore.shared.state;
  NSString * (^name)(UIUserInterfaceSizeClass) = ^(UIUserInterfaceSizeClass c) {
    return c == UIUserInterfaceSizeClassCompact ? @"compact" : c == UIUserInterfaceSizeClassRegular ? @"regular" : @"unspecified";
  };
  UITraitCollection *traits = self.traitCollection;
  return @[
    @[ @"Address", state.address[@"city"] ?: @"Not set" ], @[ @"Favourites", @(state.favourites.count).stringValue ],
    @[ @"Size classes", [NSString stringWithFormat:@"%@ × %@", name(traits.horizontalSizeClass), name(traits.verticalSizeClass)] ],
    @[ @"Rotated", _lastTransition ?: @"never" ],
    @[ @"Direction", traits.layoutDirection == UITraitEnvironmentLayoutDirectionRightToLeft ? @"right to left" : @"left to right" ],
  ];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.rows.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row"]
                              ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"row"];
  NSArray<NSString *> *row = self.rows[path.row];
  cell.textLabel.text = row[0];
  cell.detailTextLabel.text = row[1];
  cell.accessoryType = path.row == 0 ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
  cell.selectionStyle = path.row == 0 ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
  [tableView deselectRowAtIndexPath:path animated:YES];
  if (path.row == 0) [self editAddress];
}

#pragma mark - The address sheet

- (void)editAddress {
  AddressForm *form = [AddressForm new];
  _form = form;
  form.title = @"Address";
  form.view.backgroundColor = UIColor.systemBackgroundColor;
  form.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:L(@"cancel") style:UIBarButtonItemStylePlain target:self action:@selector(cancelAddress)];
  form.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:L(@"save") style:UIBarButtonItemStyleDone target:self action:@selector(saveAddress)];
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:form];
  nav.modalPresentationStyle = UIModalPresentationPageSheet;
  __weak AddressForm *weakForm = form;
  __weak UINavigationController *weakNav = nav;
  form.onChange = ^(BOOL valid) {
    weakForm.navigationItem.rightBarButtonItem.enabled = valid;
    weakNav.modalInPresentation = weakForm.changed;  // no swipe may lose what was typed
  };
  nav.presentationController.delegate = self;
  [self presentViewController:nav animated:YES completion:nil];
}

- (void)saveAddress {
  [ShopStore.shared dispatch:[ShopAction setAddress:_form.values]];
  [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)cancelAddress { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)presentationControllerDidAttemptToDismiss:(UIPresentationController *)controller {
  UIAlertController *ask = [UIAlertController alertControllerWithTitle:@"Discard changes?" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  [ask addAction:[UIAlertAction actionWithTitle:@"Discard" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) { [self cancelAddress]; }]];
  [ask addAction:[UIAlertAction actionWithTitle:@"Keep editing" style:UIAlertActionStyleCancel handler:nil]];
  [controller.presentedViewController presentViewController:ask animated:YES completion:nil];
}

@end
