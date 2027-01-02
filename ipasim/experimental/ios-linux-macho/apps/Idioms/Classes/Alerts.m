// Alerts with colours that the public interface does not offer, and the two classes that came before them.
#import "Idioms.h"

@interface AlertsViewController () <UIAlertViewDelegate, UIActionSheetDelegate>
@end
@implementation AlertsViewController {
  NSString *_state;
}
static NSString *const names[] = {@"Coloured alert", @"Coloured sheet", @"With a picker", @"Alert view",
                                  @"Prompt",         @"Action sheet",   @"With a view"};
- (void)viewDidLoad {
  [super viewDidLoad];
  self.tableView.rowHeight = 50;
  self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
}
- (void)say:(NSString *)text {
  _state = text;
  [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 7; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
  return _state ?: @"nothing yet";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"c"];
  if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"c"];
  cell.textLabel.text = names[indexPath.row];
  return cell;
}
- (UIAlertController *)coloured:(UIAlertControllerStyle)style {
  UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Plain"
                                                                 message:@"plain"
                                                          preferredStyle:style];
  NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:@"Red title"];
  [title addAttribute:NSForegroundColorAttributeName value:[UIColor redColor] range:NSMakeRange(0, 3)];
  [title addAttribute:NSFontAttributeName value:[UIFont systemFontOfSize:22] range:NSMakeRange(0, title.length)];
  [alert setValue:title forKey:@"attributedTitle"];
  NSMutableParagraphStyle *left = [NSMutableParagraphStyle new];
  left.alignment = NSTextAlignmentLeft;
  [alert setValue:[[NSAttributedString alloc] initWithString:@"A message to the left, in green."
                                                  attributes:@{
                                                    NSForegroundColorAttributeName : RGB(0, 140, 0),
                                                    NSParagraphStyleAttributeName : left
                                                  }]
           forKey:@"attributedMessage"];
  UIAlertAction *photo = [UIAlertAction actionWithTitle:@"Photo"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) { [self say:@"photo chosen"]; }];
  [photo setValue:RGB(255, 0, 255) forKey:@"titleTextColor"];
  [photo setValue:disc(RGB(0, 160, 255), 24) forKey:@"image"];
  [photo setValue:RGB(255, 140, 0) forKey:@"imageTintColor"];
  [alert addAction:photo];
  UIAlertAction *cancel = [UIAlertAction actionWithTitle:@"Not now" style:UIAlertActionStyleCancel handler:nil];
  [cancel setValue:RGB(0, 120, 120) forKey:@"_titleTextColor"];
  [alert addAction:cancel];
  return alert;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  switch (indexPath.row) {
    case 6: {
      UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"Rate it"
                                                      message:nil
                                                     delegate:nil
                                            cancelButtonTitle:@"Fine"
                                            otherButtonTitles:nil];
      UIView *stars = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 200, 40)];
      for (int i = 0; i < 5; i++) {
        UIImageView *star = [[UIImageView alloc] initWithImage:disc(RGB(255, 200, 0), 30)];
        star.frame = CGRectMake(40 * i + 5, 5, 30, 30);
        [stars addSubview:star];
      }
      [alert setValue:stars forKey:@"accessoryView"];
      [alert show];
      break;
    }
    case 0: [self presentViewController:[self coloured:UIAlertControllerStyleAlert] animated:YES completion:nil]; break;
    case 1:
      [self presentViewController:[self coloured:UIAlertControllerStyleActionSheet] animated:YES completion:nil];
      break;
    case 2: {
      UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"When?"
                                                                     message:nil
                                                              preferredStyle:UIAlertControllerStyleActionSheet];
      UIViewController *content = [UIViewController new];
      UIDatePicker *picker = [[UIDatePicker alloc] initWithFrame:CGRectMake(0, 0, 300, 180)];
      if (@available(iOS 13.4, *)) picker.preferredDatePickerStyle = UIDatePickerStyleWheels;
      picker.datePickerMode = UIDatePickerModeDate;
      picker.date = [NSDate dateWithTimeIntervalSince1970:86400 * 365];
      [picker setValue:RGB(200, 0, 0) forKey:@"textColor"];
      [picker setValue:@NO forKey:@"highlightsToday"];
      picker.frame = CGRectMake(20, 0, 300, 180);
      [content.view addSubview:picker];
      content.preferredContentSize = CGSizeMake(300, 180);
      [alert setValue:content forKey:@"contentViewController"];
      [alert addAction:[UIAlertAction actionWithTitle:@"Take it"
                                                style:UIAlertActionStyleDefault
                                              handler:^(UIAlertAction *a) { [self say:@"date taken"]; }]];
      [self presentViewController:alert animated:YES completion:nil];
      break;
    }
    case 3: {
      UIAlertView *view = [[UIAlertView alloc] initWithTitle:@"Delete?" message:@"It cannot be undone." delegate:self
                                           cancelButtonTitle:@"Keep" otherButtonTitles:@"Delete", @"Later", nil];
      view.tag = 101;
      [view show];
      break;
    }
    case 4: {
      UIAlertView *view = [[UIAlertView alloc] initWithTitle:@"Name"
                                                     message:nil
                                                    delegate:self
                                           cancelButtonTitle:@"Cancel"
                                           otherButtonTitles:@"OK", nil];
      view.alertViewStyle = UIAlertViewStylePlainTextInput;
      [view textFieldAtIndex:0].placeholder = @"New name";
      view.tag = 102;
      [view show];
      break;
    }
    default: {
      UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:@"Share" delegate:self cancelButtonTitle:@"Cancel"
                                           destructiveButtonTitle:@"Remove" otherButtonTitles:@"Mail", @"Copy", nil];
      sheet.tag = 7;
      [sheet showInView:self.view];
    }
  }
}
- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
  if (buttonIndex == alertView.cancelButtonIndex) return;
  if (alertView.tag == 102) [self say:[@"named " stringByAppendingString:[alertView textFieldAtIndex:0].text]];
  else
    [self say:[NSString
                  stringWithFormat:@"alert %ld: %@", (long)alertView.tag, [alertView buttonTitleAtIndex:buttonIndex]]];
}
- (void)actionSheet:(UIActionSheet *)actionSheet didDismissWithButtonIndex:(NSInteger)buttonIndex {
  [self say:[NSString stringWithFormat:@"sheet %ld: %@ %ld", (long)actionSheet.tag,
                                       [actionSheet buttonTitleAtIndex:buttonIndex], (long)buttonIndex]];
}
@end
