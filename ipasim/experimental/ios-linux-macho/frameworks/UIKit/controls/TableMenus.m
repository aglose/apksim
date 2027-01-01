// The context menus of rows: the table is the delegate of an interaction of its own, as on iOS. And the edit menus that
// they had before.
#import "Table_Private.h"
#import "TextEditing_Private.h"

@implementation UITableView (ApxMenus)
- (void)_apxSetUpMenus {
  UIContextMenuInteraction *mine = nil;
  for (id<UIInteraction> i in self.interactions)
    if ([i isKindOfClass:[UIContextMenuInteraction class]] && ((UIContextMenuInteraction *)i).delegate == (id)self)
      mine = i;
  BOOL wanted =
      [self.delegate respondsToSelector:@selector(tableView:contextMenuConfigurationForRowAtIndexPath:point:)];
  if (wanted && !mine) [self addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:(id)self]];
  else if (!wanted && mine) [self removeInteraction:mine];
  // The older way, which takes all three methods.
  id<UITableViewDelegate> d = self.delegate;
  apx_set_cell_menus(
      self, !wanted && [d respondsToSelector:@selector(tableView:shouldShowMenuForRowAtIndexPath:)] &&
                [d respondsToSelector:@selector(tableView:canPerformAction:forRowAtIndexPath:withSender:)] &&
                [d respondsToSelector:@selector(tableView:performAction:forRowAtIndexPath:withSender:)]);
}
- (UIView *)_apxCellWithMenuAt:(CGPoint)p {
  NSIndexPath *path = self.editing ? nil : [self indexPathForRowAtPoint:p];
  return path && [self.delegate tableView:self shouldShowMenuForRowAtIndexPath:path] ? [self cellForRowAtIndexPath:path]
                                                                                     : nil;
}
- (BOOL)_apxCell:(UIView *)cell can:(SEL)action sender:(id)sender {
  NSIndexPath *path = [self indexPathForCell:(UITableViewCell *)cell];
  return path && [self.delegate tableView:self canPerformAction:action forRowAtIndexPath:path withSender:sender];
}
- (void)_apxCell:(UIView *)cell perform:(SEL)action sender:(id)sender {
  NSIndexPath *path = [self indexPathForCell:(UITableViewCell *)cell];
  if (path) [self.delegate tableView:self performAction:action forRowAtIndexPath:path withSender:sender];
}
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                        configurationForMenuAtLocation:(CGPoint)p {
  NSIndexPath *path = self.editing ? nil : [self indexPathForRowAtPoint:p];
  id<UITableViewDelegate> d = self.delegate;
  if (!path || ![d respondsToSelector:@selector(tableView:contextMenuConfigurationForRowAtIndexPath:point:)])
    return nil;
  return [d tableView:self contextMenuConfigurationForRowAtIndexPath:path point:p];
}
- (CGRect)_apxMenuPlace:(CGPoint)p {
  NSIndexPath *path = [self indexPathForRowAtPoint:p];
  return path ? [self rectForRowAtIndexPath:path] : [super _apxMenuPlace:p];
}
@end
