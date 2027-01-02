#import "../collection/Snapshot_Private.h"

@implementation UITableViewDiffableDataSource {
  __weak UITableView *_table;
  UITableViewDiffableDataSourceCellProvider _provider;
  NSDiffableDataSourceSnapshot *_now;
  __weak id<UITableViewDataSource> _front;  // the data source of Swift that has this one, which the table asks
}
- (void)_apxSetFront:(id<UITableViewDataSource>)front { _front = front; }
- (id<UITableViewDataSource>)_apxFront { return _front ?: self; }
- (instancetype)initWithTableView:(UITableView *)table
                     cellProvider:(UITableViewDiffableDataSourceCellProvider)provider {
  if ((self = [super init])) {
    _table = table;
    _provider = [provider copy];
    _now = [[NSDiffableDataSourceSnapshot alloc] init];
    _defaultRowAnimation = UITableViewRowAnimationAutomatic;
    table.dataSource = self;
  }
  return self;
}
- (NSDiffableDataSourceSnapshot *)snapshot { return [_now copy]; }

- (void)applySnapshot:(NSDiffableDataSourceSnapshot *)snapshot animatingDifferences:(BOOL)animating {
  [self applySnapshot:snapshot animatingDifferences:animating completion:nil];
}
- (void)applySnapshot:(NSDiffableDataSourceSnapshot *)snapshot animatingDifferences:(BOOL)animating
           completion:(void (^)(void))completion {
  UITableView *t = _table;
  NSDiffableDataSourceSnapshot *before = _now;
  if (!before.numberOfSections || t.dataSource != [self _apxFront]) {
    [self applySnapshotUsingReloadData:snapshot completion:completion];
    return;
  }
  ApxSnapshotDiff *d = [snapshot _apxDiffFrom:before];
  UITableViewRowAnimation animation = animating ? _defaultRowAnimation : UITableViewRowAnimationNone;
  if (!d.empty) {
    [t beginUpdates];  // counts what is there now
    _now = [snapshot _apxSettled];
    if (d.deletedSections.count) [t deleteSections:d.deletedSections withRowAnimation:animation];
    if (d.insertedSections.count) [t insertSections:d.insertedSections withRowAnimation:animation];
    for (NSArray<NSNumber *> *m in d.movedSections) [t moveSection:m[0].integerValue toSection:m[1].integerValue];
    if (d.reloadedSections.count) [t reloadSections:d.reloadedSections withRowAnimation:animation];
    if (d.deletedItems.count) [t deleteRowsAtIndexPaths:d.deletedItems withRowAnimation:animation];
    if (d.insertedItems.count) [t insertRowsAtIndexPaths:d.insertedItems withRowAnimation:animation];
    for (NSArray<NSIndexPath *> *m in d.movedItems) [t moveRowAtIndexPath:m[0] toIndexPath:m[1]];
    if (d.reloadedItems.count) [t reloadRowsAtIndexPaths:d.reloadedItems withRowAnimation:animation];
    [t endUpdates];
  } else {
    _now = [snapshot _apxSettled];
  }
  if (d.reconfiguredItems.count) [t reconfigureRowsAtIndexPaths:d.reconfiguredItems];
  if (completion) dispatch_async(dispatch_get_main_queue(), completion);
}
- (void)applySnapshotUsingReloadData:(NSDiffableDataSourceSnapshot *)snapshot {
  [self applySnapshotUsingReloadData:snapshot completion:nil];
}
- (void)applySnapshotUsingReloadData:(NSDiffableDataSourceSnapshot *)snapshot completion:(void (^)(void))completion {
  _now = [snapshot _apxSettled];
  UITableView *t = _table;
  if (t.dataSource == [self _apxFront]) [t reloadData];
  if (completion) dispatch_async(dispatch_get_main_queue(), completion);
}

- (id)itemIdentifierForIndexPath:(NSIndexPath *)path { return [_now _apxItemAt:path]; }
- (NSIndexPath *)indexPathForItemIdentifier:(id)item { return [_now _apxPathOfItem:item]; }
- (id)sectionIdentifierForIndex:(NSInteger)index { return [_now _apxSectionAt:index]; }
- (NSInteger)indexForSectionIdentifier:(id)section { return [_now indexOfSectionIdentifier:section]; }

// ---- UITableViewDataSource ----
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return _now.numberOfSections; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
  return [_now _apxCountOfSection:section];
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = _provider(table, path, [_now _apxItemAt:path]);
  if (!cell)
    [NSException raise:NSInternalInconsistencyException
                format:@"UITableViewDiffableDataSource cell provider returned nil for index path %@ with item "
                       @"identifier '%@', which is not allowed. You must always return a cell to the table view: %@",
                       path, [_now _apxItemAt:path], table];
  return cell;
}
// Subclasses override these; rows cannot be edited or moved until they do.
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section { return nil; }
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section { return nil; }
- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path { return NO; }
- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style
    forRowAtIndexPath:(NSIndexPath *)path {
}
- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)path { return NO; }
- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
}
@end
