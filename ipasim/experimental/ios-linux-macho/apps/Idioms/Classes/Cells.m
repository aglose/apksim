// What apps do to a table's cells: cards by an overridden setFrame:, pictures of their own in the controls that editing
// shows, headers that scroll away with their rows, an accessory further from the edge.
#import "Idioms.h"

@interface CardCell : UITableViewCell
@end
@implementation CardCell
- (void)setFrame:(CGRect)frame {
  frame.origin.x += 12;
  frame.size.width -= 24;
  frame.size.height -= 8;
  [super setFrame:frame];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  for (UIView *control in self.subviews) {
    BOOL edit = [control isMemberOfClass:NSClassFromString(@"UITableViewCellEditControl")];
    BOOL reorder = [NSStringFromClass([control class]) rangeOfString:@"Reorder"].location != NSNotFound;
    if (!edit && !reorder) continue;
    for (UIView *v in control.subviews) {
      if (![v isKindOfClass:[UIImageView class]]) continue;
      UIColor *colour = reorder ? RGB(255, 140, 0) : self.selected ? RGB(0, 160, 90) : RGB(180, 180, 180);
      ((UIImageView *)v).image = disc(colour, 20);
    }
  }
}
@end

@implementation CellsViewController {
  NSMutableArray *_names;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _names = [@[ @"Anna", @"Ben", @"Clara", @"David" ] mutableCopy];
  self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
  self.tableView.backgroundColor = RGB(230, 230, 240);
  self.tableView.rowHeight = 68;
  self.tableView.allowsMultipleSelectionDuringEditing = YES;
  UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
  button.frame = CGRectMake(0, 0, 60, 44);
  [button setTitle:@"Pick" forState:UIControlStateNormal];
  [button setTitle:@"Ready" forState:UIControlStateSelected];
  [button addTarget:self action:@selector(pick:) forControlEvents:UIControlEventTouchUpInside];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:button];
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self margins:0];
}
- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  [self margins:16];
}
// The bar's buttons go to the very edge, which a space of negative width did before iOS 11.
- (void)margins:(CGFloat)space {
  for (UIView *v in self.navigationController.navigationBar.subviews)
    if ([NSStringFromClass([v class]) containsString:@"ContentView"])
      v.layoutMargins = UIEdgeInsetsMake(0, space, 0, space);
}
- (void)pick:(UIButton *)button {
  button.selected = !button.selected;
  [self.tableView setEditing:button.selected animated:YES];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _names.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  CardCell *cell = [tableView dequeueReusableCellWithIdentifier:@"card"];
  if (!cell) {
    cell = [[CardCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"card"];
    cell.selectedBackgroundView = [UIView new];
    cell.layer.cornerRadius = 8;
    cell.layer.masksToBounds = YES;
  }
  cell.textLabel.text = _names[indexPath.row];
  return cell;
}
- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath { return YES; }
- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
  NSString *name = _names[from.row];
  [_names removeObjectAtIndex:from.row];
  [_names insertObject:name atIndex:to.row];
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
  UILabel *label = [UILabel new];
  label.text = @"  People";
  label.backgroundColor = RGB(200, 200, 230);
  return label;
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return 30; }
@end
