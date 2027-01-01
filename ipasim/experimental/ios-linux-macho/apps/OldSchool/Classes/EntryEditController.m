#import "EntryEditController.h"
#import "FuelEntry.h"

enum { kFieldVehicle = 0, kFieldDistance, kFieldLitres, kFieldPrice, kFieldNote, kFieldCount };

static NSString *const kLabels[kFieldCount] = {@"Vehicle", @"Distance", @"Litres", @"Price", @"Note"};
static NSString *const kPlaceholders[kFieldCount] = {@"Name", @"km", @"0.00", @"per litre", @"Optional"};

@interface EntryEditController ()
- (UITextField *)fieldWithTag:(NSInteger)tag;
@end

@implementation EntryEditController

@synthesize delegate;

- (id)initWithVehicle:(NSString *)vehicle {
  if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
    self.title = LS(@"Fill-up");
    entry_ = [[FuelEntry alloc] init];
    entry_.vehicle = vehicle;
  }
  return self;
}

- (void)dealloc {
  for (UITextField *field in fields_) field.delegate = nil;
  [entry_ release];
  [fields_ release];
  [fullSwitch_ release];
  [super dealloc];
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.leftBarButtonItem =
      [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel:)] autorelease];
  self.navigationItem.rightBarButtonItem =
      [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save:)] autorelease];

  NSMutableArray *fields = [NSMutableArray arrayWithCapacity:kFieldCount];
  for (NSInteger tag = 0; tag < kFieldCount; tag++) [fields addObject:[self fieldWithTag:tag]];
  fields_ = [fields copy];
  fullSwitch_ = [[UISwitch alloc] initWithFrame:CGRectZero];
  fullSwitch_.on = entry_.fullTank;
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [[fields_ objectAtIndex:entry_.vehicle ? kFieldDistance : kFieldVehicle] becomeFirstResponder];
}

- (UITextField *)fieldWithTag:(NSInteger)tag {
  UITextField *field = [[[UITextField alloc] initWithFrame:CGRectZero] autorelease];
  field.tag = tag;
  field.delegate = self;
  field.placeholder = kPlaceholders[tag];
  field.clearButtonMode = UITextFieldViewModeWhileEditing;
  field.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
  field.returnKeyType = tag == kFieldCount - 1 ? UIReturnKeyDone : UIReturnKeyNext;
  field.accessibilityIdentifier = [kLabels[tag] lowercaseString];
  if (tag == kFieldVehicle) {
    field.text = entry_.vehicle;
    field.autocapitalizationType = UITextAutocapitalizationTypeWords;
  } else if (tag != kFieldNote) {
    field.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
  }
  return field;
}

#pragma mark -
#pragma mark Saving

- (void)cancel:(id)sender { [delegate entryEditController:self didFinishWithEntry:nil]; }

- (void)complain:(NSString *)message field:(NSInteger)tag {
  invalidField_ = [fields_ objectAtIndex:tag];
  UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Incomplete Entry"
                                                  message:message
                                                 delegate:self
                                        cancelButtonTitle:@"OK"
                                        otherButtonTitles:nil];
  [alert show];
  [alert release];
}

- (void)alertView:(UIAlertView *)alertView didDismissWithButtonIndex:(NSInteger)buttonIndex { [invalidField_ becomeFirstResponder]; }

- (BOOL)number:(double *)value inField:(NSInteger)tag {
  NSString *text = [[[fields_ objectAtIndex:tag] text] stringByReplacingOccurrencesOfString:@"," withString:@"."];
  NSScanner *scanner = [NSScanner scannerWithString:text ? text : @""];
  return [scanner scanDouble:value] && [scanner isAtEnd];
}

- (void)save:(id)sender {
  [self.view endEditing:YES];
  NSCharacterSet *blank = [NSCharacterSet whitespaceAndNewlineCharacterSet];
  NSString *vehicle = [[[fields_ objectAtIndex:kFieldVehicle] text] stringByTrimmingCharactersInSet:blank];
  double distance = 0, litres = 0, price = 0;
  if ([vehicle length] == 0) return [self complain:@"Which vehicle was it?" field:kFieldVehicle];
  if (![self number:&distance inField:kFieldDistance] || distance <= 0)
    return [self complain:@"The distance must be a number above zero." field:kFieldDistance];
  if (![self number:&litres inField:kFieldLitres] || litres <= 0)
    return [self complain:@"The litres must be a number above zero." field:kFieldLitres];
  if (![self number:&price inField:kFieldPrice]) price = 0;
  entry_.vehicle = vehicle;
  entry_.distance = distance;
  entry_.litres = litres;
  entry_.price = [NSDecimalNumber decimalNumberWithString:[NSString stringWithFormat:@"%.3f", price]];
  NSString *note = [[fields_ objectAtIndex:kFieldNote] text];
  entry_.note = [note length] ? note : nil;
  entry_.fullTank = fullSwitch_.on;
  [delegate entryEditController:self didFinishWithEntry:entry_];
}

#pragma mark -
#pragma mark Text fields

- (BOOL)textField:(UITextField *)textField shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string {
  if (textField.tag == kFieldVehicle || textField.tag == kFieldNote) return YES;
  NSCharacterSet *others = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789.,"] invertedSet];
  return [string rangeOfCharacterFromSet:others].location == NSNotFound;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
  if (textField.tag + 1 < kFieldCount) {
    [[fields_ objectAtIndex:textField.tag + 1] becomeFirstResponder];
  } else {
    [textField resignFirstResponder];
  }
  return NO;
}

#pragma mark -
#pragma mark Table view

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? kFieldCount : 1; }

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
  return section == 1 ? @"Economy is only exact between two full tanks." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  NSString *identifier = indexPath.section == 0 ? @"Field" : @"Switch";
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
  if (cell == nil) {
    cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier] autorelease];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
  }
  if (indexPath.section == 1) {
    cell.textLabel.text = @"Full tank";
    cell.accessoryView = fullSwitch_;
    return cell;
  }
  cell.textLabel.text = kLabels[indexPath.row];
  // The cell may come from another row: take that row's field out, unless it has moved on already.
  for (UIView *view in [NSArray arrayWithArray:cell.contentView.subviews]) {
    if ([view isKindOfClass:[UITextField class]]) [view removeFromSuperview];
  }
  UITextField *field = [fields_ objectAtIndex:indexPath.row];
  CGRect bounds = cell.contentView.bounds;
  field.frame = CGRectMake(110, 0, bounds.size.width - 120, bounds.size.height);
  field.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [cell.contentView addSubview:field];
  return cell;
}

@end
