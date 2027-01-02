#import "EntryDetailController.h"
#import "FuelEntry.h"
#import "FuelStore.h"

enum { kAlertRename = 1, kAlertDelete };

@interface EntryDetailController ()
- (void)rebuildRows;
@end

@implementation EntryDetailController

- (id)initWithEntry:(FuelEntry *)entry {
  if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
    entry_ = [entry retain];
    self.hidesBottomBarWhenPushed = YES;
  }
  return self;
}

- (void)dealloc {
  [entry_ release];
  [rows_ release];
  [super dealloc];
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.tableView.rowHeight = 44;
  UIButton *remove = [UIButton buttonWithType:UIButtonTypeCustom];
  [remove setTitle:@"Delete Fill-up" forState:UIControlStateNormal];
  [remove setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  [remove setBackgroundColor:[UIColor colorWithRed:0.75 green:0.1 blue:0.1 alpha:1]];
  remove.titleLabel.font = [UIFont boldSystemFontOfSize:17];
  remove.layer.cornerRadius = 8;
  remove.frame = CGRectMake(20, 8, self.view.bounds.size.width - 40, 44);
  remove.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [remove addTarget:self action:@selector(confirmDelete:) forControlEvents:UIControlEventTouchUpInside];
  UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 60)];
  [footer addSubview:remove];
  self.tableView.tableFooterView = footer;
  [footer release];
  [self rebuildRows];
}

- (void)rebuildRows {
  self.title = entry_.vehicle;
  NSNumberFormatter *money = [[NSNumberFormatter alloc] init];
  [money setNumberStyle:NSNumberFormatterDecimalStyle];
  [money setMinimumFractionDigits:2];
  [money setMaximumFractionDigits:2];
  NSString *cost = [NSString stringWithFormat:@"%@ €", [money stringFromNumber:entry_.cost]];
  [money release];
  NSMutableArray *rows = [NSMutableArray array];
  [rows addObject:[NSArray arrayWithObjects:@"Distance", [NSString stringWithFormat:@"%.0f km", entry_.distance], nil]];
  [rows addObject:[NSArray arrayWithObjects:@"Fuel", [NSString localizedStringWithFormat:@"%.2f l", entry_.litres], nil]];
  [rows addObject:[NSArray arrayWithObjects:@"Cost", cost, nil]];
  [rows addObject:[NSArray arrayWithObjects:@"Tank", entry_.fullTank ? @"Full" : @"Partial", nil]];
  if ([entry_.note length]) [rows addObject:[NSArray arrayWithObjects:@"Note", entry_.note, nil]];
  [rows_ release];
  rows_ = [rows retain];
  [self.tableView reloadData];
}

#pragma mark -
#pragma mark Alerts

- (void)confirmDelete:(id)sender {
  UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:@"Delete this fill-up?"
                                                   message:nil
                                                  delegate:self
                                         cancelButtonTitle:@"Keep"
                                         otherButtonTitles:@"Delete", nil] autorelease];
  alert.tag = kAlertDelete;
  [alert show];
}

- (void)askForName {
  UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:@"Rename Vehicle"
                                                   message:@"All of its fill-ups are renamed."
                                                  delegate:self
                                         cancelButtonTitle:@"Cancel"
                                         otherButtonTitles:@"Rename", nil] autorelease];
  alert.tag = kAlertRename;
  alert.alertViewStyle = UIAlertViewStylePlainTextInput;
  [alert textFieldAtIndex:0].text = @"";
  [alert textFieldAtIndex:0].placeholder = entry_.vehicle;
  [alert show];
}

- (BOOL)alertViewShouldEnableFirstOtherButton:(UIAlertView *)alertView {
  return alertView.tag != kAlertRename || [[alertView textFieldAtIndex:0].text length] > 0;
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
  if (buttonIndex == alertView.cancelButtonIndex) return;
  if (alertView.tag == kAlertRename) {
    [[FuelStore sharedStore] renameVehicle:entry_.vehicle to:[alertView textFieldAtIndex:0].text];
    [self rebuildRows];
  }
}

// Leaves only when the alert is gone: a pop under an animating alert left the bar broken on iOS 4.
- (void)alertView:(UIAlertView *)alertView didDismissWithButtonIndex:(NSInteger)buttonIndex {
  if (alertView.tag != kAlertDelete || buttonIndex != alertView.firstOtherButtonIndex) return;
  [[FuelStore sharedStore] removeEntry:entry_];
  [self.navigationController popViewControllerAnimated:YES];
}

#pragma mark -
#pragma mark Table view

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? [rows_ count] : 1; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  if (indexPath.section == 1) {
    UITableViewCell *action = [tableView dequeueReusableCellWithIdentifier:@"Action"];
    if (action == nil) {
      action = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Action"] autorelease];
      action.textLabel.textAlignment = NSTextAlignmentCenter;
      action.textLabel.textColor = [UIColor colorWithRed:0.2 green:0.3 blue:0.5 alpha:1];
      action.textLabel.text = @"Rename Vehicle…";
    }
    return action;
  }
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Value"];
  if (cell == nil) {
    cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"Value"] autorelease];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
  }
  NSArray *row = [rows_ objectAtIndex:indexPath.row];
  cell.textLabel.text = [row objectAtIndex:0];
  cell.detailTextLabel.text = [row lastObject];
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  if (indexPath.section == 1) [self askForName];
}

@end
