// The screens check.py works with.
#import "check.h"

@interface Demo : UITableViewController
@property(nonatomic, strong) List *list;
@property(nonatomic, strong) UILabel *status;
@end
@implementation Demo
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Rows";
  _status = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 0, 40)];
  _status.textAlignment = NSTextAlignmentCenter;
  _status.text = @"ready";
  UIImageView *wheel = [UIImageView new];  // it runs before it is wanted, and check.py's settle() does not wait for it
  wheel.animationImages = @[ [UIImage systemImageNamed:@"star"], [UIImage systemImageNamed:@"star.fill"] ];
  wheel.hidden = YES;
  [wheel startAnimating];
  [_status addSubview:wheel];
  self.tableView.tableHeaderView = _status;
  self.navigationItem.rightBarButtonItem = self.editButtonItem;
  __weak Demo *me = self;
  UIAction *more = [UIAction actionWithTitle:@"More" image:nil identifier:nil handler:^(UIAction *a) {
    [me.navigationController pushViewController:panel() animated:YES];
  }];
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:more];
  NSMutableArray *rows = [NSMutableArray array];
  for (int i = 0; i < 30; i++) [rows addObject:[NSString stringWithFormat:@"Row %d", i]];
  _list = [List list:@[ rows ]];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _list.sections[0].count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
  UITableViewCell *c = [_list tableView:t cellForRowAtIndexPath:p];
  c.accessoryType = p.row == 1   ? UITableViewCellAccessoryDetailDisclosureButton
                    : p.row == 2 ? UITableViewCellAccessoryCheckmark
                    : p.row == 3 ? UITableViewCellAccessoryDisclosureIndicator
                                 : UITableViewCellAccessoryNone;
  return c;
}
- (void)say:(NSString *)what at:(NSIndexPath *)p {
  _status.text = [NSString stringWithFormat:@"%@ %@", what, _list.sections[p.section][p.row]];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
  [self say:@"selected" at:p];
  [t deselectRowAtIndexPath:p animated:YES];
}
- (void)tableView:(UITableView *)t accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)p {
  [self say:@"detail of" at:p];
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)style
    forRowAtIndexPath:(NSIndexPath *)p {
  [self say:@"deleted" at:p];
  [_list.sections[0] removeObjectAtIndex:p.row];
  [t deleteRowsAtIndexPaths:@[ p ] withRowAnimation:UITableViewRowAnimationAutomatic];
}
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
  NSString *row = _list.sections[0][from.row];
  [_list.sections[0] removeObjectAtIndex:from.row];
  [_list.sections[0] insertObject:row atIndex:to.row];
  _status.text = [NSString stringWithFormat:@"moved %ld to %ld", (long)from.row, (long)to.row];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t
    leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)p {
  UIContextualAction *pin = [UIContextualAction
      contextualActionWithStyle:UIContextualActionStyleNormal title:@"Pin"
                        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
                          [self say:@"pinned" at:p];
                          done(YES);
                        }];
  return [UISwipeActionsConfiguration configurationWithActions:@[ pin ]];
}
@end

UIViewController *demo(void) {
  return [[UINavigationController alloc] initWithRootViewController:[[Demo alloc] initWithStyle:UITableViewStylePlain]];
}
