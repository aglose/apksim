// "Customize Toolbar" in the overflow menu of a navigation bar on an iPad: a list of the groups in the middle of the bar that the
// user may move, and one of those that can be put in. The bar shows each change at once, and it is kept with it.
// UNDOCUMENTED: how it looks; the words; that a fixed group is not in the list.
#import "VC_Private.h"
#import "../controls/Bars_Private.h"

@interface ApxBarChoice : UITableViewController
@end
@implementation ApxBarChoice {
  __weak UINavigationItem *_item;
  NSMutableArray<UIBarButtonItemGroup *> *_in, *_out;
  NSMutableArray<NSString *> *_wasIn, *_wasOut;  // in their order, with the groups that the app does not show now: those stay where they were
  NSMutableSet<NSString *> *_hidden;
}
- (instancetype)initWithItem:(UINavigationItem *)item {
  if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
    _item = item;
    self.title = apx_kit_string(@"Customize Toolbar");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:apx_kit_string(@"Reset") style:UIBarButtonItemStylePlain target:self
                                                                            action:@selector(_apxReset)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self
                                                                                           action:@selector(_apxEnd)];
    [self _apxRead];
  }
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.tableView.editing = YES;
}
- (void)_apxRead {
  _in = [NSMutableArray array], _out = [NSMutableArray array], _wasIn = [NSMutableArray array], _wasOut = [NSMutableArray array];
  _hidden = [NSMutableSet set];
  for (UIBarButtonItemGroup *g in [_item _apxArranged])
    if (g->_identifier) {
      [g->_isLeftOut ? _wasOut : _wasIn addObject:g->_identifier];
      if (g.hidden) [_hidden addObject:g->_identifier];
      else [g->_isLeftOut ? _out : _in addObject:g];
    }
}
- (void)_apxReset {
  [_item _apxKeep:nil out:nil];
  [self _apxRead];
  [self.tableView reloadData];
}
- (void)_apxEnd { [self dismissViewControllerAnimated:YES completion:nil]; }
// The groups of a list with the hidden ones among them, each behind the one that it was behind.
- (NSArray<NSString *> *)_apxAll:(NSArray<UIBarButtonItemGroup *> *)groups was:(NSArray<NSString *> *)was {
  NSMutableArray<NSString *> *all = [[groups valueForKey:@"_apxIdentifier"] mutableCopy];
  for (NSUInteger i = 0; i < was.count; i++) {
    if (![_hidden containsObject:was[i]]) continue;
    NSUInteger at = 0;
    for (NSUInteger before = i; before-- > 0 && !at;) {
      NSUInteger there = [all indexOfObject:was[before]];
      if (there != NSNotFound) at = there + 1;
    }
    [all insertObject:was[i] atIndex:at];
  }
  return all;
}
- (void)_apxKeep { [_item _apxKeep:[self _apxAll:_in was:_wasIn] out:[self _apxAll:_out was:_wasOut]]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return section ? _out.count : _in.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"group"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"group"];
  UIBarButtonItemGroup *g = (path.section ? _out : _in)[path.row];
  NSMutableArray *names = [NSMutableArray array];
  for (UIBarButtonItem *i in g->_representativeItem ? @[ g->_representativeItem ] : g.barButtonItems)
    if (i._apxElement.title.length) [names addObject:i._apxElement.title];
  c.textLabel.text = names.count ? [names componentsJoinedByString:@", "] : g->_identifier;
  UIBarButtonItem *first = g->_representativeItem ?: g.barButtonItems.firstObject;
  c.imageView.image = first ? first._apxElement.image : nil;
  return c;
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)t editingStyleForRowAtIndexPath:(NSIndexPath *)path {
  if (path.section) return UITableViewCellEditingStyleInsert;
  return _in[path.row]->_isOptional ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
  [self _apxMove:path to:path.section ? [NSIndexPath indexPathForRow:_in.count inSection:0] : [NSIndexPath indexPathForRow:0 inSection:1]];
  [t reloadData];
}
- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)path { return YES; }
- (NSIndexPath *)tableView:(UITableView *)t targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
  if (from.section || !to.section || _in[from.row]->_isOptional) return to;
  return [NSIndexPath indexPathForRow:_in.count - 1 inSection:0];  // it cannot be taken out
}
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
  [self _apxMove:from to:to];
  // What a row can do depends on the list that it is in, and it is still on its way.
  if (from.section != to.section) dispatch_async(dispatch_get_main_queue(), ^{ [self.tableView reloadData]; });
}
- (void)_apxMove:(NSIndexPath *)from to:(NSIndexPath *)to {
  NSMutableArray *a = from.section ? _out : _in, *b = to.section ? _out : _in;
  UIBarButtonItemGroup *g = a[from.row];
  [a removeObjectAtIndex:from.row];
  [b insertObject:g atIndex:MIN(to.row, b.count)];
  [self _apxKeep];
}
@end

void apx_choose_bar_groups(UINavigationItem *item, UIView *bar) {
  UIViewController *over = bar.window.rootViewController;
  while (over.presentedViewController && !over.presentedViewController.beingDismissed) over = over.presentedViewController;
  if (!over) return;
  UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[[ApxBarChoice alloc] initWithItem:item]];
  nav.modalPresentationStyle = UIModalPresentationPopover;
  nav.preferredContentSize = CGSizeMake(360, 480);
  nav.popoverPresentationController.sourceItem = item.overflowPresentationSource;
  [over presentViewController:nav animated:YES completion:nil];
}
